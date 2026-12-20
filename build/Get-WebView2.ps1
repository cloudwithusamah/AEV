#Requires -Version 5.1
<#
.SYNOPSIS
    Downloads the WebView2 SDK assemblies AEV 2.0 needs into lib\webview2.
.DESCRIPTION
    AEV draws its 2.0 interface with Microsoft Edge WebView2. The runtime is part of Windows 11 and
    comes with Edge on Windows 10; only the two small .NET wrapper DLLs and the loader ship with AEV.
    The version is pinned so every build is the same. The files are signed by Microsoft.
#>
[CmdletBinding()]
param([string]$Version = '1.0.4402.50')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'lib\webview2'
$tmp = Join-Path ([IO.Path]::GetTempPath()) "aev-wv2-$Version"
New-Item -ItemType Directory -Path $tmp, $out -Force | Out-Null
$pkg = Join-Path $tmp 'webview2.zip'
Invoke-WebRequest -Uri "https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/$Version" -OutFile $pkg -UseBasicParsing
Expand-Archive -Path $pkg -DestinationPath (Join-Path $tmp 'x') -Force
Copy-Item (Join-Path $tmp 'x\lib\net462\Microsoft.Web.WebView2.Core.dll'), (Join-Path $tmp 'x\lib\net462\Microsoft.Web.WebView2.Wpf.dll') -Destination $out -Force
foreach ($a in 'win-x64', 'win-x86') {
    $d = Join-Path $out "runtimes\$a\native"; New-Item -ItemType Directory -Path $d -Force | Out-Null
    Copy-Item (Join-Path $tmp "x\runtimes\$a\native\WebView2Loader.dll") -Destination $d -Force
}
foreach ($f in Get-ChildItem $out -Recurse -Filter *.dll) {
    $sig = Get-AuthenticodeSignature $f.FullName
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft') { throw "$($f.Name) is not signed by Microsoft ($($sig.Status))." }
}
Write-Host "WebView2 $Version SDK files are in $out"
