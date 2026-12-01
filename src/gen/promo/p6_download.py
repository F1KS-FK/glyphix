"""6_download.jpg - where to download: GitHub address as text + QR code + 3 steps (for chats that block links)."""
import qrcode
from common import *

URL = 'https://github.com/F1KS-FK/glyphix'

canvas = background(glows=[(1450, 520, 760, 520, (80, 60, 230), 0.55), (260, 980, 900, 380, (30, 110, 235), 0.30), (900, 80, 1100, 240, (90, 50, 200), 0.28)],
                    seed=63, stars=750, vignette=0.5)

# ---- caption
text(canvas, (60, 146), 'Где скачать', 'Black', 80, WHITE, grad=((255, 255, 255), (200, 208, 255), True), shadow=(0, 6, 12, .5))
brand_lockup(canvas)

# ---- left: address + steps
LX = 60
glass_panel(canvas, LX, 220, 1060, 800, 26, fill=(12, 17, 42), fill_a=0.9, border=(120, 130, 255), border_a=0.32)
text(canvas, (LX + 56, 310), 'Открой GitHub:', 'SemiBold', 34, MUTED)
text(canvas, (LX + 56, 404), 'github.com/F1KS-FK/glyphix', 'Black', 62, WHITE,
     grad=((205, 190, 255), (110, 175, 255), False), glow=((110, 100, 255), 18, 0.55))
text(canvas, (LX + 56, 462), 'или найди в поиске GitHub:  F1KS-FK glyphix', 'Medium', 30, MUTED)

steps = [('1', 'Справа нажми «Releases»'),
         ('2', 'Скачай GlyphixSetup.exe'),
         ('3', 'Запусти → «Установить»')]
y = 560
for n, s in steps:
    glow_rect(canvas, LX + 56, y, 84, 84, 22, (110, 90, 255), 0.45, 16)
    pill(canvas, LX + 56, y, 84, 84, (40, 46, 120), 0.95, border=(150, 150, 255), border_a=0.6)
    text(canvas, (LX + 98, y + 60), n, 'Black', 44, WHITE, anchor='m')
    text(canvas, (LX + 170, y + 58), s, 'Bold', 44, WHITE)
    y += 120

text(canvas, (LX + 56, 940), 'Если SmartScreen ругнётся (файл без подписи):', 'Medium', 26, MUTED)
text(canvas, (LX + 56, 980), '«Подробнее» → «Выполнить в любом случае»', 'SemiBold', 26, (205, 212, 255))

# ---- right: QR
QS = 560
qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_H, box_size=10, border=2)
qr.add_data(URL); qr.make(fit=True)
q = qr.make_image(fill_color=(10, 14, 34), back_color=(245, 247, 255)).convert('RGBA').resize((QS, QS), Image.NEAREST)
QX, QY = 1240, 300
glow_rect(canvas, QX - 10, QY - 10, QS + 20, QS + 20, 34, (120, 100, 255), 0.65, 40)
canvas.alpha_composite(rounded(q, 28), (QX, QY))
lg = logo('tile', 96)
canvas.alpha_composite(rounded(Image.new('RGBA', (120, 120), (245, 247, 255, 255)), 24), (QX + QS // 2 - 60, QY + QS // 2 - 60))
paste(canvas, lg, (QX + QS // 2 - 48, QY + QS // 2 - 48))
text(canvas, (QX + QS // 2, QY + QS + 76), 'Наведи камеру телефона', 'SemiBold', 32, MUTED, anchor='m')

finish(canvas, '6_download.jpg')
