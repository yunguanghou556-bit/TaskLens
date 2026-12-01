#!/usr/bin/env python3
"""Verify 16 KB ZIP alignment and 64-bit ELF LOAD segment alignment for TaskLens APK."""

import argparse
import os
import subprocess
import sys
import tempfile
import zipfile


def run_cmd(cmd: list[str]) -> tuple[int, str]:
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    output = (proc.stdout or "") + (proc.stderr or "")
    return proc.returncode, output


def check_elf_load_alignment(llvm_readelf: str, so_path: str) -> tuple[bool, list[str]]:
    code, output = run_cmd([llvm_readelf, "-lW", so_path])
    lines = [f"--- Checking {so_path} ---"]
    if code != 0:
        lines.append(f"ERROR: llvm-readelf exited with {code}: {output.strip()}")
        return False, lines

    load_count = 0
    failed = False
    for raw_line in output.splitlines():
        stripped = raw_line.strip()
        if stripped.startswith("Type") or stripped.startswith("LOAD"):
            lines.append(raw_line)
        parts = stripped.split()
        if parts and parts[0] == "LOAD":
            load_count += 1
            align_str = parts[-1]
            align_val = int(align_str, 16) if align_str.startswith("0x") else int(align_str)
            if align_val < 0x4000:
                lines.append(f"FAIL: LOAD alignment {align_str} ({align_val}) < 16384 (0x4000)")
                failed = True

    if load_count == 0:
        lines.append("ERROR: No ELF LOAD segments found.")
        return False, lines

    if not failed:
        lines.append("PASS: All ELF LOAD segments >= 16 KB (0x4000)")
    return not failed, lines


def main() -> int:
    parser = argparse.ArgumentParser(description="TaskLens 16 KB APK alignment verifier")
    parser.add_argument("--apk", required=True, help="Path to app-release.apk")
    parser.add_argument("--zipalign", required=True, help="Path to zipalign binary")
    parser.add_argument("--readelf", required=True, help="Path to llvm-readelf binary")
    parser.add_argument("--report", required=True, help="Output report file path")
    args = parser.parse_args()

    if not os.path.isfile(args.apk):
        print(f"Release APK not found: {args.apk}", file=sys.stderr)
        return 1

    report_lines: list[str] = ["=== 1. zipalign -c -P 16 -v 4 ==="]
    zip_code, zip_out = run_cmd([args.zipalign, "-c", "-P", "16", "-v", "4", args.apk])
    report_lines.append(zip_out.strip())
    if zip_code != 0:
        report_lines.append(f"ZIPALIGN_CHECK=FAIL (exit={zip_code})")
        os.makedirs(os.path.dirname(args.report), exist_ok=True)
        with open(args.report, "w", encoding="utf-8") as f:
            f.write("\n".join(report_lines) + "\n")
        print("\n".join(report_lines))
        return 1
    report_lines.append("ZIPALIGN_CHECK=PASS")
    report_lines.append("")
    report_lines.append("=== 2. 64-bit ELF LOAD Segment Alignment Check ===")

    all_passed = True
    extracted_count = 0
    with tempfile.TemporaryDirectory() as tmpdir:
        with zipfile.ZipFile(args.apk, "r") as zf:
            target_entries = sorted(
                name
                for name in zf.namelist()
                if (name.startswith("lib/arm64-v8a/") or name.startswith("lib/x86_64/"))
                and name.endswith(".so")
            )
            if not target_entries:
                report_lines.append("ERROR: No 64-bit .so entries found in APK.")
                all_passed = False
            for entry in target_entries:
                extracted_count += 1
                out_path = zf.extract(entry, tmpdir)
                passed, details = check_elf_load_alignment(args.readelf, out_path)
                report_lines.extend(details)
                if not passed:
                    all_passed = False

    report_lines.append("")
    report_lines.append(f"TOTAL_64BIT_SO_CHECKED={extracted_count}")
    report_lines.append(f"OVERALL_16KB_ELF_CHECK={'PASS' if all_passed else 'FAIL'}")

    report_text = "\n".join(report_lines) + "\n"
    os.makedirs(os.path.dirname(args.report), exist_ok=True)
    with open(args.report, "w", encoding="utf-8") as f:
        f.write(report_text)

    print(report_text)
    return 0 if all_passed else 1


if __name__ == "__main__":
    sys.exit(main())
