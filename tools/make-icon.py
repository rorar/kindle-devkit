#!/usr/bin/env python3
"""make-icon.py - library tile and app icon of a Kindle kit app.

    python3 tools/make-icon.py --symbol SYMBOL.svg --name "App Name" \\
        --tile tile.png --square app.png --scriptlet package/scriptlets/x-app.sh

Makes, from one symbol source (SVG or PNG, black on white or transparent):

  --tile      a portrait library tile, 477 x 729 px, like the Jobman entry:
              the symbol in the upper part, the app name in a serif font
              below it, centered. With --scriptlet, this tile becomes the
              "# Icon: data:image/png;base64,..." line of the scriptlet
              (the library entry).
  --square    a square app icon, 240 x 240 px, symbol only, for the
              loading screen of the app (app/waf/icons/app.png).
  --badge     (with --tile or --scriptlet) a tile of a quick action: the
              action symbol large on top, the name below on the left, and
              the BADGE symbol (the app's icon) small at the bottom right,
              above the check mark and menu dots that the library draws
              over the lowest part of a tile.
  --status    (with --tile, --scriptlet or --icon-line) the app tile with
              an update badge at the bottom right, in the place of the
              quick action badge: available (arrow down), running (three
              dots), failed (exclamation mark), updated (check mark) or
              attention (a warning sign: a triangle, not a disc, with an
              exclamation mark; an action after an update is pending);
              the name moves to the left of the badge. --icon-line FILE
              writes only the "# Icon:" line, for the kit's
              scriptlets/badges/STATE.icon (see "Updates" in appkit.md).

Both are greyscale PNGs (mode L, white background) with the 16 grey levels
of the e-ink screen. The output is deterministic: the same input and the
same tool versions give byte-identical files. PIL writes no time stamp; the
script adds no text or size chunks.

SVG sources are drawn by rsvg-convert (librsvg) at the final size, so the
lines stay sharp. PNG sources are scaled with PIL (Lanczos).

The name is set in DejaVu Serif Bold (or --font FILE). The font file is
read from the system and is not part of the repository; see THIRD_PARTY.md.
"""
import argparse
import base64
import io
import os
import shutil
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

TILE_W, TILE_H = 477, 729
TILE_SYMBOL = 340              # symbol box of the tile, px
TILE_SYMBOL_TOP = 70
TILE_TEXT_TOP = 450            # the name is centered between these lines
TILE_TEXT_BOTTOM = 690
TILE_TEXT_WIDTH = 477 - 2 * 30
TEXT_MAX, TEXT_MIN, TEXT_TWO_LINES_BELOW = 92, 36, 66
SQUARE = 240
SQUARE_SYMBOL = 220
# Quick action tile (--badge). The library draws over a portrait tile, in
# tile pixels (measured on a Paperwhite 4, 5.18.1, from a screenshot: the
# tile is shown at 0.577): a check mark at x 19-105, y 624-710, menu dots
# at x 425-456, y 629-711, and a reading flag at x 338-450, y 0-92. The
# badge sits above the menu dots, the name left of the badge.
QUICK_SYMBOL = 380
QUICK_SYMBOL_TOP = 40
QUICK_BADGE = 130
QUICK_BADGE_LEFT = 477 - 18 - 130     # 329..459
QUICK_BADGE_TOP = 610 - 130           # 480..610, above y 624
QUICK_TEXT_LEFT = 22
QUICK_TEXT_RIGHT = QUICK_BADGE_LEFT - 12
QUICK_TEXT_TOP = 440
QUICK_TEXT_BOTTOM = 610
QUICK_TEXT_MAX = 150                  # short names ("1 h", "off") as large as fits
ICON_LIMIT = 60 * 1024         # bytes of base64 in the scriptlet header
# Update badges (--status): a black disc with a white sign, drawn as SVG
# (rsvg-convert, like the symbols) into the box of the quick action badge.
STATUS_SIGNS = {
    "available": '<path d="M65 28 V86 M40 62 L65 88 L90 62 M38 104 H92"/>',
    "running": '<circle cx="35" cy="65" r="10" fill="#fff" stroke="none"/>'
               '<circle cx="65" cy="65" r="10" fill="#fff" stroke="none"/>'
               '<circle cx="95" cy="65" r="10" fill="#fff" stroke="none"/>',
    "failed": '<path d="M65 28 V76"/><circle cx="65" cy="100" r="9" fill="#fff" stroke="none"/>',
    "updated": '<path d="M33 68 L56 91 L98 45"/>',
    "attention": '<path d="M65 44 V80"/><circle cx="65" cy="101" r="8" fill="#fff" stroke="none"/>',
}
# The shape behind the sign: a disc, for attention a warning triangle (it
# fills the same 130 px box, so it sits where the disc sits).
STATUS_SHAPES = {
    "attention": '<path d="M65 4 L127 120 L3 120 Z" fill="#000" stroke="#000" stroke-width="6" stroke-linejoin="round"/>',
}
STATUS_DISC = '<circle cx="65" cy="65" r="63" fill="#000"/>'

FONT_NAMES = ["DejaVuSerif-Bold.ttf", "LiberationSerif-Bold.ttf"]
FONT_DIRS = ["/usr/share/fonts/TTF", "/usr/share/fonts/truetype/dejavu", "/usr/share/fonts/dejavu",
             "/usr/share/fonts/dejavu-serif-fonts", "/usr/share/fonts/liberation",
             "/usr/share/fonts/truetype/liberation", "/usr/local/share/fonts"]


def fail(text):
    print("make-icon: " + text, file=sys.stderr)
    sys.exit(1)


def find_font(path):
    if path:
        if not os.path.isfile(path):
            fail("font not found: " + path)
        return path
    for name in FONT_NAMES:
        for d in FONT_DIRS:
            p = os.path.join(d, name)
            if os.path.isfile(p):
                return p
    if shutil.which("fc-match"):
        out = subprocess.run(["fc-match", "-f", "%{file}", "DejaVu Serif:bold"],
                             capture_output=True, text=True).stdout.strip()
        if out and os.path.isfile(out):
            return out
    fail("no DejaVu Serif or Liberation Serif found; give one with --font FILE")


def grey(img):
    """img (any mode) on white, as mode L."""
    img = img.convert("RGBA")
    white = Image.new("RGBA", img.size, (255, 255, 255, 255))
    return Image.alpha_composite(white, img).convert("L")


def symbol(src, size):
    """The symbol, fitted into a size x size box, mode L on white."""
    if src.lower().endswith(".svg"):
        if not shutil.which("rsvg-convert"):
            fail("rsvg-convert (librsvg) is needed for SVG sources")
        out = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), "-a", src],
                             capture_output=True)
        if out.returncode != 0:
            fail("rsvg-convert failed: " + out.stderr.decode(errors="replace").strip())
        img = Image.open(io.BytesIO(out.stdout))
        img.load()
    else:
        img = Image.open(src)
        img.load()
        img = img.convert("RGBA")
        scale = min(size / img.width, size / img.height)
        img = img.resize((max(1, round(img.width * scale)), max(1, round(img.height * scale))),
                         Image.Resampling.LANCZOS)
    img = grey(img)
    box = Image.new("L", (size, size), 255)
    box.paste(img, ((size - img.width) // 2, (size - img.height) // 2))
    return box


def text_size(font, text):
    left, top, right, bottom = font.getbbox(text)
    return right - left, bottom - top


def layout(name, font_file, width=TILE_TEXT_WIDTH, height=None, largest=TEXT_MAX):
    """Lines and font for the name: one line as large as fits, or two lines
    if one line would be smaller than TEXT_TWO_LINES_BELOW. A name that does
    not fit in TEXT_MIN px is an error. height (optional) limits the
    height of all lines together."""
    def fits(font, lines):
        if not all(text_size(font, ln)[0] <= width for ln in lines):
            return False
        if height is None:
            return True
        ascent, descent = font.getmetrics()
        line_h = ascent + descent
        return len(lines) * line_h + (len(lines) - 1) * round(line_h * 0.1) <= height

    def fit(lines):
        for size in range(largest, TEXT_MIN - 1, -1):
            font = ImageFont.truetype(font_file, size)
            if fits(font, lines):
                return size
        return 0
    best = ([name], fit([name]))
    words = name.split()
    if best[1] < TEXT_TWO_LINES_BELOW and len(words) > 1:
        for i in range(1, len(words)):
            lines = [" ".join(words[:i]), " ".join(words[i:])]
            size = fit(lines)
            if size > best[1]:
                best = (lines, size)
    if not best[1]:
        fail("the name does not fit on the tile in two lines: " + name)
    return best[0], ImageFont.truetype(font_file, best[1])


def eink(img):
    """Snap to the 16 grey levels of the screen (0, 17, ..., 255)."""
    return img.point([min(255, round(v / 17) * 17) for v in range(256)])


def tile(src, name, font_file):
    img = Image.new("L", (TILE_W, TILE_H), 255)
    img.paste(symbol(src, TILE_SYMBOL), ((TILE_W - TILE_SYMBOL) // 2, TILE_SYMBOL_TOP))
    lines, font = layout(name, font_file)
    draw = ImageDraw.Draw(img)
    ascent, descent = font.getmetrics()
    line_h = ascent + descent
    gap = round(line_h * 0.1)
    total = len(lines) * line_h + (len(lines) - 1) * gap
    y = TILE_TEXT_TOP + (TILE_TEXT_BOTTOM - TILE_TEXT_TOP - total) // 2
    for ln in lines:
        w = draw.textlength(ln, font=font)
        draw.text(((TILE_W - w) / 2, y), ln, font=font, fill=0)
        y += line_h + gap
    return eink(img)


def quick_tile(src, name, font_file, badge):
    """Tile of a quick action: action symbol large on top, the name below
    on the left, the app's symbol (badge) small at the bottom right."""
    img = Image.new("L", (TILE_W, TILE_H), 255)
    img.paste(symbol(src, QUICK_SYMBOL), ((TILE_W - QUICK_SYMBOL) // 2, QUICK_SYMBOL_TOP))
    img.paste(symbol(badge, QUICK_BADGE), (QUICK_BADGE_LEFT, QUICK_BADGE_TOP))
    width = QUICK_TEXT_RIGHT - QUICK_TEXT_LEFT
    lines, font = layout(name, font_file, width, QUICK_TEXT_BOTTOM - QUICK_TEXT_TOP, QUICK_TEXT_MAX)
    draw = ImageDraw.Draw(img)
    ascent, descent = font.getmetrics()
    line_h = ascent + descent
    gap = round(line_h * 0.1)
    total = len(lines) * line_h + (len(lines) - 1) * gap
    y = QUICK_TEXT_TOP + (QUICK_TEXT_BOTTOM - QUICK_TEXT_TOP - total) // 2
    for ln in lines:
        w = draw.textlength(ln, font=font)
        draw.text((QUICK_TEXT_LEFT + (width - w) / 2, y), ln, font=font, fill=0)
        y += line_h + gap
    return eink(img)


def status_svg(state):
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="130" height="130" viewBox="0 0 130 130">'
            + STATUS_SHAPES.get(state, STATUS_DISC) +
            '<g fill="none" stroke="#fff" stroke-width="13" stroke-linecap="round" stroke-linejoin="round">'
            + STATUS_SIGNS[state] + '</g></svg>')


def status_tile(src, name, font_file, state):
    """The app tile with an update badge: the symbol as on the plain tile,
    the badge where quick action tiles have theirs (above the menu dots),
    the name left of it (above the check mark)."""
    import tempfile
    img = Image.new("L", (TILE_W, TILE_H), 255)
    img.paste(symbol(src, TILE_SYMBOL), ((TILE_W - TILE_SYMBOL) // 2, TILE_SYMBOL_TOP))
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "badge.svg")
        with open(p, "w") as f:
            f.write(status_svg(state))
        img.paste(symbol(p, QUICK_BADGE), (QUICK_BADGE_LEFT, QUICK_BADGE_TOP))
    width = QUICK_TEXT_RIGHT - QUICK_TEXT_LEFT
    lines, font = layout(name, font_file, width, QUICK_TEXT_BOTTOM - TILE_TEXT_TOP, TEXT_MAX)
    draw = ImageDraw.Draw(img)
    ascent, descent = font.getmetrics()
    line_h = ascent + descent
    gap = round(line_h * 0.1)
    total = len(lines) * line_h + (len(lines) - 1) * gap
    y = TILE_TEXT_TOP + (QUICK_TEXT_BOTTOM - TILE_TEXT_TOP - total) // 2
    for ln in lines:
        w = draw.textlength(ln, font=font)
        draw.text((QUICK_TEXT_LEFT + (width - w) / 2, y), ln, font=font, fill=0)
        y += line_h + gap
    return eink(img)


def square(src):
    img = Image.new("L", (SQUARE, SQUARE), 255)
    off = (SQUARE - SQUARE_SYMBOL) // 2
    img.paste(symbol(src, SQUARE_SYMBOL), (off, off))
    return eink(img)


def png_bytes(img):
    buf = io.BytesIO()
    img.save(buf, "PNG", optimize=True)
    return buf.getvalue()


def write_if_changed(path, data):
    try:
        with open(path, "rb") as f:
            if f.read() == data:
                return
    except FileNotFoundError:
        pass
    with open(path, "wb") as f:
        f.write(data)


def set_icon_line(path, data):
    """Put "# Icon: data:image/png;base64,..." into the scriptlet header:
    replace the line if there is one, else add it after the header
    comments (# Name:, # Author: ...)."""
    line = "# Icon: data:image/png;base64," + base64.b64encode(data).decode("ascii")
    with open(path, encoding="utf-8", newline="") as f:
        lines = f.read().split("\n")
    for i, ln in enumerate(lines):
        if ln.startswith("# Icon:"):
            lines[i] = line
            break
    else:
        at = 1 if lines and lines[0].startswith("#!") else 0
        while at < len(lines) and lines[at].startswith("# ") and ":" in lines[at]:
            at += 1
        lines.insert(at, line)
    write_if_changed(path, "\n".join(lines).encode("utf-8"))
    return len(line)


def main():
    ap = argparse.ArgumentParser(description="Library tile and app icon of a Kindle kit app.")
    ap.add_argument("--symbol", required=True, help="symbol source, SVG or PNG")
    ap.add_argument("--name", help="app name on the tile")
    ap.add_argument("--tile", help="output: portrait tile, 477 x 729")
    ap.add_argument("--square", help="output: square app icon, 240 x 240")
    ap.add_argument("--scriptlet", help="scriptlet whose # Icon: line gets the tile")
    ap.add_argument("--font", help="TrueType font file (default: DejaVu Serif Bold)")
    ap.add_argument("--badge", help="quick action tile: this symbol (the app's) small at the bottom right")
    ap.add_argument("--status", choices=sorted(STATUS_SIGNS), help="app tile with this update badge")
    ap.add_argument("--icon-line", help="output: a file with only the # Icon: line of the tile")
    a = ap.parse_args()
    if not os.path.isfile(a.symbol):
        fail("symbol not found: " + a.symbol)
    if (a.tile or a.scriptlet or a.icon_line) and not a.name:
        fail("--name is needed for the tile")
    if not (a.tile or a.square or a.scriptlet or a.icon_line):
        fail("nothing to do: give --tile, --square, --scriptlet or --icon-line")
    if a.badge and not os.path.isfile(a.badge):
        fail("badge symbol not found: " + a.badge)
    if a.badge and a.status:
        fail("--badge and --status do not go together")
    if a.tile or a.scriptlet or a.icon_line:
        if a.status:
            data = png_bytes(status_tile(a.symbol, a.name, find_font(a.font), a.status))
        elif a.badge:
            data = png_bytes(quick_tile(a.symbol, a.name, find_font(a.font), a.badge))
        else:
            data = png_bytes(tile(a.symbol, a.name, find_font(a.font)))
        if a.tile:
            write_if_changed(a.tile, data)
            print("tile    %s  %d bytes" % (a.tile, len(data)))
        if a.icon_line:
            line = "# Icon: data:image/png;base64," + base64.b64encode(data).decode("ascii") + "\n"
            write_if_changed(a.icon_line, line.encode("ascii"))
            print("icon    %s  %d bytes in the Icon line" % (a.icon_line, len(line) - 1))
        if a.scriptlet:
            n = set_icon_line(a.scriptlet, data)
            print("icon    %s  %d bytes in the Icon line" % (a.scriptlet, n))
            if n > ICON_LIMIT:
                print("make-icon: warning: the Icon line is over %d KB" % (ICON_LIMIT // 1024), file=sys.stderr)
    if a.square:
        data = png_bytes(square(a.symbol))
        write_if_changed(a.square, data)
        print("square  %s  %d bytes" % (a.square, len(data)))


if __name__ == "__main__":
    main()
