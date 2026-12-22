#!/usr/bin/env python3
"""Draws the invented media the browser version starts with (needs ffmpeg).

Usage: make_site_samples.py <out-dir>. Nothing here comes from a real file,
so the repo carries no sample binaries.
"""

from __future__ import annotations

import math
import random
import subprocess
import sys
from pathlib import Path

WIDTH, HEIGHT = 1200, 800
VIDEO_W, VIDEO_H, FPS, SECONDS = 320, 180, 25, 6

Colour = tuple[int, int, int]


def ffmpeg(*args: str, stdin: bytes | None = None) -> None:
    """Runs ffmpeg quietly, failing loudly."""
    subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-y", *args], input=stdin, check=True
    )


def mix(a: Colour, b: Colour, t: float) -> Colour:
    """The colour a share [t] of the way from [a] to [b]."""
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


class Canvas:
    """A raw RGB picture."""

    def __init__(self, w: int, h: int) -> None:
        self.w, self.h = w, h
        self.data = bytearray(w * h * 3)

    def span(self, y: int, x0: float, x1: float, colour: Colour) -> None:
        """Paints row [y] from [x0] up to [x1]."""
        a, b = max(0, int(x0)), min(self.w, int(x1))
        if 0 <= y < self.h and a < b:
            row = y * self.w
            self.data[(row + a) * 3 : (row + b) * 3] = bytes(colour) * (b - a)

    def sky(self, top: Colour, bottom: Colour) -> None:
        """A vertical gradient over the whole picture."""
        for y in range(self.h):
            self.span(y, 0, self.w, mix(top, bottom, y / self.h))

    def rect(self, x: float, y: float, w: float, h: float, c: Colour) -> None:
        """A filled rectangle."""
        for row in range(int(y), int(y + h)):
            self.span(row, x, x + w, c)

    def disc(self, x: float, y: float, r: float, colour: Colour) -> None:
        """A filled circle."""
        for row in range(int(y - r), int(y + r) + 1):
            half = math.sqrt(max(0.0, r * r - (row - y) ** 2))
            self.span(row, x - half, x + half, colour)

    def ridge(self, base: float, height: float, colour: Colour, seed: int) -> None:
        """A mountain line filled down to the bottom."""
        rng = random.Random(seed)
        points = [base - rng.random() * height for _ in range(9)]
        step = self.w / (len(points) - 1)
        for x in range(self.w):
            i = min(int(x / step), len(points) - 2)
            t = x / step - i
            top = points[i] + (points[i + 1] - points[i]) * t
            for y in range(max(0, int(top)), self.h):
                self.span(y, x, x + 1, colour)

    def water(self, top: int, colour: Colour, seed: int) -> None:
        """Water below row [top], with a few light ripples."""
        self.rect(0, top, self.w, self.h - top, colour)
        rng = random.Random(seed)
        light = mix(colour, (255, 255, 255), 0.25)
        for _ in range(160):
            x, y = rng.uniform(0, self.w), rng.uniform(top + 4, self.h)
            self.rect(x, y, rng.uniform(20, 90), 2, light)

    def save(self, path: Path) -> None:
        """Encodes the picture by the extension of [path]."""
        ffmpeg(
            "-f", "rawvideo", "-pix_fmt", "rgb24",
            "-s", f"{self.w}x{self.h}", "-i", "-",
            "-frames:v", "1", "-q:v", "4", str(path),
            stdin=bytes(self.data),
        )  # fmt: skip


def mountain_lake(out: Path) -> None:
    """Blue mountains over a lake."""
    c = Canvas(WIDTH, HEIGHT)
    c.sky((90, 160, 225), (215, 235, 250))
    c.disc(930, 150, 60, (255, 244, 200))
    c.ridge(470, 300, (120, 145, 180), 3)
    c.ridge(540, 210, (70, 105, 120), 8)
    c.ridge(590, 90, (40, 80, 60), 5)
    c.water(580, (60, 120, 160), 1)
    c.save(out)


def night_city(out: Path) -> None:
    """Lit windows under a moon."""
    c = Canvas(WIDTH, HEIGHT)
    c.sky((8, 12, 38), (55, 45, 90))
    rng = random.Random(7)
    for _ in range(220):
        c.disc(rng.uniform(0, WIDTH), rng.uniform(0, 420), 1.5, (230, 230, 255))
    c.disc(180, 140, 55, (240, 240, 220))
    c.disc(205, 125, 48, (16, 18, 48))
    x = 0.0
    while x < WIDTH:
        w, h = rng.uniform(70, 150), rng.uniform(180, 520)
        c.rect(x, HEIGHT - h, w - 6, h, (18, 20, 34))
        for wy in range(int(HEIGHT - h) + 16, HEIGHT - 20, 30):
            for wx in range(int(x) + 12, int(x + w) - 26, 26):
                if rng.random() < 0.4:
                    c.rect(wx, wy, 12, 16, (250, 205, 100))
        x += w
    c.save(out)


def sunset(out: Path) -> None:
    """An orange sky over the sea."""
    c = Canvas(WIDTH, HEIGHT)
    c.sky((70, 40, 110), (255, 160, 80))
    c.disc(600, 520, 130, (255, 215, 120))
    c.water(540, (90, 50, 90), 4)
    for i in range(14):
        half = 130 - i * 8
        c.rect(600 - half, 552 + i * 17, half * 2, 5, (250, 170, 100))
    c.save(out)


def video(out: Path, thumb: Path) -> None:
    """Three shapes bouncing to a soft chord, and its thumbnail."""
    shapes = [
        (40, 40, 110, 70, 24, (240, 110, 90)),
        (160, 90, -90, 100, 32, (90, 200, 160)),
        (250, 60, 70, -120, 18, (250, 205, 90)),
    ]
    frames = bytearray()
    still = None
    for n in range(FPS * SECONDS):
        c = Canvas(VIDEO_W, VIDEO_H)
        c.sky((25, 30, 60), (55, 65, 105))
        for x, y, vx, vy, r, colour in shapes:
            px = bounce(x + vx * n / FPS, r, VIDEO_W - r)
            py = bounce(y + vy * n / FPS, r, VIDEO_H - r)
            c.disc(px, py, r, colour)
        still = still or (c if n == FPS else None)
        frames += c.data
    ffmpeg(
        "-f", "rawvideo", "-pix_fmt", "rgb24",
        "-s", f"{VIDEO_W}x{VIDEO_H}", "-r", str(FPS), "-i", "-",
        "-f", "lavfi", "-i",
        f"aevalsrc=0.12*sin(2*PI*262*t)+0.08*sin(2*PI*392*t):d={SECONDS}",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
        "-shortest", "-movflags", "+faststart", str(out),
        stdin=bytes(frames),
    )  # fmt: skip
    if still is not None:
        still.save(thumb)


def bounce(v: float, low: float, high: float) -> float:
    """Folds [v] back and forth between [low] and [high]."""
    span = high - low
    t = (v - low) % (2 * span)
    return low + (t if t <= span else 2 * span - t)


def tune(out: Path, notes: list[list[float]], beat: float) -> None:
    """Plays [notes] (each a chord in Hz) one after another, fading each."""
    total = len(notes) * beat
    parts = []
    for i, chord in enumerate(notes):
        start = i * beat
        voices = "+".join(f"sin(2*PI*{f}*t)" for f in chord)
        parts.append(
            f"between(t,{start},{start + beat - 0.001})"
            f"*exp(-3*(t-{start}))*({voices})/{len(chord)}"
        )
    ffmpeg(
        "-f", "lavfi", "-i", f"aevalsrc='0.5*({'+'.join(parts)})':d={total}",
        "-c:a", "libmp3lame", "-b:a", "96k", str(out),
    )  # fmt: skip


def pdf(out: Path) -> None:
    """A two-page trip plan written as a small PDF."""
    pages = [
        ["Trip plan: three days by the lake", "", "Day 1  Arrive, pitch the tent",
         "Day 2  Walk round the lake (11 km)", "Day 3  Swim, pack, ride home"],
        ["Things to check", "", "Weather on the morning we leave",
         "Bus times for the way back", "Charged torch and phone"],
    ]  # fmt: skip
    objects = ["<< /Type /Catalog /Pages 2 0 R >>", ""]
    objects.append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    kids = []
    for lines in pages:
        text = "".join(
            f"BT /F1 {24 if i == 0 else 15} Tf 60 {770 - i * 30} Td ({escape(s)}) Tj ET\n"
            for i, s in enumerate(lines)
        )
        objects.append(f"<< /Length {len(text)} >>\nstream\n{text}endstream")
        content = len(objects)
        objects.append(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] "
            f"/Resources << /Font << /F1 3 0 R >> >> /Contents {content} 0 R >>"
        )
        kids.append(f"{len(objects)} 0 R")
    objects[1] = f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {len(kids)} >>"
    body = "%PDF-1.4\n"
    offsets = []
    for number, content in enumerate(objects, 1):
        offsets.append(len(body))
        body += f"{number} 0 obj\n{content}\nendobj\n"
    table = "".join(f"{o:010d} 00000 n \n" for o in offsets)
    body += (
        f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n{table}"
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
        f"startxref\n{len(body)}\n%%EOF\n"
    )
    out.write_bytes(body.encode("ascii"))


def escape(text: str) -> str:
    """Escapes a PDF string literal."""
    return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def main() -> None:
    """Writes every generated sample into the folder given."""
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    mountain_lake(out / "mountain-lake.jpg")
    night_city(out / "night-city.jpg")
    sunset(out / "sunset.jpg")
    video(out / "shapes.mp4", out / "shapes-thumb.jpg")
    scale = [262, 294, 330, 349, 392, 440, 494, 523]
    tune(out / "morning-scale.mp3", [[f] for f in scale + scale[::-1]], 0.5)
    chords = [[262, 330, 392], [220, 262, 330], [175, 220, 262], [196, 247, 294]]
    tune(out / "slow-chords.mp3", chords * 2, 1.5)
    pdf(out / "trip-plan.pdf")


if __name__ == "__main__":
    main()
