"""Cut the user's Grok art off its backgrounds and size it for Factorio.

backpack: white background (the equipment/item art)
module:   dark grey background (the technology art)
"""
import sys
import numpy as np
from PIL import Image, ImageFilter
from scipy import ndimage

BACKPACK = sys.argv[1]
MODULE = sys.argv[2]
OUT = sys.argv[3]


def square(img, pad=0.0):
    bbox = img.getbbox()
    img = img.crop(bbox)
    w, h = img.size
    s = int(max(w, h) * (1 + pad))
    sq = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sq.paste(img, ((s - w) // 2, (s - h) // 2))
    return sq


def cut_white(path):
    a = np.asarray(Image.open(path).convert("RGB")).astype(float)
    d = 255 - a.min(axis=2)
    alpha = np.clip((d - 8) / 40, 0, 1)
    # un-premultiply the white fringe so edges don't glow white on dark grey
    al = np.maximum(alpha[..., None], 1e-3)
    rgb = np.clip((a - 255 * (1 - al)) / al, 0, 255)
    rgb = np.where(alpha[..., None] > 0, rgb, 0)
    return Image.fromarray(np.dstack([rgb, alpha * 255]).astype(np.uint8), "RGBA")


def cut_grey(path):
    a = np.asarray(Image.open(path).convert("RGB")).astype(float)
    v = a.mean(axis=2)
    sat = a.max(axis=2) - a.min(axis=2)
    # smooth local gradient: background is a soft vignette, the object has edges
    gx = np.abs(ndimage.sobel(v, 0)) + np.abs(ndimage.sobel(v, 1))
    cand = (sat < 9) & (v > 28) & (v < 64) & (gx < 40)
    lab, n = ndimage.label(cand)
    border = set(np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))) - {0}
    bg = np.isin(lab, list(border))
    bg = ndimage.binary_opening(bg, iterations=2)
    fg = ~bg
    fg = ndimage.binary_fill_holes(fg)
    # keep the largest blob (the module)
    lab, n = ndimage.label(fg)
    sizes = ndimage.sum(fg, lab, range(1, n + 1))
    fg = lab == (1 + int(np.argmax(sizes)))
    alpha = Image.fromarray((fg * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.5))
    img = Image.fromarray(a.astype(np.uint8)).convert("RGBA")
    img.putalpha(alpha)
    return img


def save_icon(sq, size, path):
    sq.resize((size, size), Image.LANCZOS).save(path)


backpack = square(cut_white(BACKPACK), pad=0.02)
module = square(cut_grey(MODULE), pad=0.04)

save_icon(backpack, 64, f"{OUT}/graphics/icons/void-beam.png")
save_icon(backpack, 192, f"{OUT}/graphics/equipment/void-beam.png")  # 3x3 at scale 0.5
save_icon(module, 256, f"{OUT}/graphics/technology/void-beam.png")
backpack.save(f"{OUT}/tools/backpack_cutout_full.png")
module.save(f"{OUT}/tools/module_cutout_full.png")

# Thumbnail 144x144: backpack over a dark purple-black vignette
t = 144
yy, xx = np.mgrid[0:t, 0:t]
r = np.sqrt((xx - t / 2) ** 2 + (yy - t * 0.42) ** 2) / (t * 0.7)
glow = np.clip(1 - r, 0, 1) ** 2
bg = np.dstack([18 + 70 * glow, 12 + 20 * glow, 26 + 110 * glow, np.full_like(glow, 255)]).astype(np.uint8)
thumb = Image.fromarray(bg, "RGBA")
bp = backpack.resize((128, 128), Image.LANCZOS)
thumb.alpha_composite(bp, (8, 10))
thumb.convert("RGB").save(f"{OUT}/thumbnail.png")
print("done")
