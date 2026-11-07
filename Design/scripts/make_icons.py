"""Draws the two Erému app-icon options (1024x1024, no transparency, as iOS wants).

Shapes are measured from the reference images and redrawn as clean geometry.
Palette: yellow #FFD700, white #FFFFFF, black #000000.

    python make_icons.py        -> writes icons/01-heart-bars.png/.svg and icons/02-sound-wave.png/.svg
"""
from pathlib import Path
from PIL import Image, ImageDraw

YELLOW, WHITE, BLACK = "#FFD700", "#FFFFFF", "#000000"
SIZE, SS = 1024, 4  # output size, supersampling factor
OUT = Path(__file__).resolve().parent.parent / "icons"

# Heart of bars (reference units). Each bar: (x, line_top, line_bottom, knob_top, knob_bottom or None).
HEART = [
    (291.5, 226, 268, None, None),
    (310.5, 211, 285, None, None),
    (329.5, 214, 303, 242, 303),
    (348.5, 233, 322, 256, 281),
    (367.5, 241, 340, 270, 295),
    (386.5, 233, 322, 256, 281),
    (405.5, 214, 303, 242, 303),
    (424.5, 211, 285, None, None),
    (443.5, 226, 268, None, None),
]
HEART_LINE, HEART_KNOB = 5.5, 13.0  # slightly heavier than the reference so it reads on the home screen
HEART_SCALE = 4.0

# Sound wave (reference units): (x_left, x_right, top, bottom)
WAVE = [
    (284, 333, 483, 595),
    (372, 421, 402, 677),
    (461, 510, 471, 608),
    (560, 609, 325, 753),
    (659, 708, 419, 660),
    (747, 796, 483, 595),
]
WAVE_SCALE = 1.17


def heart_shapes():
    xs = [b[0] for b in HEART]
    tops = [b[1] for b in HEART]
    bottoms = [b[2] for b in HEART]
    cx, cy = (min(xs) + max(xs)) / 2, (min(tops) + max(bottoms)) / 2
    tf = lambda x, y: ((x - cx) * HEART_SCALE + SIZE / 2, (y - cy) * HEART_SCALE + SIZE / 2)
    shapes = []  # (x0, y0, x1, y1, radius, colour)
    for x, lt, lb, kt, kb in HEART:
        (x0, y0), (x1, y1) = tf(x - HEART_LINE / 2, lt), tf(x + HEART_LINE / 2, lb)
        shapes.append((x0, y0, x1, y1, (x1 - x0) / 2, YELLOW))
    for x, lt, lb, kt, kb in HEART:  # knobs on top of the lines
        if kt is None:
            continue
        (x0, y0), (x1, y1) = tf(x - HEART_KNOB / 2, kt), tf(x + HEART_KNOB / 2, kb)
        shapes.append((x0, y0, x1, y1, (x1 - x0) / 2, WHITE))
    return BLACK, shapes


def wave_shapes():
    cx = (min(b[0] for b in WAVE) + max(b[1] for b in WAVE)) / 2
    cy = (min(b[2] for b in WAVE) + max(b[3] for b in WAVE)) / 2
    tf = lambda x, y: ((x - cx) * WAVE_SCALE + SIZE / 2, (y - cy) * WAVE_SCALE + SIZE / 2)
    shapes = []
    for l, r, t, b in WAVE:
        (x0, y0), (x1, y1) = tf(l, t), tf(r, b)
        shapes.append((x0, y0, x1, y1, (x1 - x0) / 2, BLACK))
    return YELLOW, shapes


def render_png(background, shapes, path):
    img = Image.new("RGB", (SIZE * SS, SIZE * SS), background)
    d = ImageDraw.Draw(img)
    for x0, y0, x1, y1, r, colour in shapes:
        d.rounded_rectangle([x0 * SS, y0 * SS, x1 * SS, y1 * SS], radius=r * SS, fill=colour)
    img.resize((SIZE, SIZE), Image.LANCZOS).save(path)


def render_svg(background, shapes, path):
    rects = "\n".join(
        f'  <rect x="{x0:.1f}" y="{y0:.1f}" width="{x1 - x0:.1f}" height="{y1 - y0:.1f}" rx="{r:.1f}" fill="{c}"/>'
        for x0, y0, x1, y1, r, c in shapes
    )
    path.write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}">\n'
        f'  <rect width="{SIZE}" height="{SIZE}" fill="{background}"/>\n{rects}\n</svg>\n',
        encoding="utf-8",
    )


if __name__ == "__main__":
    for name, make in (("01-heart-bars", heart_shapes), ("02-sound-wave", wave_shapes)):
        bg, shapes = make()
        render_png(bg, shapes, OUT / f"{name}.png")
        render_svg(bg, shapes, OUT / f"{name}.svg")
        print("wrote", OUT / f"{name}.png")
