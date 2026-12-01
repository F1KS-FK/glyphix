"""Shared helpers for the Glyphix 3.0 promo images (1920x1080).
Run any promo script with /home/claude-chat/sandbox/c109/venv/bin/python."""
import json, os, sys, io, math, random
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
C109 = os.path.abspath(os.path.join(HERE, '..', '..'))
REPO = C109 + '/publish'
OUT = '/tmp/c109_promo'
sys.path.insert(0, C109 + '/gen')
import variants as V  # noqa: E402

W, H = 1920, 1080
NAVY0, NAVY1 = (7, 11, 26), (14, 21, 48)
VIOLET, BLUE = (124, 92, 255), (61, 139, 255)
WHITE = (255, 255, 255)
MUTED = (150, 160, 205)

# ------------------------------------------------------------------ fonts
FD = '/usr/share/fonts/opentype/montserrat/Montserrat-%s.otf'
SYMFONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
SYMFONT_R = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
SYMS = set('★☆✓▾→‹›⋯❐✕✦◆')
_fc = {}

def font(weight, size, sym=False):
    key = (weight, size, sym)
    if key not in _fc:
        if sym:
            _fc[key] = ImageFont.truetype(SYMFONT if weight in ('Black', 'ExtraBold', 'Bold', 'SemiBold') else SYMFONT_R, int(round(size * 0.92)))
        else:
            _fc[key] = ImageFont.truetype(FD % weight, int(round(size)))
    return _fc[key]

def runs(s, weight, size):
    out, cur, cs = [], '', None
    for ch in s:
        sy = ch in SYMS
        if cs is None or sy == cs:
            cur += ch
        else:
            out.append((cur, font(weight, size, cs))); cur = ch
        cs = sy
    if cur: out.append((cur, font(weight, size, cs)))
    return out

def text_width(s, weight, size, tracking=0):
    return sum(f.getlength(r) for r, f in runs(s, weight, size)) + tracking * max(0, len(s) - 1)

def text_mask(s, weight, size, tracking=0, pad=0):
    """returns (L mask, ox, oy) where the origin (left, baseline-top by ascender) = (ox, oy) inside the mask"""
    w = int(text_width(s, weight, size, tracking)) + 2 * pad + 8
    asc, desc = font(weight, size).getmetrics()
    h = asc + desc + 2 * pad + 4
    m = Image.new('L', (w, h), 0)
    d = ImageDraw.Draw(m)
    x = pad
    for r, f in runs(s, weight, size):
        if tracking:
            for ch in r:
                d.text((x, pad + asc), ch, font=f, fill=255, anchor='ls'); x += f.getlength(ch) + tracking
        else:
            d.text((x, pad + asc), r, font=f, fill=255, anchor='ls'); x += f.getlength(r)
    return m, pad, pad + asc

def hgrad(w, h, c0, c1, vertical=False):
    a = np.linspace(0, 1, h if vertical else w, dtype=np.float32)
    a = a[:, None] if vertical else a[None, :]
    a = np.broadcast_to(a, (h, w))
    c0 = np.array(c0, np.float32); c1 = np.array(c1, np.float32)
    arr = c0[None, None, :] * (1 - a[..., None]) + c1[None, None, :] * a[..., None]
    return Image.fromarray(arr.astype(np.uint8), 'RGB')

def text(img, xy, s, weight='Bold', size=24, fill=WHITE, anchor='l', tracking=0, glow=None, grad=None, alpha=255, shadow=None):
    """Draw text on RGBA img. xy = (x, baseline y). anchor l/m/r horizontally. fill may be RGB; grad=(c0,c1,vertical?) overrides.
    glow=(color, radius, strength) adds a soft halo. shadow=(dx,dy,blur,opacity)."""
    pad = 40 if (glow or shadow) else 2
    m, ox, oy = text_mask(s, weight, size, tracking, pad)
    wtxt = text_width(s, weight, size, tracking)
    x, y = xy
    if anchor == 'm': x -= wtxt / 2
    elif anchor == 'r': x -= wtxt
    px, py = int(round(x - ox)), int(round(y - oy))
    if shadow:
        dx, dy, bl, op = shadow
        sm = m.filter(ImageFilter.GaussianBlur(bl)).point(lambda v: int(v * op))
        layer = Image.new('RGBA', m.size, (0, 0, 0, 0)); layer.putalpha(sm)
        paste(img, layer, (px + dx, py + dy))
    if glow:
        gc, gr, gs = glow
        gm = m.filter(ImageFilter.GaussianBlur(gr)).point(lambda v: min(255, int(v * gs)))
        layer = Image.new('RGBA', m.size, tuple(gc) + (0,)); layer.putalpha(gm)
        paste(img, layer, (px, py))
    if grad:
        c0, c1 = grad[0], grad[1]
        vert = grad[2] if len(grad) > 2 else False
        # gradient spans the glyph box
        body = hgrad(m.width, m.height, c0, c1, vert).convert('RGBA')
    else:
        body = Image.new('RGBA', m.size, tuple(fill) + (255,))
    mm = m.point(lambda v: int(v * alpha / 255)) if alpha != 255 else m
    body.putalpha(mm)
    paste(img, body, (px, py))
    return wtxt

# ------------------------------------------------------------------ compositing
def paste(dst, src, xy):
    """alpha composite src (RGBA) onto dst (RGBA) at xy with clipping."""
    x, y = int(xy[0]), int(xy[1])
    sx0, sy0 = max(0, -x), max(0, -y)
    sx1, sy1 = min(src.width, dst.width - x), min(src.height, dst.height - y)
    if sx1 <= sx0 or sy1 <= sy0: return
    crop = src.crop((sx0, sy0, sx1, sy1))
    region = dst.crop((x + sx0, y + sy0, x + sx1, y + sy1))
    region.alpha_composite(crop)
    dst.paste(region, (x + sx0, y + sy0))

def rr_mask(w, h, r, ss=4):
    m = Image.new('L', (w * ss, h * ss), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, w * ss - 1, h * ss - 1], radius=r * ss, fill=255)
    return m.resize((w, h), Image.LANCZOS)

def rounded(im, r):
    im = im.convert('RGBA')
    m = rr_mask(im.width, im.height, r)
    im.putalpha(ImageChops.multiply(im.getchannel('A'), m))
    return im

def glow_rect(canvas, x, y, w, h, r, color, opacity, blur, spread=0):
    pad = int(blur * 3 + spread)
    layer = Image.new('L', (w + 2 * pad, h + 2 * pad), 0)
    ImageDraw.Draw(layer).rounded_rectangle([pad - spread, pad - spread, pad + w + spread, pad + h + spread], radius=r + spread, fill=255)
    layer = layer.filter(ImageFilter.GaussianBlur(blur)).point(lambda v: int(v * opacity))
    col = Image.new('RGBA', layer.size, tuple(color) + (0,)); col.putalpha(layer)
    paste(canvas, col, (x - pad, y - pad))

def glow_alpha(canvas, im, xy, color, opacity, blur, scale=1.0):
    """soft coloured halo behind an RGBA image using its alpha"""
    a = im.getchannel('A')
    if scale != 1.0: a = a.resize((int(a.width * scale), int(a.height * scale)), Image.LANCZOS)
    pad = int(blur * 3)
    big = Image.new('L', (a.width + 2 * pad, a.height + 2 * pad), 0); big.paste(a, (pad, pad))
    big = big.filter(ImageFilter.GaussianBlur(blur)).point(lambda v: min(255, int(v * opacity)))
    col = Image.new('RGBA', big.size, tuple(color) + (0,)); col.putalpha(big)
    cx = xy[0] + im.width / 2 - big.width / 2; cy = xy[1] + im.height / 2 - big.height / 2
    paste(canvas, col, (cx, cy))

def drop_shadow(canvas, x, y, w, h, r, blur=30, dy=18, opacity=0.6, color=(0, 0, 0)):
    glow_rect(canvas, x, y + dy, w, h, r, color, opacity, blur)

def glass_panel(canvas, x, y, w, h, r=24, fill=(16, 24, 56), fill_a=0.62, border=(110, 120, 255), border_a=0.28, shadow=True, topline=True):
    if shadow: drop_shadow(canvas, x, y, w, h, r, blur=26, dy=16, opacity=0.5)
    m = rr_mask(w, h, r)
    body = Image.new('RGBA', (w, h), tuple(fill) + (255,))
    # soft vertical sheen
    sheen = hgrad(w, h, (255, 255, 255), (0, 0, 0), True).convert('L').point(lambda v: int(v * 0.06))
    body.putalpha(m.point(lambda v: int(v * fill_a)))
    paste(canvas, body, (x, y))
    sh = Image.new('RGBA', (w, h), (190, 200, 255, 0)); sh.putalpha(ImageChops.multiply(sheen, m))
    paste(canvas, sh, (x, y))
    # border
    bm = Image.new('L', (w * 3, h * 3), 0)
    dd = ImageDraw.Draw(bm)
    dd.rounded_rectangle([0, 0, w * 3 - 1, h * 3 - 1], radius=r * 3, outline=255, width=3)
    bm = bm.resize((w, h), Image.LANCZOS).point(lambda v: int(v * border_a))
    b = Image.new('RGBA', (w, h), tuple(border) + (0,)); b.putalpha(bm)
    paste(canvas, b, (x, y))
    if topline:  # bright hairline on the top edge fading to the sides
        tl = hgrad(w, 1, (0, 0, 0), (0, 0, 0)).convert('L')
        arr = np.sin(np.linspace(0, math.pi, w)) ** 2 * 120
        line = Image.new('RGBA', (w - 2 * r, 2), (200, 210, 255, 0))
        la = Image.fromarray(np.tile(arr[r:w - r][None, :], (2, 1)).astype(np.uint8), 'L')
        line.putalpha(la)
        paste(canvas, line, (x + r, y))

def pill(canvas, x, y, w, h, fill, fill_a=0.9, border=None, border_a=0.5):
    m = rr_mask(w, h, h // 2)
    b = Image.new('RGBA', (w, h), tuple(fill) + (255,)); b.putalpha(m.point(lambda v: int(v * fill_a)))
    paste(canvas, b, (x, y))
    if border:
        bm = Image.new('L', (w * 3, h * 3), 0)
        ImageDraw.Draw(bm).rounded_rectangle([0, 0, w * 3 - 1, h * 3 - 1], radius=h * 3 // 2, outline=255, width=3)
        bm = bm.resize((w, h), Image.LANCZOS).point(lambda v: int(v * border_a))
        bb = Image.new('RGBA', (w, h), tuple(border) + (0,)); bb.putalpha(bm)
        paste(canvas, bb, (x, y))

def chip(canvas, x, y, label, size=24, weight='SemiBold', h=None, color=(205, 212, 255), fill=(30, 40, 92), border=(120, 130, 255), padx=22, dot=None):
    h = h or int(size * 1.9)
    tw = text_width(label, weight, size) + (size * 0.9 if dot else 0)
    w = int(tw + 2 * padx)
    pill(canvas, x, y, w, h, fill, 0.78, border, 0.55)
    tx = x + padx
    if dot:
        d = Image.new('RGBA', (w, h), (0, 0, 0, 0)); dd = ImageDraw.Draw(d)
        cy = h // 2; r = int(size * 0.18)
        dd.ellipse([padx - r, cy - r, padx + r, cy + r], fill=tuple(dot) + (255,))
        glow_alpha(canvas, d, (x, y), dot, 0.9, 6)
        paste(canvas, d, (x, y))
        tx += size * 0.9
    text(canvas, (tx, y + h / 2 + size * 0.35), label, weight, size, color)
    return w

# ------------------------------------------------------------------ background
def radial(w, h, cx, cy, rx, ry, color, strength):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    d = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2
    a = np.exp(-d * 1.6) * strength
    return a, np.array(color, np.float32)

def background(glows=None, seed=1, stars=900, vignette=0.55, dust=True, grid=False):
    """navy gradient + violet/blue glows + stars + fine grain. glows: [(cx,cy,rx,ry,(r,g,b),strength)]"""
    rng = np.random.default_rng(seed)
    yy = np.linspace(0, 1, H, dtype=np.float32)[:, None]
    xx = np.linspace(0, 1, W, dtype=np.float32)[None, :]
    t = np.clip(0.55 * yy + 0.45 * xx, 0, 1)
    base = np.array(NAVY0, np.float32) * (1 - t[..., None]) + np.array(NAVY1, np.float32) * t[..., None]
    img = base.copy()
    for cx, cy, rx, ry, col, s in (glows or []):
        a, c = radial(W, H, cx, cy, rx, ry, col, s)
        img = img + a[..., None] * (c[None, None, :] - img * 0.0) * 0.9
    # vignette
    d = ((np.linspace(-1, 1, W)[None, :]) ** 2 * 0.9 + (np.linspace(-1, 1, H)[:, None]) ** 2 * 1.1)
    img *= (1 - vignette * np.clip(d / 2, 0, 1) ** 1.3)[..., None]
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), 'RGB').convert('RGBA')
    if grid:
        g = Image.new('RGBA', (W, H), (0, 0, 0, 0)); gd = ImageDraw.Draw(g)
        for x in range(0, W, 80): gd.line([(x, 0), (x, H)], fill=(120, 140, 255, 10))
        for y in range(0, H, 80): gd.line([(0, y), (W, y)], fill=(120, 140, 255, 10))
        im.alpha_composite(g)
    if stars:
        st = Image.new('RGBA', (W, H), (0, 0, 0, 0)); sd = ImageDraw.Draw(st)
        r = random.Random(seed)
        for _ in range(stars):
            x, y = r.randrange(W), r.randrange(H)
            b = r.random() ** 3
            col = r.choice([(190, 200, 255), (160, 140, 255), (255, 255, 255), (120, 180, 255)])
            sd.point((x, y), fill=col + (int(40 + 200 * b),))
            if b > 0.55: sd.ellipse([x - 1, y - 1, x + 1, y + 1], fill=col + (int(70 * b),))
        im.alpha_composite(st)
        if dust:   # soft bokeh embers
            ds = Image.new('RGBA', (W, H), (0, 0, 0, 0)); dd = ImageDraw.Draw(ds)
            for _ in range(36):
                x, y = r.randrange(W), r.randrange(H); rad = r.choice([2, 3, 4, 6, 9])
                col = r.choice([(150, 120, 255), (90, 160, 255), (190, 170, 255)])
                dd.ellipse([x - rad, y - rad, x + rad, y + rad], fill=col + (r.randrange(40, 110),))
            ds = ds.filter(ImageFilter.GaussianBlur(1.6))
            im.alpha_composite(ds)
    return im

def finish(im, name, grain=1.1, maxkb=1450):
    """flatten, add fine grain against banding, save JPG q90 (<=1.5MB)."""
    rgb = im.convert('RGB')
    if grain:
        arr = np.asarray(rgb).astype(np.float32)
        n = np.random.default_rng(7).normal(0, grain, arr.shape[:2])[..., None]
        arr = np.clip(arr + n, 0, 255).astype(np.uint8)
        rgb = Image.fromarray(arr, 'RGB')
    os.makedirs(OUT, exist_ok=True)
    path = f'{OUT}/{name}'
    for q in (90, 89, 88, 86, 84, 82, 80):
        b = io.BytesIO(); rgb.save(b, 'JPEG', quality=q, optimize=True, subsampling=0)
        if b.tell() <= maxkb * 1024: break
    open(path, 'wb').write(b.getvalue())
    print(name, 'q', q, round(b.tell() / 1024), 'KB')
    return path

# ------------------------------------------------------------------ variants / assets
CAT = json.load(open(REPO + '/variants.json', encoding='utf-8'))
VMAP = {v['id']: dict(v, section=s['id'], stitle=s['title']) for s in CAT['sections'] for v in s['variants']}
SEC = {s['id']: s for s in CAT['sections']}
BRAND = CAT['brand_colors']
_ic = {}

def _brand(vid, app):
    return BRAND.get(app, '#7C5CFF') if vid.startswith('brand-') else None

def icon(vid, app):
    """128px RGBA icon of variant vid"""
    k = ('i', vid, app)
    if k not in _ic:
        v = VMAP[vid]
        px = np.asarray(Image.open(f"{REPO}/packs/{v['base']}/icons/{app}.png").convert('RGBA'))
        _ic[k] = Image.fromarray(V.apply_ops(px, v['ops'], 'icon', _brand(vid, app)), 'RGBA')
    return _ic[k]

def tile(vid, app, named=False):
    """640px RGB tile (named = with label)"""
    k = ('t', vid, app, named)
    if k not in _ic:
        v = VMAP[vid]
        d = 'tiles' if named else 'tiles_noname'
        px = np.asarray(Image.open(f"{REPO}/packs/{v['base']}/{d}/{app}.jpg").convert('RGB'))
        _ic[k] = Image.fromarray(V.apply_ops(px, v['ops'], 'tile', _brand(vid, app))[..., :3], 'RGB')
    return _ic[k]

def fit(im, size, resample=Image.LANCZOS):
    """resize with a two-step downscale for quality"""
    w, h = (size, size) if isinstance(size, int) else size
    while im.width > w * 2:
        im = im.resize((im.width // 2, im.height // 2), Image.LANCZOS)
    return im.resize((w, h), resample)

def rtile(vid, app, size, named=False, radius=None):
    t = fit(tile(vid, app, named), size)
    return rounded(t, radius if radius is not None else int(size * 0.17))

def logo(kind='tile', size=256):
    p = REPO + '/app/assets/' + ('logo_tile.png' if kind == 'tile' else 'app.png')
    return fit(Image.open(p).convert('RGBA'), size)

def avg_color(im):
    a = np.asarray(im.convert('RGB').resize((16, 16))).reshape(-1, 3).astype(np.float32)
    lum = a.mean(1)
    sel = a[lum >= np.percentile(lum, 70)]
    c = sel.mean(0)
    m = c.max()
    c = c / m * 255 if m > 0 else c   # normalise to full brightness for halo
    return tuple(int(v) for v in c)

def brand_lockup(canvas, right=W - 60, y=44):
    lg = logo('tile', 60)
    t = 'GLYPHIX 3.0'
    tw = text_width(t, 'Black', 28, 2)
    x0 = right - tw - 16 - 60
    glow_rect(canvas, x0, y, 60, 60, 14, (120, 90, 255), 0.55, 14)
    paste(canvas, lg, (x0, y))
    text(canvas, (x0 + 76, y + 40), t, 'Black', 28, WHITE, tracking=2, grad=((255, 255, 255), (190, 200, 255), True))
