"""Card previews work/repo/variants/<id>.jpg (1200x420, same layout as packs/<id>/preview.png).
usage: python gen/variants_previews.py [repo] [variantId ...]"""
import sys, os, json, io
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import variants as V

SHOW = ['telegram', 'discord', 'steam', 'roblox', 'spotify', 'chrome']
BAR = ['telegram', 'discord', 'chrome', 'steam', 'spotify', 'yandexmusic', 'obs', 'explorer', 'taskmgr', 'gemini', 'roblox', 'minecraft', 'cs2', 'notion']
MAXKB = 80

def save_jpg(img, path, limit=MAXKB * 1024):
    for q in range(92, 40, -3):
        b = io.BytesIO(); img.convert('RGB').save(b, 'JPEG', quality=q, optimize=True, subsampling=0 if q > 85 else 2)
        if b.tell() <= limit: break
    open(path, 'wb').write(b.getvalue()); return q, b.tell()

def make(repo, cat, v):
    base = f"{repo}/packs/{v['base']}"
    prev = Image.open(f'{base}/preview.png').convert('RGB')
    brand = v['id'].startswith('brand-')
    if not v['ops']:
        return prev
    if not brand:
        return Image.fromarray(V.apply_ops(np.asarray(prev), v['ops'], 'tile')[..., :3])
    img = prev.convert('RGBA')
    strip = prev.getpixel((44, 304))
    img.paste(Image.new('RGBA', (1120, 70), strip + (255,)), (40, 300))
    bc = cat['brand_colors']
    for i, a in enumerate(SHOW):
        t = np.asarray(Image.open(f'{base}/tiles_noname/{a}.jpg').convert('RGBA'))
        t = Image.fromarray(V.apply_ops(t, v['ops'], 'tile', bc[a])).resize((160, 160), Image.LANCZOS)
        img.paste(t, (52 + i * 185, 60))
    for i, a in enumerate(BAR):
        ic = np.asarray(Image.open(f'{base}/icons/{a}.png').convert('RGBA'))
        ic = Image.fromarray(V.apply_ops(ic, v['ops'], 'icon', bc[a])).resize((40, 40), Image.LANCZOS)
        img.paste(ic, (66 + i * 76, 315), ic)
    return img.convert('RGB')

if __name__ == '__main__':
    repo = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'work', 'repo')
    only = set(sys.argv[2:])
    cat = json.load(open(f'{repo}/variants.json', encoding='utf-8'))
    os.makedirs(f'{repo}/variants', exist_ok=True)
    tot = 0
    for s in cat['sections']:
        for v in s['variants']:
            if only and v['id'] not in only: continue
            q, n = save_jpg(make(repo, cat, v), f"{repo}/{v['preview']}")
            tot += n; print(v['id'], q, n // 1024, 'KB')
    print('total KB', tot // 1024)
