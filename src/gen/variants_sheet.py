"""Contact sheet / preview renderer for variants (uses variants.py). usage: python gen/variants_sheet.py <repo> <out.png> [variantId ...]"""
import sys, os, json
import numpy as np
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import variants as V

ICONS = ['telegram', 'discord', 'steam', 'spotify', 'chrome', 'yandexmusic', 'vscode', 'glyphix']
FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
_cache = {}

def base_img(repo, base, kind, name):
    k = (base, kind, name)
    if k not in _cache:
        p = {'icon': f'{repo}/packs/{base}/icons/{name}.png', 'tile': f'{repo}/packs/{base}/tiles/{name}.jpg',
             'tile0': f'{repo}/packs/{base}/tiles_noname/{name}.jpg'}[kind]
        _cache[k] = np.asarray(Image.open(p).convert('RGBA')).copy()
    return _cache[k]

def render(repo, cat, var, kind, name):
    px = base_img(repo, var['base'], kind, name)
    brand = cat['brand_colors'].get(name)
    return Image.fromarray(V.apply_ops(px, var['ops'], 'tile' if kind != 'icon' else 'icon', brand))

def sheet(repo, cat, ids, out, isz=104, tsz=118):
    rows = []
    for sec in cat['sections']:
        for v in sec['variants']:
            if not ids or v['id'] in ids: rows.append((sec, v))
    f = ImageFont.truetype(FONT, 17); f2 = ImageFont.truetype(FONT, 12)
    rh = max(isz, tsz) + 14; lw = 190
    W = lw + len(ICONS) * (isz + 8) + 12 + (tsz + 8) + 10
    img = Image.new('RGB', (W, rh * len(rows) + 10), (22, 22, 28)); d = ImageDraw.Draw(img)
    for r, (sec, v) in enumerate(rows):
        y = 8 + r * rh
        d.rectangle((lw - 6, y - 4, W, y + rh - 10), fill=(16, 16, 22))
        d.text((10, y + 20), sec['title'], fill=(140, 150, 175), font=f2)
        d.text((10, y + 38), v['title'], fill=(235, 235, 245), font=f)
        d.text((10, y + 62), v['id'], fill=(110, 115, 135), font=f2)
        x = lw
        for n in ICONS:
            ic = render(repo, cat, v, 'icon', n).resize((isz, isz), Image.LANCZOS)
            img.paste(ic, (x, y), ic); x += isz + 8
        x += 12
        for n in ('spotify',):
            t = render(repo, cat, v, 'tile', n).convert('RGB').resize((tsz, tsz), Image.LANCZOS)
            img.paste(t, (x, y)); x += tsz + 8
    img.save(out)
    return img

if __name__ == '__main__':
    repo, out = sys.argv[1], sys.argv[2]
    cat = json.load(open(f'{repo}/variants.json', encoding='utf-8'))
    sheet(repo, cat, set(sys.argv[3:]), out)
