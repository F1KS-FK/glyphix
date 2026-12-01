"""Build packs + index.json for the shadow-icons repo into a staging dir.
usage: venv/bin/python gen/build_repo.py <repo_dir>
"""
import sys, os, json, hashlib, datetime
sys.path.insert(0, os.path.dirname(__file__))
sys.argv, OUT = sys.argv[:1], sys.argv[1]
import shadow as sh
from PIL import Image

PACK_VERSION = '1.0.0'
ICO_SIZES = [(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (256, 256)]

# id -> (display name, glyph key, names[], exes[], tile title or None)
APPS = [
    ('telegram',    'Telegram',           'telegram',     ['telegram', 'telegramdesktop', 'ayugram', 'kotatogram'], ['telegram', 'ayugram'], 'Telegram'),
    ('discord',     'Discord',            'discord',      ['discord', 'discordptb', 'discordcanary', 'vesktop'], ['discord', 'vesktop'], 'Discord'),
    ('chrome',      'Google Chrome',      'chrome',       ['googlechrome', 'chrome'], ['chrome'], 'Chrome'),
    ('firefox',     'Firefox',            'firefox',      ['firefox', 'mozillafirefox'], ['firefox'], 'Firefox'),
    ('gemini',      'Gemini',             'gemini',       ['gemini', 'googlegemini'], [], 'Gemini'),
    ('yandexmusic', 'Яндекс Музыка',      'music_phones', ['яндексмузыка', 'yandexmusic', 'yandexмузыка'], ['яндексмузыка', 'yandexmusic'], 'Яндекс Музыка'),
    ('pulsesync',   'PulseSync',          'pulse',        ['pulsesync'], ['pulsesync'], 'PulseSync'),
    ('edrawmind',   'EdrawMind',          'edrawmind',    ['edrawmind', 'wondershareedrawmind'], ['edrawmind'], 'EdrawMind'),
    ('anilibrix',   'AniLibrix (аниме)',  'anime',        ['anilibrix', 'анилибрикс'], ['anilibrix'], None),
    ('anilibria',   'AniLibria (аниме)',  'anime2',       ['anilibria', 'анилибрия', 'anilibriatv'], ['anilibria'], None),
    ('spacedesk',   'spacedesk',          'spacedesk',    ['spacedesk'], ['spacedesk', 'spacedeskconsole'], 'spacedesk'),
    ('pionex',      'Pionex',             'pionex',       ['pionex'], ['pionex'], 'Pionex'),
    ('calculator',  'Калькулятор',        'calculator',   ['калькулятор', 'calculator'], ['calc'], 'Калькулятор'),
    ('taskmgr',     'Диспетчер задач',    'taskmgr',      ['taskmanager', 'диспетчерзадач'], ['taskmgr'], 'Диспетчер задач'),
    ('explorer',    'Проводник',          'explorer',     ['fileexplorer', 'проводник', 'explorer'], ['explorer'], 'Проводник'),
]

def sha(path):
    return hashlib.sha256(open(path, 'rb').read()).hexdigest()

def build_shadow(root):
    pid = 'shadow'
    base = f'{root}/packs/{pid}'
    for d in ('icons', 'tiles', 'tiles_noname'):
        os.makedirs(f'{base}/{d}', exist_ok=True)
    icons, tiles = [], []
    for i, (aid, name, g, names, exes, title) in enumerate(APPS):
        els = sh.GLYPHS[g]
        png = sh.fit_taskbar(els)
        png.save(f'{base}/icons/{aid}.png')
        png.save(f'{base}/icons/{aid}.ico', sizes=ICO_SIZES)
        icons.append({
            'id': aid, 'name': name,
            'ico': f'icons/{aid}.ico', 'ico_sha256': sha(f'{base}/icons/{aid}.ico'),
            'png': f'icons/{aid}.png', 'png_sha256': sha(f'{base}/icons/{aid}.png'),
            'match': {'names': names, 'exes': exes},
        })
        noname = sh.render(sh.tile_svg(els, None, seed=i + 3), 512)
        noname.save(f'{base}/tiles_noname/{aid}.png')
        if title:
            t = sh.render(sh.tile_svg(els, title, seed=i + 3), 512)
            mask = t.getchannel('A'); t = sh.add_title(t, title); t.putalpha(mask)
        else:
            t = noname
        t.save(f'{base}/tiles/{aid}.png')
        tiles.append({'id': aid, 'file': f'tiles/{aid}.png', 'sha256': sha(f'{base}/tiles/{aid}.png'),
                      'file_noname': f'tiles_noname/{aid}.png', 'sha256_noname': sha(f'{base}/tiles_noname/{aid}.png')})
    make_preview(base, [a[0] for a in APPS])
    pack = {
        'schema': 1, 'id': pid, 'name': 'Shadow', 'version': PACK_VERSION, 'author': 'F1KS',
        'license': 'CC BY-NC-SA 4.0',
        'description': 'Чёрные иконки с сине-фиолетовой аурой. Black glyphs with a violet-blue aura.',
        'preview': 'preview.png', 'icons': icons, 'tiles': tiles,
    }
    json.dump(pack, open(f'{base}/pack.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
    return {'id': pid, 'name': pack['name'], 'version': PACK_VERSION, 'author': 'F1KS',
            'description': pack['description'], 'icon_count': len(icons),
            'path': f'packs/{pid}/', 'manifest': f'packs/{pid}/pack.json', 'manifest_sha256': sha(f'{base}/pack.json'),
            'preview': f'packs/{pid}/preview.png', 'preview_sha256': sha(f'{base}/preview.png')}

def make_preview(base, ids):
    W, H = 1200, 420
    img = Image.new('RGBA', (W, H), (8, 12, 28, 255))
    bar = Image.new('RGBA', (W - 80, 70), (16, 26, 54, 255))
    img.paste(bar, (40, 300))
    big = ids[:6]
    for i, a in enumerate(big):
        ic = Image.open(f'{base}/icons/{a}.png').resize((150, 150), Image.LANCZOS)
        img.paste(ic, (60 + i * 185, 60), ic)
    for i, a in enumerate(ids):
        ic = Image.open(f'{base}/icons/{a}.png').resize((40, 40), Image.LANCZOS)
        img.paste(ic, (70 + i * 72, 315), ic)
    img.convert('RGB').save(f'{base}/preview.png', optimize=True)

if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    packs = [build_shadow(OUT)]
    index = {'schema': 1, 'app_min_version': '1.0.0',
             'updated': datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%SZ'), 'packs': packs}
    json.dump(index, open(f'{OUT}/index.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
    print('ok', [p['id'] for p in packs], packs[0]['icon_count'])
