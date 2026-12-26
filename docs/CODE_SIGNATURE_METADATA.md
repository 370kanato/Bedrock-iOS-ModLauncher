# Embedded iOS code-signature metadata inspection

The CodeSignatureBlobInspector parses the embedded SuperBlob and CodeDirectory metadata from a Mach-O code-signature blob.

It reports:
- CodeDirectory identifier and optional Team Identifier.
- CodeDirectory flags, hash type/size, page-size exponent, code/special slot counts and code limit.
- Presence of requirements, XML entitlements, DER entitlements and CMS signature blobs.

It validates blob/index bounds, duplicate offsets, CodeDirectory string offsets and hash-slot ranges.

**This is metadata parsing, not signature verification.** It does not recompute page hashes, verify CMS cryptographic signatures or certificate chains, check Apple trust, decode/authorize entitlements, validate provisioning profiles, establish that the Team ID matches the host app, or prove that dyld will load a Framework. A CodeDirectory Team Identifier is merely a string read from the signed blob until cryptographic verification is implemented.

For an IPA modification pipeline, all nested executable code must be signed in the correct order and then the containing app must be signed. Editing any signed executable invalidates its prior signature.
