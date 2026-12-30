#!/usr/bin/env python3
"""Find direct ARM64 ADRP + unsigned-immediate LDR references to an exact VA in an IPA.

This is a bounded static scan for GOT/data-slot address materialization. It does
not follow register copies, arithmetic, literal loads, veneers, or runtime state.
It emits raw instruction windows for independent disassembly.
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

from disassemble_minecraft_lifecycle import arm64_slice


def find_text_section(mach):
    if len(mach) < 32:
        raise ValueError("truncated Mach-O header")
    magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", mach, 0)
    if magic != 0xFEEDFACF or ncmds > 100000 or 32 + sizeofcmds > len(mach):
        raise ValueError("invalid 64-bit Mach-O header/load-command bounds")
    p = 32
    for _ in range(ncmds):
        if p + 8 > 32 + sizeofcmds:
            raise ValueError("truncated load command")
        cmd, cmdsize = struct.unpack_from("<II", mach, p)
        if cmdsize < 8 or p + cmdsize > 32 + sizeofcmds:
            raise ValueError("invalid load command size")
        if cmd == 0x19:
            nsects = struct.unpack_from("<I", mach, p + 64)[0]
            if 72 + nsects * 80 > cmdsize:
                raise ValueError("section table exceeds segment command")
            for j in range(nsects):
                q = p + 72 + j * 80
                sect = bytes(mach[q:q+16]).split(bytes([0]), 1)[0]
                seg = bytes(mach[q+16:q+32]).split(bytes([0]), 1)[0]
                if seg == b"__TEXT" and sect == b"__text":
                    va, size = struct.unpack_from("<QQ", mach, q + 32)
                    off = struct.unpack_from("<I", mach, q + 48)[0]
                    if off + size > len(mach) or size % 4:
                        raise ValueError("invalid __text file range/alignment")
                    return va, off, size
        p += cmdsize
    raise ValueError("__TEXT,__text not found")


def sx(value, bits):
    return value - (1 << bits) if value & (1 << (bits - 1)) else value


def decode_adrp(word, pc):
    if (word & 0x9F000000) != 0x90000000:
        return None
    immlo = (word >> 29) & 3
    immhi = (word >> 5) & 0x7ffff
    imm = sx((immhi << 2) | immlo, 21) << 12
    return ((pc & ~0xfff) + imm, word & 31)


def decode_ldr_uimm64(word):
    if (word & 0xFFC00000) != 0xF9400000:
        return None
    rn = (word >> 5) & 31
    rt = word & 31
    byte_offset = ((word >> 10) & 0xfff) * 8
    return rn, rt, byte_offset


def scan(mach, target_va, lookahead):
    text_va, text_off, text_size = find_text_section(mach)
    words = [struct.unpack_from("<I", mach, text_off + i)[0]
             for i in range(0, text_size, 4)]
    hits = []
    target_page = target_va & ~0xfff
    target_off = target_va & 0xfff
    for i, word in enumerate(words):
        pc = text_va + i * 4
        adrp = decode_adrp(word, pc)
        if not adrp or adrp[0] != target_page:
            continue
        base_reg = adrp[1]
        for j in range(i + 1, min(len(words), i + lookahead + 1)):
            ldr = decode_ldr_uimm64(words[j])
            if ldr and ldr[0] == base_reg and ldr[2] == target_off:
                start = max(0, i - 4)
                end = min(len(words), j + 9)
                hits.append({
                    "adrp_va": hex(pc), "adrp_word": hex(word),
                    "adrp_register": f"x{base_reg}",
                    "ldr_va": hex(text_va + j * 4), "ldr_word": hex(words[j]),
                    "loaded_register": f"x{ldr[1]}", "slot_va": hex(target_va),
                    "window": [{"va": hex(text_va + k * 4), "word": f"0x{words[k]:08x}"}
                               for k in range(start, end)]
                })
                break
    return {
        "text_section": {"vm_address": hex(text_va), "file_offset": hex(text_off),
                         "size": hex(text_size)},
        "target_slot_va": hex(target_va), "target_page": hex(target_page),
        "target_page_offset": target_off, "match_count": len(hits),
        "references": hits,
        "limitations": [
            "Finds only ADRP followed within the configured window by 64-bit unsigned-immediate LDR using the same base register.",
            "Does not follow register copies, ADD-based address formation, literal loads, indirect control-flow dataflow, or references outside __TEXT,__text.",
            "A slot reference alone does not prove a call, caller identity, queue semantics, or thread.",
            "No safe hook or game API is established."
        ]
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--slot-va", required=True, type=lambda x: int(x, 0))
    ap.add_argument("--lookahead", type=int, default=8)
    args = ap.parse_args()
    if args.lookahead < 1 or args.lookahead > 64:
        ap.error("--lookahead must be between 1 and 64")
    with zipfile.ZipFile(args.ipa) as z:
        apps = sorted({PurePosixPath(n).parts[1] for n in z.namelist()
                       if len(PurePosixPath(n).parts) >= 3 and
                       PurePosixPath(n).parts[0] == "Payload" and
                       PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = "Payload/" + apps[0] + "/"
        info = plistlib.loads(z.read(root + "Info.plist"))
        with tempfile.TemporaryFile() as f:
            with z.open(root + info["CFBundleExecutable"]) as src:
                shutil.copyfileobj(src, f, length=1024 * 1024)
            f.flush()
            with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as blob:
                mach = arm64_slice(blob)
                try:
                    result = scan(mach, args.slot_va, args.lookahead)
                    result["executable"] = info["CFBundleExecutable"]
                    print(json.dumps(result, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
