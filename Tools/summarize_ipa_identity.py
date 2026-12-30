#!/usr/bin/env python3
"""Print a compact, read-only identity/signing summary for an IPA.

The main executable is streamed from the ZIP and only its Mach-O load commands
and bounded embedded signature are retained in memory. No archive is extracted.
"""
import argparse
import json
import plistlib
import struct
import sys
import zipfile
from pathlib import PurePosixPath

MAX_INFO_PLIST = 4 * 1024 * 1024
MAX_LOAD_COMMANDS = 100_000
MAX_LOAD_COMMAND_BYTES = 16 * 1024 * 1024
MAX_SIGNATURE_BYTES = 16 * 1024 * 1024
LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171
CSMAGIC_EMBEDDED_DER_ENTITLEMENTS = 0xFADE7172

ENTITLEMENT_KEYS = (
    "application-identifier",
    "com.apple.developer.team-identifier",
    "keychain-access-groups",
    "com.apple.security.application-groups",
    "get-task-allow",
    "aps-environment",
    "com.apple.developer.associated-domains",
    "com.apple.developer.ubiquity-container-identifiers",
    "com.apple.developer.game-center",
    "com.apple.developer.networking.wifi-info",
    "com.apple.developer.networking.multicast",
)


class InspectError(Exception):
    pass


def read_exact(stream, count):
    data = stream.read(count)
    if len(data) != count:
        raise InspectError("unexpected end of executable")
    return data


def parse_superblob(data):
    if len(data) < 12:
        raise InspectError("truncated embedded signature")
    magic, length, count = struct.unpack_from(">III", data, 0)
    if magic != CSMAGIC_EMBEDDED_SIGNATURE or length < 12 or length > len(data):
        raise InspectError("invalid embedded signature SuperBlob")
    if count > 4096 or count > (length - 12) // 8:
        raise InspectError("invalid embedded signature index")
    code_identifier = None
    team_identifier = None
    entitlements = None
    has_entitlements = False
    has_der_entitlements = False
    for index in range(count):
        slot, offset = struct.unpack_from(">II", data, 12 + index * 8)
        if offset < 12 + count * 8 or offset > length - 8:
            raise InspectError("signature blob offset is out of bounds")
        blob_magic, blob_length = struct.unpack_from(">II", data, offset)
        if blob_length < 8 or blob_length > length - offset:
            raise InspectError("signature blob length is invalid")
        if blob_magic == CSMAGIC_CODEDIRECTORY:
            if blob_length < 44:
                raise InspectError("CodeDirectory is truncated")
            version = struct.unpack_from(">I", data, offset + 8)[0]
            ident_offset = struct.unpack_from(">I", data, offset + 20)[0]
            if ident_offset < 44 or ident_offset >= blob_length:
                raise InspectError("CodeDirectory identifier offset is invalid")
            ident_start = offset + ident_offset
            ident_end = data.find(b"\0", ident_start, offset + blob_length)
            if ident_end < 0:
                raise InspectError("CodeDirectory identifier is unterminated")
            code_identifier = data[ident_start:ident_end].decode("utf-8", "strict")
            if version >= 0x20200:
                if blob_length < 52:
                    raise InspectError("CodeDirectory team field is truncated")
                team_offset = struct.unpack_from(">I", data, offset + 48)[0]
                if team_offset:
                    if team_offset >= blob_length:
                        raise InspectError("CodeDirectory team offset is invalid")
                    team_start = offset + team_offset
                    team_end = data.find(b"\0", team_start, offset + blob_length)
                    if team_end < 0:
                        raise InspectError("CodeDirectory team is unterminated")
                    team_identifier = data[team_start:team_end].decode("utf-8", "strict")
        elif blob_magic == CSMAGIC_EMBEDDED_ENTITLEMENTS:
            has_entitlements = True
            try:
                entitlements = plistlib.loads(data[offset + 8:offset + blob_length])
            except Exception as error:
                raise InspectError(f"could not parse XML/binary entitlements: {error}") from error
        elif blob_magic == CSMAGIC_EMBEDDED_DER_ENTITLEMENTS:
            has_der_entitlements = True
    selected = {}
    if isinstance(entitlements, dict):
        for key in ENTITLEMENT_KEYS:
            if key in entitlements:
                value = entitlements[key]
                if isinstance(value, (str, bool, int)):
                    selected[key] = value
                elif isinstance(value, list) and all(isinstance(item, str) for item in value):
                    selected[key] = value
                else:
                    selected[key] = f"<{type(value).__name__}>"
    return {
        "codeDirectoryIdentifier": code_identifier,
        "teamIdentifier": team_identifier,
        "hasEntitlementsBlob": has_entitlements,
        "hasDerEntitlementsBlob": has_der_entitlements,
        "selectedEntitlements": selected if entitlements is not None else None,
    }


def inspect_macho(stream, file_size):
    header = read_exact(stream, 32)
    if header[:4] != b"\xcf\xfa\xed\xfe":
        raise InspectError("main executable is not thin little-endian 64-bit Mach-O")
    cpu_type = struct.unpack_from("<I", header, 4)[0]
    ncmds, sizeofcmds = struct.unpack_from("<II", header, 16)
    if ncmds > MAX_LOAD_COMMANDS or sizeofcmds > MAX_LOAD_COMMAND_BYTES:
        raise InspectError("Mach-O load-command table exceeds limits")
    if 32 + sizeofcmds > file_size:
        raise InspectError("Mach-O load-command table exceeds executable size")
    commands = read_exact(stream, sizeofcmds)
    cursor = 0
    signature_range = None
    for _ in range(ncmds):
        if cursor + 8 > len(commands):
            raise InspectError("truncated Mach-O load command")
        command, command_size = struct.unpack_from("<II", commands, cursor)
        if command_size < 8 or command_size % 8 or cursor + command_size > len(commands):
            raise InspectError("invalid Mach-O load-command size")
        if command == LC_CODE_SIGNATURE:
            if command_size < 16 or signature_range is not None:
                raise InspectError("invalid or duplicate LC_CODE_SIGNATURE")
            data_offset, data_size = struct.unpack_from("<II", commands, cursor + 8)
            if data_size > MAX_SIGNATURE_BYTES or data_offset > file_size or data_size > file_size - data_offset:
                raise InspectError("embedded signature exceeds bounds")
            signature_range = (data_offset, data_size)
        cursor += command_size
    if cursor != len(commands):
        raise InspectError("Mach-O load-command byte count mismatch")
    if signature_range is None:
        return {"cpuType": cpu_type, "embeddedSignature": None}
    data_offset, data_size = signature_range
    stream.seek(data_offset)
    signature = read_exact(stream, data_size)
    try:
        parsed = parse_superblob(signature)
    except Exception as error:
        parsed = {"parseError": str(error)}
    return {"cpuType": cpu_type, "embeddedSignature": parsed}


def bounded_strings(value, maximum_items=128, maximum_length=256):
    if not isinstance(value, list):
        return []
    return sorted({
        item for item in value
        if isinstance(item, str) and 0 < len(item) <= maximum_length
    })[:maximum_items]


def inspect_ipa(path):
    with zipfile.ZipFile(path, "r") as archive:
        app_infos = [
            item for item in archive.infolist()
            if len(PurePosixPath(item.filename).parts) == 3
            and PurePosixPath(item.filename).parts[0] == "Payload"
            and PurePosixPath(item.filename).parts[1].endswith(".app")
            and PurePosixPath(item.filename).parts[2] == "Info.plist"
        ]
        if len(app_infos) != 1:
            raise InspectError("expected exactly one Payload/*.app/Info.plist")
        info_entry = app_infos[0]
        if info_entry.file_size > MAX_INFO_PLIST:
            raise InspectError("Info.plist exceeds size limit")
        info = plistlib.loads(archive.read(info_entry))
        if not isinstance(info, dict):
            raise InspectError("Info.plist is not a dictionary")
        executable = info.get("CFBundleExecutable")
        if (not isinstance(executable, str) or not executable or executable in (".", "..")
                or "/" in executable or "\\" in executable or "\0" in executable):
            raise InspectError("CFBundleExecutable is missing or unsafe")
        app_root = "/".join(PurePosixPath(info_entry.filename).parts[:2])
        executable_path = app_root + "/" + executable
        try:
            executable_entry = archive.getinfo(executable_path)
        except KeyError as error:
            raise InspectError("main executable is missing from IPA") from error
        if executable_entry.file_size < 32:
            raise InspectError("main executable is too small")
        with archive.open(executable_entry, "r") as stream:
            macho = inspect_macho(stream, executable_entry.file_size)

        url_schemes = []
        for item in info.get("CFBundleURLTypes", []) or []:
            if isinstance(item, dict):
                for scheme in item.get("CFBundleURLSchemes", []) or []:
                    if isinstance(scheme, str):
                        url_schemes.append(scheme)
        app_group_keys = (
            "UIFileSharingEnabled",
            "LSSupportsOpeningDocumentsInPlace",
            "MinimumOSVersion",
            "CFBundleURLTypes",
            "LSApplicationQueriesSchemes",
        )
        selected_info = {key: info[key] for key in app_group_keys if key in info and key != "CFBundleURLTypes"}
        selected_info["CFBundleURLSchemes"] = bounded_strings(url_schemes)
        if "LSApplicationQueriesSchemes" in info:
            selected_info["LSApplicationQueriesSchemes"] = bounded_strings(info["LSApplicationQueriesSchemes"])
        selected_info["embeddedProvisioningProfilePresent"] = (
            app_root + "/embedded.mobileprovision" in archive.namelist()
        )
        return {
            "bundleIdentifier": info.get("CFBundleIdentifier"),
            "bundleExecutable": executable,
            "shortVersion": info.get("CFBundleShortVersionString"),
            "buildVersion": info.get("CFBundleVersion"),
            "infoPlist": selected_info,
            "machO": macho,
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", help="path to the original IPA; opened read-only")
    args = parser.parse_args()
    try:
        report = inspect_ipa(args.ipa)
        print(json.dumps(report, ensure_ascii=False, sort_keys=True, separators=(",", ":")))
    except (OSError, zipfile.BadZipFile, plistlib.InvalidFileException, InspectError, KeyError, ValueError, UnicodeError, struct.error, OverflowError) as error:
        print(f"STOP: {error}", file=sys.stderr)
        raise SystemExit(2)


if __name__ == "__main__":
    main()
