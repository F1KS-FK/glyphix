import re, os, sys, io
import resvg_py
from PIL import Image, ImageDraw, ImageFont

SI = '/home/claude-chat/sandbox/c109/dl/si'
def si_path(name):
    s = open(f'{SI}/{name}.svg', encoding='utf-8').read()
    return re.search(r'<path d="([^"]+)"', s).group(1)

# --- glyphs in 24x24 units ---
PLANE = ("M2.6 11.3 L20.6 4.3 Q21.6 3.95 21.4 5.1 L18.4 19.3 Q18.1 20.4 17.1 19.8 L12.7 16.5 "
         "L10.5 18.6 Q9.9 19.1 9.8 18.3 L9.4 14.6 L17.6 7.1 Q18 6.6 17.3 6.9 L7.3 13.2 "
         "L2.7 11.8 Q2 11.55 2.6 11.3 Z")
GLYPHS = {
    'telegram': PLANE,
    'discord': si_path('discord'),
    'chrome': si_path('googlechrome'),
}
S = 256
def wrap(defs, body, pad=22):
    k = (S - 2*pad) / 24
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">'
            f'<defs>{defs}</defs><g transform="translate({pad},{pad}) scale({k:.4f})">{body}</g></svg>')

# ---------- Style 1: SYSTEM (hunter-system UI: dark core, cyan rim, glow) ----------
def style_system(d):
    defs = ('<linearGradient id="core" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="#16306b"/><stop offset="1" stop-color="#060d24"/></linearGradient>'
            '<linearGradient id="rim" x1="0" y1="0" x2="1" y2="1">'
            '<stop offset="0" stop-color="#bff4ff"/><stop offset=".5" stop-color="#3fc8ff"/><stop offset="1" stop-color="#2b5dff"/></linearGradient>'
            '<filter id="glow" x="-30%" y="-30%" width="160%" height="160%">'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="0.9" result="b"/>'
            '<feFlood flood-color="#29b6ff" flood-opacity="0.85"/><feComposite in2="b" operator="in" result="g"/>'
            '<feMerge><feMergeNode in="g"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    body = (f'<g filter="url(#glow)"><path d="{d}" fill="url(#core)" stroke="url(#rim)" stroke-width="1.05" '
            f'stroke-linejoin="round" fill-opacity=".9"/></g>')
    return wrap(defs, body, pad=16)

# ---------- Style 2: FLUENT (soft gradient, highlight, subtle shadow) ----------
def style_fluent(d):
    defs = ('<linearGradient id="f" x1="0.1" y1="0" x2="0.9" y2="1">'
            '<stop offset="0" stop-color="#8fd3ff"/><stop offset=".55" stop-color="#3a86ff"/><stop offset="1" stop-color="#1f3fbf"/></linearGradient>'
            '<linearGradient id="hl" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="#ffffff" stop-opacity=".45"/><stop offset=".5" stop-color="#ffffff" stop-opacity="0"/></linearGradient>'
            '<filter id="sh" x="-20%" y="-20%" width="140%" height="150%">'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="0.6"/><feOffset dy="0.5" result="o"/>'
            '<feFlood flood-color="#000818" flood-opacity=".55"/><feComposite in2="o" operator="in" result="s"/>'
            '<feMerge><feMergeNode in="s"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    body = (f'<g filter="url(#sh)"><path d="{d}" fill="url(#f)"/>'
            f'<path d="{d}" fill="url(#hl)"/></g>')
    return wrap(defs, body, pad=12)

# ---------- Style 3: GLASS (frosted translucent white-blue, bright edge) ----------
def style_glass(d):
    defs = ('<linearGradient id="gl" x1="0" y1="0" x2="1" y2="1">'
            '<stop offset="0" stop-color="#ffffff" stop-opacity=".95"/><stop offset=".55" stop-color="#a8cbff" stop-opacity=".65"/>'
            '<stop offset="1" stop-color="#4f7dff" stop-opacity=".75"/></linearGradient>'
            '<linearGradient id="ed" x1="0" y1="0" x2="1" y2="1">'
            '<stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#9cc4ff" stop-opacity=".7"/></linearGradient>'
            '<filter id="g2" x="-30%" y="-30%" width="160%" height="160%">'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="0.7" result="b"/>'
            '<feFlood flood-color="#7ab4ff" flood-opacity=".6"/><feComposite in2="b" operator="in" result="g"/>'
            '<feMerge><feMergeNode in="g"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    body = (f'<g filter="url(#g2)"><path d="{d}" fill="url(#gl)" stroke="url(#ed)" stroke-width="0.6" stroke-linejoin="round"/></g>')
    return wrap(defs, body, pad=14)

# ---------- Style 4: SHADOW (black glyph, violet-blue aura) ----------
def style_shadow(d):
    defs = ('<linearGradient id="bk" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="#1a1f3d"/><stop offset="1" stop-color="#04050b"/></linearGradient>'
            '<linearGradient id="se" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="#b9c8ff"/><stop offset=".5" stop-color="#6a5cff"/><stop offset="1" stop-color="#3b2bbf"/></linearGradient>'
            '<filter id="au" x="-40%" y="-40%" width="180%" height="180%">'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="1.15" result="b1"/>'
            '<feFlood flood-color="#5a32ff" flood-opacity=".9"/><feComposite in2="b1" operator="in" result="a1"/>'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="0.45" result="b2"/>'
            '<feFlood flood-color="#3d8bff" flood-opacity="1"/><feComposite in2="b2" operator="in" result="a2"/>'
            '<feMerge><feMergeNode in="a1"/><feMergeNode in="a2"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    body = (f'<g filter="url(#au)"><path d="{d}" fill="url(#bk)" stroke="url(#se)" stroke-width="0.6" stroke-linejoin="round"/></g>')
    return wrap(defs, body, pad=22)

STYLES = {'system': style_system, 'shadow': style_shadow, 'fluent': style_fluent, 'glass': style_glass}

def render(svg, size=S):
    return Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_string=svg, width=size, height=size)))).convert('RGBA')

if __name__ == '__main__':
    out = sys.argv[1]
    for st, fn in STYLES.items():
        os.makedirs(f'{out}/{st}', exist_ok=True)
        for name, d in GLYPHS.items():
            svg = fn(d)
            open(f'{out}/{st}/{name}.svg', 'w').write(svg)
            render(svg).save(f'{out}/{st}/{name}.png')
    print('done')
