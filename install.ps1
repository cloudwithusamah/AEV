<#
.SYNOPSIS
    Downloads and installs the latest AEV (Azure Estate Viewer) release for the current user.
.DESCRIPTION
    - Downloads the zip from the latest GitHub release: AEV itself, its interface (ui) and the WebView2 files (lib)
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

Write-Host ''
Write-Host '  AEV - Azure Estate Viewer' -ForegroundColor Cyan
Write-Host '  Free, open source and read-only. An azureblog.co.uk project.' -ForegroundColor DarkGray
Write-Host ''

# The release zip holds everything AEV needs: the program, the interface (ui) and the WebView2 files (lib)
try { $release = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'AEV-installer' } }
catch { throw "The latest release could not be read from GitHub ($($_.Exception.Message)). Check the connection or proxy and try again, or download the zip from https://github.com/$repo/releases/latest" }
Write-Host "  Latest release: $($release.tag_name)"
$zipAsset = $release.assets | Where-Object { $_.name -like 'AEV-*.zip' } | Select-Object -First 1
$sumAsset = $release.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1
if (-not $zipAsset) { throw "Release $($release.tag_name) has no AEV zip. Download AEV from https://github.com/$repo/releases/latest" }

New-Item -ItemType Directory -Path $target -Force | Out-Null
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("aev-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$dest = Join-Path $target $file
try {
    $zip = Join-Path $tmp $zipAsset.name
    Write-Host "  Downloading $($zipAsset.name)..."
    Invoke-WebRequest $zipAsset.browser_download_url -OutFile $zip -UseBasicParsing

    $expected = $null
    if ($sumAsset) {
        Invoke-WebRequest $sumAsset.browser_download_url -OutFile (Join-Path $tmp 'SHA256SUMS.txt') -UseBasicParsing
        foreach ($line in Get-Content (Join-Path $tmp 'SHA256SUMS.txt')) {
            $parts = "$line".Trim() -split '\s+', 2
            if ($parts.Count -eq 2 -and $parts[1].TrimStart('*') -eq $zipAsset.name -and $parts[0] -match '^[0-9a-fA-F]{64}$') { $expected = $parts[0]; break }
        }
    }
    $actual = (Get-FileHash $zip -Algorithm SHA256).Hash
    if ($expected) {
        if ($actual -ne $expected.ToUpper()) { throw "Checksum mismatch for $($zipAsset.name). Expected $expected, got $actual. Nothing was installed." }
        Write-Host '  Checksum verified (SHA256).' -ForegroundColor Green
    } else {
        Write-Host "  No checksum published for $($zipAsset.name) in this release, skipping verification." -ForegroundColor Yellow
    }

    Get-Process -Name AEV -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $dest } | ForEach-Object {
        throw 'AEV is running. Close it and run the installer again to update.'
    }
    $new = Join-Path $tmp 'new'
    Expand-Archive -Path $zip -DestinationPath $new -Force
    if (-not (Test-Path (Join-Path $new $file))) { throw "$file is not in $($zipAsset.name). Nothing was installed." }
    Get-ChildItem $new -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

    # lib first: if AEV is open its files are locked, and stopping here leaves the old version whole
    foreach ($part in 'lib', 'ui') {
        $from = Join-Path $new $part; $to = Join-Path $target $part; $old = "$to.old"
        if (-not (Test-Path $from)) { continue }
        if (Test-Path $old) { Remove-Item $old -Recurse -Force -ErrorAction SilentlyContinue }
        try { if (Test-Path $to) { Move-Item $to $old -ErrorAction Stop } }
        catch { throw 'AEV looks open, so its files could not be replaced. Close it and run the installer again.' }
        try { Copy-Item $from $to -Recurse -Force -ErrorAction Stop }
        catch {
            Remove-Item $to -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path $old) { Move-Item $old $to -ErrorAction SilentlyContinue }
            throw "The $part folder could not be written: $($_.Exception.Message)"
        }
        if (Test-Path $old) { Remove-Item $old -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Copy-Item (Join-Path $new $file) $dest -Force
    Write-Host "  Installed to $target"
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
