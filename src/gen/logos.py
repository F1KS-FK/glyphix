"""Real brand logos as monochrome glyphs (see logos_build.py to rebuild, logos/SOURCES.md for provenance/licences).
LOGOS = {app id: [shadow.F elements]}  -- same element format as shadow.GLYPHS / custom_glyphs.CUSTOM, fill-rule evenodd.
Data: logos/glyphs/<id>.json = [{d, tr, layer}] already normalised to a 24x24 viewBox with ~1 unit margin."""
import os, json
import shadow as sh

DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'logos', 'glyphs')

def load_glyph(key):
    return [sh.F(e['d'], layer=e.get('layer', 0), tr=e.get('tr', '')) for e in json.load(open(f'{DIR}/{key}.json', encoding='utf-8'))]

def load_all():
    return {f[:-5]: load_glyph(f[:-5]) for f in sorted(os.listdir(DIR)) if f.endswith('.json')}

LOGOS = load_all() if os.path.isdir(DIR) else {}
