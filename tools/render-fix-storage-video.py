#!/usr/bin/env python3
"""Render a deterministic fix-storage motion graphic at 1280x720, 30 fps."""

from __future__ import annotations

import math
import os
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "video" / "fix-storage-motion-720p.mp4"
STILLS = ROOT / "video" / "stills"
W, H = 1280, 720
FPS = 30
DURATION = 13.0
FRAMES = int(FPS * DURATION)

FONT_DIR = Path("C:/Windows/Fonts")
MONO = str(FONT_DIR / "consola.ttf")
MONO_BOLD = str(FONT_DIR / "consolab.ttf")
UI = str(FONT_DIR / "segoeui.ttf")
UI_BOLD = str(FONT_DIR / "segoeuib.ttf")
UI_SEMI = str(FONT_DIR / "seguisb.ttf")


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.truetype(MONO, size)


F = {
    "title": font(UI_BOLD, 27),
    "title_small": font(UI_SEMI, 17),
    "sub": font(UI, 15),
    "small": font(UI, 12),
    "tiny": font(UI, 11),
    "mono": font(MONO, 13),
    "mono_small": font(MONO, 11),
    "mono_bold": font(MONO_BOLD, 14),
    "row": font(UI_SEMI, 15),
    "row_value": font(MONO_BOLD, 14),
    "row_tier": font(UI, 10),
    "end_title": font(UI_BOLD, 66),
    "end_sub": font(UI, 21),
    "chip": font(UI_SEMI, 15),
    "badge": font(MONO_BOLD, 10),
}

CATEGORIES = [
    ("Apps", 96.2, (59, 130, 246), "Review first"),
    ("Developer", 4.1, (34, 197, 94), "Review first"),
    ("Photos", 6.3, (236, 72, 153), "Keep"),
    ("Videos", 11.8, (139, 92, 246), "Keep"),
    ("Documents", 64.7, (34, 211, 238), "Review first"),
    ("Music", 2.2, (234, 179, 8), "Keep"),
    ("System data", 58.9, (156, 163, 175), "Keep"),
    ("Caches", 9.4, (249, 115, 22), "Potential savings"),
    ("Recycle Bin", 7.6, (239, 68, 68), "Keep"),
]
TOTAL = sum(item[1] for item in CATEGORIES)
assert abs(TOTAL - 261.2) < 0.001, TOTAL

BG = (7, 11, 17)
PANEL = (13, 19, 28)
PANEL_2 = (17, 25, 36)
BORDER = (35, 49, 64)
WHITE = (227, 235, 244)
MUTED = (139, 153, 169)
FAINT = (82, 97, 112)
GREEN = (74, 222, 128)
CYAN = (34, 211, 238)
AMBER = (251, 191, 36)
RED = (248, 113, 113)


def clamp(value: float, low: float = 0.0, high: float = 1.0) -> float:
    return max(low, min(high, value))


def ease(value: float) -> float:
    value = clamp(value)
    return 1 - (1 - value) ** 3


def smooth(value: float) -> float:
    value = clamp(value)
    return value * value * (3 - 2 * value)


def rgba(color: tuple[int, int, int], alpha: float) -> tuple[int, int, int, int]:
    return (*color, int(clamp(alpha) * 255))


def text(draw: ImageDraw.ImageDraw, xy, value: str, fnt, color, anchor=None, alpha: float = 1.0):
    draw.text(xy, value, font=fnt, fill=rgba(color, alpha), anchor=anchor)


def static_background() -> Image.Image:
    image = Image.new("RGB", (W, H), BG)
    pixels = image.load()
    # Deep.win-style field: a soft blue/green wash and a faint engineering grid.
    for y in range(H):
        for x in range(W):
            nx = x / W
            ny = y / H
            blue = max(0.0, 1.0 - math.hypot(nx - 0.82, ny - 0.18) / 0.9)
            green = max(0.0, 1.0 - math.hypot(nx - 0.12, ny - 0.92) / 0.9)
            vignette = 1.0 - (abs(nx - 0.5) ** 2 + abs(ny - 0.5) ** 2) * 0.75
            r = int(7 + 7 * blue * vignette)
            g = int(11 + 15 * blue * vignette + 5 * green)
            b = int(17 + 28 * blue * vignette + 4 * green)
            pixels[x, y] = (r, min(255, g), min(255, b))
    grid = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grid)
    for x in range(0, W, 40):
        gd.line((x, 0, x, H), fill=(80, 120, 155, 13), width=1)
    for y in range(0, H, 40):
        gd.line((0, y, W, y), fill=(80, 120, 155, 13), width=1)
    image = Image.alpha_composite(image.convert("RGBA"), grid)
    return image


def radial_glow(radius: int, color: tuple[int, int, int]) -> Image.Image:
    size = radius * 2
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = glow.load()
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - radius, y - radius) / radius
            if d >= 1:
                continue
            a = int((1 - d) ** 2 * 118)
            px[x, y] = (*color, a)
    return glow


GLOW_CYAN = radial_glow(380, CYAN)
GLOW_GREEN = radial_glow(330, GREEN)
GLOW_AMBER = radial_glow(250, AMBER)
BASE = static_background()


def draw_background(t: float) -> Image.Image:
    frame = BASE.copy()
    drift = math.sin(t * 0.32) * 22
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    glow.alpha_composite(GLOW_CYAN, (int(830 + drift), int(30 + math.cos(t * 0.28) * 14)))
    glow.alpha_composite(GLOW_GREEN, (int(-170 + math.cos(t * 0.24) * 18), int(410 + drift)))
    glow.alpha_composite(GLOW_AMBER, (int(990), int(520 + math.sin(t * 0.4) * 10)))
    frame = Image.alpha_composite(frame, glow)
    sparkle = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sparkle)
    for index in range(36):
        x = (index * 149 + t * (8 + index % 5) * 3) % (W + 80) - 40
        y = (index * 83 + math.sin(t * 0.5 + index) * 22) % H
        radius = 1 if index % 4 else 2
        alpha = 22 + (index % 5) * 8
        sd.ellipse((x - radius, y - radius, x + radius, y + radius), fill=(130, 210, 230, alpha))
    return Image.alpha_composite(frame, sparkle)


def panel_shadow() -> Image.Image:
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle((73, 92, 1207, 620), radius=22, fill=(0, 0, 0, 190))
    return shadow.filter(ImageFilter.GaussianBlur(18))


SHADOW = panel_shadow()


def draw_panel(t: float) -> Image.Image:
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    x0, y0, x1, y1 = 80, 86, 1200, 614
    d.rounded_rectangle((x0, y0, x1, y1), radius=20, fill=rgba(PANEL, 1), outline=rgba(BORDER, 1), width=1)
    # title bar
    d.rounded_rectangle((x0, y0, x1, y0 + 42), radius=20, fill=rgba(PANEL_2, 1))
    d.rectangle((x0, y0 + 24, x1, y0 + 42), fill=rgba(PANEL_2, 1))
    d.line((x0, y0 + 42, x1, y0 + 42), fill=rgba(BORDER, 1), width=1)
    for index, color in enumerate(((239, 68, 68), (234, 179, 8), (34, 197, 94))):
        cx = x0 + 22 + index * 18
        d.ellipse((cx - 4, y0 + 19, cx + 4, y0 + 27), fill=rgba(color, 0.85))
    text(d, (x0 + 82, y0 + 20), "fix-storage", F["title_small"], WHITE, anchor="lm")
    text(d, (x0 + 172, y0 + 20), "— Windows x64", F["small"], MUTED, anchor="lm")
    badge = (x1 - 118, y0 + 10, x1 - 16, y0 + 32)
    d.rounded_rectangle(badge, radius=11, fill=rgba(AMBER, 0.12), outline=rgba(AMBER, 0.45), width=1)
    text(d, ((badge[0] + badge[2]) / 2, (badge[1] + badge[3]) / 2), "DEMO DATA", F["badge"], AMBER, anchor="mm")

    # header
    hx = x0 + 32
    text(d, (hx, y0 + 74), "fix-storage", F["title"], WHITE, anchor="la")
    title_width = d.textlength("fix-storage", font=F["title"])
    text(d, (hx + title_width + 14, y0 + 78), "Windows", F["title_small"], CYAN, anchor="la")
    engine_box = (x1 - 286, y0 + 66, x1 - 28, y0 + 98)
    d.rounded_rectangle(engine_box, radius=8, fill=rgba(GREEN, 0.08), outline=rgba(GREEN, 0.55), width=1)
    pulse = 0.72 + 0.18 * math.sin(t * 3.2)
    d.ellipse((engine_box[0] + 14, engine_box[1] + 13, engine_box[0] + 22, engine_box[1] + 21), fill=rgba(GREEN, pulse))
    text(d, (engine_box[0] + 30, engine_box[1] + 8), "RUST SCANNER", F["badge"], GREEN)
    text(d, (engine_box[0] + 30, engine_box[1] + 20), "Windows x64", F["small"], MUTED)
    text(d, (hx, y0 + 122), "READ-ONLY MODE — NO FILES WILL BE MODIFIED", F["mono_bold"], GREEN)

    # drive line
    text(d, (hx, y0 + 158), "C: Demo SSD", F["row"], WHITE)
    text(d, (hx + 122, y0 + 159), "NTFS  ·  261.2 GB used of 533 GB  ·  271.8 GB available", F["sub"], MUTED)

    # heatmap
    bar_x, bar_y, bar_w, bar_h = hx, y0 + 192, x1 - hx - 28, 18
    d.rounded_rectangle((bar_x, bar_y, bar_x + bar_w, bar_y + bar_h), radius=9, fill=rgba((5, 8, 12), 1), outline=rgba(BORDER, 0.8))
    reveal = ease((t - 2.2) / 4.8)
    filled = 0.0
    for name, value, color, tier in CATEGORIES:
        segment = (value / TOTAL) * bar_w * reveal
        left = bar_x + filled
        right = min(bar_x + bar_w, left + segment)
        if right > left:
            d.rectangle((left, bar_y + 2, right, bar_y + bar_h - 2), fill=rgba(color, 0.95))
        filled += segment
    if reveal > 0:
        d.rounded_rectangle((bar_x, bar_y, bar_x + bar_w * reveal, bar_y + bar_h), radius=9, outline=rgba((190, 235, 245), 0.08), width=1)

    # category rows: two columns
    row_start = y0 + 238
    row_gap = 38
    columns = (hx, x0 + 588)
    for index, (name, value, color, tier) in enumerate(CATEGORIES):
        col = 0 if index < 5 else 1
        row = index if index < 5 else index - 5
        rx = columns[col]
        ry = row_start + row * row_gap
        appear = ease((t - (3.0 + index * 0.27)) / 0.55)
        if appear <= 0:
            continue
        offset = (1 - appear) * 12
        alpha = appear
        d.rounded_rectangle((rx, ry + 3, rx + 5, ry + 24), radius=2, fill=rgba(color, alpha))
        text(d, (rx + 16 + offset, ry + 3), name, F["row"], WHITE, alpha=alpha)
        shown = value * ease((t - (3.0 + index * 0.27)) / 1.15)
        text(d, (rx + 300, ry + 3), f"{shown:4.1f} GB", F["row_value"], color, anchor="ra", alpha=alpha)
        text(d, (rx + 312, ry + 7), tier, F["row_tier"], MUTED, alpha=alpha * 0.9)

    # scanline over the content while scanning
    if 2.2 < t < 8.0:
        phase = clamp((t - 2.2) / 5.8)
        sy = int(y0 + 72 + phase * (y1 - y0 - 142))
        line = Image.new("RGBA", (x1 - x0 - 40, 18), (0, 0, 0, 0))
        ld = ImageDraw.Draw(line)
        for offset in range(18):
            a = int(28 * (1 - abs(offset - 9) / 10))
            ld.line((0, offset, line.width, offset), fill=(*CYAN, a))
        layer.alpha_composite(line, (x0 + 20, sy - 9))

    # footer: status + progress
    footer_y = y1 - 54
    complete = t >= 8.0
    status_color = GREEN if complete else CYAN
    status = "SCAN COMPLETE" if complete else "SCANNING"
    d.ellipse((hx, footer_y + 5, hx + 8, footer_y + 13), fill=rgba(status_color, 0.9))
    text(d, (hx + 18, footer_y), status, F["mono_bold"], status_color)
    if complete:
        text(d, (hx + 142, footer_y), "Rust scanner — Windows x64", F["mono"], MUTED)
    else:
        dots = "." * (1 + int(t * 3) % 3)
        text(d, (hx + 142, footer_y), f"Rust scanner — Windows x64{dots}", F["mono"], MUTED)
    progress = ease((t - 2.3) / 5.4)
    px0, px1 = hx + 430, x1 - 30
    d.rounded_rectangle((px0, footer_y + 4, px1, footer_y + 10), radius=3, fill=rgba((5, 8, 12), 1), outline=rgba(BORDER, 0.8))
    d.rounded_rectangle((px0, footer_y + 4, px0 + (px1 - px0) * progress, footer_y + 10), radius=3, fill=rgba(status_color, 0.85))
    text(d, (px1, footer_y - 2), f"{int(progress * 100):3d}%", F["mono_small"], MUTED, anchor="ra")
    text(d, (hx, y1 - 24), "TypeScript fallback ready  ·  no cleanup actions  ·  no file changes", F["mono_small"], FAINT)

    # terminal cursor blink
    if int(t * 2) % 2 == 0:
        d.rectangle((x1 - 45, y1 - 27, x1 - 37, y1 - 16), fill=rgba(GREEN, 0.75))
    return layer


def draw_end_card(t: float) -> Image.Image:
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    reveal = ease((t - 10.5) / 0.7)
    if reveal <= 0:
        return layer
    alpha = reveal
    cy = 300
    d.rectangle((0, 0, W, H), fill=(5, 8, 12, int(255 * alpha)))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    glow.alpha_composite(GLOW_GREEN, (W // 2 - 330, cy - 260))
    glow_alpha = glow.getchannel("A").point(lambda value: int(value * alpha))
    glow.putalpha(glow_alpha)
    layer = Image.alpha_composite(layer, glow)
    d = ImageDraw.Draw(layer)
    text(d, (W // 2, cy - 30), "fix-storage", F["end_title"], WHITE, anchor="mm", alpha=alpha)
    text(d, (W // 2, cy + 48), "Read-only storage analysis for Windows x64", F["end_sub"], MUTED, anchor="mm", alpha=alpha)
    chips = [("Rust-first", GREEN), ("TypeScript fallback", CYAN), ("No files modified", AMBER)]
    widths = []
    total_w = 0
    for label, color in chips:
        widths.append(d.textlength(label, font=F["chip"]) + 46)
        total_w += widths[-1] + 14
    total_w -= 14
    x = (W - total_w) / 2
    for (label, color), width in zip(chips, widths):
        d.rounded_rectangle((x, cy + 92, x + width, cy + 126), radius=17, fill=rgba(color, 0.08), outline=rgba(color, 0.45), width=1)
        text(d, (x + 23, cy + 109), label, F["chip"], color, anchor="lm", alpha=alpha)
        x += width + 14
    text(d, (W // 2, cy + 178), "Nothing is deleted, recycled, moved, renamed or modified.", F["small"], FAINT, anchor="mm", alpha=alpha)
    text(d, (W // 2, H - 54), "fix-storage-windows", F["mono_small"], FAINT, anchor="mm", alpha=alpha)
    return layer


def render_frame(t: float) -> Image.Image:
    frame = draw_background(t)
    if t <= 10.6:
        frame = Image.alpha_composite(frame, SHADOW)
        content_alpha = ease(t / 0.7)
        panel = draw_panel(t)
        if content_alpha < 1:
            alpha = panel.getchannel("A").point(lambda value: int(value * content_alpha))
            panel.putalpha(alpha)
        frame = Image.alpha_composite(frame, panel)
    else:
        frame = Image.alpha_composite(frame, draw_end_card(t))
    # gentle fade in/out
    if t < 0.5:
        black = Image.new("RGBA", (W, H), (0, 0, 0, int((1 - ease(t / 0.5)) * 255)))
        frame = Image.alpha_composite(frame, black)
    if t > 12.3:
        black = Image.new("RGBA", (W, H), (0, 0, 0, int(ease((t - 12.3) / 0.7) * 255)))
        frame = Image.alpha_composite(frame, black)
    return frame.convert("RGB")


def main() -> None:
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    STILLS.mkdir(parents=True, exist_ok=True)
    command = [
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
        "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", str(OUTPUT),
    ]
    process = subprocess.Popen(command, stdin=subprocess.PIPE)
    assert process.stdin is not None
    for index in range(FRAMES):
        t = index / FPS
        image = render_frame(t)
        if index in (0, int(FPS * 1.0), int(FPS * 3.2), int(FPS * 6.0), int(FPS * 8.5), int(FPS * 11.8)):
            image.save(STILLS / f"still-{t:05.2f}.png")
        process.stdin.write(image.tobytes())
        if index % 30 == 0:
            print(f"frame {index}/{FRAMES}", flush=True)
    process.stdin.close()
    if process.wait() != 0:
        raise SystemExit("ffmpeg failed")
    print(OUTPUT)
    print(f"{OUTPUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
