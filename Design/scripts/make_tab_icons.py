"""Tab-bar icons, sized for the tab bar (25 pt tall at 1x/2x/3x) and tinted by iOS like SF Symbols.

- TabHome:    a Garifuna house after sources/source-thatched-house.webp: tall thatched palm roof
              hipped at the end, ridge cap, thatch courses, shaggy fringe; stick walls, doorway.
              No chimney.
- TabLibrary: the Albums glyph (artwork/album-cd.png, from make_album_glyph.py) stacked Apple-style:
              the CD and case in front, two case edges stepping back above it.

    python make_tab_icons.py   -> Tonebox/Assets.xcassets/TabHome.imageset, TabLibrary.imageset
                                  (+ artwork/tab-home.png, artwork/tab-library.png previews)
"""
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
ARTWORK = DESIGN / "artwork"
ASSETS = DESIGN.parent / "Tonebox" / "Assets.xcassets"
PT_H = 25          # tab icon height in points
N = 1000           # drawing canvas
SS = 3


class Shape:
    def __init__(self, w=N, h=N):
        self.img = Image.new("1", (w * SS, h * SS), 0)
        self.d = ImageDraw.Draw(self.img)

    def poly(self, pts, fill=1):
        self.d.polygon([(x * SS, y * SS) for x, y in pts], fill=fill)
        return self

    def line(self, pts, w, fill=1):
        sc = [(x * SS, y * SS) for x, y in pts]
        self.d.line(sc, fill=fill, width=int(w * SS), joint="curve")
        for x, y in (sc[0], sc[-1]):
            r = w * SS / 2
            self.d.ellipse([x - r, y - r, x + r, y + r], fill=fill)
        return self

    def rrect(self, box, r, fill=1):
        self.d.rounded_rectangle([v * SS for v in box], radius=r * SS, fill=fill)
        return self

    def mask(self):
        return np.asarray(self.img, dtype=bool)


def save_icon(alpha, name, pt_w=None):
    """Crop to the ink, fit into pt_w x PT_H points, write 1x/2x/3x PNGs and the imageset."""
    a = alpha.astype(float)
    ys, xs = np.nonzero(a > 0.02)
    a = a[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    h, w = a.shape
    pt_w = pt_w or PT_H
    out = ASSETS / f"{name}.imageset"
    out.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in (1, 2, 3):
        W, H = pt_w * scale, PT_H * scale
        s = min(W / w, H / h)
        small = Image.fromarray((a * 255).astype(np.uint8)).resize((max(1, round(w * s)), max(1, round(h * s))), Image.LANCZOS)
        canvas = Image.new("L", (W, H), 0)
        canvas.paste(small, ((W - small.width) // 2, (H - small.height) // 2))
        rgba = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        rgba.putalpha(canvas)
        fn = f"{name}@{scale}x.png" if scale > 1 else f"{name}.png"
        rgba.save(out / fn)
        images.append({"filename": fn, "idiom": "universal", "scale": f"{scale}x"})
    (out / "Contents.json").write_text(json.dumps({
        "images": images, "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }, indent=2) + "\n")
    big = Image.fromarray(((1 - a) * 255).astype(np.uint8))
    big.save(ARTWORK / f"tab-{name.removeprefix('Tab').lower()}.png")
    print("wrote", out)


# ---- Home: Garifuna house with a thatched palm roof (sources/source-thatched-house.webp) ----------
# Tall, steep roof hipped at the end (a trapezoid seen front-on) with a ridge cap, thatch laid in
# horizontal courses and a shaggy fringe hanging past the walls; walls of upright sticks, doorway
# right of centre. No chimney.
GAP = 30
rng = np.random.default_rng(4)
ridge_y, eave_y = 150, 600
roof_outline = [(395, ridge_y), (605, ridge_y)]
right_x, left_x, teeth = 975, 25, 15
fringe = [(right_x, eave_y)]                      # shaggy eave edge, right to left
for i in range(1, teeth * 2):
    x = right_x - (right_x - left_x) * i / (teeth * 2)
    fringe.append((x, eave_y + (rng.uniform(30, 58) if i % 2 else rng.uniform(-4, 8))))
fringe.append((left_x, eave_y))
roof = Shape().poly(roof_outline + fringe)
ridge = Shape().rrect((360, ridge_y - 52, 640, ridge_y + 6), 22)      # ridge cap along the top

courses = Shape()                                  # thatch courses: shaggy horizontal bands
for y in (275, 400, 515):
    t = (y - ridge_y) / (eave_y - ridge_y)
    xl, xr = 395 - (395 - left_x) * t + 40, 605 + (right_x - 605) * t - 40
    n = max(6, int((xr - xl) / 46))
    pts = [(xl + (xr - xl) * k / n, y + (14 if k % 2 else -4)) for k in range(n + 1)]
    courses.line(pts, 20)

walls = Shape().rrect((165, eave_y, 835, 940), 18)
door = Shape().rrect((560, 705, 680, 970), 14)
sticks = Shape()
for x in (240, 305, 370, 435, 500, 760):          # upright sticks of the wall
    sticks.line([(x, 680), (x, 905)], 11)

cover = roof.mask() | ridge.mask()
ink = walls.mask() & ~door.mask() & ~sticks.mask()
ink &= ~(nd.distance_transform_edt(~cover) <= GAP * SS)       # gap under the roof
ink |= roof.mask() & ~courses.mask() & ~(nd.distance_transform_edt(~ridge.mask()) <= 18 * SS)
ink |= ridge.mask()
ink_home = Image.fromarray(ink.astype(np.uint8) * 255).resize((N, N), Image.LANCZOS)
save_icon(np.asarray(ink_home, dtype=float) / 255, "TabHome")

# ---- Library: stacked albums --------------------------------------------------------------------
album = 1.0 - np.asarray(Image.open(ARTWORK / "album-cd.png").convert("L"), dtype=float) / 255.0
ys, xs = np.nonzero(album > 0.02)
album = album[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
ah, aw = album.shape                              # ~ 935 x 560: case on the left, disc on the right
case_w = int(aw * 0.60)                           # the case part of the glyph
H = ah + 170
stack = np.zeros((H, aw))
stack[H - ah:, :] = album
layers = Shape(aw, H)
for k, inset in ((1, 0.07), (2, 0.14)):           # case edges stepping back, Apple-style
    y = H - ah - 22 - (k - 1) * 78 - 50
    x0, x1 = case_w * inset, case_w * (1 - inset)
    layers.rrect((x0, y, x1, y + 50), 18)
lay = np.asarray(Image.fromarray(layers.mask().astype(np.uint8) * 255).resize((aw, H), Image.LANCZOS), dtype=float) / 255
save_icon(np.maximum(stack, lay), "TabLibrary", pt_w=36)
