#!/usr/bin/env python3
"""Sign a BeMod community store catalogue payload with an offline Ed25519 key.

Requires: python3 -m pip install cryptography
The private key file contains Base64 of exactly 32 raw Ed25519 private-key bytes.
"""
import argparse
import base64
import json
import os
from pathlib import Path

try:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
except ImportError:
    raise SystemExit("Install the dependency: python3 -m pip install cryptography")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--key-id", required=True)
    parser.add_argument("--private-key-file", required=True)
    parser.add_argument("--input", required=True, help="catalogue payload JSON (not an envelope)")
    parser.add_argument("--output", required=True, help="signed envelope JSON output")
    parser.add_argument("--print-public-key", action="store_true")
    args = parser.parse_args()

    if not (args.key_id and len(args.key_id) <= 64 and
            all(c.islower() or c.isdigit() or c in "._-" for c in args.key_id)):
        raise SystemExit("Invalid key ID")
    key_path = Path(args.private_key_file)
    if key_path.is_symlink() or not key_path.is_file():
        raise SystemExit("Private key must be a regular, non-symlink file")
    if os.name == "posix" and (key_path.stat().st_mode & 0o077):
        raise SystemExit("Private key file permissions must be 0600 or stricter")
    raw = base64.b64decode(key_path.read_text(encoding="ascii").strip(), validate=True)
    if len(raw) != 32:
        raise SystemExit("Raw Ed25519 private key must be exactly 32 bytes")
    payload_obj = json.loads(Path(args.input).read_text(encoding="utf-8"))
    payload = json.dumps(payload_obj, ensure_ascii=False, sort_keys=True,
                         separators=(",", ":")).encode("utf-8")
    key = Ed25519PrivateKey.from_private_bytes(raw)
    signature = key.sign(payload)
    envelope = {
        "keyID": args.key_id,
        "payloadBase64": base64.b64encode(payload).decode("ascii"),
        "signatureBase64": base64.b64encode(signature).decode("ascii"),
    }
    Path(args.output).write_text(json.dumps(envelope, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    if args.print_public_key:
        public = key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
        print("Public key Base64:", base64.b64encode(public).decode("ascii"))


if __name__ == "__main__":
    main()
