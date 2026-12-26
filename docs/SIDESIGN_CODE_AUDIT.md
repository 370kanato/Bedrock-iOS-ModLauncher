# SideSign / CodeSignKit source audit

Audit date: 2026-12-26

## Finding

SideSign is not merely an IPA unzip/rezip helper. Its public Swift source contains an AppBundleSigner that:
- parses an app bundle and its PlugIns app extensions;
- writes the selected provisioning profile into the app / extension bundle;
- derives signing entitlements from the selected profile and the app's existing entitlements;
- rewrites keychain access-group prefixes to the selected profile's Team Identifier;
- calls CodeSignKit's CodeSigner.sign for the complete app bundle.

The audited CodeSignKit source explicitly collects embedded Framework bundles and Mach-O dynamic libraries, signs them before app extensions, and signs the main app last. It sorts nested code deepest-first. For bundle directories it generates _CodeSignature/CodeResources; then it signs the executable and writes the signed Mach-O back. This is a useful, source-visible implementation of the required nested-code signing order.

Sources:
- https://github.com/SideStore/SideSign
- https://github.com/SideStore/SideSign/blob/main/Sources/CodeSigning/CodeSignerAPI.swift
- https://github.com/mahee96/CodeSignKit/blob/main/Sources/CodeSigner.swift

## What this solves and what it does not

It materially improves the available on-device IPA resigning path: source exists for embedded Framework/dylib signing, extension signing, app signing, provisioning profile embedding, and CodeResources generation.

It does not inject a MOD Framework, add LC_LOAD_DYLIB to Minecraft's main executable, prove that the resulting IPA installs on iOS 27, or make Minecraft expose a stable MOD API. The user's separate loader/injection stage remains necessary.

The audited SideSign code also does not establish that Minecraft/Xbox authentication will keep working. Its entitlement preparation maps app keychain groups to the selected profile Team ID; that is not equivalent to restoring Mojang's original App Store Keychain access group. HyniSign's separate Keychain interception approach must not be treated as solved by ordinary re-signing.

## Licensing and dependency risk

- SideSign's README declares GPL-3.0.
- The SideSign Package.swift depends on CodeSignKit, GSACryptoKit, libdeflate, AnisetteKit and swift-crypto. Several dependencies are referenced by moving main / master branches.
- CodeSignKit's repository contains an AGPL-3.0 LICENSE.
- The SideSign repository did not expose a root LICENSE file at the conventional path during this audit, despite the README's GPL-3.0 declaration.

Because the signing engine includes an AGPL-licensed dependency, embedding SideSign/CodeSignKit into this launcher may impose strong source-distribution obligations and the declared license relationship needs review. Do not add these packages as dependencies or copy their source into this private project until the distribution/licensing choice is explicit. A private repository does not automatically resolve obligations if a binary is later distributed.

## Build and operational constraints

- SideSign's Package.swift requires Swift tools 6.0 and targets iOS 15+.
- CodeSignKit's Package.swift uses Swift tools 5.9 and has an OpenSSL XCFramework binary target on Darwin.
- SideSign's README documents an on-device Swift package integration route, but compiling the current app on this user's iPhone-only setup has not been demonstrated.
- BuildBox 2.2.0 is still distributed as an unsigned IPA; its app implementation source was not available in the public repository tree during this audit. Its signing and injection behavior therefore remains unaudited.

## Decision for this project

1. Keep the custom IPA parser and CodeDirectory metadata inspector as independent read-only components.
2. Treat SideSign/CodeSignKit as the strongest source-visible signing-engine candidate, but do not vendor or link it until license compatibility and on-device build feasibility are resolved.
3. If a compatible license or permission is obtained, test its nested Framework signing behavior on a harmless sample app before any Minecraft IPA.
4. Keep Minecraft launch, Microsoft/Xbox login, and native MOD execution as separate acceptance gates.
5. Never upload or hand a user's private signing key to an unreviewed service.
