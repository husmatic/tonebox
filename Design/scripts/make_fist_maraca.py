"""Black-and-white fist holding a Garifuna maraca (gourd shaker), from source-fist-mic.png.

The microphone is removed from the source silhouette and a maraca is drawn along the same axis;
the hand is then put back on top with a thin white outline so the handle reads as gripped.

    python make_fist_maraca.py   -> writes artwork/fist-maraca.png (1000x1000, white background)
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
SOURCES, ICONS, ARTWORK = DESIGN / "sources", DESIGN / "icons", DESIGN / "artwork"
SIZE, SS = 1000, 3  # output size, supersampling

# Components of the source silhouette (from scipy label, 8-bit threshold 128).
HAND = [3, 5, 6, 7, 8, 9]   # fingers, fist/wrist, thumb sliver
# (1, 2 = mic head; 4 = mic neck; 10, 11 = mic tail)

# Microphone axis measured from the source: origin and direction (36 degrees down-right).
ORIGIN = np.array([602.9, 470.5])
AXIS = np.array([0.80958, 0.58701])
PERP = np.array([-AXIS[1], AXIS[0]])
Q0 = 3.0  # centre line offset across the axis

# Maraca, in axis units (t along the axis, negative = toward the head end).
GOURD_CENTER_T, GOURD_A, GOURD_B, GOURD_EGG = -392.0, 130.0, 112.0, 0.14
STICK_HALF, STICK_END_HALF, STICK_FROM, STICK_TO = 30.0, 24.0, -330.0, 255.0
BAND_T, BAND_W = -282.0, 10.0           # white binding band near the gourd's neck
HIGHLIGHT_INSET, HIGHLIGHT_W = 24.0, 10.0
OUTLINE = 7.0                           # white gap around the hand (source gaps are ~7-9 px)


def to_xy(t, q):
    p = ORIGIN + np.outer(t, AXIS) + np.outer(q + Q0, PERP)
    return [tuple(v * SS) for v in p]


def gourd_outline(inset=0.0, th0=0.0, th1=2 * np.pi, n=400):
    """Egg shape: narrow toward the handle (theta=0), fuller at the far end."""
    th = np.linspace(th0, th1, n)
    a, b = GOURD_A - inset, GOURD_B - inset
    t = GOURD_CENTER_T + a * np.cos(th)
    q = b * np.sin(th) * (1 - GOURD_EGG * np.cos(th))
    return to_xy(t, q)


src = np.asarray(Image.open(SOURCES / "source-fist-mic.png").convert("L"), dtype=float)
lab, _ = nd.label(src < 128)
hand_zone = nd.binary_dilation(np.isin(lab, HAND), iterations=2)  # keep the anti-aliased fringe
hand_ink = np.where(hand_zone, (255 - src) / 255.0, 0.0)
hand = nd.zoom(hand_ink, SS, order=3) > 0.5
halo = nd.distance_transform_edt(~hand) <= OUTLINE * SS

canvas = Image.new("L", (SIZE * SS, SIZE * SS), 255)
d = ImageDraw.Draw(canvas)

def capsule(t0, t1, half0, half1):
    """Tapered stick from t0 to t1 with a round end at t1."""
    ts = np.array([t0, t1, t1, t0])
    qs = np.array([-half0, -half1, half1, half0])
    d.polygon(to_xy(ts, qs), fill=0)
    (cx, cy), = to_xy(np.array([t1]), np.zeros(1))
    r = half1 * SS
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=0)


# Handle through the fist.
capsule(STICK_FROM, STICK_TO, STICK_HALF, STICK_END_HALF)

# Gourd, binding band and highlight.
d.polygon(gourd_outline(), fill=0)
band = to_xy(np.array([BAND_T, BAND_T]), np.array([-GOURD_B * 1.3, GOURD_B * 1.3]))
d.line(band, fill=255, width=int(BAND_W * SS))
H0, H1 = np.radians(192), np.radians(250)  # upper side, toward the far end (light from top-left)
d.line(gourd_outline(HIGHLIGHT_INSET, H0, H1, 80), fill=255,
       width=int(HIGHLIGHT_W * SS), joint="curve")
for end in (gourd_outline(HIGHLIGHT_INSET, H0, H0, 1)[0],
            gourd_outline(HIGHLIGHT_INSET, H1, H1, 1)[0]):
    hw = HIGHLIGHT_W * SS / 2
    d.ellipse([end[0] - hw, end[1] - hw, end[0] + hw, end[1] + hw], fill=255)  # round caps

# Hand on top, with its white outline.
img = np.asarray(canvas).copy()
img[halo] = 255
img[hand] = 0

# Centre the artwork on the canvas.
ys, xs = np.nonzero(img < 128)
dy = (img.shape[0] - (ys.max() + ys.min())) // 2
dx = (img.shape[1] - (xs.max() + xs.min())) // 2
img = np.roll(img, (dy, dx), axis=(0, 1))

Image.fromarray(img).resize((SIZE, SIZE), Image.LANCZOS).save(ARTWORK / "fist-maraca.png")
print("wrote", ARTWORK / "fist-maraca.png")
