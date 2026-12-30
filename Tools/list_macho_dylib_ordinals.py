#!/usr/bin/env python3
"""List Mach-O dylib load-command ordinals (positive ordinals are 1-based)."""
import argparse, json, mmap, plistlib, shutil, struct, tempfile, zipfile
from pathlib import PurePosixPath
from disassemble_minecraft_lifecycle import arm64_slice

DYLIB_COMMANDS = {
    0x0c:"LC_LOAD_DYLIB", 0x18:"LC_LOAD_WEAK_DYLIB",
    0x1f:"LC_REEXPORT_DYLIB", 0x20:"LC_LAZY_LOAD_DYLIB",
    0x23:"LC_LOAD_UPWARD_DYLIB"
}

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--ordinal",type=int,default=33)
    a=ap.parse_args()
    with zipfile.ZipFile(a.ipa) as z:
        apps=sorted({PurePosixPath(n).parts[1] for n in z.namelist()
                     if len(PurePosixPath(n).parts)>=3 and PurePosixPath(n).parts[0]=="Payload"
                     and PurePosixPath(n).parts[1].endswith(".app")})
        if len(apps)!=1: raise ValueError("expected exactly one Payload/*.app")
        root="Payload/"+apps[0]+"/"
        info=plistlib.loads(z.read(root+"Info.plist"))
        with tempfile.TemporaryFile() as f:
            with z.open(root+info["CFBundleExecutable"]) as src: shutil.copyfileobj(src,f,1024*1024)
            f.flush()
            with mmap.mmap(f.fileno(),0,access=mmap.ACCESS_READ) as blob:
                mach=arm64_slice(blob)
                try:
                    magic=struct.unpack_from("<I",mach,0)[0]
                    if magic!=0xfeedfacf: raise ValueError("not a 64-bit Mach-O")
                    ncmds,sizeofcmds=struct.unpack_from("<II",mach,16)
                    p=32; ordinal=0; rows=[]
                    for _ in range(ncmds):
                        cmd,sz=struct.unpack_from("<II",mach,p)
                        if sz<8 or p+sz>32+sizeofcmds: raise ValueError("invalid load command")
                        base=cmd & 0x7fffffff
                        if base in DYLIB_COMMANDS:
                            ordinal+=1
                            nameoff=struct.unpack_from("<I",mach,p+8)[0]
                            name=bytes(mach[p+nameoff:p+sz]).split(bytes([0]),1)[0].decode("utf-8","replace")
                            rows.append({"ordinal":ordinal,"command":DYLIB_COMMANDS[base],
                                         "name":name,"matches_requested":ordinal==a.ordinal})
                        p+=sz
                    print(json.dumps({"requested_ordinal":a.ordinal,
                                      "matched":[r for r in rows if r["matches_requested"]],
                                      "dylib_load_commands":rows},indent=2))
                finally:
                    if isinstance(mach,memoryview): mach.release()
if __name__=="__main__": main()
