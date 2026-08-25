#!/usr/bin/env python3
"""Generates the app icon.

Two modes:

    python scripts/make-app-icon.py path/to/logo.png    # from the real logo
    python scripts/make-app-icon.py                     # brand placeholder

**The placeholder is not the shipping icon.** It is drawn from the design
system's own tokens so it is unmistakably Anees rather than a grey square, and
so the project has a valid, submittable asset while the real artwork is
prepared. Pass the 1024px logo to replace it.

Apple takes a single 1024x1024 image and generates the rest, so only one file is
produced. It must have no alpha channel — a transparent icon is rejected at
upload, and that is a slow way to find out.
"""

from __future__ import annotations

import pathlib
import sys

from PIL import Image, ImageDraw

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
ICON_SET = REPO_ROOT / "ios" / "Anees" / "Assets.xcassets" / "AppIcon.appiconset"
SIZE = 1024

# Straight from AppColors — the icon should not drift from the palette.
CREAM = (253, 248, 243)
CORAL = (238, 108, 77)
TEAL = (42, 140, 124)
MINT = (213, 233, 223)
AMBER = (245, 166, 35)


def placeholder() -> Image.Image:
    """A stylised owl, in the brand palette.

    Deliberately simple geometry rather than an attempt at the real mascot: a
    crude copy of the logo would look like the logo done badly, while a clean
    abstraction of it reads as intentional.
    """
    image = Image.new("RGB", (SIZE, SIZE), CREAM)
    draw = ImageDraw.Draw(image)

    # The mint blob behind the mascot.
    draw.ellipse([180, 140, 900, 860], fill=MINT)

    # Body.
    draw.ellipse([300, 300, 724, 800], outline=CORAL, width=34)

    # Head and the joined brow, which is the logo's most recognisable line.
    draw.ellipse([330, 240, 694, 560], outline=CORAL, width=34)

    # Eyes.
    for cx in (444, 580):
        draw.ellipse([cx - 62, 350, cx + 62, 474], outline=CORAL, width=26)
        draw.ellipse([cx - 20, 396, cx + 20, 436], fill=CORAL)

    # Beak.
    draw.polygon([(512, 470), (556, 520), (512, 560), (468, 520)], fill=AMBER)

    # The teal wing.
    draw.ellipse([300, 470, 470, 760], fill=TEAL)

    # Feet.
    for cx in (452, 572):
        draw.ellipse([cx - 42, 770, cx + 42, 830], fill=AMBER)

    return image


def from_logo(path: pathlib.Path) -> Image.Image:
    """Fits the supplied logo onto an opaque cream square.

    Composited rather than resized alone: the logo has transparency, and an icon
    with an alpha channel is rejected at upload.
    """
    source = Image.open(path).convert("RGBA")
    canvas = Image.new("RGB", (SIZE, SIZE), CREAM)

    # A small inset. iOS masks the corners, and artwork running to the edge
    # loses its extremities to the mask.
    inset = int(SIZE * 0.06)
    box = SIZE - inset * 2
    source.thumbnail((box, box), Image.LANCZOS)

    canvas.paste(
        source,
        ((SIZE - source.width) // 2, (SIZE - source.height) // 2),
        source,
    )
    return canvas


def main() -> int:
    ICON_SET.mkdir(parents=True, exist_ok=True)

    if len(sys.argv) > 1:
        source = pathlib.Path(sys.argv[1])
        if not source.exists():
            print(f"not found: {source}")
            return 1
        icon = from_logo(source)
        origin = f"from {source.name}"
    else:
        icon = placeholder()
        origin = "brand placeholder — replace with the real logo"

    destination = ICON_SET / "AppIcon.png"
    icon.save(destination, "PNG")

    contents = ICON_SET / "Contents.json"
    contents.write_text(
        '{\n'
        '  "images" : [\n'
        '    {\n'
        '      "filename" : "AppIcon.png",\n'
        '      "idiom" : "universal",\n'
        '      "platform" : "ios",\n'
        '      "size" : "1024x1024"\n'
        '    }\n'
        '  ],\n'
        '  "info" : {\n'
        '    "author" : "xcode",\n'
        '    "version" : 1\n'
        '  }\n'
        '}\n'
    )

    with Image.open(destination) as written:
        assert written.mode == "RGB", "an icon with an alpha channel is rejected"
        assert written.size == (SIZE, SIZE)

    print(f"wrote {destination.relative_to(REPO_ROOT)}  ({origin})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
