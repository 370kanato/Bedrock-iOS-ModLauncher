#!/usr/bin/env python3
"""Read-only, low-storage IPA evidence extractor for a-Shell / Python 3.

It streams the IPA member to a temporary file, memory-maps it, selects the arm64
Mach-O slice, and reports hashes, UUID, load commands, dylib dependencies, rpaths,
build-version metadata, segments/sections, and exported symbol names. It does not
infer private function semantics, layouts, or safe hook contracts.
"""
from __future__ import annotations

import hashlib
import mmap
import shutil
import tempfile
import json
import plistlib
import struct
import sys
import zipfile
from pathlib import PurePosixPath

ARM64 = 0x0100000C
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x02
LC_UUID = 0x1B
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x80000022
LC_DYLD_EXPORTS_TRIE = 0x80000033
LC_DYLD_CHAINED_FIXUPS = 0x80000034
LC_LOAD_DYLIB = 0x0C
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LOAD_UPWARD_DYLIB = 0x80000023
LC_LAZY_LOAD_DYLIB = 0x20
LC_RPATH = 0x8000001C
LC_BUILD_VERSION = 0x32


def sha(data) -> str:
    return hashlib.sha256(data).hexdigest()


def sha_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def arm64_slice(data):
    if len(data) < 4:
        raise ValueError("executable is too small")
    magic_be = struct.unpack_from(">I", data, 0)[0]
    if magic_be not in (FAT_MAGIC, FAT_MAGIC_64):
        return data
    is64 = magic_be == FAT_MAGIC_64
    nfat = struct.unpack_from(">I", data, 4)[0]
    entry_size = 32 if is64 else 20
    if nfat > 128 or 8 + nfat * entry_size > len(data):
        raise ValueError("invalid fat header")
    for i in range(nfat):
        off = 8 + i * entry_size
        if is64:
            cpu, _sub, start, size, _align, _reserved = struct.unpack_from(">IIQQII", data, off)
        else:
            cpu, _sub, start, size, _align = struct.unpack_from(">IIIII", data, off)
        if cpu == ARM64:
            if start + size > len(data):
                raise ValueError("arm64 slice exceeds executable")
            return memoryview(data)[start:start + size]
    raise ValueError("no arm64 slice found")


def extract_cstrings(data, offset: int, size: int, limit: int = 20000) -> list[str]:
    """Extract bounded NUL-terminated strings from a validated Mach-O section."""
    if offset < 0 or size < 0 or offset + size > len(data):
        raise ValueError("Objective-C metadata section exceeds Mach-O slice")
    raw = bytes(data[offset:offset + size])
    values = []
    start = 0
    while start < len(raw) and len(values) < limit:
        end = raw.find(bytes([0]), start)
        if end < 0:
            end = len(raw)
        if end > start:
            value = bytes(raw[start:end]).decode("utf-8", "replace")
            if value and len(value) <= 512:
                values.append(value)
        start = end + 1
    return values


def parse_chained_fixups_header(data, offset: int, size: int) -> dict:
    """Decode bounded chained-fixups headers; do not resolve pointer values."""
    if offset < 0 or size < 28 or offset + size > len(data):
        raise ValueError("invalid chained-fixups payload bounds")
    end = offset + size
    version, starts_off, imports_off, symbols_off, imports_count, imports_format, symbols_format = struct.unpack_from("<7I", data, offset)
    result = {
        "version": version,
        "starts_offset": starts_off,
        "imports_offset": imports_off,
        "symbols_offset": symbols_off,
        "imports_count": imports_count,
        "imports_format": imports_format,
        "symbols_format": symbols_format,
        "segments": [],
    }
    if version != 0:
        result["parse_status"] = "unsupported_fixups_version"
        return result
    starts = offset + starts_off
    if starts_off < 28 or starts + 4 > end:
        raise ValueError("invalid chained-fixups starts offset")
    seg_count = struct.unpack_from("<I", data, starts)[0]
    if seg_count > 4096 or starts + 4 + seg_count * 4 > end:
        raise ValueError("invalid chained-fixups segment count")
    for index in range(seg_count):
        rel = struct.unpack_from("<I", data, starts + 4 + index * 4)[0]
        if rel == 0:
            result["segments"].append({"index": index, "present": False})
            continue
        base = starts + rel
        if base + 22 > end:
            raise ValueError("chained-fixups segment record exceeds payload")
        record_size = struct.unpack_from("<I", data, base)[0]
        page_size, pointer_format = struct.unpack_from("<HH", data, base + 4)
        segment_offset = struct.unpack_from("<Q", data, base + 8)[0]
        max_valid_pointer = struct.unpack_from("<I", data, base + 16)[0]
        page_count = struct.unpack_from("<H", data, base + 20)[0]
        if record_size < 22 + page_count * 2 or base + record_size > end:
            raise ValueError("invalid chained-fixups segment record size")
        page_starts = list(struct.unpack_from("<" + "H" * page_count, data, base + 22)) if page_count else []
        result["segments"].append({
            "index": index,
            "present": True,
            "record_size": record_size,
            "page_size": page_size,
            "pointer_format": pointer_format,
            "segment_offset": hex(segment_offset),
            "max_valid_pointer": max_valid_pointer,
            "page_count": page_count,
            "page_starts": page_starts,
        })
    result["parse_status"] = "headers_parsed_pointer_chains_not_decoded"
    return result


def decode_chained_pointer_chains(data, fixups_offset: int, metadata: dict, segments: list[dict]) -> dict:
    """Decode bounded DYLD_CHAINED_PTR_64 words as raw evidence, never as API proof."""
    starts = fixups_offset + metadata["starts_offset"]
    segment_by_index = {i: seg for i, seg in enumerate(segments)}
    total = binds = rebases = 0
    samples, unsupported, errors = [], [], []
    objc_ranges = []
    objc_pointer_counts = {}
    objc_pointer_samples = {}
    for segment in segments:
        for section in segment.get("sections", []):
            name = section.get("name", "")
            if name.startswith("__objc") or ",__objc" in name:
                start = section.get("file_offset", 0)
                size = section.get("size", 0)
                if size and start >= 0 and start + size <= len(data):
                    objc_ranges.append((start, start + size, name))
                    objc_pointer_counts[name] = 0
                    objc_pointer_samples[name] = []
    for index, record in enumerate(metadata["segments"]):
        if not record.get("present"):
            continue
        if record["pointer_format"] != 2:
            unsupported.append({"segment_index": index, "pointer_format": record["pointer_format"]})
            continue
        seg = segment_by_index.get(index)
        if seg is None:
            errors.append({"segment_index": index, "error": "segment_load_command_missing"})
            continue
        page_size = record["page_size"]
        rel = struct.unpack_from("<I", data, starts + 4 + index * 4)[0]
        base = starts + rel
        page_count = record["page_count"]
        overflow_off = base + 22 + page_count * 2
        record_end = base + record["record_size"]
        for page_index, page_start in enumerate(record["page_starts"]):
            if page_start == 0xFFFF:
                continue
            chain_starts = []
            if page_start & 0x8000:
                overflow_index = page_start & 0x7FFF
                for _ in range(4096):
                    entry_off = overflow_off + overflow_index * 2
                    if entry_off + 2 > record_end:
                        errors.append({"segment_index": index, "page_index": page_index, "error": "multi_start_out_of_bounds"})
                        break
                    entry = struct.unpack_from("<H", data, entry_off)[0]
                    chain_starts.append(entry & 0x7FFF)
                    overflow_index += 1
                    if entry & 0x8000:
                        break
                else:
                    errors.append({"segment_index": index, "page_index": page_index, "error": "multi_start_unterminated"})
            else:
                chain_starts.append(page_start)
            for chain_start in chain_starts:
                if chain_start >= page_size or chain_start % 4:
                    errors.append({"segment_index": index, "page_index": page_index, "error": "invalid_chain_start"})
                    continue
                page_file = seg["file_offset"] + page_index * page_size
                if page_file >= seg["file_offset"] + seg["file_size"]:
                    errors.append({"segment_index": index, "page_index": page_index, "error": "page_outside_segment_file_data"})
                    continue
                cursor, visited = chain_start, set()
                for _ in range(4096):
                    if cursor in visited or cursor + 8 > page_size:
                        errors.append({"segment_index": index, "page_index": page_index, "offset_in_page": cursor, "error": "cycle_or_page_overrun"})
                        break
                    visited.add(cursor)
                    file_pos = page_file + cursor
                    if file_pos + 8 > len(data) or file_pos + 8 > seg["file_offset"] + seg["file_size"]:
                        errors.append({"segment_index": index, "page_index": page_index, "error": "pointer_out_of_file_bounds"})
                        break
                    word = struct.unpack_from("<Q", data, file_pos)[0]
                    is_bind, nxt = (word >> 63) & 1, (word >> 51) & 0xFFF
                    for range_start, range_end, section_name in objc_ranges:
                        if range_start <= file_pos and file_pos + 8 <= range_end and (file_pos - range_start) % 8 == 0:
                            objc_pointer_counts[section_name] += 1
                            if len(objc_pointer_samples[section_name]) < 512:
                                objc_pointer_samples[section_name].append({
                                    "file_offset": file_pos,
                                    "offset_in_section": file_pos - range_start,
                                    "raw_word": hex(word),
                                    "kind": "bind" if is_bind else "rebase",
                                    "ordinal": word & 0xFFFFFF if is_bind else None,
                                    "target36": word & ((1 << 36) - 1) if not is_bind else None,
                                    "high8": (word >> 36) & 0xFF if not is_bind else None,
                                })
                            break
                    total += 1
                    if is_bind:
                        binds += 1
                        item = {"kind": "bind", "ordinal": word & 0xFFFFFF, "addend8": (word >> 24) & 0xFF, "reserved": (word >> 32) & 0x7FFFF}
                    else:
                        rebases += 1
                        item = {"kind": "rebase", "target36": word & ((1 << 36) - 1), "high8": (word >> 36) & 0xFF, "reserved": (word >> 44) & 0x7F}
                    if len(samples) < 128:
                        item.update({"segment_index": index, "page_index": page_index, "offset_in_page": cursor, "raw_word": hex(word), "next": nxt})
                        samples.append(item)
                    if nxt == 0:
                        break
                    cursor += nxt * 4
                else:
                    errors.append({"segment_index": index, "page_index": page_index, "error": "chain_step_limit"})
    status = "raw_pointer_words_decoded" if not unsupported and not errors else "partially_decoded_with_limits"
    return {"decode_status": status, "pointer_count": total, "bind_count": binds, "rebase_count": rebases, "sample_limit": 128, "samples": samples, "objc_pointer_slot_counts": objc_pointer_counts, "objc_pointer_slot_samples": objc_pointer_samples, "unsupported_segments": unsupported, "errors": errors, "interpretation_limit": "Raw fields only; no runtime address or callable API is established."}

def decode_objc_class_metadata(data, segments, pointer_format=2) -> dict:
    """Resolve bounded Objective-C class metadata through validated Mach-O mappings."""
    if pointer_format != 2:
        return {"status": "unsupported_pointer_format", "classes": []}

    def va_to_file(address):
        for seg in segments:
            vm = int(seg["vm_address"], 16)
            if vm <= address < vm + seg["file_size"]:
                off = seg["file_offset"] + address - vm
                if 0 <= off < len(data):
                    return off
        return None

    def ptr_at(off):
        if off is None or off < 0 or off + 8 > len(data):
            return None
        word = struct.unpack_from("<Q", data, off)[0]
        if (word >> 63) & 1:
            return {"kind": "bind", "ordinal": word & 0xFFFFFF, "address": None}
        target = (word & ((1 << 36) - 1)) + (((word >> 36) & 0xFF) << 56)
        return {"kind": "rebase", "address": target}

    def string_at(address):
        off = va_to_file(address) if address is not None else None
        if off is None:
            return None
        end = min(len(data), off + 513)
        raw = bytes(data[off:end]).split(bytes([0]), 1)[0]
        return raw.decode("utf-8", "replace") if raw else None

    classlist = next((sec for seg in segments for sec in seg.get("sections", [])
                      if sec["name"] == "__DATA_CONST,__objc_classlist"), None)
    if not classlist:
        return {"status": "classlist_missing", "classes": []}
    start, size = classlist["file_offset"], classlist["size"]
    classes, errors = [], []
    count = min(size // 8, 4096)
    for i in range(count):
        class_ptr = ptr_at(start + i * 8)
        if not class_ptr or class_ptr["kind"] != "rebase":
            errors.append({"index": i, "error": "class_pointer_unresolved"})
            continue
        class_va = class_ptr["address"]
        class_off = va_to_file(class_va)
        if class_off is None or class_off + 40 > len(data):
            errors.append({"index": i, "error": "class_object_outside_file_backed_segment"})
            continue
        isa = ptr_at(class_off)
        superclass = ptr_at(class_off + 8)
        data_bits = ptr_at(class_off + 32)
        data_va = data_bits.get("address") if data_bits and data_bits["kind"] == "rebase" else None
        data_off = va_to_file(data_va & ~7) if data_va is not None else None
        row = {"index": i, "class_address": hex(class_va), "class_file_offset": class_off,
               "isa": isa, "superclass": superclass, "class_data": data_bits,
               "name": None, "method_list": None, "protocol_list": None, "ivar_list": None}
        if data_off is not None and data_off + 56 <= len(data):
            name_ptr = ptr_at(data_off + 24)
            methods_ptr = ptr_at(data_off + 32)
            protocols_ptr = ptr_at(data_off + 40)
            ivars_ptr = ptr_at(data_off + 48)
            name_va = name_ptr.get("address") if name_ptr and name_ptr["kind"] == "rebase" else None
            row["name"] = string_at(name_va)
            row["name_pointer"] = name_ptr
            row["method_list"] = methods_ptr
            row["protocol_list"] = protocols_ptr
            row["ivar_list"] = ivars_ptr
        else:
            errors.append({"index": i, "error": "class_ro_unresolved_or_truncated"})
        classes.append(row)
    # Decode bounded Objective-C ivar and protocol metadata.
    for row in classes:
        row["ivars"] = []
        row["protocols"] = []
        ivar_ptr = row.get("ivar_list")
        ivar_va = ivar_ptr.get("address") if ivar_ptr and ivar_ptr.get("kind") == "rebase" else None
        ivar_off = va_to_file(ivar_va) if ivar_va is not None else None
        if ivar_off is not None and ivar_off + 8 <= len(data):
            entsize, count = struct.unpack_from("<II", data, ivar_off)
            if 8 <= entsize <= 256 and count <= 4096 and ivar_off + 8 + entsize * count <= len(data):
                for j in range(count):
                    entry = ivar_off + 8 + j * entsize
                    offset_p, name_p, type_p = (ptr_at(entry + k * 8) for k in range(3))
                    offset_va = offset_p.get("address") if offset_p and offset_p.get("kind") == "rebase" else None
                    name_va = name_p.get("address") if name_p and name_p.get("kind") == "rebase" else None
                    type_va = type_p.get("address") if type_p and type_p.get("kind") == "rebase" else None
                    offset_off = va_to_file(offset_va) if offset_va is not None else None
                    offset_value = struct.unpack_from("<I", data, offset_off)[0] if offset_off is not None and offset_off + 4 <= len(data) else None
                    alignment = struct.unpack_from("<I", data, entry + 24)[0] if entsize >= 28 else None
                    size_value = struct.unpack_from("<I", data, entry + 28)[0] if entsize >= 32 else None
                    row["ivars"].append({"name": string_at(name_va), "type_encoding": string_at(type_va), "offset": offset_value, "alignment": alignment, "size": size_value})
                row["ivar_list_status"] = "decoded"
            else:
                row["ivar_list_status"] = "invalid_or_out_of_bounds"
        else:
            row["ivar_list_status"] = "absent_or_unresolved"

        protocol_ptr = row.get("protocol_list")
        protocol_va = protocol_ptr.get("address") if protocol_ptr and protocol_ptr.get("kind") == "rebase" else None
        protocol_off = va_to_file(protocol_va) if protocol_va is not None else None
        if protocol_off is not None and protocol_off + 8 <= len(data):
            protocol_count = struct.unpack_from("<Q", data, protocol_off)[0]
            if protocol_count <= 4096 and protocol_off + 8 + protocol_count * 8 <= len(data):
                for j in range(protocol_count):
                    p = ptr_at(protocol_off + 8 + j * 8)
                    pva = p.get("address") if p and p.get("kind") == "rebase" else None
                    poff = va_to_file(pva) if pva is not None else None
                    name_p = ptr_at(poff + 8) if poff is not None and poff + 16 <= len(data) else None
                    name_va = name_p.get("address") if name_p and name_p.get("kind") == "rebase" else None
                    row["protocols"].append(string_at(name_va))
                row["protocol_list_status"] = "decoded"
            else:
                row["protocol_list_status"] = "invalid_or_out_of_bounds"
        else:
            row["protocol_list_status"] = "absent_or_unresolved"

    # Decode bounded Objective-C method lists (small relative and large pointer forms).
    for row in classes:
        method_ptr = row.get("method_list")
        method_va = method_ptr.get("address") if method_ptr and method_ptr.get("kind") == "rebase" else None
        method_off = va_to_file(method_va) if method_va is not None else None
        row["methods"] = []
        if method_off is None:
            row["method_list_status"] = "absent_or_unresolved"
            continue
        if method_off + 8 > len(data):
            row["method_list_status"] = "header_truncated"
            continue
        entsize_flags, method_count = struct.unpack_from("<II", data, method_off)
        is_small = bool(entsize_flags & 0x80000000)
        entry_size = entsize_flags & 0xFFFF
        minimum = 12 if is_small else 24
        if entry_size < minimum or method_count > 8192 or method_off + 8 + entry_size * method_count > len(data):
            row["method_list_status"] = "invalid_or_out_of_bounds"
            row["method_list_header"] = {"entsize_flags": hex(entsize_flags), "entry_size": entry_size, "count": method_count}
            continue
        objc_selrefs = next((sec for seg in segments for sec in seg.get("sections", [])
                             if sec["name"] == "__DATA,__objc_selrefs"
                             or sec["name"] == "__DATA_CONST,__objc_selrefs"), None)

        def relative_target(field_va, field_off, indirect=False):
            rel = struct.unpack_from("<i", data, field_off)[0]
            target_va = field_va + rel
            indirect_flag = bool(rel & 1)
            # In this binary, selector relative targets can land inside __objc_selrefs
            # even when the low-bit marker is clear. Those entries are pointer slots,
            # not NUL-terminated selector strings.
            selref_slot = False
            if objc_selrefs is not None:
                selref_start = int(objc_selrefs["address"], 16)
                selref_end = selref_start + objc_selrefs["size"]
                selref_slot = selref_start <= (target_va & ~1) < selref_end
            use_indirection = bool(indirect and indirect_flag) or selref_slot
            slot_off = va_to_file(target_va & ~1) if use_indirection else None
            slot_word = struct.unpack_from("<Q", data, slot_off)[0] if slot_off is not None and slot_off + 8 <= len(data) else None
            if use_indirection:
                p = ptr_at(slot_off) if slot_off is not None else None
                resolved = p.get("address") if p and p.get("kind") == "rebase" else None
                return resolved, {
                    "relative_offset": rel, "field_address": hex(field_va),
                    "computed_target": hex(target_va), "indirect": True,
                    "indirect_reason": "relative_low_bit" if indirect_flag else "objc_selrefs_section",
                    "slot_file_offset": slot_off, "slot_raw_word": hex(slot_word) if slot_word is not None else None,
                    "slot_pointer": p, "resolved_address": hex(resolved) if resolved is not None else None,
                }
            return target_va, {
                "relative_offset": rel, "field_address": hex(field_va),
                "computed_target": hex(target_va), "indirect": False,
                "indirect_reason": "direct_relative_pointer",
                "slot_file_offset": None, "slot_raw_word": None,
                "slot_pointer": None, "resolved_address": hex(target_va),
            }
        for method_index in range(method_count):
            entry_off = method_off + 8 + method_index * entry_size
            entry_va = method_va + 8 + method_index * entry_size
            if is_small:
                name_va, name_debug = relative_target(entry_va, entry_off, True)
                types_va, types_debug = relative_target(entry_va + 4, entry_off + 4, False)
                imp_va, imp_debug = relative_target(entry_va + 8, entry_off + 8, False)
            else:
                name_p, types_p, imp_p = (ptr_at(entry_off + n * 8) for n in range(3))
                name_va = name_p.get("address") if name_p and name_p.get("kind") == "rebase" else None
                types_va = types_p.get("address") if types_p and types_p.get("kind") == "rebase" else None
                imp_va = imp_p.get("address") if imp_p and imp_p.get("kind") == "rebase" else None
            row["methods"].append({
                "index": method_index,
                "selector": string_at(name_va),
                "selector_address": hex(name_va) if name_va is not None else None,
                "selector_ref_slot_address": (
                    name_debug.get("computed_target")
                    if is_small and name_debug and name_debug.get("indirect_reason") == "objc_selrefs_section"
                    else None
                ),
                "type_encoding": string_at(types_va),
                "implementation_address": hex(imp_va) if imp_va is not None else None,
                "encoding": "small_relative" if is_small else "large_pointer",
                "selector_pointer_debug": name_debug if is_small else None,
                "types_pointer_debug": types_debug if is_small else None,
                "implementation_pointer_debug": imp_debug if is_small else None,
            })
        row["method_list_status"] = "decoded"
        row["method_list_header"] = {"entsize_flags": hex(entsize_flags), "entry_size": entry_size, "count": method_count, "small": is_small}

    named = [c for c in classes if c.get("name")]
    return {"status": "class_ro_names_extracted" if named else "no_class_names_resolved",
            "classlist_entries": count, "class_records": len(classes), "named_class_count": len(named),
            "errors": errors[:256], "classes": classes,
            "interpretation_limit": "Static Objective-C metadata only; method implementations, ABI, ownership, thread/lifetime safety and hook reversibility are not established."}


def parse_macho(data) -> dict:
    if len(data) < 32:
        raise ValueError("Mach-O header truncated")
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic != MH_MAGIC_64:
        raise ValueError("arm64 slice is not little-endian 64-bit Mach-O")
    _magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, _reserved = struct.unpack_from("<IiiIIIII", data, 0)
    if ncmds > 100000 or 32 + sizeofcmds > len(data):
        raise ValueError("invalid Mach-O load-command table")
    uuid = None
    symtab = None
    export_range = None
    text_range = None
    commands = []
    dylibs = []
    rpaths = []
    segments = []
    objc_metadata = []
    objc_sections = []
    chained_fixups = None
    build_version = None
    pos = 32
    for _ in range(ncmds):
        if pos + 8 > len(data):
            raise ValueError("truncated load command")
        cmd, cmdsize = struct.unpack_from("<II", data, pos)
        if cmdsize < 8 or pos + cmdsize > len(data):
            raise ValueError("invalid load-command size")
        commands.append({"cmd": hex(cmd), "size": cmdsize})
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB,
                   LC_LOAD_UPWARD_DYLIB, LC_LAZY_LOAD_DYLIB) and cmdsize >= 24:
            name_offset = struct.unpack_from("<I", data, pos + 8)[0]
            if 0 < name_offset < cmdsize:
                raw = bytes(data[pos + name_offset:pos + cmdsize])
                name = raw.split(bytes([0]), 1)[0].decode("utf-8", "replace")
                dylibs.append({"command": hex(cmd), "name": name})
        elif cmd == LC_RPATH and cmdsize >= 12:
            path_offset = struct.unpack_from("<I", data, pos + 8)[0]
            if 0 < path_offset < cmdsize:
                raw = bytes(data[pos + path_offset:pos + cmdsize])
                rpaths.append(raw.split(bytes([0]), 1)[0].decode("utf-8", "replace"))
        elif cmd == LC_BUILD_VERSION and cmdsize >= 24:
            platform, minos, sdk, ntools = struct.unpack_from("<IIII", data, pos + 8)
            build_version = {"platform": platform, "minos": minos, "sdk": sdk, "tool_count": ntools}
        if cmd == LC_UUID and cmdsize >= 24:
            uuid = bytes(data[pos + 8:pos + 24]).hex().upper()
            uuid = "-".join((uuid[:8], uuid[8:12], uuid[12:16], uuid[16:20], uuid[20:]))
        elif cmd == LC_SYMTAB and cmdsize >= 24:
            symtab = struct.unpack_from("<IIII", data, pos + 8)
        elif cmd == LC_SEGMENT_64 and cmdsize >= 72:
            segname = bytes(data[pos + 8:pos + 24]).split(bytes([0]), 1)[0].decode("ascii", "replace")
            fileoff, filesize = struct.unpack_from("<QQ", data, pos + 40)
            vmaddr, vmsize = struct.unpack_from("<QQ", data, pos + 24)
            maxprot, initprot, nsects, segflags = struct.unpack_from("<IIII", data, pos + 56)
            section_rows = []
            section_base = pos + 72
            if nsects > 10000 or 72 + nsects * 80 > cmdsize:
                raise ValueError("invalid section table in " + segname)
            for section_index in range(nsects):
                so = section_base + section_index * 80
                sectname = bytes(data[so:so + 16]).split(bytes([0]), 1)[0].decode("ascii", "replace")
                section_segname = bytes(data[so + 16:so + 32]).split(bytes([0]), 1)[0].decode("ascii", "replace")
                section_addr, section_size = struct.unpack_from("<QQ", data, so + 32)
                section_offset, section_align, section_reloff, section_nreloc, section_flags = struct.unpack_from("<IIIII", data, so + 48)
                section_row = {
                    "name": section_segname + "," + sectname,
                    "address": hex(section_addr), "size": section_size,
                    "file_offset": section_offset, "alignment": section_align,
                    "relocation_count": section_nreloc, "flags": hex(section_flags)
                }
                section_rows.append(section_row)
                if section_segname.startswith("__objc") or sectname.startswith("__objc"):
                    objc_sections.append(section_row)
                if segname in ("__TEXT", "__DATA", "__DATA_CONST") and sectname in ("__objc_classname", "__objc_methname", "__objc_methtype"):
                    strings = extract_cstrings(data, section_offset, section_size)
                    objc_metadata.append({
                        "section": section_segname + "," + sectname,
                        "string_count": len(strings),
                        "strings": strings,
                    })
            segments.append({
                "name": segname, "vm_address": hex(vmaddr), "vm_size": vmsize,
                "file_offset": fileoff, "file_size": filesize,
                "max_protection": maxprot, "initial_protection": initprot,
                "flags": hex(segflags), "sections": section_rows
            })
            if segname == "__TEXT" and fileoff + filesize <= len(data):
                text_range = (fileoff, filesize)
        elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY) and cmdsize >= 48:
            export_off, export_size = struct.unpack_from("<II", data, pos + 40)
            if export_size:
                export_range = (export_off, export_size)
        elif cmd == LC_DYLD_EXPORTS_TRIE and cmdsize >= 16:
            export_off, export_size = struct.unpack_from("<II", data, pos + 8)
            if export_size:
                export_range = (export_off, export_size)
        elif cmd == LC_DYLD_CHAINED_FIXUPS and cmdsize >= 16:
            fixups_off, fixups_size = struct.unpack_from("<II", data, pos + 8)
            if fixups_off + fixups_size > len(data):
                raise ValueError("chained-fixups payload exceeds Mach-O slice")
            chained_fixups = {
                "file_offset": fixups_off,
                "size": fixups_size,
                "metadata": parse_chained_fixups_header(data, fixups_off, fixups_size),
            }
        pos += cmdsize

    if chained_fixups:
        chained_fixups["decoded_chains"] = decode_chained_pointer_chains(
            data, chained_fixups["file_offset"], chained_fixups["metadata"], segments
        )
    objc_class_metadata = decode_objc_class_metadata(data, segments)

    # Extract a bounded instruction window for getMinecraftGame and recognize
    # only the specific ADRP/LDRSW/indexed-LDR/RET accessor pattern.
    def code_va_to_file(address):
        for seg in segments:
            vm = int(seg["vm_address"], 16)
            if vm <= address < vm + seg["file_size"]:
                off = seg["file_offset"] + address - vm
                if 0 <= off and off + 4 <= len(data):
                    return off
        return None

    code_windows = []
    for cls in objc_class_metadata.get("classes", []):
        if cls.get("name") != "minecraftpeViewControllerBase":
            continue
        for method in cls.get("methods", []):
            if method.get("selector") != "getMinecraftGame":
                continue
            impl = method.get("implementation_address")
            try:
                impl_va = int(impl, 16) if isinstance(impl, str) else int(impl)
            except (TypeError, ValueError):
                continue
            impl_off = code_va_to_file(impl_va)
            if impl_off is None:
                code_windows.append({"selector": "getMinecraftGame", "implementation_address": impl,
                                     "status": "implementation_not_in_file_backed_segment"})
                continue
            start = max(0, impl_off - 32)
            start += (impl_off - start) % 4
            end = min(len(data), impl_off + 128)
            end -= (end - start) % 4
            words = []
            for off in range(start, end, 4):
                word = struct.unpack_from("<I", data, off)[0]
                pc = impl_va + (off - impl_off)
                op = word & 0xFC000000
                branch = None
                if op in (0x14000000, 0x94000000):
                    imm26 = word & 0x03FFFFFF
                    if imm26 & (1 << 25):
                        imm26 -= 1 << 26
                    branch = {"kind": "BL" if op == 0x94000000 else "B",
                              "target": hex(pc + (imm26 << 2))}
                words.append({"address": hex(pc), "word": hex(word), "direct_branch": branch})

            decoded_accessor = None
            for i in range(len(words) - 3):
                w0, w1, w2, w3 = (int(words[i + j]["word"], 16) for j in range(4))
                pc = int(words[i]["address"], 16)
                if (w0 & 0x9F000000) != 0x90000000:
                    continue
                rd = w0 & 31
                imm21 = (((w0 >> 5) & 0x7FFFF) << 2) | ((w0 >> 29) & 3)
                if imm21 & (1 << 20):
                    imm21 -= 1 << 21
                page_va = (pc & ~0xFFF) + (imm21 << 12)
                if ((w1 & 0xFFC00000) != 0xB9800000
                        or ((w1 >> 5) & 31) != rd or (w1 & 31) != rd):
                    continue
                slot_va = page_va + (((w1 >> 10) & 0xFFF) * 4)
                slot_off = code_va_to_file(slot_va)
                slot_value = (struct.unpack_from("<i", data, slot_off)[0]
                              if slot_off is not None and slot_off + 4 <= len(data) else None)
                indexed_load = (w2 & 0xFFE00C00) == 0xF8600800
                if not (indexed_load and w3 == 0xD65F03C0):
                    continue
                rn, rm, rt = (w2 >> 5) & 31, (w2 >> 16) & 31, w2 & 31
                containing_section = None
                for seg in segments:
                    for section in seg.get("sections", []):
                        sec_va = int(section["address"], 16)
                        if sec_va <= slot_va < sec_va + section["size"]:
                            containing_section = {
                                "name": section["name"],
                                "section_offset": slot_va - sec_va,
                                "file_offset": section["file_offset"] + slot_va - sec_va,
                            }
                            break
                    if containing_section:
                        break
                decoded_accessor = {
                    "pattern": "ADRP + LDRSW unsigned-immediate + indexed LDR X + RET",
                    "ivar_offset_storage_va": hex(slot_va),
                    "ivar_offset_storage_section": containing_section,
                    "ivar_offset_storage_value_signed": slot_value,
                    "field_load_registers": {"base": "x" + str(rn), "index": "x" + str(rm), "destination": "x" + str(rt)},
                    "matches_self_plus_runtime_ivar_offset_getter": rn == 0 and rm == rd and rt == 0 and slot_value is not None,
                    "interpretation_limit": "Instruction-pattern recognition and on-disk value only; runtime relocation, symbol identity and object lifetime are not proven."
                }
                break
            code_windows.append({"selector": "getMinecraftGame", "implementation_address": hex(impl_va),
                                 "file_offset": impl_off, "window_start": hex(impl_va + start - impl_off),
                                 "window_end": hex(impl_va + end - impl_off), "instructions": words,
                                 "decoded_accessor_pattern": decoded_accessor,
                                 "interpretation_limit": "Bounded ARM64 subset only; not full disassembly or semantic proof."})

    # Find bounded ARM64 ADRP+LDR references to the getMinecraftGame
    # selector-reference slot. These are candidate selector loads only; the
    # following instructions are reported as context, not proven call sites.
    selector_reference_candidates = []
    target_selref_va = None
    for cls in objc_class_metadata.get("classes", []):
        if cls.get("name") != "minecraftpeViewControllerBase":
            continue
        for method in cls.get("methods", []):
            if method.get("selector") == "getMinecraftGame" and method.get("selector_ref_slot_address"):
                target_selref_va = int(method["selector_ref_slot_address"], 16)
                break
    text_section = next((sec for seg in segments for sec in seg.get("sections", [])
                         if sec.get("name") == "__TEXT,__text"), None)
    if target_selref_va is not None and text_section:
        text_off = text_section["file_offset"]
        text_size = text_section["size"]
        if 0 <= text_off and text_off + text_size <= len(data):
            words = text_size // 4
            for index in range(max(0, words - 1)):
                off = text_off + index * 4
                w0, w1 = struct.unpack_from("<II", data, off)
                pc = int(text_section["address"], 16) + index * 4
                # ADRP Xd, page; LDR Xt, [Xd, #imm12*8]
                if (w0 & 0x9F000000) != 0x90000000:
                    continue
                rd = w0 & 31
                imm21 = (((w0 >> 5) & 0x7FFFF) << 2) | ((w0 >> 29) & 3)
                if imm21 & (1 << 20):
                    imm21 -= 1 << 21
                page_va = (pc & ~0xFFF) + (imm21 << 12)
                if (w1 & 0xFFC00000) != 0xF9400000 or ((w1 >> 5) & 31) != rd:
                    continue
                loaded_slot_va = page_va + (((w1 >> 10) & 0xFFF) * 8)
                if loaded_slot_va != target_selref_va:
                    continue
                context = []
                for look in range(2, 10):
                    if index + look >= words:
                        break
                    word = struct.unpack_from("<I", data, text_off + (index + look) * 4)[0]
                    item = {"address": hex(pc + look * 4), "word": hex(word)}
                    if (word & 0xFC000000) == 0x94000000:
                        imm26 = word & 0x03FFFFFF
                        if imm26 & (1 << 25):
                            imm26 -= 1 << 26
                        item["direct_branch"] = {"kind": "BL", "target": hex(pc + look * 4 + (imm26 << 2))}
                    context.append(item)
                selector_reference_candidates.append({
                    "selector": "getMinecraftGame",
                    "selector_ref_slot_address": hex(target_selref_va),
                    "adrp_address": hex(pc),
                    "ldr_address": hex(pc + 4),
                    "register": "x" + str(rd),
                    "following_instruction_context": context,
                    "interpretation_limit": "ADRP+LDR identifies a candidate load of this selector-reference slot. Nearby BL instructions are not proven to dispatch this selector; register dataflow and full control-flow analysis are not performed."
                })
                if len(selector_reference_candidates) >= 256:
                    break

    # Broader fallback: collect ADRP references to the page containing the
    # selector-reference slot, then inspect a short instruction window for
    # ADD-immediate address formation or a later LDR. This intentionally
    # reports page-level candidates, not exact references or call sites.
    selector_reference_page_candidates = []
    if target_selref_va is not None and text_section:
        target_page = target_selref_va & ~0xFFF
        text_off = text_section["file_offset"]
        text_size = text_section["size"]
        if 0 <= text_off and text_off + text_size <= len(data):
            word_count = text_size // 4
            for index in range(word_count):
                off = text_off + index * 4
                w0 = struct.unpack_from("<I", data, off)[0]
                if (w0 & 0x9F000000) != 0x90000000:
                    continue
                pc = int(text_section["address"], 16) + index * 4
                reg = w0 & 31
                imm21 = (((w0 >> 5) & 0x7FFFF) << 2) | ((w0 >> 29) & 3)
                if imm21 & (1 << 20):
                    imm21 -= 1 << 21
                page_va = (pc & ~0xFFF) + (imm21 << 12)
                if page_va != target_page:
                    continue
                context = []
                derived = []
                for look in range(1, 9):
                    if index + look >= word_count:
                        break
                    word = struct.unpack_from("<I", data, text_off + (index + look) * 4)[0]
                    at = pc + look * 4
                    item = {"address": hex(at), "word": hex(word)}
                    # ADD Xd, Xn, #imm12{, LSL #12}
                    if ((word & 0xFF000000) == 0x91000000
                            and ((word >> 5) & 31) == reg):
                        imm12 = (word >> 10) & 0xFFF
                        if (word >> 22) & 1:
                            imm12 <<= 12
                        effective = page_va + imm12
                        item["add_immediate_address"] = hex(effective)
                        if effective == target_selref_va:
                            derived.append({"kind": "ADD_immediate", "instruction_address": hex(at),
                                            "effective_address": hex(effective), "register": "x" + str(word & 31)})
                    # LDR Xt, [Xn, #imm12*8]
                    if ((word & 0xFFC00000) == 0xF9400000
                            and ((word >> 5) & 31) == reg):
                        effective = page_va + (((word >> 10) & 0xFFF) * 8)
                        item["ldr_effective_address"] = hex(effective)
                        if effective == target_selref_va:
                            derived.append({"kind": "LDR_unsigned_immediate", "instruction_address": hex(at),
                                            "effective_address": hex(effective), "register": "x" + str(word & 31)})
                    if (word & 0xFC000000) == 0x94000000:
                        imm26 = word & 0x03FFFFFF
                        if imm26 & (1 << 25):
                            imm26 -= 1 << 26
                        item["direct_branch"] = {"kind": "BL", "target": hex(at + (imm26 << 2))}
                    context.append(item)
                selector_reference_page_candidates.append({
                    "selector": "getMinecraftGame",
                    "selector_ref_slot_address": hex(target_selref_va),
                    "target_page": hex(target_page),
                    "adrp_address": hex(pc),
                    "register": "x" + str(reg),
                    "derived_exact_slot_candidates": derived,
                    "following_instruction_context": context,
                    "interpretation_limit": "ADRP only identifies the page containing the selector-reference slot. Nearby address calculations are heuristic; register liveness, control flow, selector dispatch and call semantics are not proven."
                })
                if len(selector_reference_page_candidates) >= 512:
                    break

    symbols = set()
    if symtab:
        symoff, nsyms, stroff, strsize = symtab
        if nsyms > 1000000 or symoff + nsyms * 16 > len(data) or stroff + strsize > len(data):
            raise ValueError("invalid symbol table bounds")
        strings = bytes(data[stroff:stroff + strsize])
        for i in range(nsyms):
            strx, typ, sect, desc, value = struct.unpack_from("<IBBHQ", data, symoff + i * 16)
            if typ & 0x01 and (typ & 0x0E) != 0 and 0 < strx < len(strings):
                end = strings.find(bytes([0]), strx)
                if end > strx:
                    symbols.add(strings[strx:end].decode("utf-8", "replace"))

    if export_range:
        off, size = export_range
        if off + size > len(data):
            raise ValueError("export trie exceeds executable")
        trie = bytes(data[off:off + size])

        def uleb(buf: bytes, p: int):
            value = shift = 0
            while p < len(buf) and shift <= 63:
                b = buf[p]; p += 1
                value |= (b & 0x7f) << shift
                if not b & 0x80:
                    return value, p
                shift += 7
            raise ValueError("invalid ULEB128 in export trie")

        todo = [(0, "")]
        visited = set()
        while todo and len(symbols) < 100000:
            node, prefix = todo.pop()
            if node in visited or node >= len(trie):
                continue
            visited.add(node)
            terminal_size, p = uleb(trie, node)
            terminal_end = p + terminal_size
            if terminal_end > len(trie):
                raise ValueError("invalid export-trie terminal")
            if terminal_size:
                symbols.add(prefix)
            p = terminal_end
            if p >= len(trie):
                continue
            child_count = trie[p]; p += 1
            for _ in range(child_count):
                end = trie.find(bytes([0]), p)
                if end < 0:
                    raise ValueError("unterminated export-trie edge")
                edge = trie[p:end].decode("utf-8", "replace")
                child, p = uleb(trie, end + 1)
                todo.append((child, prefix + edge))

    if text_range:
        start, size = text_range
        text_hash = sha(memoryview(data)[start:start + size])
    else:
        text_hash = None
    return {
        "cputype": hex(cputype), "cpusubtype": cpusubtype,
        "filetype": filetype, "flags": hex(flags), "uuid": uuid,
        "text_segment_sha256": text_hash,
        "exported_symbol_count": len(symbols),
        "exported_symbols": sorted(symbols)[:100000],
        "load_commands": commands,
        "dylib_dependencies": dylibs,
        "rpaths": rpaths,
        "build_version": build_version,
        "segments": segments,
        "objc_metadata": objc_metadata,
        "objc_sections": objc_sections,
        "objc_class_metadata": objc_class_metadata,
        "code_windows": code_windows,
        "selector_reference_candidates": selector_reference_candidates,
        "selector_reference_page_candidates": selector_reference_page_candidates,
        "dyld_chained_fixups": chained_fixups,
    }


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: python3 inspect_minecraft_ipa.py /path/to/Minecraft.ipa", file=sys.stderr)
        return 2
    ipa_path = sys.argv[1]
    with zipfile.ZipFile(ipa_path) as archive:
        names = archive.namelist()
        apps = sorted({str(PurePosixPath(n).parts[1]) for n in names
                       if len(PurePosixPath(n).parts) >= 3
                       and PurePosixPath(n).parts[0] == "Payload"
                       and PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps) != 1:
            raise ValueError("expected exactly one Payload/*.app, found: " + repr(apps))
        app = "Payload/" + apps[0] + "/"
        plist = plistlib.loads(archive.read(app + "Info.plist"))
        executable_name = plist.get("CFBundleExecutable")
        if not executable_name:
            raise ValueError("CFBundleExecutable missing from Info.plist")
        executable_path = app + executable_name
        info = archive.getinfo(executable_path)
        with tempfile.TemporaryDirectory(prefix="bemod-ipa-") as temp_dir:
            executable_temp = temp_dir + "/minecraftpe"
            with archive.open(executable_path, "r") as source, open(executable_temp, "wb") as target:
                shutil.copyfileobj(source, target, length=1024 * 1024)
            with open(executable_temp, "rb") as stream:
                with mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as executable:
                    arm = arm64_slice(executable)
                    try:
                        report = {
                            "ipa_sha256": sha_file(ipa_path),
                            "ipa_member": executable_path,
                            "bundle_id": plist.get("CFBundleIdentifier"),
                            "bundle_version": plist.get("CFBundleShortVersionString"),
                            "bundle_build": plist.get("CFBundleVersion"),
                            "executable_size": info.file_size,
                            "executable_sha256": sha(executable),
                            "arm64_slice_size": len(arm),
                            "arm64_slice_sha256": sha(arm),
                            "mach_o": parse_macho(arm),
                            "limitations": [
                                "Exported names do not prove function semantics or callable signatures.",
                                "No private-symbol recovery, object layout, thread, lifetime, or rollback-safety proof is produced.",
                                "A matching fingerprint alone must never enable game hooks."
                            ]
                        }
                    finally:
                        if isinstance(arm, memoryview):
                            arm.release()
                    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print("inspection failed: " + str(exc), file=sys.stderr)
        raise SystemExit(1)
