"""Build all Glyphix packs (styles x apps) + index.json into a staging repo dir.
usage: venv/bin/python gen/build_packs.py <repo_dir>"""
import sys, os, json, zlib, hashlib, datetime
from multiprocessing import Pool
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1]; sys.argv = sys.argv[:1]
import shadow as sh, styles
from apps import APPS as _ALL_APPS
from custom_glyphs import CUSTOM
from logos import LOGOS
# Бренды без настоящего логотипа пока не кладём в паки (самодельный значок для бренда владелец не хочет):
# их закроют автоиконки (родная иконка, перекрашенная в стиль) или настоящие логотипы позже (бэклог).
PACK_SKIP = set('''hoyoplay genshin starrail zzz apex cod overwatch gta5 forza tarkov warthunder destiny2 poe hearthstone diablo4 wow
marvelrivals deadlock lethalcompany terraria stardew geometrydash amongus eldenring sunshine notepadpp flstudio
handbrake mpchc potplayer kaspersky drweb gosuslugi vkvideo'''.split())
APPS = [a for a in _ALL_APPS if a['id'] not in PACK_SKIP]

from PIL import Image

PACK_VERSION = '2.6.0'
ICO_SIZES = [(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (128, 128)]  # 256 убран ради веса паков
ORDER = ['shadow', 'azure', 'white', 'black', 'neon', 'pixel', 'gold', 'holo', 'glass', 'system', 'sticker']

def glyph(src):
    kind, key = src.split(':', 1)
    if kind == 'g': return sh.GLYPHS[key]
    if kind == 'cx': return CUSTOM[key]
    if kind == 'lg': return LOGOS[key]
    if kind == 'si': return [sh.F(sh.si_path(key))]
    raise ValueError(src)

def sha(p): return hashlib.sha256(open(p, 'rb').read()).hexdigest()

def save_tile(img, path):
    """tiles are opaque squares (styles.TILE_PX native render): JPEG q92, 4:4:4, no quantization/dither"""
    img.convert('RGB').save(path, format='JPEG', quality=88, subsampling=0, optimize=True, progressive=False)

def save_ico(tb, els, style, ico_path, png_path):
    """default: ICO sizes + 128px PNG are LANCZOS downscales of the 256px render. A style with a per-size hook
    (styles.icon_frames, e.g. pixel -> NEAREST pixel grid) supplies explicitly rendered frames instead."""
    want = [s for s, _ in ICO_SIZES] + [128]
    fr = styles.icon_frames(els, style, want, tb)
    if not fr:
        tb.save(ico_path, sizes=ICO_SIZES)
        tb.resize((128, 128), Image.LANCZOS).save(png_path, optimize=True)
        return
    fr[128].save(ico_path, format='ICO', sizes=ICO_SIZES, append_images=[fr[s] for s, _ in ICO_SIZES if s != 128])
    fr[128].save(png_path, optimize=True)

def build_style(style):
    base = f'{OUT}/packs/{style}'
    for d in ('icons', 'tiles', 'tiles_noname'): os.makedirs(f'{base}/{d}', exist_ok=True)
    icons, tiles = [], []
    for i, a in enumerate(APPS):
        els = glyph(a['glyph']); aid = a['id']
        files = [f'{base}/icons/{aid}.ico', f'{base}/icons/{aid}.png', f'{base}/tiles/{aid}.jpg', f'{base}/tiles_noname/{aid}.jpg']
        # GLYPHIX_INCREMENTAL=1: уже собранные файлы не перерисовываем (git не раздувается одинаковыми картинками)
        reuse = os.environ.get('GLYPHIX_INCREMENTAL') == '1' and all(os.path.exists(f) for f in files)
        seed = (zlib.crc32(aid.encode()) % 997) + 3 if os.environ.get('GLYPHIX_INCREMENTAL') == '1' else i + 3
        if not reuse:
            tb = styles.taskbar(els, style)
            save_ico(tb, els, style, f'{base}/icons/{aid}.ico', f'{base}/icons/{aid}.png')
        icons.append({'id': aid, 'name': a['name'], 'group': a['group'],
                      'ico': f'icons/{aid}.ico', 'ico_sha256': sha(f'{base}/icons/{aid}.ico'),
                      'png': f'icons/{aid}.png', 'png_sha256': sha(f'{base}/icons/{aid}.png'),
                      'match': {'names': a['names'], 'exes': a['exes']}})
        if not reuse:
            save_tile(styles.tile(els, style, a['title'], seed=seed), f'{base}/tiles/{aid}.jpg')
            save_tile(styles.tile(els, style, None, seed=seed), f'{base}/tiles_noname/{aid}.jpg')
        tiles.append({'id': aid, 'file': f'tiles/{aid}.jpg', 'sha256': sha(f'{base}/tiles/{aid}.jpg'),
                      'file_noname': f'tiles_noname/{aid}.jpg', 'sha256_noname': sha(f'{base}/tiles_noname/{aid}.jpg')})
    preview(base, style)
    st = styles.STYLES[style]
    pack = {'schema': 1, 'id': style, 'name': st['name'], 'version': PACK_VERSION, 'author': 'F1KS',
            'license': 'CC BY-NC-SA 4.0', 'description': st['desc'], 'preview': 'preview.png',
            'icons': icons, 'tiles': tiles}
    json.dump(pack, open(f'{base}/pack.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    return {'id': style, 'name': st['name'], 'version': PACK_VERSION, 'author': 'F1KS', 'description': st['desc'],
            'icon_count': len(icons), 'path': f'packs/{style}/', 'manifest': f'packs/{style}/pack.json',
            'manifest_sha256': sha(f'{base}/pack.json'), 'preview': f'packs/{style}/preview.png',
            'preview_sha256': sha(f'{base}/preview.png')}

def preview(base, style):
    show = ['telegram', 'discord', 'steam', 'roblox', 'spotify', 'chrome']
    bar = ['telegram', 'discord', 'chrome', 'steam', 'spotify', 'yandexmusic', 'obs', 'explorer', 'taskmgr', 'gemini', 'roblox', 'minecraft', 'cs2', 'notion']
    st = styles.STYLES[style]
    bgc = tuple(int(st['bg'][1][i:i + 2], 16) for i in (1, 3, 5))
    img = Image.new('RGBA', (1200, 420), bgc + (255,))
    img.paste(Image.new('RGBA', (1120, 70), (16, 26, 54, 255)), (40, 300))
    for i, a in enumerate(show):
        t = Image.open(f'{base}/tiles_noname/{a}.jpg').convert('RGBA').resize((160, 160), Image.LANCZOS)
        img.paste(t, (52 + i * 185, 60), t)
    for i, a in enumerate(bar):
        ic = Image.open(f'{base}/icons/{a}.ico').convert('RGBA').resize((40, 40), Image.LANCZOS)
        img.paste(ic, (66 + i * 76, 315), ic)
    img.convert('RGB').save(f'{base}/preview.png', optimize=True)

def build_and_record(style):
    e = build_style(style)
    os.makedirs(f'{OUT}/.entries', exist_ok=True)
    json.dump(e, open(f'{OUT}/.entries/{style}.json', 'w', encoding='utf-8'), ensure_ascii=False)
    return e

if __name__ == '__main__':
    ids = [a['id'] for a in APPS]; assert len(ids) == len(set(ids)), 'duplicate ids'
    for a in APPS: glyph(a['glyph'])
    # resumable: styles with a recorded entry are skipped (delete OUT/.entries/<style>.json to rebuild one)
    todo = [s for s in ORDER if not os.path.exists(f'{OUT}/.entries/{s}.json')]
    print('to build:', todo, flush=True)
    if todo:
        with Pool(2) as p: p.map(build_and_record, todo)
    packs = [json.load(open(f'{OUT}/.entries/{s}.json', encoding='utf-8')) for s in ORDER]
    index = {'schema': 1, 'app_min_version': '2.0.0',
             'updated': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), 'packs': packs}
    json.dump(index, open(f'{OUT}/index.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
    print('ok', [p['id'] for p in packs], packs[0]['icon_count'])
