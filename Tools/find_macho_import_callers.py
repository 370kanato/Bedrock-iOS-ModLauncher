#!/usr/bin/env python3
"""Find direct callers of a named Mach-O imported function via ARM64 stubs.

Read-only and dependency-free. Resolves the symbol-stub -> indirect-symbol ->
nlist chain, scans __TEXT,__text for BL instructions targeting those stubs,
and emits bounded caller windows plus a conservative x2 (third-argument)
setup trace. It does not prove the called routine's runtime semantics or
thread identity.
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

LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x02
LC_DYSYMTAB = 0x0B
S_SYMBOL_STUBS = 0x8
INDIRECT_SYMBOL_LOCAL = 0x80000000
INDIRECT_SYMBOL_ABS = 0x40000000


def sx(value, bits):
    return value - (1 << bits) if value & (1 << (bits - 1)) else value


def parse_mach_tables(mach):
    if len(mach) < 32:
        raise ValueError("truncated Mach-O header")
    magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", mach, 0)
    if magic != 0xFEEDFACF or ncmds > 100000 or 32 + sizeofcmds > len(mach):
        raise ValueError("invalid arm64 Mach-O header/load-command bounds")
    symtab = dysymtab = None
    stubs = []
    cursor, commands_end = 32, 32 + sizeofcmds
    for _ in range(ncmds):
        if cursor + 8 > commands_end:
            raise ValueError("truncated Mach-O load command")
        cmd, cmdsize = struct.unpack_from("<II", mach, cursor)
        if cmdsize < 8 or cursor + cmdsize > commands_end:
            raise ValueError("invalid Mach-O load-command size")
        if cmd == LC_SYMTAB:
            if cmdsize < 24:
                raise ValueError("truncated LC_SYMTAB")
            symtab = struct.unpack_from("<IIII", mach, cursor + 8)
        elif cmd == LC_DYSYMTAB:
            if cmdsize < 80:
                raise ValueError("truncated LC_DYSYMTAB")
            fields = struct.unpack_from("<18I", mach, cursor + 8)
            dysymtab = {
                "indirectsymoff": fields[12],
                "nindirectsyms": fields[13],
            }
        elif cmd == LC_SEGMENT_64:
            if cmdsize < 72:
                raise ValueError("truncated LC_SEGMENT_64")
            nsects = struct.unpack_from("<I", mach, cursor + 64)[0]
            if 72 + nsects * 80 > cmdsize:
                raise ValueError("section table exceeds segment command")
            for index in range(nsects):
                off = cursor + 72 + index * 80
                sect = bytes(mach[off:off + 16]).split(b"\0", 1)[0].decode("ascii", "replace")
                seg = bytes(mach[off + 16:off + 32]).split(b"\0", 1)[0].decode("ascii", "replace")
                addr, size = struct.unpack_from("<QQ", mach, off + 32)
                fileoff = struct.unpack_from("<I", mach, off + 48)[0]
                flags = struct.unpack_from("<I", mach, off + 64)[0]
                reserved1 = struct.unpack_from("<I", mach, off + 68)[0]
                reserved2 = struct.unpack_from("<I", mach, off + 72)[0]
                if flags & 0xFF == S_SYMBOL_STUBS:
                    if reserved2 == 0 or size % reserved2:
                        raise ValueError(f"invalid symbol stub stride in {seg},{sect}")
                    stubs.append({
                        "segment": seg, "section": sect, "address": addr,
                        "size": size, "file_offset": fileoff,
                        "stride": reserved2, "indirect_start": reserved1,
                    })
        cursor += cmdsize
    if cursor != commands_end:
        raise ValueError("Mach-O load-command byte count mismatch")
    if symtab is None or dysymtab is None:
        raise ValueError("LC_SYMTAB or LC_DYSYMTAB missing")
    symoff, nsyms, stroff, strsize = symtab
    indirect_off, indirect_count = dysymtab["indirectsymoff"], dysymtab["nindirectsyms"]
    if nsyms > 1_000_000 or symoff + nsyms * 16 > len(mach):
        raise ValueError("symbol table exceeds Mach-O bounds")
    if stroff + strsize > len(mach) or indirect_off + indirect_count * 4 > len(mach):
        raise ValueError("string or indirect symbol table exceeds Mach-O bounds")
    strings = bytes(mach[stroff:stroff + strsize])
    symbols = []
    for index in range(nsyms):
        strx, n_type, _, _, _ = struct.unpack_from("<IBBHQ", mach, symoff + index * 16)
        name = ""
        if 0 < strx < len(strings):
            end = strings.find(b"\0", strx)
            if end > strx:
                name = strings[strx:end].decode("utf-8", "replace")
        symbols.append(name)
    indirect = struct.unpack_from("<" + "I" * indirect_count, mach, indirect_off) if indirect_count else ()
    return stubs, symbols, indirect


def resolve_import_stubs(mach, wanted):
    stubs, symbols, indirect = parse_mach_tables(mach)
    matches = []
    for section in stubs:
        if section["segment"] != "__TEXT" or section["file_offset"] + section["size"] > len(mach):
            continue
        count = section["size"] // section["stride"]
        for index in range(count):
            indirect_index = section["indirect_start"] + index
            if indirect_index >= len(indirect):
                raise ValueError("symbol stub references an indirect-symbol index out of bounds")
            symbol_index = indirect[indirect_index]
            if symbol_index & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS):
                continue
            if symbol_index >= len(symbols):
                raise ValueError("indirect symbol references an nlist index out of bounds")
            if symbols[symbol_index] == wanted:
                matches.append({
                    "symbol": wanted,
                    "stub_va": hex(section["address"] + index * section["stride"]),
                    "stub_file_offset": section["file_offset"] + index * section["stride"],
                    "stub_stride": section["stride"],
                    "section": section["section"],
                    "stub_index": index,
                })
    return matches


def destination_registers(word):
    # ADR/ADRP
    if (word & 0x1F000000) == 0x10000000:
        return {word & 31}
    # ADD/SUB immediate or shifted-register, 32- or 64-bit.
    if (word & 0x1F000000) == 0x11000000 or (word & 0x1F200000) == 0x0B000000:
        return {word & 31}
    # Logical shifted-register.
    if (word & 0x1F000000) == 0x0A000000:
        return {word & 31}
    # MOVN/MOVZ/MOVK.
    if (word & 0x1F800000) == 0x12800000:
        return {word & 31}
    # 64-bit loads: unsigned immediate, unscaled, and literal.
    if (word & 0xFFC00000) == 0xF9400000 or (word & 0xFFC00000) == 0xF8400000:
        return {word & 31}
    if (word & 0xFF000000) == 0x58000000:
        return {word & 31}
    # LDP 64-bit writes both Rt and Rt2.
    if (word & 0x3A000000) == 0x28000000 and ((word >> 22) & 1) and ((word >> 30) & 3) == 2:
        return {word & 31, (word >> 10) & 31}
    return set()


def trace_register(words, text_va, function_start_index, before_index, register, depth=0):
    if depth > 6 or register == 31:
        return {"status": "unresolved", "register": f"x{register}"}
    for index in range(before_index - 1, function_start_index - 1, -1):
        word = words[index]
        if register not in destination_registers(word):
            continue
        pc = text_va + index * 4
        row = {"instruction_va": hex(pc), "word": f"0x{word:08x}", "asm": decode(word, pc)}
        # ADRP Xd, imm21
        if (word & 0x9F000000) == 0x90000000:
            imm = ((word >> 5) & 0x7FFFF) << 2 | ((word >> 29) & 3)
            return {"status": "address_page", **row,
                    "address": hex((pc & ~0xFFF) + (sx(imm, 21) << 12))}
        if (word & 0x9F000000) == 0x10000000:
            imm = ((word >> 5) & 0x7FFFF) << 2 | ((word >> 29) & 3)
            return {"status": "pc_relative_address", **row,
                    "address": hex(pc + sx(imm, 21))}
        # ADD Xd, Xn, #imm12{, LSL #12}
        if (word & 0xFF000000) == 0x91000000:
            base_reg = (word >> 5) & 31
            immediate = (word >> 10) & 0xFFF
            if (word >> 22) & 1:
                immediate <<= 12
            base = trace_register(words, text_va, function_start_index, index, base_reg, depth + 1)
            result = {"status": "add_immediate", **row, "base_register": f"x{base_reg}",
                      "immediate": hex(immediate), "base_provenance": base}
            if base.get("address"):
                result["address"] = hex(int(base["address"], 16) + immediate)
            return result
        # MOV Xd, Xm (ORR Xd, XZR, Xm).
        if (word & 0xFFE0FFE0) == 0xAA0003E0:
            source = (word >> 16) & 31
            return {"status": "register_move", **row, "source_provenance":
                    trace_register(words, text_va, function_start_index, index, source, depth + 1)}
        # LDR Xt, label: identify the literal-pool address without dereferencing it.
        if (word & 0xFF000000) == 0x58000000:
            immediate = sx((word >> 5) & 0x7FFFF, 19) << 2
            return {"status": "loaded_from_literal", **row,
                    "literal_va": hex(pc + immediate)}
        # LDR Xt, [Xn, #imm12*8]: identify the exact candidate slot, not its contents.
        if (word & 0xFFC00000) == 0xF9400000:
            base_reg = (word >> 5) & 31
            displacement = ((word >> 10) & 0xFFF) * 8
            base = trace_register(words, text_va, function_start_index, index, base_reg, depth + 1)
            slot = None
            if base.get("address"):
                slot = int(base["address"], 16) + displacement
            return {"status": "loaded_from_memory_slot", **row,
                    "base_register": f"x{base_reg}", "displacement": hex(displacement),
                    "base_provenance": base, "candidate_slot_va": hex(slot) if slot is not None else None}
        # Unknown write to the tracked register: stop rather than invent provenance.
        return {"status": "unsupported_register_definition", **row}
    return {"status": "no_definition_in_function", "register": f"x{register}"}


def inspect(mach, symbol, before, after, maximum):
    text_va, text_off, text_size = text_section(mach)
    text_end = text_va + text_size
    starts_info = macho_function_starts(mach)
    starts = sorted(set(starts_info.get("starts", [])))
    if not starts:
        raise ValueError("LC_FUNCTION_STARTS contains no function starts")
    words = struct.unpack_from("<" + "I" * (text_size // 4), mach, text_off)
    stubs = resolve_import_stubs(mach, symbol)
    by_va = {int(item["stub_va"], 16): item for item in stubs}
    calls = []
    for offset, word in enumerate(words):
        if (word & 0xFC000000) != 0x94000000:
            continue
        pc = text_va + offset * 4
        target = pc + (sx(word & 0x03FFFFFF, 26) << 2)
        stub = by_va.get(target)
        if stub is None:
            continue
        owner = bisect.bisect_right(starts, pc) - 1
        if owner < 0:
            continue
        function_start = starts[owner]
        function_end = starts[owner + 1] if owner + 1 < len(starts) else text_end
        if not function_start <= pc < function_end:
            continue
        first = max(function_start, pc - before * 4)
        last = min(function_end, pc + (after + 1) * 4)
        first_index = (first - text_va) // 4
        last_index = (last - text_va) // 4
        call_index = offset
        calls.append({
            "callsite_va": hex(pc),
            "caller_start": hex(function_start),
            "caller_end_exclusive": hex(function_end),
            "stub": stub,
            "third_argument_x2_provenance": trace_register(
                words, text_va, (function_start - text_va) // 4, call_index, 2
            ),
            "instructions": [
                {"va": hex(text_va + i * 4), "word": f"0x{words[i]:08x}",
                 "asm": decode(words[i], text_va + i * 4), "is_callsite": i == call_index}
                for i in range(first_index, last_index)
            ],
        })
        if len(calls) >= maximum:
            break
    return {
        "symbol": symbol,
        "stub_count": len(stubs),
        "stubs": stubs,
        "callsite_count": len(calls),
        "callsites": calls,
        "abi_note": "On AArch64 the first three integer/pointer arguments are x0, x1, x2; x2 is the pthread_create start-routine argument. The reported x2 trace is conservative and may stop at an unsupported write or indirect memory slot.",
        "limitations": [
            "Only __TEXT symbol-stub sections and direct BL calls from __TEXT,__text are scanned.",
            "Tail branches, pointer-authenticated call paths, function pointers stored outside stubs, and calls through wrappers are not found.",
            "LC_FUNCTION_STARTS bounds are not a complete control-flow graph.",
            "A callsite and x2 value candidate do not prove the start routine's runtime thread behavior or Tick/Render safety.",
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    parser.add_argument("--symbol", default="_pthread_create")
    parser.add_argument("--before", type=int, default=24)
    parser.add_argument("--after", type=int, default=8)
    parser.add_argument("--max-callsites", type=int, default=32)
    parser.add_argument("--summary-only", action="store_true",
                        help="emit compact callsite/provenance summary without instruction windows")
    args = parser.parse_args()
    if not 1 <= args.before <= 128 or not 0 <= args.after <= 64 or not 1 <= args.max_callsites <= 256:
        parser.error("context/callsite limits are out of range")
    ipa = PurePosixPath(args.ipa)
    if not args.symbol.startswith("_") or len(args.symbol) > 256:
        parser.error("--symbol must be a Mach-O symbol name such as _pthread_create")
    with zipfile.ZipFile(str(ipa), "r") as archive:
        apps = sorted({PurePosixPath(name).parts[1] for name in archive.namelist()
                       if len(PurePosixPath(name).parts) >= 3 and
                       PurePosixPath(name).parts[0] == "Payload" and
                       PurePosixPath(name).parts[1].endswith(".app")})
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app")
        root = "Payload/" + apps[0] + "/"
        info = plistlib.loads(archive.read(root + "Info.plist"))
        executable_name = info.get("CFBundleExecutable")
        if not isinstance(executable_name, str) or not executable_name or "/" in executable_name:
            raise ValueError("unsafe CFBundleExecutable")
        with tempfile.TemporaryFile() as stream:
            with archive.open(root + executable_name) as source:
                shutil.copyfileobj(source, stream, 1024 * 1024)
            stream.flush()
            with mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as blob:
                mach = arm64_slice(blob)
                try:
                    result = inspect(mach, args.symbol, args.before, args.after,
                                     args.max_callsites)
                    if args.summary_only:
                        compact = {
                            "symbol": result["symbol"],
                            "stub_count": result["stub_count"],
                            "stubs": result["stubs"],
                            "callsite_count": result["callsite_count"],
                            "callsites": [{
                                "callsite_va": item["callsite_va"],
                                "caller_start": item["caller_start"],
                                "caller_end_exclusive": item["caller_end_exclusive"],
                                "third_argument_x2_provenance": item["third_argument_x2_provenance"],
                            } for item in result["callsites"]],
                            "abi_note": result["abi_note"],
                            "limitations": result["limitations"],
                        }
                        print(json.dumps(compact, indent=2))
                    else:
                        print(json.dumps(result, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
