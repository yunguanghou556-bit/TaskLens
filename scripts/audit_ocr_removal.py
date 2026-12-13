"""Check both APKs for the removed OCR runtime and bundled recognition assets."""
import argparse
import pathlib
import zipfile


def inspect(path):
    with zipfile.ZipFile(path) as apk:
        dex = [name for name in apk.namelist() if name.endswith(".dex")]
        if not dex or "AndroidManifest.xml" not in apk.namelist():
            raise ValueError(f"Invalid APK: {path}")
        findings = [name for name in apk.namelist()
                    if "mlkit" in name.lower() or "text_recognition" in name.lower()]
        for name in dex:
            data = apk.read(name)
            for marker in (b"Lcom/google/mlkit/vision/text/", b"Lcom/google_mlkit_text_recognition/",
                           b"Lcom/tasklens/app/ocr/OcrDiagnosticChannel;"):
                if marker in data:
                    findings.append(f"{name}: {marker.decode()}")
        return findings


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--debug-apk", required=True)
    parser.add_argument("--release-apk", required=True)
    parser.add_argument("--report", required=True, type=pathlib.Path)
    args = parser.parse_args()
    report = []
    failed = False
    for apk in (args.debug_apk, args.release_apk):
        hits = inspect(apk)
        failed |= bool(hits)
        report.append(f"{apk}: {hits or 'PASS - no bundled OCR detected'}")
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(chr(10).join(report), encoding="utf-8")
    print(*report, sep=chr(10))
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
