"""contact sheet for the new styles: usage sheet_new.py out.png [style ...]
icons at 96 / 32 / 24 px (through the per-style size hook when the style has one) + titled/untitled tiles"""
import sys, os
from multiprocessing import Pool
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import shadow as sh, styles
from custom_glyphs import CUSTOM
from apps import APPS
from PIL import Image, ImageDraw, ImageFont
DEFAULT = ['neon', 'pixel', 'gold', 'holo', 'glass', 'system', 'sticker']
ids = ['telegram', 'discord', 'chrome', 'steam', 'roblox', 'spotify', 'minecraft', 'cs2', 'explorer', 'glyphix']
am = {a['id']: a for a in APPS}
def glyph(src):
    kind, key = src.split(':', 1)
    return sh.GLYPHS[key] if kind == 'g' else CUSTOM[key] if kind == 'cx' else [sh.F(sh.si_path(key))]
FONT = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
BG = (13, 27, 58)
T, S, G = 160, 96, 8
W = 10 * (S + G) + G
ROWH = 18 + S + 8 + 32 + 8 + T + 8 + 6

def row(st):
    font = ImageFont.truetype(FONT, 16)
    img = Image.new('RGB', (W, ROWH), (8, 14, 32)); d = ImageDraw.Draw(img)
    d.text((G, 2), st.upper(), fill=(170, 200, 255), font=font)
    d.rectangle((0, 20, W, 20 + S + 8 + 32 + 10), fill=BG)
    for i, a in enumerate(ids):
        els = glyph(am[a]['glyph'])
        tb = styles.taskbar(els, st)
        fr = styles.icon_frames(els, st, [96, 32, 24], tb) or {s: tb.resize((s, s), Image.LANCZOS) for s in (96, 32, 24)}
        x = G + i * (S + G)
        img.paste(fr[96], (x, 22), fr[96])
        img.paste(fr[32], (x + 10, 22 + S + 6), fr[32])
        img.paste(fr[24], (x + 60, 22 + S + 10), fr[24])
    ty = 20 + S + 8 + 32 + 20
    for i, a in enumerate(['telegram', 'minecraft', 'cs2', 'glyphix', 'discord', 'explorer']):
        t = styles.tile(glyph(am[a]['glyph']), st, am[a]['title'] if i % 2 == 0 else None, seed=i + 3).resize((T, T), Image.LANCZOS)
        img.paste(t, (G + i * (T + 6), ty))
    return img

if __name__ == '__main__':
    out = sys.argv[1]; sts = sys.argv[2:] or DEFAULT
    with Pool(2) as p: rows = p.map(row, sts)
    img = Image.new('RGB', (W, ROWH * len(sts)))
    for r, im in enumerate(rows): img.paste(im, (0, r * ROWH))
    img.save(out)
    print(out, img.size)
