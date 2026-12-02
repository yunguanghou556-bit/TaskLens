#!/usr/bin/env python3
"""Compare Debug vs Release DEX classes and inspect R8 outputs for ML Kit / plugin symbols."""

import argparse
import os
import re
import subprocess
import sys
import tempfile
import zipfile

KEYWORDS = (
    "mlkit",
    "google_mlkit",
    "firebase/components",
    "TextRegistrar",
    "VisionCommonRegistrar",
    "CommonComponentRegistrar",
    "ChineseTextRecognizerOptions",
    "TextRecognition",
    "TextRecognizer",
    "InputImageConverter",
    "MlKitInitProvider",
    "MlKitComponentDiscoveryService",
)

CRITICAL_CLASSES = (
    "Lcom/google_mlkit_text_recognition/GoogleMlKitTextRecognitionPlugin;",
    "Lcom/google_mlkit_text_recognition/TextRecognizer;",
    "Lcom/google_mlkit_commons/InputImageConverter;",
    "Lcom/google/mlkit/vision/text/TextRecognition;",
    "Lcom/google/mlkit/vision/text/chinese/ChineseTextRecognizerOptions;",
    "Lcom/google/mlkit/vision/text/chinese/ChineseTextRecognizerOptions$Builder;",
    "Lcom/google/mlkit/vision/text/internal/TextRegistrar;",
    "Lcom/google/mlkit/vision/common/internal/VisionCommonRegistrar;",
    "Lcom/google/mlkit/common/internal/CommonComponentRegistrar;",
    "Lcom/google/mlkit/common/internal/MlKitInitProvider;",
    "Lcom/google/mlkit/common/internal/MlKitComponentDiscoveryService;",
    "Lcom/tasklens/app/ocr/OcrDiagnosticChannel;",
)


def extract_dex_classes(apk_path: str, dexdump_bin: str) -> set[str]:
    classes: set[str] = set()
    if not os.path.isfile(apk_path) or not os.path.isfile(dexdump_bin):
        return classes

    with tempfile.TemporaryDirectory() as tmpdir:
        with zipfile.ZipFile(apk_path, "r") as zf:
            dex_names = sorted(n for n in zf.namelist() if re.fullmatch(r"classes\d*\.dex", n))
            for dex_name in dex_names:
                dex_file = zf.extract(dex_name, tmpdir)
                proc = subprocess.run(
                    [dexdump_bin, "-f", dex_file],
                    capture_output=True,
                    encoding="utf-8",
                    errors="replace",
                    check=False,
                )
                for line in (proc.stdout or "").splitlines():
                    m = re.search(r"Class descriptor\s*:\s*'([^']+)'", line)
                    if m:
                        classes.add(m.group(1))
    return classes


def filter_relevant(lines: list[str], limit: int = 120) -> list[str]:
    matched = [
        line
        for line in lines
        if any(k.lower() in line.lower() for k in KEYWORDS)
    ]
    return matched[:limit]


def main() -> int:
    parser = argparse.ArgumentParser(description="Debug vs Release ML Kit R8 audit")
    parser.add_argument("--debug-apk", required=True)
    parser.add_argument("--release-apk", required=True)
    parser.add_argument("--mapping-dir", required=True)
    parser.add_argument("--dexdump", required=True)
    parser.add_argument("--report", required=True)
    args = parser.parse_args()

    report_lines: list[str] = []
    report_lines.append("=== 1. R8 Mapping / Missing Rules / Usage Inspection ===")
    for filename in ("missing_rules.txt", "usage.txt", "mapping.txt"):
        fpath = os.path.join(args.mapping_dir, filename)
        report_lines.append(f"--- {filename}: {'EXISTS' if os.path.isfile(fpath) else 'NOT_FOUND'} ({fpath}) ---")
        if os.path.isfile(fpath):
            with open(fpath, "r", encoding="utf-8", errors="replace") as f:
                content_lines = f.read().splitlines()
            if filename == "missing_rules.txt":
                report_lines.extend(content_lines[:100] if content_lines else ["(empty)"])
            else:
                relevant = filter_relevant(content_lines, limit=120)
                report_lines.append(f"relevant_lines_shown={len(relevant)} (total_file_lines={len(content_lines)})")
                report_lines.extend(relevant)

    report_lines.append("")
    report_lines.append("=== 2. Debug vs Release DEX Critical Class Check ===")
    debug_classes = extract_dex_classes(args.debug_apk, args.dexdump)
    release_classes = extract_dex_classes(args.release_apk, args.dexdump)
    report_lines.append(f"debug_total_classes={len(debug_classes)}, release_total_classes={len(release_classes)}")

    for cls in CRITICAL_CLASSES:
        in_debug = cls in debug_classes
        in_release = cls in release_classes
        java_name = cls[1:-1].replace("/", ".")
        mapped_to = None
        stripped = False
        mapping_path = os.path.join(args.mapping_dir, "mapping.txt")
        usage_path = os.path.join(args.mapping_dir, "usage.txt")
        if not in_release and os.path.isfile(mapping_path):
            prefix = f"{java_name} -> "
            with open(mapping_path, "r", encoding="utf-8", errors="replace") as mf:
                for mline in mf:
                    if mline.startswith(prefix):
                        mapped_to = mline.strip().split(" -> ", 1)[1].rstrip(":")
                        break
        if os.path.isfile(usage_path):
            with open(usage_path, "r", encoding="utf-8", errors="replace") as uf:
                for uline in uf:
                    if uline.strip().rstrip(":") == java_name:
                        stripped = True
                        break
        status = (
            "KEPT_VERBATIM"
            if in_release
            else (f"RENAMED_TO:{mapped_to}" if mapped_to else ("STRIPPED_IN_USAGE" if stripped else "NOT_IN_RELEASE_DEX"))
        )
        report_lines.append(f"  {cls}: debug={in_debug}, release_exact={in_release}, r8_status={status}")

    debug_mlkit = sorted(c for c in debug_classes if "mlkit" in c.lower())
    release_mlkit = sorted(c for c in release_classes if "mlkit" in c.lower())
    report_lines.append("")
    report_lines.append(f"debug_mlkit_class_count={len(debug_mlkit)}, release_mlkit_class_count={len(release_mlkit)}")
    only_in_debug = sorted(set(debug_mlkit) - set(release_mlkit))
    report_lines.append(f"mlkit_classes_stripped_or_renamed_count={len(only_in_debug)}")
    for cls in only_in_debug[:80]:
        report_lines.append(f"  - {cls}")

    report_lines.append("")
    report_lines.append("=== 3. ComponentRegistrar Constructor Check in R8 usage.txt ===")
    registrar_names = (
        "com.google.mlkit.common.internal.CommonComponentRegistrar",
        "com.google.mlkit.vision.common.internal.VisionCommonRegistrar",
        "com.google.mlkit.vision.text.internal.TextRegistrar",
    )
    usage_path = os.path.join(args.mapping_dir, "usage.txt")
    stripped_registrar_members: list[str] = []
    if os.path.isfile(usage_path):
        current_cls = None
        with open(usage_path, "r", encoding="utf-8", errors="replace") as uf:
            for uline in uf:
                if not uline.startswith(" "):
                    header = uline.strip().rstrip(":")
                    current_cls = header if header in registrar_names else None
                    if current_cls:
                        stripped_registrar_members.append(f"CLASS_STRIPPED: {current_cls}")
                elif current_cls is not None:
                    stripped_registrar_members.append(f"  {current_cls} -> {uline.strip()}")
    if stripped_registrar_members:
        report_lines.extend(stripped_registrar_members)
    else:
        report_lines.append("ALL_MLKIT_REGISTRAR_CONSTRUCTORS_AND_METHODS_KEPT=PASS")

    os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
    text = "\n".join(report_lines) + "\n"
    with open(args.report, "w", encoding="utf-8") as f:
        f.write(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
