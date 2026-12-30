#!/usr/bin/env python3
"""Find ARM64 references to Objective-C ivar offset storage globals.

Scans __TEXT,__text for ADRP followed by LDRSW using the same page register.
This targets the signed 32-bit ivar-offset globals emitted by the Objective-C
runtime. It reports raw words and bounded context only; it is not symbolic
execution and does not prove complete reference coverage or runtime semantics.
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

from disassemble_minecraft_lifecycle import arm64_slice


def text_section(m):
    magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", m, 0)
    if magic != 0xFEEDFACF or ncmds > 100000 or 32 + sizeofcmds > len(m):
        raise ValueError("invalid Mach-O header/load-command bounds")
    p = 32
    for _ in range(ncmds):
        if p + 8 > 32 + sizeofcmds:
            raise ValueError("truncated load command")
        cmd, size = struct.unpack_from("<II", m, p)
        if size < 8 or p + size > 32 + sizeofcmds:
            raise ValueError("invalid load command size")
        if cmd == 0x19:
            nsects = struct.unpack_from("<I", m, p + 64)[0]
            if 72 + nsects * 80 > size:
                raise ValueError("section table exceeds segment command")
            for j in range(nsects):
                q = p + 72 + j * 80
                sect = bytes(m[q:q+16]).split(bytes([0]), 1)[0]
                seg = bytes(m[q+16:q+32]).split(bytes([0]), 1)[0]
                if seg == b"__TEXT" and sect == b"__text":
                    va, length = struct.unpack_from("<QQ", m, q + 32)
                    off = struct.unpack_from("<I", m, q + 48)[0]
                    if off + length > len(m) or length % 4:
                        raise ValueError("invalid __text range")
                    return va, off, length
        p += size
    raise ValueError("__TEXT,__text not found")


def sx(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def adrp(word, pc):
    if (word & 0x9F000000) != 0x90000000:
        return None
    imm = (((word >> 5) & 0x7ffff) << 2) | ((word >> 29) & 3)
    return ((pc & ~0xfff) + (sx(imm, 21) << 12), word & 31)


def ldrsw(word):
    if (word & 0xFFC00000) != 0xB9800000:
        return None
    return ((word >> 5) & 31, word & 31, ((word >> 10) & 0xfff) * 4)


def writes_register(word, rn):
    # Conservative common destination-register write recognizer.
    if (word & 0x9F000000) in (0x90000000, 0x10000000):
        return (word & 31) == rn
    if (word & 0x1F000000) == 0x11000000 or (word & 0x7F200000) == 0x0B000000:
        return (word & 31) == rn
    if (word & 0xFFE0FFE0) == 0xAA0003E0:
        return (word & 31) == rn
    if (word & 0x3B000000) == 0x39000000 and ((word >> 22) & 3) != 0:
        return (word & 31) == rn
    if (word & 0xFFC00000) == 0xB9800000:
        return (word & 31) == rn
    if (word & 0x3B200C00) == 0x38200800 and ((word >> 22) & 1):
        return (word & 31) == rn
    if (word & 0x3A000000) == 0x28000000 and ((word >> 22) & 1):
        return (word & 31) == rn or ((word >> 10) & 31) == rn
    return False


def scan(m, targets, lookahead, context):
    va, off, size = text_section(m)
    words = [struct.unpack_from("<I", m, off + i)[0] for i in range(0, size, 4)]
    results = []
    for name, target in targets:
        page, low = target & ~0xfff, target & 0xfff
        hits = []
        for i, word in enumerate(words):
            base = adrp(word, va + i * 4)
            if not base or base[0] != page:
                continue
            reg = base[1]
            for j in range(i + 1, min(len(words), i + lookahead + 1)):
                if any(writes_register(words[k], reg) for k in range(i + 1, j)):
                    break
                load = ldrsw(words[j])
                if load and load[0] == reg and load[2] == low:
                    lo, hi = max(0, i-context), min(len(words), j+context+1)
                    hits.append({
                        "adrp_va": hex(va+i*4), "adrp_word": f"0x{word:08x}",
                        "base_register": f"x{reg}",
                        "ldrsw_va": hex(va+j*4), "ldrsw_word": f"0x{words[j]:08x}",
                        "result_register": f"w{load[1]}", "target_va": hex(target),
                        "window": [{"va":hex(va+k*4),"word":f"0x{words[k]:08x}"} for k in range(lo,hi)]
                    })
                    break
        results.append({"name":name,"offset_storage_va":hex(target),"match_count":len(hits),"references":hits})
    return {"text_section":{"vm_address":hex(va),"file_offset":hex(off),"size":hex(size)},
            "targets":results,
            "limitations":[
                "Finds ADRP followed by LDRSW from the exact ivar-offset global using the same base register.",
                "Recognizes only common intervening destination writes; unrecognized instructions may cause false positives.",
                "Does not follow register copies, ADD-based addressing, literal pools, other sections, or all pointer forms.",
                "A reference proves only an address use candidate, not the semantic role of the containing function.",
                "No ownership, thread, ABI, runtime, or safe-hook contract is established."
            ]}


def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--target", action="append", required=True, help="NAME=VA; repeat for each ivar offset global")
    ap.add_argument("--lookahead", type=int, default=12)
    ap.add_argument("--context", type=int, default=8)
    a=ap.parse_args()
    if not 1 <= a.lookahead <= 64 or not 0 <= a.context <= 64:
        ap.error("lookahead must be 1..64 and context 0..64")
    targets=[]
    for item in a.target:
        if "=" not in item: ap.error("target must be NAME=VA")
        name,value=item.split("=",1)
        targets.append((name,int(value,0)))
    with zipfile.ZipFile(a.ipa) as z:
        apps=sorted({PurePosixPath(n).parts[1] for n in z.namelist()
                     if len(PurePosixPath(n).parts)>=3 and PurePosixPath(n).parts[0]=="Payload"
                     and PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps)!=1: raise ValueError("expected exactly one Payload/*.app")
        root="Payload/"+apps[0]+"/"
        info=plistlib.loads(z.read(root+"Info.plist"))
        with tempfile.TemporaryFile() as f:
            with z.open(root+info["CFBundleExecutable"]) as src:
                shutil.copyfileobj(src,f,length=1024*1024)
            f.flush()
            with mmap.mmap(f.fileno(),0,access=mmap.ACCESS_READ) as blob:
                mach=arm64_slice(blob)
                try:
                    result=scan(mach,targets,a.lookahead,a.context)
                    result["executable"]=info["CFBundleExecutable"]
                    print(json.dumps(result,indent=2))
                finally:
                    if isinstance(mach,memoryview): mach.release()


if __name__=="__main__":
    main()
