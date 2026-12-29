#!/usr/bin/env python3
"""Writes the source that Feather, AltStore and SideStore can add.

tools/feather.py <RustTube.ipa> <folder of RustTube-Extra> "<what is new>"

The IPA itself belongs into the release with the tag `feather`. The list and the icon
are normal files in RustTube-Extra, so the link to add in Feather always stays the same.
"""
import json
import plistlib
import shutil
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

HOME = "https://github.com/TrapNewz/RustTube-iOS"
IPA = f"{HOME}/releases/download/feather/RustTube.ipa"
ICON = "https://raw.githubusercontent.com/TrapNewz/RustTube-Extra/main/feather-icon.png"

ipa, out, news = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
with zipfile.ZipFile(ipa) as archive:
    name = next(n for n in archive.namelist() if n.count("/") == 2 and n.endswith(".app/Info.plist"))
    about = plistlib.loads(archive.read(name))

out.mkdir(parents=True, exist_ok=True)
icons = Path(__file__).parent.parent / "app/Assets.xcassets/AppIcon.appiconset"
shutil.copy(icons / "light.png", out / "feather-icon.png")

version = {
    "version": about["CFBundleShortVersionString"],
    "buildVersion": about["CFBundleVersion"],
    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": news,
    "downloadURL": IPA,
    "size": ipa.stat().st_size,
    "minOSVersion": about["MinimumOSVersion"],
}
source = {
    "name": "RustTube",
    "identifier": "com.trapnewz.rusttube.source",
    "subtitle": "Test versions of RustTube",
    "iconURL": ICON,
    "website": HOME,
    "tintColor": "#e5482d",
    "apps": [
        {
            "name": "RustTube",
            "bundleIdentifier": about["CFBundleIdentifier"],
            "developerName": "TrapNewz",
            "subtitle": "A fast video app, open source",
            "localizedDescription": (
                "Watches YouTube videos without ads, with a queue, captions and background play. "
                "Free and open source. A test version, not connected to YouTube or Google."
            ),
            "iconURL": ICON,
            "tintColor": "#e5482d",
            "category": "entertainment",
            "screenshotURLs": [],
            "versions": [version],
            "appPermissions": {"entitlements": [], "privacy": {}},
            # Older readers look for these here
            "version": version["version"],
            "versionDate": version["date"],
            "versionDescription": news,
            "downloadURL": version["downloadURL"],
            "size": version["size"],
        }
    ],
    "news": [],
}
(out / "feather.json").write_text(json.dumps(source, indent=2) + "\n", encoding="utf-8")
print(version["version"], version["size"], "->", out)
