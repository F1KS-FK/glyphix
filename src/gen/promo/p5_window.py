"""5_window.jpg - the Glyphix 3.0 window on a blurred dark wallpaper. Renders the mock via window_mock.py first."""
import subprocess, os
from common import *

MOCK_SC = 0.82
tmp = '/tmp/glyphix_window_sc.png'
env = dict(os.environ, K='2', SC=str(MOCK_SC))
subprocess.run([sys.executable, HERE + '/window_mock.py', tmp], check=True, env=env)
win = Image.open(tmp).convert('RGBA')
subprocess.run([sys.executable, HERE + '/window_mock.py', '/tmp/glyphix3_mock.png'], check=True)   # keep the fixed 1:1 mock current

# ---- wallpaper: dark violet "gate" scene, then blurred
wp = background(glows=[(1250, 420, 900, 520, (95, 70, 235), 0.85), (300, 760, 800, 480, (30, 110, 240), 0.6), (1700, 950, 700, 300, (150, 60, 220), 0.5)],
                seed=51, stars=1400, vignette=0.35)
g = Image.new('RGBA', (W, H), (0, 0, 0, 0)); gd = ImageDraw.Draw(g)
for r, a in ((560, 120), (470, 90), (380, 70)):          # portal rings
    gd.ellipse([1180 - r, 470 - int(r * .62), 1180 + r, 470 + int(r * .62)], outline=(170, 150, 255, a), width=10)
for i in range(7):                                       # light shafts
    x = 300 + i * 260
    gd.polygon([(x, 0), (x + 40, 0), (x + 420, H), (x + 240, H)], fill=(150, 130, 255, 16))
g = g.filter(ImageFilter.GaussianBlur(5))
wp.alpha_composite(g)
wp = wp.filter(ImageFilter.GaussianBlur(14))
arr = np.asarray(wp).astype(np.float32); arr[..., :3] *= 0.78
canvas = Image.fromarray(arr.astype(np.uint8), 'RGBA')

# ---- caption
text(canvas, (60, 112), 'Стили, цвета, избранное', 'Bold', 44, WHITE, shadow=(0, 4, 10, .6))
w = text_width('Стили, цвета, избранное ', 'Bold', 44)
text(canvas, (60 + w, 112), 'и выбор по каждому приложению', 'Bold', 44, WHITE, grad=((190, 165, 255), (110, 175, 255), False), glow=((110, 100, 255), 10, .5), shadow=(0, 4, 10, .6))
brand_lockup(canvas)

# ---- window with soft shadow + violet rim
wx, wy = (W - win.width) // 2, 150
R = 12
glow_rect(canvas, wx, wy + 30, win.width, win.height, R, (110, 90, 255), 0.40, 70, spread=6)
drop_shadow(canvas, wx, wy, win.width, win.height, R, blur=46, dy=40, opacity=.75)
win = rounded(win, R)
paste(canvas, win, (wx, wy))
bm = Image.new('L', (win.width * 2, win.height * 2), 0)
ImageDraw.Draw(bm).rounded_rectangle([0, 0, win.width * 2 - 1, win.height * 2 - 1], radius=R * 2, outline=255, width=2)
bm = bm.resize(win.size, Image.LANCZOS).point(lambda v: int(v * .55))
bb = Image.new('RGBA', win.size, (150, 140, 255, 0)); bb.putalpha(bm)
paste(canvas, bb, (wx, wy))
finish(canvas, '5_window.jpg')
