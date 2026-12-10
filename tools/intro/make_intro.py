#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Renders Maxps2's start-up video (app/resources/Intro.mp4): 8 seconds, 1280x720, 30 fps, H.264 + AAC,
# which AVFoundation on macOS 10.12 plays. Picture and sound are made here from scratch, around the app icon.
# Needs Python 3 with Pillow and numpy, and ffmpeg with libx264.
#   python3 tools/intro/make_intro.py app/resources/AppIcon.png app/resources/Intro.mp4
import math, os, random, subprocess, sys, tempfile, wave
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H, FPS, SECONDS = 1280, 720, 30, 8.0
BG = (0x10, 0x14, 0x1F)          # Matches the Midnight theme's background, so the fade into the app is seamless
GREEN = (0x8F, 0xB8, 0x4A)
FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
FONT_LIGHT = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'

def ease_out(t): t = min(1, max(0, t)); return 1 - (1 - t) ** 3
def ease_in_out(t): t = min(1, max(0, t)); return t * t * (3 - 2 * t)
def span(t, a, b): return min(1, max(0, (t - a) / (b - a)))

def render_frames(icon_path, out_dir):
    icon = Image.open(icon_path).convert('RGBA')
    bbox = icon.getbbox(); icon = icon.crop(bbox)
    glow_src = icon.resize((360, 360), Image.LANCZOS)
    glow = Image.new('RGBA', (560, 560), (0, 0, 0, 0))
    tint = Image.new('RGBA', glow_src.size, GREEN + (255,)); tint.putalpha(glow_src.split()[3])
    glow.paste(tint, (100, 100), tint); glow = glow.filter(ImageFilter.GaussianBlur(40))
    big = ImageFont.truetype(FONT, 104); small = ImageFont.truetype(FONT_LIGHT, 30)
    random.seed(7)
    dust = [(random.uniform(0, W), random.uniform(0, H), random.uniform(0.3, 1.0), random.uniform(8, 40)) for _ in range(140)]
    title = 'MAXPS2'
    for f in range(int(SECONDS * FPS)):
        t = f / FPS
        img = Image.new('RGB', (W, H), BG)
        # Background: a soft vignette of camo green that breathes in, plus drifting dust.
        bgl = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(bgl)
        r = 520 + 40 * math.sin(t * 1.3)
        a = int(70 * ease_out(span(t, 0.2, 2.0)) * (1 - span(t, 6.6, 7.8)))
        d.ellipse((W / 2 - r, H / 2 - r * 0.7, W / 2 + r, H / 2 + r * 0.7), fill=GREEN + (a,))
        bgl = bgl.filter(ImageFilter.GaussianBlur(120))
        img.paste(bgl, (0, 0), bgl)
        d = ImageDraw.Draw(img, 'RGBA')
        fade_all = 1 - span(t, 6.8, 7.9)
        for (x, y, b, sp) in dust:
            yy = (y - t * sp) % H; xx = (x + 12 * math.sin(t + y)) % W
            al = int(150 * b * ease_out(span(t, 0.3, 1.5)) * fade_all)
            d.ellipse((xx - 1.5 * b, yy - 1.5 * b, xx + 1.5 * b, yy + 1.5 * b), fill=(220, 235, 200, al))
        # Light streak sweeping across at the start.
        sx = -400 + (W + 800) * ease_in_out(span(t, 0.0, 1.2))
        if t < 1.3:
            streak = Image.new('RGBA', (W, H), (0, 0, 0, 0)); sd = ImageDraw.Draw(streak)
            sd.rectangle((sx - 260, H / 2 - 2, sx + 260, H / 2 + 2), fill=(230, 255, 200, 200))
            streak = streak.filter(ImageFilter.GaussianBlur(6))
            img.paste(streak, (0, 0), streak)
        # Icon: grows in, then rises to make room for the name.
        appear = ease_out(span(t, 0.6, 2.0))
        rise = ease_in_out(span(t, 2.3, 3.3))
        size = int(250 + 110 * appear - 60 * rise)
        cx, cy = W / 2, H / 2 - 120 * rise
        if appear > 0:
            pulse = 0.75 + 0.25 * math.sin(t * 3.0)
            g = glow.resize((int(560 * size / 360), int(560 * size / 360)), Image.LANCZOS)
            ga = g.split()[3].point(lambda v: int(v * appear * pulse * fade_all))
            g.putalpha(ga)
            img.paste(g, (int(cx - g.width / 2), int(cy - g.height / 2)), g)
            ic = icon.resize((size, size), Image.LANCZOS)
            ica = ic.split()[3].point(lambda v: int(v * appear * fade_all)); ic.putalpha(ica)
            img.paste(ic, (int(cx - size / 2), int(cy - size / 2)), ic)
        # Name: letters arrive one by one.
        if t > 2.6:
            widths = [big.getbbox(ch)[2] for ch in title]
            total = sum(widths) + 14 * (len(title) - 1)
            x = W / 2 - total / 2; base_y = H / 2 + 120
            for i, ch in enumerate(title):
                p = ease_out(span(t, 2.7 + i * 0.12, 3.3 + i * 0.12))
                al = int(255 * p * fade_all)
                d.text((x, base_y + 40 * (1 - p)), ch, font=big, fill=(255, 255, 255, al))
                x += widths[i] + 14
            # Underline grows from the middle.
            u = ease_out(span(t, 3.4, 4.2)) * fade_all
            half = total / 2 * u
            d.rectangle((W / 2 - half, base_y + 128, W / 2 + half, base_y + 133), fill=GREEN + (int(255 * u),))
            sub = 'PlayStation 2  ·  PSP'
            sa = int(220 * ease_out(span(t, 4.0, 5.0)) * fade_all)
            sw = small.getbbox(sub)[2]
            d.text((W / 2 - sw / 2, base_y + 150), sub, font=small, fill=(200, 215, 190, sa))
            # A shine that runs over the name once.
            sh = span(t, 4.6, 5.6)
            if 0 < sh < 1:
                shine = Image.new('RGBA', (W, H), (0, 0, 0, 0)); s2 = ImageDraw.Draw(shine)
                px = W / 2 - total / 2 - 100 + (total + 200) * sh
                s2.polygon([(px, base_y), (px + 40, base_y), (px - 10, base_y + 125), (px - 50, base_y + 125)],
                           fill=(255, 255, 255, 110))
                shine = shine.filter(ImageFilter.GaussianBlur(8))
                img.paste(shine, (0, 0), shine)
        img.save(os.path.join(out_dir, 'f%04d.png' % f))

def render_sound(path):
    rate = 44100; n = int(SECONDS * rate); t = np.arange(n) / rate
    out = np.zeros((n, 2))
    def add(start, sig, pan=0.0):
        s = int(start * rate); e = min(n, s + len(sig))
        out[s:e, 0] += sig[:e - s] * (1 - pan) ; out[s:e, 1] += sig[:e - s] * (1 + pan)
    rng = np.random.default_rng(3)
    # Whoosh with the light streak: filtered noise that swells and pans left to right.
    L = int(1.3 * rate); noise = rng.standard_normal(L)
    k = np.exp(-np.linspace(0, 6, 400)); noise = np.convolve(noise, k / k.sum(), 'same')
    env = np.sin(np.linspace(0, math.pi, L)) ** 2
    for i, pan in enumerate(np.linspace(-0.8, 0.8, 4)):
        seg = slice(i * L // 4, (i + 1) * L // 4)
        sig = np.zeros(L); sig[seg] = (noise * env)[seg]
        add(0.0, sig * 0.5, pan)
    # Soft low hit when the icon arrives.
    L = int(2.5 * rate); tt = np.arange(L) / rate
    add(0.6, 0.55 * np.sin(2 * math.pi * (55 + 30 * np.exp(-tt * 6)) * tt) * np.exp(-tt * 2.2))
    # Warm chord as the name appears (E major add9, gentle bell tones).
    def bell(freq, length, gain):
        L = int(length * rate); tt = np.arange(L) / rate
        a = np.minimum(1, tt / 0.02)
        return gain * a * np.exp(-2.4 * tt / length) * (np.sin(2 * math.pi * freq * tt) + 0.3 * np.sin(4 * math.pi * freq * tt))
    for i, fr in enumerate([164.81, 246.94, 329.63, 415.30, 369.99, 493.88]):
        add(2.7 + i * 0.12, bell(fr, 4.2 - i * 0.12, 0.16), pan=(i - 2.5) * 0.12)
    # Sparkle with the shine.
    for i, fr in enumerate([1318.5, 1661.2, 1975.5, 2637.0]):
        add(4.6 + i * 0.09, bell(fr, 0.9, 0.05), pan=-0.5 + i * 0.33)
    fade = np.ones(n); fe = int(6.6 * rate); fade[fe:] = np.linspace(1, 0, n - fe) ** 2
    out *= fade[:, None]
    out *= 0.5 / max(1e-6, np.abs(out).max())  # Peak at -6 dB: present, not loud
    pcm = (out * 32767).astype('<i2')
    with wave.open(path, 'wb') as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate); w.writeframes(pcm.tobytes())

def main():
    icon, out = sys.argv[1], sys.argv[2]
    with tempfile.TemporaryDirectory() as tmp:
        render_frames(icon, tmp)
        render_sound(os.path.join(tmp, 'sound.wav'))
        subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-framerate', str(FPS), '-i', os.path.join(tmp, 'f%04d.png'),
                        '-i', os.path.join(tmp, 'sound.wav'), '-c:v', 'libx264', '-profile:v', 'main', '-pix_fmt', 'yuv420p',
                        '-crf', '22', '-preset', 'slow', '-c:a', 'aac', '-b:a', '160k', '-movflags', '+faststart',
                        '-shortest', out], check=True)

if __name__ == '__main__':
    main()
