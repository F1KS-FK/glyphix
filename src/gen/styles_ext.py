"""Extra icon styles with their own render pipelines: neon, pixel, gold, holo, glass, system, sticker.

Extension point: a style dict carrying key 'mode' is rendered by MODES[mode] = (taskbar_fn, tile_fn);
styles.taskbar / styles.tile dispatch here. shadow.py geometry (element dicts F/S/H, layers, tr) is reused,
nothing in shadow.py or in the four classic styles is touched.
"""
import random, hashlib, re
import numpy as np
from scipy import ndimage
from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageFilter
import shadow as sh

NS = 'xmlns="http://www.w3.org/2000/svg"'
PIXFONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'

# ------------------------------------------------------------------ styles
EXT = {
    'neon': dict(
        mode='neon', name='Neon', desc='Неоновые трубки: светящийся контур голубой–маджента в стиле синтвейв',
        bg=('#1a0536', '#0a0220', '#04010d')),
    'pixel': dict(
        mode='pixel', name='Pixel', desc='8-битные пиксельные иконки в сине-голубой палитре с тёмным контуром',
        bg=('#0b1a3a', '#0b1a3a', '#060f26')),
    'gold': dict(
        mode='gold', name='Gold', desc='Полированное золото с фаской и бликами на тёмной роскошной плитке',
        bg=('#2a1d09', '#120c04', '#050302')),
    'holo': dict(
        mode='holo', name='Holo', desc='Голографическое радужное стекло с перламутровым бликом',
        bg=('#14103a', '#0b0824', '#05030f')),
    'glass': dict(
        mode='glass', name='Glass', desc='Матовое прозрачное стекло с яркой кромкой на цветном фоне',
        bg=('#17285f', '#0f1b45', '#080f2c')),
    'system': dict(
        mode='system', name='System', desc='Интерфейс «Системы» из Solo Leveling: голубой HUD-глиф в рамке с угловыми скобками и сканлайнами',
        bg=('#071633', '#040c20', '#01040d')),
    'sticker': dict(
        mode='sticker', name='Sticker', desc='Яркие плоские стикеры с толстой белой обводкой и жёсткой тенью',
        bg=('#1b1d33', '#12132a', '#0a0b1a')),
}

# ------------------------------------------------------------------ element helpers
def _tr(e):
    return f' transform="{e["tr"]}"' if e['tr'] else ''

def fillpath(e, paint, grow=0.0, extra=''):
    """element as a solid shape; grow = extra outline width (units)"""
    if e['t'] == 's':
        return (f'<path d="{e["d"]}"{_tr(e)} fill="none" stroke="{paint}" stroke-width="{e["w"] + grow:.3f}" '
                f'stroke-linecap="round" stroke-linejoin="round"{extra}/>')
    st = f' stroke="{paint}" stroke-width="{grow:.3f}" stroke-linejoin="round"' if grow else ''
    return f'<path d="{e["d"]}"{_tr(e)} fill="{paint}" fill-rule="evenodd"{st}{extra}/>'

def linepath(e, paint, width, extra=''):
    """outline only"""
    return (f'<path d="{e["d"]}"{_tr(e)} fill="none" stroke="{paint}" stroke-width="{width:.3f}" '
            f'stroke-linecap="round" stroke-linejoin="round" fill-rule="evenodd"{extra}/>')

def layered(els, draw, grow=1.0):
    """draw(layer_elements, layer_index) per layer; lower layers are masked where higher (non-H) layers sit,
    so translucent/outline styles never show lower parts through upper ones. Returns (defs, body)."""
    layers = sorted({e['layer'] for e in els})
    defs, out = '', ''
    for i, l in enumerate(layers):
        L = [e for e in els if e['layer'] == l]
        higher = [e for e in els if e['layer'] > l and e['t'] != 'h']
        if higher:
            blk = ''.join(fillpath(e, '#000', grow) for e in higher)
            defs += (f'<mask id="lm{i}" maskUnits="userSpaceOnUse" x="-20" y="-20" width="64" height="64">'
                     f'<rect x="-20" y="-20" width="64" height="64" fill="#fff"/>{blk}</mask>')
            out += f'<g mask="url(#lm{i})">{draw(L, l)}</g>'
        else:
            out += draw(L, l)
    return defs, out

def lg(gid, stops, x1=0, y1=0, x2=0, y2=1, units=None):
    """linear gradient; stops = [(offset, colour[, opacity])]"""
    u = f' gradientUnits="{units}"' if units else ''
    s = ''.join(f'<stop offset="{o}" stop-color="{c}"' + (f' stop-opacity="{r[0]}"' if (r := rest) else '') + '/>'
                for o, c, *rest in stops)
    return f'<linearGradient id="{gid}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}"{u}>{s}</linearGradient>'

# ------------------------------------------------------------------ shared taskbar fitting
def _wrap(defs, body, S, pad, filt=''):
    k = (S - 2 * pad) / 24
    return (f'<svg {NS} width="{S}" height="{S}" viewBox="0 0 {S} {S}"><defs>{defs}</defs>'
            f'<g transform="translate({pad},{pad}) scale({k:.4f})"{filt}>{body}</g></svg>')

_BB = {}
def _bbox(els, S=1024, pad=200, grow=0.8):
    if id(els) in _BB and _BB[id(els)][0] is els: return _BB[id(els)][1]
    r = _bbox_calc(els, S, pad, grow)
    _BB[id(els)] = (els, r)
    return r

def _bbox_calc(els, S=1024, pad=200, grow=0.8):
    flat = ''.join(fillpath(e, '#000', grow) for e in els if e['t'] != 'h')
    big = sh.render(_wrap('', flat, S, pad), S)
    bb = big.getchannel('A').point(lambda v: 255 if v > 60 else 0).getbbox()
    k = (S - 2 * pad) / 24
    return [(v - pad) / k for v in bb]          # glyph units x0,y0,x1,y1

def _feather(img, f):
    """fade alpha to 0 over the outer fraction f of each side so glows never end on a visible hard edge"""
    n = img.width
    ramp = []
    for i in range(n):
        t = min(i + .5, n - i - .5) / (n * f)
        t = min(1.0, t)
        ramp.append(int(255 * t * t * (3 - 2 * t)))
    h = Image.new('L', (n, 1)); h.putdata(ramp); h = h.resize((n, n))
    v = h.transpose(Image.Transpose.TRANSPOSE)
    m = ImageChops.multiply(h, v)
    img.putalpha(ImageChops.multiply(img.getchannel('A'), m))
    return img

def fit_multi(svgs_of, els, out=256, fill=0.92, S=1024, pad=200, feather=0.0):
    """render each svg at 1024 with the SAME crop (measured on a flat silhouette of els), square, scale to `out`"""
    x0, y0, x1, y1 = _bbox(els)
    k = (S - 2 * pad) / 24
    cx, cy = (x0 + x1) / 2 * k + pad, (y0 + y1) / 2 * k + pad
    side = max(x1 - x0, y1 - y0) * k / fill
    box = (int(cx - side / 2), int(cy - side / 2), int(cx + side / 2), int(cy + side / 2))
    res = []
    for svg_of in svgs_of:
        im = sh.render(svg_of(S, pad), S).crop(box).resize((out, out), Image.LANCZOS)
        res.append(_feather(im, feather) if feather else im)
    return res

def fit(svg_of, els, **kw):
    return fit_multi([svg_of], els, **kw)[0]

# ------------------------------------------------------------------ cut-out (hole) helpers
def _flat(els, S, pad, kinds, grow=0.0):
    body = ''.join(fillpath(e, '#000', grow) for e in els if e['t'] in kinds)
    return _wrap('', body, S, pad)

def _disk(r):
    y, x = np.ogrid[-r:r + 1, -r:r + 1]
    return x * x + y * y <= r * r

def holes_mask(fa, sa=None, thr=110, soft=0.6, close_r=0, px=1.0):
    """enclosed transparent regions of the 'f' silhouette (alpha fa), minus anything covered by strokes (alpha sa).
    close_r > 0 also counts narrow slits (< 2*close_r px) between parts as cut-outs (multi-part glyphs such as Chrome)"""
    a = np.asarray(fa) > thr
    h = ndimage.binary_fill_holes(a) & ~a
    if close_r:
        r = int(close_r); pad = r + 2
        ap = np.pad(a, pad)
        cl = ndimage.binary_erosion(ndimage.binary_dilation(ap, _disk(r)), _disk(r))[pad:-pad, pad:-pad]
        h |= cl & ~a
    if sa is not None: h &= ~(np.asarray(sa) > thr)
    m = Image.fromarray((h * 255).astype('uint8'), 'L')
    return m.filter(ImageFilter.GaussianBlur(soft * px)) if soft else m

def multi_part(els):
    """glyphs built from 4+ sub-shapes (Chrome, Steam, Spotify...) get their slits treated as cut-outs too"""
    return any(e['t'] == 'f' and len(re.findall(r'[Mm]', e['d'])) >= 4 for e in els)

def paint_holes(img, els_fa, els_sa, color, opacity=1.0, close_r=0, px=1.0):
    m = holes_mask(els_fa, els_sa, close_r=close_r, px=px)
    if opacity < 1: m = m.point(lambda v: int(v * opacity))
    if isinstance(color, str): color = tuple(int(color[i:i + 2], 16) for i in (1, 3, 5))
    lay = Image.new('RGBA', img.size, tuple(color) + (255,)); lay.putalpha(m)
    return Image.alpha_composite(img, lay)

def with_dark_holes(els, svg_of, color, opacity=1.0, **kw):
    """fit() + cut-outs of 'f' shapes repainted with a dark colour (taskbar icon)"""
    has_s = any(e['t'] == 's' for e in els)
    sv = [svg_of, lambda S, pad: _flat(els, S, pad, 'f')] + ([lambda S, pad: _flat(els, S, pad, 's')] if has_s else [])
    r = fit_multi(sv, els, **kw)
    x0, y0, x1, y1 = _bbox(els)
    ppu = kw.get('out', 256) * kw.get('fill', 0.92) / max(x1 - x0, y1 - y0)          # output px per glyph unit
    return paint_holes(r[0], r[1].getchannel('A'), r[2].getchannel('A') if has_s else None, color, opacity,
                       close_r=round(0.75 * ppu) if multi_part(els) else 0)

def _layer_img(els, defs, body, tx, ty, k, S=512, hole=None, hole_op=1.0, out=None):
    """render the glyph alone on a transparent canvas (viewBox SxS, rendered at `out` px) (+ optional dark cut-outs)"""
    out = out or S; f = out / S
    def svg(inner):
        return (f'<svg {NS} width="{out}" height="{out}" viewBox="0 0 {S} {S}"><defs>{defs}</defs>'
                f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})">{inner}</g></svg>')
    g = sh.render(svg(body), out)
    if hole:
        fa = sh.render(svg(''.join(fillpath(e, '#000') for e in els if e['t'] == 'f')), out).getchannel('A')
        has_s = any(e['t'] == 's' for e in els)
        sa = sh.render(svg(''.join(fillpath(e, '#000') for e in els if e['t'] == 's')), out).getchannel('A') if has_s else None
        g = paint_holes(g, fa, sa, hole, hole_op, close_r=round(0.75 * k * f) if multi_part(els) else 0, px=f)
    return g

def make_sized(small_fn, thr=40):
    """ICO/preview hook: sizes <= thr come from the dedicated 'small' render (single 256px image), larger ones from base"""
    def fn(els, sizes, base):
        small = small_fn(els)
        return {s: (base if s == 256 else base.resize((s, s), Image.LANCZOS)) if s > thr else
                   small.resize((s, s), Image.LANCZOS) for s in sizes}
    return fn

# ------------------------------------------------------------------ title rendering
def _grad_img(size, top, bot, y0, y1):
    g = Image.new('RGB', size)
    d = ImageDraw.Draw(g)
    for y in range(size[1]):
        t = min(1, max(0, (y - y0) / max(1, y1 - y0)))
        d.line([(0, y), (size[0], y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
    return g

def add_title(img, text, fill, glow, stroke, glow_r=9, glow_a=255, font_path=None):
    """fill = rgb or (top_rgb, bottom_rgb)"""
    S = img.width; f = S / 512
    size = 64
    while True:
        font = ImageFont.truetype(font_path or sh.FONT, round(size * f))
        bb = font.getbbox(text)
        if bb[2] - bb[0] <= S - 70 * f or size <= 28: break
        size -= 2
    x = (S - (bb[2] - bb[0])) / 2 - bb[0]; y = S - (118 - (64 - size) * 0.4) * f
    sw = max(1, round(2 * f)); glow_r *= f
    if glow:
        g = Image.new('RGBA', img.size, (0, 0, 0, 0))
        ImageDraw.Draw(g).text((x, y), text, font=font, fill=tuple(glow) + (glow_a,))
        img = Image.alpha_composite(img, g.filter(ImageFilter.GaussianBlur(glow_r)))
    txt = Image.new('RGBA', img.size, (0, 0, 0, 0))
    ImageDraw.Draw(txt).text((x, y), text, font=font, fill=(255, 255, 255, 255), stroke_width=sw, stroke_fill=tuple(stroke) + (255,))
    if isinstance(fill[0], (tuple, list)):
        col = _grad_img(img.size, fill[0], fill[1], y + bb[1], y + bb[3]).convert('RGBA')
        body = Image.new('RGBA', img.size, (0, 0, 0, 0))
        ImageDraw.Draw(body).text((x, y), text, font=font, fill=(255, 255, 255, 255))
        col.putalpha(body.getchannel('A'))
        edge = Image.new('RGBA', img.size, (0, 0, 0, 0))
        ImageDraw.Draw(edge).text((x, y), text, font=font, fill=tuple(stroke) + (255,), stroke_width=sw, stroke_fill=tuple(stroke) + (255,))
        img = Image.alpha_composite(img, edge); img = Image.alpha_composite(img, col)
    else:
        ImageDraw.Draw(img).text((x, y), text, font=font, fill=tuple(fill) + (255,), stroke_width=sw, stroke_fill=tuple(stroke) + (255,))
    return img

def _tile_geom(titled, S=512):
    gs = 250 if titled else 300
    cy = 205 if titled else 256
    return gs, cy, S / 2 - gs / 2, cy - gs / 2, gs / 24

def _sparkles(rnd, S, colors, n=14, y0=0.08, y1=0.9, big=(3, 8)):
    out = ''
    for _ in range(n):
        x = rnd.uniform(26, S - 26); y = rnd.uniform(S * y0, S * y1); r = rnd.uniform(*big)
        c = rnd.choice(colors); o = rnd.uniform(.35, .9)
        out += (f'<path d="M{x:.1f} {y - r:.1f} Q{x:.1f} {y:.1f} {x + r:.1f} {y:.1f} Q{x:.1f} {y:.1f} {x:.1f} {y + r:.1f} '
                f'Q{x:.1f} {y:.1f} {x - r:.1f} {y:.1f} Q{x:.1f} {y:.1f} {x:.1f} {y - r:.1f} Z" fill="{c}" opacity="{o:.2f}"/>')
    return out

def _tile_wrap(S, defs, content, border):
    return (f'<svg {NS} width="{S}" height="{S}" viewBox="0 0 {S} {S}"><defs>{defs}<clipPath id="cl"><rect width="{S}" height="{S}"/></clipPath></defs>'
            f'<g clip-path="url(#cl)">{content}</g>{border}</svg>')

def _finish(svg, title, size, title_fn, over=None):
    """svg is laid out in a 512 viewBox and rendered natively at `size` px (no resampling); `over` must already be `size` px"""
    t = sh.render(svg, size)
    if over is not None: t = Image.alpha_composite(t, over)
    if title:
        t = title_fn(t, title)
    return t.convert('RGB')

# =================================================================== NEON
NEON_DEFS = (lg('nn', [(0, '#17f1ff'), (.5, '#8a6bff'), (1, '#ff2fcf')], 0, 2, 0, 22, 'userSpaceOnUse') +
             lg('nc', [(0, '#eaffff'), (1, '#ffe3f8')], 0, 2, 0, 22, 'userSpaceOnUse') +
             '<filter id="gw" filterUnits="userSpaceOnUse" x="-6" y="-6" width="36" height="36">'
             '<feGaussianBlur in="SourceGraphic" stdDeviation="1.7" result="b1"/>'
             '<feGaussianBlur in="SourceGraphic" stdDeviation="0.6" result="b2"/>'
             '<feMerge><feMergeNode in="b1"/><feMergeNode in="b1"/><feMergeNode in="b2"/><feMergeNode in="SourceGraphic"/></feMerge></filter>'
             # small sizes: one soft outer halo only, no tight inner glow -> a single crisp tube
             '<filter id="gws" filterUnits="userSpaceOnUse" x="-6" y="-6" width="36" height="36">'
             '<feGaussianBlur in="SourceGraphic" stdDeviation="1.3" result="b1"/>'
             '<feMerge><feMergeNode in="b1"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
NEON_FILL = '#1A0B3A'

def _neon_draw(L, small=False, l=0):
    o = ''
    for e in L:
        if e['t'] == 'h': o += fillpath(e, 'url(#nc)', extra=' opacity=".95"')
        elif e['t'] == 'f': o += fillpath(e, NEON_FILL, extra=' fill-opacity=".6"')     # hollow shapes get a dark body
    fs = [e for e in L if e['t'] == 'f']
    if small and fs:        # one crisp tube, clipped to the inside of the shape: thin parts fill solid, slits and holes stay open
        shape = ''.join(fillpath(e, '#fff') for e in fs)
        edge = ''.join(linepath(e, 'url(#nn)', 2 * 2.0) for e in fs)
        o += (f'<mask id="nim{l}" maskUnits="userSpaceOnUse" x="-20" y="-20" width="64" height="64">{shape}</mask>'
              f'<g mask="url(#nim{l})">{edge}</g>')
    for e in L:
        if e['t'] == 'h': continue
        if small:
            if e['t'] == 'f': continue
            w = max(1.7, e['w'])
        else:
            w = 1.15 if e['t'] == 'f' else max(0.95, min(1.3, e['w'] * 0.8))
        o += linepath(e, 'url(#nn)', w)
    if not small:                                                   # white core only on the big (>=48 px) variant
        for e in L:
            if e['t'] != 'h': o += linepath(e, 'url(#nc)', 0.38 if e['t'] == 'f' else 0.42)
    return o

def neon_body(els, small=False):
    d, b = layered(els, lambda L, l: _neon_draw(L, small, l))
    return NEON_DEFS + d, f'<g filter="url(#{"gws" if small else "gw"})">{b}</g>'

def neon_taskbar(els, small=False):
    defs, body = neon_body(els, small)
    return fit(lambda S, pad: _wrap(defs, body, S, pad), els, fill=0.84 if small else 0.80, feather=0.10 if small else 0.12)

def neon_tile(els, title, seed, size):
    S = 512; gs, cy, tx, ty, k = _tile_geom(bool(title))
    rnd = random.Random(seed)
    hz = 300 if title else 330
    stars = ''.join(f'<circle cx="{rnd.uniform(14, S - 14):.0f}" cy="{rnd.uniform(14, hz - 40):.0f}" r="{rnd.uniform(.8, 1.6):.1f}" '
                    f'fill="{rnd.choice(["#ffffff", "#7ff5ff", "#ff8ae8"])}" opacity="{rnd.uniform(.2, .55):.2f}"/>' for _ in range(14))
    vl = ''.join(f'<line x1="{S / 2:.0f}" y1="{hz}" x2="{S / 2 + (i - 7) * 150:.0f}" y2="{S + 10}" />' for i in range(15))
    hl = ''.join(f'<line x1="0" y1="{hz + (S - hz) * (j / 7) ** 2.1:.1f}" x2="{S}" y2="{hz + (S - hz) * (j / 7) ** 2.1:.1f}"/>' for j in range(1, 8))
    defs = (NEON_DEFS +
            lg('nbg', [(0, '#1d0640'), (.55, '#0c0224'), (1, '#05010f')], 0, 0, 0, 1) +
            lg('nfloor', [(0, '#ff2fcf', .55), (.25, '#b432ff', .22), (1, '#2a0a5a', .05)], 0, 0, 0, 1) +
            lg('ngrid', [(0, '#ff3fd8'), (1, '#17f1ff')], 0, 0, 0, 1) +
            lg('nbd', [(0, '#17f1ff'), (.5, '#8a6bff'), (1, '#ff2fcf')], 0, 0, 1, 1) +
            '<filter id="nbl" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="1.4"/></filter>')
    content = (f'<rect width="{S}" height="{S}" fill="url(#nbg)"/>{stars}'
               f'<rect y="{hz}" width="{S}" height="{S - hz}" fill="url(#nfloor)"/>'
               f'<g stroke="url(#ngrid)" stroke-width="1.4" opacity=".42">{vl}{hl}</g>'     # crisp grid lines (no blur)
               f'<rect y="{hz - 1.5}" width="{S}" height="3" fill="#ff7ae8" opacity=".9"/>'
               f'<rect y="{hz - 6}" width="{S}" height="12" fill="#ff2fcf" opacity=".35" filter="url(#nbl)"/>'
               f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})"><g filter="url(#gw)">{layered(els, lambda L, l: _neon_draw(L, False, l))[1]}</g></g>')
    ldefs = layered(els, lambda L, l: '')[0]
    border = (f'<rect x="3" y="3" width="{S - 6}" height="{S - 6}" rx="6" fill="none" stroke="url(#nbd)" stroke-width="3.5" opacity=".95"/>'
              f'<rect x="3" y="3" width="{S - 6}" height="{S - 6}" rx="6" fill="none" stroke="url(#nbd)" stroke-width="9" opacity=".25" filter="url(#nbl)"/>')
    svg = _tile_wrap(S, defs + ldefs, content, border)
    return _finish(svg, title, size, lambda im, t: add_title(im, t, (255, 255, 255), (23, 241, 255), (150, 20, 120), glow_r=10))

# =================================================================== GOLD
GOLD_HOLE = (0x3A, 0x26, 0x06)                     # engraved cut-outs: dark bronze, never gold-on-gold
GOLD_DEFS = (lg('gf', [(0, '#f1d27a'), (.18, '#e2b53e'), (.42, '#a8700f'), (.55, '#dca62c'), (.78, '#f2d06b'), (1, '#9a6410')], 0, 0, .55, 1) +
             lg('gr', [(0, '#f2d06b'), (.5, '#d9a12a'), (1, '#4a2c04')], 0, 0, 1, 1) +
             lg('gh', [(0, '#f8e39a'), (1, '#f2d06b')], 0, 0, 0, 1) +
             '<filter id="gb" filterUnits="userSpaceOnUse" x="-6" y="-6" width="36" height="36">'
             '<feGaussianBlur in="SourceAlpha" stdDeviation="0.55" result="bl"/>'
             '<feSpecularLighting in="bl" surfaceScale="2.6" specularConstant="1.1" specularExponent="18" lighting-color="#f2d887" result="sp">'
             '<feDistantLight azimuth="235" elevation="38"/></feSpecularLighting>'
             '<feComposite in="sp" in2="SourceAlpha" operator="in" result="spc"/>'
             '<feComposite in="SourceGraphic" in2="spc" operator="arithmetic" k1="0" k2="1" k3="0.7" k4="0" result="lit"/>'
             '<feGaussianBlur in="SourceAlpha" stdDeviation="0.55" result="sb"/>'
             '<feOffset in="sb" dx="0.25" dy="0.45" result="so"/>'
             '<feFlood flood-color="#000" flood-opacity=".6"/><feComposite in2="so" operator="in" result="sh"/>'
             '<feGaussianBlur in="SourceAlpha" stdDeviation="1.5" result="gl"/>'
             '<feFlood flood-color="#ffb62e" flood-opacity=".34"/><feComposite in2="gl" operator="in" result="glow"/>'
             '<feMerge><feMergeNode in="glow"/><feMergeNode in="sh"/><feMergeNode in="lit"/></feMerge></filter>')
FACE_SHADE = (0.0, 0.22, 0.42)                     # multi-part solids (cube): top lit, left mid, right darkest

def _gold_layer(L, l=0):
    o = ''.join(fillpath(e, '#3a2203', 1.25) for e in L)
    o += ''.join(fillpath(e, 'url(#gr)', 0.8) for e in L)
    fs = [e for e in L if e['t'] == 'f']
    faces = len(fs) in (2, 3)
    for e in L:
        o += fillpath(e, 'url(#gh)' if e['t'] == 'h' else 'url(#gf)')
        if faces and e['t'] == 'f':
            o += fillpath(e, '#2a1500', extra=f' fill-opacity="{FACE_SHADE[fs.index(e)]}"')
    return o

def gold_body(els):
    return GOLD_DEFS, f'<g filter="url(#gb)">{layered(els, _gold_layer, 0)[1]}</g>'

def gold_taskbar(els):
    defs, body = gold_body(els)
    return with_dark_holes(els, lambda S, pad: _wrap(defs + layered(els, _gold_layer, 0)[0], body, S, pad), GOLD_HOLE,
                           fill=0.86, feather=0.09)

def gold_tile(els, title, seed, size):
    S = 512; gs, cy, tx, ty, k = _tile_geom(bool(title))
    rnd = random.Random(seed)
    defs = (GOLD_DEFS +
            f'<radialGradient id="gbg" cx="{S / 2}" cy="{cy}" r="{S * .75}" gradientUnits="userSpaceOnUse">'
            '<stop offset="0" stop-color="#3c2a0b"/><stop offset=".55" stop-color="#150d04"/><stop offset="1" stop-color="#050302"/></radialGradient>' +
            lg('gbd', [(0, '#f2d06b'), (.35, '#d9a12a'), (.7, '#7a4f0c'), (1, '#e9b738')], 0, 0, 1, 1) +
            '<pattern id="gp" width="14" height="14" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">'
            '<rect width="14" height="1.2" fill="#ffd877" opacity=".07"/></pattern>'
            '<linearGradient id="gsh" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".0"/>'
            '<stop offset=".42" stop-color="#fff" stop-opacity=".0"/><stop offset=".5" stop-color="#fff2b8" stop-opacity=".12"/>'
            '<stop offset=".58" stop-color="#fff" stop-opacity=".0"/></linearGradient>')
    d, b = layered(els, _gold_layer, 0)
    corners = ''.join(f'<path d="M{x} {y - 9} L{x + 9} {y} L{x} {y + 9} L{x - 9} {y} Z" fill="url(#gbd)"/>'
                      for x, y in ((22, 22), (S - 22, 22), (22, S - 22), (S - 22, S - 22)))
    content = (f'<rect width="{S}" height="{S}" fill="url(#gbg)"/><rect width="{S}" height="{S}" fill="url(#gp)"/>'
               f'<rect width="{S}" height="{S}" fill="url(#gsh)"/>'
               f'{_sparkles(rnd, S, ["#ffe9a0", "#ffc83a", "#f2d06b"], 5, .06, .5, (2.5, 5))}')
    border = (f'<rect x="2" y="2" width="{S - 4}" height="{S - 4}" rx="4" fill="none" stroke="url(#gbd)" stroke-width="4"/>'
              f'<rect x="13" y="13" width="{S - 26}" height="{S - 26}" fill="none" stroke="url(#gbd)" stroke-width="1.2" opacity=".6"/>{corners}')
    svg = _tile_wrap(S, defs, content, border)
    glyph = _layer_img(els, GOLD_DEFS + d, f'<g filter="url(#gb)">{b}</g>', tx, ty, k, S, hole=GOLD_HOLE, out=size)
    return _finish(svg, title, size, lambda im, t: add_title(im, t, ((242, 208, 107), (190, 125, 22)), (255, 170, 30), (50, 28, 2), glow_r=8, glow_a=150), over=glyph)

# =================================================================== HOLO
HOLO_STOPS = [(0, '#00e0ff'), (.2, '#4f7bff'), (.4, '#b244ff'), (.6, '#ff3fae'), (.78, '#ffb01f'), (.9, '#2dff86'), (1, '#00e0ff')]
HOLO_INK = '#20104A'
HOLO_DEFS = (lg('hf', HOLO_STOPS, 0, 2, 24, 22, 'userSpaceOnUse') +
             lg('hr', [(0, '#ffffff'), (.5, '#ecdcff'), (1, '#b4cfff')], 0, 0, 1, 1) +
             lg('hs', [(0, '#fff', 0), (.38, '#fff', 0), (.5, '#fff', .5), (.62, '#fff', 0), (1, '#fff', 0)], 0, 0, 24, 24, 'userSpaceOnUse') +
             lg('hd', [(0, '#000', 0), (1, '#3a1a8a', .5)], 0, 0, 0, 1) +
             '<filter id="hg" filterUnits="userSpaceOnUse" x="-6" y="-6" width="36" height="36">'
             '<feGaussianBlur in="SourceAlpha" stdDeviation="0.5" result="bl"/>'
             '<feSpecularLighting in="bl" surfaceScale="2" specularConstant="1" specularExponent="16" lighting-color="#ffffff" result="sp">'
             '<feDistantLight azimuth="225" elevation="40"/></feSpecularLighting>'
             '<feComposite in="sp" in2="SourceAlpha" operator="in" result="spc"/>'
             '<feComposite in="SourceGraphic" in2="spc" operator="arithmetic" k1="0" k2="1" k3="0.4" k4="0" result="lit"/>'
             '<feGaussianBlur in="SourceGraphic" stdDeviation="1.3" result="aura"/>'
             '<feColorMatrix in="aura" type="matrix" values="1 0 0 0 0  0 1 0 0 0  0 0 1 0 0  0 0 0 .75 0" result="aura2"/>'
             '<feMerge><feMergeNode in="aura2"/><feMergeNode in="lit"/></feMerge></filter>')

def _holo_layer(L, l, iw, rim=0.7):
    nh = [e for e in L if e['t'] != 'h']
    o = ''.join(fillpath(e, 'url(#hr)', rim) for e in nh)
    o += ''.join(fillpath(e, 'url(#hf)') for e in nh)
    o += ''.join(fillpath(e, 'url(#hd)') for e in nh)
    fs = [e for e in L if e['t'] == 'f']
    if fs:                                          # dark inner outline: stroke of the edge clipped to the inside of the shape
        shape = ''.join(fillpath(e, '#fff') for e in fs)
        edge = ''.join(linepath(e, HOLO_INK, 2 * iw) for e in fs)
        o += (f'<mask id="im{l}" maskUnits="userSpaceOnUse" x="-20" y="-20" width="64" height="64">{shape}</mask>'
              f'<g mask="url(#im{l})" opacity=".6">{edge}</g>')
    sheen = ''.join(fillpath(e, '#fff') for e in nh)
    if sheen:
        o += (f'<mask id="sm{l}" maskUnits="userSpaceOnUse" x="-20" y="-20" width="64" height="64">{sheen}</mask>'
              f'<rect x="-20" y="-20" width="64" height="64" fill="url(#hs)" mask="url(#sm{l})"/>')
    o += ''.join(fillpath(e, '#fff') for e in L if e['t'] == 'h')
    return o

def holo_body(els, small=False):
    iw = 1.1 if small else 0.55                      # ~1 px at 24-32 px for the small variant
    d, b = layered(els, lambda L, l: _holo_layer(L, l, iw, 0.35 if small else 0.7), 0.7)
    return HOLO_DEFS + d, f'<g filter="url(#hg)">{b}</g>'

def holo_taskbar(els, small=False):
    defs, body = holo_body(els, small)
    return fit(lambda S, pad: _wrap(defs, body, S, pad), els, fill=0.86, feather=0.09)

def holo_tile(els, title, seed, size):
    S = 512; gs, cy, tx, ty, k = _tile_geom(bool(title))
    rnd = random.Random(seed)
    d, b = holo_body(els)
    defs = (lg('hbg', [(0, '#171248'), (.6, '#0b0824'), (1, '#05030f')], 0, 0, .3, 1) +
            lg('hir', [(0, '#27e6ff', .30), (.35, '#7a5cff', .10), (.65, '#ff3fcf', .10), (1, '#ffd24a', .24)], 0, 0, 1, 1) +
            lg('hbd', HOLO_STOPS, 0, 0, 1, 1))
    content = (f'<rect width="{S}" height="{S}" fill="url(#hbg)"/>'
               f'<rect width="{S}" height="{S}" fill="url(#hir)"/>'                            # calm iridescent diagonal wash, no blobs
               f'<rect width="{S}" height="{S}" fill="#000" opacity=".25"/>'                  # background 25% darker
               f'{_sparkles(rnd, S, ["#ffffff", "#aef6ff", "#ffc2f1", "#fff3b8"], 6, .06, .5, (2.5, 5))}')
    border = f'<rect x="2" y="2" width="{S - 4}" height="{S - 4}" rx="4" fill="none" stroke="url(#hbd)" stroke-width="4"/>'
    svg = _tile_wrap(S, defs, content, border)
    glyph = _layer_img(els, d, b, tx, ty, k, S, hole='#0b0626', hole_op=.85, out=size)               # eyes etc. read as dark cut-outs
    return _finish(svg, title, size, lambda im, t: add_title(im, t, ((255, 255, 255), (200, 190, 255)), (170, 120, 255), (40, 20, 100), glow_r=9), over=glyph)

# =================================================================== GLASS
GLASS_DEFS = (lg('lf', [(0, '#ffffff'), (.45, '#d6ecff'), (1, '#9cc0ff')], 0, 0, .35, 1) +
              '<filter id="lg" filterUnits="userSpaceOnUse" x="-6" y="-6" width="36" height="36">'
              '<feGaussianBlur in="SourceAlpha" stdDeviation="0.5" result="bl"/>'
              '<feSpecularLighting in="bl" surfaceScale="1.6" specularConstant=".8" specularExponent="14" lighting-color="#ffffff" result="sp">'
              '<feDistantLight azimuth="225" elevation="40"/></feSpecularLighting>'
              '<feComposite in="sp" in2="SourceAlpha" operator="in" result="spc"/>'
              '<feComposite in="SourceGraphic" in2="spc" operator="arithmetic" k1="0" k2="1" k3="0.5" k4="0" result="lit"/>'
              # dark soft shadow under the glyph
              '<feGaussianBlur in="SourceAlpha" stdDeviation="1.25" result="sb"/><feOffset in="sb" dx="0" dy="1.1" result="so"/>'
              '<feFlood flood-color="#03061f" flood-opacity=".7"/><feComposite in2="so" operator="in" result="sh"/>'
              '<feGaussianBlur in="SourceAlpha" stdDeviation="1.4" result="gl"/>'
              '<feFlood flood-color="#bfe0ff" flood-opacity=".2"/><feComposite in2="gl" operator="in" result="glow"/>'
              '<feMerge><feMergeNode in="sh"/><feMergeNode in="glow"/><feMergeNode in="lit"/></feMerge></filter>')

def _glass_layer(L, l, edge=0.55):
    body = ''.join(fillpath(e, 'url(#lf)') for e in L if e['t'] != 'h')
    o = f'<g opacity=".6">{body}</g>' if body else ''                       # white fill alpha 60%
    o += ''.join(linepath(e, '#ffffff', edge) for e in L if e['t'] != 'h')  # pure white edge
    o += ''.join(fillpath(e, '#fff', extra=' opacity=".95"') for e in L if e['t'] == 'h')
    return o

def glass_body(els, small=False):
    edge = 0.8 if small else 0.55                   # linepath is centred on the contour; stroke ~1.5 px at 96 px icon / ~1.6 px at 32 px
    d, b = layered(els, lambda L, l: _glass_layer(L, l, edge), 0.6)
    return GLASS_DEFS + d, f'<g filter="url(#lg)">{b}</g>'

def glass_taskbar(els, small=False):
    defs, body = glass_body(els, small)
    return fit(lambda S, pad: _wrap(defs, body, S, pad), els, fill=0.86, feather=0.09)

def glass_tile(els, title, seed, size):
    S = 512; gs, cy, tx, ty, k = _tile_geom(bool(title))
    rnd = random.Random(seed)
    d, b = glass_body(els)
    defs = (d + lg('lbg', [(0, '#1d4a9c'), (.5, '#2a3598'), (1, '#1a1670')], 0, 0, 1, 1) +
            lg('lsh', [(0, '#000', 0), (1, '#02051a', .45)], 0, 0, 0, 1) +
            lg('lbd', [(0, '#ffffff', .95), (.5, '#ffffff', .25), (1, '#ffffff', .6)], 0, 0, 1, 1))
    defs = GLASS_DEFS + defs
    content = (f'<rect width="{S}" height="{S}" fill="url(#lbg)"/><rect width="{S}" height="{S}" fill="url(#lsh)"/>'
               f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})">{b}</g>')
    border = (f'<rect x="2" y="2" width="{S - 4}" height="{S - 4}" rx="4" fill="none" stroke="url(#lbd)" stroke-width="4"/>')
    svg = _tile_wrap(S, defs, content, border)
    return _finish(svg, title, size, lambda im, t: add_title(im, t, (255, 255, 255), (4, 8, 40), (14, 20, 80), glow_r=7, glow_a=230))

# =================================================================== PIXEL
# true pixel grid: glyph is rasterised straight onto a GxG grid (coverage >= 50%), 1 px outline, flat bands, NEAREST upscale
PIX = dict(out=(11, 26, 58), top=(111, 211, 255), mid=(47, 107, 255), low=(27, 63, 168), hi=(224, 242, 255))
PIX_BG, PIX_BG2 = (8, 18, 42), (6, 13, 32)

def _pix_cov(els, vb, G, grow=0.0, ss=8):
    x, y, w = vb
    body = ''.join(fillpath(e, '#000', grow) for e in els)
    im = sh.render(f'<svg {NS} width="{G * ss}" height="{G * ss}" viewBox="{x:.3f} {y:.3f} {w:.3f} {w:.3f}">{body}</svg>', G * ss)
    return np.asarray(im.getchannel('A').resize((G, G), Image.BOX)) >= 128

def _cross(m):
    d = m.copy()
    d[1:] |= m[:-1]; d[:-1] |= m[1:]; d[:, 1:] |= m[:, :-1]; d[:, :-1] |= m[:, 1:]
    return d

def _pix_sprite(els, vb, G, grow=0.0, ink=()):
    layers = sorted({e['layer'] for e in els})
    masks = []
    for l in layers:
        L = [e for e in els if e['layer'] == l and e['t'] != 'h']
        if L: masks.append(_pix_cov(L, vb, G, grow))
    allm = np.zeros((G, G), bool)
    for m in masks: allm |= m
    rows = np.where(allm.any(axis=1))[0]
    r0, r1 = (rows.min(), rows.max()) if len(rows) else (0, G - 1)
    out = np.zeros((G, G, 4), np.uint8)
    for m in masks:
        ol = _cross(m) & ~m
        out[ol] = PIX['out'] + (255,)
        for r in range(G):
            t = (r - r0) / max(1, r1 - r0 + 1)
            c = PIX['top'] if t < .34 else PIX['mid'] if t < .74 else PIX['low']
            out[r][m[r]] = c + (255,)
        if ink and m is masks[0]:                    # bold ink lines (outline colour) drawn inside this layer's fill
            out[_pix_cov(list(ink), vb, G, 0.0) & m] = PIX['out'] + (255,)
    hl = [e for e in els if e['t'] == 'h']
    if hl:
        hm = _pix_cov(hl, vb, G, 0.0) & (out[..., 3] > 0) & ~(out[..., :3] == PIX['out']).all(axis=2)
        out[hm] = PIX['hi'] + (255,)
    return Image.fromarray(out, 'RGBA')

def _pix_chrome():
    """Chrome simplified for the pixel grid: bold disc + three 120-degree seams + big centre (fewer, bolder pixels)"""
    import math
    seams = ''.join(f'M{12 + 4.2 * math.cos(math.radians(a)):.2f} {12 + 4.2 * math.sin(math.radians(a)):.2f} '
                    f'L{12 + 11.6 * math.cos(math.radians(a)):.2f} {12 + 11.6 * math.sin(math.radians(a)):.2f} ' for a in (90, 210, 330))
    return ([sh.F(sh.circ(12, 12, 11.2)), sh.F(sh.circ(12, 12, 4.7), layer=1), sh.H(sh.circ(12, 12, 3.0), layer=1)],
            [sh.S(seams, 2.1)])

def _pix_prepare(els):
    """(elements, ink strokes) used for the pixel render; per-glyph pixel-art simplifications live here"""
    if els is sh.GLYPHS.get('chrome'):
        e2, ink = _pix_chrome()
        return e2, ink
    return els, ()

def _pix_vb(els, G):
    """glyph bbox -> viewBox so the glyph + its 1 px outline fill the GxG grid"""
    x0, y0, x1, y1 = _bbox(els)
    side = max(x1 - x0, y1 - y0) * G / (G - 2.4)
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    return (cx - side / 2, cy - side / 2, side)

_PIX_CACHE = {}
def pixel_grid(els, G):
    key = (id(els), G)
    if key not in _PIX_CACHE:
        if len(_PIX_CACHE) > 64: _PIX_CACHE.clear()
        e2, ink = _pix_prepare(els)
        _PIX_CACHE[key] = _pix_sprite(e2, _pix_vb(e2, G), G, grow=0.0 if G >= 32 else 0.45, ink=ink)
    return _PIX_CACHE[key]

def pixel_taskbar(els, G=32, out=256):
    return pixel_grid(els, G).resize((out, out), Image.NEAREST)

def _pix_grid_for(size):
    """integer-scale grid for an output size: native grid up to 32 px, otherwise the biggest of 32/24/20/16 that divides it"""
    if size <= 32: return size
    for g in (32, 24, 20, 16):
        if size % g == 0: return g
    return 32

def pixel_frames(els, sizes, base=None):
    """explicit per-size pixel-art renders (ICO small sizes stay razor sharp; everything is NEAREST, never smoothed)"""
    return {s: pixel_grid(els, _pix_grid_for(s)).resize((s, s), Image.NEAREST) for s in sizes}

def pixel_tile(els, title, seed, size):
    G = 80; B = 8; q = G / 96                       # 80 blocks x 8 px = 640 (layout designed on a 96 grid, scaled by q)
    rnd = random.Random(seed)
    img = Image.new('RGBA', (G, G), PIX_BG + (255,))
    for y in range(G):                               # dithered vertical shading toward the bottom
        for x in range(G):
            t = y / G
            if t > .7 and (x + y) % 2 == 0 and rnd.random() < (t - .7) * 1.8:
                img.putpixel((x, y), (27, 63, 168, 255) if t > .86 else (16, 36, 92, 255))
    stars = [(47, 107, 255, 255), (111, 211, 255, 255), (224, 242, 255, 255), (30, 56, 120, 255)]
    for _ in range(round(30 * q * q)):
        x, y = rnd.randrange(3, G - 3), rnd.randrange(3, int(G * .62))
        img.putpixel((x, y), rnd.choice(stars))
        if rnd.random() < .12:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)): img.putpixel((x + dx, y + dy), (30, 56, 120, 255))
    gs, cy = (round(46 * q), round(38 * q)) if title else (round(56 * q), round(48 * q))
    spr = _pix_sprite(els, (0, 0, 24), gs, grow=0.0)
    gx, gy = G // 2 - gs // 2, cy - gs // 2
    shadow = Image.new('RGBA', spr.size, (0, 0, 0, 0))
    shadow.paste((4, 9, 24, 255), mask=spr.getchannel('A'))
    img.alpha_composite(shadow, (gx + 1, gy + 2))   # hard drop-shadow, 1 block
    img.alpha_composite(spr, (gx, gy))
    if title:                                        # pixel title: render small, threshold, no antialias
        size_f = round(12 * q)
        while True:
            font = ImageFont.truetype(PIXFONT, size_f)
            bb = font.getbbox(title)
            if bb[2] - bb[0] <= G - round(14 * q) or size_f <= 7: break
            size_f -= 1
        tw, th = bb[2] - bb[0], bb[3] - bb[1]
        m = Image.new('L', (G, G), 0)
        md = ImageDraw.Draw(m); md.fontmode = '1'
        ty0 = round(76 * q); tx, ty = (G - tw) // 2 - bb[0], ty0 - bb[1]
        md.text((tx, ty), title, font=font, fill=255)
        ol = m.filter(ImageFilter.MaxFilter(3))
        for x in range(G):
            for y in range(G):
                if ol.getpixel((x, y)) and not m.getpixel((x, y)): img.putpixel((x, y), PIX['out'] + (255,))
        for x in range(G):
            for y in range(G):
                if m.getpixel((x, y)): img.putpixel((x, y), PIX['top'] + (255,) if y > ty0 + th * .5 else PIX['hi'] + (255,))
    # 1-block border with notched corners + inner line
    for i in range(G):
        for j, c in ((0, PIX['mid'] + (255,)), (G - 1, PIX['low'] + (255,))):
            for (x, y) in ((i, j), (j, i)):
                if 1 <= i <= G - 2: img.putpixel((x, y), c)
    for i in range(2, G - 2):
        for (x, y) in ((i, 1), (1, i)): img.putpixel((x, y), (16, 36, 92, 255))
        for (x, y) in ((i, G - 2), (G - 2, i)): img.putpixel((x, y), PIX['out'] + (255,))
    for x, y in ((0, 0), (G - 1, 0), (0, G - 1), (G - 1, G - 1)):
        img.putpixel((x, y), PIX['top'] + (255,))
    big = img.resize((G * B, G * B), Image.NEAREST)
    return (big if size == G * B else big.resize((size, size), Image.NEAREST)).convert('RGB')

# =================================================================== SYSTEM  (Solo Leveling "System" window / HUD)
SYS = '#6FD3FF'
SYS_DEFS = ('<filter id="sy" filterUnits="userSpaceOnUse" x="-8" y="-8" width="40" height="40">'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="0.8" result="b1"/>'
            f'<feFlood flood-color="{SYS}" flood-opacity=".9"/><feComposite in2="b1" operator="in" result="a1"/>'
            '<feGaussianBlur in="SourceAlpha" stdDeviation="2.3" result="b2"/>'
            '<feFlood flood-color="#2f9bff" flood-opacity=".6"/><feComposite in2="b2" operator="in" result="a2"/>'
            '<feMerge><feMergeNode in="a2"/><feMergeNode in="a1"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')

def _sys_draw(els):
    o = ''
    for l in sorted({e['layer'] for e in els}):
        L = [e for e in els if e['layer'] == l]
        o += ''.join(fillpath(e, SYS) for e in L if e['t'] != 'h')
        o += ''.join(fillpath(e, '#EAFBFF') for e in L if e['t'] == 'h')
    return o

def _sys_frame(C, small):
    """HUD frame on a CxC canvas: faint panel + scan-lines, thin rect, corner brackets (+ blurred glow copy)"""
    m = int(C * 0.043)
    panel = Image.new('RGBA', (C, C), (0, 0, 0, 0)); pd = ImageDraw.Draw(panel)
    pd.rectangle((m, m, C - m, C - m), fill=(5, 16, 40, 175))
    if not small:
        for y in range(m + 4, C - m, int(C * .024)): pd.line((m + 2, y, C - m - 2, y), fill=(111, 211, 255, 20), width=max(1, C // 256))
    ln = Image.new('RGBA', (C, C), (0, 0, 0, 0)); d = ImageDraw.Draw(ln)
    fw = max(2, round(C * (0.020 if small else 0.0085)))
    d.rectangle((m, m, C - m, C - m), outline=(111, 211, 255, 150 if small else 120), width=fw)
    L = int(C * (0.20 if small else 0.15)); T = max(3, round(C * (0.036 if small else 0.017))); o = T // 2
    a, b = m - o, C - m + o
    for (x, y, sx, sy) in ((a, a, 1, 1), (b, a, -1, 1), (a, b, 1, -1), (b, b, -1, -1)):
        d.line((x - sx * o, y, x + sx * L, y), fill=SYS + 'ff', width=T)
        d.line((x, y - sy * o, x, y + sy * L), fill=SYS + 'ff', width=T)
    if not small:
        for (x, y, w, h) in ((C // 2 - 14, m - 3, 28, 6), (C // 2 - 14, C - m - 3, 28, 6), (m - 3, C // 2 - 14, 6, 28), (C - m - 3, C // 2 - 14, 6, 28)):
            d.rectangle((x, y, x + w, y + h), fill=(111, 211, 255, 200))
    glow = ln.filter(ImageFilter.GaussianBlur(C * 0.012))
    glow.putalpha(glow.getchannel('A').point(lambda v: min(255, int(v * 1.6))))
    return Image.alpha_composite(Image.alpha_composite(panel, glow), ln)

def system_taskbar(els, small=False):
    C = 512
    body = f'<g filter="url(#sy)">{_sys_draw(els)}</g>'
    g = fit(lambda S, pad: _wrap(SYS_DEFS, body, S, pad), els, out=int(C * (0.90 if small else 0.86)), fill=0.80, feather=0.12)
    canvas = _sys_frame(C, small)
    off = (C - g.width) // 2
    if not small:                                    # faint scan-lines across the glyph itself
        ga = g.getchannel('A')
        sl = Image.new('RGBA', g.size, (0, 0, 0, 0)); sd = ImageDraw.Draw(sl)
        for y in range(0, g.height, 12): sd.line((0, y, g.width, y), fill=(4, 14, 40, 55), width=2)
        sl.putalpha(ImageChops.multiply(sl.getchannel('A'), ga)); g = Image.alpha_composite(g, sl)
    canvas.alpha_composite(g, (off, off))
    return canvas.resize((256, 256), Image.LANCZOS)

def _tracked(draw, text, font, x, base, fill, track):
    for ch in text:
        draw.text((x, base), ch, font=font, fill=fill, anchor='ls')
        x += font.getlength(ch) + track
    return x

def system_title(im, text):
    S = im.width; f = S / 512
    text = text.upper(); size = 36
    while True:
        font = ImageFont.truetype(sh.FONT, round(size * f)); track = 5 * f
        w = sum(font.getlength(c) for c in text) + track * (len(text) - 1)
        if w <= S - 190 * f or size <= 20: break
        size -= 2
    ch = font.getbbox('H')[3] - font.getbbox('H')[1]
    base = S - 78 * f + ch / 2; x0 = (S - w) / 2
    glow = Image.new('RGBA', im.size, (0, 0, 0, 0))
    _tracked(ImageDraw.Draw(glow), text, font, x0, base, (111, 211, 255, 255), track)
    im = Image.alpha_composite(im, glow.filter(ImageFilter.GaussianBlur(7 * f)))
    _tracked(ImageDraw.Draw(im), text, font, x0, base, (214, 242, 255, 255), track)
    return im

def system_tile(els, title, seed, size):
    S = 512; gs, cy, tx, ty, k = _tile_geom(bool(title))
    rnd = random.Random(seed)
    defs = (SYS_DEFS + lg('sbg', [(0, '#081a3c'), (.6, '#040d22'), (1, '#02060f')], 0, 0, .25, 1) +
            '<pattern id="ssl" width="6" height="6" patternUnits="userSpaceOnUse"><rect width="6" height="1.6" fill="#6FD3FF" opacity=".07"/></pattern>'
            '<filter id="sbl" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="4"/></filter>')
    x0, y0, x1, y1 = 28, 28, S - 28, S - 28; Ln = 48
    br = ''.join(f'M{x} {y + sy * Ln} V{y} H{x + sx * Ln}' for x, y, sx, sy in ((x0, y0, 1, 1), (x1, y0, -1, 1), (x0, y1, 1, -1), (x1, y1, -1, -1)))
    dots = ''.join(f'<rect x="{rnd.randrange(40, S - 40)}" y="{rnd.randrange(40, S - 40)}" width="3" height="3" fill="#6FD3FF" opacity="{rnd.uniform(.08, .22):.2f}"/>' for _ in range(7))
    hdr = (f'<rect x="{x0 + 16}" y="{y0 + 14}" width="8" height="8" fill="#6FD3FF" opacity=".9"/>'
           f'<rect x="{x0 + 30}" y="{y0 + 14}" width="8" height="8" fill="#6FD3FF" opacity=".5"/>'
           f'<rect x="{x0 + 44}" y="{y0 + 14}" width="8" height="8" fill="#6FD3FF" opacity=".25"/>'
           f'<line x1="{x0 + 66}" y1="{y0 + 18}" x2="{x1 - 16}" y2="{y0 + 18}" stroke="#6FD3FF" stroke-width="1.5" opacity=".3"/>')
    band = ''
    if title:
        by = S - 104
        band = (f'<rect x="60" y="{by}" width="{S - 120}" height="52" fill="#6FD3FF" opacity=".09"/>'
                f'<path d="M60 {by + 14} V{by} H74 M{S - 60} {by + 14} V{by} H{S - 74} M60 {by + 38} V{by + 52} H74 M{S - 60} {by + 38} V{by + 52} H{S - 74}" '
                f'fill="none" stroke="#6FD3FF" stroke-width="2.5" opacity=".9"/>'
                f'<line x1="60" y1="{by - 12}" x2="{S - 60}" y2="{by - 12}" stroke="#6FD3FF" stroke-width="1.2" opacity=".25"/>')
    content = (f'<rect width="{S}" height="{S}" fill="url(#sbg)"/>{dots}'
               f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" fill="#0f2f6a" fill-opacity=".34" stroke="#6FD3FF" stroke-opacity=".5" stroke-width="1.5"/>'
               f'<rect x="{x0 + 8}" y="{y0 + 8}" width="{x1 - x0 - 16}" height="{y1 - y0 - 16}" fill="none" stroke="#6FD3FF" stroke-opacity=".16" stroke-width="1"/>'
               f'{hdr}{band}'
               f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})"><g filter="url(#sy)">{_sys_draw(els)}</g></g>'
               f'<rect width="{S}" height="{S}" fill="url(#ssl)"/>'
               f'<path d="{br}" fill="none" stroke="#6FD3FF" stroke-width="9" opacity=".5" filter="url(#sbl)"/>'
               f'<path d="{br}" fill="none" stroke="#6FD3FF" stroke-width="5" stroke-linecap="square"/>')
    svg = _tile_wrap(S, defs, content, '')
    return _finish(svg, title, size, system_title)

# =================================================================== STICKER
STICKER_PAL = ['#ff3d6e', '#ff8a1f', '#ffc61f', '#17c9a0', '#2f8cff', '#8f5bff', '#ff4fc3', '#6fd626']

def sticker_color(els):
    """deterministic per-glyph (= per-app) colour from a small vivid palette"""
    return STICKER_PAL[hashlib.md5(''.join(e['d'] for e in els).encode()).digest()[0] % len(STICKER_PAL)]

def _mix(h, t):
    c = [int(h[i:i + 2], 16) for i in (1, 3, 5)]
    return '#%02x%02x%02x' % tuple(int(v + (255 - v) * t) for v in c)

STK_FILTER = ('<filter id="stf" filterUnits="userSpaceOnUse" x="-10" y="-10" width="44" height="44">'
              '<feGaussianBlur in="SourceAlpha" stdDeviation="0.22" result="sb"/><feOffset in="sb" dx="0.6" dy="0.8" result="so"/>'
              '<feFlood flood-color="#04051a" flood-opacity=".6"/><feComposite in2="so" operator="in" result="sh"/>'
              '<feMerge><feMergeNode in="sh"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')

def _stk_draw(els, col, grow):
    o = ''
    for l in sorted({e['layer'] for e in els}):
        L = [e for e in els if e['layer'] == l]
        o += ''.join(fillpath(e, '#ffffff', grow) for e in L if e['t'] != 'h')       # dilated white die-cut outline
        o += ''.join(fillpath(e, col) for e in L if e['t'] != 'h')
        o += ''.join(fillpath(e, _mix(col, .6)) for e in L if e['t'] == 'h')
    return o

def sticker_taskbar(els, small=False):
    col = sticker_color(els); grow = 1.7 if small else 1.1
    body = f'<g filter="url(#stf)">{_stk_draw(els, col, grow)}</g>'
    return fit(lambda S, pad: _wrap(STK_FILTER, body, S, pad), els, fill=0.86, feather=0.06)

def sticker_tile(els, title, seed, size):
    S = 512; gs, cy, tx, ty, k = _tile_geom(bool(title))
    rnd = random.Random(seed)
    col = sticker_color(els)
    dots = ''.join(f'<circle cx="{rnd.uniform(20, S - 20):.0f}" cy="{rnd.uniform(20, S - 20):.0f}" r="{rnd.uniform(1.5, 3.5):.1f}" fill="#ffffff" opacity="{rnd.uniform(.05, .12):.2f}"/>' for _ in range(8))
    defs = (STK_FILTER + lg('kbg', [(0, '#1f2140'), (.6, '#141630'), (1, '#0b0c1e')], 0, 0, .3, 1))
    content = (f'<rect width="{S}" height="{S}" fill="url(#kbg)"/>{dots}'
               f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})"><g filter="url(#stf)">'
               f'<g transform="rotate(-8 12 12)">{_stk_draw(els, col, 1.1)}</g></g></g>')
    svg = _tile_wrap(S, defs, content, f'<rect x="1.5" y="1.5" width="{S - 3}" height="{S - 3}" fill="none" stroke="#ffffff" stroke-opacity=".12" stroke-width="3"/>')
    return _finish(svg, title, size, lambda im, t: add_title(im, t, (255, 255, 255), None, (14, 14, 40), glow_r=0))

MODES = {
    'neon': (neon_taskbar, neon_tile), 'pixel': (pixel_taskbar, pixel_tile), 'gold': (gold_taskbar, gold_tile),
    'holo': (holo_taskbar, holo_tile), 'glass': (glass_taskbar, glass_tile),
    'system': (system_taskbar, system_tile), 'sticker': (sticker_taskbar, sticker_tile),
}

# per-style ICO/preview hook: fn(els, sizes, base256) -> {size: RGBA}. build_packs/sheet use it when present;
# styles without an entry keep the default (LANCZOS downscale of the 256 taskbar render).
SIZED = {
    'pixel': pixel_frames,
    'neon': make_sized(lambda els: neon_taskbar(els, True)),
    'holo': make_sized(lambda els: holo_taskbar(els, True)),
    'glass': make_sized(lambda els: glass_taskbar(els, True)),
    'system': make_sized(lambda els: system_taskbar(els, True)),
    'sticker': make_sized(lambda els: sticker_taskbar(els, True)),
}
