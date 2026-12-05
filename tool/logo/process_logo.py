"""Builds Octo's brand assets from the source logo image.

Outputs:
  assets/brand/octo_mark.png      the silver octopus mark on transparency (no tile)
  assets/brand/octo_tile.png      the full tile with transparent corners
  assets/brand/octo_mark_mask.png white mark (alpha only), used for tinting and themed icons
  android/app/src/main/res/...    launcher icons (legacy, adaptive foreground/background, monochrome)

Usage: python tool/logo/process_logo.py <source.jpg>
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
SRC = Path(sys.argv[1])

im = Image.open(SRC).convert("RGB")
rgb = np.asarray(im).astype(np.float32)
H, W, _ = rgb.shape
lum = rgb.mean(axis=2)

# The tile: a rounded square with a bright rim, on pure black.
TILE = (2, 8, 1068, 1066)          # left, top, right, bottom (measured)
TILE_RADIUS = 175
RIM = 26                            # rim thickness to drop when extracting the mark


def rounded_mask(box, radius, size):
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)
    return mask


tile_mask = rounded_mask(TILE, TILE_RADIUS, (W, H))
inner_box = (TILE[0] + RIM, TILE[1] + RIM, TILE[2] - RIM, TILE[3] - RIM)
# The rim bends in further than the outline radius suggests, so the extraction area uses a much
# rounder inner shape; the mark itself stays well clear of the corners.
inner_mask = np.asarray(rounded_mask(inner_box, 300, (W, H))) > 0

# Background: fit a quadratic surface to interior pixels that are clearly not the mark.
yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
nx, ny = xx / W, yy / H
band = inner_mask & (lum < 90)
# Exclude the area the mark occupies so tentacle shadows do not bias the fit.
mark_area = (xx > 70) & (xx < 1005) & (yy > 140) & (yy < 915)
samples = band & ~mark_area
A = np.stack([np.ones_like(nx), nx, ny, nx * nx, ny * ny, nx * ny], axis=-1)
coef, *_ = np.linalg.lstsq(A[samples], rgb[samples], rcond=None)
background = A @ coef                                  # (H, W, 3)
bg_lum = background.mean(axis=2)

# Mark alpha from how much brighter than the background a pixel is.
diff = lum - bg_lum
lo, hi = 14.0, 62.0
t = np.clip((diff - lo) / (hi - lo), 0.0, 1.0)
alpha = t * t * (3 - 2 * t)
alpha[~inner_mask] = 0.0

# Un-blend the colour from the background so edges do not keep a dark fringe.
a = np.maximum(alpha, 1e-3)[..., None]
color = np.clip((rgb - (1 - a) * background) / a, 0, 255)
color[alpha < 1e-3] = 0

mark = np.dstack([color, alpha[..., None] * 255]).astype(np.uint8)
mark_img = Image.fromarray(mark, "RGBA")
bbox = mark_img.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
pad = 24
crop = (max(bbox[0] - pad, 0), max(bbox[1] - pad, 0), min(bbox[2] + pad, W), min(bbox[3] + pad, H))
mark_img = mark_img.crop(crop)

brand = ROOT / "assets" / "brand"
brand.mkdir(parents=True, exist_ok=True)
mark_img.save(brand / "octo_mark.png", optimize=True)

# Split the mark into animatable layers: the sound bars (small tall components left and right),
# the play triangle (the component inside the head ring) and the body (everything else).
import json
from scipy import ndimage

mark_np = np.asarray(mark_img).copy()
solid = mark_np[..., 3] > 40
labels, count = ndimage.label(solid)
objects = ndimage.find_objects(labels)
mw, mh = mark_img.size
bars, play_label = [], None
for i, sl in enumerate(objects, start=1):
    ys, xs = sl
    w, h = xs.stop - xs.start, ys.stop - ys.start
    cx, cy = (xs.start + xs.stop) / 2, (ys.start + ys.stop) / 2
    area = int((labels[sl] == i).sum())
    if area < 150:
        continue
    side = cx < mw * 0.3 or cx > mw * 0.7
    if side and w < mw * 0.06 and abs(cy - mh * 0.5) < mh * 0.2:
        bars.append({"x": xs.start, "y": ys.start, "w": w, "h": h, "cx": cx, "cy": cy, "label": i})
    elif abs(cx - mw * 0.5) < mw * 0.08 and cy < mh * 0.45 and w < mw * 0.2 and h < mh * 0.25:
        play_label = i

def layer(keep):
    out = mark_np.copy()
    grown = ndimage.binary_dilation(keep, iterations=6)
    out[..., 3] = np.where(grown, out[..., 3], 0)
    out[out[..., 3] == 0] = 0
    return Image.fromarray(out, "RGBA")

bar_mask = np.zeros_like(solid)
for b in bars:
    bar_mask |= labels == b["label"]
play_mask = labels == play_label if play_label else np.zeros_like(solid)
body_mask = solid & ~bar_mask & ~play_mask
body_soft = ndimage.binary_dilation(body_mask, iterations=6) & ~ndimage.binary_dilation(bar_mask | play_mask, iterations=2)
layer(body_soft).save(brand / "octo_body.png", optimize=True)
if play_label:
    layer(play_mask).save(brand / "octo_play.png", optimize=True)
bars.sort(key=lambda b: b["cx"])
# Bar colours, top and bottom thirds, so the app can draw the bars itself and animate them.
bar_px = mark_np[bar_mask]
ys_all = np.where(bar_mask)[0]
top_sel = ys_all < np.percentile(ys_all, 33)
bot_sel = ys_all > np.percentile(ys_all, 66)
hexc = lambda c: "#%02X%02X%02X" % tuple(int(v) for v in c[:3])
spec = {
    "width": mw,
    "height": mh,
    "barTop": hexc(bar_px[top_sel].mean(axis=0)),
    "barBottom": hexc(bar_px[bot_sel].mean(axis=0)),
    "bars": [{k: round(float(b[k]), 1) for k in ("x", "y", "w", "h")} for b in bars],
    "play": None,
}
if play_label:
    ys, xs = objects[play_label - 1]
    spec["play"] = {"x": xs.start, "y": ys.start, "w": xs.stop - xs.start, "h": ys.stop - ys.start}
(brand / "octo_mark_layout.json").write_text(json.dumps(spec, indent=2), encoding="utf-8")
print("bars", len(bars), "play", spec["play"])

mask = Image.new("RGBA", mark_img.size, (255, 255, 255, 0))
mask.putalpha(mark_img.getchannel("A"))
mask.save(brand / "octo_mark_mask.png", optimize=True)

tile = im.convert("RGBA")
tile.putalpha(tile_mask)
tile = tile.crop(TILE)
tile.save(brand / "octo_tile.png", optimize=True)

# Background plane alone, for the adaptive icon background and the splash.
bg_img = Image.fromarray(np.clip(background, 0, 255).astype(np.uint8), "RGB").crop(inner_box)

# Android launcher icons.
res = ROOT / "android" / "app" / "src" / "main" / "res"
densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
for name, scale in densities.items():
    d = res / f"mipmap-{name}"
    d.mkdir(parents=True, exist_ok=True)
    legacy = int(48 * scale)
    tile.resize((legacy, legacy), Image.LANCZOS).save(d / "ic_launcher.png", optimize=True)
    full = int(108 * scale)
    bg_img.resize((full, full), Image.LANCZOS).save(d / "ic_launcher_background.png", optimize=True)
    # Foreground: the mark fitted into the 72dp safe zone (66% of 108dp), slightly inset.
    fg = Image.new("RGBA", (full, full), (0, 0, 0, 0))
    target = int(full * 0.62)
    m = mark_img.copy()
    m.thumbnail((target, target), Image.LANCZOS)
    fg.alpha_composite(m, ((full - m.width) // 2, (full - m.height) // 2))
    fg.save(d / "ic_launcher_foreground.png", optimize=True)
    mono = Image.new("RGBA", (full, full), (0, 0, 0, 0))
    mm = mask.copy()
    mm.thumbnail((target, target), Image.LANCZOS)
    mono.alpha_composite(mm, ((full - mm.width) // 2, (full - mm.height) // 2))
    mono.save(d / "ic_launcher_monochrome.png", optimize=True)

anydpi = res / "mipmap-anydpi-v26"
anydpi.mkdir(parents=True, exist_ok=True)
(anydpi / "ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@mipmap/ic_launcher_background" />\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
    '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />\n'
    '</adaptive-icon>\n',
    encoding="utf-8",
)

# Preview of the extraction on a contrasting colour, for review.
preview = Image.new("RGBA", mark_img.size, (255, 0, 160, 255))
preview.alpha_composite(mark_img)
preview.convert("RGB").save(ROOT / ".reference" / "logo_extract_preview.png")
print("mark", mark_img.size, "tile", tile.size, "bbox", crop)
