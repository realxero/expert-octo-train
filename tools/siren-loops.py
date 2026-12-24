#!/usr/bin/env python3
"""Makes the siren files of scripts/lfr/sirens from VIbrant's recordings: long, without a seam, all equally loud.

    python3 tools/siren-loops.py <folder with WAIL.wav, SWEEP.wav, ...> <output folder>

Needs ffmpeg, numpy and scipy. What it does with each recording:
  1. finds the place near the end where the sound is the same as near the start, and lets the end run into the start there
  2. repeats that for two minutes and makes it sound like a siren outside the car (see scripts/lfr/sirens/README.md)
  3. fades the last moment out and the first one in. The script starts the next round while the last one fades, exactly a
     whole number of repeats later, so the tone goes on.
Prints the seconds for data/sirens.luau.
"""
import subprocess, sys, tempfile, os
import numpy as np
from scipy.io import wavfile
from scipy import signal

RATE = 22050        # after the filter nothing above 8 kHz is left that anybody would miss
LONG_S = 120
FADE_S = 0.25
LEVEL = -11.3       # dB, 600 to 3000 Hz
FILTER = ("highpass=f=350,lowpass=f=2600:p=1,lowpass=f=3400:p=1,"
          "aecho=0.9:0.55:38|73|121:0.28|0.18|0.10")
# The sweep recording holds two sweeps, one is enough. The others are used whole.
# name: file, latest start and earliest end of the loop (parts of the whole), length of the crossing in seconds
TONES = {"wail": ("WAIL", 0.01, 0.86, 0.015), "sweep": ("SWEEP", 0.50, 0.45, 0.015),
         "altsweep": ("ALTSWEEP", 0.08, 0.92, 0.004), "warning": ("POLICE_WARNING", 0.10, 0.90, 0.003)}


def loop(x, rate, latest, earliest, cross):
    """One repeat whose end runs into its start: the two places in the recording that sound most alike."""
    n, c = len(x), int(cross * rate)
    first = int(earliest * n)
    tail = x[first:]
    energy = np.convolve(tail ** 2, np.ones(c), "valid")
    best = (-2.0, 0, 0)
    for a in range(0, int(latest * n), max(1, n // 20000)):
        head = x[a:a + c]
        score = signal.fftconvolve(tail, head[::-1], "valid") / np.sqrt(energy * (head ** 2).sum() + 1e-12)
        short = a + int(0.4 * n) - first   # not less than this much of the recording
        if short > 0:
            score[:short] = -2
        k = int(np.argmax(score))
        if score[k] > best[0]:
            best = (float(score[k]), a, first + k)
    score, a, b = best
    out = x[a:b].copy()
    up = np.linspace(0, 1, c)
    out[:c] = x[a:a + c] * up + x[b:b + c] * (1 - up)   # comes from what follows b
    return out, score


def in_band(x, rate):
    sos = signal.butter(4, [600, 3000], "band", fs=rate, output="sos")
    return 10 * np.log10((signal.sosfiltfilt(sos, x) ** 2).mean() + 1e-12)


def main():
    source, target = sys.argv[1:3]
    os.makedirs(target, exist_ok=True)
    for name, (file, latest, earliest, cross) in TONES.items():
        rate, x = wavfile.read(os.path.join(source, file + ".wav"))
        x = x.astype(float) / 32768
        one, score = loop(x if x.ndim == 1 else x.mean(axis=1), rate, latest, earliest, cross)
        # a whole number of samples at both rates: the length of a repeat is rounded by resampling the repeat itself
        length = round(len(one) * RATE / rate)
        one = signal.resample(one, length)
        before, count = int(np.ceil(RATE / length)), int(np.ceil(LONG_S * RATE / length))
        with tempfile.TemporaryDirectory() as tmp:
            a, b = os.path.join(tmp, "a.wav"), os.path.join(tmp, "b.wav")
            wavfile.write(a, RATE, np.tile(one * 0.5, before + count + int(np.ceil(RATE / length))).astype(np.float32))
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", a, "-af", FILTER, "-c:a", "pcm_f32le", b], check=True)
            _, y = wavfile.read(b)
        fade = int(FADE_S * RATE)
        y = y[before * length:before * length + count * length + fade].astype(float)
        y *= 10 ** ((LEVEL - in_band(y, RATE)) / 20)
        up = np.sin(np.linspace(0, np.pi / 2, fade)) ** 2
        y[:fade] *= up
        y[-fade:] *= up[::-1]
        peak = np.abs(y).max()
        if peak > 0.99:
            sys.exit(f"{name}: too loud, peak {peak:.2f}")
        wavfile.write(os.path.join(target, name + ".wav"), RATE, np.round(y * 32767).astype(np.int16))
        print(f"{name}: repeat {length / RATE:.4f} s, likeness at the seam {score:.3f}, round = {count * length / RATE:.4f}, peak {peak:.2f}")


main()
