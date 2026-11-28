#Requires -Version 5.1
<#
.SYNOPSIS
    Builds dist\AEV.exe from AEV.ps1 using ps2exe.
.PARAMETER Version
    Version to stamp on the exe. Defaults to $AppVersion in AEV.ps1.
.EXAMPLE
    .\build\Build-Exe.ps1
#>
[CmdletBinding()]
param([string]$Version)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src  = Join-Path $root 'AEV.ps1'
$icon = Join-Path $root 'assets\aev.ico'
$dist = Join-Path $root 'dist'

if (-not $Version) {
    $match = Select-String -Path $src -Pattern "^\`$AppVersion\s*=\s*'([^']+)'" | Select-Object -First 1
    if (-not $match) { throw 'Could not read $AppVersion from AEV.ps1.' }
    $Version = $match.Matches[0].Groups[1].Value
}

if (-not (Get-Module -ListAvailable -Name ps2exe)) {
    Install-Module ps2exe -Scope CurrentUser -Force
}
Import-Module ps2exe

New-Item -ItemType Directory -Path $dist -Force | Out-Null
$out = Join-Path $dist 'AEV.exe'

Invoke-ps2exe -inputFile $src -outputFile $out -iconFile $icon `
    -noConsole -STA `
    -title 'AEV - Azure Estate Viewer' `
    -description 'Azure Estate Viewer - all-in-one Microsoft cloud estate dashboard' `
    -product 'AEV' -company 'azureblog.co.uk' `
    -copyright "(c) $(Get-Date -Format yyyy) Usamah Ali, azureblog.co.uk. MIT License." `
    -version $Version

Write-Host "Built $out (v$Version)"
