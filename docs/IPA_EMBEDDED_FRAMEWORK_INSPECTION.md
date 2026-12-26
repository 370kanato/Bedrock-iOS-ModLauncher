# IPA embedded Framework and signing-layout inspection

IPAEmbeddedFrameworkInspector scans the selected app's top-level Frameworks directory without modifying the IPA.

It reports each direct child .framework bundle's Info.plist identity, executable name, expected @rpath install name, CodeDirectory identifier and Team Identifier metadata, plus whether _CodeSignature/CodeResources exists and parses as a property list. It also reports Framework bundles outside the app-level Frameworks directory and loose .dylib files in that directory.

The app-level _CodeSignature/CodeResources file is checked for the expected resource-seal plist structure. These are structural checks only. They do not calculate CodeDirectory page hashes, verify CMS signatures/certificate chains, validate entitlements against a provisioning profile, establish Team ID trust, or prove dyld can load the binary. A matching Team Identifier string is not cryptographic proof.

An IPA with no embedded Frameworks is valid input to this inspector; missing CodeResources is reported rather than silently treated as verified. A future patcher must re-sign nested code from the inside out and then sign the containing app, regenerating resource seals.
