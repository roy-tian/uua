#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = ["pyte==0.8.2", "wcwidth==0.9.5", "fonttools==4.69.1", "brotli==1.2.1"]
# ///
"""Records the README demo, assets/demo.svg: `uua --prune` against the
fake system of tests/fakesys.zsh, on a pty, replayed through a terminal
emulator into the frames of an animated SVG that carries its own font.

    make demo-svg        # uv run --script tools/demo_svg.py [out.svg]

Needs zsh, git and node (for the fake system) and uv, which brings the
Python packages above. The font, Monaspace Neon from Nerd Fonts 3.5.1,
is downloaded once (19 MB) into ~/.cache/uua and checked against its
SHA-256 before anything reads it.

The film: every frame is the whole window at one moment, side by side,
and a CSS animation steps from one to the next at the moment it was
recorded; the last stays HOLD seconds before the run starts over. The
text sits on a grid of CELL px per column and LINE px per row: a run of
text in one style is one <text>, every glyph past ASCII is one of its
own so that it keeps its column whatever font draws it, and a progress
bar (a row of "━") is drawn as rects: its track, and the share done
over it. The embedded font has one advance for every glyph, and its
size makes that advance one column, so nothing in the film moves.
"""
import base64
import fcntl
import hashlib
import html
import io
import logging
import os
import pty
import select
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import termios
import time
import urllib.request
from pathlib import Path

import pyte
import pyte.graphics
from fontTools import subset
from fontTools.ttLib import TTFont

REPO = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else REPO / "assets" / "demo.svg"

COLS, ROWS = 140, 60     # the pty: wider than the board's 119, for the details
SPEED = "0.7"            # FAKE_SPEED: about four seconds of board
STEP = 0.135             # s between frames, the latest redraw at each
PROMPT = 0.55            # s the prompt stays before the board
HOLD = 10.0              # s the last frame stays

CELL, X0 = 7.9, 20.0     # px per column, left margin
LINE, Y0 = 18.5, 62.1    # px per row, first baseline
BOTTOM = 20.9            # px below the last baseline
BAR_DY, BAR_H = 5.6, 3.4

# The versions the demo updates to: the latest releases (Nov 2026), and
# each tool a release or more behind them.
VERSIONS = {
    "latest/npm": "12.2.3",
    "latest/bun": "1.4.5",
    "latest/rustup": "1.29.3",
    "latest/rust-stable": "1.100.0",
    "db/rust-stable": "1.98.0",
    "latest/rust-nightly": "1.102.0-nightly",
    "db/rust-nightly": "1.101.0-nightly",
    "latest/@anthropic-ai/claude-code": "2.1.331",
    "latest/codex": "0.172.0",
    "db/codex": "0.172.0",
    "latest/agy": "1.5.15",
    "latest/@opencode/cli": "2.4.1",
    "latest/@earendil-works/pi-coding-agent": "1.6.0",
    "latest/typescript": "7.0.2",
    "latest/typescript-language-server": "6.1.0",
    "latest/uv": "0.13.10",
    "db/uv": "0.13.8",
    "latest/uv-pythons": "cpython-3.14.10-linux-x86_64-gnu\n"
                         "cpython-3.13.18-linux-x86_64-gnu\n"
                         "cpython-3.12.16-linux-x86_64-gnu",
    "db/uv-pythons": "cpython-3.14.9-linux-x86_64-gnu\ncpython-3.13.17-linux-x86_64-gnu",
    "latest/uv-tools": "ruff 0.17.6\npre-commit 4.7.0",
    "db/uv-tools": "ruff 0.17.2\npre-commit 4.6.0",
}
RUST_DATES = {"stable": "2026-11-09", "nightly": "2026-11-22"}  # the toolchains' builds
NODE_LTS = "v26.13.1"

# The colors uua draws in, by pyte's name for them (the 16 by name, the
# 256 by hex), with the fill each is shown in: GitHub's dark palette for
# the 16, the group colors as they are, and the bars' track muted.
COLORS = [
    ("red", "#f85149"), ("brightblack", "#6e7681"), ("brightred", "#ff7b72"),
    ("brightgreen", "#56d364"), ("brightyellow", "#e3b341"), ("brightblue", "#58a6ff"),
    ("brightmagenta", "#d2a8ff"), ("brightcyan", "#56d4dd"),
    ("00d7ff", "#00d7ff"),   # 45: the whole run
    ("ffaf00", "#ffaf00"),   # 214: system
    ("5fd75f", "#5fd75f"),   # 77: node
    ("ff87af", "#ff87af"),   # 211: bun
    ("d75f00", "#f07138"),   # 166: rust, lifted off the dark
    ("af87ff", "#af87ff"),   # 141: ai
    ("ff5f5f", "#ff5f5f"),   # 203: failed
    ("585858", "#30363d"),   # 240: the bars' track
    ("5f87d7", "#5f87d7"),   # 68: python
    ("d7af87", "#d7af87"),   # 180: zsh
]
CLASS = {name: f"c{i}" for i, (name, _) in enumerate(COLORS, 1)}
FILL = dict(COLORS)
TRACK = "585858"

# The spinner and the waiting mark: drawn in the system fonts (.sym), as
# the embedded one draws them too small.
MARKS = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏◌"

FALLBACK = 'ui-monospace,SFMono-Regular,"SF Mono",Menlo,Consolas,"Liberation Mono",monospace'
EMBEDDED = "UUA Demo Mono"
STACK = f'"{EMBEDDED}","MonaspiceNe Nerd Font","Monaspace Neon Nerd Font",{FALLBACK}'
ADVANCE = 1240 / 2000    # em: every glyph of Monaspace
SIZE = CELL / ADVANCE

FONT_URL = "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.5.1/Monaspace.tar.xz"
FONT_SHA256 = "7cdb44b7cd3855a231641b3cc4cf38f434d615d12e1c475eb86232868c667dc0"
FONT_FILES = {400: "MonaspiceNeNerdFont-Regular.otf", 700: "MonaspiceNeNerdFont-Bold.otf"}
FONT_COPYRIGHT = (
    'Copyright (c) 2023, GitHub https://github.com/githubnext/monaspace with Reserved Font '
    'Name "Monaspace", including subfamilies: "Argon", "Neon", "Xenon", "Radon", and "Krypton"')
FONT_LICENSE = (
    "This Font Software is licensed under the SIL Open Font License, Version 1.1. A subset "
    "of MonaspiceNe Nerd Font 3.5.1 (Monaspace Neon by GitHub, "
    "https://github.com/githubnext/monaspace; Nerd Font patch, "
    "https://github.com/ryanoasis/nerd-fonts) without its icons, renamed as the Reserved "
    "Font Names require. The license is available with a FAQ at: https://scripts.sil.org/OFL")


# ── The fake system ─────────────────────────────────────────

def build_fake(work):
    """tests/fakesys.zsh under work, with the demo's versions; returns
    the environment uua runs in there."""
    fake = work / "fake"
    subprocess.run(["zsh", REPO / "tests" / "fakesys.zsh", fake], check=True)

    for rel, v in VERSIONS.items():
        (fake / rel).write_text(v + "\n")
    for t, d in RUST_DATES.items():
        (fake / "latest" / f"rust-{t}-date").write_text(d + "\n")

    # The toolchains' build dates and Node's LTS are written into the
    # fake system's scripts.
    swap(fake / "home/.cargo/bin/rustup", "updated - $new (hash 2026-02-01)",
         f"updated - $new (hash $(cat {fake}/latest/rust-$t-date))")
    for path in (fake / "bin/curl", fake / "home/.nvm/nvm.sh"):
        s = path.read_text()
        assert "v24.1.0" in s, path
        path.write_text(s.replace("v25.0.0", "v27.0.0").replace("v24.1.0", NODE_LTS))

    env = subprocess.run(["zsh", REPO / "tests" / "fakesys.zsh", fake, "env"],
                         check=True, capture_output=True, text=True).stdout.split()
    env = dict(kv.split("=", 1) for kv in env)
    return dict(env, TERM="xterm-256color", LANG="C.UTF-8", FAKE_SPEED=SPEED)


def swap(path, old, new):
    s = path.read_text()
    assert s.count(old) == 1, (path, old)
    path.write_text(s.replace(old, new))


# ── Recording ───────────────────────────────────────────────

def record(env):
    """Runs uua --prune on a pty: [(seconds from its start, bytes)]."""
    pid, fd = pty.fork()
    if pid == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))
        os.execvpe("zsh", ["zsh", str(REPO / "uua"), "--prune"], env)

    t0 = time.monotonic()
    events = []
    while True:
        if not select.select([fd], [], [], 1)[0]:
            continue
        try:
            b = os.read(fd, 65536)
        except OSError:  # the pty closed with uua
            break
        if not b:
            break
        events.append((time.monotonic() - t0, b))
        # The board asks where "━" left the cursor, to know whether this
        # terminal draws it one column wide or two: one.
        if b"\x1b[6n" in b:
            os.write(fd, b"\x1b[2;2R")

    _, status = os.waitpid(pid, 0)
    if os.waitstatus_to_exitcode(status) != 0:
        sys.exit(f"uua --prune failed against the fake system ({status})")
    return events


# pyte drops SGR 2 (faint); it travels as blink, which uua never uses.
pyte.graphics.TEXT[2] = "+blink"
pyte.graphics.TEXT[22] = "-bold"


def used_rows(rows):
    return max((y for y, r in enumerate(rows) if any(c.data != " " for c in r)), default=-1) + 1


def used_cols(rows):
    return max((x + 1 for r in rows for x, c in enumerate(r) if c.data != " "), default=0)


def frames_of(events):
    """The prompt, then the board at every STEP: (seconds, rows of cells)."""
    screen = pyte.Screen(COLS, ROWS)
    stream = pyte.ByteStream(screen)
    stream.feed(b"\x1b[92;1m$\x1b[0m uua --prune\r\n")

    def snap():
        return [[screen.buffer[y][x] for x in range(COLS)] for y in range(ROWS)]

    shots = [(0.0, snap())]

    # A redraw can arrive in more than one read: reads close together
    # are one.
    bursts = []
    for t, b in events:
        if bursts and t - bursts[-1][1] < 0.012:
            bursts[-1][1] = t
            bursts[-1][2].append(b)
        else:
            bursts.append([t, t, [b]])
    for start, _, bs in bursts:
        stream.feed(b"".join(bs))
        shots.append((start, snap()))

    # The first output is the probe for how wide "━" is, which the board
    # clears again: the film starts at the board itself.
    board = shots[1:]
    while used_rows(board[0][1]) <= 1:
        board.pop(0)

    t0 = board[0][0]
    picked, k = [], 0
    while t0 + k * STEP <= board[-1][0]:
        i = max(j for j, (t, _) in enumerate(board) if t <= t0 + k * STEP)
        if not picked or picked[-1] != i:
            picked.append(i)
        k += 1
    if picked[-1] != len(board) - 1:
        picked.append(len(board) - 1)

    # The prompt stays a moment, as if Enter had just been pressed.
    shift = max(0.0, PROMPT - t0)
    return [shots[0]] + [(board[i][0] + shift, board[i][1]) for i in picked]


# ── Frames ──────────────────────────────────────────────────

def classes(ch):
    c = []
    if ch.fg in CLASS:
        c.append(CLASS[ch.fg])
    elif ch.fg != "default":
        sys.exit(f"no class for color {ch.fg!r} (drawing {ch.data!r}): add it to COLORS")
    if ch.bold:
        c.append("b")
    if ch.blink:
        c.append("d")
    if ch.data in MARKS:
        c.append("sym")
    return " ".join(c)


def text(col, y, cls, t):
    a = f' class="{cls}"' if cls else ""
    return f'<text x="{X0 + CELL * col:.1f}" y="{y:.1f}"{a}>{html.escape(t)}</text>'


def rect(col, y, width, fill):
    return (f'<rect x="{X0 + CELL * col:.1f}" y="{y - BAR_DY:.1f}" width="{width:.1f}" '
            f'height="{BAR_H}" rx="{BAR_H / 2}" fill="{fill}"/>')


def render_row(cells, y):
    """One row: its runs of text and its bars, left to right. A run ends
    at a change of style, at a glyph past ASCII and at two spaces; the
    last cell of a bar is a pixel short, a gap before the time."""
    out = []
    x, n = 0, len(cells)
    while x < n:
        ch = cells[x]
        if ch.data == "━":
            end = x
            while end < n and cells[end].data == "━":
                end += 1
            total, done = end - x, 0
            while x + done < end and cells[x + done].fg != TRACK:
                done += 1
            assert all(c.fg == TRACK for c in cells[x + done:end]), "a bar out of order"
            if done < total:
                out.append(rect(x, y, total * CELL - 1, FILL[TRACK]))
            if done:
                out.append(rect(x, y, done * CELL - (done == total), FILL[cells[x].fg]))
            x = end
        elif ch.data == " ":
            x += 1
        elif ord(ch.data) > 127:
            out.append(text(x, y, classes(ch), ch.data))
            x += 1
        else:
            cls, start, t = classes(ch), x, ""
            while x < n:
                c = cells[x]
                if c.data == "━" or ord(c.data) > 127 or classes(c) != cls:
                    break
                if c.data == " " and x + 1 < n and cells[x + 1].data == " ":
                    break
                t += c.data
                x += 1
            out.append(text(start, y, cls, t.rstrip(" ") if x >= n or cells[x].data == " " else t))
    return "".join(out)


# ── The font ────────────────────────────────────────────────

def font_archive():
    """The Nerd Fonts archive of Monaspace, from the cache or downloaded
    there, checked against FONT_SHA256 either way."""
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "uua"
    path = cache / "Monaspace-3.5.1.tar.xz"

    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != FONT_SHA256:
        cache.mkdir(parents=True, exist_ok=True)
        print(f"downloading {FONT_URL}", file=sys.stderr)
        with urllib.request.urlopen(FONT_URL, timeout=120) as r:
            data = r.read()
        if hashlib.sha256(data).hexdigest() != FONT_SHA256:
            sys.exit(f"{FONT_URL} is not the archive this script expects (SHA-256 differs)")
        tmp = path.with_suffix(".part")
        tmp.write_bytes(data)
        tmp.replace(path)
    return path


def font_faces(chars):
    """The embedded faces, {weight: WOFF2 bytes}, and the font's license.
    Each is cut down to the glyphs the film draws, without ligatures or
    texture healing (one glyph, one column), and renamed: the license
    reserves the font's own names for the unmodified font."""
    with tarfile.open(font_archive()) as tar:
        def read(name):
            f = tar.extractfile(name)
            if f is None:
                sys.exit(f"{name} is not a file in the font archive")
            return f.read()
        license_text = read("LICENSE").decode("utf-8")
        sources = {w: read(name) for w, name in FONT_FILES.items()}

    # FontForge's private table, which nothing reads, is dropped: no news.
    logging.getLogger("fontTools.subset").setLevel(logging.ERROR)

    options = subset.Options()
    options.flavor = "woff2"
    options.layout_features = []
    options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 8, 9, 13, 14]
    options.name_legacy = False
    options.name_languages = [0x0409]
    options.notdef_outline = True
    options.recommended_glyphs = True

    faces = {}
    for weight, data in sources.items():
        style = "Regular" if weight == 400 else "Bold"
        font = TTFont(io.BytesIO(data))
        version = font["name"].getDebugName(5)
        subsetter = subset.Subsetter(options=options)
        subsetter.populate(text=chars)
        subsetter.subset(font)

        names = {
            0: FONT_COPYRIGHT,
            1: EMBEDDED,
            2: style,
            3: f"{EMBEDDED} {style}; {version}; subset",
            4: f"{EMBEDDED} {style}",
            6: f"{EMBEDDED.replace(' ', '')}-{style}",
            13: FONT_LICENSE,
            14: "https://scripts.sil.org/OFL",
        }
        for rec in font["name"].names:
            if rec.nameID in names:
                rec.string = names[rec.nameID]
        if font["name"].getDebugName(14) is None:  # the source folds the URL into its license
            font["name"].setName(names[14], 14, 3, 1, 0x409)
        for i in (1, 3, 4, 6):
            n = font["name"].getDebugName(i)
            assert n and not any(r in n for r in ("Monaspace", "Monaspice", "Neon")), n

        cmap = font.getBestCmap()
        missing = [c for c in chars if ord(c) not in cmap]
        assert not missing, f"the font has no {missing}"
        assert {font["hmtx"][cmap[ord(c)]][0] for c in chars} == {1240}, "an advance off the grid"

        buf = io.BytesIO()
        font.flavor = "woff2"
        font.save(buf)
        faces[weight] = buf.getvalue()
    return faces, license_text


# ── The SVG ─────────────────────────────────────────────────

def comments(license_text):
    # An XML comment may not hold "--": the license's rules of dashes
    # are drawn with "=".
    lines = license_text.strip("\n").split("\n")
    lines = ["=" * len(l) if l and set(l) == {"-"} else l for l in lines]
    body = "\n".join(lines)
    assert "--" not in body and not body.endswith("-")
    return (
        "<!-- The text is set in Monaspace Neon (GitHub, drawn by Lettermatic; SIL Open\n"
        "     Font License 1.1, https://github.com/githubnext/monaspace), from its Nerd\n"
        "     Font build (https://github.com/ryanoasis/nerd-fonts). Regular and Bold are\n"
        '     embedded as subsets named "UUA Demo Mono": the license reserves the font\'s\n'
        "     own names for the unmodified font. The spinner and the waiting mark (.sym)\n"
        "     stay with the system fonts: this font draws them too small. -->\n"
        "<!-- The embedded font subsets are Font Software under the license below,\n"
        "     which asks each copy to contain the copyright notice and its text. Its\n"
        '     rules are drawn with "=" where the file has dashes, as an XML comment\n'
        "     cannot hold two hyphens in a row.\n"
        "\n" + body + "\n-->\n"
    )


def svg(shots, faces, license_text):
    nrows = max(used_rows(r) for _, r in shots)
    ncols = max(used_cols(r) for _, r in shots)
    assert ncols < COLS, "a line reached the edge of the pty"
    W = round(2 * X0 + ncols * CELL)
    H = round(Y0 + (nrows - 1) * LINE + BOTTOM)

    film = []
    for i, (_, rows) in enumerate(shots):
        body = "".join(render_row(r, Y0 + LINE * y) for y, r in enumerate(rows[:nrows]))
        film.append(("<g>" if i == 0 else f'<g transform="translate({W * i},0)">') + body + "</g>")

    duration = round(shots[-1][0] + HOLD, 2)
    stops = "".join(f"{t / duration * 100:.2f}%{{transform:translateX({-W * i}px)}}"
                    for i, (t, _) in enumerate(shots))
    stops += f"100%{{transform:translateX({-W * (len(shots) - 1)}px)}}"
    seconds = f"{duration:.2f}".rstrip("0").rstrip(".")

    fonts = "\n".join(
        f'@font-face{{font-family:"{EMBEDDED}";font-style:normal;font-weight:{w};'
        f'src:url(data:font/woff2;base64,{base64.b64encode(faces[w]).decode()}) format("woff2")}}'
        for w in (400, 700))
    sharp = "text-rendering:geometricPrecision"
    palette = "".join(f".{CLASS[name]}{{fill:{fill}}}" for name, fill in COLORS)

    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{2 * W}" '
        f'height="{2 * H}" role="img" aria-label="uua terminal demo">\n'
        "<defs>\n"
        '<clipPath id="terminal-clip">\n'
        f'<rect x="1" y="36.0" width="{W - 2}" height="{H - 37:.1f}" rx="0"/>\n'
        "</clipPath>\n"
        "</defs>\n"
        + comments(license_text)
        + "<style>\n"
        f"{fonts}\n"
        ".bg{fill:#0d1117}\n"
        ".hdr{fill:#161b22}\n"
        f".t{{font-family:{STACK};font-size:{SIZE:.4f}px;fill:#e6edf3;white-space:pre;{sharp}}}\n"
        f".title{{font-family:{STACK};font-size:12.5px;fill:#8b949e;text-anchor:middle;{sharp}}}\n"
        ".b{font-weight:700}\n"
        ".d{opacity:0.56}\n"
        f".sym{{font-family:{FALLBACK}}}\n"
        f"{palette}\n"
        f"@keyframes k{{{stops}}}.film{{animation:k {seconds}s steps(1,end) infinite}}\n"
        "</style>\n"
        f'<rect x="0.5" y="0.5" width="{W - 1}" height="{H - 1}" rx="10" class="bg" '
        'stroke="#30363d" stroke-width="1"/>\n'
        f'<path d="M10.5 0.5 H{W - 10.5} A10 10 0 0 1 {W - 0.5} 10.5 V36.0 H0.5 V10.5 '
        'A10 10 0 0 1 10.5 0.5 Z" class="hdr"/>\n'
        f'<line x1="0.5" y1="36.0" x2="{W - 0.5}" y2="36.0" stroke="#30363d" stroke-width="1"/>\n'
        '<circle cx="20" cy="18.0" r="6" fill="#ff5f56"/>\n'
        '<circle cx="40" cy="18.0" r="6" fill="#ffbd2e"/>\n'
        '<circle cx="60" cy="18.0" r="6" fill="#27c93f"/>\n'
        f'<text x="{W / 2}" y="22.5" class="title">uua --prune</text>\n'
        '<g clip-path="url(#terminal-clip)" class="t">\n'
        '<g class="film">\n'
        + "".join(film) + "\n"
        "</g>\n"
        "</g>\n"
        "</svg>\n"
    ), (W, H, nrows, len(shots), shots[-1][0], duration)


def main():
    work = Path(tempfile.mkdtemp(prefix="uua-demo-"))
    try:
        env = build_fake(work)
        shots = frames_of(record(env))
    finally:
        shutil.rmtree(work, ignore_errors=True)

    rows = max(used_rows(r) for _, r in shots)
    # Every glyph the text draws, for the font: the bars are rects, and
    # the title is drawn in the same face.
    chars = "".join(sorted({c.data for _, r in shots for row in r[:rows] for c in row}
                           - {"━"} | set("uua --prune")))
    faces, license_text = font_faces(chars)

    doc, (W, H, nrows, nframes, last, duration) = svg(shots, faces, license_text)
    OUT.write_text(doc, encoding="utf-8")
    print(f"{OUT}: {nframes} frames, {W}x{H} ({nrows} rows), the last at {last:.2f}s, "
          f"a {duration:g}s loop, {len(doc.encode())} bytes")


if __name__ == "__main__":
    main()
