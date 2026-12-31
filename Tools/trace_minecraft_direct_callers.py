#!/usr/bin/env python3
"""Trace direct ARM64 BL callers and emit full caller-function windows.

This read-only IPA tool is intended for exact-build dispatch and lifecycle
research. It uses LC_FUNCTION_STARTS for caller boundaries and Capstone for
instruction decoding. It deliberately does not infer indirect-call targets,
Objective-C message dispatch, queue consumer threads, or hook safety.
"""
import argparse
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

try:
    from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
except ImportError:  # a-Shell may not provide a compatible Capstone wheel
    CS_ARCH_ARM64 = CS_MODE_ARM = Cs = None


def parse_address(value):
    try:
        address = int(value, 0)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("address must be an integer such as 0x10001e628") from exc
    if address < 0 or address & 3:
        raise argparse.ArgumentTypeError("address must be non-negative and 4-byte aligned")
    return address



def containing_function(address, starts, text_end):
    index = bisect.bisect_right(starts, address) - 1
    if index < 0:
        return None
    start = starts[index]
    end = starts[index + 1] if index + 1 < len(starts) else text_end
    if not start <= address < end:
        return None
    return start, end


def disassemble_function(mach, text_va, text_off, text_end, start, end, capstone, maximum):
    bounded_end = min(end, start + maximum * 4, text_end)
    file_offset = text_off + (start - text_va)
    code = bytes(mach[file_offset:file_offset + (bounded_end - start)])
    rows = []
    if capstone is not None:
        for insn in capstone.disasm(code, start):
            try:
                reads, writes = insn.regs_access()
                read_names = [insn.reg_name(reg) for reg in reads]
                write_names = [insn.reg_name(reg) for reg in writes]
            except Exception:
                read_names, write_names = [], []
            rows.append({
                "va": hex(insn.address),
                "bytes": insn.bytes.hex(),
                "mnemonic": insn.mnemonic,
                "operands": insn.op_str,
                "registers_read": read_names,
                "registers_written": write_names,
            })
    else:
        # Dependency-free fallback: raw words plus the project partial decoder.
        for offset in range(0, len(code) - (len(code) % 4), 4):
            pc = start + offset
            word = struct.unpack_from("<I", code, offset)[0]
            asm = decode(word, pc)
            mnemonic, _, operands = asm.partition(" ")
            rows.append({
                "va": hex(pc),
                "bytes": code[offset:offset + 4].hex(),
                "mnemonic": mnemonic,
                "operands": operands,
                "registers_read": [],
                "registers_written": [],
                "decode_backend": "project_partial_decoder",
            })
    return {
        "function_start": hex(start),
        "function_end_exclusive": hex(end),
        "emitted_end_exclusive": hex(bounded_end),
        "truncated_by_instruction_cap": bounded_end < end,
        "instructions": rows,
    }


def inspect(mach, targets, maximum_instructions, maximum_callers):
    text_va, text_off, text_size = text_section(mach)
    text_end = text_va + text_size
    starts_info = macho_function_starts(mach)
    starts = sorted(set(starts_info.get("starts", [])))
    if not starts:
        raise ValueError("LC_FUNCTION_STARTS contains no function starts")

    disassembler = Cs(CS_ARCH_ARM64, CS_MODE_ARM) if Cs is not None else None
    if disassembler is not None:
        disassembler.detail = True
    callers = {}
    target_results = {target: [] for target in targets}

    for offset in range(0, text_size, 4):
        pc = text_va + offset
        word = struct.unpack_from("<I", mach, text_off + offset)[0]
        # ARM64 BL immediate: opcode 100101 in bits 31..26.
        if (word & 0xFC000000) != 0x94000000:
            continue
        immediate = word & 0x03FFFFFF
        if immediate & (1 << 25):
            immediate -= 1 << 26
        destination = pc + (immediate << 2)
        if destination not in target_results:
            continue
        owner = containing_function(pc, starts, text_end)
        if owner is None:
            continue
        function_start, function_end = owner
        target_results[destination].append({
            "callsite_va": hex(pc),
            "caller_function_start": hex(function_start),
            "caller_function_end_exclusive": hex(function_end),
            "instruction_word": f"0x{word:08x}",
        })
        callers.setdefault(function_start, {
            "start": function_start,
            "end": function_end,
            "calls": [],
        })["calls"].append({
            "callsite_va": hex(pc),
            "target_va": hex(destination),
        })

    emitted_callers = []
    for function_start in sorted(callers):
        caller = callers[function_start]
        if len(emitted_callers) >= maximum_callers:
            break
        body = disassemble_function(
            mach, text_va, text_off, text_end, caller["start"], caller["end"],
            disassembler, maximum_instructions
        )
        body["calls_to_requested_targets"] = caller["calls"]
        emitted_callers.append(body)

    results = []
    for target in targets:
        calls = target_results[target]
        results.append({
            "target_va": hex(target),
            "match_count": len(calls),
            "callsites": calls,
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
        "requested_targets": results,
        "decoder_backend": "capstone" if disassembler is not None else "project_partial_decoder",
        "register_dataflow_available": disassembler is not None,
        "caller_function_count": len(callers),
        "emitted_caller_function_count": len(emitted_callers),
        "caller_functions": emitted_callers,
        "limitations": [
            "Only direct BL-immediate callsites in __TEXT,__text are found.",
            "BLR, BR, Objective-C objc_msgSend, vtable calls, tail calls, and data references are not resolved.",
            "LC_FUNCTION_STARTS supplies function boundaries, not a recovered control-flow graph.",
            "Register read/write annotations are instruction-local, not interprocedural dataflow.",
            "When Capstone is unavailable, the project partial decoder is used; raw instruction bytes remain authoritative and register annotations are empty.",
            "A direct callsite does not prove runtime reachability, thread affinity, callback ordering, object lifetime, or reversibility.",
            "No hook or game API is established by this report.",
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    parser.add_argument("--target-va", action="append", type=parse_address,
                        help="target VA; repeat for multiple functions/stubs")
    parser.add_argument("--summary-only", action="store_true",
                        help="print compact target/caller summary instead of full JSON")
    parser.add_argument("--max-instructions", type=int, default=1024)
    parser.add_argument("--max-callers", type=int, default=128)
    args = parser.parse_args()
    if not args.target_va:
        args.target_va = [0x10001ce54, 0x10001e628, 0x100022418, 0x100023a7c]
    if not 1 <= args.max_instructions <= 16384:
        raise ValueError("--max-instructions must be 1..16384")
    if not 1 <= args.max_callers <= 4096:
        raise ValueError("--max-callers must be 1..4096")

    with zipfile.ZipFile(args.ipa) as archive:
        apps = sorted({
            PurePosixPath(name).parts[1]
            for name in archive.namelist()
            if len(PurePosixPath(name).parts) >= 3
            and PurePosixPath(name).parts[0] == "Payload"
            and PurePosixPath(name).parts[1].endswith(".app")
        })
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = f"Payload/{apps[0]}/"
        info = plistlib.loads(archive.read(root + "Info.plist"))
        with tempfile.TemporaryFile() as temporary:
            with archive.open(root + info["CFBundleExecutable"]) as source:
                shutil.copyfileobj(source, temporary, length=1024 * 1024)
            temporary.flush()
            with mmap.mmap(temporary.fileno(), 0, access=mmap.ACCESS_READ) as blob:
                mach = arm64_slice(blob)
                try:
                    report = inspect(
                        mach, sorted(set(args.target_va)),
                        args.max_instructions, args.max_callers
                    )
                    report["executable"] = info["CFBundleExecutable"]
                    if args.summary_only:
                        print("TARGETS")
                        for item in report["requested_targets"]:
                            print(item["target_va"], "matches=" + str(item["match_count"]))
                            groups = {}
                            for call in item["callsites"]:
                                owner = call["caller_function_start"]
                                groups[owner] = groups.get(owner, 0) + 1
                            ranked = sorted(groups.items(), key=lambda pair: (-pair[1], int(pair[0], 16)))
                            print("CALLER_GROUPS", item["target_va"], "unique_functions=" + str(len(groups)))
                            for owner, count in ranked[:24]:
                                print("CALLER", owner, "calls=" + str(count))
                        text_va, text_off, text_size = text_section(mach)
                        text_end = text_va + text_size
                        starts_info = macho_function_starts(mach)
                        starts = sorted(set(starts_info.get("starts", [])))
                        for target in (0x10001ce54, 0x10001e628, 0x100022418, 0x100023a7c):
                            owner = containing_function(target, starts, text_end)
                            if owner is None:
                                print("FUNCTION", hex(target), "NOT_FOUND")
                                continue
                            begin, end = owner
                            cap = 160 if target in (0x100022418, 0x100023a7c) else 1024
                            body = disassemble_function(mach, text_va, text_off, text_end,
                                                        begin, end, None, cap)
                            print("FUNCTION", hex(begin), "TARGET", hex(target),
                                  "END", body["function_end_exclusive"],
                                  "TRUNCATED", body["truncated_by_instruction_cap"])
                            rows = body["instructions"]
                            branch_indexes = [i for i, row in enumerate(rows)
                                              if row["mnemonic"] in ("bl", "blr", "br")]
                            for index in branch_indexes:
                                lo, hi = max(0, index - 3), min(len(rows), index + 4)
                                print("BRANCH_CONTEXT")
                                for row in rows[lo:hi]:
                                    print(row["va"], row["mnemonic"], row["operands"])
                        # Prioritize caller functions shared by the two queue-related
                        # producer targets, then print only local callsite windows.
                        target_groups = {}
                        for item in report["requested_targets"]:
                            target_groups[item["target_va"]] = {
                                call["caller_function_start"] for call in item["callsites"]
                            }
                        producer_targets = ("0x100022418", "0x100023a7c")
                        producer_groups = [target_groups[key] for key in producer_targets
                                           if key in target_groups]
                        shared = set.intersection(*producer_groups) if len(producer_groups) == 2 else set()
                        shared_ranked = sorted(
                            shared,
                            key=lambda owner: (
                                -sum(1 for item in report["requested_targets"]
                                     for call in item["callsites"]
                                     if call["caller_function_start"] == owner),
                                int(owner, 16)
                            )
                        )
                        print("SHARED_CALLER_FUNCTIONS", len(shared))
                        for owner in shared_ranked[:12]:
                            body = next((item for item in report["caller_functions"]
                                         if item["function_start"] == owner), None)
                            if body is None:
                                continue
                            print("SHARED_FUNCTION", owner,
                                  "END", body["function_end_exclusive"])
                            rows = body["instructions"]
                            wanted = {
                                int(call["callsite_va"], 16)
                                for item in report["requested_targets"]
                                for call in item["callsites"]
                                if call["caller_function_start"] == owner
                            }
                            for index, row in enumerate(rows):
                                if int(row["va"], 16) not in wanted:
                                    continue
                                print("CALLSITE_WINDOW")
                                for context in rows[max(0, index - 6):min(len(rows), index + 7)]:
                                    print(context["va"], context["mnemonic"], context["operands"])
                        print("CALLER_FUNCTIONS", report["caller_function_count"],
                              "EMITTED", report["emitted_caller_function_count"],
                              "DECODER", report["decoder_backend"])
                    else:
                        print(json.dumps(report, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
