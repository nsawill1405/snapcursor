#!/usr/bin/env python3
"""Original synthesized soundtrack for the SnapCursor trailer (28s, 48 kHz stereo)."""

import math
import sys
import wave
from pathlib import Path

import numpy as np

SR = 48000
DURATION = 28.0
N = int(SR * DURATION)
rng = np.random.default_rng(20261231)

L = np.zeros(N, dtype=np.float64)
R = np.zeros(N, dtype=np.float64)


def hz(midi):
    return 440.0 * (2.0 ** ((midi - 69) / 12.0))


def add(start, sig_l, sig_r=None, gain=1.0):
    if sig_r is None:
        sig_r = sig_l
    i0 = int(round(start * SR))
    if i0 >= N:
        return
    if i0 < 0:
        sig_l = sig_l[-i0:]
        sig_r = sig_r[-i0:]
        i0 = 0
    n = min(len(sig_l), N - i0)
    if n <= 0:
        return
    L[i0:i0 + n] += sig_l[:n] * gain
    R[i0:i0 + n] += sig_r[:n] * gain


def add_pan(start, sig, pan=0.0, gain=1.0):
    # Equal-power pan: -1 left, 0 centre, 1 right.
    angle = (pan + 1.0) * math.pi / 4.0
    add(start, sig * math.cos(angle), sig * math.sin(angle), gain)


def fade_edges(sig, attack=0.005, release=0.02):
    n = len(sig)
    a = min(n, int(attack * SR))
    r = min(n, int(release * SR))
    out = sig.copy()
    if a > 0:
        out[:a] *= np.linspace(0, 1, a) ** 1.5
    if r > 0:
        out[-r:] *= np.linspace(1, 0, r) ** 1.5
    return out


def bell(freq, duration=0.7, decay=0.22):
    t = np.arange(int(duration * SR)) / SR
    env = (1 - np.exp(-t / 0.004)) * np.exp(-t / decay)
    sig = np.sin(2 * np.pi * freq * t)
    sig += 0.28 * np.sin(2 * np.pi * freq * 2.0 * t) * np.exp(-t / (decay * 0.45))
    sig += 0.10 * np.sin(2 * np.pi * freq * 3.0 * t) * np.exp(-t / (decay * 0.30))
    return sig * env


def pad_note(freq, duration, detune=0.0):
    t = np.arange(int(duration * SR)) / SR
    phase = 2 * np.pi * freq * (1 + detune) * t
    lfo = 0.75 + 0.25 * np.sin(2 * np.pi * 0.17 * t + freq * 0.01)
    sig = np.sin(phase)
    sig += 0.22 * np.sin(2 * phase + 0.3)
    sig += 0.06 * np.sin(3 * phase + 1.1)
    return sig * lfo


def pad_chord(notes, duration):
    n = int(duration * SR)
    left = np.zeros(n)
    right = np.zeros(n)
    for i, midi in enumerate(notes):
        f = hz(midi)
        pan = (-0.55 + 1.1 * (i / max(1, len(notes) - 1)))
        a = np.cos((pan + 1) * math.pi / 4)
        b = np.sin((pan + 1) * math.pi / 4)
        left += pad_note(f, duration, -0.0018) * a
        right += pad_note(f, duration, 0.0018) * b
    env = np.ones(n)
    attack = min(n, int(0.28 * SR))
    release = min(n, int(0.55 * SR))
    env[:attack] = np.sin(np.linspace(0, math.pi / 2, attack)) ** 2
    env[-release:] *= np.cos(np.linspace(0, math.pi / 2, release)) ** 2
    return left * env / len(notes), right * env / len(notes)


# Chord map: each entry is (start, end, root_midi, pad_notes).
chords = [
    (0.0, 2.0, 45, [57, 60, 64, 69]),      # Am
    (2.0, 4.0, 41, [53, 57, 60, 64]),      # Fmaj7
    (4.0, 6.0, 36, [48, 52, 55, 60]),      # C
    (6.0, 8.0, 43, [55, 59, 62, 67]),      # G
    (8.0, 10.0, 45, [57, 60, 64, 69]),     # Am
    (10.0, 12.0, 41, [53, 57, 60, 64]),    # F
    (12.0, 14.0, 36, [48, 52, 55, 60]),    # C
    (14.0, 16.0, 43, [55, 59, 62, 67]),    # G
    (16.0, 18.0, 45, [57, 60, 64, 69]),    # Am
    (18.0, 20.0, 41, [53, 57, 60, 64]),    # F
    (20.0, 22.0, 36, [48, 52, 55, 60]),    # C
    (22.0, 23.0, 43, [55, 59, 62, 67]),    # G pickup
    (23.0, 25.0, 41, [53, 57, 60, 64, 69]),  # Fmaj7 lift
    (25.0, 27.0, 36, [48, 52, 55, 60, 64]),  # C add9
    (27.0, 28.0, 36, [48, 52, 55, 60, 64]),  # C tail
]

padL = np.zeros(N)
padR = np.zeros(N)
for start, end, root, notes in chords:
    dur = (end - start) + 0.45
    pl, pr = pad_chord(notes, dur)
    i0 = int(round(start * SR))
    n = min(len(pl), N - i0)
    padL[i0:i0 + n] += pl[:n]
    padR[i0:i0 + n] += pr[:n]

# Pad level follows the scenes.
env_keys_t = [0.0, 0.35, 3.3, 3.45, 5.1, 5.25, 12.9, 13.1, 19.3, 19.45, 22.9, 23.1, 27.1, 27.85, 28.0]
env_keys_v = [0.0, 0.55, 0.55, 0.72, 0.72, 0.88, 0.88, 0.95, 0.95, 0.82, 0.82, 1.0, 1.0, 0.0, 0.0]
t_all = np.arange(N) / SR
pad_env = np.interp(t_all, env_keys_t, env_keys_v)
pad_gain = 0.34
L += padL * pad_env * pad_gain
R += padR * pad_env * pad_gain

# Sub bass / bassline from the drop at 6.0 through the demo and montage.
def bass_note(freq, duration=0.22):
    t = np.arange(int(duration * SR)) / SR
    env = (1 - np.exp(-t / 0.008)) * np.exp(-t / (duration * 0.55))
    sig = np.sin(2 * np.pi * freq * t)
    sig += 0.22 * np.sin(2 * np.pi * 2 * freq * t) * np.exp(-t / 0.09)
    return fade_edges(sig * env, 0.002, 0.02)


def root_at(time):
    for start, end, root, _ in chords:
        if start <= time < end:
            return root
    return 36


def bass_line(start_t, end_t, step=0.5, gain=0.30, pattern=(1.0, 0.62, 0.85, 0.62)):
    i = 0
    t = start_t
    while t < end_t - 0.001:
        f = hz(root_at(t) - 12)
        dur = 0.26 if step >= 0.5 else 0.18
        vel = pattern[i % len(pattern)]
        if step == 0.5:
            add_pan(t, bass_note(f, dur), 0.0, gain * vel)
        else:
            if i % 2 == 0:
                add_pan(t, bass_note(f, dur), 0.0, gain * vel)
        t += step
        i += 1


bass_line(6.0, 19.0, step=0.5, gain=0.30)
bass_line(19.5, 22.5, step=1.0, gain=0.20, pattern=(1.0,))
# Final long roots under the end card.
for st, root in [(23.0, 41), (25.0, 36), (27.0, 36)]:
    dur = 1.9 if st < 27 else 0.9
    t = np.arange(int(dur * SR)) / SR
    env = (1 - np.exp(-t / 0.03)) * np.exp(-t / (dur * 1.6))
    sig = np.sin(2 * np.pi * hz(root - 12) * t) + 0.16 * np.sin(2 * np.pi * 2 * hz(root - 12) * t)
    add_pan(st, fade_edges(sig * env, 0.01, 0.2), 0.0, 0.25)


# Kick.
def kick():
    t = np.arange(int(0.42 * SR)) / SR
    freq = 46 + 95 * np.exp(-t / 0.035)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    env = (1 - np.exp(-t / 0.002)) * np.exp(-t / 0.17)
    click = rng.normal(0, 1, len(t)) * np.exp(-t / 0.004) * 0.12
    return np.tanh((np.sin(phase) * env + click) * 1.4) * env


def snare():
    t = np.arange(int(0.28 * SR)) / SR
    noise = rng.normal(0, 1, len(t))
    bright = noise - np.convolve(noise, np.ones(8) / 8, mode="same")
    env = (1 - np.exp(-t / 0.002)) * np.exp(-t / 0.085)
    body = np.sin(2 * np.pi * 190 * t) * np.exp(-t / 0.055) * 0.45
    return bright * env * 0.55 + body


def hat():
    t = np.arange(int(0.08 * SR)) / SR
    noise = rng.normal(0, 1, len(t))
    high = noise - np.convolve(noise, np.ones(5) / 5, mode="same")
    env = np.exp(-t / 0.022)
    return high * env * 0.35


kick_sig = kick()
snare_sig = snare()
hat_sig = hat()

# Full beat: 6.0 to 19.0, plus sparse heartbeat under the feature card.
t = 6.0
while t < 19.05:
    add_pan(t, kick_sig, 0.0, 0.55)
    t += 0.5
t = 6.25
while t < 19.0:
    add_pan(t, hat_sig, 0.18, 0.10)
    t += 0.5
t = 6.5
while t < 19.0:
    add_pan(t, snare_sig, 0.0, 0.24)
    t += 1.0
for t in [20.0, 21.0, 22.0]:
    add_pan(t, kick_sig, 0.0, 0.26)
add_pan(23.0, kick_sig, 0.0, 0.55)
add_pan(25.0, kick_sig, 0.0, 0.38)
add_pan(27.0, kick_sig, 0.0, 0.26)

# Plucked 16th arpeggio from the montage onward.
def arp_burst(start_t, end_t, step, gain, octave_shift=12, pattern=(0, 2, 1, 3, 2, 1, 3, 2)):
    t = start_t
    i = 0
    while t < end_t - 0.001:
        notes = None
        for cs, ce, _, cn in chords:
            if cs <= t < ce:
                notes = cn
                break
        if notes is None:
            notes = [60, 64, 67]
        midi = notes[pattern[i % len(pattern)] % len(notes)] + octave_shift
        sig = bell(hz(midi), duration=0.65, decay=0.16)
        add_pan(t, sig, (-0.35 if i % 2 == 0 else 0.35), gain)
        t += step
        i += 1


arp_burst(13.0, 19.0, 0.25, 0.075, 12)
arp_burst(19.5, 22.8, 0.5, 0.055, 12)
arp_burst(23.0, 27.6, 0.25, 0.085, 12)

# Sparkle bells marking the landing and CTA.
for t, midi, g in [(6.5, 81, 0.075), (6.56, 88, 0.045), (23.6, 84, 0.07), (23.68, 91, 0.04), (25.0, 79, 0.05), (25.08, 86, 0.035)]:
    add_pan(t, bell(hz(midi), 1.1, 0.38), 0.0 if t in (6.5, 23.6) else 0.3, g)


# Noise helpers for whooshes and risers.
def noise_whoosh(duration, peak_time=0.5, bright=0.75):
    n = int(duration * SR)
    t = np.arange(n) / SR
    noise = rng.normal(0, 1, n)
    # Mix dark and bright noise for a soft airy sweep.
    dark = np.convolve(noise, np.ones(28) / 28, mode="same")
    bright_noise = noise - np.convolve(noise, np.ones(6) / 6, mode="same")
    sig = (1 - bright) * dark + bright * bright_noise * 0.5
    x = t / max(duration, 1e-6)
    env = np.sin(np.clip(x / peak_time, 0, 1) * math.pi / 2) ** 2
    env *= np.clip((1 - x) / max(1 - peak_time, 1e-3), 0, 1) ** 1.5
    return sig * env


def riser(duration):
    n = int(duration * SR)
    t = np.arange(n) / SR
    noise = rng.normal(0, 1, n)
    bright = noise - np.convolve(noise, np.ones(6) / 6, mode="same")
    env = (t / duration) ** 2.2
    sine = np.sin(2 * np.pi * (300 + 900 * (t / duration) ** 2) * t) * 0.12
    return (bright * 0.35 + sine) * env


def impact(duration=1.4, strength=1.0):
    t = np.arange(int(duration * SR)) / SR
    freq = 34 + 55 * np.exp(-t / 0.16)
    phase = 2 * np.pi * np.cumsum(freq) / SR
    boom = np.sin(phase) * np.exp(-t / 0.32)
    noise = rng.normal(0, 1, len(t))
    dark = np.convolve(noise, np.ones(18) / 18, mode="same")
    rumble = dark * np.exp(-t / 0.22) * 0.4
    return (boom + rumble) * (1 - np.exp(-t / 0.003)) * strength


def add_whoosh(start, duration, peak, gain, pan_move=True, bright=0.75):
    sig = noise_whoosh(duration, peak, bright)
    if not pan_move:
        add(start, sig, sig, gain)
        return
    # Sweep left to right subtly.
    n = len(sig)
    pan = np.linspace(-0.55, 0.55, n)
    angle = (pan + 1.0) * math.pi / 4.0
    i0 = int(round(start * SR))
    m = min(n, N - i0)
    L[i0:i0 + m] += sig[:m] * np.cos(angle[:m]) * gain
    R[i0:i0 + m] += sig[:m] * np.sin(angle[:m]) * gain


# Scene transitions and cues.
add_whoosh(2.75, 0.65, 0.92, 0.22)            # into brand reveal
add(3.4, impact(1.2, 0.55), impact(1.2, 0.55), 0.45)
add_whoosh(4.75, 0.55, 0.85, 0.22)            # into demo
add(5.2, riser(0.8), riser(0.8), 0.16)         # build to drop at 6.0
add_whoosh(5.75, 0.55, 0.65, 0.26)            # demo starts moving
add(6.0, impact(1.1, 0.68), impact(1.1, 0.68), 0.55)
add_whoosh(12.65, 0.6, 0.82, 0.22)            # into montage
add_whoosh(18.95, 0.65, 0.9, 0.22)            # into feature cards
add(19.4, impact(1.2, 0.55), impact(1.2, 0.55), 0.42)
add_whoosh(22.55, 0.6, 0.84, 0.22)            # into end card
add(23.0, impact(1.5, 0.85), impact(1.5, 0.85), 0.6)

# A few soft typing-like ticks when the demo stat lines change.
for t in [6.48, 9.6]:
    tt = np.arange(int(0.04 * SR)) / SR
    tick = np.sin(2 * np.pi * 1800 * tt) * np.exp(-tt / 0.008) * 0.08
    add_pan(t, tick, 0.0, 0.6)

# Simple stereo ping-pong delay for airy tails on bells.
def echo(sig, delay=0.23, feedback=0.32, taps=4):
    out = np.zeros(len(sig) + int(delay * SR * taps))
    out[:len(sig)] += sig
    for k in range(1, taps + 1):
        i = int(delay * SR * k)
        out[i:i + len(sig)] += sig * (feedback ** k)
    return out


# Apply a global fade in/out and gentle high-pass DC blocking.
fade_in = int(0.15 * SR)
fade_out = int(0.45 * SR)
L[:fade_in] *= np.linspace(0, 1, fade_in) ** 1.2
R[:fade_in] *= np.linspace(0, 1, fade_in) ** 1.2
L[-fade_out:] *= np.linspace(1, 0, fade_out) ** 1.6
R[-fade_out:] *= np.linspace(1, 0, fade_out) ** 1.6

# Soft saturation and peak normalisation.
peak = max(np.max(np.abs(L)), np.max(np.abs(R)), 1e-9)
drive = 1.15
L = np.tanh(L / peak * drive) / math.tanh(drive)
R = np.tanh(R / peak * drive) / math.tanh(drive)
peak = max(np.max(np.abs(L)), np.max(np.abs(R)), 1e-9)
scale = 0.92 / peak
L *= scale
R *= scale

stereo = np.empty(N * 2, dtype=np.float64)
stereo[0::2] = L
stereo[1::2] = R
pcm = np.int16(np.clip(stereo, -1, 1) * 32767)

out_path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/tmp/snapcursor_soundtrack.wav")
out_path.parent.mkdir(parents=True, exist_ok=True)
with wave.open(str(out_path), "wb") as f:
    f.setnchannels(2)
    f.setsampwidth(2)
    f.setframerate(SR)
    f.writeframes(pcm.tobytes())

rms = math.sqrt(float(np.mean(stereo ** 2)))
print(f"wrote {out_path} duration={DURATION}s peak_db={20 * math.log10(0.92):.2f} rms_db={20 * math.log10(rms):.2f}")
