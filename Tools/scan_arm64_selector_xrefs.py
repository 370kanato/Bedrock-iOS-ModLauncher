#!/usr/bin/env python3
"""Read-only ARM64 xref scanner for one selector slot and one implementation VA.

This is a bounded static heuristic, not a disassembler or proof of Objective-C dispatch.
It tracks simple ADRP/ADD/MOV address provenance inside straight-line blocks and reports
memory accesses resolving to the requested selector slot, plus direct B/BL references
to the requested implementation address.
"""
import argparse
import json
import mmap
import plistlib
import shutil
import struct
import tempfile
import zipfile
from pathlib import PurePosixPath


def arm64_slice(blob):
    if blob[:4] == b"\xcf\xfa\xed\xfe":
        return blob
    if blob[:4] not in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        raise ValueError("unsupported Mach-O magic")
    is64 = blob[:4] == b"\xca\xfe\xba\xbf"
    n = struct.unpack_from(">I", blob, 4)[0]
    for i in range(n):
        off = 8 + i * (32 if is64 else 20)
        if is64:
            cputype, subtype, offset, size, align, _ = struct.unpack_from(">iiQQII", blob, off)
        else:
            cputype, subtype, offset, size, align = struct.unpack_from(">iiIII", blob, off)
        if cputype == 0x0100000C:
            return memoryview(blob)[offset:offset + size]
    raise ValueError("arm64 slice not found")


def locate_text(m):
    if m[:4] != b"\xcf\xfa\xed\xfe":
        raise ValueError("expected little-endian 64-bit arm64 Mach-O")
    _, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", m, 0)
    if ncmds > 100000 or 32 + sizeofcmds > len(m):
        raise ValueError("invalid Mach-O load-command bounds")
    pos = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", m, pos)
        if cmd == 0x19:  # LC_SEGMENT_64
            segname = bytes(m[pos + 8:pos + 24]).split(b"\0", 1)[0].decode("ascii", "replace")
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", m, pos + 24)
            nsects = struct.unpack_from("<I", m, pos + 64)[0]
            for j in range(nsects):
                q = pos + 72 + j * 80
                sect = bytes(m[q:q + 16]).split(b"\0", 1)[0].decode("ascii", "replace")
                seg = bytes(m[q + 16:q + 32]).split(b"\0", 1)[0].decode("ascii", "replace")
                addr, size = struct.unpack_from("<QQ", m, q + 32)
                offset = struct.unpack_from("<I", m, q + 48)[0]
                if seg == "__TEXT" and sect == "__text":
                    return addr, offset, size
        pos += cmdsize
    raise ValueError("__TEXT,__text not found")


def sign_extend(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def decode_adrp(w, pc):
    if (w & 0x9F000000) != 0x90000000:
        return None
    imm = (((w >> 5) & 0x7FFFF) << 2) | ((w >> 29) & 3)
    return (pc & ~0xFFF) + (sign_extend(imm, 21) << 12), w & 31


def scan(m, slot, implementation):
    text_va, text_off, text_size = locate_text(m)
    if text_off + text_size > len(m):
        raise ValueError("text section exceeds Mach-O bounds")
    # Iterate directly over a memory view; never create a giant format string or tuple.
    words = struct.iter_unpack("<I", memoryview(m)[text_off:text_off + (text_size // 4) * 4])
    refs, branches = [], []
    regs = {}
    for i, (w,) in enumerate(words):
        pc = text_va + i * 4
        adrp = decode_adrp(w, pc)
        if adrp:
            value, rd = adrp
            regs[rd] = value
            continue

        # Direct B/BL target references to the Objective-C implementation.
        if (w & 0x7C000000) == 0x14000000:
            target = pc + (sign_extend(w & 0x03FFFFFF, 26) << 2)
            if target == implementation:
                branches.append({"address": hex(pc), "kind": "BL" if (w >> 31) else "B",
                                 "target": hex(target)})
            # Control-flow boundary: do not carry address state across branches.
            regs.clear()
            continue

        # RET / BR / BLR terminate the current straight-line tracking region.
        if (w & 0xFFFFFC1F) in (0xD65F0000, 0xD61F0000, 0xD63F0000):
            regs.clear()
            continue

        # ADD (immediate), 64-bit, no flags. Preserve address provenance.
        if (w & 0xFF000000) == 0x91000000:
            rn, rd = (w >> 5) & 31, w & 31
            imm = (w >> 10) & 0xFFF
            if (w >> 22) & 1:
                imm <<= 12
            if rn in regs:
                regs[rd] = regs[rn] + imm
            else:
                regs.pop(rd, None)
            continue

        # MOV Xd, Xm alias of ORR Xd, XZR, Xm.
        if (w & 0xFFE0FFE0) == 0xAA0003E0:
            rm, rd = (w >> 16) & 31, w & 31
            if rm in regs:
                regs[rd] = regs[rm]
            else:
                regs.pop(rd, None)
            continue

        # Unsigned-immediate LDR (64-bit): report exact selector-slot reads.
        if (w & 0xFFC00000) == 0xF9400000:
            rn, rt = (w >> 5) & 31, w & 31
            imm = ((w >> 10) & 0xFFF) * 8
            ea = regs.get(rn)
            if ea is not None:
                effective = ea + imm
                if effective == slot:
                    refs.append({"address": hex(pc), "kind": "LDR_X_unsigned",
                                 "base_register": "x" + str(rn), "destination": "x" + str(rt),
                                 "effective_address": hex(effective),
                                 "adrp_origin_or_derived_base": hex(ea)})
                # Loaded pointer is unknown; kill destination provenance.
            regs.pop(rt, None)
            continue

        # Unknown instruction: clear provenance rather than risk carrying a
        # stale register value across an unmodelled write or control-flow effect.
        regs.clear()

    return {"selector_slot": hex(slot), "implementation": hex(implementation),
            "text_section": {"vm_address": hex(text_va), "file_offset": text_off,
                             "size": text_size},
            "exact_selector_slot_loads": refs,
            "direct_implementation_branches": branches,
            "limitations": [
                "Only simple ADRP, ADD-immediate, MOV and unsigned 64-bit LDR provenance is tracked.",
                "Tracking is reset at direct branches and common indirect control-flow boundaries.",
                "No complete ARM64 decoding, CFG, register liveness, objc_msgSend resolution, receiver identity, or function-boundary recovery.",
                "No result proves a safe hook point, object lifetime, thread affinity, or callable game API."
            ]}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--selector-slot", required=True, help="selector-reference slot VA, e.g. 0x11212ad08")
    ap.add_argument("--implementation", required=True, help="method implementation VA, e.g. 0x10001d5dc")
    args = ap.parse_args()
    slot, impl = int(args.selector_slot, 0), int(args.implementation, 0)
    # Stream the large executable to a temporary file, then memory-map it.
    # This avoids holding a second ~300 MB byte string plus a huge Python tuple.
    with zipfile.ZipFile(args.ipa) as z:
        apps = sorted({PurePosixPath(n).parts[1] for n in z.namelist()
                       if len(PurePosixPath(n).parts) >= 3
                       and PurePosixPath(n).parts[0] == "Payload"
                       and PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = "Payload/" + apps[0] + "/"
        info = plistlib.loads(z.read(root + "Info.plist"))
        exe = root + info["CFBundleExecutable"]
        with tempfile.TemporaryFile() as executable_file:
            with z.open(exe) as source:
                shutil.copyfileobj(source, executable_file, length=1024 * 1024)
            executable_file.flush()
            with mmap.mmap(executable_file.fileno(), 0, access=mmap.ACCESS_READ) as mapped:
                m = arm64_slice(mapped)
                result = scan(m, slot, impl)
                if isinstance(m, memoryview):
                    m.release()
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
