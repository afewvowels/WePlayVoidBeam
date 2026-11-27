"""Procedural sprites for the singularity. Run from the mod folder:
    python3 tools/make_singularity.py

  sphere.png        the black hole: a near-black shaded sphere with a purple
                    rim and a faint highlight (normal blending, untinted)
  swirl-back.png    tilted accretion swirl, far half (drawn under the sphere)
  swirl-front.png   tilted accretion swirl, near half (drawn over it)
                    Both are 32-frame sheets (8 x 4, 192 px frames) of one
                    third of a turn: the swirl has 3-fold symmetry, so the loop
                    is seamless. Grayscale, additive, colored by tint.
  halo.png          soft round shadow around it (normal blending, alpha only)
  ring.png          thin ring with a soft glow, for the collapse shockwave

The disk is tilted 55 degrees (screen height = cos 55 = 0.574 of its width),
the same tilt control.lua uses for the orbits and the shockwave.
"""
import numpy as np
from PIL import Image

OUT = "graphics/entity/"
TILT = np.radians(55)
C = np.cos(TILT)


def grid(n):
    yy, xx = np.mgrid[0:n, 0:n] + 0.5
    return (xx - n / 2) / (n / 2), (yy - n / 2) / (n / 2)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def gray(v):
    g = (np.clip(v, 0, 1) * 255).astype(np.uint8)
    return np.dstack([g, g, g, np.full_like(g, 255)])


# sphere: content radius 0.94 of the sprite's half-size
n = 192
x, y = grid(n)
R = 0.94
r = np.sqrt(x * x + y * y) / R
z = np.sqrt(np.clip(1 - r * r, 0, 1))
nx, ny = x / R, y / R
rim = (1 - z) ** 3
light = np.clip(-0.55 * nx - 0.6 * ny + 0.58 * z, 0, 1)
spec = light ** 40
rgb = ((6 + 10 * light ** 2)[..., None] * np.array([0.8, 0.7, 1.0])
       + rim[..., None] * np.array([170, 60, 255.0]) * 0.75
       + spec[..., None] * np.array([200, 170, 255.0]) * 0.55)
alpha = 1 - smoothstep(0.975, 1.0, r)
Image.fromarray(np.dstack([np.clip(rgb, 0, 255), alpha * 255]).astype(np.uint8), "RGBA").save(OUT + "sphere.png")

# tilted swirl sheets. Texture radius 1 = the sprite's half-width.
n, frames, cols = 192, 32, 8
x, y = grid(n)
py = y / C
pr = np.sqrt(x * x + py * py)
th = np.arctan2(py, x)
lr = np.log(np.maximum(pr, 1e-3))
rng = np.random.default_rng(7)
streaks = [(3 * int(rng.integers(3, 8)), rng.uniform(0, 2 * np.pi)) for _ in range(14)]  # multiples of 3
k, arms = 2.4, 3
env = smoothstep(0.33, 0.45, pr) * (1 - smoothstep(0.6, 1.0, pr)) * np.clip(1.15 - pr, 0, 1) ** 1.5 * 1.6
back_mask, front_mask = py < 0, py >= 0
sheets = {"back": [], "front": []}
for f in range(frames):
    spin = f / frames * (2 * np.pi / 3)
    a = (0.5 + 0.5 * np.cos((th - spin) * arms - k * arms * lr)) ** 3
    st = sum((0.5 + 0.5 * np.cos((th - spin) * fr - k * fr * lr + p)) ** 8 for fr, p in streaks) / 6
    v = (0.6 * a + 0.4 * np.clip(st, 0, 1) * (0.4 + 0.6 * a)) * env
    sheets["back"].append(np.where(back_mask, v, 0))
    sheets["front"].append(np.where(front_mask, v, 0))
for name, fr in sheets.items():
    rows = frames // cols
    sheet = np.zeros((rows * n, cols * n))
    for i, v in enumerate(fr):
        sheet[(i // cols) * n:(i // cols + 1) * n, (i % cols) * n:(i % cols + 1) * n] = v
    Image.fromarray(gray(sheet), "RGBA").save(OUT + f"swirl-{name}.png")

# halo: darkening that fades out to the sprite edge
x, y = grid(256)
r = np.sqrt(x * x + y * y)
a = ((1 - smoothstep(0.2, 1.0, r)) ** 1.6 * 255).astype(np.uint8)
w = np.full_like(a, 255)
Image.fromarray(np.dstack([w, w, w, a]), "RGBA").save(OUT + "halo.png")

# ring (shockwave): sharp line at 0.8 + wide soft glow
line = np.exp(-((r - 0.8) / 0.022) ** 2)
glow = np.exp(-((r - 0.8) / 0.12) ** 2) * 0.35
Image.fromarray(gray((line + glow) * (r < 0.99)), "RGBA").save(OUT + "ring.png")
print("singularity sprites written")
