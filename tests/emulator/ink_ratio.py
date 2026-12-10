"""ink_ratio.py FILE.ppm [X0 Y0 X1 Y1] - print the share of dark pixels.

Reads a binary PPM (P6) screendump of the e-ink panel and prints the share
of pixels darker than 128 in the given box (default: whole screen), as a
number between 0 and 1. A blank (white) screen prints 0.0.
Run with python3 -I.
"""

import sys


def read_ppm(path):
    data = open(path, "rb").read()
    fields = []
    pos = 0
    while len(fields) < 4:
        while data[pos : pos + 1].isspace():
            pos += 1
        if data[pos : pos + 1] == b"#":
            pos = data.index(b"\n", pos) + 1
            continue
        end = pos
        while not data[end : end + 1].isspace():
            end += 1
        fields.append(data[pos:end])
        pos = end
    if fields[0] != b"P6" or int(fields[3]) != 255:
        raise SystemExit("not an 8-bit P6 PPM")
    width, height = int(fields[1]), int(fields[2])
    return width, height, data[pos + 1 :]


def main():
    width, height, pixels = read_ppm(sys.argv[1])
    x0, y0, x1, y1 = (int(v) for v in sys.argv[2:6]) if len(sys.argv) >= 6 else (0, 0, width, height)
    dark = total = 0
    for y in range(max(0, y0), min(height, y1), 2):
        row = pixels[y * width * 3 : (y + 1) * width * 3]
        for x in range(max(0, x0), min(width, x1), 2):
            total += 1
            if row[x * 3] < 128:
                dark += 1
    print(f"{dark / max(total, 1):.4f}")


main()
