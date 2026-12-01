"""3_taskbar.jpg - the same Windows 10 taskbar in four styles."""
from common import *

APPS = ['explorer', 'chrome', 'telegram', 'discord', 'steam', 'spotify', 'yandexmusic', 'vscode', 'obs', 'glyphix']
RUNNING = {'explorer', 'chrome', 'discord', 'spotify', 'vscode'}
STYLES = [  # variant, accent glow, hovered app
    ('shadow-violet', (120, 90, 255), 'Shadow', 'Violet', 'Чёрные глифы с цветной аурой'),
    ('glow-azure', (60, 160, 255), 'Glow', 'Azure', 'Светящиеся цветные глифы'),
    ('neon-synthwave', (235, 70, 220), 'Neon', 'Synthwave', 'Неоновые рамки и свечение'),
    ('metal-gold', (255, 190, 70), 'Metal', 'Gold', 'Золото, серебро и хром'),
]

SW, SH = 1780, 88            # taskbar strip

def line(d, pts, w, col): d.line(pts, fill=col, width=w, joint='curve')

def tray_glyphs(canvas, x_right, y, accent):
    """system tray: chevron, network, speaker, РУС, clock, notification"""
    ss = 4
    L = Image.new('RGBA', (420 * ss, SH * ss), (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    col = (235, 238, 250, 235)
    def S(*v): return [int(a * ss) for a in v]
    # chevron ^ at x=22
    line(d, S(10, 50, 22, 38, 34, 50), 3 * ss, col)
    # network (wifi) at x=86
    cxw = 92
    for r in (22, 15, 8):
        d.arc(S(cxw - r, 58 - r, cxw + r, 58 + r), 225, 315, fill=col, width=3 * ss)
    d.ellipse(S(cxw - 3, 55, cxw + 3, 61), fill=col)
    # speaker at x=148
    sx = 146
    d.polygon(S(sx, 38, sx + 9, 38, sx + 20, 28, sx + 20, 62, sx + 9, 50, sx, 50), fill=col)
    d.arc(S(sx + 14, 33, sx + 34, 57), 300, 60, fill=col, width=3 * ss)
    d.arc(S(sx + 20, 26, sx + 44, 64), 305, 55, fill=col, width=3 * ss)
    L = L.resize((420, SH), Image.LANCZOS)
    paste(canvas, L, (x_right - 420, y))
    text(canvas, (x_right - 420 + 218, y + 52), 'РУС', 'Medium', 19, (232, 236, 250), anchor='m')
    text(canvas, (x_right - 420 + 322, y + 40), '21:47', 'Medium', 19, (240, 242, 252), anchor='m')
    text(canvas, (x_right - 420 + 322, y + 65), '24.11.2026', 'Medium', 17, (225, 229, 245), anchor='m')
    # notification bubble
    L2 = Image.new('RGBA', (60 * ss, SH * ss), (0, 0, 0, 0)); d2 = ImageDraw.Draw(L2)
    d2.rounded_rectangle(S(12, 28, 44, 54), radius=3 * ss, outline=col, width=3 * ss)
    d2.polygon(S(20, 54, 20, 64, 29, 54), fill=col)
    paste(canvas, L2.resize((60, SH), Image.LANCZOS), (x_right - 60, y))

def taskbar(canvas, x, y, vid, accent):
    # glow under the bar in the style's colour
    glow_rect(canvas, x + 40, y + 10, SW - 80, SH, 30, accent, 0.28, 34)
    # bar: dark acrylic
    m = rr_mask(SW, SH, 14)
    bar = Image.new('RGBA', (SW, SH), (14, 16, 28, 255))
    tint = hgrad(SW, SH, tuple(int(c * .22) for c in accent), (8, 10, 20), False).convert('RGBA')
    tint.putalpha(110)
    bar.alpha_composite(tint)
    bar.putalpha(m.point(lambda v: int(v * 0.97)))
    drop_shadow(canvas, x, y, SW, SH, 14, blur=18, dy=10, opacity=.55)
    paste(canvas, bar, (x, y))
    # top hairline + border
    bm = Image.new('L', (SW * 2, SH * 2), 0)
    ImageDraw.Draw(bm).rounded_rectangle([0, 0, SW * 2 - 1, SH * 2 - 1], radius=28, outline=255, width=2)
    bm = bm.resize((SW, SH), Image.LANCZOS).point(lambda v: int(v * .30))
    bb = Image.new('RGBA', (SW, SH), tuple(min(255, int(c * .6 + 120)) for c in accent) + (0,)); bb.putalpha(bm)
    paste(canvas, bb, (x, y))

    # start button (Windows logo)
    sx, sy = x + 22, y + SH // 2
    ss = 4
    L = Image.new('RGBA', (60 * ss, 60 * ss), (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    g = 3
    for (a, b, c, e) in ((6, 8, 28, 28), (31, 5, 56, 28), (6, 32, 28, 55), (31, 32, 56, 56)):
        d.rectangle([a * ss, b * ss, c * ss, e * ss], fill=(255, 255, 255, 245))
    paste(canvas, L.resize((60, 60), Image.LANCZOS).resize((34, 34), Image.LANCZOS), (x + 32, y + SH // 2 - 17))
    # search box
    bx, bw = x + 90, 346
    sb = Image.new('RGBA', (bw, 56), (255, 255, 255, 0))
    sm = rr_mask(bw, 56, 6)
    fillc = Image.new('RGBA', (bw, 56), (255, 255, 255, 30)); fillc.putalpha(sm.point(lambda v: int(v * .12)))
    paste(canvas, fillc, (bx, y + 16))
    # magnifier
    L = Image.new('RGBA', (40 * ss, 40 * ss), (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    d.ellipse([10 * ss, 6 * ss, 28 * ss, 24 * ss], outline=(235, 238, 250, 240), width=3 * ss)
    d.line([(10 * ss, 28 * ss), (5 * ss, 33 * ss)], fill=(235, 238, 250, 240), width=3 * ss)
    paste(canvas, L.resize((40, 40), Image.LANCZOS), (bx + 8, y + 24))
    text(canvas, (bx + 50, y + 49), 'Введите здесь текст для поиска', 'Medium', 16, (190, 196, 220))
    # task view
    tx = bx + bw + 14
    L = Image.new('RGBA', (60 * ss, 60 * ss), (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    d.rectangle([17 * ss, 15 * ss, 43 * ss, 45 * ss], outline=(235, 238, 250, 235), width=3 * ss)
    d.rectangle([6 * ss, 21 * ss, 10 * ss, 39 * ss], fill=(235, 238, 250, 235)); d.rectangle([50 * ss, 21 * ss, 54 * ss, 39 * ss], fill=(235, 238, 250, 235))
    paste(canvas, L.resize((60, 60), Image.LANCZOS), (tx + 4, y + SH // 2 - 30))
    # app icons
    ix0 = tx + 70
    CELL, IS = 82, 60
    for k, app in enumerate(APPS):
        cxl = ix0 + k * CELL
        if app == 'glyphix':    # hovered / active look
            hl = Image.new('RGBA', (CELL, SH), (255, 255, 255, 0)); hl.putalpha(Image.new('L', (CELL, SH), 34))
            paste(canvas, hl, (cxl, y))
        ic = fit(icon(vid, app), IS)
        iy = y + (SH - IS) // 2 - 4
        glow_alpha(canvas, ic, (cxl + (CELL - IS) // 2, iy), avg_color(icon(vid, app)), .22, 8)
        paste(canvas, ic, (cxl + (CELL - IS) // 2, iy))
        if app in RUNNING or app == 'glyphix':
            uw = 36 if app != 'glyphix' else 48
            ul = Image.new('RGBA', (uw, 4), tuple(min(255, int(c * .55 + 115)) for c in accent) + (255,))
            ul.putalpha(rr_mask(uw, 4, 2))
            glow_rect(canvas, cxl + (CELL - uw) // 2, y + SH - 9, uw, 4, 2, accent, .8, 5)
            paste(canvas, ul, (cxl + (CELL - uw) // 2, y + SH - 9))
    tray_glyphs(canvas, x + SW - 18, y, accent)

canvas = background(glows=[(1500, 120, 900, 320, (70, 50, 200), 0.5), (200, 700, 800, 500, (40, 100, 230), 0.28), (1000, 1100, 1200, 280, (90, 50, 200), 0.3)],
                    seed=31, stars=700, vignette=0.5)

text(canvas, (60, 150), 'Вся система', 'Black', 88, WHITE, grad=((255, 255, 255), (200, 208, 255), True), shadow=(0, 6, 12, .5))
w = text_width('Вся система ', 'Black', 88)
text(canvas, (60 + w, 150), 'в одном стиле', 'Black', 88, WHITE, grad=((190, 165, 255), (96, 168, 255), False), glow=((110, 100, 255), 22, 0.7))
brand_lockup(canvas)

BX = (W - SW) // 2
y = 218
for vid, acc, t1, t2, sub in STYLES:
    # label row
    dotc = acc
    d = Image.new('RGBA', (30, 30), (0, 0, 0, 0)); ImageDraw.Draw(d).ellipse([7, 7, 23, 23], fill=tuple(acc) + (255,))
    glow_alpha(canvas, d, (BX + 2, y - 8), acc, 1.0, 8)
    paste(canvas, d, (BX + 2, y - 8))
    wt = text(canvas, (BX + 40, y + 20), t1, 'Black', 32, WHITE)
    wt2 = text(canvas, (BX + 40 + wt + 12, y + 20), t2, 'Black', 32, WHITE, grad=(tuple(min(255, int(c * .5 + 130)) for c in acc), tuple(min(255, int(c * .3 + 170)) for c in acc), False), glow=(acc, 8, .5))
    text(canvas, (BX + SW - 4, y + 20), sub, 'Medium', 20, (150, 160, 210), anchor='r')
    taskbar(canvas, BX, y + 42, vid, acc)
    y += 182

cxp = 0
labels = ['Панель задач', 'Рабочий стол', 'Меню Пуск', 'Плитки Start11']
tot = sum(text_width(l, 'SemiBold', 22) + 44 + 14 for l in labels) - 14
cx_ = (W - tot) // 2
for lab in labels:
    cx_ += chip(canvas, int(cx_), 962, lab, 22, 'SemiBold', dot=(130, 120, 255)) + 14
finish(canvas, '3_taskbar.jpg')
