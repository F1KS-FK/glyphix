"""Build monochrome glyphs from the brands' real logos (sources in gen/logos/src, untrusted DATA only).
Run:  venv/bin/python gen/logos_build.py [key ...]   ->  gen/logos/glyphs/<key>.json  (+ work/logos_masks/<key>.png)
Two routes:
  vec(...)    single-colour vector logo -> its own path(s), normalised to 24x24 by a transform (keeps curves, evenodd)
  raster(...) multi-colour / raster logo -> mask (alpha + colour rules) -> potrace -> path in 24x24 (1 unit margin)
Nothing from src/ is executed; SVGs are only parsed for <path d> and rasterised by resvg."""
import sys, os, io, re, json
import numpy as np
from PIL import Image, ImageFilter
import resvg_py, potrace
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = f'{HERE}/logos/src'
OUT = f'{HERE}/logos/glyphs'
MASKS = os.path.abspath(f'{HERE}/../work/logos_masks')
N = 900            # tracing resolution
FIT = 22.0         # glyph box inside 24x24 (1 unit margin)

# ---------- loaders ----------
def svg_rgba(path, width=1024, svg_text=None):
    kw = dict(svg_string=svg_text) if svg_text else dict(svg_path=path)
    return Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(width=width, **kw)))).convert('RGBA')

def load(name, size=None):
    p = f'{SRC}/{name}'
    if name.endswith('.svg'): return svg_rgba(p, size or 1024)
    im = Image.open(p)
    if name.endswith('.ico'):
        im = im.ico.getimage(max(im.ico.sizes()))
    return im.convert('RGBA')

def square_fit(im, n=N, pad=0.06):
    """pad to a square, upscale (LANCZOS) to n px so potrace sees smooth edges"""
    w, h = im.size
    s = max(w, h) / (1 - 2 * pad)
    c = Image.new('RGBA', (int(s), int(s)), (0, 0, 0, 0)); c.paste(im, ((int(s) - w) // 2, (int(s) - h) // 2))
    return c.resize((n, n), Image.LANCZOS)

def arr(im):
    a = np.asarray(im).astype(np.float32)
    return a[..., :3], a[..., 3] / 255.0

def lum(rgb): return rgb @ np.array([.299, .587, .114], np.float32)
def sat(rgb): return rgb.max(-1) - rgb.min(-1)

def dilate(m, r):
    return ndi.distance_transform_edt(~m) <= r

def erode(m, r):
    return ndi.distance_transform_edt(m) > r

def keep_big(m, n=2, minfrac=0.0):
    """keep the n largest connected blobs (drops stray fragments of neighbouring artwork)"""
    lab, k = ndi.label(m)
    if k <= n: return m
    sz = ndi.sum(m, lab, range(1, k + 1))
    top = np.argsort(sz)[::-1][:n] + 1
    return np.isin(lab, top)

def soft(m, r=4):
    """round off resampling jaggies: blur the mask, re-threshold"""
    im = Image.fromarray((m * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(r))
    return np.asarray(im) > 127

def clean(m, minpx=30):
    """drop specks smaller than minpx (flood-fill labelling via PIL is awkward; use simple open/close)"""
    m = dilate(erode(m, 1), 1)
    return m

# ---------- tracing ----------
def fmt(v): return f'{v:.2f}'.rstrip('0').rstrip('.')

def trace(mask, turd=12, alphamax=1.1, opttol=0.4):
    """mask: bool HxW -> path 'd' normalised so the glyph bbox fits FIT units centred in 24x24"""
    ys, xs = np.where(mask)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    s = FIT / max(x1 - x0, y1 - y0)
    ox, oy = 12 - (x0 + x1) / 2 * s, 12 - (y0 + y1) / 2 * s
    P = lambda p: f'{fmt(p.x * s + ox)} {fmt(p.y * s + oy)}'
    bm = potrace.Bitmap(~mask)
    out = []
    for c in bm.trace(turdsize=turd, alphamax=alphamax, opticurve=True, opttolerance=opttol):
        out.append('M' + P(c.start_point))
        for sg in c.segments:
            if sg.is_corner: out.append('L' + P(sg.c) + 'L' + P(sg.end_point))
            else: out.append('C' + P(sg.c1) + ' ' + P(sg.c2) + ' ' + P(sg.end_point))
        out.append('Z')
    return ''.join(out)

def vec_norm(ds, viewbox):
    """render the paths alone, find bbox, return the transform that fits them into 24x24 (FIT box)"""
    vx, vy, vw, vh = viewbox
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vx} {vy} {vw} {vh}" width="2048" height="{int(2048 * vh / vw)}">' +
           ''.join(f'<path d="{d}" fill-rule="evenodd"/>' for d in ds) + '</svg>')
    im = svg_rgba(None, width=2048, svg_text=svg)
    a = np.asarray(im)[..., 3] > 40
    ys, xs = np.where(a)
    k = vw / 2048
    bx0, bx1, by0, by1 = vx + xs.min() * k, vx + (xs.max() + 1) * k, vy + ys.min() * k, vy + (ys.max() + 1) * k
    s = FIT / max(bx1 - bx0, by1 - by0)
    cx, cy = (bx0 + bx1) / 2, (by0 + by1) / 2
    return f'translate(12 12) scale({s:.5f}) translate({-cx:.3f} {-cy:.3f})'

def paths_of(svgfile):
    s = open(f'{SRC}/{svgfile}', encoding='utf-8').read()
    vb = re.search(r'viewBox="([^"]+)"', s).group(1).split()
    return re.findall(r'<path[^>]*?\sd="([^"]+)"', s), [float(v) for v in vb]

# ---------- recipes: key -> mask / elements ----------
R = {}
def recipe(key):
    def deco(f): R[key] = f; return f
    return deco

def vec(ds, vb, tr=None):
    return [dict(d=d, tr=tr or vec_norm(ds, vb), layer=0) for d in ds]

@recipe('yandexmusic')
def _():
    # current mark (2023 rebrand, 12-ray 'impulse' star): music.yandex.ru favicon.svg, only the star path (tile rect dropped)
    # official mark = yellow star on a dark circle. Mono: ring + star (star at 72 % so the rays stay clear of the ring), so every style
    # draws a circle outline like Spotify/Steam/Chrome do (a bare starburst had no outline and looked foreign at 16-32 px)
    ds, vb = paths_of('yandexmusic_official.svg')
    star = vec(ds, vb)
    for e in star:
        k = float(re.search(r'scale\(([\d.]+)\)', e['tr']).group(1))
        e['tr'] = re.sub(r'scale\([\d.]+\)', f'scale({k * 0.72:.5f})', e['tr'])
    ring = 'M1 12a11 11 0 1 0 22 0a11 11 0 1 0 -22 0ZM2.8 12a9.2 9.2 0 1 1 18.4 0a9.2 9.2 0 1 1 -18.4 0Z'
    return [dict(d=ring, tr='', layer=0)] + star

@recipe('worldoftanks')
def _():
    ds, vb = paths_of('wot_pinned.svg'); return vec(ds, vb)

@recipe('wemod')
def _():
    ds, vb = paths_of('wemod_logo.svg'); return vec(ds, vb)

@recipe('files')
def _():
    ds, vb = paths_of('si_files.svg'); return vec(ds, vb)

@recipe('redragon')
def _():
    ds, vb = paths_of('si_redragon.svg'); return vec(ds, vb)

@recipe('standardnotes')
def _():
    ds, vb = paths_of('standardnotes_full.svg')
    d = ds[0]
    parts = re.findall(r'M[^M]+', d)
    keep = []
    for p in parts:               # sub-paths of the mark only (x <= 25), the wordmark follows
        x = float(re.match(r'M\s*([-\d.]+)', p).group(1))
        if x < 26: keep.append(p)
    return vec([''.join(keep)], [0, 0, 25.04, 25])

def mask_el(m, **kw):
    return [dict(d=trace(m, **kw), tr='', layer=0)]

def sil(rgb, a, thr=.5): return a > thr

@recipe('pionex')
def _():
    rgb, a = arr(square_fit(load('pionex_g.png')))
    return mask_el(a > .5)

@recipe('craft')
def _():
    rgb, a = arr(square_fit(load('craft_g.png')))
    return mask_el(a > .5)

@recipe('ds4windows')
def _():
    rgb, a = arr(square_fit(load('ds4windows.ico')))
    return mask_el(a > .5)

@recipe('eartrumpet')
def _():
    rgb, a = arr(square_fit(load('eartrumpet.png')))
    return mask_el(a > .62)

@recipe('taiga')
def _():
    rgb, a = arr(square_fit(load('taiga.png')))
    L = lum(rgb)
    cut = (L < 105) | ((L > 235) & (sat(rgb) < 30))
    return mask_el((a > .5) & ~cut)

@recipe('r2modman')
def _():
    rgb, a = arr(square_fit(load('r2_a.png')))
    cut = (rgb.min(-1) > 190)
    return mask_el((a > .5) & ~cut)

@recipe('edrawmind')
def _():
    rgb, a = arr(square_fit(load('edrawmind_sq.svg')))
    cut = (rgb.min(-1) > 215)
    return mask_el((a > .5) & ~cut)

@recipe('dolphinanty')
def _():
    im = load('dolphinanty_logo.svg', 6000)
    w, h = im.size
    im = im.crop((0, 0, int(h * 1.0), h))          # icon square only
    rgb, a = arr(square_fit(im))
    cut = rgb.min(-1) > 200
    return mask_el((a > .5) & ~cut)

@recipe('anilibria')
def _():
    rgb, a = arr(square_fit(load('anilibria.png')))
    g = rgb.min(-1) > 170                          # the white mark only
    g = g.copy(); g[int(N * .66):, :] = False      # drop 'ANILIBRIA.TV' caption if any
    return mask_el(g)

@recipe('anilibrix')
def _():
    rgb, a = arr(square_fit(load('anilibrix.svg')))
    white = rgb.min(-1) > 170
    white[int(N * .68):, :] = False                # caption stays filled
    return mask_el((a > .5) & ~white)

@recipe('nekobox')
def _():
    # NekoBox/nekoray icon = full-colour illustration (cat-eared girl peeking out of a cardboard box). Mono: whole silhouette,
    # face / pink ear insides / pom-pom knocked out (eyes kept), thin gap round the dark ears, box edges as cut lines
    rgb, a = arr(square_fit(load('nekobox.png')))
    sil = soft(a > .5, 3)
    L = lum(rgb); r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    yy, xx = np.mgrid[0:N, 0:N]
    head = yy < N * 0.53
    skin = (L > 185) & (r > b + 6) & (r >= g - 4) & head & (xx > N * .25) & (xx < N * .62) & (yy > N * .28)
    skin = keep_big(ndi.binary_fill_holes(soft(skin, 7)), 1)
    white = (L > 228) & (sat(rgb) < 25) & head
    lab, k = ndi.label(white)
    eyes = np.zeros_like(sil)
    for i in range(1, k + 1):
        m = lab == i; ys, xs = np.where(m)
        if 500 < m.sum() < 20000 and 0.2 * N < ys.mean() < 0.45 * N and 0.2 * N < xs.mean() < 0.6 * N: eyes |= dilate(m, 5)
    pom = dilate(keep_big((L > 225) & (sat(rgb) < 25) & head & (xx > N * .62), 1), 2)
    pink = soft(keep_big((r > g + 35) & (r > b + 10) & (L > 90) & (L < 200) & head & (sat(rgb) > 40) & ~skin, 2), 3)
    lines = dilate((L < 85) & (yy > N * 0.5) & erode(sil, 5), 3) & sil
    ear = keep_big(soft((L < 105) & head & (yy < N * .42) & sil, 3), 2)
    gap = dilate(ear, 5) & ~ear & erode(sil, 3)
    cut = (skin | pom | pink | gap) & ~eyes
    return mask_el(soft(sil & ~cut & ~lines, 2), turd=40)

@recipe('nucleus')
def _():
    rgb, a = arr(square_fit(load('nucleus_icon.ico')))
    L = lum(rgb)
    light = L > 140                                   # light-green orbit passes over the dark ones: outline it
    edge = ndi.binary_dilation(light) ^ ndi.binary_erosion(light)
    gap = dilate(edge, 5)
    body = (a > .5) & (L > 58)
    return mask_el(soft(body & ~gap, 2), turd=40)

@recipe('wintoys')
def _():
    rgb, a = arr(square_fit(load('wintoys_icon.png')))
    L = lum(rgb)
    base = soft(a > .5, 5)                              # scalloped silhouette, smoothed
    panes = (L > 150) & erode(base, 100)
    return mask_el(base & ~panes)

@recipe('todo')
def _():
    rgb, a = arr(square_fit(load('todo.svg', 1400)))
    solid = a > .93
    L = lum(rgb)
    check = solid & (L > 118)
    sq = solid & ~check
    gap = dilate(check, 9)
    return mask_el(check | (sq & ~gap))

@recipe('start11')
def _():
    im = load('start11_v3.png')
    im = im.crop((40, 45, 215, 255))               # the two arrows only (no tile, no '3.0' badge)
    rgb, a = arr(square_fit(im, pad=0))
    m = (a > .5) & (sat(rgb) > 110)
    return mask_el(keep_big(soft(m, 3), 2))

@recipe('forcedeleter')
def _():
    rgb, a = arr(square_fit(load('wfd_icon.png')))
    L = lum(rgb)
    hexa = a > .5
    core = erode(hexa, int(N * .12))                  # thin inner outline ring dropped (would fill in at 32 px)
    bolt = (rgb[..., 0] > 190) & (rgb[..., 2] < 140) & core
    bolt = soft(bolt, 2)
    notblue = (rgb[..., 2] < rgb[..., 0] + 40)
    bin_ = notblue & core & (L > 150) & ~bolt          # bin body; its dark ribs stay filled
    bin_ = bin_ & ~dilate(bolt, 9)                     # keep a ridge between bin and bolt
    return mask_el(soft(hexa & ~(bolt | bin_), 2))

@recipe('gearup')
def _():
    rgb, a = arr(square_fit(load('gearup_icon.png')))
    return mask_el(soft(a > .4, 6))

@recipe('afterburner')
def _():
    rgb, a = arr(square_fit(load('msi_af-icon.png')))
    return mask_el(soft(a > .5, 3))

# ---------- batch 2: games / Russian services / software (previously PACK_SKIP) ----------
def _sym(name, fn, blur=2, size=None, **kw):
    rgb, a = arr(square_fit(load(name, size)))
    return mask_el(soft((a > .5) & fn(rgb, a), blur), **kw)

def _tile_minus(name, cut, blur=2, size=None, **kw):
    """app-icon tile silhouette with the light symbol knocked out"""
    rgb, a = arr(square_fit(load(name, size)))
    base = soft(a > .5, 3)
    return mask_el(soft(base & ~cut(rgb), blur), **kw)

def _svg_vec(name):
    ds, vb = paths_of(name); return vec(ds, vb)

_white = lambda rgb: (rgb.min(-1) > 200)
_dark = lambda rgb: lum(rgb) < 90

@recipe('plex')
def _(): return _sym('fav_plex.png', lambda rgb, a: (rgb[..., 0] > 190) & (rgb[..., 2] < 110))

@recipe('capcut')
def _(): return _sym('cm_capcut.svg', lambda rgb, a: lum(rgb) < 100, size=1400)

@recipe('r6siege')
def _(): return _sym('fav_r6siege.png', lambda rgb, a: lum(rgb) < 110)

@recipe('rustgame')
def _(): return _sym('fav_rustgame.png', lambda rgb, a: lum(rgb) < 70)

@recipe('warframe')
def _(): return _sym('fav_warframe.png', lambda rgb, a: lum(rgb) < 200)

@recipe('marvelrivals')
def _(): return _sym('fav_marvelrivals.png', lambda rgb, a: (rgb[..., 0] > 170) & (rgb[..., 2] < 120))

@recipe('thefinals')
def _(): return _svg_vec('si_thefinals.svg')

@recipe('soundcloud')
def _(): return _svg_vec('si_soundcloud.svg')

@recipe('arduino')
def _(): return _svg_vec('si_arduino.svg')

@recipe('notepadpp')
def _(): return _svg_vec('si_notepadpp.svg')

@recipe('playnite')
def _(): return _svg_vec('playnite_black.svg')

@recipe('hiddify')
def _(): return _svg_vec('hiddify_logo.svg')

@recipe('amnezia')
def _(): return _svg_vec('amnezia_ctrl.svg')

@recipe('sber')
def _(): return _sym('fav_sber.png', lambda rgb, a: (sat(rgb) > 45) | (lum(rgb) < 190))

@recipe('tbank')
def _():
    rgb, a = arr(square_fit(load('cm_tbank.svg', 1400)))
    return mask_el(soft((a > .5) & (lum(rgb) > 120), 2))

@recipe('ozon')
def _(): return _tile_minus('fav_ozon.png', _white)

@recipe('wildberries')
def _(): return _tile_minus('wb_touch.png', _white)

@recipe('avito')
def _(): return _sym('fav_avito.png', lambda rgb, a: sat(rgb) > 60)

@recipe('rutube')
def _(): return _tile_minus('cm_rutube_icon.svg', _white, size=1400)

@recipe('vkvideo')
def _(): return _tile_minus('fav_vkvideo.png', _white)

@recipe('vkmusic')
def _(): return _tile_minus('fav_vkmusic.png', _white)

@recipe('yandexdisk')
def _(): return _tile_minus('fav_yandexdisk.png', _white)

@recipe('yabrowser')
def _(): return _sym('fav_yabrowser.png', lambda rgb, a: (rgb[..., 0] > 200) & (rgb[..., 2] < 150))

@recipe('wps')
def _(): return _sym('fav_wps.png', lambda rgb, a: sat(rgb) > 70)

@recipe('eset')
def _(): return _tile_minus('fav_eset.png', _white)

@recipe('happ')
def _(): return _tile_minus('fav_happ.png', lambda rgb: lum(rgb) > 150)

@recipe('ableton')
def _(): return _sym('fav_ableton.png', lambda rgb, a: lum(rgb) < 110)

@recipe('moonlight')
def _(): return _sym('moonlight.svg', lambda rgb, a: lum(rgb) < 200, size=1400)

@recipe('sunshine')
def _(): return mask_el(soft(arr(square_fit(load('sunshine_b.svg', 1400)))[1] > .5, 2))

@recipe('v2rayn')
def _():
    rgb, a = arr(square_fit(load('v2rayn.png')))
    return mask_el(soft((a > .5) & ~((rgb.min(-1) > 215)), 2))

@recipe('outlinevpn')
def _(): return _sym('outline_icon.png', lambda rgb, a: lum(rgb) > 90)

@recipe('clashverge')
def _():
    rgb, a = arr(square_fit(load('clashverge_284.png')))
    cat = (rgb.min(-1) > 225)
    return mask_el(soft((a > .5) & ~cat, 2))

@recipe('hoyoplay')
def _():
    rgb, a = arr(square_fit(load('hoyo_256.ico')))
    return mask_el(soft(a > .35, 2))

@recipe('warthunder')
def _():
    rgb, a = arr(square_fit(load('wt_apple.png')))
    L = lum(rgb)
    plane = (L < 95) & (rgb[..., 2] >= rgb[..., 0] - 10) & (a > .5)           # dark teal aircraft
    red = (rgb[..., 0] > rgb[..., 2] + 50) & (a > .5)                          # the red diamond
    plane = soft(plane, 2)
    return mask_el(soft(plane | (red & ~dilate(plane, 10)), 2))

@recipe('worldofwarships')
def _():
    rgb, a = arr(square_fit(load('wows_167.png')))
    teal = (rgb[..., 2] > rgb[..., 0] + 25)
    base = soft(a > .5, 3)
    return mask_el(soft(base & ~teal, 2))

@recipe('telemost')
def _():
    rgb, a = arr(square_fit(load('tm_180.png')))
    L = lum(rgb)
    bubble = ndi.binary_fill_holes((L < 110) & (a > .5))
    cut = (L > 200) | ((rgb[..., 1] > 180) & (rgb[..., 0] < 140))
    return mask_el(soft(bubble & ~cut, 2))

@recipe('aimp')
def _():
    im = load('aimp_180.png').crop((0, 0, 180, 118))
    rgb, a = arr(square_fit(im, pad=.04))
    return mask_el(soft((lum(rgb) < 90) & (a > .5), 2))

@recipe('flstudio')
def _():
    rgb, a = arr(square_fit(load('fl_touch.png')))
    fruit = (rgb[..., 0] > rgb[..., 1] + 40) & (a > .5)
    fruit = soft(fruit, 6)
    leaf = (a > .5) & ~fruit
    leaf = soft(leaf, 5)
    return mask_el(soft(fruit | (leaf & ~dilate(fruit, 8)), 3), turd=60)

@recipe('parsec')
def _(): return _sym('fav_parsec.png', lambda rgb, a: (rgb[..., 0] > 200) & (rgb[..., 1] < 140) & (rgb[..., 2] < 190))

@recipe('gosuslugi')
def _():
    rgb, a = arr(square_fit(load('fav_gosuslugi.png')))
    return mask_el(soft((a > .5) & ~(rgb.min(-1) > 215), 3))

# ---------- batch 3 (2026-11 audit): current logos replacing outdated ones ----------
def _rr(cx, cy, side, rad, n=N):
    yy, xx = np.mgrid[0:n, 0:n]
    hx = side / 2; dx = np.abs(xx - cx) - (hx - rad); dy = np.abs(yy - cy) - (hx - rad)
    return (np.maximum(dx, 0) ** 2 + np.maximum(dy, 0) ** 2) <= rad ** 2

def _grad(rgb, sig=2.5):
    """colour-gradient magnitude of the blurred icon: layer boundaries of the 2025 Fluent icons show up as thin lines"""
    L = np.stack([ndi.gaussian_filter(rgb[..., i], sig) for i in range(3)], -1)
    g = np.zeros(L.shape[:2], np.float32)
    for i in range(3): g += np.hypot(ndi.sobel(L[..., i], 1), ndi.sobel(L[..., i], 0))
    return g / 8

def _layered(name, size=1400, svg_text=None, thr=5.0, r=5, minsz=500, gap=0.028, badge_side=350):
    """layered gradient app icon -> mono: silhouette, layer boundaries as thin cut lines; if there is a white letter badge
    (Word/Excel/..): badge = rounded square with the letter knocked out, separated from the back shape by a gap"""
    if svg_text is not None: im = svg_rgba(None, size, svg_text=svg_text)
    else: im = load(name, size)
    rgb, a = arr(square_fit(im))
    solid = soft(a > .5, 1)
    let = (rgb.min(-1) > 235) & (a > .95)
    badge = None
    inter = erode(solid, 14)
    back = solid
    if let.any():
        ys, xs = np.where(let)
        badge = _rr((xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2, badge_side, badge_side * 0.2)
        halo = dilate(badge, int(N * gap))
        back = solid & ~halo
        inter &= ~dilate(badge, int(N * gap) + 10)
    rid = (_grad(rgb) > thr) & inter
    lab, k = ndi.label(rid, structure=np.ones((3, 3)))
    if k:
        sz = ndi.sum(rid, lab, range(1, k + 1)); rid = np.isin(lab, np.where(sz >= minsz)[0] + 1)
    back = back & ~dilate(rid, r)
    return mask_el(back | (badge & ~let) if badge is not None else back)

for _n in ('word', 'excel', 'powerpoint', 'teams', 'onenote', 'outlook', 'onedrive'):
    recipe(_n)(lambda _n=_n: _layered(f'ms25_{_n}.svg'))

@recipe('visualstudio')
def _():
    return _layered('vs2026.svg', thr=4.0)

@recipe('docker')
def _():
    ds, vb = paths_of('docker_mark_2026.svg'); return vec(ds, vb)      # docker.com brand mark (Nov 2026 identity)

@recipe('max')
def _():
    # MAX messenger (max.ru favicon.svg): gradient ring-bubble with a tail; mono = its alpha silhouette (hole + tail notch kept)
    rgb, a = arr(square_fit(load('max_fav.svg', 1400)))
    return mask_el(soft(a > .5, 2))

# ---------- batch 4 (2026-11 VPN/proxy clients popular in RU): official app icons from the projects' repos/installers ----------
def _enclosed_dark(rgb, sil, thr=90):
    """dark blobs of a filled silhouette that do not touch its edge (eyes, nose, mouth of a mascot): returns their mask"""
    dark = (lum(rgb) < thr) & sil
    lab, k = ndi.label(dark)
    out = np.zeros_like(sil)
    edge = dilate(~sil, 6)
    for i in range(1, k + 1):
        b = lab == i
        if not (b & edge).any(): out |= b
    return out

@recipe('v2raytun')
def _():
    # v2RayTun Windows installer icon (black circle, italic 'V2' - same mark as Google Play / Telegram channel); circle with V2 knocked out
    return _tile_minus('v2raytun_setup.png', lambda rgb: lum(rgb) > 140)

@recipe('throne')
def _(): return _layered('throne_256.png', thr=3.0, r=4, minsz=300)

@recipe('flclash')
def _():
    rgb, a = arr(square_fit(load('flclash.png')))
    return mask_el(soft(a > .5, 2))

@recipe('karing')
def _(): return _tile_minus('karing_256.png', _white)

@recipe('clashparty')
def _(): return _sym('clashparty.png', lambda rgb, a: lum(rgb) < 150)

@recipe('nyanpasu')
def _():
    rgb, a = arr(square_fit(load('nyanpasu.svg', 1400)))
    sil = soft(a > .5, 2)
    return mask_el(soft(sil & ~_enclosed_dark(rgb, sil, 120), 2))

@recipe('guiforclash')
def _():
    rgb, a = arr(square_fit(load('guiforclash.png')))
    sil = soft(a > .5, 2)
    return mask_el(soft(sil & ~_enclosed_dark(rgb, sil, 90), 2))

@recipe('guiforsingbox')
def _():
    # GUI.for.SingBox icon: grey 3D parcel with a light tape strip; mono = silhouette, tape + face edges knocked out
    rgb, a = arr(square_fit(load('guiforsingbox.png')))
    sil = soft(a > .5, 2)
    tape = soft(sil & (lum(rgb) > 150), 3)
    edges = (_grad(rgb, 3.0) > 4.0) & erode(sil, 10)
    lab, k = ndi.label(edges, structure=np.ones((3, 3)))
    if k:
        sz = ndi.sum(edges, lab, range(1, k + 1)); edges = np.isin(lab, np.where(sz >= 400)[0] + 1)
    return mask_el(soft(sil & ~dilate(tape, 3) & ~dilate(edges, 5), 2), turd=40)

@recipe('invisibleman')
def _():
    rgb, a = arr(square_fit(load('invisibleman_256.png')))
    return mask_el(soft((a > .5) & ~(lum(rgb) < 110), 2))

@recipe('shadowsocks')
def _():
    rgb, a = arr(square_fit(load('shadowsocks_256.png')))
    return mask_el(soft(a > .5, 2))

@recipe('koalaclash')
def _(): return _sym('koalaclash_384.png', lambda rgb, a: (sat(rgb) < 70) & (lum(rgb) > 120))

@recipe('clashforwindows')
def _(): return _sym('clashforwindows.png', lambda rgb, a: lum(rgb) < 170)

def save(key, els, meta=''):
    os.makedirs(OUT, exist_ok=True)
    json.dump(els, open(f'{OUT}/{key}.json', 'w'))
    print(key, len(els), 'elements', sum(len(e['d']) for e in els), 'bytes')

if __name__ == '__main__':
    keys = sys.argv[1:] or list(R)
    for k in keys:
        save(k, R[k]())
