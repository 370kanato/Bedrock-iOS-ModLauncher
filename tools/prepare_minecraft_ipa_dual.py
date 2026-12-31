#!/usr/bin/env python3
"""Prepare a new unsigned Minecraft IPA with Bootstrap, built-in ModMenu,
and optional native MOD frameworks embedded.

Structural packaging only: this does not decrypt, bypass DRM, sign, install,
or establish runtime compatibility. Re-sign with the user's authorized
sideloading workflow (for example SideStore). The source IPA is never modified.
"""
import argparse
import hashlib
import base64
import json
import os
import plistlib
import re
import shutil
import stat
import struct
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath
from urllib.parse import urlparse

MAX_TOTAL_UNCOMPRESSED = 4 * 1024**3
MAX_ARCHIVE_ENTRIES = 50_000
MAX_SINGLE_FILE = 2 * 1024**3
MAX_FRAMEWORK_UNCOMPRESSED = 256 * 1024**2
BOOTSTRAP = ("BedrockBootstrap.framework", "BedrockBootstrap", "org.bedrockios.BedrockBootstrap")
MODMENU = ("BedrockModMenu.framework", "BedrockModMenu", "org.bedrockios.BedrockModMenu")
BOOTSTRAP_INSTALL_NAME = "@rpath/BedrockBootstrap.framework/BedrockBootstrap"
MINECRAFT_XAL_REDIRECT_SCHEME = "ms-xal-000000004c17c01a"
CANONICAL_EXECUTABLE_FINGERPRINT_VERSION = 1
MODMENU_BOOTSTRAP_RPATH = "@loader_path/.."
LC_LOAD_DYLIB = 0x0C
LC_ID_DYLIB = 0x0D
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
LC_VERSION_MIN_IPHONESIMULATOR = 0x2F
LC_RPATH = 0x8000001C
LC_ENCRYPTION_INFO_64 = 0x2C
LC_CODE_SIGNATURE = 0x1D
LC_SEGMENT_64 = 0x19


class PrepareError(Exception):
    pass


def canonical_executable_fingerprint_metadata(executable):
    """Return versioned canonical identity metadata for a patched Mach-O."""
    return {
        "BeModCanonicalExecutableFingerprintVersion": CANONICAL_EXECUTABLE_FINGERPRINT_VERSION,
        "BeModCanonicalExecutableSHA256": canonical_executable_sha256(executable),
    }


def validate_minecraft_xal_redirect(plist):
    """Keep the exact Minecraft 1.26.71 XAL callback scheme intact."""
    url_types = plist.get("CFBundleURLTypes")
    if not isinstance(url_types, list):
        raise PrepareError("Minecraft IPA is missing CFBundleURLTypes")
    schemes = set()
    for entry in url_types:
        if not isinstance(entry, dict):
            continue
        values = entry.get("CFBundleURLSchemes")
        if isinstance(values, list):
            schemes.update(value for value in values if isinstance(value, str))
    if MINECRAFT_XAL_REDIRECT_SCHEME not in schemes:
        raise PrepareError(
            "Minecraft IPA is missing the exact-build XAL callback scheme "
            + MINECRAFT_XAL_REDIRECT_SCHEME
        )


def validate_minecraft_version_metadata(plist, requested_version):
    """Reject caller-supplied game versions that do not match the source IPA."""
    if requested_version is None:
        return
    actual_versions = {
        value for key in ("CFBundleShortVersionString", "CFBundleVersion")
        if isinstance((value := plist.get(key)), str) and value
    }
    if requested_version not in actual_versions:
        rendered = ", ".join(sorted(actual_versions)) if actual_versions else "(missing)"
        raise PrepareError(
            f"--minecraft-version {requested_version} does not match source IPA "
            f"bundle version metadata: {rendered}"
        )


def safe_member(info):
    name = info.filename
    if not name or "\\" in name or "\x00" in name:
        raise PrepareError(f"unsafe ZIP path: {name!r}")
    parts = name.split("/")
    if name.endswith("/"):
        parts = parts[:-1]
    if name.startswith("/") or not parts or any(x in ("", ".", "..") for x in parts):
        raise PrepareError(f"unsafe ZIP path: {name!r}")
    mode = (info.external_attr >> 16) & 0xFFFF
    file_type = stat.S_IFMT(mode)
    if file_type == stat.S_IFLNK:
        raise PrepareError(f"symbolic link not allowed: {name}")
    if file_type not in (0, stat.S_IFREG, stat.S_IFDIR):
        raise PrepareError(f"special ZIP entry type not allowed: {name}")
    if file_type == stat.S_IFDIR and not name.endswith("/"):
        raise PrepareError(f"directory entry is missing its trailing slash: {name}")
    if file_type == stat.S_IFREG and name.endswith("/"):
        raise PrepareError(f"regular file entry has a directory path: {name}")
    if info.file_size > MAX_SINGLE_FILE:
        raise PrepareError(f"oversized ZIP entry: {name}")
    return name


def validate_zip_member_set(entries, label):
    """Reject duplicate/case-folded paths and file/directory prefix conflicts."""
    if len(entries) > MAX_ARCHIVE_ENTRIES:
        raise PrepareError(f"{label} contains too many ZIP entries")
    exact_paths = set()
    folded_paths = set()
    entry_kinds = {}
    for info in entries:
        name = safe_member(info)
        normalized = name[:-1] if name.endswith("/") else name
        if normalized in exact_paths:
            raise PrepareError(f"{label} contains a duplicate ZIP entry: {normalized}")
        exact_paths.add(normalized)
        folded = normalized.casefold()
        if folded in folded_paths:
            raise PrepareError(f"{label} contains a case-insensitive ZIP path collision: {normalized}")
        folded_paths.add(folded)
        entry_kinds[normalized] = "directory" if name.endswith("/") else "file"

    ordered_paths = sorted(entry_kinds)
    for index, path in enumerate(ordered_paths):
        components = path.split("/")
        for count in range(1, len(components)):
            parent = "/".join(components[:count])
            if entry_kinds.get(parent) == "file":
                raise PrepareError(f"{label} has a file used as a parent directory: {parent}")
        if entry_kinds[path] == "file" and index + 1 < len(ordered_paths):
            if ordered_paths[index + 1].startswith(path + "/"):
                raise PrepareError(f"{label} has descendants beneath a regular file: {path}")
    return None


def read_member(zf, name, limit=MAX_SINGLE_FILE):
    info = zf.getinfo(name)
    if info.file_size > limit:
        raise PrepareError(f"entry too large: {name}")
    data = zf.read(info)
    if len(data) != info.file_size:
        raise PrepareError(f"size mismatch: {name}")
    return data


def le32(data, offset):
    if offset < 0 or offset + 4 > len(data):
        raise PrepareError("truncated Mach-O field")
    return struct.unpack_from("<I", data, offset)[0]


def macho_info(data):
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe":
        raise PrepareError("expected thin 64-bit little-endian Mach-O")
    if le32(data, 4) != 0x0100000C:
        raise PrepareError("Mach-O is not arm64")
    filetype = le32(data, 12)
    ncmds, sizeofcmds = le32(data, 16), le32(data, 20)
    end = 32 + sizeofcmds
    if ncmds > 100_000 or end > len(data):
        raise PrepareError("malformed Mach-O load-command table")
    cursor, dylibs, rpaths, cryptids = 32, [], [], []
    install_name = None
    platforms = []
    for _ in range(ncmds):
        if cursor + 8 > end:
            raise PrepareError("truncated load command")
        cmd, size = le32(data, cursor), le32(data, cursor + 4)
        if size < 8 or size % 8 or cursor + size > end:
            raise PrepareError("invalid load-command size")
        if cmd in (LC_LOAD_DYLIB, 0x80000018, 0x8000001F, LC_ID_DYLIB):
            if size < 24:
                raise PrepareError("malformed dylib load command")
            name_offset = le32(data, cursor + 8)
            if name_offset < 24 or name_offset >= size:
                raise PrepareError("invalid dylib name offset")
            raw = data[cursor + name_offset:cursor + size].split(b"\0", 1)[0]
            decoded_name = raw.decode("utf-8", "strict")
            if cmd == LC_ID_DYLIB:
                if install_name is not None:
                    raise PrepareError("duplicate LC_ID_DYLIB install name")
                install_name = decoded_name
            else:
                dylibs.append(decoded_name)
        elif cmd == LC_BUILD_VERSION:
            if size < 24:
                raise PrepareError("malformed LC_BUILD_VERSION")
            platforms.append(le32(data, cursor + 8))
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            if size < 16:
                raise PrepareError("malformed LC_VERSION_MIN_IPHONEOS")
            platforms.append(2)
        elif cmd == LC_VERSION_MIN_IPHONESIMULATOR:
            if size < 16:
                raise PrepareError("malformed LC_VERSION_MIN_IPHONESIMULATOR")
            platforms.append(7)
        elif cmd == LC_RPATH:
            if size < 12:
                raise PrepareError("malformed LC_RPATH")
            name_offset = le32(data, cursor + 8)
            if name_offset < 12 or name_offset >= size:
                raise PrepareError("invalid LC_RPATH offset")
            raw = data[cursor + name_offset:cursor + size].split(b"\0", 1)[0]
            rpaths.append(raw.decode("utf-8", "strict"))
        elif cmd == LC_ENCRYPTION_INFO_64:
            if size < 24:
                raise PrepareError("malformed LC_ENCRYPTION_INFO_64")
            cryptids.append(le32(data, cursor + 16))
        cursor += size
    if cursor != end:
        raise PrepareError("load-command byte count mismatch")
    return {"filetype": filetype, "ncmds": ncmds, "sizeofcmds": sizeofcmds,
            "dylibs": dylibs, "install_name": install_name, "platforms": platforms, "rpaths": rpaths, "cryptids": cryptids,
            "command_end": end}


def canonical_executable_sha256(data):
    """Hash the exact executable while excluding only its replaceable code signature.

    The current profile requires a thin arm64 MH_EXECUTE image with one
    LC_CODE_SIGNATURE at EOF and one __LINKEDIT segment ending at EOF. The
    signature command's dataoff/datasize and __LINKEDIT filesize are
    normalized because the signature occupies part of that segment. __LINKEDIT
    vmsize remains covered until a real signing pair proves it must change. Every other byte remains
    in the digest. A real pre-sign/SideStore-signed pair is still required to
    validate this normalization profile before game-adapter admission.
    """
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe":
        raise PrepareError("canonical fingerprint requires a thin 64-bit little-endian Mach-O")
    if le32(data, 4) != 0x0100000C or le32(data, 12) != 2:
        raise PrepareError("canonical fingerprint requires an arm64 MH_EXECUTE image")
    ncmds, sizeofcmds = le32(data, 16), le32(data, 20)
    command_end = 32 + sizeofcmds
    if ncmds > 100_000 or command_end > len(data):
        raise PrepareError("malformed canonical fingerprint load-command table")

    cursor = 32
    signature_command = None
    signature_offset = None
    signature_size = None
    linkedit_command = None
    linkedit_fileoff = None
    linkedit_filesize = None
    for _ in range(ncmds):
        if cursor + 8 > command_end:
            raise PrepareError("truncated canonical fingerprint load command")
        command, command_size = le32(data, cursor), le32(data, cursor + 4)
        if command_size < 8 or command_size % 8 or cursor + command_size > command_end:
            raise PrepareError("invalid canonical fingerprint load-command size")
        if command == LC_CODE_SIGNATURE:
            if command_size != 16 or signature_command is not None:
                raise PrepareError("missing or duplicate/malformed LC_CODE_SIGNATURE")
            signature_command = cursor
            signature_offset = le32(data, cursor + 8)
            signature_size = le32(data, cursor + 12)
        elif command == LC_SEGMENT_64:
            if command_size < 72:
                raise PrepareError("malformed LC_SEGMENT_64 in canonical fingerprint")
            segment_name = data[cursor + 8:cursor + 24].split(b"\0", 1)[0].decode("ascii", "strict")
            if segment_name == "__LINKEDIT":
                if linkedit_command is not None:
                    raise PrepareError("duplicate __LINKEDIT segment")
                linkedit_command = cursor
                linkedit_fileoff = struct.unpack_from("<Q", data, cursor + 40)[0]
                linkedit_filesize = struct.unpack_from("<Q", data, cursor + 48)[0]
        cursor += command_size

    if cursor != command_end:
        raise PrepareError("canonical fingerprint load-command byte count mismatch")
    if signature_command is None or signature_offset is None or signature_size is None:
        raise PrepareError("canonical fingerprint requires LC_CODE_SIGNATURE")
    if linkedit_command is None or linkedit_fileoff is None or linkedit_filesize is None:
        raise PrepareError("canonical fingerprint requires one __LINKEDIT segment")
    if signature_size < 8 or signature_offset < command_end:
        raise PrepareError("invalid canonical code-signature range")
    if signature_offset + signature_size != len(data):
        raise PrepareError("code-signature blob must occupy the end of the executable")
    if linkedit_fileoff > signature_offset or linkedit_fileoff + linkedit_filesize != len(data):
        raise PrepareError("code signature is not contained at the end of __LINKEDIT")

    # Stream memoryview slices: the Minecraft executable is hundreds of MB,
    # so do not allocate a second full-size canonical bytearray.
    normalized_ranges = sorted((
        (signature_command + 8, signature_command + 16),
        (linkedit_command + 48, linkedit_command + 56),
    ))
    digest = hashlib.sha256()
    cursor = 0
    view = memoryview(data)
    for start, stop in normalized_ranges:
        if start < cursor or stop > signature_offset:
            raise PrepareError("overlapping or out-of-range canonical normalization fields")
        digest.update(view[cursor:start])
        digest.update(b"\0" * (stop - start))
        cursor = stop
    digest.update(view[cursor:signature_offset])
    return digest.hexdigest()


def validate_ios_device_framework(binary_info, kind):
    if binary_info["platforms"] != [2]:
        raise PrepareError(
            f"{kind} framework must target iOS device platform (LC_BUILD_VERSION platform 2)"
        )


def validate_modmenu_linkage(binary_info):
    """Require both the Bootstrap load command and its resolvable app Frameworks run path."""
    if BOOTSTRAP_INSTALL_NAME not in binary_info["dylibs"]:
        raise PrepareError(
            "ModMenu does not link against @rpath/BedrockBootstrap.framework/BedrockBootstrap"
        )
    if MODMENU_BOOTSTRAP_RPATH not in binary_info["rpaths"]:
        raise PrepareError(
            "ModMenu is missing @loader_path/.. run path required to resolve embedded Bootstrap"
        )


def commit_output_atomically(temporary_path, output_path):
    """Publish a fully verified IPA without overwriting an existing destination."""
    # Both paths are on the same filesystem. link() publishes the complete inode
    # atomically and fails with FileExistsError instead of replacing another file.
    os.link(temporary_path, output_path)
    os.unlink(temporary_path)


def patch_main_executable(data):
    b = bytearray(data)
    info = macho_info(b)
    if info["filetype"] != 2:
        raise PrepareError("Minecraft executable is not MH_EXECUTE")
    if not any(x in ("@executable_path/Frameworks", "@loader_path/Frameworks")
               for x in info["rpaths"]):
        raise PrepareError("Minecraft executable lacks Frameworks run path")
    if not info["cryptids"] or any(x != 0 for x in info["cryptids"]):
        raise PrepareError("encrypted/unknown Mach-O image; refusing to patch")
    if BOOTSTRAP_INSTALL_NAME in info["dylibs"]:
        return bytes(b), False
    name = BOOTSTRAP_INSTALL_NAME.encode("utf-8") + b"\0"
    command_size = (24 + len(name) + 7) & ~7
    end = info["command_end"]
    new_end = end + command_size
    if info["ncmds"] == 0xFFFFFFFF or info["sizeofcmds"] > 0xFFFFFFFF - command_size:
        raise PrepareError("load-command counters overflow")
    if new_end > len(b) or any(b[end:new_end]):
        raise PrepareError("insufficient zero-filled Mach-O header padding")
    command = struct.pack("<IIIIII", LC_LOAD_DYLIB, command_size, 24, 0, 0, 0) + name
    command += b"\0" * (command_size - len(command))
    b[end:new_end] = command
    struct.pack_into("<I", b, 16, info["ncmds"] + 1)
    struct.pack_into("<I", b, 20, info["sizeofcmds"] + command_size)
    return bytes(b), True


def validate_minimum_os_version(plist, kind):
    value = plist.get("MinimumOSVersion")
    if not isinstance(value, str) or len(value) > 16 or re.fullmatch(r"\d+(?:\.\d+)*", value) is None:
        raise PrepareError(f"invalid {kind} MinimumOSVersion")
    components = value.split(".")
    if len(components) > 3:
        raise PrepareError(f"invalid {kind} MinimumOSVersion")
    minimum = tuple(int(component) for component in components)
    if minimum > (27, 2, 1):
        raise PrepareError(f"{kind} minimum OS is newer than target device")

def extract_framework(zip_path, temp_root, expected, kind):
    bundle_name, executable_name, bundle_id = expected
    target = Path(temp_root) / bundle_name
    total = 0
    with zipfile.ZipFile(zip_path, "r") as zf:
        entries = zf.infolist()
        validate_zip_member_set(entries, f"framework archive {zip_path}")
        for entry in entries:
            name = entry.filename
            total += entry.file_size
            if total > MAX_FRAMEWORK_UNCOMPRESSED:
                raise PrepareError("framework ZIP expands beyond 256 MiB")
            prefix = bundle_name + "/"
            if not name.startswith(prefix):
                raise PrepareError(f"{zip_path}: expected {bundle_name}/ at ZIP root")
            relative = PurePosixPath(name[len(prefix):])
            if not relative.parts:
                continue
            destination = target.joinpath(*relative.parts)
            if name.endswith("/"):
                destination.mkdir(parents=True, exist_ok=True)
                continue
            destination.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(entry) as src, open(destination, "wb") as dst:
                shutil.copyfileobj(src, dst, 1024 * 1024)
            mode = (entry.external_attr >> 16) & 0o777
            if mode:
                os.chmod(destination, mode)
    plist_path = target / "Info.plist"
    binary_path = target / executable_name
    if not plist_path.is_file() or not binary_path.is_file():
        raise PrepareError(f"{bundle_name} missing Info.plist or executable")
    with open(plist_path, "rb") as stream:
        plist = plistlib.load(stream)
    if plist.get("CFBundleIdentifier") != bundle_id:
        raise PrepareError(f"unexpected {kind} bundle identifier")
    if plist.get("CFBundleExecutable") != executable_name:
        raise PrepareError(f"unexpected {kind} executable name")
    validate_minimum_os_version(plist, kind)
    binary_info = macho_info(binary_path.read_bytes())
    if binary_info["filetype"] != 6:
        raise PrepareError(f"{kind} executable is not MH_DYLIB")
    validate_ios_device_framework(binary_info, kind)
    if binary_info["cryptids"] and any(x != 0 for x in binary_info["cryptids"]):
        raise PrepareError(f"{kind} framework binary is encrypted")
    expected_install_name = f"@rpath/{bundle_name}/{executable_name}"
    if binary_info["install_name"] != expected_install_name:
        raise PrepareError(f"{kind} framework install name mismatch: expected {expected_install_name}")
    os.chmod(binary_path, 0o755)
    return target, binary_info


def validate_mod_framework(zip_path, temp_root):
    with zipfile.ZipFile(zip_path, "r") as zf:
        entries = zf.infolist()
        validate_zip_member_set(entries, f"MOD framework archive {zip_path}")
        roots, total = set(), 0
        for entry in entries:
            name = entry.filename
            total += entry.file_size
            if total > MAX_FRAMEWORK_UNCOMPRESSED:
                raise PrepareError("MOD framework ZIP expands beyond 256 MiB")
            first = PurePosixPath(name).parts[0]
            if first.endswith(".framework"):
                roots.add(first)
        if len(roots) != 1:
            raise PrepareError("each --mod-framework-zip must contain exactly one .framework")
        root_name = next(iter(roots))
        target = Path(temp_root) / root_name
        for entry in entries:
            destination = Path(temp_root).joinpath(*PurePosixPath(entry.filename).parts)
            if entry.filename.endswith("/"):
                destination.mkdir(parents=True, exist_ok=True)
                continue
            destination.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(entry) as src, open(destination, "wb") as dst:
                shutil.copyfileobj(src, dst, 1024 * 1024)
            mode = (entry.external_attr >> 16) & 0o777
            if mode:
                os.chmod(destination, mode)
    plist_path = target / "Info.plist"
    if not plist_path.is_file():
        raise PrepareError(f"{root_name} missing Info.plist")
    with open(plist_path, "rb") as stream:
        plist = plistlib.load(stream)
    executable, bundle_id = plist.get("CFBundleExecutable"), plist.get("CFBundleIdentifier")
    if not isinstance(executable, str) or not executable or "/" in executable:
        raise PrepareError(f"{root_name} has invalid CFBundleExecutable")
    if not isinstance(bundle_id, str) or not bundle_id:
        raise PrepareError(f"{root_name} has invalid CFBundleIdentifier")
    validate_minimum_os_version(plist, root_name)
    binary_path = target / executable
    if not binary_path.is_file():
        raise PrepareError(f"{root_name} executable missing")
    binary_info = macho_info(binary_path.read_bytes())
    if binary_info["filetype"] != 6:
        raise PrepareError(f"{root_name} executable is not MH_DYLIB")
    validate_ios_device_framework(binary_info, root_name)
    if binary_info["cryptids"] and any(x != 0 for x in binary_info["cryptids"]):
        raise PrepareError(f"{root_name} framework binary is encrypted")
    expected_install_name = f"@rpath/{root_name}/{executable}"
    if binary_info["install_name"] != expected_install_name:
        raise PrepareError(f"{root_name} framework install name mismatch: expected {expected_install_name}")
    manifest = None
    for manifest_path in (target / "mod.json", target / "Resources" / "mod.json"):
        if manifest_path.is_file() and not manifest_path.is_symlink():
            if manifest_path.stat().st_size > 256 * 1024:
                raise PrepareError(f"{root_name} mod.json is too large")
            try:
                manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            except (ValueError, UnicodeError):
                raise PrepareError(f"{root_name} mod.json is invalid JSON")
            break
    if manifest is None:
        raise PrepareError(f"{root_name} has no mod.json; cannot show it in built-in ModMenu")
    if manifest.get("id") != bundle_id:
        raise PrepareError(f"{root_name} mod.json ID does not match CFBundleIdentifier")
    if manifest.get("schemaVersion") != 1 or not isinstance(manifest.get("name"), str) or not isinstance(manifest.get("version"), str):
        raise PrepareError(f"{root_name} mod.json missing required metadata")
    os.chmod(binary_path, 0o755)
    return target, bundle_id


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", required=True, help="original Minecraft IPA; never modified")
    parser.add_argument("--bootstrap-framework-zip", required=True,
                        help="BedrockBootstrap-framework.zip from CI")
    parser.add_argument("--modmenu-framework-zip", required=True,
                        help="BedrockModMenu-framework.zip from CI")
    parser.add_argument("--mod-framework-zip", action="append", default=[],
                        help="optional native MOD framework ZIP; repeat for each MOD")
    parser.add_argument("--output", required=True, help="new output IPA path")
    parser.add_argument("--minecraft-version", help="explicit Minecraft version identity; MOD compatibility is normalized to CFBundleShortVersionString; omit to keep runtime target identity unavailable")
    parser.add_argument("--bemod-version", help="SemVer release version of the embedded BeMod host; required when configuring updates")
    parser.add_argument("--bemod-api-version", help="SemVer host API compatibility version; required when configuring updates")
    parser.add_argument("--release-feed-url", help="HTTPS signed MOD release feed URL; requires at least one --release-public-key")
    parser.add_argument("--host-release-feed-url", help="HTTPS signed BeMod host IPA release feed URL; uses a separate anti-replay state store")
    parser.add_argument("--release-public-key", action="append", default=[],
                        help="host-pinned Ed25519 public key as KEY_ID=BASE64 (repeat for key rotation overlap)")
    parser.add_argument("--community-store-catalog-url",
                        help="HTTPS signed BeMod community catalogue URL; reuses the host-pinned --release-public-key key ring")
    args = parser.parse_args()
    if args.minecraft_version and not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?", args.minecraft_version):
        raise PrepareError("--minecraft-version must be an exact dotted numeric version")
    if args.bemod_version and not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", args.bemod_version):
        raise PrepareError("--bemod-version must be MAJOR.MINOR.PATCH")
    if args.bemod_api_version and not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", args.bemod_api_version):
        raise PrepareError("--bemod-api-version must be MAJOR.MINOR.PATCH")
    if bool(args.release_feed_url or args.host_release_feed_url or args.community_store_catalog_url) != bool(args.release_public_key):
        raise PrepareError("a signed feed or community catalogue URL requires at least one --release-public-key")
    if (args.release_feed_url or args.host_release_feed_url or args.community_store_catalog_url) and (not args.bemod_version or not args.bemod_api_version):
        raise PrepareError("signed update/store configuration also requires --bemod-version and --bemod-api-version")
    if args.host_release_feed_url:
        parsed_host_feed = urlparse(args.host_release_feed_url)
        if parsed_host_feed.scheme != "https" or not parsed_host_feed.hostname or parsed_host_feed.username or parsed_host_feed.password or parsed_host_feed.fragment:
            raise PrepareError("--host-release-feed-url must be HTTPS without credentials or fragment")
    if args.community_store_catalog_url:
        parsed_catalog = urlparse(args.community_store_catalog_url)
        if parsed_catalog.scheme != "https" or not parsed_catalog.hostname or parsed_catalog.username or parsed_catalog.password or parsed_catalog.fragment:
            raise PrepareError("--community-store-catalog-url must be HTTPS without credentials or fragment")
        if not args.release_public_key:
            raise PrepareError("--community-store-catalog-url requires at least one --release-public-key")
    pinned_release_keys = {}
    if args.release_feed_url:
        parsed_feed = urlparse(args.release_feed_url)
        if parsed_feed.scheme != "https" or not parsed_feed.hostname or parsed_feed.username or parsed_feed.password or parsed_feed.fragment:
            raise PrepareError("--release-feed-url must be HTTPS without credentials or fragment")
    if args.release_feed_url or args.host_release_feed_url or args.community_store_catalog_url:
        for item in args.release_public_key:
            if "=" not in item:
                raise PrepareError("--release-public-key must use KEY_ID=BASE64")
            key_id, encoded_key = item.split("=", 1)
            if not re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,63}", key_id) or key_id in pinned_release_keys:
                raise PrepareError("invalid or duplicate release signing key ID")
            try:
                raw_key = base64.b64decode(encoded_key, validate=True)
            except Exception as error:
                raise PrepareError("release public key is not valid Base64") from error
            if len(raw_key) != 32:
                raise PrepareError("Ed25519 release public keys must be exactly 32 bytes")
            pinned_release_keys[key_id] = encoded_key
        if not pinned_release_keys:
            raise PrepareError("at least one host-pinned release public key is required")


    source = Path(args.ipa).expanduser().resolve()
    bootstrap_zip = Path(args.bootstrap_framework_zip).expanduser().resolve()
    modmenu_zip = Path(args.modmenu_framework_zip).expanduser().resolve()
    mod_zips = [Path(x).expanduser().resolve() for x in args.mod_framework_zip]
    output = Path(args.output).expanduser().resolve()
    inputs = [source, bootstrap_zip, modmenu_zip, *mod_zips]
    if any(not x.is_file() for x in inputs):
        raise PrepareError("one or more input files do not exist")
    if output.exists() or output in inputs:
        raise PrepareError("output must be a new path, different from all inputs")
    output.parent.mkdir(parents=True, exist_ok=True)

    # Keep the verified temporary archive on the same filesystem as the
    # destination so final publication is an atomic rename.
    with tempfile.TemporaryDirectory(prefix=".bedrock-ipa-dual-", dir=output.parent) as temp:
        temp_root = Path(temp)
        temporary_output = temp_root / (output.name + ".tmp")
        bootstrap, _ = extract_framework(bootstrap_zip, temp_root / "bootstrap", BOOTSTRAP, "Bootstrap")
        modmenu, menu_info = extract_framework(modmenu_zip, temp_root / "modmenu", MODMENU, "ModMenu")
        validate_modmenu_linkage(menu_info)

        mod_frameworks, mod_ids = [], []
        mod_id_set = set()
        for index, mod_zip in enumerate(mod_zips):
            target, mod_id = validate_mod_framework(mod_zip, temp_root / f"mod-{index}")
            if mod_id in mod_id_set or mod_id in (BOOTSTRAP[2], MODMENU[2]):
                raise PrepareError(f"duplicate or reserved MOD bundle ID: {mod_id}")
            mod_id_set.add(mod_id)
            mod_ids.append(mod_id)
            mod_frameworks.append(target)

        with zipfile.ZipFile(source, "r") as zin:
            entries, total, app_roots = zin.infolist(), 0, set()
            validate_zip_member_set(entries, "source IPA")
            for entry in entries:
                name = entry.filename
                total += entry.file_size
                if total > MAX_TOTAL_UNCOMPRESSED:
                    raise PrepareError("IPA expands beyond safety limit")
                parts = PurePosixPath(name).parts
                if len(parts) == 3 and parts[0] == "Payload" and parts[1].endswith(".app") and parts[2] == "Info.plist":
                    app_roots.add(name[:-len("Info.plist")])
            if len(app_roots) != 1:
                raise PrepareError("expected exactly one Payload/*.app bundle")
            app_root = next(iter(app_roots))
            plist = plistlib.loads(read_member(zin, app_root + "Info.plist", 4 * 1024 * 1024))
            if plist.get("CFBundleIdentifier") != "com.mojang.minecraftpe":
                raise PrepareError("IPA is not Minecraft Bedrock (bundle ID mismatch)")
            validate_minecraft_xal_redirect(plist)
            validate_minecraft_version_metadata(plist, args.minecraft_version)
            # Expose the app-owned package inbox through the iOS Files app.
            # These keys belong on the main Minecraft app Info.plist, not a framework plist.
            plist["UIFileSharingEnabled"] = True
            plist["LSSupportsOpeningDocumentsInPlace"] = True
            # Never infer a game version from the host app's bundle version.
            # The caller must explicitly pass the verified Minecraft version.
            plist.pop("BeModMinecraftVersion", None)
            if args.minecraft_version:
                plist["BeModMinecraftVersion"] = args.minecraft_version
            plist.pop("BeModReleaseFeedURL", None)
            plist.pop("BeModReleasePublicKeys", None)
            plist.pop("BeModHostVersion", None)
            plist.pop("BeModHostAPIVersion", None)
            plist.pop("BeModCommunityStoreCatalogURL", None)
            plist.pop("BeModCommunityStorePublicKeys", None)
            plist.pop("BeModHostReleaseFeedURL", None)
            plist.pop("BeModHostReleasePublicKeys", None)
            plist.pop("BeModCanonicalExecutableSHA256", None)
            plist.pop("BeModCanonicalExecutableFingerprintVersion", None)
            if args.release_feed_url:
                plist["BeModReleaseFeedURL"] = args.release_feed_url
                plist["BeModReleasePublicKeys"] = pinned_release_keys
                plist["BeModHostVersion"] = args.bemod_version
                plist["BeModHostAPIVersion"] = args.bemod_api_version
            if args.host_release_feed_url:
                plist["BeModHostReleaseFeedURL"] = args.host_release_feed_url
                plist["BeModHostReleasePublicKeys"] = pinned_release_keys
                plist["BeModHostVersion"] = args.bemod_version
                plist["BeModHostAPIVersion"] = args.bemod_api_version
            if args.community_store_catalog_url:
                plist["BeModCommunityStoreCatalogURL"] = args.community_store_catalog_url
                plist["BeModCommunityStorePublicKeys"] = pinned_release_keys
                plist["BeModHostVersion"] = args.bemod_version
                plist["BeModHostAPIVersion"] = args.bemod_api_version
            executable = plist.get("CFBundleExecutable")
            if not isinstance(executable, str) or "/" in executable or "\\" in executable:
                raise PrepareError("unsafe CFBundleExecutable")
            executable_path = app_root + executable
            patched_executable, inserted = patch_main_executable(read_member(zin, executable_path))
            plist.update(canonical_executable_fingerprint_metadata(patched_executable))
            patched_info_plist = plistlib.dumps(plist, fmt=plistlib.FMT_BINARY, sort_keys=False)
            framework_destinations = [(bootstrap, BOOTSTRAP[0]), (modmenu, MODMENU[0])]
            framework_destinations += [(item, item.name) for item in mod_frameworks]
            existing_names = set(zin.namelist())
            existing_kinds = {
                (entry.filename[:-1] if entry.filename.endswith("/") else entry.filename).casefold():
                    ("directory" if entry.filename.endswith("/") else "file")
                for entry in entries
            }
            for _, bundle_name in framework_destinations:
                root = (app_root + "Frameworks/" + bundle_name).casefold()
                if root in existing_kinds or any(name.startswith(root + "/") for name in existing_kinds):
                    raise PrepareError(f"{bundle_name} already exists in source IPA; refusing overwrite")
                components = root.split("/")
                if any(existing_kinds.get("/".join(components[:count])) == "file"
                       for count in range(1, len(components))):
                    raise PrepareError(f"source IPA has a file blocking {bundle_name} framework placement")

            # The Bootstrap reads this immutable resource from the signed app bundle.
            # Keep the order identical to the validated --mod-framework-zip arguments.
            load_order_path = app_root + "BedrockIOSMods/load-order.txt"
            load_order_key = load_order_path.casefold()
            load_order_directory_key = load_order_path.rsplit("/", 1)[0].casefold()
            if load_order_key in existing_kinds or load_order_directory_key in existing_kinds:
                raise PrepareError("BedrockIOSMods/load-order.txt already exists in source IPA; refusing overwrite")
            if existing_kinds.get(load_order_directory_key) == "file":
                raise PrepareError("source IPA has a file blocking the BedrockIOSMods resource directory")
            load_order_text = ("\n".join(mod_ids) + ("\n" if mod_ids else "")).encode("utf-8")

            with zipfile.ZipFile(temporary_output, "w", allowZip64=True) as zout:
                for entry in entries:
                    name = entry.filename
                    data = (
                        patched_executable if name == executable_path else
                        patched_info_plist if name == app_root + "Info.plist" else
                        read_member(zin, name) if not name.endswith("/") else b""
                    )
                    zout.writestr(entry, data)
                for framework_path, _ in framework_destinations:
                    for item in sorted(framework_path.rglob("*")):
                        relative = item.relative_to(framework_path.parent).as_posix()
                        arcname = app_root + "Frameworks/" + relative
                        if item.is_dir():
                            zout.writestr(arcname.rstrip("/") + "/", b"")
                        elif item.is_file():
                            zout.write(item, arcname)
                zout.writestr(app_root + "BedrockIOSMods/", b"")
                zout.writestr(load_order_path, load_order_text)

        with zipfile.ZipFile(temporary_output, "r") as check:
            corrupt = check.testzip()
            if corrupt:
                raise PrepareError(f"output ZIP CRC check failed: {corrupt}")
            patched = read_member(check, executable_path)
            output_plist = plistlib.loads(read_member(check, app_root + "Info.plist", 4 * 1024 * 1024))
            expected_canonical_digest = output_plist.get("BeModCanonicalExecutableSHA256")
            if not isinstance(expected_canonical_digest, str) or re.fullmatch(r"[0-9a-f]{64}", expected_canonical_digest) is None:
                raise PrepareError("output app is missing a valid canonical executable fingerprint")
            if canonical_executable_sha256(patched) != expected_canonical_digest:
                raise PrepareError("output app canonical executable fingerprint does not match its patched Mach-O")
            if output_plist.get("UIFileSharingEnabled") is not True or output_plist.get("LSSupportsOpeningDocumentsInPlace") is not True:
                raise PrepareError("output app Info.plist does not expose Documents to the iOS Files app")
            if output_plist.get("BeModMinecraftVersion") != args.minecraft_version:
                raise PrepareError("output app BeModMinecraftVersion metadata does not match the explicit packager argument")
            if args.host_release_feed_url:
                if output_plist.get("BeModHostReleaseFeedURL") != args.host_release_feed_url or output_plist.get("BeModHostReleasePublicKeys") != pinned_release_keys:
                    raise PrepareError("output app host update feed/key configuration does not match the explicit packager arguments")
                if output_plist.get("BeModHostVersion") != args.bemod_version or output_plist.get("BeModHostAPIVersion") != args.bemod_api_version:
                    raise PrepareError("output app BeMod host/API version metadata does not match the explicit host update arguments")
            elif any(key in output_plist for key in ("BeModHostReleaseFeedURL", "BeModHostReleasePublicKeys")):
                raise PrepareError("output app unexpectedly retained stale host update feed configuration")
            if args.community_store_catalog_url:
                if output_plist.get("BeModCommunityStoreCatalogURL") != args.community_store_catalog_url or output_plist.get("BeModCommunityStorePublicKeys") != pinned_release_keys:
                    raise PrepareError("output app community store configuration does not match the explicit packager arguments")
                if output_plist.get("BeModHostVersion") != args.bemod_version or output_plist.get("BeModHostAPIVersion") != args.bemod_api_version:
                    raise PrepareError("output app BeMod host/API version metadata does not match the explicit community store arguments")
            elif any(key in output_plist for key in ("BeModCommunityStoreCatalogURL", "BeModCommunityStorePublicKeys")):
                raise PrepareError("output app unexpectedly retained stale community store configuration")
            if args.release_feed_url:
                if output_plist.get("BeModReleaseFeedURL") != args.release_feed_url or output_plist.get("BeModReleasePublicKeys") != pinned_release_keys:
                    raise PrepareError("output app signed update configuration does not match the explicit packager arguments")
                if output_plist.get("BeModHostVersion") != args.bemod_version or output_plist.get("BeModHostAPIVersion") != args.bemod_api_version:
                    raise PrepareError("output app BeMod host/API version metadata does not match the explicit packager arguments")
            elif any(key in output_plist for key in ("BeModReleaseFeedURL", "BeModReleasePublicKeys")):
                raise PrepareError("output app unexpectedly retained stale MOD release feed configuration")
            if not args.host_release_feed_url and not args.release_feed_url and not args.community_store_catalog_url and any(key in output_plist for key in ("BeModHostVersion", "BeModHostAPIVersion")):
                raise PrepareError("output app unexpectedly retained stale BeMod host/API version metadata")
            if BOOTSTRAP_INSTALL_NAME not in macho_info(patched)["dylibs"]:
                raise PrepareError("Bootstrap load command missing from output executable")
            required = [BOOTSTRAP[0], MODMENU[0], *[x.name for x in mod_frameworks]]
            names = check.namelist()
            for bundle_name in required:
                prefix = app_root + "Frameworks/" + bundle_name + "/"
                if not any(name.startswith(prefix) for name in names):
                    raise PrepareError(f"output missing {bundle_name}")
            menu_binary = read_member(check, app_root + "Frameworks/" + MODMENU[0] + "/" + MODMENU[1])
            validate_modmenu_linkage(macho_info(menu_binary))
            if read_member(check, load_order_path, 8192) != load_order_text:
                raise PrepareError("embedded Bootstrap load-order resource verification failed")
            if load_order_text.decode("utf-8").splitlines() != mod_ids:
                raise PrepareError("embedded Bootstrap load-order IDs do not match packaged MODs")

        # Publish only after the complete archive has passed all structural checks.
        # O_EXCL prevents a concurrent process from having its file overwritten.
        commit_output_atomically(temporary_output, output)

    print("RESULT=PASS")
    print(f"OUTPUT={output}")
    print(f"BOOTSTRAP_LOAD_COMMAND={'already-present' if not inserted else 'inserted'}")
    print("EMBEDDED=BedrockBootstrap.framework,BedrockModMenu.framework")
    print(f"EMBEDDED_NATIVE_MODS={len(mod_frameworks)}")
    print(f"LOAD_ORDER_IDS={','.join(mod_ids) if mod_ids else '(empty)'}")
    print(f"MINECRAFT_VERSION={args.minecraft_version or '(not configured; game APIs fail closed)'}")
    print("SIGNING=REQUIRED (use authorized SideStore signing; output is not install-ready)")
    print("SOURCE_IPA=UNCHANGED")
    print("BUNDLE_ID=com.mojang.minecraftpe (same identity as original Minecraft)")
    print("INSTALL_WARNING=This is a single-install replacement for com.mojang.minecraftpe; installing it replaces/updates the official Minecraft app. Back up worlds first if they must be kept.")


if __name__ == "__main__":
    try:
        main()
    except (PrepareError, zipfile.BadZipFile, OSError, plistlib.InvalidFileException,
            KeyError, ValueError, UnicodeError) as error:
        print(f"STOP: {error}", file=sys.stderr)
        sys.exit(2)
