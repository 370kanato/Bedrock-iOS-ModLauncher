# Mach-O LC_LOAD_DYLIB editor

MachOLoadCommandEditor can add one LC_LOAD_DYLIB command to each slice of a thin or FAT Mach-O executable when the existing load-command header has sufficient zero padding. It does not move existing file data or change segment offsets. It validates the requested @rpath Framework install name, requires an existing @executable_path/Frameworks or @loader_path/Frameworks LC_RPATH in every slice, rejects malformed command tables and encrypted slices, detects an already-present dependency, checks header room in every slice, and refuses to overwrite any non-zero header padding.

Any successful edit marks the result requiresResign=true. If an LC_CODE_SIGNATURE existed, invalidatedExistingCodeSignature is true. The old signature blob is deliberately not treated as valid after the header change. This editor does not create a replacement CodeDirectory, CMS signature, CodeResources seal, provisioning profile, or entitlements.

The current editor only edits the main executable load-command table. It does not copy Framework bundles into the IPA, rewrite ZIP entries, update resource seals, or sign/install the result. An IPA patch pipeline must use a real signing backend after this edit and then re-run IPAArchiveInspector.


The editor is a conservative source implementation only. It has not been compiled or run against a real app executable. A successful edit only means the load command was inserted into zero header padding and the expected Framework run path was present; it does not prove that dyld will load the Framework or that signing/provisioning will succeed.
