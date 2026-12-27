#!/usr/bin/env python3
"""Read-only Mach-O preflight. Reads metadata and the proposed header insertion bytes only."""
import json
import os
import struct
import sys

INSTALL_NAME = b"@rpath/BedrockBootstrap.framework/BedrockBootstrap\0"
LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
LC_UUID = 0x1B
LC_RPATH = 0x8000001C
LC_ENCRYPTION_INFO_64 = 0x2C
MH_EXECUTE = 2


def read_exact(file, offset, size):
    if offset < 0 or size < 0:
        raise ValueError("negative file range")
    file.seek(offset)
    data = file.read(size)
    if len(data) != size:
        raise ValueError("truncated file range at %d (+%d)" % (offset, size))
    return data


def inspect(path):
    file_size = os.path.getsize(path)
    with open(path, "rb") as f:
        header = read_exact(f, 0, 32)
        magic, cpu, subtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack("<IiiIIIII", header)
        if magic != 0xFEEDFACF or filetype != MH_EXECUTE:
            raise ValueError("expected thin little-endian 64-bit MH_EXECUTE Mach-O")
        if ncmds > 100000 or sizeofcmds > file_size - 32:
            raise ValueError("invalid load-command table bounds")
        commands = read_exact(f, 32, sizeofcmds)
        cursor = 0
        first_payload = None
        encrypted = False
        signature = None
        uuid = None
        rpaths = []
        for index in range(ncmds):
            if cursor + 8 > len(commands):
                raise ValueError("truncated load command header")
            cmd, cmdsize = struct.unpack_from("<II", commands, cursor)
            if cmdsize < 8 or cmdsize % 8 or cursor + cmdsize > len(commands):
                raise ValueError("invalid load command size at index %d" % index)
            if cmd == LC_SEGMENT_64:
                if cmdsize < 72:
                    raise ValueError("short LC_SEGMENT_64")
                seg = struct.unpack_from("<II16sQQQQiiII", commands, cursor)
                fileoff, filesize, nsects = seg[5], seg[6], seg[9]
                if fileoff > file_size or filesize > file_size - fileoff:
                    raise ValueError("segment file range exceeds file")
                if filesize and fileoff:
                    first_payload = fileoff if first_payload is None else min(first_payload, fileoff)
                if nsects > (cmdsize - 72) // 80 or 72 + nsects * 80 != cmdsize:
                    raise ValueError("invalid section table size")
                for si in range(nsects):
                    sec = cursor + 72 + si * 80
                    secsize = struct.unpack_from("<Q", commands, sec + 40)[0]
                    seoff = struct.unpack_from("<I", commands, sec + 48)[0]
                    if seoff:
                        if seoff > file_size or secsize > file_size - seoff:
                            raise ValueError("section range exceeds file")
                        first_payload = seoff if first_payload is None else min(first_payload, seoff)
            elif cmd == LC_ENCRYPTION_INFO_64:
                if cmdsize < 24:
                    raise ValueError("short LC_ENCRYPTION_INFO_64")
                encrypted = struct.unpack_from("<I", commands, cursor + 16)[0] != 0
            elif cmd == LC_CODE_SIGNATURE:
                if cmdsize < 16:
                    raise ValueError("short LC_CODE_SIGNATURE")
                off, size = struct.unpack_from("<II", commands, cursor + 8)
                if not size or off > file_size or size > file_size - off:
                    raise ValueError("invalid code signature range")
                signature = [off, off + size]
            elif cmd == LC_UUID:
                if cmdsize < 24:
                    raise ValueError("short LC_UUID")
                raw = commands[cursor + 8:cursor + 24]
                uuid = "-".join((raw.hex()[0:8], raw.hex()[8:12], raw.hex()[12:16],
                                 raw.hex()[16:20], raw.hex()[20:32]))
            elif cmd == LC_RPATH:
                if cmdsize < 12:
                    raise ValueError("short LC_RPATH")
                nameoff = struct.unpack_from("<I", commands, cursor + 8)[0]
                if nameoff < 12 or nameoff >= cmdsize:
                    raise ValueError("invalid LC_RPATH string offset")
                raw = commands[cursor + nameoff:cursor + cmdsize].split(b"\0", 1)[0]
                rpaths.append(raw.decode("utf-8", "replace"))
            cursor += cmdsize
        if cursor != sizeofcmds:
            raise ValueError("ncmds does not consume sizeofcmds")

        command_end = 32 + sizeofcmds
        required = (24 + len(INSTALL_NAME) + 7) & ~7
        padding = max(0, first_payload - command_end) if first_payload is not None else 0
        proposed_end = command_end + required
        zero_bytes = False
        if proposed_end <= file_size:
            zero_bytes = all(b == 0 for b in read_exact(f, command_end, required))
        signature_overlap = False
        if signature is not None:
            signature_overlap = command_end < signature[1] and signature[0] < proposed_end
        report = {
            "file_size": file_size,
            "cpu_type": "0x%08x" % (cpu & 0xFFFFFFFF),
            "cpu_subtype": "0x%08x" % (subtype & 0xFFFFFFFF),
            "file_type": "MH_EXECUTE",
            "ncmds": ncmds,
            "sizeofcmds": sizeofcmds,
            "command_end": command_end,
            "lc_uuid": uuid,
            "encrypted": encrypted,
            "rpaths": rpaths,
            "required_load_command_bytes": required,
            "header_padding_bytes": padding,
            "proposed_insertion_end": proposed_end,
            "proposed_insertion_is_zero": zero_bytes,
            "code_signature_range": signature,
            "code_signature_overlaps_insertion": signature_overlap,
            "has_framework_rpath": any(x in ("@executable_path/Frameworks", "@loader_path/Frameworks") for x in rpaths),
            "static_preflight_candidate": bool(
                cpu & 0xFFFFFFFF == 0x0100000C and not encrypted and
                padding >= required and zero_bytes and not signature_overlap and
                any(x in ("@executable_path/Frameworks", "@loader_path/Frameworks") for x in rpaths)
            ),
            "warning": "Read-only static preflight only; not proof of valid signing, dyld acceptance, installability, or game runtime."
        }
        return report


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("Usage: python3 macho_preflight.py /path/to/minecraftpe", file=sys.stderr)
        sys.exit(2)
    try:
        print(json.dumps(inspect(sys.argv[1]), indent=2))
    except Exception as exc:
        print(json.dumps({"error": str(exc)}, indent=2))
        sys.exit(1)
