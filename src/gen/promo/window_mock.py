#!/usr/bin/env python3
"""Static mock of the Glyphix 3.0 main window (1920x1080, 100% DPI) drawn with the sizes/colours of MainWindow.xaml.
Real variant previews (work/repo/variants/*.jpg), real section names (work/repo/variants.json), real pack icons.
Usage: [K=2 SC=1.0] window_mock.py [out.png] [scroll_px]   (venv with Pillow). Fixed: no tofu glyphs, no overlapping row buttons."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = '/home/claude-chat/sandbox/c109/work/repo'
OUT = sys.argv[1] if len(sys.argv) > 1 else '/home/claude-chat/sandbox/c109/out/glyphix3_mock.png'
SCROLL = float(sys.argv[2]) if len(sys.argv) > 2 else 0.0
K = int(os.environ.get('K', 2))   # supersampling
SC = float(os.environ.get('SC', 1.0))  # final output scale
W, H = 1920, 1080

# ---- per-character fallback to DejaVu Sans for symbols the UI font lacks (no tofu boxes)
SYMS = set('★☆✓▾→‹›⋯❐✕✦◆')
_orig_text = ImageDraw.ImageDraw.text
def _dj(f):
    bold = 'Bold' in getattr(f, 'path', '')
    return ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans%s.ttf' % ('-Bold' if bold else ''), max(6, int(round(f.size * 0.92))))
def _text(self, xy, text, fill=None, font=None, anchor=None, **kw):
    if (not isinstance(text, str)) or font is None or 'DejaVu' in getattr(font, 'path', '') or not (set(text) & SYMS):
        return _orig_text(self, xy, text, fill=fill, font=font, anchor=anchor, **kw)
    anchor = anchor or 'la'
    h, v = anchor[0], 'l' + anchor[1]
    rl, cur, cs = [], '', None
    for ch in text:
        sy = ch in SYMS
        if cs is None or sy == cs: cur += ch
        else: rl.append((cur, _dj(font) if cs else font)); cur = ch
        cs = sy
    rl.append((cur, _dj(font) if cs else font))
    tot = sum(f.getlength(r) for r, f in rl)
    x, y = xy
    x -= tot / 2 if h == 'm' else (tot if h == 'r' else 0)
    for r, f in rl:
        _orig_text(self, (x, y), r, fill=fill, font=f, anchor=v, **kw); x += f.getlength(r)
ImageDraw.ImageDraw.text = _text

def rgb(h, a=255):
    h = h.lstrip('#'); return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)
BG, CARD, CARDB, ROW = rgb('070A18'), rgb('0E1430'), rgb('1C2552'), rgb('121A3D')
TEXT, MUTED, GHOST, GHOSTB, GHOSTH = rgb('E8ECFF'), rgb('8A93BD'), rgb('141B3D'), rgb('2A3366'), rgb('1D2757')
ACC0, ACC1 = rgb('6A5CFF'), rgb('3D8BFF')
GOLD, GREEN, BLUE = rgb('FFC857'), rgb('5BD39A'), rgb('7FB0FF')

FD = '/usr/share/fonts/truetype/liberation/'
_f = {}
def font(size, bold=False, sym=False):
    key = (size, bold, sym)
    if key not in _f:
        path = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf' if sym else FD + ('LiberationSans-Bold.ttf' if bold else 'LiberationSans-Regular.ttf')
        _f[key] = ImageFont.truetype(path, int(round(size * K * (0.93 if sym else 1.04))))
    return _f[key]

img = Image.new('RGBA', (W * K, H * K), BG)
d = ImageDraw.Draw(img)
def S(v): return int(round(v * K))

def rrect(x, y, w, h, r, fill=None, outline=None, width=1, target=None):
    dd = ImageDraw.Draw(target) if target is not None else d
    dd.rounded_rectangle([S(x), S(y), S(x + w) - 1, S(y + h) - 1], radius=S(r), fill=fill, outline=outline, width=S(width) if outline else 0)

def gradient(w, h, c0, c1, diag=True):
    g = Image.new('RGBA', (w, h))
    px = g.load()
    for yy in range(h):
        for xx in range(w):
            t = ((xx / max(1, w - 1)) + (yy / max(1, h - 1))) / 2 if diag else xx / max(1, w - 1)
            px[xx, yy] = tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(4))
    return g

def paste_grad(x, y, w, h, r, c0, c1, diag=True):
    g = gradient(S(w), S(h), c0, c1, diag)
    m = Image.new('L', (S(w), S(h)), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, S(w) - 1, S(h) - 1], radius=S(r), fill=255)
    img.paste(g, (S(x), S(y)), m)

def text(x, y, s, size=13, color=TEXT, bold=False, sym=False, anchor='lt', clip=None):
    f = font(size, bold, sym)
    d.text((S(x), S(y)), s, font=f, fill=color, anchor=anchor)

def tw(s, size=13, bold=False, sym=False):
    return font(size, bold, sym).getlength(s) / K

def mixed(x, y, parts, size=13, bold=False):
    """parts: [(text, color, sym)] baseline-aligned left to right; returns end x"""
    for s, c, sym in parts:
        f = font(size, bold, sym)
        d.text((S(x), S(y)), s, font=f, fill=c, anchor='ls')
        x += f.getlength(s) / K
    return x

def glow(x, y, w, h, r, color, op, blur):
    layer = Image.new('RGBA', img.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle([S(x), S(y), S(x + w), S(y + h)], radius=S(r), fill=color[:3] + (int(255 * op),))
    layer = layer.filter(ImageFilter.GaussianBlur(S(blur / 2)))
    img.alpha_composite(layer)

def accent_button(x, y, w, h, label, size=13):
    glow(x + 3, y + 5, w - 6, h - 5, 10, ACC0, 0.35, 14)
    paste_grad(x, y, w, h, 10, ACC0, ACC1)
    text(x + w / 2, y + h / 2 + 0.5, label, size, (255, 255, 255, 255), True, anchor='mm')

def ghost_button(x, y, w, h, label, size=13, color=TEXT):
    rrect(x, y, w, h, 10, fill=GHOST, outline=GHOSTB)
    text(x + w / 2, y + h / 2 + 0.5, label, size, color, False, anchor='mm')

def pill(x_right, y, label, accent=False, size=11, h=20):
    w = tw(label, size, accent) + 16
    x = x_right - w
    if accent:
        paste_grad(x, y, w, h, 8, ACC0, ACC1)
        text(x + w / 2, y + h / 2, label, size, TEXT, True, anchor='mm')
    else:
        rrect(x, y, w, h, 8, fill=GHOST)
        text(x + w / 2, y + h / 2, label, size, MUTED, anchor='mm')
    return x

def checkbox(x, y, on=False, s=18):
    if on:
        paste_grad(x, y, s, s, 5, ACC0, ACC1)
        d.line([S(x + 4), S(y + 9), S(x + 7.5), S(y + 12.5), S(x + 14), S(y + 5.5)], fill=(255, 255, 255, 255), width=S(2))
    else:
        rrect(x, y, s, s, 5, fill=GHOST, outline=GHOSTB)

def load(path, w=None, h=None):
    im = Image.open(path).convert('RGBA')
    if w and h: im = im.resize((S(w), S(h)), Image.LANCZOS)
    return im

# ---------------------------------------------------------------- data
cat = json.load(open(ROOT + '/variants.json', encoding='utf-8'))
secs = {s['id']: s for s in cat['sections']}
vmap = {v['id']: v for s in cat['sections'] for v in s['variants']}
TAGW = {'dark': 'тёмный', 'bright': 'яркий', 'light': 'светлый', 'cool': 'холодные тона', 'warm': 'тёплые тона', 'mono': 'монохром', 'neon': 'неон', 'pixel': 'пиксель-арт',
        'retro': 'ретро', 'metal': 'металл', 'glass': 'стекло', 'transparent': 'прозрачный', 'hud': 'интерфейс охотника', 'holo': 'голограмма', 'colorful': 'разноцветный', 'brand': 'цвета брендов'}
PACK = {'shadow': ('2.6.0', 261, 'ready'), 'azure': ('2.6.0', 261, 'ready'), 'neon': ('2.6.0', 261, 'none'), 'white': ('2.6.0', 261, 'ready'), 'black': ('2.6.0', 261, 'ready'),
        'pixel': ('2.6.0', 261, 'none'), 'gold': ('2.6.0', 261, 'ready'), 'glass': ('2.6.0', 261, 'none'), 'system': ('2.6.0', 261, 'ready'), 'holo': ('2.6.0', 261, 'ready'), 'sticker': ('2.6.0', 261, 'ready')}
APPLIED, SELECTED = 'shadow-violet', 'glow-azure'
FAVS = ['glow-azure', 'neon-synthwave', 'metal-gold']
def blurb(v, sub):
    w = [TAGW[t] for t in v.get('tags', []) if t in TAGW]
    return sub + (' · ' + ', '.join(w) if w else '')

# ---------------------------------------------------------------- window chrome
d.rectangle([0, 0, W * K, S(32)], fill=(0, 0, 0, 255))
logo = load(ROOT + '/app/assets/app.png', 16, 16); img.paste(logo, (S(8), S(8)), logo)
text(30, 16, 'Glyphix', 12, TEXT, anchor='lm')
for i, g in enumerate(['—', '❐', '✕']):
    text(W - 138 + i * 46 + 23, 16, g, 12, TEXT, sym=True, anchor='mm')

# ---------------------------------------------------------------- header (y 50..98)
lg = load(ROOT + '/app/assets/logo_tile.png', 48, 48); img.paste(lg, (S(28), S(50)), lg)
gt = gradient(S(110), S(30), rgb('9C92FF'), rgb('6DB0FF'), diag=False)
mask = Image.new('L', gt.size, 0); ImageDraw.Draw(mask).text((0, 0), 'GLYPHIX', font=font(22, True), fill=255)
img.paste(gt, (S(90), S(49)), mask)
gx = 90 + tw('GLYPHIX', 22, True) + 14
cx = [('by F1KS', TEXT, False), ('  ·  Telegram ', MUTED, False), ('@Im_Flawless', rgb('7FB0FF'), False), ('  ·  Discord ', MUTED, False), ('f1ks_', rgb('7FB0FF'), False)]
cw = sum(tw(s, 13, i == 0) for i, (s, c, sy) in enumerate(cx)) + 24
rrect(gx, 52, cw, 26, 13, fill=GHOST, outline=GHOSTB)
x = gx + 12
for i, (s, c, sy) in enumerate(cx):
    f = font(13, i == 0); d.text((S(x), S(65)), s, font=f, fill=c, anchor='lm'); x += f.getlength(s) / K
text(91, 82, 'v3.0.2', 12, MUTED)
adm = 'Без прав администратора'; aw = max(120, tw(adm, 12) + 24)
rrect(W - 28 - aw, 61, aw, 26, 13, fill=GHOST, outline=GHOSTB); text(W - 28 - aw / 2, 74, adm, 12, MUTED, anchor='mm')

# ---------------------------------------------------------------- main grid
MAIN_Y, MAIN_B = 112, 944
LX0, LX1 = 20, 20 + 1254 - 10
RX0, RX1 = 20 + 1254, 1900

# left: title + search + selection bar
text(28, MAIN_Y + 17, 'Стили иконок', 18, TEXT, True, anchor='lm')
sx = LX1 - 6 - 300
rrect(sx, MAIN_Y, 300, 34, 10, fill=GHOST, outline=GHOSTB)
text(sx + 14, MAIN_Y + 17, 'Поиск стиля…', 13, rgb('5F688F'), anchor='lm')
text(28, MAIN_Y + 42 + 16, 'Выбрано: 2', 13, MUTED, anchor='lm')
bx = 28 + tw('Выбрано: 2', 13) + 14
rrect(bx, MAIN_Y + 44, 150, 28, 10, fill=None)
accent_button(bx, MAIN_Y + 44, 150, 28, 'Скачать выбранные', 12)
ghost_button(bx + 160, MAIN_Y + 44, 100, 28, 'Выбрать все', 12)
ghost_button(bx + 270, MAIN_Y + 44, 80, 28, 'Снять', 12)

# sections area (clipped): y 194..944
SEC_Y0 = 194
sec_layer = Image.new('RGBA', img.size, (0, 0, 0, 0))
main_img = img
img = sec_layer; d = ImageDraw.Draw(img)
order = [('fav', None)] + [(s['id'], s) for s in cat['sections']]
y = SEC_Y0 - SCROLL
SEC_W = 1228; SEC_X = 20
CHECKED = {'glow-violet', 'neon-synthwave'}
def card(cx0, cy0, vid, fav_sec=False):
    v = vmap[vid]; sec = secs[[s for s in secs if any(x['id'] == vid for x in secs[s]['variants'])][0]]
    base = v['base']; ver, n, state = PACK.get(base, ('2.6.0', 261, 'none'))
    sel = (vid == SELECTED and not fav_sec) or (vid == SELECTED and fav_sec)
    rrect(cx0, cy0, 288, 250, 14, fill=CARD, outline=None)
    if sel: paste_grad(cx0, cy0, 288, 250, 14, ACC0, ACC1); rrect(cx0 + 1, cy0 + 1, 286, 248, 13, fill=CARD)
    else: rrect(cx0, cy0, 288, 250, 14, fill=CARD, outline=CARDB)
    px, py = cx0 + 11, cy0 + 11
    pv = Image.open(f'{ROOT}/variants/{vid}.jpg').convert('RGBA'); sc = 266 / pv.width
    pv = pv.resize((S(266), int(round(pv.height * sc * K))), Image.LANCZOS)
    top = (pv.height - S(92)) // 2; pv = pv.crop((0, top, S(266), top + S(92)))
    m = Image.new('L', pv.size, 0); ImageDraw.Draw(m).rounded_rectangle([0, 0, pv.width - 1, pv.height - 1], radius=S(10), fill=255)
    img.paste(pv, (S(px), S(py)), m)
    # checkbox + star overlays
    rrect(px + 6, py + 6, 28, 24, 8, fill=(7, 10, 24, 190)); checkbox(px + 11, py + 9, vid in CHECKED)
    rrect(px + 266 - 34, py + 6, 28, 28, 14, fill=(7, 10, 24, 190))
    isfav = vid in FAVS
    text(px + 266 - 20, py + 19, '★' if isfav else '☆', 16, GOLD if isfav else MUTED, sym=True, anchor='mm')
    # name + state pill
    applied = (vid == APPLIED)
    lab = '✓ Применён' if applied else ('Скачан' if state == 'ready' else ('Есть обновление' if state == 'stale' else 'Не скачан'))
    pl = pill(px + 266, py + 92 + 7, lab, applied)
    nm = v['title']
    while tw(nm, 16, True) > pl - px - 10 and len(nm) > 3: nm = nm[:-2]
    text(px + 2, py + 92 + 17, nm, 16, TEXT, True, anchor='lm')
    text(px + 2, py + 92 + 34 + 10, f'F1KS · v{ver} · Иконок: {n}', 12, MUTED, anchor='lm')
    # blurb: two lines max with ellipsis
    words = blurb(v, sec['subtitle']).split(' '); lines = ['']; 
    for wd in words:
        t = (lines[-1] + ' ' + wd).strip()
        if tw(t, 12) <= 262: lines[-1] = t
        else: lines.append(wd)
    if len(lines) > 2:
        l2 = lines[1]
        while tw(l2 + '…', 12) > 262: l2 = l2[:-1]
        lines = [lines[0], l2 + '…']
    for i, ln in enumerate(lines[:2]): text(px + 2, py + 92 + 34 + 20 + 2 + i * 16, ln, 12, MUTED)
    by = py + 92 + 34 + 20 + 36 + 4
    accent_button(px, by, 112, 36, 'Применить')
    if state != 'ready': ghost_button(px + 122, by, 90, 36, 'Скачать')
    if state != 'none' and base != PACK.get(vmap[APPLIED]['base'], ('',))[0] and vmap[APPLIED]['base'] != base:
        rrect(px + 226, by, 40, 36, 10, fill=GHOST, outline=GHOSTB)
        tx, ty = px + 246, by + 18          # trash can
        d.rectangle([S(tx - 6), S(ty - 4), S(tx + 6) - 1, S(ty - 3)], fill=TEXT); d.rectangle([S(tx - 2), S(ty - 6), S(tx + 2) - 1, S(ty - 4)], fill=TEXT)
        d.rounded_rectangle([S(tx - 5), S(ty - 2), S(tx + 5) - 1, S(ty + 8)], radius=S(1.5), outline=TEXT, width=S(1.3))

def section(top, sid, sec):
    global img, d
    fav = sid == 'fav'
    ids = FAVS if fav else [v['id'] for v in sec['variants']]
    rrect(SEC_X, top, SEC_W, 331, 18, fill=rgb('0C1230'), outline=rgb('18224D'))
    # subtle section gradient
    paste_grad(SEC_X + 1, top + 1, SEC_W - 2, 329, 17, rgb('0D1534'), rgb('0A0F26'))
    rrect(SEC_X, top, SEC_W, 331, 18, outline=rgb('18224D'))
    hx = SEC_X + 1 + 16 + 6; hy = top + 1 + 14
    paste_grad(hx, hy + 3, 5, 30, 3, ACC0, ACC1)
    title = '★ Избранное' if fav else sec['title']
    gt = gradient(S(tw(title, 28, True) + 8), S(40), rgb('FFFFFF'), rgb('A9B8FF'), diag=False)
    mk = Image.new('L', gt.size, 0); ImageDraw.Draw(mk).text((0, 0), title, font=font(28, True), fill=255)
    img.paste(gt, (S(hx + 17), S(hy - 1)), mk)
    sub = 'Ваши любимые стили' if fav else sec['subtitle']
    text(hx + 17 + tw(title, 28, True) + 16, hy + 30, sub, 14, MUTED, anchor='ls')
    pill(SEC_X + SEC_W - 1 - 16 - 6, hy + 8, f'Стилей: {len(ids)}', False, 11, 20)
    row_y = top + 1 + 14 + 37 + 8
    vx0 = SEC_X + 1 + 16
    # visible row viewport (clip to 1194 px)
    tmp = Image.new('RGBA', img.size, (0, 0, 0, 0))
    keep = img; img = tmp; d = ImageDraw.Draw(img)
    for i, vid in enumerate(ids):
        card(vx0 + 6 + i * 300, row_y + 6, vid, fav)
    clip = Image.new('L', img.size, 0); ImageDraw.Draw(clip).rectangle([S(vx0), 0, S(vx0 + 1194), img.height], fill=255)
    a = img.getchannel('A'); from PIL import ImageChops; img.putalpha(ImageChops.multiply(a, clip))
    keep.alpha_composite(img); img = keep; d = ImageDraw.Draw(img)
    # overflow arrow(s)
    total = len(ids) * 300
    if total > 1194:
        nx = vx0 + 1194 - 2 - 38; ny = row_y + 6 + 125 - 19
        rrect(nx, ny, 38, 38, 19, fill=rgb('0E1430', 230), outline=rgb('3D4A8C'))
        text(nx + 19, ny + 18, '›', 22, TEXT, anchor='mm')
    return top + 345

for sid, sec in order:
    if y + 345 > SEC_Y0 - 5 and y < MAIN_B:
        section(y, sid, sec)
    y += 345
total_h = 345 * len(order)
# clip sections layer to scroll viewport
clipm = Image.new('L', img.size, 0); ImageDraw.Draw(clipm).rectangle([S(LX0), S(SEC_Y0), S(LX1 - 10), S(MAIN_B)], fill=255)
from PIL import ImageChops
img.putalpha(ImageChops.multiply(img.getchannel('A'), clipm))
main_img.alpha_composite(img); img = main_img; d = ImageDraw.Draw(img)
# vertical scrollbar thumb
vh = MAIN_B - SEC_Y0
th = vh * vh / total_h; ty0 = SEC_Y0 + (vh - th) * (SCROLL / max(1, total_h - vh))
rrect(LX1 - 10 + 2, ty0, 6, th, 4, fill=rgb('2A3366'))

# ---------------------------------------------------------------- right panel
rrect(RX0, MAIN_Y, RX1 - RX0, MAIN_B - MAIN_Y, 14, fill=CARD, outline=CARDB)
px0 = RX0 + 1 + 16; px1 = RX1 - 1 - 10; py = MAIN_Y + 1 + 16
text(px0, py + 13, 'Что поменяется', 17, TEXT, True, anchor='lm')
text(px0, py + 26 + 10, 'Стиль: Glow · Azure', 12.5, MUTED, anchor='lm')
fy = py + 56
chips = [('Все · 87', True), ('Заменятся · 54', False), ('Уже стоят · 21', False), ('Нет в паке · 12', False)]
cxp = px0
for lab, on in chips:
    w = tw(lab, 12) + 26
    if on: paste_grad(cxp, fy, w, 26, 13, ACC0, ACC1)
    else: rrect(cxp, fy, w, 26, 13, fill=GHOST, outline=GHOSTB)
    text(cxp + w / 2, fy + 13, lab, 12, (255, 255, 255, 255) if on else MUTED, anchor='mm'); cxp += w + 8
sy = fy + 32
rrect(px0, sy, px1 - 6 - px0, 32, 10, fill=GHOST, outline=GHOSTB)
text(px0 + 14, sy + 16, 'Поиск приложения…', 13, rgb('5F688F'), anchor='lm')
LIST_Y0 = sy + 42; LIST_Y1 = MAIN_B - 1 - 14 - 56 - 38
rows = [
    ('discord', 'Discord', 'replace', ['Пуск ×2', 'Панель задач', 'Рабочий стол', 'Start11'], 'apply', 'apply', None, False),
    ('telegram', 'Telegram', 'current', ['Пуск', 'Панель задач'], 'apply', 'apply', None, False),
    ('steam', 'Steam', 'replace', ['Пуск', 'Рабочий стол', 'Start11'], 'skip', 'apply', 'Neon · Synthwave', True),
    ('spotify', 'Spotify', 'idle', ['Пуск', 'Панель задач'], 'restore', 'apply', None, False),
    ('notepad', 'Notepad++', 'missing', ['Пуск'], 'apply', 'apply', 'NOSTYLE', True),
    ('chrome', 'Google Chrome', 'replace', ['Пуск', 'Панель задач', 'Рабочий стол'], 'apply', 'apply', None, False),
]
STT = {'replace': ('Заменится', BLUE), 'current': ('Уже стоит', GREEN), 'missing': ('Нет в паке · авто', GOLD), 'idle': ('Вернётся родная', MUTED)}
MODE = {'apply': 'Ставить', 'skip': 'Не трогать', 'restore': 'Родная'}
lay = Image.new('RGBA', img.size, (0, 0, 0, 0)); main_img = img; img = lay; d = ImageDraw.Draw(img)
ry = LIST_Y0
rx, rw = px0, px1 - px0 - 6 - 10
for key, name, st, chips_, im, tm, style, checked in rows:
    rrect(rx, ry, rw, 104, 10, fill=ROW)
    checkbox(rx + 10 + 2, ry + 52 - 9, checked)
    bx0 = rx + 10 + 28
    for k, (ic, ox) in enumerate([('sticker', 0), ('azure', 46 + 6 + 16 + 6)]):
        rrect(bx0 + ox, ry + 29, 46, 46, 9, fill=rgb('0A0F26'))
        p = f'{ROOT}/packs/{ic}/icons/{key}.png'
        if not os.path.exists(p): p = f'{ROOT}/packs/{ic}/icons/obs.png'
        ii = load(p, 36, 36); img.paste(ii, (S(bx0 + ox + 5), S(ry + 34)), ii)
    text(bx0 + 46 + 6 + 8, ry + 52, '→', 16, MUTED, sym=True, anchor='mm')
    dx = rx + 10 + 28 + 118; dw = rw - 20 - 146; dy = ry + 8 + 5
    text(dx, dy + 12, name, 14, TEXT, True, anchor='lm')
    stt, stc = STT[st]
    text(dx + dw, dy + 12, stt, 11.5, stc, True, anchor='rm')
    cxx = dx
    for c in chips_:
        w = tw(c, 11) + 16; rrect(cxx, dy + 24 + 4, w, 18, 7, fill=rgb('1A2350')); text(cxx + w / 2, dy + 24 + 13, c, 11, rgb('AEB7E0'), anchor='mm'); cxx += w + 5
    by = dy + 50 + 1
    def mbtn(x0, lab, mode):
        t1 = lab + ': '; t2 = MODE[mode]; w = tw(t1 + t2 + ' ▾', 11.5) + 20
        fg = {'apply': TEXT, 'skip': rgb('7C86B3'), 'restore': GOLD}[mode]
        rrect(x0, by, w, 26, 8, fill=rgb('0E1430') if mode == 'skip' else GHOST, outline=rgb('5A4A22') if mode == 'restore' else GHOSTB)
        xx = x0 + 10
        xx = mixed(xx, by + 17.5, [(t1, MUTED, False)], 11.5); xx = mixed(xx, by + 17.5, [(t2, fg, False)], 11.5); mixed(xx, by + 17.5, [(' ▾', MUTED, True)], 10)
        return x0 + w + 8
    nx = mbtn(dx, 'Иконка', im); nx = mbtn(nx, 'Плитка', tm)
    if style != 'NOSTYLE':
        room = dx + dw - nx
        cands = ['Стиль: ' + style, 'Стиль: ' + style.split(' · ')[0], 'Стиль'] if style else ['Стиль: авто']
        lab = next((c for c in cands if tw(c + ' ▾', 11.5) + 20 <= room), cands[-1])
        w = tw(lab + ' ▾', 11.5) + 20
        sx0 = dx + dw - w
        rrect(sx0, by, w, 26, 8, fill=GHOST, outline=rgb('4B4690') if style else GHOSTB)
        xx = mixed(sx0 + 10, by + 17.5, [(lab, rgb('B3A9FF') if style else TEXT, False)], 11.5); mixed(xx, by + 17.5, [(' ▾', MUTED, True)], 10)
    ry += 110
clipm = Image.new('L', img.size, 0); ImageDraw.Draw(clipm).rectangle([S(px0 - 2), S(LIST_Y0), S(px1), S(LIST_Y1)], fill=255)
img.putalpha(ImageChops.multiply(img.getchannel('A'), clipm))
main_img.alpha_composite(img); img = main_img; d = ImageDraw.Draw(img)
rrect(px1 - 8, LIST_Y0 + 4, 6, 120, 4, fill=rgb('2A3366'))        # list scrollbar thumb
# selection bar + summary
bar_y = LIST_Y1 + 8
checkbox(px0, bar_y + 6, False)
text(px0 + 26, bar_y + 15, 'Все видимые', 12, MUTED, anchor='lm')
text(px0 + 26 + tw('Все видимые', 12) + 22, bar_y + 15, 'Выбрано: 2 из 87', 12, MUTED, anchor='lm')
rrect(px1 - 6 - 170, bar_y, 170, 30, 10, fill=GHOST, outline=GHOSTB)
text(px1 - 6 - 85, bar_y + 15, 'Откатить выбранные (2)', 12, TEXT, anchor='mm')
sm = ['Приложений: 87 · заменятся: 54 · уже стоят: 21',
      'Общие ярлыки (для всех пользователей) не затрагиваются. Отметьте «Также общие',
      'ярлыки», чтобы включить их (понадобятся права администратора).']
for i, ln in enumerate(sm): text(px0, bar_y + 38 + 8 + i * 16, ln, 12, MUTED)

# ---------------------------------------------------------------- bottom
by0 = MAIN_B + 10 + 4
accent_button(28, by0 + 4, 140, 36, 'Обновить паки')
ghost_button(178, by0 + 4, 130, 36, 'Откатить всё')
ghost_button(318, by0 + 4, 140, 36, 'Открыть папку')
ghost_button(468, by0 + 4, 44, 36, '⋯')
text(W - 28, by0 + 22, 'GitHub', 12, rgb('7F9BFF'), anchor='rm')
cy = by0 + 44 + 3
cxx = 28
for lab, on in [('Перезапустить проводник', True), ('Также общие ярлыки', False), ('Плитки Start11', True), ('Плитки без подписи', False), ('Автоиконки для остальных приложений', True)]:
    checkbox(cxx, cy + 3, on); text(cxx + 26, cy + 12, lab, 13, MUTED, anchor='lm'); cxx += 26 + tw(lab, 13) + 24
py0 = MAIN_B + 10 + 4 + 44 + 30 + 6
d.rectangle([0, S(py0), S(W * 0.31), S(py0 + 4)], fill=ACC0)
paste_grad(0, py0, W * 0.31, 4, 0, ACC0, ACC1, diag=False)
text(28, py0 + 4 + 19, 'Рисую Glow · Azure: 12/40', 13, MUTED, anchor='lm')
text(W - 28 - 88 - 14, py0 + 4 + 19, '31%', 12, rgb('9C92FF'), True, anchor='rm')
ghost_button(W - 28 - 88, py0 + 4 + 6, 88, 26, 'Журнал ▾', 12)

out = img.convert('RGB').resize((int(W * SC), int(H * SC)), Image.LANCZOS)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
out.save(OUT)
print('saved', OUT)
