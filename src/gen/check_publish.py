"""Проверка перед выкладкой: имена, которые блокируют синхронизацию моста, и файлы > 95 МБ."""
import os, re, sys
root = sys.argv[1] if len(sys.argv) > 1 else 'work/repo'
bad = []
for dp, dn, fn in os.walk(root):
    for f in fn:
        p = os.path.join(dp, f)
        if re.search(r'secret|token|password', f, re.I) or re.match(r'(\.env|id_rsa)', f) or re.search(r'\.(pem|key)$', f, re.I):
            bad.append('имя: ' + p)
        elif os.path.getsize(p) > 95 * 1024 * 1024:
            bad.append('размер: ' + p)
print('\n'.join(bad) if bad else 'publish check OK'); sys.exit(1 if bad else 0)
