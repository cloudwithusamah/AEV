#Requires -Version 5.1
<#
.SYNOPSIS
    Packages dist\AEV-<version>.zip (exe, script, docs, sample checks) plus sample demo reports and checksums.
.DESCRIPTION
    Run after Build-Exe.ps1 (and optionally tests\Test-Demo.ps1, whose demo reports are included).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Path $dist -Force | Out-Null
$version = (Select-String -Path (Join-Path $root 'AEV.ps1') -Pattern "^\`$AppVersion\s*=\s*'([^']+)'" | Select-Object -First 1).Matches[0].Groups[1].Value

$stage = Join-Path $dist "AEV-$version"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null
foreach ($f in 'AEV.ps1', 'README.md', 'LICENSE', 'CHANGELOG.md', 'SECURITY.md', 'TERMS.md', 'PRIVACY.md') { Copy-Item (Join-Path $root $f) $stage }
if (Test-Path (Join-Path $dist 'AEV.exe')) { Copy-Item (Join-Path $dist 'AEV.exe') $stage }
Copy-Item (Join-Path $root 'docs') (Join-Path $stage 'docs') -Recurse
Copy-Item (Join-Path $root 'checks') (Join-Path $stage 'checks') -Recurse
Copy-Item (Join-Path $root 'assets') (Join-Path $stage 'assets') -Recurse
Copy-Item (Join-Path $root 'ui') (Join-Path $stage 'ui') -Recurse
Copy-Item (Join-Path $root 'lib') (Join-Path $stage 'lib') -Recurse

$demo = Join-Path $root 'out\demo'
if (Test-Path $demo) {
    $html = Get-ChildItem $demo -Filter '*.html' | Where-Object { $_.Name -notlike '*-board.html' } | Select-Object -First 1
    $board = Get-ChildItem $demo -Filter '*-board.pdf' | Select-Object -First 1
    if ($html) { Copy-Item $html.FullName (Join-Path $dist 'AEV-demo-report.html') }
    if ($board) { Copy-Item $board.FullName (Join-Path $dist 'AEV-demo-board.pdf') }
}

$zip = Join-Path $dist "AEV-$version.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip
Remove-Item $stage -Recurse -Force
Copy-Item (Join-Path $root 'AEV.ps1') (Join-Path $dist 'AEV.ps1') -Force   # released on its own too, so it's in SHA256SUMS

$sums = Get-ChildItem $dist -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | ForEach-Object { '{0}  {1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $_.Name }
Set-Content -Path (Join-Path $dist 'SHA256SUMS.txt') -Value $sums -Encoding ASCII
Write-Host "Packaged $zip"
