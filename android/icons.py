#!/usr/bin/env python3
"""Makes the pictures of the Android app out of the ones of the iPhone app: android/icons.py"""
from pathlib import Path

from PIL import Image

HERE = Path(__file__).parent
FROM = HERE.parent / "app/Assets.xcassets"
TO = HERE / "app/src/main/res/drawable-nodpi"
# Android cuts the icon into a shape of its own and shows only the middle 72 of 108 parts.
SIZE = 432
INSIDE = 288


def middle(picture):
    whole = Image.new("RGBA", (SIZE, SIZE))
    whole.alpha_composite(picture.resize((INSIDE, INSIDE), Image.LANCZOS), ((SIZE - INSIDE) // 2,) * 2)
    return whole


TO.mkdir(parents=True, exist_ok=True)
light = Image.open(FROM / "AppIcon.appiconset/light.png").convert("RGB")
crab = Image.open(FROM / "AppIcon.appiconset/dark.png").convert("RGBA")
back = Image.new("RGB", (1, SIZE))
for y in range(SIZE):
    inside = min(max(y - (SIZE - INSIDE) // 2, 0), INSIDE - 1)
    back.putpixel((0, y), light.getpixel((4, inside * (light.height - 1) // (INSIDE - 1))))
back.resize((SIZE, SIZE)).save(TO / "icon_back.png", optimize=True)
middle(crab).save(TO / "icon_front.png", optimize=True)

# One color with holes where the crab is dark: eyes, mouth and the sign on its button.
grey = Image.open(FROM / "AppIcon.appiconset/tinted.png").convert("RGBA")
shape = Image.new("RGBA", grey.size, (255, 255, 255, 0))
shape.putalpha(Image.merge("RGBA", grey.split()).convert("L").point(lambda value: 255 if value > 90 else 0))
alpha = Image.composite(shape.getchannel("A"), Image.new("L", grey.size), grey.getchannel("A"))
shape.putalpha(alpha)
middle(shape).save(TO / "icon_mono.png", optimize=True)

Image.open(FROM / "Crab.imageset/crab.png").convert("RGBA").resize((512, 512), Image.LANCZOS).save(TO / "crab.png", optimize=True)

# The same for the row of small signs at the top of the screen and the box with the buttons.
SMALL = HERE / "app/src/main/res/drawable-xxxhdpi"
SMALL.mkdir(parents=True, exist_ok=True)
tight = shape.crop(shape.getchannel("A").getbbox())
side = max(tight.size)
small = Image.new("RGBA", (side, side), (255, 255, 255, 0))
small.paste(tight, ((side - tight.width) // 2, (side - tight.height) // 2))
small.resize((96, 96), Image.LANCZOS).save(SMALL / "icon_small.png", optimize=True)
