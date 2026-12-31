"""Rebuild the ClipVault icon set with `python tools/icons.py` (Pillow)."""

import json
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

APP = Path(__file__).resolve().parents[1] / 'apps' / 'clipvault'


def tile(size):
    # Tilt the light toward the top left, from azure through electric blue to ink.
    gradient = Image.linear_gradient('L').resize((size, size))
    light = Image.blend(gradient, gradient.transpose(Image.Transpose.TRANSPOSE), 0.32)
    colors = [(16, 158, 255), (22, 101, 255), (48, 45, 230)]
    palette = []
    for i in range(256):
        start, end = colors[:2] if i < 128 else colors[1:]
        t = (i % 128) / 127
        palette.extend(round(a + (b - a) * t) for a, b in zip(start, end))
    light.putpalette(palette)
    return light.convert('RGB')


def squircle(size):
    mask = Image.new('L', (size, size))
    draw = ImageDraw.Draw(mask)
    radius = size / 2
    for y in range(size):
        dy = abs((y + 0.5) / radius - 1)
        inset = round(radius * (1 - (1 - dy ** 4.6) ** (1 / 4.6)))
        draw.line((inset, y, size - 1 - inset, y), fill=255)
    return mask


def sheets(size, scale):
    # Work on a 100-unit artboard, with room to shrink into the PWA safe circle.
    mask = Image.new('L', (size, size))
    draw = ImageDraw.Draw(mask)
    unit = size * scale / 100

    def pos(v):
        return round(size / 2 + (v - 50) * unit)

    def sheet(lo, hi, radius, fill):
        draw.rounded_rectangle((pos(lo), pos(lo), pos(hi)-1, pos(hi)-1),
                               radius=round(radius * unit), fill=fill)

    sheet(17, 64, 12, 255)
    sheet(29, 91, 16, 0)
    sheet(35, 82, 10, 255)

    # A continuous paperclip, cut through the front sheet at 45 degrees.
    path = []

    def point(x, y):
        path.append((pos(58.5 + (x + y) / math.sqrt(2)),
                     pos(58.5 + (y - x) / math.sqrt(2))))

    def bend(x, y, r, start, sweep=-180):
        for i in range(91):
            a = math.radians(start + sweep * i / 90)
            point(x + r * math.cos(a), y + r * math.sin(a))

    # Trace both sides as one polygon so even the largest export has smooth bends.
    half = 2.2
    bend(6, 0, 10 + half, 90)
    bend(-8, -3.8, 6.2 + half, -90)
    bend(6, 2.4, half, 90)
    bend(-8, -3.8, 6.2 - half, 90, 180)
    bend(6, 0, 10 - half, -90, 180)
    bend(-8, 10, half, -90)
    draw.polygon(path, fill=0)
    return mask


def render(size, style='rounded'):
    edge = round(size * 824 / 1024) if style == 'macos' else size
    high = max(1024, edge * 3)
    scale = 0.9 if style == 'maskable' else 1
    art = tile(edge)
    art.paste('white', mask=sheets(high, scale).resize(art.size, Image.Resampling.LANCZOS))
    if style in ('ios', 'maskable'):
        return art  # System applies its own mask; no alpha channel allowed on iOS.
    alpha = squircle(high).resize(art.size, Image.Resampling.LANCZOS)
    art.putalpha(alpha)
    if style != 'macos':
        return art
    inset = (size - edge) // 2
    canvas = Image.new('RGBA', (size, size))
    canvas.paste((0, 0, 0, 56), (inset, inset + round(size * 0.013)), alpha)
    canvas = canvas.filter(ImageFilter.GaussianBlur(size * 0.018))
    canvas.alpha_composite(art, (inset, inset))
    return canvas


def main():
    (APP / 'assets').mkdir(exist_ok=True)
    render(256).save(APP / 'assets/mark.png')
    res = APP / 'android/app/src/main/res'
    for density, size in zip(('m', 'h', 'xh', 'xxh', 'xxxh'), (48, 72, 96, 144, 192)):
        render(size).save(res / f'mipmap-{density}dpi/ic_launcher.png')

    for platform in ('ios', 'macos'):
        catalog = APP / platform / 'Runner/Assets.xcassets/AppIcon.appiconset'
        entries = json.loads((catalog / 'Contents.json').read_text())['images']
        sizes = {e['filename']: round(float(e['size'].split('x')[0]) * int(e['scale'][:-1]))
                 for e in entries}
        for name, size in sizes.items():
            render(size, platform).save(catalog / name)

    sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
    render(256).save(APP / 'windows/runner/resources/app_icon.ico',
                     sizes=[(s, s) for s in sizes])
    render(32).save(APP / 'web/favicon.png')
    for size in (192, 512):
        render(size).save(APP / f'web/icons/Icon-{size}.png')
        render(size, 'maskable').save(APP / f'web/icons/Icon-maskable-{size}.png')


if __name__ == '__main__':
    main()
