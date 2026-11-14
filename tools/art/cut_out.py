#!/usr/bin/env python3
"""Tidy sprites whose background the generator failed to remove.

    tools/art/cut_out.py ellipse <file> <cx> <cy> <rx> <ry>   keep only what is inside an ellipse
    tools/art/cut_out.py sky <file> [<ground_row>]            erase light-blue sky reached from the
                                                              edges; below ground_row keep a soft mound

Overwrites the file. Needs ffmpeg and ffprobe.
"""
import subprocess
import sys

mode, path, numbers = sys.argv[1], sys.argv[2], [float(n) for n in sys.argv[3:]]
probe = subprocess.run(
    ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", path],
    capture_output=True, text=True, check=True).stdout.strip().split(",")
width, height = int(probe[0]), int(probe[1])
raw = bytearray(subprocess.run(
    ["ffmpeg", "-v", "error", "-i", path, "-f", "rawvideo", "-pix_fmt", "rgba", "-"],
    capture_output=True, check=True).stdout)
cleared = 0


def clear(x, y):
    global cleared
    if raw[(y * width + x) * 4 + 3]:
        raw[(y * width + x) * 4 + 3] = 0
        cleared += 1


def inside(x, y, cx, cy, rx, ry):
    return ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1


if mode == "ellipse":
    for y in range(height):
        for x in range(width):
            if not inside(x, y, *numbers):
                clear(x, y)
elif mode == "sky":
    def sky(x, y):
        i = (y * width + x) * 4
        r, g, b = raw[i], raw[i + 1], raw[i + 2]
        # Already-transparent pixels are passable, so the fill can reach sky inside a margin.
        return raw[i + 3] < 40 or (b > 150 and b - r > 12 and g > 150)

    stack = [(x, 0) for x in range(width)] + [(x, y) for y in range(height) for x in (0, width - 1)]
    seen = set()
    while stack:
        x, y = stack.pop()
        if (x, y) in seen or not (0 <= x < width and 0 <= y < height) or not sky(x, y):
            continue
        seen.add((x, y))
        clear(x, y)
        stack += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
    if numbers:
        ground = int(numbers[0])
        for y in range(ground, height):
            for x in range(width):
                if not inside(x, y, width / 2, ground, width * 0.42, height - ground):
                    clear(x, y)
else:
    sys.exit(__doc__)

subprocess.run(
    ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{width}x{height}", "-i", "-", path],
    input=bytes(raw), check=True)
print(f"{path}: cleared {cleared} pixels")
