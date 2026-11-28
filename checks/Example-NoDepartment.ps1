<#
    AEV custom check example: licensed members with no department set.
    Useful when licences are charged back to departments.
#>
param($Context)

$missing = @($Context.Users | Where-Object { $_.Type -eq 'Member' -and $_.Enabled -and $_.Licences -gt 0 -and -not $_.Department })
if ($missing.Count -gt 0) {
    [pscustomobject]@{
        Severity = $(if ($missing.Count -gt 25) { 'Medium' } else { 'Low' })
        Area     = 'Licences'
        Finding  = "$($missing.Count) licensed user(s) have no department"
        Detail   = 'Department is used for licence charge-back and dynamic groups.'
    }
}
