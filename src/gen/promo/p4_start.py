"""4_start11.jpg - Start-menu-like panel with Start11 tiles in System Blue + Shadow Violet."""
from common import *

canvas = background(glows=[(1500, 140, 900, 340, (70, 50, 200), 0.5), (300, 900, 900, 420, (30, 110, 235), 0.32), (960, 1100, 1200, 260, (90, 50, 200), 0.3)],
                    seed=41, stars=700, vignette=0.5)

# ---- caption
text(canvas, (60, 146), 'Плитки Start11', 'Black', 80, WHITE, grad=((255, 255, 255), (200, 208, 255), True), shadow=(0, 6, 12, .5))
w = text_width('Плитки Start11 ', 'Black', 80)
text(canvas, (60 + w, 146), '— автоматически', 'Black', 80, WHITE, grad=((190, 165, 255), (96, 168, 255), False), glow=((110, 100, 255), 22, 0.7))
brand_lockup(canvas)

# ---- panel
PX, PY, PW, PH = 60, 196, 1800, 846
glow_rect(canvas, PX + 60, PY + 40, PW - 120, PH - 40, 30, (90, 80, 255), 0.30, 60)
glass_panel(canvas, PX, PY, PW, PH, 26, fill=(10, 14, 34), fill_a=0.93, border=(120, 130, 255), border_a=0.35)

# left icon strip
STRIP, LIST = 76, 360
d = Image.new('RGBA', (STRIP, PH - 2), (255, 255, 255, 0)); d.putalpha(Image.new('L', d.size, 14))
paste(canvas, d, (PX + 1, PY + 1))
ss = 4
def strip_icon(kind, cx, cy):
    L = Image.new('RGBA', (48 * ss, 48 * ss), (0, 0, 0, 0)); dd = ImageDraw.Draw(L)
    col = (232, 236, 250, 235); S = lambda *v: [int(a * ss) for a in v]
    if kind == 'menu':
        for yy in (14, 24, 34): dd.rounded_rectangle(S(10, yy - 1.5, 38, yy + 1.5), radius=2 * ss, fill=col)
    elif kind == 'user':
        dd.ellipse(S(17, 8, 31, 22), outline=col, width=3 * ss); dd.arc(S(9, 26, 39, 58), 180, 360, fill=col, width=3 * ss)
    elif kind == 'doc':
        dd.polygon(S(13, 8, 29, 8, 36, 15, 36, 40, 13, 40), outline=col, width=3 * ss); dd.line(S(29, 8, 29, 16, 36, 16), fill=col, width=3 * ss)
    elif kind == 'gear':
        dd.ellipse(S(15, 15, 33, 33), outline=col, width=3 * ss)
        for a in range(0, 360, 45):
            x0 = 24 + 12 * math.cos(math.radians(a)); y0 = 24 + 12 * math.sin(math.radians(a))
            x1 = 24 + 16 * math.cos(math.radians(a)); y1 = 24 + 16 * math.sin(math.radians(a))
            dd.line(S(x0, y0, x1, y1), fill=col, width=4 * ss)
    elif kind == 'power':
        dd.arc(S(11, 11, 37, 37), 300, 240, fill=col, width=3 * ss); dd.line(S(24, 7, 24, 24), fill=col, width=3 * ss)
    paste(canvas, L.resize((48, 48), Image.LANCZOS), (cx - 24, cy - 24))
strip_icon('menu', PX + STRIP // 2, PY + 46)
for k, kind in enumerate(('user', 'doc', 'gear', 'power')):
    strip_icon(kind, PX + STRIP // 2, PY + PH - 46 - (3 - k) * 70)

# app list
LX = PX + STRIP + 28
text(canvas, (LX, PY + 58), 'Все приложения', 'Bold', 22, (235, 238, 255))
text(canvas, (PX + STRIP + LIST - 30, PY + 58), '▾', 'Bold', 18, (150, 160, 210), anchor='r')
LIST_APPS = [('glyphix', 'Glyphix'), ('steam', 'Steam'), ('discord', 'Discord'), ('telegram', 'Telegram'), ('spotify', 'Spotify'),
             ('yandexmusic', 'Яндекс Музыка'), ('vscode', 'Visual Studio Code'), ('obs', 'OBS Studio'), ('chrome', 'Google Chrome'), ('explorer', 'Проводник')]
ly = PY + 92
for k, (app, name) in enumerate(LIST_APPS):
    if k == 1:   # hovered row
        hl = Image.new('RGBA', (LIST - 36, 62), (255, 255, 255, 0)); hl.putalpha(rr_mask(LIST - 36, 62, 8).point(lambda v: int(v * .10)))
        paste(canvas, hl, (LX - 12, ly - 4))
    ic = fit(icon('shadow-violet', app), 48)
    paste(canvas, ic, (LX, ly + 1))
    text(canvas, (LX + 66, ly + 36), name, 'Medium', 21, (225, 229, 248))
    ly += 66
# search box bottom of the list
sb = Image.new('RGBA', (LIST - 36, 50), (255, 255, 255, 0)); sb.putalpha(rr_mask(LIST - 36, 50, 8).point(lambda v: int(v * .10)))
paste(canvas, sb, (LX - 12, PY + PH - 84))
L = Image.new('RGBA', (40 * 4, 40 * 4), (0, 0, 0, 0)); dd = ImageDraw.Draw(L)
dd.ellipse([10 * 4, 6 * 4, 28 * 4, 24 * 4], outline=(200, 206, 230, 240), width=3 * 4); dd.line([(10 * 4, 28 * 4), (5 * 4, 33 * 4)], fill=(200, 206, 230, 240), width=3 * 4)
paste(canvas, L.resize((40, 40), Image.LANCZOS), (LX - 2, PY + PH - 79))
text(canvas, (LX + 44, PY + PH - 51), 'Поиск программ и файлов', 'Medium', 17, (150, 158, 195))
# divider
dv = Image.new('RGBA', (2, PH - 60), (255, 255, 255, 18)); paste(canvas, dv, (PX + STRIP + LIST, PY + 30))

# ---- tiles
U, G = 176, 10
TX0 = PX + STRIP + LIST + 58
TY0 = PY + 104

def tile_at(vid, app, c, r, w=1, h=1, named=True, ox=0):
    x, y = ox + c * (U + G), TY0 + r * (U + G)
    sw, sh = w * U + (w - 1) * G, h * U + (h - 1) * G
    t = rtile(vid, app, sw, named=named, radius=10)
    col = avg_color(tile(vid, app))
    glow_alpha(canvas, t, (x, y), col, .30, 14)
    drop_shadow(canvas, x + 4, y + 4, sw - 8, sh - 8, 8, blur=8, dy=6, opacity=.5)
    paste(canvas, t, (x, y))

GCOL = 3 * U + 2 * G
GAP_COLS = 110
for gi, (title, vid, tag, layout) in enumerate([
        ('Игры', 'system-blue', 'System · Blue',
         [('steam', 0, 0, 2, 2), ('epicgames', 2, 0, 1, 1), ('battlenet', 2, 1, 1, 1), ('cs2', 0, 2, 1, 1), ('minecraft', 1, 2, 1, 1), ('roblox', 2, 2, 1, 1),
          ('valorant', 0, 3, 1, 1), ('dota2', 1, 3, 1, 1), ('playstation', 2, 3, 1, 1)]),
        ('Каждый день', 'shadow-violet', 'Shadow · Violet',
         [('telegram', 0, 0, 1, 1), ('whatsapp', 0, 1, 1, 1), ('discord', 1, 0, 2, 2), ('spotify', 0, 2, 1, 1), ('yandexmusic', 1, 2, 1, 1), ('youtube', 2, 2, 1, 1),
          ('obs', 0, 3, 1, 1), ('vscode', 1, 3, 1, 1), ('chrome', 2, 3, 1, 1)])]):
    ox = TX0 + gi * (GCOL + GAP_COLS)
    text(canvas, (ox, PY + 62), title, 'Bold', 24, (235, 238, 255))
    tw_ = text_width(tag, 'SemiBold', 15) + 24
    pill(canvas, ox + GCOL - int(tw_), PY + 38, int(tw_), 34, (38, 48, 108), 0.85, (130, 140, 255), 0.5)
    text(canvas, (ox + GCOL - tw_ / 2, PY + 60), tag, 'SemiBold', 15, (210, 216, 255), anchor='m')
    for app, c, r, w_, h_ in layout:
        tile_at(vid, app, c, r, w_, h_, ox=ox)

finish(canvas, '4_start11.jpg')
