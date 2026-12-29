#!/usr/bin/env python3
"""Makes the Apple TV icon out of the iPhone one: tools/tvicon.py

It has two layers, so that the crab stands out when the icon is chosen.
"""
import json
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).parent.parent
OUT = ROOT / "tv/Assets.xcassets"
INFO = {"info": {"author": "xcode", "version": 1}}
CRAB = Image.open(ROOT / "app/Assets.xcassets/AppIcon.appiconset/dark.png").convert("RGBA")
CRAB = CRAB.crop(CRAB.getbbox())
TOP, BOTTOM = (255, 255, 255), (255, 214, 196)


def write(folder, about=None):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps({**(about or {}), **INFO}, indent=2) + "\n")


def ground(width, height):
    line = Image.new("RGB", (1, height))
    for y in range(height):
        part = y / (height - 1)
        line.putpixel((0, y), tuple(round(a + (b - a) * part) for a, b in zip(TOP, BOTTOM)))
    return line.resize((width, height))


def crab(width, height, share):
    picture = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    tall = round(height * share)
    small = CRAB.resize((round(CRAB.width * tall / CRAB.height), tall), Image.LANCZOS)
    picture.alpha_composite(small, ((width - small.width) // 2, (height - tall) // 2))
    return picture


def flat(width, height):
    picture = ground(width, height).convert("RGBA")
    picture.alpha_composite(crab(width, height, 0.62))
    return picture.convert("RGB")


def images(folder, name, make, width, height, scales):
    write(folder, {"images": [{"filename": f"{name}@{s}x.png", "idiom": "tv", "scale": f"{s}x"} for s in scales]})
    for scale in scales:
        make(width * scale, height * scale).save(folder / f"{name}@{scale}x.png", optimize=True)


def stack(folder, width, height, scales):
    write(folder, {"layers": [{"filename": "Front.imagestacklayer"}, {"filename": "Back.imagestacklayer"}]})
    for name, make in (("Front", lambda w, h: crab(w, h, 0.66)), ("Back", ground)):
        layer = folder / f"{name}.imagestacklayer"
        write(layer)
        images(layer / "Content.imageset", name.lower(), make, width, height, scales)


write(OUT)
brand = OUT / "App Icon & Top Shelf Image.brandassets"
write(brand, {"assets": [
    {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
    {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
    {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
    {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
]})
stack(brand / "App Icon - App Store.imagestack", 1280, 768, [1])
stack(brand / "App Icon.imagestack", 400, 240, [1, 2])
images(brand / "Top Shelf Image Wide.imageset", "wide", flat, 2320, 720, [1, 2])
images(brand / "Top Shelf Image.imageset", "shelf", flat, 1920, 720, [1, 2])
images(OUT / "Crab.imageset", "crab", lambda w, h: crab(w, h, 1), 90, 80, [1, 2])
