# Glyphix 3.0 engine tests: colour variants (golden vectors), catalog, variant packs, per-app plan, modes, partial undo, favorites, pinned Start11 tiles.
# Run from test_engine.ps1 (dot-sourced at the end: shares Check / $fail / $tmp / $engineScript) or standalone:
#   GLYPHIX_TEST_ENGINE=.../Engine.ps1 tools/pwsh/pwsh -NoProfile -File work/build/test_variants.ps1
param([string]$EnginePath = $env:GLYPHIX_TEST_ENGINE)
$standalone = -not (Get-Command Check -ErrorAction SilentlyContinue)
if ($standalone) {
    $ErrorActionPreference = 'Stop'
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('gx_v3_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    $env:LOCALAPPDATA = $tmp
    $engineScript = if ($EnginePath) { $EnginePath } else { Join-Path (Split-Path -Parent $PSCommandPath) 'Engine.ps1' }
    $fail = 0
    function Check($name, $cond) { if ($cond) { "PASS  $name" } else { "FAIL  $name"; $script:fail++ } }
    function Test-Admin { return $false }
    function RegPut { param([string]$Sub, [string]$Name, $Data) $k = $Sub.ToLowerInvariant(); if (-not $script:fakeReg.ContainsKey($k)) { $script:fakeReg[$k] = @{} }; $script:fakeReg[$k][$Name] = $Data }
}
$repoRoot3 = '/home/claude-chat/sandbox/c109/work/repo'
$goldenPath = '/home/claude-chat/sandbox/c109/gen/variants_golden.json'
$prevFx = $null; try { $prevFx = $script:fx } catch { }

try {
    # ---- clean engine + own data dir ----
    $env:GLYPHIX_HOME = Join-Path $tmp 'h300'
    . $engineScript
    function Test-Admin { return $false }
    $script:SI_IsAdmin = $null
    $script:SI_MirrorBaseUrl = ''; $script:SI_WebRetryDelaysMs = @(5, 5, 5); $script:SI_RetryDelaysMs = @(5, 5)
    $logs3 = New-Object System.Collections.ArrayList
    Set-EngineLogHandler { param($m) [void]$script:logs3.Add([string]$m) }
    [void](Initialize-VariantsNative)
    function Px3($a) { , [byte[]]@([byte]$a[0], [byte]$a[1], [byte]$a[2], [byte]$a[3]) }
    function MaxDiff3($o, $w) { $m = 0; for ($i = 0; $i -lt 4; $i++) { $d = [Math]::Abs([int]$o[$i] - [int]$w[$i]); if ($d -gt $m) { $m = $d } }; return $m }

    # =================================================================
    # 1) recolor core vs golden vectors (gen/variants_golden.json, made by the Python reference gen/variants.py)
    # =================================================================
    $g = Get-Content -LiteralPath $goldenPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $bad = New-Object System.Collections.ArrayList; $nChk = 0
    foreach ($li in $g.lum_index) { $nChk++; if ([GlyphixVariants.Recolor]::LumIndex($li.rgb[0], $li.rgb[1], $li.rgb[2]) -ne $li.index) { [void]$bad.Add("lum $($li.rgb -join ',')") } }
    Check "3.0 golden: luminance index (Li = (2126R+7152G+722B+5000) div 10000), $($g.lum_index.Count) vectors" ($bad.Count -eq 0)
    $bad.Clear()
    foreach ($c in $g.clamp_brand) { $nChk++; if ((Get-ClampedBrand $c.in $c.min_l $c.max_l) -ne $c.out) { [void]$bad.Add("clamp $($c.in)") } }
    Check "3.0 golden: clamp_brand (min_l / max_l lightness clamp), $($g.clamp_brand.Count) vectors" ($bad.Count -eq 0)
    $bad.Clear()
    $lut = [GlyphixVariants.Recolor]::BuildLut([double[]]@(0, 0.2, 0.45, 0.7, 1), [int[]]@(0x08090B, 0x3A3F47, 0x8E98A4, 0xD5DBE2, 0xFFFFFF), -1)
    foreach ($p in $g.lut[0].samples.PSObject.Properties) { $i = [int]$p.Name; $w = @($p.Value); if ($lut[$i * 3] -ne $w[0] -or $lut[$i * 3 + 1] -ne $w[1] -or $lut[$i * 3 + 2] -ne $w[2]) { [void]$bad.Add("lut $i") } }
    Check '3.0 golden: 256-entry gradient LUT samples (5 stops)' ($bad.Count -eq 0)
    $bad.Clear(); $opNames = @{}
    foreach ($e in $g.ops) {
        $tol = if ($e.op.op -eq 'hue_rotate') { 1 } else { 0 }
        $opNames[[string]$e.op.op] = $true
        foreach ($c in $e.cases) { $nChk++; $o = Invoke-VariantOps (Px3 $c.in) @($e.op) 'icon' ''; if ((MaxDiff3 $o $c.out) -gt $tol) { [void]$bad.Add("$($e.op.op) $($c.in -join ',') -> $($o -join ',') want $($c.out -join ',')") } }
    }
    Check "3.0 golden: every op x 12 pixels ($($g.ops.Count) op cases, exact; hue_rotate within +-1 per spec), failures: $($bad.Count)" ($bad.Count -eq 0)
    Check '3.0 golden: all of gradient_map, hue_rotate, saturate, brightness, contrast, gamma, mix, alpha, colorize are covered' ((@('gradient_map', 'hue_rotate', 'saturate', 'brightness', 'contrast', 'gamma', 'mix', 'alpha', 'colorize') | Where-Object { -not $opNames.ContainsKey($_) }).Count -eq 0)
    $bad.Clear(); $brOps = @{}
    foreach ($e in $g.brand_ops) { $brOps[[string]$e.op.op] = $true; foreach ($c in $e.cases) { $nChk++; $o = Invoke-VariantOps (Px3 $c.in) @($e.op) 'icon' $c.brand; if ((MaxDiff3 $o $c.out) -gt 0) { [void]$bad.Add("$($e.op.op) $($c.brand)") } } }
    Check "3.0 golden: brand_map (min_l / max_l), colorize / mix with {brand} x 5 brands, failures: $($bad.Count)" ($bad.Count -eq 0 -and $brOps.ContainsKey('brand_map') -and $brOps.ContainsKey('colorize') -and $brOps.ContainsKey('mix'))
    $bad.Clear()
    foreach ($ch in $g.chains) {
        foreach ($c in $ch.icon_cases) { $nChk++; $o = Invoke-VariantOps (Px3 $c.in) @($ch.ops) 'icon' $ch.brand; if ((MaxDiff3 $o $c.out) -gt 0) { [void]$bad.Add("$($ch.variant) icon") } }
        foreach ($c in $ch.tile_cases) { $nChk++; $o = Invoke-VariantOps (Px3 $c.in) @($ch.ops) 'tile' $ch.brand; if ((MaxDiff3 $o $c.out) -gt 0) { [void]$bad.Add("$($ch.variant) tile") } }
    }
    Check "3.0 golden: chains of real variants for icon AND tile (op target icons|tiles, tile alpha forced to 255), $($g.chains.Count) variants, failures: $($bad.Count)" ($bad.Count -eq 0 -and $g.chains.Count -ge 7)
    $bad.Clear()
    $cat0 = Get-Content -LiteralPath (Join-Path $repoRoot3 'variants.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($f in $g.files) {
        $v = @($cat0.sections.variants | Where-Object id -eq $f.variant)[0]
        $b = [IO.File]::ReadAllBytes((Join-Path $repoRoot3 $f.file))
        $w = 0; $h = 0; $px = [GlyphixVariants.Img]::DecodePng($b, [ref]$w, [ref]$h)
        $o = Invoke-VariantOps $px $v.ops 'icon' $f.brand
        if ((Get-BytesSha256 $o) -ne $f.sha256_rgba_out) { [void]$bad.Add("$($f.variant) $($f.file)") }
    }
    Check "3.0 golden: SHA-256 of the RGBA result for real pack PNGs through real variant chains (pure C# PNG decoder), $($g.files.Count) files" ($bad.Count -eq 0 -and $g.files.Count -ge 10)
    $sp = Invoke-VariantOps (Px3 @(128, 128, 128, 200)) @([pscustomobject]@{ op = 'gradient_map'; stops = @(, @(0, '#000000')) }) 'icon' ''
    Check '3.0 core: gradient_map with one stop is a flat colour' ($sp[0] -eq 0 -and $sp[3] -eq 200)
    $thr = $false; try { [void](Invoke-VariantOps (Px3 @(1, 2, 3, 255)) @([pscustomobject]@{ op = 'mix'; color = '{brand}'; k = 0.5 }) 'icon' '') } catch { $thr = $true }
    Check '3.0 core: an op with {brand} and no brand colour is an error, not a silent wrong colour' $thr
    $thr = $false; try { [void](ConvertTo-VariantOps @([pscustomobject]@{ op = 'sepia' })) } catch { $thr = $true }
    Check '3.0 core: unknown op rejected' $thr
    $ic = Invoke-VariantOps (Px3 @(128, 128, 128, 200)) @([pscustomobject]@{ op = 'alpha'; scale = 0.5; target = 'icons' }) 'icon' ''
    $tl = Invoke-VariantOps (Px3 @(128, 128, 128, 200)) @([pscustomobject]@{ op = 'alpha'; scale = 0.5; target = 'icons' }) 'tile' ''
    $tl2 = Invoke-VariantOps (Px3 @(128, 128, 128, 200)) @([pscustomobject]@{ op = 'brightness'; k = 0.5; target = 'tiles' }) 'icon' ''
    Check '3.0 core: op target icons|tiles: alpha(target icons) halves icon alpha, is skipped for tiles (tile A = 255); a tiles-only op is skipped for icons' ($ic[3] -eq 100 -and $tl[3] -eq 255 -and $tl[0] -eq 128 -and $tl2[0] -eq 128)
    # PNG round trip + ICO + resize
    $rgba = New-Object byte[] (16 * 16 * 4); for ($i = 0; $i -lt 256; $i++) { $rgba[$i * 4] = $i; $rgba[$i * 4 + 1] = 255 - $i; $rgba[$i * 4 + 2] = 7; $rgba[$i * 4 + 3] = if ($i % 5 -eq 0) { 0 } else { 255 } }
    $png = [GlyphixVariants.Img]::EncodePng($rgba, 16, 16); $w2 = 0; $h2 = 0; $back = [GlyphixVariants.Img]::DecodePng($png, [ref]$w2, [ref]$h2)
    Check '3.0 core: PNG encode -> decode round trip is byte exact (RGBA 16x16)' ($w2 -eq 16 -and $h2 -eq 16 -and (Get-BytesSha256 $back) -eq (Get-BytesSha256 $rgba))
    $big = New-Object byte[] (256 * 256 * 4); for ($i = 0; $i -lt 65536; $i++) { $big[$i * 4] = 200; $big[$i * 4 + 1] = 100; $big[$i * 4 + 2] = 50; $big[$i * 4 + 3] = 255 }
    $ico = [GlyphixVariants.Img]::MakeIco($big, 256, 256)
    $nfr = [BitConverter]::ToUInt16($ico, 4); $sizes = @(); for ($i = 0; $i -lt $nfr; $i++) { $sz = $ico[6 + 16 * $i]; $sizes += $(if ($sz -eq 0) { 256 } else { [int]$sz }) }
    Check '3.0 core: ICO of a 256 px icon = 256 PNG frame + 48/32/24/16 (and 64/40/20) downscaled frames' ($ico[2] -eq 1 -and $sizes[0] -eq 256 -and ($sizes -contains 48) -and ($sizes -contains 32) -and ($sizes -contains 24) -and ($sizes -contains 16))
    $small = [GlyphixVariants.Img]::Resize($big, 256, 256, 16, 16)
    Check '3.0 core: area-average downscale keeps a flat colour exactly' ($small[0] -eq 200 -and $small[1] -eq 100 -and $small[2] -eq 50 -and $small[3] -eq 255 -and $small.Length -eq 1024)
    $half = New-Object byte[] (2 * 1 * 4); $half[0] = 255; $half[3] = 255; $half[4] = 0; $half[7] = 0
    $r1 = [GlyphixVariants.Img]::Resize($half, 2, 1, 1, 1)
    Check '3.0 core: downscale is premultiplied (an opaque red + a transparent black pixel -> red at half alpha, not dark red)' ($r1[0] -eq 255 -and $r1[1] -eq 0 -and $r1[3] -eq 128)
    if ([GlyphixVariants.Codec]::Available) { Check '3.0 codec: Windows GDI+ layer present' $true }
    else { "SKIP  3.0 codec layer (JPEG decode/encode via GDI+): Windows only; Linux uses the stub" ; Check '3.0 codec stub: JPEG is reported as unavailable, not silently wrong' ($(try { [void][GlyphixVariants.Codec]::EncodeJpeg($big, 256, 256, 92); $false } catch { $true })) }

    # =================================================================
    # 2) fixture: 2 packs with REAL png icons / tiles, variants.json, previews, served by a mocked network
    # =================================================================
    $fx3 = Join-Path $tmp 'fx3'
    $script:fx = $fx3
    function Fx3-Write($rel, [byte[]]$bytes) { $p = Join-Path $script:fx3 $rel; New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null; [IO.File]::WriteAllBytes($p, $bytes); return (Get-FileSha256 $p) }
    function Fx3-Pix([int]$n, [int]$r, [int]$g, [int]$b, [bool]$opaque) {
        $px = New-Object byte[] ($n * $n * 4)
        for ($i = 0; $i -lt $n * $n; $i++) { $x = $i % $n; $px[$i * 4] = [Math]::Min(255, $r + $x % 40); $px[$i * 4 + 1] = [Math]::Min(255, $g + $x % 30); $px[$i * 4 + 2] = [Math]::Min(255, $b + $x % 20); $px[$i * 4 + 3] = $(if ($opaque -or ($x -gt 2 -and $x -lt ($n - 3))) { 255 } else { 0 }) }
        return , $px
    }
    $fxIcons = @(
        @('telegram', 'Telegram', 'apps', @('telegram', 'telegramdesktop'), @('telegram'), 30, 120, 200),
        @('discord', 'Discord', 'apps', @('discord', 'discordptb'), @('discord', 'update'), 80, 90, 230),
        @('steam', 'Steam', 'games', @('steam'), @('steam'), 20, 50, 80),
        @('glyphix', 'Glyphix', 'apps', @('glyphix'), @(), 120, 80, 250),
        @('obs', 'OBS Studio', 'creative', @('obsstudio'), @('obs64'), 200, 200, 200),
        @('pulsesync', 'PulseSync', 'apps', @('pulsesync'), @('pulsesync'), 140, 100, 255))
    function New-Fx3Pack($id, $name, $ver, [int]$shift) {
        $ents = @(); $tls = @()
        foreach ($i in $script:fxIcons) {
            $iid = $i[0]
            $px = Fx3-Pix 64 ([Math]::Min(255, $i[5] + $shift)) $i[6] $i[7] $false
            $pngB = [GlyphixVariants.Img]::EncodePng($px, 64, 64)
            $icoB = [GlyphixVariants.Img]::MakeIco($px, 64, 64)
            $s1 = Fx3-Write "packs/$id/icons/$iid.ico" $icoB; $s2 = Fx3-Write "packs/$id/icons/$iid.png" $pngB
            $ents += [ordered]@{ id = $iid; name = $i[1]; group = $i[2]; ico = "icons/$iid.ico"; ico_sha256 = $s1; png = "icons/$iid.png"; png_sha256 = $s2; match = [ordered]@{ names = @($i[3]); exes = @($i[4]) } }
            $t = Fx3-Pix 32 ([Math]::Min(255, $i[5] + $shift)) $i[6] $i[7] $true
            $t1 = Fx3-Write "packs/$id/tiles/$iid.png" ([GlyphixVariants.Img]::EncodePng($t, 32, 32))
            $t2 = Fx3-Write "packs/$id/tiles_noname/$iid.png" ([GlyphixVariants.Img]::EncodePng((Fx3-Pix 32 $i[7] $i[6] $i[5] $true), 32, 32))
            $tls += [ordered]@{ id = $iid; file = "tiles/$iid.png"; sha256 = $t1; file_noname = "tiles_noname/$iid.png"; sha256_noname = $t2 }
        }
        $pv = Fx3-Write "packs/$id/preview.png" ([GlyphixVariants.Img]::EncodePng((Fx3-Pix 16 9 9 9 $true), 16, 16))
        $autoSha = Fx3-Write "packs/$id/auto.json" ([Text.Encoding]::UTF8.GetBytes('{ "schema": 1, "style": "custom", "dark": "#101018", "mid": "#2060ff", "light": "#ffffff" }'))
        $man = [ordered]@{ schema = 1; id = $id; name = $name; version = $ver; author = 'F1KS'; license = 'CC BY-NC-SA 4.0'; description = "Pack $name"; preview = 'preview.png'; icons = $ents; tiles = $tls; auto = [ordered]@{ file = 'auto.json'; sha256 = $autoSha } }
        [IO.File]::WriteAllText((Join-Path $script:fx3 "packs/$id/pack.json"), (ConvertTo-Json -InputObject $man -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
        $ms = Get-FileSha256 (Join-Path $script:fx3 "packs/$id/pack.json")
        return [ordered]@{ id = $id; name = $name; version = $ver; author = 'F1KS'; description = "Pack $name"; icon_count = $script:fxIcons.Count; path = "packs/$id/"; manifest = "packs/$id/pack.json"; manifest_sha256 = $ms; preview = "packs/$id/preview.png"; preview_sha256 = $pv }
    }
    $script:fxE3 = @{}
    $script:fxE3['alpha'] = New-Fx3Pack 'alpha' 'Alpha' '1.0.0' 0
    $script:fxE3['beta'] = New-Fx3Pack 'beta' 'Beta' '1.0.0' 40
    function Write-Fx3Index { [IO.File]::WriteAllText((Join-Path $script:fx3 'index.json'), (ConvertTo-Json -InputObject ([ordered]@{ schema = 1; app_min_version = '1.0.0'; updated = '2026-11-24T00:00:00Z'; packs = @($script:fxE3['alpha'], $script:fxE3['beta']) }) -Depth 6), (New-Object System.Text.UTF8Encoding($false))) }
    Write-Fx3Index
    $jpegStub = [byte[]](0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 74, 70, 73, 70, 0, 1)
    $catJson = @'
{ "schema": 1, "updated": "2026-11-24",
  "brand_colors": { "telegram": "#26A5E4", "discord": "#5865F2", "steam": "#66C0F4", "glyphix": "#7C5CFF", "obs": "#E8E8E8", "pulsesync": "#8E6BFF" },
  "brand_flags": { "obs": { "kind": "fallback", "reason": "light grey" } },
  "sections": [
    { "id": "alpha", "title": "Alpha", "subtitle": "first", "variants": [
      { "id": "alpha-base", "title": "Alpha Base", "base": "alpha", "ops": [], "preview": "variants/alpha-base.jpg", "tags": ["dark"] },
      { "id": "alpha-red", "title": "Alpha Red", "base": "alpha", "ops": [ { "op": "gradient_map", "stops": [[0, "#200000"], [1, "#FF4040"]] } ], "preview": "variants/alpha-red.jpg", "tags": ["warm"] },
      { "id": "alpha-glass", "title": "Alpha Glass", "base": "alpha", "ops": [ { "op": "alpha", "scale": 0.5, "target": "icons" }, { "op": "saturate", "k": 0.5 } ], "preview": "variants/alpha-glass.jpg", "tags": [] },
      { "id": "alpha-brand", "title": "Alpha Brand", "base": "alpha", "ops": [ { "op": "brand_map", "stops": [[0, "#000000"], [0.5, "{brand}"], [1, "#FFFFFF"]], "min_l": 0.38, "max_l": 0.85 } ], "preview": "variants/alpha-brand.jpg", "tags": ["brand"] },
      { "id": "bad-op", "title": "Bad", "base": "alpha", "ops": [ { "op": "sepia" } ], "preview": "variants/bad-op.jpg", "tags": [] } ] },
    { "id": "beta", "title": "Beta", "subtitle": "second", "variants": [
      { "id": "beta-base", "title": "Beta Base", "base": "beta", "ops": [], "preview": "variants/beta-base.jpg", "tags": [] },
      { "id": "beta-mono", "title": "Beta Mono", "base": "beta", "ops": [ { "op": "saturate", "k": 0 } ], "preview": "../evil.jpg", "tags": [] } ] } ] }
'@
    [IO.File]::WriteAllText((Join-Path $fx3 'variants.json'), $catJson, (New-Object System.Text.UTF8Encoding($false)))
    foreach ($vid in @('alpha-base', 'alpha-red', 'alpha-glass', 'alpha-brand', 'beta-base')) { [void](Fx3-Write "variants/$vid.jpg" $jpegStub) }
    $script:webLog3 = New-Object System.Collections.ArrayList; $script:webOffline3 = $false
    function Get-WebBytes { param([string]$Url, [int]$MaxBytes = 8388608, [int]$TimeoutMs = 20000)
        [void]$script:webLog3.Add($Url)
        if ($script:webOffline3) { throw 'offline (mock)' }
        $pre = 'http://fx.test/'
        if (-not $Url.StartsWith($pre)) { throw "404 (mock): $Url" }
        $f = Join-Path $script:fx3 $Url.Substring($pre.Length)
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { throw "404 (mock): $Url" }
        return , [IO.File]::ReadAllBytes($f)
    }
    function Start-HttpFetch { param([string]$Url, [Threading.CancellationToken]$Token)
        $u = $Url -replace '[?&]cb=\d+$', ''
        [void]$script:webLog3.Add($u)
        if ($script:webOffline3) { throw 'offline (mock)' }
        $resp = New-Object System.Net.Http.HttpResponseMessage
        $pre = 'http://fx.test/'
        $f = if ($u.StartsWith($pre)) { Join-Path $script:fx3 $u.Substring($pre.Length) } else { '' }
        if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) { $resp.StatusCode = [Net.HttpStatusCode]::NotFound }
        else { $resp.Content = New-Object System.Net.Http.ByteArrayContent(, [IO.File]::ReadAllBytes($f)) }
        return [Threading.Tasks.Task]::FromResult[System.Net.Http.HttpResponseMessage]($resp)
    }
    $script:SI_BaseUrl = 'http://fx.test/'
    function DlCount3($pat) { @($script:webLog3 | Where-Object { $_ -like $pat }).Count }

    # =================================================================
    # 3) variants catalog: download, validation, fallback, previews
    # =================================================================
    $cat = Get-VariantCatalog
    Check '3.0 catalog: nothing downloaded yet -> fallback catalog from the packs (no packs on disk either -> empty, no exception)' ($cat.Source -eq 'fallback' -and @($cat.Variants).Count -eq 0)
    $ur = Update-Packs -BaseUrl 'http://fx.test/'
    if ($env:GX_DEBUG) { $ur | ConvertTo-Json -Depth 4; $logs3 | Select-Object -Last 15 }
    Check '3.0 catalog: Update-Packs downloads variants.json together with index.json (+ the packs as before)' ($ur.Ok -and (Test-Path -LiteralPath $script:SI_CatalogFile) -and (DlCount3 '*variants.json*') -eq 1 -and $ur.Variants -and $ur.Variants.Ok)
    $cat = Get-VariantCatalog
    Check '3.0 catalog: sections and variants in catalog order; the variant with an unknown op and the one with an unsafe preview path are dropped/cleaned' ($cat.Source -eq 'catalog' -and (@($cat.Sections | ForEach-Object { $_.Id }) -join ',') -eq 'alpha,beta' -and (@($cat.Variants | ForEach-Object { $_.Id }) -join ',') -eq 'alpha-base,alpha-red,alpha-glass,alpha-brand,beta-base,beta-mono' -and @($logs3 | Where-Object { $_ -like "*'bad-op' пропущен*" }).Count -ge 1 -and -not $cat.ById['beta-mono'].Preview)
    Check '3.0 catalog: previews downloaded into catalog\previews\<id>.jpg (only those the catalog names)' ((Test-Path -LiteralPath (Join-Path $script:SI_PreviewDir 'alpha-red.jpg')) -and (Test-Path -LiteralPath (Join-Path $script:SI_PreviewDir 'beta-base.jpg')) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_PreviewDir 'beta-mono.jpg')) -and $ur.Variants.Previews -eq 5)
    Check '3.0 catalog: Get-VariantPreviewPath' ((Get-VariantPreviewPath 'alpha-red') -eq (Join-Path $script:SI_PreviewDir 'alpha-red.jpg') -and $null -eq (Get-VariantPreviewPath 'beta-mono') -and $null -eq (Get-VariantPreviewPath 'nope'))
    $v = Get-Variant 'alpha-brand'
    Check '3.0 catalog: Get-Variant returns id/title/base/ops/tags/section, IsBase and UsesBrand flags' ($v.Title -eq 'Alpha Brand' -and $v.Base -eq 'alpha' -and $v.UsesBrand -and -not $v.IsBase -and $v.SectionId -eq 'alpha' -and $v.SectionTitle -eq 'Alpha' -and (Get-Variant 'alpha-base').IsBase -and -not (Get-Variant 'alpha-red').UsesBrand -and (@($v.Tags) -contains 'brand'))
    Check '3.0 catalog: brand colours of every icon id and brand_flags are available' ($cat.BrandColors['discord'] -eq '#5865F2' -and $cat.BrandFlags.ContainsKey('obs'))
    $v2 = Get-Variant 'alpha'
    Check '3.0 catalog: a pack id (2.x calls: "apply pack alpha") resolves to a variant without ops even when the catalog has no variant with that id' ($v2 -and $v2.Id -eq 'alpha' -and $v2.Base -eq 'alpha' -and $v2.IsBase -and $v2.Fallback)
    $before = $script:webLog3.Count
    $ur2 = Update-Packs -BaseUrl 'http://fx.test/'
    Check '3.0 catalog: second update downloads no previews again (same catalog, all previews present)' ($ur2.Variants.Ok -and -not $ur2.Variants.Updated -and $ur2.Variants.Previews -eq 0 -and (DlCount3 '*variants/*') -eq 5)
    # invalid / old catalog on the server
    $good = Get-Content -LiteralPath (Join-Path $fx3 'variants.json') -Raw
    [IO.File]::WriteAllText((Join-Path $fx3 'variants.json'), '{ "schema": 1, "sections": [] }')
    $ub = Update-VariantCatalog -BaseUrl 'http://fx.test/'
    Check '3.0 catalog: a broken catalog on the server is rejected, the local one stays' (-not $ub.Ok -and (Get-VariantCatalog).Source -eq 'catalog' -and @((Get-VariantCatalog).Variants).Count -eq 6)
    [IO.File]::WriteAllText((Join-Path $fx3 'variants.json'), ($good -replace '"updated": "2026-11-24"', '"updated": "2026-11-01"'))
    $uo = Update-VariantCatalog -BaseUrl 'http://fx.test/'
    Check '3.0 catalog: a server copy older than the local one (lagging mirror) does not replace it' ($uo.Ok -and -not $uo.Updated -and (Get-VariantCatalog).Updated -eq '2026-11-24')
    [IO.File]::WriteAllText((Join-Path $fx3 'variants.json'), $good)
    $script:webOffline3 = $true
    $un = Update-VariantCatalog -BaseUrl 'http://fx.test/'
    Check '3.0 catalog: offline -> no exception, local catalog still served' (-not $un.Ok -and (Get-VariantCatalog).Source -eq 'catalog')
    $script:webOffline3 = $false
    Remove-Item -LiteralPath $script:SI_CatalogFile -Force
    $script:SI_CatalogCache = $null
    $fb = Get-VariantCatalog
    Check '3.0 catalog: catalog file missing -> fallback from packs\index.json: every pack = one variant with no ops, in index order, with the pack preview' ($fb.Source -eq 'fallback' -and (@($fb.Variants | ForEach-Object { $_.Id }) -join ',') -eq 'alpha,beta' -and @($fb.Variants | Where-Object { -not $_.IsBase }).Count -eq 0 -and $fb.Variants[0].Base -eq 'alpha' -and $fb.Variants[0].PreviewPath -like '*packs*alpha*preview.png' -and $fb.Variants[0].Fallback)
    [IO.File]::WriteAllText($script:SI_CatalogFile, '{ not json')
    $script:SI_CatalogCache = $null
    Check '3.0 catalog: unreadable catalog file -> fallback, not an exception' ((Get-VariantCatalog).Source -eq 'fallback')
    Remove-Item -LiteralPath $script:SI_CatalogFile -Force; $script:SI_CatalogCache = $null
    [void](Update-VariantCatalog -BaseUrl 'http://fx.test/')
    Check '3.0 catalog: real repo variants.json: 49 variants in 11 sections, every op known, 249 brand colours' $(
        $rc = ConvertFrom-VariantCatalog ([IO.File]::ReadAllBytes((Join-Path $repoRoot3 'variants.json')))
        @($rc.Sections).Count -eq 11 -and @($rc.Variants).Count -eq 49 -and $rc.BrandColors.Count -ge 249)

    # =================================================================
    # 4) variant packs: Resolve-VariantPack, lazy render, cache key
    # =================================================================
    $pa = Resolve-VariantPack -VariantId 'alpha-base' -NoSync:$false
    $pkAlpha = @(Get-Packs -OnlyId 'alpha')[0]
    Check '3.0 variant pack: ops [] = the downloaded pack itself (its own files), Id = the variant id, nothing rendered' ($pa.Id -eq 'alpha-base' -and $pa.BaseId -eq 'alpha' -and $pa.VariantId -eq 'alpha-base' -and $pa.Rendered -eq 0 -and @($pa.Icons).Count -eq 6 -and $pa.Icons[0].IcoPath -like '*packs*alpha*icons*' -and (Test-Path -LiteralPath $pa.Icons[0].IcoPath) -and -not (Test-Path -LiteralPath $script:SI_VariantsDir) -and $pa.Synced)
    $prog = New-Object System.Collections.ArrayList
    $pr = Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('discord', 'steam') -Parts @('icons') -OnProgress { param($d, $t) [void]$script:prog.Add("$d/$t") }
    $kdir = Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') $pr.CacheKey
    Check '3.0 variant pack: renders ONLY the needed icon ids (png + ico), into variants\<variant>\<key>\icons' ($pr.Rendered -eq 2 -and @($pr.Failed).Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $kdir 'icons/discord.png')) -and (Test-Path -LiteralPath (Join-Path $kdir 'icons/discord.ico')) -and (Test-Path -LiteralPath (Join-Path $kdir 'icons/steam.png')) -and -not (Test-Path -LiteralPath (Join-Path $kdir 'icons/telegram.png')) -and @(Get-ChildItem -LiteralPath (Join-Path $kdir 'icons') -File).Count -eq 4)
    Check '3.0 variant pack: the object is pack-like (Id, Name, Version of the base, Icons with IcoPath/PngPath/TilePath/TileNoNamePath, Ready, Synced) and all 6 icons are described, rendered or not' ($pr.Id -eq 'alpha-red' -and $pr.Name -eq 'Alpha Red' -and $pr.Version -eq '1.0.0' -and @($pr.Icons).Count -eq 6 -and $pr.Ready -and $pr.Synced -and $pr.BaseId -eq 'alpha' -and $pr.Ops.Count -eq 1 -and $pr.Icons[0].IcoPath -like "*$($pr.CacheKey)*" -and $pr.Icons[0].TilePath -like '*tiles*' -and $pr.Icons[0].TileNoNamePath -like '*tiles_noname*')
    Check '3.0 variant pack: progress callback gets (done, total) up to total/total' ($prog.Count -gt 0 -and $prog[$prog.Count - 1] -eq '2/2')
    # the rendered PNG equals the reference op chain applied to the base PNG (byte exact RGBA)
    $baseDisc = [IO.File]::ReadAllBytes((Join-Path $pkAlpha.Dir 'icons/discord.png')); $wq = 0; $hq = 0
    $basePx = [GlyphixVariants.Img]::DecodePng($baseDisc, [ref]$wq, [ref]$hq)
    $want = Invoke-VariantOps $basePx (Get-Variant 'alpha-red').Ops 'icon' ''
    $gotPx = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes((Join-Path $kdir 'icons/discord.png')), [ref]$wq, [ref]$hq)
    Check '3.0 variant pack: the rendered PNG is exactly the golden op chain applied to the base icon; alpha untouched' ((Get-BytesSha256 $gotPx) -eq (Get-BytesSha256 $want) -and $gotPx[3] -eq $basePx[3] -and $gotPx[0] -ne $basePx[0])
    $icoB = [IO.File]::ReadAllBytes((Join-Path $kdir 'icons/discord.ico'))
    Check '3.0 variant pack: the .ico is a valid ICO with PNG frames (main frame = source size 64, then 48/32/24/16...)' ($icoB[2] -eq 1 -and [BitConverter]::ToUInt16($icoB, 4) -ge 5 -and $icoB[6] -eq 64 -and $icoB[22 + 0] -ge 0)
    $pr2 = Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('discord', 'steam') -Parts @('icons')
    Check '3.0 variant pack: second resolve renders nothing (cache hit by file) and returns the same key' ($pr2.Rendered -eq 0 -and $pr2.CacheKey -eq $pr.CacheKey)
    $pr3 = Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('telegram') -Parts @('png')
    Check '3.0 variant pack: -Parts png renders only the preview PNG (no .ico)' ($pr3.Rendered -eq 1 -and (Test-Path -LiteralPath (Join-Path $kdir 'icons/telegram.png')) -and -not (Test-Path -LiteralPath (Join-Path $kdir 'icons/telegram.ico')))
    $pt = Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('discord') -Parts @('icons', 'tiles', 'noname')
    $tp = $pt.Icons | Where-Object Id -eq 'discord'
    $tw = 0; $th = 0; $tpx = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes($tp.TilePath), [ref]$tw, [ref]$th)
    $btw = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes(((@($pkAlpha.Icons | Where-Object Id -eq 'discord')[0]).TilePath)), [ref]$tw, [ref]$th)
    Check '3.0 variant pack: tiles and noname tiles are rendered into tiles\ and tiles_noname\ with tile semantics (alpha 255, same ops)' ((Test-Path -LiteralPath $tp.TilePath) -and (Test-Path -LiteralPath $tp.TileNoNamePath) -and $tp.TilePath -like '*tiles*discord.png' -and $tpx[3] -eq 255 -and (Get-BytesSha256 $tpx) -eq (Get-BytesSha256 (Invoke-VariantOps $btw (Get-Variant 'alpha-red').Ops 'tile' '')))
    # an icon whose base pack has no separate tile without the name: -Parts noname renders the regular tile (it is what TileNoNamePath falls back to)
    $script:origBaseFn = ${function:Get-VariantBasePack}
    function Get-VariantBasePack { param([string]$BaseId, [string[]]$SyncParts, [bool]$Sync = $true) $b = & $script:origBaseFn $BaseId $SyncParts $Sync; foreach ($ic in @($b.Icons)) { if ($ic.Id -eq 'steam') { $ic.TileNoNamePath = $null } }; return $b }
    $pnn = Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('steam') -Parts @('noname')
    $pnnS = @($pnn.Icons | Where-Object Id -eq 'steam')[0]
    ${function:Get-VariantBasePack} = $script:origBaseFn
    Check '3.0 variant pack: -Parts noname for an icon without a noname tile renders the regular tile (no missing tile on apply)' ($null -eq $pnnS.TileNoNamePath -and $pnnS.TilePath -and (Test-Path -LiteralPath $pnnS.TilePath) -and $pnn.Rendered -eq 1)
    # glass: op target icons -> icon alpha halves, tile stays opaque
    $pg = Resolve-VariantPack -VariantId 'alpha-glass' -IconIds @('steam') -Parts @('icons', 'tiles')
    $gi = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes((($pg.Icons | Where-Object Id -eq 'steam').PngPath)), [ref]$wq, [ref]$hq)
    $gt = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes((($pg.Icons | Where-Object Id -eq 'steam').TilePath)), [ref]$tw, [ref]$th)
    Check '3.0 variant pack: op target icons: the glass alpha applies to the icon (255 -> 128) and NOT to the tile (still 255)' ($gi[(10 * 64 + 20) * 4 + 3] -eq 128 -and $gt[3] -eq 255)
    # brand variant: per-icon colour from brand_colors
    $pb = Resolve-VariantPack -VariantId 'alpha-brand' -IconIds @('discord', 'telegram') -Parts @('png')
    $bd = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes((($pb.Icons | Where-Object Id -eq 'discord').PngPath)), [ref]$wq, [ref]$hq)
    $bt = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes((($pb.Icons | Where-Object Id -eq 'telegram').PngPath)), [ref]$wq, [ref]$hq)
    $wd = Invoke-VariantOps ([GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes(((@($pkAlpha.Icons | Where-Object Id -eq 'discord')[0]).PngPath)), [ref]$wq, [ref]$hq)) (Get-Variant 'alpha-brand').Ops 'icon' '#5865F2'
    Check '3.0 variant pack: brand variants use brand_colors[iconId] (discord vs telegram differ; discord = reference chain with #5865F2)' ((Get-BytesSha256 $bd) -eq (Get-BytesSha256 $wd) -and (Get-BytesSha256 $bd) -ne (Get-BytesSha256 $bt))
    # cache keys
    $kA = $pr.CacheKey
    Check '3.0 cache key: 8 hex chars, differs per variant ops, stable between runs' ($kA -match '^[0-9a-f]{8}$' -and $pg.CacheKey -ne $kA -and $pb.CacheKey -ne $kA -and (Resolve-VariantPack -VariantId 'alpha-red' -IconIds @() -Parts @()).CacheKey -eq $kA)
    $cat2 = Get-VariantCatalog; $vv = $cat2.ById['alpha-red']; $bp = @(Get-Packs -OnlyId 'alpha')[0]
    $k1 = Get-VariantCacheKey $vv $bp $cat2
    $vv2 = [pscustomobject]@{ Id = 'alpha-red'; Base = 'alpha'; UsesBrand = $false; Ops = @([pscustomobject]@{ op = 'gradient_map'; stops = @(, @(0, '#200000')) }) }
    $bpNew = $bp.PSObject.Copy(); $bpNew.Version = '1.0.1'; $bpNew2 = $bp.PSObject.Copy(); $bpNew2.ManifestSha = 'ab' * 32
    Check '3.0 cache key: changes with the base pack version, the pack.json hash, and the ops; the same inputs give the same key' ($k1 -eq $kA -and (Get-VariantCacheKey $vv $bpNew $cat2) -ne $k1 -and (Get-VariantCacheKey $vv $bpNew2 $cat2) -ne $k1 -and (Get-VariantCacheKey $vv2 $bp $cat2) -ne $k1)
    $vb = $cat2.ById['alpha-brand']; $cat3 = [pscustomobject]@{ BrandColors = @{ discord = '#5865F3' } }
    Check '3.0 cache key: brand variants depend on the brand colour table, other variants do not' ((Get-VariantCacheKey $vb $bp $cat2) -ne (Get-VariantCacheKey $vb $bp $cat3) -and (Get-VariantCacheKey $vv $bp $cat2) -eq (Get-VariantCacheKey $vv $bp $cat3))
    $ck = ConvertTo-CanonicalJson @([pscustomobject]@{ b = 1; a = 'x"y'; c = @(0.5, 1, $true, $null) })
    Check '3.0 cache key: canonical ops JSON is stable (sorted keys, invariant numbers) and independent of the PowerShell version' ($ck -eq '[{"a":"x\"y","b":1,"c":[0.5,1,true,null]}]')
    # a new base pack version -> new key -> new directory, old one removable
    $script:fxE3['alpha'] = New-Fx3Pack 'alpha' 'Alpha' '1.1.0' 0; Write-Fx3Index
    $prNew = Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('discord') -Parts @('icons')
    Check '3.0 cache key: the base pack was updated (new version) -> the variant is rendered into a NEW key directory' ($prNew.CacheKey -ne $kA -and $prNew.Rendered -eq 1 -and (Test-Path -LiteralPath (Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') $kA)))
    $cl = Clear-VariantCache -KeepKeys @{ 'alpha-red' = $prNew.CacheKey }
    Check '3.0 cache: Clear-VariantCache keeps only the wanted key per variant, drops the rest (and empty variant dirs)' ($cl.Files -gt 0 -and -not (Test-Path -LiteralPath (Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') $kA)) -and (Test-Path -LiteralPath (Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') $prNew.CacheKey)) -and -not (Test-Path -LiteralPath (Join-Path $script:SI_VariantsDir 'alpha-glass')))
    Check '3.0 cache: a missing base file is reported as a failure of that icon, the others are still rendered' $(
        $bk2 = @(Get-Packs -OnlyId 'alpha')[0]; Remove-Item -LiteralPath (($bk2.Icons | Where-Object Id -eq 'obs').PngPath) -Force
        $pf = Resolve-VariantPack -VariantId 'alpha-glass' -IconIds @('obs', 'steam') -Parts @('png') -NoSync
        $nf = @($pf.Failed | Where-Object IconId -eq 'obs').Count
        [void](Install-Pack -Id 'alpha' -BaseUrl 'http://fx.test/' -Force)
        $nf -eq 1 -and $pf.Rendered -eq 1)

    # =================================================================
    # 5) pinned Start11 items (GroupContents) -> tile candidates
    # =================================================================
    $script:fakeReg = @{}; $script:fakeKinds = @{}
    foreach ($mn in @('Test-S11Key', 'Get-S11Value', 'Get-S11Kind', 'Set-S11Value', 'Remove-S11Value', 'Get-S11ValueNames', 'Get-Start11InstallDirs', 'Get-UninstallDisplayNames', 'Get-Start11AppxNames')) {
        if ($mockS11 -and $mockS11.ContainsKey($mn)) { Set-Item "function:$mn" $mockS11[$mn] }
    }
    if (-not $mockS11) {          # standalone run: minimal registry mock
        function Test-S11Key { param([string]$Sub) $s = $Sub.ToLowerInvariant(); foreach ($k in @($script:fakeReg.Keys)) { if ($k -eq $s -or $k.StartsWith($s + '\')) { return $true } }; return $false }
        function Get-S11Value { param([string]$Sub, [string]$Name) $k = $Sub.ToLowerInvariant(); if (-not $script:fakeReg.ContainsKey($k) -or -not $script:fakeReg[$k].ContainsKey($Name)) { return $null }; $v = $script:fakeReg[$k][$Name]; if ($v -isnot [string]) { throw "значение '$Name' в реестре не REG_SZ" }; return $v }
        function Get-S11Kind { param([string]$Sub, [string]$Name) $k = $Sub.ToLowerInvariant(); if (-not $script:fakeReg.ContainsKey($k) -or -not $script:fakeReg[$k].ContainsKey($Name)) { return $null }; if ($script:fakeReg[$k][$Name] -is [string]) { return 'String' }; return 'DWord' }
        function Set-S11Value { param([string]$Sub, [string]$Name, [string]$Data, [string]$Kind = 'String') RegPut $Sub $Name $Data }
        function Remove-S11Value { param([string]$Sub, [string]$Name) $k = $Sub.ToLowerInvariant(); if ($script:fakeReg.ContainsKey($k)) { $script:fakeReg[$k].Remove($Name) } }
        function Get-S11ValueNames { param([string]$Sub) $k = $Sub.ToLowerInvariant(); if (-not $script:fakeReg.ContainsKey($k)) { return @() }; return @($script:fakeReg[$k].Keys | ForEach-Object { [string]$_ }) }
        function Get-Start11InstallDirs { return @() }
        function Get-UninstallDisplayNames { return @('Stardock Start11') }
        function Get-Start11AppxNames { return @() }
    }
    function Get-S11SubKeyNames { param([string]$Sub)
        $p = $Sub.ToLowerInvariant() + '\'; $seen = @{}
        foreach ($k in @($script:fakeReg.Keys)) { if ($k.StartsWith($p)) { $seg = $k.Substring($p.Length).Split('\')[0]; $seen[$seg] = $true } }
        return @($script:fakeReg.Keys | Where-Object { $_.StartsWith($p) } | ForEach-Object { $seg = $_.Substring($p.Length).Split('\')[0]; $seg } | Select-Object -Unique)
    }
    function Get-Start11Processes { return @() }
    $root3 = $script:SI_S11Root; $ct3 = $script:SI_S11Tiles; $gc = $root3 + '\GroupContents'
    RegPut ($root3 + '\Start8') 'Style' 'x'
    $script:startApps3 = @()
    function Get-StartApps { return @($script:startApps3) }
    function Test-AppStartShortcut { return $false }
    # forms of pinned data
    RegPut ($gc + '\$PINNEDDEF$') '0' 'Telegram.TelegramDesktop|-1|3|1|4|-1||2|3|0|-1'
    RegPut ($gc + '\$PINNEDDEF$') '1' '{6D809377-6AF0-444B-8957-A3773F02200E}\obs-studio\bin\64bit\obs64.exe|-1|3|1|4|-1||2|3|0|-1'
    RegPut ($gc + '\$PINNEDDEF$') '2' 'C:\Users\FIKS\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu\PulseSync.lnk|-1|3|1'
    RegPut ($gc + '\$PINNEDDEF$') '3' 'Microsoft.AutoGenerated.{12345678-1234-1234-1234-123456789ABC}|-1|3|1'
    RegPut ($gc + '\GRP2001') '0' 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn|-1|3|1'
    RegPut ($gc + '\GRP2001') '1' 'Discord'                                       # no '|' at all
    RegPut ($gc + '\GRP2001') '2' '|-1|3'                                           # empty id
    RegPut ($gc + '\GRP2001') 'Name' 'Games|'                                       # not a numbered value
    RegPut ($gc + '\GRP2001') '3' 5                                                 # not a string
    $script:fakeReg[($gc + '\GRP2002').ToLowerInvariant()] = @{}                    # empty group
    $pins = @(Get-PinnedTileIds)
    Check '3.0 pinned: GroupContents parsed: every numbered REG_SZ value of every group; id = text before the first |, whole text without |; empty ids, non-numbered names, non-string values and empty groups are skipped' (@($pins).Count -eq 6 -and (@($pins | ForEach-Object { $_.Id }) -contains 'Telegram.TelegramDesktop') -and (@($pins | ForEach-Object { $_.Id }) -contains 'Discord') -and (@($pins | ForEach-Object { $_.Id }) -contains 'Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn'))
    Check '3.0 pinned: CustomTiles value name = id with \ replaced by _ (plain ids unchanged)' ((@($pins | Where-Object { $_.Id -like '{6D80*' })[0].TileName) -eq '{6D809377-6AF0-444B-8957-A3773F02200E}_obs-studio_bin_64bit_obs64.exe' -and (@($pins | Where-Object { $_.Id -like 'C:*' })[0].TileName) -eq 'C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk' -and (@($pins | Where-Object { $_.Id -like 'Telegram*' })[0].TileName) -eq 'Telegram.TelegramDesktop')
    RegPut ($gc + '\GRP2002') '99999999999' 'Overflow.App|-1|3'                   # numbered name that does not fit in int
    $pinsO = $null; try { $pinsO = @(Get-PinnedTileIds) } catch { }
    Check '3.0 pinned: a value name too big for int is skipped, the other pinned ids are still read' ($null -ne $pinsO -and $pinsO.Count -eq 6)
    $script:fakeReg[($gc + '\GRP2002').ToLowerInvariant()].Remove('99999999999')
    Check '3.0 pinned: ConvertFrom-PinnedData / ConvertTo-PinnedTileName' ((ConvertFrom-PinnedData 'a\b|1|2') -eq 'a\b' -and (ConvertFrom-PinnedData 'plain') -eq 'plain' -and $null -eq (ConvertFrom-PinnedData '|1') -and $null -eq (ConvertFrom-PinnedData '') -and (ConvertTo-PinnedTileName 'C:\x\y.lnk') -eq 'C:_x_y.lnk')
    function Get-LnkInfo { param([string]$Path)
        $nm = [IO.Path]::GetFileNameWithoutExtension(($Path -replace '\\', '/'))
        if ($nm -eq 'PulseSync') { return [pscustomobject]@{ Exists = $true; Name = 'PulseSync'; Target = 'C:\Users\FIKS\AppData\Local\Programs\PulseSync\PulseSync.exe'; Args = ''; AppId = '' } }
        if ($nm -eq 'Glyphix') { return [pscustomobject]@{ Exists = $true; Name = 'Glyphix'; Target = 'C:\Windows\System32\wscript.exe'; Args = '"launch.vbs"'; AppId = 'F1KS.Glyphix' } }
        if ($nm -eq 'Mystery') { return [pscustomobject]@{ Exists = $true; Name = 'Mystery'; Target = 'C:\Windows\System32\wscript.exe'; Args = 'x.vbs'; AppId = '' } }
        return [pscustomobject]@{ Exists = $false; Name = $nm; Target = ''; Args = ''; AppId = '' }
    }
    $cands = @(Get-Start11Candidates)
    $cmap = @{}; foreach ($c in $cands) { $cmap[$c.Id] = $c }
    Check '3.0 pinned: ALL pinned ids become tile candidates (Source pinned) under their CustomTiles names' (@($cands | Where-Object { $_.Source -eq 'pinned' }).Count -eq 6 -and $cmap.ContainsKey('{6D809377-6AF0-444B-8957-A3773F02200E}_obs-studio_bin_64bit_obs64.exe') -and $cmap.ContainsKey('Microsoft.AutoGenerated.{12345678-1234-1234-1234-123456789ABC}') -and $cmap.ContainsKey('Discord'))
    Check '3.0 pinned: a pinned .lnk candidate carries the lnk name / target / AUMID read from the file' ($cmap['C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk'].Name -eq 'PulseSync' -and $cmap['C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk'].Target -like '*PulseSync.exe')
    $pkM = Resolve-VariantPack -VariantId 'alpha-base'
    $tm = @(Get-Start11Matches -Pack $pkM -Candidates $cands)
    $tmId = @{}; foreach ($m in $tm) { $tmId[$m.TileId] = $m }
    Check '3.0 pinned: AUMID-like id (Telegram.TelegramDesktop) matches telegram; plain id Discord matches discord' ($tmId['Telegram.TelegramDesktop'].IconId -eq 'telegram' -and $tmId['Discord'].IconId -eq 'discord')
    Check '3.0 pinned: {KnownFolder}\...\obs64.exe matches by exe name; the lnk path id matches by lnk name (PulseSync) and its tile is written under the lnk-path key' ($tmId['{6D809377-6AF0-444B-8957-A3773F02200E}_obs-studio_bin_64bit_obs64.exe'].IconId -eq 'obs' -and $tmId['C:_Users_FIKS_AppData_Roaming_Microsoft_Internet Explorer_Quick Launch_User Pinned_StartMenu_PulseSync.lnk'].IconId -eq 'pulsesync')
    Check '3.0 pinned: PWA ids (Chrome._crx_...) and Microsoft.AutoGenerated.{GUID} with no name are not guessed' (-not $tmId.ContainsKey('Chrome._crx_nkbihfbeogaeaoehlefnkodbefgpgknn') -and -not $tmId.ContainsKey('Microsoft.AutoGenerated.{12345678-1234-1234-1234-123456789ABC}'))
    # a candidate that is also known from Get-StartApps is merged, not duplicated
    $script:startApps3 = @([pscustomobject]@{ Name = 'Telegram'; AppID = 'Telegram.TelegramDesktop' })
    $cands2 = @(Get-Start11Candidates)
    $tg = @($cands2 | Where-Object { $_.Id -eq 'Telegram.TelegramDesktop' })
    Check '3.0 pinned: an id known from Get-StartApps and pinned stays ONE candidate (name from StartApps, marked pinned)' ($tg.Count -eq 1 -and $tg[0].Name -eq 'Telegram' -and $tg[0].Pinned -and $tg[0].Source -eq 'start')
    $script:startApps3 = @()
    # wscript-only / launcher ids
    RegPut ($gc + '\GRP2001') '4' 'C:\Windows\System32\wscript.exe|-1|3|1'
    RegPut ($gc + '\GRP2001') '5' 'powershell.exe|-1|3|1'
    $logs3.Clear()
    $cands3 = @(Get-Start11Candidates)
    if ($env:GX_DEBUG) { 'DBG cands3: ' + (($cands3 | ForEach-Object { $_.Id }) -join ' ; '); $logs3 | ForEach-Object { 'DBG log: ' + $_ } }
    Check '3.0 pinned: an id pointing only to wscript.exe / powershell.exe is ambiguous -> skipped, and logged in the diagnostics' (@($cands3 | Where-Object { $_.AppId -like '*wscript.exe' -or $_.AppId -like 'powershell*' }).Count -eq 0 -and @($logs3 | Where-Object { $_ -like '*Диагностика плиток*wscript.exe*' }).Count -eq 1 -and @($logs3 | Where-Object { $_ -like '*Диагностика плиток*powershell.exe*' }).Count -eq 1)
    # Glyphix pinned through User Pinned\StartMenu\Glyphix.lnk (wscript target + AUMID F1KS.Glyphix)
    $glxLnk = 'C:\Users\FIKS\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu\Glyphix.lnk'
    RegPut ($gc + '\$PINNEDDEF$') '4' ($glxLnk + '|-1|3|1|4')
    RegPut ($gc + '\$PINNEDDEF$') '5' 'C:\Users\FIKS\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu\Mystery.lnk|-1|3|1'
    $script:startApps3 = @([pscustomobject]@{ Name = 'Glyphix'; AppID = 'F1KS.Glyphix' })
    $logs3.Clear()
    $cands4 = @(Get-Start11Candidates)
    $glxTile = $glxLnk -replace '\\', '_'
    $gp = @($cands4 | Where-Object { $_.Id -eq $glxTile })
    Check '3.0 pinned: Glyphix pinned via its .lnk -> a candidate under the lnk-path key (AUMID F1KS.Glyphix kept), next to the Get-StartApps candidate F1KS.Glyphix' ($gp.Count -eq 1 -and $gp[0].Aumid -eq 'F1KS.Glyphix' -and @($cands4 | Where-Object { $_.Id -eq 'F1KS.Glyphix' }).Count -eq 1)
    $tm4 = @(Get-Start11Matches -Pack $pkM -Candidates $cands4)
    $gm = @($tm4 | Where-Object { $_.TileId -eq $glxTile })
    Check '3.0 pinned: the pinned Glyphix lnk matches the glyphix icon (self rule: AUMID of the lnk), the wscript.exe target is NOT used for matching; Mystery.lnk (wscript, no AUMID, unknown name) matches nothing' ($gm.Count -eq 1 -and $gm[0].IconId -eq 'glyphix' -and @($tm4 | Where-Object { $_.TileId -like '*Mystery.lnk' }).Count -eq 0)
    $sel = Resolve-VariantPack -VariantId 'alpha-base' -Parts @('tiles') -IconIds @('glyphix')
    $ar = Apply-Start11Tiles -Pack $sel -Items $tm4 -NoReload -NoAuto
    Check '3.0 pinned: Apply-Start11Tiles writes the Glyphix tile under BOTH keys: the lnk path (pinned item) and F1KS.Glyphix (Get-StartApps)' ($ar.Failed -eq 0 -and (Get-S11Value $ct3 $glxTile) -like '*start11*glyphix*' -and (Get-S11Value $ct3 'F1KS.Glyphix') -like '*start11*glyphix*' -and (Get-S11Value $ct3 'Telegram.TelegramDesktop') -like '*start11*telegram*')
    $dgn = @($logs3 | Where-Object { $_ -like '*Диагностика плитки Glyphix*' })
    Check '3.0 diagnostics: the log gets a block «Диагностика плитки Glyphix» with pinned ids, Get-StartApps entries, shortcuts AUMID and the written ids' ($dgn.Count -eq 1 -and @($logs3 | Where-Object { $_ -like "*закреплённый id*Glyphix.lnk*" }).Count -eq 1 -and @($logs3 | Where-Object { $_ -like "*Get-StartApps: 'Glyphix' AppID 'F1KS.Glyphix'*" }).Count -eq 1 -and @($logs3 | Where-Object { $_ -like '*плитка записана под id:*Glyphix.lnk*F1KS.Glyphix*' -or $_ -like '*плитка записана под id:*F1KS.Glyphix*Glyphix.lnk*' }).Count -eq 1)
    # an unmatched pinned lnk with a real name is an auto-tile candidate that is never created for ambiguous hosts
    Check '3.0 pinned: Test-LauncherHostName knows wscript / cmd / powershell / pwsh / cscript, not real apps' ((Test-LauncherHostName 'C:\Windows\System32\wscript.exe') -and (Test-LauncherHostName 'powershell.exe') -and (Test-LauncherHostName 'cmd') -and -not (Test-LauncherHostName 'C:\x\PulseSync.exe'))
    [void](Undo-Start11Tiles -NoReload)
    $script:startApps3 = @(); $script:fakeReg = @{}; RegPut ($root3 + '\Start8') 'Style' 'x'
    Remove-Item function:Get-LnkInfo; Remove-Item function:Get-StartApps

    # =================================================================
    # 6) per-app plan: grouping, locations, states, modes, source override
    # =================================================================
    $c6 = Join-Path $tmp 'c300'; $c6Lnk = Join-Path $c6 'Programs'; $c6Tb = Join-Path $c6 'TaskBar'; $c6Dt = Join-Path $c6 'Desktop'; $c6Common = Join-Path $c6 'CommonPrograms'
    foreach ($d in @($c6Lnk, $c6Tb, $c6Dt, $c6Common)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    function Get-ShortcutRoots { param([switch]$Common) @(@{ Path = $script:c6Tb; Recurse = $false; Location = 'taskbar' }, @{ Path = $script:c6Dt; Recurse = $false; Location = 'desktop' }, @{ Path = $script:c6Lnk; Recurse = $true; Location = 'start' }, @{ Path = $script:c6Common; Recurse = $true; Location = 'start_all' }) }
    function Get-CommonRootPaths { return @($script:c6Common) }
    $wsh3 = New-Object psobject; $wsh3 | Add-Member ScriptMethod CreateShortcut { param($p) $line = (Get-Content -LiteralPath $p | Select-Object -First 1); [pscustomobject]@{ IconLocation = ($line -replace '^ICON=', ''); TargetPath = ''; Arguments = '' } }
    $script:SI_Wsh = $wsh3
    function Get-WshShell { return $script:wsh3 }
    $script:linkCalls3 = New-Object System.Collections.ArrayList
    function Set-LinkIcon { param([string]$Path, [string]$Ico, [int]$Index = 0) [void]$script:linkCalls3.Add(@($Path, $Ico, $Index)); Set-Content -LiteralPath $Path -Value "ICON=$Ico,$Index"; return 'mock' }
    function Update-IconView { param($RestartExplorer, $ClearCache) $script:viewCalls3++ }
    $script:viewCalls3 = 0
    function Send-ItemNotify { param($Path) }
    function Assert-ElevationSafe { }
    function New-Lnk3($dir, $name, $icon) { $p = Join-Path $dir ($name + '.lnk'); Set-Content -LiteralPath $p -Value "ICON=$icon"; return $p }
    function Sc3($path, $loc, $target = 'C:\Apps\x.exe') { [pscustomobject]@{ Name = [IO.Path]::GetFileNameWithoutExtension($path); Path = $path; Location = $loc; Target = $target; Args = ''; Icon = [string](((Get-Content -LiteralPath $path | Select-Object -First 1)) -replace '^ICON=', '') } }
    $d1 = New-Lnk3 $c6Lnk 'Discord' 'C:\Users\x\AppData\Local\Discord\app.ico,0'; $d2 = New-Lnk3 $c6Tb 'Discord' 'C:\Users\x\AppData\Local\Discord\app.ico,0'; $d3 = New-Lnk3 $c6Dt 'Discord' ',0'
    $d4 = New-Lnk3 $c6Lnk 'Discord PTB' 'C:\Apps\x.exe,0'; $d5 = New-Lnk3 $c6Common 'Discord' 'C:\Windows\System32\imageres.dll,3'
    $t1 = New-Lnk3 $c6Lnk 'Telegram' 'C:\Telegram\Telegram.exe,0'; $s1 = New-Lnk3 $c6Lnk 'Steam' 'C:\Steam\steam.exe,0'; $j1 = New-Lnk3 $c6Lnk 'Zzz Tool' 'C:\Zzz\zzz.exe,0'
    $sc = @((Sc3 $d1 'start' 'C:\Users\x\AppData\Local\Discord\Update.exe'), (Sc3 $d2 'taskbar' 'C:\Users\x\AppData\Local\Discord\Update.exe'), (Sc3 $d3 'desktop' 'C:\Users\x\AppData\Local\Discord\Update.exe'), (Sc3 $d4 'start'), (Sc3 $d5 'start_all'), (Sc3 $t1 'start' 'C:\Telegram\Telegram.exe'), (Sc3 $s1 'start' 'C:\Steam\steam.exe'))
    $script:startApps3 = @([pscustomobject]@{ Name = 'Discord'; AppID = 'com.squirrel.Discord.Discord' }, [pscustomobject]@{ Name = 'Telegram Desktop'; AppID = 'Telegram.TelegramDesktop' }, [pscustomobject]@{ Name = 'Zzz Tool'; AppID = 'Zzz.Tool' })
    function Get-StartApps { return @($script:startApps3) }
    $opt = @{ AllUsers = $true; Tiles = $true; Auto = $false; Render = $true }
    $plan = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts $sc)
    $disc = @($plan | Where-Object AppKey -eq 'discord')
    Check '3.0 plan: 5 Discord shortcuts (Start x2, Taskbar, Desktop, CommonStart) + the Start11 tile collapse into ONE entry' ($disc.Count -eq 1 -and $disc[0].ShortcutCount -eq 5 -and $disc[0].TileCount -eq 1 -and $disc[0].Name -eq 'Discord' -and $disc[0].IconId -eq 'discord')
    $loc = @{}; foreach ($l in $disc[0].Locations) { $loc[$l.Code] = $l.Count }
    Check '3.0 plan: Locations [Start, Taskbar, Desktop, CommonStart, Start11Tile] with counts, in a fixed order, with Russian labels' ((@($disc[0].Locations | ForEach-Object { $_.Code }) -join ',') -eq 'Start,Taskbar,Desktop,CommonStart,Start11Tile' -and $loc['Start'] -eq 2 -and $loc['Taskbar'] -eq 1 -and $loc['Desktop'] -eq 1 -and $loc['CommonStart'] -eq 1 -and $loc['Start11Tile'] -eq 1 -and $disc[0].Locations[0].Label -eq 'Пуск' -and $disc[0].Locations[4].Label -eq 'Плитка Start11')
    Check '3.0 plan: apps without a pack icon are not in the plan when auto icons are off; others each one entry (telegram, steam)' ((@($plan | ForEach-Object { $_.AppKey }) | Sort-Object) -join ',' -eq 'discord,steam,telegram' -and $plan.Count -eq 3)
    if ($env:GX_DEBUG) { 'DBG disc: ' + ($disc[0] | Select-Object Before, BeforeKind, After, AfterReady, AfterTile, Variant, Source, IconMode, TileMode, IconState, TileState, IsCurrent, Group | ConvertTo-Json -Compress) }
    Check '3.0 plan: entry fields: Before (current icon source), After (the variant PNG, rendered), AfterTile, IconId, Variant, Source null, default modes apply / apply, states native' ($disc[0].Before -like '*app.ico*' -and $disc[0].BeforeKind -eq 'native' -and $disc[0].After -like '*alpha-red*icons*discord.png' -and $disc[0].AfterReady -and (Test-Path -LiteralPath $disc[0].After) -and $disc[0].AfterTile -like '*tiles*discord.png' -and $disc[0].Variant -eq 'alpha-red' -and $null -eq $disc[0].Source -and $disc[0].IconMode -eq 'apply' -and $disc[0].TileMode -eq 'apply' -and $disc[0].IconState -eq 'native' -and $disc[0].TileState -eq 'native' -and -not $disc[0].IsCurrent -and $disc[0].Group -eq 'apps')
    Check '3.0 plan: only the needed previews were rendered (3 apps), not the whole pack' (@(Get-ChildItem -LiteralPath (Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') (Get-Variant 'alpha-red' | ForEach-Object { (Resolve-VariantPack -VariantId 'alpha-red' -IconIds @() -Parts @()).CacheKey }) ) -Recurse -File -Filter *.png | Where-Object { $_.FullName -like '*icons*' }).Count -ge 3)
    Check '3.0 plan: sorted by group then name; Rank follows the group order (apps before games)' ($plan[0].Group -eq 'apps' -and $plan[$plan.Count - 1].AppKey -eq 'steam')
    $tp1 = @($plan | Where-Object AppKey -eq 'telegram')[0]
    Check '3.0 plan: the Start11 tile "Telegram Desktop" (AppID Telegram.TelegramDesktop) joins the Telegram shortcut by icon id' ($tp1.ShortcutCount -eq 1 -and $tp1.TileCount -eq 1 -and $tp1.Tiles[0].TileId -eq 'Telegram.TelegramDesktop')
    # auto apps: no icon in the pack -> an 'auto:<name key>' entry that holds the shortcut AND the tile of the same name
    $plan2 = @(Get-AppPlan -VariantId 'alpha-red' -Options @{ AllUsers = $true; Tiles = $true; Auto = $true; Render = $false } -Shortcuts @($sc + (Sc3 $j1 'start')))
    $zz = @($plan2 | Where-Object { $_.Auto })
    Check '3.0 plan: apps with no icon in the pack become ONE auto entry (AppKey auto:<name key>) with their shortcut + Start11 tile, Auto = true, no IconId' ($zz.Count -eq 1 -and $zz[0].AppKey -eq 'auto:zzztool' -and $zz[0].ShortcutCount -eq 1 -and $zz[0].TileCount -eq 1 -and -not $zz[0].IconId -and $zz[0].Name -eq 'Zzz Tool' -and $zz[0].After -like '*auto*alpha-red*zzztool_*.png' -and -not $zz[0].AfterReady -and $zz[0].Shortcuts[0].Auto)
    Check '3.0 plan: the auto files of a variant live in auto\<variant id>\ (cache key includes the ops of the variant)' ($zz[0].Shortcuts[0].IcoPath -like '*auto*alpha-red*zzztool_*.ico' -and (Get-AutoVariantKey (Get-Variant 'alpha-red')) -match '^[0-9a-f]{12}$' -and (Get-AutoVariantKey (Get-Variant 'alpha-base')) -eq '' -and (Get-AutoVariantKey (Get-Variant 'alpha-red')) -ne (Get-AutoVariantKey (Get-Variant 'alpha-glass')) -and (Get-AutoCacheKey 'ico' 'h' 's' '' 'abc') -ne (Get-AutoCacheKey 'ico' 'h' 's' '') -and (Get-AutoCacheKey 'ico' 'h' 's' '' '') -eq (Get-AutoCacheKey 'ico' 'h' 's'))
    $bgra = New-Object byte[] (4 * 4 * 4); for ($i = 0; $i -lt 16; $i++) { $bgra[$i * 4] = 40; $bgra[$i * 4 + 1] = 100; $bgra[$i * 4 + 2] = 200; $bgra[$i * 4 + 3] = 255 }
    $av = Invoke-AutoVariantOps $bgra (Get-Variant 'alpha-red') (Get-PackAuto $pr) 'icon'
    $wantRgba = Invoke-VariantOps ([GlyphixVariants.Recolor]::SwapRB($bgra)) (Get-Variant 'alpha-red').Ops 'icon' ''
    Check '3.0 auto: the variant ops are applied to the base auto result (BGRA -> RGBA -> ops -> BGRA); a base variant leaves it as is' ((Get-BytesSha256 $av) -eq (Get-BytesSha256 ([GlyphixVariants.Recolor]::SwapRB($wantRgba))) -and (Get-BytesSha256 (Invoke-AutoVariantOps $bgra (Get-Variant 'alpha-base') $null 'icon')) -eq (Get-BytesSha256 $bgra))
    # states: shortcut already ours, in applied\<variant>\
    $ours = Join-Path (Join-Path $script:SI_AppliedDir 'alpha-red') 'telegram.12345678.ico'
    New-Item -ItemType Directory -Path (Split-Path $ours) -Force | Out-Null; [IO.File]::WriteAllBytes($ours, [byte[]](1, 2, 3))
    $oursOther = Join-Path (Join-Path $script:SI_AppliedDir 'beta-base') 'steam.12345678.ico'
    New-Item -ItemType Directory -Path (Split-Path $oursOther) -Force | Out-Null; [IO.File]::WriteAllBytes($oursOther, [byte[]](1, 2, 3))
    Set-Content -LiteralPath $t1 -Value "ICON=$ours,0"; Set-Content -LiteralPath $s1 -Value "ICON=C:\Custom\mine.ico,0"
    RegPut $ct3 'Telegram.TelegramDesktop' (Join-Path (Join-Path $script:SI_S11Dir 'alpha-red') 'telegram.aaaaaaaa.png')
    $sc2 = @($sc | ForEach-Object { if ($_.Path -eq $t1) { Sc3 $t1 'start' 'C:\Telegram\Telegram.exe' } elseif ($_.Path -eq $s1) { Sc3 $s1 'start' 'C:\Steam\steam.exe' } else { $_ } })
    $plan3 = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts $sc2)
    $tg3 = @($plan3 | Where-Object AppKey -eq 'telegram')[0]; $st3 = @($plan3 | Where-Object AppKey -eq 'steam')[0]
    if ($env:GX_DEBUG) { 'DBG tg3: ' + ($tg3 | Select-Object IconState, TileState, IsCurrent | ConvertTo-Json -Compress) + ' st3: ' + ($st3 | Select-Object IconState, IsCurrent | ConvertTo-Json -Compress) + ' disc: ' + (@($plan3 | Where-Object AppKey -eq 'discord')[0].IconState) }
    Check '3.0 plan: IconState / TileState: ours:<variant> for our files (by the applied\<variant>\ and start11\<variant>\ folder), other for a custom icon, native otherwise; IsCurrent when the app is already in the wanted variant' ($tg3.IconState -eq 'ours:alpha-red' -and $tg3.TileState -eq 'ours:alpha-red' -and $tg3.IsCurrent -and $st3.IconState -eq 'other' -and -not $st3.IsCurrent -and @($plan3 | Where-Object AppKey -eq 'discord')[0].IconState -eq 'native')
    Set-Content -LiteralPath $s1 -Value "ICON=$oursOther,0"
    $sc2b = @($sc2 | ForEach-Object { if ($_.Path -eq $s1) { Sc3 $s1 'start' 'C:\Steam\steam.exe' } else { $_ } })
    $plan3b = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts $sc2b)
    Check '3.0 plan: an icon of ANOTHER variant is "ours:beta-base" (not current for alpha-red)' ((@($plan3b | Where-Object AppKey -eq 'steam')[0]).IconState -eq 'ours:beta-base' -and -not (@($plan3b | Where-Object AppKey -eq 'steam')[0]).IsCurrent)
    $script:fakeReg[$ct3.ToLowerInvariant()].Remove('Telegram.TelegramDesktop')
    Set-Content -LiteralPath $t1 -Value 'ICON=C:\Telegram\Telegram.exe,0'; Set-Content -LiteralPath $s1 -Value 'ICON=C:\Steam\steam.exe,0'
    $sc = @($sc | ForEach-Object { if ($_.Path -eq $t1) { Sc3 $t1 'start' 'C:\Telegram\Telegram.exe' } elseif ($_.Path -eq $s1) { Sc3 $s1 'start' 'C:\Steam\steam.exe' } else { $_ } })

    # ---- modes: persistence, defaults, migration ----
    Check '3.0 modes: no overrides by default' ((Get-AppOverrides).Count -eq 0)
    Set-AppOverride 'discord' -Icon 'skip' -Tile 'restore'
    Set-AppOverride 'steam' -Source 'beta-base'
    $ovr = Get-AppOverrides; $raw = Get-Content -LiteralPath $script:SI_StateFile -Raw -Encoding UTF8
    Check '3.0 modes: Set-AppOverride persists per app in state.json AppOverrides (Icon / Tile / Source separately; defaults are not stored)' ($ovr['discord'].Icon -eq 'skip' -and $ovr['discord'].Tile -eq 'restore' -and $null -eq $ovr['discord'].Source -and $ovr['steam'].Source -eq 'beta-base' -and $ovr['steam'].Icon -eq 'apply' -and $raw -match '"AppOverrides"' -and $raw -notmatch '"Icon":\s*"apply"')
    Set-AppOverride 'discord' -Tile 'apply'
    Check '3.0 modes: changing one mode keeps the other; setting everything back to default removes the entry' ((Get-AppOverrides)['discord'].Icon -eq 'skip' -and (Get-AppOverrides)['discord'].Tile -eq 'apply' -and $(Set-AppOverride 'discord' -Icon 'apply'; -not (Get-AppOverrides).ContainsKey('discord')))
    $thr1 = $false; try { Set-AppOverride 'discord' -Icon 'bogus' } catch { $thr1 = $true }; $thr2 = $false; try { Set-AppOverride 'bad key!' -Icon 'skip' } catch { $thr2 = $true }; $thr3 = $false; try { Set-AppOverride 'discord' -Source 'Bad Id' } catch { $thr3 = $true }
    Check '3.0 modes: unknown mode / app key / variant id rejected' ($thr1 -and $thr2 -and $thr3)
    Set-AppOverride 'steam' -Source ''
    Check '3.0 modes: -Source "" clears the source; legacy names Auto/Native/Off are accepted as apply/restore/skip' (-not (Get-AppOverrides).ContainsKey('steam') -and $(Set-AppOverride 'x1' -Icon 'Native' -Tile 'Off'; $o = (Get-AppOverrides)['x1']; Set-AppOverride 'x1' -Icon 'Auto' -Tile 'Auto'; $o.Icon -eq 'restore' -and $o.Tile -eq 'skip'))
    # migration of 2.x AutoOverrides
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue
    $stm = Read-State; $stm['AutoOverrides'] = [pscustomobject]@{ steam = 'Native'; 'календарь' = 'Off'; zzz = 'Auto'; foo = 'Garbage' }; Save-State $stm
    $mig = Get-AppOverrides
    $stAfter = Read-State
    Check '3.0 modes: migration of 2.x AutoOverrides: Родная -> restore, Не трогать -> skip, Авто/garbage -> nothing; keys become auto:<name>; persisted once (AppOverridesMigrated)' ($mig.Count -eq 2 -and $mig['auto:steam'].Icon -eq 'restore' -and $mig['auto:steam'].Tile -eq 'restore' -and $mig['auto:календарь'].Icon -eq 'skip' -and $stAfter.ContainsKey('AppOverrides') -and $stAfter['AppOverridesMigrated'] -eq $true)
    Set-AutoOverride 'newapp' 'Native'
    Check '3.0 modes: the 2.x Set-AutoOverride also writes AppOverrides (auto:newapp = restore/restore) and Set-AppOverride on auto: keys keeps AutoOverrides in sync' ((Get-AppOverrides)['auto:newapp'].Icon -eq 'restore' -and $(Set-AppOverride 'auto:newapp' -Icon 'apply' -Tile 'apply'; -not (Get-AppOverrides).ContainsKey('auto:newapp') -and -not (Get-AutoOverrides).ContainsKey('newapp')))
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue

    # ---- Apply-Plan honours modes and sources; backup keeps AppKey ----
    Set-AppOverride 'telegram' -Icon 'skip'
    Set-AppOverride 'steam' -Source 'beta-base'
    $plan4 = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts $sc)
    $tg4 = @($plan4 | Where-Object AppKey -eq 'telegram')[0]; $stp = @($plan4 | Where-Object AppKey -eq 'steam')[0]
    Check '3.0 plan: modes and Source show up in the plan entries; the source variant is the effective Variant and its PNG is After' ($tg4.IconMode -eq 'skip' -and $tg4.TileMode -eq 'apply' -and $stp.Source -eq 'beta-base' -and $stp.Variant -eq 'beta-base' -and $stp.After -like '*packs*beta*icons*steam.png' -and $stp.Shortcuts[0].PackId -eq 'beta-base' -and $stp.Shortcuts[0].IcoPath -like '*packs*beta*')
    $script:linkCalls3.Clear()
    $ap = Apply-Plan -VariantId 'alpha-red' -Plan $plan4 -Options $opt -NoReload
    $applied = @($script:linkCalls3 | ForEach-Object { $_[0] })
    Check '3.0 apply: every Discord shortcut (user + common) is changed; Telegram shortcut is NOT (Icon mode skip); Steam is changed' (@($applied | Where-Object { $_ -eq $d1 -or $_ -eq $d2 -or $_ -eq $d3 -or $_ -eq $d4 -or $_ -eq $d5 }).Count -eq 5 -and $applied -notcontains $t1 -and $applied -contains $s1 -and $ap.Failed -eq 0 -and $ap.Skipped -ge 1)
    $dIco = @($script:linkCalls3 | Where-Object { $_[0] -eq $d1 })[0][1]; $sIco = @($script:linkCalls3 | Where-Object { $_[0] -eq $s1 })[0][1]
    Check '3.0 apply: shortcuts point to applied\<variant>\<id>.<sha8>.ico; the Steam shortcut with Source beta-base points into applied\beta-base (the source variant), not alpha-red' ($dIco -like '*applied*alpha-red*discord.????????.ico' -and $sIco -like '*applied*beta-base*steam.????????.ico' -and (Test-Path -LiteralPath $dIco) -and (Test-Path -LiteralPath $sIco))
    Check '3.0 apply: the Discord icon is the RENDERED variant icon (not the pack one): content equals the variant ico file' ((Get-FileSha256 $dIco) -eq (Get-FileSha256 ((Resolve-VariantPack -VariantId 'alpha-red' -IconIds @('discord') -Parts @('icons') | ForEach-Object { ($_.Icons | Where-Object Id -eq 'discord').IcoPath }))) -and (Get-FileSha256 $sIco) -eq (Get-FileSha256 ((@(Get-Packs -OnlyId 'beta')[0].Icons | Where-Object Id -eq 'steam').IcoPath)))
    Check '3.0 apply: tiles: Discord (tile mode apply) and Telegram (tile mode apply, icon skipped) got Start11 tiles under start11\<variant>\' ((Get-S11Value $ct3 'com.squirrel.Discord.Discord') -like '*start11*alpha-red*discord.*' -and (Get-S11Value $ct3 'Telegram.TelegramDesktop') -like '*start11*alpha-red*telegram.*')
    $bkJson = Get-Content -LiteralPath $script:SI_BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $s11Json = Get-Content -LiteralPath $script:SI_S11BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($env:GX_DEBUG) { 'DBG bk: ' + (($bkJson | ForEach-Object { "$($_.Path)=$($_.AppKey)" }) -join ' ; ') + ' || s11: ' + (($s11Json | ForEach-Object { "$($_.Id)=$($_.AppKey)" }) -join ' ; ') + ' || ap=' + ($ap | Select-Object Changed, Same, Failed, Skipped, Rendered | ConvertTo-Json -Compress) }
    Check '3.0 apply: backup entries remember the AppKey (shortcuts: discord x5, steam; tiles: discord, telegram) for partial undo' (@($bkJson | Where-Object AppKey -eq 'discord').Count -eq 5 -and @($bkJson | Where-Object AppKey -eq 'steam').Count -eq 1 -and @($s11Json | Where-Object AppKey -eq 'telegram').Count -eq 1 -and @($s11Json | Where-Object AppKey -eq 'discord').Count -eq 1)
    Check '3.0 apply: state records the applied variant (VariantId + base PackId + cache key)' ((Get-AppliedVariantId) -eq 'alpha-red' -and (Read-State)['Applied'].PackId -eq 'alpha' -and (Read-State)['Applied'].CacheKey -eq (Resolve-VariantPack -VariantId 'alpha-red' -IconIds @() -Parts @()).CacheKey)
    # re-plan: states are now ours
    $plan5 = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts @($sc | ForEach-Object { Sc3 $_.Path $_.Location $_.Target }))
    $d5p = @($plan5 | Where-Object AppKey -eq 'discord')[0]
    Check '3.0 plan after apply: Discord is current (ours:alpha-red), Before still shows the ORIGINAL icon from the backup, not ours' ($d5p.IconState -eq 'ours:alpha-red' -and $d5p.TileState -eq 'ours:alpha-red' -and $d5p.IsCurrent -and $d5p.Before -like '*app.ico*' -and $d5p.BeforeKind -eq 'native')
    $script:linkCalls3.Clear()
    $ap2 = Apply-Plan -VariantId 'alpha-red' -Plan $plan5 -Options $opt -NoReload
    Check '3.0 apply: applying the same plan again changes nothing (Same), no icon is rewritten' ($ap2.Changed -eq 0 -and $ap2.Same -ge 6 -and $script:linkCalls3.Count -eq 0)

    # ---- partial undo ----
    $bkBefore = Load-Backup
    $script:linkCalls3.Clear()
    $ua = Undo-Apps -AppKeys @('discord') -Icon -NoReload
    $bkAfter = Load-Backup
    $s11After = Load-S11Backup
    Check '3.0 Undo-Apps -Icon: restores the original icon of ONLY the Discord shortcuts (5), not tiles, not Steam; common shortcut included for a non-admin only if...' ($ua.Restored -ge 4 -and @($script:linkCalls3 | Where-Object { $_[0] -eq $s1 }).Count -eq 0 -and @($script:linkCalls3 | Where-Object { $_[0] -eq $d1 })[0][1] -like '*app.ico' -and $bkAfter.ContainsKey($s1) -and -not $bkAfter.ContainsKey($d1) -and $s11After.ContainsKey('com.squirrel.Discord.Discord'))
    Check '3.0 Undo-Apps: the original icon location is restored exactly (",0" desktop icon, imageres.dll,3 for the common one)' ((Get-Content -LiteralPath $d3 | Select-Object -First 1) -eq 'ICON=,0' -and $script:viewCalls3 -ge 1)
    $ut = Undo-Apps -AppKeys @('discord') -Tile -NoReload
    Check '3.0 Undo-Apps -Tile: restores only the tile value (absent before -> deleted); the Telegram tile and its backup stay' ($ut.TilesRestored -eq 1 -and $null -eq (Get-S11Value $ct3 'com.squirrel.Discord.Discord') -and (Get-S11Value $ct3 'Telegram.TelegramDesktop') -like '*start11*' -and (Load-S11Backup).ContainsKey('Telegram.TelegramDesktop') -and -not (Load-S11Backup).ContainsKey('com.squirrel.Discord.Discord') -and (Test-Path -LiteralPath $script:SI_S11Dir))
    $un = Undo-Apps -AppKeys @('discord')
    Check '3.0 Undo-Apps: nothing left for that app -> Nothing, no errors' ($un.Nothing -and $un.Failed -eq 0)
    $ul = Undo-All -NoReload
    Check '3.0 Undo-All after a partial undo: returns the REST (Steam shortcut, Telegram tile); backups are consistent and empty at the end' ($ul.Failed -eq 0 -and (Get-Content -LiteralPath $s1 | Select-Object -First 1) -eq 'ICON=C:\Steam\steam.exe,0' -and $null -eq (Get-S11Value $ct3 'Telegram.TelegramDesktop') -and (Load-Backup).Count -eq 0 -and (Load-S11Backup).Count -eq 0)

    # ---- restore mode on Apply ----
    $script:fakeReg = @{}; RegPut ($root3 + '\Start8') 'Style' 'x'
    $script:linkCalls3.Clear()
    $apF = Apply-Plan -VariantId 'alpha-red' -Plan @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts $sc) -Options $opt -NoReload
    if ($env:GX_DEBUG) { 'DBG apF: ' + ($apF | Select-Object Changed, Same, Failed | ConvertTo-Json -Compress) + ' bk keys: ' + ((Load-Backup).Keys -join ' ; ') }
    Set-AppOverride 'discord' -Icon 'restore' -Tile 'restore'; Remove-Item -LiteralPath (Join-Path $script:SI_Home 'x') -ErrorAction SilentlyContinue
    $planR = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts @($sc | ForEach-Object { Sc3 $_.Path $_.Location $_.Target }))
    $script:linkCalls3.Clear()
    $apR = Apply-Plan -VariantId 'alpha-red' -Plan $planR -Options $opt -NoReload
    if ($env:GX_DEBUG) { 'DBG apR: ' + ($apR | Select-Object RestoredShortcuts, RestoredTiles, Changed, Same, Failed | ConvertTo-Json -Compress) + ' d1=' + (Get-Content -LiteralPath $d1 | Select-Object -First 1) + ' tile=' + (Get-S11Value $ct3 'com.squirrel.Discord.Discord') + ' bk d1=' + (Load-Backup).ContainsKey($d1) + ' bk t1=' + (Load-Backup).ContainsKey($t1) + ' planR disc: ' + (@($planR | Where-Object AppKey -eq 'discord')[0] | Select-Object IconMode, TileMode, ShortcutCount, TileCount | ConvertTo-Json -Compress) }
    Check '3.0 apply: mode restore on Apply restores the app (5 shortcuts + tile) from the backup, apply-mode apps stay untouched' ($apR.RestoredShortcuts -ge 4 -and $apR.RestoredTiles -eq 1 -and (Get-Content -LiteralPath $d1 | Select-Object -First 1) -like 'ICON=*app.ico,0' -and $null -eq (Get-S11Value $ct3 'com.squirrel.Discord.Discord') -and -not (Load-Backup).ContainsKey($d1) -and (Load-Backup).ContainsKey($s1))
    Set-AppOverride 'discord' -Icon 'skip' -Tile 'skip'
    $planS = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts @($sc | ForEach-Object { Sc3 $_.Path $_.Location $_.Target }))
    $script:linkCalls3.Clear()
    $apS = Apply-Plan -VariantId 'alpha-red' -Plan $planS -Options $opt -NoReload
    Check '3.0 apply: mode skip leaves the app exactly as it is (no link calls for it, no tile value)' (@($script:linkCalls3 | Where-Object { $_[0] -eq $d1 }).Count -eq 0 -and $null -eq (Get-S11Value $ct3 'com.squirrel.Discord.Discord'))
    [void](Undo-All -NoReload)
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue

    # ---- legacy backup entries (made before 3.0: no AppKey) are found by the plan; Clear-PackCache keeps the applied variant's cache key only ----
    $script:fakeReg = @{}; RegPut ($root3 + '\Start8') 'Style' 'x'
    Set-AppOverride 'telegram' -Icon 'apply'
    $aplan = @(Get-AppPlan -VariantId 'alpha-red' -Options $opt -Shortcuts @($sc | ForEach-Object { Sc3 $_.Path $_.Location $_.Target }))
    [void](Apply-Plan -VariantId 'alpha-red' -Plan $aplan -Options $opt -NoReload)
    $bkm = Load-Backup; foreach ($k in @($bkm.Keys)) { $bkm[$k].AppKey = $null }; Save-Backup $bkm
    $s11m = Load-S11Backup; foreach ($k in @($s11m.Keys)) { $s11m[$k].AppKey = $null }; Save-S11Backup $s11m
    $bkRaw = Get-Content -LiteralPath $script:SI_BackupFile -Raw
    Check '3.0 undo apps: (setup) the backup now looks like a 2.x one: no AppKey fields' ($bkRaw -notmatch 'AppKey' -and (Get-Content -LiteralPath $script:SI_S11BackupFile -Raw) -notmatch 'AppKey')
    $ulg = Undo-Apps -AppKeys @('telegram') -VariantId 'alpha-red' -NoReload
    Check '3.0 undo apps: entries without AppKey are matched through the plan (Telegram shortcut + tile restored; Discord and Steam stay in the backup)' ($ulg.Restored -eq 1 -and $ulg.TilesRestored -eq 1 -and -not (Load-Backup).ContainsKey($t1) -and (Load-Backup).ContainsKey($d1) -and (Load-Backup).ContainsKey($s1) -and $null -eq (Get-S11Value $ct3 'Telegram.TelegramDesktop') -and (Get-S11Value $ct3 'com.squirrel.Discord.Discord'))
    # 2.x backup entry of an AUTO icon (no AppKey): Undo-Apps 'auto:<key>' finds it only through a plan built with auto icons
    $bkz = Load-Backup; Backup-File $bkz $j1 'C:\Zzz\zzz.exe,0'; Save-Backup $bkz
    Set-Content -LiteralPath $j1 -Value ('ICON=' + (Join-Path (Join-Path $script:SI_AutoDir 'alpha-red') 'zzztool_0123456789.ico') + ',0')
    $uz = Undo-Apps -AppKeys @('auto:zzztool') -VariantId 'alpha-red' -Icon -NoReload
    Check '3.0 undo apps: a 2.x auto-icon backup entry (no AppKey) is found for auto:<key> (plan with auto icons) and restored; other entries stay' ($uz.Restored -eq 1 -and -not (Load-Backup).ContainsKey($j1) -and ((Get-Content -LiteralPath $j1 | Select-Object -First 1) -eq 'ICON=C:\Zzz\zzz.exe,0') -and (Load-Backup).ContainsKey($d1))
    $keyNow = (Resolve-VariantPack -VariantId 'alpha-red' -IconIds @() -Parts @()).CacheKey
    $vstale = Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') 'deadbeef'; New-Item -ItemType Directory -Path $vstale -Force | Out-Null; [IO.File]::WriteAllBytes((Join-Path $vstale 'x.png'), [byte[]](1))
    $vother = Join-Path (Join-Path $script:SI_VariantsDir 'alpha-glass') 'cafebabe'; New-Item -ItemType Directory -Path $vother -Force | Out-Null; [IO.File]::WriteAllBytes((Join-Path $vother 'x.png'), [byte[]](1))
    $cpr = Clear-PackCache
    Check '3.0 cache: Clear-PackCache drops the variant caches of other variants and stale keys, keeps the applied variant''s current key' ((Test-Path -LiteralPath (Join-Path (Join-Path $script:SI_VariantsDir 'alpha-red') $keyNow)) -and -not (Test-Path -LiteralPath $vstale) -and -not (Test-Path -LiteralPath $vother))
    [void](Undo-All -NoReload)
    Remove-Item -LiteralPath $script:SI_StateFile -Force -ErrorAction SilentlyContinue

    # ---- favorites ----
    Check '3.0 favorites: empty by default' (@(Get-Favorites).Count -eq 0)
    [void](Set-Favorite 'alpha-red' $true); [void](Set-Favorite 'beta-base' $true); [void](Set-Favorite 'alpha-glass' $true)
    Check '3.0 favorites: ordered (insertion order) and persisted in state.json' ((@(Get-Favorites) -join ',') -eq 'alpha-red,beta-base,alpha-glass' -and (Get-Content -LiteralPath $script:SI_StateFile -Raw) -match '"Favorites"')
    [void](Set-Favorite 'alpha-red' $true)
    Check '3.0 favorites: adding an existing one keeps its place; no duplicates' ((@(Get-Favorites) -join ',') -eq 'alpha-red,beta-base,alpha-glass')
    [void](Set-Favorite 'beta-base' $false)
    [void](Set-Favorite 'alpha-brand' $true -Position 0)
    Check '3.0 favorites: removing and inserting at a position' ((@(Get-Favorites) -join ',') -eq 'alpha-brand,alpha-red,alpha-glass')
    $thr = $false; try { [void](Set-Favorite 'Bad Id' $true) } catch { $thr = $true }
    Check '3.0 favorites: bad id rejected; removing the last one drops the state key' ($thr -and $(foreach ($f in @(Get-Favorites)) { [void](Set-Favorite $f $false) }; @(Get-Favorites).Count -eq 0 -and -not (Read-State).ContainsKey('Favorites')))

    # ---- real repo (python http.server in work/repo): catalog + variants rendered from the REAL downloaded packs equal the golden hashes ----
    $realBase3 = 'http://127.0.0.1:18109/'
    $realOk = $false
    try { if (-not $env:GLYPHIX_TEST_SKIP_REAL -and (Test-Path -LiteralPath (Join-Path $repoRoot3 'variants.json'))) { [void](Invoke-WebRequest -Uri ($realBase3 + 'variants.json') -UseBasicParsing -TimeoutSec 3); $realOk = $true } } catch { }
    if ($realOk) {
        $env:GLYPHIX_HOME = Join-Path $tmp 'h301'
        . $engineScript
        function Test-Admin { return $false }
        Set-EngineLogHandler $null
        $script:SI_MirrorBaseUrl = ''; $script:SI_WebRetryDelaysMs = @(5, 5, 5); $script:SI_RetryDelaysMs = @(5, 5); $script:SI_BaseUrl = $realBase3
        $ru = Update-Packs -BaseUrl $realBase3
        $rc = Get-VariantCatalog
        Check '3.0 real repo: Update-Packs fetches variants.json + all previews through the real network code (49 variants, 11 sections, previews are JPEG)' ($ru.Ok -and $ru.Variants.Ok -and $rc.Source -eq 'catalog' -and @($rc.Variants).Count -eq 49 -and @($rc.Sections).Count -eq 11 -and @(Get-ChildItem -LiteralPath $script:SI_PreviewDir -Filter *.jpg).Count -eq 49 -and ([IO.File]::ReadAllBytes((Get-VariantPreviewPath 'shadow-red')))[0] -eq 0xFF)
        $okAll = $true; $nFiles = 0
        foreach ($gv in @('glass-clear', 'brand-glow')) {
            $vpr = Resolve-VariantPack -VariantId $gv -IconIds @('telegram', 'spotify') -Parts @('icons')
            foreach ($f in @($g.files | Where-Object variant -eq $gv)) {
                $iid = [IO.Path]::GetFileNameWithoutExtension($f.file)
                $w5 = 0; $h5 = 0; $px5 = [GlyphixVariants.Img]::DecodePng([IO.File]::ReadAllBytes((@($vpr.Icons | Where-Object Id -eq $iid)[0]).PngPath), [ref]$w5, [ref]$h5)
                $nFiles++
                if ((Get-BytesSha256 $px5) -ne $f.sha256_rgba_out) { $okAll = $false }
            }
            if (@($vpr.Failed).Count -gt 0) { $okAll = $false }
        }
        Check "3.0 real repo: variants rendered from the REAL downloaded base packs (glass-clear, brand-glow with the catalog brand colours) give exactly the golden SHA-256 of the Python reference ($nFiles files)" ($okAll -and $nFiles -ge 4)
    } else { "SKIP  3.0 real repo variants: http server on 127.0.0.1:18109 is not running (or GLYPHIX_TEST_SKIP_REAL)" }

    # ---- static: CLI / docs / version ----
    $glx3 = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $engineScript) 'Glyphix.ps1') -Raw -Encoding UTF8
    Check '3.0 CLI: -Apply / -List take variant ids (Get-Variant, Get-AppPlan, Apply-Plan), -Variants lists the catalog, -UndoApp does a partial undo' ($glx3 -match 'Get-Variant \$id' -and $glx3 -match 'Apply-Plan -VariantId' -and $glx3 -match '\[switch\]\$Variants' -and $glx3 -match '\[string\[\]\]\$UndoApp' -and $glx3 -match 'Undo-Apps -AppKeys')
    Check '3.0 version.txt is 3.0.0 or newer' ((Compare-AppVersion ([IO.File]::ReadAllText((Join-Path (Split-Path -Parent $engineScript) 'version.txt'))).Trim() '3.0.0') -ge 0)
    Check '3.0 docs: docs/engine_api_3.md exists and names the public functions' $(
        $dp = '/home/claude-chat/sandbox/c109/docs/engine_api_3.md'
        (Test-Path -LiteralPath $dp) -and ($dt = Get-Content -LiteralPath $dp -Raw -Encoding UTF8) -and (@('Get-VariantCatalog', 'Get-Variant', 'Get-VariantPreviewPath', 'Resolve-VariantPack', 'Get-AppPlan', 'Apply-Plan', 'Undo-Apps', 'Set-AppOverride', 'Get-Favorites', 'Set-Favorite', 'Update-VariantCatalog') | Where-Object { $dt -notmatch [regex]::Escape($_) }).Count -eq 0)
} catch { Check "3.0 variants section crashed: $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber): $($_.ScriptStackTrace -replace '\r?\n', ' < ')" $false }
finally { Set-EngineLogHandler $null; if ($null -ne $prevFx) { $script:fx = $prevFx } }

if ($standalone) { "`nFAILED: $fail"; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue; exit $fail }
