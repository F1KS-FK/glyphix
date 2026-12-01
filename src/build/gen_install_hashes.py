#!/usr/bin/env python3
"""Rewrite the sha256 table in install.ps1 from the current app files.

Usage: gen_install_hashes.py [--check]
Hashes the files in work/repo (bytes exactly as they will be committed) and rewrites the block between
'# BEGIN-HASHES' and '# END-HASHES' in work/repo/install.ps1 and work/build/install.ps1.
The list of files is taken from the keys already present in the table; every file under repo/app/ must be listed
(a renamed/added app file that is missing from the table is an error, so the installer can never silently skip it).
--check: change nothing, exit 1 if the table is out of date.
"""
import hashlib, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', 'repo'))
TARGETS = [os.path.join(REPO, 'install.ps1'), os.path.join(HERE, 'install.ps1')]
BLOCK = re.compile(r"(?P<head>[ \t]*# BEGIN-HASHES\r?\n)(?P<body>.*?)(?P<tail>[ \t]*# END-HASHES)", re.S)
ENTRY = re.compile(r"^\s*'([^']+)'\s*=\s*'[0-9a-f]*'\s*$")


def sha256(path):
    with open(path, 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()


def rebuild(text):
    m = BLOCK.search(text)
    if not m:
        raise SystemExit('markers not found')
    nl = '\r\n' if '\r\n' in text else '\n'
    keys = []
    for line in m.group('body').splitlines():
        e = ENTRY.match(line)
        if e:
            keys.append(e.group(1))
    if not keys:
        raise SystemExit('no entries in hash table')
    body = ''.join("        '%s' = '%s'%s" % (k, sha256(os.path.join(REPO, *k.split('/'))), nl) for k in keys)
    return text[:m.start('body')] + body + text[m.start('tail'):], keys


def main():
    check = '--check' in sys.argv
    bad = False
    for p in TARGETS:
        if not os.path.exists(p):
            continue
        raw = open(p, 'rb').read()
        text = raw.decode('ascii')          # install.ps1 must stay ASCII
        new, keys = rebuild(text)
        if new != text:
            bad = True
            if not check:
                open(p, 'wb').write(new.encode('ascii'))
            print(('OUTDATED ' if check else 'updated  ') + p)
        else:
            print('up to date ' + p)
    for k in keys:
        print('  %s  %s' % (sha256(os.path.join(REPO, *k.split('/'))), k))
    app = os.path.join(REPO, 'app')
    on_disk = sorted(os.path.relpath(os.path.join(d, f), REPO).replace(os.sep, '/') for d, _, fs in os.walk(app) for f in fs)
    missing = [f for f in on_disk if f not in keys and f != 'app/files.json']      # files.json: manifest of GlyphixSetup.exe (gen_setup_manifest.py), cannot contain its own hash
    if missing:
        print('ERROR: app files not listed in install.ps1 hash table: ' + ', '.join(missing))
        bad = True
        check = True
    sys.exit(1 if (check and bad) else 0)


main()
