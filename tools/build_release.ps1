#requires -Version 5.1
<#
Nexa Macro release packager (Nexa Macro v3.0.0).

Builds dist\NexaMacro-v<version>.zip from the tracked files of the NexaMacro git
repository plus new files that are not ignored (user settings\* and dist\ are kept out),
checks that the files a user needs are inside, and writes a SHA256 file.

Usage (from the NexaMacro folder):
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\build_release.ps1
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$main = Join-Path $root 'submacros\nexa_macro.ahk'
if (-not (Test-Path -LiteralPath $main)) { throw "Main script not found: $main" }
$m = Select-String -LiteralPath $main -Pattern 'VersionID\s*:=\s*"([0-9]+\.[0-9]+\.[0-9]+)"' | Select-Object -First 1
if (-not $m) { throw 'VersionID not found in submacros\nexa_macro.ahk' }
$version = $m.Matches[0].Groups[1].Value

$dist = Join-Path $root 'dist'
if (-not (Test-Path -LiteralPath $dist)) { New-Item -ItemType Directory -Path $dist | Out-Null }
$zip = Join-Path $dist ("NexaMacro-v{0}.zip" -f $version)
$sha = $zip + '.sha256'
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
if (Test-Path -LiteralPath $sha) { Remove-Item -LiteralPath $sha -Force }

# Tracked files + new files that are not ignored; user settings and build output stay out.
$files = @(& git -C $root ls-files --cached --others --exclude-standard)
if ($LASTEXITCODE -ne 0 -or $files.Count -eq 0) { throw 'git ls-files failed; run this inside the NexaMacro git repository.' }
$list = New-Object System.Collections.Generic.List[string]
foreach ($f in $files) {
    $rel = $f -replace '\\', '/'
    if ($rel -eq '') { continue }
    if ($rel.StartsWith('dist/') -or $rel.StartsWith('.github/') -or $rel.StartsWith('.git')) { continue }
    $full = Join-Path $root ($rel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
    $list.Add($rel)
}
if ($list.Count -eq 0) { throw 'No files to package.' }

# Build the zip with a NexaMacro/ prefix.
$fs = [System.IO.File]::Open($zip, [System.IO.FileMode]::CreateNew)
try {
    $arch = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create, $false)
    try {
        foreach ($rel in $list) {
            $full = Join-Path $root ($rel -replace '/', '\')
            $entryName = 'NexaMacro/' + $rel
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($arch, $full, $entryName, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    } finally { $arch.Dispose() }
} finally { $fs.Dispose() }

# Verify the files a user needs are inside the zip.
$required = @('START.bat', 'submacros/nexa_macro.ahk', 'submacros/AutoHotkey32.exe', 'submacros/AutoHotkey64.exe', 'lib/nxai_model.ini', 'lib/nxai_knowledge.ini', 'lib/nxai_learned.ini', 'lib/nxai_sweep_learned.ini', 'patterns/NxAI-Sweep.ahk', 'README.md', 'NXAI.md', 'LICENSE.md', 'CHANGELOG.md', 'docs/COMPARE.md')
$zipRead = [System.IO.Compression.ZipFile]::OpenRead($zip)
try {
    $names = @{}
    foreach ($e in $zipRead.Entries) { $names[$e.FullName] = $e.Length }
} finally { $zipRead.Dispose() }
$missing = @()
foreach ($r in $required) { if (-not $names.ContainsKey('NexaMacro/' + $r)) { $missing += $r } }
if ($missing.Count -gt 0) { throw ('Release zip is missing: ' + ($missing -join ', ')) }
$leak = @($names.Keys | Where-Object { $_ -match '^NexaMacro/settings/' })
if ($leak.Count -gt 0) { throw 'User settings leaked into the release zip.' }

$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
# LF line ending so that "sha256sum -c" works in Git Bash and on Linux/macOS.
[System.IO.File]::WriteAllText($sha, ("{0}  {1}`n" -f $hash, (Split-Path $zip -Leaf)), [System.Text.Encoding]::ASCII)
$size = [math]::Round((Get-Item -LiteralPath $zip).Length / 1KB, 1)
Write-Output ("Release:   {0}" -f $zip)
Write-Output ("Version:   {0}" -f $version)
Write-Output ("Files:     {0}" -f $list.Count)
Write-Output ("Size:      {0} KB" -f $size)
Write-Output ("SHA256:    {0}" -f $hash)
Write-Output ("Hash file: {0}" -f $sha)
