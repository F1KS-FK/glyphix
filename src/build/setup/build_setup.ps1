# Компиляция GlyphixSetup.exe Roslyn'ом из pwsh (Linux, без Windows/mono/dotnet SDK).
#   tools/pwsh/pwsh -NoProfile -File work/build/setup/build_setup.ps1 [-Out <exe>]
# Нужны: Microsoft.CodeAnalysis*.dll рядом с pwsh и референс-сборки .NET Framework 4.8 в setup/refs/ (скачиваются при первом запуске).
param(
    [string]$Out = ''
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$repo = [IO.Path]::GetFullPath((Join-Path $here '..\..\repo'))
if (-not $Out) { $Out = Join-Path $repo 'GlyphixSetup.exe' }
$refDir = Join-Path $here 'refs'
$pwshDir = Split-Path -Parent ([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)

# 1) референс-сборки net48 (nuget microsoft.netframework.referenceassemblies.net48) - не в репозиторий
$refNames = @('mscorlib', 'System', 'System.Core', 'System.Drawing', 'System.Windows.Forms', 'System.Management')
$pkgVer = '1.0.3'
$pkgSha = '8a7e348538e7eb91351696911689f49e3d4f63f8bab517432bbe159b8b1104a2'
if (@($refNames | Where-Object { -not (Test-Path (Join-Path $refDir ($_ + '.dll'))) }).Count -gt 0) {
    New-Item -ItemType Directory -Force -Path $refDir | Out-Null
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('net48ref_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $pkg = Join-Path $tmp 'ra.nupkg'
        $url = "https://api.nuget.org/v3-flatcontainer/microsoft.netframework.referenceassemblies.net48/$pkgVer/microsoft.netframework.referenceassemblies.net48.$pkgVer.nupkg"
        Invoke-WebRequest -Uri $url -OutFile $pkg -UseBasicParsing
        $h = (Get-FileHash -LiteralPath $pkg -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($h -ne $pkgSha) { throw "sha256 of the reference package differs: $h" }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($pkg)
        try {
            foreach ($n in $refNames) {
                $e = $zip.GetEntry("build/.NETFramework/v4.8/$n.dll")
                if (-not $e) { throw "missing in package: $n.dll" }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $refDir ($n + '.dll')), $true)
            }
        } finally { $zip.Dispose() }
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

# 2) Roslyn
foreach ($dll in @('System.Collections.Immutable.dll', 'System.Reflection.Metadata.dll', 'Microsoft.CodeAnalysis.dll', 'Microsoft.CodeAnalysis.CSharp.dll')) {
    $p = Join-Path $pwshDir $dll
    if (-not (Test-Path $p)) { throw "not found next to pwsh: $dll" }
    try { Add-Type -Path $p -ErrorAction Stop } catch [System.Reflection.ReflectionTypeLoadException] { } catch { if ($_.Exception.Message -notmatch 'already') { throw } }
}
$CA = 'Microsoft.CodeAnalysis'

$sources = @('SetupCore.cs', 'GlyphixSetup.cs') | ForEach-Object { Join-Path $here $_ }
$parse = New-Object "$CA.CSharp.CSharpParseOptions" ([Microsoft.CodeAnalysis.CSharp.LanguageVersion]::CSharp7_3)
$trees = New-Object 'System.Collections.Generic.List[Microsoft.CodeAnalysis.SyntaxTree]'
foreach ($s in $sources) {
    $text = [IO.File]::ReadAllText($s, [Text.Encoding]::UTF8)
    $trees.Add([Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($text, $parse, ('/src/' + (Split-Path -Leaf $s)), [Text.Encoding]::UTF8))
}
$refs = New-Object 'System.Collections.Generic.List[Microsoft.CodeAnalysis.MetadataReference]'
foreach ($n in $refNames) { $refs.Add([Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile((Join-Path $refDir ($n + '.dll')))) }

$opts = New-Object 'Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions' ([Microsoft.CodeAnalysis.OutputKind]::WindowsApplication)
$opts = $opts.WithOptimizationLevel([Microsoft.CodeAnalysis.OptimizationLevel]::Release)
$opts = $opts.WithPlatform([Microsoft.CodeAnalysis.Platform]::AnyCpu)
$opts = $opts.WithDeterministic($true)
$opts = $opts.WithAllowUnsafe($false)
$opts = $opts.WithGeneralDiagnosticOption([Microsoft.CodeAnalysis.ReportDiagnostic]::Default)
$opts = $opts.WithMainTypeName('Glyphix.Setup.Program')
$comp = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('GlyphixSetup', $trees, $refs, $opts)

# 3) ресурсы: app.png (логотип в окне), манифест, иконка, версия
$png = Join-Path $repo 'app\assets\app.png'
$ico = Join-Path $repo 'app\assets\app.ico'
$manifest = Join-Path $here 'app.manifest'
$pngBytes = [IO.File]::ReadAllBytes($png)
$resFn = [Func[IO.Stream]] { New-Object IO.MemoryStream (, $pngBytes) }
$mres = [Microsoft.CodeAnalysis.ResourceDescription]::new('Glyphix.Setup.app.png', $resFn, $true)
$resList = New-Object 'System.Collections.Generic.List[Microsoft.CodeAnalysis.ResourceDescription]'
$resList.Add($mres)
$manStream = [IO.File]::OpenRead($manifest)
$icoStream = [IO.File]::OpenRead($ico)
try {
    $win32 = $comp.CreateDefaultWin32Resources($true, $false, $manStream, $icoStream)
    $peStream = New-Object IO.MemoryStream
    $res = $comp.Emit($peStream, $null, $null, $win32, $resList, $null)
} finally { $manStream.Dispose(); $icoStream.Dispose() }

$errs = @($res.Diagnostics | Where-Object { $_.Severity -eq 'Error' })
$warns = @($res.Diagnostics | Where-Object { $_.Severity -eq 'Warning' })
foreach ($w in $warns) { Write-Host ("warning: " + $w.ToString()) -ForegroundColor Yellow }
if (-not $res.Success) {
    foreach ($e in $errs) { Write-Host ("error: " + $e.ToString()) -ForegroundColor Red }
    throw "compilation failed ($($errs.Count) errors)"
}
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
[IO.File]::WriteAllBytes($Out, $peStream.ToArray())
$sha = (Get-FileHash -LiteralPath $Out -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host ("built {0}  {1} bytes  sha256 {2}" -f $Out, (Get-Item $Out).Length, $sha)
