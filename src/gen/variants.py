"""Reference implementation of the Glyphix variant ops (see docs/variants_spec.md).
Pure per-pixel operations on 8-bit sRGB RGBA (numpy uint8 arrays, shape HxWx4); every op returns a new array.
Rounding everywhere: round-half-up = floor(x + 0.5) on float64, then clamp to 0..255.
usage: from variants import apply_ops, load_catalog"""
import json, math, re
import numpy as np

def rnd(x):
    return np.clip(np.floor(x + 0.5), 0, 255)

def hex2rgb(h):
    h = h.lstrip('#')
    return [int(h[i:i + 2], 16) for i in (0, 2, 4)]

def rgb2hex(c):
    return '#%02X%02X%02X' % tuple(int(v) for v in c)

# ---------------------------------------------------------------- luminance / value index
def lum_index(rgb, source='lum'):
    """0..255 integer index. 'lum' = (2126R+7152G+722B+5000) div 10000 ; 'max' = max(R,G,B)"""
    r = rgb[..., 0].astype(np.int64); g = rgb[..., 1].astype(np.int64); b = rgb[..., 2].astype(np.int64)
    if source == 'max':
        return np.maximum(np.maximum(r, g), b)
    return (2126 * r + 7152 * g + 722 * b + 5000) // 10000

# ---------------------------------------------------------------- gradient LUT
def build_lut(stops):
    """stops: [[pos 0..1, '#RRGGBB'], ...] ascending pos. LUT[i], i=0..255, t=i/255; linear sRGB-component interpolation,
    clamped before first / after last stop; each component rounded half-up. Returns int array 256x3."""
    st = [(float(p), hex2rgb(c)) for p, c in stops]
    lut = np.zeros((256, 3))
    for i in range(256):
        t = i / 255.0
        if t <= st[0][0]:
            col = st[0][1]
        elif t >= st[-1][0]:
            col = st[-1][1]
        else:
            col = None
            for k in range(len(st) - 1):
                p0, c0 = st[k]; p1, c1 = st[k + 1]
                if p0 <= t <= p1:
                    u = 0.0 if p1 == p0 else (t - p0) / (p1 - p0)
                    col = [c0[j] + (c1[j] - c0[j]) * u for j in range(3)]
                    break
        lut[i] = col
    return rnd(lut).astype(np.int64)

def clamp_brand(hexcol, min_l=None, max_l=None):
    """Lightness clamp of a brand colour. L=(0.2126R+0.7152G+0.0722B)/255 (float). If L<min_l: mix toward white
    c' = c + (255-c)*t, t=(min_l-L)/(1-L). If L>max_l: mix toward black c' = c*(max_l/L). Components rounded half-up."""
    c = np.array(hex2rgb(hexcol), dtype=np.float64)
    L = (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]) / 255.0
    if min_l is not None and L < min_l:
        t = (min_l - L) / (1.0 - L)
        c = c + (255.0 - c) * t
    elif max_l is not None and L > max_l:
        c = c * (max_l / L)
    return rgb2hex(rnd(c))

def resolve_stops(op, brand=None):
    """brand_map -> concrete stops: every '{brand}' replaced by clamp_brand(brand, min_l, max_l)."""
    out = []
    bc = None
    if brand is not None:
        bc = clamp_brand(brand, op.get('min_l'), op.get('max_l'))
    for p, c in op['stops']:
        if c == '{brand}':
            if bc is None: raise ValueError('brand_map needs a brand colour')
            c = bc
        out.append([p, c])
    return out

# ---------------------------------------------------------------- ops
def op_gradient_map(px, op, brand=None):
    stops = resolve_stops(op, brand)
    lut = build_lut(stops)
    s = float(op.get('strength', 1.0))
    idx = lum_index(px[..., :3], op.get('source', 'lum'))
    mapped = lut[idx].astype(np.float64)
    src = px[..., :3].astype(np.float64)
    rgb = rnd(src + (mapped - src) * s)
    return np.dstack([rgb, px[..., 3:4].astype(np.float64)]).astype(np.uint8)

def _matrix(px, m):
    rgb = px[..., :3].astype(np.float64)
    out = rgb @ np.array(m, dtype=np.float64).T
    return np.dstack([rnd(out), px[..., 3:4].astype(np.float64)]).astype(np.uint8)

def op_hue_rotate(px, op, brand=None):
    """CSS filter hue-rotate matrix applied to plain sRGB components (no linearisation)."""
    a = math.radians(float(op['deg'])); c, s = math.cos(a), math.sin(a)
    m = [[0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928],
         [0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283],
         [0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072]]
    return _matrix(px, m)

def op_saturate(px, op, brand=None):
    """CSS filter saturate matrix (k=0 grey, 1 identity, >1 oversaturate), plain sRGB."""
    k = float(op['k'])
    m = [[0.213 + 0.787 * k, 0.715 - 0.715 * k, 0.072 - 0.072 * k],
         [0.213 - 0.213 * k, 0.715 + 0.285 * k, 0.072 - 0.072 * k],
         [0.213 - 0.213 * k, 0.715 - 0.715 * k, 0.072 + 0.928 * k]]
    return _matrix(px, m)

def op_brightness(px, op, brand=None):
    """c' = c * k (plain sRGB)"""
    k = float(op['k'])
    return np.dstack([rnd(px[..., :3].astype(np.float64) * k), px[..., 3:4]]).astype(np.uint8)

def op_contrast(px, op, brand=None):
    """c' = (c - 128) * k + 128 (plain sRGB)"""
    k = float(op['k'])
    return np.dstack([rnd((px[..., :3].astype(np.float64) - 128.0) * k + 128.0), px[..., 3:4]]).astype(np.uint8)

def op_alpha(px, op, brand=None):
    """A' = round(A * scale * m(L)),  m = a0 + (a1-a0)*clamp((L-lo)/(hi-lo),0,1), L = lum_index/255.
    Defaults: scale 1, lo 0, hi 1, a0 1, a1 1. RGB untouched."""
    scale = float(op.get('scale', 1.0)); lo = float(op.get('lo', 0.0)); hi = float(op.get('hi', 1.0))
    a0 = float(op.get('a0', 1.0)); a1 = float(op.get('a1', 1.0))
    L = lum_index(px[..., :3], 'lum').astype(np.float64) / 255.0
    t = np.clip((L - lo) / (hi - lo), 0.0, 1.0)
    m = a0 + (a1 - a0) * t
    a = rnd(px[..., 3].astype(np.float64) * scale * m)
    return np.dstack([px[..., :3].astype(np.float64), a]).astype(np.uint8)

def op_gamma(px, op, brand=None):
    """c' = round(255 * (c/255) ** (1/g)) via a 256-entry LUT (g>1 lifts mid-tones, black and white fixed)."""
    g = float(op['g'])
    lut = rnd(255.0 * (np.arange(256) / 255.0) ** (1.0 / g)).astype(np.uint8)
    return np.dstack([lut[px[..., :3]], px[..., 3:4]]).astype(np.uint8)

def op_mix(px, op, brand=None):
    """c' = round(c + (C - c) * k), C = op colour ('#RRGGBB' or '{brand}' clamped like brand_map), k 0..1."""
    col = op['color']
    if col == '{brand}':
        if brand is None: raise ValueError('mix {brand} needs a brand colour')
        col = clamp_brand(brand, op.get('min_l'), op.get('max_l'))
    C = np.array(hex2rgb(col), dtype=np.float64); k = float(op['k'])
    rgb = px[..., :3].astype(np.float64)
    return np.dstack([rnd(rgb + (C - rgb) * k), px[..., 3:4]]).astype(np.uint8)

def op_colorize(px, op, brand=None):
    """Replace the colour of SATURATED pixels, leave greys/white/black untouched.
    mx=max(R,G,B), mn=min(R,G,B), S=(mx-mn)/mx (0 if mx=0), w=clamp(S*gain,0,1) (gain default 1.5),
    T = colour ('#RRGGBB' or '{brand}' clamped with min_l/max_l); if keep_v: T=T*mx/255.
    c' = round(c*(1-w) + T*w)."""
    col = op['color']
    if col == '{brand}':
        if brand is None: raise ValueError('colorize {brand} needs a brand colour')
        col = clamp_brand(brand, op.get('min_l'), op.get('max_l'))
    T = np.array(hex2rgb(col), dtype=np.float64)
    rgb = px[..., :3].astype(np.float64)
    mx = rgb.max(axis=-1); mn = rgb.min(axis=-1)
    S = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1.0), 0.0)
    w = np.clip(S * float(op.get('gain', 1.5)), 0.0, 1.0)[..., None]
    Tm = T * (mx[..., None] / 255.0) if op.get('keep_v') else T
    out = rgb * (1.0 - w) + Tm * w
    return np.dstack([rnd(out), px[..., 3:4]]).astype(np.uint8)

OPS = {'gradient_map': op_gradient_map, 'brand_map': op_gradient_map, 'hue_rotate': op_hue_rotate,
       'saturate': op_saturate, 'gamma': op_gamma, 'mix': op_mix, 'colorize': op_colorize, 'brightness': op_brightness, 'contrast': op_contrast, 'alpha': op_alpha}

def apply_ops(px, ops, kind='icon', brand=None):
    """px: HxWx4 uint8. kind 'icon' or 'tile' (tile = opaque, A forced 255 on input). ops applied in order;
    an op with "target" ('icons'|'tiles') is skipped for the other kind."""
    px = np.array(px, dtype=np.uint8)
    if px.shape[-1] == 3:
        px = np.dstack([px, np.full(px.shape[:2], 255, np.uint8)])
    for op in ops:
        tgt = op.get('target')
        if tgt and tgt != kind + 's':
            continue
        px = OPS[op['op']](px, op, brand)
    if kind == 'tile':
        px[..., 3] = 255
    return px

def apply_pixel(rgba, ops, brand=None, kind='icon'):
    return [int(v) for v in apply_ops(np.array([[rgba]], dtype=np.uint8), ops, kind, brand)[0, 0]]

def load_catalog(path):
    return json.load(open(path, encoding='utf-8'))
