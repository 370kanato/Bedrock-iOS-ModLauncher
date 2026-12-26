# IPA embedded Framework and signing-layout inspection

IPAEmbeddedFrameworkInspector scans the selected app's top-level Frameworks directory without modifying the IPA.

It reports each direct child .framework bundle's Info.plist identity, executable name, expected @rpath install name, CodeDirectory identifier and Team Identifier metadata, plus whether _CodeSignature/CodeResources exists and parses as a property list. It also reports Framework bundles outside the app-level Frameworks directory and loose .dylib files in that directory.

The app-level _CodeSignature/CodeResources file is checked for the expected resource-seal plist structure. These are structural checks only. They do not calculate CodeDirectory page hashes, verify CMS signatures/certificate chains, validate entitlements against a provisioning profile, establish Team ID trust, or prove dyld can load the binary. A matching Team Identifier string is not cryptographic proof.

An IPA with no embedded Frameworks is valid input to this inspector; missing CodeResources is reported rather than silently treated as verified. A future patcher must re-sign nested code from the inside out and then sign the containing app, regenerating resource seals.


IPAArchiveInspector now includes this report and attaches an IPASigningPlan. The plan orders embedded Frameworks and dylibs deepest-first, then app extensions, then the main app. It does not sign anything. See SIGNING_BACKEND_AUDIT.md for why SideSign/CodeSignKit are not currently adopted as dependencies.
Standalone .dylib paths are reported but intentionally excluded from the iOS signing plan; the project uses proper .framework bundles for third-party native code. The signing plan is not proof that a framework is actually loaded by the game. A MOD Framework may be loaded by the Bootstrap via CFBundle after startup and therefore need not be a direct dependency of the Minecraft executable.

IPAArchiveInspector also runs a read-only Mach-O preflight for the expected `@rpath/BedrockBootstrap.framework/BedrockBootstrap` load command. It reports per-slice header padding and encryption state. A positive result only says the load-command bytes appear to fit; it does not edit the executable, repair `__LINKEDIT`, rebuild CodeDirectory hashes, regenerate CMS signatures, or prove the app will install.

Framework executables are streamed to bounded temporary files and inspected through mapped Data to reduce peak memory. The report includes whether the binary exports `_BIModGetRegistration`, and whether its install name is referenced by the main executable. A MOD in the Bootstrap load-order must have the entry export; ordinary app frameworks are not required to export it.
