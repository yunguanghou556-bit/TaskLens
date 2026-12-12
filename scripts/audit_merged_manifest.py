#!/usr/bin/env python3
"""Audit the final :app Release merged AndroidManifest.xml and backup XML rules."""

import argparse
import glob
import os
import sys
import xml.etree.ElementTree as ET

ANDROID_NS = "{http://schemas.android.com/apk/res/android}"
EXPECTED_PACKAGE = "com.tasklens.mobile"
if os.getenv("GITHUB_EVENT_NAME") == "pull_request" or not os.getenv("GITHUB_ACTIONS"):
    EXPECTED_PACKAGE += ".unsignedtest" if not os.getenv("ANDROID_KEYSTORE_PATH") else ""
REQUIRED_PERMISSIONS = [
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.SCHEDULE_EXACT_ALARM",
    "android.permission.RECEIVE_BOOT_COMPLETED",
    "android.permission.VIBRATE",
    "android.permission.INTERNET",
]
FORBIDDEN_PERMISSIONS = [
    "android.permission.SYSTEM_ALERT_WINDOW",
    "android.permission.READ_EXTERNAL_STORAGE",
    "android.permission.ACCESS_FINE_LOCATION",
]
REQUIRED_BACKUP_DOMAINS = {"database", "sharedpref", "file", "root"}


def find_app_merged_manifest(repo_root: str, explicit_path: str | None) -> str | None:
    if explicit_path:
        return explicit_path if os.path.isfile(explicit_path) else None

    search_roots = [
        os.path.join(repo_root, "build", "app", "intermediates"),
        os.path.join(repo_root, "android", "app", "build", "intermediates"),
    ]
    candidates: list[str] = []
    for root in search_roots:
        if not os.path.isdir(root):
            continue
        for pattern in (
            os.path.join(root, "merged_manifest", "release", "**", "AndroidManifest.xml"),
            os.path.join(root, "merged_manifests", "release", "**", "AndroidManifest.xml"),
        ):
            for match in glob.glob(pattern, recursive=True):
                norm = match.replace("\\", "/")
                if "aapt_friendly" in norm:
                    continue
                candidates.append(match)

    if not candidates:
        return None
    # Prefer processReleaseManifest exact output when multiple exist
    candidates.sort(key=lambda p: (0 if "processReleaseManifest" in p else 1, p))
    return candidates[0]


def attr(elem: ET.Element, name: str) -> str | None:
    return elem.get(f"{ANDROID_NS}{name}")


def audit_xml_excludes(xml_path: str, expected_sections: list[str]) -> tuple[bool, list[str]]:
    lines: list[str] = []
    if not os.path.isfile(xml_path):
        lines.append(f"  FILE_STATUS=MISSING ({xml_path})")
        return False, lines

    lines.append(f"  FILE_STATUS=EXISTS ({xml_path})")
    try:
        tree = ET.parse(xml_path)
    except ET.ParseError as exc:
        lines.append(f"  XML_PARSE=FAIL ({exc})")
        return False, lines

    root = tree.getroot()
    ok = True
    for section in expected_sections:
        section_nodes = [root] if root.tag == section else root.findall(section)
        if not section_nodes:
            lines.append(f"  SECTION <{section}>=MISSING")
            ok = False
            continue
        domains: set[str] = set()
        for node in section_nodes:
            for exc_node in node.findall("exclude"):
                domain = exc_node.get("domain")
                path = exc_node.get("path")
                if domain:
                    domains.add(domain)
                lines.append(f"  <{section}> exclude domain={domain or 'UNKNOWN'} path={path or 'UNKNOWN'}")
        missing_domains = sorted(REQUIRED_BACKUP_DOMAINS - domains)
        if missing_domains:
            lines.append(f"  <{section}> MISSING_EXCLUDES={','.join(missing_domains)}")
            ok = False
        else:
            lines.append(f"  <{section}> EXCLUDE_CHECK=PASS")
    return ok, lines


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit TaskLens Release merged AndroidManifest.xml")
    parser.add_argument("--repo-root", default=".", help="Repository root path")
    parser.add_argument("--manifest", default=None, help="Explicit merged AndroidManifest.xml path")
    parser.add_argument("--report", required=True, help="Output audit report file")
    args = parser.parse_args()

    repo_root = os.path.abspath(args.repo_root)
    manifest_path = find_app_merged_manifest(repo_root, args.manifest)

    lines: list[str] = []
    hard_failures: list[str] = []

    lines.append("=== 1. Final :app Release Merged Manifest ===")
    if not manifest_path:
        lines.append("MANIFEST_PATH=NOT_FOUND")
        lines.append("AUDIT_RESULT=FAIL (missing :app release merged manifest)")
        os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
        with open(args.report, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        print("\n".join(lines))
        return 1

    lines.append(f"MANIFEST_PATH={manifest_path}")

    try:
        tree = ET.parse(manifest_path)
    except ET.ParseError as exc:
        lines.append(f"MANIFEST_PARSE=FAIL ({exc})")
        os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
        with open(args.report, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        print("\n".join(lines))
        return 1

    root = tree.getroot()
    package_name = root.get("package") or "UNKNOWN"
    lines.append(f"MANIFEST_PACKAGE={package_name}")
    if package_name != EXPECTED_PACKAGE:
        hard_failures.append(f"unexpected package={package_name} (expected {EXPECTED_PACKAGE})")

    lines.append("")
    lines.append("=== 2. All uses-permission & uses-permission-sdk-23 Nodes ===")
    perm_names: list[str] = []
    sdk23_perm_names: list[str] = []
    for node in root.findall("uses-permission"):
        name = attr(node, "name") or "UNKNOWN"
        max_sdk = attr(node, "maxSdkVersion")
        perm_names.append(name)
        suffix = f" maxSdkVersion={max_sdk}" if max_sdk else ""
        lines.append(f"uses-permission: {name}{suffix}")
    for node in root.findall("uses-permission-sdk-23"):
        name = attr(node, "name") or "UNKNOWN"
        sdk23_perm_names.append(name)
        lines.append(f"uses-permission-sdk-23: {name}")
    if not perm_names and not sdk23_perm_names:
        lines.append("NONE_FOUND (unexpected for TaskLens)")
        hard_failures.append("no uses-permission nodes found in merged manifest")

    all_perms = set(perm_names) | set(sdk23_perm_names)

    lines.append("")
    lines.append("=== 3. Permission Policy Audit ===")
    for req in REQUIRED_PERMISSIONS:
        present = req in all_perms
        lines.append(f"REQUIRED {req}: {'PRESENT' if present else 'MISSING'}")
        if not present:
            hard_failures.append(f"missing required permission {req}")

    for forb in FORBIDDEN_PERMISSIONS:
        present = forb in all_perms
        lines.append(f"FORBIDDEN {forb}: {'PRESENT (VIOLATION)' if present else 'ABSENT (PASS)'}")
        if present:
            hard_failures.append(f"forbidden permission present: {forb}")

    extra_perms = sorted(all_perms - set(REQUIRED_PERMISSIONS) - set(FORBIDDEN_PERMISSIONS))
    if extra_perms:
        lines.append(f"ADDITIONAL_MERGED_PERMISSIONS ({len(extra_perms)}):")
        for extra in extra_perms:
            lines.append(f"  - {extra}")
    else:
        lines.append("ADDITIONAL_MERGED_PERMISSIONS: NONE")

    lines.append("")
    lines.append("=== 4. <application> Backup & Extraction Attributes ===")
    app_node = root.find("application")
    if app_node is None:
        lines.append("APPLICATION_NODE=UNKNOWN (missing)")
        hard_failures.append("missing <application> node")
        allow_backup = None
        full_backup = None
        data_extraction = None
    else:
        if attr(app_node, "usesCleartextTraffic") != "false":
            hard_failures.append("Cleartext traffic must be disabled")
        allow_backup = attr(app_node, "allowBackup")
        full_backup = attr(app_node, "fullBackupContent")
        data_extraction = attr(app_node, "dataExtractionRules")
        lines.append(f"android:allowBackup={allow_backup if allow_backup is not None else 'UNKNOWN'}")
        lines.append(f"android:fullBackupContent={full_backup if full_backup is not None else 'UNKNOWN'}")
        lines.append(f"android:dataExtractionRules={data_extraction if data_extraction is not None else 'UNKNOWN'}")

        if allow_backup != "false":
            hard_failures.append(f"android:allowBackup must be 'false', got {allow_backup or 'UNKNOWN'}")
        if not full_backup:
            hard_failures.append("android:fullBackupContent is UNKNOWN")
        if not data_extraction:
            hard_failures.append("android:dataExtractionRules is UNKNOWN")

    lines.append("")
    lines.append("=== 5. Backup Exclusion XML Verification ===")
    res_xml_dir = os.path.join(repo_root, "android", "app", "src", "main", "res", "xml")
    data_rules_path = os.path.join(res_xml_dir, "data_extraction_rules.xml")
    backup_rules_path = os.path.join(res_xml_dir, "backup_rules.xml")

    lines.append("Android 12+ dataExtractionRules:")
    data_ok, data_lines = audit_xml_excludes(data_rules_path, ["cloud-backup", "device-transfer"])
    lines.extend(data_lines)
    if not data_ok:
        hard_failures.append("data_extraction_rules.xml missing or incomplete")

    lines.append("Android 11- fullBackupContent:")
    backup_ok, backup_lines = audit_xml_excludes(backup_rules_path, ["full-backup-content"])
    lines.extend(backup_lines)
    if not backup_ok:
        hard_failures.append("backup_rules.xml missing or incomplete")

    lines.append("")
    lines.append("=== 6. BOOT_COMPLETED Receiver Audit ===")
    boot_receivers: list[str] = []
    if app_node is not None:
        for receiver in app_node.findall("receiver"):
            r_name = attr(receiver, "name") or "UNKNOWN"
            r_exported = attr(receiver, "exported") or "UNKNOWN"
            r_enabled = attr(receiver, "enabled") or "UNKNOWN (not set; Android default=true)"
            actions: list[str] = []
            for intent_filter in receiver.findall("intent-filter"):
                for act in intent_filter.findall("action"):
                    act_name = attr(act, "name")
                    if act_name:
                        actions.append(act_name)
            if "android.intent.action.BOOT_COMPLETED" in actions:
                boot_receivers.append(r_name)
                lines.append(f"RECEIVER name={r_name}")
                lines.append(f"  android:exported={r_exported}")
                lines.append(f"  android:enabled={r_enabled}")
                lines.append(f"  actions={', '.join(actions)}")
                if r_exported != "true":
                    hard_failures.append(f"BOOT_COMPLETED receiver {r_name} exported={r_exported} (expected true)")
                if attr(receiver, "enabled") == "false":
                    hard_failures.append(f"BOOT_COMPLETED receiver {r_name} is explicitly disabled")

    if not boot_receivers:
        lines.append("BOOT_COMPLETED_RECEIVER=UNKNOWN (not found)")
        hard_failures.append("no receiver declaring android.intent.action.BOOT_COMPLETED found")

    lines.append("")
    lines.append("=== 7. Overall Manifest Audit Verdict ===")
    if hard_failures:
        lines.append("OVERALL_MANIFEST_AUDIT=FAIL")
        for failure in hard_failures:
            lines.append(f"  FAIL_REASON: {failure}")
    else:
        lines.append("OVERALL_MANIFEST_AUDIT=PASS")

    report_text = "\n".join(lines) + "\n"
    os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
    with open(args.report, "w", encoding="utf-8") as f:
        f.write(report_text)

    print(report_text)
    return 1 if hard_failures else 0


if __name__ == "__main__":
    sys.exit(main())
