"""Erému icon option 3: head with headphones and dissolving pixels (1024x1024, no transparency).

Traced from sources/source-head.png: the low-res logo is upscaled and smoothed for the organic parts
(face, hair), while the pixel squares, cut-outs and the ear cup are redrawn as exact geometry so
they stay crisp. Palette: yellow #FFD700, white #FFFFFF, black #000000.

    python make_head_icon.py   -> writes icons/03-head-headphones.png
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
SOURCES, ICONS, ARTWORK = DESIGN / "sources", DESIGN / "icons", DESIGN / "artwork"
YELLOW, WHITE, BLACK = (255, 215, 0), (255, 255, 255), (0, 0, 0)
SIZE = 1024
Z = 16            # upscale factor for tracing (also gives ~2.5x supersampling at the end)
LOGO_WIDTH = 0.74 # logo width as a fraction of the icon
CORNER = 0.16     # rounding of the pixel squares, as a fraction of their size

src = np.asarray(Image.open(SOURCES / "source-head.png").convert("L"), dtype=float)
ink = (255 - src[89:204, 136:266]) / 255.0          # crop around the logo
u = nd.gaussian_filter(nd.zoom(ink, Z, order=3), 0.25 * Z)
mask = u > 0.5

lab, n = nd.label(mask)
shapes = {"organic": [], "squares": [], "disc": None, "ring": None}
for i, sl in enumerate(nd.find_objects(lab), 1):
    h, w = sl[0].stop - sl[0].start, sl[1].stop - sl[1].start
    area = (lab[sl] == i).sum()
    fill = area / (w * h)
    box = (sl[1].start, sl[0].start, sl[1].stop, sl[0].stop)
    if area > 0.04 * mask.size:
        shapes["organic"].append(i)       # face, hair
    elif fill > 0.88 and 0.85 < w / h < 1.18:
        shapes["squares"].append(box)     # floating pixels
    elif abs(fill - np.pi / 4) < 0.06:
        shapes["disc"] = box              # ear-cup centre
    else:
        shapes["ring"] = box              # ear-cup ring

# Square cut-outs inside the hair (enclosed background regions that are square).
bg, _ = nd.label(~mask)
edge = set(np.unique(np.r_[bg[0], bg[-1], bg[:, 0], bg[:, -1]]))
holes = []
for i, sl in enumerate(nd.find_objects(bg), 1):
    if i in edge or sl is None:
        continue
    h, w = sl[0].stop - sl[0].start, sl[1].stop - sl[1].start
    if (bg[sl] == i).sum() / (w * h) > 0.8:
        holes.append((sl[1].start, sl[0].start, sl[1].stop, sl[0].stop))

assert shapes["disc"] and shapes["ring"] and len(shapes["organic"]) == 2, shapes

# Canvas in traced coordinates, logo centred on its bounding box.
ys, xs = np.nonzero(mask)
x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
canvas = int((x1 - x0) / LOGO_WIDTH)
ox, oy = (canvas - (x1 - x0)) // 2 - x0, (canvas - (y1 - y0)) // 2 - y0

img = np.zeros((canvas, canvas, 3), np.uint8)
img[:] = BLACK
organic = np.isin(lab, shapes["organic"])
yy, xx = np.nonzero(organic)
img[yy + oy, xx + ox] = YELLOW

im = Image.fromarray(img)
d = ImageDraw.Draw(im)
shift = lambda b: (b[0] + ox, b[1] + oy, b[2] + ox, b[3] + oy)


def square(box, colour):
    a, b, c, e = shift(box)
    s = ((c - a) + (e - b)) / 2  # make it truly square around its centre
    cx, cy = (a + c) / 2, (b + e) / 2
    d.rounded_rectangle([cx - s / 2, cy - s / 2, cx + s / 2, cy + s / 2], radius=s * CORNER, fill=colour)


for box in shapes["squares"]:
    square(box, YELLOW)
for box in holes:
    square(box, BLACK)


def circle(box, colour, inset=0.0):
    a, b, c, e = shift(box)
    cx, cy, r = (a + c) / 2, (b + e) / 2, ((c - a) + (e - b)) / 4 - inset
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=colour)
    return r


r_out = circle(shapes["ring"], WHITE)
# ring thickness = outer radius minus the gap's outer radius; the gap is the enclosed non-square hole
gap = next(
    (sl for i, sl in enumerate(nd.find_objects(bg), 1)
     if sl is not None and i not in edge and (bg[sl] == i).sum() / ((sl[0].stop - sl[0].start) * (sl[1].stop - sl[1].start)) < 0.5),
)
r_gap = ((gap[1].stop - gap[1].start) + (gap[0].stop - gap[0].start)) / 4
circle(shapes["ring"], BLACK, inset=r_out - r_gap)
circle(shapes["disc"], WHITE)

im.resize((SIZE, SIZE), Image.LANCZOS).save(ICONS / "03-head-headphones.png")
print("wrote", ICONS / "03-head-headphones.png")
