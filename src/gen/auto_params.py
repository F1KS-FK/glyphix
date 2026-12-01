"""Параметры стилей для автоиконок (локальная стилизация родных иконок в приложении Glyphix).
Пишет packs/<style>/auto.json. Цвета: duotone (тёмный -> светлый), кромка, свечение, фон плитки, подпись."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import styles

EXT = {  # для стилей из styles_ext — подобрано вручную под их вид
    'neon':    dict(dark='#12002a', mid='#ff3df2', light='#7af6ff', rim='#ff7bf5', glow='#ff2bd6', glow_px=10, bg=('#12002a', '#05000f'), border='#ff4fd8', title='#ffffff'),
    'pixel':   dict(dark='#0b1a3a', mid='#2f6bff', light='#6fd3ff', rim='#0b1a3a', glow='#2f6bff', glow_px=0, bg=('#0a1430', '#050a1a'), border='#2f6bff', title='#e0f2ff', pixelate=24),
    'gold':    dict(dark='#3a2606', mid='#c9962e', light='#f2d06b', rim='#fff0b0', glow='#d4a640', glow_px=6, bg=('#17110a', '#070504'), border='#c9962e', title='#f6e7b8'),
    'holo':    dict(dark='#20104a', mid='#9f8cff', light='#ffd6f6', rim='#ffffff', glow='#b28cff', glow_px=8, bg=('#1b1238', '#0a0718'), border='#8fd3ff', title='#ffffff', rainbow=True),
    'glass':   dict(dark='#5a6b9a', mid='#c7d6ff', light='#ffffff', rim='#ffffff', glow='#9fb8ff', glow_px=6, bg=('#26346e', '#101633'), border='#c7d6ff', title='#ffffff'),
    'system':  dict(dark='#06243a', mid='#3fb6ff', light='#bff3ff', rim='#6fd3ff', glow='#3fd0ff', glow_px=10, bg=('#071a2e', '#030a14'), border='#6fd3ff', title='#bff3ff', hud=True),
    'sticker': dict(dark='#2a1a5e', mid='#7c5cff', light='#ffffff', rim='#ffffff', glow='#000000', glow_px=0, bg=('#1d1f2b', '#0e0f16'), border='#3a3d52', title='#ffffff', sticker=True),
}

def _lum(c):
    c = c.lstrip('#'); r, g, b = (int(c[i:i + 2], 16) for i in (0, 2, 4)); return .2126 * r + .7152 * g + .0722 * b

def classic(st):
    f = st['fill']; r = st['rim']
    cols = list(f) + list(r)
    dark = min(cols, key=_lum); light = max(cols, key=_lum)
    return dict(dark=dark, mid=r[1], light=light, rim=r[0], glow=st['aura1'][0], glow_px=8,
                bg=(st['bg'][0], st['bg'][-1]), border=st['border'][0],
                title='#%02x%02x%02x' % st['title'])

def params(style):
    return EXT[style] if style in EXT else classic(styles.STYLES[style])

if __name__ == '__main__':
    out = sys.argv[1]
    for s in ['shadow', 'azure', 'white', 'black', *EXT]:
        d = f'{out}/packs/{s}'
        if os.path.isdir(d):
            json.dump({'schema': 1, 'style': s, **params(s)}, open(f'{d}/auto.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
            print('auto.json', s)
