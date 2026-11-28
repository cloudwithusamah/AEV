<#
    AEV custom check example.
    Copy this file into %APPDATA%\AEV\checks (Settings > Custom checks > Open checks folder).
    Every .ps1 there runs after each refresh and receives -Context with:
      Data               raw Microsoft Graph results, keyed by step name (e.g. $Context.Data['Users'])
      Users, Devices     the processed tables you see in AEV
      Roles, ConditionalAccess, Licences, Settings
    Return objects with Severity (High, Medium, Low, Info), Area, Finding and Detail.
    Checks run with your own permissions - keep them read-only.
#>
param($Context)

$contractors = @($Context.Users | Where-Object { $_.JobTitle -match 'contractor|consultant|temp' -and $_.Type -eq 'Member' -and $_.Enabled })
if ($contractors.Count) {
    [pscustomobject]@{
        Severity = 'Low'
        Area     = 'Users'
        Finding  = "$($contractors.Count) contractor(s) have full member accounts"
        Detail   = 'Consider guest accounts, an expiry date, or regular access reviews: ' + (($contractors | Select-Object -First 5 -ExpandProperty UPN) -join ', ')
    }
}
