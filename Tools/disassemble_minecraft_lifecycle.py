#!/usr/bin/env python3
"""Bounded ARM64 disassembly aid for selected Objective-C method implementations.

Function boundaries are taken from Mach-O LC_FUNCTION_STARTS metadata when
available, with an instruction cap as a fallback. This is not a complete
control-flow disassembler or symbolic executor: indirect dispatch, data-flow,
ownership, thread affinity, and safe hook contracts require separate evidence.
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


def arm64_slice(blob):
    if blob[:4] == b"\xcf\xfa\xed\xfe":
        return blob
    if blob[:4] not in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        raise ValueError("unsupported Mach-O magic")
    is64 = blob[:4] == b"\xca\xfe\xba\xbf"
    n = struct.unpack_from(">I", blob, 4)[0]
    for i in range(n):
        off = 8 + i * (32 if is64 else 20)
        if is64:
            cpu, sub, offset, size, align, _ = struct.unpack_from(">iiQQII", blob, off)
        else:
            cpu, sub, offset, size, align = struct.unpack_from(">iiIII", blob, off)
        if cpu == 0x0100000C:
            return memoryview(blob)[offset:offset + size]
    raise ValueError("arm64 slice not found")


def text_section(m):
    _, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", m, 0)
    if ncmds > 100000 or 32 + sizeofcmds > len(m):
        raise ValueError("invalid Mach-O load-command bounds")
    p = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", m, p)
        if cmd == 0x19:
            nsects = struct.unpack_from("<I", m, p + 64)[0]
            for j in range(nsects):
                q = p + 72 + j * 80
                sect = bytes(m[q:q+16]).split(b"\0", 1)[0]
                seg = bytes(m[q+16:q+32]).split(b"\0", 1)[0]
                if seg == b"__TEXT" and sect == b"__text":
                    va, sz = struct.unpack_from("<QQ", m, q + 32)
                    off = struct.unpack_from("<I", m, q + 48)[0]
                    if off + sz > len(m):
                        raise ValueError("text section exceeds Mach-O bounds")
                    return va, off, sz
        p += size
    raise ValueError("__TEXT,__text not found")


def sx(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def decode_uleb(data, offset, end):
    value = shift = 0
    for _ in range(10):
        if offset >= end:
            break
        byte = data[offset]
        offset += 1
        if shift == 63 and (byte & 0x7e):
            raise ValueError("ULEB128 value exceeds 64 bits")
        value |= (byte & 0x7f) << shift
        if not byte & 0x80:
            return value, offset
        shift += 7
    raise ValueError("invalid or truncated ULEB128")


def macho_function_starts(m):
    """Return LC_FUNCTION_STARTS addresses using the __TEXT vmaddr as base."""
    if len(m) < 32:
        raise ValueError("truncated Mach-O header")
    magic, _, _, _, ncmds, sizeofcmds, _, _ = struct.unpack_from("<IiiIIIII", m, 0)
    if magic != 0xFEEDFACF or ncmds > 100000 or 32 + sizeofcmds > len(m):
        raise ValueError("invalid Mach-O header/load-command bounds")
    p, text_vmaddr, payload = 32, None, None
    for _ in range(ncmds):
        if p + 8 > 32 + sizeofcmds:
            raise ValueError("truncated load command")
        cmd, cmdsize = struct.unpack_from("<II", m, p)
        if cmdsize < 8 or p + cmdsize > 32 + sizeofcmds:
            raise ValueError("invalid load command size")
        if cmd == 0x19 and cmdsize >= 72:
            name = bytes(m[p+8:p+24]).split(bytes([0]), 1)[0]
            if name == b"__TEXT":
                text_vmaddr = struct.unpack_from("<Q", m, p+24)[0]
        elif cmd == 0x26 and cmdsize >= 16:
            dataoff, datasize = struct.unpack_from("<II", m, p+8)
            payload = (dataoff, datasize)
        p += cmdsize
    if text_vmaddr is None:
        raise ValueError("__TEXT segment missing")
    if payload is None:
        return {"status": "missing_lc_function_starts", "text_vmaddr": hex(text_vmaddr), "starts": []}
    dataoff, datasize = payload
    if dataoff + datasize > len(m):
        raise ValueError("LC_FUNCTION_STARTS payload exceeds Mach-O bounds")
    end, cursor, address, starts = dataoff + datasize, dataoff, text_vmaddr, []
    while cursor < end:
        delta, cursor = decode_uleb(m, cursor, end)
        if delta == 0:
            break
        address += delta
        if address & 3:
            raise ValueError("LC_FUNCTION_STARTS contains an unaligned function address")
        starts.append(address)
        if len(starts) > 2_000_000:
            raise ValueError("LC_FUNCTION_STARTS entry limit exceeded")
    return {"status": "ok" if starts else "empty_lc_function_starts",
            "text_vmaddr": hex(text_vmaddr), "starts": starts}


def reg(n, width=64, sp=False):
    if n == 31:
        return "sp" if sp else ("xzr" if width == 64 else "wzr")
    return ("x" if width == 64 else "w") + str(n)


def decode(w, pc):
    # Direct branches
    if (w & 0xFC000000) == 0x94000000:
        return f"bl 0x{pc + (sx(w & 0x03ffffff, 26) << 2):x}"
    if (w & 0xFC000000) == 0x14000000:
        return f"b 0x{pc + (sx(w & 0x03ffffff, 26) << 2):x}"
    if (w & 0x9F000000) == 0x90000000:
        imm = (((w >> 5) & 0x7ffff) << 2) | ((w >> 29) & 3)
        return f"adrp {reg(w & 31)}, 0x{((pc & ~0xfff) + (sx(imm,21)<<12)):x}"
    if (w & 0x9F000000) == 0x10000000:
        imm = (((w >> 5) & 0x7ffff) << 2) | ((w >> 29) & 3)
        return f"adr {reg(w & 31)}, 0x{pc + sx(imm,21):x}"
    if w == 0xD65F03C0:
        return "ret"
    if (w & 0xFFFFFC1F) == 0xD61F0000:
        return f"br {reg((w >> 5) & 31)}"
    if (w & 0xFFFFFC1F) == 0xD63F0000:
        return f"blr {reg((w >> 5) & 31)}"
    # Add/sub immediate
    if (w & 0x1F000000) == 0x11000000:
        sf = (w >> 31) & 1
        sub = (w >> 30) & 1
        imm = (w >> 10) & 0xfff
        if (w >> 22) & 1: imm <<= 12
        return f"{'sub' if sub else 'add'} {reg(w&31,64 if sf else 32,True)}, {reg((w>>5)&31,64 if sf else 32,True)}, #{imm}"
    # Exclusive acquire/release operations used by atomic reference counts.
    if (w & 0xFFFFFC00) in (0x885FFC00, 0xC85FFC00):
        width = 64 if (w >> 30) & 1 else 32
        return f"ldaxr {reg(w & 31, width)}, [{reg((w >> 5) & 31, 64, True)}]"
    if (w & 0xFFE0FC00) in (0x8800FC00, 0xC800FC00):
        width = 64 if (w >> 30) & 1 else 32
        status = reg((w >> 16) & 31, 32)
        return f"stlxr {status}, {reg(w & 31, width)}, [{reg((w >> 5) & 31, 64, True)}]"
    # Unsigned-immediate load/store class. opc=3 is PRFM, not a load;
    # opc=2 selects sign-extending loads (LDRSB/LDRSH/LDRSW).
    if (w & 0x3B000000) == 0x39000000:
        size = 1 << ((w >> 30) & 3)
        opc = (w >> 22) & 3
        rn, rt = (w >> 5) & 31, w & 31
        imm = ((w >> 10) & 0xfff) * size
        address = f"[{reg(rn,64,True)}, #{imm}]"
        if opc == 3:
            return f"prfm #{rt}, {address}"
        if opc == 2:
            if size == 1:
                op = "ldrsb"
            elif size == 2:
                op = "ldrsh"
            elif size == 4:
                op = "ldrsw"
            else:
                return f".word 0x{w:08x}"
            return f"{op} {reg(rt,64)}, {address}"
        width = 64 if size == 8 else 32
        op = "str" if opc == 0 else "ldr"
        return f"{op} {reg(rt,width)}, {address}"
    # Load/store register-offset instructions.
    if (w & 0x3B200C00) == 0x38200800:
        size = 1 << ((w >> 30) & 3)
        load = (w >> 22) & 1
        rt, rn, rm = w & 31, (w >> 5) & 31, (w >> 16) & 31
        option = (w >> 13) & 7
        ext = {2:'uxtw',3:'lsl',6:'sxtw',7:'sxtx'}.get(option, 'option' + str(option))
        shift = size.bit_length() - 1 if (w >> 12) & 1 else 0
        width = 64 if size == 8 else 32
        op = 'ldr' if load else 'str'
        suffix = ' #' + str(shift) if shift else ''
        return '{} {}, [{}, {}, {}{}]'.format(op, reg(rt,width), reg(rn,64,True), reg(rm,64 if option in (3,7) else 32), ext, suffix)
    # ADD/SUB shifted-register address calculations.
    if (w & 0x7F200000) == 0x0B000000:
        sf=(w>>31)&1; sub=(w>>30)&1
        rd,rn,rm=w&31,(w>>5)&31,(w>>16)&31
        shift=(w>>22)&3; amount=(w>>10)&0x3f
        op = 'sub' if sub else 'add'
        return '{} {}, {}, {}, shift={} amount={}'.format(op, reg(rd,64 if sf else 32), reg(rn,64 if sf else 32), reg(rm,64 if sf else 32), shift, amount)
    # Move-wide immediate instructions.
    if (w & 0x1F800000) == 0x12800000:
        sf, opc = (w >> 31) & 1, (w >> 29) & 3
        rd, imm, hw = w & 31, (w >> 5) & 0xffff, (w >> 21) & 3
        width = 64 if sf else 32
        if not sf and hw > 1:
            return f".word 0x{w:08x}"
        op = {0: "movn", 2: "movz", 3: "movk"}.get(opc)
        if op:
            shift = hw * 16
            suffix = f", lsl #{shift}" if shift else ""
            return f"{op} {reg(rd,width)}, #{imm}{suffix}"
    # MOV register alias
    if (w & 0xFFE0FFE0) == 0xAA0003E0:
        return f"mov {reg(w&31)}, {reg((w>>16)&31)}"
    # Compare/test branches
    if (w & 0x7E000000) == 0x34000000:
        imm = sx((w >> 5) & 0x7ffff, 19) << 2
        return f"{'cbnz' if (w>>24)&1 else 'cbz'} {reg(w&31,64 if w>>31 else 32)}, 0x{pc+imm:x}"
    if (w & 0x7E000000) == 0x36000000:
        imm = sx((w >> 5) & 0x3fff, 14) << 2
        return f"{'tbnz' if (w>>24)&1 else 'tbz'} {reg(w&31)}, #{((w>>19)&0x1f)|(((w>>31)&1)<<5)}, 0x{pc+imm:x}"
    if (w & 0xFF000010) == 0x54000000:
        imm = sx((w >> 5) & 0x7ffff, 19) << 2
        return f"b.cond({w&15}) 0x{pc+imm:x}"
    # Pair loads/stores, preserve raw mode/offset where useful
    if (w & 0x3A000000) == 0x28000000:
        opc=(w>>30)&3; mode=(w>>23)&3; rn=(w>>5)&31
        rt2=(w>>10)&31; rt=w&31
        width=64 if opc==2 else 32
        imm=sx((w>>15)&0x7f,7)*(8 if width==64 else 4)
        op="ldp" if (w>>22)&1 else "stp"
        return f"{op} {reg(rt,width)}, {reg(rt2,width)}, [{reg(rn,64,True)}, #{imm}] (mode={mode})"
    return f".word 0x{w:08x}"


def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("evidence_json")
    ap.add_argument("--class-name", default="minecraftpeViewControllerBase")
    ap.add_argument("--selectors", default="startApp,shutdownApp,getMinecraftGame,.cxx_construct,.cxx_destruct")
    ap.add_argument("--max-instructions", type=int, default=512)
    a=ap.parse_args()
    if not 1 <= a.max_instructions <= 4096: raise ValueError("max-instructions must be 1..4096")
    ev=json.load(open(a.evidence_json, encoding="utf-8"))
    classes=ev["mach_o"]["objc_class_metadata"]["classes"]
    methods=[]
    for c in classes:
        for m in c.get("methods",[]):
            v=m.get("implementation_address")
            if v is None: continue
            try: va=int(v,0) if isinstance(v,str) else int(v)
            except (TypeError,ValueError): continue
            methods.append((va,c.get("name"),m.get("selector")))
    methods.sort()
    wanted=set(a.selectors.split(","))
    selected=[x for x in methods if x[1]==a.class_name and x[2] in wanted]
    if not selected: raise ValueError("no requested class/selector implementations found")
    with zipfile.ZipFile(a.ipa) as z:
        apps=sorted({PurePosixPath(n).parts[1] for n in z.namelist()
                     if len(PurePosixPath(n).parts)>=3 and PurePosixPath(n).parts[0]=="Payload"
                     and PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps)!=1: raise ValueError("expected exactly one Payload/*.app")
        root="Payload/"+apps[0]+"/"
        info=plistlib.loads(z.read(root+"Info.plist"))
        with tempfile.TemporaryFile() as f:
            with z.open(root+info["CFBundleExecutable"]) as src:
                shutil.copyfileobj(src,f, length=1024*1024)
            f.flush()
            with mmap.mmap(f.fileno(),0,access=mmap.ACCESS_READ) as blob:
                m=arm64_slice(blob)
                try:
                    textva,textoff,textsize=text_section(m)
                    out=[]
                    function_info = macho_function_starts(m)
                    function_starts = function_info.get("starts", [])
                    for va,cls,sel in selected:
                        function_start_match = va in set(function_starts)
                        previous_function = next((x for x in reversed(function_starts) if x <= va), None)
                        next_function = next((x for x in function_starts if x > va), None)
                        if next_function is None:
                            nxt = va + a.max_instructions * 4
                            boundary_basis = "LC_FUNCTION_STARTS has no later entry; instruction cap used"
                        else:
                            nxt = next_function
                            boundary_basis = "next LC_FUNCTION_STARTS entry"
                        end=min(nxt,va+a.max_instructions*4,textva+textsize)
                        if va<textva or va>=textva+textsize:
                            out.append({"selector":sel,"implementation":hex(va),"status":"outside __text"})
                            continue
                        count=max(1,(end-va)//4)
                        rows=[]
                        for i in range(count):
                            cur=va+i*4
                            off=textoff+(cur-textva)
                            if off+4>len(m): break
                            w=struct.unpack_from("<I",m,off)[0]
                            rows.append({"va":hex(cur),"word":f"0x{w:08x}","asm":decode(w,cur)})
                        out.append({"class":cls,"selector":sel,"implementation":hex(va),
                                    "is_exact_function_start":function_start_match,
                                    "containing_function_start":hex(previous_function) if previous_function is not None else None,
                                    "next_function_start":hex(next_function) if next_function is not None else None,
                                    "estimated_end":hex(end),"boundary_basis":boundary_basis,
                                    "instructions":rows})
                    print(json.dumps({"function_starts": {
                        "status": function_info["status"],
                        "text_vmaddr": function_info["text_vmaddr"],
                        "count": len(function_starts)
                    }, "results":out,"limitations":[
                        "LC_FUNCTION_STARTS provides function-start metadata, not a complete control-flow graph or proof of function semantics.",
                        "Lightweight partial ARM64 decoder; unknown instructions remain .word.",
                        "Instruction output is capped and may truncate a function.",
                        "Indirect calls and C++ ABI semantics are not resolved.",
                        "Static disassembly does not prove runtime initialization, lifetime, thread safety, or a safe hook/API."
                    ]},indent=2))
                finally:
                    if isinstance(m,memoryview): m.release()


if __name__=="__main__":
    main()
