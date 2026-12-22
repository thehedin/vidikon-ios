#!/usr/bin/env python3
import json
import shutil
import subprocess
import sys
from pathlib import Path

NAMES = [
    "01-welcome",
    "02-address-check",
    "03-tariffs",
    "04-login",
    "05-greeting",
    "06-balance",
    "07-payments",
    "08-payment-history",
    "09-services",
    "10-news",
    "11-help",
]


def export_attachments(xcresult: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    raw = dest / "_raw"
    if raw.exists():
        shutil.rmtree(raw)
    raw.mkdir()
    subprocess.check_call(
        [
            "xcrun",
            "xcresulttool",
            "export",
            "attachments",
            "--path",
            str(xcresult),
            "--output-path",
            str(raw),
        ]
    )
    manifest = raw / "manifest.json"
    files = list(raw.rglob("*.png"))
    mapping = {}
    if manifest.exists():
        data = json.loads(manifest.read_text(encoding="utf-8"))
        items = data if isinstance(data, list) else data.get("attachments") or data.get("objects") or []
        for item in items:
            if not isinstance(item, dict):
                continue
            name = item.get("suggestedHumanReadableName") or item.get("name") or ""
            filename = item.get("exportedFileName") or item.get("filename")
            if name and filename:
                mapping[Path(filename).name] = name
    assigned = set()
    for png in files:
        label = mapping.get(png.name, png.stem)
        for expected in NAMES:
            if expected in label and expected not in assigned:
                shutil.copy2(png, dest / f"{expected}.png")
                assigned.add(expected)
                break
    missing = [name for name in NAMES if name not in assigned]
    if missing:
        raise SystemExit(f"missing screenshots: {', '.join(missing)}; exported={ [p.name for p in files] } mapping={mapping}")


if __name__ == "__main__":
    export_attachments(Path(sys.argv[1]), Path(sys.argv[2]))
