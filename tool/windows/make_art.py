#!/usr/bin/env python3
"""Bilder für den Windows-Installer (Inno Setup) und das saubere Windows-App-Symbol erzeugen.

Aufruf (im Projektordner):  python3 tool/windows/make_art.py
Ergebnis: tool/windows/art/wizard-*.bmp, tool/windows/art/small-*.bmp, assets/brand/icon-rounded.png
Die BMPs sind eingecheckt – neu erzeugen nur, wenn sich Logo oder Farben ändern.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
BRAND = ROOT / 'assets' / 'brand'
FONTS = ROOT / 'assets' / 'fonts'
OUT = ROOT / 'tool' / 'windows' / 'art'

NAVY_TOP = (27, 45, 71)
NAVY_BOTTOM = (10, 20, 35)
GOLD = (201, 151, 66)
CREAM = (253, 251, 246)

# Inno Setup 6, WizardStyle=modern: Größen je Bildschirm-Skalierung (100 % … 250 %)
WIZARD = [(164, 314), (192, 386), (246, 459), (273, 556), (328, 604), (355, 700), (410, 797)]
SMALL = [(55, 55), (64, 68), (83, 80), (92, 97), (110, 106), (119, 123), (138, 140)]


def fit(img: Image.Image, width: int) -> Image.Image:
    img = img.crop(img.getbbox())
    h = round(img.height * width / img.width)
    return img.resize((width, h), Image.LANCZOS)


def wizard(w: int, h: int) -> Image.Image:
    # Verlauf Navy oben → dunkler unten
    bg = Image.new('RGB', (w, h))
    px = bg.load()
    for y in range(h):
        t = y / (h - 1)
        c = tuple(round(a + (b - a) * t) for a, b in zip(NAVY_TOP, NAVY_BOTTOM))
        for x in range(w):
            px[x, y] = c
    # weicher goldener Schein hinter dem Pferd
    glow = Image.new('L', (w, h), 0)
    d = ImageDraw.Draw(glow)
    cx, cy, r = w * 0.5, h * 0.36, w * 0.62
    d.ellipse((cx - r, cy - r * 0.7, cx + r, cy + r * 0.7), fill=46)
    glow = glow.filter(ImageFilter.GaussianBlur(w * 0.18))
    bg = Image.composite(Image.new('RGB', (w, h), GOLD), bg, glow)

    canvas = bg.convert('RGBA')
    horse = fit(Image.open(BRAND / 'mark-light.png').convert('RGBA'), round(w * 0.94))
    canvas.alpha_composite(horse, (round((w - horse.width) / 2), round(h * 0.36 - horse.height / 2)))
    word = fit(Image.open(BRAND / 'wordmark-light.png').convert('RGBA'), round(w * 0.84))
    canvas.alpha_composite(word, (round((w - word.width) / 2), round(h * 0.60)))

    # feine Goldlinie + Adresse unten
    d = ImageDraw.Draw(canvas)
    ly = round(h * 0.885)
    d.line((w * 0.36, ly, w * 0.64, ly), fill=GOLD + (200,), width=max(1, round(w / 164)))
    font = ImageFont.truetype(str(FONTS / 'Manrope-600.ttf'), max(9, round(w * 0.068)))
    text = 'angaro.io'
    tw = d.textlength(text, font=font)
    d.text(((w - tw) / 2, ly + h * 0.02), text, font=font, fill=(214, 200, 170, 255))
    return canvas.convert('RGB')


def small(w: int, h: int) -> Image.Image:
    # rechts oben auf den weißen Seiten: das „A“ auf Weiß
    icon = Image.open(BRAND / 'app-icon-1024.png').convert('RGB')
    a = icon.crop((200, 240, 820, 740))  # nur das Zeichen, ohne Rand
    side = round(min(w, h) * 0.92)
    a = a.resize((side, round(side * a.height / a.width)), Image.LANCZOS)
    out = Image.new('RGB', (w, h), (255, 255, 255))
    # Hintergrund des Symbols (Creme) in Weiß überführen
    mask = Image.eval(a.convert('L'), lambda v: 255 if v < 238 else 0).filter(ImageFilter.GaussianBlur(0.6))
    out.paste(a, ((w - a.width) // 2, (h - a.height) // 2), mask)
    return out


def rounded_icon() -> Image.Image:
    # sauberes Windows-Symbol (das alte hatte Streifen am Rand)
    size, pad, radius = 1024, 100, 190
    icon = Image.open(BRAND / 'app-icon-1024.png').convert('RGB').resize((size - 2 * pad,) * 2, Image.LANCZOS)
    mask = Image.new('L', icon.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, icon.width - 1, icon.height - 1), radius=radius, fill=255)
    out = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    out.paste(icon, (pad, pad), mask)
    return out


if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    for w, h in WIZARD:
        wizard(w, h).save(OUT / f'wizard-{w}x{h}.bmp')
    for w, h in SMALL:
        small(w, h).save(OUT / f'small-{w}x{h}.bmp')
    rounded_icon().save(BRAND / 'icon-rounded.png')
    print('ok:', len(WIZARD) + len(SMALL), 'Bilder +', 'icon-rounded.png')
