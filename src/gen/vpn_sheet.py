"""Contact sheet for the 2.6.0 VPN/proxy additions: icons in 6 styles + Yandex Music .ico frames old vs new (x4 NEAREST).
usage: venv/bin/python gen/vpn_sheet.py <repo> <old_ico_dir> <out.png>   (old_ico_dir holds <style>_yandexmusic.ico from before the fix)"""
import sys, os
from PIL import Image, ImageDraw, ImageFont
repo, old, out = sys.argv[1:4]
STY = ['shadow', 'azure', 'white', 'black', 'pixel', 'sticker']
IDS = ['v2raytun', 'throne', 'flclash', 'karing', 'clashparty', 'nyanpasu', 'guiforclash', 'guiforsingbox', 'invisibleman',
       'shadowsocks', 'koalaclash', 'clashforwindows', 'nekobox', 'yandexmusic']
NAMES = {'v2raytun': 'v2RayTun', 'throne': 'Throne', 'flclash': 'FlClash', 'karing': 'Karing', 'clashparty': 'Clash Party', 'nyanpasu': 'Nyanpasu',
         'guiforclash': 'GUI.for.Clash', 'guiforsingbox': 'GUI.for.SingBox', 'invisibleman': 'Invisible Man', 'shadowsocks': 'Shadowsocks',
         'koalaclash': 'Koala Clash', 'clashforwindows': 'Clash for Windows', 'nekobox': 'NekoBox', 'yandexmusic': 'Яндекс Музыка'}
FONT = '/usr/share/fonts/opentype/montserrat/Montserrat-ExtraBold.otf'
f12 = ImageFont.truetype(FONT, 13); f16 = ImageFont.truetype(FONT, 17)
BG = (28, 30, 36, 255)
CELL, LBL = 92, 150
rows = len(IDS)
W1 = LBL + CELL * len(STY) + 10
H1 = 44 + rows * (CELL + 4)
Z = 4; SZ = (16, 24, 32, 48)
fw = sum(s * Z + 6 for s in SZ)
W2 = fw * 2 + 20; RH = 48 * Z + 30
H = max(H1, 40 + len(STY) * RH)
sheet = Image.new('RGBA', (W1 + W2 + 20, H), (46, 48, 54, 255))
d = ImageDraw.Draw(sheet)
d.text((10, 4), 'new / changed icons, 128 px', font=f16, fill=(255, 255, 255, 255))
for j, st in enumerate(STY): d.text((LBL + j * CELL + 8, 26), st, font=f12, fill=(255, 220, 90, 255))
for i, a in enumerate(IDS):
    y = 44 + i * (CELL + 4)
    d.text((8, y + CELL // 2 - 8), NAMES[a], font=f12, fill=(235, 235, 235, 255))
    for j, st in enumerate(STY):
        d.rectangle((LBL + j * CELL, y, LBL + (j + 1) * CELL - 4, y + CELL), fill=BG)
        ic = Image.open(f'{repo}/packs/{st}/icons/{a}.png').convert('RGBA').resize((CELL - 12, CELL - 12), Image.LANCZOS)
        sheet.alpha_composite(ic, (LBL + j * CELL + 4, y + 6))
x0 = W1 + 20
d.text((x0, 6), 'Яндекс Музыка .ico 16/24/32/48 x4 nearest:  old (left)  |  new (right)', font=f16, fill=(255, 255, 255, 255))
for j, st in enumerate(STY):
    y = 40 + j * RH
    d.text((x0, y - 16), st, font=f12, fill=(255, 220, 90, 255))
    for k, src in enumerate((f'{old}/{st}_yandexmusic.ico', f'{repo}/packs/{st}/icons/yandexmusic.ico')):
        ico = Image.open(src); x = x0 + k * (fw + 20)
        d.rectangle((x - 2, y, x + fw, y + 48 * Z + 4), fill=BG)
        for s in SZ:
            fr = ico.ico.getimage((s, s)).convert('RGBA').resize((s * Z, s * Z), Image.NEAREST)
            sheet.alpha_composite(fr, (x, y + 2 + (48 * Z - s * Z) // 2)); x += s * Z + 6
sheet.convert('RGB').save(out, optimize=True)
print(out, sheet.size, os.path.getsize(out) // 1024, 'KB')
