import sys, os
from PIL import Image, ImageDraw, ImageFont
src, outp = sys.argv[1], sys.argv[2]
styles = sys.argv[3].split(','); names = sys.argv[4].split(',')
F = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
font = ImageFont.truetype(F, 22); small = ImageFont.truetype(F, 15)
BIG, TB = 144, 32
W = 260 + len(names) * (BIG + 30) + 40
rowh = BIG + 90
H = 40 + rowh * len(styles)
img = Image.new('RGB', (W, H), (8, 14, 32))
d = ImageDraw.Draw(img)
for r, st in enumerate(styles):
    y = 30 + r * rowh
    d.text((24, y + BIG//2 - 14), st.upper(), fill=(170, 210, 255), font=font)
    # taskbar strip (actual-ish size 32px on 48px bar)
    bx = 260
    d.rounded_rectangle((bx - 10, y + BIG + 18, bx - 10 + len(names) * 52 + 14, y + BIG + 18 + 48), 6, fill=(13, 27, 58))
    for i, n in enumerate(names):
        ic = Image.open(f'{src}/{st}/{n}.png').convert('RGBA')
        img.paste(ic.resize((BIG, BIG), Image.LANCZOS), (bx + i * (BIG + 30), y), ic.resize((BIG, BIG), Image.LANCZOS))
        t = ic.resize((TB, TB), Image.LANCZOS)
        img.paste(t, (bx + i * 52, y + BIG + 26), t)
    d.text((bx + len(names) * 52 + 20, y + BIG + 32), '<- так на панели задач (32 px)', fill=(110, 140, 190), font=small)
img.save(outp)
