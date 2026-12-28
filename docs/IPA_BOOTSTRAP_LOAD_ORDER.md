# Bootstrap activation and embedded fallback order

The IPA packager writes a dependency-first default MOD order as UTF-8 lines at `BedrockIOSMods/load-order.txt` inside the app bundle before the final signature is generated. This file is immutable after signing and is the fallback selection used when the in-app user selection file does not exist.

At Minecraft startup, the Bootstrap first checks the Minecraft app container at `Library/Application Support/BedrockIOSMods/activation-order.txt`. The built-in ModMenu writes this file atomically when the user changes next-launch selections. If the file is absent, Bootstrap falls back to the signed IPA resource `BedrockIOSMods/load-order.txt`. If the user file exists but is unsafe or malformed, Bootstrap fails closed for the MOD startup batch; it does not silently fall back to the embedded defaults.

The in-app ModMenu stores explicitly enabled root MOD IDs in the sibling `activation.json`. It resolves required dependencies from the embedded manifest catalog and writes the resulting dependency-first list to `activation-order.txt`. This selection change does not require rebuilding the IPA; it takes effect on the next Minecraft process launch. This is not hot reload.

A separate launcher app still cannot read or write Minecraft's private activation files because the apps have separate sandboxes unless an explicitly configured shared App Group is established. The built-in ModMenu runs inside Minecraft and is the component that updates these files.

The IPA packager still must embed, sign, and install native MOD Frameworks. Adding, removing, or updating a native executable Framework requires IPA reconstruction, signing, and reinstalling. A data/resource-only MOD may eventually use a separate import path, but that path must be implemented and validated independently.

IPABootstrapLoadOrderInspector validates the embedded fallback file's UTF-8, size, ID syntax, uniqueness, 32-MOD limit, and existence of a matching app-level embedded Framework bundle whose CFBundleIdentifier equals the MOD ID. Each enabled MOD Framework must also have CodeDirectory Team ID metadata matching the host app and a structurally valid _CodeSignature/CodeResources plist; this is metadata inspection only, not cryptographic signature verification.

The C Bootstrap accepts at most 32 unique MOD IDs and rejects order files larger than 8 KiB, unsafe/non-regular files, duplicate IDs, missing Frameworks, and ambiguous Framework bundle identifiers. It resolves the matching top-level Frameworks by CFBundleIdentifier and verifies the registration export when loading. Startup work is deferred to the main queue rather than loading additional Frameworks during dyld constructor execution. If startup validation fails, no MOD batch is enabled and Minecraft continues without native MODs.
