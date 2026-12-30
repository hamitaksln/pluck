"""Synthesises the soundtrack for film.js: python3 audio.py out.wav

No samples. Strings are additive (each partial decays at its own rate), drums and
effects are shaped noise and sine sweeps. 120 BPM, D major, same clock as film.js.
"""
import sys
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfilt, fftconvolve

SR, LEN = 48000, 27.0
N = int(SR * LEN)
rng = np.random.default_rng(7)
TAU = 2 * np.pi
bus = {k: np.zeros((N + SR * 6, 2)) for k in ("music", "drums", "sfx", "verb")}

NOTE = {"C": 0, "C#": 1, "D": 2, "E": 4, "F#": 6, "G": 7, "G#": 8, "A": 9, "B": 11}
hz = lambda n: 440 * 2 ** ((NOTE[n[:-1]] + 12 * (int(n[-1]) + 1) - 69) / 12)
T = lambda d: np.arange(int(SR * d)) / SR


def filt(x, kind, f, order=2):
    return sosfilt(butter(order, f, kind, fs=SR, output="sos"), x, axis=0)


def put(x, t, gain=1.0, pan=0.0, to="sfx", verb=0.0):
    i = int(round(t * SR))
    a = (pan + 1) * np.pi / 4
    st = x[:, None] * np.array([np.cos(a), np.sin(a)]) * 1.414 if x.ndim == 1 else x
    st = st * gain
    bus[to][i:i + len(st)] += st
    if verb:
        bus["verb"][i:i + len(st)] += st * verb


# ---- instruments ---------------------------------------------------------------
def pluck(f, dur=1.6, bright=1.0, pos=.19, bend=0.0):
    """A plucked string. `bend` starts the note that many semitones away."""
    t = T(dur)
    ph = np.cumsum(f * 2 ** (bend * np.exp(-t * 26) / 12)) / SR
    out = np.zeros_like(t)
    base = 1.5 + f / 420
    for n in range(1, 34):
        fn = f * n * np.sqrt(1 + 6e-5 * n * n)
        if fn > 15000:
            break
        amp = np.sin(np.pi * n * pos) / n ** (1.55 - .4 * bright)
        out += amp * np.exp(-t * base * (1 + .16 * n + .012 * n * n / bright)) * np.sin(TAU * ph * fn / f + n * .4)
    pick = filt(rng.normal(size=len(t)), "bandpass", [1800, 7000]) * np.exp(-t * 420) * .16 * bright
    x = out + pick
    x[:60] *= np.linspace(0, 1, 60)
    return x * np.minimum(1, (dur - t) / .06)


def mallet(f, dur=.7):
    t = T(dur)
    return (np.sin(TAU * f * t) * np.exp(-t * 7) + .35 * np.sin(TAU * f * 3.93 * t) * np.exp(-t * 26)) * np.minimum(1, t * 900)


def pad(notes, dur):
    t = T(dur)
    out = np.zeros((len(t), 2))
    for n in notes:
        for ch in (0, 1):
            for det in (-.0035, .0012, .004):
                f = hz(n) * (1 + det * (1 if ch else -1))
                p = rng.random() * TAU
                out[:, ch] += sum(np.sin(TAU * f * k * t + p * k) / k ** 1.9 for k in (1, 2, 3, 4, 5))
    env = np.minimum(1, t / .35) * np.minimum(1, (dur - t) / .45)
    return filt(out, "lowpass", 2200) * env[:, None] / len(notes)


def bass(f, dur=.42):
    t = T(dur)
    x = np.sin(TAU * f * t) + .45 * np.sin(TAU * 2 * f * t) * np.exp(-t * 7) + .22 * np.sin(TAU * 3 * f * t) * np.exp(-t * 14)
    return np.tanh(x * 1.3) * np.exp(-t * 3.4) * np.minimum(1, t * 300) * np.minimum(1, (dur - t) / .04)


def kick(deep=1.0):
    t = T(.36)
    return np.sin(TAU * (47 * t + 5.2 * (1 - np.exp(-t * 34)))) * np.exp(-t * 9 / deep) + filt(rng.normal(size=len(t)), "highpass", 2500) * np.exp(-t * 500) * .12


def snap():
    t = T(.22)
    n = filt(rng.normal(size=len(t)), "bandpass", [1300, 5200])
    e = sum(np.where(t >= d, np.exp(-(t - d) * k), 0) * a for d, k, a in ((0, 260, .5), (.011, 260, .6), (.022, 30, 1)))
    return n * e


def hat(d=60):
    t = T(.12)
    return filt(rng.normal(size=len(t)), "highpass", 7500) * np.exp(-t * d) * np.minimum(1, t * 2500)


# ---- effects -------------------------------------------------------------------
def key(v=1.0):
    """Mechanical key: a woody thock, then the softer release."""
    t = T(.2)
    def hit(f, a, d):
        u = np.maximum(t - d, 0); on = t >= d
        return on * a * (np.sin(TAU * f * u) * np.exp(-u * 75) + .5 * np.sin(TAU * f * 2.7 * u) * np.exp(-u * 130))
    n = filt(rng.normal(size=len(t)), "bandpass", [1500, 6500])
    return v * (hit(235, .9, 0) + hit(330, .3, .085) + n * (np.exp(-t * 330) * .5 + (t >= .085) * np.exp(-np.maximum(t - .085, 0) * 420) * .2))


def whoosh(dur, lo=300, hi=5000, peak=.6):
    """Noise through a moving band, built from overlapping bands so it glides."""
    t = T(dur); u = t / dur
    env = np.where(u < peak, (u / peak) ** 2.2, ((1 - u) / (1 - peak)) ** 1.6)
    c = np.log(lo) + (np.log(hi) - np.log(lo)) * np.where(u < peak, u / peak, 1 - .5 * (u - peak) / (1 - peak))
    out = np.zeros((len(t), 2))
    for f in np.geomspace(150, 11000, 14):
        w = np.exp(-((np.log(f) - c) / .5) ** 2)
        for ch in (0, 1):
            out[:, ch] += filt(rng.normal(size=len(t)), "bandpass", [f * .8, f * 1.22]) * w
    pan = np.stack([1 - .5 * u, .5 + .5 * u], 1)
    return out * env[:, None] * pan


def pop(f0=260, f1=900, dur=.12):
    t = T(dur)
    f = f0 + (f1 - f0) * (t / dur) ** .6
    return np.sin(TAU * np.cumsum(f) / SR) * np.exp(-t * 28) * np.minimum(1, t * 900)


def shutter():
    t = T(.3)
    n = filt(rng.normal(size=len(t)), "bandpass", [900, 8000])
    e = sum((t >= d) * np.exp(-np.maximum(t - d, 0) * k) * a for d, k, a in ((0, 230, 1), (.035, 60, .35), (.085, 260, .8)))
    return n * e + np.sin(TAU * 140 * t) * np.exp(-t * 45) * .6


def marker(dur, lo=1800, hi=4200):
    t = T(dur)
    n = filt(rng.normal(size=len(t)), "bandpass", [lo, hi])
    return n * np.sin(np.pi * np.clip(t / dur, 0, 1)) ** .6 * (.75 + .25 * np.sin(TAU * 31 * t))


def thud():
    t = T(.5)
    return np.sin(TAU * (52 * t + 3 * (1 - np.exp(-t * 30)))) * np.exp(-t * 8)


def the_pluck(t0, root="D3", gain=1.0):
    """The signature: a cork pop, a bent string, and its octaves ringing out."""
    put(pop(180, 1250, .1), t0 - .02, .5 * gain, verb=.3)
    put(pluck(hz(root), 3, 1.5, bend=-5), t0, .75 * gain, -.15, verb=.45)
    put(pluck(hz(root) * 2, 2.6, 1.4, bend=-5), t0 + .012, .55 * gain, .2, verb=.5)
    put(pluck(hz(root) * 4, 2, 1.1), t0 + .03, .22 * gain, .35, verb=.7)


# ---- score -----------------------------------------------------------------------
CH = {
    "D": ("D2", ["D4", "F#4", "A4", "D5", "E5"]), "Bm": ("B1", ["D4", "F#4", "B4", "D5", "F#5"]),
    "G": ("G1", ["D4", "G4", "B4", "D5", "A5"]), "A": ("A1", ["C#4", "E4", "A4", "C#5", "E5"]),
}
strum = lambda t, notes, g, **k: [put(pluck(hz(n), 2.6, .9), t + i * .016, g, -.5 + i / (len(notes) - 1), "music", .35) for i, n in enumerate(notes)]

# 0–2 four words, four strings, ending on a question
for t, n, p in ((0, "A3", -.4), (.5, "D4", .3), (1, "E4", -.3), (1.5, "B4", .4)):
    put(pluck(hz(n), 2.4, 1.3), t + .012, .62, p, "music", .5)
    put(pluck(hz(n) / 2, 2.0, .8), t + .012, .34, -p, "music", .3)
    put(thud(), t, .28, 0, "drums")
put(whoosh(.7, 250, 6500, .8), 1.45, .5, verb=.2)

# 2–4 the title, then the word is plucked out
put(kick(1.6), 2, .9, 0, "drums"); put(thud(), 2, .5, 0, "drums")
strum(2.0, ["D3", "A3", "D4", "F#4", "A4"], .34)
put(pop(300, 700), 2.24, .3, .3); put(pluck(hz("D5"), 1.6), 2.25, .4, .3, "music", .5)
for i in range(6):
    put(mallet(hz(["A4", "B4", "D5", "E5", "F#5", "A5"][i]), .3), 2.5 + i * .066, .085, .1 + i * .08, verb=.3)
the_pluck(3.0, "D3", 1.1)
put(kick(1.3), 3, .7, 0, "drums")
put(whoosh(.75, 200, 4500, .62), 3.5, .6, verb=.2)

# pads and bass under everything after that
for t, d, ch, g in ((4, 2, "Bm", .30), (6, 2, "A", .26), (8, 2, "D", .3), (10, 2, "Bm", .3), (12, 2, "G", .3), (14, 2, "A", .24), (16, 2, "D", .3), (18, 1, "G", .3), (19, 1, "A", .3), (20, 1, "Bm", .3), (21, 1, "A", .3), (22, 4.6, "D", .3)):
    put(pad(CH[ch][1][:4], d + .4), t - .1, g * .75, 0, "music", .3)
    if 8 <= t < 14 or 16 <= t < 22:
        f = hz(CH[ch][0]); f *= 2 if f < 50 else 1
        for k in np.arange(0, d, .5):
            put(bass(f, .22), t + k, .3, 0, "music"); put(bass(f, .24), t + k + .25, .44, 0, "music")
        arp = [0, 2, 4, 1, 3, 2, 4, 3]
        for i in range(int(d * 8)):
            put(pluck(hz(CH[ch][1][arp[i % 8]]), .7, .75), t + i * .125 + (.012 if i % 2 else 0), .15 if i % 4 else .2, .55 * (-1) ** i, "music", .3)

# 4–8 light groove; freezing the screen thins it out, the drag builds it back up
for i, n in enumerate(["B3", "F#4", "D4", "B4"]):
    put(pluck(hz(n), 1.4, .9), 4 + i * .25, .34, -.3 + .2 * i, "music", .4)
for t in (4, 4.5):
    put(kick(), t, .7, 0, "drums")
put(snap(), 4.5, .34, .1, "drums", .25)
for x in (4.4, 4.44):
    put(pop(240, 520), x, .2, -.2 + (x > 4.42) * .4)
for d, p in ((0, -.15), (.022, .15)):
    put(key(), 5 + d - .02, .75, p, verb=.12)
put(shutter(), 5.03, .75, verb=.3); put(thud(), 5.0, .7)
put(pluck(hz("B2"), 2.4, .7), 5.0, .4, 0, "music", .6)
put(mallet(hz("F#5")), 5.12, .13, 0, verb=.6)
run = ["A4", "B4", "C#5", "E5", "F#5", "A5", "B5", "C#6", "E6"]
for i in range(11):                         # the marquee ticks upward as it grows
    t = 6.125 + i * .125
    put(pluck(hz(run[min(i, 8)]) / 2, .5, 1), t, .12 + .022 * i, -.5 + i * .09, verb=.35)
    put(hat(150), t, .1 + .012 * i, -.5 + i * .09)
for t in (6, 6.5, 7, 7.25, 7.5, 7.625, 7.75):
    put(kick(.8), t, .32 + .05 * (t - 6), 0, "drums")
put(whoosh(1.75, 250, 8000, .96), 6.2, .4)
put(key(), 7.42, .4, .2); put(pop(260, 640), 7.5, .42, .4, verb=.2); put(pop(330, 820), 7.6, .34, .5, verb=.2)

# drums for the two full sections
for a, b in ((8, 14), (16, 22)):
    for t in np.arange(a, b, .5):
        put(kick(), t, .95, 0, "drums")
        put(hat(38), t + .25, .22, .25, "drums")
    for t in np.arange(a + .5, b, 1):
        put(snap(), t, .55, -.05, "drums", .22)
    for i in range(int((b - a) * 8)):
        put(hat(110), a + i * .125 + (.012 if i % 2 else 0), .10 if i % 2 else .055, -.35, "drums")
for t in (13.75, 13.875, 21.75, 21.875):
    put(snap(), t, .35, .2, "drums", .2)

# 8–14 every tool is a key press and a phrase
for t in (8, 9, 10, 11, 13):
    put(key(), t - .02, .7, -.45, verb=.08)
put(marker(.47), 8.08, .26, .1, verb=.15)
for t, n in ((8.0, "A4"), (8.25, "D5"), (8.5, "F#5")):
    put(pluck(hz(n), 1.4, 1.2), t, .4, .1, verb=.4)
put(marker(.45, 2600, 6500), 9.05, .14, .4, verb=.15)
for t, n in ((9.0, "E5"), (9.25, "D5"), (9.5, "A5")):
    put(pluck(hz(n), 1.4, 1.2), t, .4, .35, verb=.4)
put(whoosh(.36, 500, 7000, .85), 10.03, .42, verb=.15)
put(pluck(hz("B4"), 1.2, 1.2), 10, .4, 0, verb=.4)
put(pluck(hz("F#5"), 1.8, 1.5, bend=-7), 10.36, .5, .3, verb=.45); put(pop(500, 180, .1), 10.37, .4, .35)
for i, n in enumerate(["D5", "E5", "F#5", None, "F#5", "A5", "B5", "A5", "F#5", "A5", "D6"]):   # "New record!"
    t = 11.125 + i * .125
    put(key(.8 + .2 * rng.random()), t - .02, .3, -.2 + i * .05)
    if n:
        put(pluck(hz(n), .9 if i < 10 else 2, 1.2), t, .33 if i < 10 else .48, -.2 + i * .05, verb=.4)
put(pop(280, 760), 12.5, .4, .4, verb=.2); put(key(), 12.48, .3, .4)
put(mallet(hz("G5")), 12.5, .2, .4, verb=.4)
put(key(), 12.84, .4, .35); put(mallet(hz("B5")), 12.86, .26, .35, verb=.5)
put(marker(.13, 2200, 5200), 13.05, .28, .1); put(marker(.27, 2600, 6500), 13.18, .3, .2)
put(pluck(hz("B5"), 1, 1.3), 13.07, .36, 0, verb=.45); put(pluck(hz("D6"), 2, 1.3), 13.25, .42, .2, verb=.5)

# 14–16 copy: the band drops out and the shot is plucked off the screen
for d, p in ((0, -.4), (.022, -.2)):
    put(key(), 14 + d - .02, .85, p, verb=.2)
put(shutter(), 14.02, .5, verb=.35); put(kick(1.6), 14, .8, 0, "drums")
the_pluck(14.5, "A2", 1.35); put(kick(1.3), 14.5, .6, 0, "drums")
for i, n in enumerate(["E5", "A5", "C#6"]):
    put(pluck(hz(n), 1.2, .9), 14.875 + i * .125, .22, .3 - .3 * i, verb=.7)
put(whoosh(.66, 250, 7000, .8), 15.38, .75, verb=.2)

# 16–18 paste, and the chat reacts
for d, p in ((0, -.5), (.022, -.3)):
    put(key(), 16 + d - .02, .8, p, verb=.1)
put(thud(), 16, .7, .2); put(pluck(hz("D5"), 2, 1.3), 16, .45, .2, verb=.4); put(pluck(hz("F#5"), 2, 1.2), 16.02, .35, .4, verb=.4)
for t, n, f in ((16.5, "A5", 420), (16.75, "B5", 300), (17.25, "D6", 360)):
    put(pop(f, f * 2.4), t, .42, .4, verb=.25); put(mallet(hz(n)), t, .24, .4, verb=.5)
put(whoosh(.4, 400, 6000, .8), 17.66, .4)

# 18–22 one idea a bar-half
strum(18, ["G3", "D4", "G4", "B4", "D5"], .3); put(whoosh(.4, 300, 5000, .3), 18, .35)
for d in (0, .022):
    put(key(), 18.48 + d, .7, .3)
put(shutter(), 18.5, .4, .2, verb=.25)
for i, n in enumerate(["A4", "B4", "C#5", "E5", "F#5", "A5", "B5", "C#6", "E6"]):   # nine swatches
    put(pluck(hz(n), 1, 1.3), 19 + i * .0625, .34, .1 + .3 * (i % 3), verb=.4); put(pop(250 + 45 * i, 600 + 90 * i, .08), 19 + i * .0625, .22, .1 + .3 * (i % 3))
for i, n in enumerate(["B4", "D5", "F#5", "B5"]):
    put(key(), 20 + i * .25 - .02, .75, .3, verb=.1); put(key(), 20.02 + i * .25 - .02, .5, .5); put(pluck(hz(n), 1.2, 1.2), 20 + i * .25, .38, .3, verb=.4)
strum(21, ["A3", "E4", "A4", "C#5", "E5"], .3)
put(key(), 21.48, .6, .1); put(mallet(hz("E6")), 21.5, .22, .1, verb=.6)
put(whoosh(.6, 300, 8000, .9), 21.45, .5)

# 22–27 the icon assembles: tile, hole, piece. The piece is the last pluck.
put(kick(1.6), 22, .9, 0, "drums"); put(thud(), 22, .6); put(pop(150, 420, .16), 22, .5, verb=.3)
strum(22, ["D3", "A3", "D4"], .3)
put(pop(520, 200, .12), 22.24, .5, verb=.3); put(pluck(hz("A4"), 1.2), 22.25, .35, 0, verb=.4)
put(whoosh(.32, 400, 7000, .9), 22.2, .5)
the_pluck(22.5, "D3", 1.45); put(kick(1.8), 22.5, .9, 0, "drums")
strum(22.52, ["A3", "D4", "F#4", "A4", "D5"], .24)
put(whoosh(.55, 300, 3500, .5), 22.83, .28)
for t, n in ((23, "F#5"), (23.5, "A5"), (23.75, "B5"), (24, "D6")):
    put(pluck(hz(n), 2.2, 1.1), t, .36, .25, verb=.6)
for t in (23.5, 23.75, 24):
    put(snap(), t, .26, .15, verb=.35)
strum(24.5, ["D3", "A3", "D4", "F#4", "A4", "E5"], .3); put(mallet(hz("A6"), 1), 24.55, .07, 0, verb=1)
put(pluck(hz("D2"), 2.5, .8), 24.5, .5, 0, "music", .2)

# ---- mix -------------------------------------------------------------------------
t = np.arange(len(bus["music"])) / SR
duck = np.ones_like(t)
for a, b in ((8, 14), (16, 22)):            # kick side-chain
    for k in np.arange(a, b, .5):
        s = t - k
        duck *= np.where((s >= 0) & (s < .5), 1 - .5 * np.exp(-s * 11), 1)
music = bus["music"] * duck[:, None]
muffled = filt(music, "lowpass", 700)       # the frozen screen: music goes underwater
m = np.interp(t, [4.98, 5.03, 5.9, 7.6], [0, 1, 1, 0])[:, None]
music = music * (1 - m) + muffled * m * 1.2

ir_t = T(1.9)
ir = np.stack([rng.normal(size=len(ir_t)) * np.exp(-ir_t * 4.2) * np.minimum(1, ir_t * 90) for _ in "LR"], 1)
ir = filt(filt(ir, "lowpass", 6500), "highpass", 260); ir /= np.sqrt((ir ** 2).sum(0))
wet = np.stack([fftconvolve(bus["verb"][:, i], ir[:, i])[:len(t)] for i in (0, 1)], 1)

mix = (music + bus["drums"] * .9 + bus["sfx"] * .9 + wet * .5)[:N]
mix = filt(mix, "highpass", 32)
mix += filt(mix, "highpass", 3500, 1) * .45      # air
mix = np.tanh(mix * .8)                     # gentle glue; loudness is set in build.sh
fade = np.clip((LEN - np.arange(N) / SR) / 1.1, 0, 1) ** 1.5
mix *= fade[:, None]
wavfile.write(sys.argv[1], SR, (mix / np.abs(mix).max() * .9).astype(np.float32))
