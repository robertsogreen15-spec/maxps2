#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Draws Maxps2's own app icon (no third-party logos): a rounded tile with an original green camo
# pattern and the MAXPS2 wordmark. Usage: python3 tools/intro/make_icon.py app/resources/AppIcon.png
import random, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1024
rnd = random.Random(2026)
camo = Image.new('RGB', (S, S), (86, 104, 62))
greens = [(52, 74, 40), (122, 140, 84), (164, 150, 104), (34, 46, 30)]
for col in greens:
    layer = Image.new('L', (S, S), 0)
    d = ImageDraw.Draw(layer)
    for _ in range(26):
        x, y = rnd.randrange(-100, S), rnd.randrange(-100, S)
        for _ in range(rnd.randrange(3, 7)):
            r = rnd.randrange(40, 120)
            d.ellipse([x - r, y - r * 0.7, x + r, y + r * 0.7], fill=255)
            x += rnd.randrange(-90, 90); y += rnd.randrange(-60, 60)
    layer = layer.filter(ImageFilter.GaussianBlur(10)).point(lambda v: 255 if v > 128 else 0)
    camo.paste(col, (0, 0), layer)

tile = Image.new('RGBA', (S, S), (0, 0, 0, 0))
inset, radius = 92, 190
mask = Image.new('L', (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([inset, inset, S - inset, S - inset], radius, fill=255)
shadow = mask.filter(ImageFilter.GaussianBlur(24))
tile.paste((0, 0, 0, 110), (0, 18), shadow)
tile.paste(camo, (0, 0), mask)

over = Image.new('RGBA', (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(over)
d.rectangle([inset, 600, S - inset, 800], fill=(10, 14, 22, 215))
font = ImageFont.truetype('/usr/share/fonts/opentype/inter/InterDisplay-Bold.otf', 150)
sub = ImageFont.truetype('/usr/share/fonts/opentype/inter/InterDisplay-Bold.otf', 54)
d.text((S / 2, 690), 'MAXPS2', font=font, fill=(255, 255, 255, 255), anchor='mm')
d.text((S / 2, 770), 'PS2  ·  PSP', font=sub, fill=(120, 200, 255, 255), anchor='mm')
# Big play triangle on the camo.
cx, cy = S / 2, 360
d.polygon([(cx - 95, cy - 130), (cx - 95, cy + 130), (cx + 140, cy)], fill=(255, 255, 255, 235))
clip = Image.new('RGBA', (S, S), (0, 0, 0, 0))
clip.paste(over, (0, 0), mask)
tile = Image.alpha_composite(tile, clip)
# Thin light rim.
rim = Image.new('RGBA', (S, S), (0, 0, 0, 0))
ImageDraw.Draw(rim).rounded_rectangle([inset, inset, S - inset, S - inset], radius, outline=(255, 255, 255, 90), width=6)
tile = Image.alpha_composite(tile, rim)
tile.save(sys.argv[1])
