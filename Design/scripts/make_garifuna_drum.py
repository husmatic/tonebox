"""Black-and-white Garifuna drum with two maracas, in the layout of sources/source-snare.png.

Snare icon -> Garifuna drum: the metal lugs become cord ties where the twisted lacing ropes run
down the shell, part of the hoop is wrapped in cord, the centre dot is gone (plain skin head),
and the snare string runs across the head with small buzz pegs, ending in a fibre tassel.
Drumsticks -> two maracas on the same axes: a teardrop gourd on a smooth handle in front and a
rounder gourd on a bark handle (with a collar) behind.

    python make_garifuna_drum.py   -> writes artwork/garifuna-drum-maracas.png (980x980, white background)
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
SOURCES, ICONS, ARTWORK = DESIGN / "sources", DESIGN / "icons", DESIGN / "artwork"
SIZE, SS = 980, 4
C = np.array([490.3, 452.5])  # drum centre, measured from the snare icon

# Drum radii (snare: inner ring 181-186, gap, hoop 198-210, lugs to ~230; this hoop is heavier).
R_RING_IN, R_RING_OUT = 181.0, 186.0
R_HOOP_IN, R_HOOP_OUT = 198.0, 217.0
TIE_ANGLES = [45, 90, 135, 225, 270]  # snare lug positions; left = tassel, right ones sit under the maracas
TIE_LEN, TIE_HALF = 9.0, 10.5
WRAP_FROM, WRAP_TO, WRAP_STEP = 150.0, 210.0, 10.5  # cord-wrapped section of the hoop (degrees, px)
STRING_FROM, STRING_TO, STRING_GAP, STRING_W = 174.0, 354.0, 7.0, 3.6
PEGS = (0.22, 0.42)  # buzz pegs along the string (fraction of its length)
HALO = 7.0           # white gap around the maracas (snare sticks have ~8)


def P(xy):
    return (float(xy[0]) * SS, float(xy[1]) * SS)


def polar(angle_deg, r):
    a = np.radians(angle_deg)
    return C + r * np.array([np.cos(a), np.sin(a)])


class Layer:
    """An ink mask drawn at SS x resolution (True = black)."""

    def __init__(self):
        self.ink = Image.new("1", (SIZE * SS, SIZE * SS), 0)
        self.d = ImageDraw.Draw(self.ink)

    def line(self, a, b, w, fill=1):
        self.d.line([P(a), P(b)], fill=fill, width=max(1, int(round(w * SS))))
        for p in (a, b):  # round caps
            self.dot(p, w / 2, fill)

    def dot(self, p, r, fill=1):
        x, y = P(p)
        self.d.ellipse([x - r * SS, y - r * SS, x + r * SS, y + r * SS], fill=fill)

    def poly(self, pts, fill=1):
        self.d.polygon([P(p) for p in pts], fill=fill)

    def array(self):
        return np.asarray(self.ink, dtype=bool)


# ---------------------------------------------------------------- drum + string
drum = Layer()
cuts = Layer()  # white details cut into the drum

for ang in TIE_ANGLES:  # rope ties: a cord band over the hoop and a twisted rope stub outward
    u = np.array([np.cos(np.radians(ang)), np.sin(np.radians(ang))])
    n = np.array([-u[1], u[0]])
    base, tip = C + u * (R_HOOP_OUT - 4), C + u * (R_HOOP_OUT + TIE_LEN)
    drum.poly([base - n * TIE_HALF, tip - n * TIE_HALF, tip + n * TIE_HALF, base + n * TIE_HALF])
    drum.dot(tip, TIE_HALF)
    for s in (-1, 1):  # the cord band's edges across the hoop
        a = C + u * (R_HOOP_IN - 2) + n * s * TIE_HALF * 1.15
        b = C + u * (R_HOOP_OUT + 1) + n * s * TIE_HALF * 1.15
        cuts.line(a, b, 2.6)
    m = C + u * (R_HOOP_OUT + TIE_LEN * 0.55)  # twist of the knot
    cuts.line(m - n * TIE_HALF * 1.3 - u * 5, m + n * TIE_HALF * 1.3 + u * 5, 2.4)

drum.dot(C, R_HOOP_OUT)
drum.dot(C, R_HOOP_IN, fill=0)
drum.dot(C, R_RING_OUT)
drum.dot(C, R_RING_IN, fill=0)

ang = WRAP_FROM  # cord wrapped round the hoop: slanted turns
while ang <= WRAP_TO:
    step = np.degrees(WRAP_STEP / R_HOOP_OUT)
    cuts.line(polar(ang, R_HOOP_IN), polar(ang + step * 0.8, R_HOOP_OUT), 2.3)
    ang += step

# Snare string: two strands from the tassel (left) to the tie at 315 degrees.
a, b = polar(STRING_FROM, R_HOOP_OUT + 6), polar(STRING_TO, R_HOOP_OUT + 4)
v = (b - a) / np.linalg.norm(b - a)
n = np.array([-v[1], v[0]])
for s in (-0.5, 0.5):
    drum.line(a + n * s * STRING_GAP, b + n * s * STRING_GAP, STRING_W)
drum.dot(polar(STRING_TO, R_HOOP_OUT + 6), 7.5)  # tied off on the far side of the hoop
for f in PEGS:  # small buzz pegs threaded through the strands
    m = a + (b - a) * f
    drum.line(m - n * 13, m + n * 13, 4.2)

# Tassel: knot plus frayed fibres hanging down-left.
knot = polar(STRING_FROM, R_HOOP_OUT + 10)
drum.dot(knot, 8.5)
rng = np.random.default_rng(7)
for i, fan in enumerate(np.linspace(122, 202, 21)):
    length = 52 + 24 * np.sin(np.pi * i / 20) + rng.uniform(-8, 8)
    ang0, prev = np.radians(fan), knot
    for k in range(1, 5):  # each fibre curls a little and droops toward the end
        ang0 += rng.uniform(-0.12, 0.12) - 0.07
        nxt = prev + (length / 4) * np.array([np.cos(ang0), np.sin(ang0)])
        drum.line(prev, nxt, 3.0 - 0.35 * k)
        prev = nxt

canvas = np.full((SIZE * SS, SIZE * SS), 255, np.uint8)
canvas[drum.array()] = 0
canvas[cuts.array() & drum.array()] = 255


# ---------------------------------------------------------------- maracas
def maraca(top, axis, gourd_a, gourd_b, egg, handle_len, half0, half1, bark=False):
    """top = far end of the gourd; axis = unit vector from the gourd toward the handle."""
    axis = np.asarray(axis) / np.linalg.norm(axis)
    n = np.array([-axis[1], axis[0]])
    tc = np.asarray(top) + axis * gourd_a
    ink, det = Layer(), Layer()

    th = np.linspace(0, 2 * np.pi, 360)
    gourd = [tc + axis * gourd_a * np.cos(t) + n * gourd_b * np.sin(t) * (1 - egg * np.cos(t)) for t in th]
    ink.poly(gourd)

    neck = tc + axis * (gourd_a - 14)
    end = tc + axis * (gourd_a + handle_len)
    ink.poly([neck - n * half0, end - n * half1, end + n * half1, neck + n * half0])
    for s in (-1, 1):  # slightly rounded corners on the cut end
        ink.dot(end - axis * 3 + n * s * (half1 - 3), 3)

    # where the handle enters the gourd
    j = tc + axis * (gourd_a - 4)
    det.line(j - n * half0 * 1.9, j + n * half0 * 1.9, 4.5)
    if bark:  # lighter collar ring, then bark flecks
        for off in (12, 26):
            c = tc + axis * (gourd_a + off)
            det.line(c - n * half0 * 1.2, c + n * half0 * 1.2, 3.2)
        for off, side in ((78, -1), (132, 1), (182, -1)):
            c = tc + axis * (gourd_a + off) + n * side * half0
            det.poly([c - axis * 6, c + axis * 6, c - n * side * 4])  # small notch in the bark

    # highlight on the upper-left of the gourd
    hl = [tc + axis * (gourd_a - 20) * np.cos(t) + n * (gourd_b - 20) * np.sin(t) * (1 - egg * np.cos(t))
          for t in np.linspace(np.radians(125), np.radians(160), 30)]
    for p0, p1 in zip(hl, hl[1:]):
        det.line(p0, p1, 6.5)

    m = ink.array()
    halo = nd.distance_transform_edt(~m) <= HALO * SS
    canvas[halo] = 255
    canvas[m] = 0
    canvas[det.array() & m] = 255


# Lying on the head as in the photo: gourds on the upper head, handles running down-right past
# the hoop. The bark-handled one is behind, the teardrop one in front.
def from_centre(centre, deg, a):
    ax = np.array([np.cos(np.radians(deg)), np.sin(np.radians(deg))])
    return np.asarray(centre) - ax * a, ax


top, ax = from_centre((606, 292), 49, 74)
maraca(top, ax, gourd_a=74, gourd_b=62, egg=0.12, handle_len=214, half0=13.0, half1=12.0, bark=True)
top, ax = from_centre((500, 364), 37, 72)
maraca(top, ax, gourd_a=72, gourd_b=66, egg=0.30, handle_len=224, half0=14.0, half1=13.0)

# Centre the artwork on the canvas.
ys, xs = np.nonzero(canvas < 128)
dy = (canvas.shape[0] - (ys.max() + ys.min())) // 2
dx = (canvas.shape[1] - (xs.max() + xs.min())) // 2
canvas = np.roll(canvas, (dy, dx), axis=(0, 1))

Image.fromarray(canvas).resize((SIZE, SIZE), Image.LANCZOS).save(ARTWORK / "garifuna-drum-maracas.png")
print("wrote", ARTWORK / "garifuna-drum-maracas.png")
