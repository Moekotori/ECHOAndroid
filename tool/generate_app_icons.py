"""Generate ECHO Mobile launcher icons from the shared ECHO PC app icon.

Source: assets/branding/echo-app-icon.png, a copy of the 1024 px PNG that
ECHO PC derives its Windows ICO from (ECHO build-resources/icons). Both apps
should show the same artwork; regenerate after replacing that file:

    python tool/generate_app_icons.py

Framing follows the PC icon: 64 px and larger keep the full character, while
icons of 48 px or smaller use the same face crop as the PC ICO's small frames.
"""

from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets/branding/echo-app-icon.png"

# Pale cool tint behind the artwork; keeps the light halo visible.
BACKGROUND = (0xF4, 0xF7, 0xFC, 0xFF)
BACKGROUND_HEX = "#F4F7FC"

# PC small ICO frames crop the face: 930 x 930 at (60, 324) of the 1254 px
# original, which maps to this box in the 1024 px source.
FACE_CROP = (53, 202, 875, 1024)
SMALL_MAX = 48

RES = ROOT / "android/app/src/main/res"
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def load() -> Image.Image:
    return Image.open(SOURCE).convert("RGBA")


def artwork(src: Image.Image, px: int) -> Image.Image:
    if px <= SMALL_MAX:
        art = src.crop(FACE_CROP).resize((px, px), Image.LANCZOS)
        return art.filter(ImageFilter.UnsharpMask(radius=0.6, percent=60, threshold=1))
    return src.resize((px, px), Image.LANCZOS)


def on_background(src: Image.Image, px: int) -> Image.Image:
    canvas = Image.new("RGBA", (px, px), BACKGROUND)
    canvas.alpha_composite(artwork(src, px))
    return canvas


def adaptive_foreground(src: Image.Image, px: int) -> Image.Image:
    """108 dp layer: the artwork fills the 72 dp visible area, like the PC icon.

    It sits 1 dp low so the artwork's cut-off bottom edge stays outside the
    launcher mask.
    """
    dp = px / 108
    canvas = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    canvas.alpha_composite(artwork(src, round(72 * dp)), (round(18 * dp), round(19 * dp)))
    return canvas


def android(src: Image.Image) -> None:
    for name, scale in DENSITIES.items():
        folder = RES / f"mipmap-{name}"
        folder.mkdir(exist_ok=True)
        adaptive_foreground(src, round(108 * scale)).save(folder / "ic_launcher_foreground.png", optimize=True)
        on_background(src, round(48 * scale)).save(folder / "ic_launcher.png", optimize=True)

    anydpi = RES / "mipmap-anydpi-v26"
    anydpi.mkdir(exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        "</adaptive-icon>\n",
        encoding="utf-8",
        newline="\n",
    )
    (RES / "values/ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<resources>\n"
        f'    <color name="ic_launcher_background">{BACKGROUND_HEX}</color>\n'
        "</resources>\n",
        encoding="utf-8",
        newline="\n",
    )


def ios(src: Image.Image) -> None:
    folder = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    images = json.loads((folder / "Contents.json").read_text(encoding="utf-8"))["images"]
    for entry in images:
        name = entry.get("filename")
        if not name:
            continue
        points = float(entry["size"].split("x")[0])
        px = round(points * int(entry["scale"].rstrip("x")))
        # App Store icons must be opaque.
        on_background(src, px).convert("RGB").save(folder / name, optimize=True)


def web(src: Image.Image) -> None:
    folder = ROOT / "web"
    artwork(src, 16).save(folder / "favicon.png", optimize=True)
    for px in (192, 512):
        artwork(src, px).save(folder / f"icons/Icon-{px}.png", optimize=True)
        # Maskable safe zone is the central 80%; the artwork's cut-off bottom
        # edge rests on the canvas edge so it never shows.
        canvas = Image.new("RGBA", (px, px), BACKGROUND)
        art = round(px * 0.8)
        canvas.alpha_composite(artwork(src, art), ((px - art) // 2, px - art))
        canvas.save(folder / f"icons/Icon-maskable-{px}.png", optimize=True)


def main() -> None:
    src = load()
    android(src)
    ios(src)
    web(src)


if __name__ == "__main__":
    main()
