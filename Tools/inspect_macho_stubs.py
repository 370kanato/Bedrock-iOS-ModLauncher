#!/usr/bin/env python3
"""Inspect ARM64 __TEXT,__stubs entries for selected Mach-O virtual addresses.

Read-only. Reports the stub instruction sequence and computed literal/ADRP
references where the shared partial decoder can identify them. It does not
claim the final imported symbol unless the referenced chained-fixup slot is
independently resolved.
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

from disassemble_minecraft_lifecycle import arm64_slice, decode


def parse_address(value):
    try:
        n = int(value, 0)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("invalid address") from exc
    if n < 0 or n & 3:
        raise argparse.ArgumentTypeError("address must be 4-byte aligned")
    return n


def find_stub_sections(m):
    """Return all Mach-O symbol-stub sections, including Objective-C stubs."""
    _, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", m, 0)
    sections = []
    p = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", m, p)
        if cmd == 0x19:
            nsects = struct.unpack_from("<I", m, p + 64)[0]
            for j in range(nsects):
                q = p + 72 + j * 80
                sect = bytes(m[q:q+16]).split(bytes([0]), 1)[0]
                seg = bytes(m[q+16:q+32]).split(bytes([0]), 1)[0]
                if seg == b"__TEXT" and sect in (b"__stubs", b"__objc_stubs"):
                    va, size = struct.unpack_from("<QQ", m, q + 32)
                    off = struct.unpack_from("<I", m, q + 48)[0]
                    stride = struct.unpack_from("<I", m, q + 72)[0]
                    if not stride or size % stride:
                        raise ValueError(
                            f"invalid {sect.decode()} reserved2/stride: stride={stride}, size={size}"
                        )
                    if off + size > len(m):
                        raise ValueError(f"{sect.decode()} exceeds Mach-O bounds")
                    sections.append({"name": sect.decode(), "va": va, "off": off,
                                     "size": size, "stride": stride})
        p += cmdsize
    if not sections:
        raise ValueError("no __TEXT symbol-stub sections found")
    return sections


def inspect(m, addresses, max_instructions):
    sections = find_stub_sections(m)
    out = []
    for target in addresses:
        section = next((x for x in sections
                        if x["va"] <= target < x["va"] + x["size"]), None)
        if section is None:
            out.append({"target_va": hex(target), "status": "outside_stub_sections"})
            continue
        va, off, size, stride = (section[k] for k in ("va", "off", "size", "stride"))
        delta = target - va
        index = delta // stride
        start = va + index * stride
        fileoff = off + index * stride
        words = []
        for i in range(min(stride // 4, max_instructions)):
            pc = start + i * 4
            word = struct.unpack_from("<I", m, fileoff + i * 4)[0]
            words.append({"va": hex(pc), "word": f"0x{word:08x}", "asm": decode(word, pc)})
        out.append({
            "target_va": hex(target), "status": "ok", "section": section["name"],
            "stub_start": hex(start), "stub_end_exclusive": hex(start + stride),
            "stub_index": index, "stride": stride, "instructions": words,
            "note": "Stub bytes are reported without inferring caller identity or runtime semantics."
        })
    return {"stub_sections": [
                {"name": x["name"], "vm_address": hex(x["va"]),
                 "size": hex(x["size"]), "file_offset": hex(x["off"]),
                 "stride": x["stride"]} for x in sections],
            "results": out,
            "limitations": ["Only __TEXT symbol-stub sections are inspected.",
                            "Chained-fixup imports are resolved separately.",
                            "Partial ARM64 decoder; raw instruction words are authoritative."]}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("ipa")
    ap.add_argument("--address", action="append", type=parse_address, required=True)
    ap.add_argument("--max-instructions", type=int, default=8)
    a = ap.parse_args()
    with zipfile.ZipFile(a.ipa) as z:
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
                m = arm64_slice(blob)
                try:
                    print(json.dumps(inspect(m, sorted(set(a.address)), a.max_instructions), indent=2))
                finally:
                    if isinstance(m, memoryview):
                        m.release()


if __name__ == "__main__":
    main()
