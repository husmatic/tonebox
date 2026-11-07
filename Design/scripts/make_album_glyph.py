"""Albums-row glyph: a CD sliding out of its case, with the name GARIFUNA / COLLECTIVE on the cover.

Drawn as geometry, not traced: from the album reference (sources/source-album-cd.webp) only the name
is kept, stacked and justified on the cover and printed on the disc; the photo, the "THE", the AYÓ logo and all disc
printing are left out. The lettering is Impact, converted to outlines so the SVG needs no font.

    python make_album_glyph.py
        -> artwork/album-cd.svg   (true vector: paths only, transparent background)
        -> artwork/album-cd.png   (preview, black on white)
        -> Tonebox/Assets.xcassets/GarifunaAlbum.imageset (template glyph for the app)
"""
import json
import math
from pathlib import Path

import numpy as np
from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont
from PIL import Image, ImageChops, ImageDraw
from scipy import ndimage as nd

DESIGN = Path(__file__).resolve().parent.parent
ARTWORK = DESIGN / "artwork"
ASSET = DESIGN.parent / "Tonebox" / "Assets.xcassets" / "GarifunaAlbum.imageset"
FONT = Path("C:/Windows/Fonts/impact.ttf")

# ---- geometry (1000-unit canvas) ---------------------------------------------------------------
CASE = (90, 220, 650, 780)          # x0, y0, x1, y1 of the jewel case
CASE_R = 24                         # corner radius
SPINE_X, SPINE_W = 138, 11          # slit between the hinge spine and the cover
TEXT_BOX = (230, 545, 615, 745)     # GARIFUNA / COLLECTIVE, justified to this box (lower right, as on the cover)
LINE_GAP = 14
DISC_C, DISC_R = (770, 470), 250    # the disc, slid out to the right from behind the case
HOLE_R, HUB_R, HUB_W = 46, 112, 9   # centre hole, edge of the clear hub ring
SHINE = [(178, 8, 62), (214, 14, 52)]    # (radius, from deg, to deg): light arcs, lower right of the disc
DISC_TEXT_BOX = (682, 268, 878, 338)   # the name on the disc, above the hole (as printed on the CD)
DISC_TEXT_TILT = -10                    # degrees, rising to the right like the print on the disc
SHINE_W = 9
GAP = 16                            # space between case and disc


class FlatPen(BasePen):
    """Collects glyph outlines as flattened polygons."""

    def __init__(self, glyphset, steps=10):
        super().__init__(glyphset)
        self.contours, self.cur, self.steps = [], None, steps

    def _moveTo(self, p):
        self.cur = [p]

    def _lineTo(self, p):
        self.cur.append(p)

    def _qCurveToOne(self, p1, p2):
        p0 = self.cur[-1]
        for i in range(1, self.steps + 1):
            t = i / self.steps
            self.cur.append(((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
                             (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1]))

    def _curveToOne(self, p1, p2, p3):
        p0 = self.cur[-1]
        for i in range(1, self.steps + 1):
            t = i / self.steps
            a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t * t, t ** 3
            self.cur.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0],
                             a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))

    def _closePath(self):
        if self.cur:
            self.contours.append(self.cur)
        self.cur = None

    _endPath = _closePath


def text_line(font, text):
    """Outline contours of `text` in font units (y up), plus its advance width and cap height."""
    gs, cmap = font.getGlyphSet(), font.getBestCmap()
    contours, x = [], 0.0
    for ch in text:
        name = cmap[ord(ch)]
        pen = FlatPen(gs)
        gs[name].draw(pen)
        contours += [[(px + x, py) for px, py in c] for c in pen.contours]
        x += gs[name].width
    ys = [p[1] for c in contours for p in c]
    return contours, x, max(ys)


def lettering(box=TEXT_BOX, gap=LINE_GAP):
    """GARIFUNA over COLLECTIVE, each line scaled to the text box width (justified like the cover)."""
    LINE_GAP = gap
    font = TTFont(FONT)
    x0, y0, x1, y1 = box
    lines = [text_line(font, t) for t in ("GARIFUNA", "COLLECTIVE")]
    out, widths = [], x1 - x0
    # heights after scaling each line to the box width
    scaled = [(c, widths / adv, cap) for c, adv, cap in lines]
    total = sum(cap * s for _, s, cap in scaled) + LINE_GAP
    fit = min(1.0, (y1 - y0) / total)          # shrink both lines if they'd overflow the box
    y = y1 - (y1 - y0 - total * fit)           # bottom-aligned
    for contours, s, cap in reversed(scaled):   # build bottom line first
        s *= fit
        xoff = x1 - (widths * fit)              # right-aligned
        for c in contours:
            out.append([(xoff + px * s, y - py * s) for px, py in c])
        y -= cap * s + LINE_GAP * fit
    return out


def rounded_rect(x0, y0, x1, y1, r, n=10):
    pts = []
    for cx, cy, a0 in ((x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)):
        for i in range(n + 1):
            a = math.radians(a0 + 90 * i / n)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def circle(c, r, n=180):
    return [(c[0] + r * math.cos(2 * math.pi * i / n), c[1] + r * math.sin(2 * math.pi * i / n)) for i in range(n)]


def arc(c, r, a0, a1, n=40):
    return [(c[0] + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             c[1] + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


x0, y0, x1, y1 = CASE
case_outline = rounded_rect(*CASE, CASE_R)
spine_slit = [(SPINE_X, y0 + 14), (SPINE_X + SPINE_W, y0 + 14), (SPINE_X + SPINE_W, y1 - 14), (SPINE_X, y1 - 14)]
letters = lettering()
case_contours = [case_outline, spine_slit] + letters          # even-odd: slit and letters are holes


def rotate(contours, deg, about):
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    return [[(about[0] + (x - about[0]) * ca - (y - about[1]) * sa,
              about[1] + (x - about[0]) * sa + (y - about[1]) * ca) for x, y in c] for c in contours]


bx0, by0, bx1, by1 = DISC_TEXT_BOX
disc_letters = rotate(lettering(DISC_TEXT_BOX, 8), DISC_TEXT_TILT, ((bx0 + bx1) / 2, (by0 + by1) / 2))
for c in disc_letters:  # keep every letter on the visible label area of the disc
    for x, y in c:
        r = math.hypot(x - DISC_C[0], y - DISC_C[1])
        assert HUB_R + HUB_W + 4 < r < DISC_R - 8 and x > CASE[2] + GAP + 6, (x, y, r)

# ---- SVG (vector) ------------------------------------------------------------------------------
def d_of(contours):
    return " ".join("M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in c) + " Z" for c in contours)


ex = rounded_rect(x0 - GAP, y0 - GAP, x1 + GAP, y1 + GAP, CASE_R + GAP)
shine_paths = "".join(
    f'<path d="M{" L".join(f"{x:.1f},{y:.1f}" for x, y in arc(DISC_C, r, a, b))}" fill="none" stroke="black" '
    f'stroke-width="{SHINE_W}" stroke-linecap="round"/>' for r, a, b in SHINE)
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="40 170 1030 660" width="1030" height="660">
  <title>CD sliding out of its case - Garifuna Collective</title>
  <defs>
    <mask id="disc-cut" maskUnits="userSpaceOnUse" x="0" y="0" width="1100" height="1000">
      <rect x="0" y="0" width="1100" height="1000" fill="white"/>
      <path d="{d_of([ex])}" fill="black"/>
      <circle cx="{DISC_C[0]}" cy="{DISC_C[1]}" r="{HUB_R}" fill="none" stroke="black" stroke-width="{HUB_W}"/>
      {shine_paths}
      <path d="{d_of(disc_letters)}" fill="black" fill-rule="evenodd"/>
    </mask>
  </defs>
  <path d="M{DISC_C[0] + DISC_R},{DISC_C[1]} A{DISC_R},{DISC_R} 0 1,0 {DISC_C[0] - DISC_R},{DISC_C[1]} A{DISC_R},{DISC_R} 0 1,0 {DISC_C[0] + DISC_R},{DISC_C[1]} Z
           M{DISC_C[0] + HOLE_R},{DISC_C[1]} A{HOLE_R},{HOLE_R} 0 1,0 {DISC_C[0] - HOLE_R},{DISC_C[1]} A{HOLE_R},{HOLE_R} 0 1,0 {DISC_C[0] + HOLE_R},{DISC_C[1]} Z"
        fill="black" fill-rule="evenodd" mask="url(#disc-cut)"/>
  <path d="{d_of(case_contours)}" fill="black" fill-rule="evenodd"/>
</svg>
'''
ARTWORK.mkdir(exist_ok=True)
(ARTWORK / "album-cd.svg").write_text(svg, encoding="utf-8")

# ---- raster from the same geometry -------------------------------------------------------------
SS, W, H, OX, OY = 3, 1030, 660, 40, 170


def P(pts):
    return [((x - OX) * SS, (y - OY) * SS) for x, y in pts]


def fill(contours):
    """Even-odd fill of several contours."""
    acc = Image.new("1", (W * SS, H * SS), 0)
    for c in contours:
        m = Image.new("1", acc.size, 0)
        ImageDraw.Draw(m).polygon(P(c), fill=1)
        acc = ImageChops.logical_xor(acc, m)
    return np.asarray(acc, dtype=bool)


disc = fill([circle(DISC_C, DISC_R, 720), circle(DISC_C, HOLE_R, 240)])
cut = Image.new("1", (W * SS, H * SS), 0)
dc = ImageDraw.Draw(cut)
dc.polygon(P(ex), fill=1)
cx, cy = (DISC_C[0] - OX) * SS, (DISC_C[1] - OY) * SS
dc.ellipse([cx - HUB_R * SS, cy - HUB_R * SS, cx + HUB_R * SS, cy + HUB_R * SS], outline=1, width=HUB_W * SS)
for r, a, b in SHINE:
    pts = P(arc(DISC_C, r, a, b))
    dc.line(pts, fill=1, width=SHINE_W * SS, joint="curve")
    for x, y in (pts[0], pts[-1]):
        rr = SHINE_W * SS / 2
        dc.ellipse([x - rr, y - rr, x + rr, y + rr], fill=1)
ink = (disc & ~np.asarray(cut, dtype=bool) & ~fill(disc_letters)) | fill(case_contours)

alpha = Image.fromarray(ink.astype(np.uint8) * 255).resize((W, H), Image.LANCZOS)
Image.fromarray(255 - np.asarray(alpha)).save(ARTWORK / "album-cd.png")

a = np.asarray(alpha, dtype=float) / 255.0
ys, xs = np.nonzero(a > 0.02)
a = a[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
h, w = a.shape
side = max(h, w)
sq = np.zeros((side, side))
sq[(side - h) // 2:(side - h) // 2 + h, (side - w) // 2:(side - w) // 2 + w] = a
glyph = Image.new("RGBA", (600, 600), (0, 0, 0, 0))
glyph.putalpha(Image.fromarray((sq * 255).astype(np.uint8)).resize((600, 600), Image.LANCZOS))
ASSET.mkdir(parents=True, exist_ok=True)
glyph.save(ASSET / "GarifunaAlbum.png")
(ASSET / "Contents.json").write_text(json.dumps({
    "images": [{"filename": "GarifunaAlbum.png", "idiom": "universal"}],
    "info": {"author": "xcode", "version": 1},
    "properties": {"template-rendering-intent": "template"},
}, indent=2) + "\n")
print("wrote", ARTWORK / "album-cd.svg", ARTWORK / "album-cd.png", ASSET / "GarifunaAlbum.png")
