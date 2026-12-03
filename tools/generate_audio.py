#!/usr/bin/env python3
"""Deterministic original game audio. Standard library only; no third-party samples."""
from __future__ import annotations
import argparse
import hashlib
import json
import math
import random
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "tools" / "audio_catalog.json"
OUTPUT = ROOT / "assets" / "audio"
RATE = 22050

def make_wave(cue: dict) -> list[int]:
    name, style, hz = cue["id"], cue["style"], float(cue["hz"])
    count = round(cue["seconds"] * RATE)
    rng = random.Random(int(hashlib.sha256(name.encode()).hexdigest()[:8], 16))
    out = []
    previous = 0.0
    for i in range(count):
        t = i / RATE
        progress = i / max(1, count - 1)
        attack = min(1.0, t / .012)
        release = min(1.0, (count - i) / max(1, RATE * .10))
        env = (attack ** 1.3) * (release ** 1.25)
        f = hz
        if style == "sweep":
            f *= 1.60 - .89 * progress
        if style == "sonar":
            f *= 1 + .7 * math.exp(-t * 32)
        if style == "pulse":
            env *= .34 + .66 * (1.0 if math.sin(2 * math.pi * 8 * t) > .0 else .13)
        if style == "metal":
            tone = (.64 * math.sin(2 * math.pi * f * t) +
                    .27 * math.sin(2 * math.pi * f * 2.74 * t) +
                    .13 * math.sin(2 * math.pi * f * 4.17 * t))
            env *= math.exp(-progress * 2.2)
        elif style == "chord":
            tone = (.47 * math.sin(2 * math.pi * f * t) +
                    .32 * math.sin(2 * math.pi * f * 1.25 * t) +
                    .20 * math.sin(2 * math.pi * f * 1.5 * t))
        elif style in {"noise", "percussion"}:
            white = rng.uniform(-1, 1)
            previous = .78 * previous + .22 * white
            tone = .63 * previous + .24 * math.sin(2 * math.pi * f * t)
            env *= math.exp(-progress * (2.5 if style == "percussion" else 1.2))
        elif style == "ambient":
            tone = (.23 * math.sin(2 * math.pi * f * t) +
                    .14 * math.sin(2 * math.pi * f * 1.503 * t))
            env = .15 * min(1.0, t / .5) * min(1.0, (count - i) / (RATE * .6))
        else:
            tone = .60 * math.sin(2 * math.pi * f * t) + .14 * math.sin(2 * math.pi * f * 2 * t)
        # Per-file limiter plus headroom for overlapping cues.
        sample = math.tanh(tone * env * .68) * .72
        out.append(round(32767 * sample))
    return out

def write_wav(path: Path, values: list[int]) -> None:
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(struct.pack("<" + "h" * len(values), *values))

def run(check: bool) -> None:
    definitions = json.loads(CATALOG.read_text(encoding="utf-8"))
    ids = [item["id"] for item in definitions]
    assert len(ids) == len(set(ids)), "duplicate sound IDs"
    assert len(ids) >= 45, "incomplete sound catalog"
    OUTPUT.mkdir(parents=True, exist_ok=True)
    manifest = []
    for cue in definitions:
        path = OUTPUT / (cue["id"] + ".wav")
        if not check:
            write_wav(path, make_wave(cue))
        assert path.is_file(), "Missing audio: " + str(path)
        with wave.open(str(path), "rb") as f:
            assert f.getnchannels() == 1 and f.getsampwidth() == 2
            assert f.getframerate() == RATE
            assert f.getnframes() > RATE * .05, "Unusable duration"
            pcm = f.readframes(f.getnframes())
        samples = struct.unpack("<" + "h" * (len(pcm) // 2), pcm)
        peak = max(abs(s) for s in samples) / 32768
        rms = math.sqrt(sum(s * s for s in samples) / len(samples)) / 32768
        assert .02 < peak < .95, "Silent or clipped: " + cue["id"]
        assert rms > .001, "Near-silent: " + cue["id"]
        manifest.append({
            "id": cue["id"], "asset": "assets/audio/" + cue["id"] + ".wav",
            "description": cue["description"], "bus": cue["bus"],
            "priority": cue["priority"], "seconds": cue["seconds"],
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "peak": round(peak, 6), "rms": round(rms, 6),
        })
    manifest_path = OUTPUT / "manifest.json"
    actual = json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
    if check:
        assert manifest_path.is_file(), "Missing manifest.json"
        assert manifest_path.read_text(encoding="utf-8") == actual, "Out-of-date audio manifest"
    else:
        manifest_path.write_text(actual, encoding="utf-8")
    print("PASS: %s distinct audio cues, valid WAV, no silence/clipping, hashes verified" % len(ids))

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    run(parser.parse_args().check)
