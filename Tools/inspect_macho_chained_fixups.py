#!/usr/bin/env python3
"""Inspect LC_DYLD_CHAINED_FIXUPS and resolve a chained-pointer bind ordinal."""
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


def cstr(buf, off):
    if off < 0 or off >= len(buf):
        return ""
    end = buf.find(bytes([0]), off)
    if end < 0:
        end = len(buf)
    return bytes(buf[off:end]).decode("utf-8", "replace")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--ordinal", type=lambda x: int(x, 0), required=True)
    ap.add_argument("--segment-name", default="__DATA_CONST")
    ap.add_argument("--slot-va", type=lambda x: int(x, 0), default=0x111996960)
    args = ap.parse_args()

    with zipfile.ZipFile(args.ipa) as z:
        apps = sorted({PurePosixPath(n).parts[1] for n in z.namelist()
                       if len(PurePosixPath(n).parts) >= 3
                       and PurePosixPath(n).parts[0] == "Payload"
                       and PurePosixPath(n).parts[1].endswith(".app")})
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
                    magic = struct.unpack_from("<I", mach, 0)[0]
                    if magic != 0xFEEDFACF:
                        raise ValueError(f"unexpected thin Mach-O magic {magic:#x}")
                    ncmds, sizeofcmds = struct.unpack_from("<II", mach, 16)
                    p, fix = 32, None
                    segs = []
                    for _ in range(ncmds):
                        cmd, cmdsize = struct.unpack_from("<II", mach, p)
                        if cmd == 0x19:
                            name = bytes(mach[p+8:p+24]).split(bytes([0]),1)[0].decode("ascii","replace")
                            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", mach, p+24)
                            segs.append({"name":name,"vmaddr":vmaddr,"vmsize":vmsize})
                        elif cmd == 0x80000034:
                            dataoff, datasize = struct.unpack_from("<II", mach, p+8)
                            fix = (dataoff, datasize)
                        p += cmdsize
                    if fix is None:
                        raise ValueError("LC_DYLD_CHAINED_FIXUPS not found")
                    dataoff, datasize = fix
                    if dataoff + datasize > len(mach) or datasize < 28:
                        raise ValueError("invalid chained-fixups payload bounds")
                    data = mach[dataoff:dataoff+datasize]
                    version, starts_off, imports_off, symbols_off, count, fmt, symfmt = struct.unpack_from("<7I", data, 0)
                    if symfmt == 0:
                        symbols = data[symbols_off:]
                    elif symfmt == 1:
                        symbols = zlib.decompress(data[symbols_off:])
                    else:
                        raise ValueError(f"unsupported symbols_format {symfmt}")
                    imports = []
                    if fmt not in (1,2,3):
                        raise ValueError(f"unsupported imports_format {fmt}")
                    stride = {1:4,2:8,3:16}[fmt]
                    if imports_off + count*stride > len(data):
                        raise ValueError("imports table exceeds payload")
                    if args.ordinal >= count:
                        selected = None
                    else:
                        q = imports_off + args.ordinal*stride
                        if fmt in (1,2):
                            raw = struct.unpack_from("<I", data, q)[0]
                            libord = raw & 0xff
                            weak = (raw >> 8) & 1
                            nameoff = raw >> 9
                            addend = struct.unpack_from("<i", data, q+4)[0] if fmt == 2 else 0
                        else:
                            raw = struct.unpack_from("<Q", data, q)[0]
                            libord = raw & 0xffff
                            weak = (raw >> 16) & 1
                            nameoff = raw >> 32
                            addend = struct.unpack_from("<q", data, q+8)[0]
                        selected = {"ordinal":args.ordinal,"library_ordinal":libord,
                                    "weak_import":bool(weak),"symbol_name":cstr(symbols,nameoff),
                                    "addend":addend,"raw_import_word":hex(raw)}
                    starts = {"segment_count":None,"segments":[]}
                    if starts_off + 4 <= len(data):
                        segcount = struct.unpack_from("<I", data, starts_off)[0]
                        starts["segment_count"] = segcount
                        if segcount <= len(segs) + 32 and starts_off + 4 + segcount*4 <= len(data):
                            for i in range(segcount):
                                rel = struct.unpack_from("<I", data, starts_off+4+i*4)[0]
                                if rel == 0:
                                    continue
                                q = starts_off + rel
                                size, page_size, ptrfmt = struct.unpack_from("<IHH", data, q)
                                seg_off = struct.unpack_from("<Q", data, q+8)[0]
                                max_valid, page_count = struct.unpack_from("<IH", data, q+16)
                                seg_name = segs[i]["name"] if i < len(segs) else None
                                entry={"index":i,"segment_name":seg_name,"pointer_format":ptrfmt,
                                       "page_size":page_size,"segment_offset":hex(seg_off),
                                       "max_valid_pointer":hex(max_valid),"page_count":page_count}
                                starts["segments"].append(entry)
                    slot_segment = next((s for s in segs if s["name"] == args.segment_name
                                         and s["vmaddr"] <= args.slot_va < s["vmaddr"]+s["vmsize"]),None)
                    print(json.dumps({
                        "fixups_header":{"version":version,"starts_offset":hex(starts_off),
                                         "imports_offset":hex(imports_off),"symbols_offset":hex(symbols_off),
                                         "imports_count":count,"imports_format":fmt,"symbols_format":symfmt},
                        "requested_import":selected,
                        "starts_in_image":starts,
                        "slot_segment_match":slot_segment,
                        "interpretation_note":"Import ordinal is meaningful only after confirming the slot's chained pointer format and that this encoded word belongs to that chain. Library ordinal maps to the Mach-O dylib load commands."
                    },indent=2))
                finally:
                    if isinstance(mach,memoryview):
                        mach.release()


if __name__ == "__main__":
    main()
