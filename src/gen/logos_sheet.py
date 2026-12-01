"""Quality sheet: original | taskbar shadow 96/32 | taskbar azure 96/32  for every converted logo -> work/logos_sheet.png"""
import sys, os, io
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from PIL import Image, ImageDraw
import logos, styles
import logos_build as lb
ORIG = {'yandexmusic': 'yandexmusic.svg', 'worldoftanks': 'wot_touch.png', 'wemod': 'wemod.png', 'files': 'si_files.svg', 'redragon': 'si_redragon.svg',
        'standardnotes': 'standardnotes.png', 'pionex': 'pionex_g.png', 'craft': 'craft_g.png', 'ds4windows': 'ds4windows.ico',
        'eartrumpet': 'eartrumpet.png', 'taiga': 'taiga.png', 'r2modman': 'r2_a.png', 'edrawmind': 'edrawmind_sq.svg',
        'dolphinanty': 'dolphinanty_fav.png', 'anilibria': 'anilibria.png', 'anilibrix': 'anilibrix.svg', 'nekobox': 'nekobox.png',
        'nucleus': 'nucleus_icon.ico', 'wintoys': 'wintoys_icon.png', 'todo': 'todo.svg', 'start11': 'start11_v3.png',
        'forcedeleter': 'wfd_icon.png', 'gearup': 'gearup_icon.png', 'afterburner': 'msi_af-icon.png',
        'plex': 'fav_plex.png', 'capcut': 'cm_capcut.svg', 'r6siege': 'fav_r6siege.png', 'rustgame': 'fav_rustgame.png', 'warframe': 'fav_warframe.png',
        'marvelrivals': 'fav_marvelrivals.png', 'thefinals': 'si_thefinals.svg', 'soundcloud': 'si_soundcloud.svg', 'arduino': 'si_arduino.svg',
        'notepadpp': 'si_notepadpp.svg', 'playnite': 'playnite_black.svg', 'hiddify': 'hiddify_logo.svg', 'amnezia': 'amnezia_ctrl.svg',
        'sber': 'fav_sber.png', 'tbank': 'cm_tbank.svg', 'ozon': 'fav_ozon.png', 'wildberries': 'wb_touch.png', 'avito': 'fav_avito.png',
        'rutube': 'cm_rutube_icon.svg', 'vkvideo': 'fav_vkvideo.png', 'vkmusic': 'fav_vkmusic.png', 'yandexdisk': 'fav_yandexdisk.png',
        'yabrowser': 'fav_yabrowser.png', 'wps': 'fav_wps.png', 'eset': 'fav_eset.png', 'happ': 'fav_happ.png', 'ableton': 'fav_ableton.png',
        'moonlight': 'moonlight.svg', 'sunshine': 'sunshine_b.svg', 'v2rayn': 'v2rayn.png', 'outlinevpn': 'outline_icon.png',
        'clashverge': 'clashverge_284.png', 'hoyoplay': 'hoyo_256.ico', 'warthunder': 'wt_apple.png', 'worldofwarships': 'wows_167.png',
        'telemost': 'tm_180.png', 'v2raytun': 'v2raytun_setup.png', 'throne': 'throne_256.png', 'flclash': 'flclash.png', 'karing': 'karing_256.png',
        'clashparty': 'clashparty.png', 'nyanpasu': 'nyanpasu.svg', 'guiforclash': 'guiforclash.png', 'guiforsingbox': 'guiforsingbox.png',
        'invisibleman': 'invisibleman_256.png', 'shadowsocks': 'shadowsocks_256.png', 'koalaclash': 'koalaclash_384.png', 'clashforwindows': 'clashforwindows.png', 'aimp': 'aimp_180.png', 'flstudio': 'fl_touch.png', 'parsec': 'fav_parsec.png', 'gosuslugi': 'fav_gosuslugi.png'}
ORIG.update(EXTRA_ORIG if 'EXTRA_ORIG' in globals() else {})
keys = sys.argv[1:] or sorted(logos.LOGOS)
out = os.environ.get('SHEET', os.path.abspath(f'{os.path.dirname(__file__)}/../work/logos_sheet.png'))
CW = 108 + 2 * 144 + 96 + 24
cols = 2
rows = (len(keys) + cols - 1) // cols
W = CW * cols; H = rows * 124 + 4
sheet = Image.new('RGBA', (W, H), (60, 60, 64, 255))
d = ImageDraw.Draw(sheet)
for i, k in enumerate(keys):
    x, y = (i % cols) * CW + 6, (i // cols) * 124 + 4
    d.text((x, y), k, fill=(255, 255, 0, 255))
    try:
        o = lb.load(ORIG[k]) if k in ORIG else None
        if o is not None:
            o.thumbnail((96, 96)); sheet.paste(Image.new('RGBA', (96, 96), (235, 235, 235, 255)), (x, y + 14)); sheet.paste(o, (x, y + 14), o)
    except Exception as e: print('orig', k, e)
    els = logos.LOGOS[k]
    xx = x + 108
    for st in ('shadow', 'azure'):
        tb = styles.taskbar(els, st)
        a = tb.resize((96, 96), Image.LANCZOS); b = tb.resize((32, 32), Image.LANCZOS)
        bg = (8, 10, 24, 255) if st == 'shadow' else (6, 38, 63, 255)
        d.rectangle((xx, y + 14, xx + 96 + 36 + 6, y + 14 + 96), fill=bg)
        sheet.paste(a, (xx + 2, y + 14), a); sheet.paste(b, (xx + 104, y + 14 + 30), b)
        xx += 96 + 36 + 12
    # 32px upscaled x3 nearest to judge pixels
    t = styles.taskbar(els, 'shadow').resize((32, 32), Image.LANCZOS).resize((96, 96), Image.NEAREST)
    sheet.paste(t, (xx, y + 14), t)
os.makedirs(os.path.dirname(out), exist_ok=True)
sheet.save(out); print(out, sheet.size)
