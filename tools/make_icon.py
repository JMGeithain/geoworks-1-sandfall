#!/usr/bin/env python3
"""Draws icon/icon_sandfall.pcx (64 x 40, 8-bit PCX): a dark board in a
wooden frame with hills of sand in bands of colour, the red line and a
yellow T piece falling. Index 0 is transparent for build_icon.py; the
other indices use GEOS colours. After tools/make_icon.py of Sarkwo.
Copyright 2026 Johannes Möller, Syhra - Apache License 2.0"""
from pathlib import Path
import struct

W, H = 64, 40
T, BLACK, BROWN, YELLOW, LGREEN, GREEN, LBLUE, LRED, RED = range(9)
PAL = {BLACK: (0, 0, 0), BROWN: (170, 85, 0), YELLOW: (255, 255, 85),
       LGREEN: (85, 255, 85), GREEN: (0, 170, 0), LBLUE: (85, 85, 255),
       LRED: (255, 85, 85), RED: (170, 0, 0)}
img = [[T] * W for _ in range(H)]


def rect(x0, y0, x1, y1, c):
    for y in range(max(0, y0), min(H, y1)):
        for x in range(max(0, x0), min(W, x1)):
            img[y][x] = c


rect(0, 0, W, H, BROWN)
rect(2, 2, W - 2, H - 2, BLACK)
# hills: height of the surface per column, bands of colour below it
for x in range(2, W - 2):
    top = int(21 + 10 * abs(((x - 2) % 36) - 18) / 18 - (6 if x > 40 else 0))
    for y in range(top, H - 2):
        d = y - top + (x // 9)
        img[y][x] = (YELLOW, LGREEN, LBLUE, LRED)[(d // 3) % 4]
# a green band from wall to wall at the bottom
rect(2, H - 5, W - 2, H - 2, GREEN)
# red line
rect(2, 13, W - 2, 14, LRED)
# falling T piece
rect(24, 4, 39, 8, YELLOW)
rect(29, 8, 34, 12, YELLOW)


def rle(row):
    out, i = bytearray(), 0
    while i < len(row):
        n = 1
        while i + n < len(row) and row[i + n] == row[i] and n < 63:
            n += 1
        if n > 1 or row[i] >= 0xC0:
            out += bytes((0xC0 | n, row[i]))
        else:
            out.append(row[i])
        i += n
    return out


hdr = struct.pack('<BBBBHHHHHH', 10, 5, 1, 8, 0, 0, W - 1, H - 1, 72, 72)
hdr += b'\0' * 48 + bytes((0, 1)) + struct.pack('<HH', W, 1) + b'\0' * 58
data = b''.join(rle(r) for r in img)
pal = bytearray(768)
for i, rgb in PAL.items():
    pal[3 * i:3 * i + 3] = bytes(rgb)
out = Path(__file__).resolve().parent.parent / 'icon' / 'icon_sandfall.pcx'
out.write_bytes(hdr + data + b'\x0c' + pal)
print(out)
