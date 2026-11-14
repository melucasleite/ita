#!/usr/bin/env python3
"""Synthesizes the game's chiptune sound effects and its music loop.

    tools/audio/make_audio.py        # writes WAV files into App/Resources/Audio

Everything is generated from sine, square, triangle and noise waves, so the audio
is original and there is nothing to license. Standard library only.

The theme is Ita's own arrangement of "Mikaela's song", the reggae sing-along
with the ringing telephone from star-claw-machine (src/game/lovesong.js), which
plays there under the wedding vows. The tune of the first and last sections is
that song; the middle section is new.
"""

import math
import random
import struct
import wave
from pathlib import Path

RATE = 22050
OUT = Path(__file__).resolve().parents[2] / "App" / "Resources" / "Audio"

NOTES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def hz(name: str) -> float:
    """'C5', 'F#4', 'Bb3' -> frequency."""
    semitone = NOTES[name[0]]
    rest = name[1:]
    if rest[0] == "#":
        semitone, rest = semitone + 1, rest[1:]
    elif rest[0] == "b":
        semitone, rest = semitone - 1, rest[1:]
    return 440.0 * 2 ** ((semitone - 9) / 12 + int(rest) - 4)


def square(phase: float, duty: float = 0.5) -> float:
    return 1.0 if phase % 1.0 < duty else -1.0


def triangle(phase: float) -> float:
    return 4 * abs(phase % 1.0 - 0.5) - 1


def tone(freq, seconds, wave_fn=square, volume=0.5, attack=0.004, release=0.04, slide=0.0, vibrato=0.0, **kw):
    """One note with a short attack, a decaying body and a release."""
    count = int(seconds * RATE)
    samples, phase = [], 0.0
    for i in range(count):
        t = i / RATE
        f = freq * (1 + slide * t / max(seconds, 1e-6)) * (1 + vibrato * math.sin(2 * math.pi * 6 * t))
        phase += f / RATE
        envelope = min(1.0, t / attack) * min(1.0, (seconds - t) / release) * (0.55 + 0.45 * math.exp(-6 * t))
        samples.append(wave_fn(phase, **kw) * volume * envelope)
    return samples


def silence(seconds):
    return [0.0] * int(seconds * RATE)


def mix(*tracks):
    length = max(len(track) for track in tracks)
    return [sum(track[i] for track in tracks if i < len(track)) for i in range(length)]


def sequence(notes, wave_fn=square, volume=0.5, gap=0.0, **kw):
    """notes: [(name or None, seconds)]"""
    out = []
    for name, seconds in notes:
        out += silence(seconds) if name is None else tone(hz(name), seconds - gap, wave_fn, volume, **kw) + silence(gap)
    return out


def save(name, samples):
    OUT.mkdir(parents=True, exist_ok=True)
    peak = max(1.0, max(abs(s) for s in samples))
    with wave.open(str(OUT / f"{name}.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(b"".join(struct.pack("<h", int(s / peak * 30000)) for s in samples))
    print(f"  {name}.wav  {len(samples) / RATE:.2f}s")


def effects():
    save("tap", tone(hz("A5"), 0.05, volume=0.35, duty=0.25))
    save("pet", tone(hz("E5"), 0.14, triangle, 0.6, slide=0.6) + tone(hz("B5"), 0.1, triangle, 0.5))
    save("done", sequence([("C6", 0.07), ("E6", 0.07), ("G6", 0.07), ("C7", 0.18)], volume=0.4, duty=0.25))
    save("heart", sequence([("E6", 0.09), ("A6", 0.09), ("E7", 0.22)], triangle, 0.7))
    save(
        "levelup",
        sequence(
            [("C5", 0.1), ("E5", 0.1), ("G5", 0.1), ("C6", 0.1), ("E6", 0.1), ("G6", 0.34)],
            volume=0.4, duty=0.25, vibrato=0.004),
    )
    fanfare = sequence(
        [("C5", 0.12), ("C5", 0.12), ("C5", 0.12), ("C5", 0.36), ("Ab4", 0.36), ("Bb4", 0.36),
         ("C5", 0.24), ("Bb4", 0.12), ("C5", 0.9)],
        volume=0.4, duty=0.25, gap=0.015, vibrato=0.004)
    harmony = sequence(
        [("E4", 0.72), ("Eb4", 0.36), ("F4", 0.36), ("E4", 0.36), ("E4", 0.9)], triangle, 0.5)
    save("evolve", mix(fanfare, silence(0.0) + harmony))


# ---------- The theme ----------
#
# A looping reggae sing-along at 100 bpm with a little swing. A "doo doo doo" voice
# sings, and an old telephone rings back in the gaps. Sixteen steps to a bar.

STEP = 60 / 100 / 4
SWING = 0.18

CHORDS = {
    "C": (48, 52, 55), "F": (41, 45, 48), "G": (43, 47, 50), "Am": (45, 48, 52), "Dm": (50, 53, 57),
}


def midi_hz(note: int) -> float:
    return 440.0 * 2 ** ((note - 69) / 12)


def sine(phase: float) -> float:
    return math.sin(2 * math.pi * phase)


def keys(phase: float) -> float:
    """A soft electric-piano-ish tone: a sine with two quiet overtones."""
    return (sine(phase) + 0.35 * sine(2 * phase) + 0.12 * sine(3 * phase)) / 1.47


def chip(phase: float) -> float:
    return square(phase, 0.25)


def biquad(samples, kind, freq, q):
    """A two-pole filter: kind is 'lowpass' or 'bandpass'."""
    w = 2 * math.pi * freq / RATE
    alpha, cos_w = math.sin(w) / (2 * q), math.cos(w)
    if kind == "lowpass":
        b0, b1, b2 = (1 - cos_w) / 2, 1 - cos_w, (1 - cos_w) / 2
    else:
        b0, b1, b2 = alpha, 0.0, -alpha
    a0, a1, a2 = 1 + alpha, -2 * cos_w, 1 - alpha
    out, x1, x2, y1, y2 = [], 0.0, 0.0, 0.0, 0.0
    for x in samples:
        y = (b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2) / a0
        x1, x2, y1, y2 = x, x1, y, y1
        out.append(y)
    return out


def pluck(freq, seconds, volume, shape=sine, glide_to=None, attack=0.005):
    """A struck note: a fast attack, then it dies away over its whole length."""
    count = int(seconds * RATE)
    floor = 0.0001 / volume
    out, phase = [], 0.0
    for i in range(count):
        t = i / RATE
        phase += (freq * (glide_to / freq) ** (t / seconds) if glide_to else freq) / RATE
        gain = t / attack if t < attack else floor ** ((t - attack) / (seconds - attack))
        out.append(shape(phase) * volume * gain)
    return out


def doo(note, seconds, volume=0.16):
    """A sung "doo": an "oo" vowel that scoops up into the note, with vibrato arriving late."""
    freq = midi_hz(note)
    total = seconds + 0.08
    hold = seconds * 0.7
    floor = 0.0001 / volume
    out, phase = [], 0.0
    for i in range(int(total * RATE)):
        t = i / RATE
        scoop = 0.94 ** max(0.0, 1 - t / 0.06)
        wobble = 0.012 * min(1.0, t / min(seconds, 0.3)) * math.sin(2 * math.pi * 5.5 * t)
        phase += freq * scoop * (1 + wobble) / RATE
        if t < 0.04:
            gain = t / 0.04
        elif t < hold:
            gain = 1.0
        else:
            gain = floor ** ((t - hold) / (total - hold))
        out.append(triangle(phase) * volume * gain)
    return biquad(out, "lowpass", 900, 1.6)


def layer(buffer, samples, at):
    start = int(at * RATE)
    if len(buffer) < start + len(samples):
        buffer += [0.0] * (start + len(samples) - len(buffer))
    for i, sample in enumerate(samples):
        buffer[start + i] += sample


def ring(seconds, volume=0.03):
    """An old telephone bell: a hammer striking two bells, twenty times a second."""
    out = []
    for strike in range(max(1, round(seconds / 0.05))):
        layer(out, pluck(1320, 0.07, volume), strike * 0.05)
        layer(out, pluck(1640, 0.07, volume * 0.7), strike * 0.05)
    return out


def hiss(seconds, volume, freq, q):
    """A burst of filtered noise: shakers and rim clicks."""
    count = int(seconds * RATE)
    floor = 0.0001 / volume
    return biquad(
        [random.uniform(-1, 1) * volume * floor ** (i / count) for i in range(count)], "bandpass", freq, q)


class Loop:
    """A fixed-length mix. Notes that run past the end wrap round to the start, so it loops cleanly."""

    def __init__(self, bars):
        self.samples = [0.0] * round(bars * 16 * STEP * RATE)

    def add(self, samples, bar, step):
        swing = SWING * STEP if step % 2 else 0.0
        start = round(((bar * 16 + step) * STEP + swing) * RATE)
        size = len(self.samples)
        for i, sample in enumerate(samples):
            self.samples[(start + i) % size] += sample


# Each melody note is (step, midi note, length in steps).

# "Mikaela's song", as sung in star-claw-machine. The phone answers in every other bar.
VOWS = [
    ("C", [(0, 72, 2), (3, 76, 1), (4, 79, 3), (8, 76, 2), (10, 74, 2), (12, 76, 2)]),
    ("C", [(0, 72, 6)]),
    ("F", [(0, 77, 2), (3, 76, 1), (4, 74, 3), (8, 72, 2), (10, 69, 2), (12, 72, 4)]),
    ("G", [(0, 74, 6)]),
    ("Am", [(0, 76, 2), (3, 79, 1), (4, 81, 3), (8, 79, 2), (10, 76, 2), (12, 79, 4)]),
    ("F", [(0, 81, 2), (2, 79, 2), (4, 76, 4)]),
    ("G", [(0, 74, 2), (2, 76, 2), (4, 79, 2), (6, 74, 2), (8, 76, 2), (10, 74, 2), (12, 71, 4)]),
    ("C", [(0, 72, 6)]),
]
LONG_ANSWER = [(8, 3), (12, 3)]

# The middle section: the voice scats a short line and the phone chirps back twice.
SCAT = [
    ("F", [(0, 77, 2), (2, 72, 1), (4, 77, 2), (6, 72, 1), (8, 81, 4)]),
    ("C", [(0, 76, 2), (2, 72, 1), (4, 76, 2), (6, 72, 1), (8, 79, 4)]),
    ("F", [(0, 77, 2), (3, 81, 1), (4, 84, 3), (8, 81, 2), (10, 77, 2), (12, 81, 4)]),
    ("C", [(0, 79, 6)]),
    ("Am", [(0, 76, 2), (2, 72, 1), (4, 76, 2), (6, 72, 1), (8, 81, 4)]),
    ("Dm", [(0, 77, 2), (2, 74, 1), (4, 77, 2), (6, 74, 1), (8, 81, 4)]),
    ("G", [(0, 79, 2), (2, 74, 2), (4, 79, 2), (6, 83, 2), (8, 81, 2), (10, 79, 2), (12, 74, 4)]),
    ("G", [(0, 71, 2), (2, 74, 2), (4, 79, 4)]),
]
CHIRPS = [(12, 1.3), (14, 1.3)]
SCAT_ANSWERS = [CHIRPS, CHIRPS, [], LONG_ANSWER, CHIRPS, CHIRPS, [], LONG_ANSWER]


def theme_bars():
    """The whole loop, bar by bar: the phone rings, the song, the scat, the song again."""
    bars = [
        # Ring... ring... over a bare groove, then a walk up into the tune.
        dict(chord="C", rings=[(0, 7.3, 0.04)], skank=False, drums="shaker"),
        dict(
            chord="G", rings=[(0, 7.3, 0.04)], drums="pickup",
            bass=[(0, 43, 2), (3, 43, 2), (6, 50, 2), (10, 43, 2), (12, 45, 2), (14, 47, 2)]),
    ]
    for index, (chord, melody) in enumerate(VOWS):
        rings = [(step, steps, 0.03) for step, steps in LONG_ANSWER] if index % 2 else []
        bars.append(dict(chord=chord, melody=melody, rings=rings))
    for (chord, melody), answer in zip(SCAT, SCAT_ANSWERS):
        rings = [(step, steps, 0.03) for step, steps in answer]
        bars.append(dict(chord=chord, melody=melody, rings=rings, drums="steppers"))
    for index, (chord, melody) in enumerate(VOWS):
        last = index == len(VOWS) - 1
        # The final bar leaves the gap empty: the phone at the top of the loop is its answer.
        rings = [(step, steps, 0.03) for step, steps in LONG_ANSWER] if index % 2 and not last else []
        bars.append(dict(chord=chord, melody=melody, rings=rings, sparkle=True, drums="pickup" if last else "onedrop"))
    return bars


def music():
    bars = theme_bars()
    loop = Loop(len(bars))
    for number, bar in enumerate(bars):
        chord = CHORDS[bar["chord"]]
        drums = bar.get("drums", "onedrop")

        for step, note, steps in bar.get("melody", []):
            loop.add(doo(note, STEP * steps), number, step)
            if bar.get("sparkle"):
                # A music-box echo of the tune, an octave up.
                loop.add(pluck(midi_hz(note + 12), STEP * steps + 0.1, 0.035, chip), number, step)
        for step, steps, volume in bar.get("rings", []):
            loop.add(ring(STEP * steps, volume), number, step)

        # Bubbling bass: the root, a hop up to the fifth, back home.
        bass = bar.get("bass") or [(step, chord[2 if step == 6 else 0], 2) for step in (0, 3, 6, 10)]
        for step, note, steps in bass:
            loop.add(pluck(midi_hz(note), STEP * steps, 0.22, triangle), number, step)

        # Skank: short chord chops on every off-beat.
        if bar.get("skank", True):
            for step in (2, 6, 10, 14):
                for note in chord:
                    loop.add(pluck(midi_hz(note + 12), STEP * 0.8, 0.03, keys), number, step)

        # Shaker on every eighth, a little louder off the beat.
        for step in range(0, 16, 2):
            loop.add(hiss(0.04, 0.05 if step % 4 else 0.025, 7000, 1.5), number, step)
        kicks, rims = {
            "shaker": ((), ()),
            "onedrop": ((8,), (8,)),  # kick and rim together on beat three
            "steppers": ((0, 8), (4, 12)),  # the middle section bounces
            "pickup": ((8,), (8, 12, 14, 15)),  # a little rim fill into the next section
        }[drums]
        for step in kicks:
            loop.add(pluck(130, 0.22, 0.3, glide_to=45), number, step)
        for step in rims:
            loop.add(hiss(0.03, 0.12, 3200, 6), number, step)

    # The arrangement is sparse, so lift the whole mix to sit level with the sound effects.
    save("farm_loop", [sample * 1.7 for sample in loop.samples])


if __name__ == "__main__":
    random.seed(7)
    print(f"Writing to {OUT}")
    effects()
    music()
