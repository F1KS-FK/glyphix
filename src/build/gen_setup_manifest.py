#!/usr/bin/env python3
"""Write work/repo/app/files.json: the file manifest read by GlyphixSetup.exe.

Lists every file under work/repo/app EXCEPT files.json itself: {path, sha256, size}, sorted by path, LF line endings,
plus "version" taken from version.txt and "setup": {path, sha256, size, version} for the root GlyphixSetup.exe (read by the app's self-update:
Engine.ps1 Get-SetupManifestEntry). Setup version = app version. Bytes are hashed exactly as they lie in the repo (as they will be committed).
The exe must be built first (deploy.py does it: setup/build_setup.ps1); no exe -> error, no files.json is written.
Usage: gen_setup_manifest.py [--check]   (--check: change nothing, exit 1 if files.json is out of date)
"""
import hashlib, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', 'repo'))
APP = os.path.join(REPO, 'app')
OUT = os.path.join(APP, 'files.json')
SETUP = os.path.join(REPO, 'GlyphixSetup.exe')


def build():
    files = []
    for d, _, fs in os.walk(APP):
        for f in fs:
            p = os.path.join(d, f)
            rel = os.path.relpath(p, REPO).replace(os.sep, '/')
            if rel == 'app/files.json':
                continue
            data = open(p, 'rb').read()
            files.append({'path': rel, 'sha256': hashlib.sha256(data).hexdigest(), 'size': len(data)})
    files.sort(key=lambda e: e['path'])
    version = open(os.path.join(APP, 'version.txt'), encoding='utf-8').read().strip()
    if not os.path.isfile(SETUP):
        sys.exit('GlyphixSetup.exe not found at %s: run setup/build_setup.ps1 first' % SETUP)
    sdata = open(SETUP, 'rb').read()
    setup = {'path': 'GlyphixSetup.exe', 'sha256': hashlib.sha256(sdata).hexdigest(), 'size': len(sdata), 'version': version}
    lines = ['{', '  "version": %s,' % json.dumps(version), '  "files": [']
    for i, e in enumerate(files):
        lines.append('    %s%s' % (json.dumps(e, separators=(', ', ': ')), ',' if i < len(files) - 1 else ''))
    lines += ['  ],', '  "setup": %s' % json.dumps(setup, separators=(', ', ': ')), '}']
    return ('\n'.join(lines) + '\n').encode('utf-8'), len(files), version


def main():
    new, n, version = build()
    old = open(OUT, 'rb').read() if os.path.exists(OUT) else None
    if old == new:
        print('up to date %s (%d files, version %s)' % (OUT, n, version))
        return 0
    if '--check' in sys.argv:
        print('OUTDATED ' + OUT)
        return 1
    open(OUT, 'wb').write(new)
    print('updated  %s (%d files, version %s)' % (OUT, n, version))
    return 0


sys.exit(main())
