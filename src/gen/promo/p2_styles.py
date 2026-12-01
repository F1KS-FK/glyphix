"""2_styles.jpg - 11 styles / 49 colours grid."""
from common import *

def plural_colors(n):
    return f'{n} цвет' + ('' if n == 1 else ('а' if 2 <= n <= 4 else 'ов'))

canvas = background(glows=[(300, 80, 800, 300, (70, 50, 200), 0.55), (1650, 150, 700, 320, (40, 100, 235), 0.30), (960, 1080, 1300, 320, (80, 50, 190), 0.30)],
                    seed=21, stars=700, vignette=0.5)

# ---- header
x = 60
w1 = text(canvas, (x, 150), '11', 'Black', 92, WHITE, grad=((190, 165, 255), (96, 168, 255), False), glow=((110, 100, 255), 22, 0.7))
x += w1 + 20
w2 = text(canvas, (x, 150), 'стилей', 'Black', 92, WHITE, grad=((255, 255, 255), (200, 208, 255), True), shadow=(0, 6, 12, .5))
x += w2 + 28
text(canvas, (x, 150), '·', 'Black', 92, (130, 120, 255))
x += 62
w3 = text(canvas, (x, 150), '49', 'Black', 92, WHITE, grad=((190, 165, 255), (96, 168, 255), False), glow=((110, 100, 255), 22, 0.7))
x += w3 + 20
text(canvas, (x, 150), 'цветов', 'Black', 92, WHITE, grad=((255, 255, 255), (200, 208, 255), True), shadow=(0, 6, 12, .5))
brand_lockup(canvas)

# ---- cards
SUB = {'shadow': 'Чёрные глифы с цветной аурой', 'glow': 'Светящиеся цветные глифы', 'mono': 'Строгие однотонные иконки',
       'neon': 'Неоновые рамки и свечение', 'pixel': 'Пиксель-арт, как в старых играх', 'metal': 'Золото, серебро и хром',
       'glass': 'Прозрачное и матовое стекло', 'system': 'Интерфейс охотника, как в Solo Leveling', 'holo': 'Голографический перелив',
       'sticker': 'Яркие стикеры с обводкой', 'brand': 'Каждая иконка в цвете бренда'}
APP = {'shadow': 'discord', 'glow': 'telegram', 'mono': 'steam', 'neon': 'steam', 'pixel': 'discord', 'metal': 'spotify',
       'glass': 'chrome', 'system': 'discord'}
CUSTOM = {
    'holo': [('holo-holo', a) for a in ('discord', 'telegram', 'steam', 'spotify')],
    'sticker': [('sticker-sticker', 'discord'), ('sticker-sticker', 'steam'), ('sticker-pastel', 'discord'), ('sticker-pastel', 'steam')],
    'brand': [('brand-glow', 'spotify'), ('brand-glow', 'roblox'), ('brand-neon', 'twitch'), ('brand-neon', 'valorant'), ('brand-sticker', 'minecraft'), ('brand-sticker', 'youtube')],
}
ORDER = ['shadow', 'glow', 'mono', 'neon', 'pixel', 'metal', 'glass', 'system', 'holo', 'sticker', 'brand']

CW, CH, GAP = 580, 192, 30
X0, Y0, RG = 60, 198, 22
TS, TG = 78, 8
total = 0
for i in range(12):
    r, c = divmod(i, 3)
    x, y = X0 + c * (CW + GAP), Y0 + r * (CH + RG)
    if i == 11:
        glass_panel(canvas, x, y, CW, CH, 26, fill=(40, 30, 110), fill_a=0.55, border=(150, 130, 255), border_a=0.45)
        lg = logo('tile', 124)
        glow_rect(canvas, x + 34, y + 34, 124, 124, 28, (120, 90, 255), 0.7, 26)
        paste(canvas, lg, (x + 34, y + 34))
        text(canvas, (x + 188, y + 94), 'Любой стиль', 'ExtraBold', 34, WHITE)
        text(canvas, (x + 188, y + 136), 'в один клик', 'ExtraBold', 34, WHITE, grad=((180, 150, 255), (90, 170, 255), False), glow=((110, 100, 255), 8, .5))
        continue
    sid = ORDER[i]; sec = SEC[sid]
    pairs = CUSTOM.get(sid) or [(v['id'], APP[sid]) for v in sec['variants']]
    nvar = len(sec['variants'])
    total += nvar
    first = tile(pairs[0][0], pairs[0][1])
    acc = avg_color(first)
    glass_panel(canvas, x, y, CW, CH, 26)
    glow_rect(canvas, x + 20, y - 6, 220, 40, 20, acc, 0.16, 40)
    text(canvas, (x + 30, y + 52), sec['title'], 'Black', 34, WHITE, shadow=(0, 3, 6, .5))
    text(canvas, (x + 30, y + 80), SUB[sid], 'Medium', 17, (150, 160, 210))
    lab = plural_colors(nvar)
    lw = text_width(lab, 'SemiBold', 16) + 28
    pill(canvas, x + CW - 30 - int(lw), y + 26, int(lw), 32, (38, 48, 108), 0.85, (130, 140, 255), 0.5)
    text(canvas, (x + CW - 30 - lw / 2, y + 47), lab, 'SemiBold', 16, (210, 216, 255), anchor='m')
    for k, (vid, app) in enumerate(pairs):
        tx, ty = x + 30 + k * (TS + TG), y + 98
        t = rtile(vid, app, TS, radius=14)
        glow_alpha(canvas, t, (tx, ty), avg_color(tile(vid, app)), 0.38, 9)
        drop_shadow(canvas, tx + 3, ty + 3, TS - 6, TS - 6, 12, blur=6, dy=5, opacity=.5)
        paste(canvas, t, (tx, ty))
print('variants shown cards', total)
finish(canvas, '2_styles.jpg')
