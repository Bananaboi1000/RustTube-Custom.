#!/usr/bin/env python3
"""Writes the source that Feather, AltStore and SideStore can add.

tools/feather.py <RustTube.ipa> <folder> "<what is new>"

Everything in the folder belongs into the release with the tag `feather`. The link to
add in Feather always stays the same.
"""
import json
import plistlib
import shutil
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

HOME = "https://github.com/TrapNewz/RustTube-iOS"
FILES = f"{HOME}/releases/download/feather"

ipa, out, news = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
with zipfile.ZipFile(ipa) as archive:
    name = next(n for n in archive.namelist() if n.count("/") == 2 and n.endswith(".app/Info.plist"))
    about = plistlib.loads(archive.read(name))

out.mkdir(parents=True, exist_ok=True)
shutil.copy(ipa, out / "RustTube.ipa")
icons = Path(__file__).parent.parent / "app/Assets.xcassets/AppIcon.appiconset"
shutil.copy(icons / "light.png", out / "icon.png")

version = {
    "version": about["CFBundleShortVersionString"],
    "buildVersion": about["CFBundleVersion"],
    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": news,
    "downloadURL": f"{FILES}/RustTube.ipa",
    "size": ipa.stat().st_size,
    "minOSVersion": about["MinimumOSVersion"],
}
source = {
    "name": "RustTube",
    "identifier": "com.trapnewz.rusttube.source",
    "subtitle": "Test versions of RustTube",
    "iconURL": f"{FILES}/icon.png",
    "website": HOME,
    "tintColor": "#e5482d",
    "apps": [
        {
            "name": "RustTube",
            "bundleIdentifier": about["CFBundleIdentifier"],
            "developerName": "TrapNewz",
            "subtitle": "A fast video app, open source",
            "localizedDescription": (
                "Watches YouTube videos without ads, with SponsorBlock, a queue, captions and background play. "
                "Free and open source. A test version, not connected to YouTube or Google."
            ),
            "iconURL": f"{FILES}/icon.png",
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
