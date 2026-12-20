#Requires -Version 5.1
<#
.SYNOPSIS
    Builds the Microsoft Store package (MSIX) from dist\AEV.exe.
.DESCRIPTION
    Produces dist\AEV-<version>-store.msix, unsigned, ready to upload to Partner Center (the Store signs it).
    The package carries the two PowerShell modules AEV needs, so the Store edition never downloads code.
    Identity values come from store\identity.json (copy them from Partner Center > Product identity).
.PARAMETER Version
    Three-part version. Defaults to $AppVersion in AEV.ps1. The package version is <Version>.0.
.PARAMETER TestSign
    Also writes dist\AEV-<version>-test.msix signed with a throwaway certificate, plus dist\AEV-test.cer,
    so the package can be installed on a test PC. Never upload the test package.
.EXAMPLE
    .\build\Build-Exe.ps1; .\store\Build-Msix.ps1 -TestSign
#>
[CmdletBinding()]
param([string]$Version, [switch]$TestSign)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$exe = Join-Path $dist 'AEV.exe'
if (-not (Test-Path $exe)) { throw 'dist\AEV.exe not found. Run build\Build-Exe.ps1 first.' }
if (-not $Version) {
    $Version = (Select-String -Path (Join-Path $root 'AEV.ps1') -Pattern "^\`$AppVersion\s*=\s*'([^']+)'" | Select-Object -First 1).Matches[0].Groups[1].Value
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version '$Version' must look like 1.4.1" }
$id = Get-Content (Join-Path $PSScriptRoot 'identity.json') -Raw | ConvertFrom-Json
$placeholder = ("$($id.Name)" -like 'CHANGE-ME*')
if ($placeholder) { Write-Warning 'store\identity.json still has placeholder values. This package is fine for testing but Partner Center will reject it.' }

function Get-SdkTool {
    param([string]$Name)
    $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $hit = Get-ChildItem -Path $kits -Filter $Name -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like '*\x64\*' } | Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $hit) { throw "$Name not found. Install the Windows SDK (winget install Microsoft.WindowsSDK.10.0.26100)." }
    $hit.FullName
}
$makeappx = Get-SdkTool 'makeappx.exe'
$makepri = Get-SdkTool 'makepri.exe'

$stage = Join-Path $dist 'msix'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item $exe $stage
foreach ($f in 'LICENSE', 'TERMS.md', 'PRIVACY.md', 'CHANGELOG.md') { Copy-Item (Join-Path $root $f) $stage }
Copy-Item (Join-Path $PSScriptRoot 'Assets') (Join-Path $stage 'Assets') -Recurse
# 2.0 interface: the ui folder and the WebView2 SDK files (build\Get-WebView2.ps1)
Copy-Item (Join-Path $root 'ui') (Join-Path $stage 'ui') -Recurse
Copy-Item (Join-Path $root 'lib') (Join-Path $stage 'lib') -Recurse

# The modules AEV would otherwise install from the PowerShell Gallery on first use.
$mods = Join-Path $stage 'Modules'
New-Item -ItemType Directory -Path $mods | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$notices = @('AEV for the Microsoft Store includes these PowerShell modules, unmodified, from the PowerShell Gallery:', '')
foreach ($m in 'Microsoft.Graph.Authentication', 'Az.Accounts') {
    Save-Module -Name $m -Path $mods -Force
    $info = Get-ChildItem (Join-Path $mods $m) -Directory | Select-Object -First 1
    $lic = ''; try { $lic = "$((Find-Module -Name $m -RequiredVersion $info.Name).LicenseUri)" } catch { }
    $notices += "$m $($info.Name) - Copyright (c) Microsoft Corporation - licence: $lic"
    Write-Host "Bundled $m $($info.Name)"
}
# makeappx refuses a few file names; none are needed at run time
Get-ChildItem $mods -Recurse -Force -File | Where-Object { $_.Name -in '[Content_Types].xml', '.signature.p7s' -or $_.Extension -eq '.nupkg' } | Remove-Item -Force
Set-Content -Path (Join-Path $stage 'THIRD-PARTY-NOTICES.txt') -Value $notices -Encoding ASCII

$manifest = Get-Content (Join-Path $PSScriptRoot 'AppxManifest.xml') -Raw
$esc = { param($t) [System.Security.SecurityElement]::Escape("$t") }
$manifest = $manifest.Replace('__NAME__', (& $esc $id.Name)).Replace('__PUBLISHER__', (& $esc $id.Publisher)).Replace('__VERSION__', "$Version.0")
$manifest = $manifest.Replace('__DISPLAYNAME__', (& $esc $id.DisplayName)).Replace('__PUBLISHERDISPLAYNAME__', (& $esc $id.PublisherDisplayName))
[IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, (New-Object Text.UTF8Encoding($false)))

# resources.pri lets Windows pick the right logo size for the taskbar, Start and the Store
$cfg = Join-Path $dist 'priconfig.xml'
& $makepri createconfig /cf $cfg /dq en-GB /pv 10.0.0 /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw "makepri createconfig failed ($LASTEXITCODE)" }
[xml]$px = Get-Content $cfg -Raw
foreach ($node in @($px.resources.packaging)) { if ($node) { [void]$px.resources.RemoveChild($node) } }   # one resources.pri, no per-scale split
$px.Save($cfg)
& $makepri new /pr $stage /cf $cfg /mn (Join-Path $stage 'AppxManifest.xml') /of (Join-Path $stage 'resources.pri') /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw "makepri new failed ($LASTEXITCODE)" }

$out = Join-Path $dist "AEV-$Version-store.msix"
if (Test-Path $out) { Remove-Item $out -Force }
& $makeappx pack /d $stage /p $out /o | Select-Object -Last 3 | ForEach-Object { Write-Host $_ }
if ($LASTEXITCODE -ne 0) { throw "makeappx pack failed ($LASTEXITCODE)" }
Write-Host ("Built {0} ({1:N1} MB){2}" -f $out, ((Get-Item $out).Length / 1MB), $(if ($placeholder) { ' - PLACEHOLDER IDENTITY, test only' } else { '' }))

if ($TestSign) {
    $signtool = Get-SdkTool 'signtool.exe'
    $cert = New-SelfSignedCertificate -Type Custom -Subject $id.Publisher -KeyUsage DigitalSignature -FriendlyName 'AEV package test (throwaway)' `
        -CertStoreLocation 'Cert:\CurrentUser\My' -NotAfter (Get-Date).AddDays(30) -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
    $test = Join-Path $dist "AEV-$Version-test.msix"
    Copy-Item $out $test -Force
    & $signtool sign /fd SHA256 /sha1 $cert.Thumbprint $test | Select-Object -Last 2 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "signtool failed ($LASTEXITCODE)" }
    Export-Certificate -Cert $cert -FilePath (Join-Path $dist 'AEV-test.cer') | Out-Null
    Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -Force
    Write-Host "Test package: $test (trust dist\AEV-test.cer in Local Machine > Trusted People first)"
}
Remove-Item $stage -Recurse -Force
Remove-Item $cfg -Force -ErrorAction SilentlyContinue
