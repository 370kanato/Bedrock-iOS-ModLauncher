# BeMod Community MOD Store and GitHub Distribution

This is the publishing contract for the in-game MOD Store. The host app never trusts catalogue-provided keys. The catalogue is signed with an Ed25519 private key; the matching 32-byte public key is embedded into the host IPA at packaging time.

## Two supported installation routes

1. **GitHub Releases + Files:** a creator publishes a .bemod asset on GitHub Releases. A player downloads it in Safari, saves it to Files, then uses Minecraft → BeMod → Mods → Import (or places it in Documents/BedrockIOSMods/Incoming). The normal manifest, archive, permission and compatibility checks still run.
2. **In-game Store:** a signed catalogue lists the GitHub repository and a direct GitHub artifact URL. The Store downloads the artifact, enforces the signed size and SHA-256, checks the package ID/version against the catalogue, and then sends it through the same permission-review/import path.

Both routes install into the same package store. Installed packages are managed together in Mods; no host IPA rebuild is required for ordinary WASM MOD updates.

## Catalogue payload

The catalogue is JSON. The signed bytes are the UTF-8 encoding of the payload serialized with sorted keys, compact separators, and no ASCII escaping. tools/sign_bemod_community_catalog.py creates the envelope using exactly that serialization.

    {
      "schemaVersion": 1,
      "sequence": 1,
      "channel": "stable",
      "entries": [
        {
          "id": "org.example.hello",
          "name": "Hello BeMod",
          "description": "A small example MOD.",
          "version": "1.0.0",
          "publisher": "Example Creator",
          "repositoryURL": "https://github.com/example/hello-bemod",
          "artifactURL": "https://github.com/example/hello-bemod/releases/download/v1.0.0/hello.bemod",
          "artifactSize": 123456,
          "sha256": "REPLACE_WITH_64_HEX_CHAR_SHA256",
          "minecraftVersions": ["1.26.71.01"],
          "requiredAPIVersion": "1.0.0"
        }
      ]
    }

Requirements:
- IDs are unique within a catalogue; publish one current version per MOD ID.
- sequence is a positive, monotonically increasing integer. Never reuse or decrease it.
- channel is stable or beta.
- Artifact URL must use HTTPS and a supported GitHub download host. GitHub Releases asset redirects are restricted to GitHub's documented asset hosts.
- The artifact byte size and SHA-256 must match the exact uploaded .bemod.
- The signed catalogue must list the actual package ID/version and exact Minecraft build(s). The app also checks the downloaded package identity against the signed listing.
- requiredAPIVersion, when present, must exactly match the host API version.
- Permission prompts are always shown by the package importer. Catalogue signature is not permission consent.

The HTTP file is an envelope:

    {
      "keyID": "bemod-store-2026",
      "payloadBase64": "BASE64_OF_EXACT_PAYLOAD_BYTES",
      "signatureBase64": "BASE64_ED25519_SIGNATURE"
    }

## Signing key

Keep the Ed25519 private key offline or in a protected CI secret. Never commit it to GitHub or embed it in the IPA. Only the 32-byte raw public key (Base64) is embedded.

Example using Python cryptography to create a key pair once:

    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
    from cryptography.hazmat.primitives.serialization import Encoding, PrivateFormat, PublicFormat, NoEncryption
    import base64, os
    key = Ed25519PrivateKey.generate()
    private = key.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())
    public = key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
    open("bemod-store-private.key", "w").write(base64.b64encode(private).decode())
    os.chmod("bemod-store-private.key", 0o600)
    print("Public key:", base64.b64encode(public).decode())

Sign a catalogue:

    python3 tools/sign_bemod_community_catalog.py \
      --key-id bemod-store-2026 \
      --private-key-file bemod-store-private.key \
      --input catalog.payload.json \
      --output catalog.envelope.json

Upload catalog.envelope.json to a stable HTTPS URL, preferably the raw file URL in the MOD catalogue repository. Publish each .bemod as a GitHub Release asset.

## Configure the host IPA

The packager accepts:
- --community-store-catalog-url https://raw.githubusercontent.com/OWNER/REPO/BRANCH/catalog.envelope.json
- one or more --release-public-key KEY_ID=BASE64_PUBLIC_KEY options.

The same pinned public key ring is used for signed MOD catalogues and the signed MOD release feed. Example:

    python3 tools/prepare_minecraft_ipa_dual.py \
      --ipa Minecraft.ipa \
      --bootstrap-framework-zip BedrockBootstrap-framework.zip \
      --modmenu-framework-zip BedrockModMenu-framework.zip \
      --minecraft-version 1.26.71.01 \
      --bemod-version 0.1.0 \
      --bemod-api-version 1.0.0 \
      --community-store-catalog-url https://raw.githubusercontent.com/OWNER/REPO/main/catalog.envelope.json \
      --release-public-key bemod-store-2026=BASE64_PUBLIC_KEY \
      --output Minecraft-BeMod.ipa

A catalogue URL and key are not configured by default. Until a host IPA is packaged with the URL and public key, the in-game Store displays setup guidance and the GitHub → Files → Import route remains usable.

## BeMod host IPA update channel

Host updates use a separate signed feed and anti-replay state from MOD updates:
- --host-release-feed-url
- --release-public-key (pinned key ring)
- --bemod-version and --bemod-api-version.

The signed release manifest must use componentID: "bemod.host", artifact.format: "ipa", and a signed HTTPS artifact URL/size/SHA-256. The IPA is downloaded to Documents/BedrockIOSMods/HostUpdates; the user installs it explicitly using SideStore or another authorized installer. The running app bundle is never replaced by BeMod itself.

Create the signed envelope with tools/sign_bemod_release_manifest.py. For a host update payload, set componentID to bemod.host, channel to stable/beta, increment sequence monotonically, set version to the new BeMod SemVer, include the exact supportedMinecraftBuilds, and set artifact to the IPA URL, exact byte size, SHA-256, and format ipa. Example:

    python3 tools/sign_bemod_release_manifest.py \
      --key-id bemod-host-2026 \
      --private-key-file bemod-store-private.key \
      --input bemod-host-release.json \
      --output bemod-host-release.envelope.json

The host release key ring is embedded separately as BeModHostReleasePublicKeys, and host anti-replay state is stored separately from MOD release state.

See COMMUNITY_MOD_ECOSYSTEM.md for the broader product contract.
