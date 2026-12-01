"""После сборки: положить auto.json в каждый пак, прописать его в pack.json и обновить sha манифеста в index.json."""
import json, hashlib, os, subprocess, sys
OUT = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
subprocess.run([sys.executable, os.path.join(here, 'auto_params.py'), OUT], check=True)
sha = lambda p: hashlib.sha256(open(p, 'rb').read()).hexdigest()
idx = json.load(open(f'{OUT}/index.json', encoding='utf-8'))
for p in idx['packs']:
    base = f"{OUT}/{p['path']}"; man = f'{base}pack.json'
    pk = json.load(open(man, encoding='utf-8'))
    if os.path.exists(f'{base}auto.json'):
        pk['auto'] = {'file': 'auto.json', 'sha256': sha(f'{base}auto.json')}
        json.dump(pk, open(man, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
        p['manifest_sha256'] = sha(man)
json.dump(idx, open(f'{OUT}/index.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('auto added to', sum(1 for p in idx['packs']))
