# Тесты GlyphixSetup без Windows: ядро (SetupCore.cs) компилируется в pwsh и гоняется против локального http.server.
#   tools/pwsh/pwsh -NoProfile -File work/build/setup/test_setup.ps1 [-Exe <путь к GlyphixSetup.exe>]
# Сервер поднимается и останавливается самим тестом (python3 -m http.server 18109 --bind 127.0.0.1, +один «рвущий» сервер на 18110).
param([string]$Exe = '')
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = [IO.Path]::GetFullPath((Join-Path $here '..\..\repo'))
if (-not $Exe) { $Exe = Join-Path $repo 'GlyphixSetup.exe' }
$script:pass = 0
$script:fail = 0
function Ok([bool]$cond, [string]$name, [string]$detail = '') {
    if ($cond) { $script:pass++; Write-Host "  ok    $name" -ForegroundColor DarkGreen }
    else { $script:fail++; Write-Host "  FAIL  $name  $detail" -ForegroundColor Red }
}
function Unwrap($ex) { while ($ex -and $ex.InnerException -and ($ex -is [System.Management.Automation.MethodInvocationException] -or $ex -is [System.Reflection.TargetInvocationException])) { $ex = $ex.InnerException }; $ex }
# выполнить блок, вернуть исключение (развёрнутое) или $null
function Try-Run([scriptblock]$blk) { try { & $blk | Out-Null; return $null } catch { return (Unwrap $_.Exception) } }

# ---------------------------------------------------------------- компиляция ядра (+ мостик к internal-конструктору, как в одной сборке с exe)
$core = [IO.File]::ReadAllText((Join-Path $here 'SetupCore.cs'), [Text.Encoding]::UTF8)
$shim = @'
namespace Glyphix.Setup
{
    public static class TestShim
    {
        // mode: "" - как есть; "busy" - любое переименование папки падает IOException; "boom" - перенос app.new -> app падает InvalidOperationException
        public static Installer Make(string home, string baseUrl, string mode) { return Make2(home, baseUrl, null, mode); }
        public static Installer Make2(string home, string baseUrl, string mirrorUrl, string mode) { return Make3(home, baseUrl, mirrorUrl, null, mode); }
        public static Installer Make3(string home, string baseUrl, string mirrorUrl, string releasesUrl, string mode)
        {
            Installer i = new Installer(home, baseUrl, mirrorUrl, releasesUrl, null);
            i.RetryDelayMs = 0; i.BusyTimeoutMs = 200; i.NetTimeoutMs = 8000;
            if (mode == "busy") i.DirMover = delegate (string a, string b) { throw new System.IO.IOException("busy (test)"); };
            if (mode == "boom") i.DirMover = delegate (string a, string b)
            {
                if (System.IO.Path.GetFileName(a) == "app.new") throw new System.InvalidOperationException("boom (test)");
                System.IO.Directory.Move(a, b);
            };
            return i;
        }
    }
}
'@
$warnPref = $WarningPreference; $WarningPreference = 'SilentlyContinue'
Add-Type -TypeDefinition ($core + "`n" + $shim) -Language CSharp -IgnoreWarnings
$WarningPreference = $warnPref
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- рабочая песочница и серверы
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('gsetup_test_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
$site = Join-Path $tmp 'site'
New-Item -ItemType Directory -Path $site | Out-Null
$servers = @()
# 18109 по умолчанию; если порт уже занят (чужой сервер) - берём свободный, чужие процессы не трогаем
function Get-FreePort([int]$preferred) {
    foreach ($p in @($preferred, 0)) {
        $l = $null
        try {
            $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), $p
            $l.Start(); $port = ([Net.IPEndPoint]$l.LocalEndpoint).Port; return $port
        } catch { } finally { if ($l) { $l.Stop() } }
    }
    throw 'no free port'
}
$portMain = Get-FreePort 18109
$portCut = Get-FreePort 18110
if ($portCut -eq $portMain) { $portCut = Get-FreePort 0 }
$portDead = Get-FreePort 18199
Write-Host "  (test servers on 127.0.0.1:$portMain and :$portCut)" -ForegroundColor DarkGray
function Copy-App([string]$name) {
    $d = Join-Path $site $name
    New-Item -ItemType Directory -Path $d | Out-Null
    Copy-Item -LiteralPath (Join-Path $repo 'app') -Destination (Join-Path $d 'app') -Recurse
    return $d
}
function Set-Manifest([string]$name, [scriptblock]$editor) {
    $mf = Join-Path (Join-Path (Join-Path $site $name) 'app') 'files.json'
    $j = [IO.File]::ReadAllText($mf, [Text.Encoding]::UTF8) | ConvertFrom-Json
    & $editor $j
    [IO.File]::WriteAllText($mf, ($j | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
}
function Tree-Digest([string]$dir) {
    $items = Get-ChildItem -LiteralPath $dir -Recurse -File -Force | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($dir.Length) + ':' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    return ($items -join '|')
}
function New-Home { $h = Join-Path $tmp ('home_' + [guid]::NewGuid().ToString('N').Substring(0, 6)); New-Item -ItemType Directory -Path $h | Out-Null; return $h }
function Names([string]$h) { return (@(Get-ChildItem -LiteralPath $h -Force | ForEach-Object Name | Sort-Object) -join ',') }

try {
    # real -> настоящий work/repo, остальное - варианты с поломанным files.json
    New-Item -ItemType SymbolicLink -Path (Join-Path $site 'real') -Target $repo | Out-Null
    [void](Copy-App 'badhash');   Set-Manifest 'badhash' { param($j) $j.files[1].sha256 = ('0' * 64) }
    [void](Copy-App 'badsize');   Set-Manifest 'badsize' { param($j) $j.files[0].size = 10 }
    [void](Copy-App 'verskew');   Set-Manifest 'verskew' { param($j) $j.version = '9.9.9' }
    [void](Copy-App 'nomanifest'); Remove-Item -LiteralPath (Join-Path $site 'nomanifest/app/files.json')
    [void](Copy-App 'evil');      Set-Manifest 'evil' { param($j) $j.files[2].path = 'app/../../outside_canary.txt' }
    [void](Copy-App 'corrupt');   Add-Content -LiteralPath (Join-Path $site 'corrupt/app/launch.vbs') -Value "' tampered"      # список верный, файл - нет
    [void](Copy-App 'missingfile'); Remove-Item -LiteralPath (Join-Path $site 'missingfile/app/Glyphix.ps1')
    # «релиз» GitHub: плоский набор вложений (имя файла = последний сегмент пути); 'relempty' - релиза нет (всё 404)
    $relFlat = Join-Path $site 'relflat'
    New-Item -ItemType Directory -Path $relFlat | Out-Null
    foreach ($rf in (Get-ChildItem -LiteralPath (Join-Path $repo 'app') -Recurse -File)) { Copy-Item -LiteralPath $rf.FullName -Destination (Join-Path $relFlat $rf.Name) }
    New-Item -ItemType Directory -Path (Join-Path $site 'relempty') | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $tmp 'outside') | Out-Null
    Set-Content -LiteralPath (Join-Path $tmp 'outside/canary.txt') -Value 'canary'

    $p1 = Start-Process -FilePath 'python3' -ArgumentList @('-I', '-m', 'http.server', ([string]$portMain), '--bind', '127.0.0.1', '--directory', $site) -PassThru -RedirectStandardOutput (Join-Path $tmp 'srv1.log') -RedirectStandardError (Join-Path $tmp 'srv1.err')
    $servers += $p1
    # сервер, который обрывает загрузку Engine.ps1 на середине (Content-Length полный, тела половина)
    $cut = @'
import http.server, socketserver, sys, os
root = sys.argv[1]
class H(http.server.SimpleHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def __init__(self, *a, **k): super().__init__(*a, directory=root, **k)
    def log_message(self, *a): pass
    def do_GET(self):
        p = self.path.split('?')[0]
        if p.endswith('/app/Engine.ps1'):
            data = open(os.path.join(root, p.lstrip('/')), 'rb').read()
            self.send_response(200); self.send_header('Content-Length', str(len(data))); self.end_headers()
            self.wfile.write(data[:len(data) // 2]); self.wfile.flush()
            self.close_connection = True
            self.connection.shutdown(2)
            return
        super().do_GET()
class S(socketserver.ThreadingMixIn, http.server.HTTPServer): daemon_threads = True; allow_reuse_address = True
S(('127.0.0.1', int(sys.argv[2])), H).serve_forever()
'@
    $cutPy = Join-Path $tmp 'cut_server.py'
    [IO.File]::WriteAllText($cutPy, $cut)
    $p2 = Start-Process -FilePath 'python3' -ArgumentList @('-I', $cutPy, $repo, [string]$portCut) -PassThru -RedirectStandardOutput (Join-Path $tmp 'srv2.log') -RedirectStandardError (Join-Path $tmp 'srv2.err')
    $servers += $p2
    foreach ($port in $portMain, $portCut) {
        $up = $false
        for ($i = 0; $i -lt 50 -and -not $up; $i++) {
            try { $null = Invoke-WebRequest -Uri "http://127.0.0.1:$port/" -UseBasicParsing -TimeoutSec 2 -SkipHttpErrorCheck; $up = $true } catch { Start-Sleep -Milliseconds 200 }
        }
        if (-not $up) { throw "test server on port $port did not start: $(Get-Content -Raw (Join-Path $tmp 'srv1.err'))" }
    }
    $B = "http://127.0.0.1:$portMain/"
    $realMf = [IO.File]::ReadAllText((Join-Path $repo 'app/files.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
    $N = @($realMf.files).Count
    $noop = [Action[int, string]] { param($p, $t) }
    $yes = [Func[Glyphix.Setup.Manifest, bool]] { param($m) $true }

    # ============================================================ 1. нормальная установка с нуля
    Write-Host '1. good install into an empty folder'
    $h = New-Home
    $inst = [Glyphix.Setup.TestShim]::Make($h, $B + 'real/', '')
    $seen = New-Object 'System.Collections.Generic.List[int]'
    $prog = [Action[int, string]] { param($p, $t) $seen.Add($p) }
    $r = $inst.Run($prog, $yes)
    Ok ($r.Version -eq $realMf.version) 'version from manifest' "$($r.Version)"
    Ok ($r.FileCount -eq $N) "installed $N files"
    Ok ($r.Swap -eq 'DirectorySwap') 'swapped as a whole folder'
    $bad = @($realMf.files | Where-Object { $f = Join-Path $h ($_.path -replace '/', [IO.Path]::DirectorySeparatorChar); -not (Test-Path -LiteralPath $f) -or ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() -ne $_.sha256) -or ((Get-Item -LiteralPath $f).Length -ne $_.size) })
    Ok ($bad.Count -eq 0) 'every file present with the right sha256 and size' ($bad.path -join ',')
    Ok ((Names $h) -eq 'app') 'no app.new / app.old left' (Names $h)
    Ok (-not (Test-Path (Join-Path $h 'app/files.json'))) 'files.json itself is not installed'
    Ok ([Glyphix.Setup.Installer]::ReadInstalledVersion($h) -eq $realMf.version) 'ReadInstalledVersion'
    Ok ([Glyphix.Setup.Installer]::IsInstalled($h)) 'IsInstalled'
    Ok ($seen.Count -gt 2 -and $seen[$seen.Count - 1] -eq 100 -and (($seen | Sort-Object) -join ',') -eq (($seen) -join ',')) 'progress is monotonic and ends at 100'

    # ============================================================ 2. переустановка поверх, + junction/symlink внутри app не разыменовывается
    Write-Host '2. reinstall over an existing app'
    Set-Content -LiteralPath (Join-Path $h 'app/stale.txt') -Value 'old file not in the new version'
    Set-Content -LiteralPath (Join-Path $h 'app/Engine.ps1') -Value 'tampered'
    New-Item -ItemType SymbolicLink -Path (Join-Path $h 'app/linked') -Target (Join-Path $tmp 'outside') | Out-Null
    $called = 0
    $before = [Func[Glyphix.Setup.Manifest, bool]] { param($m) $script:called++; $true }
    $inst = [Glyphix.Setup.TestShim]::Make($h, $B + 'real/', '')
    $r = $inst.Run($noop, $before)
    Ok ($called -eq 1) 'beforeSwap callback called once (UI closes Glyphix there)'
    Ok (-not (Test-Path (Join-Path $h 'app/stale.txt'))) 'stale file is gone'
    Ok ((Get-FileHash (Join-Path $h 'app/Engine.ps1') -Algorithm SHA256).Hash.ToLowerInvariant() -eq ($realMf.files | Where-Object path -eq 'app/Engine.ps1').sha256) 'tampered file replaced'
    Ok (Test-Path (Join-Path $tmp 'outside/canary.txt')) 'symlink inside app was NOT followed when the old tree was deleted'
    Ok ((Names $h) -eq 'app') 'no leftovers after reinstall' (Names $h)

    # ============================================================ 3. неверный sha256: ничего не тронуто
    Write-Host '3. hash mismatch -> abort, existing app untouched'
    Set-Content -LiteralPath (Join-Path $h 'app/sentinel.txt') -Value 'keep me'
    $digest = Tree-Digest (Join-Path $h 'app')
    $inst = [Glyphix.Setup.TestShim]::Make($h, $B + 'badhash/', '')
    $e = Try-Run { $inst.Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException]) 'SetupException' "$($e.GetType().Name): $($e.Message)"
    Ok ($e.Message -match 'Glyphix\.ps1|скачал') 'message names the file' $e.Message
    Ok ((Tree-Digest (Join-Path $h 'app')) -eq $digest) 'old app is byte-for-byte unchanged'
    Ok ((Names $h) -eq 'app') 'app.new removed' (Names $h)

    Write-Host '3b. size / version inconsistencies'
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h, $B + 'badsize/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException]) 'declared size smaller than the real file -> abort' "$($e.Message)"
    Ok ((Tree-Digest (Join-Path $h 'app')) -eq $digest -and (Names $h) -eq 'app') 'old app intact after size error'
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h, $B + 'verskew/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'Версия') 'version.txt differs from manifest version -> abort' "$($e.Message)"
    Ok ((Tree-Digest (Join-Path $h 'app')) -eq $digest -and (Names $h) -eq 'app') 'old app intact after version skew'

    # ============================================================ 4. вредные пути
    Write-Host '4. malicious paths are rejected'
    $valid = @($realMf.files | ForEach-Object { @{ path = $_.path; sha256 = $_.sha256; size = $_.size } })
    function Mk([string]$extraPath) {
        $list = @($valid) + @(@{ path = $extraPath; sha256 = ('a' * 64); size = 1 })
        return (@{ version = '2.5.0'; files = $list } | ConvertTo-Json -Depth 5)
    }
    $badPaths = @('app/../evil.txt', 'app/a/../../evil.txt', '../app/x', '/etc/passwd', 'C:/Windows/x.dll', 'app/C:/x', 'app\evil.txt', 'app/..\evil', 'app//x', 'app/', 'app', 'App/x',
        'app/CON', 'app/nul.txt', 'app/.git/x', 'app/x.', 'app/a b.txt', 'app/x:ads', 'app/~1/x', "app/x$([char]0)y", 'app/ü.txt', ('app/' + ('a' * 70)), 'app/a/b/c/d/e/f/g', '', 'file:///x', 'http://evil/x',
        'app/x/../../../y', 'app/%2e%2e/x', 'app/..', 'app/./x', 'app/x/')
    $notRejected = @()
    foreach ($bp in $badPaths) {
        $e = Try-Run { [Glyphix.Setup.Manifest]::Parse((Mk $bp)) }
        if (-not ($e -is [Glyphix.Setup.SetupException])) { $notRejected += "[$bp]" }
    }
    Ok ($notRejected.Count -eq 0) "all $($badPaths.Count) bad paths rejected" ($notRejected -join ' ')
    $okPaths = @('app/x.txt', 'app/assets/x_y-z.png', 'app/sub/a.b.c')
    foreach ($gp in $okPaths) {
        $e = Try-Run { [Glyphix.Setup.Manifest]::Parse((Mk $gp)) }
        Ok ($null -eq $e) "valid path accepted: $gp" "$($e.Message)"
    }
    # прочие нарушения формата
    $cases = [ordered]@{
        'duplicate path (case-insensitive)' = (Mk 'app/ENGINE.PS1')
        'file used as a folder'             = (Mk 'app/Engine.ps1/x')
        'uppercase sha256'                  = (@{ version = '2.5.0'; files = @(@($valid) + @(@{ path = 'app/x'; sha256 = ('A' * 64); size = 1 })) } | ConvertTo-Json -Depth 5)
        'short sha256'                      = (@{ version = '2.5.0'; files = @(@($valid) + @(@{ path = 'app/x'; sha256 = 'abc'; size = 1 })) } | ConvertTo-Json -Depth 5)
        'negative size'                     = (@{ version = '2.5.0'; files = @(@($valid) + @(@{ path = 'app/x'; sha256 = ('a' * 64); size = -1 })) } | ConvertTo-Json -Depth 5)
        'fractional size'                   = (@{ version = '2.5.0'; files = @(@($valid) + @(@{ path = 'app/x'; sha256 = ('a' * 64); size = 1.5 })) } | ConvertTo-Json -Depth 5)
        'huge size'                         = (@{ version = '2.5.0'; files = @(@($valid) + @(@{ path = 'app/x'; sha256 = ('a' * 64); size = 99999999999 })) } | ConvertTo-Json -Depth 5)
        'bad version'                       = (@{ version = '../x'; files = $valid } | ConvertTo-Json -Depth 5)
        'no version'                        = (@{ files = $valid } | ConvertTo-Json -Depth 5)
        'empty files'                       = '{"version":"1.0.0","files":[]}'
        'root is an array'                  = '[1,2,3]'
        'garbage'                           = 'not json at all'
        'trailing data'                     = ((@{ version = '2.5.0'; files = $valid } | ConvertTo-Json -Depth 5) + ' {}')
        'required file missing'             = (@{ version = '2.5.0'; files = @($valid | Where-Object { $_.path -ne 'app/launch.vbs' }) } | ConvertTo-Json -Depth 5)
        'html error page'                   = '<html><body>404: Not Found</body></html>'
        'empty'                             = ''
    }
    foreach ($k in $cases.Keys) {
        $e = Try-Run { [Glyphix.Setup.Manifest]::Parse([string]$cases[$k]) }
        Ok ($e -is [Glyphix.Setup.SetupException]) "rejected: $k" "$($e.GetType().Name)"
    }
    $e = Try-Run { [Glyphix.Setup.Manifest]::Parse([char]0xFEFF + (Get-Content -Raw (Join-Path $repo 'app/files.json'))) }
    Ok ($null -eq $e) 'real files.json with a BOM parses'
    $m = [Glyphix.Setup.Manifest]::Parse([IO.File]::ReadAllText((Join-Path $repo 'app/files.json')))
    Ok ($m.Files.Count -eq $N -and $m.Version -eq $realMf.version) 'real files.json parses' "$($m.Files.Count)"
    # то же через HTTP: ни одной записи за пределами папки, ничего не скачано
    $h4 = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h4, $B + 'evil/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'повреждён') 'evil manifest over HTTP -> SetupException' "$($e.Message)"
    Ok ((Names $h4) -eq '' -and -not (Test-Path (Join-Path $tmp 'outside_canary.txt'))) 'nothing created (not even app.new), nothing outside' (Names $h4)
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h4, $B + 'missingfile/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException]) 'manifest lists a file the server does not have -> abort' "$($e.Message)"
    Ok ((Names $h4) -eq '') 'nothing left behind after a 404 on a file' (Names $h4)

    # ============================================================ 5. обрыв загрузки
    Write-Host '5. partial download -> old app intact'
    $digest = Tree-Digest (Join-Path $h 'app')
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h, "http://127.0.0.1:$portCut/", '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException]) 'truncated body -> SetupException' "$($e.GetType().Name): $($e.Message)"
    Ok ((Tree-Digest (Join-Path $h 'app')) -eq $digest) 'old app is byte-for-byte unchanged'
    Ok ((Names $h) -eq 'app') 'app.new removed after a truncated download' (Names $h)
    $h5 = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h5, "http://127.0.0.1:$portCut/", '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and -not (Test-Path (Join-Path $h5 'app'))) 'fresh install + truncated body -> no app folder at all'

    # ============================================================ 6. нет files.json / нет сети
    Write-Host '6. files.json missing / server down'
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h, $B + 'nomanifest/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'app/files\.json' -and $e.Message -match 'не найден') 'clear Russian message for 404' "$($e.Message)"
    Ok ((Tree-Digest (Join-Path $h 'app')) -eq $digest) 'old app intact'
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h, "http://127.0.0.1:$portDead/", '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'Нет соединения') 'connection refused -> "Нет соединения" message' "$($e.Message)"

    # ============================================================ 6b. запасной источник (зеркало jsDelivr)
    Write-Host '6b. mirror fallback'
    $mirrorCases = [ordered]@{
        'primary down'                  = "http://127.0.0.1:$portDead/"
        'primary 404 on files.json'     = ($B + 'nomanifest/')
        'primary serves a corrupted file' = ($B + 'corrupt/')
        'primary cuts a download'       = "http://127.0.0.1:$portCut/"
        'primary serves an evil list'   = ($B + 'evil/')
    }
    foreach ($k in $mirrorCases.Keys) {
        $hm = New-Home
        $r = $null
        $e = Try-Run { $script:r = ([Glyphix.Setup.TestShim]::Make2($hm, [string]$mirrorCases[$k], $B + 'real/', '')).Run($noop, $yes) }
        $badm = @($realMf.files | Where-Object { $f = Join-Path $hm ($_.path -replace '/', [IO.Path]::DirectorySeparatorChar); -not (Test-Path -LiteralPath $f) -or ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() -ne $_.sha256) })
        Ok ($null -eq $e -and $badm.Count -eq 0 -and (Names $hm) -eq 'app') "$k -> installed from the mirror, all sha256 verified" "$($e.Message) $($badm.path -join ',')"
    }
    $hm = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make2($hm, "http://127.0.0.1:$portDead/", "http://127.0.0.1:$portDead/m/", '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'Нет соединения' -and $e.Message -match 'jsdelivr' -and (Names $hm) -eq '') 'both sources down -> clear message naming the mirror, nothing created' "$($e.Message)"
    $hm = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make2($hm, $B + 'badhash/', $B + 'badhash/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'sha256' -and (Names $hm) -eq '') 'bad hash on both sources -> abort, nothing installed' "$($e.Message)"

    # ============================================================ 7. отказ пользователя закрыть Glyphix
    Write-Host '7. user declines to close Glyphix'
    $no = [Func[Glyphix.Setup.Manifest, bool]] { param($m) $false }
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h, $B + 'real/', '')).Run($noop, $no) }
    Ok ($e -is [Glyphix.Setup.SetupCancelledException]) 'SetupCancelledException'
    Ok ((Tree-Digest (Join-Path $h 'app')) -eq $digest -and (Names $h) -eq 'app') 'nothing changed, app.new removed'

    # ============================================================ 8. занятая папка -> замена файл за файлом
    Write-Host '8. busy app folder -> file-wise replacement'
    $h8 = New-Home
    [void]([Glyphix.Setup.TestShim]::Make($h8, $B + 'real/', '')).Run($noop, $yes)
    Set-Content -LiteralPath (Join-Path $h8 'app/Engine.ps1') -Value 'old engine'
    Set-Content -LiteralPath (Join-Path $h8 'app/stale.txt') -Value 'stale'
    Set-Content -LiteralPath (Join-Path $h8 'app/Glyphix.ps1.99999999.tmp') -Value 'junk'
    $r = ([Glyphix.Setup.TestShim]::Make($h8, $B + 'real/', 'busy')).Run($noop, $yes)
    Ok ($r.Swap -eq 'FileWise') 'fallback to file-wise replacement'
    $bad = @($realMf.files | Where-Object { $f = Join-Path $h8 ($_.path -replace '/', [IO.Path]::DirectorySeparatorChar); -not (Test-Path -LiteralPath $f) -or ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() -ne $_.sha256) })
    Ok ($bad.Count -eq 0) 'all files verified after file-wise swap'
    Ok (-not (Test-Path (Join-Path $h8 'app/stale.txt'))) 'stale file removed'
    Ok ((Names $h8) -eq 'app') 'no app.new/app.old left' (Names $h8)

    Write-Host '8b. interrupted swap (second rename fails) -> rollback, no half-state'
    $h9 = New-Home
    [void]([Glyphix.Setup.TestShim]::Make($h9, $B + 'real/', '')).Run($noop, $yes)
    Set-Content -LiteralPath (Join-Path $h9 'app/sentinel.txt') -Value 'keep'
    $d9 = Tree-Digest (Join-Path $h9 'app')
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h9, $B + 'real/', 'boom')).Run($noop, $yes) }
    Ok ($null -ne $e) 'install fails' 
    Ok ((Tree-Digest (Join-Path $h9 'app')) -eq $d9) 'app\ restored from app.old, identical to before'
    Ok ((Names $h9) -eq 'app') 'no app.new/app.old left' (Names $h9)

    Write-Host '8c. leftovers of an interrupted run are repaired'
    $h10 = New-Home
    [void]([Glyphix.Setup.TestShim]::Make($h10, $B + 'real/', '')).Run($noop, $yes)
    Rename-Item -LiteralPath (Join-Path $h10 'app') -NewName 'app.old'
    New-Item -ItemType Directory -Path (Join-Path $h10 'app.new') | Out-Null
    Set-Content -LiteralPath (Join-Path $h10 'app.new/half.txt') -Value 'x'
    ([Glyphix.Setup.TestShim]::Make($h10, $B + 'nomanifest/', '')).RepairLeftovers()
    Ok ((Names $h10) -eq 'app' -and (Test-Path (Join-Path $h10 'app/Glyphix.ps1'))) 'app restored from app.old, app.new removed' (Names $h10)

    # ============================================================ 9. ссылки в целевых папках
    Write-Host '9. reparse points in target folders'
    $h11 = New-Home
    New-Item -ItemType SymbolicLink -Path (Join-Path $h11 'app') -Target (Join-Path $tmp 'outside') | Out-Null
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h11, $B + 'real/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'ссылка') 'app is a symlink -> refused' "$($e.Message)"
    Ok ((@(Get-ChildItem -LiteralPath (Join-Path $tmp 'outside') | ForEach-Object Name) -join ',') -eq 'canary.txt') 'target of the link untouched'
    $h12 = Join-Path $tmp 'home_link'
    New-Item -ItemType SymbolicLink -Path $h12 -Target (Join-Path $tmp 'outside') | Out-Null
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h12, $B + 'real/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'ссылка') 'home is a symlink -> refused'
    # app.new как ссылка (подложена заранее)
    $h13 = New-Home
    New-Item -ItemType SymbolicLink -Path (Join-Path $h13 'app.new') -Target (Join-Path $tmp 'outside') | Out-Null
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make($h13, $B + 'real/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and (Test-Path (Join-Path $tmp 'outside/canary.txt'))) 'app.new is a symlink -> refused, target untouched'
    # SafeDeleteTree не ходит по ссылкам и держит «keep»
    $d = Join-Path $tmp 'deltree'
    New-Item -ItemType Directory -Path (Join-Path $d 'a/b') -Force | Out-Null
    Set-Content (Join-Path $d 'a/b/f.txt') 'x'; Set-Content (Join-Path $d 'keepme.exe') 'x'
    New-Item -ItemType SymbolicLink -Path (Join-Path $d 'a/lnk') -Target (Join-Path $tmp 'outside') | Out-Null
    $keepPath = Join-Path $d 'keepme.exe'
    $res = [Glyphix.Setup.FsUtil]::SafeDeleteTree($d, [Func[string, bool]] { param($p) $p -eq $keepPath })
    Ok (-not $res -and (Test-Path $keepPath) -and -not (Test-Path (Join-Path $d 'a')) -and (Test-Path (Join-Path $tmp 'outside/canary.txt'))) 'SafeDeleteTree: link removed without following, kept file stays'
    # ссылка-файл на read-only файл снаружи: ссылка удаляется, атрибуты цели не меняются
    $ro = Join-Path $tmp 'outside/readonly.txt'
    Set-Content -LiteralPath $ro -Value 'ro'
    [IO.File]::SetAttributes($ro, [IO.FileAttributes]::ReadOnly)
    $d2 = Join-Path $tmp 'deltree2'
    New-Item -ItemType Directory -Path $d2 | Out-Null
    New-Item -ItemType SymbolicLink -Path (Join-Path $d2 'ro_link.txt') -Target $ro | Out-Null
    $res = [Glyphix.Setup.FsUtil]::SafeDeleteTree($d2, $null)
    Ok ($res -and -not (Test-Path $d2) -and (Test-Path $ro) -and (([IO.File]::GetAttributes($ro) -band [IO.FileAttributes]::ReadOnly) -ne 0)) 'SafeDeleteTree: file symlink removed, target attributes untouched'
    [IO.File]::SetAttributes($ro, [IO.FileAttributes]::Normal); Remove-Item -LiteralPath $ro

    # ============================================================ 10. остановка запущенного Glyphix (на заменителях)
    Write-Host '10. stopping a running Glyphix'
    $alive = New-Object 'System.Collections.Generic.List[int]'
    function New-Ops([int[]]$pids, [bool]$closable, [bool]$killable, [bool]$mutex) {
        $script:alive = New-Object 'System.Collections.Generic.List[int]'; foreach ($p in $pids) { $script:alive.Add($p) }
        $script:mx = $mutex; $script:closable = $closable; $script:killable = $killable
        $o = New-Object Glyphix.Setup.RunningAppOps
        $o.GetPids = [Func[System.Collections.Generic.IList[int]]] { $l = New-Object 'System.Collections.Generic.List[int]'; foreach ($p in $script:alive) { $l.Add($p) }; , $l }
        $o.MutexHeld = [Func[bool]] { $script:mx -and $script:alive.Count -gt 0 }
        $o.Close = [Action[System.Collections.Generic.IList[int]]] { param($ids) if ($script:closable) { $script:alive.Clear() } }
        $o.Kill = [Action[int]] { param($id) if ($script:killable) { [void]$script:alive.Remove($id) } else { throw 'access denied' } }
        return $o
    }
    $o = New-Ops @() $true $true $false
    Ok (-not [Glyphix.Setup.RunningApp]::IsRunning($o)) 'nothing running'
    $r = [Glyphix.Setup.RunningApp]::Stop($o, 1, 1, 20)
    Ok ($r.Closed.Count -eq 0 -and $r.Failed.Count -eq 0) 'Stop on nothing is a no-op'
    $o = New-Ops @(101) $true $true $true
    Ok ([Glyphix.Setup.RunningApp]::IsRunning($o)) 'detects a running process'
    $r = [Glyphix.Setup.RunningApp]::Stop($o, 2, 1, 20)
    Ok ($r.Closed.Count -eq 1 -and $r.Killed.Count -eq 0 -and $r.Failed.Count -eq 0) 'closes gracefully'
    $o = New-Ops @(102) $false $true $true
    $r = [Glyphix.Setup.RunningApp]::Stop($o, 1, 1, 20)
    Ok ($r.Killed.Count -eq 1 -and $r.Failed.Count -eq 0) 'does not close in time -> killed'
    $o = New-Ops @(103) $false $false $true
    $r = [Glyphix.Setup.RunningApp]::Stop($o, 1, 1, 20)
    Ok ($r.Failed.Count -eq 1 -and $r.Failed[0] -eq 103) 'cannot be stopped -> reported as Failed'
    $cmd = @(
        @('"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -File "C:\Users\a\AppData\Local\Glyphix\app\Glyphix.ps1"', $true),
        @('powershell -File C:\x\ShadowIcons.ps1 -Cli', $true),
        @('powershell.exe -File Glyphix.ps1', $true),
        @('powershell.exe -Command "Get-Content MyGlyphix.ps1"', $false),
        @('powershell.exe -File C:\x\Glyphix.ps1.bak', $false),
        @('powershell.exe -File C:\x\other.ps1', $false),
        @('', $false))
    $wrong = @($cmd | Where-Object { [Glyphix.Setup.RunningApp]::IsGlyphixCommandLine([string]$_[0]) -ne $_[1] } | ForEach-Object { $_[0] })
    Ok ($wrong.Count -eq 0) 'command line matcher' ($wrong -join ' ; ')

    # ============================================================ 11. JSON
    Write-Host '11. mini JSON'
    $v = [Glyphix.Setup.MiniJson]::Parse('{"a":[1,2.5e1,-3,"x\u0041\n\"",true,false,null],"b":{}}')
    Ok ($v['a'].Count -eq 7 -and $v['a'][1] -eq 25 -and $v['a'][3] -eq "xA`n`"" -and $v['a'][6] -eq $null) 'values, escapes, numbers'
    $deep = ('[' * 40) + (']' * 40)
    Ok ($null -ne (Try-Run { [Glyphix.Setup.MiniJson]::Parse($deep) })) 'nesting depth is limited'
    Ok ($null -ne (Try-Run { [Glyphix.Setup.MiniJson]::Parse('{"a":1,"a":2}') })) 'duplicate keys are rejected'

    # ============================================================ 12. собранный exe
    Write-Host '12. built exe'
    if (-not (Test-Path -LiteralPath $Exe)) { Ok $false "exe exists ($Exe)" }
    else {
        $pe = New-Object System.Reflection.PortableExecutable.PEReader ([IO.File]::OpenRead($Exe))
        try {
            $hdr = $pe.PEHeaders
            $cor = $hdr.CorHeader
            Ok ($null -ne $cor) 'managed PE'
            Ok (($cor.Flags -band [System.Reflection.PortableExecutable.CorFlags]::ILOnly) -ne 0) 'IL-only (no native code)'
            Ok (($cor.Flags -band ([System.Reflection.PortableExecutable.CorFlags]::Requires32Bit -bor [System.Reflection.PortableExecutable.CorFlags]::Prefers32Bit)) -eq 0) 'AnyCPU, prefer32 off'
            Ok ($hdr.PEHeader.Subsystem -eq 'WindowsGui') 'GUI subsystem (no console window)'
            $md = [System.Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
            $allowed = @{ 'mscorlib' = 1; 'System' = 1; 'System.Core' = 1; 'System.Drawing' = 1; 'System.Windows.Forms' = 1; 'System.Management' = 1 }
            $refs = @($md.AssemblyReferences | ForEach-Object { $a = $md.GetAssemblyReference($_); [pscustomobject]@{ Name = $md.GetString($a.Name); Ver = $a.Version.ToString() } })
            Ok (@($refs | Where-Object { -not $allowed.ContainsKey($_.Name) }).Count -eq 0) 'references only .NET Framework 4.8 assemblies' (($refs | ForEach-Object { $_.Name + ' ' + $_.Ver }) -join ', ')
            Ok (@($refs | Where-Object { $_.Ver -ne '4.0.0.0' }).Count -eq 0 -and $refs.Count -ge 4) 'all references are 4.0.0.0 (net48 reference set)'
            $asm = $md.GetAssemblyDefinition()
            $attrs = @($asm.GetCustomAttributes() | ForEach-Object { $md.GetCustomAttribute($_) })
            Ok ($attrs.Count -ge 6) 'assembly attributes present'
            $res = @($md.ManifestResources | ForEach-Object { $md.GetString($md.GetManifestResource($_).Name) })
            Ok ($res -contains 'Glyphix.Setup.app.png') 'logo embedded as a managed resource'
            # ресурс == app.png из репозитория
            $rd = $hdr.CorHeader.ResourcesDirectory
            $blob = $pe.GetSectionData($rd.RelativeVirtualAddress).GetContent()
            $len = [BitConverter]::ToInt32($blob, 0)
            $logoBytes = New-Object byte[] $len; [Array]::Copy($blob, 4, $logoBytes, 0, $len)
            $sha = [Security.Cryptography.SHA256]::Create()
            Ok (([BitConverter]::ToString($sha.ComputeHash($logoBytes)) -replace '-').ToLowerInvariant() -eq (Get-FileHash (Join-Path $repo 'app/assets/app.png') -Algorithm SHA256).Hash.ToLowerInvariant()) 'embedded logo equals app/assets/app.png'
            # импорты: только mscoree.dll
            $imp = $hdr.PEHeader.ImportTableDirectory
            $sec = $pe.GetSectionData($imp.RelativeVirtualAddress).GetContent()
            $names = @()
            for ($o2 = 0; $o2 + 20 -le $sec.Length; $o2 += 20) {
                $nameRva = [BitConverter]::ToInt32($sec, $o2 + 12)
                if ($nameRva -eq 0) { break }
                $nb = $pe.GetSectionData($nameRva).GetContent()
                $n = 0; while ($nb[$n] -ne 0) { $n++ }
                $names += [Text.Encoding]::ASCII.GetString($nb, 0, $n)
            }
            Ok (($names -join ',') -ieq 'mscoree.dll') 'native imports: only mscoree.dll' ($names -join ',')
            # win32 ресурсы: ICON(3), GROUP_ICON(14), VERSION(16), MANIFEST(24)
            $rdir = $hdr.PEHeader.ResourceTableDirectory
            $rs = $pe.GetSectionData($rdir.RelativeVirtualAddress)
            $rb = $rs.GetContent()
            $secHdr = $hdr.SectionHeaders | Where-Object { $_.VirtualAddress -le $rdir.RelativeVirtualAddress -and $rdir.RelativeVirtualAddress -lt ($_.VirtualAddress + $_.VirtualSize) } | Select-Object -First 1
            $base = $rdir.RelativeVirtualAddress - $secHdr.VirtualAddress
            function Read-ResDir([int]$off) {
                $named = [BitConverter]::ToUInt16($rb, $off + 12); $ids = [BitConverter]::ToUInt16($rb, $off + 14)
                for ($k = 0; $k -lt ($named + $ids); $k++) {
                    $e = $off + 16 + 8 * $k
                    [pscustomobject]@{ Id = [BitConverter]::ToUInt32($rb, $e); Off = [BitConverter]::ToUInt32($rb, $e + 4) }
                }
            }
            function Get-ResLeaf([uint32]$entryOff) {
                $o3 = $entryOff
                while (($o3 -band 0x80000000) -ne 0) {
                    $dir = [int]($o3 -band 0x7FFFFFFF)
                    $first = @(Read-ResDir $dir)[0]
                    $o3 = $first.Off
                }
                $de = [int]$o3
                $rva = [BitConverter]::ToUInt32($rb, $de); $size = [BitConverter]::ToUInt32($rb, $de + 4)
                $start = [int]($rva - $rdir.RelativeVirtualAddress)
                $bytes = New-Object byte[] $size; [Array]::Copy($rb, $start, $bytes, 0, $size)
                return , $bytes
            }
            $types = @{}
            foreach ($t in (Read-ResDir 0)) { $types[[int]$t.Id] = $t.Off }
            Ok ($types.ContainsKey(3) -and $types.ContainsKey(14)) 'win32 icon (RT_ICON + RT_GROUP_ICON)'
            Ok ($types.ContainsKey(16)) 'win32 version resource'
            Ok ($types.ContainsKey(24)) 'win32 manifest resource'
            if ($types.ContainsKey(24)) {
                $mx = [Text.Encoding]::UTF8.GetString((Get-ResLeaf $types[24]))
                Ok ($mx -match 'level="asInvoker"') 'manifest: asInvoker (no admin rights)'
                Ok ($mx -match 'PerMonitorV2' -and $mx -match 'dpiAware') 'manifest: DPI aware (PerMonitorV2)'
                Ok ($mx -match '8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a') 'manifest: Windows 10/11 supportedOS'
            }
            if ($types.ContainsKey(16)) {
                $vb = Get-ResLeaf $types[16]
                $vs = [Text.Encoding]::Unicode.GetString($vb)
                Ok ($vs.Contains('ProductName') -and $vs.Contains('Glyphix') -and $vs.Contains('CompanyName') -and $vs.Contains('F1KS') -and $vs.Contains('Glyphix Setup')) 'version info: ProductName Glyphix, CompanyName F1KS, FileDescription Glyphix Setup'
                Ok ($vs.Contains('FileVersion') -and $vs.Contains('1.0.0.0')) 'version info: FileVersion 1.0.0.0'
            }
            # адрес источника зашит в exe (строка UTF-16 в куче user strings)
            $all = [Text.Encoding]::Latin1.GetString([IO.File]::ReadAllBytes($Exe))
            $pat = [Text.Encoding]::Latin1.GetString([Text.Encoding]::Unicode.GetBytes('https://raw.githubusercontent.com/F1KS-FK/glyphix/main/'))
            Ok ($all.Contains($pat)) 'base URL hard-coded in the exe'
            $cnt = ([regex]::Matches($all, [regex]::Escape($pat))).Count
            Ok ($cnt -ge 1 -and $cnt -le 2) 'base URL appears only as the const (string + constant blob)' "$cnt"
        } finally { $pe.Dispose() }
    }

    # ============================================================ 13. политика исходников
    Write-Host '13. source policy'
    $ui = [IO.File]::ReadAllText((Join-Path $here 'GlyphixSetup.cs'), [Text.Encoding]::UTF8)
    $uiCode = (($ui -split "`n") | Where-Object { $_.TrimStart() -notlike '//*' }) -join "`n"
    Ok (-not ($core -match 'ProcessStartInfo|Process\.Start')) 'SetupCore.cs never starts processes'
    Ok (([regex]::Matches($uiCode, [regex]::Escape('WindowsPowerShell\v1.0\powershell.exe'))).Count -eq 1 -and ([regex]::Matches($uiCode, '-Cli -Undo')).Count -eq 1 -and ([regex]::Matches($uiCode, 'Process\.Start\(|new Process\(')).Count -ge 1) 'exactly one PowerShell call: the uninstall undo'
    $envUse = @([regex]::Matches($ui + $core, 'GetEnvironmentVariable\("([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
    Ok (($envUse -join ',') -eq 'LOCALAPPDATA') 'only %LOCALAPPDATA% is read from the environment' ($envUse -join ',')
    $flags = @([regex]::Matches($core, 'string\.Equals\(a, "(/[A-Za-z-]+)"|a\.StartsWith\("(/[A-Za-z-]+)=') | ForEach-Object { ($_.Groups[1].Value + $_.Groups[2].Value).ToLowerInvariant() } | Sort-Object -Unique)
    Ok (($flags -join ',') -eq '/fromtemp,/s,/silent,/uninstall,/update,/wait-pid' -and -not ($ui + $core -match 'args\[[0-9]\]')) 'command line: only /uninstall /fromtemp /update /wait-pid /S (/silent) are understood' ($flags -join ',')
    Ok (-not ($uiCode -match '(?i)cmd\.exe|ping -n|"del ') ) 'no cmd/ping/del self-delete trick'
    Ok ($uiCode -match 'TempUninstallPrefix' -and $uiCode -match 'RelaunchFromTemp\(\)') 'uninstall runs from a copy in %TEMP%'
    Ok (-not ($uiCode -match 'InitPropVariantFromString') -and $uiCode -match 'pv\.vt = 31' -and $uiCode -match 'StringToCoTaskMemUni\(AppId\)') 'AUMID PROPVARIANT built as VT_LPWSTR (no propsys InitPropVariantFromString import)'
    Ok (-not ($uiCode -match 'File\.Copy\(self')) 'setup copies are made without ADS (no Zone.Identifier carried over)'
    Ok ($core -match [regex]::Escape('https://cdn.jsdelivr.net/gh/F1KS-FK/glyphix@main/')) 'mirror URL hard-coded'
    Ok ($core -match 'internal Installer\(string homeDir, string baseUrlForTests') 'base URL override is an internal constructor parameter'
    Ok (-not ($ui -match 'new Installer\([^)]*"https?:')) 'exe never passes its own base URL'


    # ============================================================ 14. режим /update: разбор аргументов, ожидание pid, источники
    Write-Host '14. update mode: arguments, wait-pid, sources'
    function Parse([string[]]$a) { return [Glyphix.Setup.SetupArgs]::Parse($a) }
    $a = Parse @()
    Ok ($a.Mode -eq 'Install' -and -not $a.Silent -and $a.WaitPid -eq 0) 'no arguments -> install wizard'
    $a = Parse @('/update', '/wait-pid', '4242')
    Ok ($a.Mode -eq 'Update' -and $a.WaitPid -eq 4242 -and -not $a.Silent) '/update /wait-pid N -> compact update window, waits for N'
    $a = Parse @('/UPDATE', '/Wait-Pid=77', '/s')
    Ok ($a.Mode -eq 'Update' -and $a.WaitPid -eq 77 -and $a.Silent) 'case-insensitive, /wait-pid=N, /s'
    foreach ($bad in 'abc', '-5', '0', '', '12x', '99999999999') {
        $a = Parse @('/update', '/wait-pid', $bad)
        Ok ($a.Mode -eq 'Update' -and $a.WaitPid -eq 0 -and $a.BadPid) "bad pid '$bad' ignored (no wait), still update mode"
    }
    $a = Parse @('/update', '/wait-pid')
    Ok ($a.Mode -eq 'Update' -and $a.WaitPid -eq 0) '/wait-pid without a value'
    $a = Parse @('/uninstall', '/update', '/S', '/wait-pid', '5')
    Ok ($a.Mode -eq 'Uninstall' -and -not $a.Silent -and $a.WaitPid -eq 0) '/uninstall wins; never silent; no wait'
    $a = Parse @('/S')
    Ok ($a.Mode -eq 'Install' -and $a.Silent -and $a.WaitPid -eq 0) '/S alone -> silent install'
    $a = Parse @('/wait-pid', '5', '--evil', 'powershell', '/x')
    Ok ($a.Mode -eq 'Install' -and $a.WaitPid -eq 0) 'wait-pid is ignored outside /update; unknown arguments ignored'
    $a = Parse $null
    Ok ($a.Mode -eq 'Install') 'null args'

    # ожидание завершения процесса, запустившего обновление
    $cnt = 0
    $t0 = [Diagnostics.Stopwatch]::StartNew()
    $w = [Glyphix.Setup.UpdateFlow]::WaitForExit([Func[bool]] { $script:cnt++; $script:cnt -lt 4 }, 5000, 20)
    Ok ($w -and $cnt -eq 4 -and $t0.ElapsedMilliseconds -lt 2000) 'WaitForExit: returns as soon as the process is gone'
    $t0 = [Diagnostics.Stopwatch]::StartNew()
    $w = [Glyphix.Setup.UpdateFlow]::WaitForExit([Func[bool]] { $true }, 400, 20)
    Ok (-not $w -and $t0.ElapsedMilliseconds -ge 380 -and $t0.ElapsedMilliseconds -lt 3000) 'WaitForExit: process never exits -> timeout (false) after ~timeout' "$($t0.ElapsedMilliseconds) ms"
    $w = [Glyphix.Setup.UpdateFlow]::WaitForExit([Func[bool]] { throw 'cannot query' }, 400, 20)
    Ok ($w) 'WaitForExit: cannot query the process -> treated as exited'
    Ok ([Glyphix.Setup.UpdateFlow]::WaitPidMs -ge 15000 -and [Glyphix.Setup.UpdateFlow]::WaitPidMs -le 25000) 'wait limit is about 20 s'

    # PrepareForSwap: после ожидания - обычная остановка Glyphix
    $o = New-Ops @() $true $true $false
    $pr = [Glyphix.Setup.UpdateFlow]::PrepareForSwap($o, [Func[bool]] { $false }, 300, 1, 1, 20)
    Ok ($pr.Exited -and $pr.Stop.Failed.Count -eq 0) 'PrepareForSwap: app already gone -> nothing to stop'
    $o = New-Ops @(201) $true $true $true
    $pr = [Glyphix.Setup.UpdateFlow]::PrepareForSwap($o, $null, 300, 2, 1, 20)
    Ok ($pr.Exited -and $pr.Stop.Closed.Count -eq 1) 'PrepareForSwap: no pid (null) -> no waiting, running Glyphix closed gracefully'
    $o = New-Ops @(202) $false $true $true
    $t0 = [Diagnostics.Stopwatch]::StartNew()
    $pr = [Glyphix.Setup.UpdateFlow]::PrepareForSwap($o, [Func[bool]] { $true }, 300, 1, 1, 20)
    Ok (-not $pr.Exited -and $pr.Stop.Killed.Count -eq 1 -and $t0.ElapsedMilliseconds -lt 6000) 'PrepareForSwap: pid does not exit in time -> graceful close fails -> killed (no endless wait)' "$($t0.ElapsedMilliseconds) ms"
    $o = New-Ops @(203) $false $false $true
    $e = Try-Run { [void][Glyphix.Setup.UpdateFlow]::PrepareForSwap($o, [Func[bool]] { $true }, 100, 1, 1, 20) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match '203' -and $e.Message -match 'Повторить') 'PrepareForSwap: cannot stop -> SetupException with a readable message (app files untouched)' "$($e.Message)"

    # ярлыки: пересоздаются только существующие; ни одного - все
    $all = [string[]]@('start.lnk', 'desktop.lnk')
    $sc = [Glyphix.Setup.UpdateFlow]::ShortcutsToWrite($all, [Func[string, bool]] { param($x) $x -eq 'start.lnk' })
    Ok ($sc.Count -eq 1 -and $sc[0] -eq 'start.lnk') 'shortcuts: only the existing ones are refreshed (a removed desktop icon is not forced back)'
    $sc = [Glyphix.Setup.UpdateFlow]::ShortcutsToWrite($all, [Func[string, bool]] { param($x) $false })
    Ok ($sc.Count -eq 2) 'shortcuts: none exist -> all are created'

    # источники: raw -> jsDelivr -> GitHub Releases (плоские вложения); 404 релиза пропускается
    Ok ([Glyphix.Setup.Installer]::ReleaseAssetName('app/assets/app.ico') -eq 'app.ico' -and [Glyphix.Setup.Installer]::ReleaseAssetName('app/files.json') -eq 'files.json' -and [Glyphix.Setup.Installer]::ReleaseAssetName('x') -eq 'x') 'release asset name = last path segment'
    Ok ([Glyphix.Setup.Installer]::ReleasesBaseUrl -eq 'https://github.com/F1KS-FK/glyphix/releases/latest/download/') 'releases URL constant'
    $dupNames = @(Get-ChildItem -LiteralPath (Join-Path $repo 'app') -Recurse -File | Group-Object Name | Where-Object Count -gt 1)
    Ok ($dupNames.Count -eq 0) 'file names in app/ are unique (flat release assets do not collide)' ($dupNames.Name -join ',')
    $dead = "http://127.0.0.1:$portDead/"
    $relOk = $B + 'relflat/'
    $rel404 = $B + 'relempty/'
    $relCases = [ordered]@{
        'raw+mirror down, release up'          = @($dead, "http://127.0.0.1:$portDead/m/", $relOk)
        'raw 404, mirror down, release up'     = @(($B + 'nomanifest/'), $dead, $relOk)
        'raw corrupt, mirror 404, release up'  = @(($B + 'corrupt/'), $rel404, $relOk)
    }
    foreach ($k in $relCases.Keys) {
        $hm = New-Home
        $c = $relCases[$k]
        $e = Try-Run { $script:r = ([Glyphix.Setup.TestShim]::Make3($hm, $c[0], $c[1], $c[2], '')).Run($noop, $yes) }
        $badm = @($realMf.files | Where-Object { $f = Join-Path $hm ($_.path -replace '/', [IO.Path]::DirectorySeparatorChar); -not (Test-Path -LiteralPath $f) -or ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() -ne $_.sha256) })
        Ok ($null -eq $e -and $badm.Count -eq 0 -and (Names $hm) -eq 'app') "$k -> installed from the release, sha256 verified" "$($e.Message) $($badm.path -join ',')"
    }
    # релиза нет (404) - не мешает, пока работает основной источник или зеркало
    $hm = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make3($hm, $dead, $B + 'real/', $rel404, '')).Run($noop, $yes) }
    Ok ($null -eq $e -and (Names $hm) -eq 'app') 'raw down, mirror up, release 404 -> installed from the mirror'
    $hm = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make3($hm, $B + 'real/', $rel404, $rel404, '')).Run($noop, $yes) }
    Ok ($null -eq $e -and (Names $hm) -eq 'app') 'raw up, later sources 404 -> installed from raw'
    # все источники недоступны / релиз 404: читаемая ошибка, ничего не создано
    $hm = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make3($hm, $dead, "http://127.0.0.1:$portDead/m/", $rel404, '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and $e.Message -match 'Нет соединения' -and $e.Message -match 'релиз' -and (Names $hm) -eq '') 'raw+mirror down, release 404 -> readable error naming all three sources, nothing created' "$($e.Message)"
    # релиз с неверным sha256 не принимается
    $relBad = Join-Path $site 'relbad'
    New-Item -ItemType Directory -Path $relBad | Out-Null
    foreach ($rf in (Get-ChildItem -LiteralPath $relFlat -File)) { Copy-Item -LiteralPath $rf.FullName -Destination (Join-Path $relBad $rf.Name) }
    Add-Content -LiteralPath (Join-Path $relBad 'launch.vbs') -Value "' tampered"
    $hm = New-Home
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make3($hm, $dead, $dead, $B + 'relbad/', '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and (Names $hm) -eq '') 'release with a tampered file -> sha256 check refuses it, nothing installed' "$($e.Message)"
    # обновление поверх: старая версия цела при сбое всех источников
    Set-Content -LiteralPath (Join-Path $h 'app/sentinel.txt') -Value 'keep me'
    $digest2 = Tree-Digest (Join-Path $h 'app')
    $e = Try-Run { ([Glyphix.Setup.TestShim]::Make3($h, $dead, $dead, $rel404, '')).Run($noop, $yes) }
    Ok ($e -is [Glyphix.Setup.SetupException] -and (Tree-Digest (Join-Path $h 'app')) -eq $digest2 -and (Names $h) -eq 'app') 'update with no source reachable -> old app byte-for-byte intact'

    # окно обновления собрано в exe, а не мастер; без консоли
    Ok ($uiCode -match 'class UpdateForm' -and $uiCode -match 'RunUpdateWindow' -and $uiCode -match 'Обновляю Glyphix до' -and $uiCode -match '"Повторить"' -and $uiCode -match '"Закрыть"') 'compact update window with Retry / Close'
    Ok ($uiCode -match 'LaunchApp\(home\)' -and $uiCode -match 'CopySelf\(home\)' -and $uiCode -match 'RegisterUninstall\(home, r\.Version\)' -and $uiCode -match 'ShortcutsToWrite') 'update re-launches the app, copies itself, refreshes the uninstall entry and shortcuts'
    $allExe = [Text.Encoding]::Latin1.GetString([IO.File]::ReadAllBytes($Exe))
    $patR = [Text.Encoding]::Latin1.GetString([Text.Encoding]::Unicode.GetBytes('https://github.com/F1KS-FK/glyphix/releases/latest/download/'))
    Ok ($allExe.Contains($patR)) 'releases URL hard-coded in the exe'

} finally {
    foreach ($p in $servers) { try { if ($p -and -not $p.HasExited) { $p.Kill() } } catch { } }
    Start-Sleep -Milliseconds 200
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
Write-Host ("passed {0}, failed {1}" -f $script:pass, $script:fail) -ForegroundColor $(if ($script:fail) { 'Red' } else { 'Green' })
exit $(if ($script:fail) { 1 } else { 0 })
