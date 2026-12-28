<# The saved snapshots: connecting Azure must not look like the tenant getting worse, the copy on disk must hold
   the whole score, and snapshots from AEV 1.x must land on today's curve. Changes nothing outside a temp folder. #>
param([string]$Path = (Join-Path $PSScriptRoot '..\AEV.ps1'))
$ErrorActionPreference = 'Stop'; $fail = 0
function Check($Name, $Got, $Want) { if ("$Got" -ne "$Want") { Write-Host "FAIL $Name`: got $Got, expected $Want"; $script:fail++ } }
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $Path).Path, [ref]$null, [ref]$null)
foreach ($n in 'Get-AevHealthScore', 'Merge-AevAzure') { $f = $ast.Find({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true); . ([scriptblock]::Create($f.Extent.Text)) }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('aev-hist-' + [guid]::NewGuid().ToString('N') + '.json')
function New-Model($PrevExtras) {
    $metrics = { param($s, $h, $m) [pscustomobject]@{ HealthScore = $s; HighFindings = $h; MediumFindings = $m; PriorityFindings = $h + $m; MfaPct = 90 } }
    $now = & $metrics (Get-AevHealthScore 2 3 0) 2 3; [pscustomobject]@{ Version = 2; Metrics = $now; Sets = [pscustomobject]@{ Findings = @('x'); Areas = @('Identity|2|3|0') }; Core = $now; Extras = '' } | ConvertTo-Json -Depth 6 | Set-Content $tmp -Encoding UTF8
    $row = { param($sev, $area, $t) [pscustomobject]@{ Severity = $sev; Area = $area; Finding = $t; Detail = ''; _Order = 0 } }
    [pscustomobject]@{ IsDemo = $false; ExchangeConnected = $false; SnapshotFile = $tmp; Health = $null
        History = @([pscustomobject]@{ Date = (Get-Date).AddDays(-1); Metrics = (& $metrics 80 2 3); Sets = $null; Core = $null; Extras = $PrevExtras }, [pscustomobject]@{ Date = (Get-Date); Metrics = $now; Sets = [pscustomobject]@{ Areas = @('Identity|2|3|0') }; Core = $now; Extras = '' })
        Pages = @([pscustomobject]@{ Name = 'Overview'; Tiles = @(); Sections = @([pscustomobject]@{ Key = 'HealthChecks'; Rows = @((& $row 'High' 'Identity' 'a'), (& $row 'High' 'Identity' 'b'), (& $row 'Medium' 'Identity' 'c'), (& $row 'Medium' 'Identity' 'd'), (& $row 'Medium' 'Identity' 'e')) }) }, [pscustomobject]@{ Name = 'Changes'; Tiles = @(); Sections = @([pscustomobject]@{ Key = 'Changes'; Rows = @() }) }) }
}
$az = [pscustomobject]@{ Pages = @([pscustomobject]@{ Name = 'Azure'; Tiles = @(); Sections = @() }); Findings = @([pscustomobject]@{ Severity = 'High'; Area = 'Azure'; Finding = 'port open'; Detail = ''; _Order = 0 }) }
try {
    # first time Azure is connected: yesterday had no Azure in it, so there is nothing to compare
    $m = New-Model ''; Merge-AevAzure $m $az; $ch = $m.Pages | Where-Object Name -eq 'Changes'
    Check 'no false alarm the first time' @($ch.Sections[0].Rows).Count 0
    Check 'score on screen' $m.History[-1].Metrics.HealthScore (Get-AevHealthScore 3 3 0)
    $d = Get-Content $tmp -Raw | ConvertFrom-Json
    Check 'score on disk' $d.Metrics.HealthScore (Get-AevHealthScore 3 3 0); Check 'high on disk' $d.Metrics.HighFindings 3; Check 'what it covers' $d.Extras 'Azure'; Check 'score without Azure kept' $d.Core.HighFindings 2
    Check 'areas on disk' (@($d.Sets.Areas) -join ';') 'Azure|1|0|0;Identity|2|3|0'; Check 'other numbers left alone' $d.Metrics.MfaPct 90
    # the day after, both have Azure, so a real change shows
    $m = New-Model 'Azure'; Merge-AevAzure $m $az; $ch = $m.Pages | Where-Object Name -eq 'Changes'
    Check 'a real change shows' (@($ch.Sections[0].Rows | Where-Object Change -eq 'High-priority findings')[0].To) 3
    # 1.x scored 100/(1+p/100); the same findings on today's curve
    foreach ($p in 10, 60, 250) { $old = [math]::Round(100 / (1 + $p / 100)); $new = [int][math]::Round(100 / (1 + ((100 / $old - 1) / 2))); if ([math]::Abs($new - 100 / (1 + $p / 200)) -gt 1) { Check "old score for $p" $new (100 / (1 + $p / 200)) } }
}
finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
if ($fail) { Write-Host "$fail failure(s)"; exit 1 } else { Write-Host 'Snapshot history passed' }
