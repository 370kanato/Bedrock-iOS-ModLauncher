#!/usr/bin/env python3
"""Report Mach-O sections and the section containing a requested arm64 VA."""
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
    ap.add_argument("--va", required=True)
    args = ap.parse_args()
    target = int(args.va, 0)

    with zipfile.ZipFile(args.ipa) as z:
        apps = sorted({
            PurePosixPath(n).parts[1]
            for n in z.namelist()
            if len(PurePosixPath(n).parts) >= 3
            and PurePosixPath(n).parts[0] == "Payload"
            and PurePosixPath(n).parts[1].endswith(".app")
        })
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = "Payload/" + apps[0] + "/"
        info = plistlib.loads(z.read(root + "Info.plist"))
        executable = root + info["CFBundleExecutable"]
        with tempfile.TemporaryFile() as f:
            with z.open(executable) as src:
                shutil.copyfileobj(src, f, length=1024 * 1024)
            f.flush()
            with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as blob:
                mach = arm64_slice(blob)
                try:
                    _, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", mach, 0)
                    if ncmds > 100000 or 32 + sizeofcmds > len(mach):
                        raise ValueError("invalid Mach-O load-command bounds")
                    rows = []
                    p = 32
                    for _ in range(ncmds):
                        cmd, cmdsize = struct.unpack_from("<II", mach, p)
                        if cmd == 0x19:
                            segname = bytes(mach[p+8:p+24]).split(b"\\0", 1)[0].decode("ascii", "replace")
                            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", mach, p+24)
                            nsects = struct.unpack_from("<I", mach, p+64)[0]
                            rows.append({
                                "kind": "segment", "name": segname,
                                "vmaddr": hex(vmaddr), "vmsize": hex(vmsize),
                                "fileoff": hex(fileoff), "filesize": hex(filesize),
                                "contains_target": vmaddr <= target < vmaddr + vmsize
                            })
                            for j in range(nsects):
                                q = p + 72 + j * 80
                                sect = bytes(mach[q:q+16]).split(b"\\0", 1)[0].decode("ascii", "replace")
                                seg = bytes(mach[q+16:q+32]).split(b"\\0", 1)[0].decode("ascii", "replace")
                                addr, size = struct.unpack_from("<QQ", mach, q+32)
                                offset, align, reloff, nreloc, flags = struct.unpack_from("<IIIII", mach, q+48)
                                rows.append({
                                    "kind": "section", "segment": seg, "name": sect,
                                    "vmaddr": hex(addr), "size": hex(size),
                                    "fileoff": hex(offset), "flags": hex(flags),
                                    "contains_target": addr <= target < addr + size
                                })
                        p += cmdsize
                    print(json.dumps({
                        "executable": info["CFBundleExecutable"],
                        "target_va": hex(target),
                        "target_sections": [r for r in rows if r["kind"] == "section" and r["contains_target"]],
                        "target_segments": [r for r in rows if r["kind"] == "segment" and r["contains_target"]],
                        "all_sections": [r for r in rows if r["kind"] == "section"]
                    }, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
