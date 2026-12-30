#!/usr/bin/env python3
"""Sign a BeMod release manifest with an offline Ed25519 private key.

Requires: python3 -m pip install cryptography
The private key file contains Base64 of exactly 32 raw Ed25519 private-key bytes.
"""
import argparse
import base64
import json
import os
import re
from pathlib import Path
from urllib.parse import urlparse

try:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
except ImportError:
    raise SystemExit("Install the dependency: python3 -m pip install cryptography")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--key-id", required=True)
    parser.add_argument("--private-key-file", required=True)
    parser.add_argument("--input", required=True, help="release manifest JSON payload")
    parser.add_argument("--output", required=True, help="signed envelope JSON output")
    parser.add_argument("--print-public-key", action="store_true")
    args = parser.parse_args()

    if not re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,63}", args.key_id):
        raise SystemExit("Invalid key ID")
    key_path = Path(args.private_key_file)
    if key_path.is_symlink() or not key_path.is_file():
        raise SystemExit("Private key must be a regular, non-symlink file")
    if os.name == "posix" and (key_path.stat().st_mode & 0o077):
        raise SystemExit("Private key file permissions must be 0600 or stricter")
    raw = base64.b64decode(key_path.read_text(encoding="ascii").strip(), validate=True)
    if len(raw) != 32:
        raise SystemExit("Raw Ed25519 private key must be exactly 32 bytes")

    manifest = json.loads(Path(args.input).read_text(encoding="utf-8"))
    if manifest.get("schemaVersion") != 1 or manifest.get("channel") not in ("stable", "beta"):
        raise SystemExit("Unsupported release manifest schema or channel")
    if not isinstance(manifest.get("sequence"), int) or manifest["sequence"] <= 0:
        raise SystemExit("sequence must be a positive integer")
    if not re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,127}", manifest.get("componentID", "")):
        raise SystemExit("Invalid componentID")
    if not re.fullmatch(r"[0-9]+\\.[0-9]+\\.[0-9]+", manifest.get("version", "")):
        raise SystemExit("version must be MAJOR.MINOR.PATCH")
    artifact = manifest.get("artifact")
    if not isinstance(artifact, dict):
        raise SystemExit("artifact is required")
    parsed = urlparse(artifact.get("url", ""))
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.fragment:
        raise SystemExit("artifact.url must be HTTPS without credentials or fragment")
    fmt = artifact.get("format")
    if fmt not in ("bemod", "zip", "ipa"):
        raise SystemExit("artifact.format must be bemod, zip, or ipa")
    if manifest["componentID"] == "bemod.host" and fmt != "ipa":
        raise SystemExit("bemod.host releases must use an IPA artifact")
    maximum = 2 * 1024 * 1024 * 1024 if fmt == "ipa" else 512 * 1024 * 1024
    if not isinstance(artifact.get("size"), int) or not (0 < artifact["size"] <= maximum):
        raise SystemExit("artifact.size is outside the allowed range")
    if not re.fullmatch(r"[0-9a-fA-F]{64}", artifact.get("sha256", "")):
        raise SystemExit("artifact.sha256 must contain 64 hexadecimal characters")
    builds = manifest.get("supportedMinecraftBuilds", [])
    if not isinstance(builds, list) or not builds or any(not isinstance(x, str) or not x for x in builds):
        raise SystemExit("supportedMinecraftBuilds must list at least one exact Minecraft build")

    payload = json.dumps(manifest, ensure_ascii=False, sort_keys=True,
                         separators=(",", ":")).encode("utf-8")
    key = Ed25519PrivateKey.from_private_bytes(raw)
    envelope = {
        "keyID": args.key_id,
        "payloadBase64": base64.b64encode(payload).decode("ascii"),
        "signatureBase64": base64.b64encode(key.sign(payload)).decode("ascii"),
    }
    Path(args.output).write_text(json.dumps(envelope, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    if args.print_public_key:
        public = key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
        print("Public key Base64:", base64.b64encode(public).decode("ascii"))


if __name__ == "__main__":
    main()
