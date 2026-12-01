"""Writes gen/variants_golden.json: golden vectors for unit-testing a port of variants.py (C#). usage: python gen/variants_golden.py"""
import json, os, sys, hashlib
import numpy as np
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import variants as V
REPO = os.path.join(HERE, '..', 'work', 'repo')
PX = [[0, 0, 0, 255], [255, 255, 255, 255], [128, 128, 128, 200], [255, 0, 0, 255], [0, 255, 0, 128], [0, 0, 255, 255],
      [109, 74, 255, 255], [34, 139, 230, 0], [17, 200, 90, 255], [250, 240, 10, 255], [200, 120, 60, 77], [12, 12, 40, 255]]
BR = [[0, '#000000'], [0.5, '{brand}'], [1, '#FFFFFF']]
CASES = [
    {'op': 'gradient_map', 'stops': [[0, '#000000'], [1, '#FFFFFF']]},
    {'op': 'gradient_map', 'stops': [[0, '#08090B'], [0.2, '#3A3F47'], [0.45, '#8E98A4'], [0.7, '#D5DBE2'], [1, '#FFFFFF']]},
    {'op': 'gradient_map', 'stops': [[0.25, '#102030'], [0.75, '#F0A060']], 'strength': 0.6},
    {'op': 'gradient_map', 'stops': [[0, '#0F380F'], [0.3, '#306230'], [0.3001, '#8BAC0F'], [1, '#9BBC0F']]},
    {'op': 'hue_rotate', 'deg': 90}, {'op': 'hue_rotate', 'deg': -35}, {'op': 'hue_rotate', 'deg': 180},
    {'op': 'saturate', 'k': 0}, {'op': 'saturate', 'k': 0.6}, {'op': 'saturate', 'k': 1.5},
    {'op': 'brightness', 'k': 0.7}, {'op': 'brightness', 'k': 1.3},
    {'op': 'contrast', 'k': 0.8}, {'op': 'contrast', 'k': 1.4},
    {'op': 'gamma', 'g': 1.4}, {'op': 'gamma', 'g': 0.7},
    {'op': 'mix', 'color': '#FF8040', 'k': 0.25},
    {'op': 'alpha', 'scale': 0.5},
    {'op': 'alpha', 'lo': 0.6, 'hi': 0.95, 'a0': 0.2, 'a1': 1.0},
    {'op': 'alpha', 'scale': 1.4},
    {'op': 'colorize', 'color': '#1DB954'}, {'op': 'colorize', 'color': '#1DB954', 'keep_v': True, 'gain': 1.0},
]
BRAND_CASES = [{'op': 'brand_map', 'stops': BR, 'min_l': 0.38, 'max_l': 0.85},
               {'op': 'brand_map', 'stops': [[0, '#000000'], [0.7, '{brand}'], [1, '#FFFFFF']], 'min_l': 0.38, 'max_l': 0.85, 'strength': 0.8},
               {'op': 'colorize', 'color': '{brand}', 'min_l': 0.38, 'max_l': 0.85},
               {'op': 'mix', 'color': '{brand}', 'k': 0.5}]
BRANDS = ['#5865F2', '#1DB954', '#FFDD00', '#111111', '#000000', '#FFFFFF', '#26A5E4']
g = {'schema': 1, 'note': 'rgba in/out are [R,G,B,A] 0..255. kind=icon keeps alpha; kind=tile forces A=255 at the end. tolerance: exact except hue_rotate (+-1 allowed, sin/cos in doubles)',
     'lum_index': [{'rgb': p[:3], 'index': int(V.lum_index(np.array([[p[:3]]], dtype=np.uint8))[0, 0])} for p in PX],
     'clamp_brand': [{'in': b, 'min_l': 0.38, 'max_l': 0.85, 'out': V.clamp_brand(b, 0.38, 0.85)} for b in BRANDS] +
                    [{'in': b, 'min_l': 0.5, 'max_l': None, 'out': V.clamp_brand(b, 0.5, None)} for b in BRANDS[:4]],
     'lut': [], 'ops': [], 'brand_ops': [], 'chains': [], 'files': []}
st = CASES[1]['stops']
lut = V.build_lut(st)
g['lut'].append({'stops': st, 'samples': {str(i): [int(x) for x in lut[i]] for i in (0, 1, 51, 64, 100, 128, 179, 200, 230, 255)}})
for op in CASES:
    g['ops'].append({'op': op, 'cases': [{'in': p, 'out': V.apply_pixel(p, [op])} for p in PX]})
for op in BRAND_CASES:
    g['brand_ops'].append({'op': op, 'cases': [{'brand': b, 'in': p, 'out': V.apply_pixel(p, [op], b)} for b in BRANDS[:5] for p in PX[:6] + PX[8:10]]})
cat = json.load(open(f'{REPO}/variants.json', encoding='utf-8'))
for sec in cat['sections']:
    for v in sec['variants']:
        if v['ops'] and v['id'] in ('shadow-red', 'glass-clear', 'metal-silver', 'sticker-pastel', 'pixel-gameboy', 'brand-glow', 'brand-sticker'):
            br = '#26A5E4'
            g['chains'].append({'variant': v['id'], 'ops': v['ops'], 'brand': br,
                                'icon_cases': [{'in': p, 'out': V.apply_pixel(p, v['ops'], br, 'icon')} for p in PX],
                                'tile_cases': [{'in': p[:3] + [255], 'out': V.apply_pixel(p[:3] + [255], v['ops'], br, 'tile')} for p in PX]})
            for app in ('telegram', 'spotify'):
                a = np.asarray(Image.open(f"{REPO}/packs/{v['base']}/icons/{app}.png").convert('RGBA'))
                o = V.apply_ops(a, v['ops'], 'icon', cat['brand_colors'][app])
                g['files'].append({'variant': v['id'], 'file': f"packs/{v['base']}/icons/{app}.png", 'brand': cat['brand_colors'][app],
                                   'sha256_rgba_out': hashlib.sha256(np.ascontiguousarray(o).tobytes()).hexdigest()})
json.dump(g, open(os.path.join(HERE, 'variants_golden.json'), 'w'), indent=1)
print('golden ok', len(g['ops']), len(g['brand_ops']), len(g['chains']), len(g['files']))
