#!/usr/bin/env python3
"""Makes the other app icons out of the usual one: tools/icons.py

Each one is needed twice: as an icon for iOS, and small for the page where people choose.
"""
import json
from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(__file__).parent.parent / "app/Assets.xcassets"
INFO = {"author": "xcode", "version": 1}
USUAL = OUT / "AppIcon.appiconset"
CRAB = Image.open(USUAL / "dark.png").convert("RGBA")
GREY = Image.open(USUAL / "tinted.png").convert("RGBA")
SIZE = 1024
# Nearly white, with the same shades
LIGHT = GREY.copy()
LIGHT.putdata([(255 - (255 - r) // 3, 255 - (255 - g) // 3, 255 - (255 - b) // 3, a) if r > 60 else (r, g, b, a) for r, g, b, a in GREY.getdata()])


def ground(top, bottom):
    line = Image.new("RGB", (1, SIZE))
    for y in range(SIZE):
        part = y / (SIZE - 1)
        line.putpixel((0, y), tuple(round(a + (b - a) * part) for a, b in zip(top, bottom)))
    return line.resize((SIZE, SIZE)).convert("RGBA")


def on(top, bottom, crab):
    picture = ground(top, bottom)
    picture.alpha_composite(crab)
    return picture.convert("RGB")


def play():
    """Only the crab's button."""
    big = SIZE * 2
    picture = ground((255, 143, 96), (217, 82, 33)).resize((big, big))
    draw = ImageDraw.Draw(picture)
    middle, round_ = big // 2, round(big * 0.31)
    draw.ellipse((middle - round_, middle - round_, middle + round_, middle + round_), fill=(255, 231, 217, 255))
    # A triangle with soft corners: its lines are as thick as the corners are round.
    size, soft = big * 0.135, round(big * 0.07)
    points = [(middle - size * 0.72, middle - size), (middle - size * 0.72, middle + size), (middle + size * 1.02, middle)]
    draw.polygon(points, fill=(58, 18, 7, 255))
    draw.line(points + points[:2], fill=(58, 18, 7, 255), width=soft, joint="curve")
    for x, y in points:
        draw.ellipse((x - soft / 2, y - soft / 2, x + soft / 2, y + soft / 2), fill=(58, 18, 7, 255))
    return picture.resize((SIZE, SIZE), Image.LANCZOS).convert("RGB")


def write(folder, about):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps({**about, "info": INFO}, indent=2) + "\n")


def small(name, picture):
    folder = OUT / f"Icon-{name}.imageset"
    write(folder, {"images": [{"filename": "icon.png", "idiom": "universal"}]})
    picture.resize((216, 216), Image.LANCZOS).save(folder / "icon.png", optimize=True)


small("Crab", Image.open(USUAL / "light.png").convert("RGB"))
for name, picture in {
    "Night": on((38, 40, 52), (10, 11, 15), CRAB),
    "Ocean": on((150, 214, 255), (32, 110, 196), CRAB),
    "Coral": on((255, 176, 140), (228, 88, 58), LIGHT),
    "Mono": on((0, 0, 0), (0, 0, 0), GREY),
    "Play": play(),
}.items():
    folder = OUT / f"{name}.appiconset"
    write(folder, {"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]})
    picture.save(folder / "icon.png", optimize=True)
    small(name, picture)
