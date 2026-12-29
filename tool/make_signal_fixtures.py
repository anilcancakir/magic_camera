#!/usr/bin/env python3
"""Writes the grey pictures that the Swift and Kotlin signal tests share, and the detail of boxes in
them as OpenCV reads it.

    python3 tool/make_signal_fixtures.py

Needs numpy and OpenCV for detail.txt. The same bytes on every run.
"""

from __future__ import annotations

import random
from pathlib import Path

import cv2
import numpy as np

WIDTH, HEIGHT = 160, 120
TEXT_WIDTH, TEXT_HEIGHT = 192, 128
SAMPLES = 4

# A frame with a short side over this is made smaller before its detail is read.
DETAIL_SHORT_SIDE = 1440
TILE = 32

# Name, picture, frame size and box (left, top, width, height) in pixels. A frame is its picture
# repeated from the top left. The boxes are dyadic shares of the frame, exact as 32 bit floats.
DETAILS = (
    ('sharp', 'text', (192, 128), (0, 0, 192, 128)),
    ('blurred', 'text_blurred', (192, 128), (0, 0, 192, 128)),
    ('half_and_half', 'text_half', (192, 128), (0, 0, 192, 128)),
    ('smaller_than_a_tile', 'text', (192, 128), (48, 32, 24, 20)),
    ('a_rest_left_out', 'text', (192, 128), (0, 0, 72, 112)),
    ('at_the_edge', 'text', (192, 128), (132, 84, 60, 44)),
    ('large_portrait', 'text', (2160, 3840), (135, 240, 675, 480)),
    ('large_landscape', 'text_blurred', (3840, 2160), (480, 270, 960, 540)),
)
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
    height, width = len(picture), len(picture[0])

    def around(x: int, y: int) -> int:
        total = 0
        for dy in range(-reach, reach + 1):
            for dx in range(-reach, reach + 1):
                total += picture[min(max(y + dy, 0), height - 1)][min(max(x + dx, 0), width - 1)]
        return round(total / (2 * reach + 1) ** 2)

    return [[around(x, y) for x in range(width)] for y in range(height)]


def text(seed: int) -> list[list[int]]:
    """Dark strokes of one or two pixels on a light page, in rows as letters stand."""
    chance = random.Random(seed)
    page = [[215] * TEXT_WIDTH for _ in range(TEXT_HEIGHT)]

    def fill(left: int, top: int, width: int, height: int, grey: int) -> None:
        for y in range(top, top + height):
            page[y][left:left + width] = [grey] * width

    for top in range(5, TEXT_HEIGHT - 10, 13):
        left = 3
        while left < TEXT_WIDTH - 9:
            width = chance.randrange(4, 8)
            for _ in range(chance.randrange(2, 5)):
                grey = chance.randrange(20, 70)
                thick = chance.randrange(1, 3)
                if chance.random() < 0.5:
                    fill(left + chance.randrange(0, width - 1), top, thick, 9, grey)
                else:
                    fill(left, top + chance.randrange(0, 8), width, thick, grey)
            left += width + 2
    return page


def detail(frame: np.ndarray, left: int, top: int, width: int, height: int) -> float:
    """The 90th percentile of the Laplacian's variance in tiles of the box's own pixels."""
    grey = np.ascontiguousarray(frame[top:top + height, left:left + width])
    short = min(frame.shape)
    if short > DETAIL_SHORT_SIDE:
        scale = DETAIL_SHORT_SIDE / short
        grey = cv2.resize(grey, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    laplace = cv2.Laplacian(grey.astype(np.float32), cv2.CV_32F)
    tiles = [
        laplace[y:y + TILE, x:x + TILE].var()
        for y in range(0, max(grey.shape[0] - TILE // 2, 1), TILE)
        for x in range(0, max(grey.shape[1] - TILE // 2, 1), TILE)
    ]
    return float(np.percentile(tiles, 90))


def write_details(pictures: dict[str, list[list[int]]]) -> None:
    lines = ['# name picture frameWidth frameHeight left top width height detail']
    for name, picture, (across, down), box in DETAILS:
        pattern = np.array(pictures[picture], np.uint8)
        frame = np.tile(pattern, (down // pattern.shape[0] + 1, across // pattern.shape[1] + 1))[:down, :across]
        numbers = ' '.join(str(number) for number in (across, down, *box))
        lines.append(f'{name} {picture} {numbers} {detail(frame, *box):.4f}')
    (TARGET / 'detail.txt').write_text('\n'.join(lines) + '\n')


def write(name: str, picture: list[list[int]]) -> None:
    pixels = bytes(value for row in picture for value in row)
    (TARGET / f'{name}.pgm').write_bytes(f'P5\n{len(picture[0])} {len(picture)}\n255\n'.encode() + pixels)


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
    # Text to read the detail of boxes in: sharp, blurred, and one half of each.
    page = text(11)
    soft = blurred(page, 2)
    half = TEXT_WIDTH // 2
    pictures = {
        'text': page,
        'text_blurred': soft,
        'text_half': [sharp_row[:half] + soft_row[half:] for sharp_row, soft_row in zip(page, soft, strict=True)],
    }
    for name, picture in pictures.items():
        write(name, picture)
    write_details(pictures)


if __name__ == '__main__':
    main()
