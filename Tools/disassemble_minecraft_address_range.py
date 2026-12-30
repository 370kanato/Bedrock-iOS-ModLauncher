#!/usr/bin/env python3
"""Disassemble a bounded VA window from the arm64 executable inside an IPA.

This is a read-only helper. It reuses the partial decoder from
Tools/disassemble_minecraft_lifecycle.py and does not scan the whole __text
section or infer function boundaries.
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

from disassemble_minecraft_lifecycle import arm64_slice, text_section, decode


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--start-va", default="0x10001e3e0")
    ap.add_argument("--end-va", default="0x10001e640")
    ap.add_argument("--context-words", type=int, default=0)
    args = ap.parse_args()

    start = int(args.start_va, 0)
    end = int(args.end_va, 0)
    if start >= end or start % 4 or end % 4:
        raise ValueError("VA range must be increasing and 4-byte aligned")
    if not 0 <= args.context_words <= 256:
        raise ValueError("context-words must be 0..256")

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
                    text_va, text_off, text_size = text_section(mach)
                    text_end = text_va + text_size
                    actual_start = max(start - args.context_words * 4, text_va)
                    actual_end = min(end + args.context_words * 4, text_end)
                    if start < text_va or end > text_end:
                        raise ValueError(
                            f"requested range outside __text: "
                            f"__text={text_va:#x}..{text_end:#x}"
                        )
                    rows = []
                    for va in range(actual_start, actual_end, 4):
                        off = text_off + (va - text_va)
                        if off < 0 or off + 4 > len(mach):
                            raise ValueError(f"mapped offset outside Mach-O: {off:#x}")
                        word = struct.unpack_from("<I", mach, off)[0]
                        rows.append({
                            "va": hex(va),
                            "word": f"0x{word:08x}",
                            "asm": decode(word, va),
                            "inside_requested_range": start <= va < end,
                        })
                    print(json.dumps({
                        "ipa_executable": info["CFBundleExecutable"],
                        "text_section": {
                            "vm_address": hex(text_va),
                            "file_offset": text_off,
                            "size": text_size,
                        },
                        "requested_range": {"start": hex(start), "end": hex(end)},
                        "instructions": rows,
                        "limitations": [
                            "Partial ARM64 decoder; unknown words remain raw .word values.",
                            "This output does not recover CFG or function boundaries.",
                            "Indirect-call targets, register liveness, ABI, ownership, "
                            "threading and runtime lifecycle are not inferred.",
                            "No safe hook or callable game API is established by this output."
                        ],
                    }, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
