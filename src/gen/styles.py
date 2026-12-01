"""Colour styles for glyphs + Start11 tiles. Uses shadow.py geometry helpers."""
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import shadow as sh
import styles_ext

STYLES = {
    'shadow': dict(
        name='Shadow', desc='Чёрные иконки с сине-фиолетовой аурой',
        fill=('#1a1f3d', '#04050b'), rim=('#c3d0ff', '#6a5cff', '#3b2bbf'), hi=('#ffffff', '#9fb4ff'),
        aura1=('#5a32ff', .9, 1.15), aura2=('#3d8bff', 1.0, .45),
        bg=('#0d1230', '#060818', '#020208'),
        border=('#8fa2ff', .9, '#5a3dff', .35, '#2a1f8a', .6),
        title=(236, 240, 255), title_glow=(90, 70, 255), title_stroke=(20, 18, 60)),
    'azure': dict(
        name='Azure', desc='Голубые светящиеся иконки',
        fill=('#f0fdff', '#7dd3fc', '#0ea5e9'), rim=('#bae6fd', '#0284c7', '#075985'), hi=('#ffffff', '#e0f2fe'), rim_w=0.22,
        aura1=('#22d3ee', .75, 1.15), aura2=('#38bdf8', .95, .45),
        bg=('#06263f', '#03121f', '#01070d'),
        border=('#a5f3fc', .9, '#0ea5e9', .35, '#075985', .6),
        title=(240, 252, 255), title_glow=(14, 165, 233), title_stroke=(4, 30, 50)),
    'white': dict(
        name='White', desc='Белые минималистичные иконки',
        fill=('#ffffff', '#e2e8f0'), rim=('#e2e8f0', '#94a3b8', '#475569'), hi=('#ffffff', '#f1f5f9'), rim_w=0.22,
        aura1=('#ffffff', .45, 1.2), aura2=('#e2e8f0', .8, .4),
        bg=('#20232b', '#121419', '#08090c'),
        border=('#f1f5f9', .7, '#94a3b8', .25, '#475569', .5),
        title=(255, 255, 255), title_glow=(190, 200, 220), title_stroke=(20, 22, 28)),
    'black': dict(
        name='Black', desc='Чёрные иконки с серебряной кромкой',
        fill=('#2b2e36', '#000000'), rim=('#ffffff', '#a1a1aa', '#52525b'), hi=('#ffffff', '#d4d4d8'),
        aura1=('#ffffff', .22, 1.2), aura2=('#d4d4d8', .55, .4),
        bg=('#111113', '#060607', '#000000'),
        border=('#d4d4d8', .55, '#52525b', .25, '#27272a', .6),
        title=(244, 244, 245), title_glow=(120, 120, 130), title_stroke=(0, 0, 0)),
}

TILE_PX = 640   # Start11 tiles: native render, saved as JPEG

STYLES.update(styles_ext.EXT)   # new modes: neon, pixel, gold, holo, glass, system, sticker (see styles_ext.py)

def _grad(gid, stops, vertical=True):
    n = len(stops)
    s = ''.join(f'<stop offset="{i / (n - 1):.2f}" stop-color="{c}"/>' for i, c in enumerate(stops))
    return f'<linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1">{s}</linearGradient>'

def defs(st):
    a1c, a1o, a1b = st['aura1']; a2c, a2o, a2b = st['aura2']
    return (_grad('bk', st['fill']) + _grad('se', st['rim']) + _grad('hi', st['hi']) +
            '<filter id="au" x="-40%" y="-40%" width="180%" height="180%">'
            f'<feGaussianBlur in="SourceAlpha" stdDeviation="{a1b}" result="b1"/>'
            f'<feFlood flood-color="{a1c}" flood-opacity="{a1o}"/><feComposite in2="b1" operator="in" result="a1"/>'
            f'<feGaussianBlur in="SourceAlpha" stdDeviation="{a2b}" result="b2"/>'
            f'<feFlood flood-color="{a2c}" flood-opacity="{a2o}"/><feComposite in2="b2" operator="in" result="a2"/>'
            '<feMerge><feMergeNode in="a1"/><feMergeNode in="a2"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')

def use(style):
    sh.DEFS = defs(STYLES[style])
    sh.RIM = STYLES[style].get('rim_w', 0.6)

def taskbar(els, style):
    mode = STYLES[style].get('mode')
    if mode: return styles_ext.MODES[mode][0](els)
    use(style)
    return sh.fit_taskbar(els)

def icon_frames(els, style, sizes, base=None):
    """Optional per-style hook: {size: RGBA} rendered explicitly for each size (pixel: NEAREST pixel grid; neon/holo/glass/
    system/sticker: dedicated small-size variant). None -> style has no hook, caller downscales the 256px base as before."""
    fn = styles_ext.SIZED.get(STYLES[style].get('mode'))
    return fn(els, sizes, base if base is not None else taskbar(els, style)) if fn else None

def tile_svg(els, titled, st, S=512, seed=1):
    """opaque square tile on a 512 viewBox: clean linear gradient + faint edge vignette, thin border, no blobs/fog/embers.
    Only the glyph's own aura (filter in defs) glows."""
    RB = 10  # лёгкое скругление только у обводки
    gs = 250 if titled else 300
    cy = 205 if titled else 256
    k = gs / 24
    tx, ty = S / 2 - gs / 2, cy - gs / 2
    b0, b1, b2 = st['bg']
    d0, do0, d1, do1, d2, do2 = st['border']
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}"><defs>{defs(st)}'
            f'<linearGradient id="bg" x1="0" y1="0" x2="0.3" y2="1"><stop offset="0" stop-color="{b0}"/><stop offset=".6" stop-color="{b1}"/><stop offset="1" stop-color="{b2}"/></linearGradient>'
            f'<radialGradient id="vg" cx="{S / 2}" cy="{S / 2}" r="{S * 0.78}" gradientUnits="userSpaceOnUse">'
            f'<stop offset=".55" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".38"/></radialGradient>'
            f'<linearGradient id="bd" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{d0}" stop-opacity="{do0}"/><stop offset=".5" stop-color="{d1}" stop-opacity="{do1}"/><stop offset="1" stop-color="{d2}" stop-opacity="{do2}"/></linearGradient>'
            f'<clipPath id="cl"><rect width="{S}" height="{S}"/></clipPath></defs>'
            f'<g clip-path="url(#cl)"><rect width="{S}" height="{S}" fill="url(#bg)"/><rect width="{S}" height="{S}" fill="url(#vg)"/>'
            f'<g transform="translate({tx:.1f},{ty:.1f}) scale({k:.4f})">{sh.glyph_body(els)}</g></g>'
            f'<rect x="1.5" y="1.5" width="{S - 3}" height="{S - 3}" rx="{RB}" fill="none" stroke="url(#bd)" stroke-width="3"/></svg>')

def add_title(img, text, st):
    S = img.width; f = S / 512        # layout designed at 512
    size = 64
    while True:
        font = ImageFont.truetype(sh.FONT, round(size * f))
        bb = font.getbbox(text)
        if bb[2] - bb[0] <= S - 70 * f or size <= 28: break
        size -= 2
    x = (S - (bb[2] - bb[0])) / 2 - bb[0]; y = S - (118 - (64 - size) * 0.4) * f
    glow = Image.new('RGBA', img.size, (0, 0, 0, 0))
    ImageDraw.Draw(glow).text((x, y), text, font=font, fill=st['title_glow'] + (255,))
    img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(5 * f)))      # tight glow, not smoke
    ImageDraw.Draw(img).text((x, y), text, font=font, fill=st['title'] + (255,), stroke_width=max(1, round(2 * f)), stroke_fill=st['title_stroke'] + (255,))
    return img

def tile(els, style, title=None, seed=1, size=TILE_PX):
    """opaque RGB tile, rendered natively at `size` px (no resampling)"""
    st = STYLES[style]
    if st.get('mode'): return styles_ext.MODES[st['mode']][1](els, title, seed, size)
    use(style)
    t = sh.render(tile_svg(els, bool(title), st, seed=seed), size)
    if title: t = add_title(t, title, st)
    return t.convert('RGB')
