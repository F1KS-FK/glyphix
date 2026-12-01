import sys, os
from PIL import Image, ImageDraw, ImageFont
d0 = sys.argv[1]; outp = sys.argv[2]
F = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
font = ImageFont.truetype(F, 18)
tiles = ['edrawmind','anime','anime2','spacedesk','firefox','pionex','calculator','pulse','gemini']
tb = sorted(f[:-4] for f in os.listdir(f'{d0}/taskbar'))
T, G = 220, 18
cols = 5
rows = (len(tiles) + cols - 1) // cols
W = cols * (T + G) + G
H = 50 + rows * (T + G) + 60 + 170 + 70
img = Image.new('RGB', (W, H), (8, 14, 32)); d = ImageDraw.Draw(img)
d.text((G, 14), 'START11 — плитки 512x512 со скруглением', fill=(170, 200, 255), font=font)
for i, n in enumerate(tiles):
    t = Image.open(f'{d0}/start11/{n}.png').resize((T, T), Image.LANCZOS)
    x = G + (i % cols) * (T + G); y = 50 + (i // cols) * (T + G)
    img.paste(t, (x, y), t)
y0 = 50 + rows * (T + G) + 20
d.text((G, y0), 'ПАНЕЛЬ ЗАДАЧ — прозрачные, крупно (96 px) и в реальном размере (32 px)', fill=(170, 200, 255), font=font)
S = 96; per = (W - G) // (S + 8)
for i, n in enumerate(tb):
    t = Image.open(f'{d0}/taskbar/{n}.png').resize((S, S), Image.LANCZOS)
    img.paste(t, (G + (i % per) * (S + 8), y0 + 34 + (i // per) * (S + 4)), t)
yb = H - 62
d.rounded_rectangle((G, yb, G + len(tb) * 46 + 16, yb + 48), 6, fill=(13, 27, 58))
for i, n in enumerate(tb):
    t = Image.open(f'{d0}/taskbar/{n}.png').resize((32, 32), Image.LANCZOS)
    img.paste(t, (G + 12 + i * 46, yb + 8), t)
img.save(outp)
