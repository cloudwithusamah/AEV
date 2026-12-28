<#
.SYNOPSIS
    Read-only guard: fails the build if AEV could ever change a tenant.
.DESCRIPTION
    Reads AEV.ps1 as code (not as text) and fails on:
      - any permission AEV asks for that isn't read-only
      - any web request to Microsoft Graph or Azure that isn't GET, except the few POSTs that only read or send
      - any cmdlet that changes Entra ID, Intune, Exchange, SharePoint, Teams or Azure
    PowerShell inside strings is ignored: that is guidance AEV shows for you to copy, and AEV never runs it.
    Also checks the interface asks the app for nothing that writes. Works on Windows PowerShell 5.1 and PowerShell 7.
.EXAMPLE
    .\tests\Test-ReadOnly.ps1
#>
[CmdletBinding()]
param([string]$Path = (Join-Path (Split-Path -Parent $PSScriptRoot) 'AEV.ps1'))
$ErrorActionPreference = 'Stop'
$errs = $null; $tokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path $Path).Path, [ref]$tokens, [ref]$errs)
if ($errs.Count) { throw "AEV.ps1 has $($errs.Count) parse error(s): $($errs[0].Message)" }
$bad = New-Object System.Collections.Generic.List[string]
$fail = { param($node, $why) $bad.Add("line $($node.Extent.StartLineNumber): $why") }

# 1. Permissions. $Scopes and $AppOnlyScopes are the only lists AEV signs in with.
$scopeRx = '^[A-Za-z]+(\.[A-Za-z]+)*\.Read(Basic)?(\.[A-Za-z]+)*$'
foreach ($name in 'Scopes', 'AppOnlyScopes') {
    $as = $ast.Find({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$name" }, $true)
    if (-not $as) { $bad.Add("`$$name was not found, so its permissions could not be checked"); continue }
    foreach ($s in $as.Right.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] }, $true)) {
        if ($s.Value -notmatch $scopeRx) { & $fail $s "permission '$($s.Value)' is not read-only" }
    }
}

# 2. Commands
$changeVerbs = 'New|Set|Update|Remove|Add|Revoke|Disable|Enable|Invoke|Reset|Restart|Start|Stop|Clear|Grant|Confirm|Restore|Send|Sync|Move|Copy|Publish|Register|Unregister|Approve|Deny|Lock|Unlock|Assert'
$cloudRx = "^($changeVerbs)-(Mg|Az|AzureAD|Msol|SPO|PnP|Cs|EXO|EOP|Mailbox|MailUser|MailContact|MailboxPermission|RecipientPermission|DistributionGroup|UnifiedGroup|DynamicDistributionGroup|Team|TeamUser|TransportRule|InboxRule|InboundConnector|OutboundConnector|DkimSigningConfig|HostedOutboundSpamFilterPolicy|HostedContentFilterPolicy|Label|DlpCompliancePolicy|OrganizationConfig|OrganizationRelationship|CASMailbox|RemoteDomain|AcceptedDomain|ADUser|ADGroup|ADObject|ADComputer)"
# AEV's own functions, such as New-AzureConnectPage, only match by name: their contents are checked line by line anyway.
$own = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
$allowedCmd = @('Invoke-MgGraphRequest') + $own
# The only POSTs in AEV. Hunting and Resource Graph are queries, cost is a report, and the token calls are sign-in.
# sendMail runs only for a scheduled report you asked to be emailed. Webhooks go to the address you set.
$postOk = 'runHuntingQuery|/sendMail|Microsoft\.ResourceGraph/resources|Microsoft\.CostManagement/(query|forecast)|oauth2/v2\.0/token|/\$batch'
foreach ($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
    $n = "$($c.GetCommandName())"
    if ($n -match $cloudRx -and $n -notin $allowedCmd) { & $fail $c "$n could change the tenant" }
    if ($n -in 'Invoke-MgGraphRequest', 'Invoke-RestMethod', 'Invoke-WebRequest', 'Invoke-AzRestMethod') {
        $t = $c.Extent.Text
        if ($t -match '-Method\s+[''"]?(PATCH|PUT|DELETE)') { & $fail $c "$n with $($Matches[1])" }
        elseif ($t -match '-Method\s+[''"]?POST' -and $t -notmatch $postOk) {
            # the address may be in a variable: look at the function around it
            $f = $c.Parent; while ($f -and $f -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $f = $f.Parent }
            $scope = if ($f) { $f.Extent.Text } else { '' }
            if ("$($f.Name)" -notmatch 'Webhook|Alert|Notif' -and $scope -notmatch $postOk) { & $fail $c "$n POST to an address this test doesn't know: $($t.Substring(0, [math]::Min(110, $t.Length)))" }
        }
    }
}
# The helpers that wrap a request: every Post through them must be one of the known queries
foreach ($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and "$($n.GetCommandName())" -in 'Invoke-Graph', 'Invoke-Arm' }, $true)) {
    if ($c.Extent.Text -match "[\s'""]Post\b" -and $c.Extent.Text -notmatch $postOk) { & $fail $c "a Post this test doesn't know: $($c.Extent.Text)" }
}
# 3. Splatted methods and connections that ask for more
foreach ($h in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.HashtableAst] }, $true)) {
    foreach ($kv in $h.KeyValuePairs) {
        if ("$($kv.Item1.Extent.Text)" -notmatch '^[''"]?Method[''"]?$') { continue }
        $v = "$($kv.Item2.Extent.Text)"
        if ($v -match 'PATCH|PUT|DELETE') { & $fail $h "a request is built with $v" }
        elseif ($v -match '^\$' -and "$($h.KeyValuePairs | ForEach-Object { $_.Item1.Extent.Text })" -match 'Uri') {
            # fine only in a helper that refuses anything but Get and Post
            $f = $h.Parent; while ($f -and $f -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $f = $f.Parent }
            if ($f -and $f.Extent.Text.Contains("[ValidateSet('Get', 'Post')][string]" + '$Method')) { continue }
            & $fail $h "a request is built with a method in a variable ($v), so it can't be checked" }
    }
}
foreach ($t in $tokens) { if ($t.Kind -eq 'StringLiteral' -and $t.Value -match '^[A-Za-z.]+\.(ReadWrite|FullControl|PrivilegedOperations|Manage|EnableDisableAccount|RevokeSessions)(\.[A-Za-z]+)*$') {
        $line = $t.Extent.StartScriptPosition.Line
        if ($line -match 'Connect-MgGraph|\$Scopes|-Scopes') { $bad.Add("line $($t.Extent.StartLineNumber): asks for '$($t.Value)'") } } }

# 4. The interface
$uiDir = Join-Path (Split-Path -Parent (Resolve-Path $Path).Path) 'ui'
if (Test-Path $uiDir) {
    foreach ($f in Get-ChildItem $uiDir -Filter '*.js') {
        $js = Get-Content $f.FullName -Raw
        foreach ($m in [regex]::Matches($js, "type:\s*'(action|setActionsEnabled)'")) { $bad.Add("ui/$($f.Name): sends the message $($m.Value)") }
        if ($js -match "method:\s*['""](POST|PATCH|PUT|DELETE)") { $bad.Add("ui/$($f.Name): makes a $($Matches[1]) request") }
    }
}
if ($bad.Count) { $bad | ForEach-Object { Write-Host "FAIL $_" }; throw "Read-only guard: $($bad.Count) problem(s)." }
$scopeCount = @($ast.Find({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Scopes' }, $true).Right.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] }, $true)).Count
Write-Host "Read-only guard passed: $scopeCount permissions, all read-only, and nothing in AEV can change a tenant."
