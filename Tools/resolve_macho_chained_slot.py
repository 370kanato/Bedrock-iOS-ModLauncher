#!/usr/bin/env python3
"""Resolve the chained-fixup entry that actually covers a requested Mach-O VA.

Supports arm64 thin/fat Mach-O and DYLD_CHAINED_PTR_64 (pointer_format 2).
This is a read-only diagnostic; it does not apply dyld slides or authenticate
runtime pointers. It reports the import-table entry only after walking the
page chain and finding the requested slot.
"""
import argparse
import json
import mmap
import plistlib
import shutil
import struct
import tempfile
import zipfile
import zlib
from pathlib import PurePosixPath

from disassemble_minecraft_lifecycle import arm64_slice

LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0xC
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LOAD_UPWARD_DYLIB = 0x80000023
LC_DYLD_CHAINED_FIXUPS = 0x80000034
START_NONE = 0xFFFF
START_MULTI = 0x8000
START_LAST = 0x8000


def cstr(buf, off):
    if off < 0 or off >= len(buf):
        return ""
    end = buf.find(bytes([0]), off)
    if end < 0:
        end = len(buf)
    return bytes(buf[off:end]).decode("utf-8", "replace")


def checked_unpack(fmt, buf, off, label):
    size = struct.calcsize(fmt)
    if off < 0 or off + size > len(buf):
        raise ValueError(f"{label} exceeds input bounds")
    return struct.unpack_from(fmt, buf, off)


def parse_macho(mach):
    magic, _, _, _, ncmds, sizeofcmds, _, _ = checked_unpack("<IiiIIIII", mach, 0, "Mach-O header")
    if magic != 0xFEEDFACF:
        raise ValueError(f"expected 64-bit Mach-O, got {magic:#x}")
    if ncmds > 100000 or 32 + sizeofcmds > len(mach):
        raise ValueError("invalid load-command bounds")
    segments, dylibs, fixups = [], [], None
    p = 32
    for _ in range(ncmds):
        cmd, cmdsize = checked_unpack("<II", mach, p, "load command")
        if cmdsize < 8 or p + cmdsize > 32 + sizeofcmds:
            raise ValueError("invalid load-command size")
        if cmd == LC_SEGMENT_64:
            rawname = bytes(mach[p+8:p+24]).split(bytes([0]), 1)[0]
            vmaddr, vmsize, fileoff, filesize = checked_unpack("<QQQQ", mach, p+24, "segment")
            segments.append({"name": rawname.decode("ascii", "replace"), "vmaddr": vmaddr,
                             "vmsize": vmsize, "fileoff": fileoff, "filesize": filesize})
        elif cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LOAD_UPWARD_DYLIB):
            nameoff = checked_unpack("<I", mach, p+8, "dylib name offset")[0]
            dylibs.append({"ordinal": len(dylibs)+1, "command": cmd,
                           "name": cstr(mach[p:p+cmdsize], nameoff)})
        elif cmd == LC_DYLD_CHAINED_FIXUPS:
            dataoff, datasize = checked_unpack("<II", mach, p+8, "fixups command")
            if dataoff + datasize > len(mach):
                raise ValueError("chained-fixups payload exceeds Mach-O bounds")
            fixups = bytes(mach[dataoff:dataoff+datasize])
        p += cmdsize
    if fixups is None:
        raise ValueError("LC_DYLD_CHAINED_FIXUPS not found")
    return segments, dylibs, fixups


def decode_import(data, ordinal, imports_off, count, fmt, symbols):
    stride = {1: 4, 2: 8, 3: 16}.get(fmt)
    if stride is None or ordinal < 0 or ordinal >= count:
        raise ValueError("invalid chained import ordinal/format")
    off = imports_off + ordinal * stride
    if off + stride > len(data):
        raise ValueError("import entry exceeds fixups payload")
    if fmt in (1, 2):
        raw = struct.unpack_from("<I", data, off)[0]
        libord, weak, nameoff = raw & 0xff, (raw >> 8) & 1, raw >> 9
        addend = struct.unpack_from("<i", data, off+4)[0] if fmt == 2 else 0
    else:
        raw = struct.unpack_from("<Q", data, off)[0]
        libord, weak, nameoff = raw & 0xffff, (raw >> 16) & 1, raw >> 32
        addend = struct.unpack_from("<q", data, off+8)[0]
    return {"ordinal": ordinal, "library_ordinal": libord, "weak_import": bool(weak),
            "symbol_name": cstr(symbols, nameoff), "addend": addend,
            "library": "self" if libord == 0 else "special/unknown" if libord & 0x8000 else None,
            "raw_import_word": hex(raw)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--segment-name", required=True)
    ap.add_argument("--slot-va", type=lambda x: int(x, 0), required=True)
    args = ap.parse_args()
    with zipfile.ZipFile(args.ipa) as z:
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
                mach = arm64_slice(blob)
                try:
                    segments, dylibs, data = parse_macho(mach)
                    version, starts_off, imports_off, symbols_off, count, fmt, symfmt = checked_unpack(
                        "<7I", data, 0, "chained-fixups header")
                    if version != 0:
                        raise ValueError(f"unsupported chained-fixups version {version}")
                    if symfmt == 0:
                        symbols = data[symbols_off:]
                    elif symfmt == 1:
                        symbols = zlib.decompress(data[symbols_off:])
                    else:
                        raise ValueError(f"unsupported symbols format {symfmt}")
                    segcount = checked_unpack("<I", data, starts_off, "starts-in-image")[0]
                    if segcount > len(segments) + 32:
                        raise ValueError("implausible starts segment count")
                    offsets = [checked_unpack("<I", data, starts_off+4+i*4, "segment starts offset")[0]
                               for i in range(segcount)]
                    matches = [s for s in segments if s["name"] == args.segment_name and
                               s["vmaddr"] <= args.slot_va < s["vmaddr"]+s["vmsize"]]
                    if len(matches) != 1:
                        raise ValueError("requested VA does not map to exactly one named segment")
                    seg = matches[0]
                    seg_index = segments.index(seg)
                    if seg_index >= len(offsets) or offsets[seg_index] == 0:
                        raise ValueError("segment has no chained starts information")
                    q = starts_off + offsets[seg_index]
                    size, page_size, ptrfmt = checked_unpack("<IHH", data, q, "starts-in-segment")
                    seg_offset = checked_unpack("<Q", data, q+8, "segment offset")[0]
                    max_valid, page_count = checked_unpack("<IH", data, q+16, "starts page metadata")
                    if size < 22 or q + size > len(data):
                        raise ValueError("invalid starts-in-segment size")
                    if ptrfmt != 2:
                        raise ValueError(f"unsupported pointer format {ptrfmt}; this resolver supports format 2")
                    if page_size == 0:
                        raise ValueError("zero page size")
                    page_index = (args.slot_va - seg["vmaddr"]) // page_size
                    if page_index >= page_count:
                        raise ValueError("slot page outside chained page table")
                    page_starts_off = q + 22
                    if 22 + page_count * 2 > size:
                        raise ValueError("page-start table exceeds starts-in-segment size")
                    page_starts = [checked_unpack("<H", data, page_starts_off+i*2, "page start")[0]
                                   for i in range(page_count)]
                    page_start = page_starts[page_index]
                    starts = []
                    if page_start == START_NONE:
                        raise ValueError("requested page has no chained pointers")
                    if page_start & START_MULTI:
                        overflow_index = page_start & 0x7fff
                        overflow_base = page_starts_off + page_count*2
                        while True:
                            entry_off = overflow_base + overflow_index*2
                            if entry_off + 2 > q + size:
                                raise ValueError("multi-start list exceeds starts-in-segment size")
                            entry = checked_unpack("<H", data, entry_off, "multi-start entry")[0]
                            starts.append(entry & 0x7fff)
                            overflow_index += 1
                            if entry & START_LAST:
                                break
                            if len(starts) > 4096:
                                raise ValueError("multi-start list is unbounded")
                    else:
                        starts = [page_start]
                    page_va = seg["vmaddr"] + page_index*page_size
                    page_file = seg["fileoff"] + page_index*page_size
                    found = None
                    visited_total = 0
                    for chain_start in starts:
                        off_in_page = chain_start
                        visited = set()
                        while True:
                            if off_in_page in visited or off_in_page >= page_size:
                                raise ValueError("invalid/cyclic chain offset")
                            visited.add(off_in_page)
                            visited_total += 1
                            if visited_total > 100000:
                                raise ValueError("chain traversal limit exceeded")
                            fileoff = page_file + off_in_page
                            if fileoff + 8 > len(mach) or fileoff + 8 > seg["fileoff"] + seg["filesize"]:
                                raise ValueError("chain pointer outside file-backed segment")
                            raw = struct.unpack_from("<Q", mach, fileoff)[0]
                            bind = (raw >> 63) & 1
                            next_delta = (raw >> 51) & 0xfff
                            va = page_va + off_in_page
                            if va == args.slot_va:
                                found = {"va": hex(va), "file_offset": hex(fileoff),
                                         "raw": hex(raw), "bind": bool(bind),
                                         "next": next_delta}
                                if bind:
                                    found["import_ordinal"] = raw & 0xffffff
                                    found["pointer_addend"] = (raw >> 24) & 0xff
                                    if found["pointer_addend"] & 0x80:
                                        found["pointer_addend"] -= 0x100
                                    found["import"] = decode_import(data, found["import_ordinal"],
                                        imports_off, count, fmt, symbols)
                                break
                            if next_delta == 0:
                                break
                            off_in_page += next_delta * 4
                        if found:
                            break
                    if not found:
                        raise ValueError("requested VA was not encountered in the page's fixup chains")
                    libord = found.get("import", {}).get("library_ordinal")
                    if libord is not None and libord > 0 and not (libord & 0x8000):
                        found["import"]["library"] = next((d["name"] for d in dylibs
                            if d["ordinal"] == libord), "ordinal-not-found")
                    print(json.dumps({
                        "segment": {"name": seg["name"], "vmaddr": hex(seg["vmaddr"]),
                                    "fileoff": hex(seg["fileoff"]), "filesize": hex(seg["filesize"])},
                        "chain": {"segment_index": seg_index, "segment_offset": hex(seg_offset),
                                  "pointer_format": ptrfmt, "page_size": page_size,
                                  "page_index": page_index, "page_start": hex(page_start),
                                  "chain_starts": [hex(x) for x in starts],
                                  "visited_pointer_count": visited_total},
                        "resolved_slot": found,
                        "fixups_imports_format": fmt
                    }, indent=2))
                finally:
                    if isinstance(mach, memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
