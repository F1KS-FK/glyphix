"""Builds work/repo/variants.json (catalog of colour variants + brand colours). usage: python gen/variants_catalog.py [repo]"""
import json, sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
repo = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'work', 'repo')

def h2r(h): h = h.lstrip('#'); return [int(h[i:i + 2], 16) for i in (0, 2, 4)]
def r2h(c): return '#%02X%02X%02X' % tuple(max(0, min(255, int(round(v)))) for v in c)
def shade(h, k): return r2h([v * k for v in h2r(h)])
def lite(h, t): return r2h([v + (255 - v) * t for v in h2r(h)])

def ramp(accent, p, dark=0.04, lo=0.55, hi=0.55, top=0.9):
    """black-ish -> shade -> accent at luminance p -> lighter -> near white"""
    return [[0, shade(accent, dark)], [round(p * 0.5, 3), shade(accent, 0.32)], [p, accent],
            [round(p + (1 - p) * 0.55, 3), lite(accent, hi)], [1, lite(accent, top)]]

def gm(stops, strength=1.0, target=None, **kw):
    o = {'op': 'gradient_map', 'stops': stops}
    if strength != 1.0: o['strength'] = strength
    if target: o['target'] = target
    o.update(kw); return o

def op(name, target=None, **kw):
    o = {'op': name}; o.update(kw)
    if target: o['target'] = target
    return o

def V(vid, title, base, ops, tags):
    return {'id': vid, 'title': title, 'base': base, 'ops': ops, 'preview': f'variants/{vid}.jpg', 'tags': tags}

S = []
# ------------------------------------------------------------------ Shadow (base shadow, violet; L accent ~0.37)
def sh(acc): return [gm(ramp(acc, 0.34))]
S.append({'id': 'shadow', 'title': 'Shadow', 'subtitle': 'Чёрные глифы с цветной аурой', 'variants': [
    V('shadow-violet', 'Violet', 'shadow', [], ['dark', 'cool', 'default']),
    V('shadow-blue', 'Blue', 'shadow', sh('#2F7BFF'), ['dark', 'cool']),
    V('shadow-red', 'Red', 'shadow', sh('#FF3B4E'), ['dark', 'warm']),
    V('shadow-green', 'Green', 'shadow', sh('#2BE06B'), ['dark', 'cool']),
    V('shadow-cyan', 'Cyan', 'shadow', sh('#22D3EE'), ['dark', 'cool']),
    V('shadow-gold', 'Gold', 'shadow', sh('#FFB92E'), ['dark', 'warm']),
]})
# ------------------------------------------------------------------ Glow (base azure; accent L ~0.72)
def gl(acc, **kw): return [gm(ramp(acc, 0.70, **kw))]
S.append({'id': 'glow', 'title': 'Glow', 'subtitle': 'Светящиеся цветные глифы', 'variants': [
    V('glow-azure', 'Azure', 'azure', [], ['bright', 'cool', 'default']),
    V('glow-violet', 'Violet', 'azure', gl('#9B7BFF'), ['bright', 'cool']),
    V('glow-pink', 'Pink', 'azure', gl('#FF6FB5'), ['bright', 'warm']),
    V('glow-green', 'Green', 'azure', gl('#4DE88A'), ['bright', 'cool']),
    V('glow-orange', 'Orange', 'azure', gl('#FF9A3D'), ['bright', 'warm']),
    V('glow-white', 'White', 'azure', [gm(ramp('#EAF2FF', 0.62, hi=0.8, top=1.0))], ['bright', 'mono']),
]})
# ------------------------------------------------------------------ Mono (bases white / black)
def mo(acc, p=0.9): return [gm(ramp(acc, p, lo=0.5, hi=0.5, top=0.85))]
S.append({'id': 'mono', 'title': 'Mono', 'subtitle': 'Строгие однотонные иконки', 'variants': [
    V('mono-white', 'White', 'white', [], ['mono', 'light', 'default']),
    V('mono-black', 'Black', 'black', [], ['mono', 'dark', 'default']),
    V('mono-graphite', 'Graphite', 'white', mo('#8E96A3', 0.9), ['mono', 'dark']),
    V('mono-cream', 'Cream', 'white', mo('#F3E6C8', 0.92), ['mono', 'warm', 'light']),
    V('mono-ice', 'Ice', 'white', mo('#CFE8FF', 0.92), ['mono', 'cool', 'light']),
    V('mono-crimson', 'Crimson', 'white', mo('#E0243A', 0.9), ['mono', 'warm']),
]})
# ------------------------------------------------------------------ Neon (base neon)
def ne(acc): return [gm(ramp(acc, 0.58))]
S.append({'id': 'neon', 'title': 'Neon', 'subtitle': 'Неоновые рамки и свечение', 'variants': [
    V('neon-synthwave', 'Synthwave', 'neon', [], ['neon', 'default']),
    V('neon-toxic', 'Toxic green', 'neon', ne('#39FF14'), ['neon', 'cool']),
    V('neon-red', 'Red', 'neon', ne('#FF2A3D'), ['neon', 'warm']),
    V('neon-sunset', 'Sunset orange', 'neon', [gm([[0, '#0A0402'], [0.29, '#5A1E06'], [0.58, '#FF7A1A'], [0.811, '#FFC38A'], [1, '#FFF4E6']])], ['neon', 'warm']),
    V('neon-ultraviolet', 'Ultraviolet', 'neon', [gm([[0, '#06030F'], [0.3, '#2A1070'], [0.55, '#7A2BFF'], [0.8, '#4F8CFF'], [1, '#E9E4FF']])], ['neon', 'cool']),
]})
# ------------------------------------------------------------------ Pixel (base pixel: 3 flat luminance bands)
S.append({'id': 'pixel', 'title': 'Pixel', 'subtitle': 'Пиксель-арт, как в старых играх', 'variants': [
    V('pixel-blue', 'Blue', 'pixel', [], ['pixel', 'cool', 'default']),
    V('pixel-gameboy', 'Game Boy green', 'pixel', [gm([[0, '#081C08'], [0.12, '#0F380F'], [0.26, '#306230'], [0.41, '#8BAC0F'], [0.75, '#9BBC0F'], [1, '#E0F0B0']])], ['pixel', 'retro']),
    V('pixel-red', 'Red', 'pixel', [gm(ramp('#FF3B4E', 0.45))], ['pixel', 'warm']),
    V('pixel-purple', 'Purple', 'pixel', [gm(ramp('#A56BFF', 0.45))], ['pixel', 'cool']),
    V('pixel-amber', 'Amber', 'pixel', [gm([[0, '#140A00'], [0.3, '#7A3E00'], [0.55, '#E58A00'], [1, '#FFD27A']])], ['pixel', 'retro', 'warm']),
]})
# ------------------------------------------------------------------ Metal (base gold)
def metal(stops): return [gm(stops)]
S.append({'id': 'metal', 'title': 'Metal', 'subtitle': 'Золото, серебро и хром', 'variants': [
    V('metal-gold', 'Gold', 'gold', [], ['metal', 'warm', 'default']),
    V('metal-silver', 'Silver', 'gold', metal([[0, '#08090B'], [0.2, '#3A3F47'], [0.45, '#8E98A4'], [0.7, '#D5DBE2'], [1, '#FFFFFF']]), ['metal', 'cool']),
    V('metal-rose', 'Rose gold', 'gold', metal([[0, '#0C0605'], [0.2, '#4A2620'], [0.45, '#A8645A'], [0.7, '#EDB3A6'], [1, '#FFF3EE']]), ['metal', 'warm']),
    V('metal-bronze', 'Bronze', 'gold', metal([[0, '#0A0503'], [0.2, '#3A1D0C'], [0.45, '#7E4420'], [0.7, '#C07A45'], [1, '#F6CFA8']]), ['metal', 'warm']),
    V('metal-chrome', 'Dark chrome', 'gold', metal([[0, '#010203'], [0.3, '#0E1116'], [0.5, '#3C4450'], [0.68, '#8794A6'], [0.85, '#DCE4EE'], [1, '#FFFFFF']]), ['metal', 'dark']),
]})
# ------------------------------------------------------------------ Glass (base glass)
S.append({'id': 'glass', 'title': 'Glass', 'subtitle': 'Прозрачное и матовое стекло', 'variants': [
    V('glass-glass', 'Glass', 'glass', [], ['glass', 'default']),
    V('glass-clear', 'Clear', 'glass', [op('alpha', 'icons', lo=0.6, hi=0.95, a0=0.2, a1=1.0), op('saturate', 'tiles', k=0.5), op('brightness', 'tiles', k=0.7)], ['glass', 'transparent']),
    V('glass-frosted', 'Frosted', 'glass', [op('alpha', 'icons', scale=1.4), op('brightness', k=1.08)], ['glass', 'light']),
    V('glass-blue', 'Blue tint', 'glass', [gm(ramp('#2E9BFF', 0.6, hi=0.45, top=0.85))], ['glass', 'cool']),
    V('glass-smoke', 'Smoke', 'glass', [gm([[0, '#050507'], [0.3, '#2A2C33'], [0.65, '#9A9DA6'], [1, '#FFFFFF']])], ['glass', 'dark']),
    V('glass-pink', 'Pink', 'glass', [gm(ramp('#FF6FB8', 0.6, hi=0.45, top=0.85))], ['glass', 'warm']),
]})
# ------------------------------------------------------------------ System (base system, HUD)
def sy(acc): return [gm(ramp(acc, 0.55, hi=0.3, top=0.8))]
S.append({'id': 'system', 'title': 'System', 'subtitle': 'Интерфейс охотника, как в Solo Leveling', 'variants': [
    V('system-blue', 'Blue', 'system', [], ['hud', 'cool', 'default']),
    V('system-monarch', 'Monarch violet', 'system', sy('#9A5CFF'), ['hud', 'cool']),
    V('system-gate', 'Red gate', 'system', sy('#FF2D3A'), ['hud', 'warm']),
    V('system-gold', 'Gold', 'system', sy('#FFB000'), ['hud', 'warm']),
]})
S.append({'id': 'holo', 'title': 'Holo', 'subtitle': 'Голографический перелив', 'variants': [
    V('holo-holo', 'Holo', 'holo', [], ['holo', 'default'])]})
S.append({'id': 'sticker', 'title': 'Sticker', 'subtitle': 'Яркие стикеры с обводкой', 'variants': [
    V('sticker-sticker', 'Sticker', 'sticker', [], ['colorful', 'default']),
    V('sticker-pastel', 'Pastel', 'sticker', [op('saturate', k=0.7), op('gamma', g=1.4)], ['colorful', 'light']),
]})
# ------------------------------------------------------------------ Brand
BR = {'min_l': 0.38, 'max_l': 0.85}
def bm(p): return [{'op': 'brand_map', 'stops': [[0, '#000000'], [p, '{brand}'], [1, '#FFFFFF']], **BR}]
S.append({'id': 'brand', 'title': 'Brand', 'subtitle': 'Каждая иконка в цвете своего бренда', 'variants': [
    V('brand-glow', 'Glow Brand', 'azure', bm(0.70), ['brand', 'bright']),
    V('brand-neon', 'Neon Brand', 'neon', bm(0.58), ['brand', 'neon']),
    V('brand-sticker', 'Sticker Brand', 'sticker', [{'op': 'colorize', 'color': '{brand}', 'target': 'icons', **BR}, {'op': 'colorize', 'color': '{brand}', 'target': 'tiles', 'keep_v': True, **BR}], ['brand', 'colorful']),
]})

bc = json.load(open(os.path.join(HERE, 'brand_colors.json'), encoding='utf-8'))
cat = {'schema': 1, 'updated': '2026-11-24',
       'brand_colors': bc['brand_colors'], 'brand_flags': bc['brand_flags'], 'sections': S}
json.dump(cat, open(os.path.join(repo, 'variants.json'), 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
print(sum(len(s['variants']) for s in S), 'variants')
