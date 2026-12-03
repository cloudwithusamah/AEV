<#
.SYNOPSIS
    Downloads and installs the latest AEV (Azure Estate Viewer) release for the current user.
.DESCRIPTION
    - Downloads AEV.exe (or AEV.ps1 with -Script) from the latest GitHub release
    - Checks it against the release's SHA256SUMS.txt and stops if it doesn't match
    - Installs to %LOCALAPPDATA%\Programs\AEV (no admin rights needed)
    - Adds a Start menu shortcut, and optionally a desktop shortcut
    Run it again at any time to update.
.PARAMETER Script
    Install AEV.ps1 instead of AEV.exe. The shortcut runs it with Windows PowerShell, which avoids the
    SmartScreen prompt for unsigned executables.
.PARAMETER Desktop
    Also add a desktop shortcut.
.PARAMETER NoLaunch
    Don't start AEV when the install finishes.
.EXAMPLE
    irm https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1 | iex
.EXAMPLE
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1))) -Script -Desktop
.LINK
    https://azureblog.co.uk/aev/
#>
[CmdletBinding()]
param([switch]$Script, [switch]$Desktop, [switch]$NoLaunch)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is far faster without the progress bar in Windows PowerShell 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$repo   = 'cloudwithusamah/AEV'
$file   = if ($Script) { 'AEV.ps1' } else { 'AEV.exe' }
$target = Join-Path $env:LOCALAPPDATA 'Programs\AEV'
$base   = "https://github.com/$repo/releases/latest/download"

Write-Host ''
Write-Host '  AEV - Azure Estate Viewer' -ForegroundColor Cyan
Write-Host '  Free, open source and read-only. An azureblog.co.uk project.' -ForegroundColor DarkGray
Write-Host ''

try {
    $release = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'AEV-installer' }
    Write-Host "  Latest release: $($release.tag_name)"
} catch { Write-Host '  Latest release: (could not read the version, continuing)' -ForegroundColor DarkGray }

New-Item -ItemType Directory -Path $target -Force | Out-Null
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("aev-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    Write-Host "  Downloading $file..."
    Invoke-WebRequest "$base/$file" -OutFile (Join-Path $tmp $file) -UseBasicParsing
    Invoke-WebRequest "$base/SHA256SUMS.txt" -OutFile (Join-Path $tmp 'SHA256SUMS.txt') -UseBasicParsing

    $expected = $null
    foreach ($line in Get-Content (Join-Path $tmp 'SHA256SUMS.txt')) {
        $parts = "$line".Trim() -split '\s+', 2
        if ($parts.Count -eq 2 -and $parts[1].TrimStart('*') -eq $file -and $parts[0] -match '^[0-9a-fA-F]{64}$') { $expected = $parts[0]; break }
    }
    $actual = (Get-FileHash (Join-Path $tmp $file) -Algorithm SHA256).Hash
    if ($expected) {
        if ($actual -ne $expected.ToUpper()) { throw "Checksum mismatch for $file. Expected $expected, got $actual. Nothing was installed." }
        Write-Host '  Checksum verified (SHA256).' -ForegroundColor Green
    } else {
        Write-Host "  No checksum published for $file in this release, skipping verification." -ForegroundColor Yellow
    }

    $dest = Join-Path $target $file
    Get-Process -Name AEV -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $dest } | ForEach-Object {
        throw 'AEV is running. Close it and run the installer again to update.'
    }
    Copy-Item (Join-Path $tmp $file) $dest -Force
    Unblock-File $dest
    Write-Host "  Installed to $dest"
}
finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }

# Shortcuts
$shell = New-Object -ComObject WScript.Shell
function New-AevShortcut([string]$Path) {
    $lnk = $shell.CreateShortcut($Path)
    if ($Script) {
        $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dest`""
        $lnk.IconLocation = "$(Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'),0"
    } else {
        $lnk.TargetPath = $dest
        $lnk.IconLocation = "$dest,0"
    }
    $lnk.WorkingDirectory = $target
    $lnk.Description = 'AEV - Azure Estate Viewer'
    $lnk.Save()
}
$programs = [Environment]::GetFolderPath('Programs')
New-AevShortcut (Join-Path $programs 'AEV - Azure Estate Viewer.lnk')
Write-Host '  Added to the Start menu.'
if ($Desktop) {
    New-AevShortcut (Join-Path ([Environment]::GetFolderPath('Desktop')) 'AEV - Azure Estate Viewer.lnk')
    Write-Host '  Added a desktop shortcut.'
}

Write-Host ''
Write-Host '  Done. Run this command again at any time to update.' -ForegroundColor Green
Write-Host ''
if (-not $NoLaunch) {
    if ($Script) { Start-Process (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dest`"" }
    else { Start-Process $dest }
}
