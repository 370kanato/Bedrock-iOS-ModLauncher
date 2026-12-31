#!/usr/bin/env python3
"""Static, read-only report of Minecraft iOS XAL callback implementation hints.

This report does not prove which callback path executes at runtime. It gathers
Mach-O dependency names and printable-string references from minecraftpe and
Xal.framework so an exact-build review can prioritize the relevant code paths.
"""
import json
import plistlib
import re
import sys
import zipfile
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from prepare_minecraft_ipa_dual import macho_info
from summarize_ipa_identity import inspect_ipa as inspect_identity

TOKENS = (
    "ASWebAuthenticationSession",
    "ASAuthorizationController",
    "SFAuthenticationSession",
    "WKWebView",
    "UIWebView",
    "SFSafariViewController",
    "AuthenticationServices",
    "SafariServices",
    "WebKit",
    "callbackURLScheme",
    "callbackWithCustomScheme",
    "openURL",
    "openURLContexts",
    "application:openURL",
    "application:openURL:options:",
    "openURL:options:completionHandler:",
    "canOpenURL:",
    "scene:openURLContexts",
    "ms-xal-",
    "XalPlatformWebSetEventHandler",
    "WebViewPlatformOperation",
    "XalUserSignIn",
    "XalSignIn",
    "Sisu",
    "redirectUri",
    "redirect_uri",
    "xalAuth",
    "com.microsoft.xal",
    "kSecAttrAccessGroup",
    "SecItemAdd",
    "SecItemCopyMatching",
    "SecItemUpdate",
    "SecItemDelete",
)


def matching_strings(data, limit=80):
    """Return prioritized printable-string evidence containing relevant tokens."""
    lowered = tuple(token.casefold() for token in TOKENS)
    matches = []
    for found in re.finditer(rb"[\x20-\x7e]{4,}", data):
        value = found.group().decode("ascii", errors="replace")
        folded = value.casefold()
        matched = [token for token, key in zip(TOKENS, lowered) if key in folded]
        if matched:
            matches.append({
                "offset": hex(found.start()),
                "tokens": matched,
                "string": value[:240],
            })
    priority = {token: index for index, token in enumerate(TOKENS)}
    matches.sort(key=lambda item: (
        min(priority[token] for token in item["tokens"]),
        int(item["offset"], 16),
    ))
    return {
        "totalMatches": len(matches),
        "truncated": len(matches) > limit,
        "items": matches[:limit],
    }

def find_app_info(archive):
    candidates = [
        name for name in archive.namelist()
        if name.startswith("Payload/") and name.endswith(".app/Info.plist")
        and len(PurePosixPath(name).parts) == 3
    ]
    if len(candidates) != 1:
        raise ValueError(f"expected one Payload/*.app/Info.plist, found {len(candidates)}")
    return candidates[0]


def build_report(ipa_path):
    with zipfile.ZipFile(ipa_path, "r") as archive:
        info_path = find_app_info(archive)
        app_root = info_path[:-len("Info.plist")]
        plist = plistlib.loads(archive.read(info_path))
        executable = plist.get("CFBundleExecutable")
        if not isinstance(executable, str) or not executable or "/" in executable:
            raise ValueError("invalid CFBundleExecutable in Info.plist")
        xal_framework_root = app_root + "Frameworks/Xal.framework/"
        targets = {
            "minecraftpe": app_root + executable,
            "Xal.framework": xal_framework_root + "Xal",
        }
        try:
            xal_framework_plist = plistlib.loads(archive.read(xal_framework_root + "Info.plist"))
            xal_framework_info = {
                key: xal_framework_plist.get(key)
                for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion")
                if xal_framework_plist.get(key) is not None
            }
        except KeyError:
            xal_framework_info = None
        except plistlib.InvalidFileException as error:
            xal_framework_info = {"parseError": str(error)}
        schemes = []
        for entry in plist.get("CFBundleURLTypes", []):
            if isinstance(entry, dict) and isinstance(entry.get("CFBundleURLSchemes"), list):
                schemes.extend(x for x in entry["CFBundleURLSchemes"] if isinstance(x, str))

        report = {
            "bundleIdentifier": plist.get("CFBundleIdentifier"),
            "shortVersion": plist.get("CFBundleShortVersionString"),
            "buildVersion": plist.get("CFBundleVersion"),
            "urlSchemes": sorted(set(schemes)),
            "xalFrameworkInfo": xal_framework_info,
            "binaries": {},
            "limitations": [
                "Static string/dependency presence is not proof that a code path executes.",
                "Absence of a string does not prove the API is unused; symbols may be stripped or dynamically resolved.",
                "A final coexistence decision still needs an exact-build callback trace or a controlled two-app test.",
            ],
        }
        for label, member in targets.items():
            try:
                data = archive.read(member)
            except KeyError:
                report["binaries"][label] = {"present": False}
                continue
            try:
                info = macho_info(data)
                dependencies = info.get("dylibs", [])
            except Exception as error:
                dependencies = []
                parse_error = str(error)
            else:
                parse_error = None
            binary_report = {
                "present": True,
                "dependencies": dependencies,
                "matchingStrings": matching_strings(data),
            }
            if parse_error:
                binary_report["machoParseError"] = parse_error
            report["binaries"][label] = binary_report
        try:
            identity = inspect_identity(ipa_path)
            signing = identity.get("machO", {}).get("embeddedSignature")
            report["signing"] = signing
            report["embeddedProvisioningProfilePresent"] = identity.get(
                "infoPlist", {}
            ).get("embeddedProvisioningProfilePresent")
            entitlements = signing.get("selectedEntitlements") if isinstance(signing, dict) else None
            report["keychainAccessGroups"] = (
                entitlements.get("keychain-access-groups")
                if isinstance(entitlements, dict)
                else None
            )
        except Exception as error:
            report["signingParseError"] = str(error)
        return report


def main():
    if len(sys.argv) != 2:
        print("Usage: python3 Tools/ipa_xal_callback_report.py <Minecraft.ipa>", file=sys.stderr)
        return 2
    try:
        report = build_report(sys.argv[1])
    except (OSError, ValueError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
