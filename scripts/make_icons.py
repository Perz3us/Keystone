#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import math
from pathlib import Path

from PIL import Image, ImageDraw

NIGHT = (11, 15, 23)
PALE = (232, 236, 242)
BLUE = (59, 130, 246)
DAY = (246, 247, 249)
SLATE = (30, 41, 59)
WHITE = (255, 255, 255)

CANVAS = 2048
STEPS = 24
STONES = 5
KEYSTONE = 2
SEAM = 2.2


def on_circle(cx, cy, r, deg):
    a = math.radians(deg)
    return cx + r * math.cos(a), cy + r * math.sin(a)


def sweep(a, b):
    return [a + (b - a) * k / STEPS for k in range(STEPS + 1)]


def arch(size, stone, key, scale=1.0):
    img = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    pen = ImageDraw.Draw(img)
    unit = CANVAS * scale
    cx, cy = CANVAS / 2, CANVAS / 2 + 0.225 * unit
    r_out, r_in, rise = 0.40 * unit, 0.24 * unit, 0.05 * unit
    width = 180 / STONES
    for n in range(STONES):
        start, end = 180 + n * width, 180 + (n + 1) * width
        if n > 0:
            start += SEAM / 2
        if n < STONES - 1:
            end -= SEAM / 2
        if n == KEYSTONE:
            top = [on_circle(cx, cy, r_out + rise, d) for d in (start, end)]
        else:
            top = [on_circle(cx, cy, r_out, d) for d in sweep(start, end)]
        bottom = [on_circle(cx, cy, r_in, d) for d in sweep(end, start)]
        pen.polygon(top + bottom, fill=key if n == KEYSTONE else stone)
    return img.resize((size, size), Image.LANCZOS)


def badge(size, ground, stone, key, corner=0.0, round_=False, scale=0.78):
    img = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    pen = ImageDraw.Draw(img)
    box = (0, 0, CANVAS - 1, CANVAS - 1)
    if round_:
        pen.ellipse(box, fill=ground)
    else:
        pen.rounded_rectangle(box, radius=int(CANVAS * corner), fill=ground)
    img.alpha_composite(arch(CANVAS, stone, key, scale))
    return img.resize((size, size), Image.LANCZOS)


def write(img, path, opaque=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    (img.convert("RGB") if opaque else img).save(path)


DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def android(res):
    for name, px in DENSITIES.items():
        layer = px * 9 // 4
        out = res / f"mipmap-{name}"
        write(badge(px, NIGHT, PALE, BLUE, corner=0.22), out / "ic_launcher.png")
        write(badge(px, NIGHT, PALE, BLUE, round_=True, scale=0.7), out / "ic_launcher_round.png")
        write(Image.new("RGBA", (layer, layer), NIGHT + (255,)), out / "ic_launcher_background.png")
        write(arch(layer, PALE, BLUE, 0.5), out / "ic_launcher_foreground.png")
        write(arch(layer, WHITE, WHITE, 0.5), out / "ic_launcher_monochrome.png")
    write(arch(512, PALE, BLUE, 0.5), res / "drawable-v24/ic_launcher_foreground.png")
    write(arch(432, WHITE, WHITE, 0.5), res / "drawable-v24/ic_launcher_monochrome.png")


def ios(folder):
    for png in folder.glob("*.png"):
        write(badge(Image.open(png).size[0], NIGHT, PALE, BLUE), png, opaque=True)


def store_and_app():
    dark = badge(512, NIGHT, PALE, BLUE, corner=0.22)
    for p in (
        "assets/icons/app_icon.png",
        "assets/icons/ic_launcher.png",
        "assets/icons/app-icon-dark.png",
        "assets/images/app_logo.png",
        "assets/images/play_store_listing_icon.png",
    ):
        write(dark, p)
    write(badge(512, DAY, SLATE, BLUE, corner=0.22), "assets/icons/app-icon-light.png")
    shape = arch(512, WHITE, WHITE, 0.92)
    write(shape, "assets/images/app_logo_transparent.png")
    write(shape, "assets/images/app_logo_router_clean.png")


if __name__ == "__main__":
    android(Path("android/app/src/main/res"))
    ios(Path("ios/Runner/Assets.xcassets/AppIcon.appiconset"))
    store_and_app()
