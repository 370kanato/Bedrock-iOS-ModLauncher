#!/usr/bin/env python3
"""One-shot, read-only Minecraft IPA evidence bundle for a-Shell.

Refreshes every analyzer dependency from the pinned immutable project commit on each run,
then aggregates their JSON. It never builds, signs, patches, installs, or
executes the IPA.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import urllib.request
import zipfile


def run(label, argv, cwd):
    p = subprocess.run(argv, cwd=cwd, text=True, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE)
    if p.returncode != 0:
        return {"status": "error", "exit_code": p.returncode,
                "stderr": p.stderr[-12000:], "stdout_tail": p.stdout[-4000:]}
    try:
        return {"status": "ok", "data": json.loads(p.stdout)}
    except json.JSONDecodeError:
        return {"status": "error", "exit_code": 0,
                "stderr": "Tool did not emit valid JSON",
                "stdout_tail": p.stdout[-12000:]}


def status_summary(result):
    """Return a readable status for both leaf runs and grouped sub-runs."""
    if isinstance(result, dict) and "status" in result:
        return result["status"]
    if isinstance(result, dict):
        return ", ".join(
            f"{key}={value.get('status', 'missing-status')}"
            for key, value in result.items() if isinstance(value, dict)
        ) or "no-status"
    return "invalid-result"


def refresh_dependency(raw_base, tools, name):
    """Download to a temporary sibling and atomically replace stale local code."""
    request = urllib.request.Request(
        raw_base + name, headers={"User-Agent": "BeMod-OneShot-Analyzer"})
    with urllib.request.urlopen(request, timeout=60) as response:
        payload = response.read(8 * 1024 * 1024 + 1)
    if not payload or len(payload) > 8 * 1024 * 1024:
        raise RuntimeError("invalid analyzer dependency size: " + name)
    if not payload.startswith(b"#!/usr/bin/env python3"):
        raise RuntimeError("unexpected analyzer dependency content: " + name)
    target = tools / name
    temporary = tools / (name + ".download")
    try:
        temporary.write_bytes(payload)
        os.replace(temporary, target)
    finally:
        if temporary.exists():
            temporary.unlink()
    return {"sha256": hashlib.sha256(payload).hexdigest(),
            "bytes": len(payload), "source": raw_base + name}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("ipa")
    ap.add_argument("--slot-va", default="0x111996960",
                    help="Known chained-fixup slot VA (default: current 1.26.71 finding)")
    ap.add_argument("--bl-target-va", default="0x10fbc1418",
                    help="Known stub VA for direct BL xref scan")
    ap.add_argument("--output-dir", default="BeMod_IPA_OneShot_Report")
    ap.add_argument("--only-pthread-create", action="store_true",
                    help="run only the targeted pthread_create caller/start-routine analysis")
    ap.add_argument("--selectors",
                    default="startApp,shutdownApp,getMinecraftGame,.cxx_construct,.cxx_destruct",
                    help="Comma-separated Objective-C selectors for lifecycle disassembly")
    a = ap.parse_args()
    ipa = Path(a.ipa).expanduser().resolve()
    if not ipa.is_file():
        ap.error("IPA file not found: " + str(ipa))
    tools = Path(__file__).resolve().parent
    raw_base = ("https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/"
                "4082d7a2b2957cac049d458dcbeb636099e47d40/Tools/")
    full_dependencies = [
        "disassemble_minecraft_lifecycle.py",
        "inspect_minecraft_ipa.py",
        "resolve_macho_chained_slot.py",
        "find_macho_arm64_bl_xrefs.py",
        "find_macho_arm64_ivar_offset_refs.py",
        "disassemble_macho_functions.py",
        "find_macho_import_callers.py",
        "inspect_macho_stubs.py",
        "trace_minecraft_indirect_branches.py",
    ]
    dependencies = (
        ["disassemble_minecraft_lifecycle.py", "find_macho_import_callers.py"]
        if a.only_pthread_create else full_dependencies
    )
    # Always refresh: existing a-Shell copies may predate decoder fixes.
    dependency_versions = {
        name: refresh_dependency(raw_base, tools, name) for name in dependencies
    }
    outdir = Path(a.output_dir).expanduser().resolve()
    outdir.mkdir(parents=True, exist_ok=True)
    bundle = {
        "report_type": "BeMod read-only IPA static evidence bundle",
        "ipa": str(ipa),
        "scope": "Static inspection only; no build/test/sign/patch/install/device validation.",
        "analyzer_dependencies": dependency_versions,
        "runs": {}
    }

    if a.only_pthread_create:
        result = run(
            "pthread_create_callers",
            [sys.executable, "find_macho_import_callers.py", str(ipa),
             "--symbol", "_pthread_create", "--before", "32", "--after", "12",
             "--max-callsites", "64"],
            tools
        )
        bundle["runs"]["pthread_create_callers"] = result
        if result.get("status") != "ok":
            raise SystemExit("pthread_create analysis failed; inspect report.json.")
        data = result["data"]
        (outdir / "pthread_create_callers.json").write_text(
            json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        (outdir / "report.json").write_text(
            json.dumps(bundle, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        lines = [
            "# Focused pthread_create analysis", "",
            "IPA: " + ipa.name,
            "Import stubs: " + str(data.get("stub_count", 0)),
            "Direct callsites: " + str(data.get("callsite_count", 0)),
            "Full bounded caller windows: pthread_create_callers.json",
            "", "Callsite summary", ""
        ]
        for item in data.get("callsites", []):
            provenance = item.get("third_argument_x2_provenance", {})
            target = (provenance.get("address") or provenance.get("candidate_slot_va")
                      or provenance.get("literal_va") or "unresolved")
            lines.append(
                item["callsite_va"] + " caller " + item["caller_start"] + "-"
                + item["caller_end_exclusive"] + "; x2 "
                + provenance.get("status", "unknown") + " -> " + target
            )
        (outdir / "README_REPORT.md").write_text("\\n".join(lines) + "\\n", encoding="utf-8")
        archive_path = outdir.with_suffix(".zip")
        with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for item in sorted(outdir.iterdir()):
                if item.is_file():
                    archive.write(item, arcname=outdir.name + "/" + item.name)
        print("\\n".join(lines))
        print(json.dumps({"status": "complete", "output_dir": str(outdir),
                          "archive": str(archive_path),
                          "files": ["pthread_create_callers.json", "report.json", "README_REPORT.md"]},
                         indent=2))
        return

    evidence = run("ipa_inspection", [sys.executable, "inspect_minecraft_ipa.py", str(ipa)], tools)
    bundle["runs"]["ipa_inspection"] = evidence
    if evidence["status"] != "ok":
        raise SystemExit("IPA inspection failed; see report JSON.")
    evfile = outdir / "ipa_inspection.json"
    evfile.write_text(json.dumps(evidence["data"], indent=2, ensure_ascii=False), encoding="utf-8")

    slot = int(a.slot_va, 0)
    segments = evidence["data"].get("mach_o", {}).get("segments", [])
    seg = next((s for s in segments
                if int(s.get("vm_address", "0"), 0) <= slot <
                   int(s.get("vm_address", "0"), 0) + int(s.get("vm_size", 0))), None)
    if seg:
        bundle["runs"]["chained_slot"] = run(
            "chained_slot", [sys.executable, "resolve_macho_chained_slot.py", str(ipa),
                             "--segment-name", seg["name"], "--slot-va", hex(slot)], tools)
    else:
        bundle["runs"]["chained_slot"] = {
            "status": "skipped", "reason": "slot VA is not inside a segment in current IPA evidence"}

    # Resolve every pointer slot referenced by the decoded import stubs.
    # Slot VAs are computed from each stub's ADRP page plus its LDR byte offset.
    stub_slot_vas = [
        0x111996770,  # 0x10fbbee2c
        0x1119963a8,  # 0x10fbc0c8c
        0x111996960,  # 0x10fbc1418; known _dispatch_async slot
        0x111994610,  # 0x10fbc1eb0
        0x111994618,  # 0x10fbc1ebc
    ]
    bundle["runs"]["chained_stub_slots"] = {}
    for stub_slot in stub_slot_vas:
        slot_segment = next((s for s in segments
            if int(s.get("vm_address", "0"), 0) <= stub_slot <
               int(s.get("vm_address", "0"), 0) + int(s.get("vm_size", 0))), None)
        if slot_segment:
            bundle["runs"]["chained_stub_slots"][hex(stub_slot)] = run(
                "chained_stub_slot",
                [sys.executable, "resolve_macho_chained_slot.py", str(ipa),
                 "--segment-name", slot_segment["name"], "--slot-va", hex(stub_slot)], tools)
        else:
            bundle["runs"]["chained_stub_slots"][hex(stub_slot)] = {
                "status": "skipped", "reason": "slot VA is not inside a segment"}
    bundle["runs"]["direct_bl_xrefs"] = run(
        "direct_bl_xrefs", [sys.executable, "find_macho_arm64_bl_xrefs.py", str(ipa),
                            "--target-va", a.bl_target_va], tools)
    bundle["runs"]["lifecycle_disassembly"] = run(
        "lifecycle_disassembly", [sys.executable, "disassemble_minecraft_lifecycle.py",
                                  str(ipa), str(evfile), "--selectors", a.selectors], tools)

    # Resolve pthread_create through the Mach-O indirect-symbol table, then
    # inspect only its direct BL callers and the x2 start-routine argument.
    bundle["runs"]["pthread_create_callers"] = run(
        "pthread_create_callers",
        [sys.executable, "find_macho_import_callers.py", str(ipa),
         "--symbol", "_pthread_create", "--before", "32", "--after", "12",
         "--max-callsites", "64"],
        tools)

    # Resolve ivar offset globals from current IPA metadata, not hardcoded addresses.
    wanted_ivars = {"_minecraftGame", "_platform", "mCreateGame", "mMainQueue"}
    ivar_targets = []
    for cls in evidence["data"].get("mach_o", {}).get("objc_class_metadata", {}).get("classes", []):
        if cls.get("name") != "minecraftpeViewControllerBase":
            continue
        for ivar in cls.get("ivars", []):
            if ivar.get("name") in wanted_ivars and ivar.get("offset_storage_address"):
                ivar_targets.append((ivar["name"], ivar["offset_storage_address"]))
    ivar_args = []
    for name, address in ivar_targets:
        ivar_args.extend(["--target", name + "=" + address])
    if ivar_args:
        bundle["runs"]["ivar_offset_refs"] = run(
            "ivar_offset_refs", [sys.executable, "find_macho_arm64_ivar_offset_refs.py",
                                 str(ipa)] + ivar_args, tools)
    else:
        bundle["runs"]["ivar_offset_refs"] = {
            "status": "skipped", "reason": "requested ivar offset storage addresses not found"}

    # Expand the function context around factory, queue, and lifecycle helper targets.
    # These direct-call destinations were observed in the supplied 1.26.71 evidence.
    deep_addresses = [
        "0x107c22014",
        "0x107c21ed0",
        "0x107c21f08",
        "0x107c12b20",
        "0x107c12b40",
        "0x107c21f70",
        "0x107c126d0",
        "0x107c12634",
        "0x107c21ebc",
        "0x10002082c",
        "0x100020754",
        "0x10001e628",
        "0x10001e668",
        "0x10001e410",
        "0x100022418",
        "0x103465c28",
        # Follow unconditional branch veneers to their implementation addresses.
        "0x10fbc1418",
        "0x10fbc0c8c",
        "0x10fbc1ebc",
        "0x10fbc1eb0",
        "0x10fbc4960",
        "0x10fbc4e40",
        "0x10fbc70c0",
        "0x10fbc71c0",
        "0x10fbbee2c",
        "0x107c117c4",
        "0x107c117c0",
        "0x107c21fbc",
        "0x107c115a4",
        "0x107c10ccc",
    ]
    deep_args = [sys.executable, "disassemble_macho_functions.py", str(ipa),
                 "--max-instructions", "256"]
    for address in deep_addresses:
        deep_args.extend(["--address", address])
    bundle["runs"]["deep_function_windows"] = run(
        "deep_function_windows", deep_args, tools)

    # Inventory every BLR/BR site in __TEXT,__text and trace common register
    # setup patterns without requiring Capstone in a-Shell.
    bundle["runs"]["indirect_branches"] = run(
        "indirect_branches",
        [sys.executable, "trace_minecraft_indirect_branches.py", str(ipa),
         "--before", "24", "--after", "8", "--max-results", "5000"],
        tools)

    # Inspect import/branch veneers in __TEXT,__stubs, outside __text.
    stub_addresses = [
        "0x10fbbee2c", "0x10fbc0c8c", "0x10fbc1418", "0x10fbc1eb0",
        "0x10fbc1ebc", "0x10fbc4960", "0x10fbc4e40", "0x10fbc70c0",
        "0x10fbc71c0", "0x10fae6c00", "0x10fbc2348"
    ]
    stub_args = [sys.executable, "inspect_macho_stubs.py", str(ipa)]
    for address in stub_addresses:
        stub_args.extend(["--address", address])
    bundle["runs"]["stub_windows"] = run("stub_windows", stub_args, tools)
    bundle["known_unresolved_candidate"] = {
        "adrp_va": "0x105bb78b0",
        "intervening_instruction": "0xf943f508 at 0x105bb78b4 writes x8",
        "status": "REJECTED_AS_PROVEN_REFERENCE",
        "reason": "The earlier scanner output still reports a candidate despite this intervening x8 write. Treat scanner output as untrusted until fixed and independently decoded.",
        "do_not_infer": ["_dispatch_async callsite", "caller identity", "thread", "queue consumer", "safe hook"]
    }
    bundle["limitations"] = [
        "This bundle aggregates bounded analyzers; it is not a complete ARM64 disassembler or symbolic executor.",
        "No indirect BLR/BR dataflow, full register propagation, complete CFG, or all non-text references are resolved.",
        "Lifecycle disassembly uses LC_FUNCTION_STARTS when present; function-start metadata is not a complete CFG and does not prove C++ factory/store semantics or runtime thread/lifetime.",
        "A chained-fixup import proves a slot binding, not that a specific code path calls it.",
        "No safe Minecraft gameplay API or hook is established by this report."
    ]
    json_path = outdir / "report.json"
    json_path.write_text(json.dumps(bundle, indent=2, ensure_ascii=False), encoding="utf-8")
    lines = [
        "# BeMod IPA one-shot static report", "",
        f"- IPA: `{ipa.name}`",
        "- Scope: read-only static inspection; no build, test, signing, patching, installation, or device validation.",
        "", "## Analyzer dependency SHA-256", ""
    ]
    for name, metadata in dependency_versions.items():
        lines.append(f"- `{name}`: `{metadata['sha256']}`")
    lines += ["", "## Run status", ""]
    for name, result in bundle["runs"].items():
        status = status_summary(result)
        lines.append(f"- **{name}:** {status}")
        if isinstance(result, dict) and result.get("status") == "error":
            lines.append("  - Error: " + result.get("stderr", "unknown")[:500].replace("\n", " "))
    lines += ["", "## Confirmed interpretation guard", "",
              "The candidate at 0x105bb78b0 is rejected as proof of a GOT reference because x8 is overwritten at 0x105bb78b4 before the reported LDR. Do not infer a dispatch call from it.",
              "", "## Limitations", ""] + [f"- {x}" for x in bundle["limitations"]]
    lines += ["", "## Files", "", "- `report.json`: combined evidence and tool outputs",
              "- `ipa_inspection.json`: complete IPA/Mach-O inspector output", ""]
    (outdir / "README_REPORT.md").write_text("\n".join(lines), encoding="utf-8")
    archive_path = outdir.with_suffix(".zip")
    with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for item in sorted(outdir.iterdir()):
            if item.is_file():
                archive.write(item, arcname=outdir.name + "/" + item.name)
    print(json.dumps({"status": "complete", "output_dir": str(outdir),
                      "archive": str(archive_path),
                      "files": ["report.json", "ipa_inspection.json", "README_REPORT.md"],
                      "runs": {k: status_summary(v) for k, v in bundle["runs"].items()}},
                     indent=2))


if __name__ == "__main__":
    main()
