"""1_hero.jpg - GLYPHIX 3.0 hero: orbiting icons/tiles of many styles around the app logo."""
from common import *

cx, cy = 1385, 540
TILT = math.radians(-13)

def orbit_pos(a, b, th):
    x, y = a * math.cos(th), b * math.sin(th)
    xr = x * math.cos(TILT) - y * math.sin(TILT)
    yr = x * math.sin(TILT) + y * math.cos(TILT)
    return cx + xr, cy + yr, math.sin(th)       # z>0 = front

# (variant, app) for the outer tile ring and the inner icon ring
OUTER = [('neon-synthwave', 'steam'), ('shadow-violet', 'discord'), ('glow-azure', 'telegram'), ('metal-gold', 'spotify'),
         ('system-blue', 'obs'), ('holo-holo', 'chrome'), ('mono-white', 'vscode'), ('pixel-blue', 'twitch'),
         ('sticker-sticker', 'minecraft'), ('glow-pink', 'discord')]
INNER = []
FAR = [('shadow-red', 'cs2'), ('glow-orange', 'yandexmusic'), ('neon-toxic', 'valorant'), ('mono-ice', 'epicgames'), ('brand-glow', 'obs'),
       ('shadow-gold', 'battlenet'), ('glass-blue', 'youtube'), ('pixel-gameboy', 'roblox'), ('neon-sunset', 'twitch'), ('glow-white', 'steam'),
       ('metal-rose', 'discord'), ('shadow-green', 'telegram'), ('glow-violet', 'chrome'), ('glow-azure', 'spotify')]

canvas = background(glows=[(cx, cy, 900, 520, (60, 50, 190), 0.55), (cx + 250, cy - 120, 560, 380, (30, 90, 230), 0.35),
                           (250, 1000, 700, 360, (70, 40, 170), 0.30)], seed=11, stars=1100)

# ---- floor reflection glow + orbit guide rings
def ring_layer(a, b, width, bright):
    ss = 2
    L = Image.new('RGBA', (W * ss, H * ss), (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    n = 720
    pts = [orbit_pos(a, b, 2 * math.pi * i / n) for i in range(n + 1)]
    for i in range(n):
        x0, y0, z0 = pts[i]; x1, y1, z1 = pts[i + 1]
        z = (z0 + z1) / 2
        al = int(bright * (0.25 + 0.75 * (z + 1) / 2))
        col = (185, 175, 255, al)
        d.line([(x0 * ss, y0 * ss), (x1 * ss, y1 * ss)], fill=col, width=int(width * ss))
    return L.resize((W, H), Image.LANCZOS)

for a, b, wd, br in ((470, 205, 3, 250), (262, 98, 3, 220), (590, 300, 2, 80)):
    rl = ring_layer(a, b, wd, br)
    gl = rl.filter(ImageFilter.GaussianBlur(7))
    canvas.alpha_composite(gl); canvas.alpha_composite(gl); canvas.alpha_composite(rl)

# floor halo under the logo
glow_rect(canvas, cx - 360, cy + 190, 720, 70, 35, (110, 90, 255), 0.35, 40)

def far_items():
    rr = random.Random(5)
    spots = [(930, 150), (1120, 120), (1290, 170), (1560, 120), (1760, 190), (1440, 70), (1840, 760), (1180, 1010), (1500, 960), (1280, 960), (1100, 960), (880, 905), (1010, 300), (1640, 300)]
    for (vid, app), (x, y) in zip(FAR, spots):
        size = rr.choice([54, 62, 70, 78])
        im = fit(icon(vid, app), size)
        arr = np.asarray(im).astype(np.float32); arr[..., :3] *= 0.7
        im = Image.fromarray(arr.astype(np.uint8), 'RGBA').filter(ImageFilter.GaussianBlur(0.9))
        glow_alpha(canvas, im, (x, y), avg_color(icon(vid, app)), 0.35, 12)
        paste(canvas, im, (x, y))

def make_item(kind, vid, app, size, z):
    f = (z + 1) / 2                                   # 0 back .. 1 front
    if kind == 'tile':
        im = rtile(vid, app, size)
        bl = 0.0
        col = avg_color(tile(vid, app))
    else:
        im = fit(icon(vid, app), size)
        col = avg_color(icon(vid, app))
    dim = 0.62 + 0.38 * f ** 0.8
    arr = np.asarray(im).astype(np.float32)
    arr[..., :3] *= dim
    im = Image.fromarray(arr.astype(np.uint8), 'RGBA')
    blur = max(0.0, (0.4 - f) * 2.4)
    if blur > 0.3: im = im.filter(ImageFilter.GaussianBlur(blur))
    return im, col, f

def place(canvas, im, col, f, x, y, kind):
    x0, y0 = int(x - im.width / 2), int(y - im.height / 2)
    op = (0.28 + 0.42 * f) * (1.0 if kind == 'tile' else 0.8)
    glow_alpha(canvas, im, (x0, y0), col, op, im.width * 0.16)
    if kind == 'tile':
        drop_shadow(canvas, x0 + im.width // 12, y0 + im.height // 12, int(im.width * .84), int(im.height * .84), int(im.width * .14), blur=im.width * .1, dy=im.width * .08, opacity=0.5 * f + 0.2)
    paste(canvas, im, (x0, y0))

far_items()
items = []
for i, (vid, app) in enumerate(OUTER):
    th = 2 * math.pi * i / len(OUTER) + math.radians(70)
    x, y, z = orbit_pos(470, 205, th)
    items.append((z, 'tile', vid, app, 112 + 78 * (z + 1) / 2, x, y))
for i, (vid, app) in enumerate(INNER):
    th = 2 * math.pi * i / len(INNER) + math.radians(54)
    x, y, z = orbit_pos(262, 98, th)
    items.append((z, 'icon', vid, app, int(78 + 52 * (z + 1) / 2), x, y))
items.sort(key=lambda t: t[0])

# ---- logo (centre)
LOGO = 280
lg = logo('tile', LOGO)
back = [t for t in items if t[0] < 0.05]; front = [t for t in items if t[0] >= 0.05]
for z, kind, vid, app, size, x, y in back:
    im, col, f = make_item(kind, vid, app, int(size), z); place(canvas, im, col, f, x, y, kind)

glow_rect(canvas, cx - LOGO // 2, cy - LOGO // 2, LOGO, LOGO, 70, (120, 90, 255), 0.9, 60, spread=8)
glow_rect(canvas, cx - LOGO // 2, cy - LOGO // 2, LOGO, LOGO, 70, (60, 140, 255), 0.5, 110, spread=26)
drop_shadow(canvas, cx - LOGO // 2, cy - LOGO // 2, LOGO, LOGO, 70, blur=30, dy=24, opacity=0.6)
paste(canvas, lg, (cx - LOGO // 2, cy - LOGO // 2))

for z, kind, vid, app, size, x, y in front:
    im, col, f = make_item(kind, vid, app, int(size), z); place(canvas, im, col, f, x, y, kind)

# ---- foreground bokeh (out of focus tiles) for depth
for vid, app, size, x, y, op in (('neon-synthwave', 'discord', 250, 1840, 930, .55), ('glow-azure', 'steam', 200, 1560, 1040, .45), ('shadow-violet', 'telegram', 170, 1860, 120, .35)):
    t = rtile(vid, app, size).filter(ImageFilter.GaussianBlur(9))
    t.putalpha(t.getchannel('A').point(lambda v: int(v * op)))
    glow_alpha(canvas, t, (x - size // 2, y - size // 2), avg_color(tile(vid, app)), .5, 30)
    paste(canvas, t, (x - size // 2, y - size // 2))

# ---- typography (left)
X = 118
chip(canvas, X, 246, 'НОВАЯ ВЕРСИЯ', 21, 'Bold', color=(215, 208, 255), fill=(52, 40, 130), border=(150, 130, 255), padx=22, dot=(150, 125, 255))
text(canvas, (X - 5, 440), 'GLYPHIX', 'Black', 148, WHITE, grad=((255, 255, 255), (186, 196, 255), True), glow=((110, 100, 255), 26, 0.55), shadow=(0, 8, 14, .5))
wz = text(canvas, (X - 5, 590), '3.0', 'Black', 148, WHITE, grad=((170, 140, 255), (84, 168, 255), False), glow=((110, 100, 255), 30, 0.9))
chip(canvas, X + int(wz) + 36, 520, 'by F1KS', 28, 'ExtraBold', color=WHITE, fill=(24, 32, 78), border=(150, 160, 255), padx=26)
text(canvas, (X, 690), 'Иконки и плитки Start11', 'SemiBold', 44, (232, 236, 255), shadow=(0, 3, 8, .6))
text(canvas, (X, 748), 'в один клик', 'ExtraBold', 44, WHITE, grad=((170, 140, 255), (84, 168, 255), False), glow=((110, 100, 255), 12, 0.6))
cx_ = X
for lab in ('Бесплатно', 'Windows 10/11'):
    cx_ += chip(canvas, cx_, 840, lab, 24, 'SemiBold') + 14

finish(canvas, '1_hero.jpg')
