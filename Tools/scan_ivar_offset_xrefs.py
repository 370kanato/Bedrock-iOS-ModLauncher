#!/usr/bin/env python3
"""Read-only scanner for references to a Mach-O Objective-C ivar-offset cell.

Recognizes only ADRP/ADD/MOV address provenance followed by LDRSW (unsigned
immediate) from the exact storage VA. It reports nearby raw ARM64 words for
manual follow-up; it is not a disassembler or hook finder.
"""
import argparse
import json
import mmap
import plistlib
import shutil
import struct
import tempfile
import zipfile
from collections import deque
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
        if cmd == 0x19:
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


def sx(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def decode_adrp(w, pc):
    if (w & 0x9F000000) != 0x90000000:
        return None
    imm = (((w >> 5) & 0x7FFFF) << 2) | ((w >> 29) & 3)
    return (pc & ~0xFFF) + (sx(imm, 21) << 12), w & 31


def scan(m, target, context_words):
    text_va, text_off, text_size = locate_text(m)
    if text_off + text_size > len(m):
        raise ValueError("text section exceeds Mach-O bounds")
    count = text_size // 4
    view = memoryview(m)[text_off:text_off + count * 4]
    history = deque(maxlen=4)
    pending, hits, regs = [], [], {}
    try:
        for i, (w,) in enumerate(struct.iter_unpack("<I", view)):
            pc = text_va + i * 4
            # Extend context windows for hits discovered on earlier instructions.
            still_pending = []
            for p in pending:
                p["words"].append({"va": hex(pc), "word": hex(w)})
                p["remaining"] -= 1
                if p["remaining"] <= 0:
                    hits.append(p["hit"])
                else:
                    still_pending.append(p)
            pending = still_pending

            adrp = decode_adrp(w, pc)
            if adrp:
                regs[adrp[1]] = adrp[0]
                history.append((i, w))
                continue

            # ADD Xd, Xn, #imm
            if (w & 0xFF000000) == 0x91000000:
                rn, rd = (w >> 5) & 31, w & 31
                imm = (w >> 10) & 0xFFF
                if (w >> 22) & 1:
                    imm <<= 12
                if rn in regs:
                    regs[rd] = regs[rn] + imm
                else:
                    regs.pop(rd, None)
                history.append((i, w))
                continue

            # MOV Xd, Xm (ORR Xd, XZR, Xm)
            if (w & 0xFFE0FFE0) == 0xAA0003E0:
                rm, rd = (w >> 16) & 31, w & 31
                if rm in regs:
                    regs[rd] = regs[rm]
                else:
                    regs.pop(rd, None)
                history.append((i, w))
                continue

            # LDRSW Xt, [Xn, #imm12 * 4]
            if (w & 0xFFC00000) == 0xB9800000:
                rn, rt = (w >> 5) & 31, w & 31
                ea = regs.get(rn)
                imm = ((w >> 10) & 0xFFF) * 4
                if ea is not None and ea + imm == target:
                    context = [{"va": hex(text_va + j * 4), "word": hex(word)}
                               for j, word in history]
                    hit = {
                        "instruction_va": hex(pc),
                        "base_register": "x" + str(rn),
                        "destination_register": "x" + str(rt),
                        "effective_address": hex(ea + imm),
                        "context_start_va": hex(text_va + history[0][0] * 4
                                                 if history else pc),
                        "words": context + [{"va": hex(pc), "word": hex(w)}]
                    }
                    if context_words:
                        pending.append({"hit": hit, "remaining": context_words,
                                        "words": hit["words"]})
                    else:
                        hits.append(hit)
                regs.pop(rt, None)
                history.append((i, w))
                continue

            # Conservative invalidation at any unmodelled instruction.
            regs.clear()
            history.append((i, w))
        # A hit near the end of __text may have a shorter trailing context.
        for p in pending:
            hits.append(p["hit"])
    finally:
        view.release()

    return {
        "target_ivar_offset_storage_va": hex(target),
        "text_section": {"vm_address": hex(text_va), "file_offset": text_off,
                         "size": text_size},
        "exact_ldr_sw_references": hits,
        "limitations": [
            "Tracks only ADRP, ADD-immediate, MOV and LDRSW unsigned-immediate patterns.",
            "Raw context words are not a full ARM64 disassembly.",
            "No CFG, register liveness, function-boundary, runtime-slide, lifecycle, thread-affinity, or ABI proof.",
            "A hit identifies a read of the ivar-offset cell, not necessarily a read/write of the ivar itself.",
            "No result establishes a safe hook point or callable game API."
        ]
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--ivar-offset-storage", required=True,
                    help="exact VA of the __objc_ivar offset cell")
    ap.add_argument("--context-words", type=int, default=10)
    args = ap.parse_args()
    if not 0 <= args.context_words <= 64:
        raise ValueError("context-words must be between 0 and 64")
    target = int(args.ivar_offset_storage, 0)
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
        with tempfile.TemporaryFile() as f:
            with z.open(exe) as src:
                shutil.copyfileobj(src, f, length=1024 * 1024)
            f.flush()
            with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mapped:
                m = arm64_slice(mapped)
                try:
                    result = scan(m, target, args.context_words)
                finally:
                    if isinstance(m, memoryview):
                        m.release()
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
