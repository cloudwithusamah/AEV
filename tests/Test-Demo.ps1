#Requires -Version 5.1
<#
.SYNOPSIS
    Smoke test: builds a headless report from the built-in demo tenant and checks every view has data.
.DESCRIPTION
    Runs AEV.ps1 -Report -Demo, reads the JSON model and fails if the demo is empty or if sections
    that should always have sample data come back empty. Also writes HTML, Excel and the board
    one-pager so you can look at them. No sign-in or network access needed.
.EXAMPLE
    .\tests\Test-Demo.ps1
#>
[CmdletBinding()]
param([string]$OutputPath = (Join-Path $PSScriptRoot '..\out\demo'))

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
Get-ChildItem -Path $OutputPath -File -ErrorAction SilentlyContinue | Remove-Item -Force

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'AEV.ps1') -Report -Demo -AcceptTerms -Format 'Json,Html,Xlsx,Board' -OutputPath $OutputPath
if ($LASTEXITCODE -ne 0) { throw "AEV exited with code $LASTEXITCODE" }

$json = Get-ChildItem -Path $OutputPath -Filter '*.json' | Select-Object -First 1
if (-not $json) { throw 'No JSON report was written.' }
$m = Get-Content -Path $json.FullName -Raw | ConvertFrom-Json

# Sections that legitimately can be empty in the demo (nothing wrong = no rows).
$mayBeEmpty = @('DataGaps', 'Plugins', 'WhatIf', 'Compare')
$empty = New-Object System.Collections.Generic.List[string]
$total = 0
foreach ($p in $m.Pages) {
    foreach ($s in $p.Sections) {
        $total++
        $n = @($s.Rows).Count
        if ($n -eq 0 -and $mayBeEmpty -notcontains $s.Key) { $empty.Add("$($p.Name) / $($s.Title)$(if ($s.Error) { " - $($s.Error)" })") }
    }
}
$users = @(($m.Pages | Where-Object Name -eq 'Users').Sections | Where-Object Key -eq 'Users').Rows.Count
Write-Host "Tenant: $($m.TenantName)  Users: $users  Sections: $total  Empty: $($empty.Count)"
if ($empty.Count) { Write-Host 'Empty sections:'; $empty | ForEach-Object { Write-Host "  - $_" } }
if ($m.TenantName -ne 'Harbourline Group') { throw 'Demo tenant name missing - the demo data did not load.' }
if ($users -lt 300) { throw "Expected 300+ demo users, got $users." }
if ($empty.Count) { throw "$($empty.Count) section(s) are empty in the demo." }
Write-Host 'Demo smoke test passed.'
