import sys
def patch(path, pairs):
    t = open(path, encoding='utf-8').read()
    for old, new in pairs:
        if t.count(old) != 1:
            raise SystemExit('NOT UNIQUE/FOUND (%d): %s' % (t.count(old), old[:80]))
        t = t.replace(old, new)
    open(path, 'w', encoding='utf-8').write(t)
