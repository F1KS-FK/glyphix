"""Shadow-style icon pack: transparent taskbar glyphs + Start11 rounded tiles."""
import re, io, os, sys, math, random
import resvg_py
from PIL import Image, ImageDraw, ImageFont, ImageFilter

SI = '/home/claude-chat/sandbox/c109/dl/si'
FONT = '/usr/share/fonts/opentype/montserrat/Montserrat-ExtraBold.otf'

def si_path(name):
    s = open(f'{SI}/{name}.svg', encoding='utf-8').read()
    return re.search(r'<path d="([^"]+)"', s).group(1)

def rrect(x0, y0, x1, y1, r):
    return (f'M{x0+r} {y0} H{x1-r} Q{x1} {y0} {x1} {y0+r} V{y1-r} Q{x1} {y1} {x1-r} {y1} '
            f'H{x0+r} Q{x0} {y1} {x0} {y1-r} V{y0+r} Q{x0} {y0} {x0+r} {y0} Z')

def circ(cx, cy, r):
    return f'M{cx-r} {cy} a{r} {r} 0 1 0 {2*r} 0 a{r} {r} 0 1 0 {-2*r} 0 Z'

def F(d, layer=0, tr=''):  return dict(t='f', d=d, layer=layer, tr=tr)
def S(d, w, layer=0, tr=''): return dict(t='s', d=d, w=w, layer=layer, tr=tr)
def H(d, layer=9, tr=''):  return dict(t='h', d=d, layer=layer, tr=tr)

PLANE = ("M2.6 11.3 L20.6 4.3 Q21.6 3.95 21.4 5.1 L18.4 19.3 Q18.1 20.4 17.1 19.8 L12.7 16.5 "
         "L10.5 18.6 Q9.9 19.1 9.8 18.3 L9.4 14.6 L17.6 7.1 Q18 6.6 17.3 6.9 L7.3 13.2 "
         "L2.7 11.8 Q2 11.55 2.6 11.3 Z")

def sakura():
    petal = "M12 12 C8.9 10 8.4 6.2 10.3 3.3 L12 4.7 L13.7 3.3 C15.6 6.2 15.1 10 12 12 Z"
    els = [F(petal, tr=f'rotate({a} 12 12)') for a in range(0, 360, 72)]
    els.append(H("M10.9 10.1 L14.2 12 L10.9 13.9 Z"))
    return els

def calculator():
    d = rrect(4, 2.5, 20, 21.5, 2.4) + ' ' + rrect(6.4, 4.8, 17.6, 9, 0.8)
    for y in (11, 14.2, 17.4):
        for x in (6.4, 10.75, 15.1):
            d += ' ' + rrect(x, y, x + 2.5, y + 2.4, 0.5)
    return [F(d)]

def ring(r1, r2):
    return circ(12, 12, r1) + ' ' + circ(12, 12, r2)

MUSIC = {
    'music_note':   [F("M5 17.6 a3.3 2.5 -20 1 0 6.6 -0.2 a3.3 2.5 -20 1 0 -6.6 0.2 Z"), F(rrect(10, 3.6, 11.7, 17.4, 0.4)),
                     F("M11.2 3.6 C12.4 6.6 16.4 7.2 15.9 11.6 C15.2 9.4 13.4 8.6 11.2 8.8 Z"),
                     S("M18 9.6 Q20 12.2 18 14.8", 1.2), S("M20.4 7.6 Q23.6 12.2 20.4 16.8", 1.2)],
    'music_vinyl':  [F(ring(10.6, 3.6)), F(ring(3.0, 0.9), layer=1), H(ring(8.7, 8.25)), H(ring(6.3, 5.9)),
                     H("M12 1.9 A10.1 10.1 0 0 1 20.6 6.6 L19.7 7.2 A9 9 0 0 0 12 3 Z")],
    'music_phones': [S("M4.1 14.5 V12.2 A7.9 7.9 0 0 1 19.9 12.2 V14.5", 1.7),
                     F(rrect(2.4, 12.8, 7.4, 21.2, 2)), F(rrect(16.6, 12.8, 21.6, 21.2, 2))],
    'music_eq':     [F(rrect(2.3, 12, 5.1, 21, 1.2)), F(rrect(6.5, 6.5, 9.3, 21, 1.2)), F(rrect(10.7, 2.8, 13.5, 21, 1.2)),
                     F(rrect(14.9, 8.5, 17.7, 21, 1.2)), F(rrect(19.1, 13.5, 21.9, 21, 1.2))],
}

GLYPHS = {
    'telegram':   [F(PLANE)],
    'discord':    [F(si_path('discord'))],
    'chrome':     [F(si_path('googlechrome'))],
    'firefox':    [F(si_path('firefoxbrowser'))],
    'gemini':     [F(si_path('googlegemini'), tr='translate(12 12) scale(.9) translate(-12 -12)')],
    'edrawmind':  [S("M13.2 12 C15.6 12 15.2 4.6 17.6 4.6", 1.3), S("M13.2 12 H17.6", 1.3), S("M13.2 12 C15.6 12 15.2 19.4 17.6 19.4", 1.3),
                   S("M8.4 12 C6.4 12 6.8 7.4 4.6 7.4", 1.3), S("M8.4 12 C6.4 12 6.8 16.6 4.6 16.6", 1.3),
                   F(rrect(17.2, 2.8, 23, 6.4, 1.6)), F(rrect(17.2, 10.2, 23, 13.8, 1.6)), F(rrect(17.2, 17.6, 23, 21.2, 1.6)),
                   F(rrect(1, 5.6, 5.2, 9.2, 1.6)), F(rrect(1, 14.8, 5.2, 18.4, 1.6)),
                   F(rrect(7.8, 9, 14, 15, 2.2))],
    'anime':      [S("M2.2 13.6 C5.4 6.2 18.4 5.6 21.8 11.8", 1.8), S("M21.8 11.8 L23.3 9.6", 1.2), S("M19.9 8.9 L21.2 6.4", 1.2),
                   S("M17.2 7.3 L18 4.6", 1.1), S("M6.6 9 L5.6 6.6", 1.0), S("M9.6 7.5 L9.2 5", 1.0),
                   S("M5.2 18.4 C9 21.2 15 21.2 18.9 18", 0.9),
                   F(circ(12, 14.4, 5.6)), H(circ(10, 12.3, 1.5)), H(circ(14.3, 16.8, 0.7))],
    'anime2':     sakura(),
    'spacedesk':  [S(rrect(3, 4, 17.5, 15, 1.5), 1.4), S("M10.2 15 V18.6 M7.6 18.8 H12.8", 1.4),
                   F(rrect(14.3, 9.6, 21.6, 20.6, 1.3), layer=1),
                   S("M18.9 4.6 A3.2 3.2 0 0 1 21.9 7.4", 1.0, layer=1)],
    'pionex':     [F("M6.8 21 L9.9 3 H15.6 C19.7 3 21.7 5.6 21.1 9 C20.5 12.4 17.8 14.6 13.9 14.6 H11.7 L10.6 21 Z "
                     "M12.5 10.3 H14.4 C15.9 10.3 16.8 9.6 17 8.6 C17.2 7.6 16.6 7.3 15.3 7.3 H13 Z")],
    'calculator': calculator(),
    'pulse':      [S(circ(12, 12, 9.7), 1.5), S("M4.6 12.6 H8 L9.7 8.8 L12.1 16.4 L14.3 7 L16.1 12.6 H19.4", 1.5)],
    'yandexmusic':[F("M9.2 6.1 L20.7 3.2 V6.5 L9.2 9.4 Z"), F(rrect(9.2, 6.5, 10.7, 17.4, 0.3)), F(rrect(19.2, 4, 20.7, 15.4, 0.3)),
                   F("M4.4 17.6 a2.9 2.2 -20 1 0 5.8 -0.2 a2.9 2.2 -20 1 0 -5.8 0.2 Z"),
                   F("M14.4 15.6 a2.9 2.2 -20 1 0 5.8 -0.2 a2.9 2.2 -20 1 0 -5.8 0.2 Z")],
    'taskmgr':    [S(rrect(3, 3, 21, 21, 2.8), 1.5), S("M3 7.6 H21", 1.2),
                   F(rrect(6.6, 13.6, 9.2, 18.2, 0.5)), F(rrect(10.7, 9.8, 13.3, 18.2, 0.5)), F(rrect(14.8, 12, 17.4, 18.2, 0.5))],
    'explorer':   [F("M2.5 5 Q2.5 3.5 4 3.5 H9.2 L11 5.5 H20 Q21.5 5.5 21.5 7 V19 Q21.5 20.5 20 20.5 H4 Q2.5 20.5 2.5 19 Z"),
                   F(rrect(2.5, 8.6, 21.5, 20.5, 1.4), layer=1)],
}

# ---------------- Shadow style ----------------
DEFS = ('<linearGradient id="bk" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#1a1f3d"/><stop offset="1" stop-color="#04050b"/></linearGradient>'
        '<linearGradient id="se" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#c3d0ff"/><stop offset=".5" stop-color="#6a5cff"/><stop offset="1" stop-color="#3b2bbf"/></linearGradient>'
        '<linearGradient id="hi" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#9fb4ff"/></linearGradient>'
        '<filter id="au" x="-40%" y="-40%" width="180%" height="180%">'
        '<feGaussianBlur in="SourceAlpha" stdDeviation="1.15" result="b1"/>'
        '<feFlood flood-color="#5a32ff" flood-opacity=".9"/><feComposite in2="b1" operator="in" result="a1"/>'
        '<feGaussianBlur in="SourceAlpha" stdDeviation="0.45" result="b2"/>'
        '<feFlood flood-color="#3d8bff" flood-opacity="1"/><feComposite in2="b2" operator="in" result="a2"/>'
        '<feMerge><feMergeNode in="a1"/><feMergeNode in="a2"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
RIM = 0.6

def glyph_body(els):
    """rims first, then bodies, per layer -> overlapping parts merge cleanly"""
    out = []
    for layer in sorted({e['layer'] for e in els}):
        L = [e for e in els if e['layer'] == layer]
        for e in L:
            tr = f' transform="{e["tr"]}"' if e['tr'] else ''
            if e['t'] == 'f':
                out.append(f'<path d="{e["d"]}"{tr} fill="url(#se)" fill-rule="evenodd" stroke="url(#se)" stroke-width="{RIM*2}" stroke-linejoin="round"/>')
            elif e['t'] == 's':
                out.append(f'<path d="{e["d"]}"{tr} fill="none" stroke="url(#se)" stroke-width="{e["w"]+RIM*2}" stroke-linecap="round" stroke-linejoin="round"/>')
        for e in L:
            tr = f' transform="{e["tr"]}"' if e['tr'] else ''
            if e['t'] == 'f':
                out.append(f'<path d="{e["d"]}"{tr} fill="url(#bk)" fill-rule="evenodd"/>')
            elif e['t'] == 's':
                out.append(f'<path d="{e["d"]}"{tr} fill="none" stroke="url(#bk)" stroke-width="{e["w"]}" stroke-linecap="round" stroke-linejoin="round"/>')
            elif e['t'] == 'h':
                out.append(f'<path d="{e["d"]}"{tr} fill="url(#hi)" fill-rule="evenodd"/>')
    return f'<g filter="url(#au)">{"".join(out)}</g>'

def render(svg, w, h=None):
    h = h or w
    return Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_string=svg, width=w, height=h)))).convert('RGBA')

def taskbar_svg(els, S=256, pad=22):
    k = (S - 2 * pad) / 24
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}"><defs>{DEFS}</defs>'
            f'<g transform="translate({pad},{pad}) scale({k:.4f})">{glyph_body(els)}</g></svg>')

def tile_svg(els, name, S=512, seed=1):
    R = 64
    rnd = random.Random(seed)
    embers = ''
    for _ in range(26):
        x = rnd.uniform(40, S - 40); y = rnd.uniform(S * 0.35, S - 30); r = rnd.uniform(1.2, 3.6)
        c = rnd.choice(['#6a5cff', '#3d8bff', '#9a7bff'])
        embers += f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}" fill="{c}" opacity="{rnd.uniform(.15,.55):.2f}"/>'
    gs = 250 if name else 300
    cy = 205 if name else 256
    k = gs / 24
    tx, ty = S / 2 - gs / 2, cy - gs / 2
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}"><defs>{DEFS}'
            '<linearGradient id="bg" x1="0" y1="0" x2="0.3" y2="1"><stop offset="0" stop-color="#0d1230"/><stop offset=".6" stop-color="#060818"/><stop offset="1" stop-color="#020208"/></linearGradient>'
            f'<radialGradient id="halo" cx="{S/2}" cy="{cy}" r="{gs*0.95}" gradientUnits="userSpaceOnUse">'
            '<stop offset="0" stop-color="#4b2bff" stop-opacity=".55"/><stop offset=".55" stop-color="#2a3dff" stop-opacity=".18"/><stop offset="1" stop-color="#2a3dff" stop-opacity="0"/></radialGradient>'
            '<radialGradient id="fog" cx="0.5" cy="1.05" r="0.75"><stop offset="0" stop-color="#3b2bbf" stop-opacity=".45"/><stop offset="1" stop-color="#3b2bbf" stop-opacity="0"/></radialGradient>'
            '<linearGradient id="bd" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8fa2ff" stop-opacity=".9"/><stop offset=".5" stop-color="#5a3dff" stop-opacity=".35"/><stop offset="1" stop-color="#2a1f8a" stop-opacity=".6"/></linearGradient>'
            f'<clipPath id="cl"><rect width="{S}" height="{S}" rx="{R}"/></clipPath></defs>'
            f'<g clip-path="url(#cl)"><rect width="{S}" height="{S}" fill="url(#bg)"/>'
            f'<rect width="{S}" height="{S}" fill="url(#fog)"/><rect width="{S}" height="{S}" fill="url(#halo)"/>{embers}'
            f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})">{glyph_body(els)}</g></g>'
            f'<rect x="1.5" y="1.5" width="{S-3}" height="{S-3}" rx="{R-1.5}" fill="none" stroke="url(#bd)" stroke-width="3"/></svg>')

def add_title(img, text):
    S = img.width
    size = 64
    while True:
        font = ImageFont.truetype(FONT, size)
        bb = font.getbbox(text)
        if bb[2] - bb[0] <= S - 70 or size <= 30: break
        size -= 2
    w = bb[2] - bb[0]
    x = (S - w) / 2 - bb[0]; y = S - 118 + (64 - size) * 0.4
    glow = Image.new('RGBA', img.size, (0, 0, 0, 0))
    ImageDraw.Draw(glow).text((x, y), text, font=font, fill=(90, 70, 255, 255))
    glow = glow.filter(ImageFilter.GaussianBlur(9))
    img = Image.alpha_composite(img, glow)
    d = ImageDraw.Draw(img)
    d.text((x, y), text, font=font, fill=(236, 240, 255, 255), stroke_width=2, stroke_fill=(20, 18, 60, 255))
    # keep rounded mask
    return img

def fit_taskbar(els, out=256, fill=0.94):
    """render big, crop to the glyph so every icon fills the square equally"""
    big = render(taskbar_svg(els, S=1024, pad=200), 1024)
    a = big.getchannel('A').point(lambda v: 255 if v > 60 else 0)
    x0, y0, x1, y1 = a.getbbox()
    side = max(x1 - x0, y1 - y0) / fill
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    box = (int(cx - side / 2), int(cy - side / 2), int(cx + side / 2), int(cy + side / 2))
    return big.crop(box).resize((out, out), Image.LANCZOS)

GLYPHS.update(MUSIC)

TILES = [('edrawmind', 'EdrawMind'), ('anime', None), ('anime2', None), ('spacedesk', 'spacedesk'),
         ('firefox', 'Firefox'), ('pionex', 'Pionex'), ('calculator', 'Калькулятор'),
         ('pulse', 'PulseSync'), ('gemini', 'Gemini')]

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(f'{out}/taskbar', exist_ok=True); os.makedirs(f'{out}/start11', exist_ok=True)
    os.makedirs(f'{out}/start11_noname', exist_ok=True)
    for n, els in GLYPHS.items():
        fit_taskbar(els).save(f'{out}/taskbar/{n}.png')
    for i, (n, title) in enumerate(TILES):
        base = render(tile_svg(GLYPHS[n], None, seed=i + 3), 512)
        base.save(f'{out}/start11_noname/{n}.png')
        if title:
            t = render(tile_svg(GLYPHS[n], title, seed=i + 3), 512)
            mask = t.getchannel('A')
            t = add_title(t, title); t.putalpha(mask)
            t.save(f'{out}/start11/{n}.png')
        else:
            base.save(f'{out}/start11/{n}.png')
    print('ok')
