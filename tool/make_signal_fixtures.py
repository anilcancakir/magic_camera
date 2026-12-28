#!/usr/bin/env python3
"""Writes the grey pictures that the Swift and Kotlin signal tests share.

    python3 tool/make_signal_fixtures.py

Standard library only, and the same bytes on every run.
"""

from __future__ import annotations

import random
from pathlib import Path

WIDTH, HEIGHT = 160, 120
SAMPLES = 4
TARGET = Path(__file__).resolve().parent.parent / 'test' / 'fixtures' / 'signals'


def scene(seed: int):
    """Grey rectangles over a plane that is larger than the picture."""
    chance = random.Random(seed)
    boxes = []
    for _ in range(420):
        left = chance.uniform(-50, WIDTH + 40)
        top = chance.uniform(-50, HEIGHT + 40)
        boxes.append((left, top, left + chance.uniform(4, 22), top + chance.uniform(4, 22), chance.randrange(20, 236)))

    def at(u: float, v: float) -> int:
        for left, top, right, bottom, grey in reversed(boxes):
            if left <= u < right and top <= v < bottom:
                return grey
        return 128

    return at


def render(at, sideways: float = 0, up: float = 0, scale: float = 1) -> list[list[int]]:
    """The scene with its content moved by pixels to the right and up, and grown around the middle."""
    rows = []
    for y in range(HEIGHT):
        row = []
        for x in range(WIDTH):
            total = 0
            for i in range(SAMPLES):
                for j in range(SAMPLES):
                    u = x + (j + 0.5) / SAMPLES - sideways
                    v = y + (i + 0.5) / SAMPLES + up
                    total += at(WIDTH / 2 + (u - WIDTH / 2) / scale, HEIGHT / 2 + (v - HEIGHT / 2) / scale)
            row.append(round(total / SAMPLES**2))
        rows.append(row)
    return rows


def blurred(picture: list[list[int]], reach: int) -> list[list[int]]:
    def around(x: int, y: int) -> int:
        total = 0
        for dy in range(-reach, reach + 1):
            for dx in range(-reach, reach + 1):
                total += picture[min(max(y + dy, 0), HEIGHT - 1)][min(max(x + dx, 0), WIDTH - 1)]
        return round(total / (2 * reach + 1) ** 2)

    return [[around(x, y) for x in range(WIDTH)] for y in range(HEIGHT)]


def write(name: str, picture: list[list[int]]) -> None:
    pixels = bytes(value for row in picture for value in row)
    (TARGET / f'{name}.pgm').write_bytes(f'P5\n{WIDTH} {HEIGHT}\n255\n'.encode() + pixels)


def main() -> None:
    TARGET.mkdir(parents=True, exist_ok=True)
    at = scene(7)
    sharp = render(at)
    write('sharp', sharp)
    write('blurred', blurred(sharp, 4))
    dark = random.Random(3)
    write('covered', [[dark.randrange(2, 7) for _ in range(WIDTH)] for _ in range(HEIGHT)])
    # 8 of 160 is 0.05 to the right, 4 of 120 is 0.0333 up.
    write('moved', render(at, sideways=8, up=4))
    write('scaled', render(at, scale=1.06))
    # 6 of 160 is 0.0375 to the left, 3 of 120 is 0.025 down, and everything smaller.
    write('shrunk', render(at, sideways=-6, up=-3, scale=0.95))


if __name__ == '__main__':
    main()
