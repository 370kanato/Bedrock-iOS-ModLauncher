#!/usr/bin/env python3
"""Read-only full-function ARM64 windows for selected Mach-O virtual addresses.

Uses LC_FUNCTION_STARTS to identify each containing function, then emits raw
instruction words and the project's bounded partial decode. It does not infer
C++ types, resolve indirect targets, or prove runtime semantics.
"""
import argparse
import json
import mmap
import plistlib
import re
import shutil
import struct
import tempfile
import zipfile
from pathlib import PurePosixPath

from disassemble_minecraft_lifecycle import (
    arm64_slice, decode, macho_function_starts, text_section,
)


def parse_address(value):
    try:
        address = int(value, 0)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("address must be an integer such as 0x10001e410") from exc
    if address < 0 or address & 3:
        raise argparse.ArgumentTypeError("address must be non-negative and 4-byte aligned")
    return address


def inspect_functions(mach, addresses, max_instructions):
    text_va, text_off, text_size = text_section(mach)
    text_end = text_va + text_size
    starts_info = macho_function_starts(mach)
    starts = sorted(starts_info.get("starts", []))
    results = []

    for target in addresses:
        if not text_va <= target < text_end:
            results.append({
                "target_va": hex(target),
                "status": "outside_text",
            })
            continue

        start_index = None
        for index, start in enumerate(starts):
            if start <= target:
                start_index = index
            else:
                break
        if start_index is None:
            results.append({
                "target_va": hex(target),
                "status": "no_preceding_function_start",
            })
            continue

        function_start = starts[start_index]
        function_end = starts[start_index + 1] if start_index + 1 < len(starts) else text_end
        if not function_start <= target < function_end:
            results.append({
                "target_va": hex(target),
                "status": "function_boundary_mismatch",
                "function_start": hex(function_start),
                "function_end": hex(function_end),
            })
            continue

        bounded_end = min(function_end, function_start + max_instructions * 4, text_end)
        rows = []
        direct_calls = []
        for pc in range(function_start, bounded_end, 4):
            file_offset = text_off + (pc - text_va)
            if file_offset + 4 > len(mach):
                break
            word = struct.unpack_from("<I", mach, file_offset)[0]
            asm = decode(word, pc)
            row = {"va": hex(pc), "word": f"0x{word:08x}", "asm": asm}
            if pc == target:
                row["selected_target"] = True
            rows.append(row)
            match = re.fullmatch(r"bl (0x[0-9a-fA-F]+)", asm)
            if match:
                direct_calls.append({"callsite_va": hex(pc), "target_va": match.group(1)})
        results.append({
            "target_va": hex(target),
            "status": "ok",
            "function_start": hex(function_start),
            "function_end_exclusive": hex(function_end),
            "target_is_function_start": target == function_start,
            "target_offset": hex(target - function_start),
            "truncated_by_instruction_cap": bounded_end < function_end,
            "emitted_end_exclusive": hex(bounded_end),
            "instructions": rows,
            "direct_bl_calls": direct_calls,
        })

    return {
        "text_section": {
            "vm_address": hex(text_va),
            "file_offset": hex(text_off),
            "size": hex(text_size),
        },
        "function_starts": {
            "status": starts_info.get("status"),
            "count": len(starts),
        },
        "results": results,
        "limitations": [
            "Function boundaries are based on LC_FUNCTION_STARTS, not a recovered control-flow graph.",
            "The decoder is partial; raw instruction words are authoritative when an instruction is shown as .word.",
            "Indirect BLR/BR targets are not resolved.",
            "Register reaching-definitions, C++ ABI, object ownership, and thread affinity are not inferred.",
            "A function window is static evidence only and does not establish a safe hook or callable API.",
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    parser.add_argument("--address", action="append", type=parse_address, required=True,
                        help="Target VA; repeat to inspect multiple containing functions")
    parser.add_argument("--max-instructions", type=int, default=1024)
    args = parser.parse_args()
    if not 1 <= args.max_instructions <= 8192:
        parser.error("max-instructions must be in 1..8192")

    ipa = PurePosixPath(args.ipa)
    with zipfile.ZipFile(str(ipa)) as archive:
        apps = sorted({
            PurePosixPath(name).parts[1]
            for name in archive.namelist()
            if len(PurePosixPath(name).parts) >= 3
            and PurePosixPath(name).parts[0] == "Payload"
            and PurePosixPath(name).parts[1].endswith(".app")
        })
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = "Payload/" + apps[0] + "/"
        info = plistlib.loads(archive.read(root + "Info.plist"))
        with tempfile.TemporaryFile() as temp:
            with archive.open(root + info["CFBundleExecutable"]) as source:
                shutil.copyfileobj(source, temp, length=1024 * 1024)
            temp.flush()
            with mmap.mmap(temp.fileno(), 0, access=mmap.ACCESS_READ) as blob:
                mach = arm64_slice(blob)
                try:
                    report = inspect_functions(mach, sorted(set(args.address)),
                                               args.max_instructions)
                    report["ipa_executable"] = info["CFBundleExecutable"]
                    report["requested_addresses"] = [hex(x) for x in sorted(set(args.address))]
                    print(json.dumps(report, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
