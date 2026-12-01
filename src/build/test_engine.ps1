# Engine under test: -EnginePath / $env:GLYPHIX_TEST_ENGINE / $engineScript set by the caller; default - the deployed copy in work/repo/app
param([string]$EnginePath = $env:GLYPHIX_TEST_ENGINE)
$ErrorActionPreference = 'Stop'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('gx_test_' + [guid]::NewGuid().ToString('N').Substring(0,6))
New-Item -ItemType Directory -Path $tmp | Out-Null
$env:GLYPHIX_HOME = Join-Path $tmp 'Тест папка'
$env:LOCALAPPDATA = $tmp
$repoRoot = '/home/claude-chat/sandbox/c109/work/repo'
if ($EnginePath) { $engineScript = $EnginePath }
elseif (-not (Get-Variable -Name engineScript -ValueOnly -ErrorAction SilentlyContinue)) { $engineScript = Join-Path $repoRoot 'app/Engine.ps1' }
. $engineScript
$script:SI_MirrorBaseUrl = ''; $script:SI_WebRetryDelaysMs = @(5, 5, 5)      # the mirror is off in the old sections (mock hosts), the backoff is short; the 2.6.0 network section turns them on
$script:fakeAdmin = $false
function Test-Admin { return [bool]$script:fakeAdmin }
$fail = 0
function Check($name, $cond) { if ($cond) { "PASS  $name" } else { "FAIL  $name"; $script:fail++ } }

# =====================================================================
# --- Real repo through http://127.0.0.1:18109/ (python3 -m http.server 18109 --bind 127.0.0.1 in work/repo) ---
# Content-independent smoke test: the repo may hold 1 or 4 packs, any number of icons
# =====================================================================
$realBase = 'http://127.0.0.1:18109/'
# skipped (not failed) when the repo is being rebuilt: no packs/*/pack.json, index.json inconsistent with the files, server not up, or GLYPHIX_TEST_SKIP_REAL set
$realSkip = ''
try {
    if ($env:GLYPHIX_TEST_SKIP_REAL) { $realSkip = 'GLYPHIX_TEST_SKIP_REAL is set' }
    elseif (-not (Test-Path -LiteralPath (Join-Path $repoRoot 'index.json'))) { $realSkip = 'no index.json' }
    else {
        $ri0 = Get-Content -LiteralPath (Join-Path $repoRoot 'index.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if (@($ri0.packs).Count -eq 0) { $realSkip = 'index.json lists no packs' }
        foreach ($pk0 in @($ri0.packs)) {
            if ($realSkip) { break }
            $mf0 = Join-Path $repoRoot ([string]$pk0.manifest); $pv0 = Join-Path $repoRoot ([string]$pk0.preview)
            if (-not (Test-Path -LiteralPath $mf0 -PathType Leaf)) { $realSkip = "pack.json of '$($pk0.id)' is missing" }
            elseif (-not (Test-Path -LiteralPath $pv0 -PathType Leaf)) { $realSkip = "preview of '$($pk0.id)' is missing" }
            elseif ((Get-FileSha256 $mf0) -ne [string]$pk0.manifest_sha256) { $realSkip = "index.json is inconsistent with pack.json of '$($pk0.id)'" }
            elseif ((Get-FileSha256 $pv0) -ne [string]$pk0.preview_sha256) { $realSkip = "index.json is inconsistent with the preview of '$($pk0.id)'" }
        }
        if (-not $realSkip) { try { [void](Invoke-WebRequest -Uri ($realBase + 'index.json') -UseBasicParsing -TimeoutSec 3) } catch { $realSkip = 'http server on 127.0.0.1:18109 is not running' } }
    }
} catch { $realSkip = 'repo state unreadable: ' + $_.Exception.Message }
if ($realSkip) { "SKIP  Real repo section: $realSkip" }
else {
$realIndex = Get-Content -LiteralPath (Join-Path $repoRoot 'index.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$nReal = @($realIndex.packs).Count
$rr = Update-Packs -BaseUrl $realBase
Check 'Real repo: Update-Packs ok' ($rr.Ok -and $rr.Downloaded -ge $nReal)
$rp = @(Get-Packs)
Check "Real repo: Get-Packs lists all $nReal packs of index.json in index order" ($rp.Count -eq $nReal -and ((@($rp | ForEach-Object { $_.Id }) -join ',') -eq (@($realIndex.packs | ForEach-Object { $_.id }) -join ',')))
Check 'Real repo: pack.json + preview of EVERY pack downloaded, no icons/tiles yet (on demand)' ((@($rp | Where-Object { -not $_.Preview }).Count -eq 0) -and (@(Get-ChildItem -LiteralPath $script:SI_PacksDir -Recurse -File | Where-Object { @('icons', 'tiles', 'tiles_noname') -contains $_.Directory.Name }).Count -eq 0) -and (@($rp | Where-Object { $_.State -ne 'none' }).Count -eq 0))
$rI = Install-Pack -Id $rp[0].Id -BaseUrl $realBase
$rp0 = @(Get-Packs | Where-Object { $_.Id -eq $rp[0].Id })[0]
Check 'Real repo: Install-Pack downloads one pack (icons + tiles, sha-verified) -> ready' ($rI.Downloaded -gt 0 -and $rp0.Ready -and $rp0.IconCount -gt 0 -and (@(Get-ChildItem -LiteralPath (Join-Path $rp0.Dir 'icons') -Filter *.ico).Count -eq $rp0.IconCount))
Check 'Real repo: other packs still have no icons' (@(Get-Packs | Where-Object { $_.Id -ne $rp[0].Id -and $_.State -ne 'none' }).Count -eq 0 -and @(Get-ChildItem -LiteralPath $script:SI_PacksDir -Directory | Where-Object { $_.Name -ne $rp[0].Id } | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File | Where-Object { $_.Extension -eq '.ico' } }).Count -eq 0)
Check 'Real repo: second Install-Pack downloads nothing' ((Install-Pack -Id $rp[0].Id -BaseUrl $realBase).Downloaded -eq 0)
$tilePng = @($rp0.Icons | Where-Object { $_.TilePath -and (Test-Path -LiteralPath $_.TilePath) } | Select-Object -First 1)
if ($tilePng.Count -eq 1) {
    $hdr = [IO.File]::ReadAllBytes($tilePng[0].TilePath)
    $tw = 0; $th = 0; $kind = '?'
    if ($hdr[0] -eq 0x89 -and $hdr[1] -eq 0x50) {          # PNG: IHDR
        $kind = 'PNG'
        $tw = ($hdr[16] * 16777216) + ($hdr[17] * 65536) + ($hdr[18] * 256) + $hdr[19]; $th = ($hdr[20] * 16777216) + ($hdr[21] * 65536) + ($hdr[22] * 256) + $hdr[23]
    } elseif ($hdr[0] -eq 0xFF -and $hdr[1] -eq 0xD8) {     # JPEG: ищем маркер SOF0/SOF2
        $kind = 'JPEG'; $i = 2
        while ($i -lt $hdr.Length - 9) {
            if ($hdr[$i] -ne 0xFF) { $i++; continue }
            $m = $hdr[$i + 1]; $len = ($hdr[$i + 2] * 256) + $hdr[$i + 3]
            if ($m -eq 0xC0 -or $m -eq 0xC2) { $th = ($hdr[$i + 5] * 256) + $hdr[$i + 6]; $tw = ($hdr[$i + 7] * 256) + $hdr[$i + 8]; break }
            $i += 2 + $len
        }
    }
    Check "Real repo: tile is a square $kind (${tw}x${th}; size is not hard-coded)" ($tw -gt 0 -and $tw -eq $th)
}
Remove-Item -LiteralPath $script:SI_PacksDir -Recurse -Force
Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue
}

# =====================================================================
# --- Fixture: 4 packs (shadow azure white black) with groups, served by a mocked Get-WebBytes ---
# =====================================================================
$fx = Join-Path $tmp 'fx'
function Add-FxFile($rel, [byte[]]$bytes) { $p = Join-Path $script:fx $rel; New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null; [IO.File]::WriteAllBytes($p, $bytes); return (Get-BytesSha256 $bytes) }
function FxBytes($s) { return , [Text.Encoding]::UTF8.GetBytes($s) }
# icon: @(id, name, group, names, exes)
function New-FxPack($id, $name, $icons, $ver = '1.0.0', $salt = '') {
    $ents = @(); $tls = @()
    foreach ($i in $icons) {
        $iid = $i[0]
        $ico = Add-FxFile "packs/$id/icons/$iid.ico" (FxBytes "ICO|$id|$iid|$ver$salt")
        $png = Add-FxFile "packs/$id/icons/$iid.png" (FxBytes "PNG|$id|$iid|$ver$salt")
        $ents += [ordered]@{ id = $iid; name = $i[1]; group = $i[2]; ico = "icons/$iid.ico"; ico_sha256 = $ico; png = "icons/$iid.png"; png_sha256 = $png; match = [ordered]@{ names = @($i[3]); exes = @($i[4]) } }
        $tb = FxBytes "TILE|$id|$iid|$ver$salt"
        $t1 = Add-FxFile "packs/$id/tiles/$iid.png" $tb
        $nb = if ($iid -eq 'anilibrix') { $tb } else { FxBytes "TILENONAME|$id|$iid|$ver$salt" }      # anilibrix: tile without caption is identical
        $t2 = Add-FxFile "packs/$id/tiles_noname/$iid.png" $nb
        $tls += [ordered]@{ id = $iid; file = "tiles/$iid.png"; sha256 = $t1; file_noname = "tiles_noname/$iid.png"; sha256_noname = $t2 }
    }
    $pv = Add-FxFile "packs/$id/preview.png" (FxBytes "PREVIEW|$id")
    $man = [ordered]@{ schema = 1; id = $id; name = $name; version = $ver; author = 'F1KS'; license = 'CC BY-NC-SA 4.0'; description = "Pack $name"; preview = 'preview.png'; icons = $ents; tiles = $tls }
    [IO.File]::WriteAllText((Join-Path $script:fx "packs/$id/pack.json"), (ConvertTo-Json -InputObject $man -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
    $ms = Get-FileSha256 (Join-Path $script:fx "packs/$id/pack.json")
    return [ordered]@{ id = $id; name = $name; version = $ver; author = 'F1KS'; description = "Pack $name"; icon_count = $icons.Count; path = "packs/$id/"; manifest = "packs/$id/pack.json"; manifest_sha256 = $ms; preview = "packs/$id/preview.png"; preview_sha256 = $pv }
}
function Write-FxIndex($entries) { [IO.File]::WriteAllText((Join-Path $script:fx 'index.json'), (ConvertTo-Json -InputObject ([ordered]@{ schema = 1; app_min_version = '1.0.0'; updated = '2026-11-17T00:00:00Z'; packs = @($entries) }) -Depth 8), (New-Object System.Text.UTF8Encoding($false))) }
$shadowIcons = @(
  @('telegram', 'Telegram', 'apps', @('telegram', 'telegramdesktop', 'ayugram', 'kotatogram'), @('telegram', 'ayugram')),
  @('discord', 'Discord', 'apps', @('discord', 'discordptb', 'discordcanary', 'vesktop'), @('discord', 'vesktop')),
  @('chrome', 'Google Chrome', 'apps', @('googlechrome', 'chrome'), @('chrome')),
  @('firefox', 'Firefox', 'apps', @('firefox', 'mozillafirefox'), @('firefox')),
  @('gemini', 'Gemini', 'apps', @('gemini', 'googlegemini'), @()),
  @('yandexmusic', 'Яндекс Музыка', 'apps', @('яндексмузыка', 'yandexmusic', 'yandexмузыка'), @('яндексмузыка', 'yandexmusic')),
  @('pulsesync', 'PulseSync', 'apps', @('pulsesync'), @('pulsesync')),
  @('edrawmind', 'EdrawMind', 'work', @('edrawmind', 'wondershareedrawmind'), @('edrawmind')),
  @('anilibrix', 'AniLibrix (аниме)', 'apps', @('anilibrix', 'анилибрикс'), @('anilibrix')),
  @('anilibria', 'AniLibria (аниме)', 'apps', @('anilibria', 'анилибрия', 'anilibriatv'), @('anilibria')),
  @('spacedesk', 'spacedesk', 'work', @('spacedesk'), @('spacedesk', 'spacedeskconsole')),
  @('pionex', 'Pionex', 'work', @('pionex'), @('pionex')),
  @('calculator', 'Калькулятор', 'system', @('калькулятор', 'calculator'), @('calc')),
  @('taskmgr', 'Диспетчер задач', 'system', @('taskmanager', 'диспетчерзадач'), @('taskmgr')),
  @('explorer', 'Проводник', 'system', @('fileexplorer', 'проводник', 'explorer'), @('explorer'))
)
$azureIcons = @(
  @('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')), @('discord', 'Discord', 'apps', @('discord'), @('discord')),
  @('chrome', 'Google Chrome', 'apps', @('googlechrome', 'chrome'), @('chrome')), @('steam', 'Steam', 'games', @('steam'), @('steam')),
  @('photoshop', 'Adobe Photoshop', 'creative', @('photoshop', 'adobephotoshop'), @('photoshop')), @('excel', 'Excel', 'work', @('excel'), @('excel')),
  @('calculator', 'Калькулятор', 'system', @('калькулятор', 'calculator'), @('calc')), @('obs', 'OBS Studio', 'creative', @('obsstudio'), @('obs64'))
)
$whiteIcons = @(@('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')), @('steam', 'Steam', 'games', @('steam'), @('steam')), @('photoshop', 'Adobe Photoshop', 'creative', @('photoshop'), @('photoshop')), @('explorer', 'Проводник', 'system', @('проводник'), @('explorer')))
$blackIcons = @(@('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')), @('discord', 'Discord', 'apps', @('discord'), @('discord')), @('taskmgr', 'Диспетчер задач', 'system', @('диспетчерзадач'), @('taskmgr')))
$script:fxEntries = @{}
$script:fxEntries['shadow'] = New-FxPack 'shadow' 'Shadow' $shadowIcons
$script:fxEntries['azure'] = New-FxPack 'azure' 'Azure' $azureIcons
$script:fxEntries['white'] = New-FxPack 'white' 'White' $whiteIcons
$script:fxEntries['black'] = New-FxPack 'black' 'Black' $blackIcons
function Publish-Fx { Write-FxIndex @($script:fxEntries['shadow'], $script:fxEntries['azure'], $script:fxEntries['white'], $script:fxEntries['black']) }
Publish-Fx
# mocked network: URL -> file in the fixture; every request is logged
$realGWB = ${function:Get-WebBytes}
$script:webLog = New-Object System.Collections.ArrayList
$script:webOffline = $false
function Get-WebBytes { param([string]$Url, [int]$MaxBytes = 8388608, [int]$TimeoutMs = 20000)
    [void]$script:webLog.Add($Url)
    if ($script:webOffline) { throw 'offline (mock)' }
    $pre = 'http://fx.test/'
    if (-not $Url.StartsWith($pre)) { throw "404 (mock): $Url" }
    $f = Join-Path $script:fx $Url.Substring($pre.Length)
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { throw "404 (mock): $Url" }
    return , [IO.File]::ReadAllBytes($f)
}
# the parallel downloader (Start-HttpFetch -> Task<HttpResponseMessage>) is served from the same fixture; $script:fxCorrupt = URL substring whose body is replaced (sha mismatch)
$script:fxCorrupt = ''
function Start-HttpFetch { param([string]$Url, [Threading.CancellationToken]$Token)
    $u = $Url -replace '[?&]cb=\d+$', ''
    [void]$script:webLog.Add($u)
    if ($script:webOffline) { throw 'offline (mock)' }
    $resp = New-Object System.Net.Http.HttpResponseMessage
    $pre = 'http://fx.test/'
    $f = if ($u.StartsWith($pre)) { Join-Path $script:fx $u.Substring($pre.Length) } else { '' }
    if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { $resp.StatusCode = [Net.HttpStatusCode]::NotFound }
    else {
        $bytes = [IO.File]::ReadAllBytes($f)
        if ($script:fxCorrupt -and $u.Contains($script:fxCorrupt)) { $bytes = [Text.Encoding]::UTF8.GetBytes('CORRUPT') }
        $resp.Content = New-Object System.Net.Http.ByteArrayContent(, $bytes)
    }
    return [Threading.Tasks.Task]::FromResult[System.Net.Http.HttpResponseMessage]($resp)
}
$script:SI_RetryDelaysMs = @(5, 5)              # tests do not wait for the real backoff
$fxGetWebBytes = ${function:Get-WebBytes}; $fxStartHttpFetch = ${function:Start-HttpFetch}      # the mocked network, restored by the 2.6.0 section after it re-sources the engine
function FileReqs($pack = '') { @($script:webLog | Where-Object { $_ -match '/(icons|tiles|tiles_noname)/' -and ($pack -eq '' -or $_ -like "*/packs/$pack/*") }) }
$base = 'http://fx.test/'
$script:SI_BaseUrl = $base                      # Apply-Pack / Confirm-PackFiles download from here

# --- Update-Packs: index + every pack.json + preview, never icons/tiles ---
$logLines = New-Object System.Collections.ArrayList
Set-EngineLogHandler { param($m) [void]$script:logLines.Add([string]$m) }
$r = Update-Packs -BaseUrl $base
Check 'Update ok: 4 pack.json + 4 previews downloaded' ($r.Ok -and $r.Downloaded -eq 8)
Check 'Update: index.json + every pack.json + preview requested' (@($script:webLog | Where-Object { $_ -match 'index\.json' }).Count -eq 1 -and @($script:webLog | Where-Object { $_ -match 'pack\.json' }).Count -eq 4 -and @($script:webLog | Where-Object { $_ -match 'preview\.png' }).Count -eq 4)
Check 'Update: NO icon / tile requested (on-demand download)' ((FileReqs).Count -eq 0)
Check 'Update: progress per pack in the log' (@($script:logLines | Where-Object { $_ -match '^Проверяю паки: \d/4 \(' }).Count -eq 4)
$packs = @(Get-Packs)
Check 'Get-Packs: 4 packs in index order (shadow azure white black)' ($packs.Count -eq 4 -and ((@($packs | ForEach-Object { $_.Id }) -join ',') -eq 'shadow,azure,white,black'))
Check 'Get-Packs: icon counts from pack.json (15/8/4/3), previews present' ($packs[0].IconCount -eq 15 -and $packs[1].IconCount -eq 8 -and $packs[2].IconCount -eq 4 -and $packs[3].IconCount -eq 3 -and @($packs | Where-Object { -not $_.Preview }).Count -eq 0)
Check 'Get-Packs: not downloaded yet -> State none, Ready false' (@($packs | Where-Object { $_.State -eq 'none' -and -not $_.Ready }).Count -eq 4)
Check 'Get-Packs: icon groups read from pack.json' ((($packs[0].Icons | Where-Object Id -eq 'calculator').Group -eq 'system') -and (($packs[1].Icons | Where-Object Id -eq 'steam').Group -eq 'games') -and (($packs[1].Icons | Where-Object Id -eq 'photoshop').Group -eq 'creative'))
$r2 = Update-Packs -BaseUrl $base
Check 'Second update downloads 0 files' ($r2.Ok -and $r2.Downloaded -eq 0)
Check 'Update-Packs leaves no icons on disk' (-not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'shadow/icons')))
# the shadow pack is needed by the matching/tile tests below: download it explicitly (as «Скачать» does)
$script:webLog.Clear(); $logLines.Clear()
$ip = Install-Pack -Id shadow -BaseUrl $base
Check 'Install-Pack shadow: 15 icons x (ico+png) + 15 x (tile+noname) = 60 files, all from the shadow pack' ($ip.Downloaded -eq 60 -and (FileReqs).Count -eq 60 -and (FileReqs 'shadow').Count -eq 60)
Check 'Install-Pack: progress "Скачиваю Shadow: i/60" ends with 60/60' (@($logLines | Where-Object { $_ -match '^Скачиваю Shadow: \d+/60 \(\d+\.\d МБ\)$' }).Count -ge 2 -and ($logLines -contains 'Скачиваю Shadow: 60/60 (0.0 МБ)'))
Set-EngineLogHandler $null
$packs = @(Get-Packs)
Check 'Get-Packs: shadow ready (marker .synced), others still none' ($packs[0].Ready -and $packs[0].State -eq 'ready' -and (Test-Path -LiteralPath (Join-Path $packs[0].Dir '.synced')) -and @($packs[1..3] | Where-Object { $_.State -ne 'none' }).Count -eq 0)
Check 'Get-Packs finds shadow (15 icons, preview)' ($packs[0].Id -eq 'shadow' -and $packs[0].IconCount -eq 15 -and $packs[0].Preview)
# corrupt one file -> re-download only that
$pk = $packs[0]
$tg = ($pk.Icons | ? Id -eq 'telegram').IcoPath
$tgSha = Get-FileSha256 $tg
[IO.File]::WriteAllBytes($tg, [byte[]](1,2,3))
$script:webLog.Clear()
$r3 = Install-Pack -Id shadow -BaseUrl $base
Check 'Corrupted file re-downloaded (1 file)' ($r3.Downloaded -eq 1 -and (FileReqs).Count -eq 1 -and (Get-FileSha256 $tg) -eq $tgSha)
Check 'Install-Pack when everything is in place: 0 files' ((Install-Pack -Id shadow -BaseUrl $base).Downloaded -eq 0)
Check 'No .tmp left' (-not (Get-ChildItem -LiteralPath $env:GLYPHIX_HOME -Recurse -Filter *.tmp))
Check 'Install-Pack: unknown pack / bad id rejected' ((& { try { Install-Pack -Id nope -BaseUrl $base; $false } catch { $true } }) -and (& { try { Install-Pack -Id '../x' -BaseUrl $base; $false } catch { $true } }))
# bad server (404)
$r4 = Update-Packs -BaseUrl 'http://fx.test/nonexistent/'
Check 'Offline/404 handled' ((-not $r4.Ok) -and $r4.Errors.Count -eq 1)
Check 'Cache kept after failure' (@(Get-Packs).Count -eq 4)
# manifest with a hostile path is never saved
$evil = New-FxPack 'evil' 'Evil' @(@('x', 'X', 'apps', @('x'), @('x')))
$ej = Get-Content -LiteralPath (Join-Path $fx 'packs/evil/pack.json') -Raw -Encoding UTF8
[IO.File]::WriteAllText((Join-Path $fx 'packs/evil/pack.json'), $ej.Replace('icons/x.ico', '../../x.ico'), (New-Object System.Text.UTF8Encoding($false)))
$evil['manifest_sha256'] = Get-FileSha256 (Join-Path $fx 'packs/evil/pack.json')
Write-FxIndex @($script:fxEntries['shadow'], $evil)
$r5 = Update-Packs -BaseUrl $base
Check 'Hostile pack.json (../ path) rejected and not saved; the good pack is fine' ((-not $r5.Ok) -and $r5.Errors.Count -eq 1 -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'evil/pack.json')))
Publish-Fx
[void](Update-Packs -BaseUrl $base)

# --- Matching ---
$pk = @(Get-Packs | ? Id -eq 'shadow')[0]
$mock = @(
  [pscustomobject]@{ Name='Telegram'; Path='C:\a\Telegram.lnk'; Location='taskbar'; Target='C:\Users\Иван Петров\AppData\Roaming\Telegram Desktop\Telegram.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Discord'; Path='C:\a\Discord.lnk'; Location='desktop'; Target='C:\Users\x\AppData\Local\Discord\Update.exe'; Args='--processStart Discord.exe'; Icon='' }
  [pscustomobject]@{ Name='Мессенджер'; Path='C:\a\m.lnk'; Location='start'; Target='C:\Users\x\AppData\Local\Discord\Update.exe'; Args='--processStart Discord.exe'; Icon='' }
  [pscustomobject]@{ Name='Google Chrome'; Path='C:\a\Chrome.lnk'; Location='start'; Target='C:\Program Files\Google\Chrome\Application\chrome.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Gemini'; Path='C:\a\Gemini.lnk'; Location='taskbar'; Target='C:\Program Files\Google\Chrome\Application\chrome_proxy.exe'; Args='--profile-directory=Default --app-id=abcdef'; Icon='' }
  [pscustomobject]@{ Name='Мой ИИ'; Path='C:\a\ai.lnk'; Location='taskbar'; Target='C:\Program Files\Google\Chrome\Application\chrome.exe'; Args='--app-id=zzz'; Icon='' }
  [pscustomobject]@{ Name='Диспетчер задач'; Path='C:\a\tm.lnk'; Location='start'; Target='C:\Windows\System32\Taskmgr.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Steam'; Path='C:\a\steam.lnk'; Location='desktop'; Target='C:\Program Files (x86)\Steam\steam.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Uninstall Telegram'; Path='C:\a\u.lnk'; Location='start'; Target='C:\Telegram\unins000.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Telegram Web'; Path='C:\a\tw.lnk'; Location='start'; Target='C:\x\web.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Моя папка'; Path='C:\a\folder.lnk'; Location='desktop'; Target='C:\Windows\explorer.exe'; Args='shell:::{20D04FE0-3AEA-1069-A2D8-08002B30309D}'; Icon='' }
  [pscustomobject]@{ Name='Файлы'; Path='C:\a\f.lnk'; Location='desktop'; Target='C:\Windows\explorer.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Калькулятор'; Path='C:\a\c.lnk'; Location='start'; Target='C:\Windows\System32\calc.exe'; Args=''; Icon='C:\x\calculator.ico,0' }
  [pscustomobject]@{ Name='Chrome Remote'; Path='C:\a\cr.lnk'; Location='start'; Target='C:\x\crd.exe'; Args=''; Icon='' }
  [pscustomobject]@{ Name='Запуск'; Path='C:\a\z.lnk'; Location='start'; Target='C:\Users\x\AppData\Local\Programs\Yandex Music\Яндекс Музыка.exe'; Args=''; Icon='' }
)
$res = @(Get-Matches -Pack $pk -Shortcuts $mock)
function M($name) { $res | ? Name -eq $name | Select-Object -First 1 }
Check 'Telegram -> telegram (name)'            ((M 'Telegram').IconId -eq 'telegram' -and (M 'Telegram').Rule -eq 'name')
Check 'Discord/Update.exe -> discord (name)'   ((M 'Discord').IconId -eq 'discord')
Check 'Update.exe target ignored (no match)'   (-not (M 'Мессенджер'))
Check 'Google Chrome -> chrome (name)'         ((M 'Google Chrome').IconId -eq 'chrome')
Check 'Gemini PWA -> gemini (name)'            ((M 'Gemini').IconId -eq 'gemini')
Check 'PWA with other name: target ignored'    (-not (M 'Мой ИИ'))
Check 'Диспетчер задач -> taskmgr'             ((M 'Диспетчер задач').IconId -eq 'taskmgr')
Check 'Steam -> none'                          (-not (M 'Steam'))
Check 'Uninstall Telegram/unins000 -> none'    (-not (M 'Uninstall Telegram'))
Check 'Telegram Web -> telegram (prefix)'      ((M 'Telegram Web').Rule -eq 'prefix' -and (M 'Telegram Web').IconId -eq 'telegram')
Check 'explorer.exe with args ignored'         (-not (M 'Моя папка'))
Check 'explorer.exe no args -> explorer (exe)' ((M 'Файлы').IconId -eq 'explorer' -and (M 'Файлы').Rule -eq 'exe')
Check 'Калькулятор -> calculator, not Already (other path)' ((M 'Калькулятор').IconId -eq 'calculator' -and -not (M 'Калькулятор').Already)
Check 'Chrome Remote -> chrome by prefix'      ((M 'Chrome Remote').IconId -eq 'chrome')
Check 'Cyrillic exe -> yandexmusic (exe)'      ((M 'Запуск').IconId -eq 'yandexmusic' -and (M 'Запуск').Rule -eq 'exe')
$tgIc = $pk.Icons | ? Id -eq 'telegram'
$tgApplied = Get-AppliedIconDest 'shadow' 'telegram' $tgIc.IcoPath
$already = @(Get-Matches -Pack $pk -Shortcuts @([pscustomobject]@{ Name='Telegram'; Path='x'; Location='desktop'; Target=''; Args=''; Icon=("$tgApplied,0") }))
Check 'Already detection: the shortcut points to applied\<pack>\<id>.<sha8>.ico' ($already[0].Already -and $already[0].AppliedPath -eq $tgApplied -and $tgApplied -like (Join-Path (Join-Path $script:SI_AppliedDir 'shadow') 'telegram.????????.ico'))
$alreadyOld = @(Get-Matches -Pack $pk -Shortcuts @([pscustomobject]@{ Name='Telegram'; Path='x'; Location='desktop'; Target=''; Args=''; Icon=("$($tgIc.IcoPath),0") }))
Check 'Migration: a shortcut that still points to the pack file (2.4.x) is NOT Already -> re-applied once' (-not $alreadyOld[0].Already)
# longest prefix wins
$fake = [pscustomobject]@{ Icons = @(
  [pscustomobject]@{ Id='a'; Name='A'; IcoPath='a'; PngPath=$null; Names=@('goo'); Exes=@() },
  [pscustomobject]@{ Id='b'; Name='B'; IcoPath='b'; PngPath=$null; Names=@('google'); Exes=@() },
  [pscustomobject]@{ Id='c'; Name='C'; IcoPath='c'; PngPath=$null; Names=@('go'); Exes=@() }) }
$ix = New-MatchIndex $fake
Check 'Longest prefix wins (key >= 5 chars, remainder = known suffix)' ((Find-IconMatch $ix 'Google Desktop' '' '').Icon.Id -eq 'b' -and (Find-IconMatch $ix 'Google 2' '' '').Icon.Id -eq 'b' -and -not (Find-IconMatch $ix 'Google Docs' '' '') -and -not (Find-IconMatch $ix 'Go home' '' ''))

# --- Backup format & Undo ---
$la = Join-Path $tmp 'AppData/Local'; New-Item -ItemType Directory -Path $la -Force | Out-Null
$env:LOCALAPPDATA = $la                                   # Test-IcoSwapPath / validation read it at call time
$lnkDir = Join-Path $tmp 'StartMenu/Programs'; New-Item -ItemType Directory -Path $lnkDir -Force | Out-Null
$tbDir = Join-Path $tmp 'TaskBar'; New-Item -ItemType Directory -Path $tbDir -Force | Out-Null
function Get-ShortcutRoots {
    param([switch]$Common)
    @(@{ Path = $script:tbDir; Recurse = $false; Location = 'taskbar' }, @{ Path = $script:lnkDir; Recurse = $true; Location = 'start' })
}
# mock COM layer: Set-LinkIcon records calls; WScript.Shell.CreateShortcut(copy).IconLocation reads "ICON=<x>" from the file
$script:linkCalls = New-Object System.Collections.ArrayList
function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls.Add(@($Path, $Ico, $Index)); return 'mock' }
$fakeWsh = New-Object psobject
$fakeWsh | Add-Member ScriptMethod CreateShortcut { param($p) $line = (Get-Content -LiteralPath $p | Select-Object -First 1); [pscustomobject]@{ IconLocation = ($line -replace '^ICON=', '') } }
$script:SI_Wsh = $fakeWsh

$subDir = Join-Path $lnkDir 'Sub Dir'; New-Item -ItemType Directory -Path $subDir | Out-Null
$f1 = Join-Path $lnkDir 'Приложение один.lnk'; Set-Content -LiteralPath $f1 -Value 'ICON=C:\orig\one.exe,3'
$f1b = Join-Path $subDir 'nested.lnk'; Set-Content -LiteralPath $f1b -Value 'ICON=%SystemRoot%\system32\shell32.dll,7'
$f2 = Join-Path $la 'App/two.ico'; New-Item -ItemType Directory -Path (Split-Path $f2) | Out-Null; Set-Content -LiteralPath $f2 -Value 'ORIGINAL2'
$map = Load-Backup
Backup-File $map $f1 'C:\orig\one.exe,3'; Backup-File $map $f1b '%SystemRoot%\system32\shell32.dll,7'; Backup-File $map $f2; Backup-File $map $f1 'IGNORED'
Check 'Backup map has 3' ($map.Count -eq 3)
Check 'Backup keeps first Icon' ($map[$f1].Icon -eq 'C:\orig\one.exe,3')
$raw = Get-Content -LiteralPath $script:SI_BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
Check 'index.json is array of {Path,Copy,Icon}' (@($raw).Count -eq 3 -and ($raw[0].PSObject.Properties.Name -contains 'Path') -and ($raw[0].PSObject.Properties.Name -contains 'Copy') -and ($raw[0].PSObject.Properties.Name -contains 'Icon'))
Check 'Save-Backup leaves no .tmp' (-not (Test-Path -LiteralPath ($script:SI_BackupFile + '.tmp')))
# atomicity: if the temp file cannot be written, the old index.json stays intact
New-Item -ItemType Directory -Path ($script:SI_BackupFile + '.tmp') | Out-Null
$before = Get-Content -LiteralPath $script:SI_BackupFile -Raw
$realTempSibling = ${function:Get-TempSibling}
function Get-TempSibling { param([string]$Path) return ($Path + '.tmp') }          # temp names are unique now: force the old fixed name, which is a directory here
$threw = $false; try { $m2 = @{}; $m2['x'] = [pscustomobject]@{ Copy = 'y'; Icon = '' }; Save-Backup $m2 } catch { $threw = $true }
Set-Item -Path function:Get-TempSibling -Value $realTempSibling
Check 'Save-Backup failure keeps old index intact' ($threw -and ((Get-Content -LiteralPath $script:SI_BackupFile -Raw) -eq $before))
Remove-Item -LiteralPath ($script:SI_BackupFile + '.tmp') -Recurse -Force -ErrorAction SilentlyContinue
# old v2 format (no Icon) is readable
$old = ConvertTo-Json -InputObject @([pscustomobject]@{ Path = 'P1'; Copy = 'C1' })
$oldFile = Join-Path $tmp 'old_index.json'; [IO.File]::WriteAllText($oldFile, $old)
$sv = $script:SI_BackupFile; $script:SI_BackupFile = $oldFile
$om = Load-Backup; $script:SI_BackupFile = $sv
Check 'v2 entry (Path/Copy only) loads with Icon = $null' ($om.Count -eq 1 -and $om['P1'].Copy -eq 'C1' -and $null -eq $om['P1'].Icon)

# lnk: content must NOT be rolled back from the copy, only the icon is restored
Set-Content -LiteralPath $f1 -Value 'CHANGED_LNK_CONTENT'; Set-Content -LiteralPath $f1b -Value 'CHANGED_NESTED'; Set-Content -LiteralPath $f2 -Value 'CHANGED2'
$script:linkCalls.Clear()
$u = Undo-All
Check 'Undo restored 3, no failures' ($u.Restored -eq 3 -and $u.Failed -eq 0)
Check 'lnk: only icon restored via Set-LinkIcon (path + index from stored Icon)' (@($script:linkCalls | ? { $_[0] -eq $f1 -and $_[1] -eq 'C:\orig\one.exe' -and $_[2] -eq 3 }).Count -eq 1 -and @($script:linkCalls | ? { $_[0] -eq $f1b -and $_[1] -eq '%SystemRoot%\system32\shell32.dll' -and $_[2] -eq 7 }).Count -eq 1)
Check 'lnk file content not overwritten from copy' ((Get-Content -LiteralPath $f1) -eq 'CHANGED_LNK_CONTENT')
Check '.ico copied back' ((Get-Content -LiteralPath $f2) -eq 'ORIGINAL2')
Check 'copies removed + index removed' (-not (Test-Path -LiteralPath $script:SI_BackupFile) -and -not (Get-ChildItem -LiteralPath $script:SI_BackupDir -File -ErrorAction SilentlyContinue))
$u2 = Undo-All
Check 'Undo with no backup is harmless' ($u2.Nothing)

# old v2 entry for an existing lnk: icon is read from the Copy .lnk
$m = @{}; Backup-File $m $f1 'tmp'
$cp = $m[$f1].Copy; Set-Content -LiteralPath $cp -Value 'ICON=C:\old\v2.exe,5'
Save-Backup @{ $f1 = [pscustomobject]@{ Copy = $cp; Icon = $null } }
$script:linkCalls.Clear(); $u = Undo-All
Check 'v2 entry: icon taken from copy .lnk' ($u.Restored -eq 1 -and $script:linkCalls.Count -eq 1 -and $script:linkCalls[0][1] -eq 'C:\old\v2.exe' -and $script:linkCalls[0][2] -eq 5)

# deleted shortcut is never resurrected
$m = @{}; Backup-File $m $f1 'C:\a.exe,0'; Remove-Item -LiteralPath $f1 -Force
$script:linkCalls.Clear(); $u = Undo-All
Check 'deleted lnk not resurrected' (-not (Test-Path -LiteralPath $f1) -and $script:linkCalls.Count -eq 0 -and $u.Restored -eq 0 -and $u.Failed -eq 0)
Check 'deleted lnk: entry + copy dropped' (-not (Test-Path -LiteralPath $script:SI_BackupFile) -and -not (Get-ChildItem -LiteralPath $script:SI_BackupDir -File -ErrorAction SilentlyContinue))

# --- validation of backup entries ---
$outside = Join-Path $tmp 'outside'; New-Item -ItemType Directory -Path $outside | Out-Null
$evilCopy = Join-Path $outside 'evil_copy.lnk'; Set-Content -LiteralPath $evilCopy -Value 'ICON=X'
$goodLnk = Join-Path $lnkDir 'good.lnk'; Set-Content -LiteralPath $goodLnk -Value 'GOOD'
$bd = $script:SI_BackupDir; if (-not (Test-Path -LiteralPath $bd)) { New-Item -ItemType Directory -Path $bd | Out-Null }
$okCopy = Join-Path $bd 'aaaa_good.lnk'; Set-Content -LiteralPath $okCopy -Value 'ICON=C:\z.exe,0'
Check 'valid lnk entry accepted' ($null -eq (Test-BackupEntry $goodLnk $okCopy))
Check 'valid taskbar lnk accepted (non-recursive root)' ($null -eq (Test-BackupEntry (Join-Path $tbDir 't.lnk') $okCopy))
Check 'reject: Copy outside BackupDir' ($null -ne (Test-BackupEntry $goodLnk $evilCopy))
Check 'reject: Copy with .. traversal out of BackupDir' ($null -ne (Test-BackupEntry $goodLnk (Join-Path $bd '../../outside/evil_copy.lnk')))
Check 'reject: Copy = BackupDir sibling with same prefix' ($null -ne (Test-BackupEntry $goodLnk ($bd + '_evil/x.lnk')))
Check 'reject: Copy = index.json' ($null -ne (Test-BackupEntry $goodLnk $script:SI_BackupFile))
Check 'reject: lnk outside known folders' ($null -ne (Test-BackupEntry (Join-Path $outside 'x.lnk') $okCopy))
Check 'reject: lnk with .. escaping known folder' ($null -ne (Test-BackupEntry (Join-Path $lnkDir '../../outside/x.lnk') $okCopy))
Check 'reject: lnk deeper than non-recursive taskbar root' ($null -ne (Test-BackupEntry (Join-Path $tbDir 'sub/t.lnk') $okCopy))
Check 'reject: .exe path' ($null -ne (Test-BackupEntry (Join-Path $lnkDir 'x.exe') $okCopy))
Check 'reject: .ico outside LOCALAPPDATA' ($null -ne (Test-BackupEntry (Join-Path $outside 'x.ico') $okCopy))
Check 'accept: .ico in LOCALAPPDATA' ($null -eq (Test-BackupEntry (Join-Path $la 'App/x.ico') $okCopy))
# Undo-All with malicious entries does nothing to them
Set-Content -LiteralPath $f1 -Value 'F1'; $victim = Join-Path $outside 'victim.ico'; Set-Content -LiteralPath $victim -Value 'VICTIM'
$script:linkCalls.Clear()
$mal = @{}
$mal[$goodLnk] = [pscustomobject]@{ Copy = $evilCopy; Icon = $null }                       # Copy outside
$mal[(Join-Path $outside 'x.lnk')] = [pscustomobject]@{ Copy = $okCopy; Icon = 'C:\a.exe,0' }   # Path outside
$mal[$victim] = [pscustomobject]@{ Copy = $okCopy; Icon = $null }                          # .ico outside LOCALAPPDATA
Save-Backup $mal
$u = Undo-All
Check 'malicious entries: nothing restored/touched' ($u.Restored -eq 0 -and $u.Failed -eq 0 -and $u.Skipped -eq 3 -and $script:linkCalls.Count -eq 0 -and (Get-Content -LiteralPath $victim) -eq 'VICTIM' -and (Test-Path -LiteralPath $evilCopy) -and (Test-Path -LiteralPath $okCopy))
Check 'malicious entries dropped from index' (-not (Test-Path -LiteralPath $script:SI_BackupFile))
# a failing restore is reported as Failed
function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) throw 'boom' }
$mf = @{}; $mf[$goodLnk] = [pscustomobject]@{ Copy = $okCopy; Icon = 'C:\a.exe,0' }; Save-Backup $mf
$u = Undo-All
Check 'restore failure -> Failed=1, entry + copy kept' ($u.Failed -eq 1 -and (Test-Path -LiteralPath $script:SI_BackupFile) -and (Test-Path -LiteralPath $okCopy))
function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) return 'mock' }

# =====================================================================
# --- Multi-pack: on-demand download, only for the applied pack; groups ---
# =====================================================================
function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls.Add(@($Path, $Ico, $Index)); return 'mock' }
function New-Lnk($dir, $name, $icon) { $p = Join-Path $dir "$name.lnk"; Set-Content -LiteralPath $p -Value "ICON=$icon"; return $p }
$azure = @(Get-Packs | ? Id -eq 'azure')[0]
$lTg = New-Lnk $lnkDir 'Telegram' 'C:\Apps\tg.exe,0'
$lSteam = New-Lnk $lnkDir 'Steam' 'C:\Steam\steam.exe,0'
$lPs = New-Lnk $tbDir 'Adobe Photoshop' 'C:\Adobe\ps.exe,0'
$lOther = New-Lnk $lnkDir 'Something Else' 'C:\x.exe,0'
$scs = @(foreach ($f in @($lTg, $lSteam, $lPs, $lOther)) { [pscustomobject]@{ Name = [IO.Path]::GetFileNameWithoutExtension($f); Path = $f; Location = 'start'; Target = ''; Args = ''; Icon = ((Get-Content -LiteralPath $f -TotalCount 1) -replace '^ICON=', '') } })
$azItems = @(Get-Matches -Pack $azure -Shortcuts $scs)
Check 'Get-Matches works before the pack is downloaded: 3 matches carry Group (apps/games/creative)' ($azItems.Count -eq 3 -and (($azItems | ? IconId -eq 'steam').Group -eq 'games') -and (($azItems | ? IconId -eq 'photoshop').Group -eq 'creative') -and (($azItems | ? IconId -eq 'telegram').Group -eq 'apps') -and -not (Test-Path -LiteralPath $azItems[0].IcoPath))
$script:webLog.Clear(); $script:linkCalls.Clear(); $logLines.Clear()
Set-EngineLogHandler { param($m) [void]$script:logLines.Add([string]$m) }
$ar = Apply-Pack -Pack $azure -Items $azItems
Set-EngineLogHandler $null
Check 'Apply azure: downloaded exactly the azure icons (8 x (ico+png) = 16 files); tiles are NOT fetched by Apply-Pack' ((FileReqs).Count -eq 16 -and (FileReqs 'azure').Count -eq 16 -and (FileReqs | Where-Object { $_ -match '/tiles' }).Count -eq 0)
Check 'Apply azure: nothing requested from shadow / white / black' ((FileReqs 'shadow').Count -eq 0 -and (FileReqs 'white').Count -eq 0 -and (FileReqs 'black').Count -eq 0)
Check 'Apply azure: progress lines "Скачиваю Azure: i/16 (x.y МБ)" up to 16/16' ($logLines -contains 'Скачиваю Azure: 16/16 (0.0 МБ)' -and @($logLines | Where-Object { $_ -match '^Скачиваю Azure: \d+/16 \(\d+\.\d МБ\)$' }).Count -ge 2)
Check 'Apply azure: 3 changed, 0 failed, Set-LinkIcon got applied\azure\<id>.<sha8>.ico copies that exist now' ($ar.Changed -eq 3 -and $ar.Failed -eq 0 -and $script:linkCalls.Count -eq 3 -and @($script:linkCalls | Where-Object { $_[1] -like '*applied*azure*.????????.ico' -and (Test-Path -LiteralPath $_[1]) }).Count -eq 3)
$all4 = @(Get-Packs)
Check 'After apply: azure ready; shadow ready; white + black still not downloaded (no icon files)' (($all4 | ? Id -eq 'azure').Ready -and ($all4 | ? Id -eq 'shadow').Ready -and ($all4 | ? Id -eq 'white').State -eq 'none' -and ($all4 | ? Id -eq 'black').State -eq 'none' -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'white/icons')) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'black/tiles')))
Check 'State: Applied = azure' ((Read-State)['Applied'].PackId -eq 'azure')
# ready pack applies with no network at all
$script:webOffline = $true; $script:webLog.Clear(); $script:linkCalls.Clear()
$azItems = @(Get-Matches -Pack @(Get-Packs | ? Id -eq 'azure')[0] -Shortcuts $scs)
$ar2 = Apply-Pack -Pack @(Get-Packs | ? Id -eq 'azure')[0] -Items $azItems
Check 'Ready pack applied offline: no file requests (only the failed index.json refresh), falls back to the saved pack' ((FileReqs).Count -eq 0 -and @($script:webLog | ? { $_ -notmatch 'index\.json' }).Count -eq 0 -and $ar2.Changed -eq 3)
# a pack that is not downloaded cannot be applied offline: error, nothing touched
$script:linkCalls.Clear()
$white = @(Get-Packs | ? Id -eq 'white')[0]
$wItems = @(Get-Matches -Pack $white -Shortcuts $scs)
$thr = $false; try { Apply-Pack -Pack $white -Items $wItems | Out-Null } catch { $thr = $true }
Check 'Not downloaded pack + offline: Apply throws, no shortcut touched, still not downloaded' ($thr -and $script:linkCalls.Count -eq 0 -and (@(Get-Packs | ? Id -eq 'white')[0]).State -eq 'none')
$script:webOffline = $false
# the server updates azure: only pack.json is fetched by Update-Packs; the pack becomes 'stale'
$mp = Join-Path $fx 'packs/azure/pack.json'
$mj = Get-Content -LiteralPath $mp -Raw -Encoding UTF8 | ConvertFrom-Json
$newB = FxBytes 'ICO|azure|telegram|NEW'
[IO.File]::WriteAllBytes((Join-Path $fx 'packs/azure/icons/telegram.ico'), $newB)
($mj.icons | ? id -eq 'telegram').ico_sha256 = Get-BytesSha256 $newB
$mj.version = '1.1.0'
[IO.File]::WriteAllText($mp, (ConvertTo-Json -InputObject $mj -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
$script:fxEntries['azure']['manifest_sha256'] = Get-FileSha256 $mp; $script:fxEntries['azure']['version'] = '1.1.0'
Publish-Fx
$script:webLog.Clear()
$ur = Update-Packs -BaseUrl $base
Check 'Server updated azure: Update-Packs downloads only the new pack.json (1 file), no icons' ($ur.Ok -and $ur.Downloaded -eq 1 -and ($ur.Updated -contains 'azure') -and (FileReqs).Count -eq 0)
$az2 = @(Get-Packs | ? Id -eq 'azure')[0]
Check 'azure is now stale (files present, new pack.json not verified yet), version 1.1.0' ($az2.State -eq 'stale' -and -not $az2.Ready -and $az2.Version -eq '1.1.0')
$script:webOffline = $true; $script:webLog.Clear(); $script:linkCalls.Clear()
$ar3 = Apply-Pack -Pack $az2 -Items @(Get-Matches -Pack $az2 -Shortcuts $scs)
Check 'Stale pack offline: applies from the saved files (no exception)' ($ar3.Changed -eq 3 -and $ar3.Failed -eq 0)
$script:webOffline = $false; $script:webLog.Clear()
$ar4 = Apply-Pack -Pack $az2 -Items @(Get-Matches -Pack $az2 -Shortcuts $scs)
Check 'Stale pack online: exactly the 1 changed file is downloaded, pack becomes ready' ((FileReqs).Count -eq 1 -and @(FileReqs)[0] -like '*azure/icons/telegram.ico*' -and (@(Get-Packs | ? Id -eq 'azure')[0]).Ready)
$u = Undo-All
Check 'cleanup: Undo-All restores the 3 shortcuts (+1 leftover entry of an earlier test)' ($u.Restored -eq 4 -and $u.Failed -eq 0 -and @($script:linkCalls | ? { $_[0] -in @($lTg, $lSteam, $lPs) }).Count -ge 3)
foreach ($f in @($lTg, $lSteam, $lPs, $lOther)) { Remove-Item -LiteralPath $f -Force }

# --- groups: order and normalisation ---
Check 'Get-GroupKey: trim/lowercase; junk -> empty' ((Get-GroupKey ' Apps ') -eq 'apps' -and (Get-GroupKey '../x') -eq '' -and (Get-GroupKey $null) -eq '')
$gm = @(Get-MatchGroups @(
    [pscustomobject]@{ Name = 'Zeta'; Group = 'games' }, [pscustomobject]@{ Name = 'Beta'; Group = 'apps' }, [pscustomobject]@{ Name = 'NoGroup'; Group = '' },
    [pscustomobject]@{ Name = 'Cr'; Group = 'creative' }, [pscustomobject]@{ Name = 'Odd'; Group = 'Zzz' }, [pscustomobject]@{ Name = 'Sys'; Group = 'system' },
    [pscustomobject]@{ Name = 'Work'; Group = 'work' }, [pscustomobject]@{ Name = 'Alpha'; Group = 'apps' }
  ) @([pscustomobject]@{ Name = ''; TileId = 'tile.id'; Group = 'apps' }, [pscustomobject]@{ Name = 'Alpha'; TileId = 'x'; Group = 'apps' }))
Check 'Get-MatchGroups: order apps, games, system, work, creative, unknown, no group' ((@($gm | ForEach-Object { $_.Group }) -join ',') -eq 'apps,games,system,work,creative,zzz,')
Check 'Get-MatchGroups: counts and rows sorted by title (link before tile for equal titles, tile without name uses TileId)' ($gm[0].Count -eq 4 -and ((@($gm[0].Rows | ForEach-Object { $_.Kind + ':' + $_.Title }) -join ',') -eq 'link:Alpha,tile:Alpha,link:Beta,tile:tile.id'))
Check 'Get-MatchGroups: nothing -> empty' (@(Get-MatchGroups @() @()).Count -eq 0)

# --- Test-IcoSwapPath ---
$ap = Join-Path $la 'Vendor/App'; New-Item -ItemType Directory -Path $ap -Force | Out-Null
$ico = Join-Path $ap 'a.ico'; Set-Content -LiteralPath $ico -Value 'x'
Check 'IcoSwap: normal file under LOCALAPPDATA' (Test-IcoSwapPath $ico)
Check 'IcoSwap: not .ico' (-not (Test-IcoSwapPath (Join-Path $ap 'a.png')))
Check 'IcoSwap: .. traversal out of LOCALAPPDATA' (-not (Test-IcoSwapPath (Join-Path $la 'Vendor/../../outside/a.ico')))
Check 'IcoSwap: .. that stays inside is accepted after GetFullPath' (Test-IcoSwapPath (Join-Path $la 'Vendor/App/../App/a.ico'))
$low = Join-Path $tmp 'AppData/LocalLow'; New-Item -ItemType Directory -Path $low -Force | Out-Null; Set-Content -LiteralPath (Join-Path $low 'a.ico') -Value 'x'
Check 'IcoSwap: LocalLow rejected' (-not (Test-IcoSwapPath (Join-Path $low 'a.ico')))
$lowPrefix = $la + 'Low'; New-Item -ItemType Directory -Path $lowPrefix -Force | Out-Null; Set-Content -LiteralPath (Join-Path $lowPrefix 'a.ico') -Value 'x'
Check 'IcoSwap: sibling with same prefix rejected' (-not (Test-IcoSwapPath (Join-Path $lowPrefix 'a.ico')))
Check 'IcoSwap: LOCALAPPDATA itself / own data dir rejected' (-not (Test-IcoSwapPath $la) -and -not (Test-IcoSwapPath (Join-Path $script:SI_Home 'packs/x/a.ico')))
Check 'IcoSwap: outside path rejected' (-not (Test-IcoSwapPath (Join-Path $outside 'a.ico')))
if (-not $IsWindows -and $IsWindows -ne $null) {
    $real = Join-Path $tmp 'realdir'; New-Item -ItemType Directory -Path $real | Out-Null; Set-Content -LiteralPath (Join-Path $real 'b.ico') -Value 'x'
    New-Item -ItemType SymbolicLink -Path (Join-Path $la 'linkdir') -Target $real | Out-Null
    Check 'IcoSwap: file behind a symlinked parent dir rejected' (-not (Test-IcoSwapPath (Join-Path $la 'linkdir/b.ico')))
    New-Item -ItemType SymbolicLink -Path (Join-Path $ap 'link.ico') -Target (Join-Path $real 'b.ico') | Out-Null
    Check 'IcoSwap: symlinked file rejected' (-not (Test-IcoSwapPath (Join-Path $ap 'link.ico')))
    $m3 = @{ (Join-Path $la 'linkdir/b.ico') = [pscustomobject]@{ Copy = $okCopy; Icon = $null } }; Save-Backup $m3
    $u = Undo-All
    Check 'Undo: .ico behind reparse point is rejected, victim untouched' ($u.Skipped -eq 1 -and (Get-Content -LiteralPath (Join-Path $real 'b.ico')) -eq 'x')
}

# --- elevation guard ---
function Get-CurrentUserSid { 'S-1-5-21-1' }
function Get-ExplorerOwnerSid { 'S-1-5-21-1' }
$script:fakeAdmin = $false
Check 'Elevation: normal user - no check' ($null -eq (Get-ElevationProblem))
$script:fakeAdmin = $true
Check 'Elevation: same SID - allowed' ($null -eq (Get-ElevationProblem))
function Get-ExplorerOwnerSid { 'S-1-5-21-2' }
Check 'Elevation: different admin account - refused' (-not [string]::IsNullOrEmpty((Get-ElevationProblem)))
$thr = $false; try { Undo-All | Out-Null } catch { $thr = $true }
Check 'Undo-All throws when elevation unsafe' $thr
function Get-ExplorerOwnerSid { $null }
Check 'Elevation: owner unknown - refused' (-not [string]::IsNullOrEmpty((Get-ElevationProblem)))
$script:fakeAdmin = $false
# GLYPHIX_HOME ignored when elevated (re-load Engine in a child process with $SI_IsAdmin pre-set to true)
$eng = (Get-Content -LiteralPath /home/claude-chat/sandbox/c109/work/repo/app/Engine.ps1 -Raw -Encoding UTF8)
$eng2 = $eng.Replace('$script:SI_IsAdmin = $null', '$script:SI_IsAdmin = $true')
Check 'test harness: Engine copy patched' ($eng2 -ne $eng)
$engPath = Join-Path $tmp 'EngineAdmin.ps1'; [IO.File]::WriteAllText($engPath, $eng2)
$pw = (Get-Process -Id $PID).Path
$env:GLYPHIX_HOME = '/should/be/ignored'
$homeAdmin = & $pw -NoProfile -Command ". '$engPath'; `$script:SI_Home"
$env:GLYPHIX_HOME = Join-Path $tmp 'Тест папка'
Check 'Elevated: GLYPHIX_HOME ignored (uses LOCALAPPDATA)' ($homeAdmin -eq (Join-Path $la 'Glyphix'))
Check 'Elevated: not the env path' ($homeAdmin -ne '/should/be/ignored')

# --- Restart-Explorer: never start explorer elevated ---
$env:SystemRoot = '/win'
$script:started = New-Object System.Collections.ArrayList
function Start-Process { param($FilePath, $ArgumentList, $WindowStyle, $Wait, $WorkingDirectory) [void]$script:started.Add(@($FilePath, ($ArgumentList -join ' '), $WindowStyle)) }
function Start-Sleep { param($Milliseconds, $Seconds) }
function Get-SessionExplorer { @() }
$script:fakeAdmin = $true; $script:started.Clear()
Restart-Explorer $false
Check 'Restart-Explorer elevated: runas /trustlevel:0x20000, hidden' ($script:started.Count -eq 1 -and $script:started[0][0] -like '*runas.exe' -and $script:started[0][1] -like '*/trustlevel:0x20000*explorer.exe*' -and "$($script:started[0][2])" -eq 'Hidden')
$script:fakeAdmin = $false; $script:started.Clear()
Restart-Explorer $false
Check 'Restart-Explorer normal: plain explorer.exe' ($script:started.Count -eq 1 -and $script:started[0][0] -eq 'explorer.exe')
Remove-Item function:Start-Process, function:Start-Sleep

# --- Remove-Legacy (non-Windows: no-throw) ---
$rl = Remove-Legacy
Check 'Remove-Legacy runs' ($true)
$vb = Join-Path $env:GLYPHIX_HOME 'run-hidden.vbs'; Set-Content -LiteralPath $vb 'x'
$rl = @(Remove-Legacy)
Check 'Remove-Legacy deletes run-hidden.vbs' (-not (Test-Path -LiteralPath $vb))
$oldVb = Join-Path $script:SI_OldHome 'run-hidden.vbs'; New-Item -ItemType Directory -Path $script:SI_OldHome -Force | Out-Null; Set-Content -LiteralPath $oldVb 'x'
$rl = @(Remove-Legacy)
Check 'Remove-Legacy also deletes %LOCALAPPDATA%\ShadowIcons\run-hidden.vbs' (-not (Test-Path -LiteralPath $oldVb) -and ($rl -contains $oldVb))
Remove-Item -LiteralPath $script:SI_OldHome -Recurse -Force

# --- SafeRel ---
Check 'SafeRel rejects ..' (-not (Test-SafeRel 'icons/../../x.ico' @('.ico')))
Check 'SafeRel rejects exe' (-not (Test-SafeRel 'icons/x.exe' @('.ico','.png')))
Check 'SafeRel rejects abs' (-not (Test-SafeRel '/etc/x.ico' @('.ico')))
Check 'SafeRel accepts' (Test-SafeRel 'icons/telegram.ico' @('.ico'))
foreach ($rn in @('con', 'CON', 'prn', 'aux', 'nul', 'com1', 'COM9', 'lpt1', 'LPT9', 'con.ico', 'NUL.png', 'aux.tar.ico', 'lpt3.x.ico')) {
    Check "SafeRel rejects reserved name $rn" (-not (Test-SafeRel ("icons/$rn" + $(if ($rn -match '\.') { '' } else { '.ico' })) @('.ico', '.png')))
    Check "SafeRel rejects reserved dir $rn" (-not (Test-SafeRel "$rn/a.ico" @('.ico')))
}
Check 'SafeRel accepts com10 / console / auxiliary / lpt0' ((Test-SafeRel 'icons/com10.ico' @('.ico')) -and (Test-SafeRel 'icons/console.ico' @('.ico')) -and (Test-SafeRel 'icons/auxiliary.ico' @('.ico')) -and (Test-SafeRel 'icons/lpt0.ico' @('.ico')))
Check 'SafeRel rejects trailing dot' (-not (Test-SafeRel 'icons/a.' $null))

# =====================================================================
# --- Плитки Start11 ---
# =====================================================================
# файлы плиток скачались и читаются из pack.json
$pk = @(Get-Packs | ? Id -eq 'shadow')[0]
Check 'Install-Pack downloaded tiles + tiles_noname (15 + 15)' ((@(Get-ChildItem -LiteralPath (Join-Path $pk.Dir 'tiles') -Filter *.png).Count -eq 15) -and (@(Get-ChildItem -LiteralPath (Join-Path $pk.Dir 'tiles_noname') -Filter *.png).Count -eq 15))
Check 'Get-Packs: every icon has TilePath and TileNoNamePath' (@($pk.Icons | ? { $_.TilePath -and $_.TileNoNamePath }).Count -eq 15)

# --- мок реестра (HKCU\Software\Stardock\Start8\Start8.ini) ---
$script:fakeReg = @{}
function RegPut { param([string]$Sub, [string]$Name, $Data) $k = $Sub.ToLowerInvariant(); if (-not $script:fakeReg.ContainsKey($k)) { $script:fakeReg[$k] = @{} }; $script:fakeReg[$k][$Name] = $Data }
function Test-S11Key { param([string]$Sub) $s = $Sub.ToLowerInvariant(); foreach ($k in @($script:fakeReg.Keys)) { if ($k -eq $s -or $k.StartsWith($s + '\')) { return $true } }; return $false }
function Get-S11Value { param([string]$Sub, [string]$Name)
    $k = $Sub.ToLowerInvariant()
    if (-not $script:fakeReg.ContainsKey($k) -or -not $script:fakeReg[$k].ContainsKey($Name)) { return $null }
    $v = $script:fakeReg[$k][$Name]
    if ($v -isnot [string]) { throw "значение '$Name' в реестре не REG_SZ" }
    return $v
}
$script:fakeKinds = @{}      # 'sub|имя' -> вид значения, если не String
function KindKey($Sub, $Name) { return ($Sub.ToLowerInvariant() + '|' + $Name) }
function Get-S11Kind { param([string]$Sub, [string]$Name)
    $k = $Sub.ToLowerInvariant()
    if (-not $script:fakeReg.ContainsKey($k) -or -not $script:fakeReg[$k].ContainsKey($Name)) { return $null }
    $kk = KindKey $Sub $Name
    if ($script:fakeKinds.ContainsKey($kk)) { return $script:fakeKinds[$kk] }
    if ($script:fakeReg[$k][$Name] -is [string]) { return 'String' }
    return 'DWord'
}
function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') RegPut $Sub $Name $Data; $script:fakeKinds[(KindKey $Sub $Name)] = $Kind }
function Remove-S11Value { param([string]$Sub, [string]$Name) $k = $Sub.ToLowerInvariant(); if ($script:fakeReg.ContainsKey($k)) { $script:fakeReg[$k].Remove($Name) } }
function Get-S11ValueNames { param([string]$Sub)       # только значения этого подключа, без вложенных
    $k = $Sub.ToLowerInvariant()
    if (-not $script:fakeReg.ContainsKey($k)) { return @() }
    return @($script:fakeReg[$k].Keys | ForEach-Object { [string]$_ })
}
$root = $script:SI_S11Root; $ct = $script:SI_S11Tiles
$script:fakeS11Dirs = @(); $script:fakeUninstall = @('Stardock Start11')      # by default Start11 counts as installed (uninstall entry)
function Get-Start11InstallDirs { return @($script:fakeS11Dirs) }
function Get-UninstallDisplayNames { return @($script:fakeUninstall) }
$script:fakeAppx = @()
function Get-Start11AppxNames { return @($script:fakeAppx) }
$mockS11 = @{}; foreach ($mn in @('Test-S11Key', 'Get-S11Value', 'Get-S11Kind', 'Set-S11Value', 'Remove-S11Value', 'Get-S11ValueNames', 'Get-Start11InstallDirs', 'Get-UninstallDisplayNames', 'Get-Start11AppxNames')) { $mockS11[$mn] = (Get-Item "function:$mn").ScriptBlock }      # the registry mock, restored by the 2.6.0 section
Check 'Constants: tiles key = Start8.ini\Start8\CustomTiles' ($ct -eq 'Software\Stardock\Start8\Start8.ini\Start8\CustomTiles')
Check 'Test-Start11: no key -> false' (-not (Test-Start11))
RegPut ($root + '\Start8') 'Style' 'x'
Check 'Test-Start11: key exists -> true' (Test-Start11)
$script:fakeReg = @{}
Check 'Test-Start11: empty registry -> false' (-not (Test-Start11))
# 2.4.1: registry key alone is not enough - Start11 itself must be installed (exe in Program Files\Stardock\Start11 or an uninstall entry)
RegPut ($root + '\Start8') 'Style' 'x'
$pfDir = Join-Path $tmp 'pf_s11'; $s11Inst = Join-Path $pfDir 'Stardock/Start11'
$script:fakeS11Dirs = @($s11Inst); $script:fakeUninstall = @('Notepad++', 'Git')
Check 'Test-Start11: registry key only (leftover after uninstall), no exe, no uninstall entry -> false' (-not (Test-Start11Installed) -and -not (Test-Start11))
New-Item -ItemType Directory -Path $s11Inst -Force | Out-Null
Check 'Test-Start11: registry key + empty Start11 folder -> still false' (-not (Test-Start11))
[IO.File]::WriteAllBytes((Join-Path $s11Inst 'Start11Config.exe'), [byte[]](0))
Check 'Test-Start11: registry key + Start11*.exe in the Stardock\Start11 folder -> true' ((Test-Start11Installed) -and (Test-Start11))
$script:fakeReg = @{}
Check 'Test-Start11: exe present but no registry key -> false' (-not (Test-Start11) -and (Test-Start11Installed))
RegPut ($root + '\Start8') 'Style' 'x'
Remove-Item -LiteralPath $pfDir -Recurse -Force
$script:fakeUninstall = @('Git', 'Stardock Start11')
Check 'Test-Start11: registry key + uninstall entry "Start11" (no exe) -> true' (Test-Start11)
$script:fakeUninstall = @('Start11 Beta')
Check 'Test-Start11: DisplayName containing Start11 -> true' (Test-Start11)
$script:fakeUninstall = @('Stardock Start10', 'Fences')
Check 'Test-Start11: other Stardock products only -> false (no tile writes)' (-not (Test-Start11))
$script:fakeAppx = @('Stardock.Start11')
Check 'Test-Start11: Store (AppX) Start11 package, no exe / no uninstall entry -> true' ((Test-Start11Installed) -and (Test-Start11))
$script:fakeReg = @{}
Check 'Test-Start11: AppX package but no registry key -> false' (-not (Test-Start11))
RegPut ($root + '\Start8') 'Style' 'x'
$script:fakeAppx = @('Microsoft.WindowsCalculator')
Check 'Test-Start11: unrelated AppX packages -> false' (-not (Test-Start11))
$script:fakeAppx = @()
$script:r11 = Apply-Start11Tiles -Pack ([pscustomobject]@{ Id = 'x'; Name = 'X'; Version = '1'; Icons = @() })
Check 'Apply-Start11Tiles with registry leftovers only: no writes, zero changes' ($script:r11.Changed -eq 0 -and $script:r11.Same -eq 0 -and (Get-S11ValueNames $ct).Count -eq 0)
$script:fakeUninstall = @('Stardock Start11')
$script:fakeReg = @{}

# --- id плитки из AppID: '\' -> '_', AUMID без изменений ---
function Get-StartApps {
    @(
      [pscustomobject]@{ Name = 'Discord'; AppID = 'com.squirrel.Discord.Discord' }
      [pscustomobject]@{ Name = 'Telegram'; AppID = 'Telegram.TelegramDesktop' }
      [pscustomobject]@{ Name = 'Google Chrome'; AppID = 'Chrome' }
      [pscustomobject]@{ Name = 'Gemini'; AppID = 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn' }
      [pscustomobject]@{ Name = 'Мой ИИ'; AppID = 'Chrome._crx_zzzzzzzz' }
      [pscustomobject]@{ Name = 'AniLibrix'; AppID = 'com.anilibria.anilibrix' }
      [pscustomobject]@{ Name = 'Калькулятор'; AppID = 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App' }
      [pscustomobject]@{ Name = 'Проводник'; AppID = 'Microsoft.Windows.Explorer' }
      [pscustomobject]@{ Name = 'Яндекс Музыка'; AppID = 'A025C540.Yandex.Music_vfvw9svesycw6!App' }
      [pscustomobject]@{ Name = 'PulseSync'; AppID = 'C:\Users\FIKS\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu\PulseSync.lnk' }
      [pscustomobject]@{ Name = 'spacedesk Console'; AppID = '{6D809377-6AF0-444B-8957-A3773F02200E}\datronicsoft\spacedesk\spacedeskConsole.exe' }
      [pscustomobject]@{ Name = 'EdrawMind'; AppID = "D:\Hub's\Free Apps\Wondershare\EdrawMind\EdrawMind.exe" }
      [pscustomobject]@{ Name = 'OBS Studio'; AppID = '{6D809377-6AF0-444B-8957-A3773F02200E}\obs-studio\bin\64bit\obs64.exe' }
      [pscustomobject]@{ Name = 'Spotify'; AppID = 'C:\Users\FIKS\AppData\Roaming\Spotify\Spotify.exe' }
      [pscustomobject]@{ Name = 'Microsoft Store'; AppID = 'Microsoft.WindowsStore_8wekyb3d8bbwe!App' }
      [pscustomobject]@{ Name = 'Uninstall Telegram'; AppID = 'C:\Telegram\unins000.exe' }
    )
}
RegPut ($ct) 'ru.yandex.desktop.music' 'D:\Hub''s\Y2.png'
RegPut ($ct) 'pulsesync.app' 'D:\Hub''s\PS.png'
RegPut ($ct) 'Telegram.TelegramDesktop' 'D:\old\tg.png'
RegPut ($ct) 'com.google.gemini.windows' 'D:\old\gem.png'
RegPut ($root + '\Start8\CustomTilesText') 'Taskmgr.exe' 'Taskman'
RegPut ($root + '\Start8\CustomTilesText') 'Telegram.TelegramDesktop' 'TG text'
RegPut ($root + '\Start8') 'Style' 'x'
RegPut ($root + '\Start8\CustomTilesPainting') 'Paint.Only' 'P'
RegPut ($root + '\Start8\CustomText') 'Text.Only' 'T'
RegPut ($root + '\Start8\CustomTilesIcon') 'Icon.Only' 'I'
RegPut ($root + '\Start8\Other\CustomTiles') 'Deep.Only' 'D'              # чужие подключи не читаем
RegPut ($root + '\Start8\Panel') 'Panel.Setting' 'S'
$cands = @(Get-Start11Candidates)
function C($id) { $cands | ? Id -ceq $id | Select-Object -First 1 }
Check 'Candidates: AppID backslashes -> underscores (path ids)' ((C "D:_Hub's_Free Apps_Wondershare_EdrawMind_EdrawMind.exe") -and (C '{6D809377-6AF0-444B-8957-A3773F02200E}_datronicsoft_spacedesk_spacedeskConsole.exe') -and (C 'C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk'))
Check 'Candidates: AUMID kept as is' ((C 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App') -and (C 'A025C540.Yandex.Music_vfvw9svesycw6!App'))
Check 'Candidates: no backslash in any id' (-not (@($cands | ? { $_.Id.Contains('\') })))
Check 'Candidates: Start app keeps Name' ((C 'com.squirrel.Discord.Discord').Name -eq 'Discord')
Check 'Candidates: registry-only names added (CustomTiles + CustomTilesText)' ((C 'ru.yandex.desktop.music') -and (C 'pulsesync.app') -and (C 'Taskmgr.exe') -and (C 'com.google.gemini.windows'))
Check 'Candidates: id in both sources appears once' (@($cands | ? Id -eq 'Telegram.TelegramDesktop').Count -eq 1 -and (C 'Telegram.TelegramDesktop').Name -eq 'Telegram')
Check 'Candidates: only CustomTiles*/CustomText subkeys are read (Painting, Text, Icon yes; Style, Panel, nested Other no)' ((C 'Paint.Only') -and (C 'Text.Only') -and (C 'Icon.Only') -and -not (C 'Style') -and -not (C 'Panel.Setting') -and -not (C 'Deep.Only'))
Check 'Candidates: 16 start apps + 7 reg-only names (union, no duplicates)' ($cands.Count -eq 23)

# --- сопоставление: по id (без имени) ---
$ix = New-TileIndex $pk
function TM($name, $id) { $r = Find-TileMatch $ix $name $id; if ($r) { $r.Icon.Id } else { $null } }
$idCases = @(
  @('com.squirrel.Discord.Discord', 'discord'), @('Telegram.TelegramDesktop', 'telegram'), @('Chrome', 'chrome'),
  @('Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn', $null), @('com.google.gemini.windows', 'gemini'), @('com.anilibria.anilibrix', 'anilibrix'),
  @('Microsoft.WindowsCalculator_8wekyb3d8bbwe!App', 'calculator'), @('Microsoft.Windows.Explorer', 'explorer'), @('Taskmgr.exe', 'taskmgr'),
  @('A025C540.Yandex.Music_vfvw9svesycw6!App', 'yandexmusic'), @('ru.yandex.desktop.music', 'yandexmusic'),
  @('C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk', 'pulsesync'),
  @('pulsesync.app', 'pulsesync'), @('{6D809377-6AF0-444B-8957-A3773F02200E}_datronicsoft_spacedesk_spacedeskConsole.exe', 'spacedesk'),
  @("D:_Hub's_Free Apps_Wondershare_EdrawMind_EdrawMind.exe", 'edrawmind'),
  @('{6D809377-6AF0-444B-8957-A3773F02200E}_obs-studio_bin_64bit_obs64.exe', $null), @('C:_Users_FIKS_AppData_Roaming_Spotify_Spotify.exe', $null),
  @('Microsoft.WindowsStore_8wekyb3d8bbwe!App', $null), @('C:_Telegram_unins000.exe', $null),
  @('C:_Users_x_AppData_Local_Discord_Update.exe', $null), @('C:_Games_Telegram Stuff_game.exe', $null)
)
foreach ($c in $idCases) {
    $got = TM '' $c[0]
    Check ("tile id only: $($c[0].Substring(0, [Math]::Min(60, $c[0].Length))) -> $(if ($c[1]) { $c[1] } else { 'none' })") ($got -eq $c[1])
}
# --- сопоставление: по имени Start-приложения ---
Check 'PWA Gemini matches by Start name' ((TM 'Gemini' 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn') -eq 'gemini')
Check 'PWA with unknown name: not Chrome' ($null -eq (TM 'Мой ИИ' 'Chrome._crx_zzzzzzzz'))
Check 'PWA id never matched as chrome even with chrome-ish id tokens' ($null -eq (TM '' 'Chrome._crx_chrome'))
Check 'Name wins: Калькулятор + AUMID' ((TM 'Калькулятор' 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App') -eq 'calculator')
Check 'Name: Яндекс Музыка + ru.yandex.desktop.music' ((TM 'Яндекс Музыка' 'ru.yandex.desktop.music') -eq 'yandexmusic')
Check 'Name: Google Chrome + id Chrome' ((TM 'Google Chrome' 'Chrome') -eq 'chrome')
Check 'Name: Uninstall Telegram -> none' ($null -eq (TM 'Uninstall Telegram' 'C:_Telegram_unins000.exe'))
Check 'Name prefix: Telegram Web (id unknown) -> telegram' ((Find-TileMatch $ix 'Telegram Web' 'C:_x_web.exe').Rule -eq 'prefix')
Check 'Squirrel Update.exe last segment ignored' ($null -eq (TM 'Мессенджер' 'C:_Users_x_AppData_Local_Discord_Update.exe'))
Check 'Get-TileIdInfo: PWA flagged' ((Get-TileIdInfo 'Chrome._crx_abc').Pwa)
# ведущие токены-издатели не участвуют в точном сравнении: только последние 2 токена (и имя пакета AUMID до '_' / '!')
Check 'Id tokens: Telegram.Foo.Bar.Baz (telegram is a leading token) -> none' ($null -eq (TM '' 'Telegram.Foo.Bar.Baz'))
Check 'Id tokens: Acme.Telegram.Foo.Bar -> none' ($null -eq (TM '' 'Acme.Telegram.Foo.Bar'))
Check 'Id tokens: Discord.Tool.Extra.Thing -> none' ($null -eq (TM '' 'Discord.Tool.Extra.Thing'))
Check 'Id tokens: AUMID Telegram.Foo.Bar_8wekyb3d8bbwe!App -> none' ($null -eq (TM '' 'Telegram.Foo.Bar_8wekyb3d8bbwe!App'))
Check 'Id tokens: AUMID Acme.Telegram_8wekyb3d8bbwe!App (last 2 tokens) -> telegram' ((TM '' 'Acme.Telegram_8wekyb3d8bbwe!App') -eq 'telegram')
Check 'Id tokens: last token still wins (Vendor.Product.Discord) -> discord' ((TM '' 'Vendor.Product.Discord') -eq 'discord')
$gk = @((Get-TileIdInfo 'aa.bb.cc.dd').Keys)
Check 'Get-TileIdInfo: keys only from the last 2 tokens' (($gk -contains 'ccdd') -and ($gk -contains 'dd') -and ($gk -contains 'cc') -and -not ($gk -contains 'aa') -and -not ($gk -contains 'bb') -and -not ($gk -contains 'bbccdd'))
Check 'Get-TileIdInfo: publisher word before last token not used (com.google.thing -> no google)' (-not (@((Get-TileIdInfo 'com.google.thing').Keys) -contains 'google'))
Check 'Gemini by name with the windows id' ((TM 'Gemini' 'com.google.gemini.windows') -eq 'gemini')

# --- 2.2.1: false matches from a real log (catalogue entries verbatim; the OLD variant still has the generic words, as packs already installed do) ---
function New-CatPack([bool]$old) {
    function E($id, $names, $exes) { [pscustomobject]@{ Id = $id; Name = $id; IcoPath = "$id.ico"; PngPath = $null; TilePath = "$id.png"; TileNoNamePath = $null; Group = 'apps'; Names = @($names); Exes = @($exes) } }
    $ic = @(
        (E 'telegram' @('telegram', 'telegramdesktop', 'ayugram', 'kotatogram') @('telegram', 'ayugram')),
        (E 'discord' @('discord', 'discordptb', 'discordcanary', 'vesktop') @('discord', 'vesktop')),
        (E 'signal' @('signal') @('signal')),
        (E 'vscode' $(if ($old) { @('visualstudiocode', 'vscode', 'code') } else { @('visualstudiocode', 'vscode') }) @('code')),
        (E 'msicenter' @('msicenter', 'dragoncenter', 'msi') @()),
        (E 'afterburner' @('msiafterburner', 'afterburner') @('msiafterburner')),
        (E 'rockstar' @('rockstargameslauncher', 'rockstargames') $(if ($old) { @('launcher') } else { @() })),
        (E 'uninstall' $(if ($old) { @('установкаиудалениепрограмм', 'удалениепрограмм', 'uninstall', 'addremoveprograms', 'programsandfeatures') } else { @('установкаиудалениепрограмм', 'удалениепрограмм', 'addremoveprograms', 'programsandfeatures') }) @()),
        (E 'roblox' @('roblox', 'robloxplayer', 'robloxstudio') @('robloxplayerbeta', 'robloxplayerlauncher', 'robloxstudiobeta')),
        (E 'worldoftanks' @('worldoftanks', 'миртанков', 'wargaminggamecenter', 'lestagamecenter', 'wgc') @('worldoftanks', 'wgc', 'lgc')),
        (E 'yandexmusic' @('яндексмузыка', 'yandexmusic', 'yandexмузыка', 'yandexdesktopmusic') @('яндексмузыка', 'yandexmusic')),
        (E 'obs' @('obsstudio', 'obs') @('obs64', 'obs32', 'obs')),
        (E 'chrome' @('googlechrome', 'chrome') @('chrome'))
    )
    return [pscustomobject]@{ Id = 'cat'; Icons = $ic }
}
$guid1 = '{7C5A3B2E-1111-4222-8333-444455556666}'; $guid2 = '{1AC14E77-1111-4222-8333-444455556666}'; $guid3 = '{6D809377-6AF0-444B-8957-A3773F02200E}'
foreach ($variant in @('old pack (generic words still in names/exes)', 'new pack')) {
    $ixc = New-TileIndex (New-CatPack ($variant -like 'old*'))
    $v = if ($variant -like 'old*') { 'old' } else { 'new' }
    function TMc($name, $id) { $r = Find-TileMatch $ixc $name $id; if ($r) { $r.Icon.Id } else { $null } }
    function SMc($name, $target) { $r = Find-IconMatch $ixc $name $target ''; if ($r) { $r.Icon.Id } else { $null } }
    # wrong before -> none now
    Check "[$v] SignalRgb shortcut -> none (was Signal)" ($null -eq (SMc 'SignalRgb' ''))
    Check "[$v] SignalRgb tile (name + id) -> none" ($null -eq (TMc 'SignalRgb' 'com.squirrel.VortxEngine.SignalRgbLauncher') -and $null -eq (TMc '' 'com.squirrel.VortxEngine.SignalRgbLauncher'))
    Check "[$v] SignalRgb.exe target -> none" ($null -eq (SMc 'RGB' 'C:\Apps\SignalRgb\SignalRgb.exe'))
    Check "[$v] K-Lite CodecTweakTool.exe -> none (was VS Code)" ($null -eq (TMc '' ($guid1 + '_K-Lite Codec Pack_Tools_CodecTweakTool.exe')) -and $null -eq (SMc 'Codec Tweak Tool' 'C:\K-Lite\Tools\CodecTweakTool.exe'))
    Check "[$v] msinfo32.exe -> none (was MSI Center)" ($null -eq (TMc '' ($guid2 + '_msinfo32.exe')) -and $null -eq (SMc 'System Information' 'C:\Windows\System32\msinfo32.exe') -and $null -eq (SMc 'msinfo32' ''))
    Check "[$v] GRYPHLINK Launcher.exe / any Launcher.exe -> none (was Rockstar Games)" ($null -eq (TMc '' ($guid3 + '_GRYPHLINK_Launcher.exe')) -and $null -eq (TMc '' 'C:_Games_Foo_Launcher.exe') -and $null -eq (SMc 'Foo' 'C:\Games\Foo\Launcher.exe'))
    Check "[$v] uninstaller tiles (Touch Portal, GRYPHLINK, Ubisoft Game Launcher) -> none (was Удаление программ)" ($null -eq (TMc '' 'D:_Touch Portal_uninstall.exe') -and $null -eq (TMc '' ($guid3 + '_GRYPHLINK_Uninstall.exe')) -and $null -eq (TMc '' 'D:_Ubisoft Game Launcher_Uninstall.exe') -and $null -eq (TMc 'Touch Portal' 'D:_Touch Portal_uninstall.exe'))
    Check "[$v] shortcuts named Uninstall / Uninstall.exe targets -> none" ($null -eq (SMc 'Uninstall' '') -and $null -eq (SMc 'Uninstall' 'D:\Touch Portal\uninstall.exe') -and $null -eq (SMc 'Remove' 'D:\GRYPHLINK\Uninstall.exe') -and $null -eq (TMc 'Uninstall' ''))
    Check "[$v] URL tile id https://www.geeks3d.com/discord/ -> none (was Discord), other schemes too" ($null -eq (TMc '' 'https://www.geeks3d.com/discord/') -and $null -eq (TMc '' 'http://example.com/telegram') -and $null -eq (TMc '' 'ftp://host/discord.exe') -and (Get-TileIdInfo 'https://www.geeks3d.com/discord/').Url -and -not (Get-TileIdInfo 'D:_Foo_bar.exe').Url -and -not (Get-TileIdInfo 'C:\Foo\bar.exe').Url)
    # still right
    Check "[$v] Windows 'Установка и удаление программ' -> Удаление программ" ((SMc 'Установка и удаление программ' '') -eq 'uninstall' -and (TMc 'Установка и удаление программ' '') -eq 'uninstall')
    Check "[$v] Telegram Desktop / Telegram.TelegramDesktop / Telegram Desktop Beta" ((SMc 'Telegram Desktop' '') -eq 'telegram' -and (TMc '' 'Telegram.TelegramDesktop') -eq 'telegram' -and (SMc 'Telegram Desktop Beta' '') -eq 'telegram' -and (SMc 'Telegram Web' '') -eq 'telegram')
    Check "[$v] Discord PTB / Canary / Discord 2 / Discord Desktop" ((SMc 'Discord PTB' '') -eq 'discord' -and (SMc 'Discord Canary' '') -eq 'discord' -and (SMc 'Discord 2' '') -eq 'discord' -and (SMc 'Discord Desktop' '') -eq 'discord' -and (TMc '' 'com.squirrel.Discord.Discord') -eq 'discord' -and (TMc '' 'com.squirrel.DiscordPTB.DiscordPTB') -eq 'discord')
    Check "[$v] Roblox Player / Roblox Studio / RobloxPlayerBeta.exe / RobloxStudioBeta.exe / Roblox Player Launcher" ((SMc 'Roblox Player' '') -eq 'roblox' -and (SMc 'Roblox Studio' '') -eq 'roblox' -and (TMc '' 'C:_Users_x_AppData_Local_Roblox_Versions_version-abc_RobloxPlayerBeta.exe') -eq 'roblox' -and (TMc '' 'C:_Roblox_RobloxStudioBeta.exe') -eq 'roblox' -and (SMc 'Roblox Player Launcher' '') -eq 'roblox' -and (TMc '' 'C:_Roblox_RobloxPlayerLauncher.exe') -eq 'roblox')
    Check "[$v] Lesta Game Center / Wargaming Game Center / Мир танков -> World of Tanks" ((SMc 'Lesta Game Center' '') -eq 'worldoftanks' -and (TMc 'Lesta Game Center' 'C:_Games_Lesta_lgc.exe') -eq 'worldoftanks' -and (SMc 'Wargaming Game Center' '') -eq 'worldoftanks' -and (SMc 'Мир танков' '') -eq 'worldoftanks')
    Check "[$v] Yandex Music ids (AUMID, ru.yandex.desktop.music, Яндекс Музыка.exe)" ((TMc '' 'A025C540.Yandex.Music_vfvw9svesycw6!App') -eq 'yandexmusic' -and (TMc '' 'ru.yandex.desktop.music') -eq 'yandexmusic' -and (TMc '' 'C:_Users_x_AppData_Local_Programs_Yandex Music_Яндекс Музыка.exe') -eq 'yandexmusic')
    Check "[$v] VS Code still found by its exe / name (code.exe, Visual Studio Code)" ((TMc '' 'C:_Users_x_AppData_Local_Programs_Microsoft VS Code_Code.exe') -eq 'vscode' -and (SMc 'Visual Studio Code' 'C:\x\Code.exe') -eq 'vscode' -and (SMc 'Whatever' 'C:\x\Code.exe') -eq 'vscode' -and (SMc 'Visual Studio Code' '') -eq 'vscode')
    Check "[$v] MSI Center / MSI Afterburner (name, exe) still found" ((SMc 'MSI Center' '') -eq 'msicenter' -and (SMc 'MSI Afterburner' '') -eq 'afterburner' -and (SMc 'x' 'C:\Program Files (x86)\MSI Afterburner\MSIAfterburner.exe') -eq 'afterburner')
    Check "[$v] Signal / Signal.exe / Signal Desktop still -> Signal; OBS Studio, obs64.exe, Google Chrome Beta" ((SMc 'Signal' '') -eq 'signal' -and (TMc '' 'C:_Users_x_AppData_Local_Programs_signal-desktop_Signal.exe') -eq 'signal' -and (SMc 'Signal Desktop' '') -eq 'signal' -and (SMc 'OBS Studio' '') -eq 'obs' -and (TMc '' ($guid3 + '_obs-studio_bin_64bit_obs64.exe')) -eq 'obs' -and (SMc 'Google Chrome Beta' '') -eq 'chrome')
}
Check 'Prefix rule: remainder must be a known suffix or digits (Test-PrefixRemainder)' ((Test-PrefixRemainder 'desktop') -and (Test-PrefixRemainder 'beta') -and (Test-PrefixRemainder 'playerbeta') -and (Test-PrefixRemainder 'x64') -and (Test-PrefixRemainder '2') -and (Test-PrefixRemainder '64') -and (Test-PrefixRemainder 'desktop2') -and (Test-PrefixRemainder '') -and -not (Test-PrefixRemainder 'rgb') -and -not (Test-PrefixRemainder 'rgblauncher') -and -not (Test-PrefixRemainder 'tweaktool') -and -not (Test-PrefixRemainder 'nfo32') -and -not (Test-PrefixRemainder 'desktopx') -and -not (Test-PrefixRemainder 'docs'))
$ixs = New-MatchIndex ([pscustomobject]@{ Icons = @([pscustomobject]@{ Id = 's'; Names = @('abcd', 'abcde'); Exes = @() }) })
Check 'Prefix rule: keys of <= 4 chars never match as a prefix (abcd), 5+ chars do (abcde + known suffix)' ((-not (Find-PrefixMatch $ixs @('abcdbeta'))) -and (Find-PrefixMatch $ixs @('abcdebeta')) -and -not (Find-PrefixMatch $ixs @('abcdexyz')) -and (Find-IconMatch $ixs 'abcd' '' '') -and -not (Find-IconMatch $ixs 'abcd beta' '' ''))
$ixg = New-MatchIndex ([pscustomobject]@{ Icons = @([pscustomobject]@{ Id = 'g'; Names = @('uninstall', 'launcher', 'code', 'update', 'setup', 'real'); Exes = @('launcher', 'uninstall', 'setup', 'code', 'real') }) })
Check 'New-MatchIndex: generic words (uninstall, launcher, install, setup, update; bare code as a name) are never indexed; code stays an exe key' (-not $ixg.Names.ContainsKey('uninstall') -and -not $ixg.Names.ContainsKey('launcher') -and -not $ixg.Names.ContainsKey('code') -and -not $ixg.Names.ContainsKey('setup') -and -not $ixg.Exes.ContainsKey('launcher') -and -not $ixg.Exes.ContainsKey('uninstall') -and -not $ixg.Exes.ContainsKey('setup') -and $ixg.Exes.ContainsKey('code') -and $ixg.Names.ContainsKey('real') -and $ixg.Exes.ContainsKey('real'))

# --- Get-Start11Matches по всем кандидатам ---
$tm = @(Get-Start11Matches -Pack $pk -Candidates $cands)
function TMt($id) { $tm | ? TileId -ceq $id | Select-Object -First 1 }
$expect = [ordered]@{
  'com.squirrel.Discord.Discord' = 'discord'; 'Telegram.TelegramDesktop' = 'telegram'; 'Chrome' = 'chrome'
  'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn' = 'gemini'; 'com.anilibria.anilibrix' = 'anilibrix'
  'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App' = 'calculator'; 'Microsoft.Windows.Explorer' = 'explorer'
  'A025C540.Yandex.Music_vfvw9svesycw6!App' = 'yandexmusic'; 'ru.yandex.desktop.music' = 'yandexmusic'
  'pulsesync.app' = 'pulsesync'; 'com.google.gemini.windows' = 'gemini'; 'Taskmgr.exe' = 'taskmgr'
  'C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk' = 'pulsesync'
  '{6D809377-6AF0-444B-8957-A3773F02200E}_datronicsoft_spacedesk_spacedeskConsole.exe' = 'spacedesk'
  "D:_Hub's_Free Apps_Wondershare_EdrawMind_EdrawMind.exe" = 'edrawmind'
}
$okAll = $true
foreach ($k in $expect.Keys) { $m = TMt $k; if (-not $m -or $m.IconId -ne $expect[$k]) { $okAll = $false; "   mismatch: $k -> $(if ($m) { $m.IconId } else { 'none' }), want $($expect[$k])" } }
Check 'Get-Start11Matches: all expected ids matched to the right icon' $okAll
Check 'Get-Start11Matches: exactly the expected ones (OBS, Spotify, Store, Uninstall, PWA "Мой ИИ" absent)' ($tm.Count -eq $expect.Count)
Check 'Match has TilePath (named tile)' ((TMt 'Chrome').TilePath -like '*tiles*chrome.png' -and (TMt 'Chrome').TilePath -notlike '*noname*')
$tmn = @(Get-Start11Matches -Pack $pk -Candidates $cands -NoName)
Check 'NoName: TilePath from tiles_noname' ((($tmn | ? TileId -eq 'Chrome').TilePath) -like '*tiles_noname*')
Check 'Match not Already before apply' (-not (@($tm | ? Already)))

# --- Restart-Start11 / фильтр процессов ---
Check 'Test-Start11Process: Start11_64 in Stardock\Start11 -> yes' (Test-Start11Process 'Start11_64' 'C:\Program Files (x86)\Stardock\Start11\Start11_64.exe')
Check 'Test-Start11Process: other drive / lower case path -> yes' (Test-Start11Process 'Start11' 'd:\apps\stardock\start11\Start11.exe')
Check 'Test-Start11Process: Start11Config skipped' (-not (Test-Start11Process 'Start11Config' 'C:\Program Files (x86)\Stardock\Start11\Start11Config.exe'))
Check 'Test-Start11Process: *Srv* skipped' (-not (Test-Start11Process 'Start11Srv' 'C:\Program Files (x86)\Stardock\Start11\Start11Srv.exe') -and -not (Test-Start11Process 'StardockSrv64' 'C:\x\Stardock\Start11\StardockSrv64.exe'))
Check 'Test-Start11Process: foreign exe / path without Stardock\Start11 skipped' (-not (Test-Start11Process 'explorer' 'C:\Windows\explorer.exe') -and -not (Test-Start11Process 'Start11' 'C:\Tools\Start11\Start11.exe'))
Check 'Test-Start11Process: Start11.exe menu -> yes' (Test-Start11Process 'Start11' 'C:\Program Files (x86)\Stardock\Start11\Start11.exe')
Check 'Test-Start11Process: Update/Uninst/Config skipped' (-not (Test-Start11Process 'Start11Update' 'C:\Program Files (x86)\Stardock\Start11\Start11Update.exe') -and -not (Test-Start11Process 'Start11Uninst' 'C:\Program Files (x86)\Stardock\Start11\Start11Uninst.exe') -and -not (Test-Start11Process 'Start11_Config' 'C:\Program Files (x86)\Stardock\Start11\Start11_Config.exe'))
Check 'Test-Start11Process: other exe inside the Start11 folder skipped' (-not (Test-Start11Process 'Helper' 'C:\Program Files (x86)\Stardock\Start11\Helper.exe'))
Check 'Get-CommandLineArgs: quoted path + args' ((Get-CommandLineArgs '"C:\Program Files (x86)\Stardock\Start11\Start11_64.exe" /tray -x "a b"' 'C:\Program Files (x86)\Stardock\Start11\Start11_64.exe') -eq '/tray -x "a b"')
Check 'Get-CommandLineArgs: no args / unquoted path / empty' ((Get-CommandLineArgs '"C:\a\Start11.exe"' 'C:\a\Start11.exe') -eq '' -and (Get-CommandLineArgs 'C:\a\Start11.exe /s' 'C:\a\Start11.exe') -eq '/s' -and (Get-CommandLineArgs '' 'C:\a\Start11.exe') -eq '')

$env:SystemRoot = '/win'
$script:procs = @(); $script:stopped = New-Object System.Collections.ArrayList; $script:started = New-Object System.Collections.ArrayList
$script:stopFails = @(); $script:startFails = $false
function Get-Start11Processes { return @($script:procs) }
$script:evt = New-Object System.Collections.ArrayList; $script:keepAfterStop = $false
function Stop-Process { param($Id, [switch]$Force, $ErrorAction) if ($script:stopFails -contains $Id) { throw 'access denied' }; [void]$script:stopped.Add($Id); [void]$script:evt.Add('stop'); if (-not $script:keepAfterStop) { $script:procs = @($script:procs | Where-Object { $_.Id -ne $Id }) } }
function Start-Process { param($FilePath, $ArgumentList, $WindowStyle, $WorkingDirectory, $PassThru, $Verb, $Wait) if ($script:startFails) { throw 'cannot start' }; [void]$script:evt.Add('start'); [void]$script:started.Add(@($FilePath, ($ArgumentList -join ' '), $WorkingDirectory)) }
function Start-Sleep { param($Milliseconds, $Seconds) }
$s11exe = 'C:\Program Files (x86)\Stardock\Start11\Start11_64.exe'
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe }, [pscustomobject]@{ Id = 910002; Name = 'Start11_64'; Path = $s11exe })
$rr = Restart-Start11
Check 'Restart-Start11: stops all, starts each path once, Ok' ($rr.Ok -and $rr.Found -eq 2 -and $script:stopped.Count -eq 2 -and $script:started.Count -eq 1 -and $script:started[0][0] -eq $s11exe)
$script:procs = @(); $script:stopped.Clear(); $script:started.Clear()
$rr = Restart-Start11
Check 'Restart-Start11: nothing found -> not Ok, hint, nothing started' ((-not $rr.Ok) -and $rr.Found -eq 0 -and $rr.Message -eq 'Перезапусти Start11 или выйди из системы и зайди снова' -and $script:started.Count -eq 0)
$script:procs = @([pscustomobject]@{ Id = 910003; Name = 'A'; Path = 'C:\Stardock\Start11\a.exe' }, [pscustomobject]@{ Id = 910004; Name = 'B'; Path = 'C:\Stardock\Start11\b.exe' })
$script:stopFails = @(910003); $script:stopped.Clear(); $script:started.Clear()
$rr = Restart-Start11
Check 'Restart-Start11: one stop fails -> not Ok, but the stopped one is started again' ((-not $rr.Ok) -and $rr.Message -ne '' -and $script:started.Count -eq 1 -and $script:started[0][0] -eq 'C:\Stardock\Start11\b.exe')
$script:stopFails = @(); $script:startFails = $true; $script:started.Clear()
$rr = Restart-Start11
Check 'Restart-Start11: start fails -> not Ok (hint)' ((-not $rr.Ok) -and $rr.Message -ne '')
$script:startFails = $false; $script:fakeAdmin = $true; $script:started.Clear()
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })
$rr = Restart-Start11
Check 'Restart-Start11 elevated: via runas /trustlevel, not directly' ($rr.Ok -and $script:started.Count -ge 1 -and $script:started[0][0] -like '*runas.exe' -and $script:started[0][1] -like '*/trustlevel:0x20000*Start11*')
$script:fakeAdmin = $false; $script:started.Clear()
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })
$rr = Restart-Start11
Check 'Restart-Start11 normal: started directly, working dir = its folder' ($script:started.Count -ge 1 -and $script:started[0][0] -like '*Start11*' -and $script:started[0][0] -notlike '*runas*')
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })

# --- Apply / Undo (реестр - мок) ---
$script:fakeReg = @{}
RegPut $ct 'Telegram.TelegramDesktop' 'D:\old\tg.png'                      # было своё значение
RegPut ($root + '\Start8\CustomTilesText') 'Telegram.TelegramDesktop' 'TG text'
RegPut ($root + '\Start8\CustomTilesIcon') 'com.squirrel.Discord.Discord' 'ICONDATA'
foreach ($rid in @('ru.yandex.desktop.music', 'pulsesync.app', 'Taskmgr.exe', 'com.google.gemini.windows')) { RegPut ($root + '\Start8\CustomTilesText') $rid 'T' }   # id только в реестре
RegPut $ct 'Chrome' 'D:\old\chrome.png'
RegPut $ct 'Microsoft.Windows.Explorer' 5                                  # не REG_SZ (DWORD): трогать нельзя

function DestOf($icon, [switch]$NoName) {      # where the registry value must point: start11\<pack>\<id>.<sha8><ext> of the tile that is applied now
    $ic = @($pk.Icons | ? Id -eq $icon)[0]
    $src = if ($NoName -and $ic.TileNoNamePath) { $ic.TileNoNamePath } else { $ic.TilePath }
    Get-Start11TileDest 'shadow' $icon $src
}
function TileSha($m) { Get-FileSha256 $m.TilePath }
$script:stopped.Clear(); $script:started.Clear()
$items = @(Get-Start11Matches -Pack $pk)
Check 'Matches from live registry+StartApps: 15 (Explorer DWORD id is a candidate too)' ($items.Count -eq 15)
$r = Apply-Start11Tiles -Pack $pk -Items $items -NoReload
Check 'Apply: changed 14, failed 1 (DWORD value untouched), same 0' ($r.Changed -eq 14 -and $r.Failed -eq 1 -and $r.Same -eq 0)
Check 'Apply -NoReload: Start11 not touched, but hint returned' ($script:stopped.Count -eq 0 -and $null -eq $r.Reload -and $r.Hint -ne '')
Check 'Apply: Discord value = content-addressed path start11\<pack>\<id>.<sha8>.png' ((Get-S11Value $ct 'com.squirrel.Discord.Discord') -eq (DestOf 'discord') -and (DestOf 'discord') -like "*start11*shadow*discord.????????.png" -and (DestOf 'discord') -match ('\.' + (Get-FileSha256 (DestOf 'discord')).Substring(0, 8) + '\.png$'))
Check 'Apply: PNG copied (same sha as pack tile)' ((Get-FileSha256 (DestOf 'discord')) -eq (Get-FileSha256 (($items | ? IconId -eq 'discord')[0].TilePath)))
Check 'Apply: existing values overwritten (Telegram, Chrome)' ((Get-S11Value $ct 'Telegram.TelegramDesktop') -eq (DestOf 'telegram') -and (Get-S11Value $ct 'Chrome') -eq (DestOf 'chrome'))
Check 'Apply: PWA Gemini + Yandex both ids got tiles' ((Get-S11Value $ct 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn') -eq (DestOf 'gemini') -and (Get-S11Value $ct 'ru.yandex.desktop.music') -eq (DestOf 'yandexmusic') -and (Get-S11Value $ct 'A025C540.Yandex.Music_vfvw9svesycw6!App') -eq (DestOf 'yandexmusic'))
Check 'Apply: non-REG_SZ value left as is' ((Get-S11Value ($ct) 'Chrome') -ne $null -and $script:fakeReg[$ct.ToLowerInvariant()]['Microsoft.Windows.Explorer'] -eq 5)
Check 'Apply: other subkeys not modified' ((Get-S11Value ($root + '\Start8\CustomTilesText') 'Telegram.TelegramDesktop') -eq 'TG text' -and (Get-S11Value ($root + '\Start8\CustomTilesIcon') 'com.squirrel.Discord.Discord') -eq 'ICONDATA' -and @($script:fakeReg[($root + '\Start8\CustomTilesText').ToLowerInvariant()].Keys).Count -eq 5)
$s11bk = Join-Path $script:SI_BackupDir 'start11.json'
Check 'Backup file is backup\start11.json' ($script:SI_S11BackupFile -eq $s11bk -and (Test-Path -LiteralPath $s11bk))
$bj = @(Get-Content -LiteralPath $s11bk -Raw -Encoding UTF8 | ConvertFrom-Json)
function BJ($id) { $bj | ? Id -ceq $id | Select-Object -First 1 }
Check 'Backup: 14 entries (not the failed one)' ($bj.Count -eq 14 -and -not (BJ 'Microsoft.Windows.Explorer'))
Check 'Backup: previous value stored' ((BJ 'Telegram.TelegramDesktop').Absent -eq $false -and (BJ 'Telegram.TelegramDesktop').Data -eq 'D:\old\tg.png' -and (BJ 'Chrome').Data -eq 'D:\old\chrome.png')
Check 'Backup: absent value recorded as Absent' ((BJ 'com.squirrel.Discord.Discord').Absent -eq $true -and $null -eq (BJ 'com.squirrel.Discord.Discord').Data)
Check 'Backup: no .tmp left' (-not (Test-Path -LiteralPath ($s11bk + '.tmp')))
Check 'State records applied tiles' ((Read-State).ContainsKey('Tiles') -and (Read-State)['Tiles'].PackId -eq 'shadow')

# повторное применение: ничего не меняется, бэкап тот же
$bkBefore = Get-Content -LiteralPath $s11bk -Raw
$r = Apply-Start11Tiles -Pack $pk -NoReload
Check 'Re-apply: all same, nothing changed' ($r.Changed -eq 0 -and $r.Same -eq 14 -and $r.Failed -eq 1 -and $r.Hint -eq '')
Check 'Re-apply: backup file untouched' ((Get-Content -LiteralPath $s11bk -Raw) -eq $bkBefore)

# первый оригинал сохраняется, даже если значение потом поменяли; перезапуск Start11 после изменений
RegPut $ct 'com.squirrel.Discord.Discord' 'D:\manual\discord.png'
RegPut $ct 'Telegram.TelegramDesktop' 'D:\manual\tg.png'
$script:stopped.Clear(); $script:started.Clear()
$r = Apply-Start11Tiles -Pack $pk
Check 'Re-apply after manual edit: 2 changed, Start11 restarted' ($r.Changed -eq 2 -and $r.Reload -and $r.Reload.Ok -and $r.Hint -eq '' -and $script:stopped.Count -eq 1 -and $script:started.Count -eq 1)
$bj = @(Get-Content -LiteralPath $s11bk -Raw -Encoding UTF8 | ConvertFrom-Json)
Check 'FIRST original kept (Absent for Discord, old tg.png for Telegram)' ((BJ 'com.squirrel.Discord.Discord').Absent -eq $true -and (BJ 'Telegram.TelegramDesktop').Data -eq 'D:\old\tg.png')
$script:procs = @()
$script:stopped.Clear(); $script:started.Clear()
RegPut $ct 'Chrome' 'D:\manual\chrome.png'
$r = Apply-Start11Tiles -Pack $pk
Check 'Apply: Start11 not running -> not Ok, hint «Перезапусти Start11...»' ($r.Changed -eq 1 -and -not $r.Reload.Ok -and $r.Hint -eq 'Перезапусти Start11 или выйди из системы и зайди снова')
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })

# без подписи: другой PNG по тому же пути
$r = Apply-Start11Tiles -Pack $pk -NoName -NoReload
$ncTile = (@($pk.Icons) | ? Id -eq 'discord')[0].TileNoNamePath
Check 'NoName: discord switches to the noname tile at a NEW path (other content = other sha8), the old file is removed' ((Get-FileSha256 (DestOf 'discord' -NoName)) -eq (Get-FileSha256 $ncTile) -and (Get-S11Value $ct 'com.squirrel.Discord.Discord') -eq (DestOf 'discord' -NoName) -and (DestOf 'discord' -NoName) -ne (DestOf 'discord') -and -not (Test-Path -LiteralPath (DestOf 'discord')) -and $r.Changed -gt 5)
Check 'NoName: icons whose noname tile is identical stay Same (anilibrix)' ($r.Same -ge 1)
$bj = @(Get-Content -LiteralPath $s11bk -Raw -Encoding UTF8 | ConvertFrom-Json)
Check 'NoName: backup still the first originals' ($bj.Count -eq 14 -and (BJ 'Chrome').Data -eq 'D:\old\chrome.png')
$r = Apply-Start11Tiles -Pack $pk -NoReload
Check 'Back to named tiles' ((Get-FileSha256 (DestOf 'discord')) -eq (Get-FileSha256 (@($pk.Icons) | ? Id -eq 'discord')[0].TilePath))

# бэкап не записался -> значение не меняем
$fresh = [pscustomobject]@{ TileId = 'New.Fresh.App'; Name = 'Fresh'; IconId = 'discord'; IconName = 'Discord'; TilePath = (@($pk.Icons) | ? Id -eq 'discord')[0].TilePath; Rule = 'name'; Already = $false }
New-Item -ItemType Directory -Path ($s11bk + '.tmp') | Out-Null
$bkBefore = Get-Content -LiteralPath $s11bk -Raw
$realTempSibling = ${function:Get-TempSibling}
function Get-TempSibling { param([string]$Path) return ($Path + '.tmp') }          # force the fixed name, which is a directory here
$r = Apply-Start11Tiles -Pack $pk -Items @($fresh) -NoReload
Set-Item -Path function:Get-TempSibling -Value $realTempSibling
Check 'Backup cannot be written -> value NOT set, Failed=1, old backup intact' ($r.Failed -eq 1 -and $null -eq (Get-S11Value $ct 'New.Fresh.App') -and ((Get-Content -LiteralPath $s11bk -Raw) -eq $bkBefore))
Remove-Item -LiteralPath ($s11bk + '.tmp') -Recurse -Force -ErrorAction SilentlyContinue
$r = Apply-Start11Tiles -Pack $pk -Items @($fresh) -NoReload
$bj = @(Get-Content -LiteralPath $s11bk -Raw -Encoding UTF8 | ConvertFrom-Json)
Check 'New id (absent) backed up as Absent, then set' ($r.Changed -eq 1 -and (BJ 'New.Fresh.App').Absent -eq $true -and (Get-S11Value $ct 'New.Fresh.App') -eq (DestOf 'discord'))
# мусорные элементы
$r = Apply-Start11Tiles -Pack $pk -Items @([pscustomobject]@{ TileId = 'X'; IconId = '../evil'; TilePath = $fresh.TilePath }, [pscustomobject]@{ TileId = 'Y'; IconId = 'discord'; TilePath = '/etc/passwd' }) -NoReload
Check 'Bad items rejected (path traversal in icon id, non-png source)' ($r.Failed -eq 2 -and $r.Changed -eq 0 -and $null -eq (Get-S11Value $ct 'X') -and $null -eq (Get-S11Value $ct 'Y'))
# нет Start11 -> ничего не делаем
$saveReg = $script:fakeReg; $script:fakeReg = @{}
$r = Apply-Start11Tiles -Pack $pk -Items $items -NoReload
Check 'No Start11 key: Apply does nothing' ($r.Changed -eq 0 -and $r.Failed -eq 0 -and @($script:fakeReg.Keys).Count -eq 0)
$script:fakeReg = $saveReg
# повышенный процесс другого пользователя
$script:fakeAdmin = $true; $thr = $false; try { Apply-Start11Tiles -Pack $pk -Items $items -NoReload | Out-Null } catch { $thr = $true }; $script:fakeAdmin = $false
Check 'Apply-Start11Tiles throws when elevation unsafe' $thr

# --- откат ---
$script:stopped.Clear(); $script:started.Clear()
function Remove-S11Value-Real { param([string]$Sub, [string]$Name) $k = $Sub.ToLowerInvariant(); if ($script:fakeReg.ContainsKey($k)) { $script:fakeReg[$k].Remove($Name) } }
function Remove-S11Value { param([string]$Sub, [string]$Name) if ($Name -eq 'com.squirrel.Discord.Discord') { throw 'denied' }; Remove-S11Value-Real $Sub $Name }
$script:procs = @()                                                         # Start11 не запущен -> можно удалять файлы
$u = Undo-Start11Tiles -NoReload
Check 'Undo with one failing entry: Failed=1, the rest restored, failed entry + PNGs kept' ($u.Failed -eq 1 -and $u.Restored -eq 14 -and (Test-Path -LiteralPath (DestOf 'discord')) -and @(Load-S11Backup).Count -eq 1 -and (Load-S11Backup).ContainsKey('com.squirrel.Discord.Discord'))
function Remove-S11Value { param([string]$Sub, [string]$Name) Remove-S11Value-Real $Sub $Name }
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })
$u = Undo-Start11Tiles
Check 'Undo: remaining entry restored, Start11 reloaded' ($u.Restored -eq 1 -and $u.Failed -eq 0 -and $u.Reload.Ok -and $script:stopped.Count -eq 1)
Check 'Undo: previous values back' ((Get-S11Value $ct 'Telegram.TelegramDesktop') -eq 'D:\old\tg.png' -and (Get-S11Value $ct 'Chrome') -eq 'D:\old\chrome.png')
Check 'Undo: absent values deleted again' ($null -eq (Get-S11Value $ct 'com.squirrel.Discord.Discord') -and $null -eq (Get-S11Value $ct 'ru.yandex.desktop.music') -and $null -eq (Get-S11Value $ct 'New.Fresh.App') -and $null -eq (Get-S11Value $ct 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn'))
Check 'Undo: untouched things stay (DWORD value, other subkeys)' ($script:fakeReg[$ct.ToLowerInvariant()]['Microsoft.Windows.Explorer'] -eq 5 -and (Get-S11Value ($root + '\Start8\CustomTilesText') 'Telegram.TelegramDesktop') -eq 'TG text' -and (Get-S11Value ($root + '\Start8\CustomTilesIcon') 'com.squirrel.Discord.Discord') -eq 'ICONDATA')
Check 'Undo: backup file and start11 PNG folder removed, state cleaned' (-not (Test-Path -LiteralPath $s11bk) -and -not (Test-Path -LiteralPath $script:SI_S11Dir) -and -not (Read-State).ContainsKey('Tiles'))
Check 'Registry CustomTiles holds exactly the pre-apply names' ((@($script:fakeReg[$ct.ToLowerInvariant()].Keys | Sort-Object) -join '|') -eq ((@('Telegram.TelegramDesktop', 'Chrome', 'Microsoft.Windows.Explorer') | Sort-Object) -join '|'))
$u = Undo-Start11Tiles
Check 'Undo again: nothing to do' ($u.Nothing)

# Undo-All возвращает и плитки
RegPut $ct 'ru.yandex.desktop.music' 'D:\Hub''s\Y2.png'
$r = Apply-Start11Tiles -Pack $pk -NoReload
$script:stopped.Clear(); $script:started.Clear()
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })
$u = Undo-All
Check 'Undo-All also restores tiles (and reloads Start11)' ((-not $u.Nothing) -and $u.TilesRestored -ge 10 -and $u.Failed -eq 0 -and $u.Restored -eq 0 -and (Get-S11Value $ct 'ru.yandex.desktop.music') -eq 'D:\Hub''s\Y2.png' -and $null -eq (Get-S11Value $ct 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn') -and -not (Test-Path -LiteralPath $s11bk) -and $script:stopped.Count -eq 1)
$u = Undo-All
Check 'Undo-All with nothing at all: Nothing' ($u.Nothing)

# =====================================================================
# --- 2.3.0: плитки JPEG (+ переход .png -> .jpg) и иконка приложения из пака ---
# =====================================================================
try {
    $regSnap = @{}; foreach ($rk in @($script:fakeReg.Keys)) { $regSnap[$rk] = $script:fakeReg[$rk].Clone() }
    $stBytes = if (Test-Path -LiteralPath $script:SI_StateFile) { [IO.File]::ReadAllBytes($script:SI_StateFile) } else { $null }
    $jIdx = Join-Path $script:SI_PacksDir 'index.json'; $jIdxBytes = if (Test-Path -LiteralPath $jIdx) { [IO.File]::ReadAllBytes($jIdx) } else { $null }
    $jIcons = @(
      @('chrome', 'Google Chrome', 'apps', @('googlechrome', 'chrome'), @('chrome')),
      @('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')),
      @('glyphix', 'Glyphix', 'apps', @('glyphix'), @('glyphix'))
    )
    function New-FxTilePack($ver, $ext, $withGlyphix = $true) {
        $id = 'jpgpk'
        # the fixture versions are labels and sometimes go "down" (4.0.0 -> 2.1.0); Update-OnePack never downgrades a newer local pack.json (2.6.0), so such a step starts from "no local manifest" (files stay)
        $lm0 = Join-Path $script:SI_PacksDir "$id/pack.json"
        if (Test-Path -LiteralPath $lm0) { try { if (Test-VersionNewer ([string](Read-JsonFile $lm0).version) $ver) { Remove-Item -LiteralPath $lm0 -Force } } catch { } }
        if (Test-Path -LiteralPath (Join-Path $script:fx "packs/$id")) { Remove-Item -LiteralPath (Join-Path $script:fx "packs/$id") -Recurse -Force }
        $ents = @(); $tls = @()
        foreach ($i in $script:jIcons) {
            $iid = $i[0]
            if ($iid -eq 'glyphix' -and -not $withGlyphix) { continue }
            $ico = Add-FxFile "packs/$id/icons/$iid.ico" (FxBytes "ICO|$id|$iid|$ver")
            $png = Add-FxFile "packs/$id/icons/$iid.png" (FxBytes "PNG|$id|$iid|$ver")
            $ents += [ordered]@{ id = $iid; name = $i[1]; group = $i[2]; ico = "icons/$iid.ico"; ico_sha256 = $ico; png = "icons/$iid.png"; png_sha256 = $png; match = [ordered]@{ names = @($i[3]); exes = @($i[4]) } }
            $t1 = Add-FxFile "packs/$id/tiles/$iid$ext" (FxBytes "TILE|$id|$iid|$ver")
            $t2 = Add-FxFile "packs/$id/tiles_noname/$iid$ext" (FxBytes "TILENONAME|$id|$iid|$ver")
            $tls += [ordered]@{ id = $iid; file = "tiles/$iid$ext"; sha256 = $t1; file_noname = "tiles_noname/$iid$ext"; sha256_noname = $t2 }
        }
        $pv = Add-FxFile "packs/$id/preview.png" (FxBytes "PREVIEW|$id")
        $man = [ordered]@{ schema = 1; id = $id; name = 'Jpg Pack'; version = $ver; author = 'F1KS'; license = 'CC BY-NC-SA 4.0'; description = 'jpg'; preview = 'preview.png'; icons = $ents; tiles = $tls }
        [IO.File]::WriteAllText((Join-Path $script:fx "packs/$id/pack.json"), (ConvertTo-Json -InputObject $man -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
        $ms = Get-FileSha256 (Join-Path $script:fx "packs/$id/pack.json")
        $script:fxEntries['jpgpk'] = [ordered]@{ id = $id; name = 'Jpg Pack'; version = $ver; author = 'F1KS'; description = 'jpg'; icon_count = $ents.Count; path = "packs/$id/"; manifest = "packs/$id/pack.json"; manifest_sha256 = $ms; preview = "packs/$id/preview.png"; preview_sha256 = $pv }
        Write-FxIndex @($script:fxEntries['shadow'], $script:fxEntries['azure'], $script:fxEntries['white'], $script:fxEntries['black'], $script:fxEntries['jpgpk'])
    }
    function JPack { return @(Get-Packs | ? Id -eq 'jpgpk')[0] }
    $jc = @([pscustomobject]@{ Id = 'Chrome'; Name = 'Google Chrome'; Source = 'start' }, [pscustomobject]@{ Id = 'Telegram.TelegramDesktop'; Name = 'Telegram'; Source = 'start' }, [pscustomobject]@{ Id = 'Glyphix.App'; Name = 'Glyphix'; Source = 'start' })
    $script:procs = @()

    # --- whitelist ---
    Check 'SafeRel for tiles: .png .jpg .jpeg accepted (any case), .gif .exe .svg rejected' ((Test-SafeRel 'tiles/a.png' $script:SI_TileExts) -and (Test-SafeRel 'tiles/a.jpg' $script:SI_TileExts) -and (Test-SafeRel 'tiles/a.JPEG' $script:SI_TileExts) -and -not (Test-SafeRel 'tiles/a.gif' $script:SI_TileExts) -and -not (Test-SafeRel 'tiles/a.exe' $script:SI_TileExts) -and -not (Test-SafeRel 'tiles/a.svg' $script:SI_TileExts) -and -not (Test-SafeRel 'tiles/../a.jpg' $script:SI_TileExts))
    $badMan = [pscustomobject]@{ icons = @(); tiles = @([pscustomobject]@{ id = 'x'; file = 'tiles/x.gif'; sha256 = ('a' * 64) }) }
    Check 'Get-PackFileList: tile with .gif is rejected, ../ traversal in .jpg too' ((& { try { [void](Get-PackFileList 'd' 'http://x/' $badMan); $false } catch { $true } }) -and (& { try { $badMan.tiles[0].file = 'tiles/../../x.jpg'; [void](Get-PackFileList 'd' 'http://x/' $badMan); $false } catch { $true } }))

    # --- v1: PNG ---
    New-FxTilePack '1.0.0' '.png'
    [void](Update-Packs -BaseUrl $base); [void](Install-Pack -Id jpgpk -BaseUrl $base -Parts $script:SI_AllParts)
    $jp = JPack
    $m1 = @(Get-Start11Matches -Pack $jp -Candidates $jc)
    $d1 = Get-Start11TileDest 'jpgpk' 'chrome' ($m1 | ? TileId -eq 'Chrome').TilePath
    Check 'v1 (png): dest in start11\jpgpk\chrome.<sha8>.png' ($m1.Count -eq 3 -and $d1 -like '*start11*jpgpk*chrome.????????.png')
    RegPut $ct 'Chrome' 'D:\old\chrome.png'
    $r = Apply-Start11Tiles -Pack $jp -Items $m1 -NoReload
    Check 'v1: applied, registry -> .png, file exists' ($r.Changed -eq 3 -and (Get-S11Value $ct 'Chrome') -eq $d1 -and (Test-Path -LiteralPath $d1))

    # --- v2: JPEG; upgrade from .png ---
    $script:webLog.Clear()
    New-FxTilePack '2.0.0' '.jpg'
    $ru = Update-Packs -BaseUrl $base
    $jp = JPack
    Check 'v2 (jpg): Update-Packs accepts the pack.json with .jpg tiles' ($ru.Ok -and $jp.Version -eq '2.0.0' -and ($jp.Icons | ? Id -eq 'chrome').TilePath -like '*chrome.jpg' -and ($jp.Icons | ? Id -eq 'chrome').TileNoNamePath -like '*tiles_noname*chrome.jpg')
    $ij = Install-Pack -Id jpgpk -BaseUrl $base -Parts @('icons', 'tiles')
    Check 'v2: Install-Pack downloads .jpg tiles (sha-verified) into tiles\' ((Test-Path -LiteralPath (Join-Path $jp.Dir 'tiles/chrome.jpg')) -and (@(FileReqs 'jpgpk' | ? { $_ -match '/tiles/.*\.jpg' }).Count -eq 3))
    $m2 = @(Get-Start11Matches -Pack $jp -Candidates $jc)
    $d2 = Get-Start11TileDest 'jpgpk' 'chrome' ($m2 | ? TileId -eq 'Chrome').TilePath
    Check 'v2: Get-Start11Matches: dest keeps the .jpg extension, a NEW path (other content), not Already' ($d2 -like '*start11*jpgpk*chrome.????????.jpg' -and $d2 -ne $d1 -and -not ($m2 | ? TileId -eq 'Chrome').Already)
    $r = Apply-Start11Tiles -Pack $jp -Items $m2 -NoReload
    $d2t = Get-Start11TileDest 'jpgpk' 'telegram' ($m2 | ? TileId -eq 'Telegram.TelegramDesktop').TilePath
    Check 'v2: CustomTiles value points to .jpg, file copied byte-for-byte' ($r.Changed -eq 3 -and (Get-S11Value $ct 'Chrome') -eq $d2 -and (Get-S11Value $ct 'Telegram.TelegramDesktop') -eq $d2t -and (Get-FileSha256 $d2) -eq (Get-FileSha256 ($m2 | ? TileId -eq 'Chrome').TilePath))
    Check 'Upgrade .png -> .jpg: stale .png of the same id removed (all 3), .jpg present' (-not (Test-Path -LiteralPath $d1) -and -not (Test-Path -LiteralPath ($d1 -replace 'chrome\.png$', 'telegram.png')) -and -not (Test-Path -LiteralPath ($d1 -replace 'chrome\.png$', 'glyphix.png')) -and (Test-Path -LiteralPath $d2) -and @(Get-ChildItem -LiteralPath (Split-Path $d2) -Filter *.png).Count -eq 0)
    Check 'Upgrade: backup keeps the FIRST original (D:\old\chrome.png)' ((Load-S11Backup)['Chrome'].Data -eq 'D:\old\chrome.png')
    $m2b = @(Get-Start11Matches -Pack $jp -Candidates $jc)
    Check 'v2: re-apply is idempotent (Already, Same=3, Changed=0)' (@($m2b | ? Already).Count -eq 3 -and (Apply-Start11Tiles -Pack $jp -Items $m2b -NoReload).Same -eq 3)

    # --- no-name variant keeps the extension too; stale file referenced by another value is NOT deleted; outside start11 is never touched ---
    $r = Apply-Start11Tiles -Pack $jp -NoName -NoReload
    $d2n = Get-Start11TileDest 'jpgpk' 'chrome' (($jp.Icons | ? Id -eq 'chrome').TileNoNamePath)
    Check 'NoName with jpg tiles: .jpg, new content-addressed dest = noname tile, the named .jpg is removed' ($r.Changed -ge 1 -and $d2n -like '*chrome.????????.jpg' -and $d2n -ne $d2 -and (Get-S11Value $ct 'Chrome') -eq $d2n -and (Get-FileSha256 $d2n) -eq (Get-FileSha256 (($jp.Icons | ? Id -eq 'chrome').TileNoNamePath)) -and -not (Test-Path -LiteralPath $d2))
    $stale = $d2n -replace '\.jpg$', '.png'
    [IO.File]::WriteAllBytes($stale, [byte[]](1, 2, 3)); RegPut $ct 'Other.Tile' $stale
    Remove-StaleTileFiles $d2n
    Check 'Remove-StaleTileFiles: keeps a stale file that another CustomTiles value still references' (Test-Path -LiteralPath $stale)
    $script:fakeReg[$ct.ToLowerInvariant()].Remove('Other.Tile')
    Remove-StaleTileFiles $d2n
    Check 'Remove-StaleTileFiles: removes it once nothing references it' (-not (Test-Path -LiteralPath $stale))
    $outside = Join-Path $tmp 'outside'; New-Item -ItemType Directory -Path $outside -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $outside 'chrome.png'), [byte[]](1)); [IO.File]::WriteAllBytes((Join-Path $outside 'chrome.jpg'), [byte[]](2))
    Remove-StaleTileFiles (Join-Path $outside 'chrome.jpg')
    Check 'Remove-StaleTileFiles: never touches files outside our start11 dir' (Test-Path -LiteralPath (Join-Path $outside 'chrome.png'))
    Remove-Item -LiteralPath $outside -Recurse -Force

    # --- downgrade jpg -> png (switching versions back) removes the .jpg ---
    New-FxTilePack '3.0.0' '.png'
    [void](Update-Packs -BaseUrl $base); $jp = JPack
    $r = Apply-Start11Tiles -Pack $jp -NoReload
    $d3 = Get-Start11TileDest 'jpgpk' 'chrome' (($jp.Icons | ? Id -eq 'chrome').TilePath)
    Check 'Downgrade .jpg -> .png: registry -> .png, stale .jpg removed' ($d3 -like '*chrome.????????.png' -and (Get-S11Value $ct 'Chrome') -eq $d3 -and (Test-Path -LiteralPath $d3) -and -not (Test-Path -LiteralPath $d2) -and -not (Test-Path -LiteralPath $d2n) -and @(Get-ChildItem -LiteralPath (Split-Path $d3) -Filter *.jpg).Count -eq 0)

    # --- bad extension in Apply-Start11Tiles items is rejected ---
    $r = Apply-Start11Tiles -Pack $jp -Items @([pscustomobject]@{ TileId = 'Z'; IconId = 'chrome'; TilePath = (Join-Path $jp.Dir 'icons/chrome.ico') }) -NoReload
    Check 'Apply-Start11Tiles rejects a non png/jpg source' ($r.Failed -eq 1 -and $null -eq (Get-S11Value $ct 'Z'))
    Check 'Get-Start11TileExt: .JPG -> .jpg, .jpeg kept, others -> .png' ((Get-Start11TileExt 'a/B.JPG') -eq '.jpg' -and (Get-Start11TileExt 'x.jpeg') -eq '.jpeg' -and (Get-Start11TileExt 'x.png') -eq '.png' -and (Get-Start11TileExt '') -eq '.png')

    # --- Undo removes jpg files too ---
    New-FxTilePack '4.0.0' '.jpeg'
    [void](Update-Packs -BaseUrl $base); $jp = JPack
    $r = Apply-Start11Tiles -Pack $jp -NoReload
    $d4 = Get-Start11TileDest 'jpgpk' 'chrome' (($jp.Icons | ? Id -eq 'chrome').TilePath)
    Check '.jpeg extension is kept as is; the .png of v3 is gone' ($d4 -like '*chrome.????????.jpeg' -and (Get-S11Value $ct 'Chrome') -eq $d4 -and (Test-Path -LiteralPath $d4) -and -not (Test-Path -LiteralPath $d3))
    $u = Undo-Start11Tiles -NoReload
    Check 'Undo-Start11Tiles with jpg tiles: values back, start11 dir removed' ($u.Failed -eq 0 -and (Get-S11Value $ct 'Chrome') -eq 'D:\old\chrome.png' -and -not (Test-Path -LiteralPath $script:SI_S11Dir))

    # =================================================================
    # --- 2.5.0: stale manifest apply sequence, content-addressed applied paths, URL tile ids, titles, ie4uinit ---
    # =================================================================
    $keepSLI = ${function:Set-LinkIcon}
    function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls.Add(@($Path, $Ico, $Index)); Set-Content -LiteralPath $Path -Value "ICON=$Ico,$Index"; return 'mock' }
    $script:linkCalls.Clear()
    Remove-Item -LiteralPath $script:SI_AppliedDir -Recurse -Force -ErrorAction SilentlyContinue
    RegPut $ct 'Chrome' 'D:\old\chrome.png'
    $nowLnk = New-Lnk $lnkDir 'Google Chrome' 'C:\Chrome\chrome.exe,0'
    New-FxTilePack '2.1.0' '.png'
    [void](Update-Packs -BaseUrl $base); [void](Install-Pack -Id jpgpk -BaseUrl $base -Parts $script:SI_AllParts)
    $stale = JPack
    $staleTiles = @(Get-Start11Matches -Pack $stale -Candidates $jc)
    $staleLinks = @(Get-Matches -Pack $stale -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = 'C:\Chrome\chrome.exe,0' }))
    $rI0 = Apply-Pack -Pack $stale -Items $staleLinks
    $rT0 = Apply-Start11Tiles -Pack $stale -Items $staleTiles -NoReload
    $pA1 = [string]$script:linkCalls[$script:linkCalls.Count - 1][1]
    $dT1 = Get-S11Value $ct 'Chrome'
    Check '2.5.0 setup: 2.1.0 applied (icon in applied\jpgpk\chrome.<sha8>.ico, tile .png)' ($rI0.Changed -eq 1 -and $pA1 -like (Join-Path (Join-Path $script:SI_AppliedDir 'jpgpk') 'chrome.????????.ico') -and (Test-Path -LiteralPath $pA1) -and $rT0.Changed -ge 1 -and $dT1 -like '*chrome.????????.png')
    # re-apply with the same content: the path does not change, nothing is replaced
    $script:linkCalls.Clear()
    $staleLinks2 = @(Get-Matches -Pack $stale -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = "$pA1,0" }))
    $rIsame = Apply-Pack -Pack $stale -Items $staleLinks2
    Check '2.5.0: same content -> same applied path, Same=1, Changed=0, no Set-LinkIcon' ($rIsame.Changed -eq 0 -and $rIsame.Same -eq 1 -and $script:linkCalls.Count -eq 0 -and (Get-AppliedIconDest 'jpgpk' 'chrome' (($stale.Icons | ? Id -eq 'chrome').IcoPath)) -eq $pA1)
    $sp1 = Join-Path $tmp 'sha_a.ico'; $sp2 = Join-Path $tmp 'sha_b.ico'; $sp3 = Join-Path $tmp 'sha_c.ico'
    [IO.File]::WriteAllBytes($sp1, [byte[]](1, 2, 3)); [IO.File]::WriteAllBytes($sp2, [byte[]](1, 2, 3)); [IO.File]::WriteAllBytes($sp3, [byte[]](1, 2, 4))
    Check '2.5.0: Get-AppliedIconDest depends only on the content (same bytes -> same path, one changed byte -> other path)' ((Get-AppliedIconDest 'jpgpk' 'x' $sp1) -eq (Get-AppliedIconDest 'jpgpk' 'x' $sp2) -and (Get-AppliedIconDest 'jpgpk' 'x' $sp1) -ne (Get-AppliedIconDest 'jpgpk' 'x' $sp3) -and $null -eq (Get-AppliedIconDest 'jpgpk' 'x' (Join-Path $tmp 'nope.ico')) -and $null -eq (Get-AppliedIconDest '../x' 'x' $sp1))
    # the server now has 2.4.0 with .jpg tiles; the local pack.json / index.json are still 2.1.0 and $stale is the old in-memory object
    New-FxTilePack '2.4.0' '.jpg'
    $script:webLog.Clear(); $script:linkCalls.Clear()
    $localVerBefore = (JPack).Version
    $staleLinks3 = @(Get-Matches -Pack $stale -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = "$pA1,0" }))
    $rI = Apply-Pack -Pack $stale -Items $staleLinks3
    $wl = @($script:webLog)
    $iPos = -1; $mPos = -1; $fPos = -1
    for ($q = 0; $q -lt $wl.Count; $q++) {
        if ($iPos -lt 0 -and $wl[$q] -match 'index\.json') { $iPos = $q }
        if ($mPos -lt 0 -and $wl[$q] -match 'jpgpk/pack\.json') { $mPos = $q }
        if ($fPos -lt 0 -and $wl[$q] -match '/(icons|tiles|tiles_noname)/') { $fPos = $q }
    }
    Check '2.5.0: stale apply (icons): index.json and pack.json are fetched BEFORE the first file, the pack on disk is now 2.4.0' ($localVerBefore -eq '2.1.0' -and $iPos -ge 0 -and $mPos -gt $iPos -and $fPos -gt $mPos -and (JPack).Version -eq '2.4.0')
    $pA2 = [string]$script:linkCalls[$script:linkCalls.Count - 1][1]
    Check '2.5.0: stale apply (icons): changed=1 (new content -> new path), shortcut points to the new copy, old copy removed' ($rI.Changed -eq 1 -and $rI.Same -eq 0 -and $rI.Failed -eq 0 -and $pA2 -ne $pA1 -and $pA2 -like '*chrome.????????.ico' -and (Test-Path -LiteralPath $pA2) -and -not (Test-Path -LiteralPath $pA1) -and (Get-Content -LiteralPath $nowLnk -Raw).Trim() -eq "ICON=$pA2,0" -and (Read-State)['Applied'].Version -eq '2.4.0')
    $rT = Apply-Start11Tiles -Pack $stale -Items $staleTiles -NoReload
    $dT2 = Get-S11Value $ct 'Chrome'
    Check '2.5.0: stale apply (tiles): the 2.1.0 .png matches are re-matched to the fresh 2.4.0 pack, applied .jpg tiles, changed > 0, old .png removed' ($rT.Changed -gt 0 -and $rT.Failed -eq 0 -and $dT2 -like '*chrome.????????.jpg' -and $dT2 -ne $dT1 -and (Test-Path -LiteralPath $dT2) -and -not (Test-Path -LiteralPath $dT1) -and (Read-State)['Tiles'].Version -eq '2.4.0')
    $rT2 = Apply-Start11Tiles -Pack $stale -NoReload
    Check '2.5.0: tiles applied again -> nothing changes (Same, same paths)' ($rT2.Changed -eq 0 -and $rT2.Same -ge 1 -and (Get-S11Value $ct 'Chrome') -eq $dT2)
    # cleanup of older copies: only unreferenced copies of the same id inside applied\<pack>\
    $apDir = Join-Path $script:SI_AppliedDir 'jpgpk'
    $oldA = Join-Path $apDir 'chrome.deadbeef.ico'; $oldB = Join-Path $apDir 'chrome.cafebabe.ico'; $otherId = Join-Path $apDir 'telegram.deadbeef.ico'; $foreign = Join-Path $apDir 'notes.txt'
    foreach ($f in @($oldA, $oldB, $otherId, $foreign)) { [IO.File]::WriteAllBytes($f, [byte[]](9)) }
    $refLnk = New-Lnk $lnkDir 'Uses old copy' "$oldB,0"
    $outsideIco = Join-Path $tmp 'outside_applied/chrome.deadbeef.ico'; New-Item -ItemType Directory -Path (Split-Path $outsideIco) -Force | Out-Null; [IO.File]::WriteAllBytes($outsideIco, [byte[]](9))
    $nClean = Clear-StaleAppliedIcons 'jpgpk' @($pA2)
    Check '2.5.0: cleanup removes the old unreferenced copy of the same id, keeps the current one, the copy a shortcut still uses, other ids, foreign files and anything outside applied\' ($nClean -eq 1 -and -not (Test-Path -LiteralPath $oldA) -and (Test-Path -LiteralPath $oldB) -and (Test-Path -LiteralPath $pA2) -and (Test-Path -LiteralPath $otherId) -and (Test-Path -LiteralPath $foreign) -and (Test-Path -LiteralPath $outsideIco))
    Remove-Item -LiteralPath $refLnk -Force
    Check '2.5.0: cleanup of an unsafe pack id, an empty list or an unknown pack does nothing' ((Clear-StaleAppliedIcons '../jpgpk' @($pA2)) -eq 0 -and (Clear-StaleAppliedIcons 'jpgpk' @()) -eq 0 -and (Clear-StaleAppliedIcons 'nopack' @($pA2)) -eq 0 -and (Test-Path -LiteralPath $oldB))
    # an unreadable shortcut -> we do not know what it points to -> delete nothing, one log line
    $keepWsh = $script:SI_Wsh
    $badWsh = New-Object psobject; $badWsh | Add-Member ScriptMethod CreateShortcut { param($p) throw 'COM error (mock)' }
    $script:SI_Wsh = $badWsh
    $cleanLog = New-Object System.Collections.ArrayList
    Set-EngineLogHandler { param($m) [void]$script:cleanLog.Add([string]$m) }
    try { $nBad = Clear-StaleAppliedIcons 'jpgpk' @($pA2) } finally { Set-EngineLogHandler $null; $script:SI_Wsh = $keepWsh }
    Check '2.5.0: cleanup with an unreadable shortcut deletes nothing (returns 0, old copy stays) and logs one line about it' ($nBad -eq 0 -and (Test-Path -LiteralPath $oldB) -and @($cleanLog | ? { $_ -match 'прежние копии иконок не удалены: не прочитано ярлыков' }).Count -eq 1)
    $nClean2 = Clear-StaleAppliedIcons 'jpgpk' @($pA2)
    Check '2.5.0: once nothing references it, the old copy goes too' ($nClean2 -eq 1 -and -not (Test-Path -LiteralPath $oldB))
    # backup keeps working with applied copies
    $bk = Load-Backup
    Check '2.5.0: backup keeps the original icon of the shortcut (first one)' ($bk.ContainsKey($nowLnk) -and $bk[$nowLnk].Icon -eq 'C:\Chrome\chrome.exe,0')
    # older-version path (shortcut still on an older copy) is not Already -> re-applied once
    $mOld = @(Get-Matches -Pack (JPack) -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = "$pA1,0" }))
    $mCur = @(Get-Matches -Pack (JPack) -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = "$pA2,0" }))
    Check '2.5.0: a shortcut on an older copy (other sha8) is not Already; on the current copy it is' (-not $mOld[0].Already -and $mCur[0].Already)
    # Update-Packs (silent refresh and the «Обновить паки» button): index + every manifest + preview, no icons / tiles
    New-FxTilePack '2.6.0' '.jpg'
    $script:webLog.Clear()
    $ruAll = Update-Packs -BaseUrl $base
    Check '2.5.0: Update-Packs refreshes the stale manifest (card shows 2.6.0), requests no icon / tile files' ($ruAll.Ok -and (JPack).Version -eq '2.6.0' -and (FileReqs).Count -eq 0 -and @($script:webLog | ? { $_ -match 'jpgpk/pack\.json' }).Count -eq 1)
    $bdir = Split-Path -Parent $engineScript
    $glxTxt5 = [IO.File]::ReadAllText((Join-Path $bdir 'Glyphix.ps1'), [Text.Encoding]::UTF8)
    Check '2.5.0: Glyphix.ps1 starts the silent refresh on every start (Start-Initial) in its own runspace; the button runs Update-Packs with visible status' ($glxTxt5 -match '(?s)function Start-Initial.*?Start-SilentRefresh' -and $glxTxt5 -match "Start-EngineJob[^\r\n]*Update-Packs" -and $glxTxt5 -match '(?s)function Invoke-Update.*?Update-Packs.*?Set-Status')
    # silent refresh: cooperative cancel (GUI sets Cancel when Apply / Undo / Uninstall starts) - nothing is written
    New-FxTilePack '2.7.0' '.jpg'
    $cancelCtl = [hashtable]::Synchronized(@{ Cancel = $true })
    $idxBefore = Get-FileSha256 (Join-Path $script:SI_PacksDir 'index.json'); $manBefore = Get-FileSha256 (Join-Path (Join-Path $script:SI_PacksDir 'jpgpk') 'pack.json'); $stBefore = (Read-State)['LastUpdate']
    $script:webLog.Clear()
    $rc = Update-Packs -BaseUrl $base -Cancel $cancelCtl
    Check '2.5.0: Update-Packs with Cancel set: Cancelled, nothing downloaded or written (index.json, pack.json, state.json unchanged)' ($rc.Cancelled -and -not $rc.Ok -and $rc.Downloaded -eq 0 -and (Get-FileSha256 (Join-Path $script:SI_PacksDir 'index.json')) -eq $idxBefore -and (Get-FileSha256 (Join-Path (Join-Path $script:SI_PacksDir 'jpgpk') 'pack.json')) -eq $manBefore -and (Read-State)['LastUpdate'] -eq $stBefore -and (JPack).Version -eq '2.6.0')
    $cancelCtl['Cancel'] = $false
    $rc2 = Update-Packs -BaseUrl $base -Cancel $cancelCtl
    Check '2.5.0: Update-Packs with Cancel cleared works as before (manifest 2.7.0 written)' ($rc2.Ok -and -not $rc2.PSObject.Properties['Cancelled'] -and (JPack).Version -eq '2.7.0')
    New-FxTilePack '2.8.0' '.jpg'
    $oneCancel = [hashtable]::Synchronized(@{ Cancel = $true })
    $ro = Update-OnePack $base (@((ConvertFrom-JsonBytes (Get-WebBytes ($base + 'index.json') 1048576)).packs | ? id -eq 'jpgpk')[0]) $false $oneCancel
    Check '2.5.0: Update-OnePack with Cancel: 0 files, pack.json not replaced' ($ro -eq 0 -and (JPack).Version -eq '2.7.0')
    Check '2.5.0: Glyphix.ps1: Apply / Undo / Uninstall wait for the silent refresh (Start-Bg -WaitSilent, WaitTimer, status), the silent refresh starts only when no operation runs and gets a Cancel flag' ($glxTxt5 -match '(?s)function Start-Bg.*?\$WaitSilent -and \$script:SilentJob.*?SilentCtl\[.Cancel.\] = \$true.*?T\.WaitSilent.*?WaitTimer\.Start' -and $glxTxt5 -match 'WaitSilent\s+= .Жду обновления паков…' -and $glxTxt5 -match '(?s)function Start-SilentRefresh.*?\$script:Job -or \$script:BgPending.*?Update-Packs -Cancel' -and $glxTxt5 -match 'Start-Bg -WaitSilent -Title \(\$script:T\.Applying -f' -and $glxTxt5 -match 'Start-Bg -WaitSilent -Title \$script:T\.Undoing' -and $glxTxt5 -match 'Start-Bg -WaitSilent -Title \$script:T\.Uninstalling' -and $glxTxt5 -match '(?s)function Step-BgPending.*?Receive-EngineJob.*?Start-Bg -Title')
    # URL tile ids are skipped everywhere
    $urlIds = @('https://www.geeks3d.com/discord/', 'http://example.com/x', 'ftp://host/a', 'mailto:me@x.org', 'HTTPS://UP.PER/')
    Check '2.5.0: Test-UrlTileId: http/https/ftp/mailto (any case) -> true; normal ids -> false' (@($urlIds | ? { Test-UrlTileId $_ }).Count -eq 5 -and -not (Test-UrlTileId 'Chrome') -and -not (Test-UrlTileId 'D:_Foo_bar.exe') -and -not (Test-UrlTileId 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App') -and -not (Test-UrlTileId ''))
    function Get-StartApps { @([pscustomobject]@{ Name = 'Discord (сайт)'; AppID = 'https://www.geeks3d.com/discord/' }, [pscustomobject]@{ Name = 'Google Chrome'; AppID = 'Chrome' }) }
    RegPut ($root + '\Start8\CustomTilesText') 'https://www.geeks3d.com/discord/' 'x'; RegPut ($root + '\Start8\CustomText') 'mailto:me@x.org' 'x'
    $cands5 = @(Get-Start11Candidates)
    Remove-Item function:Get-StartApps
    $script:fakeReg[($root + '\Start8\CustomTilesText').ToLowerInvariant()].Remove('https://www.geeks3d.com/discord/'); $script:fakeReg[($root + '\Start8\CustomText').ToLowerInvariant()].Remove('mailto:me@x.org')
    Check '2.5.0: Get-Start11Candidates skips URL ids (Get-StartApps and registry names), keeps the app' (@($cands5 | ? { (Test-UrlTileId ([string]$_.Id)) -or (Test-UrlTileId ([string]$_.AppId)) }).Count -eq 0 -and @($cands5 | ? Id -eq 'Chrome').Count -eq 1)
    $urlCands = @([pscustomobject]@{ Id = 'https://www.geeks3d.com/discord/'; Name = 'Discord'; Source = 'reg'; AppId = '' }, [pscustomobject]@{ Id = 'Chrome'; Name = 'Google Chrome'; Source = 'start'; AppId = 'Chrome' })
    $mUrl = @(Get-Start11Matches -Pack (JPack) -Candidates $urlCands)
    Check '2.5.0: Get-Start11Matches skips a URL id even when its name would match (Discord/Chrome)' ($mUrl.Count -eq 1 -and $mUrl[0].TileId -eq 'Chrome')
    $jp6 = JPack
    $urlItem = [pscustomobject]@{ TileId = 'https://www.geeks3d.com/discord/'; Name = 'Discord'; IconId = 'chrome'; IconName = 'Google Chrome'; TilePath = (($jp6.Icons | ? Id -eq 'chrome').TilePath); Auto = $false }
    $rUrl = Apply-Start11Tiles -Pack $jp6 -Items @($urlItem) -NoReload
    Check '2.5.0: Apply-Start11Tiles never writes a URL id (registry untouched, nothing counted)' ($rUrl.Changed -eq 0 -and $rUrl.Failed -eq 0 -and $null -eq (Get-S11Value $ct 'https://www.geeks3d.com/discord/'))
    # titles: the app name, not the raw id
    $tcs = @([pscustomobject]@{ Id = 'Telegram.TelegramDesktop'; Name = 'Telegram'; Source = 'start'; AppId = 'Telegram.TelegramDesktop' }, [pscustomobject]@{ Id = 'Chrome'; Name = ''; Source = 'reg'; AppId = '' })
    $mT = @(Get-Start11Matches -Pack (JPack) -Candidates $tcs)
    $tgM = $mT | ? TileId -eq 'Telegram.TelegramDesktop'; $chM = $mT | ? TileId -eq 'Chrome'
    Check '2.5.0: Get-TileTitle: Start name when known; no name -> the pack icon name; the raw id is never the title' ((Get-TileTitle $tgM) -eq 'Telegram' -and (Get-TileTitle $chM) -eq 'Google Chrome' -and (Get-TileTitle ([pscustomobject]@{ TileId = 'Raw.Id' })) -eq 'Raw.Id' -and (Get-TileTitle $tgM) -ne $tgM.TileId)
    $glxRowFn = [regex]::Match($glxTxt5, '(?s)function ConvertTo-PlanRowData \{.*?\r?\n\}').Value
    Check '3.0: plan rows show the app name from the plan (Name), never the raw tile id; URL tiles never reach the plan (the engine skips them in Get-Start11Matches)' ($glxRowFn -match 'Name = \[string\]\$e\.Name' -and $glxRowFn -notmatch 'TileId' -and (Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8) -match '(?s)function Get-Start11Matches.*?Test-UrlTileId')
    # locked icon cache: ie4uinit -show + SHCNE_ASSOCCHANGED, one short log line
    $keepIe = ${function:Invoke-Ie4uinit}; $keepSan = ${function:Send-AllNotify}; $keepGse = ${function:Get-SessionExplorer}
    $script:ieCalls = New-Object System.Collections.ArrayList
    function Invoke-Ie4uinit { [void]$script:ieCalls.Add('ie4uinit') }
    function Send-AllNotify { [void]$script:ieCalls.Add('notify') }
    function Get-SessionExplorer { return @([pscustomobject]@{}) }
    $icDb = Join-Path $env:LOCALAPPDATA 'IconCache.db'; [IO.File]::WriteAllBytes($icDb, [byte[]](1))
    function Remove-Item { param([string]$LiteralPath, [switch]$Force, [switch]$Recurse) throw 'locked' }
    $ieLog = New-Object System.Collections.ArrayList
    Set-EngineLogHandler { param($m) [void]$script:ieLog.Add([string]$m) }
    try { Restart-Explorer $true } finally { Microsoft.PowerShell.Management\Remove-Item function:Remove-Item; Set-EngineLogHandler $null }
    $ieLine = @($ieLog | ? { $_ -like '*ie4uinit*' })
    Check '2.5.0: locked icon cache -> SHChangeNotify + ie4uinit once each and ONE short log line' (($script:ieCalls -join ',') -eq 'notify,ie4uinit' -and $ieLine.Count -eq 1 -and $ieLine[0].Length -lt 140)
    $script:ieCalls.Clear(); Update-IconView -RestartExplorer $false -ClearCache $true
    Check '2.5.0: Update-IconView (any change) also asks Windows to refresh icons: SHChangeNotify + ie4uinit' (($script:ieCalls -join ',') -eq 'notify,ie4uinit')
    Remove-Item -LiteralPath $icDb -Force
    Set-Item function:Invoke-Ie4uinit $keepIe; Set-Item function:Send-AllNotify $keepSan; Set-Item function:Get-SessionExplorer $keepGse
    Check '2.5.0: version.txt is 2.5.0 or newer' ((Compare-AppVersion ([IO.File]::ReadAllText((Join-Path $bdir 'version.txt'))).Trim() '2.5.0') -ge 0)
    # full Undo: a shortcut pinned AFTER apply (it copied the applied path, no backup entry) keeps its applied copy; unreferenced copies go
    $pinLnk = New-Lnk $tbDir 'Google Chrome (pinned after apply)' "$pA2,0"
    $orphan = Join-Path $apDir 'telegram.0badf00d.ico'; [IO.File]::WriteAllBytes($orphan, [byte[]](7))
    $uP = Undo-All -NoTiles
    Check '2.5.0: full Undo restores the shortcut, keeps the applied copy a pinned shortcut without backup entry still uses, removes unreferenced copies' ($uP.Failed -eq 0 -and (Get-Content -LiteralPath $nowLnk -TotalCount 1) -eq 'ICON=C:\Chrome\chrome.exe,0' -and (Test-Path -LiteralPath $pA2) -and -not (Test-Path -LiteralPath $orphan) -and (Load-Backup).Count -eq 0)
    # applied from the cache because GitHub is unreachable: visible in the log and in the result; online -> the version is in the result, no warning
    $jpC = JPack; $verC = [string]$jpC.Version
    $cFail = @(Get-Matches -Pack $jpC -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = 'C:\Chrome\chrome.exe,0' }))
    $script:webOffline = $true
    $cacheLog = New-Object System.Collections.ArrayList
    Set-EngineLogHandler { param($m) [void]$script:cacheLog.Add([string]$m) }
    try { $syncOff = Sync-PackForApply -Id jpgpk -BaseUrl $base; $rOff = Apply-Pack -Pack $syncOff -Items $cFail } finally { Set-EngineLogHandler $null; $script:webOffline = $false }
    Check '2.5.0: offline apply from the cache: FromCache, version in the result, log says «Не удалось обновить пак с GitHub — применена сохранённая версия X», summary line carries name + version' ($syncOff.FromCache -and $rOff.FromCache -and $rOff.PackVersion -eq $verC -and @($cacheLog | ? { $_ -eq ('Не удалось обновить пак с GitHub — применена сохранённая версия ' + $verC) }).Count -eq 1 -and @($cacheLog | ? { $_ -match ('^Пак .* ' + [regex]::Escape($verC) + ': заменено \d+, уже стояли \d+') }).Count -eq 1)
    $syncOn = Sync-PackForApply -Id jpgpk -BaseUrl $base
    $rOn = Apply-Pack -Pack $syncOn -Items @(Get-Matches -Pack $syncOn -Shortcuts @([pscustomobject]@{ Name = 'Google Chrome'; Path = $nowLnk; Location = 'start'; Target = ''; Args = ''; Icon = 'C:\Chrome\chrome.exe,0' }))
    Check '2.5.0: online apply: FromCache is false, the result has the pack name and version (the GUI summary: «<пак> <версия>: заменено ..., уже стояли ...»)' (-not $syncOn.FromCache -and -not $rOn.FromCache -and $rOn.PackVersion -eq [string]$syncOn.Version -and $rOn.PackName -eq $syncOn.Name -and $glxTxt5 -match "ApplyDone\s+= '\{0\}: заменено \{1\}, уже стояли \{2\}'")
    [void](Undo-All -NoTiles)      # back to the original state for the checks below
    Remove-Item -LiteralPath $pinLnk -Force
    Remove-AppliedFiles -KeepReferenced
    Check '2.5.0: Remove-AppliedFiles -KeepReferenced with no references left removes applied\ entirely' (-not (Test-Path -LiteralPath $script:SI_AppliedDir))
    # clean up what this block created (the next block starts from the v4 state)
    Set-Item function:Set-LinkIcon $keepSLI
    Remove-Item -LiteralPath $script:SI_AppliedDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $nowLnk -Force -ErrorAction SilentlyContinue
    $null = Undo-Start11Tiles -NoReload
    New-FxTilePack '4.0.0' '.jpeg'
    [void](Update-Packs -BaseUrl $base); $jp = JPack
    [void](Install-Pack -Id jpgpk -BaseUrl $base -Parts $script:SI_AllParts)

    # --- иконка приложения из пака (id 'glyphix') ---
    $fbIco = Join-Path $tmp 'assets_app.ico'; [IO.File]::WriteAllBytes($fbIco, [byte[]](0))
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue
    Check 'AppIcon: no state -> fallback assets\app.ico' ((Get-AppIconPath $fbIco) -eq $fbIco)
    [void](Install-Pack -Id jpgpk -BaseUrl $base)
    $ra = Apply-Pack -Pack $jp -Items @()
    $gIco = (($jp.Icons | ? Id -eq 'glyphix').IcoPath)
    Check 'AppIcon: Apply-Pack stores the pack icon "glyphix" in state.json' ((Read-State)['AppIcon'] -eq $gIco -and (Get-Content -LiteralPath $script:SI_StateFile -Raw) -match 'AppIcon')
    Check 'AppIcon: Get-AppIconPath returns it (file exists, inside packs\)' ((Get-AppIconPath $fbIco) -eq $gIco)
    $stx = Read-State; $stx['AppIcon'] = (Join-Path $tmp 'evil.ico'); [IO.File]::WriteAllBytes($stx['AppIcon'], [byte[]](0)); Save-State $stx
    Check 'AppIcon: path outside packs\ in state.json is ignored -> fallback' ((Get-AppIconPath $fbIco) -eq $fbIco)
    $stx['AppIcon'] = (Join-Path $script:SI_PacksDir 'jpgpk/icons/nope.ico'); Save-State $stx
    Check 'AppIcon: missing file -> fallback' ((Get-AppIconPath $fbIco) -eq $fbIco)
    $stx['AppIcon'] = $gIco; Save-State $stx
    Check 'AppIcon: Get-PackAppIcon is $null for a pack without glyphix, and Apply-Pack of it clears AppIcon' ($null -eq (Get-PackAppIcon @(Get-Packs | ? Id -eq 'azure')[0]) -and ((Apply-Pack -Pack @(Get-Packs | ? Id -eq 'azure')[0] -Items @()) -ne $null) -and -not (Read-State).ContainsKey('AppIcon') -and (Get-AppIconPath $fbIco) -eq $fbIco)
    $ra = Apply-Pack -Pack $jp -Items @()
    $stx = Read-State; $stx['Applied'] = @{ PackId = 'jpgpk' }; Save-State $stx
    [void](Undo-All)
    Check 'AppIcon: Undo-All clears AppIcon from state.json' (-not (Read-State).ContainsKey('AppIcon'))
} catch { Check "2.3.0 jpg/app icon section crashed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" $false }
finally {
    $script:fxEntries.Remove('jpgpk')
    Publish-Fx
    if (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'jpgpk')) { Remove-Item -LiteralPath (Join-Path $script:SI_PacksDir 'jpgpk') -Recurse -Force }
    if ($jIdxBytes) { [IO.File]::WriteAllBytes($jIdx, $jIdxBytes) }
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue
    if ($stBytes) { [IO.File]::WriteAllBytes($script:SI_StateFile, $stBytes) }
    if (Test-Path -LiteralPath $script:SI_S11Dir) { Remove-Item -LiteralPath $script:SI_S11Dir -Recurse -Force }
    if (Test-Path -LiteralPath $s11bk) { Remove-Item -LiteralPath $s11bk -Force }
    $script:fakeReg = $regSnap
}
# =====================================================================
# --- 2.4.0: автоиконки (auto.json, стилизатор, ICO, кандидаты, режимы, применение, откат) ---
# WPF, оболочка (IShellItemImageFactory) и GDI+ на Linux недоступны: исходная иконка и плитка подменяются моками, остальное - настоящий код
# =====================================================================
try {
    $auStBytes = if (Test-Path -LiteralPath $script:SI_StateFile) { [IO.File]::ReadAllBytes($script:SI_StateFile) } else { $null }
    $auRegSnap = @{}; foreach ($rk in @($script:fakeReg.Keys)) { $auRegSnap[$rk] = $script:fakeReg[$rk].Clone() }
    $realGetAutoSourceImage = ${function:Get-AutoSourceImage}; $realNewAutoTileFile = ${function:New-AutoTileFile}; $realSetLinkIcon = ${function:Set-LinkIcon}
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue
    Check 'Initialize-AutoNative compiles the stylizer (GlyphixAuto.AutoStyle)' ((Initialize-AutoNative) -and ('GlyphixAuto.AutoStyle' -as [type]) -and [GlyphixAuto.AutoStyle]::StyleVersion -eq $script:SI_AutoStyleVersion)
    $auGood = '{"schema":1,"style":"shadow","dark":"#04050b","mid":"#6a5cff","light":"#c3d0ff","rim":"#c3d0ff","glow":"#5a32ff","glow_px":8,"bg":["#0d1230","#020208"],"border":"#8fa2ff","title":"#ecf0ff"}'

    # ---------- C# 5 ----------
    function AuNoNewSyntax($c) { return ($c -notmatch '\$"' -and $c -notmatch '\?\.' -and $c -notmatch '=>' -and $c -notmatch 'nameof' -and $c -notmatch 'out var' -and $c -notmatch '\?\?=') }
    Check 'C# sources: no C# 6+ syntax by regex (no $"", ?., =>, nameof, out var)' ((AuNoNewSyntax $script:SI_AutoStyleCode) -and (AuNoNewSyntax $script:SI_AutoShellCode))
    $roslyn = 'Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree' -as [type]
    if ($roslyn) {
        $opt = [Microsoft.CodeAnalysis.CSharp.CSharpParseOptions]::new([Microsoft.CodeAnalysis.CSharp.LanguageVersion]::CSharp5)
        $errs = @(); foreach ($src in @($script:SI_AutoStyleCode, ($script:SI_AutoStyleCode + "`n" + $script:SI_AutoShellCode))) { $errs += @($roslyn::ParseText($src, $opt).GetDiagnostics() | Where-Object { $_.Severity -eq 'Error' }) }
        Check 'C# sources parse with LanguageVersion CSharp5 (Roslyn): 0 errors' ($errs.Count -eq 0)
    } else { 'SKIP  Roslyn is not available: C# 5 parse check' }
    Check 'Shell C#: IShellItemImageFactory GetImage with SIIGBF_ICONONLY|BIGGERSIZEOK (0x5), SHCreateItemFromParsingName, ExtractAssociatedIcon fallback, JPEG tile 3px border, Segoe UI Semibold' ($script:SI_AutoShellCode -match 'bcc18b79-ba16-442f-80c4-8a59c30c463b' -and $script:SI_AutoShellCode -match 'GetImage\(sz, 0x5' -and $script:SI_AutoShellCode -match 'SHCreateItemFromParsingName' -and $script:SI_AutoShellCode -match 'ExtractAssociatedIcon' -and $script:SI_AutoShellCode -match 'image/jpeg' -and $script:SI_AutoShellCode -match 'Segoe UI Semibold' -and $script:SI_AutoShellCode -match 'Pen\(Rgb\(border\), 3f\)')

    # ---------- auto.json: разбор и проверка ----------
    $a = ConvertFrom-AutoJson $auGood 'sha1'
    Check 'auto.json (example): parsed, colours lower-case, glow_px 8, bg 2 colours, flags false, Sha kept' ($a -and $a.Style -eq 'shadow' -and $a.Dark -eq '#04050b' -and $a.Mid -eq '#6a5cff' -and $a.Light -eq '#c3d0ff' -and $a.Glow -eq '#5a32ff' -and $a.GlowPx -eq 8 -and $a.Bg0 -eq '#0d1230' -and $a.Bg1 -eq '#020208' -and $a.Border -eq '#8fa2ff' -and $a.Title -eq '#ecf0ff' -and -not $a.Rainbow -and -not $a.Hud -and -not $a.Sticker -and $a.Pixelate -eq 0 -and $a.Sha -eq 'sha1')
    $a2 = ConvertFrom-AutoJson '{"dark":"#000000","mid":"#808080","light":"#FFFFFF"}'
    Check 'auto.json: only dark/mid/light -> defaults (rim=light, glow=mid, border=rim, title=light, glow_px 0, bg=[dark,#000000], style custom)' ($a2 -and $a2.Rim -eq '#ffffff' -and $a2.Glow -eq '#808080' -and $a2.Border -eq '#ffffff' -and $a2.Title -eq '#ffffff' -and $a2.GlowPx -eq 0 -and $a2.Bg0 -eq '#000000' -and $a2.Bg1 -eq '#000000' -and $a2.Style -eq 'custom')
    $a3 = ConvertFrom-AutoJson '{"schema":1,"dark":"#000000","mid":"#808080","light":"#ffffff","pixelate":16,"rainbow":true,"hud":true,"sticker":true,"future_field":{"x":1}}'
    Check 'auto.json: pixelate 16, rainbow/hud/sticker true, unknown fields ignored' ($a3 -and $a3.Pixelate -eq 16 -and $a3.Rainbow -and $a3.Hud -and $a3.Sticker)
    $bad = @(
        @('not JSON', '{oops'), @('array', '[1,2]'), @('empty', ''), @('schema 2', '{"schema":2,"dark":"#000000","mid":"#808080","light":"#ffffff"}'),
        @('no dark', '{"mid":"#808080","light":"#ffffff"}'), @('colour not hex', '{"dark":"red","mid":"#808080","light":"#ffffff"}'), @('3-digit hex', '{"dark":"#000","mid":"#808080","light":"#ffffff"}'),
        @('bad rim', '{"dark":"#000000","mid":"#808080","light":"#ffffff","rim":"x"}'), @('glow_px 100', '{"dark":"#000000","mid":"#808080","light":"#ffffff","glow_px":100}'),
        @('glow_px text', '{"dark":"#000000","mid":"#808080","light":"#ffffff","glow_px":"8"}'), @('glow_px 1.5', '{"dark":"#000000","mid":"#808080","light":"#ffffff","glow_px":1.5}'),
        @('glow_px negative', '{"dark":"#000000","mid":"#808080","light":"#ffffff","glow_px":-1}'), @('pixelate 1', '{"dark":"#000000","mid":"#808080","light":"#ffffff","pixelate":1}'),
        @('bg of 3', '{"dark":"#000000","mid":"#808080","light":"#ffffff","bg":["#000000","#111111","#222222"]}'), @('bg bad colour', '{"dark":"#000000","mid":"#808080","light":"#ffffff","bg":["#000000","blue"]}'),
        @('flag as string', '{"dark":"#000000","mid":"#808080","light":"#ffffff","rainbow":"yes"}'), @('style with space', '{"style":"a b","dark":"#000000","mid":"#808080","light":"#ffffff"}'))
    $badOk = @($bad | Where-Object { $null -eq (ConvertFrom-AutoJson $_[1]) -and $script:SI_AutoLastError })
    Check 'auto.json: 17 invalid variants are all rejected with a reason (no exception)' ($badOk.Count -eq $bad.Count)
    $afp = Join-Path $tmp 'auto_ok.json'; [IO.File]::WriteAllBytes($afp, [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes($auGood)))
    $afSha = Get-FileSha256 $afp
    Check 'Read-AutoParams: file with BOM + matching sha256 -> parsed, Sha = file sha' ((Read-AutoParams $afp $afSha).Sha -eq $afSha)
    Check 'Read-AutoParams: sha256 mismatch / missing file / > 64 KB -> $null' ($null -eq (Read-AutoParams $afp ('0' * 64)) -and $null -eq (Read-AutoParams (Join-Path $tmp 'none.json')) -and $null -eq (& { $big = Join-Path $tmp 'big.json'; [IO.File]::WriteAllBytes($big, (New-Object byte[] 70000)); Read-AutoParams $big }))

    # ---------- ключи: имя файла и кэш ----------
    $k1 = Get-AutoSafeKey 'Notepad++' 'C:\Program Files\N\n.exe|'; $k1b = Get-AutoSafeKey 'Notepad++' 'c:\program files\n\N.EXE|'; $k2 = Get-AutoSafeKey 'Notepad++' 'D:\other\n.exe|'; $k3 = Get-AutoSafeKey 'Календарь' ''; $k4 = Get-AutoSafeKey 'Мой Блокнот' ''
    Check 'Get-AutoSafeKey: stable (case of the target ignored), differs per target, only [a-z0-9_], Cyrillic names do not collide, <= 31 chars' ($k1 -eq $k1b -and $k1 -ne $k2 -and $k1 -match '^notepad_[0-9a-f]{10}$' -and $k3 -match '^app_[0-9a-f]{10}$' -and $k4 -match '^app_[0-9a-f]{10}$' -and $k3 -ne $k4 -and (Get-AutoSafeKey ('x' * 80) 'q').Length -le 31)
    $c1 = Get-AutoCacheKey 'ico' 'H1' 'A1'
    Check 'Get-AutoCacheKey: deterministic; changes with source hash, auto.json hash, kind, tile title and the style version' ($c1 -eq (Get-AutoCacheKey 'ico' 'H1' 'A1') -and $c1 -ne (Get-AutoCacheKey 'ico' 'H2' 'A1') -and $c1 -ne (Get-AutoCacheKey 'ico' 'H1' 'A2') -and $c1 -ne (Get-AutoCacheKey 'tile' 'H1' 'A1') -and (Get-AutoCacheKey 'tile' 'H1' 'A1' 'Имя') -ne (Get-AutoCacheKey 'tile' 'H1' 'A1' '') -and $c1 -match '^[0-9a-f]{64}$' -and $c1 -ne (& { $script:SI_AutoStyleVersion = 2; $r = Get-AutoCacheKey 'ico' 'H1' 'A1'; $script:SI_AutoStyleVersion = 1; $r }))
    $pth = Get-AutoPaths 'autopk' $k1
    Check 'Get-AutoPaths: %LOCALAPPDATA%\Glyphix\auto\<pack>\<key>.ico/.png/.jpg; unsafe pack id / key rejected' ($pth.Ico -eq (Join-Path (Join-Path $script:SI_AutoDir 'autopk') ($k1 + '.ico')) -and $script:SI_AutoDir -eq (Join-Path $script:SI_Home 'auto') -and $pth.Tile.EndsWith('.jpg') -and (& { try { [void](Get-AutoPaths '../x' $k1); $false } catch { $true } }) -and (& { try { [void](Get-AutoPaths 'autopk' '..\x'); $false } catch { $true } }))

    # ---------- настройки: выключатель и режимы (state.json) ----------
    Check 'Get-AutoEnabled: default on; Set-AutoEnabled $false persists and keeps other keys' ((Get-AutoEnabled) -and (& { $s0 = Read-State; $s0['Applied'] = @{ PackId = 'zz' }; Save-State $s0; Set-AutoEnabled $false; (-not (Get-AutoEnabled)) -and (Read-State)['Applied'].PackId -eq 'zz' }))
    Set-AutoEnabled $true
    Check 'Overrides: none by default; Native/Off stored in state.json; Auto removes the entry; AutoOverrides disappears when empty' ((Get-AutoOverrides).Count -eq 0 -and (& {
        Set-AutoOverride 'steam' 'Native'; Set-AutoOverride 'календарь' 'off'
        $o = Get-AutoOverrides; $raw = Get-Content -LiteralPath $script:SI_StateFile -Raw -Encoding UTF8
        $r1 = ($o.Count -eq 2 -and $o['steam'] -eq 'Native' -and $o['календарь'] -eq 'Off' -and $raw -match 'AutoOverrides' -and (Get-AutoMode 'steam' $o) -eq 'Native' -and (Get-AutoMode 'zzz' $o) -eq 'Auto')
        Set-AutoOverride 'steam' 'Auto'; Set-AutoOverride 'календарь' 'Auto'
        $r1 -and (Get-AutoOverrides).Count -eq 0 -and -not (Read-State).ContainsKey('AutoOverrides') }))
    $thr = $false; try { Set-AutoOverride 'x' 'Bogus' } catch { $thr = $true }
    $stj = Read-State; $stj['AutoOverrides'] = [pscustomobject]@{ a = 'Native'; b = 'Garbage'; c = 'Auto'; d = 'OFF' }; Save-State $stj
    $ovr = Get-AutoOverrides
    Check 'Overrides: unknown mode throws; garbage values in state.json are ignored, "Auto" entries dropped, names case-normalised' ($thr -and $ovr.Count -eq 2 -and $ovr['a'] -eq 'Native' -and $ovr['d'] -eq 'Off')
    Set-AutoOverride 'a' 'Auto'; Set-AutoOverride 'd' 'Auto'

    # ---------- пак с auto.json: pack.json 'auto', скачивание, старые паки ----------
    $auPackDir = Join-Path $script:SI_PacksDir 'autopk'
    function New-AutoFxPack([string]$autoText, [switch]$NoEntry, [string]$autoRel = 'auto.json') {
        $id = 'autopk'
        if (Test-Path -LiteralPath (Join-Path $script:fx "packs/$id")) { Remove-Item -LiteralPath (Join-Path $script:fx "packs/$id") -Recurse -Force }
        $ent = New-FxPack $id 'Auto Pack' @(@('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')), @('chrome', 'Google Chrome', 'apps', @('googlechrome', 'chrome'), @('chrome'))) '1.0.0'
        $mp = Join-Path $script:fx "packs/$id/pack.json"
        if (-not $NoEntry) {
            $ash = Add-FxFile "packs/$id/$autoRel" ([Text.Encoding]::UTF8.GetBytes($autoText))
            $mj = Get-Content -LiteralPath $mp -Raw -Encoding UTF8 | ConvertFrom-Json
            $mj | Add-Member -NotePropertyName auto -NotePropertyValue ([pscustomobject]@{ file = $autoRel; sha256 = $ash })
            [IO.File]::WriteAllText($mp, (ConvertTo-Json -InputObject $mj -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
        }
        $ent['manifest_sha256'] = Get-FileSha256 $mp
        $script:fxEntries[$id] = $ent
        Write-FxIndex @($script:fxEntries['shadow'], $script:fxEntries['azure'], $script:fxEntries['white'], $script:fxEntries['black'], $script:fxEntries[$id])
    }
    New-AutoFxPack $auGood
    [void](Update-Packs -BaseUrl $base)
    $apk = @(Get-Packs | ? Id -eq 'autopk')[0]
    Check 'Get-Packs: pack with "auto" in pack.json -> AutoDeclared, file counted in icons/auto parts, not yet downloaded (Auto $null)' ($apk.AutoDeclared -and $null -eq $apk.Auto -and $apk.AutoPath -like '*autopk*auto.json' -and $apk.PartFiles['auto'].Count -eq 1 -and ($apk.PartFiles['icons'] -contains $apk.AutoPath) -and $apk.State -eq 'none')
    $script:webLog.Clear()
    $gpa = Get-PackAuto $apk
    $autoReqs = @($script:webLog | Where-Object { $_ -like '*/packs/autopk/auto.json*' })
    Check 'Get-PackAuto: fetches ONLY auto.json (1 request, sha-verified), no icons/tiles; parsed' ($gpa -and $gpa.Style -eq 'shadow' -and $autoReqs.Count -eq 1 -and (FileReqs 'autopk').Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $auPackDir 'auto.json')) -and (Test-Path -LiteralPath (Join-Path $auPackDir '.synced_auto')))
    $apk = @(Get-Packs | ? Id -eq 'autopk')[0]; $script:webLog.Clear()
    Check 'After that Get-Packs exposes Auto (parsed from disk) and Get-PackAuto needs no network; icons of the pack are still not downloaded' ($apk.Auto -and $apk.Auto.Sha -eq (Get-FileSha256 (Join-Path $auPackDir 'auto.json')) -and (Get-PackAuto $apk).Style -eq 'shadow' -and $script:webLog.Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $auPackDir 'icons')))
    $shp = @(Get-Packs | ? Id -eq 'shadow')[0]; $script:webLog.Clear()
    Check 'Old pack (no "auto" in pack.json): AutoDeclared false, Get-PackAuto $null, no network, its file lists are unchanged' (-not $shp.AutoDeclared -and $null -eq (Get-PackAuto $shp) -and $script:webLog.Count -eq 0 -and $shp.PartFiles['auto'].Count -eq 0)
    $man = Get-Content -LiteralPath (Join-Path $auPackDir 'pack.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $fl = @(Get-PackFileList $auPackDir 'http://x/' $man)
    $flAuto = @($fl | Where-Object { $_.Rel -eq 'auto.json' })
    Check 'Get-PackFileList: auto.json listed once with its sha256, parts icons+auto; tiles-only list excludes it; auto-only list is just it' ($flAuto.Count -eq 1 -and $flAuto[0].Sha -eq $man.auto.sha256 -and $flAuto[0].Url -eq 'http://x/auto.json' -and @(Get-PackFileList $auPackDir 'http://x/' $man -Parts @('tiles') | Where-Object { $_.Rel -eq 'auto.json' }).Count -eq 0 -and @(Get-PackFileList $auPackDir 'http://x/' $man -Parts @('auto')).Count -eq 1 -and @(Get-PackFileList $auPackDir 'http://x/' $man -Parts @('icons') | Where-Object { $_.Rel -eq 'auto.json' }).Count -eq 1)
    $man2 = Get-Content -LiteralPath (Join-Path $auPackDir 'pack.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $badRels = @('../x.json', 'auto.exe', '/abs.json', 'a/../b.json', '.hidden.json', 'con.json')
    $rej = @($badRels | Where-Object { $man2.auto.file = $_; & { try { [void](Get-PackFileList $auPackDir 'http://x/' $man2); $false } catch { $true } } })
    Check 'Get-PackFileList: unsafe auto path (../, .exe, absolute, hidden, reserved name) is rejected like other pack files' ($rej.Count -eq $badRels.Count)
    $man2.auto.file = 'cfg/auto.json'
    Check 'Get-PackFileList: auto.json in a sub-folder is fine' (@(Get-PackFileList $auPackDir 'http://x/' $man2 | Where-Object { $_.Rel -eq 'cfg/auto.json' }).Count -eq 1)
    # полная установка: auto.json скачивается вместе с иконками
    Remove-Item -LiteralPath $auPackDir -Recurse -Force; [void](Update-Packs -BaseUrl $base); $script:webLog.Clear()
    [void](Install-Pack -Id autopk -BaseUrl $base)
    Check 'Install-Pack (icons+tiles): auto.json downloaded together with the pack and sha-verified; pack ready' ((Test-Path -LiteralPath (Join-Path $auPackDir 'auto.json')) -and @($script:webLog | Where-Object { $_ -like '*/packs/autopk/auto.json*' }).Count -eq 1 -and (@(Get-Packs | ? Id -eq 'autopk')[0]).Ready -and (@(Get-Packs | ? Id -eq 'autopk')[0]).Auto)
    # повреждённый auto.json: пак без автоиконок, исключения нет
    Remove-Item -LiteralPath $auPackDir -Recurse -Force; [void](Update-Packs -BaseUrl $base)
    $script:fxCorrupt = 'auto.json'
    $apk = @(Get-Packs | ? Id -eq 'autopk')[0]
    $badGet = $null; $thrBad = $false; try { $badGet = Get-PackAuto $apk } catch { $thrBad = $true }
    $script:fxCorrupt = ''
    Check 'Corrupt auto.json (sha mismatch): Get-PackAuto -> $null without exception, nothing saved' (-not $thrBad -and $null -eq $badGet -and -not (Test-Path -LiteralPath (Join-Path $auPackDir 'auto.json')))
    # auto.json есть, но не парсится: Auto $null, пак остаётся рабочим
    New-AutoFxPack '{"schema":1,"dark":"nope"}'; Remove-Item -LiteralPath $auPackDir -Recurse -Force; [void](Update-Packs -BaseUrl $base); [void](Install-Pack -Id autopk -BaseUrl $base)
    $apkBad = @(Get-Packs | ? Id -eq 'autopk')[0]
    Check 'auto.json with invalid content: pack still loads (icons), Auto $null, no auto items' ($apkBad.Ready -and $apkBad.AutoDeclared -and $null -eq $apkBad.Auto -and $apkBad.IconCount -eq 2 -and @(Get-Matches -Pack $apkBad -Shortcuts @([pscustomobject]@{ Name = 'Steam'; Path = 'C:\a\Steam.lnk'; Location = 'start'; Target = ''; Args = ''; Icon = '' }) -Auto).Count -eq 0)
    New-AutoFxPack $auGood; Remove-Item -LiteralPath $auPackDir -Recurse -Force; [void](Update-Packs -BaseUrl $base); [void](Install-Pack -Id autopk -BaseUrl $base)
    $apk = @(Get-Packs | ? Id -eq 'autopk')[0]

    # ---------- кандидаты: ярлыки ----------
    function AuS($name, $target = '', $arg = '', $loc = 'start', $icon = '', $path = $null) { [pscustomobject]@{ Name = $name; Path = $(if ($path) { $path } else { "C:\a\$name.lnk" }); Location = $loc; Target = $target; Args = $arg; Icon = $icon } }
    $auDir = Join-Path $tmp 'au_dir'; New-Item -ItemType Directory -Path $auDir -Force | Out-Null
    $aus = @(
        (AuS 'Telegram' 'C:\Telegram\Telegram.exe'), (AuS 'Notepad++' 'C:\Program Files\Notepad++\notepad++.exe' '' 'start'), (AuS 'Steam' 'C:\Steam\steam.exe' '' 'start'), (AuS 'Steam' 'C:\Steam\steam.exe' '' 'desktop' '' 'C:\d\Steam.lnk'),
        (AuS 'Mod Manager' 'C:\Mods\mm.exe' '' 'taskbar'), (AuS 'Календарь' '' ''),
        (AuS 'Uninstall Steam' 'C:\Steam\uninstall.exe'), (AuS 'Steam Help' 'C:\Steam\steam.exe' '-help'), (AuS 'README' 'C:\Steam\readme.txt'), (AuS 'Release Notes' 'C:\Steam\notes.exe'),
        (AuS 'Website' 'C:\x\site.url'), (AuS 'Моя справка' 'C:\x\h.exe'), (AuS 'Панель управления' 'C:\Windows\System32\control.exe'), (AuS 'Мышь' 'C:\Windows\System32\main.cpl'),
        (AuS 'Папка' 'C:\Windows\explorer.exe' 'shell:::{20D04FE0-3AEA-1069-A2D8-08002B30309D}'), (AuS 'Link' 'C:\x\a.exe' '' 'start' '' 'C:\a\Link.url'), (AuS 'Docs' 'C:\x\manual.pdf'), (AuS 'Web link' 'https://example.com/'),
        (AuS 'Some tool' 'C:\x\tool.exe' '/uninstall'), (AuS 'Windows Settings' '' 'ms-settings:display'), (AuS 'Dir link' $auDir), (AuS '!!!' 'C:\x\q.exe'), (AuS 'Rundll tool' 'C:\Windows\System32\rundll32.exe' 'x.dll,Y'), (AuS 'Setup MSI' 'C:\x\setup.msi'))
    $am = @(Get-Matches -Pack $apk -Shortcuts $aus -Auto)
    $autoNames = @($am | Where-Object { $_.Auto } | ForEach-Object { $_.Name } | Sort-Object)
    $expNames = (@('Notepad++', 'Steam', 'Steam', 'Mod Manager', 'Календарь') | Sort-Object) -join '|'
    Check 'Candidates: unmatched real apps are Auto (Notepad++, Steam x2, Mod Manager, UWP Календарь); pack-matched Telegram is a normal item (Auto false)' ((($autoNames -join '|') -eq $expNames) -and (($am | ? Name -eq 'Telegram').Auto -eq $false) -and (($am | ? Name -eq 'Telegram').IconId -eq 'telegram') -and $am.Count -eq 6)
    Check 'Candidates: junk is skipped (uninstaller, help/readme/release notes, .url target, справка, Control Panel, .cpl, explorer shell:::, .url shortcut, pdf, https, /uninstall, ms-settings, folder, empty name, rundll32, .msi)' ((@($aus | Where-Object { $_.Name -notin @('Telegram', 'Notepad++', 'Steam', 'Mod Manager', 'Календарь') } | Where-Object { $null -eq (Get-AutoSkipReason $_) -or $false }).Count -eq 0))
    Check 'Candidates: skip reasons are reported for junk and $null for real apps' ($null -eq (Get-AutoSkipReason (AuS 'Notepad++' 'C:\n.exe')) -and (Get-AutoSkipReason (AuS 'Uninstall X' 'C:\u.exe')) -and (Get-AutoSkipReason (AuS 'Help' 'C:\u.exe')) -and $null -eq (Get-AutoSkipReason (AuS 'Календарь')))
    $st1 = @($am | Where-Object { $_.Auto -and $_.Name -eq 'Steam' })
    Check 'Auto item: Group auto, IconId auto, ico/png under auto\autopk\<key>.*, same app in 2 folders = same files and same override key; Mode Auto; not Already' ($st1.Count -eq 2 -and $st1[0].Group -eq 'auto' -and $st1[0].IconId -eq 'auto' -and $st1[0].IcoPath -eq $st1[1].IcoPath -and $st1[0].IcoPath -like (Join-Path (Join-Path $script:SI_AutoDir 'autopk') 'steam_*.ico') -and $st1[0].PngPath -like '*.png' -and $st1[0].AutoKey -eq 'steam' -and $st1[1].AutoKey -eq 'steam' -and $st1[0].AutoMode -eq 'Auto' -and -not $st1[0].Already -and $st1[0].Path -ne $st1[1].Path)
    Check 'Without -Auto the list is exactly the pack matches (feature off = old behaviour); a pack without auto.json gives no auto items even with -Auto' (@(Get-Matches -Pack $apk -Shortcuts $aus).Count -eq 1 -and @(Get-Matches -Pack $shp -Shortcuts $aus -Auto | Where-Object { $_.Auto }).Count -eq 0 -and @(Get-Matches -Pack $shp -Shortcuts $aus -Auto).Count -eq @(Get-Matches -Pack $shp -Shortcuts $aus).Count)
    $ov = @{ 'steam' = 'Native'; 'календарь' = 'Off' }
    $am2 = @(Get-Matches -Pack $apk -Shortcuts $aus -Auto -Overrides $ov)
    Check 'Overrides: Native/Off apps stay in the list with their mode (Steam x2 Native, Календарь Off, others Auto); Telegram unaffected' (@($am2 | ? { $_.Auto -and $_.Name -eq 'Steam' -and $_.AutoMode -eq 'Native' }).Count -eq 2 -and ($am2 | ? Name -eq 'Календарь').AutoMode -eq 'Off' -and ($am2 | ? Name -eq 'Mod Manager').AutoMode -eq 'Auto' -and $am2.Count -eq 6)
    Set-AutoOverride 'modmanager' 'Native'
    Check 'Overrides are read from state.json when not passed (Mod Manager -> Native); Get-AutoAppKey = Get-Key(Name)' (((@(Get-Matches -Pack $apk -Shortcuts $aus -Auto | ? Name -eq 'Mod Manager'))[0]).AutoMode -eq 'Native' -and (Get-AutoAppKey 'Mod Manager') -eq 'modmanager')
    Set-AutoOverride 'modmanager' 'Auto'
    $auIco = (@($am | Where-Object { $_.Auto -and $_.Name -eq 'Notepad++' })[0]).IcoPath
    $am3 = @(Get-Matches -Pack $apk -Shortcuts @((AuS 'Notepad++' 'C:\Program Files\Notepad++\notepad++.exe' '' 'start' "$auIco,0")) -Auto)
    Check 'Already: a shortcut whose icon is our generated .ico is Already' ($am3[0].Already -and $am3[0].Auto)
    $am3x = @(Get-Matches -Pack $apk -Shortcuts @((AuS 'Notepad++' 'C:\Program Files\Notepad++\notepad++.exe' '' 'start' "$auIco,0")) -Auto -Overrides @{ (Get-AutoAppKey 'Notepad++') = 'Native' })
    Check 'Already is false when the app is set to Native' (-not $am3x[0].Already -and $am3x[0].AutoMode -eq 'Native')
    $grp = @(Get-MatchGroups $am @())
    Check 'Get-MatchGroups: apps first, the auto group after every pack group, ranked 90' ($grp.Count -eq 2 -and $grp[0].Group -eq 'apps' -and $grp[1].Group -eq 'auto' -and $grp[1].Rank -eq 90 -and $grp[1].Count -eq 5)

    # ---------- кандидаты: плитки Start11 ----------
    function AuC($id, $name, $aid, $src = 'start') { [pscustomobject]@{ Id = $id; Name = $name; Source = $src; AppId = $aid } }
    $auc = @((AuC 'Chrome' 'Google Chrome' 'Chrome'), (AuC 'Contoso.Notes_8wekyb3d8bbwe!App' 'Notes' 'Contoso.Notes_8wekyb3d8bbwe!App'), (AuC '{6D809377-6AF0-444B-8957-A3773F02200E}_Foo_foo.exe' 'Foo' '{6D809377-6AF0-444B-8957-A3773F02200E}\Foo\foo.exe'),
        (AuC 'ru.x.y' '' '' 'reg'), (AuC 'https://www.geeks3d.com/discord/' 'Discord web' 'https://www.geeks3d.com/discord/'), (AuC 'Uninstall_Foo' 'Uninstall Foo' 'Uninstall\Foo'), (AuC 'Foo_Help' 'Foo Help' 'Foo\Help'),
        (AuC 'Microsoft.Windows.ControlPanel' 'Control Panel' 'Microsoft.Windows.ControlPanel'), (AuC 'windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel' 'Settings' 'windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel'),
        ([pscustomobject]@{ Id = 'NoAppId'; Name = 'No AppId'; Source = 'start' }))
    $tm = @(Get-Start11Matches -Pack $apk -Candidates $auc -Auto)
    $tAuto = @($tm | Where-Object { $_.Auto })
    Check 'Tile candidates: Chrome matches the pack (Auto false); unmatched Notes and Foo are auto tiles; reg-only / URL / uninstall / help / Control Panel / Settings / no-AppId are skipped' ($tm.Count -eq 3 -and (($tm | ? TileId -eq 'Chrome').Auto -eq $false) -and (($tAuto | ForEach-Object { $_.Name } | Sort-Object) -join '|') -eq 'Foo|Notes')
    $tn = $tAuto | ? Name -eq 'Notes'
    Check 'Auto tile item: id auto_<key>, .jpg under auto\autopk, destination in start11 keeps .jpg, group auto, mode Auto, AppId kept' ($tn.IconId -match '^auto_notes_[0-9a-f]{10}$' -and $tn.TilePath -like '*auto*autopk*notes_*.jpg' -and (Get-Start11TileDest 'autopk' $tn.IconId $tn.TilePath) -like '*start11*autopk*auto_notes_*.jpg' -and $tn.Group -eq 'auto' -and $tn.AutoMode -eq 'Auto' -and $tn.AppId -eq 'Contoso.Notes_8wekyb3d8bbwe!App' -and $tn.IconName -eq 'авто')
    Check 'Tiles without -Auto: only the pack tile; pack without auto.json: no auto tiles' (@(Get-Start11Matches -Pack $apk -Candidates $auc).Count -eq 1 -and @(Get-Start11Matches -Pack $shp -Candidates $auc -Auto | Where-Object { $_.Auto }).Count -eq 0)
    $tmo = @(Get-Start11Matches -Pack $apk -Candidates $auc -Auto -Overrides @{ 'notes' = 'Off' })
    Check 'Tile override: Notes Off stays listed with mode Off' ((($tmo | ? Name -eq 'Notes').AutoMode -eq 'Off') -and (($tmo | ? Name -eq 'Foo').AutoMode -eq 'Auto'))
    Check 'Get-Start11Candidates carries the original AppID (with backslashes) for the shell:AppsFolder path' ((& { function Get-StartApps { @([pscustomobject]@{ Name = 'Foo'; AppID = '{6D809377-6AF0-444B-8957-A3773F02200E}\Foo\foo.exe' }) }; $cc = @(Get-Start11Candidates | Where-Object { $_.Name -eq 'Foo' }); Remove-Item function:Get-StartApps; $cc.Count -eq 1 -and $cc[0].AppId -eq '{6D809377-6AF0-444B-8957-A3773F02200E}\Foo\foo.exe' -and $cc[0].Id -eq '{6D809377-6AF0-444B-8957-A3773F02200E}_Foo_foo.exe' }))

    # ---------- источники иконки ----------
    $srcDir = Join-Path $tmp 'au_src'; New-Item -ItemType Directory -Path $srcDir -Force | Out-Null
    $sExe = Join-Path $srcDir 'app.exe'; $sIco = Join-Path $srcDir 'app.ico'; $sLnk = Join-Path $srcDir 'a.lnk'; $sCopy = Join-Path $srcDir 'copy.lnk'
    foreach ($f in @($sExe, $sIco, $sLnk, $sCopy)) { [IO.File]::WriteAllBytes($f, [byte[]](1)) }
    function AuK($srcs) { (@($srcs) | ForEach-Object { $_.Kind + ':' + (Split-Path -Leaf $_.Path) }) -join ',' }
    Check 'Sources: no explicit icon -> the target itself (no shortcut arrow), then the .lnk, then ExtractAssociatedIcon of the target' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = $sExe; Icon = '' }) @{})) -eq 'shell:app.exe,shell:a.lnk,file:app.exe')
    Check 'Sources: icon = existing .ico -> that .ico first' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = $sExe; Icon = "$sIco,0" }) @{})) -eq 'shell:app.ico,shell:a.lnk,shell:app.exe,file:app.exe')
    Check 'Sources: icon with index 3 of a dll -> the .lnk first (only the shell knows the right frame)' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = $sExe; Icon = 'C:\x\shell32.dll,3' }) @{})) -eq 'shell:a.lnk,shell:app.exe,file:app.exe')
    Check 'Sources: UWP shortcut without target -> only the .lnk' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = ''; Icon = '' }) @{})) -eq 'shell:a.lnk')
    $bkMap = @{ $sLnk = [pscustomobject]@{ Copy = $sCopy; Icon = 'C:\x\shell32.dll,3' } }
    $ourIco = (Get-AutoPaths 'autopk' 'steam_0123456789').Ico
    Check 'Sources after our replacement: the original icon comes from the backup copy, never from the .lnk (it now returns OUR icon)' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = $sExe; Icon = "$ourIco,0" }) $bkMap)) -eq 'shell:copy.lnk,shell:app.exe,file:app.exe')
    $sIcoBk = Join-Path $srcDir 'app_orig.ico'; [IO.File]::WriteAllBytes($sIcoBk, [byte[]](2))
    Check 'Sources: the app .ico itself was swapped earlier (it is in the backup map) -> the ORIGINAL is read from the backup copy, not the swapped file' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = $sExe; Icon = "$sIco,0" }) @{ $sIco = [pscustomobject]@{ Copy = $sIcoBk; Icon = $null } })) -eq 'shell:app_orig.ico,shell:a.lnk,shell:app.exe,file:app.exe')
    Check 'Sources: our icon and no backup -> no .lnk (target only, no restyling of a restyled icon)' ((AuK (Get-AutoLinkSources ([pscustomobject]@{ Path = $sLnk; Target = $sExe; Icon = "$ourIco,0" }) @{})) -eq 'shell:app.exe,file:app.exe')
    Check 'Tile sources: shell:AppsFolder\<AppID> (backslashes kept)' (@(Get-AutoTileSources ([pscustomobject]@{ AppId = '{6D80}\Foo\foo.exe' }))[0].Path -eq 'shell:AppsFolder\{6D80}\Foo\foo.exe' -and @(Get-AutoTileSources ([pscustomobject]@{ AppId = 'Contoso.Notes_x!App' }))[0].Kind -eq 'shell' -and @(Get-AutoTileSources ([pscustomobject]@{ AppId = '' })).Count -eq 0)

    # ---------- стилизатор: синтетическая иконка 256x256 ----------
    Add-Type -TypeDefinition @'
public static class AuScan {
    // число пикселей BGRA с каналами в диапазонах (R,G,B,A)
    public static int Count(byte[] p, int r0, int r1, int g0, int g1, int b0, int b1, int a0, int a1) {
        int n = 0;
        for (int i = 0; i + 3 < p.Length; i += 4) {
            if (p[i + 2] >= r0 && p[i + 2] <= r1 && p[i + 1] >= g0 && p[i + 1] <= g1 && p[i] >= b0 && p[i] <= b1 && p[i + 3] >= a0 && p[i + 3] <= a1) n++;
        }
        return n;
    }
    public static int[] Bbox(byte[] p, int w, int h, int aMin) {
        int x0 = w, y0 = h, x1 = -1, y1 = -1;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) if (p[(y * w + x) * 4 + 3] >= aMin) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; }
        return new int[] { x0, y0, x1, y1 };
    }
    public static int Distinct(byte[] p, int aMin) {
        System.Collections.Generic.HashSet<int> s = new System.Collections.Generic.HashSet<int>();
        for (int i = 0; i + 3 < p.Length; i += 4) if (p[i + 3] >= aMin) s.Add(p[i] | (p[i + 1] << 8) | (p[i + 2] << 16));
        return s.Count;
    }
    public static bool SameAsBgra(byte[] rgba, byte[] bgra) {
        if (rgba.Length != bgra.Length) return false;
        for (int i = 0; i < rgba.Length; i += 4) if (rgba[i] != bgra[i + 2] || rgba[i + 1] != bgra[i + 1] || rgba[i + 2] != bgra[i] || rgba[i + 3] != bgra[i + 3]) return false;
        return true;
    }
    public static byte[] Disc(int w, int r, int leftA, int rightA) {
        byte[] b = new byte[w * w * 4];
        for (int y = 0; y < w; y++) for (int x = 0; x < w; x++) {
            double dx = x - (w - 1) / 2.0, dy = y - (w - 1) / 2.0, d = System.Math.Sqrt(dx * dx + dy * dy);
            double cov = System.Math.Max(0.0, System.Math.Min(1.0, r - d + 0.5));
            if (cov <= 0) continue;
            int g = (int)System.Math.Max(20, System.Math.Min(235, 30 + (x - (w / 2 - r)) * 1.4));
            int a = x < w / 2 ? leftA : rightA, i = (y * w + x) * 4;
            b[i] = (byte)g; b[i + 1] = (byte)g; b[i + 2] = (byte)g; b[i + 3] = (byte)System.Math.Round(a * cov);
        }
        return b;
    }
}
'@
    function AuPx($arr, $x, $y, $w = 256) { $i = ($y * $w + $x) * 4; return @([int]$arr[$i + 2], [int]$arr[$i + 1], [int]$arr[$i], [int]$arr[$i + 3]) }    # R,G,B,A
    function New-AuParams([string]$rim = '#ff0000', [int]$glowPx = 0, [string]$glow = '#5a32ff') {
        $q = New-Object GlyphixAuto.AutoParams
        $q.Dark = 0x04050b; $q.Mid = 0x6a5cff; $q.Light = 0xc3d0ff; $q.Rim = (ConvertTo-AutoRgb $rim); $q.Glow = (ConvertTo-AutoRgb $glow); $q.GlowPx = $glowPx
        return $q
    }
    $disc = [AuScan]::Disc(256, 70, 255, 128)          # левая половина непрозрачна, правая - 50% (straight alpha), серый градиент по x
    $S = [GlyphixAuto.AutoStyle]
    $o0 = $S::Stylize($disc, 256, 256, (New-AuParams '#ff0000' 0), 256)
    Check 'Stylize: 256x256 BGRA out; corners fully transparent; deterministic (same input -> same bytes)' ($o0.Length -eq 256 * 256 * 4 -and (AuPx $o0 0 0)[3] -eq 0 -and (AuPx $o0 255 255)[3] -eq 0 -and ((Get-BytesSha256 $o0) -eq (Get-BytesSha256 ($S::Stylize($disc, 256, 256, (New-AuParams '#ff0000' 0), 256)))))
    $bb = [AuScan]::Bbox($o0, 256, 256, 8)
    Check 'Stylize: icon is fitted and centred with ~8% margin (+ the 2px rim): left/top ~ 17-24, right/bottom ~ 231-238, symmetric' ($bb[0] -ge 15 -and $bb[0] -le 24 -and $bb[2] -ge 231 -and $bb[2] -le 240 -and [Math]::Abs(($bb[0] + $bb[2]) - 255) -le 3 -and [Math]::Abs(($bb[1] + $bb[3]) - 255) -le 3)
    $pl = AuPx $o0 100 128; $pr = AuPx $o0 156 128
    Check 'Alpha preserved: opaque half stays 255, the 50% half stays ~128 (rim/glow never add alpha inside the shape)' ($pl[3] -eq 255 -and [Math]::Abs($pr[3] - 128) -le 2 -and (AuPx $o0 128 100)[3] -ge 126)
    Check 'Alpha: no stray alpha far from the icon (corner blocks 0..14 px are empty)' (([AuScan]::Count($o0, 0, 255, 0, 255, 0, 255, 1, 255)) -gt 5000 -and (AuPx $o0 5 5)[3] -eq 0 -and (AuPx $o0 128 6)[3] -eq 0 -and (AuPx $o0 6 128)[3] -eq 0)
    # цвета: все непрозрачные не-кайма пиксели внутри градиента dark..light (по каналам)
    $rimPx = [AuScan]::Count($o0, 215, 255, 0, 70, 0, 70, 100, 255)          # цвет каймы (красный) вне градиента (R <= 195)
    $sampled = 0; $outside = 0
    for ($yy = 36; $yy -lt 220; $yy += 3) { for ($xx = 30; $xx -lt 124; $xx += 3) {
        if ([Math]::Sqrt(($xx - 127.5) * ($xx - 127.5) + ($yy - 127.5) * ($yy - 127.5)) -gt 98) { continue }
        $q = AuPx $o0 $xx $yy; $sampled++
        if ($q[3] -ne 255 -or $q[0] -lt 3 -or $q[0] -gt 196 -or $q[1] -lt 4 -or $q[1] -gt 209 -or $q[2] -lt 10) { $outside++ }
    } }
    Check 'Duotone: every opaque interior pixel (sampled, 8 px away from the edge) is within the dark..mid..light gradient (R 04..c3, G 05..d0, B 0b..ff)' ($sampled -gt 400 -and $outside -eq 0)
    $dist = [AuScan]::Distinct($o0, 255)
    $dk = AuPx $o0 40 128; $lt = AuPx $o0 110 128
    Check 'Duotone: gradient is actually used (many shades; the dark side of the grey ramp is darker than the light side; both are blue-violet, not grey)' ($dist -gt 60 -and ($dk[0] + $dk[1] + $dk[2]) -lt ($lt[0] + $lt[1] + $lt[2]) -and $lt[2] -gt $lt[0] -and $dk[2] -ge $dk[1])
    Check 'Rim: 1-2 px outline in the rim colour (pure red here) exists outside the silhouette, none inside' ($rimPx -gt 250 -and $rimPx -lt 4000 -and (AuPx $o0 128 128)[0] -ne 255 -and (& { $leftRim = 0; for ($xx = 14; $xx -le 24; $xx++) { $q = AuPx $o0 $xx 128; if ($q[0] -gt 240 -and $q[1] -lt 15 -and $q[2] -lt 15 -and $q[3] -eq 255) { $leftRim++ } }; $leftRim -ge 1 -and $leftRim -le 3 }))
    Check 'Glow off (glow_px 0): nothing beyond the rim -> transparent 6 px outside the silhouette' ((AuPx $o0 ($bb[0] - 5) 128)[3] -eq 0 -and (AuPx $o0 128 ($bb[1] - 5))[3] -eq 0)
    $og = $S::Stylize($disc, 256, 256, (New-AuParams '#ff0000' 8 '#5a32ff'), 256)
    $bbg = [AuScan]::Bbox($og, 256, 256, 1)
    $gp = AuPx $og ($bb[0] - 5) 128
    Check 'Glow (glow_px 8): blurred halo in the glow colour outside the rim - alpha > 0, blue-dominant, fading with distance' ($gp[3] -gt 10 -and $gp[2] -gt $gp[0] -and $gp[2] -gt $gp[1] -and $bbg[0] -lt $bb[0] -and (AuPx $og ($bb[0] - 5) 128)[3] -gt (AuPx $og ($bb[0] - 11) 128)[3] -and (AuPx $og 100 128)[3] -eq 255 -and [Math]::Abs((AuPx $og 156 128)[3] - 128) -le 2)
    Check 'Glow does not shrink the icon: the shape itself is the same size when glow_px grows only by the margin (still centred, still inside the canvas)' ($bbg[0] -ge 0 -and $bbg[2] -le 255 -and [Math]::Abs(($bbg[0] + $bbg[2]) - 255) -le 3)
    $op = New-AuParams '#ff0000' 0; $op.Pixelate = 8
    $ox = $S::Stylize($disc, 256, 256, $op, 256)
    Check 'Pixelate 8: blocky (few distinct shades vs the smooth version), alpha still preserved on the opaque side' ([AuScan]::Distinct($ox, 255) -lt 40 -and [AuScan]::Distinct($ox, 255) -lt $dist -and (AuPx $ox 100 128)[3] -eq 255)
    Check 'Pixelate: neighbouring pixels inside a cell are identical (nearest upscaling), cell edges differ somewhere' ((AuPx $ox 90 128)[0] -eq (AuPx $ox 91 128)[0] -and (& { $diff = 0; for ($xx = 60; $xx -lt 200; $xx++) { if ((AuPx $ox $xx 128)[2] -ne (AuPx $ox ($xx + 1) 128)[2]) { $diff++ } }; $diff -ge 2 -and $diff -le 12 }))
    $or = New-AuParams '#ff0000' 0; $or.Rainbow = $true
    $orb = $S::Stylize($disc, 256, 256, $or, 256)
    $dom = @{ r = 0; g = 0; b = 0 }
    for ($yy = 40; $yy -lt 216; $yy += 4) { for ($xx = 30; $xx -lt 124; $xx += 4) { $q = AuPx $orb $xx $yy; if ($q[3] -ne 255) { continue }
        if ($q[0] -gt $q[1] + 30 -and $q[0] -gt $q[2] + 30) { $dom.r++ } elseif ($q[1] -gt $q[0] + 30 -and $q[1] -gt $q[2] + 30) { $dom.g++ } elseif ($q[2] -gt $q[0] + 30 -and $q[2] -gt $q[1] + 30) { $dom.b++ } } }
    Check 'Rainbow: hue sweep instead of duotone - red-, green- and blue-dominant pixels all present; alpha preserved; many more shades than the duotone' ($dom.r -gt 3 -and $dom.g -gt 50 -and $dom.b -gt 10 -and (AuPx $orb 100 128)[3] -eq 255 -and [AuScan]::Distinct($orb, 255) -gt $dist)
    $os = New-AuParams '#ff0000' 0; $os.Sticker = $true
    $osb = $S::Stylize($disc, 256, 256, $os, 256)
    Check 'Sticker: thick white outline (hundreds of white pixels) + soft dark drop shadow below; no rim colour' ([AuScan]::Count($osb, 250, 255, 250, 255, 250, 255, 255, 255) -gt 1000 -and [AuScan]::Count($osb, 0, 40, 0, 40, 0, 40, 20, 220) -gt 300 -and [AuScan]::Count($osb, 255, 255, 0, 0, 0, 0, 255, 255) -eq 0 -and (AuPx $osb 100 128)[3] -eq 255)
    $oh = New-AuParams '#ff0000' 0; $oh.Hud = $true
    $ohb = $S::Stylize($disc, 256, 256, $oh, 256)
    $lumRows = @(); for ($yy = 100; $yy -lt 116; $yy++) { $q = AuPx $ohb 100 $yy; $lumRows += ($q[0] + $q[1] + $q[2]) }
    Check 'HUD: scan lines - the brightness of consecutive rows alternates (periodic darker rows)' (($lumRows | Measure-Object -Maximum).Maximum -gt (($lumRows | Measure-Object -Minimum).Minimum * 1.25))
    # размеры и формы
    $big = $S::Stylize($disc, 256, 256, (New-AuParams '#ff0000' 8), 384)
    $sm = [AuScan]::Disc(16, 6, 255, 255)
    $osm = $S::Stylize($sm, 16, 16, (New-AuParams '#ff0000' 0), 256)
    $wide = New-Object byte[] (64 * 32 * 4); for ($i = 0; $i -lt $wide.Length; $i += 4) { $wide[$i] = 100; $wide[$i + 1] = 100; $wide[$i + 2] = 100; $wide[$i + 3] = 255 }
    $ow = $S::Stylize($wide, 64, 32, (New-AuParams '#ff0000' 0), 256); $bw = [AuScan]::Bbox($ow, 256, 256, 200)
    Check 'Stylize: canvas 384 gives 384x384; a 16x16 source is upscaled to the same fitted size; a 64x32 source keeps its 2:1 aspect and is centred' ($big.Length -eq 384 * 384 * 4 -and $osm.Length -eq 256 * 256 * 4 -and ([AuScan]::Bbox($osm, 256, 256, 200)[2] - [AuScan]::Bbox($osm, 256, 256, 200)[0]) -gt 180 -and [Math]::Abs((($bw[2] - $bw[0]) / [double]($bw[3] - $bw[1])) - 2.0) -lt 0.15 -and [Math]::Abs(($bw[1] + $bw[3]) - 255) -le 3)
    $empty = $S::Stylize((New-Object byte[] (32 * 32 * 4)), 32, 32, (New-AuParams), 256)
    $thrS = 0; foreach ($ca in @({ $S::Stylize($null, 1, 1, (New-AuParams), 256) }, { $S::Stylize((New-Object byte[] 4), 0, 1, (New-AuParams), 256) }, { $S::Stylize((New-Object byte[] 16), 2, 2, $null, 256) }, { $S::Stylize((New-Object byte[] 16), 2, 2, (New-AuParams), 4) })) { try { & $ca | Out-Null } catch { $thrS++ } }
    Check 'Stylize: an empty (fully transparent) source -> empty canvas; bad arguments throw' ($empty.Length -eq 256 * 256 * 4 -and [AuScan]::Count($empty, 0, 255, 0, 255, 0, 255, 1, 255) -eq 0 -and $thrS -eq 4)
    $pm = [byte[]](0, 0, 0, 0, 100, 100, 100, 255, 60, 40, 20, 128, 30, 20, 10, 128)       # предумноженный: цвет <= альфы, есть полупрозрачные
    $st8 = [byte[]](200, 10, 10, 128, 255, 255, 255, 255)
    $fx2 = $S::FixPremultiplied([byte[]]$pm.Clone())
    Check 'FixPremultiplied: detects premultiplied BGRA (colour <= alpha, semi-transparent present) and un-premultiplies; straight-alpha data is left alone; opaque-only data is left alone' ($S::LooksPremultiplied($pm) -and $fx2[8] -eq 120 -and $fx2[4] -eq 100 -and -not $S::LooksPremultiplied($st8) -and -not $S::LooksPremultiplied([byte[]](10, 10, 10, 255, 200, 200, 200, 255)) -and $S::HasContent($pm) -eq $false -and $S::HasContent($disc))

    # ---------- PNG и ICO ----------
    $script:auCrcT = New-Object 'long[]' 256
    for ($n = 0; $n -lt 256; $n++) { $c = [long]$n; for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = ([long]3988292384) -bxor ($c -shr 1) } else { $c = $c -shr 1 } }; $script:auCrcT[$n] = $c }
    function AuCrc([byte[]]$b, [int]$off, [int]$len) { $c = [long]4294967295; for ($i = 0; $i -lt $len; $i++) { $c = $script:auCrcT[($c -bxor $b[$off + $i]) -band 255] -bxor ($c -shr 8) }; return (($c -bxor [long]4294967295) -band [long]4294967295) }
    function AuBE([byte[]]$b, [int]$o) { return ([long]$b[$o] -shl 24) + ([long]$b[$o + 1] -shl 16) + ([long]$b[$o + 2] -shl 8) + [long]$b[$o + 3] }
    # независимый разбор PNG: подпись, все CRC, IHDR, склейка IDAT, zlib (заголовок + adler32), фильтр 0 -> RGBA
    function ConvertFrom-AuPng([byte[]]$b) {
        $sig = [byte[]](137, 80, 78, 71, 13, 10, 26, 10)
        for ($i = 0; $i -lt 8; $i++) { if ($b[$i] -ne $sig[$i]) { throw 'signature' } }
        $o = 8; $idat = New-Object IO.MemoryStream; $w = 0; $h = 0; $seenEnd = $false; $types = @()
        while ($o -lt $b.Length) {
            $len = [int](AuBE $b $o); $type = [Text.Encoding]::ASCII.GetString($b, $o + 4, 4)
            if ((AuCrc $b ($o + 4) ($len + 4)) -ne (AuBE $b ($o + 8 + $len))) { throw "crc $type" }
            if ($type -eq 'IHDR') { $w = [int](AuBE $b ($o + 8)); $h = [int](AuBE $b ($o + 12)); if ($b[$o + 16] -ne 8 -or $b[$o + 17] -ne 6) { throw 'not RGBA8' } }
            if ($type -eq 'IDAT') { $idat.Write($b, $o + 8, $len) }
            if ($type -eq 'IEND') { $seenEnd = $true }
            $types += $type; $o += 12 + $len
        }
        if (-not $seenEnd -or $o -ne $b.Length -or $types[0] -ne 'IHDR') { throw 'structure' }
        $z = $idat.ToArray()
        if ((($z[0] * 256 + $z[1]) % 31) -ne 0 -or ($z[0] -band 15) -ne 8) { throw 'zlib header' }
        $ds = New-Object IO.Compression.DeflateStream((New-Object IO.MemoryStream(, [byte[]]($z[2..($z.Length - 5)]))), [IO.Compression.CompressionMode]::Decompress)
        $raw = New-Object IO.MemoryStream; $ds.CopyTo($raw); $rawb = $raw.ToArray()
        $a = 1L; $bb2 = 0L; foreach ($x in $rawb) { $a = ($a + $x) % 65521; $bb2 = ($bb2 + $a) % 65521 }
        if ((($bb2 * 65536) + $a) -ne (AuBE $z ($z.Length - 4))) { throw 'adler32' }
        $stride = $w * 4 + 1; if ($rawb.Length -ne $stride * $h) { throw 'size' }
        $px = New-Object byte[] ($w * $h * 4)
        for ($y = 0; $y -lt $h; $y++) { if ($rawb[$y * $stride] -ne 0) { throw 'filter' }; [Array]::Copy($rawb, $y * $stride + 1, $px, $y * $w * 4, $w * 4) }
        return [pscustomobject]@{ W = $w; H = $h; Rgba = $px }
    }
    $png256 = $S::EncodePng($o0, 256, 256)
    $d256 = ConvertFrom-AuPng $png256
    Check 'EncodePng: valid PNG (signature, IHDR RGBA8 256x256, every chunk CRC, zlib + adler32 correct) and the decoded pixels equal the input exactly' ($d256.W -eq 256 -and $d256.H -eq 256 -and [AuScan]::SameAsBgra($d256.Rgba, $o0))
    $icoBytes = $S::MakeIco($o0, 256, [int[]]$script:SI_AutoIcoSizes)
    $cnt = [int]$icoBytes[4]
    Check 'ICO header: reserved 0, type 1, 7 images (16 24 32 48 64 128 256)' ($icoBytes[0] -eq 0 -and $icoBytes[1] -eq 0 -and $icoBytes[2] -eq 1 -and $icoBytes[3] -eq 0 -and $cnt -eq 7 -and $icoBytes[5] -eq 0 -and ($script:SI_AutoIcoSizes -join ',') -eq '16,24,32,48,64,128,256')
    $icoOk = $true; $icoSizes = @(); $prevEnd = 6 + 16 * $cnt
    for ($e = 0; $e -lt $cnt; $e++) {
        $o = 6 + 16 * $e
        $wd = [int]$icoBytes[$o]; $ht = [int]$icoBytes[$o + 1]; if ($wd -eq 0) { $wd = 256 }; if ($ht -eq 0) { $ht = 256 }; $bpp = [int]$icoBytes[$o + 6] + 256 * [int]$icoBytes[$o + 7]; $planes = [int]$icoBytes[$o + 4]
        $sz = [int](AuBE ([byte[]]@($icoBytes[$o + 11], $icoBytes[$o + 10], $icoBytes[$o + 9], $icoBytes[$o + 8])) 0); $off = [int](AuBE ([byte[]]@($icoBytes[$o + 15], $icoBytes[$o + 14], $icoBytes[$o + 13], $icoBytes[$o + 12])) 0)
        if ($off -ne $prevEnd -or $bpp -ne 32 -or $planes -ne 1 -or $wd -ne $ht) { $icoOk = $false }
        $frame = New-Object byte[] $sz; [Array]::Copy($icoBytes, $off, $frame, 0, $sz)
        try { $dec = ConvertFrom-AuPng $frame; if ($dec.W -ne $wd -or $dec.H -ne $wd) { $icoOk = $false }; $icoSizes += $dec.W } catch { $icoOk = $false }
        $prevEnd = $off + $sz
        if ($wd -eq 16) { $f16 = $dec }
        if ($wd -eq 128) { $f128 = $dec }
    }
    Check 'ICO entries: offsets contiguous, 32 bpp, 1 plane, width = height = the PNG frame size, each frame is a valid PNG, file ends right after the last frame' ($icoOk -and ($icoSizes -join ',') -eq '16,24,32,48,64,128,256' -and $prevEnd -eq $icoBytes.Length)
    Check 'ICO frames are real downscales (alpha kept: 16 px frame is empty in the corner, opaque in the middle; 128 px centre pixel is opaque)' ($f16.Rgba[3] -eq 0 -and $f16.Rgba[(8 * 16 + 5) * 4 + 3] -eq 255 -and $f128.Rgba[(64 * 128 + 40) * 4 + 3] -eq 255)
    $bi = $S::BuildIco([byte[][]]@(, $png256), [int[]]@(256))
    Check 'BuildIco: a 256 px frame is written as width/height 0' ($bi[6] -eq 0 -and $bi[7] -eq 0 -and $bi.Length -eq 22 + $png256.Length)
    $rz = $S::Resize($o0, 256, 256, 32, 32)
    Check 'Resize: area-average downscale keeps an opaque region opaque and the transparent background transparent' ((AuPx $rz 10 16 32)[3] -eq 255 -and (AuPx $rz 0 0 32)[3] -eq 0)

    # ---------- применение: исходные иконки - моки, всё остальное настоящее ----------
    $auImgA = [AuScan]::Disc(256, 70, 255, 255); $auImgB = [AuScan]::Disc(256, 90, 255, 255)
    $script:auImg = 'A'; $script:auSrcCalls = New-Object System.Collections.ArrayList; $script:auNoImg = @()
    function Get-AutoSourceImage { param($Sources)
        [void]$script:auSrcCalls.Add((@($Sources) | ForEach-Object { $_.Kind + ':' + $_.Path }) -join '|')
        $first = [string]@($Sources)[0].Path
        foreach ($nn in @($script:auNoImg)) { if ($nn -and $first -like "*$nn*") { return $null } }
        $px = if ($script:auImg -eq 'A') { $auImgA } else { $auImgB }
        return [pscustomobject]@{ Pixels = $px; W = 256; H = 256; Source = 'mock'; Hash = ('mock-' + $script:auImg) }
    }
    function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls.Add(@($Path, $Ico, $Index)); Set-Content -LiteralPath $Path -Value "ICON=$Ico,$Index"; return 'mock' }
    $script:SI_Wsh = $fakeWsh
    $auSt = New-Lnk $lnkDir 'Steam Client' 'C:\orig\steam.exe,0'
    $auNp = New-Lnk $lnkDir 'Notepad++' 'C:\orig\npp.exe,2'
    $auCal = New-Lnk $tbDir 'Календарь' ''
    $auTg = New-Lnk $lnkDir 'Telegram' 'C:\orig\tg.exe,0'
    $auLnks = @($auSt, $auNp, $auCal, $auTg)
    function AuScan2 { $list = foreach ($f in $script:auLnks) { [pscustomobject]@{ Name = [IO.Path]::GetFileNameWithoutExtension($f); Path = $f; Location = 'start'; Target = ''; Args = ''; Icon = ((Get-Content -LiteralPath $f -TotalCount 1) -replace '^ICON=', '') } }; return @($list) }
    [void](Install-Pack -Id autopk -BaseUrl $base)
    $apk = @(Get-Packs | ? Id -eq 'autopk')[0]
    $script:linkCalls.Clear(); Remove-Item -LiteralPath $script:SI_BackupFile -Force -ErrorAction SilentlyContinue
    $it1 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto)
    $r1 = Apply-Pack -Pack $apk -Items $it1
    $autoIts = @($it1 | Where-Object { $_.Auto })
    $icoFiles = @($autoIts | ForEach-Object { $_.IcoPath })
    Check 'Apply (auto): 3 auto + 1 pack icon changed; Auto=3; no failures; Set-LinkIcon got our .ico for each auto shortcut' ($r1.Changed -eq 4 -and $r1.Auto -eq 3 -and $r1.Failed -eq 0 -and @($script:linkCalls | Where-Object { $_[1] -in $icoFiles }).Count -eq 3 -and $autoIts.Count -eq 3)
    Check 'Apply (auto): files created in auto\autopk: .ico, .png preview, .ico.key; the .ico is a valid multi-size icon, the .png a valid 256 PNG' (@($icoFiles | Where-Object { (Test-Path -LiteralPath $_) -and (Test-Path -LiteralPath ($_ -replace '\.ico$', '.png')) -and (Test-Path -LiteralPath ($_ + '.key')) }).Count -eq 3 -and ([IO.File]::ReadAllBytes($icoFiles[0]))[2] -eq 1 -and (ConvertFrom-AuPng ([IO.File]::ReadAllBytes(($icoFiles[0] -replace '\.ico$', '.png')))).W -eq 256)
    $bk1 = Load-Backup
    Check 'Apply (auto): backup has the original icon of every auto shortcut (+ the pack one) - undo works exactly like for pack icons' ($bk1.Count -eq 4 -and $bk1[$auSt].Icon -eq 'C:\orig\steam.exe,0' -and $bk1[$auNp].Icon -eq 'C:\orig\npp.exe,2' -and $bk1[$auCal].Icon -eq '' -and (Test-Path -LiteralPath $bk1[$auSt].Copy))
    Check 'Apply (auto): the first apply read the NATIVE icon from the shortcut itself (no backup copy yet)' (($script:auSrcCalls | Where-Object { $_ -like "*shell:$auSt*" }).Count -ge 1)
    Check 'State: Applied counts auto items too' ((Read-State)['Applied'].PackId -eq 'autopk' -and (Read-State)['Applied'].Count -eq 4)
    $keyShaBefore = @($icoFiles | ForEach-Object { Get-FileSha256 $_ }); $script:linkCalls.Clear(); $script:auSrcCalls.Clear()
    $it2 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto)
    Check 'Re-scan after apply: auto shortcuts are Already (their icon is our .ico)' (@($it2 | Where-Object { $_.Auto -and $_.Already }).Count -eq 3)
    $r2 = Apply-Pack -Pack $apk -Items $it2
    Check 'Re-apply: nothing changes (Same=4, no Set-LinkIcon, files byte-identical = cache hit)' ($r2.Changed -eq 0 -and $r2.Same -eq 4 -and $script:linkCalls.Count -eq 0 -and (($icoFiles | ForEach-Object { Get-FileSha256 $_ }) -join ',') -eq ($keyShaBefore -join ','))
    Check 'Re-apply: the source of an already replaced shortcut is its BACKUP copy, never the shortcut (it would return our own icon)' (@($script:auSrcCalls | Where-Object { $_ -like "*shell:$auSt*" -and $_ -notlike "*backup*" }).Count -eq 0 -and @($script:auSrcCalls | Where-Object { $_ -like '*backup*' }).Count -ge 3)
    # исходная иконка приложения изменилась -> перегенерация без повторной записи в ярлык
    $script:auImg = 'B'; $script:linkCalls.Clear()
    $r3 = Apply-Pack -Pack $apk -Items $it2
    Check 'Source icon changed (app updated): files regenerated (new sha), counted as changed, shortcut not rewritten' ($r3.Changed -eq 3 -and $r3.Same -eq 1 -and $r3.Failed -eq 0 -and $script:linkCalls.Count -eq 0 -and (($icoFiles | ForEach-Object { Get-FileSha256 $_ }) -join ',') -ne ($keyShaBefore -join ','))
    $keyShaB = @($icoFiles | ForEach-Object { Get-FileSha256 $_ })
    $r3b = Apply-Pack -Pack $apk -Items $it2
    Check 'Then the cache is valid again (Same=4)' ($r3b.Changed -eq 0 -and $r3b.Same -eq 4)
    # auto.json изменился -> другой ключ кэша
    $apk2 = $apk.PSObject.Copy(); $apk2.Auto = ConvertFrom-AutoJson ($auGood -replace '#6a5cff', '#22cc88') 'newsha'
    $apk2 | Add-Member -NotePropertyName Synced -NotePropertyValue $true -Force; $apk2 | Add-Member -NotePropertyName SyncedParts -NotePropertyValue @('icons') -Force      # as if just loaded from disk after the sync: Apply-Pack does not re-read it
    $r4 = Apply-Pack -Pack $apk2 -Items $it2
    Check 'auto.json changed (different style/sha): all 3 auto icons regenerated with the new colours' ($r4.Changed -eq 3 -and (($icoFiles | ForEach-Object { Get-FileSha256 $_ }) -join ',') -ne ($keyShaB -join ','))
    $script:auImg = 'A'; $r4b = Apply-Pack -Pack $apk -Items $it2
    # файл иконки самого приложения (внутри LOCALAPPDATA) автоплитка не подменяет; два Apply подряд дают одни и те же файлы
    $swIco = Join-Path $ap 'au_swap_app.ico'; Set-Content -LiteralPath $swIco -Value 'ORIGAPP'
    $swLnk = New-Lnk $lnkDir 'Swap Tool' "$swIco,0"; $script:auLnks = @($swLnk)
    $itS = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto)
    $rS1 = Apply-Pack -Pack $apk -Items $itS
    $swFile = @($itS | Where-Object { $_.Auto })[0].IcoPath; $swSha1 = Get-FileSha256 $swFile; $swSrc1 = $script:auSrcCalls.Count
    $itS2 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto); $script:auSrcCalls.Clear()
    $rS2 = Apply-Pack -Pack $apk -Items $itS2
    Check 'Auto item whose icon is an app-owned .ico under LOCALAPPDATA: the app .ico is NOT overwritten or backed up (two Applies), the 2nd Apply changes nothing and the auto file is byte-identical' ($rS1.Changed -eq 1 -and $rS2.Changed -eq 0 -and $rS2.Same -eq 1 -and (Get-Content -LiteralPath $swIco) -eq 'ORIGAPP' -and -not (Load-Backup).ContainsKey($swIco) -and (Get-FileSha256 $swFile) -eq $swSha1 -and (Test-Path -LiteralPath $swLnk))
    $script:auLnks = @($auSt, $auNp, $auCal, $auTg)
    # режимы
    $mm = New-Lnk $lnkDir 'Mod Manager' 'C:\orig\mm.exe,0'; $mm2 = New-Lnk $lnkDir 'Other Tool' 'C:\orig\ot.exe,0'; $mm3 = New-Lnk $lnkDir 'Third Tool' 'C:\orig\tt.exe,0'
    $script:auLnks = @($mm, $mm2, $mm3)
    Set-AutoOverride 'modmanager' 'Native'
    $it5 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto)
    $script:linkCalls.Clear(); $r5 = Apply-Pack -Pack $apk -Items $it5
    Check 'Mode Native: that app is skipped (shortcut untouched, no files, no backup entry); the others are applied' ($r5.Changed -eq 2 -and $r5.AutoSkipped -eq 1 -and @($script:linkCalls | Where-Object { $_[0] -eq $mm }).Count -eq 0 -and (Get-Content -LiteralPath $mm -TotalCount 1) -eq 'ICON=C:\orig\mm.exe,0' -and -not (Load-Backup).ContainsKey($mm) -and -not (Test-Path -LiteralPath (@($it5 | ? Name -eq 'Mod Manager')[0]).IcoPath))
    # режим изменили ПОСЛЕ сканирования: Apply читает state.json в момент применения
    $mm4 = New-Lnk $lnkDir 'Late Tool' 'C:\orig\lt.exe,0'; $script:auLnks = @($mm4)
    $it6 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto)
    Set-AutoOverride 'latetool' 'Off'
    $script:linkCalls.Clear(); $r6 = Apply-Pack -Pack $apk -Items $it6
    Check 'Mode Off set after the scan: Apply re-reads state.json and skips the app (AutoSkipped 1, nothing written)' ($r6.Changed -eq 0 -and $r6.AutoSkipped -eq 1 -and $script:linkCalls.Count -eq 0 -and (Get-Content -LiteralPath $mm4 -TotalCount 1) -eq 'ICON=C:\orig\lt.exe,0')
    Set-AutoOverride 'latetool' 'Auto'; Set-AutoOverride 'modmanager' 'Auto'
    # сбой одного приложения не мешает остальным
    $script:auNoImg = @('Third Tool'); $script:auLnks = @($mm2, $mm3)
    $it7 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto)
    $script:linkCalls.Clear(); $r7 = Apply-Pack -Pack $apk -Items $it7
    Check 'One app without a readable icon: counted as failed, the other still applied; failed shortcut untouched' ($r7.Failed -eq 1 -and $r7.Same -eq 1 -and $script:linkCalls.Count -eq 0)
    $script:auNoImg = @()
    # -NoAuto и выключатель
    $script:auLnks = @($mm3); $script:linkCalls.Clear()
    $r8 = Apply-Pack -Pack $apk -NoAuto -Items @(Get-Matches -Pack $apk -Shortcuts (AuScan2))
    Set-AutoEnabled $false
    $items9 = @(Get-Matches -Pack $apk -Shortcuts (AuScan2) -Auto:(Get-AutoEnabled))
    Set-AutoEnabled $true
    Check 'Feature off: no -Auto -> only pack matches (here 0), Apply-Pack does nothing; state AutoIcons=false means the CLI/GUI pass no -Auto' ($r8.Changed -eq 0 -and $items9.Count -eq 0 -and $script:linkCalls.Count -eq 0)
    # откат
    $u = Undo-All
    Check 'Undo-All: every auto shortcut gets its original IconLocation back (path + index), the pack one too' ($u.Failed -eq 0 -and @($script:linkCalls | Where-Object { $_[0] -eq $auNp -and $_[1] -eq 'C:\orig\npp.exe' -and $_[2] -eq 2 }).Count -eq 1 -and @($script:linkCalls | Where-Object { $_[0] -eq $auSt -and $_[1] -eq 'C:\orig\steam.exe' -and $_[2] -eq 0 }).Count -eq 1 -and (Get-Content -LiteralPath $auNp -TotalCount 1) -eq 'ICON=C:\orig\npp.exe,2')
    Check 'Undo-All: after a full undo the auto\ folder with generated files is removed; backup empty' (-not (Test-Path -LiteralPath $script:SI_AutoDir) -and -not (Test-Path -LiteralPath $script:SI_BackupFile))
    Remove-AutoFiles
    New-Item -ItemType Directory -Path (Join-Path $script:SI_AutoDir 'x') -Force | Out-Null
    $stU = Read-State; $stU.Remove('Applied'); Save-State $stU
    Remove-AutoFiles
    Check 'Remove-AutoFiles: removes auto\ recursively (and is a no-op when it does not exist)' (-not (Test-Path -LiteralPath $script:SI_AutoDir) -and ($null -eq (Remove-AutoFiles)))
    foreach ($f in @($auSt, $auNp, $auCal, $auTg, $mm, $mm2, $mm3, $mm4)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }

    # ---------- плитки Start11: автоплитки в Apply-Start11Tiles (JPEG рисует GDI+ - мок) ----------
    RegPut ($script:SI_S11Root + '\Start8') 'Style' 'x'
    $script:auTileCalls = New-Object System.Collections.ArrayList; $script:auTileFail = @()
    function New-AutoTileFile { param($Item, $Auto, [string]$PackId, [bool]$NoName = $false)
        [void]$script:auTileCalls.Add(@($Item.Name, $NoName, $Auto.Style))
        if ($script:auTileFail -contains $Item.Name) { throw 'не удалось получить иконку приложения' }
        $pp = Get-AutoPaths $PackId ([string]$Item.SafeKey)
        Save-FileAtomic $pp.Tile ([Text.Encoding]::UTF8.GetBytes('JPEG|' + $Item.Name + '|' + $NoName))
        return 'generated'
    }
    Install-Pack -Id autopk -BaseUrl $base -Parts @('icons', 'tiles') | Out-Null
    $apk = @(Get-Packs | ? Id -eq 'autopk')[0]
    $ti = @(Get-Start11Matches -Pack $apk -Candidates $auc -Auto)
    $rt = Apply-Start11Tiles -Pack $apk -Items $ti -NoReload
    $tNotes = $ti | ? Name -eq 'Notes'; $tFoo = $ti | ? Name -eq 'Foo'
    $dNotes = Get-Start11TileDest 'autopk' $tNotes.IconId $tNotes.TilePath
    Check 'Apply-Start11Tiles: pack tile + 2 auto tiles applied (3 changed); auto .jpg generated first, copied to start11\autopk\auto_<key>.jpg, registry value = that path' ($rt.Changed -eq 3 -and $rt.Failed -eq 0 -and $script:auTileCalls.Count -eq 2 -and (Get-S11Value $ct 'Contoso.Notes_8wekyb3d8bbwe!App') -eq $dNotes -and (Test-Path -LiteralPath $dNotes) -and [IO.File]::ReadAllText($dNotes) -eq 'JPEG|Notes|False' -and $dNotes -like '*.jpg')
    $bkt = Load-S11Backup
    Check 'Apply-Start11Tiles: originals of the auto tiles are in start11.json backup (Absent) - undo restores them' ($bkt.ContainsKey('Contoso.Notes_8wekyb3d8bbwe!App') -and $bkt['Contoso.Notes_8wekyb3d8bbwe!App'].Absent)
    $script:auTileCalls.Clear()
    $ti2 = @(Get-Start11Matches -Pack $apk -Candidates $auc -Auto)
    Check 'Re-scan: auto tiles Already (registry + identical .jpg)' (@($ti2 | Where-Object { $_.Auto -and $_.Already }).Count -eq 2)
    $rt2 = Apply-Start11Tiles -Pack $apk -Items $ti2 -NoReload
    Check 'Re-apply tiles: Same=3, Changed=0' ($rt2.Same -eq 3 -and $rt2.Changed -eq 0)
    Set-AutoOverride 'notes' 'Native'; Set-AutoOverride 'foo' 'Off'
    $script:auTileCalls.Clear()
    $rt3 = Apply-Start11Tiles -Pack $apk -Items $ti2 -NoReload
    Check 'Tile modes: Native/Off are skipped at apply time (no generation for them), the pack tile is still handled' ($script:auTileCalls.Count -eq 0 -and $rt3.Total -eq 1 -and $rt3.Failed -eq 0)
    Set-AutoOverride 'notes' 'Auto'; Set-AutoOverride 'foo' 'Auto'
    $script:auTileFail = @('Foo'); $script:auTileCalls.Clear()
    $rt4 = Apply-Start11Tiles -Pack $apk -Items @(Get-Start11Matches -Pack $apk -Candidates $auc -Auto -NoName) -NoName -NoReload
    Check 'Tile generation failure for one app: Failed=1, the other auto tile still fine; -NoName reaches the generator (no caption)' ($rt4.Failed -eq 1 -and @($script:auTileCalls | Where-Object { $_[0] -eq 'Notes' -and $_[1] -eq $true }).Count -eq 1)
    $script:auTileFail = @()
    $ut = Undo-Start11Tiles -NoReload
    Check 'Undo-Start11Tiles removes the auto tile values and files' ($ut.Failed -eq 0 -and $null -eq (Get-S11Value $ct 'Contoso.Notes_8wekyb3d8bbwe!App') -and -not (Test-Path -LiteralPath $script:SI_S11Dir))
    $ri = Resolve-AutoTileItems $apk @($ti2 | Where-Object { -not $_.Auto }) $false
    Check 'Resolve-AutoTileItems: pack tiles pass through untouched' ($ri.Items.Count -eq 1 -and $ri.Failed -eq 0 -and $ri.Skipped -eq 0)
    Remove-AutoFiles

    # ---------- GUI / XAML / версия (статически) ----------
    $glxA = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1') -Raw -Encoding UTF8
    $xamlA = [xml](Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'MainWindow.xaml') -Raw -Encoding UTF8)
    $chkA = @($xamlA.SelectNodes('//*[@*[local-name()="Name"]]') | Where-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') -eq 'ChkAuto' })
    Check 'GUI: checkbox ChkAuto (default checked) exists in XAML and is looked up by Glyphix.ps1; text "Автоиконки для остальных приложений"; click saves AutoIcons and rescans' ($chkA.Count -eq 1 -and $chkA[0].IsChecked -eq 'True' -and $glxA -match "'ChkAuto'" -and $glxA -match "Auto\s+= 'Автоиконки для остальных приложений'" -and $glxA -match 'Set-AutoEnabled \(\[bool\]\$script:ui\.ChkAuto\.IsChecked\)')
    Check '3.0 GUI: apps without an icon in the pack (auto) are one row with the status «Нет в паке · авто»; scan passes -Auto and the checkbox; pictures «было» and auto previews come from a separate background job' ($glxA -match "StMissing\s+= 'Нет в паке · авто'" -and $glxA -match 'Get-AppPlan -VariantId \(\[string\]\$p\.Id\) -Options \$o' -and $glxA -match 'Auto = \[bool\]\$p\.Auto' -and $glxA -match 'function Start-RowThumbs' -and $glxA -match 'Start-EngineJob -EngineText \$script:EngineText -CodeDir \$script:Root -Params @\{ Id = \$VariantId; Items = \$items' -and $glxA -match 'New-AutoFiles \$item \$auto')
    Check '3.0 GUI: row pictures do not block the UI - separate job (not $script:Job), stopped before apply/undo/uninstall/rescan, results polled by a DispatcherTimer, decoded in small portions by Step-Thumbs' ($glxA -match '\$script:PrevTimer = New-Object System.Windows.Threading.DispatcherTimer' -and ([regex]::Matches($glxA, 'Stop-RowThumbs')).Count -ge 6 -and $glxA -notmatch 'PrevJob = \$script:Job' -and $glxA -match '(?s)function Step-Thumbs.*?-lt 4.*?-lt 8')
    Check 'CLI: -NoAuto switch, auto items listed and applied by default' ($glxA -match '\[switch\]\$NoAuto' -and $glxA -match '\$autoOn = \(\(-not \$NoAuto\) -and \(Get-AutoEnabled\)\)')
    $verA = ([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engineScript) 'version.txt'))).Trim()
    Check 'version.txt is 2.4.0 or newer' ((Compare-AppVersion $verA '2.4.0') -ge 0)
} catch { Check "2.4.0 auto icons section crashed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" $false }
finally {
    if ($realGetAutoSourceImage) { Set-Item -Path function:Get-AutoSourceImage -Value $realGetAutoSourceImage }
    if ($realNewAutoTileFile) { Set-Item -Path function:New-AutoTileFile -Value $realNewAutoTileFile }
    if ($realSetLinkIcon) { Set-Item -Path function:Set-LinkIcon -Value $realSetLinkIcon }
    $script:fxCorrupt = ''
    $script:fxEntries.Remove('autopk')
    Publish-Fx
    if (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'autopk')) { Remove-Item -LiteralPath (Join-Path $script:SI_PacksDir 'autopk') -Recurse -Force }
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue
    if ($auStBytes) { [IO.File]::WriteAllBytes($script:SI_StateFile, $auStBytes) }
    if (Test-Path -LiteralPath $script:SI_S11Dir) { Remove-Item -LiteralPath $script:SI_S11Dir -Recurse -Force }
    $script:fakeReg = $auRegSnap
    Remove-AutoFiles
}
# Undo-All: ошибка отката плиток считается ошибкой
$r = Apply-Start11Tiles -Pack $pk -NoReload
function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') throw 'denied' }
function Remove-S11Value { param([string]$Sub, [string]$Name) throw 'denied' }
$u = Undo-All
Check 'Undo-All: tile restore failure -> Failed>0, backup + PNGs kept' ($u.Failed -gt 0 -and (Test-Path -LiteralPath $s11bk) -and (Test-Path -LiteralPath (DestOf 'chrome')))
# Uninstall: PNG не удаляем, пока реестр не восстановлен
New-Item -ItemType Directory -Path $script:SI_PacksDir -Force | Out-Null; New-Item -ItemType Directory -Path $script:SI_AppDir -Force | Out-Null
function Get-AppShortcutPaths { @() }
$keepCwd2 = Get-Location
$ur = Uninstall-App
Check 'Uninstall aborts when tiles cannot be restored; PNGs, backup and packs kept' ($ur.Aborted -and (Test-Path -LiteralPath (DestOf 'chrome')) -and (Test-Path -LiteralPath $s11bk) -and (Test-Path -LiteralPath $script:SI_PacksDir))
function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') RegPut $Sub $Name $Data }
function Remove-S11Value { param([string]$Sub, [string]$Name) Remove-S11Value-Real $Sub $Name }
$script:order = New-Object System.Collections.ArrayList
$script:chromeDest = DestOf 'chrome'
$realSet = ${function:Set-S11Value}; $realRem = ${function:Remove-S11Value}
function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') [void]$script:order.Add('reg:' + (Test-Path -LiteralPath $script:chromeDest)); RegPut $Sub $Name $Data }
function Remove-S11Value { param([string]$Sub, [string]$Name) [void]$script:order.Add('reg:' + (Test-Path -LiteralPath $script:chromeDest)); Remove-S11Value-Real $Sub $Name }
$ur = Uninstall-App
Set-Location -LiteralPath $keepCwd2
Check 'Uninstall: registry restored while PNGs still exist, then PNGs removed' ($ur.Ok -and $script:order.Count -gt 5 -and (@($script:order | ? { $_ -ne 'reg:True' }).Count -eq 0) -and -not (Test-Path -LiteralPath $script:SI_S11Dir) -and (Get-S11Value $ct 'Chrome') -eq 'D:\old\chrome.png' -and -not (Test-Path -LiteralPath $s11bk))
# =====================================================================
# --- Undo: порядок stop -> реестр -> start, -NoReload не удаляет файлы при работающем Start11, вид значения ---
[void](Update-Packs -BaseUrl $base); [void](Install-Pack -Id shadow -BaseUrl $base); $pk = @(Get-Packs | ? Id -eq 'shadow')[0]          # предыдущий Uninstall стёр паки - скачиваем заново
function Mk($id) { $ic = (@($pk.Icons) | ? Id -eq 'discord')[0]; [pscustomobject]@{ TileId = $id; Name = ''; IconId = 'discord'; IconName = 'Discord'; TilePath = $ic.TilePath; Rule = 'name'; Already = $false } }
$script:fakeReg = @{}; $script:fakeKinds = @{}
RegPut ($root + '\Start8') 'Style' 'x'
RegPut $ct 'Exp.Tile' '%APPDATA%\old\exp.png'; $script:fakeKinds[(KindKey $ct 'Exp.Tile')] = 'ExpandString'
RegPut $ct 'Dw.Tile' 7
$script:procs = @([pscustomobject]@{ Id = 920001; Name = 'Start11_64'; Path = $s11exe; Args = '/tray "x y"' })
$script:stopped.Clear(); $script:started.Clear(); $script:evt.Clear(); $script:stopFails = @(); $script:startFails = $false
# значение не REG_SZ: Start11 не закрываем
$r = Apply-Start11Tiles -Pack $pk -Items @(Mk 'Dw.Tile')
Check 'Apply: only a non-string existing value -> Start11 not stopped, Failed=1, value untouched' ($r.Failed -eq 1 -and $r.Changed -eq 0 -and $script:stopped.Count -eq 0 -and $script:evt.Count -eq 0 -and $script:fakeReg[$ct.ToLowerInvariant()]['Dw.Tile'] -eq 7)
# String/ExpandString: вид сохраняется в start11.json
$r = Apply-Start11Tiles -Pack $pk -Items @((Mk 'Exp.Tile'), (Mk 'New.Tile'), (Mk 'Dw.Tile'))
$bj = @(Get-Content -LiteralPath $s11bk -Raw -Encoding UTF8 | ConvertFrom-Json)
Check 'Apply: Start11 stopped once with args kept for restart (stop ... start /tray "x y")' ($r.Changed -eq 2 -and $r.Failed -eq 1 -and (($script:evt -join ',') -eq 'stop,start') -and $script:started[0][1] -eq '/tray "x y"')
Check 'start11.json stores Kind: ExpandString for the original %APPDATA% value, String otherwise' (($bj | ? Id -eq 'Exp.Tile').Kind -eq 'ExpandString' -and ($bj | ? Id -eq 'Exp.Tile').Data -eq '%APPDATA%\old\exp.png' -and ($bj | ? Id -eq 'New.Tile').Absent -eq $true -and ($bj | ? Id -eq 'New.Tile').Kind -eq 'String')
Check 'Load-S11Backup: old entries without Kind load as String' ((& { $f = $script:SI_S11BackupFile; $old = Join-Path $tmp 'old_s11.json'; [IO.File]::WriteAllText($old, '[{"Id":"A","Absent":false,"Data":"x"}]'); $script:SI_S11BackupFile = $old; $m = Load-S11Backup; $script:SI_S11BackupFile = $f; $m['A'].Kind -eq 'String' }))
# Undo без -NoReload: stop -> реестр -> start
$script:procs = @([pscustomobject]@{ Id = 920002; Name = 'Start11_64'; Path = $s11exe; Args = '/tray' })
$script:stopped.Clear(); $script:started.Clear(); $script:evt.Clear()
$realSet2 = ${function:Set-S11Value}; $realRem2 = ${function:Remove-S11Value}
function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') [void]$script:evt.Add('reg:' + $Kind); & $realSet2 $Sub $Name $Data $Kind }
function Remove-S11Value { param([string]$Sub, [string]$Name) [void]$script:evt.Add('reg:del'); & $realRem2 $Sub $Name }
$u = Undo-Start11Tiles
Check 'Undo: Start11 stopped BEFORE registry writes and started AFTER (ExpandString restored as ExpandString)' ($u.Restored -eq 2 -and $u.Failed -eq 0 -and $script:evt[0] -eq 'stop' -and $script:evt[$script:evt.Count - 1] -eq 'start' -and (($script:evt -join ',') -match 'reg:ExpandString') -and ($script:evt -contains 'reg:del') -and $u.Reload.Ok -and $script:started[0][1] -eq '/tray')
Check 'Undo: ExpandString value and kind back, absent value deleted' ((Get-S11Value $ct 'Exp.Tile') -eq '%APPDATA%\old\exp.png' -and (Get-S11Kind $ct 'Exp.Tile') -eq 'ExpandString' -and $null -eq (Get-S11Value $ct 'New.Tile') -and -not $u.Kept)
Check 'Undo: backup + PNGs removed after proper restart' (-not (Test-Path -LiteralPath $s11bk) -and -not (Test-Path -LiteralPath $script:SI_S11Dir))
# Start11 не закрылся -> файлы остаются
$script:procs = @()
$r = Apply-Start11Tiles -Pack $pk -Items @((Mk 'Exp.Tile'), (Mk 'New.Tile')) -NoReload
$script:procs = @([pscustomobject]@{ Id = 920003; Name = 'Start11_64'; Path = $s11exe; Args = '' }); $script:stopFails = @(920003)
$script:stopped.Clear(); $script:started.Clear(); $script:evt.Clear()
$u = Undo-Start11Tiles
Check 'Undo: Start11 cannot be stopped -> values restored, but backup + PNGs kept' ($u.Restored -eq 2 -and $u.Kept -and (Test-Path -LiteralPath $s11bk) -and (Test-Path -LiteralPath $script:SI_S11Dir) -and $u.Hint -ne '' -and (Load-S11Backup).Count -eq 2)
$script:stopFails = @()
# Undo -NoReload при работающем Start11: ничего не удаляем и не трогаем процесс
$script:procs = @([pscustomobject]@{ Id = 920004; Name = 'Start11_64'; Path = $s11exe; Args = '' })
$script:stopped.Clear(); $script:started.Clear(); $script:evt.Clear()
$u = Undo-Start11Tiles -NoReload
Check 'Undo -NoReload, Start11 running: process untouched, PNGs + start11.json kept, hint' ($u.Restored -eq 2 -and $u.Kept -and $script:stopped.Count -eq 0 -and $script:started.Count -eq 0 -and (Test-Path -LiteralPath $s11bk) -and (Test-Path -LiteralPath (DestOf 'discord')) -and $u.Hint -ne '' -and (Read-State).ContainsKey('Tiles'))
# Undo -NoReload при незапущенном Start11: можно удалять
$script:procs = @()
$u = Undo-Start11Tiles -NoReload
Check 'Undo -NoReload, Start11 not running: files removed' ($u.Restored -eq 2 -and -not $u.Kept -and -not (Test-Path -LiteralPath $s11bk) -and -not (Test-Path -LiteralPath $script:SI_S11Dir))
# уже запущенный процесс с тем же путём второй раз не стартуем
$script:procs = @([pscustomobject]@{ Id = 920005; Name = 'Start11_64'; Path = $s11exe; Args = '' })
$script:keepAfterStop = $true; $script:started.Clear(); $script:stopped.Clear()
$rr = Restart-Start11
$script:keepAfterStop = $false
Check 'Restart-Start11: a process with that path already running -> not started again' ($script:started.Count -eq 0 -and $script:stopped.Count -ge 1)
Check 'Start-Start11Paths: plain string paths still accepted, started once' ((& { $script:procs = @(); $script:started.Clear(); [void](Start-Start11Paths @($s11exe)); $script:started.Count -eq 1 }))
Set-Item function:Set-S11Value $realSet2; Set-Item function:Remove-S11Value $realRem2

# --- откат общих ярлыков: решение о повышении (чистая функция) ---
$cr = @('/x/All Desktop', '/x/All Programs')
$rt = Get-UndoRoute -Paths @('/x/All Desktop/a.lnk', '/x/All Programs/Sub/b.lnk', '/u/Desktop/c.lnk') -IsAdmin $false -CommonRoots $cr
Check 'Get-UndoRoute: common entries + not admin -> Elevate (2 common, 1 user)' ($rt.Elevate -and $rt.CommonCount -eq 2 -and $rt.UserCount -eq 1)
Check 'Get-UndoRoute: admin -> no elevation' (-not (Get-UndoRoute -Paths @('/x/All Desktop/a.lnk') -IsAdmin $true -CommonRoots $cr).Elevate)
Check 'Get-UndoRoute: only user entries -> no elevation' (-not (Get-UndoRoute -Paths @('/u/Desktop/c.lnk', '/x/All Desktop2/z.lnk') -IsAdmin $false -CommonRoots $cr).Elevate)
Check 'Get-UndoRoute: empty backup / empty roots -> no elevation' ((-not (Get-UndoRoute -Paths @() -IsAdmin $false -CommonRoots $cr).Elevate) -and (-not (Get-UndoRoute -Paths @('/x/All Desktop/a.lnk') -IsAdmin $false -CommonRoots @()).Elevate))

# --- Undo-Routed: общие записи - через повышенный CLI, остальное и плитки - здесь ---
function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls.Add(@($Path, $Ico, $Index)); return 'mock' }
$realILC = ${function:Invoke-ElevatedCli}
$commonDir = Join-Path $lnkDir 'CommonSub'; New-Item -ItemType Directory -Path $commonDir -Force | Out-Null
$realCR = ${function:Get-CommonRootPaths}
function Get-CommonRootPaths { return @($script:commonDir) }
$realEP = ${function:Get-ElevationProblem}
function Get-ElevationProblem { return $null }       # на Linux владельца проводника нет; повышение имитируем флагом fakeAdmin
$cl = Join-Path $commonDir 'shared.lnk'; $ul = Join-Path $lnkDir 'mine.lnk'
Set-Content -LiteralPath $cl -Value 'x'; Set-Content -LiteralPath $ul -Value 'x'
$script:elevCalls = New-Object System.Collections.ArrayList; $script:elevMode = 'ok'
function Invoke-ElevatedCli { param([string[]]$CliArgs)
    [void]$script:elevCalls.Add($CliArgs -join ' ')
    if ($script:elevMode -eq 'cancel') { return [pscustomobject]@{ Started = $false; Cancelled = $true; ExitCode = -1 } }
    $script:fakeAdmin = $true; try { Undo-All -CommonOnly -NoReload | Out-Null } finally { $script:fakeAdmin = $false }
    return [pscustomobject]@{ Started = $true; Cancelled = $false; ExitCode = 0 }
}
function SeedBackup { [void](Update-Packs -BaseUrl $base); [void](Install-Pack -Id shadow -BaseUrl $base); $pk = @(Get-Packs | ? Id -eq 'shadow')[0]; $m = @{}; Backup-File $m $cl 'C:\o\shared.exe,1'; Backup-File $m $ul 'C:\o\mine.exe,2'
    $script:fakeReg = @{}; RegPut ($root + '\Start8') 'Style' 'x'; RegPut $ct 'Chrome' 'D:\old\chrome.png'
    Apply-Start11Tiles -Pack $pk -Items @((Mk 'Chrome')) -NoReload | Out-Null }
$script:procs = @()
SeedBackup
$script:linkCalls.Clear(); $script:elevCalls.Clear()
$u = Undo-Routed
Check 'Undo-Routed (not admin, common entry): one elevated CLI -Cli -Undo -NoTiles -CommonOnly' ($script:elevCalls.Count -eq 1 -and $script:elevCalls[0] -match '-Cli' -and $script:elevCalls[0] -match '-Undo' -and $script:elevCalls[0] -match '-NoTiles' -and $script:elevCalls[0] -match '-CommonOnly' -and $script:elevCalls[0] -match '-NoRestart')
Check 'Undo-Routed: both shortcuts restored, tiles restored in this process, no failures, backups gone' ($u.Failed -eq 0 -and $u.Restored -eq 1 -and $u.TilesRestored -eq 1 -and @($script:linkCalls | ? { $_[0] -eq $cl }).Count -eq 1 -and @($script:linkCalls | ? { $_[0] -eq $ul }).Count -eq 1 -and (Get-S11Value $ct 'Chrome') -eq 'D:\old\chrome.png' -and -not (Test-Path -LiteralPath $script:SI_BackupFile) -and -not (Test-Path -LiteralPath $s11bk))
# UAC отменён: общая запись остаётся в бэкапе, это Failed; пользовательское и плитки откатились
SeedBackup
$script:elevMode = 'cancel'; $script:linkCalls.Clear(); $script:elevCalls.Clear()
$u = Undo-Routed
Check 'Undo-Routed: UAC cancelled -> Failed>=1, common entry kept in backup, user entry + tiles restored' ($u.Failed -ge 1 -and (Load-Backup).ContainsKey($cl) -and -not (Load-Backup).ContainsKey($ul) -and $u.TilesRestored -eq 1 -and @($script:linkCalls | ? { $_[0] -eq $cl }).Count -eq 0)
# Uninstall при отмене UAC не стартует
New-Item -ItemType Directory -Path $script:SI_PacksDir -Force | Out-Null; New-Item -ItemType Directory -Path $script:SI_AppDir -Force | Out-Null
$ur = Uninstall-App
Check 'Uninstall: UAC cancelled for common shortcuts -> aborted, nothing deleted, backup kept' ($ur.Aborted -and (Test-Path -LiteralPath $script:SI_PacksDir) -and (Test-Path -LiteralPath $script:SI_AppDir) -and (Load-Backup).ContainsKey($cl))
# повторная попытка с согласием на UAC: Uninstall проходит этим же путём
$script:elevMode = 'ok'; $script:elevCalls.Clear()
function Get-AppShortcutPaths { @() }
$keepCwd3 = Get-Location
$ur = Uninstall-App
Set-Location -LiteralPath $keepCwd3
Check 'Uninstall: same elevated path, UAC accepted -> Ok, backup empty, app removed' ($ur.Ok -and -not $ur.Aborted -and $script:elevCalls.Count -eq 1 -and -not (Test-Path -LiteralPath $script:SI_BackupFile) -and -not (Test-Path -LiteralPath $script:SI_AppDir))
# администратор: повышение не нужно
SeedBackup
$script:fakeAdmin = $true; $script:elevCalls.Clear(); $script:linkCalls.Clear()
$u = Undo-Routed
$script:fakeAdmin = $false
Check 'Undo-Routed as admin: no elevated child, everything restored here' ($script:elevCalls.Count -eq 0 -and $u.Failed -eq 0 -and $u.Restored -eq 2)
# Undo-All -CommonOnly / -SkipCommon / -NoTiles
SeedBackup
$u = Undo-All -SkipCommon -NoTiles
Check 'Undo-All -SkipCommon -NoTiles: user entry only, common stays, tiles untouched' ($u.Restored -eq 1 -and $u.CommonPending -eq 1 -and (Load-Backup).ContainsKey($cl) -and (Test-Path -LiteralPath $s11bk))
$u = Undo-All -CommonOnly
Check 'Undo-All -CommonOnly: common entry only, tiles untouched' ($u.Restored -eq 1 -and -not (Load-Backup).ContainsKey($cl) -and (Test-Path -LiteralPath $s11bk))
$u = Undo-All
Check 'Undo-All: remaining tiles restored' ($u.TilesRestored -eq 1 -and -not (Test-Path -LiteralPath $s11bk))
Set-Item function:Invoke-ElevatedCli $realILC
Set-Item function:Get-CommonRootPaths $realCR
Set-Item function:Get-ElevationProblem $realEP

# =====================================================================
# --- Migration %LOCALAPPDATA%\ShadowIcons -> %LOCALAPPDATA%\Glyphix ---
# =====================================================================
$oh = Join-Path $la 'ShadowIcons'
$script:SI_OldHome = $oh
$engText = Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8
$defApp = [regex]::Match($engText, '(?s)function Get-AppShortcutPaths \{.*?\r?\n\}').Value
$defLeg = [regex]::Match($engText, '(?s)function Get-LegacyShortcutPaths \{.*?\r?\n\}').Value
Check 'App shortcuts are named Glyphix.lnk; legacy cleanup targets Shadow Icons.lnk' ($defApp -match 'Glyphix\.lnk' -and $defApp -notmatch 'Shadow' -and $defLeg -match 'Shadow Icons\.lnk')
Check 'Get-LegacyShortcutPaths: includes the pinned-taskbar «Shadow Icons.lnk» (Quick Launch\User Pinned\TaskBar)' ($defLeg -match 'User Pinned' -and $defLeg -match 'TaskBar')
$appdSave = $env:APPDATA; $env:APPDATA = Join-Path $tmp 'Roaming'
Check 'Get-LegacyShortcutPaths: %APPDATA%\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Shadow Icons.lnk present' (@(Get-LegacyShortcutPaths | Where-Object { $_ -ceq (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Shadow Icons.lnk') }).Count -eq 1)
$env:APPDATA = $appdSave
$legDir = Join-Path $tmp 'legacy_lnk'; New-Item -ItemType Directory -Path $legDir -Force | Out-Null
function Get-LegacyShortcutPaths { @((Join-Path $script:legDir 'Shadow Icons.lnk'), (Join-Path $script:legDir 'Shadow Icons (desktop).lnk')) }
function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') [void]$script:evt.Add('reg'); RegPut $Sub $Name $Data; $script:fakeKinds[(KindKey $Sub $Name)] = $Kind }
function Remove-S11Value { param([string]$Sub, [string]$Name) Remove-S11Value-Real $Sub $Name }
function Reset-NewHome {
    foreach ($x in @($script:SI_BackupDir, $script:SI_S11Dir, $script:SI_PacksDir)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Recurse -Force } }
    foreach ($x in @($script:SI_StateFile, $script:SI_LogFile, (Join-Path $script:SI_Home 'migrated.json'))) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Force } }
}
function New-OldHome {
    if (Test-Path -LiteralPath $script:oh) { Remove-Item -LiteralPath $script:oh -Recurse -Force }
    foreach ($d in @('app', 'packs/shadow/icons', 'start11/shadow', 'backup')) { New-Item -ItemType Directory -Path (Join-Path $script:oh $d) -Force | Out-Null }
    Set-Content -LiteralPath (Join-Path $script:oh 'app/launch.vbs') -Value 'old'
    Set-Content -LiteralPath (Join-Path $script:oh 'packs/shadow/icons/telegram.ico') -Value 'OLDICO'
    Set-Content -LiteralPath (Join-Path $script:oh 'packs/shadow/pack.json') -Value '{"id":"shadow","name":"Shadow","icons":[]}'
    Set-Content -LiteralPath (Join-Path $script:oh 'start11/shadow/chrome.png') -Value 'PNGC'
    Set-Content -LiteralPath (Join-Path $script:oh 'start11/shadow/discord.png') -Value 'PNGD'
    $ob = Join-Path $script:oh 'backup'
    $c1 = Join-Path $ob 'aaaa1111_Приложение.lnk'; Set-Content -LiteralPath $c1 -Value 'ICON=C:\orig\one.exe,3'
    $c2 = Join-Path $ob 'bbbb2222_two.ico'; Set-Content -LiteralPath $c2 -Value 'ORIG2'
    $c3 = Join-Path $ob 'cccc3333_nested.lnk'; Set-Content -LiteralPath $c3 -Value 'ICON=C:\old\v2.exe,5'
    $idx = @(
        [pscustomobject]@{ Path = $script:f1; Copy = $c1; Icon = 'C:\orig\one.exe,3' },
        [pscustomobject]@{ Path = $script:f2; Copy = $c2; Icon = $null },
        [pscustomobject]@{ Path = $script:f1b; Copy = $c3 },                                      # old v2 format: no Icon
        [pscustomobject]@{ Path = $script:goodLnk; Copy = '/elsewhere/x.lnk'; Icon = 'x' }          # Copy outside the old backup dir: left as is (and rejected at undo)
    )
    [IO.File]::WriteAllText((Join-Path $ob 'index.json'), (ConvertTo-Json -InputObject @($idx)), (New-Object System.Text.UTF8Encoding($true)))
    $s11 = @(
        [pscustomobject]@{ Id = 'Chrome'; Absent = $false; Data = 'D:\old\chrome.png'; Kind = 'String' },
        [pscustomobject]@{ Id = 'New.Tile'; Absent = $true; Data = $null; Kind = 'String' },
        [pscustomobject]@{ Id = 'Self.Tile'; Absent = $false; Data = (Join-Path $script:oh 'start11/shadow/discord.png'); Kind = 'ExpandString' }
    )
    [IO.File]::WriteAllText((Join-Path $ob 'start11.json'), (ConvertTo-Json -InputObject @($s11)), (New-Object System.Text.UTF8Encoding($true)))
    [IO.File]::WriteAllText((Join-Path $script:oh 'state.json'), '{"Applied":{"PackId":"shadow","Version":"1.0.0","At":"2026-11-01T10:00:00","Count":3},"LastUpdate":"2026-11-01T10:00:00"}', (New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $script:oh 'log.txt'), "OLDLOG first line`r`n", (New-Object System.Text.UTF8Encoding($false)))
    foreach ($lp in (Get-LegacyShortcutPaths)) { Set-Content -LiteralPath $lp -Value 'x' }
}
function New-OldRegistry {
    $script:fakeReg = @{}; $script:fakeKinds = @{}
    RegPut ($script:root + '\Start8') 'Style' 'x'
    RegPut $script:ct 'Chrome' (Join-Path $script:oh 'start11/shadow/chrome.png')
    RegPut $script:ct 'Discord.Id' (Join-Path $script:oh 'start11/shadow/discord.png'); $script:fakeKinds[(KindKey $script:ct 'Discord.Id')] = 'ExpandString'
    RegPut $script:ct 'Other.Tile' 'D:\x\other.png'
    RegPut $script:ct 'Dw.Tile' 7
    $script:procs = @([pscustomobject]@{ Id = 930001; Name = 'Start11_64'; Path = $script:s11exe; Args = '/tray' })
    $script:stopped.Clear(); $script:started.Clear(); $script:evt.Clear()
}
# --- Convert-LegacyPath ---
$o1 = 'C:\Users\x\AppData\Local\ShadowIcons\start11'
Check 'Convert-LegacyPath: path inside -> same relative path in the new dir (any slash, any case)' ((Convert-LegacyPath ($o1 + '\shadow\a.png') $o1 '/n/start11') -eq '/n/start11/shadow/a.png' -and (Convert-LegacyPath ($o1.ToUpper() + '/shadow/a.png') $o1 '/n/start11') -eq '/n/start11/shadow/a.png')
Check 'Convert-LegacyPath: outside / sibling with same prefix / the dir itself / empty -> $null' (($null -eq (Convert-LegacyPath 'D:\x\a.png' $o1 '/n')) -and ($null -eq (Convert-LegacyPath ($o1 + '2\a.png') $o1 '/n')) -and ($null -eq (Convert-LegacyPath $o1 $o1 '/n')) -and ($null -eq (Convert-LegacyPath '' $o1 '/n')))
Check 'Test-IcoSwapPath: .ico inside the OLD data dir is never swapped/backed up' (-not (Test-IcoSwapPath (Join-Path $oh 'packs/shadow/icons/telegram.ico')) -and (Test-IcoSwapPath (Join-Path $la 'Vendor/App/a.ico')))

# --- scenario 1: full migration with a running Start11 ---
Reset-NewHome; New-OldHome; New-OldRegistry
Check 'Skip reason empty: old dir present, no marker, no Glyphix backup' ((Get-LegacyMigrationSkipReason) -eq '')
$mg = Invoke-LegacyMigration
Check 'Migration: Migrated, 0 failures, 4 backup entries, 2 registry values rewritten' ($mg.Migrated -and $mg.Failed -eq 0 -and $mg.Backup -eq 4 -and $mg.Registry -eq 2 -and $mg.Packs -eq 1)
$ni = @(Get-Content -LiteralPath $script:SI_BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json)
function NIe($p) { $ni | ? Path -eq $p | Select-Object -First 1 }
Check 'index.json: Copy paths rewritten into the Glyphix backup dir, copied files exist there' ((NIe $f1).Copy -eq (Join-Path $script:SI_BackupDir 'aaaa1111_Приложение.lnk') -and (Test-Path -LiteralPath (NIe $f1).Copy) -and (NIe $f2).Copy -eq (Join-Path $script:SI_BackupDir 'bbbb2222_two.ico') -and (Get-Content -LiteralPath (NIe $f2).Copy) -eq 'ORIG2' -and (NIe $f1b).Copy -eq (Join-Path $script:SI_BackupDir 'cccc3333_nested.lnk'))
Check 'index.json: foreign Copy left as is; Icon kept; v2 entry (no Icon) stays v2' ((NIe $goodLnk).Copy -eq '/elsewhere/x.lnk' -and (NIe $f1).Icon -eq 'C:\orig\one.exe,3' -and ($ni.Count -eq 4) -and -not ((NIe $f1b).PSObject.Properties.Name -contains 'Icon') -and ($null -eq (NIe $f2).Icon))
$lb = Load-Backup
Check 'Load-Backup / Test-BackupEntry accept the rewritten entries' ($lb.Count -eq 4 -and $null -eq (Test-BackupEntry $f1 $lb[$f1].Copy) -and $null -eq (Test-BackupEntry $f2 $lb[$f2].Copy) -and $null -eq (Test-BackupEntry $f1b $lb[$f1b].Copy) -and $null -ne (Test-BackupEntry $goodLnk $lb[$goodLnk].Copy))
$n11 = @(Get-Content -LiteralPath $script:SI_S11BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json)
function N11($i) { $n11 | ? Id -ceq $i | Select-Object -First 1 }
Check 'start11.json: Data inside the old start11 dir rewritten, other values / Absent / Kind untouched' ((N11 'Self.Tile').Data -eq (Join-Path $script:SI_S11Dir 'shadow/discord.png') -and (N11 'Self.Tile').Kind -eq 'ExpandString' -and (N11 'Chrome').Data -eq 'D:\old\chrome.png' -and (N11 'New.Tile').Absent -eq $true -and (Load-S11Backup).Count -eq 3)
$newChrome = Join-Path $script:SI_S11Dir 'shadow/chrome.png'; $newDiscord = Join-Path $script:SI_S11Dir 'shadow/discord.png'
Check 'Registry CustomTiles: values pointing into the old start11 dir now point to the new one (kind kept)' ((Get-S11Value $ct 'Chrome') -eq $newChrome -and (Get-S11Value $ct 'Discord.Id') -eq $newDiscord -and (Get-S11Kind $ct 'Discord.Id') -eq 'ExpandString' -and (Get-S11Kind $ct 'Chrome') -eq 'String')
Check 'Registry: foreign value and the DWORD value untouched' ((Get-S11Value $ct 'Other.Tile') -eq 'D:\x\other.png' -and $script:fakeReg[$ct.ToLowerInvariant()]['Dw.Tile'] -eq 7 -and @($script:fakeReg[$ct.ToLowerInvariant()].Keys).Count -eq 4)
Check 'Tile PNGs moved: new dir has them, old start11 dir is gone' ((Get-Content -LiteralPath $newChrome) -eq 'PNGC' -and (Get-Content -LiteralPath $newDiscord) -eq 'PNGD' -and -not (Test-Path -LiteralPath (Join-Path $oh 'start11')))
Check 'Start11: stopped before the registry writes, started again after (stop,reg,reg,start)' (($script:evt -join ',') -eq 'stop,reg,reg,start' -and $script:started[0][1] -eq '/tray')
Check 'state.json moved (Applied + LastUpdate), old one removed' ((Read-State)['Applied'].PackId -eq 'shadow' -and (Read-State).ContainsKey('LastUpdate') -and -not (Test-Path -LiteralPath (Join-Path $oh 'state.json')))
Check 'packs cache copied to the new dir; the old packs\ (icons used by applied shortcuts) stays' ((Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'shadow/icons/telegram.ico')) -and (Test-Path -LiteralPath (Join-Path $oh 'packs/shadow/icons/telegram.ico')))
Check 'Old backup dir removed; old app dir removed; old «Shadow Icons» shortcuts removed' (-not (Test-Path -LiteralPath (Join-Path $oh 'backup')) -and -not (Test-Path -LiteralPath (Join-Path $oh 'app')) -and @(Get-LegacyShortcutPaths | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 0)
Check 'log.txt: old lines first, then the new ones; old log removed' ((Get-Content -LiteralPath $script:SI_LogFile -Raw).StartsWith('OLDLOG first line') -and -not (Test-Path -LiteralPath (Join-Path $oh 'log.txt')))
Check 'migrated.json written; second run does nothing (Start11 untouched)' ((Test-Path -LiteralPath (Join-Path $script:SI_Home 'migrated.json')) -and (& { $script:evt.Clear(); $m2 = Invoke-LegacyMigration; (-not $m2.Migrated) -and $m2.Reason -eq 'уже перенесено' -and $script:evt.Count -eq 0 }))
# the next Apply re-points a shortcut that still uses an icon from the old dir; the old dir is not touched as a backup source
$lOld = New-Lnk $lnkDir 'Telegram' ((Join-Path $oh 'packs/shadow/icons/telegram.ico') + ',0')
[void](Install-Pack -Id shadow -BaseUrl $base)
$shp = @(Get-Packs | ? Id -eq 'shadow')[0]
$script:linkCalls.Clear()
$osc = @([pscustomobject]@{ Name = 'Telegram'; Path = $lOld; Location = 'start'; Target = ''; Args = ''; Icon = ((Join-Path $oh 'packs/shadow/icons/telegram.ico') + ',0') })
$ra = Apply-Pack -Pack $shp -Items @(Get-Matches -Pack $shp -Shortcuts $osc)
Check 'Apply after migration: shortcut re-pointed to the NEW ico; the old .ico is not swapped/backed up (only the .lnk is in the backup)' ($ra.Changed -eq 1 -and $script:linkCalls.Count -eq 1 -and $script:linkCalls[0][1] -eq (Get-AppliedIconDest 'shadow' 'telegram' (($shp.Icons | ? Id -eq 'telegram').IcoPath)) -and (Get-Content -LiteralPath (Join-Path $oh 'packs/shadow/icons/telegram.ico')) -eq 'OLDICO' -and (Load-Backup).ContainsKey($lOld) -and -not (Load-Backup).ContainsKey((Join-Path $oh 'packs/shadow/icons/telegram.ico')))
Check 'Old packs\ stay while a shortcut (here: the mock does not rewrite the .lnk) still points into the old dir' ((Test-LegacyHomeReferenced) -and (Test-Path -LiteralPath (Join-Path $oh 'packs')))
Set-Content -LiteralPath $lOld -Value ('ICON=' + (Get-AppliedIconDest 'shadow' 'telegram' (($shp.Icons | ? Id -eq 'telegram').IcoPath)) + ',0')
Check 'Nothing references the old dir any more -> old packs\ and the empty old dir are removed' ((Remove-LegacyHomeIfUnused) -and -not (Test-Path -LiteralPath $oh))
# undo through the migrated backup (old formats): icons come back from the Icon field / the copy
$script:linkCalls.Clear(); $script:stopped.Clear(); $script:started.Clear()
$u = Undo-All
Check 'Undo-All over the migrated backup: 4 restored (3 migrated + 1 new), foreign entry rejected, tiles restored (3), no failures' ($u.Restored -eq 4 -and $u.Skipped -eq 1 -and $u.Failed -eq 0 -and $u.TilesRestored -eq 3 -and @($script:linkCalls | ? { $_[0] -eq $f1 -and $_[1] -eq 'C:\orig\one.exe' -and $_[2] -eq 3 }).Count -eq 1 -and @($script:linkCalls | ? { $_[0] -eq $f1b -and $_[1] -eq 'C:\old\v2.exe' -and $_[2] -eq 5 }).Count -eq 1 -and (Get-Content -LiteralPath $f2) -eq 'ORIG2')
Check 'Undo-All: registry back to the original values / absent value removed' ((Get-S11Value $ct 'Chrome') -eq 'D:\old\chrome.png' -and $null -eq (Get-S11Value $ct 'New.Tile') -and (Get-S11Value $ct 'Self.Tile') -eq (Join-Path $script:SI_S11Dir 'shadow/discord.png'))
Remove-Item -LiteralPath $lOld -Force

# --- scenario 2: -NoReload, and the old app dir is the one that is running ---
Reset-NewHome; New-OldHome; New-OldRegistry
$codeSave = $script:SI_CodeDir; $script:SI_CodeDir = Join-Path $oh 'app'
$mg = Invoke-LegacyMigration -NoReload
$script:SI_CodeDir = $codeSave
Check '-NoReload: Start11 not touched, registry still rewritten, old PNGs kept, new PNGs present' ($mg.Migrated -and $script:stopped.Count -eq 0 -and $script:started.Count -eq 0 -and (Get-S11Value $ct 'Chrome') -eq (Join-Path $script:SI_S11Dir 'shadow/chrome.png') -and (Test-Path -LiteralPath (Join-Path $oh 'start11/shadow/chrome.png')) -and (Test-Path -LiteralPath (Join-Path $script:SI_S11Dir 'shadow/discord.png')))
Check 'Old app dir kept when it is the running code dir' ((Test-Path -LiteralPath (Join-Path $oh 'app/launch.vbs')))
[void](Undo-All)
# --- scenario 3: backup cannot be written -> not marked as migrated, nothing half-written, old backup kept (as backup.migrating), step 6 skipped, Apply refuses, retry resumes ---
Reset-NewHome; New-OldHome
$mk = Join-Path $script:SI_Home 'migrated.json'
$realSJA = ${function:Save-JsonAtomic}
function Save-JsonAtomic { param([string]$Path, [string]$Json) if ($Path -like '*index.json') { throw 'disk full (mock)' }; & $script:realSJA $Path $Json }
$mg = Invoke-LegacyMigration
Check 'Backup write failure: not Migrated, no marker, no half-written new backup files, old backup kept intact as backup.migrating' ((-not $mg.Migrated) -and $mg.Failed -ge 1 -and -not (Test-Path -LiteralPath $mk) -and -not (Test-Path -LiteralPath $script:SI_BackupFile) -and -not (Test-Path -LiteralPath $script:SI_S11BackupFile) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_BackupDir 'aaaa1111_Приложение.lnk')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating/index.json')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating/start11.json')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating/aaaa1111_Приложение.lnk')) -and -not (Test-Path -LiteralPath (Join-Path $oh 'backup')))
Check 'Step 6 NOT done on retry: old app dir and old «Shadow Icons» shortcuts are still there' ((Test-Path -LiteralPath (Join-Path $oh 'app/launch.vbs')) -and @(Get-LegacyShortcutPaths | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 2)
Check 'Incomplete migration is detected; Remove-LegacyHomeIfUnused leaves the old dir alone' ((Test-LegacyMigrationIncomplete) -and -not (Remove-LegacyHomeIfUnused) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating/index.json')))
$dummyPk = [pscustomobject]@{ Id = 'x'; Name = 'X'; Version = '1'; Icons = @() }
$errA = ''; try { [void](Apply-Pack -Pack $dummyPk -Items @()) } catch { $errA = $_.Exception.Message }
$errT = ''; try { [void](Apply-Start11Tiles -Pack $dummyPk -Items @()) } catch { $errT = $_.Exception.Message }
Check 'Apply-Pack / Apply-Start11Tiles refuse with a clear message while the migration is incomplete' ($errA -eq $script:SI_MigrationPendingMsg -and $errT -eq $script:SI_MigrationPendingMsg -and $errA -like '*Перенос данных Shadow Icons не завершён*')
$glxText = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1') -Raw -Encoding UTF8
$cliPart = [regex]::Match($glxText, '(?s)function Invoke-Cli \{.*?\r?\n\}').Value; $guiPart = [regex]::Match($glxText, '(?s)function Invoke-Apply \{.*?Start-Bg').Value
Check 'Glyphix.ps1: both the CLI -Apply and the GUI Invoke-Apply check Test-LegacyMigrationIncomplete first' ($cliPart -match 'Test-LegacyMigrationIncomplete' -and $guiPart -match 'Test-LegacyMigrationIncomplete')
Set-Item function:Save-JsonAtomic $realSJA
$mg = Invoke-LegacyMigration
Check 'Retry on the next start RESUMES from backup.migrating: backup migrated, marker written, step 6 done, backup.migrating gone' ($mg.Migrated -and $mg.Backup -eq 4 -and (Test-Path -LiteralPath $script:SI_BackupFile) -and (Test-Path -LiteralPath $mk) -and -not (Test-Path -LiteralPath (Join-Path $oh 'backup')) -and -not (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating')) -and -not (Test-Path -LiteralPath (Join-Path $oh 'app')) -and @(Get-LegacyShortcutPaths | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 0 -and (Load-Backup).Count -eq 4)
$errC = ''; try { Assert-LegacyMigrationComplete } catch { $errC = $_.Exception.Message }
Check 'After the migration Apply is allowed again' (-not (Test-LegacyMigrationIncomplete) -and $errC -eq '')
[void](Undo-All)

# --- crash between the steps: the process died right after the rename (a copied file left in the new dir, nothing else) ---
Reset-NewHome; New-OldHome
[IO.Directory]::Move((Join-Path $oh 'backup'), (Join-Path $oh 'backup.migrating'))
New-Item -ItemType Directory -Path $script:SI_BackupDir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $oh 'backup.migrating/aaaa1111_Приложение.lnk') -Destination (Join-Path $script:SI_BackupDir 'aaaa1111_Приложение.lnk')
Check 'Crash marker: backup.migrating without migrated.json = incomplete; migration is still needed' ((Test-LegacyMigrationIncomplete) -and (Get-LegacyMigrationSkipReason) -eq '')
$mg = Invoke-LegacyMigration
Check 'Resume after a crash: all 4 entries + files in the new backup, backup.migrating removed, marker written' ($mg.Migrated -and $mg.Backup -eq 4 -and (Load-Backup).Count -eq 4 -and (Load-S11Backup).Count -eq 3 -and (Test-Path -LiteralPath (Join-Path $script:SI_BackupDir 'bbbb2222_two.ico')) -and -not (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating')) -and (Test-Path -LiteralPath $mk))
Remove-Item -LiteralPath $mk -Force
# second crash point: everything merged, backup.migrating not deleted yet -> resume merges again without duplicates
New-OldHome
[IO.Directory]::Move((Join-Path $oh 'backup'), (Join-Path $oh 'backup.migrating'))
$mg = Invoke-LegacyMigration
Check 'Resume with a fully merged new backup is idempotent (no duplicate entries)' ($mg.Migrated -and (Load-Backup).Count -eq 4 -and (Load-S11Backup).Count -eq 3)
[void](Undo-All)

# --- merge: the OLD backup wins (first originals), entries only present in the new backup stay; a failure never deletes pre-existing new files ---
function Seed-NewBackup {
    Reset-NewHome; New-OldHome
    New-Item -ItemType Directory -Path $script:SI_BackupDir -Force | Out-Null
    $script:preCopy = Join-Path $script:SI_BackupDir 'dddd4444_pre.lnk'; Set-Content -LiteralPath $script:preCopy -Value 'PRE'
    $script:zz = Join-Path $script:lnkDir 'zz.lnk'
    Save-JsonAtomic $script:SI_BackupFile (ConvertTo-Json -InputObject @(
        [pscustomobject]@{ Path = $script:f1; Copy = $script:preCopy; Icon = 'C:\ICON-OF-THE-PACK,0' },
        [pscustomobject]@{ Path = $script:f2.ToUpper(); Copy = $script:preCopy; Icon = $null },
        [pscustomobject]@{ Path = $script:zz; Copy = $script:preCopy; Icon = 'C:\z.exe,1' }))
    Save-JsonAtomic $script:SI_S11BackupFile (ConvertTo-Json -InputObject @(
        [pscustomobject]@{ Id = 'chrome'; Absent = $false; Data = 'D:\NEW\chrome.png'; Kind = 'String' },
        [pscustomobject]@{ Id = 'Extra.Tile'; Absent = $true; Data = $null; Kind = 'String' }))
}
Seed-NewBackup
Check 'Skip reason is empty although Glyphix already has a backup (merge, not skip)' ((Get-LegacyMigrationSkipReason) -eq '')
$mg = Invoke-LegacyMigration
$mi = @(Get-Content -LiteralPath $script:SI_BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json)
$m11 = @(Get-Content -LiteralPath $script:SI_S11BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json)
Check 'Merge: migrated, index.json = 4 old entries + the 1 extra new entry (same Path in any case counts as the same entry)' ($mg.Migrated -and $mi.Count -eq 5)
Check 'Merge precedence (index.json): OLD entry wins for a shared Path (Copy migrated, original Icon); entry only in the new backup is kept' ((($mi | ? Path -eq $f1).Icon -eq 'C:\orig\one.exe,3') -and (($mi | ? Path -eq $f1).Copy -eq (Join-Path $script:SI_BackupDir 'aaaa1111_Приложение.lnk')) -and ($mi | ? Path -eq $f2).Copy -eq (Join-Path $script:SI_BackupDir 'bbbb2222_two.ico') -and @($mi | ? { $_.Path -ceq $f2.ToUpper() }).Count -eq 0 -and (($mi | ? Path -eq $zz).Icon -eq 'C:\z.exe,1'))
Check 'Merge precedence (start11.json): old Data wins for a shared Id (any case); Extra.Tile kept; 3 old + 1 new' ($m11.Count -eq 4 -and @($m11 | ? { $_.Id -ieq 'Chrome' }).Count -eq 1 -and (($m11 | ? { $_.Id -ieq 'Chrome' }).Data -eq 'D:\old\chrome.png') -and (($m11 | ? Id -eq 'Extra.Tile').Absent -eq $true))
Check 'Merge: files already in the new backup dir are untouched' ((Get-Content -LiteralPath $script:preCopy) -eq 'PRE')
[void](Undo-All)
# failure during a merge: pre-existing new files stay, only files created by THIS run go, the old source stays intact
Seed-NewBackup
$idxBefore = Get-Content -LiteralPath $script:SI_BackupFile -Raw
function Save-JsonAtomic { param([string]$Path, [string]$Json) if ($Path -like '*index.json') { throw 'disk full (mock)' }; & $script:realSJA $Path $Json }
$mg = Invoke-LegacyMigration
Check 'Merge failure: new index.json and the pre-existing copy kept as they were; copies created by this run removed; old source intact' ((-not $mg.Migrated) -and (Get-Content -LiteralPath $script:SI_BackupFile -Raw) -eq $idxBefore -and (Get-Content -LiteralPath $script:preCopy) -eq 'PRE' -and (Test-Path -LiteralPath $script:SI_S11BackupFile) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_BackupDir 'aaaa1111_Приложение.lnk')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating/index.json')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating/aaaa1111_Приложение.lnk')))
Set-Item function:Save-JsonAtomic $realSJA
# a failure of the OLD-FILES DELETE only logs: the merge result stays, marker is written
function Remove-Item { [CmdletBinding()] param([string]$LiteralPath, [switch]$Recurse, [switch]$Force) if ($LiteralPath -like '*backup.migrating') { throw 'locked (mock)' }; Microsoft.PowerShell.management\Remove-Item -LiteralPath $LiteralPath -Recurse:$Recurse -Force:$Force }
$mg = Invoke-LegacyMigration
Microsoft.PowerShell.Management\Remove-Item function:Remove-Item
Check 'Deleting the old backup fails -> only logged: migration still Migrated, merged backup + marker in place, no new files deleted' ($mg.Migrated -and (Test-Path -LiteralPath $mk) -and (Load-Backup).Count -eq 5 -and (Test-Path -LiteralPath (Join-Path $script:SI_BackupDir 'aaaa1111_Приложение.lnk')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating')) -and -not (Test-LegacyMigrationIncomplete))
[void](Undo-All)

# --- mutex: a second run while another process holds Local\Glyphix.Migration is skipped (the holder runs in another thread: mutexes are per-thread) ---
Reset-NewHome; New-OldHome; New-OldRegistry
$mtxAcq = New-Object System.Threading.ManualResetEventSlim $false; $mtxRel = New-Object System.Threading.ManualResetEventSlim $false
$holder = [powershell]::Create()
[void]$holder.AddScript({ param($acq, $rel) $m = New-Object System.Threading.Mutex($false, 'Local\Glyphix.Migration'); [void]$m.WaitOne(); $acq.Set(); [void]$rel.Wait(60000); $m.ReleaseMutex(); $m.Dispose() }).AddArgument($mtxAcq).AddArgument($mtxRel)
$hAsync = $holder.BeginInvoke()
$script:logLines = New-Object System.Collections.ArrayList; Set-EngineLogHandler { param($m) [void]$script:logLines.Add($m) }
Check 'test holder thread owns the mutex' ($mtxAcq.Wait(10000))
$script:SI_MigrationWaitMs = 300
$sw = [Diagnostics.Stopwatch]::StartNew()
$mg = Invoke-LegacyMigration
$sw.Stop()
Check 'Mutex held elsewhere: waited, then skipped (not Migrated, reason says another process) without touching anything' ((-not $mg.Migrated) -and $mg.Reason -like '*другим процессом*' -and $sw.ElapsedMilliseconds -ge 250 -and (Test-Path -LiteralPath (Join-Path $oh 'backup/index.json')) -and -not (Test-Path -LiteralPath (Join-Path $oh 'backup.migrating')) -and (Test-Path -LiteralPath (Join-Path $oh 'app')) -and -not (Test-Path -LiteralPath $mk) -and -not (Test-Path -LiteralPath $script:SI_BackupFile) -and $script:evt.Count -eq 0 -and (($script:logLines -join "`n") -match 'другой процесс'))
Check 'Skipped run leaves the migration incomplete -> Apply refuses' ((Test-LegacyMigrationIncomplete) -and $null -ne (& { try { Assert-LegacyMigrationComplete } catch { $_ } }))
Set-EngineLogHandler $null
$mtxRel.Set(); [void]$holder.EndInvoke($hAsync); $holder.Dispose()
$script:SI_MigrationWaitMs = 30000
$mg = Invoke-LegacyMigration
Check 'Mutex released -> the next run migrates; the mutex is free again afterwards' ($mg.Migrated -and (Test-Path -LiteralPath $mk) -and (& { $m2 = New-Object System.Threading.Mutex($false, 'Local\Glyphix.Migration'); $ok = $m2.WaitOne(0); if ($ok) { $m2.ReleaseMutex() }; $m2.Dispose(); $ok }))
[void](Undo-All)

# --- Remove-LegacyHomeIfUnused: known v2 leftovers and empty dirs go too; the unmigrated backup stays ---
Reset-NewHome; if (Test-Path -LiteralPath $oh) { Remove-Item -LiteralPath $oh -Recurse -Force }
foreach ($d in @('empty1/empty2', 'app/assets')) { New-Item -ItemType Directory -Path (Join-Path $oh $d) -Force | Out-Null }
foreach ($f in @('Set-TaskbarIcons.ps1', 'log.txt', 'run-hidden.vbs')) { Set-Content -LiteralPath (Join-Path $oh $f) -Value 'x' }
New-Item -ItemType Directory -Path (Join-Path $oh 'backup') -Force | Out-Null
Check 'Remove-LegacyHomeIfUnused: backup\ not migrated yet -> nothing is touched' (-not (Remove-LegacyHomeIfUnused) -and (Test-Path -LiteralPath (Join-Path $oh 'log.txt')) -and (Test-Path -LiteralPath (Join-Path $oh 'backup')))
Save-JsonAtomic $mk '{}'
Check 'Remove-LegacyHomeIfUnused: migrated, nothing references the old dir -> v2 leftovers, empty dirs and the old dir itself are removed' ((Remove-LegacyHomeIfUnused) -and -not (Test-Path -LiteralPath $oh))
Remove-Item -LiteralPath $mk -Force
# --- skip conditions ---
Reset-NewHome; New-OldHome
Save-JsonAtomic $mk '{}'
Check 'Skip: marker migrated.json exists -> old dir untouched, even with a leftover old backup' ((Get-LegacyMigrationSkipReason) -eq 'уже перенесено' -and -not (Invoke-LegacyMigration).Migrated -and (Test-Path -LiteralPath (Join-Path $oh 'backup/index.json')) -and (Test-Path -LiteralPath (Join-Path $oh 'app')) -and -not (Test-LegacyMigrationIncomplete))
Remove-Item -LiteralPath $mk -Force
Remove-Item -LiteralPath $oh -Recurse -Force
Check 'Skip: no old dir -> nothing happens' (-not (Invoke-LegacyMigration).Migrated -and (Get-LegacyMigrationSkipReason) -eq 'нет прежней папки')
$oldSave = $script:SI_OldHome; $script:SI_OldHome = $script:SI_Home
Check 'Skip: old dir = new dir' ((Get-LegacyMigrationSkipReason) -eq 'та же папка')
$script:SI_OldHome = $oldSave
Reset-NewHome
$script:procs = @([pscustomobject]@{ Id = 910001; Name = 'Start11_64'; Path = $s11exe })

Remove-Item function:Stop-Process, function:Start-Process, function:Start-Sleep

# --- Uninstall must abort (and delete nothing) when Undo failed / returned nothing ---
New-Item -ItemType Directory -Path $script:SI_PacksDir -Force | Out-Null; New-Item -ItemType Directory -Path $script:SI_AppDir -Force | Out-Null
function Undo-All { param([switch]$RestartExplorer) return $null }
$r = Uninstall-App
Check 'Uninstall aborts on null Undo result' ($r.Aborted -and -not $r.Ok -and (Test-Path -LiteralPath $script:SI_PacksDir) -and (Test-Path -LiteralPath $script:SI_AppDir))
function Undo-All { param([switch]$RestartExplorer) return [pscustomobject]@{ Restored = 0; Failed = 2; Skipped = 0; Nothing = $false } }
$r = Uninstall-App
Check 'Uninstall aborts on failed Undo' ($r.Aborted -and (Test-Path -LiteralPath $script:SI_PacksDir) -and (Test-Path -LiteralPath $script:SI_AppDir))
function Undo-All { param([switch]$RestartExplorer) throw 'x' }
$r = Uninstall-App
Check 'Uninstall aborts when Undo throws' ($r.Aborted -and (Test-Path -LiteralPath $script:SI_PacksDir))
function Undo-All { param([switch]$RestartExplorer) return [pscustomobject]@{ Restored = 1; Failed = 0; Skipped = 0; Nothing = $false } }
function Get-AppShortcutPaths { @() }   # on Linux GetFolderPath returns ''
$keepCwd = Get-Location
Set-Location -LiteralPath $script:SI_AppDir
$r = Uninstall-App
Check 'Uninstall proceeds when Undo ok (cwd left the app dir first)' ($r.Ok -and -not $r.Aborted -and -not (Test-Path -LiteralPath $script:SI_PacksDir) -and -not (Test-Path -LiteralPath $script:SI_AppDir) -and ((Get-Location).Path -ne $script:SI_AppDir))
Set-Location -LiteralPath $keepCwd
# =====================================================================
# --- App self-update: version compare, update decision, installer check, download + start, AppUserModelID ---
# =====================================================================
Check 'Version compare: 2.1.0 > 2.0.0, equal, and numeric (not string) order 2.0.10 > 2.0.9, 2.10.0 > 2.9.0' ((Compare-AppVersion '2.1.0' '2.0.0') -eq 1 -and (Compare-AppVersion '2.0.0' '2.0.0') -eq 0 -and (Compare-AppVersion '2.0.9' '2.0.10') -eq -1 -and (Compare-AppVersion '2.10.0' '2.9.0') -eq 1 -and (Compare-AppVersion '10.0.0' '9.9.9') -eq 1)
Check 'Version compare: missing parts are zeros, v prefix, 4th component, BOM/whitespace tolerated' ((Compare-AppVersion '2.1' '2.1.0') -eq 0 -and (Compare-AppVersion 'v2.1.0' '2.1.0') -eq 0 -and (Compare-AppVersion '1.0.0.1' '1.0.0') -eq 1 -and (Compare-AppVersion ([string][char]0xFEFF + " 2.2.0`r`n") '2.1.9') -eq 1 -and (Compare-AppVersion '3' '2.9.9') -eq 1)
Check 'Version compare: pre-release is lower than the release, ordinal among pre-releases' ((Compare-AppVersion '2.1.0-beta' '2.1.0') -eq -1 -and (Compare-AppVersion '2.1.0' '2.1.0-rc1') -eq 1 -and (Compare-AppVersion '2.1.0-alpha' '2.1.0-beta') -eq -1 -and (Compare-AppVersion '2.1.0-beta+5' '2.1.0-beta') -eq 0)
Check 'Version compare: garbage (empty, HTML, words, 2.x, 1.2.3.4.5, huge number) -> $null' (($null -eq (Compare-AppVersion '' '2.0.0')) -and ($null -eq (Compare-AppVersion '2.0.0' '<html>404</html>')) -and ($null -eq (Compare-AppVersion 'abc' '1.0')) -and ($null -eq (Compare-AppVersion '2.x' '1.0')) -and ($null -eq (Compare-AppVersion '1.2.3.4.5' '1.0')) -and ($null -eq (Compare-AppVersion '99999999999999999999' '1.0')) -and ($null -eq (Compare-AppVersion $null '1.0')))
$d1 = Get-UpdateDecision -Local '2.0.0' -Remote '2.1.0'
Check 'Update decision: remote newer -> Available, versions echoed' ($d1.Available -eq $true -and $d1.Reason -eq 'newer' -and $d1.Local -eq '2.0.0' -and $d1.Remote -eq '2.1.0')
Check 'Update decision: same / older remote -> not available' ((Get-UpdateDecision -Local '2.1.0' -Remote '2.1.0').Available -eq $false -and (Get-UpdateDecision -Local '2.1.0' -Remote '2.1.0').Reason -eq 'same' -and (Get-UpdateDecision -Local '2.1.0' -Remote '2.0.9').Available -eq $false -and (Get-UpdateDecision -Local '2.1.0' -Remote '2.0.9').Reason -eq 'older')
Check 'Update decision: remote unreadable ($null / empty / HTML) -> not available (bad-remote)' ((Get-UpdateDecision -Local '2.0.0' -Remote $null).Available -eq $false -and (Get-UpdateDecision -Local '2.0.0' -Remote $null).Reason -eq 'bad-remote' -and (Get-UpdateDecision -Local '2.0.0' -Remote '<html>').Available -eq $false -and (Get-UpdateDecision -Local '2.0.0' -Remote '').Available -eq $false)
Check 'Update decision: unreadable local version -> never offers an update (bad-local)' ((Get-UpdateDecision -Local 'dev' -Remote '9.0.0').Available -eq $false -and (Get-UpdateDecision -Local 'dev' -Remote '9.0.0').Reason -eq 'bad-local')
Check 'Update decision: pre-release remote of the same number is not newer' ((Get-UpdateDecision -Local '2.1.0' -Remote '2.1.0-beta').Available -eq $false -and (Get-UpdateDecision -Local '2.1.0-beta' -Remote '2.1.0').Available -eq $true)

# installer validation
$okInst = [Text.Encoding]::ASCII.GetBytes("# Glyphix installer`r`n`$x = 1`r`n        # BEGIN-HASHES`r`n        # END-HASHES`r`n")
Check 'Test-InstallerBytes: short ASCII text with the hash table -> accepted' (Test-InstallerBytes $okInst)
$bigInst = New-Object byte[] 65536; for ($i = 0; $i -lt $bigInst.Length; $i++) { $bigInst[$i] = 35 }
$justUnder = New-Object byte[] 65535; for ($i = 0; $i -lt $justUnder.Length; $i++) { $justUnder[$i] = 35 }
$tagB = [Text.Encoding]::ASCII.GetBytes('BEGIN-HASHES'); [Array]::Copy($tagB, 0, $justUnder, 0, $tagB.Length); [Array]::Copy($tagB, 0, $bigInst, 0, $tagB.Length)
Check 'Test-InstallerBytes: 65535 bytes ok, 65536 bytes (64 KB) rejected' ((Test-InstallerBytes $justUnder) -and -not (Test-InstallerBytes $bigInst))
Check 'Test-InstallerBytes: non-ASCII (Cyrillic UTF-8), BOM, NUL byte, empty, $null -> rejected' (-not (Test-InstallerBytes ([Text.Encoding]::UTF8.GetBytes("# BEGIN-HASHES Привет"))) -and -not (Test-InstallerBytes (@(0xEF, 0xBB, 0xBF) + $okInst)) -and -not (Test-InstallerBytes (@(0) + $okInst)) -and -not (Test-InstallerBytes ([byte[]]@())) -and -not (Test-InstallerBytes $null))
Check 'Test-InstallerBytes: ASCII page without our hash table (HTML/404 stub) -> rejected' (-not (Test-InstallerBytes ([Text.Encoding]::ASCII.GetBytes('<html><body>404: Not Found</body></html>'))))

# download + start with a mocked network
$script:wbUrls = New-Object System.Collections.ArrayList
$script:wbReply = [Text.Encoding]::ASCII.GetBytes('2.1.0' + "`n")
$script:wbThrow = $false
function Get-WebBytes { param([string]$Url, [int]$MaxBytes = 8388608, [int]$TimeoutMs = 20000) [void]$script:wbUrls.Add("$Url|$MaxBytes|$TimeoutMs"); if ($script:wbThrow) { throw 'net down' }; return , $script:wbReply }
Check 'Get-RemoteAppVersion: reads <base>app/version.txt, short timeout, trims' ((Get-RemoteAppVersion -BaseUrl 'https://example.invalid/glyphix/main') -eq '2.1.0' -and $script:wbUrls[0] -eq 'https://example.invalid/glyphix/main/app/version.txt|256|5000')
Check 'Get-RemoteAppVersion: default base URL in Engine.ps1 is the GitHub raw main of F1KS-FK/glyphix (-> .../main/app/version.txt)' ((Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8) -match [regex]::Escape("`$script:SI_BaseUrl = 'https://raw.githubusercontent.com/F1KS-FK/glyphix/main/'"))
$script:wbReply = [Text.Encoding]::UTF8.GetBytes('<!DOCTYPE html><title>x</title>')
Check 'Get-RemoteAppVersion: garbage reply -> $null, no exception' ($null -eq (Get-RemoteAppVersion -BaseUrl 'https://example.invalid/'))
$script:wbReply = [Text.Encoding]::ASCII.GetBytes('2.1.0'); $script:wbThrow = $true
Check 'Get-RemoteAppVersion: network error / timeout -> $null, no exception' ($null -eq (Get-RemoteAppVersion -BaseUrl 'https://example.invalid/'))
$ui1 = Get-AppUpdateInfo -BaseUrl 'https://example.invalid/'
Check 'Get-AppUpdateInfo: offline -> Available = false, Remote = $null (silent)' ($ui1.Available -eq $false -and [string]::IsNullOrEmpty($ui1.Remote) -and $ui1.Reason -eq 'bad-remote')
$script:wbThrow = $false
$script:wbReply = [Text.Encoding]::ASCII.GetBytes('99.0.0')
$ui2 = Get-AppUpdateInfo -BaseUrl 'https://example.invalid/'
Check 'Get-AppUpdateInfo: remote 99.0.0 vs local version.txt -> Available' ($ui2.Available -eq $true -and $ui2.Remote -eq '99.0.0' -and $ui2.Local -eq (Get-AppVersion))
$instDir = Join-Path $tmp 'inst_tmp'; New-Item -ItemType Directory -Path $instDir -Force | Out-Null
$script:wbReply = $okInst; $script:wbUrls.Clear()
$sf = Save-AppInstaller -BaseUrl 'https://example.invalid/glyphix/main/' -TempDir $instDir
Check 'Save-AppInstaller: downloads install.ps1 (<=64 KB limit) into the temp dir as glyphix_install_*.ps1 with the exact bytes' ($script:wbUrls[0] -eq 'https://example.invalid/glyphix/main/install.ps1|65536|20000' -and (Split-Path -Leaf $sf) -like 'glyphix_install_*.ps1' -and (Split-Path -Parent $sf) -eq $instDir -and (Get-BytesSha256 ([IO.File]::ReadAllBytes($sf))) -eq (Get-BytesSha256 $okInst))
Remove-Item -LiteralPath $sf -Force
$script:wbReply = [Text.Encoding]::UTF8.GetBytes("# BEGIN-HASHES Привет")
$thrown = $false; try { [void](Save-AppInstaller -BaseUrl 'https://example.invalid/' -TempDir $instDir) } catch { $thrown = $true }
Check 'Save-AppInstaller: non-ASCII installer -> throws, nothing written' ($thrown -and @(Get-ChildItem -LiteralPath $instDir -Force).Count -eq 0)
$script:wbReply = $bigInst
$thrown = $false; try { [void](Save-AppInstaller -BaseUrl 'https://example.invalid/' -TempDir $instDir) } catch { $thrown = $true }
Check 'Save-AppInstaller: 64 KB installer -> throws, nothing written' ($thrown -and @(Get-ChildItem -LiteralPath $instDir -Force).Count -eq 0)
# (Start-AppSelfUpdate itself - GlyphixSetup.exe route - is tested in the 3.0 self-update section at the end)
$oldTmp = $env:TEMP; $env:TEMP = $instDir; $env:TMP = $instDir; $env:TMPDIR = $instDir
$script:wbThrow = $false
Remove-Item function:Get-WebBytes

# the real Get-WebBytes against the local http server (the deployed repo is served from work/repo)
if ($realSkip) { "SKIP  Real self-update section: $realSkip" } else {
    $realVer = (& { . $engineScript; Get-RemoteAppVersion -BaseUrl $realBase })
    $fileVer = ([IO.File]::ReadAllText((Join-Path $repoRoot 'app/version.txt'))).Trim()
    Check 'Real http: Get-RemoteAppVersion returns the content of app/version.txt' ($realVer -eq $fileVer -and $null -ne (ConvertTo-VersionParts $realVer))
    $realInst = (& { . $engineScript; Save-AppInstaller -BaseUrl $realBase -TempDir $instDir })
    Check 'Real http: Save-AppInstaller downloads the repo install.ps1 byte-for-byte and it passes Test-InstallerBytes' ($realInst -and (Get-FileSha256 $realInst) -eq (Get-FileSha256 (Join-Path $repoRoot 'install.ps1')) -and (Test-InstallerBytes ([IO.File]::ReadAllBytes($realInst))))
    if ($realInst) { Remove-Item -LiteralPath $realInst -Force -ErrorAction SilentlyContinue }
}
$env:TEMP = $oldTmp

# =====================================================================
# --- 2.1.1: owner sequence (pack.json missing after on-demand download) + background runspace (Engine.ps1 not found) ---
# =====================================================================
# earlier sections stub engine functions (Get-WebBytes, ...): load a clean engine for the sections below
. $engineScript
$script:SI_MirrorBaseUrl = ''; $script:SI_WebRetryDelaysMs = @(5, 5, 5)      # the mirror is off in the old sections (mock hosts), the backoff is short; the 2.6.0 network section turns them on
function Test-Admin { return [bool]$script:fakeAdmin }
$baseSaved = $script:SI_BaseUrl
Set-EngineLogHandler $null
if ($realSkip) { "SKIP  2.1.1 owner sequence: $realSkip" }
else {
    $ixAll = Get-Content -LiteralPath (Join-Path $repoRoot 'index.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $blackId = 'black'
    if (@($ixAll.packs | Where-Object { $_.id -eq $blackId }).Count -ne 1) { $blackId = [string]$ixAll.packs[0].id }
    $blackEntry = @($ixAll.packs | Where-Object { $_.id -eq $blackId })[0]
    # 1) fresh data dir -> Update-Packs (index + manifests + previews) -> apply (Confirm-PackFiles = what Apply-Pack / GUI "Применить" does) -> pack.json is readable
    if (Test-Path -LiteralPath $script:SI_PacksDir) { Remove-Item -LiteralPath $script:SI_PacksDir -Recurse -Force }
    $script:SI_BaseUrl = $realBase
    $os1 = Update-Packs -BaseUrl $realBase
    $pkA = @(Get-Packs | Where-Object { $_.Id -eq $blackId })[0]
    Check "Owner sequence: fresh dir -> Update-Packs -> '$blackId' has pack.json (state none, no icons yet)" ($os1.Ok -and $pkA -and (Test-Path -LiteralPath (Join-Path $pkA.Dir 'pack.json') -PathType Leaf) -and $pkA.State -eq 'none')
    Confirm-PackFiles $pkA
    $pkB = @(Get-Packs | Where-Object { $_.Id -eq $blackId })[0]
    $mfB = Join-Path $pkB.Dir 'pack.json'
    Check "Owner sequence: after apply-download '$blackId' pack.json is on disk, sha = index.json, state ready, all files present, .synced = pack.json sha" ((Test-Path -LiteralPath $mfB -PathType Leaf) -and ((Get-FileSha256 $mfB) -eq [string]$blackEntry.manifest_sha256) -and $pkB.Ready -and $pkB.IconCount -gt 0 -and (@($pkB.PartFiles['icons'] | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) }).Count -eq 0) -and ((Get-Content -LiteralPath (Join-Path $pkB.Dir '.synced') -Raw).Trim() -eq [string]$blackEntry.manifest_sha256))
    # 2) pack.json disappears while hundreds of files are downloading (antivirus / cleaner / another process): Install-Pack must restore it instead of failing with "Could not find file ...pack.json"
    Remove-Item -LiteralPath $script:SI_PacksDir -Recurse -Force
    [void](Update-Packs -BaseUrl $realBase)
    $script:vanish = 0
    $script:vanishPath = Join-Path (Join-Path $script:SI_PacksDir $blackId) 'pack.json'
    Set-EngineLogHandler { param($m) if ($m -match '^Скачиваю .+: \d+/\d+ \(' -and $script:vanish -eq 0 -and (Test-Path -LiteralPath $script:vanishPath)) { Remove-Item -LiteralPath $script:vanishPath -Force; $script:vanish = 1 } }
    $vErr = $null; $vRes = $null
    try { $vRes = Install-Pack -Id $blackId -BaseUrl $realBase } catch { $vErr = $_.Exception.Message }
    Set-EngineLogHandler $null
    $pkC = @(Get-Packs | Where-Object { $_.Id -eq $blackId })[0]
    Check 'pack.json deleted in the middle of the download: Install-Pack does not throw, restores pack.json (sha = index.json), pack is ready' ($script:vanish -eq 1 -and -not $vErr -and $vRes.Downloaded -gt 0 -and (Test-Path -LiteralPath $script:vanishPath -PathType Leaf) -and ((Get-FileSha256 $script:vanishPath) -eq [string]$blackEntry.manifest_sha256) -and $pkC -and $pkC.Ready)
    Check 'pack.json restore is written to the log' (@(Get-Content -LiteralPath $script:SI_LogFile -Encoding UTF8 | Where-Object { $_ -match 'pack\.json пака .* пропал с диска' }).Count -ge 1)
}
$script:SI_BaseUrl = $baseSaved

# --- background runspace: the engine text goes into the runspace from memory (the old code dot-sourced a path -> "The term '...Engine.ps1' is not recognized") ---
$rsDir = Join-Path $tmp 'Тест папка с пробелами'
New-Item -ItemType Directory -Path $rsDir -Force | Out-Null
$rsEngine = Join-Path $rsDir 'Engine.ps1'
Copy-Item -LiteralPath $engineScript -Destination $rsEngine
[IO.File]::WriteAllText((Join-Path $rsDir 'version.txt'), '9.9.9')
$engText = [IO.File]::ReadAllText($rsEngine, [System.Text.Encoding]::UTF8)
function Wait-Job2($j, [int]$sec = 60) { $sw = [Diagnostics.Stopwatch]::StartNew(); while (-not $j.Async.IsCompleted -and $sw.Elapsed.TotalSeconds -lt $sec) { Start-Sleep -Milliseconds 40 } }
# the runspace code of Glyphix 2.1.0, kept to prove the reproduction of the owner's error
$oldPrologue = @'
param($enginePath, $queue, $params, $body)
$ErrorActionPreference = 'Stop'
. $enginePath
$q = $queue
Set-EngineLogHandler ({ param($m) $q.Enqueue([string]$m) }.GetNewClosure())
try { & ([scriptblock]::Create($body)) $params }
catch { Write-Log ('ОШИБКА: ' + $_.Exception.Message); [pscustomobject]@{ Error = $_.Exception.Message } }
'@
function Invoke-OldBg($path) {
    $rs = [runspacefactory]::CreateRunspace(); try { $rs.ApartmentState = [Threading.ApartmentState]::STA } catch { }
    $rs.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $qq = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    [void]$ps.AddScript($oldPrologue).AddArgument($path).AddArgument($qq).AddArgument(@{}).AddArgument('param($p) 1')
    $as = $ps.BeginInvoke()
    try { return [pscustomobject]@{ Ok = $true; Out = @($ps.EndInvoke($as)); Err = '' } } catch { return [pscustomobject]@{ Ok = $false; Out = @(); Err = $_.Exception.Message } } finally { $ps.Dispose(); $rs.Dispose() }
}
$oldOk = Invoke-OldBg $rsEngine
Check 'Old runspace code with an existing Engine.ps1 path works (control)' ($oldOk.Ok)
Remove-Item -LiteralPath $rsEngine -Force
$oldBad = Invoke-OldBg $rsEngine
Check 'Reproduced: old runspace code + Engine.ps1 not on disk -> EndInvoke "The term ...Engine.ps1 is not recognized as ... script file" (the owner error)' ((-not $oldBad.Ok) -and $oldBad.Err -match 'Engine\.ps1' -and $oldBad.Err -match 'is not recognized as (a|the) name of a cmdlet, function, script file')
# new code: the same situation (file gone) works, because the text is in memory
$j1 = Start-EngineJob -EngineText $engText -CodeDir $rsDir -Params @{ X = 41 } -Body 'param($p) Write-Log "hello from runspace"; [pscustomobject]@{ Ver = (Get-AppVersion); Code = $script:SI_CodeDir; X = ($p.X + 1); HasCmd = [bool](Get-Command Get-ChildItem -ErrorAction SilentlyContinue) }'
Wait-Job2 $j1
$line = $null; $q1 = @(); while ($j1.Queue.TryDequeue([ref]$line)) { $q1 += $line }
$r1 = Receive-EngineJob $j1
Check 'Start-EngineJob: Engine.ps1 deleted from disk, path with spaces/Cyrillic - the job still runs (engine from memory), params arrive, default commands exist' ($r1 -and $r1.X -eq 42 -and $r1.HasCmd -and -not $r1.PSObject.Properties['Error'])
Check 'Start-EngineJob: CodeDir is passed on (Get-AppVersion reads version.txt next to the app, SI_CodeDir is not empty)' ($r1.Ver -eq '9.9.9' -and $r1.Code -eq $rsDir)
Check 'Start-EngineJob: log lines of the job arrive through the queue' ($q1 -contains 'hello from runspace')
$j2 = Start-EngineJob -EngineText $engText -CodeDir $rsDir -Body 'param($p) function Inner-Fail { throw "boom-test" }; Inner-Fail'
Wait-Job2 $j2
$r2 = Receive-EngineJob $j2
Check 'Job error: result carries Error + Stack (ScriptStackTrace with the failing function), nothing is thrown' ($r2.Error -eq 'boom-test' -and [string]$r2.Stack -match 'Inner-Fail')
$logTxt = Get-Content -LiteralPath $script:SI_LogFile -Raw -Encoding UTF8
Check 'Job error: message and stack are written to log.txt' ($logTxt -match 'ОШИБКА: boom-test' -and $logTxt -match 'стек: .*Inner-Fail')
$j3 = Start-EngineJob -EngineText 'throw "engine-load-failed"' -CodeDir $rsDir -Body 'param($p) 1'
Wait-Job2 $j3
$r3 = Receive-EngineJob $j3
Check 'Receive-EngineJob: a runspace that fails (bad engine text) -> Error object with the inner message, not an exception' ($r3.Error -match 'engine-load-failed')
Check 'Start-EngineJob: empty engine text is rejected up front' ((& { try { Start-EngineJob -EngineText '' -Body 'param($p) 1'; $false } catch { $true } }))
if (-not $realSkip) {
    $j4 = Start-EngineJob -EngineText $engText -CodeDir $rsDir -Params @{ Base = $realBase } -Body 'param($p) Update-Packs -BaseUrl $p.Base'
    Wait-Job2 $j4 120
    $r4 = Receive-EngineJob $j4
    Check 'Real repo: Update-Packs inside a background job (the GUI first-run path) works' ($r4 -and $r4.Ok)
}

# --- GUI static checks (WPF cannot run here) ---
$glx2 = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1') -Raw -Encoding UTF8
Check 'Glyphix.ps1: background jobs go through Start-EngineJob with the engine text read once at start (no path dot-sourcing in a runspace)' ($glx2 -match 'Start-EngineJob -EngineText \$script:EngineText' -and $glx2 -match '\$script:EngineText = \[IO\.File\]::ReadAllText' -and $glx2 -notmatch '\$script:Prologue')
Check 'Glyphix.ps1: GUI errors are logged with a stack (ScriptStackTrace), Show-Error never throws, Dispatcher.UnhandledException is handled (non-fatal per action)' ($glx2 -match 'ScriptStackTrace' -and $glx2 -match "'  стек: '" -and $glx2 -match 'Dispatcher\.add_UnhandledException' -and $glx2 -match '\$e\.Handled = \$true')
Check 'Glyphix.ps1: no [string]$Pill parameter (and New-StatePill keeps typed Text/Accent) (case-insensitive clash with the $pill Border -> "The property Background cannot be found")' ($glx2 -notmatch '\[string\]\$Pill[,)\s]' -and $glx2 -match 'function New-StatePill' -and $glx2 -match '\[string\]\$Text, \[bool\]\$Accent')
$py = Get-Command python3 -ErrorAction SilentlyContinue
$chk = Join-Path (Split-Path -Parent $engineScript) 'check_wpf_props.py'
if ($py -and (Test-Path -LiteralPath $chk)) {
    $chkOut = & $py.Source -I $chk (Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1') (Join-Path (Split-Path -Parent $engineScript) 'MainWindow.xaml') 2>&1
    $chkRc = $LASTEXITCODE
    Check 'check_wpf_props.py: every property assigned in Glyphix.ps1 exists on its WPF element (0 findings)' ($chkRc -eq 0)
    if ($chkRc -ne 0) { $chkOut | ForEach-Object { "      $_" } }
} else { 'SKIP  check_wpf_props.py (python3 or the script is not next to the engine; it lives in work/build)' }
$verNow = ([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engineScript) 'version.txt'))).Trim()
Check 'version.txt is at least 2.1.1' ((Compare-AppVersion $verNow '2.1.1') -ge 0)

# AppUserModelID
Check 'AppUserModelID: constant is F1KS.Glyphix' ($script:SI_AppId -eq 'F1KS.Glyphix')
Check 'AppUserModelID C#: PKEY_AppUserModel_ID {9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3},5 + IPersistFile/IPropertyStore, no C# 6+ syntax' ($script:SI_AumidCode -match '9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3' -and $script:SI_AumidCode -match 'pid = 5;' -and $script:SI_AumidCode -match 'IPersistFile' -and $script:SI_AumidCode -match '886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99' -and $script:SI_AumidCode -notmatch '\$"' -and $script:SI_AumidCode -notmatch '\?\.' -and $script:SI_AumidCode -notmatch '=>' -and $script:SI_AumidCode -notmatch 'nameof' -and $script:SI_AumidCode -notmatch 'out var')
$aumidOk = $true; try { $aumidOk = ((Set-ShortcutAppId -Path (Join-Path $tmp 'none.lnk')) -is [bool]) } catch { $aumidOk = $false }
Check 'Set-ShortcutAppId never throws (missing file / no COM -> $false)' ($aumidOk -and ((Set-ShortcutAppId -Path (Join-Path $tmp 'none.lnk')) -eq $false))
$engNow = Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8
$instFn = [regex]::Match($engNow, '(?s)function Install-AppShortcuts \{.*?\r?\n\}').Value
Check 'Install-AppShortcuts: sets the AppUserModelID right after saving each shortcut (Desktop + Start menu), in its own try' ($instFn -match '\$sc\.Save\(\)\s+\[void\]\(Set-ShortcutAppId -Path \$p\)')
$glxNow = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1') -Raw -Encoding UTF8
Check 'Glyphix.ps1: the running process gets the same AppUserModelID (SI_AppId) inside try/catch; has -CheckUpdate' ($glxNow -match 'SetCurrentProcessExplicitAppUserModelID\(\$script:SI_AppId\)' -and $glxNow -notmatch "AppUserModelID\(.Glyphix\.App" -and $glxNow -match '\[switch\]\$CheckUpdate')
$xamlNow = [xml](Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'MainWindow.xaml') -Raw -Encoding UTF8)
$xNames = @($xamlNow.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') })
$nm = [regex]::Match($glxNow, '(?s)\$names = @\((.*?)\)\r?\n').Groups[1].Value
$psNames = @([regex]::Matches($nm, "'(\w+)'") | ForEach-Object { $_.Groups[1].Value })
Check 'XAML is valid XML and has every element name that Glyphix.ps1 looks up (incl. BtnAppUpdate)' ($psNames.Count -gt 20 -and (@($psNames | Where-Object { $xNames -notcontains $_ }).Count -eq 0) -and $psNames -contains 'BtnAppUpdate')
$xaml = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'MainWindow.xaml') -Raw -Encoding UTF8
Check 'XAML layout: window MinWidth/MinHeight, layout rounding, Display text formatting, virtualized plan list, fixed-height status row' ($xaml -match 'MinWidth="\d+" MinHeight="\d+"' -and $xaml -match 'UseLayoutRounding="True"' -and $xaml -match 'TextFormattingMode="Display"' -and $xaml -match 'x:Name="PlanList"[^>]*' -and $xaml -match 'VirtualizingStackPanel\.IsVirtualizing="True"' -and $xaml -match 'ScrollViewer\.CanContentScroll="True"' -and $xaml -match '<RowDefinition Height="38"/>' -and $xaml -notmatch '<StackPanel x:Name="PackList"' )
$ver = ([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engineScript) 'version.txt'))).Trim()
Check 'version.txt is a valid semantic version, at least 2.1.0' ($null -ne (ConvertTo-VersionParts $ver) -and (Compare-AppVersion $ver '2.1.0') -ge 0)
Check 'install.ps1 removes its own %TEMP% copy (glyphix_install_*.ps1) and stays ASCII' (([IO.File]::ReadAllText((Join-Path $repoRoot 'install.ps1')) -match 'glyphix_install_\*\.ps1') -and (Test-InstallerBytes ([IO.File]::ReadAllBytes((Join-Path $repoRoot 'install.ps1')))))

# =====================================================================
# --- v2.1.2 robustness: atomic writes, unique temp names, home comparison, installer swap/rollback, single instance, uninstall helper ---
# =====================================================================
$bdir = Split-Path -Parent $engineScript
$rb = Join-Path $tmp 'rb'; New-Item -ItemType Directory -Path $rb -Force | Out-Null
function Read-Utf8($p) { [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($p)) }
function B($s) { return , [Text.Encoding]::UTF8.GetBytes($s) }
function TmpLeft($d) { return @(Get-ChildItem -LiteralPath $d -Recurse -File -Force -Filter '*.tmp' -ErrorAction SilentlyContinue) }

# --- unique temp names ---
$ta = Get-TempSibling (Join-Path $rb 'x.json'); $tb = Get-TempSibling (Join-Path $rb 'x.json')
Check 'Get-TempSibling: <file>.<PID>.<guid>.tmp, two calls differ' ($ta -ne $tb -and $ta -match ('x\.json\.' + $PID + '\.[0-9a-f]{32}\.tmp$') -and $tb -match '\.tmp$')

# --- Save-FileAtomic / Move-IntoPlace ---
$f1 = Join-Path $rb 'sub\a.bin'
Save-FileAtomic $f1 (B 'one')
Check 'Save-FileAtomic: creates the file (and the folder) when the target is absent, no *.tmp left' ((Read-Utf8 $f1) -eq 'one' -and (TmpLeft $rb).Count -eq 0)
Save-FileAtomic $f1 (B 'two')
Check 'Save-FileAtomic: replaces an existing file, no *.tmp left' ((Read-Utf8 $f1) -eq 'two' -and (TmpLeft $rb).Count -eq 0)
$sw0 = [Diagnostics.Stopwatch]::StartNew(); $thr = $false
try { Move-IntoPlace -Tmp (Join-Path $rb 'sub\nope.tmp') -Dest $f1 } catch { $thr = $true }
Check 'Move-IntoPlace: missing temp file -> throws at once (no 3 s retry loop), the old file is intact' ($thr -and $sw0.ElapsedMilliseconds -lt 1500 -and (Read-Utf8 $f1) -eq 'two')
# the move fails -> the old file stays, the temp file is removed
$realMove = ${function:Move-IntoPlace}
function Move-IntoPlace { param([string]$Tmp, [string]$Dest, [int]$TimeoutMs = 3000) throw [IO.IOException]::new('simulated: file is locked') }
$thr = $false; try { Save-FileAtomic $f1 (B 'three') } catch { $thr = $true }
Set-Item -Path function:Move-IntoPlace -Value $realMove
Check 'Save-FileAtomic: failed move keeps the OLD file, throws, and removes its temp file' ($thr -and (Read-Utf8 $f1) -eq 'two' -and (TmpLeft $rb).Count -eq 0)
# the target is a directory: Move/Replace cannot succeed; retries for TimeoutMs, then gives up and leaves everything as it was
$dirTarget = Join-Path $rb 'isdir'; New-Item -ItemType Directory -Path $dirTarget -Force | Out-Null
$sw0 = [Diagnostics.Stopwatch]::StartNew(); $thr = $false
try { Save-FileAtomic $dirTarget (B 'x') -TimeoutMs 300 } catch { $thr = $true }
Check 'Save-FileAtomic: unmovable target -> retries ~TimeoutMs then throws; target and folder untouched, temp removed' ($thr -and $sw0.ElapsedMilliseconds -ge 250 -and $sw0.ElapsedMilliseconds -lt 5000 -and (Test-Path -LiteralPath $dirTarget -PathType Container) -and (TmpLeft $rb).Count -eq 0)
# two writers with different temp names do not clobber each other's temp file
$fw = Join-Path $rb 'two.bin'
$tA = Get-TempSibling $fw; $tB = Get-TempSibling $fw
[IO.File]::WriteAllBytes($tA, (B 'AAAA')); [IO.File]::WriteAllBytes($tB, (B 'BBBB'))
Move-IntoPlace -Tmp $tA -Dest $fw
Check 'Two writers: A moved in, B temp still holds its own content' ((Read-Utf8 $fw) -eq 'AAAA' -and (Read-Utf8 $tB) -eq 'BBBB' -and -not (Test-Path -LiteralPath $tA))
Move-IntoPlace -Tmp $tB -Dest $fw
Check 'Two writers: B replaces A, no temp files left' ((Read-Utf8 $fw) -eq 'BBBB' -and (TmpLeft $rb).Count -eq 0 -or (TmpLeft $rb | Where-Object { $_.FullName -like '*two.bin*' }).Count -eq 0)
# real concurrency: two runspaces hammer the same file
$cf = Join-Path $rb 'conc.bin'
$ps = @(); $hs = @()
foreach ($tag in @('A', 'B')) {
    $p = [powershell]::Create()
    [void]$p.AddScript('param($eng, $file, $tag) $ErrorActionPreference = "Stop"; . $eng; $n = 0; for ($i = 0; $i -lt 40; $i++) { try { Save-FileAtomic $file ([Text.Encoding]::UTF8.GetBytes($tag * 2000)); $n++ } catch { } }; $n').AddArgument($engineScript).AddArgument($cf).AddArgument($tag)
    $ps += $p; $hs += $p.BeginInvoke()
}
$okCounts = @(); for ($i = 0; $i -lt 2; $i++) { $okCounts += @($ps[$i].EndInvoke($hs[$i]))[0]; $ps[$i].Dispose() }
$cc = Read-Utf8 $cf
Check 'Two concurrent writers (2 runspaces x 40): file is always one complete payload, all writes succeeded, no *.tmp left' (($cc -ceq ('A' * 2000) -or $cc -ceq ('B' * 2000)) -and $okCounts[0] -eq 40 -and $okCounts[1] -eq 40 -and (TmpLeft $rb | Where-Object { $_.FullName -like '*conc.bin*' }).Count -eq 0)
# state.json goes through Save-FileAtomic: a failed move keeps the old state, no temp left
$realStateFile = $script:SI_StateFile; $script:SI_StateFile = Join-Path $rb 'st\state.json'
Save-State @{ a = 1 }
$realMove = ${function:Move-IntoPlace}
function Move-IntoPlace { param([string]$Tmp, [string]$Dest, [int]$TimeoutMs = 3000) throw [IO.IOException]::new('simulated: file is locked') }
Save-State @{ a = 2 }
Set-Item -Path function:Move-IntoPlace -Value $realMove
Check 'Save-State: failed move keeps the old state.json intact, no *.tmp left' (((Read-Utf8 $script:SI_StateFile) -match '"a":\s*1') -and (TmpLeft (Join-Path $rb 'st')).Count -eq 0)
$script:SI_StateFile = $realStateFile
Check 'Save-JsonAtomic keeps working through Move-IntoPlace (replace + create)' ((& { $jp = Join-Path $rb 'j.json'; Save-JsonAtomic $jp '{"a":1}'; Save-JsonAtomic $jp '{"a":2}'; (Read-Utf8 $jp).TrimStart([char]0xFEFF) -eq '{"a":2}' -and (TmpLeft $rb | Where-Object { $_.Name -like 'j.json*' }).Count -eq 0 }))
$engTxt = Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8
Check 'Engine has no fixed "<file>.tmp" names and no Move-Item -Force over a target in the save paths' ($engTxt -notmatch "\+ '\.tmp'" -and ([regex]::Match($engTxt, '(?s)function Save-FileAtomic \{.*?\r?\n\}').Value) -notmatch '(?<!Re)Move-Item')

# --- stale *.tmp cleanup ---
$sd = Join-Path $rb 'stale'; New-Item -ItemType Directory -Path (Join-Path $sd 'deep') -Force | Out-Null
$st1 = Join-Path $sd 'a.json.tmp'; $st2 = Join-Path $sd ('deep\b.png.1234.' + ('f' * 32) + '.tmp'); $st3 = Join-Path $sd ('fresh.json.99.' + ('a' * 32) + '.tmp'); $st4 = Join-Path $sd 'keep.json'
foreach ($x in @($st1, $st2, $st3, $st4)) { [IO.File]::WriteAllText($x, 'x') }
foreach ($x in @($st1, $st2, $st4)) { (Get-Item -LiteralPath $x).LastWriteTime = (Get-Date).AddHours(-2) }
$removedN = Remove-StaleTempFiles -Root $sd
Check 'Remove-StaleTempFiles: removes old *.tmp (old and new naming), keeps a fresh *.tmp and non-tmp files' ($removedN -eq 2 -and -not (Test-Path -LiteralPath $st1) -and -not (Test-Path -LiteralPath $st2) -and (Test-Path -LiteralPath $st3) -and (Test-Path -LiteralPath $st4))
Check 'Remove-StaleTempFiles: missing folder -> 0, no error' ((Remove-StaleTempFiles -Root (Join-Path $rb 'nonexistent')) -eq 0)

# --- old/new home comparison ---
$hb = Join-Path $rb 'homes'; New-Item -ItemType Directory -Path $hb -Force | Out-Null
$hOld = Join-Path $hb 'ShadowIcons'; $hNew = Join-Path $hb 'Glyphix'
Check 'Get-HomeRelation: separate folders' ((Get-HomeRelation $hOld $hNew) -eq 'separate')
Check 'Get-HomeRelation: sibling with the same name prefix (ShadowIcons vs ShadowIcons2) is separate' ((Get-HomeRelation $hOld ($hOld + '2')) -eq 'separate')
Check 'Get-HomeRelation: equal (trailing separator, different case, "..\" segments)' ((Get-HomeRelation $hOld ($hOld + [IO.Path]::DirectorySeparatorChar)) -eq 'equal' -and (Get-HomeRelation $hOld $hOld.ToUpperInvariant()) -eq 'equal' -and (Get-HomeRelation $hOld (Join-Path $hb 'x/../ShadowIcons')) -eq 'equal')
Check 'Get-HomeRelation: new inside old / old inside new' ((Get-HomeRelation $hOld (Join-Path $hOld 'Glyphix')) -eq 'new-in-old' -and (Get-HomeRelation (Join-Path $hNew 'old') $hNew) -eq 'old-in-new' -and (Get-HomeRelation $hOld (Join-Path $hb 'ShadowIcons/a/../b')) -eq 'new-in-old')
Check 'Get-HomeRelation: empty path -> unknown' ((Get-HomeRelation '' $hNew) -eq 'unknown' -and (Get-HomeRelation $hOld '') -eq 'unknown')
Check 'Test-SafeOldHomeDelete: inside old = yes; old itself, outside, inside new = no' ((Test-SafeOldHomeDelete (Join-Path $hOld 'packs') $hOld $hNew) -and -not (Test-SafeOldHomeDelete $hOld $hOld $hNew) -and -not (Test-SafeOldHomeDelete (Join-Path $hb 'other') $hOld $hNew) -and -not (Test-SafeOldHomeDelete (Join-Path $hNew 'packs') $hOld $hNew) -and -not (Test-SafeOldHomeDelete (Join-Path $hOld 'packs/../../other') $hOld $hNew))
Check 'Test-SafeOldHomeDelete: refuses everything when the homes are equal or nested' (-not (Test-SafeOldHomeDelete (Join-Path $hOld 'packs') $hOld $hOld) -and -not (Test-SafeOldHomeDelete (Join-Path $hOld 'packs') $hOld (Join-Path $hOld 'new')) -and -not (Test-SafeOldHomeDelete (Join-Path $hOld 'new/packs') $hOld (Join-Path $hOld 'new')) -and -not (Test-SafeOldHomeDelete (Join-Path $hNew 'old/packs') (Join-Path $hNew 'old') $hNew))
# destructive functions on nested homes: nothing is moved or deleted
$saveOld = $script:SI_OldHome; $saveHome = $script:SI_Home
foreach ($case in @(@('new inside old', $hOld, (Join-Path $hOld 'Glyphix')), @('old inside new', (Join-Path $hNew 'legacy'), $hNew), @('equal (other spelling)', $hOld, ($hOld + [IO.Path]::DirectorySeparatorChar)))) {
    $script:SI_OldHome = $case[1]; $script:SI_Home = $case[2]
    $o = $script:SI_OldHome
    New-Item -ItemType Directory -Path (Join-Path $o 'packs\p1') -Force | Out-Null; New-Item -ItemType Directory -Path (Join-Path $o 'backup') -Force | Out-Null; New-Item -ItemType Directory -Path (Join-Path $o 'start11') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $o 'packs\p1\a.ico'), 'ico'); [IO.File]::WriteAllText((Join-Path $o 'backup\index.json'), '[]'); [IO.File]::WriteAllText((Join-Path $o 'start11\t.png'), 'png')
    $skipR = Get-LegacyMigrationSkipReason
    $incomp = Test-LegacyMigrationIncomplete
    $mr = Invoke-LegacyMigration
    $cl = Remove-LegacyHomeIfUnused
    $intact = (Test-Path -LiteralPath (Join-Path $o 'packs\p1\a.ico')) -and (Test-Path -LiteralPath (Join-Path $o 'backup\index.json')) -and (Test-Path -LiteralPath (Join-Path $o 'start11\t.png'))
    Check ("Homes $($case[0]): skip reason set, migration not run, cleanup refused, no file deleted") ([bool]$skipR -and -not $incomp -and -not $mr.Migrated -and -not $cl -and $intact)
    Remove-Item -LiteralPath $hb -Recurse -Force; New-Item -ItemType Directory -Path $hb -Force | Out-Null
}
$script:SI_OldHome = $saveOld; $script:SI_Home = $saveHome
Check 'Homes: skip reason for nested folders is not the "same folder" one' ((& { $script:SI_OldHome = $hOld; $script:SI_Home = (Join-Path $hOld 'g'); New-Item -ItemType Directory -Path $hOld -Force | Out-Null; $r = Get-LegacyMigrationSkipReason; $script:SI_OldHome = $saveOld; $script:SI_Home = $saveHome; $r -eq 'папки вложены друг в друга' }))
Check 'Engine: every tree delete under the old home goes through Remove-OldTree (Remove-TreeSafe: no junction traversal) and is guarded by Test-SafeOldHomeDelete' ((@([regex]::Matches($engTxt, 'Remove-OldTree (\$oldS11|\$s\.Dir|\$oa|\$d)\b')).Count -eq 4) -and (@([regex]::Matches($engTxt, 'Remove-Item -LiteralPath (\$oldS11|\$s\.Dir|\$oa|\$d) -Recurse')).Count -eq 0) -and (@([regex]::Matches($engTxt, 'Test-SafeOldHomeDelete')).Count -ge 5))

# --- uninstall helper ---
$hs1 = New-UninstallHelperScript -WaitPid 4242 -AppDir "C:\Users\O'Neil\AppData\Local\Glyphix\app" -HomeDir "C:\Users\O'Neil\AppData\Local\Glyphix"
$te = $null; $er = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($hs1, [ref]$te, [ref]$er)
Check "New-UninstallHelperScript: parses (0 errors), carries the PID and the paths (apostrophes doubled), waits before deleting, no cmd.exe/rmdir" ($er.Count -eq 0 -and $hs1 -match '\$wp = 4242' -and $hs1 -match "O''Neil" -and $hs1 -match 'Get-Process -Id \$wp' -and $hs1.IndexOf('Get-Process') -lt $hs1.IndexOf('Remove-Item') -and $hs1 -notmatch 'cmd|rmdir')
$thr = $false; try { Start-UninstallHelper -AppDir (Join-Path $rb 'elsewhere\app') -HomeDir (Join-Path $rb 'home1') } catch { $thr = $true }
Check 'Start-UninstallHelper: refuses an app dir that is not inside the home dir' $thr
$uh = Join-Path $rb 'uhome'; New-Item -ItemType Directory -Path (Join-Path $uh 'app\sub') -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $uh 'app\sub\f.txt'), 'x')
$pwshExe = (Get-Process -Id $PID).Path
$sleeper = Start-Process -FilePath $pwshExe -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 4') -PassThru
$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((New-UninstallHelperScript -WaitPid $sleeper.Id -AppDir (Join-Path $uh 'app') -HomeDir $uh)))
$helper = Start-Process -FilePath $pwshExe -ArgumentList @('-NoProfile', '-EncodedCommand', $enc) -PassThru
Start-Sleep -Milliseconds 1500
$stillThere = Test-Path -LiteralPath (Join-Path $uh 'app\sub\f.txt')
for ($i = 0; $i -lt 60 -and (Test-Path -LiteralPath $uh); $i++) { Start-Sleep -Milliseconds 300 }
Check 'Uninstall helper (real run): keeps the app dir while the waited-for process lives, deletes app dir and the empty home dir after it exits' ($stillThere -and -not (Test-Path -LiteralPath $uh))
try { if (-not $helper.HasExited) { $helper.Kill() } } catch { }
$unTxt = [regex]::Match($engTxt, '(?s)function Uninstall-App \{.*?\r?\n\}').Value
Check 'Uninstall-App: falls back to Start-UninstallHelper (waits for this PID), no blind ping/rmdir; still sets the no-log flag' ($unTxt -match 'Start-UninstallHelper .*-WaitPid \$PID' -and $unTxt -notmatch 'ping -n|rmdir' -and $unTxt -match 'SI_NoLogFile = \$true')

# --- installer: structure ---
$instPath = Join-Path $bdir 'install.ps1'
$instTxt = [IO.File]::ReadAllText($instPath)
$ia = $null; $ie = $null; $iast = [System.Management.Automation.Language.Parser]::ParseInput($instTxt, [ref]$ia, [ref]$ie)
$topStatements = @($iast.EndBlock.Statements)
Check 'install.ps1: parses, the whole body is ONE top-level `& { ... }` statement (nothing leaks to the global scope under irm | iex)' ($ie.Count -eq 0 -and $topStatements.Count -eq 1 -and $topStatements[0] -is [System.Management.Automation.Language.PipelineAst] -and $topStatements[0].PipelineElements[0].InvocationOperator -eq 'Ampersand' -and $null -eq $iast.ParamBlock)
Check 'install.ps1: stays ASCII, no leftover global-preference juggling, size limit of Test-InstallerBytes respected' (-not ($instTxt -cmatch '[^\x00-\x7F]') -and $instTxt -notmatch 'siOldEap' -and (Test-InstallerBytes ([IO.File]::ReadAllBytes($instPath))))
$iWait = $instTxt.IndexOf('$siStop = Stop-GlyphixRunning'); $iStage = $instTxt.IndexOf('WriteAllBytes($dest'); $iSwap = $instTxt.IndexOf('Invoke-DirSwap -Cur'); $iLaunch = $instTxt.IndexOf('Start-Process -FilePath (Join-Path $env:SystemRoot')
Check 'install.ps1 order: download+verify -> close/stop Glyphix -> stage in app.new -> swap -> launch (once, guarded by a running check)' ($instTxt.IndexOf('DownloadData') -lt $iWait -and $iWait -lt $iStage -and $iStage -lt $iSwap -and $iSwap -lt $iLaunch -and ([regex]::Matches($instTxt, 'Start-Process -FilePath').Count -eq 1) -and $instTxt -match 'Get-GlyphixProcs\)\.Count -gt 0\) -or \(Test-GlyphixMutex')
Check 'install.ps1: never writes into app\ directly (stage dir app.new) and never does Move-Item -Force over the live files' ($instTxt -match "'app\.new'" -and $instTxt -match "'app\.old'" -and $instTxt -notmatch '(?<!Re)Move-Item' -and $instTxt -notmatch '\+ ''\.tmp''')

# --- installer helpers (extracted from install.ps1 and run as pure functions) ---
$hm = [regex]::Match($instTxt, '(?s)# BEGIN-HELPERS[^\r\n]*\r?\n(.*?)# END-HELPERS')
Check 'install.ps1: helper block markers found' $hm.Success
Invoke-Expression $hm.Groups[1].Value
function New-Tree($root, $files) { New-Item -ItemType Directory -Path $root -Force | Out-Null; foreach ($k in $files.Keys) { $p = Join-Path $root $k; New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null; [IO.File]::WriteAllText($p, [string]$files[$k]) } }
$ib = Join-Path $rb 'inst'
# swap: success
$r1 = Join-Path $ib 'ok'; New-Tree (Join-Path $r1 'app') @{ 'old.txt' = 'OLD'; 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r1 'app.new') @{ 'Engine.ps1' = 'v2'; 'assets\a.png' = 'png' }
Invoke-DirSwap -Cur (Join-Path $r1 'app') -New (Join-Path $r1 'app.new') -Old (Join-Path $r1 'app.old')
Check 'Invoke-DirSwap: new version in app\, old files gone, no app.new / app.old left' ((Read-Utf8 (Join-Path $r1 'app\Engine.ps1')) -eq 'v2' -and (Test-Path -LiteralPath (Join-Path $r1 'app\assets\a.png')) -and -not (Test-Path -LiteralPath (Join-Path $r1 'app\old.txt')) -and -not (Test-Path -LiteralPath (Join-Path $r1 'app.new')) -and -not (Test-Path -LiteralPath (Join-Path $r1 'app.old')))
# swap: first install (no app)
$r2 = Join-Path $ib 'first'; New-Tree (Join-Path $r2 'app.new') @{ 'Engine.ps1' = 'v2' }
Invoke-DirSwap -Cur (Join-Path $r2 'app') -New (Join-Path $r2 'app.new') -Old (Join-Path $r2 'app.old')
Check 'Invoke-DirSwap: first install (no app\ yet) works' ((Read-Utf8 (Join-Path $r2 'app\Engine.ps1')) -eq 'v2' -and -not (Test-Path -LiteralPath (Join-Path $r2 'app.new')))
# swap: stale app.old from an earlier run is replaced
$r3 = Join-Path $ib 'stale'; New-Tree (Join-Path $r3 'app') @{ 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r3 'app.old') @{ 'junk.txt' = 'j' }; New-Tree (Join-Path $r3 'app.new') @{ 'Engine.ps1' = 'v2' }
Invoke-DirSwap -Cur (Join-Path $r3 'app') -New (Join-Path $r3 'app.new') -Old (Join-Path $r3 'app.old')
Check 'Invoke-DirSwap: stale app.old does not get in the way' ((Read-Utf8 (Join-Path $r3 'app\Engine.ps1')) -eq 'v2' -and -not (Test-Path -LiteralPath (Join-Path $r3 'app.old')))
# swap: prepared folder missing -> nothing changes
$r4 = Join-Path $ib 'nonew'; New-Tree (Join-Path $r4 'app') @{ 'Engine.ps1' = 'v1' }
$thr = $false; try { Invoke-DirSwap -Cur (Join-Path $r4 'app') -New (Join-Path $r4 'app.new') -Old (Join-Path $r4 'app.old') } catch { $thr = $true }
Check 'Invoke-DirSwap: missing app.new -> throws, the installed app is untouched' ($thr -and (Read-Utf8 (Join-Path $r4 'app\Engine.ps1')) -eq 'v1' -and -not (Test-Path -LiteralPath (Join-Path $r4 'app.old')))
# swap: second rename fails -> roll back
$r5 = Join-Path $ib 'rollback'; New-Tree (Join-Path $r5 'app') @{ 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r5 'app.new') @{ 'Engine.ps1' = 'v2' }
$script:moveLog = New-Object System.Collections.ArrayList
$failSecond = { param($a, $b) [void]$script:moveLog.Add((Split-Path -Leaf $a) + '>' + (Split-Path -Leaf $b)); if ((Split-Path -Leaf $a) -eq 'app.new') { throw [IO.IOException]::new('simulated: cannot move') }; [IO.Directory]::Move($a, $b) }
$thr = $false; try { Invoke-DirSwap -Cur (Join-Path $r5 'app') -New (Join-Path $r5 'app.new') -Old (Join-Path $r5 'app.old') -Mover $failSecond -TimeoutMs 200 } catch { $thr = $true }
Check 'Invoke-DirSwap: app.new -> app fails -> app.old is renamed back (rollback), previous version intact, throws' ($thr -and (Read-Utf8 (Join-Path $r5 'app\Engine.ps1')) -eq 'v1' -and -not (Test-Path -LiteralPath (Join-Path $r5 'app.old')) -and (Test-Path -LiteralPath (Join-Path $r5 'app.new')) -and ($script:moveLog -contains 'app>app.old') -and ($script:moveLog -contains 'app.old>app'))
# swap: first rename fails (folder locked) -> nothing moved
$r6 = Join-Path $ib 'locked'; New-Tree (Join-Path $r6 'app') @{ 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r6 'app.new') @{ 'Engine.ps1' = 'v2' }
$failFirst = { param($a, $b) throw [UnauthorizedAccessException]::new('simulated: in use') }
$thr = $false; try { Invoke-DirSwap -Cur (Join-Path $r6 'app') -New (Join-Path $r6 'app.new') -Old (Join-Path $r6 'app.old') -Mover $failFirst -TimeoutMs 200 } catch { $thr = $true }
Check 'Invoke-DirSwap: app locked (app -> app.old fails) -> throws, app\ untouched, app.new kept for the caller to clean' ($thr -and (Read-Utf8 (Join-Path $r6 'app\Engine.ps1')) -eq 'v1' -and (Test-Path -LiteralPath (Join-Path $r6 'app.new')) -and -not (Test-Path -LiteralPath (Join-Path $r6 'app.old')))
# swap: transient failure (twice) then success -> retried
$r7 = Join-Path $ib 'retry'; New-Tree (Join-Path $r7 'app') @{ 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r7 'app.new') @{ 'Engine.ps1' = 'v2' }
$script:tries = 0
$flaky = { param($a, $b) $script:tries++; if ($script:tries -le 2) { throw [IO.IOException]::new('simulated: busy') }; [IO.Directory]::Move($a, $b) }
Invoke-DirSwap -Cur (Join-Path $r7 'app') -New (Join-Path $r7 'app.new') -Old (Join-Path $r7 'app.old') -Mover $flaky -TimeoutMs 3000
Check 'Invoke-DirSwap: a busy folder is retried and the swap then succeeds' ((Read-Utf8 (Join-Path $r7 'app\Engine.ps1')) -eq 'v2' -and $script:tries -ge 3)
# swap: rollback also fails -> message tells where the previous version is
$r8 = Join-Path $ib 'rbfail'; New-Tree (Join-Path $r8 'app') @{ 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r8 'app.new') @{ 'Engine.ps1' = 'v2' }
$failAll2 = { param($a, $b) if ((Split-Path -Leaf $a) -eq 'app') { [IO.Directory]::Move($a, $b) } else { throw [IO.IOException]::new('simulated') } }
$msg8 = ''; try { Invoke-DirSwap -Cur (Join-Path $r8 'app') -New (Join-Path $r8 'app.new') -Old (Join-Path $r8 'app.old') -Mover $failAll2 -TimeoutMs 100 } catch { $msg8 = $_.Exception.Message }
Check 'Invoke-DirSwap: rollback failure -> error names app.old, previous version still on disk in app.old' ($msg8 -match 'app\.old' -and (Read-Utf8 (Join-Path $r8 'app.old\Engine.ps1')) -eq 'v1')
# swap: refuses folders that are not siblings
$thr = $false; try { Invoke-DirSwap -Cur (Join-Path $r1 'app') -New (Join-Path $r1 'app.new') -Old (Join-Path $rb 'elsewhere') } catch { $thr = $true }
Check 'Invoke-DirSwap: refuses an Old/New folder that is not next to Cur' $thr
# leftovers after an interrupted run
$r9 = Join-Path $ib 'crash'; New-Tree (Join-Path $r9 'app.old') @{ 'Engine.ps1' = 'v1' }; New-Tree (Join-Path $r9 'app.new') @{ 'Engine.ps1' = 'v2' }
[IO.File]::WriteAllText((Join-Path $r9 'state.json.tmp'), 'x'); (Get-Item -LiteralPath (Join-Path $r9 'state.json.tmp')).LastWriteTime = (Get-Date).AddHours(-1)
[IO.File]::WriteAllText((Join-Path $r9 'fresh.tmp'), 'x')
$notes = @(Repair-InstallLeftovers -Root $r9 -Cur (Join-Path $r9 'app') -New (Join-Path $r9 'app.new') -Old (Join-Path $r9 'app.old'))
Check 'Repair-InstallLeftovers: swap interrupted between the renames (no app, app.old exists) -> previous version restored; app.new removed; stale *.tmp removed, fresh kept' ((Read-Utf8 (Join-Path $r9 'app\Engine.ps1')) -eq 'v1' -and -not (Test-Path -LiteralPath (Join-Path $r9 'app.old')) -and -not (Test-Path -LiteralPath (Join-Path $r9 'app.new')) -and -not (Test-Path -LiteralPath (Join-Path $r9 'state.json.tmp')) -and (Test-Path -LiteralPath (Join-Path $r9 'fresh.tmp')) -and $notes.Count -ge 3)
$r10 = Join-Path $ib 'crash2'; New-Tree (Join-Path $r10 'app') @{ 'Engine.ps1' = 'v2' }; New-Tree (Join-Path $r10 'app.old') @{ 'Engine.ps1' = 'v1' }
[void](Repair-InstallLeftovers -Root $r10 -Cur (Join-Path $r10 'app') -New (Join-Path $r10 'app.new') -Old (Join-Path $r10 'app.old'))
Check 'Repair-InstallLeftovers: app exists + app.old exists -> app kept, app.old removed' ((Read-Utf8 (Join-Path $r10 'app\Engine.ps1')) -eq 'v2' -and -not (Test-Path -LiteralPath (Join-Path $r10 'app.old')))
Check 'Repair-InstallLeftovers: missing root -> nothing, no error' (@(Repair-InstallLeftovers -Root (Join-Path $ib 'none') -Cur (Join-Path $ib 'none\app') -New (Join-Path $ib 'none\app.new') -Old (Join-Path $ib 'none\app.old')).Count -eq 0)

# --- installer: find running Glyphix / wait ---
$fakeProcs = @(
    [pscustomobject]@{ ProcessId = 100; CommandLine = 'powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\Users\u\AppData\Local\Glyphix\app\Glyphix.ps1"' },
    [pscustomobject]@{ ProcessId = 101; CommandLine = 'powershell.exe -File C:\x\Glyphix.ps1 -Cli -Apply shadow' },
    [pscustomobject]@{ ProcessId = 102; CommandLine = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Temp\glyphix_install_ab12cd34.ps1"' },
    [pscustomobject]@{ ProcessId = 103; CommandLine = 'powershell.exe -File "C:\work\NotGlyphix.ps1.bak"' },
    [pscustomobject]@{ ProcessId = 104; CommandLine = $null },
    [pscustomobject]@{ ProcessId = 105; CommandLine = 'powershell.exe -File "C:\Users\u\AppData\Local\Glyphix\app\Glyphix.ps1"' }
)
$sel = @(Select-GlyphixProcs $fakeProcs 105)
Check 'Select-GlyphixProcs: matches Glyphix.ps1 (GUI and -Cli), not the installer copy, not look-alikes, not our own PID' (($sel.ProcessId -join ',') -eq '100,101')
# --- 2.2.1: the old GUI (no mutex, cwd = app\) must be found by its command line, closed, then stopped; shortcuts/launch must not use app\ as cwd ---
Check 'Test-GlyphixCommandLine: Glyphix.ps1 and the old name ShadowIcons.ps1 (quoted or not, any slash); not look-alikes' (
    (Test-GlyphixCommandLine 'powershell.exe -NoProfile -STA -File "C:\Users\u\AppData\Local\Glyphix\app\Glyphix.ps1"') -and
    (Test-GlyphixCommandLine 'powershell.exe -File C:\x\ShadowIcons.ps1 -Cli') -and
    (Test-GlyphixCommandLine "powershell.exe -File 'C:\x\shadowicons.PS1'") -and
    (Test-GlyphixCommandLine 'pwsh -File /home/u/Glyphix.ps1') -and
    (Test-GlyphixCommandLine 'Glyphix.ps1') -and
    -not (Test-GlyphixCommandLine 'powershell.exe -File "C:\Temp\glyphix_install_ab12cd34.ps1"') -and
    -not (Test-GlyphixCommandLine 'powershell.exe -File "C:\work\NotGlyphix.ps1.bak"') -and
    -not (Test-GlyphixCommandLine 'powershell.exe -File C:\x\MyShadowIcons.ps1') -and
    -not (Test-GlyphixCommandLine 'powershell.exe -Command "Get-Content Glyphix.psm1"') -and
    -not (Test-GlyphixCommandLine '') -and -not (Test-GlyphixCommandLine $null))
$sel2 = @(Select-GlyphixProcs @(
    [pscustomobject]@{ ProcessId = 10; CommandLine = 'powershell.exe -NoProfile -STA -WindowStyle Hidden -File "C:\Users\u\AppData\Local\Glyphix\app\Glyphix.ps1"' },
    [pscustomobject]@{ ProcessId = 11; CommandLine = 'powershell.exe -File "C:\Users\u\AppData\Local\ShadowIcons\ShadowIcons.ps1"' },
    [pscustomobject]@{ ProcessId = 12; CommandLine = 'powershell.exe -File "C:\Other\script.ps1"' }) 999)
Check 'Select-GlyphixProcs: the 2.1.0 GUI (Glyphix.ps1) and an old ShadowIcons.ps1 are found, an unrelated script is not' (($sel2.ProcessId -join ',') -eq '10,11')
function New-StopScript($pids, $diesOnClose, $stubborn) {
    $script:alive = New-Object System.Collections.ArrayList; foreach ($i in $pids) { [void]$script:alive.Add([int]$i) }
    $script:closeCalls = 0; $script:killed = New-Object System.Collections.ArrayList; $script:diesOnClose = @($diesOnClose); $script:stubborn = @($stubborn)
}
$sg = { @($script:alive | ForEach-Object { [pscustomobject]@{ ProcessId = $_ } }) }
$sc = { param($procs) $script:closeCalls++; foreach ($p in $procs) { if ($script:diesOnClose -contains [int]$p.ProcessId) { $script:alive.Remove([int]$p.ProcessId) } } }
$sk = { param($p) if ($script:stubborn -contains [int]$p.ProcessId) { throw 'access denied' }; [void]$script:killed.Add([int]$p.ProcessId); $script:alive.Remove([int]$p.ProcessId) }
$nomtx = { $false }
New-StopScript @(5, 6) @(5, 6) @()
$r = Stop-GlyphixRunning -GraceSec 2 -SleepMs 20 -GetProcs $sg -IsMutexHeld $nomtx -Close $sc -Kill $sk
Check 'Stop-GlyphixRunning: both close politely -> Closed 5,6, nothing killed, asked once' ((($r.Closed | Sort-Object) -join ',') -eq '5,6' -and $r.Killed.Count -eq 0 -and $r.Failed.Count -eq 0 -and $script:closeCalls -eq 1 -and $script:killed.Count -eq 0)
New-StopScript @(5, 6) @(5) @()
$swK = [Diagnostics.Stopwatch]::StartNew()
$r = Stop-GlyphixRunning -GraceSec 1 -SleepMs 50 -GetProcs $sg -IsMutexHeld $nomtx -Close $sc -Kill $sk
Check 'Stop-GlyphixRunning: one ignores the close request -> after the grace period (~1 s) only that one is stopped' (($r.Closed -join ',') -eq '5' -and ($r.Killed -join ',') -eq '6' -and $r.Failed.Count -eq 0 -and ($script:killed -join ',') -eq '6' -and $swK.ElapsedMilliseconds -ge 900 -and $swK.ElapsedMilliseconds -lt 8000)
New-StopScript @(7) @() @(7)
$r = Stop-GlyphixRunning -GraceSec 1 -KillWaitSec 1 -SleepMs 50 -GetProcs $sg -IsMutexHeld $nomtx -Close $sc -Kill $sk
Check 'Stop-GlyphixRunning: a process that cannot be stopped is reported in Failed (the installer then aborts before touching anything)' (($r.Failed -join ',') -eq '7' -and $r.Killed.Count -eq 0)
New-StopScript @() @() @()
$r = Stop-GlyphixRunning -GraceSec 1 -GetProcs $sg -IsMutexHeld $nomtx -Close $sc -Kill $sk
Check 'Stop-GlyphixRunning: nothing running -> empty result, no close request' ($r.Closed.Count -eq 0 -and $r.Killed.Count -eq 0 -and $r.Failed.Count -eq 0 -and -not $r.MutexOnly -and $script:closeCalls -eq 0)
New-StopScript @() @() @()
$r = Stop-GlyphixRunning -GraceSec 1 -SleepMs 50 -GetProcs $sg -IsMutexHeld { $true } -Close $sc -Kill $sk
Check 'Stop-GlyphixRunning: mutex held but no process of ours found -> MutexOnly, nothing killed' ($r.MutexOnly -and $r.Killed.Count -eq 0 -and $r.Failed.Count -eq 0)
New-StopScript @(5) @(5) @()
$script:mp = 0
$r = Stop-GlyphixRunning -GraceSec 3 -SleepMs 20 -GetProcs $sg -IsMutexHeld { $script:mp++; $script:mp -le 3 } -Close $sc -Kill $sk
Check 'Stop-GlyphixRunning: waits until the mutex is released as well, then reports a clean close' (($r.Closed -join ',') -eq '5' -and -not $r.MutexOnly -and $script:mp -ge 4)
Check 'install.ps1: grace period is 8 s, a process that cannot be stopped aborts before the swap' ($instTxt -match 'Stop-GlyphixRunning -GraceSec 8' -and $instTxt -match '(?s)\$siStop\.Failed\.Count -gt 0\) \{\s+throw' -and $instTxt.IndexOf('$siStop.Failed.Count') -lt $instTxt.IndexOf('WriteAllBytes($dest'))

# swap fallback: decision logic (pure)
$ioEx = [IO.IOException]::new('The process cannot access the file because it is being used by another process.')
$wrapped = $null; try { [IO.Directory]::Move((Join-Path $rb 'nonexistent_a'), (Join-Path $rb 'nonexistent_b')) } catch { $wrapped = $_.Exception }
Check 'Get-SwapFallbackDecision: busy folder (IOException), app\ in place, app.new ready -> filewise' ((Get-SwapFallbackDecision $ioEx $true $true) -eq 'filewise' -and (Get-SwapFallbackDecision ([UnauthorizedAccessException]::new('denied')) $true $true) -eq 'filewise')
Check 'Get-SwapFallbackDecision: IOException wrapped by PowerShell (MethodInvocationException) is recognised too' ((Get-SwapFallbackDecision ([System.Management.Automation.MethodInvocationException]::new('Exception calling "Move"', $ioEx)) $true $true) -eq 'filewise')
Check 'Get-SwapFallbackDecision: app\ missing (rollback failed) or app.new missing -> abort' ((Get-SwapFallbackDecision $ioEx $false $true) -eq 'abort' -and (Get-SwapFallbackDecision $ioEx $true $false) -eq 'abort')
Check 'Get-SwapFallbackDecision: not an I/O error (refusing to swap, bad argument) or no error -> abort' ((Get-SwapFallbackDecision ([InvalidOperationException]::new('refusing to swap')) $true $true) -eq 'abort' -and (Get-SwapFallbackDecision ([ArgumentException]::new('x')) $true $true) -eq 'abort' -and (Get-SwapFallbackDecision $null $true $true) -eq 'abort')
# the real failure of the owner's PC: app\ is the current directory of a process -> Directory.Move fails -> the fallback replaces the files
$fw = Join-Path $ib 'fw_ok'
New-Tree (Join-Path $fw 'app') @{ 'Engine.ps1' = 'v1'; 'Glyphix.ps1' = 'g1'; 'old_only.txt' = 'x'; 'assets\app.ico' = 'ico1' }
New-Tree (Join-Path $fw 'app.new') @{ 'Engine.ps1' = 'v2'; 'Glyphix.ps1' = 'g2'; 'assets\app.ico' = 'ico2'; 'assets\logo.png' = 'png2' }
$fwSha = [ordered]@{}; foreach ($k in @('Engine.ps1', 'Glyphix.ps1', 'assets/app.ico', 'assets/logo.png')) { $fwSha[$k] = Get-FileShaHex (Join-Path (Join-Path $fw 'app.new') ($k.Replace('/', [string][IO.Path]::DirectorySeparatorChar))) }
$lockMove = { param($a, $b) throw [IO.IOException]::new('The process cannot access the file because it is being used by another process.') }
$swapErr = $null; try { Invoke-DirSwap -Cur (Join-Path $fw 'app') -New (Join-Path $fw 'app.new') -Old (Join-Path $fw 'app.old') -Mover $lockMove -TimeoutMs 150 } catch { $swapErr = $_.Exception }
$dec = Get-SwapFallbackDecision $swapErr (Test-Path -LiteralPath (Join-Path $fw 'app') -PathType Container) (Test-Path -LiteralPath (Join-Path $fw 'app.new') -PathType Container)
Check 'locked app\ (simulated cwd lock): Invoke-DirSwap fails, app\ intact, decision = filewise' ($swapErr -and $dec -eq 'filewise' -and (Read-Utf8 (Join-Path $fw 'app\Engine.ps1')) -eq 'v1')
Invoke-FileWiseSwap -Cur (Join-Path $fw 'app') -New (Join-Path $fw 'app.new') -Old (Join-Path $fw 'app.old') -Expected $fwSha
$fwOk = $true; foreach ($k in $fwSha.Keys) { if ((Get-FileShaHex (Join-Path (Join-Path $fw 'app') ($k.Replace('/', [string][IO.Path]::DirectorySeparatorChar)))) -ne $fwSha[$k]) { $fwOk = $false } }
Check 'Invoke-FileWiseSwap: every file of the new version is in app\ (sha verified), stale file removed, app.new / app.old / *.tmp gone' ($fwOk -and -not (Test-Path -LiteralPath (Join-Path $fw 'app\old_only.txt')) -and -not (Test-Path -LiteralPath (Join-Path $fw 'app.new')) -and -not (Test-Path -LiteralPath (Join-Path $fw 'app.old')) -and @(Get-ChildItem -LiteralPath $fw -Recurse -Filter *.tmp).Count -eq 0)
# a file cannot be replaced (the process holds it) -> everything is rolled back to the previous version
$fw2 = Join-Path $ib 'fw_rb'
New-Tree (Join-Path $fw2 'app') @{ 'Engine.ps1' = 'v1'; 'Glyphix.ps1' = 'g1'; 'assets\app.ico' = 'ico1' }
New-Tree (Join-Path $fw2 'app.new') @{ 'Engine.ps1' = 'v2'; 'Glyphix.ps1' = 'g2'; 'assets\app.ico' = 'ico2'; 'assets\extra.png' = 'png2' }
$fwSha2 = [ordered]@{}; foreach ($k in @('Engine.ps1', 'Glyphix.ps1', 'assets/app.ico', 'assets/extra.png')) { $fwSha2[$k] = Get-FileShaHex (Join-Path (Join-Path $fw2 'app.new') ($k.Replace('/', [string][IO.Path]::DirectorySeparatorChar))) }
$script:rpl = 0
$failThird = { param($s, $d) $script:rpl++; if ((Split-Path -Leaf $d) -eq 'app.ico' -and [IO.File]::ReadAllText($s) -eq 'ico2') { throw [IO.IOException]::new('simulated: in use') }; if (Test-Path -LiteralPath $d -PathType Leaf) { [IO.File]::Replace($s, $d, [NullString]::Value) } else { [IO.File]::Move($s, $d) } }
$msgFw = ''; try { Invoke-FileWiseSwap -Cur (Join-Path $fw2 'app') -New (Join-Path $fw2 'app.new') -Old (Join-Path $fw2 'app.old') -Expected $fwSha2 -TimeoutMs 150 -Replacer $failThird } catch { $msgFw = $_.Exception.Message }
Check 'Invoke-FileWiseSwap: one file cannot be replaced -> throws, the previous version is restored in full (no half-new app\), the new-only file is removed' ($msgFw -match 'replacing files failed' -and $msgFw -match 'restored' -and (Read-Utf8 (Join-Path $fw2 'app\Engine.ps1')) -eq 'v1' -and (Read-Utf8 (Join-Path $fw2 'app\Glyphix.ps1')) -eq 'g1' -and (Read-Utf8 (Join-Path $fw2 'app\assets\app.ico')) -eq 'ico1' -and -not (Test-Path -LiteralPath (Join-Path $fw2 'app\assets\extra.png')) -and @(Get-ChildItem -LiteralPath (Join-Path $fw2 'app') -Recurse -File).Count -eq 3 -and @(Get-ChildItem -LiteralPath $fw2 -Recurse -Filter *.tmp).Count -eq 0)
# wrong content after the replacement (hash does not match the table) -> rolled back too
$fw3 = Join-Path $ib 'fw_sha'
New-Tree (Join-Path $fw3 'app') @{ 'Engine.ps1' = 'v1'; 'Glyphix.ps1' = 'g1' }
New-Tree (Join-Path $fw3 'app.new') @{ 'Engine.ps1' = 'v2'; 'Glyphix.ps1' = 'g2' }
$fwSha3 = [ordered]@{ 'Engine.ps1' = (Get-FileShaHex (Join-Path $fw3 'app.new\Engine.ps1')); 'Glyphix.ps1' = ('0' * 64) }
$msgFw3 = ''; try { Invoke-FileWiseSwap -Cur (Join-Path $fw3 'app') -New (Join-Path $fw3 'app.new') -Old (Join-Path $fw3 'app.old') -Expected $fwSha3 } catch { $msgFw3 = $_.Exception.Message }
Check 'Invoke-FileWiseSwap: sha mismatch after the replacement -> rolled back to the previous version, error names the file' ($msgFw3 -match 'Glyphix\.ps1' -and (Read-Utf8 (Join-Path $fw3 'app\Engine.ps1')) -eq 'v1' -and (Read-Utf8 (Join-Path $fw3 'app\Glyphix.ps1')) -eq 'g1')
$thr = $false; try { Invoke-FileWiseSwap -Cur (Join-Path $fw 'app') -New (Join-Path $fw 'app.new') -Old (Join-Path $rb 'elsewhere') -Expected $fwSha } catch { $thr = $true }
Check 'Invoke-FileWiseSwap: refuses an Old/New folder that is not next to Cur' $thr
$trF = 0; $flakyRp = { param($s, $d) $script:trF++; if ($script:trF -le 2) { throw [IO.IOException]::new('simulated: busy') }; [IO.File]::Move($s, $d) }
$rtD = Join-Path $ib 'fr'; New-Item -ItemType Directory -Path $rtD -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $rtD 'a.src'), 'A')
Invoke-FileReplace -Src (Join-Path $rtD 'a.src') -Dest (Join-Path $rtD 'a.dst') -TimeoutMs 3000 -Replacer $flakyRp
Check 'Invoke-FileReplace: a busy file is retried, then moved; a real File.Replace over an existing file works' ((Read-Utf8 (Join-Path $rtD 'a.dst')) -eq 'A' -and $script:trF -ge 3 -and (& { [IO.File]::WriteAllText((Join-Path $rtD 'b.src'), 'B2'); [IO.File]::WriteAllText((Join-Path $rtD 'b.dst'), 'B1'); Invoke-FileReplace -Src (Join-Path $rtD 'b.src') -Dest (Join-Path $rtD 'b.dst'); (Read-Utf8 (Join-Path $rtD 'b.dst')) -eq 'B2' -and -not (Test-Path -LiteralPath (Join-Path $rtD 'b.src')) }))
Check 'install.ps1: swap failure falls back to Get-SwapFallbackDecision + Invoke-FileWiseSwap (with the table of hashes) and the launch / shortcuts use the data folder as working directory' ($instTxt -match '(?s)catch \{\s+\$siSwapErr = \$_.*?Get-SwapFallbackDecision.*?Invoke-FileWiseSwap -Cur \$siApp -New \$siNew -Old \$siOld -Expected \$siExp' -and $instTxt -match 'launch\.vbs.*-WorkingDirectory \$siHome' -and $instTxt -notmatch '-WorkingDirectory \$siApp')
$mtxTest = New-Object System.Threading.Mutex($false, 'Local\Glyphix.App')
$heldYes = Test-GlyphixMutex
$mtxTest.Dispose()
Check 'Test-GlyphixMutex: true while Local\Glyphix.App exists, false after it is released (our probe does not keep it alive)' ($heldYes -eq $true -and (Test-GlyphixMutex) -eq $false)

# --- Glyphix.ps1: corrupted app files, single instance, uninstall ---
$glxTxt = [IO.File]::ReadAllText((Join-Path $bdir 'Glyphix.ps1'), [Text.Encoding]::UTF8)
Check 'Install-AppShortcuts: WorkingDirectory = data home (not app\), Glyphix.ps1 sets Set-Location + [Environment]::CurrentDirectory to it at start' ($instFn -match '\$sc\.WorkingDirectory = \$script:SI_Home\b' -and $instFn -notmatch 'WorkingDirectory = \$script:SI_AppDir' -and $glxTxt -match '(?s)\. \$script:EnginePath.*?\[Environment\]::CurrentDirectory = \$script:SI_Home\s+Set-Location -LiteralPath \$script:SI_Home.*?# =+ CLI')
$gAst = $null; $gErr = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($glxTxt, [ref]$gAst, [ref]$gErr)
Check 'Glyphix.ps1: parses; Engine.ps1 read + dot-source sit inside try/catch with the reinstall message and Glyphix-error.log' ($gErr.Count -eq 0 -and $glxTxt -match '(?s)try \{\s+\$script:EngineText = [^\r\n]*ReadAllText[^\r\n]*\s+\. \$script:EnginePath\s+\} catch \{.*?Файлы приложения повреждены — переустановите Glyphix командой.*?Glyphix-error\.log.*?MessageBox.*?exit 1')
Check 'Glyphix.ps1: single instance - named mutex Local\Glyphix.App, "Glyphix уже открыт", exits; mutex released at the end' ($glxTxt -match "System\.Threading\.Mutex\(\`$false, 'Local\\Glyphix\.App'" -and $glxTxt -match 'Glyphix уже открыт' -and $glxTxt.IndexOf('Local\Glyphix.App') -lt $glxTxt.IndexOf('$script:Window.ShowDialog') -and $glxTxt -match 'InstanceMutex\.Dispose')
Check 'Glyphix.ps1: after a successful uninstall the GUI process sets SI_NoLogFile too (before closing) and drops the stale log' ($glxTxt -match '(?s)if \(\$res\.Aborted\).*?\$script:SI_NoLogFile = \$true.*?\$script:Window\.Close\(\)')
Check 'Glyphix.ps1: stale *.tmp cleanup at GUI start' ($glxTxt -match 'Remove-StaleTempFiles')
# real run of a copy with a broken Engine.ps1 (CLI mode: no MessageBox)
$gxd = Join-Path $rb 'brokenapp'; New-Item -ItemType Directory -Path $gxd -Force | Out-Null
$gxTemp = Join-Path $rb 'gxtemp'; New-Item -ItemType Directory -Path $gxTemp -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $bdir 'Glyphix.ps1') -Destination (Join-Path $gxd 'Glyphix.ps1')
foreach ($variant in @('garbage', 'missing')) {
    if ($variant -eq 'garbage') { [IO.File]::WriteAllText((Join-Path $gxd 'Engine.ps1'), 'function Broken { ( } }}} ''unterminated') } else { Remove-Item -LiteralPath (Join-Path $gxd 'Engine.ps1') -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath (Join-Path $gxTemp 'Glyphix-error.log') -Force -ErrorAction SilentlyContinue
    $oldTemp = $env:TEMP; $env:TEMP = $gxTemp
    $out = & $pwshExe -NoProfile -File (Join-Path $gxd 'Glyphix.ps1') -Cli 2>&1 | Out-String
    $rc = $LASTEXITCODE
    $env:TEMP = $oldTemp
    $logp = Join-Path $gxTemp 'Glyphix-error.log'
    Check "Glyphix.ps1 with $variant Engine.ps1 (CLI): exit 1, message + install command printed, error logged to %TEMP%\Glyphix-error.log" ($rc -eq 1 -and $out -match 'Файлы приложения повреждены' -and $out -match 'install\.ps1 \| iex' -and (Test-Path -LiteralPath $logp) -and (Read-Utf8 $logp) -match 'Engine\.ps1')
}
$verNow2 = ([IO.File]::ReadAllText((Join-Path $bdir 'version.txt'))).Trim()
Check 'version.txt is at least 2.2.1' ((Compare-AppVersion $verNow2 '2.2.1') -ge 0)

# =====================================================================
# --- 2.2.0: parallel pack download (HttpClient window of 12) + selective download (icons always; tiles / noname on demand) ---
# Local http server (HttpListener on 127.0.0.1:18110 serving a fixture pack, ~60 ms per request, hit counters, in-flight maximum, per-path fault injection)
# =====================================================================
$dlPort = 18110
$dlRoot = Join-Path $tmp 'fx_dl'
$dlStats = [hashtable]::Synchronized(@{ Inflight = 0; Max = 0; Hits = @{}; Corrupt = @{}; Fail503 = @{}; Hang = @{}; Delay = 60; Lock = (New-Object object) })
$dlServerScript = {
    param($port, $root, $stats)
    $l = New-Object System.Net.HttpListener
    $l.Prefixes.Add("http://127.0.0.1:$port/")
    $l.Start()
    $stats['Listener'] = $l
    $pool = [runspacefactory]::CreateRunspacePool(1, 24); $pool.Open()
    $handler = {
        param($ctx, $root, $stats)
        $path = $ctx.Request.Url.AbsolutePath
        $lock = $stats['Lock']; $dec = $false
        [Threading.Monitor]::Enter($lock)
        try { $stats['Inflight'] = [int]$stats['Inflight'] + 1; if ($stats['Inflight'] -gt $stats['Max']) { $stats['Max'] = $stats['Inflight'] }; $stats['Hits'][$path] = 1 + [int]$stats['Hits'][$path] } finally { [Threading.Monitor]::Exit($lock) }
        try {
            Start-Sleep -Milliseconds ([int]$stats['Delay'])
            if ($stats['Hang'].ContainsKey($path)) { Start-Sleep -Milliseconds ([int]$stats['Hang'][$path]) }
            $f = Join-Path $root ($path.TrimStart('/').Replace('/', [IO.Path]::DirectorySeparatorChar))
            $code = 200; $bytes = $null
            if ($stats['Fail503'].ContainsKey($path) -and [int]$stats['Hits'][$path] -le [int]$stats['Fail503'][$path]) { $code = 503; $bytes = [byte[]]@() }
            elseif ($stats['Corrupt'].ContainsKey($path)) { $bytes = [Text.Encoding]::UTF8.GetBytes('CORRUPT') }
            elseif (Test-Path -LiteralPath $f -PathType Leaf) { $bytes = [IO.File]::ReadAllBytes($f) }
            else { $code = 404; $bytes = [byte[]]@() }
            [Threading.Monitor]::Enter($lock); try { $stats['Inflight'] = [int]$stats['Inflight'] - 1; $dec = $true } finally { [Threading.Monitor]::Exit($lock) }     # leaves "in flight" before the client can see the response
            $ctx.Response.StatusCode = $code
            $ctx.Response.ContentLength64 = $bytes.Length
            if ($bytes.Length -gt 0) { $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
        } catch { } finally {
            try { $ctx.Response.Close() } catch { }
            if (-not $dec) { [Threading.Monitor]::Enter($lock); try { $stats['Inflight'] = [int]$stats['Inflight'] - 1 } finally { [Threading.Monitor]::Exit($lock) } }
        }
    }
    while ($l.IsListening) {
        try { $ctx = $l.GetContext() } catch { break }
        $ps = [powershell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($handler).AddArgument($ctx).AddArgument($root).AddArgument($stats)
        [void]$ps.BeginInvoke()
    }
    $pool.Close()
}
$dlOk = $true
try {
    $dlIcons = @(1..40 | ForEach-Object { , @(('app{0:00}' -f $_), ('App {0}' -f $_), 'apps', @(('app{0:00}' -f $_)), @(('app{0:00}' -f $_))) })
    $script:fx = $dlRoot
    New-Item -ItemType Directory -Path $dlRoot -Force | Out-Null
    $dlEntry = New-FxPack 'dlpack' 'DlPack' $dlIcons
    Write-FxIndex @($dlEntry)
    $dlRs = [runspacefactory]::CreateRunspace(); $dlRs.Open()
    $dlPs = [powershell]::Create(); $dlPs.Runspace = $dlRs
    [void]$dlPs.AddScript($dlServerScript).AddArgument($dlPort).AddArgument($dlRoot).AddArgument($dlStats)
    $dlAsync = $dlPs.BeginInvoke()
    $sw0 = [Diagnostics.Stopwatch]::StartNew()
    while (-not $dlStats.ContainsKey('Listener') -and $sw0.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 50 }
    if (-not $dlStats.ContainsKey('Listener')) { throw 'listener did not start' }
} catch { $dlOk = $false; "SKIP  2.2.0 parallel download: local HttpListener not available: $($_.Exception.Message)" }
if ($dlOk) {
try {
    # clean engine + own data dir (earlier sections stub engine functions / mock the network)
    $env:GLYPHIX_HOME = Join-Path $tmp 'dl_home'
    . $engineScript
    $script:SI_MirrorBaseUrl = ''; $script:SI_WebRetryDelaysMs = @(5, 5, 5)      # the mirror is off in the old sections (mock hosts), the backoff is short; the 2.6.0 network section turns them on
    function Test-Admin { return [bool]$script:fakeAdmin }
    $dlBase = "http://127.0.0.1:$dlPort/"
    $script:SI_BaseUrl = $dlBase
    $script:SI_RetryDelaysMs = @(20, 20)
    $dlLog = New-Object System.Collections.ArrayList
    Set-EngineLogHandler { param($m) [void]$script:dlLog.Add([string]$m) }
    function DlHits($rx) { @($dlStats['Hits'].Keys | Where-Object { $_ -match $rx }) }
    function DlReset { $dlStats['Hits'].Clear(); $dlStats['Max'] = 0; $dlStats['Corrupt'].Clear(); $dlStats['Fail503'].Clear(); $dlStats['Hang'].Clear(); $dlLog.Clear() }
    function DlFilesOk($dir, $rx) { $bad = 0; $n = 0; foreach ($f in @(Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.FullName -match $rx })) { $n++; $rel = $f.FullName.Substring($dir.Length).TrimStart('/', '\').Replace('\', '/'); if ((Get-FileSha256 $f.FullName) -ne (Get-FileSha256 (Join-Path (Join-Path $dlRoot 'packs/dlpack') $rel))) { $bad++ } }; return @{ N = $n; Bad = $bad } }
    $dlDir = Join-Path $script:SI_PacksDir 'dlpack'

    # --- 1) full parallel download: 40 x (ico+png) + 40 tiles + 40 noname = 160 files ---
    DlReset
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r1 = Install-Pack -Id dlpack -BaseUrl $dlBase
    $ms1 = $sw.ElapsedMilliseconds
    $iconCnt = (DlFilesOk $dlDir '[/\\]icons[/\\]').N; $tileCnt = (DlFilesOk $dlDir '[/\\]tiles[/\\]').N; $nnCnt = (DlFilesOk $dlDir '[/\\]tiles_noname[/\\]').N
    $okAll = DlFilesOk $dlDir '[/\\](icons|tiles|tiles_noname)[/\\]'
    Check 'Parallel: Install-Pack downloads all 160 files (80 icons + 40 tiles + 40 noname) with correct sha256' ($r1.Files -eq 160 -and $iconCnt -eq 80 -and $tileCnt -eq 40 -and $nnCnt -eq 40 -and $okAll.Bad -eq 0 -and $r1.Downloaded -ge 160)
    Check "Parallel: requests really ran concurrently (server saw $($dlStats['Max']) in flight; limit is 12) and the 160 files took ${ms1} ms (sequential at 60 ms each would be >= 9600)" ($dlStats['Max'] -ge 4 -and $dlStats['Max'] -le $script:SI_DownloadConcurrency -and $ms1 -lt 9000)
    Check 'Parallel: every file requested exactly once (first try carries no cache-buster), no .tmp left' ((@(DlHits '/(icons|tiles|tiles_noname)/').Count -eq 160) -and (@($dlStats['Hits'].Keys | Where-Object { $_ -match '/(icons|tiles|tiles_noname)/' -and $dlStats['Hits'][$_] -ne 1 }).Count -eq 0) -and -not (Get-ChildItem -LiteralPath $script:SI_Home -Recurse -Filter *.tmp -ErrorAction SilentlyContinue))
    $prog = @($dlLog | Where-Object { $_ -match '^Скачиваю DlPack: (\d+)/160 \(\d+\.\d МБ\)$' } | ForEach-Object { [int]($_ -replace '^Скачиваю DlPack: (\d+)/.*$', '$1') })
    Check 'Parallel: progress "Скачиваю DlPack: i/160 (x.y МБ)" is monotonic and ends with 160/160' ($prog.Count -ge 2 -and $prog[-1] -eq 160 -and (@(for ($i = 1; $i -lt $prog.Count; $i++) { if ($prog[$i] -lt $prog[$i - 1]) { 1 } }).Count -eq 0))
    $pkD = @(Get-Packs | Where-Object { $_.Id -eq 'dlpack' })[0]
    Check 'Parallel: pack is ready, all three part markers written' ($pkD.Ready -and (Test-Path -LiteralPath (Join-Path $dlDir '.synced')) -and (Test-Path -LiteralPath (Join-Path $dlDir '.synced_tiles')) -and (Test-Path -LiteralPath (Join-Path $dlDir '.synced_noname')))

    # --- 2) nothing to fetch when local sha matches ---
    $h0 = $dlStats['Hits'].Count; DlReset
    $r2 = Install-Pack -Id dlpack -BaseUrl $dlBase
    Check 'Parallel: second Install-Pack downloads 0 files (local sha matches), no file requests' ($r2.Downloaded -eq 0 -and @(DlHits '/(icons|tiles|tiles_noname)/').Count -eq 0)
    # one file damaged -> only it is fetched again
    $dmg = Join-Path $dlDir 'icons/app07.ico'; [IO.File]::WriteAllBytes($dmg, [byte[]](1, 2, 3)); DlReset
    $r2b = Install-Pack -Id dlpack -BaseUrl $dlBase
    Check 'Parallel: one corrupted local file -> exactly that file is re-downloaded' ($r2b.Downloaded -eq 1 -and @(DlHits '/(icons|tiles|tiles_noname)/').Count -eq 1 -and (DlFilesOk $dlDir '[/\\]icons[/\\]').Bad -eq 0)

    # --- 3) sha mismatch on one file: retried 4 times, reported, the other 159 files kept ---
    Remove-Item -LiteralPath $dlDir -Recurse -Force; DlReset
    $dlStats['Corrupt']['/packs/dlpack/icons/app13.png'] = $true
    $err3 = $null; try { [void](Install-Pack -Id dlpack -BaseUrl $dlBase) } catch { $err3 = $_.Exception.Message }
    $have = @(Get-ChildItem -LiteralPath $dlDir -Recurse -File | Where-Object { $_.FullName -match '[/\\](icons|tiles|tiles_noname)[/\\]' })
    Check 'Sha mismatch: Install-Pack throws and names the bad file (icons/app13.png) with the sha256 reason' ($err3 -and $err3 -match 'app13\.png' -and $err3 -match 'sha256' -and $err3 -match '1 из 160')
    Check 'Sha mismatch: the bad file was requested 4 times (retry with backoff), not saved' ($dlStats['Hits']['/packs/dlpack/icons/app13.png'] -eq 4 -and -not (Test-Path -LiteralPath (Join-Path $dlDir 'icons/app13.png')) -and @($dlLog | Where-Object { $_ -match 'повтор [123]/4' }).Count -eq 3)
    Check 'Sha mismatch: the other 159 files are on disk and correct; no .synced marker; no .tmp' ($have.Count -eq 159 -and (DlFilesOk $dlDir '[/\\](icons|tiles|tiles_noname)[/\\]').Bad -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $dlDir '.synced')) -and -not (Get-ChildItem -LiteralPath $script:SI_Home -Recurse -Filter *.tmp -ErrorAction SilentlyContinue))
    $dlStats['Corrupt'].Clear(); DlReset
    $r3 = Install-Pack -Id dlpack -BaseUrl $dlBase
    Check 'Sha mismatch: after the server is fixed the next Install-Pack fetches only the missing file and the pack becomes ready' ($r3.Downloaded -eq 1 -and @(DlHits '/(icons|tiles|tiles_noname)/').Count -eq 1 -and @(Get-Packs | Where-Object { $_.Id -eq 'dlpack' })[0].Ready)
    # transient server error (503 on the first request) -> retried successfully
    Remove-Item -LiteralPath (Join-Path $dlDir 'tiles/app05.png') -Force; DlReset
    $dlStats['Fail503']['/packs/dlpack/tiles/app05.png'] = 1
    $r3b = Install-Pack -Id dlpack -BaseUrl $dlBase
    Check 'Retry: HTTP 503 on the first try, success on the second: file saved, no error' ($r3b.Downloaded -eq 1 -and $dlStats['Hits']['/packs/dlpack/tiles/app05.png'] -eq 2 -and (DlFilesOk $dlDir '[/\\]tiles[/\\]').N -eq 40)
    # request timeout (1 s) with a hanging file: reported after 3 tries, the rest is fine
    $script:SI_HttpClient = $null; $script:SI_HttpTimeoutSec = 1
    Remove-Item -LiteralPath (Join-Path $dlDir 'tiles/app06.png') -Force; Remove-Item -LiteralPath (Join-Path $dlDir 'tiles/app08.png') -Force; DlReset
    $dlStats['Hang']['/packs/dlpack/tiles/app06.png'] = 4000
    $err4 = $null; try { [void](Install-Pack -Id dlpack -BaseUrl $dlBase) } catch { $err4 = $_.Exception.Message }
    Check 'Timeout: the hanging file is reported (таймаут), tried 4 times; the other file is kept' ($err4 -and $err4 -match 'app06\.png' -and $err4 -match 'таймаут' -and $dlStats['Hits']['/packs/dlpack/tiles/app06.png'] -eq 4 -and (Test-Path -LiteralPath (Join-Path $dlDir 'tiles/app08.png')))
    $script:SI_HttpClient = $null; $script:SI_HttpTimeoutSec = 45
    $dlStats['Hang'].Clear()

    # --- 4) selective download: icons always, tiles / noname only on demand ---
    Check 'Get-PackParts: tiles off -> icons; tiles on -> icons + tiles; tiles on + noname -> icons + noname; noname without tiles -> icons' ((Get-PackParts -Tiles $false -NoName $false) -join ',' -eq 'icons' -and (Get-PackParts -Tiles $true -NoName $false) -join ',' -eq 'icons,tiles' -and (Get-PackParts -Tiles $true -NoName $true) -join ',' -eq 'icons,noname' -and (Get-PackParts -Tiles $false -NoName $true) -join ',' -eq 'icons')
    Remove-Item -LiteralPath $dlDir -Recurse -Force; DlReset
    $r5 = Install-Pack -Id dlpack -BaseUrl $dlBase -Parts (Get-PackParts -Tiles $false -NoName $false)
    $pk5 = @(Get-Packs | Where-Object { $_.Id -eq 'dlpack' })[0]
    Check 'Selective: tiles disabled -> only the 80 icon files are requested and saved; tiles/ and tiles_noname/ do not exist' ($r5.Files -eq 80 -and @(DlHits '/(icons)/').Count -eq 80 -and @(DlHits '/(tiles|tiles_noname)/').Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $dlDir 'tiles')) -and -not (Test-Path -LiteralPath (Join-Path $dlDir 'tiles_noname')))
    Check 'Selective: the pack is "ready" with icons only (marker .synced; no tile markers)' ($pk5.Ready -and $pk5.State -eq 'ready' -and -not (Test-Path -LiteralPath (Join-Path $dlDir '.synced_tiles')) -and $pk5.PartFiles['icons'].Count -eq 80 -and $pk5.PartFiles['tiles'].Count -eq 40 -and $pk5.PartFiles['noname'].Count -eq 40)
    DlReset
    Confirm-PackFiles $pk5                                  # what Apply-Pack does: icons only, all present -> nothing to fetch
    Check 'Selective: Confirm-PackFiles (icons) on a ready pack requests nothing' (@(DlHits '/(icons|tiles|tiles_noname)/').Count -eq 0)
    DlReset
    Confirm-PackFiles $pk5 -Parts @('tiles')                # tiles got enabled: only now they are fetched
    Check 'On demand: enabling Start11 tiles fetches the 40 tiles (no noname, no icons again)' (@(DlHits '/tiles/').Count -eq 40 -and @(DlHits '/(tiles_noname|icons)/').Count -eq 0 -and (DlFilesOk $dlDir '[/\\]tiles[/\\]').N -eq 40 -and (DlFilesOk $dlDir '[/\\]tiles[/\\]').Bad -eq 0 -and (Test-Path -LiteralPath (Join-Path $dlDir '.synced_tiles')))
    DlReset
    Confirm-PackFiles $pk5 -Parts @('tiles')
    Check 'On demand: asking for the tiles again requests nothing' (@(DlHits '/(icons|tiles|tiles_noname)/').Count -eq 0)
    DlReset
    Confirm-PackFiles $pk5 -Parts @('noname')               # "без подписи" chosen
    Check 'On demand: choosing "без подписи" fetches the 40 tiles_noname' (@(DlHits '/tiles_noname/').Count -eq 40 -and @(DlHits '/(tiles|icons)/').Count -eq 0 -and (DlFilesOk $dlDir '[/\\]tiles_noname[/\\]').Bad -eq 0 -and (Test-Path -LiteralPath (Join-Path $dlDir '.synced_noname')))
    # noname only (tiles off-the-list): regular tiles are not downloaded
    Remove-Item -LiteralPath $dlDir -Recurse -Force; DlReset
    [void](Install-Pack -Id dlpack -BaseUrl $dlBase -Parts (Get-PackParts -Tiles $true -NoName $true))
    Check 'Selective: tiles on + "без подписи" -> icons + tiles_noname only (80 + 40), regular tiles skipped' (@(DlHits '/icons/').Count -eq 80 -and @(DlHits '/tiles_noname/').Count -eq 40 -and @(DlHits '/tiles/').Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $dlDir 'tiles')))
    # pack whose tile has no file_noname: "без подписи" falls back to the regular tile (the same rule as Get-Start11Matches)
    $mfp = Join-Path $dlDir 'pack.json'; $mj = Get-Content -LiteralPath $mfp -Raw -Encoding UTF8 | ConvertFrom-Json
    $fb = @(Get-PackFileList $dlDir 'http://x/' $mj -Parts @('noname'))
    $mj.tiles[0].PSObject.Properties.Remove('file_noname'); $mj.tiles[0].PSObject.Properties.Remove('sha256_noname')
    $fb2 = @(Get-PackFileList $dlDir 'http://x/' $mj -Parts @('noname'))
    Check 'Parts rule: noname part = 40 files; a tile without file_noname contributes its regular file instead (still 40, includes tiles/app01.png); tiles part is 40' ($fb.Count -eq 40 -and @($fb | Where-Object { $_.Rel -eq 'tiles/app01.png' }).Count -eq 0 -and $fb2.Count -eq 40 -and ($fb2 | Where-Object { $_.Rel -eq 'tiles/app01.png' }).Count -eq 1 -and @(Get-PackFileList $dlDir 'http://x/' $mj -Parts @('tiles')).Count -eq 40)
} catch { Check "2.2.0 parallel/selective section crashed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" $false }
finally {
    try { $dlStats['Listener'].Stop(); $dlStats['Listener'].Close() } catch { }
    try { $dlPs.Stop() } catch { }
    try { $dlRs.Close() } catch { }
    Set-EngineLogHandler $null
}
}

# =====================================================================
# --- 2.4.1/2.4.2: empty home after uninstall, common shortcuts keep the user icon (no ProgramData writes), running-app hint ---
# =====================================================================
try {
    # --- 2: uninstall leaves no empty %LOCALAPPDATA%\Glyphix ---
    $script:SI_NoLogFile = $false
    $hp = $script:SI_Home
    New-Item -ItemType Directory -Path $hp -Force | Out-Null
    foreach ($d in @($script:SI_BackupDir, $script:SI_PacksDir, $script:SI_AppDir, $script:SI_S11Dir, (Join-Path $script:SI_BackupDir 'deep/er'))) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    [IO.File]::WriteAllText((Join-Path $script:SI_AppDir 'Engine.ps1'), 'x')
    function Undo-All { param([switch]$RestartExplorer, [switch]$NoReload, [switch]$SkipCommon) return [pscustomobject]@{ Restored = 0; Failed = 0; Skipped = 0; Nothing = $true } }
    function Get-AppShortcutPaths { @() }
    $keepCwd3 = Get-Location
    Set-Location -LiteralPath $tmp
    $ru = Uninstall-App
    Set-Location -LiteralPath $keepCwd3
    $script:SI_NoLogFile = $false
    Check 'Uninstall: empty backup\ / start11\ subdirs and the (log-only) home are gone after a successful uninstall' ($ru.Ok -and -not (Test-Path -LiteralPath $hp))
    # a user file in the home keeps the home (and only empty subdirs go)
    New-Item -ItemType Directory -Path (Join-Path $hp 'backup') -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $hp 'mine.txt'), 'x')
    Set-Location -LiteralPath $tmp; $ru2 = Uninstall-App; Set-Location -LiteralPath $keepCwd3
    $script:SI_NoLogFile = $false
    Check 'Uninstall: home with a foreign file stays, its empty subdir is removed' ($ru2.Ok -and (Test-Path -LiteralPath (Join-Path $hp 'mine.txt')) -and -not (Test-Path -LiteralPath (Join-Path $hp 'backup')))
    Remove-Item -LiteralPath $hp -Recurse -Force
    # delayed helper: removes the app dir, then empty subdirs, then the home
    New-Item -ItemType Directory -Path (Join-Path $hp 'app') -Force | Out-Null; New-Item -ItemType Directory -Path (Join-Path $hp 'backup/x') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $hp 'app/a.ps1'), 'x')
    $hcode = New-UninstallHelperScript -WaitPid 2147483000 -AppDir (Join-Path $hp 'app') -HomeDir $hp
    & ([scriptblock]::Create($hcode))
    Check 'Uninstall helper: app dir + empty backup\ + empty home removed' (-not (Test-Path -LiteralPath $hp))
    New-Item -ItemType Directory -Path (Join-Path $hp 'app') -Force | Out-Null; New-Item -ItemType Directory -Path (Join-Path $hp 'backup') -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $hp 'keep.json'), '{}')
    & ([scriptblock]::Create((New-UninstallHelperScript -WaitPid 2147483000 -AppDir (Join-Path $hp 'app') -HomeDir $hp)))
    Check 'Uninstall helper: non-empty home stays (only empty subdirs go)' ((Test-Path -LiteralPath (Join-Path $hp 'keep.json')) -and -not (Test-Path -LiteralPath (Join-Path $hp 'backup')) -and -not (Test-Path -LiteralPath (Join-Path $hp 'app')))
    Remove-Item -LiteralPath $hp -Recurse -Force

    # reparse points in the home are not entered by the empty-dir cleanup (junction needs Windows; on Linux only symlinks are checked if possible)
    $env:ProgramData = Join-Path $tmp 'ProgramData'
    $cIcoDir = Join-Path $tmp 'userpack/icons'; New-Item -ItemType Directory -Path $cIcoDir -Force | Out-Null
    $cIco = Join-Path $cIcoDir 'steam.ico'; [IO.File]::WriteAllBytes($cIco, [byte[]](1, 2, 3, 4))
    $cApplied = Get-AppliedIconDest 'cmnpk' 'steam' $cIco              # shortcuts point to applied\cmnpk\steam.<sha8>.ico
    $script:cLinks = @{}
    function Assert-ElevationSafe { }      # fake admin: the explorer-owner check is not under test here
    function Confirm-PackFiles { param($Pack, $Parts) }
    function Set-AppIconState { param($Pack) return $null }
    function Update-IconView { param($RestartExplorer, $ClearCache) }
    function Load-Backup { return @{} }
    function Save-Backup { param($Map) }
    function Backup-File { param($Map, $Path, $Icon) }
    function Send-ItemNotify { param($Path) }
    function Get-WshShell { return [pscustomobject]@{} | Add-Member -PassThru -MemberType ScriptMethod -Name CreateShortcut -Value { param($p) [pscustomobject]@{ IconLocation = [string]$script:cLinks[$p] } } }
    $script:linkCalls = New-Object System.Collections.ArrayList
    function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls.Add(@($Path, $Ico, $Index)); $script:cLinks[$Path] = "$Ico,$Index"; return 'mock' }
    $cPk = [pscustomobject]@{ Id = 'cmnpk'; Name = 'Cmn'; Version = '1.0'; Icons = @() }
    $cmItem = { param($loc, $name, $path, $target, $icon) [pscustomobject]@{ Name = $name; Path = $path; Location = $loc; Target = $target; Args = ''; Icon = $icon; IconId = 'steam'; IconName = 'Steam'; Group = ''; IcoPath = $cIco; PngPath = ''; Rule = 'x'; Already = $false; Auto = $false } }
    $it1 = & $cmItem 'desktop_all' 'Steam' (Join-Path $tmp 'common_steam.lnk') '' 'C:\Steam\steam.exe,0'
    $it2 = & $cmItem 'desktop' 'Mine' (Join-Path $tmp 'user_mine.lnk') '' 'C:\x\mine.exe,0'
    $it3 = & $cmItem 'start_all' 'Menu' (Join-Path $tmp 'common_menu.lnk') '' 'C:\m\menu.exe,0'
    foreach ($adm in @($true, $false)) {
        $script:fakeAdmin = $adm
        $script:linkCalls.Clear(); $script:cLinks = @{}; $script:SI_CommonNoteLogged = $false
        $script:logLines = New-Object System.Collections.ArrayList; Set-EngineLogHandler { param($m) [void]$script:logLines.Add([string]$m) }
        $cr = Apply-Pack -Pack $cPk -Items @($it1, $it2, $it3)
        Set-EngineLogHandler $null
        $c1 = @($script:linkCalls | ? { $_[0] -eq $it1.Path })[0]; $c3 = @($script:linkCalls | ? { $_[0] -eq $it3.Path })[0]
        Check "Apply-Pack (admin=$adm): common shortcuts point to the user's icon file, nothing is created in ProgramData" ($cr.Changed -eq 3 -and $c1[1] -eq $cApplied -and $c3[1] -eq $cApplied -and (Test-Path -LiteralPath $cApplied) -and -not (Test-Path -LiteralPath $env:ProgramData))
        Check "Apply-Pack (admin=$adm): one-line note about other Windows users is logged once" (@($script:logLines | ? { $_ -like '*другие пользователи Windows могут видеть стандартные иконки*' }).Count -eq 1)
    }
    Check 'Apply-Pack: user shortcut points to the applied copy of the pack file' ((@($script:linkCalls | ? { $_[0] -eq $it2.Path })[0])[1] -eq $cApplied)
    $script:fakeAdmin = $true; $before = $script:linkCalls.Count
    $it1b = & $cmItem 'desktop_all' 'Steam' $it1.Path '' "$cApplied,0"; $it1b.Already = $true
    $cr2 = Apply-Pack -Pack $cPk -Items @($it1b)
    Check 'Apply-Pack: common shortcut already pointing to the user icon -> unchanged' ($cr2.Same -eq 1 -and $cr2.Changed -eq 0 -and $script:linkCalls.Count -eq $before)
    Check 'Removed API: no ProgramData icon copy/cleanup functions' (-not (Get-Command Publish-CommonIcon -ErrorAction SilentlyContinue) -and -not (Get-Command Remove-CommonIcons -ErrorAction SilentlyContinue) -and -not (Get-Command Get-LinkIconTarget -ErrorAction SilentlyContinue) -and -not (Get-Command Get-CommonIconsRoot -ErrorAction SilentlyContinue))
    # a leftover %ProgramData%\Glyphix from 2.4.1: logged once, never touched (also when elevated, also on undo/uninstall paths)
    $legacy = Join-Path $env:ProgramData 'Glyphix'
    $lgFile = Join-Path $legacy 'icons/cmnpk/steam.ico'
    New-Item -ItemType Directory -Path (Split-Path $lgFile) -Force | Out-Null; [IO.File]::WriteAllBytes($lgFile, [byte[]](9, 9)); [IO.File]::WriteAllText((Join-Path $legacy 'other.txt'), 'x')
    $lgSnap = ((Get-ChildItem -LiteralPath $legacy -Recurse -Force | ForEach-Object { $_.FullName + ':' + $_.Length + ':' + $_.LastWriteTimeUtc.Ticks }) -join '|')
    $script:SI_LegacyCommonNoted = $false; $script:SI_CommonNoteLogged = $false
    $script:logLines = New-Object System.Collections.ArrayList; Set-EngineLogHandler { param($m) [void]$script:logLines.Add([string]$m) }
    $script:linkCalls.Clear(); $script:cLinks = @{}
    [void](Apply-Pack -Pack $cPk -Items @($it1))
    [void](Apply-Pack -Pack $cPk -Items @($it3))
    Write-LegacyCommonIconsNote
    Set-EngineLogHandler $null
    $lgSnap2 = ((Get-ChildItem -LiteralPath $legacy -Recurse -Force | ForEach-Object { $_.FullName + ':' + $_.Length + ':' + $_.LastWriteTimeUtc.Ticks }) -join '|')
    Check 'Leftover ProgramData\Glyphix from 2.4.1: logged exactly once, not modified or deleted' (@($script:logLines | ? { $_ -like '*осталась от версии 2.4.1*' }).Count -eq 1 -and $lgSnap -eq $lgSnap2)
    $engTxt2 = Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8
    $pdLines = @($engTxt2 -split "`n" | ? { $_ -match 'ProgramData|CommonApplicationData' -and $_ -notmatch '^\s*#' })
    Check 'Engine: the only non-comment ProgramData references are the read-only legacy note (no writes/deletes)' ($pdLines.Count -le 2 -and @($pdLines | ? { $_ -match 'Remove-Item|Copy-Item|New-Item|Set-Content|WriteAll|Out-File' }).Count -eq 0)
    Remove-Item -LiteralPath $env:ProgramData -Recurse -Force -ErrorAction SilentlyContinue

    # empty-dir cleanup does not recurse into reparse points
    $rpHome = Join-Path $tmp 'rp_home'; $rpOut = Join-Path $tmp 'rp_outside'
    New-Item -ItemType Directory -Path (Join-Path $rpHome 'a/b'), (Join-Path $rpOut 'emptysub') -Force | Out-Null
    $rpLink = Join-Path $rpHome 'link'; $rpOk = $false
    try {
        if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6) { cmd /c mklink /J "$rpLink" "$rpOut" | Out-Null } else { New-Item -ItemType SymbolicLink -Path $rpLink -Target $rpOut | Out-Null }
        $rpOk = [bool](([IO.File]::GetAttributes($rpLink) -band [IO.FileAttributes]::ReparsePoint) -ne 0) -or ((Get-Item -LiteralPath $rpLink -Force).LinkType)
    } catch { }
    if ($rpOk) {
        Remove-EmptyDirs $rpHome
        Check 'Remove-EmptyDirs: empty dirs inside the home go; a link and the empty dir behind it stay' (-not (Test-Path -LiteralPath (Join-Path $rpHome 'a')) -and (Test-Path -LiteralPath (Join-Path $rpOut 'emptysub')))
        New-Item -ItemType Directory -Path (Join-Path $rpHome 'a/b') -Force | Out-Null
        & ([scriptblock]::Create((New-UninstallHelperScript -WaitPid 2147483000 -AppDir (Join-Path $rpHome 'app') -HomeDir $rpHome)))
        Check 'Uninstall helper: does not enter links either; the empty dir behind the link stays' (-not (Test-Path -LiteralPath (Join-Path $rpHome 'a')) -and (Test-Path -LiteralPath (Join-Path $rpOut 'emptysub')))
        try { [IO.Directory]::Delete($rpLink) } catch { }
    } else { Write-Host '  (skipped: cannot create a link in this environment)' }
    $engTxt3 = Get-Content -LiteralPath $engineScript -Raw -Encoding UTF8
    Check 'Empty-dir cleanup (Remove-EmptyDirs + helper) walks manually and skips ReparsePoint, no -Recurse listing' ($engTxt3 -notmatch 'Get-ChildItem -LiteralPath \$(Root|home1) -Directory -Recurse' -and ([regex]::Matches($engTxt3, 'continue \}') | Measure-Object).Count -gt 0 -and $engTxt3 -match "function Remove-EmptySub")
    Remove-Item -LiteralPath $rpHome, $rpOut -Recurse -Force -ErrorAction SilentlyContinue

    # --- 4: running-app hint ---
    Check 'Get-TargetProcessName: exe name without extension; non-exe / explorer / empty -> empty' ((Get-TargetProcessName 'C:\Program Files\Steam\steam.exe') -eq 'steam' -and (Get-TargetProcessName '"C:\a b\App.EXE"') -eq 'App' -and (Get-TargetProcessName 'C:\x\readme.txt') -eq '' -and (Get-TargetProcessName 'C:\Windows\explorer.exe') -eq '' -and (Get-TargetProcessName '') -eq '')
    $script:fakeProcs = @('steam', 'code')
    function Get-Process { [CmdletBinding()] param([string]$Name) foreach ($n in @($script:fakeProcs)) { if ($n -ieq $Name) { [pscustomobject]@{ Name = $n; Id = 1 } } } }
    Check 'Test-TargetRunning: uses Get-Process by exe name' ((Test-TargetRunning 'C:\S\Steam.exe') -and -not (Test-TargetRunning 'C:\S\other.exe') -and -not (Test-TargetRunning ''))
    $script:linkCalls.Clear(); $script:logLines.Clear(); Set-EngineLogHandler { param($m) [void]$script:logLines.Add([string]$m) }
    $rs = & $cmItem 'start' 'Steam' (Join-Path $tmp 'run_steam.lnk') 'C:\Steam\steam.exe' 'C:\Steam\steam.exe,0'
    $ro = & $cmItem 'start' 'Other' (Join-Path $tmp 'run_other.lnk') 'C:\O\other.exe' 'C:\O\other.exe,0'
    $rr = Apply-Pack -Pack $cPk -Items @($rs, $ro)
    Set-EngineLogHandler $null
    Check 'Apply-Pack: log hint for a changed shortcut whose target process runs (only that one); result lists it' (@($script:logLines | ? { $_ -like '*Steam запущен — Windows может показывать иконку окна, пока приложение не закрыто*' }).Count -eq 1 -and @($script:logLines | ? { $_ -like '*Other запущен*' }).Count -eq 0 -and (@($rr.Running) -join ',') -eq 'Steam')
    # 2.4.2: an exception while resolving the target process must not mark an already-changed shortcut as failed
    $script:linkCalls.Clear(); $script:cLinks = @{}
    $keepGtp = (Get-Item function:Get-TargetProcessName).ScriptBlock
    function Get-TargetProcessName { param([string]$Target) throw 'boom' }
    $rt = Apply-Pack -Pack $cPk -Items @($rs)
    Set-Item function:Get-TargetProcessName $keepGtp
    Check 'Apply-Pack: Get-TargetProcessName throws -> shortcut still counted as changed, not failed' ($rt.Changed -eq 1 -and $rt.Failed -eq 0)
    function Get-TargetProcessName { param([string]$Target) throw 'boom' }
    Check 'Test-TargetRunning: Get-TargetProcessName throws -> false, no exception' ((Test-TargetRunning 'C:\S\Steam.exe') -eq $false)
    Set-Item function:Get-TargetProcessName $keepGtp
    $script:logLines.Clear(); Set-EngineLogHandler { param($m) [void]$script:logLines.Add([string]$m) }
    $rsA = & $cmItem 'start' 'Steam' (Join-Path $tmp 'run_steam.lnk') 'C:\Steam\steam.exe' "$cApplied,0"; $rsA.Already = $true
    $rr2 = Apply-Pack -Pack $cPk -Items @($rsA)
    Set-EngineLogHandler $null
    Check 'Apply-Pack: unchanged shortcut -> no hint' (@($rr2.Running).Count -eq 0 -and @($script:logLines | ? { $_ -like '*запущен*' }).Count -eq 0)
    Check 'Format-RunningHint: none -> empty; one; up to 3 listed; more -> "и ещё N"' ((Format-RunningHint @()) -eq '' -and (Format-RunningHint @('Steam')) -eq 'Steam запущен — Windows может показывать иконку окна, пока приложение не закрыто' -and (Format-RunningHint @('A', 'B', 'C')) -like 'A, B, C запущены — Windows*' -and (Format-RunningHint @('A', 'B', 'C', 'D', 'E')) -like 'A, B, C и ещё 2 запущены — Windows*' -and (Format-RunningHint @('A', 'A')) -like 'A запущен — *')
} catch { Check "2.4.1 section crashed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" $false }

# =====================================================================
# --- 2.6.0: disk cleanup (safe delete, unused copies, pack downloads, cache), multi-select download, Start11 tile of Glyphix itself, tile pipeline ---
# =====================================================================
try {
    # clean engine + own data dir (earlier sections stub engine functions / mock the network and the registry)
    $env:GLYPHIX_HOME = Join-Path $tmp 'h260'
    . $engineScript
    $script:SI_MirrorBaseUrl = ''; $script:SI_WebRetryDelaysMs = @(5, 5, 5)      # the mirror is off in the old sections (mock hosts), the backoff is short; the 2.6.0 network section turns them on
    function Test-Admin { return [bool]$script:fakeAdmin }
    $script:fakeAdmin = $false; $script:SI_IsAdmin = $null
    Set-EngineLogHandler $null
    $real6GetWebBytes = ${function:Get-WebBytes}; $real6StartHttpFetch = ${function:Start-HttpFetch}      # the real network functions of the freshly sourced engine (the network section below uses them)
    Set-Item function:Get-WebBytes $fxGetWebBytes; Set-Item function:Start-HttpFetch $fxStartHttpFetch
    foreach ($mn in @($mockS11.Keys)) { Set-Item "function:$mn" $mockS11[$mn] }
    $script:SI_RetryDelaysMs = @(5, 5); $script:SI_BaseUrl = $base
    $script:fakeReg = @{}; $script:fakeKinds = @{}; $script:fakeS11Dirs = @(); $script:fakeUninstall = @('Stardock Start11'); $script:fakeAppx = @()
    $root6 = $script:SI_S11Root; $ct6 = $script:SI_S11Tiles
    $c6 = Join-Path $tmp 'c260'; $c6Lnk = Join-Path $c6 'Programs'; $c6Tb = Join-Path $c6 'TaskBar'
    foreach ($d in @($c6Lnk, $c6Tb, $script:SI_Home)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    function Get-ShortcutRoots { param([switch]$Common) @(@{ Path = $script:c6Tb; Recurse = $false; Location = 'taskbar' }, @{ Path = $script:c6Lnk; Recurse = $true; Location = 'start' }) }
    $c6Wsh = New-Object psobject; $c6Wsh | Add-Member ScriptMethod CreateShortcut { param($p) $line = (Get-Content -LiteralPath $p | Select-Object -First 1); [pscustomobject]@{ IconLocation = ($line -replace '^ICON=', '') } }
    $script:SI_Wsh = $c6Wsh
    $badWsh6 = New-Object psobject; $badWsh6 | Add-Member ScriptMethod CreateShortcut { param($p) throw 'COM error (mock)' }
    function W6($path, [int]$n = 10) { New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null; $b = New-Object byte[] $n; for ($q = 0; $q -lt $n; $q++) { $b[$q] = 7 }; [IO.File]::WriteAllBytes($path, $b); return $path }
    $logs6 = New-Object System.Collections.ArrayList
    Set-EngineLogHandler { param($m) [void]$script:logs6.Add([string]$m) }

    # ---- Remove-TreeSafe ----
    $ts = Join-Path $script:SI_Home 'ts'
    [void](W6 (Join-Path $ts 'a/b/f1.bin') 100); [void](W6 (Join-Path $ts 'a/f2.bin') 50); [void](W6 (Join-Path $ts 'f3.bin') 25)
    $rt = Remove-TreeSafe $ts $script:SI_Home
    Check '2.6.0: Remove-TreeSafe removes the tree, counts files and freed bytes, leaves nothing' ($rt.Files -eq 3 -and $rt.Bytes -eq 175 -and $rt.Left -eq 0 -and -not (Test-Path -LiteralPath $ts))
    $out6 = Join-Path $tmp 'outside260'; $outFile = W6 (Join-Path $out6 'precious.bin') 40; $outSub = W6 (Join-Path $out6 'sub/deep.bin') 40
    $ts2 = Join-Path $script:SI_Home 'ts2'
    [void](W6 (Join-Path $ts2 'inner/x.bin') 10); [void](W6 (Join-Path $ts2 'y.bin') 10)
    $linkOk = $true
    try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $ts2 'link') -Target $out6) } catch { $linkOk = $false }
    if ($linkOk) {
        $rt2 = Remove-TreeSafe $ts2 $script:SI_Home
        Check '2.6.0: Remove-TreeSafe never follows a symlink/junction: files behind it are untouched, the link itself is left, the rest is deleted' ($rt2.Files -eq 2 -and $rt2.Left -ge 1 -and (Test-Path -LiteralPath $outFile) -and (Test-Path -LiteralPath $outSub) -and -not (Test-Path -LiteralPath (Join-Path $ts2 'y.bin')) -and -not (Test-Path -LiteralPath (Join-Path $ts2 'inner')))
        Remove-Item -LiteralPath (Join-Path $ts2 'link') -Force
        Remove-Item -LiteralPath $ts2 -Force -Recurse
        $lnkRoot = Join-Path $script:SI_Home 'ts3'; [void](New-Item -ItemType SymbolicLink -Path $lnkRoot -Target $out6)
        $rt3 = Remove-TreeSafe $lnkRoot $script:SI_Home
        Check '2.6.0: Remove-TreeSafe refuses a directory that is itself a link' ($rt3.Files -eq 0 -and (Test-Path -LiteralPath $outFile) -and (Test-Path -LiteralPath $outSub))
        Remove-Item -LiteralPath $lnkRoot -Force
    } else { Check '2.6.0: Remove-TreeSafe link test (symlinks not creatable here: skipped)' $true }
    $rt4 = Remove-TreeSafe $out6 $script:SI_Home
    $rt5 = Remove-TreeSafe $script:SI_Home $script:SI_Home
    Check '2.6.0: Remove-TreeSafe deletes nothing outside the root, nor the root itself' ($rt4.Files -eq 0 -and $rt5.Files -eq 0 -and (Test-Path -LiteralPath $outFile) -and (Test-Path -LiteralPath $script:SI_Home))

    # ---- Clear-UnusedCopies: applied\ start11\ auto\ ----
    $ap = $script:SI_AppliedDir; $s11d = $script:SI_S11Dir; $aut = $script:SI_AutoDir
    $aKeep = W6 (Join-Path $ap 'pkA/chrome.aaaaaaaa.ico') 100; $aOld = W6 (Join-Path $ap 'pkA/chrome.bbbbbbbb.ico') 200; $aFor = W6 (Join-Path $ap 'pkA/notes.txt') 5
    $bUn = W6 (Join-Path $ap 'pkB/telegram.cccccccc.ico') 300; $bRef = W6 (Join-Path $ap 'pkB/discord.dddddddd.ico') 50
    $cBk = W6 (Join-Path $ap 'pkC/old.eeeeeeee.ico') 60; $eUn = W6 (Join-Path $ap 'pkE/gone.12345678.ico') 10
    $s1 = W6 (Join-Path $s11d 'pkB/telegram.11111111.jpg') 400; $s2 = W6 (Join-Path $s11d 'pkA/x.22222222.jpg') 40; $s3 = W6 (Join-Path $s11d 'pkB/y.33333333.jpg') 40
    $u1a = W6 (Join-Path $aut 'pkB/app_aaaaaaaaaa.ico') 70; $u1b = W6 (Join-Path $aut 'pkB/app_aaaaaaaaaa.png') 80; $u1c = W6 (Join-Path $aut 'pkB/app_aaaaaaaaaa.ico.key') 5
    $u2a = W6 (Join-Path $aut 'pkB/ref_bbbbbbbbbb.ico') 70; $u2b = W6 (Join-Path $aut 'pkB/ref_bbbbbbbbbb.png') 30; $u3 = W6 (Join-Path $aut 'pkA/keepme_cccccccccc.jpg') 90
    $outIco = W6 (Join-Path $tmp 'outside260/applied_link/chrome.ffffffff.ico') 5
    $linkOk2 = $true
    try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $ap 'pkL') -Target (Join-Path $tmp 'outside260/applied_link')) } catch { $linkOk2 = $false }
    $lnkA = New-Lnk $c6Lnk 'Chrome' "$aKeep,0"; $lnkB = New-Lnk $c6Tb 'Discord pinned' "$bRef"; $lnkU = New-Lnk $c6Lnk 'Auto app' "$u2a,0"
    RegPut $ct6 'Some.App' $s2; RegPut $ct6 'Dword.Value' 5
    Save-S11Backup @{ 'Other.App' = [pscustomobject]@{ Absent = $false; Data = $s3; Kind = 'String' } }
    Save-Backup @{ 'C:\x\y.lnk' = [pscustomobject]@{ Copy = (Join-Path $script:SI_BackupDir 'c.lnk'); Icon = "$cBk,0" } }
    $st6 = Read-State; $st6['Applied'] = @{ PackId = 'pkA'; Version = '1'; At = '2026-11-24T00:00:00'; Count = 1 }; Save-State $st6
    $rf = Get-ReferencedFiles
    Check '2.6.0: Get-ReferencedFiles reads shortcuts (user, taskbar), CustomTiles values (non-REG_SZ ignored), start11.json backup and the Icon of backup entries' ($rf.Ok -and $rf.Paths.ContainsKey($aKeep.ToLowerInvariant()) -and $rf.Paths.ContainsKey($bRef.ToLowerInvariant()) -and $rf.Paths.ContainsKey($s2.ToLowerInvariant()) -and $rf.Paths.ContainsKey($s3.ToLowerInvariant()) -and $rf.Paths.ContainsKey($cBk.ToLowerInvariant()) -and -not $rf.Paths.ContainsKey($aOld.ToLowerInvariant()))
    # an unreadable shortcut -> we do not know what it points to -> nothing is deleted
    $script:SI_Wsh = $badWsh6; $logs6.Clear()
    $clBad = Clear-UnusedCopies
    $rfBad = Get-ReferencedFiles
    $script:SI_Wsh = $c6Wsh
    Check '2.6.0: an unreadable shortcut -> Clear-UnusedCopies deletes nothing (Ok = false, one log line), Get-ReferencedFiles reports it' (-not $clBad.Ok -and $clBad.Files -eq 0 -and (Test-Path -LiteralPath $aOld) -and (Test-Path -LiteralPath $bUn) -and (Test-Path -LiteralPath $s1) -and (Test-Path -LiteralPath $u1a) -and -not $rfBad.Ok -and @($logs6 | ? { $_ -match 'неиспользуемые копии иконок не удалены' }).Count -eq 1)
    $cl = Clear-UnusedCopies
    Check '2.6.0: Clear-UnusedCopies removes unreferenced copies of other packs and old versions in applied\ start11\ auto\ and counts files + bytes' ($cl.Ok -and $cl.Files -eq 7 -and $cl.Bytes -eq 1065 -and -not (Test-Path -LiteralPath $aOld) -and -not (Test-Path -LiteralPath $bUn) -and -not (Test-Path -LiteralPath $s1) -and -not (Test-Path -LiteralPath $u1a) -and -not (Test-Path -LiteralPath $u1b) -and -not (Test-Path -LiteralPath $u1c) -and -not (Test-Path -LiteralPath $eUn))
    Check '2.6.0: ... and keeps everything still referenced (shortcut, pinned shortcut, CustomTiles, start11.json, backup index), the applied pack auto\ cache, foreign files, an emptied dir goes' ((Test-Path -LiteralPath $aKeep) -and (Test-Path -LiteralPath $bRef) -and (Test-Path -LiteralPath $cBk) -and (Test-Path -LiteralPath $s2) -and (Test-Path -LiteralPath $s3) -and (Test-Path -LiteralPath $u2a) -and (Test-Path -LiteralPath $u2b) -and (Test-Path -LiteralPath $u3) -and (Test-Path -LiteralPath $aFor) -and -not (Test-Path -LiteralPath (Join-Path $ap 'pkE')))
    if ($linkOk2) { Check '2.6.0: a symlinked pack directory inside applied\ is not entered' ((Test-Path -LiteralPath $outIco) -and (Test-Path -LiteralPath (Join-Path $ap 'pkL'))) }
    Check '2.6.0: second run has nothing to delete' ((Clear-UnusedCopies).Files -eq 0)
    # removing the referencing shortcut releases the file on the next run
    Remove-Item -LiteralPath $lnkA -Force
    $cl2 = Clear-UnusedCopies
    Check '2.6.0: once the shortcut is gone its copy is deleted too' ($cl2.Files -eq 1 -and -not (Test-Path -LiteralPath $aKeep))
    Check '2.6.0: Remove-AppliedFiles -KeepReferenced with an unreadable shortcut leaves applied\ untouched' (& { $script:SI_Wsh = $badWsh6; try { Remove-AppliedFiles -KeepReferenced } finally { $script:SI_Wsh = $c6Wsh }; (Test-Path -LiteralPath $bRef) -and (Test-Path -LiteralPath $cBk) })
    Remove-Item -LiteralPath $lnkB, $lnkU -Force

    # ---- downloaded packs: size, delete one, leftovers of old versions, Clear-PackCache ----
    function New-CPack($id, [bool]$ready = $true) {
        $d = Join-Path $script:SI_PacksDir $id
        [void](W6 (Join-Path $d 'preview.png') 30)
        $man = [ordered]@{ schema = 1; id = $id; name = $id.ToUpper(); version = '1.0.0'; author = 'F1KS'; preview = 'preview.png'
            icons = @([ordered]@{ id = 'a'; name = 'A'; group = 'apps'; ico = 'icons/a.ico'; png = 'icons/a.png'; match = [ordered]@{ names = @('a'); exes = @() } }); tiles = @([ordered]@{ id = 'a'; file = 'tiles/a.jpg' }) }
        [IO.File]::WriteAllText((Join-Path $d 'pack.json'), (ConvertTo-Json -InputObject $man -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
        if ($ready) {
            [void](W6 (Join-Path $d 'icons/a.ico') 100); [void](W6 (Join-Path $d 'icons/a.png') 50); [void](W6 (Join-Path $d 'tiles/a.jpg') 400)
            [IO.File]::WriteAllText((Join-Path $d '.synced'), (Get-FileSha256 (Join-Path $d 'pack.json')))
        }
        return $d
    }
    $logs6.Clear()
    $p1 = New-CPack 'p1'; $p2 = New-CPack 'p2'; $p3 = New-CPack 'p3'; $p4 = New-CPack 'p4' $false
    [IO.File]::WriteAllText((Join-Path $script:SI_PacksDir 'index.json'), '{"packs":[]}')
    $st6 = Read-State; $st6['Applied'] = @{ PackId = 'p1'; Version = '1'; At = '2026-11-24T00:00:00'; Count = 1 }; Save-State $st6
    $gp2 = @(Get-Packs -OnlyId p2)[0]
    Check '2.6.0: Get-PackDiskBytes = size of the pack folder (card shows it for downloaded packs)' ((Get-PackDiskBytes $gp2.Dir) -eq (580 + (Get-Item -LiteralPath (Join-Path $p2 'pack.json')).Length + 64) -and $gp2.State -eq 'ready' -and (Get-PackDiskBytes (Join-Path $script:SI_PacksDir 'nope')) -eq 0)
    $rApplied = Remove-PackDownload -Id p1
    Check '2.6.0: Remove-PackDownload refuses the applied pack and a bad id; files stay' ($rApplied.Skipped -and -not $rApplied.Ok -and (Test-Path -LiteralPath (Join-Path $p1 'icons/a.ico')) -and (Remove-PackDownload -Id '../x').Skipped -and (Remove-PackDownload -Id nosuch).Skipped)
    $lnkAny = New-Lnk $c6Lnk 'Any' "$aKeep,0"; $script:SI_Wsh = $badWsh6
    $rUnread = Remove-PackDownload -Id p2
    $script:SI_Wsh = $c6Wsh; Remove-Item -LiteralPath $lnkAny -Force
    Check '2.6.0: Remove-PackDownload with an unreadable shortcut deletes nothing' ($rUnread.Skipped -and (Test-Path -LiteralPath (Join-Path $p2 'icons/a.ico')))
    $rDel = Remove-PackDownload -Id p2
    $gp2b = @(Get-Packs -OnlyId p2)[0]
    Check '2.6.0: Remove-PackDownload deletes icons, tiles and the marker, keeps pack.json and preview (the card stays, state "not downloaded"), reports files and bytes' ($rDel.Ok -and $rDel.Files -eq 4 -and $rDel.Bytes -eq 614 -and -not (Test-Path -LiteralPath (Join-Path $p2 'icons')) -and -not (Test-Path -LiteralPath (Join-Path $p2 'tiles')) -and (Test-Path -LiteralPath (Join-Path $p2 'pack.json')) -and (Test-Path -LiteralPath (Join-Path $p2 'preview.png')) -and $gp2b -and $gp2b.State -eq 'none' -and $gp2b.Preview)
    $lnkLegacy = New-Lnk $c6Lnk 'Legacy' ((Join-Path $p3 'icons/a.ico') + ',0')
    $rRef = Remove-PackDownload -Id p3
    Check '2.6.0: Remove-PackDownload keeps a file an old shortcut still points to (pre-2.5.0 packs\ path), deletes the rest' ($rRef.Ok -and (Test-Path -LiteralPath (Join-Path $p3 'icons/a.ico')) -and -not (Test-Path -LiteralPath (Join-Path $p3 'icons/a.png')) -and -not (Test-Path -LiteralPath (Join-Path $p3 'tiles/a.jpg')) -and $rRef.Files -eq 3)
    Remove-Item -LiteralPath $lnkLegacy -Force
    # leftovers of an old version inside the (applied) pack: not in the fresh manifest, not referenced
    $gp1 = @(Get-Packs -OnlyId p1)[0]
    $exp1 = @($gp1.Files) + @([string]$gp1.Preview)
    $oldTile = W6 (Join-Path $p1 'tiles/a.png') 300; $oldIco = W6 (Join-Path $p1 'icons/gone.ico') 20; $refTile = W6 (Join-Path $p1 'tiles/b.png') 20; $foreign1 = W6 (Join-Path $p1 'notes.txt') 5
    $lnkOld = New-Lnk $c6Lnk 'Uses old tile' "$refTile,0"
    $lo = Clear-PackLeftovers $p1 $exp1
    Check '2.6.0: Clear-PackLeftovers removes files absent from the fresh manifest (old .png tile, dropped icon), keeps current files, pack.json, preview, marker, referenced and foreign files' ($lo.Files -eq 2 -and $lo.Bytes -eq 320 -and -not (Test-Path -LiteralPath $oldTile) -and -not (Test-Path -LiteralPath $oldIco) -and (Test-Path -LiteralPath $refTile) -and (Test-Path -LiteralPath $foreign1) -and (Test-Path -LiteralPath (Join-Path $p1 'icons/a.ico')) -and (Test-Path -LiteralPath (Join-Path $p1 'tiles/a.jpg')) -and (Test-Path -LiteralPath (Join-Path $p1 'pack.json')) -and (Test-Path -LiteralPath (Join-Path $p1 'preview.png')) -and (Test-Path -LiteralPath (Join-Path $p1 '.synced')))
    $script:SI_Wsh = $badWsh6; $oldTile2 = W6 (Join-Path $p1 'tiles/a.png') 300
    $lo2 = Clear-PackLeftovers $p1 $exp1
    $script:SI_Wsh = $c6Wsh
    Check '2.6.0: Clear-PackLeftovers with an unreadable shortcut deletes nothing' ($lo2.Files -eq 0 -and (Test-Path -LiteralPath $oldTile2))
    Remove-Item -LiteralPath $lnkOld -Force; Remove-Item -LiteralPath $oldTile2, $refTile -Force
    # Clear-PackCache: every downloaded pack except the applied one, leftovers of the applied one, folders without pack.json, *.tmp, unused copies
    $p2 = New-CPack 'p2'; $p3 = New-CPack 'p3'
    $junk = W6 (Join-Path $script:SI_PacksDir 'junk/part.bin') 77; $stray = W6 (Join-Path $script:SI_PacksDir 'x.tmp') 9
    [void](W6 (Join-Path $p1 'tiles/old.png') 11)
    $unusedCopy = W6 (Join-Path $ap 'pkZ/z.99999999.ico') 33
    $p4Files = @(Get-ChildItem -LiteralPath $p4 -Recurse -File).Count
    $logs6.Clear()
    $cc = Clear-PackCache
    Check '2.6.0: Clear-PackCache removes downloads of the non-applied packs (pack.json + preview stay), leftovers of the applied pack, junk folders without pack.json, *.tmp and unused copies; reports freed bytes' ($cc.Ok -and (@($cc.Packs) -join ',') -eq 'p2,p3' -and $cc.Bytes -eq (614 + 614 + 11 + 77 + 9 + 33 + 50 + 90 + 70 + 30) -and -not (Test-Path -LiteralPath (Join-Path $p2 'icons')) -and -not (Test-Path -LiteralPath (Join-Path $p3 'tiles')) -and (Test-Path -LiteralPath (Join-Path $p3 'pack.json')) -and (Test-Path -LiteralPath (Join-Path $p2 'preview.png')) -and -not (Test-Path -LiteralPath (Join-Path $p1 'tiles/old.png')) -and (Test-Path -LiteralPath (Join-Path $p1 'icons/a.ico')) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'junk')) -and -not (Test-Path -LiteralPath $stray) -and -not (Test-Path -LiteralPath $unusedCopy) -and (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'index.json')) -and @(Get-ChildItem -LiteralPath $p4 -Recurse -File).Count -eq $p4Files)
    Check '2.6.0: Clear-PackCache message shows the freed MB and it is logged' ($cc.Message -match 'освобождено \d+\.\d МБ' -and @($logs6 | ? { $_ -match '^Очистка кэша: освобождено' }).Count -eq 1 -and @(Get-Packs).Count -eq 4)
    Check '2.6.0: second Clear-PackCache frees nothing' ((Clear-PackCache).Bytes -eq 0)

    # ---- multi-select download (Install-Packs) and old-version leftovers removed by Install-Pack ----
    Set-EngineLogHandler { param($m) [void]$script:logs6.Add([string]$m) }
    $script:fx = Join-Path $tmp 'fx260'; New-Item -ItemType Directory -Path $script:fx -Force | Out-Null
    $fi = @(@('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')), @('discord', 'Discord', 'apps', @('discord'), @('discord')))
    $script:fxEntries = @{}
    $script:fxEntries['fa'] = New-FxPack 'fa' 'FA' $fi; $script:fxEntries['fb'] = New-FxPack 'fb' 'FB' $fi; $script:fxEntries['fc'] = New-FxPack 'fc' 'FC' $fi
    $selfI = @(@('glyphix', 'Glyphix', 'system', @('glyphix', 'shadowicons'), @()), @('telegram', 'Telegram', 'apps', @('telegram'), @('telegram')))
    $self2I = @(,@('glyphix', 'Glyphix', 'system', @('unrelatedname'), @()))
    $script:fxEntries['selfpk'] = New-FxPack 'selfpk' 'SelfPk' $selfI; $script:fxEntries['selfpk2'] = New-FxPack 'selfpk2' 'SelfPk2' $self2I
    function Publish6 { Write-FxIndex @($script:fxEntries['fa'], $script:fxEntries['fb'], $script:fxEntries['fc'], $script:fxEntries['selfpk'], $script:fxEntries['selfpk2']) }
    Publish6
    $script:webLog = New-Object System.Collections.ArrayList; $script:webOffline = $false
    $ip1 = Install-Packs -Ids @('fa', 'fb') -BaseUrl $base -Parts @('icons')
    Check '2.6.0: Install-Packs downloads several packs (icons part), all become ready' ($ip1.Downloaded -eq 2 -and $ip1.Total -eq 2 -and @($ip1.Skipped).Count -eq 0 -and @($ip1.Failed).Count -eq 0 -and (@(Get-Packs -OnlyId fa)[0]).Ready -and (@(Get-Packs -OnlyId fb)[0]).Ready -and $ip1.Files -gt 0)
    $logs6.Clear(); $script:webLog.Clear()
    $ip2 = Install-Packs -Ids @('fa', 'fb', 'fc', 'nosuch', 'fc') -BaseUrl $base -Parts @('icons')
    Check '2.6.0: Install-Packs skips fresh downloaded packs (no requests for them), downloads the new one, reports an unknown pack as failed without stopping, ignores duplicates' ($ip2.Total -eq 4 -and $ip2.Downloaded -eq 1 -and (@($ip2.Skipped) -join ',') -eq 'fa,fb' -and @($ip2.Failed).Count -eq 1 -and $ip2.Failed[0].Id -eq 'nosuch' -and (FileReqs 'fa').Count -eq 0 -and (FileReqs 'fb').Count -eq 0 -and (FileReqs 'fc').Count -gt 0 -and (@(Get-Packs -OnlyId fc)[0]).Ready)
    Check '2.6.0: overall progress is in the log: "[3/4] FC: n/m" lines and the summary' (@($logs6 | ? { $_ -match '^Скачиваю \[3/4\] FC' }).Count -ge 1 -and @($logs6 | ? { $_ -eq 'Скачано паков: 1 (файлов: ' + $ip2.Files + '), уже скачаны: 2, ошибок: 1' }).Count -eq 1)
    $ip3 = Install-Packs -Ids @('fa', 'fb', 'fc') -BaseUrl $base -Parts @('icons')
    Check '2.6.0: Install-Packs with everything fresh: nothing downloaded, all skipped' ($ip3.Downloaded -eq 0 -and @($ip3.Skipped).Count -eq 3 -and $ip3.Files -eq 0)
    # a new version of the pack arrives: old-version files in packs\fa\ that are not in the new manifest go away, referenced ones stay
    $faDir = Join-Path $script:SI_PacksDir 'fa'
    $oldT = W6 (Join-Path $faDir 'tiles/telegram.old.png') 12; $oldG = W6 (Join-Path $faDir 'icons/dropped.ico') 12; $oldR = W6 (Join-Path $faDir 'icons/ref.ico') 12
    $lnkR = New-Lnk $c6Lnk 'Refs old icon' "$oldR,0"
    $script:fxEntries['fa'] = New-FxPack 'fa' 'FA' $fi '2.0.0'; Publish6
    $logs6.Clear()
    [void](Install-Pack -Id fa -BaseUrl $base -Parts @('icons'))
    Check '2.6.0: Install-Pack removes leftovers of the previous version (not in the fresh manifest), keeps referenced ones, current files, markers; one log line' (-not (Test-Path -LiteralPath $oldG) -and (Test-Path -LiteralPath $oldR) -and (Test-Path -LiteralPath $oldT) -eq $false -and (@(Get-Packs -OnlyId fa)[0]).Ready -and @(Get-ChildItem -LiteralPath (Join-Path $faDir 'icons') -Filter 'telegram.ico').Count -eq 1 -and @($logs6 | ? { $_ -match 'удалены файлы прежней версии пака fa: 2' }).Count -eq 1)
    Remove-Item -LiteralPath $lnkR -Force

    # =====================================================================
    # --- 2.6.0 review fixes: TLS on Windows 10, sticky network flag, folders without pack.json, no downgrade, wide reference scan, safe deletes, CLI -Undo, AUMID ---
    # =====================================================================
    # 1) TLS: only Tls12 (+ Tls13 on Windows 11, build 22000+); never throws
    $nsv = [Net.SecurityProtocolType]
    Check '2.6.0 review: TLS: Windows 10 (build 19045) -> Tls12 only, even if Tls13 was already set; Windows 11 (22000+) -> Tls12 + Tls13; a runtime without Tls13 -> Tls12 only' ((Get-NetSecurityValue -Current 0 -Build 19045 -HasTls13 $true) -eq 3072 -and (Get-NetSecurityValue -Current (3072 -bor 12288) -Build 19045 -HasTls13 $true) -eq 3072 -and (Get-NetSecurityValue -Current 0 -Build 22000 -HasTls13 $true) -eq (3072 -bor 12288) -and (Get-NetSecurityValue -Current 0 -Build 26100 -HasTls13 $true) -eq (3072 -bor 12288) -and (Get-NetSecurityValue -Current 0 -Build 22631 -HasTls13 $false) -eq 3072 -and (Get-NetSecurityValue -Current 192 -Build 19045 -HasTls13 $false) -eq (192 -bor 3072))
    $script:SI_TlsSet = $false; $nsThrew = $false
    try { Initialize-NetSecurity } catch { $nsThrew = $true }
    Check '2.6.0 review: Initialize-NetSecurity does not throw and leaves TLS 1.2 on' (-not $nsThrew -and (([int][Net.ServicePointManager]::SecurityProtocol) -band 3072) -eq 3072)
    $engTxtR = [IO.File]::ReadAllText($engineScript, [Text.Encoding]::UTF8)
    Check '2.6.0 review: the engine no longer ORs Tls13 in unconditionally' ($engTxtR -notmatch '-bor \[Net\.SecurityProtocolType\]::Tls13')

    # 2) the «network error» flag does not stick after a successful retry
    $script:SI_LastNetFail = $true
    $pdR = Invoke-ParallelDownload -Items @() -Label 'x'
    $script:SI_LastNetFail = $true
    $ipR = Install-Packs -Ids @('bad id!') -BaseUrl $base -Parts @('icons')
    Check '2.6.0 review: a stale flag is reset at the start of a download operation (Invoke-ParallelDownload, per pack in Install-Packs): an invalid-id failure is NOT replaced by «Нет связи»' (-not $script:SI_LastNetFail -and @($ipR.Failed).Count -eq 1 -and $ipR.Failed[0].Error -notmatch 'Нет связи')

    # 3) Clear-PackCache: a folder without pack.json is kept when something inside is referenced
    $junkRef = W6 (Join-Path $script:SI_PacksDir 'orphan_ref/icons/a.ico') 21; $junkFree = W6 (Join-Path $script:SI_PacksDir 'orphan_free/icons/b.ico') 22
    $lnkJ = New-Lnk $c6Lnk 'Uses orphan' "$junkRef,0"
    $logs6.Clear(); $ccJ = Clear-PackCache
    Check '2.6.0 review: Clear-PackCache: a pack folder WITHOUT pack.json that a shortcut points into is kept (logged), an unreferenced one is removed' ((Test-Path -LiteralPath $junkRef) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'orphan_free')) -and @($logs6 | ? { $_ -match 'папка без pack\.json оставлена.*orphan_ref' }).Count -eq 1)
    $script:SI_Wsh = $badWsh6; $junkFree2 = W6 (Join-Path $script:SI_PacksDir 'orphan_free2/b.ico') 22
    $ccJ2 = Clear-PackCache
    $script:SI_Wsh = $c6Wsh
    Check '2.6.0 review: Clear-PackCache with an unreadable shortcut touches no folder without pack.json either' ((Test-Path -LiteralPath $junkFree2) -and (Test-Path -LiteralPath $junkRef))
    Remove-Item -LiteralPath $lnkJ -Force
    $ccJ3 = Clear-PackCache
    Check '2.6.0 review: once the reference is gone the orphan folders are cleaned' (-not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'orphan_ref')) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PacksDir 'orphan_free2')))

    # 4) never downgrade: a stale pack.json / index.json (jsDelivr mirror lags) does not overwrite a newer local one
    $faDir = Join-Path $script:SI_PacksDir 'fa'
    $verBefore = [string](Read-JsonFile (Join-Path $faDir 'pack.json')).version
    $shaBefore = Get-FileSha256 (Join-Path $faDir 'pack.json')
    $script:fxEntries['fa'] = New-FxPack 'fa' 'FA' $fi '1.5.0'; Publish6
    $logs6.Clear()
    $ruD = Update-Packs -BaseUrl $base
    Check '2.6.0 review: Update-Packs: the server serves an OLDER pack.json (1.5.0 vs local 2.0.0) -> the local one is kept untouched (no error), one log line' ($verBefore -eq '2.0.0' -and (Get-FileSha256 (Join-Path $faDir 'pack.json')) -eq $shaBefore -and @($logs6 | ? { $_ -match 'fa : .*локальн.*новее' }).Count -eq 1 -and $ruD.Ok)
    $logs6.Clear()
    try { [void](Install-Pack -Id fa -BaseUrl $base -Parts @('icons')) } catch { }      # the stale server cannot deliver the files of the newer local manifest (sha256 mismatch): an error is fine, a downgrade is not
    Check '2.6.0 review: Install-Pack with a stale index entry does not downgrade either' ([string](Read-JsonFile (Join-Path $faDir 'pack.json')).version -eq '2.0.0' -and (Get-FileSha256 (Join-Path $faDir 'pack.json')) -eq $shaBefore)
    $script:fxEntries['fa'] = New-FxPack 'fa' 'FA' $fi '2.1.0'; Publish6
    [void](Update-Packs -BaseUrl $base)
    Check '2.6.0 review: a NEWER server version is still taken' ([string](Read-JsonFile (Join-Path $faDir 'pack.json')).version -eq '2.1.0')
    $script:fxEntries['fa'] = New-FxPack 'fa' 'FA' $fi '2.0.0'; Publish6; [void](Update-Packs -BaseUrl $base)     # the later checks expect fa = 2.0.0 content
    Check '2.6.0 review: version comparison is numeric (2.10.0 > 2.9.0), a pre-release is below its release, junk is not "newer"' ((Test-VersionNewer '2.10.0' '2.9.0') -and -not (Test-VersionNewer '2.9.0' '2.10.0') -and (Test-VersionNewer '2.1.0' '2.1.0-beta') -and -not (Test-VersionNewer '2.1.0' 'junk') -and -not (Test-VersionNewer '2.1.0' '') -and -not (Test-VersionNewer '2.1.0' '2.1.0'))
    $ixL = Join-Path $tmp 'ixlocal.json'
    [IO.File]::WriteAllText($ixL, '{"updated":"2026-11-24T10:00:00Z","packs":[{"id":"a","version":"2.0.0"},{"id":"b","version":"1.0.0"}]}')
    $mkIdx = { param($u, $va, $vb) ('{"updated":"' + $u + '","packs":[{"id":"a","version":"' + $va + '"},{"id":"b","version":"' + $vb + '"}]}') | ConvertFrom-Json }
    Check '2.6.0 review: index.json older than the local one (earlier "updated", or a lower pack version) is not saved over it; equal / newer is' ((Test-IndexOlderThanLocal $ixL (& $mkIdx '2026-11-24T09:00:00Z' '2.0.0' '1.0.0')) -and (Test-IndexOlderThanLocal $ixL (& $mkIdx '2026-11-24T11:00:00Z' '1.9.0' '1.0.0')) -and -not (Test-IndexOlderThanLocal $ixL (& $mkIdx '2026-11-24T11:00:00Z' '2.0.0' '1.1.0')) -and -not (Test-IndexOlderThanLocal $ixL (& $mkIdx '2026-11-24T10:00:00Z' '2.0.0' '1.0.0')) -and -not (Test-IndexOlderThanLocal (Join-Path $tmp 'nosuch.json') (& $mkIdx '2026-11-24T09:00:00Z' '1.0.0' '1.0.0')))
    $ixPack = Join-Path $script:SI_PacksDir 'index.json'
    [IO.File]::WriteAllText($ixPack, '{"schema":1,"app_min_version":"1.0.0","updated":"2030-01-01T00:00:00Z","packs":[]}')
    $ixBytes0 = [IO.File]::ReadAllBytes($ixPack)
    [void](Update-Packs -BaseUrl $base)
    Check '2.6.0 review: Update-Packs keeps a newer local packs\index.json (stale server copy is not written)' (([IO.File]::ReadAllBytes($ixPack).Length) -eq $ixBytes0.Length -and ([IO.File]::ReadAllText($ixPack) -match '2030'))
    Publish6; [IO.File]::Delete($ixPack); [void](Update-Packs -BaseUrl $base)

    # 5) the reference scan used by cleanups covers subfolders, pinned shortcuts, and skips links
    $movedIco = W6 (Join-Path $ap 'pkM/moved.aaaaaaaa.ico') 41; $deepIco = W6 (Join-Path $ap 'pkM/deep.bbbbbbbb.ico') 42; $unrefIco = W6 (Join-Path $ap 'pkM/unref.cccccccc.ico') 43
    $pinIco = W6 (Join-Path $ap 'pkM/pin.dddddddd.ico') 44; $pinIco2 = W6 (Join-Path $ap 'pkM/pin2.eeeeeeee.ico') 45; $linkedIco = W6 (Join-Path $ap 'pkM/linked.ffffffff.ico') 46
    $subDesk = Join-Path $c6Tb 'Moved/By user/Games'; New-Item -ItemType Directory -Path $subDesk -Force | Out-Null
    $lnkMoved = New-Lnk (Join-Path $c6Tb 'Moved') 'Moved shortcut' "$movedIco,0"; $lnkDeep = New-Lnk $subDesk 'Deep shortcut' "$deepIco,0"
    $keepAppData = $env:APPDATA; $env:APPDATA = Join-Path $tmp 'appdata260'
    $qlR = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch'
    $pinDir = Join-Path $qlR 'User Pinned/ImplicitAppShortcuts/0123456789abcdef'; New-Item -ItemType Directory -Path $pinDir -Force | Out-Null
    $pinDir2 = Join-Path $qlR 'User Pinned/StartMenu'; New-Item -ItemType Directory -Path $pinDir2 -Force | Out-Null
    $lnkPin = New-Lnk $pinDir 'Pinned implicit' "$pinIco,0"; $lnkPin2 = New-Lnk $pinDir2 'Pinned start' "$pinIco2,0"
    $logs6.Clear()
    $rfW = Get-ReferencedFiles
    Check '2.6.0 review: Get-ReferencedFiles sees shortcuts the user moved into subfolders (2-3 levels) of a non-recursive root, and pinned ones (ImplicitAppShortcuts, StartMenu)' ($rfW.Ok -and $rfW.Paths.ContainsKey($movedIco.ToLowerInvariant()) -and $rfW.Paths.ContainsKey($deepIco.ToLowerInvariant()) -and $rfW.Paths.ContainsKey($pinIco.ToLowerInvariant()) -and $rfW.Paths.ContainsKey($pinIco2.ToLowerInvariant()) -and -not $rfW.Paths.ContainsKey($unrefIco.ToLowerInvariant()))
    $clW = Clear-UnusedCopies
    Check '2.6.0 review: Clear-UnusedCopies keeps icon copies used by shortcuts in subfolders / pinned ones and deletes only the really unreferenced copy' ($clW.Ok -and (Test-Path -LiteralPath $movedIco) -and (Test-Path -LiteralPath $deepIco) -and (Test-Path -LiteralPath $pinIco) -and (Test-Path -LiteralPath $pinIco2) -and -not (Test-Path -LiteralPath $unrefIco))
    $unrefIco = W6 (Join-Path $ap 'pkM/unref.cccccccc.ico') 43
    $lnkOut6 = $null; $linkedDir = Join-Path $tmp 'linked260'
    $linkOk3 = $true; [void](W6 $linkedIco 46); New-Item -ItemType Directory -Path $linkedDir -Force | Out-Null; [void](New-Lnk $linkedDir 'Behind link' "$linkedIco,0")
    try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $c6Tb 'Junction') -Target $linkedDir) } catch { $linkOk3 = $false }
    if ($linkOk3) {
        $rfL = Get-ReferencedFiles
        Check '2.6.0 review: the scan does not enter a junction / symlink folder' ($rfL.Ok -and -not $rfL.Paths.ContainsKey($linkedIco.ToLowerInvariant()))
        Remove-Item -LiteralPath (Join-Path $c6Tb 'Junction') -Force
    } else { Check '2.6.0 review: scan vs symlink (symlinks not creatable here: skipped)' $true }
    $keepDepth = $script:SI_RefScanMaxDepth; $script:SI_RefScanMaxDepth = 2
    $logs6.Clear(); $clD = Clear-UnusedCopies; $rfD = Get-ReferencedFiles
    $script:SI_RefScanMaxDepth = $keepDepth
    Check '2.6.0 review: a folder deeper than the depth limit makes the scan report "not sure" (Ok = false) and cleanup deletes nothing' (-not $rfD.Ok -and -not $clD.Ok -and (Test-Path -LiteralPath $unrefIco))
    $rfOk = Get-ReferencedFiles
    Check '2.6.0 review: with the default depth limit the same tree is fully scanned' ($rfOk.Ok -and $script:SI_RefScanMaxDepth -ge 6)
    Remove-Item -LiteralPath $lnkMoved, $lnkDeep, $lnkPin, $lnkPin2 -Force
    $clW2 = Clear-UnusedCopies
    Check '2.6.0 review: when the subfolder / pinned shortcuts are gone their copies are cleaned' (-not (Test-Path -LiteralPath $movedIco) -and -not (Test-Path -LiteralPath $deepIco) -and -not (Test-Path -LiteralPath $pinIco) -and -not (Test-Path -LiteralPath $unrefIco))
    $env:APPDATA = $keepAppData
    Remove-Item -LiteralPath (Join-Path $c6Tb 'Moved') -Recurse -Force -ErrorAction SilentlyContinue

    # 6) Remove-StaleTempFiles does not traverse links; folder removals carry -Recurse -Force -Confirm:$false
    $tmpRoot = Join-Path $script:SI_Home 'tmpscan'; $tmpOut = Join-Path $tmp 'tmpout260'
    $okTmp = W6 (Join-Path $tmpRoot 'sub/x.123.tmp') 5; $outTmp = W6 (Join-Path $tmpOut 'precious.tmp') 5; $keepNoTmp = W6 (Join-Path $tmpRoot 'sub/keep.bin') 5
    $linkOk4 = $true; try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $tmpRoot 'lnk') -Target $tmpOut) } catch { $linkOk4 = $false }
    $nTmp = Remove-StaleTempFiles -Root $tmpRoot -MinAgeMinutes 0
    Check '2.6.0 review: Remove-StaleTempFiles deletes *.tmp in real subfolders, never inside a junction / symlink' ($nTmp -eq 1 -and -not (Test-Path -LiteralPath $okTmp) -and (Test-Path -LiteralPath $keepNoTmp) -and (Test-Path -LiteralPath $outTmp))
    if ($linkOk4) { Remove-Item -LiteralPath (Join-Path $tmpRoot 'lnk') -Force }
    Remove-Item -LiteralPath $tmpRoot, $tmpOut -Recurse -Force
    $dirDel = [regex]::Matches($engTxtR, '(?m)^[^#\r\n]*Remove-Item -LiteralPath \$(?:Dir|pd\.FullName|d\.FullName|old|home1|script:SI_Home)\b[^\r\n]*') | ForEach-Object { $_.Value }
    Check '2.6.0 review: every Remove-Item of a directory (empty-dir cleanups, helper script) has -Recurse -Force -Confirm:$false' (@($dirDel).Count -ge 6 -and @($dirDel | ? { $_ -notmatch '-Recurse -Force -Confirm:\$false' }).Count -eq 0)
    $glxTxtR = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1'), [Text.Encoding]::UTF8)
    Check '2.6.0 review: Glyphix.ps1 removes the data folder with -Recurse -Force -Confirm:$false' ($glxTxtR -match 'Remove-Item -LiteralPath \$script:SI_Home -Recurse -Force -Confirm:\$false')
    $hsR = New-UninstallHelperScript -WaitPid 1 -AppDir 'C:\g\app' -HomeDir 'C:\g'
    $erR = $null; $trR = $null; [void][Management.Automation.Language.Parser]::ParseInput($hsR, [ref]$trR, [ref]$erR)
    Check '2.6.0 review: the uninstall helper script parses, deletes the app dir tree without entering links (Remove-TreeNoLinks) and has no bare -Recurse delete of $app' (@($erR).Count -eq 0 -and $hsR -match 'function Remove-TreeNoLinks' -and $hsR -match 'ReparsePoint' -and $hsR -notmatch 'Remove-Item -LiteralPath \$app')
    # the helper really keeps what a junction points to (needs symlinks)
    $hApp = Join-Path $tmp 'happ260/app'; $hOut = Join-Path $tmp 'hout260'; $hHome = Join-Path $tmp 'happ260'
    [void](W6 (Join-Path $hApp 'x/y.bin') 5); [void](W6 (Join-Path $hOut 'victim.bin') 5)
    $linkOk5 = $true; try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $hApp 'x/link') -Target $hOut) } catch { $linkOk5 = $false }
    if ($linkOk5) {
        $hs2 = New-UninstallHelperScript -WaitPid 2147483000 -AppDir $hApp -HomeDir $hHome
        $hs2 = $hs2 -replace 'for \(\$i = 0; \$i -lt 40; \$i\+\+\) \{', 'for ($i = 0; $i -lt 1; $i++) {'
        $hs2 = (($hs2 -split "`r?`n") | ? { $_ -notmatch 'Get-Process' }) -join "`r`n"      # an earlier section mocks Get-Process without -Id; the wait loop is not what is tested here
        & ([scriptblock]::Create($hs2))
        Check '2.6.0 review: the uninstall helper never deletes through a junction / symlink inside app\' ((Test-Path -LiteralPath (Join-Path $hOut 'victim.bin')) -and -not (Test-Path -LiteralPath (Join-Path $hApp 'x/y.bin')))
        Remove-Item -LiteralPath (Join-Path $hApp 'x/link') -Force -ErrorAction SilentlyContinue
    } else { Check '2.6.0 review: uninstall helper vs symlink (symlinks not creatable here: skipped)' $true }
    Remove-Item -LiteralPath $hHome, $hOut -Recurse -Force -ErrorAction SilentlyContinue

    # 7) CLI -Undo does not download packs
    Check '2.6.0 review: Glyphix.ps1 -Cli: Update-Packs runs only for explicit -Update or when -List/-Apply need packs and the cache is empty, not for a bare -Undo' ($glxTxtR -match [regex]::Escape('if ($Update -or ($packs.Count -eq 0 -and ($List -or $Apply))) {') -and $glxTxtR -notmatch 'if \(\$Update -or \$packs\.Count -eq 0\)')
    Check '2.6.0 review: Undo-All / Undo-Routed / Undo-Start11Tiles contain no network calls (restore works from backups, offline)' (-not ([regex]::Match($engTxtR, '(?s)function Undo-All \{.*?\n\}\r?\n').Value -match 'Get-WebBytes|Install-Pack|Update-Packs|Sync-PackForApply|Invoke-WebRequest') -and -not ([regex]::Match($engTxtR, '(?s)function Undo-Start11Tiles \{.*?\n\}\r?\n').Value -match 'Get-WebBytes|Install-Pack|Update-Packs|Sync-PackForApply|Invoke-WebRequest'))

    # 8) AppUserModelID: C# struct layout and the one-time repair of our own shortcuts
    Check '2.6.0 review: PropVariant is built manually: VT_LPWSTR (31) + StringToCoTaskMemUni, freed by PropVariantClear; no InitPropVariantFromString import' ($script:SI_AumidCode -match 'pv\.vt = 31' -and $script:SI_AumidCode -match 'StringToCoTaskMemUni' -and $script:SI_AumidCode -match 'DllImport\("ole32\.dll"\)\][^;]*PropVariantClear' -and $script:SI_AumidCode -notmatch 'DllImport[^\r\n]*\r?\n[^\r\n]*InitPropVariantFromString')
    $aumOk = $true; try { if (-not ('GlyphixNative.ShortcutAppId' -as [type])) { Add-Type -TypeDefinition $script:SI_AumidCode -Language CSharp } } catch { $aumOk = $false; "  (C# compile: $($_.Exception.Message))" }
    if ($aumOk) {
        $asmA = [GlyphixNative.ShortcutAppId].Assembly; $mshl = [Runtime.InteropServices.Marshal]
        $tPv = $asmA.GetType('GlyphixNative.PropVariant'); $tPk = $asmA.GetType('GlyphixNative.PropertyKey')
        $szPv = $mshl.GetMethod('SizeOf', [Type[]]@([Type])).Invoke($null, @($tPv)); $szPk = $mshl.GetMethod('SizeOf', [Type[]]@([Type])).Invoke($null, @($tPk))
        $offP = $mshl.GetMethod('OffsetOf', [Type[]]@([Type], [string])).Invoke($null, @($tPv, 'p'))
        Check ("2.6.0 review: C# compiles; PROPVARIANT = 8 + 2 pointers = $szPv bytes here (24 on x64, 16 on x86), data at offset 8; PROPERTYKEY = 20") ($szPv -eq (8 + 2 * [IntPtr]::Size) -and [int]$offP -eq 8 -and $szPk -eq 20)
    } else { Check '2.6.0 review: C# of the AppUserModelID helper compiles' $false }
    $kGSA = ${function:Get-ShortcutAppId}; $kIAS = ${function:Install-AppShortcuts}; $kGAP = ${function:Get-AppShortcutPaths}
    $aumDir = Join-Path $tmp 'aumid260'; New-Item -ItemType Directory -Path $aumDir -Force | Out-Null
    $aumLnk = Join-Path $aumDir 'Glyphix.lnk'; $aumMissing = Join-Path $aumDir 'Desktop/Glyphix.lnk'; Set-Content -LiteralPath $aumLnk -Value 'x'
    $script:aumPaths = @($aumLnk, $aumMissing); $script:aumId = ''; $script:aumCalls = New-Object System.Collections.ArrayList
    function Get-AppShortcutPaths { return @($script:aumPaths) }
    function Get-ShortcutAppId { param([string]$Path) [pscustomobject]@{ Ok = $true; Id = $script:aumId } }
    function Install-AppShortcuts { param([switch]$OnlyExisting) [void]$script:aumCalls.Add([bool]$OnlyExisting) }
    $st6 = Read-State; $st6.Remove('AumidChecked'); Save-State $st6
    $logs6.Clear(); $rr1 = Repair-AppShortcutAppId
    Check '2.6.0 review: our shortcut exists without AppUserModelID -> Install-AppShortcuts runs once (-OnlyExisting: a deleted desktop shortcut is not resurrected), one log line' ($rr1 -and $script:aumCalls.Count -eq 1 -and $script:aumCalls[0] -eq $true -and @($logs6 | ? { $_ -match 'без AppUserModelID F1KS\.Glyphix' }).Count -eq 1)
    $rr2 = Repair-AppShortcutAppId
    Check '2.6.0 review: ... and not again in the same version (state AumidChecked)' (-not $rr2 -and $script:aumCalls.Count -eq 1 -and (Read-State)['AumidChecked'] -eq (Get-AppVersion))
    $st6 = Read-State; $st6.Remove('AumidChecked'); Save-State $st6; $script:aumId = 'F1KS.Glyphix'; $script:aumCalls.Clear()
    $rr3 = Repair-AppShortcutAppId
    Check '2.6.0 review: the right AppUserModelID is already there -> nothing is rewritten (and the check is remembered)' (-not $rr3 -and $script:aumCalls.Count -eq 0 -and (Read-State)['AumidChecked'] -eq (Get-AppVersion))
    $st6 = Read-State; $st6.Remove('AumidChecked'); Save-State $st6; $script:aumPaths = @($aumMissing); $script:aumId = ''
    $rr4 = Repair-AppShortcutAppId
    Check '2.6.0 review: no shortcut of ours at all -> nothing to repair' (-not $rr4 -and $script:aumCalls.Count -eq 0)
    $st6 = Read-State; $st6.Remove('AumidChecked'); Save-State $st6
    Set-Item function:Get-ShortcutAppId $kGSA; Set-Item function:Install-AppShortcuts $kIAS; Set-Item function:Get-AppShortcutPaths $kGAP
    Check '2.6.0 review: Glyphix.ps1 calls Repair-AppShortcutAppId at GUI start (after the window AppUserModelID is set)' ($glxTxtR -match '(?s)SetCurrentProcessExplicitAppUserModelID\(\$script:SI_AppId\).*?Repair-AppShortcutAppId' -and $engTxtR -match 'function Install-AppShortcuts \{\s*param\(\[switch\]\$OnlyExisting\)')

    # ---- Start11 tile of Glyphix itself ----
    $script:fakeReg = @{}; RegPut ($root6 + '\Start8') 'Style' 'x'
    $keepTAS = ${function:Test-AppStartShortcut}
    $script:fakeStartApps = @([pscustomobject]@{ Name = 'Discord'; AppID = 'com.squirrel.Discord.Discord' })
    function Get-StartApps { @($script:fakeStartApps) }
    function Test-AppStartShortcut { return $false }
    $c0 = @(Get-Start11Candidates)
    Check '2.6.0: no Start-menu shortcut of ours and Get-StartApps does not list Glyphix -> no extra candidate' (@($c0 | ? { $_.Id -ceq 'F1KS.Glyphix' }).Count -eq 0)
    function Test-AppStartShortcut { return $true }
    $logs6.Clear()
    $c1 = @(Get-Start11Candidates)
    $g1 = @($c1 | ? { $_.Id -ceq 'F1KS.Glyphix' })
    Check '2.6.0: our Start-menu shortcut exists but Get-StartApps does not list it -> candidate F1KS.Glyphix / Glyphix is added explicitly (one, logged)' ($g1.Count -eq 1 -and $g1[0].Name -eq 'Glyphix' -and $g1[0].AppId -eq 'F1KS.Glyphix' -and @($logs6 | ? { $_ -match "плитка Glyphix: Get-StartApps не вернул ярлык" }).Count -eq 1 -and $c1.Count -eq 2)
    $script:fakeStartApps = @([pscustomobject]@{ Name = 'Glyphix'; AppID = 'F1KS.Glyphix' }, [pscustomobject]@{ Name = 'Discord'; AppID = 'com.squirrel.Discord.Discord' })
    $c2 = @(Get-Start11Candidates)
    Check '2.6.0: Get-StartApps lists it with AppID F1KS.Glyphix -> exactly one candidate, tile id = AppID' (@($c2 | ? { $_.Id -ceq 'F1KS.Glyphix' }).Count -eq 1 -and $c2.Count -eq 2)
    $script:fakeStartApps = @([pscustomobject]@{ Name = 'Glyphix'; AppID = 'C:\Users\FIKS\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Glyphix.lnk' })
    $c3 = @(Get-Start11Candidates)
    Check '2.6.0: listed under another id (path) -> no second F1KS.Glyphix key (no shotgun of keys; wscript.exe is shared, nothing is written under a wscript path)' ($c3.Count -eq 1 -and @($c3 | ? { $_.Id -ceq 'F1KS.Glyphix' }).Count -eq 0)
    $script:fakeStartApps = @(); RegPut ($root6 + '\Start8\CustomTilesText') 'F1KS.Glyphix' 'x'
    $c4 = @(Get-Start11Candidates)
    Check '2.6.0: a registry-only F1KS.Glyphix gets the name and AppID instead of a duplicate' ($c4.Count -eq 1 -and $c4[0].Id -ceq 'F1KS.Glyphix' -and $c4[0].Name -eq 'Glyphix' -and $c4[0].AppId -eq 'F1KS.Glyphix')
    $script:fakeReg = @{}; RegPut ($root6 + '\Start8') 'Style' 'x'
    # matching
    [void](Install-Pack -Id selfpk -BaseUrl $base); [void](Install-Pack -Id selfpk2 -BaseUrl $base)
    $sp1 = @(Get-Packs -OnlyId selfpk)[0]; $sp2 = @(Get-Packs -OnlyId selfpk2)[0]
    $selfCand = [pscustomobject]@{ Id = 'F1KS.Glyphix'; Name = 'Glyphix'; Source = 'start'; AppId = 'F1KS.Glyphix' }
    $mm = @(Get-Start11Matches -Pack $sp1 -Candidates @($selfCand) -Auto)
    Check '2.6.0: candidate F1KS.Glyphix / Glyphix maps to pack icon glyphix (own tile file), not an auto tile, not skipped' ($mm.Count -eq 1 -and $mm[0].IconId -eq 'glyphix' -and -not $mm[0].Auto -and $mm[0].TileId -ceq 'F1KS.Glyphix' -and $mm[0].TilePath -like '*glyphix.png' -and (Test-Path -LiteralPath $mm[0].TilePath))
    $mm2 = @(Get-Start11Matches -Pack $sp2 -Candidates @($selfCand))
    Check '2.6.0: even if the pack icon has no matching name, the self candidate (AppID F1KS.Glyphix) still maps to icon glyphix (rule self)' ($mm2.Count -eq 1 -and $mm2[0].IconId -eq 'glyphix' -and $mm2[0].Rule -eq 'self')
    $mm3 = @(Get-Start11Matches -Pack $sp1 -Candidates @([pscustomobject]@{ Id = 'C:_Users_x_Glyphix.lnk'; Name = 'Glyphix'; Source = 'start'; AppId = 'C:\Users\x\Glyphix.lnk' }))
    Check '2.6.0: a candidate named Glyphix under any id maps by name to glyphix as well' ($mm3.Count -eq 1 -and $mm3[0].IconId -eq 'glyphix' -and $mm3[0].Rule -eq 'name')
    $mm4 = @(Get-Start11Matches -Pack $sp1 -Candidates @([pscustomobject]@{ Id = 'C:_x_unins000.exe'; Name = 'Uninstall Glyphix'; Source = 'start'; AppId = 'C:\x\unins000.exe' }))
    Check '2.6.0: uninstall-like candidates are still not matched to glyphix' ($mm4.Count -eq 0)
    # apply: one registry value under F1KS.Glyphix, the file is the pack tile byte for byte, one diagnostic line
    $script:fakeStartApps = @(); function Test-AppStartShortcut { return $true }
    $logs6.Clear()
    $ar = Apply-Start11Tiles -Pack $sp1 -NoReload
    $dst = Get-S11Value $ct6 'F1KS.Glyphix'
    $srcTile = (@($sp1.Icons | ? Id -eq 'glyphix')[0]).TilePath
    Check '2.6.0: Apply-Start11Tiles writes the Glyphix tile under F1KS.Glyphix only (no path-style fallback key), the file in start11\ is the pack file unchanged' ($ar.Changed -eq 1 -and $ar.Failed -eq 0 -and $dst -like '*start11*selfpk*glyphix.????????.png' -and (Test-Path -LiteralPath $dst) -and (Get-FileSha256 $dst) -eq (Get-FileSha256 $srcTile) -and (Get-S11ValueNames $ct6).Count -eq ($ar.Changed + 0) -and (@(Get-S11ValueNames $ct6) -contains 'F1KS.Glyphix'))
    $gl = @($logs6 | ? { $_ -match "плитка Glyphix: id 'F1KS.Glyphix'" })
    Check '2.6.0: exactly one log line names the tile id set for Glyphix' ($gl.Count -eq 1 -and $gl[0] -match [regex]::Escape($dst))
    $script:fakeReg = @{}; RegPut ($root6 + '\Start8') 'Style' 'x'; function Test-AppStartShortcut { return $false }; $logs6.Clear()
    [void](Apply-Start11Tiles -Pack $sp1 -NoReload)
    Check '2.6.0: no Glyphix candidate (no shortcut, not listed) -> one diagnostic line says why' (@($logs6 | ? { $_ -match "плитка Glyphix: не применена - среди кандидатов Start11 нет 'F1KS.Glyphix'" }).Count -eq 1 -and $null -eq (Get-S11Value $ct6 'F1KS.Glyphix'))
    Set-Item function:Test-AppStartShortcut $keepTAS; Remove-Item function:Get-StartApps

    # ---- tile pipeline: pack tiles are copied unchanged; auto tiles are 640 px, JPEG quality >= 92 ----
    $engTxt = [IO.File]::ReadAllText($engineScript, [Text.Encoding]::UTF8)
    $rtq = [regex]::Match($engTxt, 'RenderTile\(\$st, \$cv, \$cv, \$title, [^\r\n]*?\$script:SI_AutoTileSize, (\d+)\)')
    Check '2.6.0: tile pipeline: files written to start11\ are the pack tile bytes (no re-encode: Save-FileAtomic of ReadAllBytes); auto tiles 640 px, quality >= 92' ($engTxt -match 'Save-FileAtomic \$dest \(\[IO\.File\]::ReadAllBytes\(\$src\)\)' -and $script:SI_AutoTileSize -ge 640 -and $rtq.Success -and [int]$rtq.Groups[1].Value -ge 92)

    # ---- GUI / XAML wiring ----
    $bdir6 = Split-Path -Parent $engineScript
    $xaml6 = [IO.File]::ReadAllText((Join-Path $bdir6 'MainWindow.xaml'), [Text.Encoding]::UTF8)
    $glx6 = [IO.File]::ReadAllText((Join-Path $bdir6 'Glyphix.ps1'), [Text.Encoding]::UTF8)
    $hdr6 = $xaml6.Substring(0, $xaml6.IndexOf('x:Name="TxtVersion"'))
    Check '2.6.0: the author is in the header next to GLYPHIX: "by F1KS" + clickable Telegram link to https://t.me/Im_Flawless, 13 px; the bottom-right and menu copies are gone' ($hdr6 -match 'x:Name="LnkAuthor"' -and $hdr6 -match 'NavigateUri="https://t.me/Im_Flawless"' -and $hdr6 -match 'FontSize="13"[^>]*><Run FontWeight="SemiBold" Text="by F1KS"' -and ([regex]::Matches($xaml6, 'Im_Flawless')).Count -eq 2 -and $xaml6 -notmatch 'LnkAuthorMenu' -and $glx6 -notmatch 'LnkAuthorMenu' -and $glx6 -match 'LnkAuthor\.Add_RequestNavigate')
    Check '2.6.0: selection bar (Выбрано: N, Скачать выбранные, Выбрать все, Снять) + «Очистить кэш» in the menu; cards have a checkbox and a trash button; Ctrl+click toggles' ($xaml6 -match 'x:Name="TxtSelCount"' -and $xaml6 -match 'x:Name="BtnSelDownload"' -and $xaml6 -match 'x:Name="BtnSelAll"' -and $xaml6 -match 'x:Name="BtnSelNone"' -and $xaml6 -match 'x:Name="BtnClearCache"' -and $glx6 -match "SelCount\s+= 'Выбрано: \{0\}'" -and $glx6 -match 'Invoke-DownloadSelected' -and $glx6 -match 'Install-Packs -Ids' -and $glx6 -match 'Invoke-DeletePack' -and $glx6 -match 'Remove-PackDownload -Id' -and $glx6 -match 'Clear-PackCache' -and $glx6 -match 'ModifierKeys\]::Control' -and $glx6 -match "ClearCache\s+= 'Очистить кэш'")
    Check '2.6.0: Apply (GUI and CLI) cleans unused copies after a successful apply + tiles; the freed size goes to the status' ($glx6 -match "(?s)function Invoke-Apply.*Clear-UnusedCopies" -and $glx6 -match '\$okElev' -and $glx6 -match "(?s)function Invoke-Cli.*Clear-UnusedCopies" -and $glx6 -match 'T\.Freed')
    # =====================================================================
    # ---- network (bug B): retries with backoff, mirror, friendly message; own HttpListener on 127.0.0.1:18111 serves the fixture (does not depend on the real repo) ----
    # =====================================================================
    Set-Item function:Get-WebBytes $real6GetWebBytes; Set-Item function:Start-HttpFetch $real6StartHttpFetch
    $keepBase6 = $script:SI_BaseUrl
    $netRoot = $script:fx; [void](Add-FxFile 'app/version.txt' ([Text.Encoding]::UTF8.GetBytes("9.9.9`n"))); [void](Add-FxFile 'boom.txt' ([Text.Encoding]::UTF8.GetBytes('ok')))
    $srvPort = 18111; $deadBase = 'http://127.0.0.1:18110/'; $srvBase = "http://127.0.0.1:$srvPort/"
    $srv = [hashtable]::Synchronized(@{ Hits = @{}; Aborts = 0; Stop = $false; AbortFirst = 0; Abort503 = 0; AbortMatch = ''; Err = '' })
    $srvRs = [runspacefactory]::CreateRunspace(); $srvRs.Open()
    $srvRs.SessionStateProxy.SetVariable('srv', $srv); $srvRs.SessionStateProxy.SetVariable('root', $netRoot); $srvRs.SessionStateProxy.SetVariable('port', $srvPort)
    $srvPs = [powershell]::Create(); $srvPs.Runspace = $srvRs
    [void]$srvPs.AddScript({
        try {
            $l = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Parse('127.0.0.1'), $port); $l.Start()
            while (-not $srv.Stop) {
                if (-not $l.Pending()) { Start-Sleep -Milliseconds 5; continue }
                $cl = $l.AcceptTcpClient()
                try {
                    $ns = $cl.GetStream(); $ns.ReadTimeout = 2000
                    $buf = New-Object byte[] 8192; $req = ''
                    while ($req -notmatch "`r`n`r`n") { $n = $ns.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $req += [Text.Encoding]::ASCII.GetString($buf, 0, $n) }
                    $path = ([regex]::Match($req, '^GET (\S+?)(\?\S*)? HTTP')).Groups[1].Value
                    $srv.Hits[$path] = 1 + [int]$srv.Hits[$path]
                    if ($srv.AbortFirst -gt 0 -and $srv.Aborts -lt $srv.AbortFirst -and (-not $srv.AbortMatch -or $path -match $srv.AbortMatch)) { $srv.Aborts++; $hd0 = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: 1000`r`nConnection: close`r`n`r`nabc"); $ns.Write($hd0, 0, $hd0.Length); $ns.Flush(); $cl.Close(); continue }      # connection dropped in the middle of the reply (the .NET Core client silently retries a plain RST, this one it does not)
                    $body = $null; $status = '200 OK'
                    if ($srv.Abort503 -gt 0 -and $path -eq '/boom.txt' -and $srv.Hits[$path] -le $srv.Abort503) { $status = '503 Service Unavailable'; $body = [byte[]]@() }
                    else {
                        $f = Join-Path $root ($path.TrimStart('/') -replace '/', [IO.Path]::DirectorySeparatorChar)
                        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { $status = '404 Not Found'; $body = [byte[]]@() } else { $body = [IO.File]::ReadAllBytes($f) }
                    }
                    $hd = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $status`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n")
                    $ns.Write($hd, 0, $hd.Length); if ($body.Length -gt 0) { $ns.Write($body, 0, $body.Length) }; $ns.Flush()
                } catch { } finally { try { $cl.Close() } catch { } }
            }
            $l.Stop()
        } catch { $srv.Err = $_.Exception.ToString() }
    })
    $srvAsync = $srvPs.BeginInvoke()
    $srvUp = $false
    for ($q = 0; $q -lt 40 -and -not $srvUp; $q++) { try { $wc = [Net.WebRequest]::Create($srvBase + 'boom.txt'); $wc.Timeout = 500; $wr = $wc.GetResponse(); $wr.Close(); $srvUp = $true } catch { Start-Sleep -Milliseconds 100 } }
    function SrvReset { $srv.Hits.Clear(); $srv.Aborts = 0; $srv.AbortFirst = 0; $srv.Abort503 = 0; $srv.AbortMatch = '' }
    function SrvHits($m) { $n = 0; foreach ($k in @($srv.Hits.Keys)) { if ($k -match $m) { $n += [int]$srv.Hits[$k] } }; return $n }
    if (-not $srvUp) { "SKIP  2.6.0 network section: the local test HttpListener on $srvBase did not start ($($srv.Err))" }
    else {
        $logs6.Clear(); $script:SI_PrimaryBadUntil = [DateTime]::MinValue
        # --- TLS: Tls12 is on once; classification of transient errors ---
        Initialize-NetSecurity
        Check '2.6.0 net: SecurityProtocol has TLS 1.2 (and 1.3 when the runtime knows it), set once per session' (([int][Net.ServicePointManager]::SecurityProtocol -band 3072) -ne 0 -and $script:SI_TlsSet)
        Check '2.6.0 net: Test-TransientWebError: send/receive/connect/timeout WebExceptions and IO errors are transient, a plain error is not' ((Test-TransientWebError (New-Object Net.WebException('x', [Net.WebExceptionStatus]::SendFailure))) -and (Test-TransientWebError (New-Object Net.WebException('x', [Net.WebExceptionStatus]::ReceiveFailure))) -and (Test-TransientWebError (New-Object Net.WebException('x', [Net.WebExceptionStatus]::ConnectFailure))) -and (Test-TransientWebError (New-Object Net.WebException('x', [Net.WebExceptionStatus]::Timeout))) -and (Test-TransientWebError (New-Object IO.IOException('x'))) -and -not (Test-TransientWebError (New-Object InvalidOperationException('x'))))
        # --- a) primary closes the connection on the first 2 requests: Get-WebBytes retries and succeeds ---
        $script:SI_BaseUrl = $srvBase; $script:SI_MirrorBaseUrl = ''
        SrvReset; $srv.AbortFirst = 2
        $gb = $null; $gbErr = $null; try { $gb = Get-WebBytes ($srvBase + 'boom.txt') 1024 3000 } catch { $gbErr = $_.Exception.Message }
        Check '2.6.0 net: Get-WebBytes: the connection is closed on the first 2 requests -> 3rd attempt succeeds (same bytes), 3 requests, backoff logged' (-not $gbErr -and [Text.Encoding]::UTF8.GetString($gb) -eq 'ok' -and (SrvHits 'boom') -eq 3 -and $srv.Aborts -eq 2 -and @($logs6 | ? { $_ -match 'сеть: .* - повтор [23]/4' }).Count -eq 2)
        # --- b) 503 twice (5xx = transient) ---
        SrvReset; $srv.Abort503 = 2; $logs6.Clear()
        $gb = $null; $gbErr = $null; try { $gb = Get-WebBytes ($srvBase + 'boom.txt') 1024 3000 } catch { $gbErr = $_.Exception.Message }
        Check '2.6.0 net: Get-WebBytes: HTTP 503 is transient (retried), 200 on the 3rd request' (-not $gbErr -and (SrvHits 'boom') -eq 3)
        # --- c) 404 is not transient: one request, no mirror, not a network failure ---
        SrvReset; $script:SI_MirrorBaseUrl = $srvBase; $script:SI_BaseUrl = $srvBase; $logs6.Clear()
        $gbErr = $null; $ex404 = $null; try { [void](Get-WebBytes ($srvBase + 'nofile.txt') 1024 3000) } catch { $gbErr = $_.Exception.Message; $ex404 = $_ }
        Check '2.6.0 net: Get-WebBytes: 404 -> one request, no retry, no mirror, not a network failure' ($gbErr -and (SrvHits 'nofile') -eq 1 -and -not $script:SI_LastNetFail -and -not (Test-TransientWebError $ex404))
        # --- d) primary host is dead (closed port) -> the same path from the mirror, logged; the primary is then marked bad ---
        $script:SI_BaseUrl = $deadBase; $script:SI_MirrorBaseUrl = $srvBase; SrvReset; $logs6.Clear()
        $gb = $null; $gbErr = $null; try { $gb = Get-WebBytes ($deadBase + 'boom.txt') 1024 3000 } catch { $gbErr = $_.Exception.Message }
        Check '2.6.0 net: primary down (connection refused) -> 4 failed attempts, then the file comes from the mirror (same path), the log says which source was used' (-not $gbErr -and [Text.Encoding]::UTF8.GetString($gb) -eq 'ok' -and (SrvHits 'boom') -eq 1 -and @($logs6 | ? { $_ -match 'источник: зеркало jsDelivr \(boom\.txt\)' }).Count -eq 1 -and @($logs6 | ? { $_ -match 'сеть: ' }).Count -ge 3 -and (Test-PrimaryBad))
        # --- e) primary marked bad -> the next request goes to the mirror first ---
        SrvReset; $logs6.Clear()
        $gb = Get-WebBytes ($deadBase + 'boom.txt') 1024 3000
        Check '2.6.0 net: while the primary is marked bad the mirror is asked first: 1 request, no retries logged' ((SrvHits 'boom') -eq 1 -and @($logs6 | ? { $_ -match 'сеть: ' }).Count -eq 0)
        # --- f) both down -> exception, SI_LastNetFail ---
        $script:SI_MirrorBaseUrl = 'http://127.0.0.1:18112/'; $script:SI_PrimaryBadUntil = [DateTime]::MinValue
        $gbErr = $null; try { [void](Get-WebBytes ($deadBase + 'boom.txt') 1024 3000) } catch { $gbErr = $_.Exception.Message }
        Check '2.6.0 net: primary and mirror both down -> exception and SI_LastNetFail' ($gbErr -and $script:SI_LastNetFail)
        # --- f2) review fix: the mirror lags (jsDelivr @main up to 12 h) and answers 404 for a new file while the primary is marked bad -> GitHub is still asked ---
        $script:SI_BaseUrl = $srvBase; $script:SI_MirrorBaseUrl = $srvBase + 'mirror/'; SrvReset; $logs6.Clear(); Set-PrimaryBad $true
        $gb = $null; $gbErr = $null; try { $gb = Get-WebBytes ($srvBase + 'boom.txt') 1024 3000 } catch { $gbErr = $_.Exception.Message }
        Check '2.6.0 net (review): primary marked bad, mirror 404 (stale jsDelivr) -> the primary is tried next and the file comes from GitHub, not a 404 error' (-not $gbErr -and $gb -and [Text.Encoding]::UTF8.GetString($gb) -eq 'ok' -and (SrvHits '^/mirror/boom') -eq 1 -and (SrvHits '^/boom') -eq 1 -and -not (Test-PrimaryBad))
        # --- f3) primary dead, mirror 404 -> the error is the network failure (friendly «Нет связи»), the mirror is asked only once ---
        $script:SI_BaseUrl = $deadBase; $script:SI_MirrorBaseUrl = $srvBase + 'mirror/'; $script:SI_PrimaryBadUntil = [DateTime]::MinValue; SrvReset; $logs6.Clear()
        $gbErr = $null; try { [void](Get-WebBytes ($deadBase + 'boom.txt') 1024 3000) } catch { $gbErr = $_.Exception.Message }
        Check '2.6.0 net (review): primary down + mirror 404 -> network error with SI_LastNetFail (not the mirror 404), mirror asked once' ($gbErr -and $gbErr -notmatch '404' -and $script:SI_LastNetFail -and (SrvHits '^/mirror/boom') -eq 1)
        # --- review fix: the network-failure flag does not stick after a successful retry ---
        $keepOnce = ${function:Get-WebBytesOnce}; $script:onceCalls = 0
        function Get-WebBytesOnce { param([string]$Url, [int]$MaxBytes = 8388608, [int]$TimeoutMs = 20000, [bool]$FreshConn = $false) $script:onceCalls++; if ($script:onceCalls -le 2) { throw (New-Object Net.WebException('The underlying connection was closed: An unexpected error occurred on a send.', [Net.WebExceptionStatus]::SendFailure)) }; return , ([byte[]](1, 2, 3)) }
        $keepBaseR = $script:SI_BaseUrl; $keepMirR = $script:SI_MirrorBaseUrl; $script:SI_MirrorBaseUrl = ''; $script:SI_BaseUrl = 'http://x.invalid/'
        $script:SI_LastNetFail = $false
        $gbR = Get-WebBytes 'http://x.invalid/a.txt' 100 1000
        Check '2.6.0 review: two network failures, then success -> SI_LastNetFail is false again (a later unrelated error is not shown as «Нет связи»)' ($gbR.Length -eq 3 -and $script:onceCalls -eq 3 -and -not $script:SI_LastNetFail)
        Set-Item function:Get-WebBytesOnce $keepOnce; $script:SI_BaseUrl = $keepBaseR; $script:SI_MirrorBaseUrl = $keepMirR
        $script:SI_PrimaryBadUntil = [DateTime]::MinValue
        # --- g) self-update check uses the same retry / fallback ---
        $script:SI_MirrorBaseUrl = $srvBase; $script:SI_PrimaryBadUntil = [DateTime]::MinValue; SrvReset
        $ui6 = Get-AppUpdateInfo -BaseUrl $deadBase
        Check '2.6.0 net: self-update check (app/version.txt) with a dead primary reads the version from the mirror' ($ui6.Remote -eq '9.9.9' -and $ui6.Available)
        $script:SI_PrimaryBadUntil = [DateTime]::MinValue; SrvReset; $srv.AbortFirst = 2
        $script:SI_BaseUrl = $srvBase; $script:SI_MirrorBaseUrl = ''
        Check '2.6.0 net: self-update check survives 2 closed connections (retries)' ((Get-RemoteAppVersion -BaseUrl $srvBase) -eq '9.9.9')
        # --- h) packs: dead primary + working mirror: index.json, pack.json and every file (sha-verified) through the engine defaults ---
        foreach ($pid2 in @('fa', 'fb', 'fc', 'selfpk', 'selfpk2')) { $dd = Join-Path $script:SI_PacksDir $pid2; if (Test-Path -LiteralPath $dd) { Remove-Item -LiteralPath $dd -Recurse -Force } }
        $script:SI_BaseUrl = $deadBase; $script:SI_MirrorBaseUrl = $srvBase; $script:SI_PrimaryBadUntil = [DateTime]::MinValue; SrvReset; $logs6.Clear()
        $ih = $null; $ihErr = $null; try { $ih = Install-Pack -Id fb -Parts @('icons') } catch { $ihErr = $_.Exception.Message }
        $pkh = @(Get-Packs -OnlyId fb)[0]
        Check '2.6.0 net: Install-Pack with the primary down gets index/pack.json/files from the mirror, files pass sha256, pack is ready, the log shows the mirror source' (-not $ihErr -and $pkh -and $pkh.Ready -and (SrvHits '/packs/fb/icons/') -gt 0 -and @($logs6 | ? { $_ -match 'источник: зеркало' }).Count -ge 2 -and @($logs6 | ? { $_ -match 'источник: зеркало jsDelivr - файлов' }).Count -eq 1)
        # --- i) flaky primary: the server closes the connection on the first 5 icon requests; files are retried by the parallel downloader ---
        $dd = Join-Path $script:SI_PacksDir 'fc'; if (Test-Path -LiteralPath $dd) { Remove-Item -LiteralPath $dd -Recurse -Force }
        $script:SI_BaseUrl = $srvBase; $script:SI_MirrorBaseUrl = ''; $script:SI_PrimaryBadUntil = [DateTime]::MinValue; SrvReset; $srv.AbortFirst = 5; $srv.AbortMatch = '/icons/'; $logs6.Clear()
        $ihErr = $null; try { [void](Install-Pack -Id fc -Parts @('icons')) } catch { $ihErr = $_.Exception.Message }
        Check '2.6.0 net: Install-Pack with a primary that drops the first 5 file requests: files are retried (up to 4 attempts) and the pack becomes ready' (-not $ihErr -and $srv.Aborts -eq 5 -and (@(Get-Packs -OnlyId fc)[0]).Ready -and @($logs6 | ? { $_ -match 'повтор \d/4' }).Count -ge 1)
        # --- j) Apply: sync fails, pack downloaded -> local copy with the visible message; not downloaded -> the friendly Russian message ---
        $script:SI_BaseUrl = $deadBase; $script:SI_MirrorBaseUrl = ''; $script:SI_PrimaryBadUntil = [DateTime]::MinValue; SrvReset; $logs6.Clear()
        $sp6 = $null; $spErr = $null; try { $sp6 = Sync-PackForApply -Id fc -Parts @('icons') } catch { $spErr = $_.Exception.Message }
        Check '2.6.0 net: Sync-PackForApply with no connection but a downloaded pack -> the local copy is applied (FromCache) with the visible message' (-not $spErr -and $sp6 -and $sp6.FromCache -and $sp6.Synced -and @($logs6 | ? { $_ -match 'Не удалось обновить пак с GitHub — применена сохранённая версия' }).Count -eq 1)
        $dd = Join-Path $script:SI_PacksDir 'fa'; if (Test-Path -LiteralPath $dd) { Remove-Item -LiteralPath $dd -Recurse -Force }
        $logs6.Clear(); $sp7 = $null; $spErr = $null; try { $sp7 = Sync-PackForApply -Id fa -Parts @('icons') } catch { $spErr = $_.Exception.Message }
        Check '2.6.0 net: Sync-PackForApply with no connection and the pack not downloaded -> «Нет связи с GitHub — проверь интернет/VPN и нажми ещё раз», not the raw exception; the raw reason is in the log' ($spErr -eq 'Нет связи с GitHub — проверь интернет/VPN и нажми ещё раз' -and @($logs6 | ? { $_ -match '^  причина: ' }).Count -eq 1)
        # --- k) multi-select download: a network failure of one pack is reported with the same friendly text ---
        $ipn = Install-Packs -Ids @('fa') -BaseUrl $deadBase -Parts @('icons')
        Check '2.6.0 net: Install-Packs: a network failure is reported per pack with the friendly message' (@($ipn.Failed).Count -eq 1 -and $ipn.Failed[0].Error -eq $script:SI_NoNetMsg)
        Check '2.6.0 net: Test-NetworkErrorText recognises the owner exception text, not a sha error' ((Test-NetworkErrorText 'Exception calling "GetResponse" with "0" argument(s): "The underlying connection was closed: An unexpected error occurred on a send."') -and -not (Test-NetworkErrorText 'sha256 не совпал у x'))
    }
    $srv.Stop = $true; try { [void]$srvAsync.AsyncWaitHandle.WaitOne(3000) } catch { }; try { $srvPs.Dispose(); $srvRs.Dispose() } catch { }
    $script:SI_BaseUrl = $keepBase6; $script:SI_MirrorBaseUrl = ''
    Set-Item function:Get-WebBytes $fxGetWebBytes; Set-Item function:Start-HttpFetch $fxStartHttpFetch

    # ---- bug A: Set-AutoThumb / Show-Error in Glyphix.ps1 (static, plus Show-Error dedupe run for real) ----
    $glx6a = [IO.File]::ReadAllText((Join-Path $bdir6 'Glyphix.ps1'), [Text.Encoding]::UTF8)
    $thumbFn = [regex]::Match($glx6a, '(?s)function Step-Thumbs \{.*?\r?\n\}').Value
    $cardFn = [regex]::Match($glx6a, '(?s)function New-VariantCard \{.*?\r?\n\}').Value
    $imgFn = [regex]::Match($glx6a, '(?s)function Set-ImageSource \{.*?\r?\n\}').Value
    Check '2.6.0 A (3.0): card previews are set through Set-ImageSource (type-checked Image, SetValue(Image.SourceProperty, [ImageSource]), try/catch), never through the dynamic `$im.Source =`; the card holds a real Image element' ($thumbFn -match 'Set-ImageSource \$it\.Image' -and $thumbFn -notmatch '\.Source\s*=' -and $cardFn -notmatch '\.Source\s*=' -and $cardFn -match 'New-Object System\.Windows\.Controls\.Image' -and $imgFn -match '-isnot \[System\.Windows\.Controls\.Image\]' -and $imgFn -match 'SetValue\(\[System\.Windows\.Controls\.Image\]::SourceProperty, \[System\.Windows\.Media\.ImageSource\]\$s\)' -and $imgFn -match '(?s)try \{.*\} catch \{ Show-Error')
    $seFn = [regex]::Match($glx6a, '(?s)function Show-Error \{.*?\r?\n\}').Value
    $script:statusSeen = New-Object System.Collections.ArrayList
    $script:T = @{ Error = 'Ошибка: {0}' }; $script:GuiErrSeen = $null
    function Set-Status { param([string]$Text) [void]$script:statusSeen.Add($Text) }
    Invoke-Expression $seFn
    Set-EngineLogHandler { param($m) [void]$script:logs6.Add([string]$m) }
    $logs6.Clear()
    1..50 | ForEach-Object { Show-Error ([pscustomobject]@{ Error = 'Argument types do not match' }) 'превью автоиконок' }
    Show-Error ([pscustomobject]@{ Error = 'Other error' }) 'превью автоиконок'
    Show-Error ([pscustomobject]@{ Error = 'Argument types do not match' }) 'другое действие'
    Check '2.6.0 A: Show-Error logs the same GUI error (action + text) once per session instead of 50 times; other errors are still logged; the status is updated every time' (@($logs6 | ? { $_ -eq 'ОШИБКА GUI [превью автоиконок]: Argument types do not match' }).Count -eq 1 -and @($logs6 | ? { $_ -eq 'ОШИБКА GUI [превью автоиконок]: Other error' }).Count -eq 1 -and @($logs6 | ? { $_ -eq 'ОШИБКА GUI [другое действие]: Argument types do not match' }).Count -eq 1 -and $script:statusSeen.Count -eq 52)
    Show-Error ([pscustomobject]@{ Error = $script:SI_NoNetMsg }) 'x'
    Show-Error ([pscustomobject]@{ Error = 'The underlying connection was closed' }) 'y'
    Check '2.6.0 net: Show-Error shows the friendly no-network phrase as the status (not "Ошибка: <exception text>")' ($script:statusSeen[52] -eq $script:SI_NoNetMsg -and $script:statusSeen[53] -eq $script:SI_NoNetMsg)

    # ---- uninstall: Uninstall\Glyphix key and GlyphixSetup.exe (names from GlyphixSetup.cs) ----
    $setupCs = Join-Path (Join-Path $bdir6 'setup') 'GlyphixSetup.cs'
    if (Test-Path -LiteralPath $setupCs) {
        $cs = [IO.File]::ReadAllText($setupCs, [Text.Encoding]::UTF8)
        $ukey = [regex]::Match($cs, 'UninstallKey\s*=\s*@"([^"]+)"').Groups[1].Value
        Check '2.6.0 uninstall: the registry key and the file name the engine removes are exactly those GlyphixSetup.cs writes (HKCU ...\Uninstall\Glyphix, %LOCALAPPDATA%\Glyphix\GlyphixSetup.exe)' ($ukey -and $ukey -eq $script:SI_UninstallKeyPath -and $cs -match 'Registry\.CurrentUser\.CreateSubKey\(UninstallKey\)' -and $cs -match 'Path\.Combine\(home, "GlyphixSetup\.exe"\)' -and $cs -match 'Path\.Combine\(la, "Glyphix"\)')
    }
    $script:uninstKeyCalls = New-Object System.Collections.ArrayList
    function Remove-AppUninstallEntry { [void]$script:uninstKeyCalls.Add($script:SI_UninstallKeyPath) }
    New-Item -ItemType Directory -Path $script:SI_Home -Force | Out-Null
    $setupExe = Join-Path $script:SI_Home 'GlyphixSetup.exe'; [IO.File]::WriteAllBytes($setupExe, [byte[]](1, 2, 3))
    $logs6.Clear(); $it = Remove-InstallerTraces
    Check '2.6.0 uninstall: Remove-InstallerTraces deletes the Uninstall\Glyphix key (HKCU) and GlyphixSetup.exe in the data folder' ($it.Key -and $it.File -and -not $it.Locked -and $script:uninstKeyCalls.Count -eq 1 -and $script:uninstKeyCalls[0] -eq 'Software\Microsoft\Windows\CurrentVersion\Uninstall\Glyphix' -and -not (Test-Path -LiteralPath $setupExe))
    function Remove-AppUninstallEntry { throw 'registry denied (mock)' }
    [IO.File]::WriteAllBytes($setupExe, [byte[]](1, 2, 3)); $logs6.Clear(); $it2 = Remove-InstallerTraces
    Check '2.6.0 uninstall: a registry error does not stop the cleanup: the file is still deleted, the error is logged' (-not $it2.Key -and $it2.File -and -not (Test-Path -LiteralPath $setupExe) -and @($logs6 | ? { $_ -match 'Запись Uninstall\\Glyphix не удалена' }).Count -eq 1)
    Check '2.6.0 uninstall: the helper script removes files that were locked (GlyphixSetup.exe) after the process exits' ((New-UninstallHelperScript -WaitPid 1 -AppDir 'C:\g\app' -HomeDir 'C:\g' -ExtraFiles @('C:\g\GlyphixSetup.exe')) -match [regex]::Escape("'C:\g\GlyphixSetup.exe'"))
    # the whole Uninstall-App: the key and the setup copy go together with the app
    function Remove-AppUninstallEntry { [void]$script:uninstKeyCalls.Add('ua') }
    $script:uninstKeyCalls.Clear()
    function Undo-All { param([switch]$RestartExplorer, [switch]$NoReload) return [pscustomobject]@{ Restored = 0; Failed = 0; Skipped = 0; Nothing = $true } }
    function Get-AppShortcutPaths { @() }
    New-Item -ItemType Directory -Path $script:SI_AppDir -Force | Out-Null; [IO.File]::WriteAllBytes($setupExe, [byte[]](1, 2, 3)); [IO.File]::WriteAllText((Join-Path $script:SI_AppDir 'Engine.ps1'), 'x')
    $keepCwd6 = Get-Location
    $ur6 = Uninstall-App
    Set-Location -LiteralPath $keepCwd6
    Check '2.6.0 uninstall: Uninstall-App removes the Uninstall\Glyphix key and GlyphixSetup.exe along with the app and the data folder' ($ur6.Ok -and -not $ur6.Aborted -and $script:uninstKeyCalls.Count -eq 1 -and -not (Test-Path -LiteralPath $setupExe) -and -not (Test-Path -LiteralPath $script:SI_AppDir))

    Check '2.6.0: version.txt is 2.6.0 or newer' ((Compare-AppVersion ([IO.File]::ReadAllText((Join-Path $bdir6 'version.txt'))).Trim() '2.6.0') -ge 0)
} catch { Check "2.6.0 section crashed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" $false }
finally { Set-EngineLogHandler $null }

# =====================================================================
# --- 3.0 prep: self-update through GlyphixSetup.exe (no console): setup manifest entry, download + verify, source fallback (local python http.server) ---
# =====================================================================
try {
    $su = Join-Path $tmp 'su_site'; New-Item -ItemType Directory -Path $su -Force | Out-Null
    $suPort = 18119
    $suBase = "http://127.0.0.1:$suPort/"
    $suDead = 'http://127.0.0.1:1/'
    $suExe = New-Object byte[] 4096; (New-Object Random 7).NextBytes($suExe); $suExe[0] = 0x4D; $suExe[1] = 0x5A
    $suSha = Get-BytesSha256 $suExe
    function Add-SuSite([string]$name, [bool]$flat, [byte[]]$exe, $setupEntry, [bool]$withExe = $true) {
        $d = Join-Path $su $name; $dApp = if ($flat) { $d } else { Join-Path $d 'app' }
        New-Item -ItemType Directory -Path $dApp -Force | Out-Null
        if ($null -ne $setupEntry) { [IO.File]::WriteAllText((Join-Path $dApp 'files.json'), (@{ version = '3.0.0'; files = @(); setup = $setupEntry } | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false))) }
        else { [IO.File]::WriteAllText((Join-Path $dApp 'files.json'), '{"version":"3.0.0","files":[]}', (New-Object Text.UTF8Encoding($false))) }
        if ($withExe) { [IO.File]::WriteAllBytes((Join-Path $d 'GlyphixSetup.exe'), $exe) }
    }
    $goodEntry = @{ path = 'GlyphixSetup.exe'; sha256 = $suSha; size = $suExe.Length; version = '3.0.0' }
    $badExe = [byte[]]@($suExe.Clone()); $badExe[100] = $badExe[100] -bxor 0xFF
    Add-SuSite 'raw' $false $suExe $goodEntry
    Add-SuSite 'rawbad' $false $badExe $goodEntry                 # files.json is right, the exe differs -> sha256 mismatch
    Add-SuSite 'mirror' $false $suExe $goodEntry
    Add-SuSite 'mirrorold' $false $suExe $null                    # stale mirror: files.json without "setup"
    Add-SuSite 'mirrorbad' $false $badExe $goodEntry
    Add-SuSite 'rel' $true $suExe $goodEntry                      # GitHub release: flat attachments (files.json + GlyphixSetup.exe)
    Add-SuSite 'relnoexe' $true $suExe $goodEntry $false
    $bigExe = New-Object byte[] 9000; Add-SuSite 'rawbig' $false $bigExe $goodEntry              # served file is bigger than declared
    New-Item -ItemType Directory -Path (Join-Path $su 'empty') | Out-Null                         # release does not exist yet: everything 404
    $pySrv = Start-Process -FilePath 'python3' -ArgumentList @('-I', '-m', 'http.server', [string]$suPort, '--bind', '127.0.0.1', '--directory', $su) -PassThru -RedirectStandardOutput (Join-Path $tmp 'su_srv.log') -RedirectStandardError (Join-Path $tmp 'su_srv.err')
    $suUp = $false
    for ($q = 0; $q -lt 50 -and -not $suUp; $q++) { try { $wc = [Net.WebRequest]::Create($suBase + 'raw/GlyphixSetup.exe'); $wc.Timeout = 500; $wr = $wc.GetResponse(); $wr.Close(); $suUp = $true } catch { Start-Sleep -Milliseconds 100 } }
    if (-not $suUp) { "SKIP  3.0 self-update section: python3 http.server on $suBase did not start" }
    else {
        $suLog = New-Object System.Collections.ArrayList
        Set-EngineLogHandler { param($m) [void]$script:suLog.Add([string]$m) }
        $script:SI_WebRetryDelaysMs = @(5, 5, 5)
        $suHome = Join-Path $tmp 'su_home'; $dest = Join-Path $suHome 'GlyphixSetup.exe'
        function Su-Src([string]$k) { return @{ Raw = ($suBase + $k + '/'); Mir = ($suBase + 'empty/'); Rel = ($suBase + 'empty/') } }
        function Su-Run([string]$raw, [string]$mir, [string]$rel) { $script:suLog.Clear(); return (Save-SetupInstaller -Dest $dest -BaseUrl $raw -MirrorUrl $mir -ReleasesUrl $rel) }
        function Su-Try([scriptblock]$b) { try { & $b | Out-Null; return $null } catch { return $_.Exception.Message } }

        # --- pure helpers ---
        $u3 = @(Get-SetupSourceUrls 'app/files.json' 'https://r.example/main' 'https://m.example/gh@main/' 'https://g.example/rel/latest/download/')
        Check '3.0 setup: Get-SetupSourceUrls: raw -> mirror -> release, release names are flat (last path segment), trailing slash added' ($u3.Count -eq 3 -and $u3[0].Url -eq 'https://r.example/main/app/files.json' -and $u3[1].Url -eq 'https://m.example/gh@main/app/files.json' -and $u3[2].Url -eq 'https://g.example/rel/latest/download/files.json' -and $u3[2].Flat -and -not $u3[0].Flat)
        Check '3.0 setup: an empty source URL means no such source' (@(Get-SetupSourceUrls 'GlyphixSetup.exe' 'https://r.example/' '' '').Count -eq 1)
        Check '3.0 setup: default sources are raw.githubusercontent main, jsDelivr mirror and github.com/F1KS-FK/glyphix/releases/latest/download/' (((@(Get-SetupSourceUrls $script:SI_SetupFileName 'https://raw.githubusercontent.com/F1KS-FK/glyphix/main/' 'https://cdn.jsdelivr.net/gh/F1KS-FK/glyphix@main/' $script:SI_ReleasesBaseUrl) | ForEach-Object { $_.Url }) -join ' ') -eq 'https://raw.githubusercontent.com/F1KS-FK/glyphix/main/GlyphixSetup.exe https://cdn.jsdelivr.net/gh/F1KS-FK/glyphix@main/GlyphixSetup.exe https://github.com/F1KS-FK/glyphix/releases/latest/download/GlyphixSetup.exe')
        $mk = { param($o) [Text.Encoding]::UTF8.GetBytes(($o | ConvertTo-Json -Depth 5)) }
        $e1 = ConvertTo-SetupEntry (& $mk @{ setup = $goodEntry })
        Check '3.0 setup: ConvertTo-SetupEntry reads path/sha256/size/version' ($e1 -and $e1.Sha256 -eq $suSha -and $e1.Size -eq 4096 -and $e1.Version -eq '3.0.0' -and $e1.Path -eq 'GlyphixSetup.exe')
        $badEntries = @(
            @{ files = @() },
            @{ setup = @{ path = 'GlyphixSetup.exe'; sha256 = 'zz'; size = 10; version = '3.0.0' } },
            @{ setup = @{ path = 'GlyphixSetup.exe'; sha256 = $suSha; size = 0; version = '3.0.0' } },
            @{ setup = @{ path = 'GlyphixSetup.exe'; sha256 = $suSha; size = 99999999999; version = '3.0.0' } },
            @{ setup = @{ path = '../evil.exe'; sha256 = $suSha; size = 10; version = '3.0.0' } },
            @{ setup = @{ path = 'GlyphixSetup.exe'; sha256 = $suSha; size = 10; version = 'latest' } })
        $badOk = $true; foreach ($be in $badEntries) { if ($null -ne (ConvertTo-SetupEntry (& $mk $be))) { $badOk = $false } }
        Check '3.0 setup: ConvertTo-SetupEntry rejects: no "setup", bad sha256, size 0 / huge, foreign path, bad version' $badOk
        Check '3.0 setup: ConvertTo-SetupEntry on garbage -> $null, no exception' ($null -eq (ConvertTo-SetupEntry ([byte[]](1, 2, 3))))

        # --- download + verify ---
        $r1 = Su-Run (Su-Src 'raw').Raw '' ''
        Check '3.0 setup: Save-SetupInstaller: downloads from the primary source, bytes == files.json sha256/size, no .new left, version returned' ((Get-FileSha256 $dest) -eq $suSha -and (Get-Item -LiteralPath $dest).Length -eq 4096 -and -not (Test-Path -LiteralPath ($dest + '.new')) -and $r1.Version -eq '3.0.0' -and $r1.Path -eq $dest -and @(Get-ChildItem -LiteralPath $suHome -Force).Count -eq 1)
        [IO.File]::WriteAllBytes($dest, [byte[]](9, 9, 9)); $old = Get-FileSha256 $dest
        $r2 = Su-Run (Su-Src 'raw').Raw '' ''
        Check '3.0 setup: an existing (old) GlyphixSetup.exe is replaced' ((Get-FileSha256 $dest) -eq $suSha)

        # --- source fallback (every case ends with a verified file) ---
        $cases = [ordered]@{
            'primary down -> mirror'                              = @($suDead, ($suBase + 'mirror/'), ($suBase + 'empty/'), 'зеркало')
            'primary 404 (no file at all) -> mirror'              = @(($suBase + 'empty/'), ($suBase + 'mirror/'), ($suBase + 'empty/'), 'зеркало')
            'primary has a wrong exe (sha256) -> mirror'          = @(($suBase + 'rawbad/'), ($suBase + 'mirror/'), ($suBase + 'empty/'), 'зеркало')
            'primary down, mirror stale (no "setup") -> release'  = @($suDead, ($suBase + 'mirrorold/'), ($suBase + 'rel/'), 'релиз')
            'primary down, mirror wrong exe -> release'           = @($suDead, ($suBase + 'mirrorbad/'), ($suBase + 'rel/'), 'релиз')
            'primary + mirror 404, release up -> release'         = @(($suBase + 'empty/'), ($suBase + 'empty/'), ($suBase + 'rel/'), 'релиз')
            'primary serves a bigger file than declared -> mirror' = @(($suBase + 'rawbig/'), ($suBase + 'mirror/'), ($suBase + 'empty/'), 'зеркало')
        }
        foreach ($k in $cases.Keys) {
            $c = $cases[$k]
            if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
            $err = Su-Try { [void](Su-Run $c[0] $c[1] $c[2]) }
            Check "3.0 setup: $k" ($null -eq $err -and (Test-Path -LiteralPath $dest) -and (Get-FileSha256 $dest) -eq $suSha -and -not (Test-Path -LiteralPath ($dest + '.new')) -and @($suLog | Where-Object { $_ -match ('источник: ' + $c[3]) }).Count -ge 1)
        }
        # the release without the exe asset (404 on the exe only, manifest there) and nothing else -> error, old file untouched
        [IO.File]::WriteAllBytes($dest, [byte[]](7, 7, 7)); $keep = Get-FileSha256 $dest
        $err = Su-Try { [void](Su-Run ($suBase + 'empty/') ($suBase + 'empty/') ($suBase + 'empty/')) }
        Check '3.0 setup: every source 404 (no release yet) -> readable error, existing GlyphixSetup.exe untouched, no .new' ($err -and $err -match 'ни из одного источника' -and $err -match 'релиз GitHub' -and (Get-FileSha256 $dest) -eq $keep -and -not (Test-Path -LiteralPath ($dest + '.new')))
        $err = Su-Try { [void](Su-Run $suDead $suDead $suDead) }
        Check '3.0 setup: no network at all -> error, existing GlyphixSetup.exe untouched' ($err -and (Get-FileSha256 $dest) -eq $keep -and -not (Test-Path -LiteralPath ($dest + '.new')))
        $err = Su-Try { [void](Su-Run ($suBase + 'rawbad/') ($suBase + 'mirrorbad/') ($suBase + 'relnoexe/')) }
        Check '3.0 setup: wrong sha256 on raw and mirror, release has no exe -> error, nothing installed over the old file' ($err -and (Get-FileSha256 $dest) -eq $keep)
        $err = Su-Try { [void](Su-Run ($suBase + 'rawbad/') '' '') }
        Check '3.0 setup: a tampered exe is never put in place (sha256 mismatch on the only source)' ($err -and $err -match 'не прошёл проверку' -and (Get-FileSha256 $dest) -eq $keep)
        # the manifest itself comes from the fallback chain too
        Remove-Item -LiteralPath $dest -Force
        $err = Su-Try { [void](Su-Run $suDead ($suBase + 'empty/') ($suBase + 'rel/')) }
        Check '3.0 setup: files.json and the exe may come from the release when raw is down and the mirror has nothing' ($null -eq $err -and (Get-FileSha256 $dest) -eq $suSha)

        # --- Start-AppSelfUpdate: start the exe with /update /wait-pid <our PID>, no powershell ---
        $script:snArgs = $null
        function Start-NonElevated { param([string]$Path, [string]$Arguments = '') $script:snArgs = @{ Path = $Path; Arguments = $Arguments } }
        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
        $started = Start-AppSelfUpdate -BaseUrl ($suBase + 'raw/') -MirrorUrl '' -ReleasesUrl '' -Dest $dest
        Check '3.0 setup: Start-AppSelfUpdate starts GlyphixSetup.exe itself with "/update /wait-pid <PID>" (no powershell.exe, no cmd)' ($started -eq $dest -and $script:snArgs -and $script:snArgs.Path -eq $dest -and $script:snArgs.Arguments -eq ('/update /wait-pid ' + $PID) -and $script:snArgs.Path -notlike '*powershell*' -and (Get-FileSha256 $dest) -eq $suSha)
        $script:snArgs = $null; Remove-Item -LiteralPath $dest -Force
        $err = Su-Try { [void](Start-AppSelfUpdate -BaseUrl ($suBase + 'rawbad/') -MirrorUrl '' -ReleasesUrl '' -Dest $dest) }
        Check '3.0 setup: Start-AppSelfUpdate: download/verify failure -> throws, starts nothing, leaves no file' ($err -and $null -eq $script:snArgs -and -not (Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath ($dest + '.new')))
        Remove-Item function:Start-NonElevated

        # --- link for the manual download ---
        Check '3.0 setup: Get-SetupFallbackUrl: release file exists -> the release link' ((Get-SetupFallbackUrl -BaseUrl ($suBase + 'raw/') -ReleasesUrl ($suBase + 'rel/')) -eq ($suBase + 'rel/GlyphixSetup.exe'))
        Check '3.0 setup: Get-SetupFallbackUrl: no release yet (404) or no network -> raw main link' ((Get-SetupFallbackUrl -BaseUrl ($suBase + 'raw/') -ReleasesUrl ($suBase + 'empty/')) -eq ($suBase + 'raw/GlyphixSetup.exe') -and (Get-SetupFallbackUrl -BaseUrl 'https://raw.githubusercontent.com/F1KS-FK/glyphix/main/' -ReleasesUrl $suDead) -eq 'https://raw.githubusercontent.com/F1KS-FK/glyphix/main/GlyphixSetup.exe')

        # --- real repo: files.json "setup" describes the deployed exe; the same download against the python server of work/repo ---
        $realExe = Join-Path $repoRoot 'GlyphixSetup.exe'
        $realMfBytes = [IO.File]::ReadAllBytes((Join-Path $repoRoot 'app/files.json'))
        $realEntry = ConvertTo-SetupEntry $realMfBytes
        Check '3.0 setup: real app/files.json has a valid "setup" entry matching work/repo/GlyphixSetup.exe (sha256, size) and version.txt' ((Test-Path -LiteralPath $realExe) -and $realEntry -and $realEntry.Sha256 -eq (Get-FileSha256 $realExe) -and $realEntry.Size -eq (Get-Item -LiteralPath $realExe).Length -and $realEntry.Version -eq ([IO.File]::ReadAllText((Join-Path $repoRoot 'app/version.txt'))).Trim())
        if ($realSkip) { "SKIP  3.0 real setup download: $realSkip" } else {
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
            $err = Su-Try { [void](Su-Run $realBase '' '') }
            Check '3.0 setup: real http: the deployed GlyphixSetup.exe is downloaded byte-for-byte and verified' ($null -eq $err -and (Get-FileSha256 $dest) -eq (Get-FileSha256 $realExe))
        }

        # --- no console anywhere in the path ---
        $eng = [IO.File]::ReadAllText($engineScript, [Text.Encoding]::UTF8)
        $m0 = [regex]::Match($eng, '(?s)# ---------- Самообновление через GlyphixSetup\.exe.*?# ---------- AppUserModelID')
        $m0code = if ($m0.Success) { (($m0.Value -split "`n") | Where-Object { $_.TrimStart() -notlike '#*' }) -join "`n" } else { '' }
        Check '3.0 setup: the self-update code path never starts powershell.exe / cmd.exe / pwsh' ($m0.Success -and $m0code -notmatch '(?i)powershell\.exe|cmd\.exe|\bpwsh\b|Start-Process|-WindowStyle')
        $gx = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1'), [Text.Encoding]::UTF8)
        $m1 = [regex]::Match($gx, '(?s)function Invoke-AppUpdate \{.*?\n\}\n')
        Check '3.0 setup: Invoke-AppUpdate (GUI) uses Start-AppSelfUpdate in a background job and offers the manual link on failure; no powershell.exe' ($m1.Success -and $m1.Value -match 'Start-AppSelfUpdate' -and $m1.Value -match 'Get-SetupFallbackUrl' -and $m1.Value -notmatch '(?i)powershell\.exe|cmd\.exe')
    }
} catch { Check "3.0 self-update section crashed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" $false }
finally { Set-EngineLogHandler $null; try { if ($pySrv -and -not $pySrv.HasExited) { $pySrv.Kill() } } catch { } }

# =====================================================================
# --- Glyphix 3.0 GUI glue (WPF cannot run here): the pure model between '#region GuiModel' markers of Glyphix.ps1 is run for real (sections/cards from the
# catalog + favourites + pack states, plan rows, filters, report, progress), the rest is checked statically against the XAML ---
# =====================================================================
try {
    $gxDir = Split-Path -Parent $engineScript
    $gxTxt3 = [IO.File]::ReadAllText((Join-Path $gxDir 'Glyphix.ps1'), [Text.Encoding]::UTF8)
    $xamlTxt3 = [IO.File]::ReadAllText((Join-Path $gxDir 'MainWindow.xaml'), [Text.Encoding]::UTF8)
    $regM = [regex]::Match($gxTxt3, '(?s)#region GuiModel.*?#endregion GuiModel')
    $tM = [regex]::Match($gxTxt3, '(?ms)^\$T = @\{.*?^\}')
    Check '3.0 GUI: Glyphix.ps1 has the pure model region (#region GuiModel) and the UI string table $T' ($regM.Success -and $tM.Success)
    . ([scriptblock]::Create($regM.Value))
    $Tgui = & ([scriptblock]::Create($tM.Value + "`n`$T"))
    Initialize-GuiModel
    Check '3.0 GUI: the PlanRow class (C# 5, INotifyPropertyChanged) compiles and is idempotent; no C# 6+ syntax in it' (('GlyphixGui.PlanRow' -as [type]) -and ((Initialize-GuiModel) -eq $null) -and $script:GxPlanRowCode -notmatch '\$"' -and $script:GxPlanRowCode -notmatch '\?\.' -and $script:GxPlanRowCode -notmatch '=>' -and $script:GxPlanRowCode -notmatch 'nameof' -and $script:GxPlanRowCode -notmatch 'out var')

    # Set-UiValue: присвоение свойства в обход биндера PS 5.1 («Argument types do not match» на карточках из List[object]) - обёртка PSObject снимается, тип приводится
    $suvM = [regex]::Match($gxTxt3, '(?ms)^function Set-UiValue \{.*?^\}')
    . ([scriptblock]::Create($suvM.Value))
    $suvRow = New-Object GlyphixGui.PlanRow
    $suvList = New-Object 'System.Collections.Generic.List[object]'; $suvList.Add((New-Object psobject -ArgumentList $suvRow)); $suvList.Add($suvRow)
    # корень бага 3.0.1: @() над List[object], созданным через New-Object (обёртка PSObject), - «Argument types do not match» (PS 5.1 и 7); через ::new() - работает
    $suvBug = $false; $suvNo = New-Object 'System.Collections.Generic.List[object]'; try { $null = @($suvNo) } catch { $suvBug = ($_.Exception.Message -match 'Argument types do not match') }
    $suvCleanOk = $false; $suvNew = [System.Collections.Generic.List[object]]::new(); $suvNew.Add($suvRow); try { $suvCleanOk = (@($suvNew).Count -eq 1) } catch { }
    $engTxt3 = [IO.File]::ReadAllText((Join-Path $gxDir 'Engine.ps1'), [Text.Encoding]::UTF8)
    foreach ($x in $suvList.ToArray()) { Set-UiValue $x 'Checked' 1 }
    $suvOk1 = $suvRow.Checked -eq $true
    Set-UiValue ([psobject]$suvRow) 'StatusText' ([psobject]'готово')
    $suvThrow = $false; try { Set-UiValue $suvRow 'NoSuchProp' 1 } catch { $suvThrow = $true }
    Check '3.0.2: @() over a New-Object List[object] reproduces «Argument types do not match», ::new() works; Glyphix.ps1 and Engine.ps1 create no collections with New-Object' ($suvBug -and $suvCleanOk -and $gxTxt3 -notmatch "New-Object '?System\.Collections\.(Generic|Concurrent)" -and $engTxt3 -notmatch "New-Object '?System\.Collections\.(Generic|Concurrent)")
    if (-not ($suvBug -and $suvCleanOk)) { '      suvBug=' + $suvBug + ' suvCleanOk=' + $suvCleanOk }
    Check '3.0.2 GUI: Set-UiValue sets properties of wrapped / unwrapped objects (bool from int, string from PSObject), throws on an unknown property; card highlight, card checkboxes, card buttons and plan checkboxes use it' ($suvM.Success -and $suvOk1 -and $suvRow.StatusText -eq 'готово' -and $suvThrow -and $gxTxt3.Contains('Set-UiValue $c ''BorderBrush''') -and $gxTxt3.Contains('Set-UiValue $ck ''IsChecked'' $On') -and $gxTxt3.Contains('Set-UiValue $b ''IsEnabled'' (-not $Busy)') -and $gxTxt3.Contains('Set-UiValue $r ''Checked'' $On') -and -not $gxTxt3.Contains('$c.BorderBrush =') -and -not $gxTxt3.Contains('$ck.IsChecked ='))

    # every string key the GUI asks from $T exists (typos show only on the code path that uses them); region functions get the table as -Text
    $usedKeys = @([regex]::Matches($gxTxt3, '\$script:T\.(\w+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $missingKeys = @($usedKeys | Where-Object { -not $Tgui.ContainsKey($_) })
    Check "3.0 GUI: every `$script:T.<Key> used by Glyphix.ps1 exists in the string table ($($usedKeys.Count) keys)" ($missingKeys.Count -eq 0 -and $usedKeys.Count -gt 60)
    if ($missingKeys.Count -gt 0) { "      missing: " + ($missingKeys -join ', ') }
    $usedText = @([regex]::Matches($regM.Value, '\$Text\.(\w+)(?!\w*\s*\()') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    Check '3.0 GUI: every $Text.<Key> used by the pure model exists in the string table' (@($usedText | Where-Object { -not $Tgui.ContainsKey($_) }).Count -eq 0)
    $dynKeys = @('ModeTip_apply', 'ModeTip_skip', 'ModeTip_restore', 'Loc_Start', 'Loc_Taskbar', 'Loc_Desktop', 'Loc_CommonStart', 'Loc_CommonDesktop', 'Loc_Start11Tile', 'Filter_all', 'Filter_replace', 'Filter_current', 'Filter_missing')
    Check '3.0 GUI: keys built dynamically (mode hints, location chips, filter captions) exist' (@($dynKeys | Where-Object { -not $Tgui.ContainsKey($_) }).Count -eq 0)

    # ---- catalog: the REAL variants.json (11 sections, 49 variants) ----
    $gcat = ConvertFrom-VariantCatalog ([IO.File]::ReadAllBytes((Join-Path $repoRoot 'variants.json'))) (Join-Path $tmp 'noprev')
    $nVar = @($gcat.Variants).Count
    $pk = { param($id, $st, $ver, $n) [pscustomobject]@{ Id = $id; Name = $id.ToUpper(); Version = $ver; IconCount = $n; Author = 'F1KS'; State = $st; Dir = "/x/$id" } }
    $packs3 = @((& $pk 'azure' 'ready' '2.1.0' 127), (& $pk 'shadow' 'stale' '2.6.0' 261), (& $pk 'neon' 'none' '2.1.0' 127))
    $sec = @(New-SectionModels $gcat @() $packs3 '' '')
    Check "3.0 GUI sections: one section per catalog section in catalog order (no «Избранное» when there are no favourites), $nVar cards in total" ($sec.Count -eq @($gcat.Sections).Count -and ((@($sec | ForEach-Object { $_.Id }) -join ',') -eq (@($gcat.Sections | ForEach-Object { $_.Id }) -join ',')) -and (@($sec | ForEach-Object { @($_.Cards).Count } | Measure-Object -Sum).Sum -eq $nVar) -and -not ($sec | Where-Object IsFavorites))
    Check '3.0 GUI sections: section carries title + subtitle from the catalog (Glow: «Светящиеся цветные глифы»)' ((@($sec | Where-Object Id -eq 'glow')[0]).Title -eq 'Glow' -and (@($sec | Where-Object Id -eq 'glow')[0]).Subtitle -eq 'Светящиеся цветные глифы')
    $sec2 = @(New-SectionModels $gcat @('glow-violet', 'no-such-variant', 'neon-toxic', 'glow-violet') $packs3 'glow-azure' '')
    Check '3.0 GUI favourites: «★ Избранное» is the first section with the favourites in their order; ids missing from the catalog are skipped; the section list after it is unchanged' ($sec2.Count -eq $sec.Count + 1 -and $sec2[0].IsFavorites -and $sec2[0].Id -eq 'fav' -and $sec2[0].Title -eq '★ Избранное' -and ((@($sec2[0].Cards | ForEach-Object { $_.Id }) -join ',') -eq 'glow-violet,neon-toxic,glow-violet' -or (@($sec2[0].Cards | ForEach-Object { $_.Id }) -join ',') -eq 'glow-violet,neon-toxic'))
    $cardGv = @($sec2 | Where-Object Id -eq 'glow')[0].Cards | Where-Object Id -eq 'glow-violet'
    $cardGa = @($sec2 | Where-Object Id -eq 'glow')[0].Cards | Where-Object Id -eq 'glow-azure'
    $cardSv = @($sec2 | Where-Object Id -eq 'shadow')[0].Cards | Where-Object Id -eq 'shadow-violet'
    $cardNt = @($sec2 | Where-Object Id -eq 'neon')[0].Cards | Where-Object Id -eq 'neon-toxic'
    Check '3.0 GUI card: favourite flag, applied flag, the download state of the BASE pack (azure ready -> both Glow Azure and Glow Violet are «Скачан»), version and icon count from the pack' ($cardGv.IsFavorite -and -not $cardGa.IsFavorite -and $cardGa.IsApplied -and -not $cardGv.IsApplied -and $cardGv.State -eq 'ready' -and $cardGa.State -eq 'ready' -and $cardGv.Version -eq '2.1.0' -and $cardGv.IconCount -eq 127 -and $cardSv.State -eq 'stale' -and $cardNt.State -eq 'none')
    $azUsers = @($gcat.Variants | Where-Object { $_.Base -eq 'azure' }).Count
    Check "3.0 GUI card: the base pack is shared - SharedWith lists all $azUsers styles built on azure, the tooltip says so (state refers to the base pack)" (@($cardGv.SharedWith).Count -eq $azUsers -and $azUsers -ge 6 -and $cardGv.BaseId -eq 'azure' -and (Get-CardStateTip $cardGv $Tgui) -match 'AZURE' -and (Get-CardStateTip $cardGv $Tgui) -match 'Glow · Azure' -and (Get-CardStateTip $cardGv $Tgui) -notmatch 'Glow · Violet,')
    $cardNoPack = @(New-SectionModels $gcat @() @() '' '')[0].Cards[0]
    Check '3.0 GUI card: no pack info at all -> State none, author F1KS, no version, blurb built from the section subtitle and tags (there is no per-variant description)' ($cardNoPack.State -eq 'none' -and $cardNoPack.Author -eq 'F1KS' -and $cardNoPack.Version -eq '' -and $cardNoPack.IconCount -eq 0 -and $cardNoPack.Blurb -match 'Чёрные глифы с цветной аурой' -and $cardGv.Blurb -match 'яркий' -and $cardGv.Blurb -match 'холодные тона')
    Check '3.0 GUI applied alias: a 2.x pack id (azure) -> the first base variant on it (glow-azure); a variant id stays; unknown -> empty' ((Get-AppliedAlias $gcat 'azure') -eq 'glow-azure' -and (Get-AppliedAlias $gcat 'glow-violet') -eq 'glow-violet' -and (Get-AppliedAlias $gcat 'zzz') -eq '' -and (Get-AppliedAlias $gcat '') -eq '')
    Check '3.0 GUI download of selected: variants -> unique base packs in order of selection (one pack for styles sharing a base), unknown ids dropped' ((@(Get-BaseIdsForVariants $gcat @('glow-azure', 'glow-violet', 'neon-toxic', 'nope', 'brand-glow')) -join ',') -eq 'azure,neon')

    # ---- search ----
    $qNeon = @(New-SectionModels $gcat @() $packs3 '' 'neon')
    Check '3.0 GUI search «neon»: the Neon section with ALL its styles (title match) + the Brand section only with «Neon Brand»; other sections are hidden' ($qNeon.Count -eq 2 -and $qNeon[0].Id -eq 'neon' -and @($qNeon[0].Cards).Count -eq @($gcat.Sections | Where-Object Id -eq 'neon')[0].Variants.Count -and $qNeon[1].Id -eq 'brand' -and (@($qNeon[1].Cards | ForEach-Object { $_.Id }) -join ',') -eq 'brand-neon')
    Check '3.0 GUI search: several words must all match (glow violet -> only Glow Violet); case-insensitive; Russian tag words work (тёплые); no match -> no sections' ((@(New-SectionModels $gcat @() @() '' 'GLOW violet') | ForEach-Object { $_.Cards } | ForEach-Object { $_.Id }) -join ',' -eq 'glow-violet' -and @(New-SectionModels $gcat @() @() '' 'тёплые').Count -ge 4 -and @(New-SectionModels $gcat @() @() '' 'qqqzzz').Count -eq 0)
    $favHit = @(New-SectionModels $gcat @('neon-toxic') @() '' 'toxic')
    Check '3.0 GUI search also filters «Избранное»; a favourite that does not match disappears with its section' ($favHit.Count -ge 2 -and $favHit[0].IsFavorites -and @(New-SectionModels $gcat @('neon-toxic') @() '' 'azure')[0].IsFavorites -eq $false)

    # ---- plan rows ----
    function Pe3 { param($Key, $Name, $Icon = 'x', [bool]$Auto = $false, [bool]$Cur = $false, [int]$Sh = 1, [int]$Ti = 0, $IM = 'apply', $TM = 'apply', $Src = $null, $Locs = @())
        [pscustomobject]@{ AppKey = $Key; Name = $Name; IconId = $(if ($Auto) { '' } else { $Icon }); Auto = $Auto; IsCurrent = $Cur; ShortcutCount = $Sh; TileCount = $Ti; IconMode = $IM; TileMode = $TM; Source = $Src
            Shortcuts = @(1..$Sh | ForEach-Object { [pscustomobject]@{ Path = "C:\lnk\$Name$_.lnk" } }); Locations = $Locs; Before = 'C:\a\app.exe,0'; BeforeTarget = 'C:\a\app.exe'; After = 'C:\p\x.png'; AfterReady = $true } }
    $locD = @([pscustomobject]@{ Code = 'Start'; Label = 'Пуск'; Count = 2 }, [pscustomobject]@{ Code = 'Taskbar'; Label = 'Панель задач'; Count = 1 }, [pscustomobject]@{ Code = 'Start11Tile'; Label = 'Плитка Start11'; Count = 1 })
    $dD = ConvertTo-PlanRowData (Pe3 'discord' 'Discord' 'discord' -Sh 3 -Ti 1 -Locs $locD) $gcat $Tgui
    Check '3.0 GUI plan row: one row per app with the name, status «Заменится», location chips «Пуск ×2 · Панель задач · Start11» (a count only when > 1), both selectors visible, default style' ($dD.Name -eq 'Discord' -and $dD.Status -eq 'replace' -and $dD.StatusText -eq 'Заменится' -and (($dD.Chips) -join '|') -eq 'Пуск ×2|Панель задач|Start11' -and $dD.HasIcon -and $dD.HasTile -and $dD.IconModeText -eq 'Ставить' -and $dD.TileModeText -eq 'Ставить' -and $dD.StyleText -eq 'Стиль: по умолчанию' -and -not $dD.StyleCustom -and $dD.After -eq 'C:\p\x.png')
    $stTbl = @(
        @((Pe3 'a' 'A' -Cur $true), 'current'), @((Pe3 'b' 'B'), 'replace'), @((Pe3 'c' 'C' -Auto $true), 'missing'), @((Pe3 'd' 'D' -IM 'skip'), 'idle'),
        @((Pe3 'e' 'E' -Cur $true -IM 'restore'), 'idle'), @((Pe3 'f' 'F' -Sh 1 -Ti 1 -IM 'skip' -TM 'apply'), 'replace'), @((Pe3 'g' 'G' -Sh 0 -Ti 1 -IM 'skip' -TM 'skip'), 'idle'), @((Pe3 'h' 'H' -Sh 0 -Ti 1 -IM 'skip' -TM 'apply' -Cur $true), 'current'))
    $stBad = @($stTbl | Where-Object { (ConvertTo-PlanRowData $_[0] $gcat $Tgui).Status -ne $_[1] })
    Check '3.0 GUI plan status: replace / current / missing (no icon in the pack) / idle (all modes skip or restore); only the modes of existing parts count (an app without a tile ignores its Tile mode)' ($stBad.Count -eq 0)
    $txBad = @(@(@('d', 'Не трогаем'), @('e', 'Вернётся родная')) | Where-Object { $k = $_[0]; $row = ConvertTo-PlanRowData ($stTbl | Where-Object { $_[0].AppKey -eq $k } | ForEach-Object { $_[0] }) $gcat $Tgui; $row.StatusText -ne $_[1] })
    Check '3.0 GUI plan status text: idle rows say «Не трогаем» / «Вернётся родная»; auto row «Нет в паке · авто»' ($txBad.Count -eq 0 -and (ConvertTo-PlanRowData (Pe3 'c' 'C' -Auto $true) $gcat $Tgui).StatusText -eq 'Нет в паке · авто')
    Check '3.0 GUI plan row: the style picker is offered only for apps that have an icon in the pack (auto rows cannot take a source)' ((ConvertTo-PlanRowData (Pe3 'a' 'A') $gcat $Tgui).CanStyle -and -not (ConvertTo-PlanRowData (Pe3 'c' 'C' -Auto $true) $gcat $Tgui).CanStyle -and (New-PlanRowVm (ConvertTo-PlanRowData (Pe3 'a' 'A') $gcat $Tgui)).CanStyle)
    $dSrc = ConvertTo-PlanRowData (Pe3 'x' 'X' -Src 'neon-synthwave') $gcat $Tgui
    Check '3.0 GUI plan row: a Source override shows «Стиль: Neon · Synthwave» and marks the button custom' ($dSrc.StyleText -eq 'Стиль: Neon · Synthwave' -and $dSrc.StyleCustom -and $dSrc.Source -eq 'neon-synthwave')
    $vm = New-PlanRowVm $dD
    $evN = New-Object System.Collections.ArrayList
    $vm.add_PropertyChanged({ param($s, $a) [void]$evN.Add($a.PropertyName) })
    $vm.IconMode = 'skip'; $vm.IconMode = 'skip'; $vm.Checked = $true; $vm.Checked = $true; $vm.BeforeImage = 'img'; $vm.AfterImage = $null
    Check '3.0 GUI PlanRow (INotifyPropertyChanged): changing a mode / checkbox / image raises PropertyChanged once per real change, assigning the same value raises nothing' ((@($evN) -join ',') -eq 'IconMode,Checked,BeforeImage' -and $vm.Checked -and $vm.BeforeImage -eq 'img' -and $vm.Chips.Count -eq 3 -and $vm.AppKey -eq 'discord')
    $vm.IconMode = 'apply'; $vm.TileMode = 'restore'; $vm.Source = 'glow-violet'
    Update-PlanRowState $vm $gcat $Tgui
    Check '3.0 GUI plan row: Update-PlanRowState recomputes status, mode captions and the style caption after a change; the checkbox and images stay' ($vm.IconModeText -eq 'Ставить' -and $vm.TileModeText -eq 'Вернуть родную' -and $vm.StyleText -eq 'Стиль: Glow · Violet' -and $vm.StyleCustom -and $vm.Status -eq 'replace' -and $vm.Checked -and $vm.BeforeImage -eq 'img')
    $rows3 = @(1..40 | ForEach-Object { $i = $_; New-PlanRowVm (ConvertTo-PlanRowData (Pe3 "k$i" $(if ($i % 5 -eq 0) { "Steam $i" } else { "App $i" }) -Cur ($i % 4 -eq 0) -Auto ($i % 10 -eq 0)) $gcat $Tgui) })
    $cnt = Get-PlanCounts $rows3
    Check '3.0 GUI plan counters: all = 40, replace + current + missing add up to all (counters on the filter chips)' ($cnt.all -eq 40 -and $cnt.missing -eq 4 -and $cnt.current -eq @($rows3 | Where-Object { $_.Status -eq 'current' }).Count -and ($cnt.replace + $cnt.current + $cnt.missing) -eq 40 -and (Get-PlanCounts $null).all -eq 0)
    Check '3.0 GUI plan filters: «Заменятся / Уже стоят / Нет в паке» select by status, «Все» everything; search by app name (substring, any case) combines with the filter' (@(Select-PlanRows $rows3 'all' '').Count -eq 40 -and @(Select-PlanRows $rows3 'replace' '').Count -eq $cnt.replace -and @(Select-PlanRows $rows3 'missing' '').Count -eq 4 -and @(Select-PlanRows $rows3 'all' 'STEAM').Count -eq 8 -and @(Select-PlanRows $rows3 'missing' 'steam').Count -eq 4 -and @(Select-PlanRows $rows3 'all' 'zzz').Count -eq 0 -and @(Select-PlanRows $null 'all' '').Count -eq 0)
    $menu = @(New-StyleMenuModel $gcat 'glow-violet' 'По умолчанию')
    Check '3.0 GUI style menu: first group = «по умолчанию» (current when no source), then one group per catalog section in order; the current source is flagged' ($menu.Count -eq @($gcat.Sections).Count + 1 -and $menu[0].Items[0].Id -eq '' -and -not $menu[0].Items[0].Current -and (@(New-StyleMenuModel $gcat '' 'x')[0].Items[0].Current) -and $menu[2].Title -eq 'Glow' -and (@($menu[2].Items | Where-Object Current).Id -eq 'glow-violet') -and @($menu | ForEach-Object { $_.Items } | Where-Object { $_.Id }).Count -eq $nVar)

    # ---- report and progress ----
    $logP = Join-Path $tmp 'gxlog_tail.txt'
    [IO.File]::WriteAllLines($logP, @(1..500 | ForEach-Object { "строка $_" }), (New-Object Text.UTF8Encoding($false)))
    $tail = @(Get-LogTail $logP 200)
    $fsW = [IO.File]::Open($logP, 'Append', 'Write', 'ReadWrite')       # the log is open for writing by the engine while we read it
    try { $tail2 = @(Get-LogTail $logP 3) } finally { $fsW.Dispose() }
    Check '3.0 GUI report: Get-LogTail returns exactly the last 200 lines (also while another handle appends to the file); a missing file -> empty' ($tail.Count -eq 200 -and $tail[0] -eq 'строка 301' -and $tail[199] -eq 'строка 500' -and $tail2.Count -eq 3 -and @(Get-LogTail (Join-Path $tmp 'no-such.txt') 200).Count -eq 0)
    $rep = Format-BugReport -Version '3.0.0' -WindowsBuild 'Windows 10 Pro 22H2, сборка 19045.5247' -Start11 $true -Admin $false -Applied 'Glow · Azure' -LogLines $tail -Catalog 'catalog, секций 11'
    Check '3.0 GUI report: «Скопировать отчёт» text carries the version, the Windows build, Start11 presence, admin flag, applied style and the last 200 log lines' ($rep -match 'Версия Glyphix: 3\.0\.0' -and $rep -match 'Windows: Windows 10 Pro 22H2, сборка 19045\.5247' -and $rep -match 'Start11: найден' -and $rep -match 'Права администратора: нет' -and $rep -match 'Применён стиль: Glow · Azure' -and $rep -match 'последние 200 строк' -and $rep -match 'строка 301' -and $rep -match 'строка 500' -and $rep -notmatch 'строка 300\b' -and (Format-BugReport -Version '1' -WindowsBuild 'w' -Start11 $false -Admin $true) -match 'Start11: не найден')
    Check '3.0 GUI progress: engine log lines give done/total/percent («Рисую Glow: 12/40» -> 30, «Скачиваю …: 230/508 (7.4 МБ)» -> 45); lines without a counter, 0 total, done > total and dates give nothing' ((ConvertFrom-ProgressLine 'Рисую Glow: 12/40').Percent -eq 30 -and (ConvertFrom-ProgressLine 'Скачиваю Azure: 230/508 (7.4 МБ)').Percent -eq 45 -and (ConvertFrom-ProgressLine 'Рисую Glow: 40/40').Percent -eq 100 -and $null -eq (ConvertFrom-ProgressLine 'Готово') -and $null -eq (ConvertFrom-ProgressLine 'x 5/0') -and $null -eq (ConvertFrom-ProgressLine '2026/11/24 прошло') -and $null -eq (ConvertFrom-ProgressLine 'x 7/3'))

    # ---- state writes from the UI (favourites, overrides): immediate when idle, deferred while a background job runs ----
    $gAst = [System.Management.Automation.Language.Parser]::ParseInput($gxTxt3, [ref]$null, [ref]$null)
    foreach ($fnName in @('Write-StateOp', 'Invoke-StateWrite', 'Flush-StateWrites')) {
        $fd = $gAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
        if ($fd) { . ([scriptblock]::Create($fd.Extent.Text)) }
    }
    $script:wLog = New-Object System.Collections.ArrayList
    function Set-Favorite { param($VariantId, $On) [void]$script:wLog.Add("fav:$VariantId=$On") }
    function Set-AppOverride { param($AppKey, $Icon, $Tile, $Source) [void]$script:wLog.Add(('ov:' + $AppKey + ':' + (@($PSBoundParameters.Keys | Where-Object { $_ -ne 'AppKey' } | Sort-Object | ForEach-Object { "$_=" + $PSBoundParameters[$_] }) -join ','))) }
    function Show-Error { param($Err, $Action) [void]$script:wLog.Add('ERR:' + $Err) }
    $script:PendingWrites = New-Object 'System.Collections.Generic.List[hashtable]'
    $script:Job = $null; $script:BgPending = $null
    Invoke-StateWrite @{ Kind = 'favorite'; Id = 'glow-azure'; On = $true }
    Invoke-StateWrite @{ Kind = 'override'; Key = 'discord'; Icon = 'skip' }
    $idleLog = @($script:wLog)
    $script:wLog.Clear()
    $script:Job = @{ Fake = 1 }
    Invoke-StateWrite @{ Kind = 'override'; Key = 'discord'; Tile = 'restore' }
    Invoke-StateWrite @{ Kind = 'override'; Key = 'auto:foo'; Source = '' }
    Invoke-StateWrite @{ Kind = 'favorite'; Id = 'neon-toxic'; On = $false }
    $duringBusy = @($script:wLog).Count; $queued = $script:PendingWrites.Count
    $script:Job = $null
    Flush-StateWrites
    Check '3.0 GUI state writes: idle -> Set-Favorite / Set-AppOverride at once (only the given mode is passed); busy -> queued in order and flushed after the job (Apply reads the overrides from state.json, so the order matters); an empty Source (default style) is passed through' (($idleLog -join ';') -eq 'fav:glow-azure=True;ov:discord:Icon=skip' -and $duringBusy -eq 0 -and $queued -eq 3 -and (@($script:wLog) -join ';') -eq 'ov:discord:Tile=restore;ov:auto:foo:Source=;fav:neon-toxic=False' -and $script:PendingWrites.Count -eq 0)
    Remove-Item function:Set-Favorite, function:Set-AppOverride, function:Show-Error -ErrorAction SilentlyContinue

    # ---- static: XAML <-> PlanRow bindings, structure, requirements ----
    $xBind = @([regex]::Matches($xamlTxt3, '\{Binding\s+([A-Za-z]\w*)(?!\w*\s*=)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $rowProps = @([GlyphixGui.PlanRow].GetProperties() | ForEach-Object { $_.Name })
    $badBind = @($xBind | Where-Object { $rowProps -notcontains $_ })
    Check "3.0 GUI XAML: every {Binding X} of the plan row template is a property of GlyphixGui.PlanRow ($($xBind.Count) bindings: $($xBind -join ', '))" ($badBind.Count -eq 0 -and $xBind.Count -ge 10)
    if ($badBind.Count -gt 0) { "      unknown: " + ($badBind -join ', ') }
    $resKeys = @([regex]::Matches($xamlTxt3, 'x:Key="(\w+)"') | ForEach-Object { $_.Groups[1].Value })
    $badRes = @([regex]::Matches($xamlTxt3, '\{StaticResource (\w+)\}') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $resKeys -notcontains $_ } | Select-Object -Unique)
    $badRes += @([regex]::Matches($gxTxt3, "Get-Res '(\w+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $resKeys -notcontains $_ } | Select-Object -Unique)
    Check '3.0 GUI XAML: every StaticResource / Get-Res key exists (resources defined before they are used inside the dictionary)' ($badRes.Count -eq 0)
    $resEnd = $xamlTxt3.IndexOf('</Window.Resources>')
    $fwd = @([regex]::Matches($xamlTxt3.Substring(0, $resEnd), '\{StaticResource (\w+)\}') | Where-Object { $xamlTxt3.IndexOf('x:Key="' + $_.Groups[1].Value + '"') -gt $_.Index })
    Check '3.0 GUI XAML: no StaticResource forward references inside Window.Resources (WPF would fail to load the window)' ($fwd.Count -eq 0)
    Check '3.0 GUI plan list: virtualized ListBox (VirtualizingStackPanel.IsVirtualizing + Recycling + CanContentScroll), row template with before -> after images, chips, Icon / Tile / Style buttons tagged icon | tile | style, checkbox tagged chk; clicks caught by one ButtonBase.Click handler on the list' ($xamlTxt3 -match '(?s)<ListBox x:Name="PlanList".*?VirtualizingStackPanel\.IsVirtualizing="True".*?VirtualizationMode="Recycling"' -and $xamlTxt3 -match 'x:Key="PlanRowTemplate"' -and $xamlTxt3 -match 'Source="\{Binding BeforeImage\}"' -and $xamlTxt3 -match 'Source="\{Binding AfterImage\}"' -and $xamlTxt3 -match 'ItemsSource="\{Binding Chips\}"' -and $xamlTxt3 -match 'Tag="icon"' -and $xamlTxt3 -match 'Tag="tile"' -and $xamlTxt3 -match 'Tag="style"' -and $xamlTxt3 -match 'Tag="chk"' -and $gxTxt3 -match '\$script:ui\.PlanList\.AddHandler\(\[System\.Windows\.Controls\.Primitives\.ButtonBase\]::ClickEvent' -and $gxTxt3 -match 'ObservableCollection\[GlyphixGui\.PlanRow\]' -and $gxTxt3 -match "'chk' \{ Update-PlanSel \}" -and $gxTxt3 -match "'style' \{ Show-StyleMenu")
    Check '3.0 GUI plan panel: filter chips (RbAll / RbReplace / RbCurrent / RbMissing with counters), app search, «Выбрать все» + «Откатить выбранные» (Undo-Apps -AppKeys), mode and style changes go to Set-AppOverride through the deferred state writes' ($xamlTxt3 -match 'x:Name="RbAll"' -and $xamlTxt3 -match 'x:Name="RbMissing"' -and $xamlTxt3 -match 'x:Name="TxtPlanSearch"' -and $xamlTxt3 -match 'x:Name="BtnUndoSel"' -and $gxTxt3 -match 'Undo-Apps -AppKeys \(\[string\[\]\]\$p\.Keys\)' -and $gxTxt3 -match "UndoSel\s+= 'Откатить выбранные'" -and $gxTxt3 -match "Kind = 'override'" -and $gxTxt3 -match 'Set-AppOverride @a' -and $gxTxt3 -match "ModeApply\s+= 'Ставить'" -and $gxTxt3 -match "ModeSkip\s+= 'Не трогать'" -and $gxTxt3 -match "ModeRestore\s+= 'Вернуть родную'" -and $gxTxt3 -match "Filter_missing = 'Нет в паке · \{0\}'")
    Check '3.0 GUI sections: vertical ScrollViewer with a StackPanel of sections built one per timer tick (BuildTimer), each section = big title + subtitle + a horizontal ScrollViewer row of 288x250 cards; ‹ › buttons appear only on overflow (ScrollChanged); the wheel over a row scrolls it horizontally and passes the rest to the list' ($xamlTxt3 -match 'x:Name="ScrSections"' -and $xamlTxt3 -match 'x:Name="SectionsHost"' -and $gxTxt3 -match '(?s)function Step-Build.*?Dequeue.*?New-SectionView' -and $gxTxt3 -match '\$script:BuildTimer = New-Object System\.Windows\.Threading\.DispatcherTimer' -and $gxTxt3 -match "HorizontalScrollBarVisibility = 'Hidden'" -and $gxTxt3 -match '\$card\.Width = 288' -and $gxTxt3 -match '\$card\.Height = 250' -and $gxTxt3 -match "Content = '‹'" -and $gxTxt3 -match "Content = '›'" -and $gxTxt3 -match 'Add_ScrollChanged' -and $gxTxt3 -match 'Add_PreviewMouseWheel\(\$script:OnRowWheel\)' -and $gxTxt3 -match '(?s)OnRowWheel = \{.*?ScrollToHorizontalOffset.*?ScrollToVerticalOffset' -and $gxTxt3 -match 'FontSize|New-Text \(\[string\]\$M\.Title\) 28')
    Check '3.0 GUI cards: star toggle on every card (Set-Favorite through the state writes), multi-select checkbox, Apply / Download buttons, status pill with the base-pack tooltip; thumbnails are queued and set through Set-ImageSource by a timer' ($gxTxt3 -match 'function Toggle-Favorite' -and $gxTxt3 -match "Kind = 'favorite'" -and $gxTxt3 -match '\$star\.Add_MouseLeftButtonUp' -and $gxTxt3 -match '\$pill\.ToolTip = \$tip' -and $gxTxt3 -match 'Get-CardStateTip' -and $gxTxt3 -match '\$script:ThumbQueue\.Enqueue\(@\{ Image = \$img' -and $gxTxt3 -match '\$script:ThumbTimer = New-Object System\.Windows\.Threading\.DispatcherTimer' -and $gxTxt3 -match 'Invoke-Apply \(\[string\]\$s\.Tag\)' -and $gxTxt3 -match 'Invoke-Download \(\[string\]\$s\.Tag\)' -and $gxTxt3 -match 'Set-VariantChecked')
    Check '3.0 GUI apply: Apply-Plan (with the app overrides from state.json) in a background job, render / download / apply progress from the log lines goes to the status bar and the progress bar (Set-Progress), the elevated path still uses Invoke-ElevatedCli' ($gxTxt3 -match '(?s)function Invoke-Apply.*?Apply-Plan -VariantId \(\[string\]\$p\.Id\) -Options \$o' -and $gxTxt3 -match 'Invoke-ElevatedCli -CliArgs' -and $gxTxt3 -match 'ConvertFrom-ProgressLine \$line' -and $gxTxt3 -match 'function Set-Progress' -and $xamlTxt3 -match 'x:Name="TxtPct"' -and $xamlTxt3 -match 'x:Name="PrgBusy"')
    Check '3.0 GUI header: by F1KS + Telegram @Im_Flawless link (https://t.me/Im_Flawless) + Discord f1ks_ (click copies the nick and shows «Скопировано»); no VK anywhere' ($xamlTxt3 -match 'by F1KS' -and $xamlTxt3 -match 'NavigateUri="https://t\.me/Im_Flawless"' -and $xamlTxt3 -match 'x:Name="LnkDiscord"' -and $xamlTxt3 -match 'x:Name="RunDiscord" Text="f1ks_"' -and $gxTxt3 -match "DiscordNick = 'f1ks_'" -and $gxTxt3 -match '(?s)LnkDiscord\.Add_Click.*?Copy-ToClipboard \$script:DiscordNick.*?DiscordCopied' -and $gxTxt3 -match "DiscordCopied = 'Скопировано'" -and $xamlTxt3 -notmatch '(?i)vk\.com|\bVK\b|вконтакте' -and $gxTxt3 -notmatch '(?i)vk\.com|вконтакте')
    Check '3.0 GUI «…» menu: «Скопировать отчёт» (version, Windows build, Start11, last 200 log lines to the clipboard) next to «Очистить кэш» and «Удалить приложение»' ($xamlTxt3 -match 'x:Name="BtnReport"' -and $xamlTxt3 -match 'x:Name="BtnClearCache"' -and $xamlTxt3 -match 'x:Name="BtnUninstall"' -and $gxTxt3 -match "Report\s+= 'Скопировать отчёт'" -and $gxTxt3 -match 'Get-LogTail \$script:SI_LogFile 200' -and $gxTxt3 -match 'Format-BugReport -Version \(Get-AppVersion\) -WindowsBuild \(Get-WindowsBuildText\) -Start11 \$script:HasStart11')
    Check '3.0 GUI kept: bottom checkbox row (restart explorer, common shortcuts, Start11 tiles, tiles without caption, auto icons), log panel, update-apps button, silent refresh, self-update, cache clearing, multi-select download bar; the old per-shortcut list (New-MatchRow / Fill-Matches / Get-MatchGroups / auto chips) is gone' ($xamlTxt3 -match 'x:Name="ChkRestart"' -and $xamlTxt3 -match 'x:Name="ChkAllUsers"' -and $xamlTxt3 -match 'x:Name="ChkTiles"' -and $xamlTxt3 -match 'x:Name="ChkNoName"' -and $xamlTxt3 -match 'x:Name="ChkAuto"' -and $xamlTxt3 -match 'x:Name="LogPanel"' -and $gxTxt3 -match 'function Invoke-AppUpdate' -and $gxTxt3 -match 'function Start-SilentRefresh' -and $gxTxt3 -match 'Clear-PackCache' -and $gxTxt3 -match 'function Invoke-DownloadSelected' -and $gxTxt3 -notmatch 'New-MatchRow|Fill-Matches|Get-MatchGroups|New-AutoRow|New-AutoChip|Set-AutoRowsMode')
    Check '3.0 GUI never touches the UI from a background thread: engine calls run through Start-Bg / Start-EngineJob (runspaces) and results come back via DispatcherTimer ticks; no Dispatcher.Invoke from jobs, no GetNewClosure (script functions are invisible to closures)' ($gxTxt3 -notmatch 'GetNewClosure' -and $gxTxt3 -notmatch 'Dispatcher\.(Begin)?Invoke' -and $gxTxt3 -match 'Start-Bg -Title \$script:T\.Scanning' -and ([regex]::Matches($gxTxt3, 'Add_Tick')).Count -ge 10 -and $gxTxt3 -match 'Start-RowThumbs' -and $gxTxt3 -match 'Start-Warmup')
    $gParse = $null; $gErr3 = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $gxDir 'Glyphix.ps1'), [ref]$gParse, [ref]$gErr3)
    $gCmds = $gAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    $gDefined = @{}; $eTok = $null; $eErr = $null; $eAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $gxDir 'Engine.ps1'), [ref]$eTok, [ref]$eErr); foreach ($f in $eAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $gDefined[$f.Name] = $true }; foreach ($f in $gAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $gDefined[$f.Name] = $true }
    $gUndef = @($gCmds | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Select-Object -Unique | Where-Object { -not $gDefined.ContainsKey($_) -and -not (Get-Command $_ -ErrorAction SilentlyContinue) })
    Check '3.0 GUI: Glyphix.ps1 parses (0 errors) and every command it calls is defined in Glyphix.ps1, Engine.ps1 or PowerShell (no call to a renamed / removed function)' ($gErr3.Count -eq 0 -and $gUndef.Count -eq 0)
    if ($gUndef.Count -gt 0) { '      undefined: ' + ($gUndef -join ', ') }
} catch { Check "3.0 GUI glue section crashed: $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)" $false }

# --- Glyphix 3.0: colour variants, catalog, per-app plan, modes, partial undo, favorites, pinned Start11 tiles (separate file, shares Check / $fail / $tmp) ---
. (Join-Path $PSScriptRoot 'test_variants.ps1')

"`nFAILED: $fail"
Remove-Item -LiteralPath $tmp -Recurse -Force
exit $fail
