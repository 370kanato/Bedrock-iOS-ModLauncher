#!/usr/bin/env python3
"""One-shot, read-only Minecraft IPA evidence bundle for a-Shell.

Runs the repository's existing static inspectors once and aggregates their JSON.
It never builds, signs, patches, installs, or executes the IPA.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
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


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("ipa")
    ap.add_argument("--slot-va", default="0x111996960",
                    help="Known chained-fixup slot VA (default: current 1.26.71 finding)")
    ap.add_argument("--bl-target-va", default="0x10fbc1418",
                    help="Known stub VA for direct BL xref scan")
    ap.add_argument("--output-dir", default="BeMod_IPA_OneShot_Report")
    a = ap.parse_args()
    ipa = Path(a.ipa).expanduser().resolve()
    if not ipa.is_file():
        ap.error("IPA file not found: " + str(ipa))
    tools = Path(__file__).resolve().parent
    # Self-bootstrap analyzer dependencies; user downloads only this runner.
    raw_base = "https://raw.githubusercontent.com/370kanato/Bedrock-iOS-ModLauncher/feature/bemod-settings-files-optimization-20261229/Tools/"
    dependencies = [
        "disassemble_minecraft_lifecycle.py",
        "inspect_minecraft_ipa.py",
        "resolve_macho_chained_slot.py",
        "find_macho_arm64_bl_xrefs.py",
    ]
    for name in dependencies:
        target = tools / name
        if not target.is_file():
            request = urllib.request.Request(raw_base + name, headers={"User-Agent": "BeMod-OneShot-Analyzer"})
            with urllib.request.urlopen(request, timeout=60) as response:
                payload = response.read(8 * 1024 * 1024 + 1)
            if len(payload) > 8 * 1024 * 1024:
                raise RuntimeError("analyzer dependency exceeds size limit: " + name)
            target.write_bytes(payload)
    outdir = Path(a.output_dir).expanduser().resolve()
    outdir.mkdir(parents=True, exist_ok=True)
    bundle = {
        "report_type": "BeMod read-only IPA static evidence bundle",
        "ipa": str(ipa),
        "scope": "Static inspection only; no build/test/sign/patch/install/device validation.",
        "runs": {}
    }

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
    bundle["runs"]["direct_bl_xrefs"] = run(
        "direct_bl_xrefs", [sys.executable, "find_macho_arm64_bl_xrefs.py", str(ipa),
                            "--target-va", a.bl_target_va], tools)
    bundle["runs"]["lifecycle_disassembly"] = run(
        "lifecycle_disassembly", [sys.executable, "disassemble_minecraft_lifecycle.py",
                                  str(ipa), str(evfile)], tools)

    # Preserve the previously discovered ADRP/LDR candidate as explicitly unresolved.
    bundle["known_unresolved_candidate"] = {
        "adrp_va": "0x105bb78b0",
        "intervening_instruction": "0xf943f508 at 0x105bb78b4 writes x8",
        "status": "REJECTED_AS_PROVEN_REFERENCE",
        "reason": "The earlier scanner output still reports a candidate despite this intervening x8 write. Treat scanner output as untrusted until fixed and independently decoded.",
        "do_not_infer": ["_dispatch_async callsite", "caller identity", "thread", "queue consumer", "safe hook"]
    }
    bundle["limitations"] = [
        "This bundle aggregates existing bounded analyzers; it is not a complete ARM64 disassembler or symbolic executor.",
        "No indirect BLR/BR dataflow, full register propagation, complete CFG, or all non-text references are resolved.",
        "Objective-C method end boundaries remain heuristic; C++ factory/store semantics and runtime thread/lifetime are not proven.",
        "A chained-fixup import proves a slot binding, not that a specific code path calls it.",
        "No safe Minecraft gameplay API or hook is established by this report."
    ]
    json_path = outdir / "report.json"
    json_path.write_text(json.dumps(bundle, indent=2, ensure_ascii=False), encoding="utf-8")
    lines = [
        "# BeMod IPA one-shot static report", "",
        f"- IPA: `{ipa.name}`",
        "- Scope: read-only static inspection; no build, test, signing, patching, installation, or device validation.",
        "", "## Run status", ""
    ]
    for name, result in bundle["runs"].items():
        lines.append(f"- **{name}:** {result['status']}")
        if result["status"] == "error":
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
                      "runs": {k: v["status"] for k, v in bundle["runs"].items()}},
                     indent=2))


if __name__ == "__main__":
    main()
