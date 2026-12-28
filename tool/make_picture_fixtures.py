#!/usr/bin/env python3
"""Writes the pictures that the Swift and Kotlin composer tests share.

    python3 tool/make_picture_fixtures.py

This is the reference of how a part of a kept picture becomes a cut-out or a
region, pixel for pixel; both native halves repeat it. Standard library only,
and the same bytes on every run.
"""

from __future__ import annotations

import math
from pathlib import Path

TARGET = Path(__file__).resolve().parent.parent / 'test' / 'fixtures' / 'pictures'

# The stored picture, as its buffer lies.
WIDTH, HEIGHT = 160, 120

DARK = (0, 0, 0)
LIGHT = (255, 255, 255)

# 5 by 7 dots, a row per number, the highest bit at the left.
DIGITS = (
    (14, 17, 19, 21, 25, 17, 14),
    (4, 12, 4, 4, 4, 4, 14),
    (14, 17, 1, 2, 4, 8, 31),
    (31, 2, 4, 2, 1, 17, 14),
    (2, 6, 10, 18, 31, 2, 2),
    (31, 16, 30, 1, 1, 17, 14),
    (6, 8, 16, 30, 17, 17, 14),
    (31, 1, 2, 4, 8, 8, 8),
    (14, 17, 17, 14, 17, 17, 14),
    (14, 17, 17, 15, 1, 2, 12),
)


def source() -> list:
    """Ramps with a checker and two blocks, so that no turn or flip looks like another."""
    rows = []
    for y in range(HEIGHT):
        row = []
        for x in range(WIDTH):
            pixel = (x * 255 // (WIDTH - 1), y * 255 // (HEIGHT - 1), 200 if (x // 8 + y // 8) % 2 else 40)
            if 12 <= x < 52 and 10 <= y < 34:
                pixel = (230, 30, 30)
            if 100 <= x < 118 and 70 <= y < 112:
                pixel = (30, 220, 60)
            row.append(pixel)
        rows.append(row)

    return rows


def buffer_rect(area, turns: int, mirrored: bool, width: int, height: int):
    """The whole pixels of the buffer that show [area] (left, top, right, bottom of
    the upright picture), as left, top, width and height."""
    left, top, right, bottom = area
    if mirrored:
        left, right = 1 - right, 1 - left
    # Back into the buffer: turned on clockwise until it has come round.
    for _ in range((4 - turns) % 4):
        left, top, right, bottom = 1 - bottom, left, 1 - top, right
    x = min(max(math.floor(left * width + 1e-6), 0), width - 1)
    y = min(max(math.floor(top * height + 1e-6), 0), height - 1)

    return (
        x,
        y,
        min(max(math.ceil(right * width - 1e-6), x + 1), width) - x,
        min(max(math.ceil(bottom * height - 1e-6), y + 1), height) - y,
    )


def upright(part: list, turns: int, mirrored: bool) -> list:
    """[part] turned clockwise [turns] quarters, then flipped left to right when mirrored."""
    for _ in range(turns % 4):
        part = [list(row) for row in zip(*part[::-1])]
    if mirrored:
        part = [row[::-1] for row in part]

    return part


def scaled(part: list, width: int, height: int) -> list:
    """Each pixel is the rounded mean of the whole source pixels it starts in."""
    across, down = len(part[0]), len(part)

    def span(at: int, to: int, of: int):
        first = at * of // to

        return range(first, max(first + 1, (at + 1) * of // to))

    rows = []
    for y in range(height):
        row = []
        for x in range(width):
            pixels = [part[v][u] for v in span(y, height, down) for u in span(x, width, across)]
            count = len(pixels)
            row.append(tuple((sum(pixel[c] for pixel in pixels) + count // 2) // count for c in range(3)))
        rows.append(row)

    return rows


def fill(picture: list, left: int, top: int, right: int, bottom: int, colour) -> None:
    for y in range(max(top, 0), min(bottom, len(picture))):
        for x in range(max(left, 0), min(right, len(picture[0]))):
            picture[y][x] = colour


def ring(picture: list, box, inner: int, outer: int, colour) -> None:
    """The pixels more than [inner] and at most [outer] outside [box]."""
    left, top, right, bottom = box
    fill(picture, left - outer, top - outer, right + outer, top - inner, colour)
    fill(picture, left - outer, bottom + inner, right + outer, bottom + outer, colour)
    fill(picture, left - outer, top - inner, left - inner, bottom + inner, colour)
    fill(picture, right + inner, top - inner, right + outer, bottom + inner, colour)


def plate(picture: list, x: int, y: int, dot: int, number: int) -> None:
    text = str(number)
    width, height = (6 * len(text) + 1) * dot, 9 * dot
    edge = max(1, dot // 2)
    fill(picture, x, y, x + width, y + height, DARK)
    fill(picture, x + edge, y + edge, x + width - edge, y + height - edge, LIGHT)
    for place, digit in enumerate(text):
        for row, bits in enumerate(DIGITS[int(digit)]):
            for column in range(5):
                if bits & (16 >> column):
                    left = x + (1 + 6 * place + column) * dot
                    fill(picture, left, y + (1 + row) * dot, left + dot, y + (2 + row) * dot, DARK)


def compose(part: list, turns: int, mirrored: bool, width: int, height: int,
            pad: int = 0, line: int = 1, outlines=(), plates=()) -> list:
    """The answer of one cut-out or region: [part] of the buffer upright and scaled to
    [width] by [height], [pad] dark rows above it, then the outlines and the plates,
    both in pixels of the answer."""
    picture = [[DARK] * width for _ in range(pad)] + scaled(upright(part, turns, mirrored), width, height)
    for box in outlines:
        ring(picture, box, 0, line, DARK)
        ring(picture, box, line, 3 * line, LIGHT)
        ring(picture, box, 3 * line, 4 * line, DARK)
    for mark in plates:
        plate(picture, *mark)

    return picture


# Name, area in the upright picture, turns, mirrored and what `compose` takes
# besides. The Swift and Kotlin tests hold the same list.
CASES = (
    ('cut_out', (0.1, 0.2, 0.8, 0.9), 1, False, {'width': 50, 'height': 93}),
    ('cut_out_mirrored', (0.0, 0.0, 0.55, 0.5), 0, True, {'width': 88, 'height': 60}),
    ('region', (0.0, 0.0, 1.0, 1.0), 2, False, {
        'width': 100, 'height': 75, 'pad': 18, 'line': 1,
        'outlines': ((10, 30, 40, 60), (60, 22, 96, 50)),
        'plates': ((10, 64, 2, 1), (0, 0, 2, 12)),
    }),
    ('region_turned', (0.25, 0.125, 0.875, 0.75), 3, True, {
        'width': 60, 'height': 80, 'pad': 0, 'line': 2,
        'outlines': ((12, 20, 40, 55),),
        'plates': ((2, 66, 1, 3045),),
    }),
)


def write(name: str, picture: list) -> None:
    header = f'P6\n{len(picture[0])} {len(picture)}\n255\n'.encode()
    body = bytes(channel for row in picture for pixel in row for channel in pixel)
    (TARGET / f'{name}.ppm').write_bytes(header + body)


def main() -> None:
    TARGET.mkdir(parents=True, exist_ok=True)
    stored = source()
    write('source', stored)
    for name, area, turns, mirrored, rest in CASES:
        x, y, width, height = buffer_rect(area, turns, mirrored, WIDTH, HEIGHT)
        part = [row[x:x + width] for row in stored[y:y + height]]
        write(name, compose(part, turns, mirrored, **rest))


if __name__ == '__main__':
    main()
