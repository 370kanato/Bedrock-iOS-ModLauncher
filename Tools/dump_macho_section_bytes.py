#!/usr/bin/env python3
"""Dump raw bytes and 64-bit words from a bounded Mach-O section range in an IPA."""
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--segment", default="__DATA_CONST")
    ap.add_argument("--section", default="__got")
    ap.add_argument("--start-va", required=True)
    ap.add_argument("--end-va", required=True)
    args = ap.parse_args()
    start, end = int(args.start_va, 0), int(args.end_va, 0)
    if start >= end:
        raise ValueError("range must be increasing")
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
                                    found = (va, size, off)
                        p += cmdsize
                    if found is None:
                        raise ValueError(f"section {args.segment},{args.section} not found")
                    va, size, off = found
                    if start < va or end > va + size:
                        raise ValueError(f"range outside section: {va:#x}..{va+size:#x}")
                    raw = bytes(mach[off + start-va:off + end-va])
                    words = []
                    for i in range(0, len(raw) - 7, 8):
                        words.append({"va": hex(start+i), "value_le": hex(struct.unpack_from("<Q", raw, i)[0])})
                    print(json.dumps({
                        "section": {"segment": args.segment, "name": args.section,
                                    "vm_address": hex(va), "size": hex(size), "file_offset": hex(off)},
                        "requested_range": {"start": hex(start), "end": hex(end)},
                        "bytes_hex": raw.hex(),
                        "words_u64": words,
                        "note": "Raw file contents only; chained fixups or dyld bind metadata may be needed to resolve pointer slots."
                    }, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
