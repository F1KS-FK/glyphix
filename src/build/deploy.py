import os, subprocess, sys
b='/home/claude-chat/sandbox/c109/work/build/'
r='/home/claude-chat/sandbox/c109/work/repo/'
def conv(src,dst,bom):
    t=open(b+src,encoding='utf-8').read().replace('\r\n','\n').replace('\n','\r\n')
    open(r+dst,'wb').write((b'\xef\xbb\xbf' if bom else b'')+t.encode('utf-8'))
# static check of WPF property assignments (Glyphix.ps1 vs MainWindow.xaml): a finding stops the deploy
subprocess.check_call([sys.executable, '-I', b + 'check_wpf_props.py', b + 'Glyphix.ps1', b + 'MainWindow.xaml'])
conv('Engine.ps1','app/Engine.ps1',True)
conv('Glyphix.ps1','app/Glyphix.ps1',True)
conv('ShadowIcons.ps1','app/ShadowIcons.ps1',True)      # shim for old shortcuts: runs Glyphix.ps1 with the same args
conv('MainWindow.xaml','app/MainWindow.xaml',False)
conv('version.txt','app/version.txt',False)
conv('install.ps1','install.ps1',False)
open(r+'app/launch.vbs','wb').write(open(b+'launch.vbs','rb').read())
# GlyphixSetup.exe: rebuilt only when its sources / embedded resources are newer than the exe (the build is deterministic, so an
# unchanged exe keeps its sha256 and the manifest below does not change); must be done BEFORE the manifests
exe = r + 'GlyphixSetup.exe'
deps = [b + 'setup/' + n for n in ('SetupCore.cs', 'GlyphixSetup.cs', 'app.manifest', 'build_setup.ps1')] + [r + 'app/assets/app.png', r + 'app/assets/app.ico']
if not os.path.exists(exe) or any(os.path.getmtime(d) > os.path.getmtime(exe) for d in deps):
    pwsh = os.path.normpath(b + '../../tools/pwsh/pwsh')
    print('building GlyphixSetup.exe')
    subprocess.check_call([pwsh, '-NoProfile', '-File', b + 'setup/build_setup.ps1'])
# install.ps1 carries sha256 of every app file: regenerate it after every deploy
subprocess.check_call([sys.executable, '-I', b + 'gen_install_hashes.py'])
subprocess.check_call([sys.executable, '-I', b + 'gen_setup_manifest.py'])      # app/files.json for GlyphixSetup.exe
