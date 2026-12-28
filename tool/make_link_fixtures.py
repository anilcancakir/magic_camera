#!/usr/bin/env python3
"""Writes the grey pictures that the Swift and Kotlin link tests share.

    python3 tool/make_link_fixtures.py

Standard library only, and the same bytes on every run.
"""

from __future__ import annotations

import math
import random
from pathlib import Path

WIDTH, HEIGHT = 270, 360
SAMPLES = 3
TARGET = Path(__file__).resolve().parent.parent / 'test' / 'fixtures' / 'links'


def scene(seed: int):
    """Grey rectangles, half of them turned, over a plane larger than the picture."""
    chance = random.Random(seed)
    boxes = []
    for _ in range(1500):
        x = chance.uniform(-120, WIDTH + 120)
        y = chance.uniform(-120, HEIGHT + 120)
        half_w, half_h = chance.uniform(3, 14), chance.uniform(3, 14)
        angle = chance.uniform(0, math.pi) if chance.random() < 0.5 else 0.0
        reach = math.hypot(half_w, half_h)
        boxes.append((x, y, half_w, half_h, math.cos(angle), math.sin(angle), reach, chance.randrange(20, 236)))

    cells: dict[tuple[int, int], list] = {}
    for box in boxes:
        x, y, reach = box[0], box[1], box[6]
        for row in range(int((y - reach) // 32), int((y + reach) // 32) + 1):
            for column in range(int((x - reach) // 32), int((x + reach) // 32) + 1):
                cells.setdefault((column, row), []).append(box)

    def at(u: float, v: float) -> int:
        for x, y, half_w, half_h, cosine, sine, _, grey in reversed(cells.get((int(u // 32), int(v // 32)), [])):
            dx, dy = u - x, v - y
            if abs(dx * cosine + dy * sine) <= half_w and abs(dy * cosine - dx * sine) <= half_h:
                return grey
        return 128

    return at


def render(layers) -> bytes:
    """layers(u, v) gives the grey of the picture at a place of it."""
    pixels = bytearray()
    for y in range(HEIGHT):
        for x in range(WIDTH):
            total = 0
            for i in range(SAMPLES):
                for j in range(SAMPLES):
                    total += layers(x + (j + 0.5) / SAMPLES, y + (i + 0.5) / SAMPLES)
            pixels.append(round(total / SAMPLES**2))
    return bytes(pixels)


def moved(at, sideways: float, down: float, scale: float, degrees: float):
    """The scene turned and grown around the middle, then shifted."""
    cosine, sine = math.cos(math.radians(degrees)), math.sin(math.radians(degrees))

    def look(x: float, y: float) -> int:
        dx, dy = (x - sideways - WIDTH / 2) / scale, (y - down - HEIGHT / 2) / scale
        return at(WIDTH / 2 + dx * cosine + dy * sine, HEIGHT / 2 - dx * sine + dy * cosine)

    return look


def write(name: str, pixels: bytes) -> None:
    (TARGET / f'{name}.pgm').write_bytes(f'P5\n{WIDTH} {HEIGHT}\n255\n'.encode() + pixels)


def main() -> None:
    TARGET.mkdir(parents=True, exist_ok=True)
    wall = scene(11)
    front = scene(23)
    write('wall', render(wall))
    # 30 to the right, 18 up, 8 % larger, turned by 7 degrees.
    write('moved', render(moved(wall, 30, -18, 1.08, 7)))
    # The upper half stays on the wall, the lower one is nearer and moves further.
    write('layers', render(lambda x, y: front(x, y) if y >= HEIGHT / 2 else wall(x, y)))
    near = moved(front, -34, 0, 1, 0)
    far = moved(wall, -9, 0, 1, 0)
    write('layers_moved', render(lambda x, y: near(x, y) if y >= HEIGHT / 2 else far(x, y)))
    write('other', render(scene(99)))


if __name__ == '__main__':
    main()
