#!/usr/bin/env python3
"""Disassemble a bounded VA range from a named Mach-O section in an IPA."""
import argparse
import json
import mmap
import plistlib
import shutil
import struct
import tempfile
import zipfile
from pathlib import PurePosixPath

from disassemble_minecraft_lifecycle import arm64_slice, decode


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--segment", default="__TEXT")
    ap.add_argument("--section", default="__stubs")
    ap.add_argument("--start-va", required=True)
    ap.add_argument("--end-va", required=True)
    ap.add_argument("--context-words", type=int, default=0)
    args = ap.parse_args()
    start, end = int(args.start_va, 0), int(args.end_va, 0)
    if start >= end or start % 4 or end % 4:
        raise ValueError("VA range must be increasing and 4-byte aligned")
    if not 0 <= args.context_words <= 256:
        raise ValueError("context-words must be 0..256")

    with zipfile.ZipFile(args.ipa) as z:
        apps = sorted({
            PurePosixPath(n).parts[1] for n in z.namelist()
            if len(PurePosixPath(n).parts) >= 3
            and PurePosixPath(n).parts[0] == "Payload"
            and PurePosixPath(n).parts[1].endswith(".app")
        })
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
                    _, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", mach, 0)
                    if ncmds > 100000 or 32 + sizeofcmds > len(mach):
                        raise ValueError("invalid Mach-O load-command bounds")
                    found = None
                    p = 32
                    for _ in range(ncmds):
                        cmd, cmdsize = struct.unpack_from("<II", mach, p)
                        if cmd == 0x19:
                            nsects = struct.unpack_from("<I", mach, p + 64)[0]
                            for j in range(nsects):
                                q = p + 72 + j * 80
                                sect = bytes(mach[q:q+16]).split(bytes([0]), 1)[0].decode("ascii", "replace")
                                seg = bytes(mach[q+16:q+32]).split(bytes([0]), 1)[0].decode("ascii", "replace")
                                if seg == args.segment and sect == args.section:
                                    va, size = struct.unpack_from("<QQ", mach, q + 32)
                                    off = struct.unpack_from("<I", mach, q + 48)[0]
                                    flags = struct.unpack_from("<I", mach, q + 64)[0]
                                    found = (va, size, off, flags)
                        p += cmdsize
                    if found is None:
                        raise ValueError(f"section {args.segment},{args.section} not found")
                    va, size, off, flags = found
                    section_end = va + size
                    if start < va or end > section_end:
                        raise ValueError(f"requested range outside section: {args.segment},{args.section}={va:#x}..{section_end:#x}")
                    lo = max(start - args.context_words * 4, va)
                    hi = min(end + args.context_words * 4, section_end)
                    rows = []
                    for pc in range(lo, hi, 4):
                        word = struct.unpack_from("<I", mach, off + pc - va)[0]
                        rows.append({"va": hex(pc), "word": f"0x{word:08x}", "asm": decode(word, pc),
                                     "inside_requested_range": start <= pc < end})
                    print(json.dumps({
                        "executable": info["CFBundleExecutable"],
                        "section": {"segment": args.segment, "name": args.section,
                                    "vm_address": hex(va), "size": hex(size),
                                    "file_offset": hex(off), "flags": hex(flags)},
                        "requested_range": {"start": hex(start), "end": hex(end)},
                        "instructions": rows,
                        "limitations": [
                            "Partial ARM64 decoder; unknown words remain raw .word values.",
                            "Stub instructions and their indirect targets do not identify the ultimate symbol without symbol/bind metadata.",
                            "No function boundary, ownership, thread, or safe hook is established."
                        ]
                    }, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
