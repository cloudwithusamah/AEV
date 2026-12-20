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

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'AEV.ps1') -Report -Demo -AcceptTerms -Format 'Json,Md,Html,Xlsx,Board' -OutputPath $OutputPath
if ($LASTEXITCODE -ne 0) { throw "AEV exited with code $LASTEXITCODE" }

$json = Get-ChildItem -Path $OutputPath -Filter '*.json' | Select-Object -First 1
if (-not $json) { throw 'No JSON report was written.' }
$x = Get-Content -Path $json.FullName -Raw | ConvertFrom-Json
if ($x.schema -ne 'aev-export' -or $x.schemaVersion -ne 2) { throw "JSON export has the wrong schema: '$($x.schema)' v$($x.schemaVersion)." }
if (-not $x.aevVersion -or -not $x.collected -or $null -eq $x.health.score) { throw 'JSON export is missing aevVersion, collected or health.' }
if (@($x.findings).Count -lt 20 -or -not $x.findings[0].why) { throw 'JSON export is missing findings with guidance (schema 2).' }
foreach ($k in 'AppleTokens', 'Renewals', 'EmailAuth', 'OversharingSites', 'SharingLinks', 'UnusedAdmins', 'DormantApps', 'CopilotReadiness', 'Frameworks', 'CyberEssentials', 'Scuba', 'ZeroTrust') { if (-not @($x.pages.sections | Where-Object { $_.key -eq $k -and $_.rowCount -gt 0 }).Count) { throw "2.0 section $k is missing or empty in the demo." } }
if ((Get-Content -Path $json.FullName -Raw) -match '"_[A-Za-z]') { throw 'JSON export contains internal (_) fields.' }
# Map the export back to the shape the checks below use.
$m = [pscustomobject]@{ TenantName = $x.tenant.name; Pages = @($x.pages | ForEach-Object { [pscustomobject]@{ Name = $_.name; Sections = @($_.sections | ForEach-Object { [pscustomobject]@{ Key = $_.key; Title = $_.title; Rows = @($_.rows); Error = $_.error } }) } }) }
foreach ($p in $x.pages) { foreach ($s in $p.sections) { if (@($s.rows).Count -ne $s.rowCount) { throw "rowCount does not match rows for $($p.name) / $($s.title)." } } }

$md = Get-ChildItem -Path $OutputPath -Filter '*.md' | Select-Object -First 1
if (-not $md) { throw 'No Markdown report was written.' }
$mdText = Get-Content -Path $md.FullName -Raw
if ($mdText -notmatch '(?m)^# Microsoft cloud estate report' -or $mdText -notmatch '(?m)^### Users\s*$' -or $mdText -notmatch '(?m)^\| --- \|') { throw 'Markdown report is missing its title, the Users section or tables.' }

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
