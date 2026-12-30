#!/usr/bin/env python3
"""Find direct ARM64 BL callsites targeting an exact VA in an IPA executable.

This is a bounded static cross-reference helper. It scans only __TEXT,__text
for 32-bit BL immediate instructions; it does not find indirect calls,
tail-branches, pointers, or prove function boundaries/call semantics.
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


def scan(mach, target):
    text_va, text_off, text_size = find_text_section(mach)
    matches = []
    for offset in range(0, text_size, 4):
        word = struct.unpack_from("<I", mach, text_off + offset)[0]
        if (word & 0xFC000000) != 0x94000000:
            continue
        pc = text_va + offset
        destination = pc + (sx(word & 0x03FFFFFF, 26) << 2)
        if destination == target:
            matches.append({"callsite_va": hex(pc), "instruction": f"0x{word:08x}",
                            "target_va": hex(destination), "kind": "BL immediate"})
    return {"text_section": {"vm_address": hex(text_va), "file_offset": hex(text_off),
                             "size": hex(text_size)},
            "target_va": hex(target), "match_count": len(matches),
            "callsites": matches,
            "limitations": [
                "Only direct BL immediate references inside __TEXT,__text are found.",
                "Indirect calls, tail branches, data pointers, veneers and other sections are not scanned.",
                "A callsite does not identify the caller's full function or prove runtime semantics/threading.",
                "No safe hook or game API is established."
            ]}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--target-va", required=True)
    args = ap.parse_args()
    target = int(args.target_va, 0)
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
                    result = scan(mach, target)
                    result["executable"] = info["CFBundleExecutable"]
                    print(json.dumps(result, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
