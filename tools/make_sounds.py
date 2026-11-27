"""Synthesized void sounds, built from sine waves and filtered noise (no
recordings). Run from the mod folder: python3 tools/make_sounds.py
Needs numpy, scipy and ffmpeg (writes .ogg)."""
import subprocess, os
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfilt

SR = 44100
OUT = "sound/"
rng = np.random.default_rng(13)


def t_(sec):
    return np.arange(int(SR * sec)) / SR


def lowpass(x, hz, order=4):
    return sosfilt(butter(order, hz, "low", fs=SR, output="sos"), x)


def bandpass(x, lo, hi, order=3):
    return sosfilt(butter(order, [lo, hi], "band", fs=SR, output="sos"), x)


def fades(x, fin, fout):
    n = len(x)
    a, b = int(SR * fin), int(SR * fout)
    env = np.ones(n)
    if a: env[:a] = np.sin(np.linspace(0, np.pi / 2, a)) ** 2
    if b: env[n - b:] = np.cos(np.linspace(0, np.pi / 2, b)) ** 2
    return x * env


def sweep(f0, f1, t, curve=1.0):
    u = (t / t[-1]) ** curve
    f = f0 + (f1 - f0) * u
    return np.sin(2 * np.pi * np.cumsum(f) / SR), f


def write(name, x, peak=0.8):
    x = x / (np.max(np.abs(x)) + 1e-9) * peak
    wav = f"/tmp/{name}.wav"
    wavfile.write(wav, SR, (x * 32767).astype(np.int16))
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-c:a", "libvorbis",
                    "-q:a", "5", OUT + name + ".ogg"], check=True)
    os.remove(wav)


# Hum: 1.25 s chunks retriggered every second (0.25 s overlap). A low drone
# with slow beating, a sub rumble and a faint airy hiss being drawn inward.
for k in range(3):
    t = t_(1.25)
    base = 41 + k * 1.5
    drone = (np.sin(2 * np.pi * base * t) + 0.6 * np.sin(2 * np.pi * (base * 2 + 0.7) * t)
             + 0.3 * np.sin(2 * np.pi * (base * 3 - 0.5) * t + k))
    drone *= 0.75 + 0.25 * np.sin(2 * np.pi * (1.6 + 0.3 * k) * t + k)
    rumble = lowpass(rng.standard_normal(len(t)), 90) * 6
    hiss = bandpass(rng.standard_normal(len(t)), 900 + 200 * k, 2600)
    hiss *= 0.12 * (0.5 + 0.5 * np.sin(2 * np.pi * 0.8 * t + 2 * k))
    write(f"void-hum-{k + 1}", fades(drone + rumble + hiss, 0.25, 0.25), 0.7)

# Beam start: a quick dark rising whoosh into the hum
t = t_(0.55)
s, _ = sweep(30, 70, t, 0.6)
noise = bandpass(rng.standard_normal(len(t)), 200, 1800) * np.linspace(0, 1, len(t)) ** 2
write("void-beam-start", fades(s + 0.5 * noise, 0.02, 0.2), 0.75)

# Beam stop: the hum sagging away (soft fade-in like the hum chunks)
t = t_(0.8)
s, _ = sweep(44, 22, t, 0.7)
rum = lowpass(rng.standard_normal(len(t)), 80) * 5 * np.linspace(1, 0, len(t))
write("void-beam-stop", fades((s + rum) * np.linspace(1, 0, len(t)) ** 1.5, 0.25, 0.3), 0.6)

# Singularity opens: reverse-cymbal style swell that drops into a deep "whoom"
t = t_(1.0)
sw = bandpass(rng.standard_normal(len(t)), 300, 5000) * np.linspace(0, 1, len(t)) ** 3
sw[int(SR * 0.55):] *= np.linspace(1, 0, len(t) - int(SR * 0.55)) ** 3
boom_t = t_(0.6)
boom, _ = sweep(70, 28, boom_t, 0.5)
boom *= np.exp(-boom_t * 5)
x = 0.6 * sw
x[int(SR * 0.4):int(SR * 0.4) + len(boom_t)] += boom
write("void-open", fades(x, 0.01, 0.1), 0.8)

# Collapse: rising suck (pitch climbs as it shrinks) then a hard low thump
t = t_(0.5)
suck, _ = sweep(60, 420, t, 2.2)
suck *= np.linspace(0.2, 1, len(t)) ** 2
air = bandpass(rng.standard_normal(len(t)), 600, 6000) * np.linspace(0, 1, len(t)) ** 4 * 0.5
th = t_(0.9)
thump, _ = sweep(90, 30, th, 0.3)
thump *= np.exp(-th * 6)
crack = bandpass(rng.standard_normal(len(th)), 1500, 8000) * np.exp(-th * 30) * 0.6
tail = lowpass(rng.standard_normal(len(th)), 120) * 4 * np.exp(-th * 4)
x = np.concatenate([suck + air, thump + crack + tail])
write("void-collapse", fades(x, 0.01, 0.15), 0.9)

# Swallow: a tiny wet "gloop" when an enemy is pulled in
t = t_(0.28)
g, _ = sweep(320, 90, t, 0.5)
g *= np.exp(-t * 14)
write("void-swallow", fades(g, 0.003, 0.05), 0.6)
print("sounds written")
