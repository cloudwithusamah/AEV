"""Regenerates the Store package logos and listing art from assets/aev-512.png.  Run: python store/make-assets.py"""
from PIL import Image
import os
root = os.path.dirname(os.path.abspath(__file__))
src = Image.open(os.path.join(root, '..', 'assets', 'aev-512.png')).convert('RGBA')
out = os.path.join(root, 'Assets'); os.makedirs(out, exist_ok=True)
lst = os.path.join(root, 'listing'); os.makedirs(lst, exist_ok=True)

def icon(px):
    return src.resize((px, px), Image.LANCZOS)

def tile(w, h, frac):
    """Transparent canvas with the icon centred at `frac` of the short side."""
    c = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    s = int(round(min(w, h) * frac)); i = icon(s)
    c.alpha_composite(i, ((w - s) // 2, (h - s) // 2))
    return c

for scale in (100, 125, 150, 200, 400):
    k = scale / 100
    tile(int(44 * k), int(44 * k), 0.82).save(os.path.join(out, f'Square44x44Logo.scale-{scale}.png'))
    tile(int(150 * k), int(150 * k), 0.56).save(os.path.join(out, f'Square150x150Logo.scale-{scale}.png'))
    tile(int(310 * k), int(150 * k), 0.56).save(os.path.join(out, f'Wide310x150Logo.scale-{scale}.png'))
    tile(int(50 * k), int(50 * k), 0.9).save(os.path.join(out, f'StoreLogo.scale-{scale}.png'))
for px in (16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 256):
    i = icon(px)
    i.save(os.path.join(out, f'Square44x44Logo.targetsize-{px}.png'))
    i.save(os.path.join(out, f'Square44x44Logo.targetsize-{px}_altform-unplated.png'))
    i.save(os.path.join(out, f'Square44x44Logo.targetsize-{px}_altform-lightunplated.png'))

def gradient(w, h):
    a = src.getpixel((70, 70)); b = src.getpixel((440, 440))
    g = Image.new('RGBA', (w, h)); px = g.load()
    for y in range(h):
        for x in range(w):
            t = (x / w + y / h) / 2
            px[x, y] = tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)
    return g

def art(w, h, frac):
    g = gradient(w, h); s = int(min(w, h) * frac)
    # the cube only: crop the middle of the icon so the rounded tile edge does not show
    cube = src.crop((96, 86, 416, 426))
    # keep only the light cube faces: the blue around them (low red) becomes transparent
    px = cube.load()
    for y in range(cube.height):
        for x in range(cube.width):
            r, gg, b, _ = px[x, y]
            px[x, y] = (r, gg, b, max(0, min(255, int((r - 70) * 255 / 60))))
    cube = cube.resize((s, int(s * 340 / 320)), Image.LANCZOS)
    g.alpha_composite(cube, ((w - cube.width) // 2, (h - cube.height) // 2))
    return g.convert('RGB')

art(1080, 1080, 0.5).save(os.path.join(lst, 'store-box-art-1080x1080.png'))
art(720, 1080, 0.55).save(os.path.join(lst, 'store-poster-720x1080.png'))
icon(300).save(os.path.join(lst, 'store-app-tile-300x300.png'))
print('done', len(os.listdir(out)), 'package assets')
