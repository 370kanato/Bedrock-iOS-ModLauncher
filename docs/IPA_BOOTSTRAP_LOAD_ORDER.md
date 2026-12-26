# Embedded Bootstrap load order

The launcher computes dependency-first MOD order and exports it as plain UTF-8 lines at BedrockIOSMods/load-order.txt inside the app bundle. The file is included before the final app signature is generated. The injected Bootstrap reads this immutable file from the main bundle during its constructor, finds matching top-level Frameworks by CFBundleIdentifier (which MOD package inspection requires to equal mod.json id), and loads them in that order.

IPABootstrapLoadOrderInspector validates the file's UTF-8, size, ID syntax, uniqueness, 32-MOD limit, and existence of a matching app-level embedded Framework bundle whose CFBundleIdentifier equals the MOD ID. Each enabled MOD Framework must also have CodeDirectory Team ID metadata matching the host app and a structurally valid _CodeSignature/CodeResources plist; this is metadata inspection only, not cryptographic signature verification.

The load order is immutable after signing. Changing enabled MODs requires the launcher to rebuild the IPA, regenerate the load-order file, re-sign, and reinstall. This is not a live shared preference: the launcher and Minecraft have separate app sandboxes, and this project has not established a shared App Group entitlement. The runtime C API can disable/re-enable Frameworks once running, but no in-game toggle UI exists yet.

The launcher cannot edit Minecraft's app container after installation. It must write this file into the IPA before signing. The file is therefore a build-time selection, not a shared live preference.

Each load-order ID must resolve to exactly one top-level Framework. The Framework's CFBundleIdentifier must match the MOD ID, and its arm64 binary must export `_BIModGetRegistration`; ambiguous duplicate IDs or a missing entry symbol are rejected before the IPA is accepted.

The C Bootstrap accepts at most 32 unique MOD IDs and rejects load-order files larger than 8 KiB, unsafe/non-regular files, duplicate IDs, missing Frameworks, and ambiguous Framework bundle identifiers. It also verifies the Framework registration export when loading. If startup validation fails, no MOD batch is enabled and Minecraft continues without native MODs.
