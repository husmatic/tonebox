"""Turns the black-and-white artwork into 1024x1024 app icons in three colourways each.

    python make_app_icons.py   -> icons/04-fist-maraca-*.png and icons/05-garifuna-drum-*.png

Colourways (art / background): black on white, black on yellow, yellow on black.
White details inside the art (highlights, gaps) take the background colour.
"""
from pathlib import Path

import numpy as np
from PIL import Image

DESIGN = Path(__file__).resolve().parent.parent
ARTWORK, ICONS = DESIGN / "artwork", DESIGN / "icons"
SIZE = 1024
YELLOW, WHITE, BLACK = (255, 215, 0), (255, 255, 255), (0, 0, 0)

ART = {  # artwork file -> (icon name, how much of the icon width/height the art may fill)
    "fist-maraca.png": ("04-fist-maraca", 0.70),
    "garifuna-drum-maracas.png": ("05-garifuna-drum", 0.80),
}
COLOURWAYS = {"black-on-white": (BLACK, WHITE), "black-on-yellow": (BLACK, YELLOW), "yellow-on-black": (YELLOW, BLACK)}


def ink_mask(path):
    """Ink coverage 0..1, cropped to the art and centred in a square, at icon size."""
    g = np.asarray(Image.open(path).convert("L"), dtype=float)
    ink = 1.0 - g / 255.0
    ys, xs = np.nonzero(ink > 0.02)
    ink = ink[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    return ink


def make_icon(ink, fill, art, bg):
    h, w = ink.shape
    scale = fill * SIZE / max(h, w)
    small = Image.fromarray((ink * 255).astype(np.uint8)).resize(
        (max(1, round(w * scale)), max(1, round(h * scale))), Image.LANCZOS)
    a = np.zeros((SIZE, SIZE))
    sh, sw = small.size[1], small.size[0]
    y0, x0 = (SIZE - sh) // 2, (SIZE - sw) // 2
    a[y0:y0 + sh, x0:x0 + sw] = np.asarray(small, dtype=float) / 255.0
    out = np.array(bg, float) * (1 - a[..., None]) + np.array(art, float) * a[..., None]
    return Image.fromarray(out.round().astype(np.uint8), "RGB")


if __name__ == "__main__":
    for file, (name, fill) in ART.items():
        ink = ink_mask(ARTWORK / file)
        for way, (art, bg) in COLOURWAYS.items():
            out = ICONS / f"{name}-{way}.png"
            make_icon(ink, fill, art, bg).save(out)
            print("wrote", out)
