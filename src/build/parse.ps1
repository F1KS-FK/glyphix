param([string[]]$Files)
foreach ($f in $Files) {
  $t=$null;$e=$null
  [void][System.Management.Automation.Language.Parser]::ParseFile($f,[ref]$t,[ref]$e)
  "{0}: {1} errors" -f $f,$e.Count
  $e | % { "  L$($_.Extent.StartLineNumber): $($_.Message)" }
}
