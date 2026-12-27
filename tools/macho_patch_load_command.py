#!/usr/bin/env python3
"""Conservative, copy-only thin arm64 Mach-O LC_LOAD_DYLIB patcher.

The section-boundary preflight is intentionally exercised by the synthetic tests.

The output is deliberately unsigned. Re-sign the complete containing app before
installation. The input file is never modified.
"""
import argparse
import json
import os
import shutil
import struct
import sys
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
MH_EXECUTE = 2
CPU_TYPE_ARM64 = 0x0100000C
LC_LOAD_DYLIB = 0x0C
LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
LC_RPATH = 0x8000001C
LC_ENCRYPTION_INFO_64 = 0x2C
INSTALL_NAME = "@rpath/BedrockBootstrap.framework/BedrockBootstrap"


def fail(message):
    raise ValueError(message)


def inspect(path):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        raw = f.read(32)
        if len(raw) != 32:
            fail("truncated Mach-O header")
        magic, cpu, subtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack("<IiiIIIII", raw)
        if magic != MH_MAGIC_64 or filetype != MH_EXECUTE:
            fail("expected thin little-endian 64-bit MH_EXECUTE Mach-O")
        if cpu & 0xFFFFFFFF != CPU_TYPE_ARM64:
            fail("expected ARM64 Mach-O")
        if ncmds > 100000 or sizeofcmds > size - 32:
            fail("invalid load-command table bounds")
        commands = f.read(sizeofcmds)
        if len(commands) != sizeofcmds:
            fail("truncated load-command table")

        cursor = 0
        encrypted = False
        signature = None
        has_rpath = False
        already_present = False
        first_payload = None
        for index in range(ncmds):
            if cursor + 8 > len(commands):
                fail("truncated load-command header")
            cmd, cmdsize = struct.unpack_from("<II", commands, cursor)
            if cmdsize < 8 or cmdsize % 8 or cursor + cmdsize > len(commands):
                fail("invalid load-command size at index %d" % index)
            if cmd == LC_SEGMENT_64:
                if cmdsize < 72:
                    fail("short LC_SEGMENT_64")
                segment = struct.unpack_from("<II16sQQQQiiII", commands, cursor)
                fileoff, filesize, nsects = segment[5], segment[6], segment[9]
                if fileoff > size or filesize > size - fileoff:
                    fail("segment file range exceeds executable")
                if fileoff and filesize:
                    first_payload = fileoff if first_payload is None else min(first_payload, fileoff)
                if nsects > (cmdsize - 72) // 80 or 72 + nsects * 80 != cmdsize:
                    fail("invalid LC_SEGMENT_64 section table")
                for section_index in range(nsects):
                    section = cursor + 72 + section_index * 80
                    section_size = struct.unpack_from("<Q", commands, section + 40)[0]
                    section_offset = struct.unpack_from("<I", commands, section + 48)[0]
                    if section_offset:
                        if section_offset > size or section_size > size - section_offset:
                            fail("section range exceeds executable")
                        first_payload = section_offset if first_payload is None else min(first_payload, section_offset)
            elif cmd == LC_RPATH:
                if cmdsize < 12:
                    fail("short LC_RPATH")
                nameoff = struct.unpack_from("<I", commands, cursor + 8)[0]
                if nameoff < 12 or nameoff >= cmdsize:
                    fail("invalid LC_RPATH string offset")
                value = commands[cursor + nameoff:cursor + cmdsize].split(b"\0", 1)[0]
                if value in (b"@executable_path/Frameworks", b"@loader_path/Frameworks"):
                    has_rpath = True
            elif cmd == LC_ENCRYPTION_INFO_64:
                if cmdsize < 24:
                    fail("short LC_ENCRYPTION_INFO_64")
                encrypted = struct.unpack_from("<I", commands, cursor + 16)[0] != 0
            elif cmd == LC_CODE_SIGNATURE:
                if cmdsize < 16:
                    fail("short LC_CODE_SIGNATURE")
                off, length = struct.unpack_from("<II", commands, cursor + 8)
                if length == 0 or off > size or length > size - off:
                    fail("invalid code-signature range")
                signature = (off, off + length)
            elif cmd == LC_LOAD_DYLIB:
                if cmdsize < 24:
                    fail("short LC_LOAD_DYLIB")
                nameoff = struct.unpack_from("<I", commands, cursor + 8)[0]
                if nameoff < 24 or nameoff >= cmdsize:
                    fail("invalid LC_LOAD_DYLIB name offset")
                name = commands[cursor + nameoff:cursor + cmdsize].split(b"\0", 1)[0]
                if name.decode("utf-8", "strict") == INSTALL_NAME:
                    already_present = True
            cursor += cmdsize
        if cursor != sizeofcmds:
            fail("ncmds does not consume sizeofcmds")

        encoded_name = INSTALL_NAME.encode("utf-8") + b"\0"
        command_size = (24 + len(encoded_name) + 7) & ~7
        command_end = 32 + sizeofcmds
        proposed_end = command_end + command_size
        if proposed_end > size:
            fail("insufficient file space for new load command")
        if first_payload is None or proposed_end > first_payload:
            fail("new load command would overlap the first file-backed segment or section")
        f.seek(command_end)
        insertion = f.read(command_size)
        if len(insertion) != command_size or any(insertion):
            fail("proposed load-command insertion bytes are not all zero")
        overlaps_signature = bool(signature and command_end < signature[1] and signature[0] < proposed_end)
        if overlaps_signature:
            fail("proposed insertion overlaps the code-signature blob")
        if encrypted:
            fail("encrypted Mach-O cannot be patched by this workflow")
        if not has_rpath:
            fail("missing @executable_path/Frameworks or @loader_path/Frameworks LC_RPATH")
        if already_present:
            return {
                "already_present": True, "file_size": size, "cpu_type": "0x%08x" % (cpu & 0xffffffff),
                "ncmds": ncmds, "sizeofcmds": sizeofcmds, "command_end": command_end,
                "required_load_command_bytes": command_size, "proposed_insertion_end": proposed_end,
                "code_signature_range": list(signature) if signature else None,
                "encrypted": encrypted, "has_framework_rpath": has_rpath
            }
        return {
            "already_present": False, "file_size": size, "cpu_type": "0x%08x" % (cpu & 0xffffffff),
            "ncmds": ncmds, "sizeofcmds": sizeofcmds, "command_end": command_end,
            "required_load_command_bytes": command_size, "proposed_insertion_end": proposed_end,
            "code_signature_range": list(signature) if signature else None,
            "encrypted": encrypted, "has_framework_rpath": has_rpath
        }


def patch(source, output):
    source = Path(source).resolve()
    output = Path(output).resolve()
    if source == output:
        fail("refusing to overwrite the input executable")
    if output.exists():
        fail("output already exists; choose a new output path")
    report = inspect(source)
    if report["already_present"]:
        fail("the requested LC_LOAD_DYLIB is already present; no output written")

    name = INSTALL_NAME.encode("utf-8") + b"\0"
    command_size = report["required_load_command_bytes"]
    command = struct.pack("<IIIIII", LC_LOAD_DYLIB, command_size, 24, 0, 0, 0)
    command += name
    command += b"\0" * (command_size - len(command))

    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, output)
    shutil.copymode(source, output)
    try:
        with open(output, "r+b") as f:
            f.seek(report["command_end"])
            f.write(command)
            f.seek(16)
            f.write(struct.pack("<II", report["ncmds"] + 1, report["sizeofcmds"] + command_size))
            f.flush()
            os.fsync(f.fileno())
    except Exception:
        output.unlink(missing_ok=True)
        raise

    report.update({
        "patched_output": str(output),
        "inserted_install_name": INSTALL_NAME,
        "requires_full_app_resign": True,
        "existing_code_signature_is_invalidated": report["code_signature_range"] is not None,
        "input_modified": False,
        "runtime_verified": False
    })
    report_path = Path(str(output) + ".report.json")
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", help="original minecraftpe executable")
    parser.add_argument("--output", required=True, help="new patched copy; must not already exist")
    args = parser.parse_args()
    try:
        print(json.dumps(patch(args.input, args.output), indent=2))
    except Exception as exc:
        print(json.dumps({"error": str(exc)}, indent=2), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
