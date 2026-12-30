#!/usr/bin/env python3
"""Inventory ARM64 BLR/BR sites and best-effort trace their target-register setup.

Read-only exact-IPA analysis. Uses raw ARM64 instruction words and the project's
partial decoder; no Capstone install is required. Register provenance is limited
to a deliberately small set of common instructions and is never a proof of ABI,
callee semantics, queue identity, or hook safety.
"""
import argparse
from array import array
import bisect
import json
import mmap
import plistlib
import shutil
import struct
import tempfile
import zipfile
from pathlib import PurePosixPath

from disassemble_minecraft_lifecycle import arm64_slice, decode, macho_function_starts, text_section


def branch_register(word):
    if (word & 0xFFFFFC1F) == 0xD63F0000:
        return "blr", (word >> 5) & 31
    if (word & 0xFFFFFC1F) == 0xD61F0000:
        return "br", (word >> 5) & 31
    return None


def adrp_page(word, pc):
    if (word & 0x9F000000) != 0x90000000:
        return None
    immlo = (word >> 29) & 3
    immhi = (word >> 5) & 0x7FFFF
    immediate = (immhi << 2) | immlo
    if immediate & (1 << 20):
        immediate -= 1 << 21
    return (pc & ~0xFFF) + (immediate << 12), word & 31


def add_imm64(word):
    if (word & 0xFF000000) != 0x91000000:
        return None
    immediate = (word >> 10) & 0xFFF
    if (word >> 22) & 1:
        immediate <<= 12
    return (word >> 5) & 31, word & 31, immediate


def ldr_uimm64(word):
    if (word & 0xFFC00000) != 0xF9400000:
        return None
    return (word >> 5) & 31, word & 31, ((word >> 10) & 0xFFF) * 8


def mov_register(word):
    if (word & 0xFFE0FFE0) != 0xAA0003E0:
        return None
    return (word >> 16) & 31, word & 31


def known_written_registers(word):
    page = adrp_page(word, 0)
    if page:
        return {page[1]}
    add = add_imm64(word)
    if add:
        return {add[1]}
    load = ldr_uimm64(word)
    if load:
        return {load[1]}
    move = mov_register(word)
    if move:
        return {move[1]}
    # Common 64-bit arithmetic destination classes.
    if (word & 0x7F200000) == 0x0B000000 and (word >> 31):
        return {word & 31}
    # MOVN/MOVZ/MOVK destination.
    if (word & 0x1F800000) == 0x12800000 and (word >> 31):
        return {word & 31}
    # 64-bit LDP destination pair.
    if (word & 0x3A000000) == 0x28000000 and ((word >> 22) & 1) and ((word >> 30) & 3) == 2:
        return {word & 31, (word >> 10) & 31}
    return set()


def resolved_address_value(provenance):
    """Return a best-effort absolute address for ADRP/ADD/MOV address expressions."""
    kind = provenance.get("kind")
    if kind == "adrp_page":
        return int(provenance["value"], 16)
    if kind == "add_immediate":
        base = resolved_address_value(provenance.get("base", {}))
        return None if base is None else base + int(provenance["immediate"], 16)
    if kind == "register_move":
        return resolved_address_value(provenance.get("source", {}))
    return None


def resolve_register(words, text_va, function_start_index, before_index, register, depth=0):
    """Trace a register to ADRP/ADD/LDR/MOV provenance inside one function."""
    if register == 31:
        return {"kind": "stack_or_zero_register", "register": "x31"}
    if depth > 6:
        return {"kind": "trace_depth_exceeded", "register": f"x{register}"}
    for index in range(before_index - 1, function_start_index - 1, -1):
        word = words[index]
        if register not in known_written_registers(word):
            continue
        pc = text_va + index * 4
        page = adrp_page(word, pc)
        if page and page[1] == register:
            return {"kind": "adrp_page", "register": f"x{register}", "value": hex(page[0]), "definition_va": hex(pc)}
        add = add_imm64(word)
        if add and add[1] == register:
            base_reg, _, immediate = add
            base = resolve_register(words, text_va, function_start_index, index, base_reg, depth + 1)
            return {"kind": "add_immediate", "register": f"x{register}", "base": base,
                    "immediate": hex(immediate), "definition_va": hex(pc)}
        load = ldr_uimm64(word)
        if load and load[1] == register:
            base_reg, _, offset = load
            base = resolve_register(words, text_va, function_start_index, index, base_reg, depth + 1)
            result = {"kind": "pointer_load", "register": f"x{register}", "base": base,
                      "byte_offset": hex(offset), "load_va": hex(pc)}
            resolved_base = resolved_address_value(base)
            if resolved_base is not None:
                result["candidate_slot_va"] = hex(resolved_base + offset)
            return result
        move = mov_register(word)
        if move and move[1] == register:
            source = resolve_register(words, text_va, function_start_index, index, move[0], depth + 1)
            return {"kind": "register_move", "register": f"x{register}", "source": source,
                    "definition_va": hex(pc)}
        return {"kind": "unresolved_clobber", "register": f"x{register}",
                "definition_va": hex(pc), "instruction": f"0x{word:08x}"}
    return {"kind": "no_definition_in_function_window", "register": f"x{register}"}


def inspect(mach, before, after, maximum):
    text_va, text_off, text_size = text_section(mach)
    # A packed 32-bit array avoids a Python-int object per instruction on
    # large Minecraft executables (important on the iPhone's a-Shell process).
    words = array("I")
    if words.itemsize != 4 or struct.pack("=I", 1) != b"\\x01\\x00\\x00\\x00":
        raise RuntimeError("this scanner requires a little-endian 32-bit array")
    words.frombytes(mach[text_off:text_off + text_size])
    info = macho_function_starts(mach)
    starts = sorted(set(info.get("starts", [])))
    if not starts:
        raise ValueError("LC_FUNCTION_STARTS contains no function starts")
    text_end = text_va + text_size
    results = []
    total = 0
    for index, word in enumerate(words):
        branch = branch_register(word)
        if not branch:
            continue
        pc = text_va + index * 4
        owner = bisect.bisect_right(starts, pc) - 1
        if owner < 0:
            continue
        function_start = starts[owner]
        function_end = starts[owner + 1] if owner + 1 < len(starts) else text_end
        if not function_start <= pc < function_end:
            continue
        function_index = max(0, (function_start - text_va) // 4)
        kind, target_register = branch
        start = max(function_index, index - before)
        end = min(len(words), index + after + 1, (function_end - text_va) // 4)
        context = []
        for row_index in range(start, end):
            row_pc = text_va + row_index * 4
            row_word = words[row_index]
            context.append({"va": hex(row_pc), "word": f"0x{row_word:08x}", "asm": decode(row_word, row_pc)})
        result = {
            "callsite_va": hex(pc),
            "branch_kind": kind,
            "target_register": f"x{target_register}",
            "function_start": hex(function_start),
            "function_end_exclusive": hex(function_end),
            "target_register_provenance": resolve_register(
                words, text_va, function_index, index, target_register
            ),
            "context": context,
        }
        results.append(result)
        total += 1
        if total >= maximum:
            break
    return {
        "text_section": {"vm_address": hex(text_va), "file_offset": hex(text_off), "size": hex(text_size)},
        "function_starts": {"status": info.get("status"), "count": len(starts)},
        "indirect_branch_count_emitted": len(results),
        "results": results,
        "limitations": [
            "Only BLR and BR register-indirect branches are inventoried; Objective-C dispatch, exception tables, callbacks stored outside the scanned text, and other control-flow mechanisms are not resolved.",
            "Register provenance recognizes ADRP, 64-bit ADD-immediate, 64-bit unsigned LDR, register MOV, and a few common clobber classes only.",
            "Candidate slot addresses are not dereferenced and chained fixups are not resolved by this tool; use the separate chained-slot resolver for corroboration.",
            "No complete control-flow graph, reaching-definitions proof, C++ ABI, callee semantics, object ownership, or thread affinity is inferred.",
            "A branch site or candidate pointer slot does not establish a safe hook or callable game API."
        ]
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    parser.add_argument("--before", type=int, default=32, help="instructions of context before each branch")
    parser.add_argument("--after", type=int, default=12, help="instructions of context after each branch")
    parser.add_argument("--max-results", type=int, default=20000)
    args = parser.parse_args()
    if not 0 <= args.before <= 512 or not 0 <= args.after <= 128:
        parser.error("context bounds are outside the supported range")
    if not 1 <= args.max_results <= 100000:
        parser.error("max-results must be in 1..100000")
    with zipfile.ZipFile(args.ipa) as archive:
        apps = sorted({PurePosixPath(name).parts[1] for name in archive.namelist()
                       if len(PurePosixPath(name).parts) >= 3
                       and PurePosixPath(name).parts[0] == "Payload"
                       and PurePosixPath(name).parts[1].endswith(".app")})
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = "Payload/" + apps[0] + "/"
        info = plistlib.loads(archive.read(root + "Info.plist"))
        with tempfile.TemporaryFile() as temporary:
            with archive.open(root + info["CFBundleExecutable"]) as source:
                shutil.copyfileobj(source, temporary, length=1024 * 1024)
            temporary.flush()
            with mmap.mmap(temporary.fileno(), 0, access=mmap.ACCESS_READ) as blob:
                mach = arm64_slice(blob)
                try:
                    report = inspect(mach, args.before, args.after, args.max_results)
                    report["ipa_executable"] = info["CFBundleExecutable"]
                    print(json.dumps(report, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
