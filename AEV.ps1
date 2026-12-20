#Requires -Version 5.1
<#
.SYNOPSIS
    AEV - Azure Estate Viewer. An all-in-one, read-only dashboard for your Microsoft cloud estate.

.DESCRIPTION
    AEV signs in with your own work account (delegated, read-only Microsoft Graph permissions),
    reads your tenant in the background and presents it as a native-feeling Windows app:

      Overview        - headline tiles, automated health checks, data gaps
      Users           - members, guests, disabled, inactive, licence waste
      Licences        - purchased vs assigned, waste on disabled/inactive accounts
      Security        - Secure Score + improvement actions, open alerts, risky users
      Identity        - MFA registration, Conditional Access, privileged roles (incl. PIM)
      Devices         - Intune devices, compliance, stale devices, Windows 10/11 releases
      Groups & Teams  - group types, Teams, ownerless groups
      Apps & SSO      - expiring app secrets/certificates, SAML signing certificates
      Service Health  - service status, open incidents/advisories, Message centre
      Usage & Storage - active users per service, mailbox/OneDrive/SharePoint storage
      Tenant          - organisation details, domains, directory sync

    Nothing in the tenant is changed. Data only travels between your PC and Microsoft Graph.

.PARAMETER TenantId
    Tenant ID or domain to sign in to. Overrides the value saved in Settings.

.PARAMETER ClientId
    Client ID of your own Entra app registration (public client). Overrides Settings.
    If neither is set, the "Microsoft Graph Command Line Tools" app is used.

.PARAMETER InactiveDays
    Days without a sign-in before an account counts as inactive. Overrides Settings (default 90).

.PARAMETER StaleDeviceDays
    Days without an Intune check-in before a device counts as stale. Overrides Settings (default 30).

.PARAMETER CredentialExpiryDays
    Warning window for app secrets/certificates and SAML certificates. Overrides Settings (default 60).

.EXAMPLE
    .\AEV.ps1

.EXAMPLE
    .\AEV.ps1 -TenantId contoso.onmicrosoft.com -InactiveDays 60

.EXAMPLE
    .\AEV.ps1 -Report -Format Html,Pdf,Xlsx -OutputPath D:\Reports
    Headless: signs in, collects, writes the reports and exits. No window.

.EXAMPLE
    .\AEV.ps1 -Report -TenantId <tenant-id> -ClientId <app-id> -CertificateThumbprint <thumbprint> -MailTo it@contoso.com -MailFrom reports@contoso.com
    Unattended (for a scheduled task): app-only sign-in with a certificate, then emails the report.

.PARAMETER Report
    Run without the UI: collect, write reports to -OutputPath (default Documents\AEV Reports) and exit.

.PARAMETER Format
    Report formats for -Report: Html, Pdf (needs Microsoft Edge), Xlsx, Csv, Json, Md, Board. Default Html.
    Json is a stable, versioned format (schema 'aev-export') for pipelines. JsonRaw writes AEV's internal
    model as before; its structure can change between releases.

.PARAMETER CertificateThumbprint
    App-only sign-in for -Report using a certificate in your certificate store. Needs -TenantId and -ClientId,
    and the app registration needs the equivalent application permissions.

.PARAMETER MailTo
    Email the report (Graph sendMail) to these addresses after -Report. Needs Mail.Send.

.PARAMETER MailFrom
    Mailbox to send from. Required for app-only sign-in; optional for interactive sign-in.

.PARAMETER SelfTest
    With -Demo: builds every page, dashboard and dialog against the demo tenant, then exits with 0 if all
    of it worked and 1 if anything failed. Used by the project's automated checks.
.PARAMETER ManagedIdentity
    For -Report in Azure (Automation runbook, Function or VM): sign in with the resource's managed identity
    instead of a user or certificate. Experimental.
.PARAMETER Only
    For -Report. 'Credentials' writes only the expiring secrets and certificates report (app registrations,
    SAML signing certificates and Azure Key Vault). Default is 'All'.
.PARAMETER AcceptTerms
    Accepts the AEV Terms of Use (TERMS.md) without showing the dialog. Use it for scheduled -Report runs
    and managed deployments where the person deploying AEV has read and accepted the terms on behalf of users.
.PARAMETER Demo
    Open AEV on the built-in demo tenant (a fictional company with realistic sample data, including an
    Azure and Azure Arc estate). No sign-in or Graph module needed. Works with -Report too.

.LINK
    https://github.com/cloudwithusamah/AEV

.NOTES
    Requires Windows 10/11, Windows PowerShell 5.1 or PowerShell 7+, and the
    Microsoft.Graph.Authentication module (AEV offers to install it).
    Licensed under the MIT License. Not affiliated with or endorsed by Microsoft.
#>
[CmdletBinding()]
param(
    [string]$TenantId,
    [string]$ClientId,
    [ValidateRange(7, 730)][int]$InactiveDays = 90,
    [ValidateRange(1, 365)][int]$StaleDeviceDays = 30,
    [ValidateRange(7, 365)][int]$CredentialExpiryDays = 60,
    [switch]$Report,
    [string]$OutputPath,
    [string[]]$Format = @('Html'),
    [string]$CertificateThumbprint,
    [string[]]$MailTo,
    [string]$MailFrom,
    [switch]$Demo,
    [switch]$AcceptTerms,
    [switch]$ManagedIdentity,
    [switch]$SelfTest,
    [ValidateSet('All', 'Credentials')][string]$Only = 'All',
    [switch]$ClassicUI
)

# Packaged .exe without a console (ps2exe -noConsole) turns console output into message boxes, which would
# block a scheduled task. In report mode, send that output to the log file instead.
if ($Report -and $Host.Name -like '*PS2EXE*') {
    $script:HeadlessLog = Join-Path $env:LOCALAPPDATA 'AEV\aev-report.log'
    try { New-Item -ItemType Directory -Path (Split-Path $script:HeadlessLog) -Force | Out-Null } catch { }
    function Write-Host { param([Parameter(ValueFromRemainingArguments = $true)]$Object) Add-Content -Path $script:HeadlessLog -Value ("{0:u} {1}" -f (Get-Date), ($Object -join ' ')) }
    function Write-Warning { param([Parameter(ValueFromRemainingArguments = $true)]$Message) Add-Content -Path $script:HeadlessLog -Value ("{0:u} WARNING {1}" -f (Get-Date), ($Message -join ' ')) }
    function Write-Error { param([Parameter(ValueFromRemainingArguments = $true)]$Message) Add-Content -Path $script:HeadlessLog -Value ("{0:u} ERROR {1}" -f (Get-Date), ($Message -join ' ')) }
}

# Accept "-Format Html,Pdf" and "-MailTo a@x,b@y" as one argument (how Task Scheduler passes them).
$Format = @($Format | ForEach-Object { "$_" -split '[,;\s]+' } | Where-Object { $_ })
foreach ($fx in $Format) { if ($fx -notin 'Html', 'Pdf', 'Xlsx', 'Csv', 'Json', 'JsonRaw', 'Md', 'Board', 'UiModel') { Write-Error "Unknown -Format '$fx'. Use Html, Pdf, Xlsx, Csv, Json, JsonRaw, Md or Board."; return } }
if ($MailTo) { $MailTo = @($MailTo | ForEach-Object { "$_" -split '[,;\s]+' } | Where-Object { $_ }) }
$SelfPath = if ($PSCommandPath) { $PSCommandPath } else { [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName }

# Microsoft Store edition: AEV runs from a package under WindowsApps. Updates come from the Store,
# and the PowerShell modules it needs ship inside the package, so nothing is downloaded or installed
# at run time. A Modules folder beside AEV is used whenever it exists (the Store package has one).
$script:AppDir = [IO.Path]::GetDirectoryName($SelfPath)
$script:IsStore = ($SelfPath -like '*\WindowsApps\*')
$script:BundledModules = Join-Path $script:AppDir 'Modules'
if (Test-Path $script:BundledModules) { $env:PSModulePath = "$($script:BundledModules);$env:PSModulePath" } else { $script:BundledModules = $null }
function Get-AevRealPath {
    # A packaged app's writes under AppData are redirected into the package's own folder. Programs
    # outside the package (Notepad, Explorer) need the real location to see the same file.
    param([string]$Path)
    if (-not $script:IsStore -or -not $Path) { return $Path }
    try {
        $full = Split-Path $script:AppDir -Leaf; $parts = $full -split '_'
        if ($parts.Count -ge 5 -and $Path.StartsWith($env:APPDATA, [StringComparison]::OrdinalIgnoreCase)) {
            $real = Join-Path (Join-Path $env:LOCALAPPDATA "Packages\$($parts[0])_$($parts[-1])\LocalCache\Roaming") $Path.Substring($env:APPDATA.Length).TrimStart('\')
            if (Test-Path $real) { return $real }
        }
    } catch { }
    $Path
}

$AppName     = 'AEV'
$AppFullName = 'Azure Estate Viewer'
$AppVersion  = '2.0.0'
$RepoUrl     = 'https://github.com/cloudwithusamah/AEV'   # set before publishing

# ---------------------------------------------------------------------------------------------
# Pre-flight: Windows, STA thread, Graph authentication module
# ---------------------------------------------------------------------------------------------
if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
    Write-Error "$AppName needs Windows (it uses WPF)."
    return
}

# Windows' default execution policy (Restricted) blocks every script file, including the .psm1 files inside
# Microsoft's own Graph and Az modules, and AEV.exe runs inside PowerShell, so it applies here too. Allow
# scripts for this process only: no admin rights needed, nothing changes on the machine, and child processes
# (the Azure sign-in helper) inherit it. A policy enforced by Group Policy still wins; we explain that below.
try {
    if ("$(Get-ExecutionPolicy -Scope Process)" -notin 'Bypass', 'Unrestricted') {
        $env:PSExecutionPolicyPreference = 'Bypass'
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
    }
} catch { }
function Get-AevPolicyBlockMessage {
    param([string]$What)
    $gp = $null
    try { $gp = Get-ExecutionPolicy -List | Where-Object { $_.Scope -in 'MachinePolicy', 'UserPolicy' -and "$($_.ExecutionPolicy)" -notin 'Undefined', '' } | Select-Object -First 1 } catch { }
    $why = if ($gp) { "Your organisation enforces the PowerShell execution policy '$($gp.ExecutionPolicy)' through Group Policy ($($gp.Scope)), which blocks $What." } else { "The PowerShell execution policy on this PC blocks $What." }
    "$why`n`nAsk your IT team to allow signed scripts (RemoteSigned or AllSigned), or run this once in PowerShell and then start AEV again:`n`nSet-ExecutionPolicy -Scope CurrentUser RemoteSigned"
}

if (-not $Report -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA' -and $PSCommandPath) {
    # WPF needs a single-threaded apartment - relaunch this script in one.
    $exe = (Get-Process -Id $PID).Path
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f $PSCommandPath))
    foreach ($k in $PSBoundParameters.Keys) {
        $v = $PSBoundParameters[$k]
        if ($v -is [System.Management.Automation.SwitchParameter]) { if ($v.IsPresent) { $argList += "-$k" }; continue }
        $argList += "-$k"; $argList += ('"{0}"' -f $v)
    }
    Start-Process -FilePath $exe -ArgumentList $argList
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

$script:GraphModuleMissing = $false
if (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Authentication)) {
    if ($Report -and -not $Demo) { Write-Error 'The Microsoft.Graph.Authentication module is required: Install-Module Microsoft.Graph.Authentication -Scope CurrentUser'; exit 1 }
    $answer = if ($Demo) { 'No' } else {
        [Windows.MessageBox]::Show(
            "$AppName needs the Microsoft.Graph.Authentication PowerShell module to sign in to your tenant.`n`nYes: install it now for your account only (no admin rights needed).`nNo: skip it and explore the built-in demo tenant.",
            "$AppName - $AppFullName", 'YesNoCancel', 'Question')
    }
    if ($answer -eq 'Cancel') { return }
    if ($answer -eq 'No') { $script:GraphModuleMissing = $true; $Demo = [switch]$true }
}
if ($script:GraphModuleMissing) {
    # Demo-only session: stand-ins so the UI code paths that ask about the Graph session still work.
    function Get-MgContext { $null }
    function Disconnect-MgGraph { }
    function Connect-MgGraph { throw 'The Microsoft.Graph.Authentication module is not installed. Restart AEV and choose Yes to install it.' }
}
elseif (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Authentication)) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Install-Module Microsoft.Graph.Authentication -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop
    }
    catch {
        [Windows.MessageBox]::Show("Module install failed:`n$($_.Exception.Message)", $AppName, 'OK', 'Error') | Out-Null
        return
    }
}
if (-not $script:GraphModuleMissing) {
    try { Import-Module Microsoft.Graph.Authentication -ErrorAction Stop }
    catch {
        $m = $_.Exception.Message
        if ($m -match 'running scripts is disabled|execution polic|not digitally signed') {
            if ($Report) { Write-Error (Get-AevPolicyBlockMessage 'the Microsoft Graph module'); exit 2 }
            [Windows.MessageBox]::Show((Get-AevPolicyBlockMessage 'the Microsoft Graph module') + "`n`nDetails: $m", "$AppName - $AppFullName", 'OK', 'Warning') | Out-Null
            return
        }
        throw
    }
}

# Native helper for the 2.0 window: its title bar is web content, so dragging starts a native caption drag.
if (-not ('AevDrag' -as [type])) {
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AevDrag {
    [DllImport("user32.dll")] public static extern bool ReleaseCapture();
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);
    public static void Begin(IntPtr hwnd) { ReleaseCapture(); SendMessage(hwnd, 0xA1, (IntPtr)2, IntPtr.Zero); }
}
'@
    }
    catch { }
}
# Native helpers: rounded window corners (Windows 11) and our own taskbar identity/icon.
if (-not ('AevNative2' -as [type])) {
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AevNative2 {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
    [DllImport("shell32.dll")]
    public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string appId);
    [StructLayout(LayoutKind.Sequential)]
    public struct MARGINS { public int Left; public int Right; public int Top; public int Bottom; }
    [DllImport("dwmapi.dll")]
    public static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref MARGINS margins);
    [DllImport("user32.dll")]
    public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")]
    public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    public static void HideNativeCaptionButtons(IntPtr hwnd) {
        int style = GetWindowLong(hwnd, -16);          // GWL_STYLE
        SetWindowLong(hwnd, -16, style & ~0x00080000); // remove WS_SYSMENU
    }
    public static int ExtendFrameFully(IntPtr hwnd) {
        MARGINS m = new MARGINS(); m.Left = -1; m.Right = -1; m.Top = -1; m.Bottom = -1;
        return DwmExtendFrameIntoClientArea(hwnd, ref m);
    }
}
'@
    } catch { }
}
try { [void][AevNative2]::SetCurrentProcessExplicitAppUserModelID('AEV.AzureEstateViewer') } catch { }

# Read-only delegated scopes. The signed-in account also needs a directory role that can read
# this data - Global Reader covers almost all of it.
$Scopes = @(
    'User.Read.All'
    'Directory.Read.All'
    'Group.Read.All'
    'Organization.Read.All'
    'AuditLog.Read.All'
    'Reports.Read.All'
    'Policy.Read.All'
    'RoleManagement.Read.Directory'
    'IdentityRiskyUser.Read.All'
    'SecurityEvents.Read.All'
    'SecurityAlert.Read.All'
    'DeviceManagementManagedDevices.Read.All'
    'DeviceManagementConfiguration.Read.All'
    'Application.Read.All'
    'ServiceHealth.Read.All'
    'ServiceMessage.Read.All'
    'SharePointTenantSettings.Read.All'
    'Sites.Read.All'
    'DeviceManagementServiceConfig.Read.All'
    'DeviceManagementApps.Read.All'
    'ThreatHunting.Read.All'
    'BitLockerKey.ReadBasic.All'
    'TeamworkDevice.Read.All'
    'InformationProtectionPolicy.Read'
    'ConsentRequest.Read.All'
)
# MailboxSettings.Read is only useful app-only (Graph lets a delegated sign-in read just your own
# inbox rules), so it's never requested at an interactive sign-in. Grant it as an application permission.
$AppOnlyScopes = @('MailboxSettings.Read')

# The scopes to ask for at an interactive sign-in. With your own app registration AEV asks for
# '.default': exactly the permissions an admin has already consented on that app, so a reduced
# permission set never triggers a consent prompt. Anything not granted shows under Data gaps.
# With Microsoft Graph Command Line Tools there is no app-level consent to fall back on, so the
# full read-only list is requested.
function Get-AevSignInScopes {
    param([string]$ClientId, [string[]]$Extra = @())
    if ($ClientId) { return @('https://graph.microsoft.com/.default') }
    @($Scopes) + @($Extra)
}

# A custom app registration is normally single-tenant, which can't sign in through /common.
function Assert-AevTenantForClient {
    param([string]$TenantId, [string]$ClientId)
    if ($ClientId -and -not $TenantId) {
        throw 'A tenant ID is needed when you use your own app registration. Single-tenant app registrations cannot sign in without one. Add your tenant ID or domain in Settings > Tenant (or use -TenantId), then sign in again.'
    }
}

# Plain-English help for the sign-in errors people hit when setting up their own app registration.
function Get-AevSignInHint {
    param([string]$Message)
    switch -Regex ($Message) {
        'AADSTS50194' { return 'Your app registration is single-tenant, so AEV needs your tenant ID. Add it in Settings > Tenant and sign in again.' }
        'AADSTS900971|AADSTS50011|reply address|redirect' { return "Your app registration is missing a redirect URI. In Entra admin centre > App registrations > your app > Authentication > Mobile and desktop applications, add both:`n  http://localhost`n  ms-appx-web://Microsoft.AAD.BrokerPlugin/<your-client-id>" }
        'AADSTS7000218|AADSTS700016' { return 'Check the client ID, and that "Allow public client flows" is set to Yes under Authentication on your app registration.' }
        'AADSTS65001|consent' { return 'An admin needs to grant consent for the app registration (API permissions > Grant admin consent), then sign in again.' }
    }
    ''
}

# ---------------------------------------------------------------------------------------------
# Settings (%APPDATA%\AEV\settings.json) - command-line parameters win for this session
# ---------------------------------------------------------------------------------------------
$SettingsDir  = Join-Path $env:APPDATA 'AEV'
$PluginDir    = Join-Path $SettingsDir 'checks'
$SettingsPath = Join-Path $SettingsDir 'settings.json'
$script:Settings = [ordered]@{
    Theme                = 'System'
    InactiveDays         = 90
    StaleDeviceDays      = 30
    CredentialExpiryDays = 60
    TenantId             = ''
    ClientId             = ''
    NavCollapsed         = $false
    UseMica              = $true
    Currency             = '$'
    BreakGlass           = ''
    PinnedTiles          = @()
    Density              = 'Comfortable'
    HiddenColumns        = @{}
    SavedViews           = @{}
    Tenants              = @()
    AzureAutoConnect     = $false
    Risk                 = @{}
    Actions              = @{}
    CustomBoards         = @()
    Webhooks             = @{ Teams = ''; Slack = ''; Generic = '' }
    Brand                = @{ Company = ''; Colour = ''; LogoPath = '' }
    TicketUrl            = ''
    AutoRefreshMin       = 0
    TvBoards             = @()
    TvDark               = $false
    DashRange            = 0
    TermsAccepted        = ''
    TermsAcceptedAt      = ''
    TermsAcceptedBy      = ''
    TermsHow             = ''
    RequiredTags         = 'owner,costcentre'
    Notify               = [ordered]@{ Enabled = $true; ScoreDrop = 3; NewGlobalAdmin = $true; NewHigh = $true; WasteRise = $true; NewForwarding = $true; CisDrop = $true; Desktop = $true }
}
if (Test-Path $SettingsPath) {
    try {
        $saved = Get-Content -Path $SettingsPath -Raw | ConvertFrom-Json
        foreach ($k in @($script:Settings.Keys)) { if ($null -ne $saved.$k) { $script:Settings[$k] = $saved.$k } }
    } catch { }
}
foreach ($k in 'HiddenColumns', 'SavedViews') {
    $v = $script:Settings[$k]
    if ($v -is [hashtable]) { continue }
    $h = @{}
    if ($v) { foreach ($pp in $v.PSObject.Properties) { $h[$pp.Name] = @($pp.Value) } }
    $script:Settings[$k] = $h
}
$script:Settings.Tenants = @($script:Settings.Tenants | Where-Object { $_ -and $_.TenantId })
$script:Settings.PinnedTiles = @($script:Settings.PinnedTiles | Where-Object { $_ })
$script:SessionOverrides = @{}
foreach ($k in 'TenantId', 'ClientId', 'InactiveDays', 'StaleDeviceDays', 'CredentialExpiryDays') {
    if ($PSBoundParameters.ContainsKey($k)) { $script:SessionOverrides[$k] = $PSBoundParameters[$k] }
}
function Get-AevSetting {
    param([string]$Name)
    if ($script:SessionOverrides.ContainsKey($Name)) { return $script:SessionOverrides[$Name] }
    $script:Settings[$Name]
}
function Save-AevSettings {
    try {
        if (-not (Test-Path $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
        [pscustomobject]$script:Settings | ConvertTo-Json -Depth 6 | Set-Content -Path $SettingsPath -Encoding UTF8
    } catch { }
}

# ---------------------------------------------------------------------------------------------
# Terms of use. Must be accepted once per user, and again whenever $TermsVersion changes.
# The same text is published as TERMS.md in the repository.
# ---------------------------------------------------------------------------------------------
$TermsVersion = '1.1'
$TermsDate    = '3 December 2026'
$TermsText    = @'
## 1. About AEV
AEV (Azure Estate Viewer) is free, open-source software released under the MIT License. It is an azureblog.co.uk project, created and maintained by Usamah Ali ("we"). It gives you a read-only view of a Microsoft 365, Entra ID, Intune and Azure environment, health checks, dashboards and reports. These terms explain how you may use it and what you are responsible for. They sit alongside the MIT License, which still applies to the source code.

## 2. Authorised use only
- Only connect AEV to tenants, subscriptions and resources that you own, or that the owner has authorised you to review.
- Follow your organisation's policies, any agreement with your client or employer, and Microsoft's own terms for the services you connect to.
- Do not use AEV to access, collect or monitor information you are not entitled to see.

## 3. Read-only, but you are responsible for changes you make
- AEV asks Microsoft for read-only permissions and does not change your tenant, devices or Azure resources.
- Some findings include suggested fixes and PowerShell. These are examples only. Review and test them, and follow your change process, before you run anything. You are responsible for any change you make, with or without AEV's suggestions.

## 4. Your data and privacy
- AEV runs on your own computer. Data goes between your computer and Microsoft (Microsoft Graph and Azure Resource Manager) using your own sign-in.
- AEV has no telemetry, no analytics and no AEV server. The only other connections are to GitHub (an optional update check, and downloading an update if you ask for one, neither of which sends tenant data) and to any alert webhook or ticket system link that you choose to set up yourself.
- Your settings are stored in %APPDATA%\AEV, and snapshots and logs in %LOCALAPPDATA%\AEV, on your computer only. You can delete them at any time.
- Reports, exports, screenshots and scheduled emails can contain personal data (such as names, email addresses and sign-in locations) and security-sensitive information about weaknesses in your environment. Store and share them securely and in line with your data protection obligations, such as UK GDPR. For any data you collect with AEV, you or your organisation is the data controller.

## 5. Not professional advice
- Health scores, findings, CIS benchmark results, cost and savings figures, and recommendations are indicative only.
- Results depend on the permissions, licences and data Microsoft makes available, and Microsoft's services change over time. Results may be incomplete or inaccurate.
- AEV is not an audit, a penetration test, a certification, or a guarantee of security or compliance. Check important findings in the Microsoft admin portals and get professional advice where you need it.

## 6. No warranty and limitation of liability
- AEV is provided "as is", without warranty of any kind, express or implied, including fitness for a particular purpose.
- To the fullest extent permitted by law, Usamah Ali, azureblog.co.uk and the AEV contributors are not liable for any loss or damage arising from your use of AEV, including lost data, business interruption, security incidents or costs.
- Nothing in these terms limits any liability that cannot be limited by law.

## 7. Trademarks
AEV is an independent project and is not affiliated with, sponsored or endorsed by Microsoft. Microsoft, Microsoft 365, Azure, Entra, Intune and Defender are trademarks of the Microsoft group of companies. CIS and CIS Benchmarks are trademarks of the Center for Internet Security, Inc. AEV's benchmark checks are its own interpretation and are not certified by CIS.

## 8. Changes to these terms
If these terms change, AEV will ask you to read and accept the new version before you continue. The current terms are always in TERMS.md in the AEV repository.

## 9. Accepting these terms
By selecting "Agree and continue" you confirm that you have read and accept these terms, and that you are authorised to review the environments you connect AEV to. If you do not agree, select "Decline" and do not use AEV.
'@

# Microsoft.Graph.Authentication 2.34.0 and later always sign in through the Windows broker (WAM) when the
# default Microsoft Graph Command Line Tools app is used; Set-MgGraphOption -DisableLoginByWAM is ignored for it.
# WAM parents its sign-in window to the process's console window. AEV.exe is built without a console, so
# Connect-MgGraph fails with "A window handle must be configured". Give the process a hidden console window
# owned by AEV's main window (the same arrangement Windows Terminal and VS Code use), so WAM opens over AEV.
function Initialize-AevSignInWindow {
    try {
        if (-not ('AevConsoleHost' -as [type])) {
            Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AevConsoleHost {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("kernel32.dll")] public static extern bool AllocConsole();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtr")] static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr value);
    [DllImport("user32.dll", EntryPoint = "SetWindowLong")] static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int value);
    public static void SetOwner(IntPtr hWnd, IntPtr owner) {
        if (IntPtr.Size == 8) { SetWindowLongPtr64(hWnd, -8, owner); } else { SetWindowLong32(hWnd, -8, owner.ToInt32()); }
    }
}
'@
        }
        $console = [AevConsoleHost]::GetConsoleWindow()
        $created = $false
        if ($console -eq [IntPtr]::Zero) {
            [void][AevConsoleHost]::AllocConsole()
            $console = [AevConsoleHost]::GetConsoleWindow()
            if ($console -ne [IntPtr]::Zero) { [void][AevConsoleHost]::ShowWindow($console, 0); $created = $true }
        }
        if ($created) {
            $owner = [IntPtr]::Zero
            try { if ($Window) { $owner = [Windows.Interop.WindowInteropHelper]::new($Window).Handle } } catch { }
            if ($owner -ne [IntPtr]::Zero) { [AevConsoleHost]::SetOwner($console, $owner) }
        }
    }
    catch { try { Write-AevLog "Could not prepare the sign-in window: $($_.Exception.Message)" } catch { } }
}

function Use-AevBrowserSignIn {
    param([scriptblock]$Connect)
    Initialize-AevSignInWindow
    try { & $Connect }
    catch {
        $m = $_.Exception.Message
        try { Write-AevLog "Graph sign-in failed: $m" } catch { }
        if ($m -match 'window handle') {
            throw "Microsoft sign-in couldn't open its window. As a workaround, run AEV.ps1 from a PowerShell window, then report this on GitHub with your Microsoft.Graph.Authentication version (Get-Module Microsoft.Graph.Authentication -ListAvailable).`n`nDetails: $m"
        }
        if ($m -match 'AADSTS65001|consent|admin approval|AADSTS90094') {
            throw "Your organisation needs an administrator to approve AEV's read-only permissions before you can sign in. Ask a Global Administrator or Privileged Role Administrator to sign in to AEV once and approve the consent prompt for the organisation, or create your own app registration (see docs/PERMISSIONS.md).`n`nDetails: $m"
        }
        throw
    }
}

function Test-TermsAccepted { "$($script:Settings.TermsAccepted)" -eq $TermsVersion }

function Set-TermsAccepted {
    param([string]$How = 'Dialog')
    $script:Settings.TermsAccepted   = $TermsVersion
    $script:Settings.TermsAcceptedAt = (Get-Date).ToUniversalTime().ToString('o')
    $script:Settings.TermsAcceptedBy = "$env:USERDOMAIN\$env:USERNAME"
    $script:Settings.TermsHow        = $How
    Save-AevSettings
}

function Get-TermsPlainText {
    "AEV - Azure Estate Viewer`r`nTerms of Use (version $TermsVersion, $TermsDate)`r`n`r`n" + (($TermsText -split "`r?`n" | ForEach-Object { $_ -replace '^## ', '' }) -join "`r`n")
}

function Show-TermsDialog {
    <# -Required: first-run gate with Agree / Decline. Without it: read-only view with Close. Returns $true if accepted. #>
    param([switch]$Required, $Owner)

    $dark = $false
    try {
        $mode = "$($script:Settings.Theme)"
        if ($mode -eq 'Dark') { $dark = $true }
        elseif ($mode -ne 'Light') { $dark = ((Get-ItemPropertyValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop) -eq 0) }
    } catch { }
    $c = if ($dark) {
        @{ Bg = '#202020'; Card = '#2B2B2B'; Line = '#3D3D3D'; Fg = '#FFFFFF'; Fg2 = '#C8C8C8'; Fg3 = '#9A9A9A'; Acc = '#4CC2FF'; AccHover = '#62CDFF'; AccFg = '#000000'; Btn = '#373737'; BtnHover = '#404040'; Tint = '#1F3A4D' }
    } else {
        @{ Bg = '#F3F3F3'; Card = '#FFFFFF'; Line = '#E1E1E1'; Fg = '#1A1A1A'; Fg2 = '#5C5C5C'; Fg3 = '#8A8A8A'; Acc = '#0F6CBD'; AccHover = '#115EA3'; AccFg = '#FFFFFF'; Btn = '#FFFFFF'; BtnHover = '#F5F5F5'; Tint = '#EBF3FC' }
    }

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AEV - Terms of Use" Width="860" Height="780" MinWidth="680" MinHeight="560" WindowStartupLocation="CenterScreen"
        Background="$($c.Bg)" Foreground="$($c.Fg)" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Height" Value="34"/><Setter Property="Padding" Value="18,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Background" Value="$($c.Btn)"/><Setter Property="Foreground" Value="$($c.Fg)"/><Setter Property="BorderBrush" Value="$($c.Line)"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$($c.BtnHover)"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="AccBtn" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="$($c.Acc)"/><Setter Property="Foreground" Value="$($c.AccFg)"/><Setter Property="BorderBrush" Value="$($c.Acc)"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="$($c.AccHover)"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pillar" TargetType="Border">
      <Setter Property="Background" Value="$($c.Card)"/><Setter Property="BorderBrush" Value="$($c.Line)"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="8"/><Setter Property="Padding" Value="14,12"/><Setter Property="Margin" Value="0,0,10,0"/>
    </Style>
  </Window.Resources>
  <Grid Margin="32,26,32,22">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <DockPanel>
      <Image Width="52" Height="52" VerticalAlignment="Top">
        <Image.Source><DrawingImage><DrawingImage.Drawing><DrawingGroup>
          <GeometryDrawing Geometry="M14,0 H50 A14,14 0 0 1 64,14 V50 A14,14 0 0 1 50,64 H14 A14,14 0 0 1 0,50 V14 A14,14 0 0 1 14,0 Z">
            <GeometryDrawing.Brush><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#0A5BD3" Offset="0"/><GradientStop Color="#13B5C9" Offset="1"/></LinearGradientBrush></GeometryDrawing.Brush>
          </GeometryDrawing>
          <GeometryDrawing Brush="#FFFFFFFF" Geometry="M32,13 L49,22.5 L32,32 L15,22.5 Z"/>
          <GeometryDrawing Brush="#CCFFFFFF" Geometry="M15,24.5 L31,33.5 L31,51 L15,42 Z"/>
          <GeometryDrawing Brush="#8FFFFFFF" Geometry="M49,24.5 L49,42 L33,51 L33,33.5 Z"/>
        </DrawingGroup></DrawingImage.Drawing></DrawingImage></Image.Source>
      </Image>
      <StackPanel Margin="18,0,0,0" VerticalAlignment="Center">
        <TextBlock x:Name="Heading" Text="Before you start" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="28" FontWeight="SemiBold"/>
        <TextBlock x:Name="SubHeading" Foreground="$($c.Fg2)" Margin="0,2,0,0" TextWrapping="Wrap"/>
      </StackPanel>
    </DockPanel>
    <UniformGrid Grid.Row="1" Columns="4" Margin="0,20,-10,16">
      <Border Style="{StaticResource Pillar}"><StackPanel><TextBlock Text="&#xE7B3;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="$($c.Acc)"/><TextBlock Text="Read-only" FontWeight="SemiBold" Margin="0,8,0,2"/><TextBlock Text="AEV reads your tenant. It never changes anything." FontSize="12.5" Foreground="$($c.Fg2)" TextWrapping="Wrap"/></StackPanel></Border>
      <Border Style="{StaticResource Pillar}"><StackPanel><TextBlock Text="&#xE7F4;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="$($c.Acc)"/><TextBlock Text="Stays on your PC" FontWeight="SemiBold" Margin="0,8,0,2"/><TextBlock Text="No telemetry and no AEV servers." FontSize="12.5" Foreground="$($c.Fg2)" TextWrapping="Wrap"/></StackPanel></Border>
      <Border Style="{StaticResource Pillar}"><StackPanel><TextBlock Text="&#xE72E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="$($c.Acc)"/><TextBlock Text="Authorised use" FontWeight="SemiBold" Margin="0,8,0,2"/><TextBlock Text="Only connect to tenants you are allowed to review." FontSize="12.5" Foreground="$($c.Fg2)" TextWrapping="Wrap"/></StackPanel></Border>
      <Border Style="{StaticResource Pillar}"><StackPanel><TextBlock Text="&#xE946;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="$($c.Acc)"/><TextBlock Text="Provided as is" FontWeight="SemiBold" Margin="0,8,0,2"/><TextBlock Text="Free and open source, with no warranty." FontSize="12.5" Foreground="$($c.Fg2)" TextWrapping="Wrap"/></StackPanel></Border>
    </UniformGrid>
    <Border Grid.Row="2" Background="$($c.Card)" BorderBrush="$($c.Line)" BorderThickness="1" CornerRadius="8">
      <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Auto" Padding="24,6,20,18" Focusable="True">
        <StackPanel x:Name="Body"/>
      </ScrollViewer>
    </Border>
    <StackPanel x:Name="AgreePanel" Grid.Row="3" Margin="0,14,0,0">
      <Border x:Name="Hint" Background="$($c.Tint)" CornerRadius="6" Padding="12,7" HorizontalAlignment="Left" Margin="0,0,0,10">
        <TextBlock x:Name="HintText" Text="Scroll to the end of the terms to continue." FontSize="12.5" Foreground="$($c.Fg)"/>
      </Border>
      <CheckBox x:Name="Agree" IsEnabled="False" Foreground="$($c.Fg)" VerticalContentAlignment="Top">
        <TextBlock TextWrapping="Wrap" Margin="4,-1,0,0" Text="I have read and agree to the AEV Terms of Use, and I am authorised to review the Microsoft 365 and Azure environments I connect AEV to."/>
      </CheckBox>
    </StackPanel>
    <DockPanel Grid.Row="4" Margin="0,16,0,0" LastChildFill="False">
      <Button x:Name="BtnSave" DockPanel.Dock="Left" Style="{StaticResource Btn}" Content="Save a copy..."/>
      <Button x:Name="BtnAccept" DockPanel.Dock="Right" Style="{StaticResource AccBtn}" Content="Agree and continue" IsEnabled="False" Margin="10,0,0,0" IsDefault="True"/>
      <Button x:Name="BtnDecline" DockPanel.Dock="Right" Style="{StaticResource Btn}" Content="Decline" IsCancel="True"/>
    </DockPanel>
  </Grid>
</Window>
"@
    $dlg = [Windows.Markup.XamlReader]::Parse($xaml)
    $f = @{}
    foreach ($n in 'SubHeading', 'Heading', 'Scroll', 'Body', 'AgreePanel', 'Hint', 'HintText', 'Agree', 'BtnSave', 'BtnAccept', 'BtnDecline') { $f[$n] = $dlg.FindName($n) }
    $fg2 = [Windows.Media.BrushConverter]::new().ConvertFromString($c.Fg2)
    $acc = [Windows.Media.BrushConverter]::new().ConvertFromString($c.Acc)

    $f.SubHeading.Text = "Please read and accept the AEV Terms of Use (version $TermsVersion, $TermsDate)."
    if (-not $Required) {
        $f.Heading.Text = 'Terms of Use'
        $when = ''
        try { if ($script:Settings.TermsAcceptedAt) { $when = ([datetime]::Parse("$($script:Settings.TermsAcceptedAt)")).ToLocalTime().ToString('d MMMM yyyy, HH:mm') } } catch { }
        $f.SubHeading.Text = "Version $TermsVersion, $TermsDate." + $(if ($when) { " You accepted these terms on $when." } else { '' })
        $f.AgreePanel.Visibility = 'Collapsed'
        $f.BtnAccept.Visibility = 'Collapsed'
        $f.BtnDecline.Content = 'Close'
        $f.BtnDecline.IsDefault = $true
        if ($Owner) { $dlg.Owner = $Owner; $dlg.WindowStartupLocation = 'CenterOwner' }
    }

    # Build the readable body from the markdown-lite text
    $bullet = [char]0x2022
    $first = $true
    foreach ($line in ($TermsText -split "`r?`n")) {
        if (-not $line.Trim()) { continue }
        $tb = [Windows.Controls.TextBlock]::new()
        $tb.TextWrapping = 'Wrap'
        if ($line -like '## *') {
            $tb.Text = $line.Substring(3)
            $tb.FontSize = 16; $tb.FontWeight = 'SemiBold'
            $tb.Margin = [Windows.Thickness]::new(0, $(if ($first) { 14 } else { 20 }), 0, 6)
            $first = $false
        }
        elseif ($line -like '- *') {
            $g = [Windows.Controls.DockPanel]::new()
            $g.Margin = [Windows.Thickness]::new(4, 2, 0, 4)
            $dot = [Windows.Controls.TextBlock]::new(); $dot.Text = "$bullet"; $dot.Foreground = $acc; $dot.Width = 16; $dot.FontWeight = 'Bold'
            [Windows.Controls.DockPanel]::SetDock($dot, 'Left')
            $tb.Text = $line.Substring(2); $tb.Foreground = $fg2; $tb.LineHeight = 21
            [void]$g.Children.Add($dot); [void]$g.Children.Add($tb)
            [void]$f.Body.Children.Add($g)
            continue
        }
        else { $tb.Text = $line; $tb.Foreground = $fg2; $tb.LineHeight = 21; $tb.Margin = [Windows.Thickness]::new(0, 0, 0, 6) }
        [void]$f.Body.Children.Add($tb)
    }

    $state = @{ Accepted = $false }
    $unlock = {
        if ($f.Agree.IsEnabled) { return }
        if ($f.Scroll.ScrollableHeight -le 0 -or $f.Scroll.VerticalOffset -ge ($f.Scroll.ScrollableHeight - 6)) {
            $f.Agree.IsEnabled = $true
            $f.HintText.Text = 'Thanks. Tick the box below to continue.'
        }
    }
    $f.Scroll.Add_ScrollChanged($unlock)
    $dlg.Add_ContentRendered({ & $unlock; $f.Scroll.Focus() | Out-Null })
    $f.Agree.Add_Checked({ $f.BtnAccept.IsEnabled = $true; $f.Hint.Visibility = 'Collapsed' })
    $f.Agree.Add_Unchecked({ $f.BtnAccept.IsEnabled = $false })
    $f.BtnAccept.Add_Click({ $state.Accepted = $true; $dlg.Close() })
    $f.BtnDecline.Add_Click({ $dlg.Close() })
    $f.BtnSave.Add_Click({
            try {
                $sfd = [Microsoft.Win32.SaveFileDialog]::new()
                $sfd.FileName = "AEV-Terms-of-Use-v$TermsVersion.txt"
                $sfd.Filter = 'Text file (*.txt)|*.txt'
                if ($sfd.ShowDialog($dlg)) { [IO.File]::WriteAllText($sfd.FileName, (Get-TermsPlainText), [Text.UTF8Encoding]::new($false)) }
            } catch { [Windows.MessageBox]::Show($dlg, "Could not save the file:`n$($_.Exception.Message)", 'AEV', 'OK', 'Warning') | Out-Null }
        })
    try { $dlg.Icon = $dlg.FindName('Heading').Parent.Parent.Children[0].Source } catch { }
    [void]$dlg.ShowDialog()
    if ($Required -and $state.Accepted) { Set-TermsAccepted 'Dialog' }
    return $state.Accepted
}

# ---------------------------------------------------------------------------------------------
# Background collector - runs in its own runspace so the window stays responsive.
# Uses Invoke-RestMethod with the access token from the Graph session.
# ---------------------------------------------------------------------------------------------
$CollectorScript = {
    param($sync, $cfg)

    $ErrorActionPreference = 'Stop'
    $ProgressPreference    = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

    $base   = 'https://graph.microsoft.com'
    $nowUtc = [datetime]::UtcNow
    $CollData      = @{}              # raw data, keyed by step name
    $CollErrors      = $sync.Errors     # step name -> error message

    # ---- helpers ------------------------------------------------------------------------------
    function Invoke-Graph {
        param([string]$Path, [switch]$All, [int]$Max = 0, [switch]$Advanced, [string]$Method = 'Get', $Body = $null)
        $uri = if ($Path -like 'https://*') { $Path } else { "$base/$Path" }
        if ($cfg.Demo) {
            $dr = Get-DemoGraph $Path $Method $Body
            if ($null -ne $dr -and $null -ne $dr.PSObject.Properties['value']) { return , @($dr.value) }
            return $dr
        }
        $headers = @{ Authorization = "Bearer $($cfg.Token)" }
        if ($Advanced) { $headers['ConsistencyLevel'] = 'eventual' }
        $out = New-Object System.Collections.Generic.List[object]
        while ($uri) {
            $resp = $null
            for ($attempt = 1; $attempt -le 5; $attempt++) {
                try {
                    $irm = @{ Method = $Method; Uri = $uri; Headers = $headers; TimeoutSec = 180; UserAgent = "AEV/$($cfg.Version)" }
                    if ($null -ne $Body) { $irm['Body'] = ($Body | ConvertTo-Json -Depth 10 -Compress); $irm['ContentType'] = 'application/json' }
                    $resp = Invoke-RestMethod @irm
                    break
                }
                catch {
                    $code = 0
                    try { $code = [int]$_.Exception.Response.StatusCode } catch { }
                    if (($code -eq 429 -or $code -ge 500) -and $attempt -lt 5) { Start-Sleep -Seconds (4 * $attempt); continue }
                    $msg = $_.ErrorDetails.Message
                    try { $j = $msg | ConvertFrom-Json; if ($j.error.message) { $msg = $j.error.message } } catch { }
                    if (-not $msg) {
                        try {
                            $respObj = $_.Exception.Response
                            if ($respObj -and $respObj.GetType().GetMethod('GetResponseStream')) {
                                $rdr = [IO.StreamReader]::new($respObj.GetResponseStream())
                                $raw = $rdr.ReadToEnd(); $rdr.Dispose()
                                try { $jj = $raw | ConvertFrom-Json; if ($jj.error.message) { $msg = $jj.error.message } elseif ($jj.error.code) { $msg = $jj.error.code } } catch { $msg = $raw }
                            }
                        } catch { }
                    }
                    if (-not $msg) { $msg = $_.Exception.Message }
                    throw "HTTP $code - $msg"
                }
            }
            if ($null -eq $resp -or $null -eq $resp.PSObject.Properties['value']) { return $resp }
            foreach ($v in @($resp.value)) { if ($null -ne $v) { $out.Add($v) } }
            $uri = $null
            if ($All -and $resp.PSObject.Properties['@odata.nextLink']) { $uri = $resp.'@odata.nextLink' }
            if ($Max -gt 0 -and $out.Count -ge $Max) { break }
        }
        return , $out.ToArray()
    }


    # ---- Demo tenant ----------------------------------------------------------------------------------
    # Fictional organisation ("Harbourline Group", harbourline.example). Responses are shaped like the
    # real Microsoft Graph responses so the whole pipeline runs exactly as it does against a live tenant.
    $DemoState = @{ Data = $null }
    function New-DemoData {
        $rng = [System.Random]::new(20261128)
        $now = [datetime]::UtcNow
        function NewId { $b = New-Object byte[] 16; $rng.NextBytes($b); (New-Object Guid (, $b)).ToString() }
        function Pick { param($Arr) $Arr[$rng.Next($Arr.Count)] }
        function Chance { param([double]$P) $rng.NextDouble() -lt $P }
        function Iso { param([double]$DaysAgo) $now.AddDays(-$DaysAgo).ToString('o') }
        $dom = 'harbourline.example'
        $D = @{}
        $D.Org = [pscustomobject]@{ id = 'd3b07384-d9a0-4c9b-8f2e-2a1e0c7f5a11'; displayName = 'Harbourline Group'; onPremisesSyncEnabled = $true; onPremisesLastSyncDateTime = $now.AddMinutes(-23).ToString('o'); createdDateTime = '2017-03-14T09:12:00Z'; countryLetterCode = 'GB'; technicalNotificationMails = @("it-alerts@$dom") }
        $D.Domains = @(
            [pscustomobject]@{ id = $dom; isDefault = $true; isInitial = $false; isVerified = $true; authenticationType = 'Managed'; supportedServices = @('Email', 'OfficeCommunicationsOnline', 'Intune') }
            [pscustomobject]@{ id = 'harbourline.onmicrosoft.com'; isDefault = $false; isInitial = $true; isVerified = $true; authenticationType = 'Managed'; supportedServices = @('Email', 'OfficeCommunicationsOnline') }
            [pscustomobject]@{ id = 'harbourline-legal.example'; isDefault = $false; isInitial = $false; isVerified = $true; authenticationType = 'Managed'; supportedServices = @('Email') }
        )
        $skuDefs = @(
            @{ P = 'SPE_E5'; N = 340 }, @{ P = 'SPE_E3'; N = 90 }, @{ P = 'Microsoft_365_Copilot'; N = 60 }, @{ P = 'POWER_BI_PRO'; N = 80 }, @{ P = 'VISIOCLIENT'; N = 15 },
            @{ P = 'PROJECTPROFESSIONAL'; N = 10 }, @{ P = 'MCOEV'; N = 40 }, @{ P = 'EXCHANGESTANDARD'; N = 20 }, @{ P = 'Microsoft_Teams_Rooms_Pro'; N = 12 }, @{ P = 'FLOW_FREE'; N = 10000 }, @{ P = 'POWER_BI_STANDARD'; N = 1000000 }
        )
        $skuId = @{}; foreach ($s in $skuDefs) { $skuId[$s.P] = NewId }
        $first = @('Oliver', 'Amelia', 'Harry', 'Isla', 'Jack', 'Ava', 'George', 'Mia', 'Noah', 'Ivy', 'Leo', 'Freya', 'Arthur', 'Lily', 'Oscar', 'Grace', 'Charlie', 'Sophia', 'Henry', 'Ella', 'Theo', 'Evie', 'Alfie', 'Poppy', 'Archie', 'Rosie', 'Samuel', 'Zara', 'Joshua', 'Hannah', 'Daniel', 'Aisha', 'Ethan', 'Chloe', 'Ryan', 'Maya', 'Adam', 'Leah', 'Omar', 'Ruby', 'Kofi', 'Nadia', 'Sanjay', 'Mei', 'Lucas', 'Elena')
        $last = @('Smith', 'Jones', 'Taylor', 'Brown', 'Williams', 'Wilson', 'Johnson', 'Davies', 'Patel', 'Robinson', 'Wright', 'Thompson', 'Evans', 'Walker', 'White', 'Roberts', 'Green', 'Hall', 'Wood', 'Jackson', 'Clarke', 'Khan', 'Ahmed', 'Hughes', 'Edwards', 'Lewis', 'Murphy', 'Okafor', 'Chen', 'Novak', 'Fraser', 'Kelly', 'Singh', 'Mensah', 'Rossi', 'Baker')
        $depts = @('Corporate', 'Litigation', 'Real Estate', 'Finance', 'HR', 'IT', 'Marketing', 'Banking', 'Commercial', 'Employment', 'Business Development', 'Knowledge')
        $offices = @('London', 'London', 'London', 'Manchester', 'Edinburgh', 'Dublin', 'New York', 'Singapore', 'Dubai')
        $titles = @('Associate', 'Senior Associate', 'Partner', 'Paralegal', 'Trainee', 'Analyst', 'Manager', 'Coordinator', 'Assistant', 'Director')
        $users = New-Object System.Collections.Generic.List[object]
        function AddUser {
            param($Name, $Upn, [bool]$Member = $true, [bool]$Enabled = $true, [string[]]$Skus = @('SPE_E5'), [double]$SignedInDaysAgo = 1, [double]$CreatedDaysAgo = 900, $Dept = 'IT', $Office = 'London', $Title = 'Manager', [bool]$Synced = $true, $ExtState = $null, $Mail = $null)
            $u = [pscustomobject]@{
                id = NewId; displayName = $Name; userPrincipalName = $Upn; mail = $(if ($Mail) { $Mail } else { $Upn }); userType = $(if ($Member) { 'Member' } else { 'Guest' })
                accountEnabled = $Enabled; assignedLicenses = @($Skus | Where-Object { $_ -and $skuId.ContainsKey($_) } | ForEach-Object { [pscustomobject]@{ skuId = $skuId[$_] } }); createdDateTime = (Iso $CreatedDaysAgo)
                department = $(if ($Member) { $Dept } else { $null }); jobTitle = $(if ($Member) { $Title } else { $null }); officeLocation = $(if ($Member) { $Office } else { $null }); country = $(if ($Member) { 'United Kingdom' } else { $null })
                companyName = $(if ($Member) { 'Harbourline Group' } else { $null }); onPremisesSyncEnabled = $Synced; externalUserState = $ExtState; creationType = $(if ($Member) { $null } else { 'Invitation' })
                signInActivity = $(if ($SignedInDaysAgo -ge 0) { [pscustomobject]@{ lastSignInDateTime = (Iso $SignedInDaysAgo); lastNonInteractiveSignInDateTime = (Iso ([math]::Max(0, $SignedInDaysAgo - 0.3))); lastSuccessfulSignInDateTime = (Iso $SignedInDaysAgo) } } else { $null })
                givenName = ($Name -split ' ')[0]
            }
            $users.Add($u); $u
        }
        $me = AddUser 'Alex Morgan' "alex.morgan@$dom" -Skus @('SPE_E5', 'Microsoft_365_Copilot', 'POWER_BI_PRO') -SignedInDaysAgo 0.01 -Title 'Head of IT' -Synced $false
        $priya = AddUser 'Priya Shah' "priya.shah@$dom" -Skus @('SPE_E5', 'Microsoft_365_Copilot') -SignedInDaysAgo 0.2 -Title 'IT Infrastructure Manager'
        $tom = AddUser 'Tom Hughes' "tom.hughes@$dom" -Skus @('SPE_E5') -SignedInDaysAgo 0.5 -Title 'Cloud Engineer'
        $bg1 = AddUser 'Break Glass 01' 'breakglass-01@harbourline.onmicrosoft.com' -Skus @() -SignedInDaysAgo 64 -CreatedDaysAgo 1400 -Synced $false
        $bg2 = AddUser 'Break Glass 02' 'breakglass-02@harbourline.onmicrosoft.com' -Skus @() -SignedInDaysAgo 12 -CreatedDaysAgo 1400 -Synced $false
        $svcScan = AddUser 'svc-scanner' "svc-scanner@$dom" -Skus @('EXCHANGESTANDARD') -SignedInDaysAgo 0.1 -Title 'Service account'
        $null = AddUser 'svc-backup' "svc-backup@$dom" -Skus @() -SignedInDaysAgo 0.1 -Title 'Service account'
        $shared = @(
            (AddUser 'Reception' "reception@$dom" -Skus @('SPE_E3') -SignedInDaysAgo 2 -Title 'Shared mailbox')
            (AddUser 'Finance Invoices' "invoices@$dom" -Skus @('SPE_E3') -SignedInDaysAgo 1 -Title 'Shared mailbox')
            (AddUser 'IT Helpdesk' "helpdesk@$dom" -Skus @('EXCHANGESTANDARD') -SignedInDaysAgo 0.5 -Title 'Shared mailbox')
            (AddUser 'Litigation Bundles' "bundles@$dom" -Skus @('SPE_E5') -SignedInDaysAgo 3 -Title 'Shared mailbox')
        )
        $used = @{}
        for ($i = 0; $i -lt 372; $i++) {
            do { $fn = Pick $first; $ln = Pick $last; $key = "$fn.$ln" } while ($used.ContainsKey($key))
            $used[$key] = 1
            $enabled = -not (Chance 0.06)
            $roll = $rng.NextDouble()
            $sku = @(if ($roll -lt 0.72) { 'SPE_E5' } elseif ($roll -lt 0.97) { 'SPE_E3' })
            if (Chance 0.12) { $sku += 'Microsoft_365_Copilot' }
            if (Chance 0.16) { $sku += 'POWER_BI_PRO' }
            if (Chance 0.03) { $sku += 'VISIOCLIENT' }
            if (Chance 0.08) { $sku += 'MCOEV' }
            if (-not $enabled -and (Chance 0.45)) { $sku = @() }
            $signed = if (-not $enabled) { 120 + $rng.Next(300) } elseif (Chance 0.05) { 95 + $rng.Next(200) } elseif (Chance 0.01) { -1 } else { $rng.NextDouble() * 6 }
            $null = AddUser "$fn $ln" ("$fn.$ln@$dom".ToLower()) -Enabled $enabled -Skus $sku -SignedInDaysAgo $signed -CreatedDaysAgo (100 + $rng.Next(3000)) -Dept (Pick $depts) -Office (Pick $offices) -Title (Pick $titles) -Synced (-not (Chance 0.08))
        }
        $guestDomains = @('brightwater-consulting.example', 'nordic-audit.example', 'meridian-counsel.example', 'greenfield-it.example', 'atlas-recruitment.example', 'outlook.example')
        for ($i = 0; $i -lt 46; $i++) {
            $fn = Pick $first; $ln = Pick $last; $gd = Pick $guestDomains
            $mail = "$fn.$ln@$gd".ToLower()
            $pending = Chance 0.16
            $null = AddUser "$fn $ln ($($gd.Split('.')[0]))" (($mail -replace '@', '_') + '#EXT#@harbourline.onmicrosoft.com') -Member $false -Skus @() -SignedInDaysAgo $(if ($pending) { -1 } elseif (Chance 0.3) { 100 + $rng.Next(400) } else { $rng.Next(60) }) -CreatedDaysAgo (20 + $rng.Next(900)) -Synced $false -ExtState $(if ($pending) { 'PendingAcceptance' } else { 'Accepted' }) -Mail $mail
        }
        $D.Users = $users.ToArray()
        $members = @($D.Users | Where-Object { $_.userType -eq 'Member' })

        $consumed = @{}; foreach ($u in $D.Users) { foreach ($l in $u.assignedLicenses) { $consumed["$($l.skuId)"] = 1 + [int]$consumed["$($l.skuId)"] } }
        $D.Skus = @($skuDefs | ForEach-Object {
                $id = $skuId[$_.P]; $c = [int]$consumed[$id]
                if ($_.P -eq 'Microsoft_Teams_Rooms_Pro') { $c = 11 }
                if ($_.P -eq 'FLOW_FREE') { $c = 64 }
                [pscustomobject]@{ skuId = $id; skuPartNumber = $_.P; consumedUnits = $c; capabilityStatus = 'Enabled'; appliesTo = $(if ($_.P -eq 'Microsoft_Teams_Rooms_Pro') { 'User' } else { 'User' }); prepaidUnits = [pscustomobject]@{ enabled = [math]::Max($_.N, $c); warning = 0; suspended = 0 } }
            })

        # Groups
        $groups = New-Object System.Collections.Generic.List[object]
        function AddGroup { param($Name, [string[]]$Types = @(), [bool]$Mail = $false, [bool]$Sec = $true, [bool]$Team = $false, $Vis = $null, [int]$Owners = 2, [bool]$Synced = $false, $Rule = $null)
            $g = [pscustomobject]@{ id = NewId; displayName = $Name; groupTypes = $Types; mailEnabled = $Mail; securityEnabled = $Sec; resourceProvisioningOptions = $(if ($Team) { @('Team') } else { @() }); createdDateTime = (Iso (30 + $rng.Next(2000))); visibility = $Vis; mail = $(if ($Mail) { (($Name -replace '[^A-Za-z0-9]', '').ToLower() + "@$dom") } else { $null }); onPremisesSyncEnabled = $Synced; membershipRule = $Rule; owners = $(if ($Owners -gt 0) { @(1..$Owners | ForEach-Object { [pscustomobject]@{ id = NewId } }) } else { @() }) }
            $groups.Add($g); $g
        }
        $gBreakGlass = AddGroup 'CA-Exclude-BreakGlass' -Owners 1
        $gPilot = AddGroup 'CA-Pilot-CompliantDevice' -Owners 1
        foreach ($dp in $depts) { $null = AddGroup "SG-$dp" -Synced $true -Owners 0 }
        foreach ($s in @('E5', 'E3', 'Copilot', 'PowerBI')) { $null = AddGroup "LIC-M365-$s-Users" -Owners 2 }
        foreach ($dp in $depts) { $null = AddGroup "All $dp" -Types @('DynamicMembership') -Rule "user.department -eq `"$dp`"" -Owners 1 }
        $teamNames = @('Project Atlas', 'Project Nimbus', 'Real Estate Deals', 'Litigation Hub', 'IT Team', 'Finance Close', 'BD Pitches', 'Knowledge Lawyers', 'Trainee Intake 2026', 'Office Moves', 'Social Committee', 'Dubai Office', 'Singapore Office', 'Banking Transactions', 'Employment Updates', 'Marketing Campaigns', 'Client Portal Pilot', 'Copilot Champions', 'DEI Network', 'Wellbeing')
        foreach ($t in $teamNames) { $null = AddGroup $t -Types @('Unified') -Mail $true -Sec $false -Team $true -Vis $(if (Chance 0.3) { 'Public' } else { 'Private' }) -Owners $(if (Chance 0.15) { 0 } else { 1 + $rng.Next(3) }) }
        for ($i = 0; $i -lt 18; $i++) { $null = AddGroup "Matter $(Pick $last) v $(Pick $last)" -Types @('Unified') -Mail $true -Sec $false -Vis 'Private' -Owners $(if (Chance 0.1) { 0 } else { 2 }) }
        foreach ($n in @('All Staff', 'London Office', 'Partners', 'IT Notifications', 'Board', 'Newsletter', 'Client Alerts', 'Facilities')) { $null = AddGroup $n -Mail $true -Sec $false -Synced $true -Owners 1 }
        $D.Groups = $groups.ToArray()
        $D.GroupMembers = @{ "$($gBreakGlass.id)" = @($bg1.id); "$($gPilot.id)" = @($members | Select-Object -First 25 | ForEach-Object { $_.id }) }

        # Roles
        $roles = [ordered]@{ '62e90394-69f5-4237-9190-012177145e10' = 'Global Administrator'; 'e8611ab8-c189-46e8-94e1-60213ab1f814' = 'Privileged Role Administrator'; '29232cdf-9323-42fd-ade2-1d097af3e4de' = 'Exchange Administrator'; '3a2c62db-5318-420d-8d74-23affee5d9d5' = 'Intune Administrator'; '194ae4cb-b126-40b2-bd5b-6091b380977d' = 'Security Administrator'; 'fe930be7-5e62-47db-91af-98c3a49a38b1' = 'User Administrator'; '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3' = 'Application Administrator'; 'f2ef992c-3afb-46b9-b7cf-a126ee74c451' = 'Global Reader'; '729827e3-9c14-49f7-bb1b-9608f156bbb8' = 'Helpdesk Administrator' }
        $D.RoleDefs = @($roles.Keys | ForEach-Object { [pscustomobject]@{ id = $_; displayName = $roles[$_]; isBuiltIn = $true } })
        function Principal { param($U) [pscustomobject]@{ '@odata.type' = '#microsoft.graph.user'; id = $U.id; displayName = $U.displayName; userPrincipalName = $U.userPrincipalName } }
        $helpdesk = @($members | Where-Object { $_.department -eq 'IT' } | Select-Object -First 4)
        $assign = New-Object System.Collections.Generic.List[object]
        foreach ($u in @($me, $priya, $bg1, $bg2)) { $assign.Add([pscustomobject]@{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = $u.id; directoryScopeId = '/'; principal = (Principal $u) }) }
        $assign.Add([pscustomobject]@{ roleDefinitionId = '29232cdf-9323-42fd-ade2-1d097af3e4de'; principalId = $priya.id; directoryScopeId = '/'; principal = (Principal $priya) })
        $assign.Add([pscustomobject]@{ roleDefinitionId = '3a2c62db-5318-420d-8d74-23affee5d9d5'; principalId = $tom.id; directoryScopeId = '/'; principal = (Principal $tom) })
        $assign.Add([pscustomobject]@{ roleDefinitionId = '194ae4cb-b126-40b2-bd5b-6091b380977d'; principalId = $tom.id; directoryScopeId = '/'; principal = (Principal $tom) })
        foreach ($u in $helpdesk) { $assign.Add([pscustomobject]@{ roleDefinitionId = '729827e3-9c14-49f7-bb1b-9608f156bbb8'; principalId = $u.id; directoryScopeId = '/'; principal = (Principal $u) }) }
        $assign.Add([pscustomobject]@{ roleDefinitionId = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'; principalId = $svcScan.id; directoryScopeId = '/'; principal = (Principal $svcScan) })
        $D.RoleAssign = $assign.ToArray()
        $D.RoleElig = @(
            [pscustomobject]@{ roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; principalId = $tom.id; directoryScopeId = '/'; principal = (Principal $tom); scheduleInfo = [pscustomobject]@{ expiration = [pscustomobject]@{ endDateTime = (Iso (-180)) } } }
            [pscustomobject]@{ roleDefinitionId = 'e8611ab8-c189-46e8-94e1-60213ab1f814'; principalId = $priya.id; directoryScopeId = '/'; principal = (Principal $priya); scheduleInfo = [pscustomobject]@{ expiration = [pscustomobject]@{ endDateTime = $null } } }
            [pscustomobject]@{ roleDefinitionId = 'fe930be7-5e62-47db-91af-98c3a49a38b1'; principalId = $helpdesk[0].id; directoryScopeId = '/'; principal = (Principal $helpdesk[0]); scheduleInfo = [pscustomobject]@{ expiration = [pscustomobject]@{ endDateTime = (Iso (-60)) } } }
        )
        $adminIds = @($D.RoleAssign | ForEach-Object { $_.principalId }) + @($D.RoleElig | ForEach-Object { $_.principalId })

        # MFA registration
        $D.Mfa = @($D.Users | Where-Object { $_.accountEnabled } | ForEach-Object {
                $isAdmin = $adminIds -contains $_.id
                $reg = if ($_.id -eq $svcScan.id -or $_.id -eq $tom.id) { $false } elseif ($_.userType -eq 'Guest') { Chance 0.5 } else { -not (Chance 0.05) }
                $methods = @()
                if ($reg) { $methods += 'microsoftAuthenticatorPush'; if (Chance 0.4) { $methods += 'windowsHelloForBusiness' }; if (Chance 0.15) { $methods += 'fido2' }; if (Chance 0.3) { $methods += 'mobilePhone' }; if (Chance 0.2) { $methods += 'softwareOneTimePasscode' } }
                [pscustomobject]@{ userPrincipalName = $_.userPrincipalName; userDisplayName = $_.displayName; userType = $_.userType.ToLower(); isAdmin = $isAdmin; isMfaRegistered = $reg; isMfaCapable = $reg; isPasswordlessCapable = ($methods -contains 'fido2' -or $methods -contains 'windowsHelloForBusiness'); isSsprRegistered = $reg; defaultMfaMethod = $(if ($reg) { 'push' } else { 'none' }); methodsRegistered = $methods }
            })

        # Conditional Access
        function Pol { param($Name, $State, $Users, $Apps = @{ includeApplications = @('All') }, $Grant = $null, $Client = @('all'), $Plat = $null, $Loc = $null, $Session = $null, [double]$Mod = 40)
            [pscustomobject]@{ id = NewId; displayName = $Name; state = $State; createdDateTime = (Iso ($Mod + 300)); modifiedDateTime = (Iso $Mod)
                conditions = [pscustomobject]@{ users = [pscustomobject]$Users; applications = [pscustomobject]$Apps; clientAppTypes = $Client; platforms = $(if ($Plat) { [pscustomobject]@{ includePlatforms = $Plat } } else { $null }); locations = $(if ($Loc) { [pscustomobject]@{ includeLocations = $Loc } } else { $null }) }
                grantControls = $Grant; sessionControls = $Session }
        }
        $baseUsers = @{ includeUsers = @('All'); excludeUsers = @(); includeGroups = @(); excludeGroups = @("$($gBreakGlass.id)"); includeRoles = @(); excludeRoles = @() }
        $u1 = $baseUsers.Clone(); $u1.excludeUsers = @($svcScan.id)
        $D.Ca = @(
            (Pol 'CA001 - Require MFA for all users' 'enabled' $u1 -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('mfa') }) -Mod 120)
            (Pol 'CA002 - Block legacy authentication' 'enabled' $baseUsers -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('block') }) -Client @('exchangeActiveSync', 'other') -Mod 400)
            (Pol 'CA003 - Phishing-resistant MFA for admins' 'enabled' @{ includeUsers = @(); excludeUsers = @(); includeGroups = @(); excludeGroups = @("$($gBreakGlass.id)"); includeRoles = @('62e90394-69f5-4237-9190-012177145e10', '194ae4cb-b126-40b2-bd5b-6091b380977d', '29232cdf-9323-42fd-ade2-1d097af3e4de'); excludeRoles = @() } -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @(); authenticationStrength = [pscustomobject]@{ displayName = 'Phishing-resistant MFA' } }) -Mod 30)
            (Pol 'CA004 - Require compliant device (Windows)' 'enabled' $baseUsers -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('compliantDevice', 'domainJoinedDevice') }) -Plat @('windows') -Mod 210)
            (Pol 'CA005 - Block high sign-in risk' 'enabledForReportingButNotEnforced' $baseUsers -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('block') }) -Mod 9)
            (Pol 'CA006 - Guests require MFA' 'enabled' @{ includeUsers = @('GuestsOrExternalUsers'); excludeUsers = @(); includeGroups = @(); excludeGroups = @(); includeRoles = @(); excludeRoles = @() } -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('mfa') }) -Mod 300)
            (Pol 'CA007 - Sign-in frequency on unmanaged devices' 'enabled' $baseUsers -Apps @{ includeApplications = @('Office365') } -Session ([pscustomobject]@{ signInFrequency = [pscustomobject]@{ value = 8; type = 'hours' } }) -Mod 75)
            (Pol 'CA008 - Block sign-ins from high-risk countries' 'enabled' $baseUsers -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('block') }) -Loc @('Blocked countries') -Mod 160)
            (Pol 'CA009 - Old test policy' 'disabled' @{ includeUsers = @($tom.id); excludeUsers = @(); includeGroups = @(); excludeGroups = @(); includeRoles = @(); excludeRoles = @() } -Grant ([pscustomobject]@{ operator = 'OR'; builtInControls = @('mfa') }) -Mod 700)
        )
        $D.Risky = @(
            [pscustomobject]@{ userDisplayName = $members[40].displayName; userPrincipalName = $members[40].userPrincipalName; riskLevel = 'high'; riskState = 'atRisk'; riskDetail = 'none'; riskLastUpdatedDateTime = (Iso 0.4) }
            [pscustomobject]@{ userDisplayName = $members[77].displayName; userPrincipalName = $members[77].userPrincipalName; riskLevel = 'medium'; riskState = 'atRisk'; riskDetail = 'none'; riskLastUpdatedDateTime = (Iso 2) }
        )

        # Secure Score
        $controls = @(
            @('AdminMFAV2', 'Ensure multifactor authentication is enabled for all users in administrative roles', 10, 'Identity', 'Low', 'Low'),
            @('MFARegistrationV2', 'Ensure all users can complete multifactor authentication', 9, 'Identity', 'Moderate', 'Low'),
            @('BlockLegacyAuthentication', 'Block legacy authentication', 8, 'Identity', 'Moderate', 'Low'),
            @('SigninRiskPolicy', 'Turn on sign-in risk policy', 7, 'Identity', 'Moderate', 'Moderate'),
            @('UserRiskPolicy', 'Turn on user risk policy', 7, 'Identity', 'Moderate', 'Moderate'),
            @('IntegratedApps', 'Do not allow users to grant consent to unreliable applications', 4, 'Apps', 'Moderate', 'Low'),
            @('OneAdmin', 'Designate more than one global admin', 1, 'Identity', 'Low', 'Low'),
            @('RoleOverlap', 'Use least privileged administrative roles', 1, 'Identity', 'Low', 'Low'),
            @('PWAgePolicyNew', 'Do not expire passwords', 8, 'Identity', 'Moderate', 'Low'),
            @('SelfServicePasswordReset', 'Enable self-service password reset', 1, 'Identity', 'Moderate', 'Low'),
            @('mdo_safelinksforemail', 'Turn on Safe Links for email', 9, 'Apps', 'Low', 'Low'),
            @('mdo_safeattachments', 'Turn on Safe Attachments in block mode', 8, 'Apps', 'Low', 'Low'),
            @('mdo_zapspam', 'Ensure zero-hour auto purge is enabled', 9, 'Apps', 'Low', 'Low'),
            @('mdo_antiphishingpolicies', 'Set the phishing email level threshold at 2 or higher', 9, 'Apps', 'Low', 'Low'),
            @('exo_mailboxaudit', 'Ensure mailbox auditing for all users is enabled', 5, 'Data', 'Low', 'Low'),
            @('exo_individualsharing', 'Ensure calendar details sharing with external users is disabled', 2, 'Data', 'Moderate', 'Low'),
            @('spo_idle_session_timeout', 'Ensure idle session timeout is set for unmanaged devices', 3, 'Data', 'Moderate', 'Low'),
            @('meeting_restrictanonymousjoin_v1', 'Restrict anonymous users from joining meetings', 4, 'Apps', 'Moderate', 'Low'),
            @('scid_2002', 'Turn on Microsoft Defender Antivirus PUA protection in block mode', 9, 'Device', 'Moderate', 'Low'),
            @('scid_2090', 'Block credential stealing from the Windows local security authority subsystem', 9, 'Device', 'Moderate', 'Moderate'),
            @('scid_2091', 'Block executable content from email client and webmail', 9, 'Device', 'Low', 'Low'),
            @('scid_10', 'Enable BitLocker on all managed Windows devices', 9, 'Device', 'Moderate', 'Moderate'),
            @('scid_2016', 'Turn on Microsoft Defender Firewall', 8, 'Device', 'Low', 'Low'),
            @('scid_5090', 'Update Microsoft Edge to the latest version', 5, 'Device', 'Low', 'Low')
        )
        $D.ControlProfiles = @($controls | ForEach-Object { [pscustomobject]@{ id = $_[0]; title = $_[1]; maxScore = $_[2]; controlCategory = $_[3]; userImpact = $_[4]; implementationCost = $_[5]; service = $(switch ($_[3]) { 'Identity' { 'AzureAD' } 'Device' { 'MDATP' } 'Data' { 'EXO' } default { 'MDO' } }); deprecated = $false; actionUrl = 'https://security.microsoft.com/securescore' } })
        $scoreFrac = @{ AdminMFAV2 = 0.6; MFARegistrationV2 = 0.94; BlockLegacyAuthentication = 1; SigninRiskPolicy = 0; UserRiskPolicy = 0; IntegratedApps = 0; OneAdmin = 1; RoleOverlap = 0; PWAgePolicyNew = 1; SelfServicePasswordReset = 1; mdo_safelinksforemail = 1; mdo_safeattachments = 0.5; mdo_zapspam = 1; mdo_antiphishingpolicies = 0.5; exo_mailboxaudit = 1; exo_individualsharing = 0; spo_idle_session_timeout = 0; meeting_restrictanonymousjoin_v1 = 0; scid_2002 = 0.7; scid_2090 = 0.4; scid_2091 = 0.8; scid_10 = 0.96; scid_2016 = 0.98; scid_5090 = 0.6 }
        $cs = @($controls | ForEach-Object { [pscustomobject]@{ controlName = $_[0]; controlCategory = $_[3]; score = [math]::Round($_[2] * $scoreFrac[$_[0]], 2) } })
        $maxScore = 312.0; $cur = 219.0
        $D.ScoreLatest = [pscustomobject]@{ id = 'score-0'; createdDateTime = (Iso 0.3); currentScore = $cur; maxScore = $maxScore; controlScores = $cs; averageComparativeScores = @([pscustomobject]@{ basis = 'AllTenants'; averageScore = 151.2 }, [pscustomobject]@{ basis = 'TotalSeats'; averageScore = 176.8 }) }
        $D.ScoreHistory = @(1..29 | ForEach-Object { [pscustomobject]@{ id = "score-$_"; createdDateTime = (Iso ($_ + 0.3)); currentScore = [math]::Round($cur - ($_ * 0.9) - [math]::Max(0, ($_ - 18)) * 1.4 + ($rng.NextDouble() - 0.5) * 2, 1); maxScore = $maxScore } })

        $D.Alerts = @(
            [pscustomobject]@{ title = 'Suspicious inbox manipulation rule'; severity = 'high'; status = 'new'; serviceSource = 'microsoftDefenderForOffice365'; category = 'CredentialAccess'; createdDateTime = (Iso 0.6); lastUpdateDateTime = (Iso 0.5); assignedTo = $null; alertWebUrl = 'https://security.microsoft.com/alerts' }
            [pscustomobject]@{ title = 'Possible BEC financial fraud'; severity = 'high'; status = 'inProgress'; serviceSource = 'microsoftDefenderForOffice365'; category = 'InitialAccess'; createdDateTime = (Iso 1.2); lastUpdateDateTime = (Iso 0.2); assignedTo = $priya.userPrincipalName; alertWebUrl = 'https://security.microsoft.com/alerts' }
            [pscustomobject]@{ title = 'Atypical travel'; severity = 'medium'; status = 'new'; serviceSource = 'azureAdIdentityProtection'; category = 'InitialAccess'; createdDateTime = (Iso 2); lastUpdateDateTime = (Iso 2); assignedTo = $null; alertWebUrl = 'https://security.microsoft.com/alerts' }
            [pscustomobject]@{ title = 'Suspicious PowerShell command line'; severity = 'medium'; status = 'new'; serviceSource = 'microsoftDefenderForEndpoint'; category = 'Execution'; createdDateTime = (Iso 3); lastUpdateDateTime = (Iso 3); assignedTo = $null; alertWebUrl = 'https://security.microsoft.com/alerts' }
            [pscustomobject]@{ title = 'Mass download by a single user'; severity = 'medium'; status = 'inProgress'; serviceSource = 'microsoftDefenderForCloudApps'; category = 'Exfiltration'; createdDateTime = (Iso 4); lastUpdateDateTime = (Iso 1); assignedTo = $tom.userPrincipalName; alertWebUrl = 'https://security.microsoft.com/alerts' }
            [pscustomobject]@{ title = 'Unusual volume of external file sharing'; severity = 'low'; status = 'new'; serviceSource = 'microsoftDefenderForCloudApps'; category = 'Exfiltration'; createdDateTime = (Iso 6); lastUpdateDateTime = (Iso 6); assignedTo = $null; alertWebUrl = 'https://security.microsoft.com/alerts' }
            [pscustomobject]@{ title = 'Email reported by user as malware or phish'; severity = 'informational'; status = 'resolved'; serviceSource = 'microsoftDefenderForOffice365'; category = 'InitialAccess'; createdDateTime = (Iso 8); lastUpdateDateTime = (Iso 7); assignedTo = $null; alertWebUrl = 'https://security.microsoft.com/alerts' }
        )

        # Devices
        $devices = New-Object System.Collections.Generic.List[object]
        $activeMembers = @($members | Where-Object { $_.accountEnabled -and $_.assignedLicenses.Count -and $_.jobTitle -notin 'Shared mailbox', 'Service account' })
        $winModels = @(@('Microsoft Corporation', 'Surface Laptop 6'), @('Microsoft Corporation', 'Surface Pro 10'), @('LENOVO', 'ThinkPad X1 Carbon Gen 12'), @('LENOVO', 'ThinkPad T14s Gen 5'), @('Dell Inc.', 'Latitude 7450'), @('HP', 'EliteBook 840 G11'))
        $i = 0
        foreach ($u in $activeMembers) {
            $i++
            $mm = Pick $winModels
            $win10 = Chance 0.17
            $osv = if ($win10) { '10.0.19045.' + $(if (Chance 0.58) { 5247 } else { Pick @(5131, 5011, 4894) }) } elseif (Chance 0.7) { '10.0.26100.' + $(if (Chance 0.74) { 2454 } else { Pick @(2314, 2161, 2033) }) } else { '10.0.22631.' + $(if (Chance 0.68) { 4602 } else { Pick @(4460, 4317) }) }
            $stale = Chance 0.035
            $state = if ($stale) { 'noncompliant' } elseif (Chance 0.045) { 'noncompliant' } elseif (Chance 0.015) { 'inGracePeriod' } else { 'compliant' }
            $devices.Add([pscustomobject]@{ id = NewId; deviceName = ('HBL-{0}{1:D4}' -f $(if ($win10) { 'W10-' } else { 'LT-' }), $i); operatingSystem = 'Windows'; osVersion = $osv; complianceState = $state; lastSyncDateTime = (Iso $(if ($stale) { 35 + $rng.Next(120) } else { $rng.NextDouble() * 2 })); enrolledDateTime = (Iso (60 + $rng.Next(900))); userPrincipalName = $u.userPrincipalName; manufacturer = $mm[0]; model = $mm[1]; isEncrypted = -not (Chance 0.025); managedDeviceOwnerType = 'company'; serialNumber = ('PF{0}' -f $rng.Next(100000, 999999)); managementAgent = $(if (Chance 0.3) { 'configurationManagerClientMdm' } else { 'mdm' }) })
        }
        foreach ($u in ($activeMembers | Select-Object -First 70)) {
            $ios = Chance 0.75
            $devices.Add([pscustomobject]@{ id = NewId; deviceName = $(if ($ios) { "$($u.givenName)'s iPhone" } else { "$($u.givenName)'s Pixel" }); operatingSystem = $(if ($ios) { 'iOS' } else { 'Android' }); osVersion = $(if ($ios) { Pick @('18.6.2', '18.7', '17.7.10', '18.5') } else { Pick @('15', '14') }); complianceState = $(if (Chance 0.06) { 'noncompliant' } else { 'compliant' }); lastSyncDateTime = (Iso ($rng.NextDouble() * 3)); enrolledDateTime = (Iso (30 + $rng.Next(600))); userPrincipalName = $u.userPrincipalName; manufacturer = $(if ($ios) { 'Apple' } else { 'Google' }); model = $(if ($ios) { Pick @('iPhone 16', 'iPhone 15 Pro', 'iPhone 14') } else { 'Pixel 9' }); isEncrypted = $true; managedDeviceOwnerType = $(if (Chance 0.35) { 'personal' } else { 'company' }); serialNumber = ''; managementAgent = 'mdm' })
        }
        foreach ($k in 1..6) { $devices.Add([pscustomobject]@{ id = NewId; deviceName = "HBL-MAC-$k"; operatingSystem = 'macOS'; osVersion = '15.6.1'; complianceState = 'compliant'; lastSyncDateTime = (Iso 0.5); enrolledDateTime = (Iso 300); userPrincipalName = (Pick $activeMembers).userPrincipalName; manufacturer = 'Apple'; model = 'MacBook Pro'; isEncrypted = $true; managedDeviceOwnerType = 'company'; serialNumber = ''; managementAgent = 'mdm' }) }
        $D.Devices = $devices.ToArray()
        $D.CompliancePolicies = @(
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.windows10CompliancePolicy'; displayName = 'Windows - Baseline compliance'; createdDateTime = (Iso 800); lastModifiedDateTime = (Iso 45) }
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.iosCompliancePolicy'; displayName = 'iOS - Minimum OS and passcode'; createdDateTime = (Iso 800); lastModifiedDateTime = (Iso 90) }
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.androidWorkProfileCompliancePolicy'; displayName = 'Android - Work profile'; createdDateTime = (Iso 600); lastModifiedDateTime = (Iso 120) }
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.macOSCompliancePolicy'; displayName = 'macOS - FileVault and firewall'; createdDateTime = (Iso 400); lastModifiedDateTime = (Iso 200) }
        )

        # Apps
        $appNames = @('HR Connector - Workday', 'Payroll Export', 'DocuSign Integration', 'ServiceNow Connector', 'Power BI Embedded', 'Backup - M365 Backup Service', 'Legacy Sync App', 'Website Contact Form', 'Room Booking Bot', 'Document Management - Sync', 'Client Portal API', 'Expenses Integration', 'Intranet Search Crawler', 'Time Recording Mobile', 'Marketing Automation', 'Billing Data Export', 'eDiscovery Tool', 'Teams Recording Policy', 'Azure DevOps Pipeline', 'Monitoring - Log Ingest', 'Old Test App 2021', 'Conflict Search API', 'Visitor Management', 'Print Management', 'Data Warehouse Loader', 'Signature Manager', 'KYC Screening', 'Matter Intake Form', 'Contract Analytics', 'PowerApps Custom Connector')
        $apps = New-Object System.Collections.Generic.List[object]; $D.AppSignIns = New-Object System.Collections.Generic.List[object]
        $k = 0
        foreach ($n in $appNames) {
            $k++
            $days = switch ($k) { 3 { 12 } 7 { 33 } 9 { 51 } 14 { -20 } 21 { -400 } 17 { -45 } default { 120 + $rng.Next(600) } }
            $appId = NewId
            $apps.Add([pscustomobject]@{ id = NewId; appId = $appId; displayName = $n; createdDateTime = (Iso (100 + $rng.Next(1500))); signInAudience = $(if ($k -eq 11) { 'AzureADMultipleOrgs' } else { 'AzureADMyOrg' }); passwordCredentials = @([pscustomobject]@{ displayName = 'Client secret'; endDateTime = (Iso (-$days)) }); keyCredentials = $(if ($k % 5 -eq 0) { @([pscustomobject]@{ displayName = 'CN=integration'; endDateTime = (Iso (-($days + 200))) }) } else { @() }); owners = $(if ($k -in 7, 12, 21, 26) { @() } else { @(1..(1 + $rng.Next(2)) | ForEach-Object { [pscustomobject]@{ id = NewId } }) }) })
            $D.AppSignIns.Add([pscustomobject]@{ appId = $appId; lastSignInActivity = [pscustomobject]@{ lastSignInDateTime = $(if ($k -in 7, 21, 25, 28) { (Iso (150 + $rng.Next(300))) } else { (Iso ($rng.NextDouble() * 5)) }) } })
        }
        $D.Apps = $apps.ToArray()
        $D.AppSignIns = $D.AppSignIns.ToArray()
        $sps = New-Object System.Collections.Generic.List[object]
        foreach ($a in $D.Apps) { $sps.Add([pscustomobject]@{ id = NewId; appId = $a.appId; displayName = $a.displayName; tags = @('WindowsAzureActiveDirectoryIntegratedApp'); preferredSingleSignOnMode = $null; preferredTokenSigningKeyEndDateTime = $null; servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = $D.Org.id }) }
        $saml = @(@('Workday', 270), @('ServiceNow', 41), @('Salesforce', 12), @('Benefits Portal', 410), @('Travel Portal', -6), @('Learning Platform', 190), @('Research Database', 330), @('Expense Cloud', 88), @('Legal Research Online', 150))
        foreach ($sa in $saml) { $sps.Add([pscustomobject]@{ id = NewId; appId = NewId; displayName = $sa[0]; tags = @('WindowsAzureActiveDirectoryIntegratedApp', 'WindowsAzureActiveDirectoryCustomSingleSignOnApplication'); preferredSingleSignOnMode = 'saml'; preferredTokenSigningKeyEndDateTime = (Iso (-$sa[1])); servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = 'aaaaaaaa-0000-0000-0000-000000000001' }) }
        $pdf = [pscustomobject]@{ id = NewId; appId = NewId; displayName = 'Free PDF Converter Online'; tags = @('WindowsAzureActiveDirectoryIntegratedApp'); preferredSingleSignOnMode = $null; preferredTokenSigningKeyEndDateTime = $null; servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = 'bbbbbbbb-0000-0000-0000-000000000002' }
        $cal = [pscustomobject]@{ id = NewId; appId = NewId; displayName = 'Calendar Sync Pro'; tags = @('WindowsAzureActiveDirectoryIntegratedApp'); preferredSingleSignOnMode = $null; preferredTokenSigningKeyEndDateTime = $null; servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = 'cccccccc-0000-0000-0000-000000000003' }
        $zoom = [pscustomobject]@{ id = NewId; appId = NewId; displayName = 'Meeting Notes AI'; tags = @('WindowsAzureActiveDirectoryIntegratedApp'); preferredSingleSignOnMode = $null; preferredTokenSigningKeyEndDateTime = $null; servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = 'dddddddd-0000-0000-0000-000000000004' }
        $graph = [pscustomobject]@{ id = 'demo-graph-sp'; appId = '00000003-0000-0000-c000-000000000000'; displayName = 'Microsoft Graph'; tags = @(); preferredSingleSignOnMode = $null; preferredTokenSigningKeyEndDateTime = $null; servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'
            appRoles = @(@('Mail.ReadWrite', 'r1'), @('Directory.ReadWrite.All', 'r2'), @('Files.Read.All', 'r3'), @('User.Read.All', 'r4'), @('Sites.Selected', 'r5'), @('Calendars.Read', 'r6') | ForEach-Object { [pscustomobject]@{ value = $_[0]; id = $_[1] } }) }
        foreach ($x in @($pdf, $cal, $zoom, $graph)) { $sps.Add($x) }
        foreach ($n in @('Office 365 Exchange Online', 'Office 365 SharePoint Online', 'Microsoft Teams', 'Microsoft Intune')) { $sps.Add([pscustomobject]@{ id = NewId; appId = NewId; displayName = $n; tags = @(); preferredSingleSignOnMode = $null; preferredTokenSigningKeyEndDateTime = $null; servicePrincipalType = 'Application'; accountEnabled = $true; appOwnerOrganizationId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a' }) }
        $D.Sps = $sps.ToArray()
        $D.Grants = @(
            @(1..3 | ForEach-Object { [pscustomobject]@{ clientId = $pdf.id; resourceId = $graph.id; consentType = 'Principal'; principalId = $members[$_ * 9].id; scope = 'openid profile offline_access Mail.Read Files.ReadWrite.All' } })
            [pscustomobject]@{ clientId = $cal.id; resourceId = $graph.id; consentType = 'AllPrincipals'; principalId = $null; scope = 'User.Read Calendars.ReadWrite' }
            @(1..7 | ForEach-Object { [pscustomobject]@{ clientId = $zoom.id; resourceId = $graph.id; consentType = 'Principal'; principalId = $members[$_ * 13].id; scope = 'User.Read openid profile' } })
        ) | ForEach-Object { $_ }
        $legacy = $D.Sps | Where-Object { $_.displayName -eq 'Legacy Sync App' } | Select-Object -First 1
        $backup = $D.Sps | Where-Object { $_.displayName -eq 'Backup - M365 Backup Service' } | Select-Object -First 1
        $hr = $D.Sps | Where-Object { $_.displayName -eq 'HR Connector - Workday' } | Select-Object -First 1
        $D.GraphAssign = @(
            [pscustomobject]@{ principalType = 'ServicePrincipal'; principalId = $legacy.id; principalDisplayName = $legacy.displayName; appRoleId = 'r2' }
            [pscustomobject]@{ principalType = 'ServicePrincipal'; principalId = $backup.id; principalDisplayName = $backup.displayName; appRoleId = 'r1' }
            [pscustomobject]@{ principalType = 'ServicePrincipal'; principalId = $backup.id; principalDisplayName = $backup.displayName; appRoleId = 'r3' }
            [pscustomobject]@{ principalType = 'ServicePrincipal'; principalId = $hr.id; principalDisplayName = $hr.displayName; appRoleId = 'r4' }
        )

        # Service health and Message centre
        $svcs = @('Exchange Online', 'Microsoft Teams', 'SharePoint Online', 'OneDrive for Business', 'Microsoft Entra', 'Microsoft Intune', 'Microsoft Defender XDR', 'Power BI', 'Microsoft 365 apps', 'Microsoft Purview', 'Planner', 'Microsoft Copilot (Microsoft 365)')
        $D.Health = @($svcs | ForEach-Object { [pscustomobject]@{ service = $_; status = $(switch ($_) { 'Exchange Online' { 'serviceDegradation' } 'Microsoft Copilot (Microsoft 365)' { 'investigating' } default { 'serviceOperational' } }) } })
        $D.Issues = @(
            [pscustomobject]@{ id = 'EX1180442'; service = 'Exchange Online'; classification = 'incident'; title = 'Some users may experience delays receiving external email'; status = 'serviceDegradation'; startDateTime = (Iso 0.4); lastModifiedDateTime = (Iso 0.05); impactDescription = 'Inbound messages from external senders may be delayed by up to 45 minutes.' }
            [pscustomobject]@{ id = 'CP1180510'; service = 'Microsoft Copilot (Microsoft 365)'; classification = 'advisory'; title = 'Copilot responses in Outlook may be slower than expected'; status = 'investigating'; startDateTime = (Iso 0.2); lastModifiedDateTime = (Iso 0.1); impactDescription = 'Users may notice slower responses.' }
            [pscustomobject]@{ id = 'TM1179923'; service = 'Microsoft Teams'; classification = 'advisory'; title = 'Meeting recordings may take longer to appear in chat'; status = 'serviceRestored'; startDateTime = (Iso 1.5); lastModifiedDateTime = (Iso 0.8); impactDescription = 'Recordings are delayed but not lost.' }
        )
        $mcTitles = @('Retirement of SharePoint Add-Ins', 'Microsoft Entra: update to authentication methods policy', 'New Outlook for Windows becomes default', 'Teams: new meeting recap experience', 'Exchange Online: SMTP AUTH basic auth retirement', 'Intune: end of support for Android 10', 'Microsoft 365 Copilot: new admin controls', 'Purview: changes to retention labels UI', 'Defender for Office 365: Safe Links updates', 'OneDrive: sync client minimum version', 'Planner: premium plans rollout', 'Power BI: license changes for embedded', 'Windows: hotpatch for Windows 11 Enterprise', 'Entra ID: MFA enforcement for admin portals', 'Teams Rooms: firmware update required', 'SharePoint: classic site templates retirement')
        $j = 0
        $D.Messages = @($mcTitles | ForEach-Object { $j++; [pscustomobject]@{ id = ('MC{0}' -f (1180000 + $j * 37)); title = $_; services = @((Pick $svcs)); category = (Pick @('planForChange', 'stayInformed', 'preventOrFixIssue')); isMajorChange = (Chance 0.3); actionRequiredByDateTime = $(if ($j -in 1, 5, 6, 14) { (Iso (-($j * 4 + 6))) } else { $null }); lastModifiedDateTime = (Iso ($j * 1.7)) } })

        # Usage
        $D.UsageServices = [pscustomobject]@{ reportRefreshDate = (Iso 2).Substring(0, 10); exchangeActive = 371; exchangeInactive = 22; oneDriveActive = 344; oneDriveInactive = 49; sharePointActive = 352; sharePointInactive = 41; teamsActive = 366; teamsInactive = 27; yammerActive = 41; yammerInactive = 352; office365Active = 378; office365Inactive = 15 }
        $sharedUpns = @($shared | ForEach-Object { $_.userPrincipalName })
        $D.Mailboxes = @($members | ForEach-Object {
                $isShared = $sharedUpns -contains $_.userPrincipalName
                $quota = if ($_.assignedLicenses.Count) { 100GB } else { 50GB }
                $used = if ($_.userPrincipalName -like 'bundles@*') { 64GB } elseif (Chance 0.02) { $quota * (0.82 + $rng.NextDouble() * 0.15) } else { $quota * $rng.NextDouble() * 0.45 }
                [pscustomobject]@{ displayName = $_.displayName; userPrincipalName = $_.userPrincipalName; recipientType = $(if ($isShared) { 'Shared' } else { 'User' }); storageUsedInBytes = [int64]$used; prohibitSendReceiveQuotaInBytes = [int64]$quota; itemCount = $rng.Next(2000, 140000); lastActivityDate = (Iso ($rng.Next(30))).Substring(0, 10); hasArchive = (Chance 0.3); isDeleted = $false }
            })
        $D.OneDrive = @($members | Where-Object { $_.assignedLicenses.Count } | ForEach-Object {
                [pscustomobject]@{ ownerDisplayName = $_.displayName; ownerPrincipalName = $_.userPrincipalName; storageUsedInBytes = [int64]($rng.NextDouble() * 60GB); storageAllocatedInBytes = [int64]1TB; fileCount = $rng.Next(100, 40000); activeFileCount = $rng.Next(0, 800); lastActivityDate = (Iso ($rng.Next(60))).Substring(0, 10); siteUrl = "https://harbourline-my.sharepoint.example/personal/$(($_.userPrincipalName -replace '[@\.]', '_'))"; isDeleted = $false }
            })
        $siteNames = @('Intranet', 'IT', 'HR', 'Finance', 'Knowledge', 'Precedents', 'Marketing', 'Client Portal', 'Real Estate', 'Litigation', 'Corporate', 'Banking', 'Employment', 'Facilities', 'Projects', 'Archive 2019', 'Archive 2020', 'Old Extranet', 'Training', 'Policies') + $teamNames
        $D.Sites = @($siteNames | ForEach-Object { $inactive = ($_ -like 'Archive*' -or $_ -eq 'Old Extranet'); [pscustomobject]@{ siteUrl = "https://harbourline.sharepoint.example/sites/$(($_ -replace '[^A-Za-z0-9]', ''))"; siteId = NewId; ownerDisplayName = (Pick $members).displayName; rootWebTemplate = $(if ($teamNames -contains $_) { 'Group' } else { 'Team Site' }); storageUsedInBytes = [int64]($rng.NextDouble() * $(if ($_ -eq 'Precedents' -or $_ -like 'Archive*') { 900GB } else { 120GB })); fileCount = $rng.Next(500, 250000); activeFileCount = $(if ($inactive) { 0 } else { $rng.Next(10, 3000) }); pageViewCount = $(if ($inactive) { 0 } else { $rng.Next(50, 20000) }); lastActivityDate = (Iso $(if ($inactive) { 200 + $rng.Next(500) } else { $rng.Next(20) })).Substring(0, 10); isDeleted = $false } })

        $D.AuthPolicy = [pscustomobject]@{
            policyMigrationState = 'migrationComplete'
            registrationEnforcement = [pscustomobject]@{ authenticationMethodsRegistrationCampaign = [pscustomobject]@{ state = 'enabled' } }
            authenticationMethodConfigurations = @(@('Fido2', 'enabled'), @('MicrosoftAuthenticator', 'enabled'), @('Sms', 'enabled'), @('Voice', 'disabled'), @('TemporaryAccessPass', 'enabled'), @('Email', 'enabled'), @('SoftwareOath', 'enabled'), @('X509Certificate', 'disabled') | ForEach-Object { [pscustomobject]@{ id = $_[0]; state = $_[1]; includeTargets = @([pscustomobject]@{ id = 'all_users'; targetType = 'group' }) } })
        }
        $D.SpoSettings = [pscustomobject]@{ sharingCapability = 'externalUserAndGuestSharing'; isResharingByExternalUsersEnabled = $true; sharingDomainRestrictionMode = 'none'; sharingAllowedDomainList = @(); sharingBlockedDomainList = @(); isUnmanagedSyncAppForTenantRestricted = $false; isLoopEnabled = $true; deletedUserPersonalSiteRetentionPeriodInDays = 365; isSiteCreationEnabled = $false }
        $winDevices = @($D.Devices | Where-Object { $_.operatingSystem -eq 'Windows' })
        $D.Autopilot = @($winDevices | ForEach-Object { [pscustomobject]@{ serialNumber = $_.serialNumber; model = $_.model; manufacturer = $_.manufacturer; groupTag = (Pick @('Standard', 'Standard', 'Kiosk', 'Developer')); deploymentProfileAssignmentStatus = $(if (Chance 0.025) { 'notAssigned' } else { 'assignedUnkownSyncState' }); enrollmentState = 'enrolled'; lastContactedDateTime = $_.lastSyncDateTime; userPrincipalName = $_.userPrincipalName } })
        $D.DeviceConfigs = @(
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.windowsUpdateForBusinessConfiguration'; displayName = 'WUfB Ring 1 - Pilot'; qualityUpdatesDeferralPeriodInDays = 0; featureUpdatesDeferralPeriodInDays = 0; qualityUpdatesPaused = $false; featureUpdatesPaused = $false; deadlineForQualityUpdatesInDays = 2; lastModifiedDateTime = (Iso 30) }
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.windowsUpdateForBusinessConfiguration'; displayName = 'WUfB Ring 2 - Broad'; qualityUpdatesDeferralPeriodInDays = 7; featureUpdatesDeferralPeriodInDays = 60; qualityUpdatesPaused = $true; featureUpdatesPaused = $false; deadlineForQualityUpdatesInDays = 3; lastModifiedDateTime = (Iso 4) }
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.windowsUpdateForBusinessConfiguration'; displayName = 'WUfB Ring 3 - Critical devices'; qualityUpdatesDeferralPeriodInDays = 14; featureUpdatesDeferralPeriodInDays = 120; qualityUpdatesPaused = $false; featureUpdatesPaused = $false; deadlineForQualityUpdatesInDays = 5; lastModifiedDateTime = (Iso 90) }
            [pscustomobject]@{ '@odata.type' = '#microsoft.graph.windows10EndpointProtectionConfiguration'; displayName = 'Windows - Endpoint protection'; lastModifiedDateTime = (Iso 60) }
        )
        $D.MobileApps = @(@('Microsoft 365 Apps', 0), @('Company Portal', 0), @('Adobe Acrobat Reader', 14), @('Google Chrome', 1), @('7-Zip', 0), @('Document Management Client', 3), @('Legacy VPN Client', 9), @('Zoom Workplace', 2), @('Microsoft Teams', 0), @('Notepad++', 0), @('Litera Compare', 1), @('Time Recording', 0) | ForEach-Object {
                $id = NewId
                [pscustomobject]@{ id = $id; displayName = $_[0]; '@odata.type' = $(if ($_[0] -like 'Microsoft 365*') { '#microsoft.graph.officeSuiteApp' } else { '#microsoft.graph.win32LobApp' }); _sum = [pscustomobject]@{ installedDeviceCount = 280 - $_[1] * 2 + $rng.Next(20); failedDeviceCount = $_[1]; pendingInstallDeviceCount = $rng.Next(6); notInstalledDeviceCount = $rng.Next(4); failedUserCount = [math]::Ceiling($_[1] * 0.8) } }
            })
        $D.Mde = @($winDevices | Select-Object -Skip 11 | ForEach-Object { [pscustomobject]@{ DeviceName = $_.deviceName.ToLower() + '.harbourline.example'; OSPlatform = $(if ($_.osVersion -like '10.0.19*') { 'Windows10' } else { 'Windows11' }); OnboardingStatus = 'Onboarded'; SensorHealthState = $(if (Chance 0.02) { 'Inactive' } else { 'Active' }); ExposureLevel = $(if (Chance 0.03) { 'High' } elseif (Chance 0.25) { 'Medium' } else { 'Low' }); Timestamp = $_.lastSyncDateTime } })

        # ---- v1.1 demo data ----
        foreach ($dv in $D.Devices) { $dv | Add-Member -NotePropertyName azureADDeviceId -NotePropertyValue (NewId) -Force }
        $aadByName = @{}; foreach ($dv in $D.Devices) { $aadByName[$dv.deviceName.ToLower()] = $dv.azureADDeviceId }
        foreach ($m in $D.Mde) { $m | Add-Member -NotePropertyName AadDeviceId -NotePropertyValue $aadByName[($m.DeviceName -split '\.')[0]] -Force }
        $winDev = @($D.Devices | Where-Object { $_.operatingSystem -eq 'Windows' -and $_.isEncrypted })
        $D.BitLocker = @($winDev | Select-Object -Skip 7 | ForEach-Object { [pscustomobject]@{ id = NewId; deviceId = $_.azureADDeviceId; createdDateTime = $_.enrolledDateTime; volumeType = 'operatingSystemVolume' } })
        $countries = @('GB', 'GB', 'GB', 'GB', 'GB', 'GB', 'GB', 'GB', 'IE', 'US', 'SG', 'AE', 'GB', 'GB', 'FR')
        $apps2 = @('Office 365 Exchange Online', 'Microsoft Teams', 'Office 365 SharePoint Online', 'OfficeHome', 'Microsoft Edge', 'Windows Sign In', 'Microsoft 365 Copilot')
        $active = @($D.Users | Where-Object { $_.accountEnabled -and $_.userType -eq 'Member' })
        $sis = New-Object System.Collections.Generic.List[object]
        for ($n = 0; $n -lt 3200; $n++) {
            $u = Pick $active
            $day = $rng.Next(7)
            $hour = if (Chance 0.86) { 7 + $rng.Next(12) } else { $rng.Next(24) }
            $dow = $now.AddDays(-$day).DayOfWeek
            if (($dow -eq 'Saturday' -or $dow -eq 'Sunday') -and (Chance 0.75)) { continue }
            $t = $now.Date.AddDays(-$day).AddHours($hour).AddMinutes($rng.Next(60))
            if ($t -gt $now) { $t = $now.AddMinutes(-$rng.Next(600)) }
            $fail = Chance 0.04
            $sis.Add([pscustomobject]@{ createdDateTime = $t.ToString('o'); userPrincipalName = $u.userPrincipalName; userDisplayName = $u.displayName; appDisplayName = (Pick $apps2); clientAppUsed = (Pick @('Browser', 'Mobile Apps and Desktop clients', 'Mobile Apps and Desktop clients')); location = [pscustomobject]@{ countryOrRegion = (Pick $countries); city = '' }; status = [pscustomobject]@{ errorCode = $(if ($fail) { 50126 } else { 0 }) }; isInteractive = $true; conditionalAccessStatus = 'success' })
        }
        foreach ($k in 1..40) { $u = Pick $active; $sis.Add([pscustomobject]@{ createdDateTime = $now.AddHours(-$rng.Next(160)).ToString('o'); userPrincipalName = $u.userPrincipalName; userDisplayName = $u.displayName; appDisplayName = 'Office 365 Exchange Online'; clientAppUsed = 'Browser'; location = [pscustomobject]@{ countryOrRegion = (Pick @('NG', 'RU', 'BR', 'VN')); city = '' }; status = [pscustomobject]@{ errorCode = 50126 }; isInteractive = $true; conditionalAccessStatus = 'failure' }) }
        $svc = $D.Users | Where-Object { $_.displayName -eq 'svc-scanner' } | Select-Object -First 1
        foreach ($k in 1..60) { $sis.Add([pscustomobject]@{ createdDateTime = $now.AddHours(-$k * 2.5).ToString('o'); userPrincipalName = $svc.userPrincipalName; userDisplayName = $svc.displayName; appDisplayName = 'Office 365 Exchange Online'; clientAppUsed = 'Authenticated SMTP'; location = [pscustomobject]@{ countryOrRegion = 'GB'; city = 'London' }; status = [pscustomobject]@{ errorCode = 0 }; isInteractive = $false; conditionalAccessStatus = 'notApplied' }) }
        foreach ($k in 1..3) { $u = $active[100 + $k * 7]; foreach ($x in 1..(4 + $k)) { $sis.Add([pscustomobject]@{ createdDateTime = $now.AddHours(-$rng.Next(160)).ToString('o'); userPrincipalName = $u.userPrincipalName; userDisplayName = $u.displayName; appDisplayName = 'Office 365 Exchange Online'; clientAppUsed = $(if ($k -eq 3) { 'Exchange ActiveSync' } else { 'IMAP4' }); location = [pscustomobject]@{ countryOrRegion = 'GB'; city = '' }; status = [pscustomobject]@{ errorCode = $(if ($k -eq 3) { 0 } else { 53003 }) }; isInteractive = $false; conditionalAccessStatus = 'failure' }) } }
        $D.SignIns = $sis.ToArray()
        $inviters = @($priya, $tom) + @($active | Select-Object -Skip 50 -First 4)
        $guestsAll = @($D.Users | Where-Object { $_.userType -eq 'Guest' })
        $D.Invites = @($guestsAll | Select-Object -First 31 | ForEach-Object { $by = Pick $inviters; [pscustomobject]@{ activityDisplayName = 'Invite external user'; activityDateTime = (Iso ($rng.Next(88))); result = 'success'; initiatedBy = [pscustomobject]@{ user = [pscustomobject]@{ userPrincipalName = $by.userPrincipalName } }; targetResources = @([pscustomobject]@{ userPrincipalName = $_.userPrincipalName; type = 'User' }) } })
        $pimDefs = @(@($priya, 'Global Administrator', 19), @($tom, 'Global Administrator', 6), @($tom, 'Intune Administrator', 11), @($priya, 'Exchange Administrator', 4), @($helpdesk[0], 'User Administrator', 9))
        $pims = New-Object System.Collections.Generic.List[object]
        foreach ($pd in $pimDefs) { foreach ($x in 1..$pd[2]) { $pims.Add([pscustomobject]@{ activityDateTime = (Iso ($rng.NextDouble() * 29)); initiatedBy = [pscustomobject]@{ user = [pscustomobject]@{ userPrincipalName = $pd[0].userPrincipalName } }; targetResources = @([pscustomobject]@{ type = 'Role'; displayName = $pd[1] }, [pscustomobject]@{ type = 'User'; displayName = $pd[0].displayName }); resultReason = (Pick @('Ticket INC10234 - mailbox permissions', 'Monthly licence review', 'CAB CHG0081 change window', 'Investigating sign-in issue', 'Onboarding new starters')) }) } }
        $D.Pim = $pims.ToArray()
        $D.Authz = [pscustomobject]@{ allowInvitesFrom = 'everyone'; guestUserRoleId = '10dae51f-b6af-4016-8d66-8c2a99b929b3'; allowEmailVerifiedUsersToJoinOrganization = $false; defaultUserRolePermissions = [pscustomobject]@{ allowedToCreateApps = $true; allowedToCreateSecurityGroups = $false; permissionGrantPoliciesAssigned = @('ManagePermissionGrantsForSelf.microsoft-user-default-legacy') } }
        $D.AdminConsent = [pscustomobject]@{ isEnabled = $false; reviewers = @() }
        $D.ConsentReq = @([pscustomobject]@{ appDisplayName = 'Miro'; appId = NewId; userConsentRequests = @(1, 2, 3); pendingScopes = @([pscustomobject]@{ displayName = 'User.Read' }, [pscustomobject]@{ displayName = 'Files.Read.All' }) }, [pscustomobject]@{ appDisplayName = 'Grammarly'; appId = NewId; userConsentRequests = @(1); pendingScopes = @([pscustomobject]@{ displayName = 'Mail.Read' }) })
        $copUsers = @($D.Users | Where-Object { @($_.assignedLicenses | Where-Object { $_.skuId -eq $skuId['Microsoft_365_Copilot'] }).Count })
        $D.Copilot = @($copUsers | ForEach-Object { [pscustomobject]@{ userPrincipalName = $_.userPrincipalName; displayName = $_.displayName; lastActivityDate = $(if (Chance 0.68) { (Iso ($rng.Next(25))).Substring(0, 10) } elseif (Chance 0.5) { (Iso (40 + $rng.Next(60))).Substring(0, 10) } else { $null }); microsoftTeamsCopilotLastActivityDate = $null; wordCopilotLastActivityDate = $null; outlookCopilotLastActivityDate = $null } })
        $rooms = @('LON-7-Boardroom', 'LON-7-Thames', 'LON-7-720', 'LON-6-Fleet', 'LON-6-Strand', 'LON-5-Training', 'MAN-2-Irwell', 'EDI-1-Forth', 'DUB-3-Liffey', 'SGP-12-Marina', 'DXB-9-Creek')
        $ri = 0
        $D.Rooms = @($rooms | ForEach-Object { $ri++; [pscustomobject]@{ id = NewId; deviceType = 'teamsRoom'; companyAssetTag = $_; currentUser = [pscustomobject]@{ displayName = $_ }; hardwareDetail = [pscustomobject]@{ manufacturer = (Pick @('Logitech', 'Yealink', 'Poly')); model = (Pick @('Rally Bar', 'MeetingBar A30', 'Studio X50')) }; healthStatus = $(switch ($ri) { 3 { 'critical' } 9 { 'offline' } 5 { 'nonUrgent' } default { 'healthy' } }); activityState = $(if ($ri -eq 9) { 'unknown' } elseif (Chance 0.3) { 'busy' } else { 'idle' }); lastModifiedDateTime = (Iso ($rng.NextDouble())) } })
        $D.Labels = @(@('Public', 0), @('Internal', 1), @('Confidential', 2), @('Confidential - Client', 3), @('Highly Confidential', 4) | ForEach-Object { [pscustomobject]@{ id = NewId; name = $_[0]; sensitivity = $_[1]; isActive = $true; contentFormats = @('file', 'email'); tooltip = "Apply to $($_[0].ToLower()) information" } })
        $D.FeatureProfiles = @([pscustomobject]@{ displayName = 'Windows 11 24H2 - All devices'; featureUpdateVersion = 'Windows 11, version 24H2'; endOfSupportDate = '2027-10-12T00:00:00Z'; lastModifiedDateTime = (Iso 40) }, [pscustomobject]@{ displayName = 'Windows 10 22H2 - Hold (legacy apps)'; featureUpdateVersion = 'Windows 10, version 22H2'; endOfSupportDate = '2025-10-14T00:00:00Z'; lastModifiedDateTime = (Iso 300) })
        $D.Rules = @{}
        $fwd = @(@($active[33], 'Forward to personal', 'gmail.example'), @($active[61], 'Invoices to accountant', 'brightwater-consulting.example'), @($active[140], '.', 'protonmail.example'), @($active[12], 'Copy to assistant', $dom))
        foreach ($f in $fwd) { $D.Rules["$($f[0].id)"] = @([pscustomobject]@{ displayName = $f[1]; isEnabled = $true; actions = [pscustomobject]@{ forwardTo = @([pscustomobject]@{ emailAddress = [pscustomobject]@{ address = "$($f[0].givenName.ToLower())@$($f[2])" } }); redirectTo = @(); forwardAsAttachmentTo = @() } }) }
        $D.Alerts = @($D.Alerts) + @([pscustomobject]@{ title = 'DLP policy match: client data shared externally'; severity = 'medium'; status = 'new'; serviceSource = 'dataLossPrevention'; category = 'Exfiltration'; createdDateTime = (Iso 1.5); lastUpdateDateTime = (Iso 1.5); assignedTo = $null; alertWebUrl = 'https://purview.microsoft.com' })
        $D.Me = [pscustomobject]@{ displayName = $me.displayName; givenName = 'Alex'; userPrincipalName = $me.userPrincipalName }
        # ---- 2.0 demo data: Apple tokens, subscriptions, sharing links, DNS ----------------------
        $D.Apns = [pscustomobject]@{ appleIdentifier = "it-mdm@$dom"; topicIdentifier = 'com.apple.mgmt.External.4c1f0e2a'; expirationDateTime = (Iso -23); lastModifiedDateTime = (Iso 342); certificateSerialNumber = '7A3F19C2' }
        $D.Dep = @(
            [pscustomobject]@{ id = (NewId); tokenName = 'Harbourline ABM'; appleIdentifier = "abm-admin@$dom"; tokenExpirationDateTime = (Iso -41); lastSuccessfulSyncDateTime = (Iso 0.2); syncedDeviceCount = 186 }
            [pscustomobject]@{ id = (NewId); tokenName = 'Harbourline ABM - Shared iPads'; appleIdentifier = "abm-admin@$dom"; tokenExpirationDateTime = (Iso -212); lastSuccessfulSyncDateTime = (Iso 0.3); syncedDeviceCount = 24 }
        )
        $D.Vpp = @(
            [pscustomobject]@{ id = (NewId); organizationName = 'Harbourline Group'; displayName = 'VPP - United Kingdom'; appleId = "vpp-uk@$dom"; expirationDateTime = (Iso -12); state = 'valid'; lastSyncDateTime = (Iso 0.5) }
            [pscustomobject]@{ id = (NewId); organizationName = 'Harbourline Group'; displayName = 'VPP - United States'; appleId = "vpp-us@$dom"; expirationDateTime = (Iso 5); state = 'expired'; lastSyncDateTime = (Iso 6) }
        )
        $lifeDays = @(74, 74, 18, 27, 133, 9, 201, 74, 45, 300, 60, 120, 31, 88)
        $si = 0
        $D.Subs = @($D.Skus | ForEach-Object {
                $dd = $lifeDays[$si % $lifeDays.Count]; $si++
                $trial = ($dd -eq 9); $status = if ($dd -eq 18) { 'Warning' } else { 'Enabled' }
                [pscustomobject]@{ id = (NewId); commerceSubscriptionId = (NewId); skuId = $_.skuId; skuPartNumber = $_.skuPartNumber; status = $status; totalLicenses = $_.prepaidUnits.enabled; isTrial = $trial; createdDateTime = (Iso (365 - $dd)); nextLifecycleDateTime = (Iso (-1 * $dd)); ownerType = 'Company' }
            })
        $linkItems = @('Board pack Q4.pptx', 'Salary review 2026.xlsx', 'Client list.xlsx', 'Contract templates', 'Due diligence', 'Offer letters', 'Brand assets', 'Press kit', 'Project plan.docx', 'Budget 2027.xlsx', 'Policies handbook.pdf', 'Onboarding', 'Pitch deck.pptx', 'Precedent bank', 'Litigation hold notes.docx', 'Payroll export.csv', 'Site photos')
        $linkSiteIdx = @(2, 2, 3, 3, 7, 7, 7, 9, 9, 6, 6, 6, 0, 0, 4, 5, 11, 12, 14, 14, 19, 1, 3, 10, 8, 8, 13, 2, 6, 7, 16, 17, 9, 3)
        $D.SharingLinks = @($linkSiteIdx | ForEach-Object {
                $s = $D.Sites[$_]; $nm = $siteNames[$_]
                $scope = if (Chance 0.42) { 'anonymous' } else { 'organization' }
                $item = Pick $linkItems
                [pscustomobject]@{ site = $nm; siteUrl = $s.siteUrl; library = 'Documents'; item = $item; itemUrl = "$($s.siteUrl)/Shared%20Documents/$([uri]::EscapeDataString($item))"; scope = $scope; type = $(if (Chance 0.3) { 'edit' } else { 'view' }); expires = $(if (Chance 0.25) { Iso (-30) } else { $null }); created = (Iso ($rng.Next(3, 420))) }
            })
        $D.DnsTxt = @{
            "$dom"                             = @('v=spf1 include:spf.protection.outlook.com -all', 'MS=ms48211937')
            "_dmarc.$dom"                      = @("v=DMARC1; p=quarantine; pct=100; rua=mailto:dmarc@$dom")
            'harbourline-legal.example'        = @('v=spf1 include:spf.protection.outlook.com include:sendgrid.net ~all')
            '_dmarc.harbourline-legal.example' = @('v=DMARC1; p=none')
            'harbourline.onmicrosoft.com'      = @('v=spf1 include:spf.protection.outlook.com -all')
        }
        $D.DnsCname = @{
            "selector1._domainkey.$dom" = 'selector1-harbourline-example._domainkey.harbourline.onmicrosoft.com'
            "selector2._domainkey.$dom" = 'selector2-harbourline-example._domainkey.harbourline.onmicrosoft.com'
        }
        $D
    }

    function Get-DemoGraph {
        param([string]$Path, [string]$Method = 'Get', $Body)
        if (-not $DemoState.Data) {
            try { $DemoState.Data = New-DemoData }
            catch { throw "The demo data could not be built: $($_.Exception.Message) (AEV.ps1 line $($_.InvocationInfo.ScriptLineNumber))" }
        }
        $D = $DemoState.Data
        $p = ($Path -replace '^https://graph\.microsoft\.com/', '')
        $V = { param($Items) [pscustomobject]@{ value = @($Items) } }
        switch -Regex ($p) {
            'applePushNotificationCertificate' { return $D.Apns }
            'depOnboardingSettings' { return (& $V $D.Dep) }
            'vppTokens' { return (& $V $D.Vpp) }
            'directory/subscriptions' { return (& $V $D.Subs) }
            '^aev/demo/sharinglinks' { return (& $V $D.SharingLinks) }
            '^v1\.0/organization' { return (& $V @($D.Org)) }
            '^v1\.0/domains' { return (& $V $D.Domains) }
            'identitySecurityDefaultsEnforcementPolicy' { return [pscustomobject]@{ isEnabled = $false } }
            '^v1\.0/me\b' { return $D.Me }
            '^v1\.0/users/([^/]+)/mailFolders/inbox/messageRules' { $r = $D.Rules[$Matches[1]]; return (& $V @($r)) }
            '^v1\.0/users' { return (& $V $D.Users) }
            'auditLogs/signIns' { return (& $V $D.SignIns) }
            "activityDisplayName eq 'Invite external user'" { return (& $V $D.Invites) }
            'PIM activation' { return (& $V $D.Pim) }
            'policies/authorizationPolicy' { return $D.Authz }
            'adminConsentRequestPolicy' { return $D.AdminConsent }
            'appConsentRequests' { return (& $V $D.ConsentReq) }
            'bitlocker/recoveryKeys' { return (& $V $D.BitLocker) }
            'getMicrosoft365CopilotUsageUserDetail' { return (& $V $D.Copilot) }
            'teamwork/devices' { return (& $V $D.Rooms) }
            'sensitivityLabels' { return (& $V $D.Labels) }
            'windowsFeatureUpdateProfiles' { return (& $V $D.FeatureProfiles) }
            'subscribedSkus' { return (& $V $D.Skus) }
            '^v1\.0/groups/([^/]+)/transitiveMembers' { $ids = $D.GroupMembers[$Matches[1]]; return (& $V @($ids | ForEach-Object { [pscustomobject]@{ id = $_ } })) }
            '^v1\.0/groups' { return (& $V $D.Groups) }
            'roleDefinitions' { return (& $V $D.RoleDefs) }
            'roleAssignments' { return (& $V $D.RoleAssign) }
            'roleEligibilitySchedules' { return (& $V $D.RoleElig) }
            'userRegistrationDetails' { return (& $V $D.Mfa) }
            'conditionalAccess/policies' { return (& $V $D.Ca) }
            'riskyUsers' { return (& $V $D.Risky) }
            'secureScores\?\$top=1$' { return (& $V @($D.ScoreLatest)) }
            'secureScores\?' { return (& $V $D.ScoreHistory) }
            'secureScoreControlProfiles' { return (& $V $D.ControlProfiles) }
            'alerts_v2' { return (& $V $D.Alerts) }
            'managedDevices' { return (& $V $D.Devices) }
            'deviceCompliancePolicies' { return (& $V $D.CompliancePolicies) }
            '^v1\.0/applications' { return (& $V $D.Apps) }
            "servicePrincipals\?\`$filter=appId eq '00000003" { return (& $V @($D.Sps | Where-Object { $_.appId -eq '00000003-0000-0000-c000-000000000000' })) }
            'servicePrincipals/[^/]+/appRoleAssignedTo' { return (& $V $D.GraphAssign) }
            '^v1\.0/servicePrincipals' { return (& $V $D.Sps) }
            'healthOverviews' { return (& $V $D.Health) }
            'serviceAnnouncement/issues' { return (& $V $D.Issues) }
            'serviceAnnouncement/messages' { return (& $V $D.Messages) }
            'getOffice365ServicesUserCounts' { return (& $V @($D.UsageServices)) }
            'getMailboxUsageDetail' { return (& $V $D.Mailboxes) }
            'getOneDriveUsageAccountDetail' { return (& $V $D.OneDrive) }
            'getSharePointSiteUsageDetail' { return (& $V $D.Sites) }
            'authenticationMethodsPolicy' { return $D.AuthPolicy }
            'oauth2PermissionGrants' { return (& $V $D.Grants) }
            'servicePrincipalSignInActivities' { return (& $V $D.AppSignIns) }
            'admin/sharepoint/settings' { return $D.SpoSettings }
            'windowsAutopilotDeviceIdentities' { return (& $V $D.Autopilot) }
            'deviceManagement/deviceConfigurations' { return (& $V $D.DeviceConfigs) }
            'mobileApps/([^/]+)/installSummary' { $id = $Matches[1]; return ($D.MobileApps | Where-Object { $_.id -eq $id } | Select-Object -First 1)._sum }
            'mobileApps' { return (& $V $D.MobileApps) }
            'runHuntingQuery' { return [pscustomobject]@{ results = @($D.Mde) } }
        }
        throw 'HTTP 404 - Not available in the demo tenant'
    }

    # Each Step registers a fetch; Invoke-AllSteps then runs them in parallel on a runspace pool.
    $StepList = New-Object System.Collections.Generic.List[object]
    function Step {
        param([string]$Name, [scriptblock]$Block)
        $StepList.Add([pscustomobject]@{ Name = $Name; Block = $Block })
    }

    function Get-StepErrorText {
        param($Err)
        $ex = $Err.Exception
        while ($ex.InnerException -and $ex -is [System.Management.Automation.MethodInvocationException]) { $ex = $ex.InnerException }
        $m = "$($ex.Message)"
        if ($m -match 'HTTP 403') { $m += '  [Access denied: the account may lack the role, the scope was not consented, or the tenant lacks the licence (e.g. Entra ID P1/P2, Intune).]' }
        elseif ($m -match 'HTTP 401') { $m += '  [Token rejected: sign out and sign in again.]' }
        $m
    }

    function Invoke-AllSteps {
        param([int]$Throttle = 6)
        # Slowest endpoints first so they start straight away.
        $priority = @('Users', 'Secure Score', 'Usage - mailboxes', 'Usage - SharePoint', 'Usage - OneDrive', 'Intune devices',
            'MFA registration', 'Groups', 'Enterprise apps', 'App registrations', 'Security alerts', 'Secure Score controls', 'Message centre')
        $ordered = @($StepList | Sort-Object @{ e = { $i = [array]::IndexOf($priority, $_.Name); if ($i -lt 0) { 999 } else { $i } } })

        $prelude = @(
            'param($sync, $cfg)'
            '$ErrorActionPreference = ''Stop'''
            '$ProgressPreference = ''SilentlyContinue'''
            'try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }'
            '$base = ''https://graph.microsoft.com'''
            "function Invoke-Graph {`n$(${function:Invoke-Graph})`n}"
        ) -join "`n"

        if ($cfg.Demo) {
            $sync.StepStarted = [datetime]::UtcNow
            foreach ($st in $ordered) {
                $sync.Status = "Reading sample data: $($st.Name)..."
                try { $CollData[$st.Name] = & $st.Block } catch { $CollErrors[$st.Name] = Get-StepErrorText $_ }
                $sync.Step++
            }
            return
        }
        $pool = [runspacefactory]::CreateRunspacePool(1, $Throttle)
        $pool.ApartmentState = 'MTA'
        $pool.Open()
        $jobs = foreach ($st in $ordered) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript("$prelude`n$($st.Block.ToString())").AddArgument($sync).AddArgument($cfg)
            [pscustomobject]@{ Name = $st.Name; PS = $ps; Handle = $ps.BeginInvoke(); Done = $false }
        }
        $jobs = @($jobs)
        $sync.StepStarted = [datetime]::UtcNow

        while ($true) {
            foreach ($j in $jobs) {
                if ($j.Done -or -not $j.Handle.IsCompleted) { continue }
                try {
                    $out = $j.PS.EndInvoke($j.Handle)
                    $val = $null
                    if ($out.Count -eq 1) {
                        $val = $out[0]
                        if ($null -ne $val -and ($val.PSObject.BaseObject -is [array] -or $val.PSObject.BaseObject -is [hashtable])) { $val = $val.PSObject.BaseObject }
                    }
                    elseif ($out.Count -gt 1) { $val = @($out | ForEach-Object { $_ }) }
                    $CollData[$j.Name] = $val
                }
                catch { $CollErrors[$j.Name] = Get-StepErrorText $_ }
                finally { $j.PS.Dispose() }
                $j.Done = $true
                $sync.Step++
            }
            $pending = @($jobs | Where-Object { -not $_.Done } | ForEach-Object { $_.Name })
            if (-not $pending.Count) { break }
            $doneCount = $jobs.Count - $pending.Count
            $more = if ($pending.Count -gt 3) { " +$($pending.Count - 3) more" } else { '' }
            $sync.Status = "$doneCount of $($jobs.Count) areas read - waiting on $((($pending | Select-Object -First 3) -join ', '))$more"
            Start-Sleep -Milliseconds 120
        }
        $pool.Close()
        $pool.Dispose()
    }

    function Has { param([string]$Name) $CollData.ContainsKey($Name) -and -not $CollErrors.ContainsKey($Name) }
    function Rows { param([string]$Name) if ($CollData.ContainsKey($Name) -and $null -ne $CollData[$Name]) { @($CollData[$Name] | Where-Object { $null -ne $_ }) } else { @() } }

    function ConvertTo-DateSafe {
        param($Value)
        if ($null -eq $Value -or "$Value" -eq '') { return $null }
        if ($Value -is [datetime]) { return $Value }
        try { return [datetime]::Parse("$Value", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) } catch { return $null }
    }
    function Format-Date { param($Date) if ($Date) { $Date.ToLocalTime().ToString('yyyy-MM-dd HH:mm') } else { '' } }
    function Format-Day  { param($Date) if ($Date) { $Date.ToString('yyyy-MM-dd') } else { '' } }
    function Get-DaysSince { param($Date) if ($Date) { [int][math]::Floor(($nowUtc - $Date.ToUniversalTime()).TotalDays) } else { $null } }
    function Get-DaysUntil { param($Date) if ($Date) { [int][math]::Floor(($Date.ToUniversalTime() - $nowUtc).TotalDays) } else { $null } }
    function ConvertTo-Words {
        param([string]$Text)
        if (-not $Text) { return '' }
        $t = $Text -creplace '(?<=[a-z0-9])(?=[A-Z])', ' '
        $t.Substring(0, 1).ToUpper() + $t.Substring(1)
    }
    function Get-Pct { param($Part, $Whole) if ($Whole -gt 0) { [math]::Round(100.0 * $Part / $Whole, 1) } else { 0 } }
    function ConvertTo-GB { param($Bytes) if ($Bytes) { [math]::Round([double]$Bytes / 1GB, 2) } else { 0 } }
    function Get-ODataType { param($Obj) if ($Obj -and $Obj.PSObject.Properties['@odata.type']) { ConvertTo-Words (($Obj.'@odata.type') -replace '^#microsoft\.graph\.', '') } else { '' } }

    function New-Tile {
        param($Title, $Value, $Sub = '', $State = 'info', $Target = '')
        [pscustomobject]@{ Title = $Title; Value = "$Value"; Sub = $Sub; State = $State; Target = $Target }
    }
    function New-NaTile {
        param($Title, $Target = '')
        New-Tile $Title 'n/a' 'Not available - see Data gaps' 'na' $Target
    }
    function New-Section {
        param($Key, $Title, $Rows, $Description = '', [string[]]$Sources = @())
        $arr = @()
        if ($null -ne $Rows) { $arr = @($Rows | Where-Object { $null -ne $_ }) }
        $err = @($Sources | Where-Object { $CollErrors.ContainsKey($_) } | ForEach-Object { "$_ - $($CollErrors[$_])" }) -join "`n"
        [pscustomobject]@{ Key = $Key; Title = $Title; Description = $Description; Rows = $arr; Error = $err }
    }

    # Fix-it guidance, matched against the finding text (first match wins).
    # Doc links are Microsoft Learn searches, so they keep working when Microsoft moves pages.
    function Get-LearnUrl { param([string]$Terms) 'https://learn.microsoft.com/search/?terms=' + [uri]::EscapeDataString($Terms) }
    $Guidance = @(
        @{ Match = 'Users can consent to any app'
            Why = 'Consent phishing tricks a user into granting a malicious app access to their mail and files. No password or MFA prompt is needed after that, and the access survives a password reset.'
            How = 'In Entra open Enterprise applications > Consent and permissions, allow user consent only for verified publishers with low-risk permissions (or not at all), and turn on the admin consent workflow.'
            Doc = 'configure how users consent to applications'
            Ps = "Get-MgPolicyAuthorizationPolicy | Select-Object -ExpandProperty DefaultUserRolePermissions | Select-Object PermissionGrantPoliciesAssigned" }
        @{ Match = 'inbox rule\(s\) forward mail to external'
            Why = 'A forwarding rule is one of the first things an attacker sets up after taking over a mailbox, and it keeps sending mail out after the password is changed. It is also a quiet data-loss route.'
            How = 'Check each rule with the person, remove the ones they did not create, and block automatic external forwarding in the outbound spam policy for everyone who does not need it.'
            Doc = 'configure outbound spam policy automatic forwarding'
            Ps = "Get-Mailbox -ResultSize Unlimited | ForEach-Object { Get-InboxRule -Mailbox `$_.UserPrincipalName } | Where-Object { `$_.ForwardTo -or `$_.RedirectTo -or `$_.ForwardAsAttachmentTo }" }
        @{ Match = 'no BitLocker recovery key in Entra'
            Why = 'If one of these devices locks at start-up, the helpdesk has no key to unlock it and the data on it is lost.'
            How = 'Use an Intune disk encryption policy that requires the recovery key to be backed up to Entra ID before encryption, or run BackupToAAD-BitLockerKeyProtector on the devices already encrypted.'
            Doc = 'Intune BitLocker recovery key backup Entra ID'
            Ps = "`$v = Get-BitLockerVolume -MountPoint `$env:SystemDrive; BackupToAAD-BitLockerKeyProtector -MountPoint `$env:SystemDrive -KeyProtectorId (`$v.KeyProtector | Where-Object KeyProtectorType -eq 'RecoveryPassword').KeyProtectorId" }
        @{ Match = 'on the latest patch for their release'
            Why = 'Monthly updates close vulnerabilities that are already being used. Devices a month or more behind are the ones attackers find first.'
            How = 'Check the update rings and Windows Autopatch reports for devices that are stuck, set a quality update deadline of a few days, and look at devices that have not restarted.'
            Doc = 'Windows Update for Business reports Intune quality update deadline'
            Ps = "Get-MgDeviceManagementManagedDevice -Filter `"operatingSystem eq 'Windows'`" -All | Group-Object OsVersion | Sort-Object Count -Descending | Select-Object Name, Count" }
        @{ Match = 'privileged account\(s\) are synced from on-premises'
            Why = 'An admin account synced from AD can be taken over from on-premises: whoever controls AD controls that cloud admin too. Microsoft recommends cloud-only accounts for privileged roles.'
            How = 'Create cloud-only admin accounts (name@tenant.onmicrosoft.com), move the role assignments to them, and remove the roles from the synced accounts.'
            Doc = 'protect Microsoft 365 from on-premises attacks cloud-only admin accounts'
            Ps = "Get-MgDirectoryRole -All | ForEach-Object { Get-MgDirectoryRoleMemberAsUser -DirectoryRoleId `$_.Id -Property UserPrincipalName,OnPremisesSyncEnabled } | Where-Object OnPremisesSyncEnabled" }
        @{ Match = 'have no phishing-resistant MFA'
            Why = 'Push notifications and codes can be phished in real time by attacker-in-the-middle kits. Passkeys, Windows Hello and FIDO2 keys cannot, which is why they are expected for admins.'
            How = 'Register a passkey or Windows Hello for Business for each admin, then add a Conditional Access policy that requires the phishing-resistant authentication strength for admin roles.'
            Doc = 'Conditional Access require phishing-resistant MFA for administrators'
            Ps = "Get-MgReportAuthenticationMethodUserRegistrationDetail -All | Where-Object { `$_.IsAdmin -and -not (`$_.MethodsRegistered -match 'fido2|windowsHelloForBusiness|passKey') } | Select-Object UserPrincipalName, MethodsRegistered" }
        @{ Match = 'admin account\(s\) are also licensed daily-use'
            Why = 'An admin who reads email and browses the web with the same account is one phishing click away from giving away the tenant.'
            How = 'Give each admin a separate, unlicensed admin account with no mailbox and keep the daily-use account free of admin roles.'
            Doc = 'separate admin accounts Microsoft 365 privileged access'
            Ps = "Get-MgDirectoryRoleMemberAsUser -DirectoryRoleId (Get-MgDirectoryRole -Filter `"displayName eq 'Global Administrator'`").Id -Property UserPrincipalName,AssignedLicenses | Where-Object { `$_.AssignedLicenses }" }
        @{ Match = 'admin consent request workflow is off'
            Why = 'With user consent restricted and no request workflow, people get a dead end and look for workarounds. The workflow sends their request to an admin instead.'
            How = 'In Entra open Enterprise applications > Admin consent settings, turn on admin consent requests and choose who reviews them.'
            Doc = 'configure admin consent workflow'
            Ps = "Get-MgPolicyAdminConsentRequestPolicy | Select-Object IsEnabled, Reviewers" }
        @{ Match = 'Teams Rooms device\(s\) are unhealthy or offline'
            Why = 'A room that is offline means a meeting that cannot start, usually found out five minutes before it matters.'
            How = 'Open the Teams Rooms Pro or Teams admin centre for each device, check its network and sign-in account, and restart it remotely if it is stuck.'
            Doc = 'Teams Rooms device health monitoring' }
        @{ Match = 'Apple MDM push certificate'
            Why = 'Intune uses the Apple push certificate to talk to every iPhone, iPad and Mac. When it expires, devices stop checking in, and renewing with a different Apple ID means re-enrolling every device.'
            How = 'In Intune open Devices > Enrollment > Apple > Apple MDM Push certificate, download the CSR, renew it at identity.apple.com with the SAME Apple ID, and upload the new certificate.'
            Doc = 'Intune renew Apple MDM push certificate'
            Ps = "Invoke-MgGraphRequest -Uri 'https://graph.microsoft.com/beta/deviceManagement/applePushNotificationCertificate' | Select-Object appleIdentifier, expirationDateTime" }
        @{ Match = 'Apple enrolment or VPP token'
            Why = 'Expired Apple Business Manager tokens stop new devices enrolling automatically, and expired VPP tokens stop app installs and updates for Apple devices.'
            How = 'Download a new token from Apple Business Manager (Preferences > Your MDM servers, or Payments and Billing for VPP) and upload it to the same token in Intune.'
            Doc = 'Intune renew Apple Business Manager token VPP'
            Ps = "Invoke-MgGraphRequest -Uri 'https://graph.microsoft.com/beta/deviceAppManagement/vppTokens' | Select-Object -ExpandProperty value | Select-Object displayName, expirationDateTime, state" }
        @{ Match = 'subscription\(s\) expired or suspended|trial subscription|renew or expire'
            Why = 'An expired subscription moves through grace and disabled states before data is deleted. Users lose access part way through, often without warning.'
            How = 'Open Microsoft 365 admin centre > Billing > Your products, check the renewal date and recurring billing, and renew or convert trials before they end.'
            Doc = 'Microsoft 365 subscription lifecycle expired disabled'
            Ps = "Invoke-MgGraphRequest -Uri 'https://graph.microsoft.com/v1.0/directory/subscriptions' | Select-Object -ExpandProperty value | Select-Object skuPartNumber, status, isTrial, nextLifecycleDateTime" }
        @{ Match = 'missing SPF or DMARC|DMARC is not enforced|DKIM signing'
            Why = 'Without SPF, DKIM and an enforced DMARC policy anyone can send mail that looks like it came from your domain, and major mailbox providers increasingly reject or junk it.'
            How = 'Publish SPF, turn on DKIM in Defender > Email authentication settings, publish DMARC with p=none and a rua address, then move to p=quarantine and p=reject once the reports look clean.'
            Doc = 'Microsoft 365 email authentication SPF DKIM DMARC'
            Ps = "Resolve-DnsName contoso.com -Type TXT | Where-Object Strings -match 'spf1'`nResolve-DnsName _dmarc.contoso.com -Type TXT" }
        @{ Match = "'Anyone' link"
            Why = 'Anyone links work for whoever holds the URL, with no sign-in, and Copilot and search can surface anything that is overshared internally.'
            How = 'Remove the links on sensitive sites, set Anyone links to expire, change the default link type to Specific people, and consider restricting Anyone links to chosen sites.'
            Doc = 'SharePoint anyone links expiration default sharing link'
            Ps = "# SharePoint Online PowerShell`nSet-SPOTenant -RequireAnonymousLinksExpireInDays 30 -DefaultSharingLinkType Direct" }
        @{ Match = 'admin role assignment\(s\) look unused|standing access to top-tier'
            Why = 'Every unused admin role is attack surface: an account nobody watches, with rights nobody needs. Standing access means a stolen session is immediately powerful.'
            How = 'Remove roles that are not used, convert the rest to PIM-eligible with approval for top-tier roles, and run an access review on privileged roles every quarter.'
            Doc = 'Privileged Identity Management eligible assignment access review roles'
            Ps = "Get-MgRoleManagementDirectoryRoleAssignment -All -ExpandProperty principal | Select-Object @{n='Principal';e={`$_.Principal.AdditionalProperties.userPrincipalName}}, RoleDefinitionId" }
        @{ Match = 'credentialed app'
            Why = 'Apps that never sign in but keep powerful permissions or live secrets are ideal for attackers: nobody notices when they start being used.'
            How = 'Confirm with the owner, remove unused secrets and certificates, remove application permissions, and delete apps that nobody owns.'
            Doc = 'review unused applications Microsoft Entra recommendations remove unused credentials'
            Ps = "Invoke-MgGraphRequest -Uri 'https://graph.microsoft.com/beta/reports/servicePrincipalSignInActivities' | Select-Object -ExpandProperty value | Select-Object appId, lastSignInActivity" }
        @{ Match = 'Copilot readiness score'
            Why = 'Copilot shows people everything they already have access to. Oversharing, missing labels and stale access become visible the day Copilot is switched on.'
            How = 'Fix the blockers on the Copilot readiness list first: clean up Anyone links on sensitive sites, publish sensitivity labels, and remove stale accounts and guests.'
            Doc = 'Microsoft 365 Copilot data security oversharing deployment blueprint'
            Ps = '' }
        @{ Match = 'shared mailbox'
            Why = 'Shared mailboxes do not need a licence unless they are over 50 GB, have an archive, or need features such as litigation hold.'
            How = 'Check each mailbox on the Collaboration page. Remove the licence where it is not needed (convert to shared first if it was a user mailbox).'
            Doc = 'shared mailbox license requirements'
            Ps = "# Exchange Online PowerShell`nGet-EXOMailbox -RecipientTypeDetails SharedMailbox -ResultSize Unlimited | Select-Object DisplayName, PrimarySmtpAddress" }
        @{ Match = 'Anyone \(anonymous\) links|reshare'
            Why = 'Anyone links work for whoever has the URL, with no sign-in and no audit of who opened them.'
            How = 'In the SharePoint admin centre, set external sharing to New and existing guests, or keep Anyone links but add an expiry and view-only defaults.'
            Doc = 'SharePoint external sharing settings anyone links'
            Ps = "Get-MgAdminSharepointSetting | Select-Object SharingCapability, IsResharingByExternalUsersEnabled, SharingDomainRestrictionMode" }
        @{ Match = 'Autopilot'
            Why = 'Devices without an Autopilot profile get the standard out-of-box experience instead of your managed setup.'
            How = 'Assign a deployment profile to the group the devices are in (often via group tag), or check the dynamic group rule.'
            Doc = 'Windows Autopilot deployment profile assignment'
            Ps = "`$u = 'beta/deviceManagement/windowsAutopilotDeviceIdentities'   # profile status is only returned by beta`n`$ap = do { `$r = Invoke-MgGraphRequest -Uri `$u -OutputType PSObject; `$r.value; `$u = `$r.'@odata.nextLink' } while (`$u)`n`$ap | Where-Object deploymentProfileAssignmentStatus -in 'notAssigned', 'failed' |`n    Select-Object serialNumber, model, groupTag, deploymentProfileAssignmentStatus" }
        @{ Match = 'update ring'
            Why = 'While an update ring is paused, devices in it get no quality or feature updates.'
            How = 'Resume the ring in Intune once the problem update is resolved. Pauses expire after 35 days.'
            Doc = 'Intune Windows update rings pause resume'
            Ps = "Get-MgDeviceManagementDeviceConfiguration -All | Where-Object { `$_.AdditionalProperties.qualityUpdatesPaused -or `$_.AdditionalProperties.featureUpdatesPaused } | Select-Object DisplayName" }
        @{ Match = 'failing to install'
            Why = 'Repeated install failures leave users without the apps they need and generate helpdesk calls.'
            How = 'Open the app in Intune, check device install status for the error codes, then fix detection rules, requirements or the package.'
            Doc = 'troubleshoot Intune app installation'
            Ps = "# Intune admin centre > Apps > (app) > Device install status" }
        @{ Match = 'Defender for Endpoint|exposure level|Defender sensor'
            Why = 'Devices that are not onboarded or have broken sensors are invisible to Defender: no detection, no response, no vulnerability data.'
            How = 'Deploy the Defender onboarding policy from Intune endpoint security to all Windows devices, and investigate high-exposure devices in the Defender portal.'
            Doc = 'onboard Windows devices Defender for Endpoint Intune'
            Ps = "# Advanced hunting (Defender portal or Graph):`nDeviceInfo | summarize arg_max(Timestamp, *) by DeviceId | project DeviceName, OnboardingStatus, SensorHealthState, ExposureLevel" }
        @{ Match = 'Directory sync'
            Why = 'While sync is stalled, changes made in on-premises AD (leavers disabled, new joiners, group changes, password changes) never reach Entra ID or Microsoft 365.'
            How = 'Check the Entra Connect server or Cloud Sync agent is running and healthy, look at the Synchronization Service Manager for errors, then trigger a delta sync.'
            Doc = 'troubleshoot Entra Connect sync'
            Ps = "Get-MgOrganization | Select-Object DisplayName, OnPremisesSyncEnabled, OnPremisesLastSyncDateTime`n# On the Entra Connect server:`nStart-ADSyncSyncCycle -PolicyType Delta" }
        @{ Match = 'break-glass|emergency access'
            Why = 'Emergency access accounts are your way back in if Conditional Access, MFA or federation breaks. If they are missing, not Global Admin, or caught by CA policies, a misconfiguration can lock everyone out.'
            How = 'Keep two cloud-only Global Admin accounts with long random passwords or FIDO2 keys, exclude them from every Conditional Access policy, and alert on any sign-in. Add their UPNs in AEV Settings so they are checked exactly.'
            Doc = 'manage emergency access accounts Entra'
            Ps = "Get-MgUser -Filter ""startswith(userPrincipalName,'breakglass')"" -Property UserPrincipalName,AccountEnabled,SignInActivity |`n    Select-Object UserPrincipalName, AccountEnabled, @{n='LastSignIn';e={`$_.SignInActivity.LastSignInDateTime}}" }
        @{ Match = 'not covered by an MFA'
            Why = 'Accounts outside every MFA policy can sign in with just a password, which is the easiest way into a tenant.'
            How = 'Review the MFA coverage gaps list on the Identity page. Remove unnecessary exclusions, include missing users in an all-users MFA policy, and keep only break-glass accounts excluded.'
            Doc = 'Conditional Access require MFA for all users'
            Ps = "Get-MgIdentityConditionalAccessPolicy -All | Where-Object State -eq 'enabled' |`n    Select-Object DisplayName, @{n='Excluded';e={(`$_.Conditions.Users.ExcludeUsers + `$_.Conditions.Users.ExcludeGroups) -join ', '}}" }
        @{ Match = 'admin account\(s\) have no MFA|privileged role holder'
            Why = 'Admin accounts are the first target in almost every attack. Without MFA a single phished password gives tenant-wide control.'
            How = 'Register strong methods (ideally passkeys/FIDO2) for every admin, and enforce phishing-resistant MFA for admin roles with Conditional Access.'
            Doc = 'require phishing-resistant MFA for administrators'
            Ps = "Get-MgReportAuthenticationMethodUserRegistrationDetail -All -Filter ""isAdmin eq true and isMfaRegistered eq false"" |`n    Select-Object UserPrincipalName, UserDisplayName" }
        @{ Match = 'No Conditional Access policies are on'
            Why = 'With no Conditional Access and security defaults off, nothing forces MFA at sign-in.'
            How = 'Turn on security defaults now, or deploy a Conditional Access baseline: MFA for all users, block legacy authentication, phishing-resistant MFA for admins.'
            Doc = 'Entra security defaults'
            Ps = "Get-MgPolicyIdentitySecurityDefaultEnforcementPolicy | Select-Object IsEnabled" }
        @{ Match = 'requires MFA for all users'
            Why = 'Targeted MFA policies tend to leave gaps as people, groups and apps change.'
            How = 'Create one policy for All users and All cloud apps requiring MFA (or an authentication strength), excluding only break-glass accounts. Test it in report-only mode first.'
            Doc = 'Conditional Access policy require MFA all users'
            Ps = "Get-MgIdentityConditionalAccessPolicy -All | Where-Object State -eq 'enabled' |`n    Select-Object DisplayName, @{n='Grant';e={`$_.GrantControls.BuiltInControls -join ', '}}" }
        @{ Match = 'legacy authentication'
            Why = 'Legacy protocols (POP, IMAP, SMTP AUTH, EAS basic) cannot do MFA and are heavily used in password-spray attacks.'
            How = 'Create a Conditional Access policy for All users, client apps = Exchange ActiveSync + Other clients, grant = Block. Check sign-in logs for legacy use first.'
            Doc = 'Conditional Access block legacy authentication'
            Ps = "Get-MgAuditLogSignIn -Filter ""clientAppUsed eq 'Other clients'"" -Top 50 |`n    Select-Object UserPrincipalName, ClientAppUsed, CreatedDateTime" }
        @{ Match = 'report-only'
            Why = 'Report-only policies log what they would do but enforce nothing.'
            How = 'Review the Conditional Access insights workbook for each policy, then switch it on once the impact is understood.'
            Doc = 'Conditional Access insights and reporting workbook'
            Ps = "Get-MgIdentityConditionalAccessPolicy -All | Where-Object State -eq 'enabledForReportingButNotEnforced' | Select-Object DisplayName, ModifiedDateTime" }
        @{ Match = 'Global Administrator'
            Why = 'Too many Global Admins widens the blast radius of a compromise. Too few risks lock-out.'
            How = 'Keep 2-4 Global Admins plus two break-glass accounts. Move others to least-privileged roles and make Global Admin PIM-eligible rather than permanent.'
            Doc = 'Entra roles best practices least privilege'
            Ps = "Get-MgRoleManagementDirectoryRoleAssignment -All -Filter ""roleDefinitionId eq '62e90394-69f5-4237-9190-012177145e10'"" -ExpandProperty Principal |`n    Select-Object @{n='Principal';e={`$_.Principal.AdditionalProperties.displayName}}" }
        @{ Match = 'member accounts .* no MFA'
            Why = 'Users without an MFA method cannot be challenged, and an attacker who gets the password first can register their own method.'
            How = 'Run a registration campaign for Microsoft Authenticator or passkeys, and require MFA registration through Conditional Access.'
            Doc = 'MFA registration campaign nudge'
            Ps = "Get-MgReportAuthenticationMethodUserRegistrationDetail -All -Filter ""userType eq 'member' and isMfaRegistered eq false"" |`n    Select-Object UserPrincipalName" }
        @{ Match = 'SMS|voice'
            Why = 'SMS and voice codes can be intercepted or SIM-swapped, and they are not phishing-resistant.'
            How = 'Move users to Microsoft Authenticator or passkeys, then disable SMS and voice in the Authentication methods policy (or scope them to a small group).'
            Doc = 'authentication methods policy disable SMS voice'
            Ps = "(Get-MgPolicyAuthenticationMethodPolicy).AuthenticationMethodConfigurations | Select-Object Id, State" }
        @{ Match = 'flagged at risk'
            Why = 'Risky users show signs of compromise, such as leaked credentials or impossible travel.'
            How = 'Investigate each user. Reset the password and revoke sessions if compromised, otherwise dismiss the risk. Consider a user-risk Conditional Access policy.'
            Doc = 'investigate risk Entra ID Protection'
            Ps = "Get-MgRiskyUser -All -Filter ""riskState eq 'atRisk'"" | Select-Object UserPrincipalName, RiskLevel, RiskLastUpdatedDateTime" }
        @{ Match = 'security alert'
            Why = 'Unresolved high-severity alerts can mean an active incident.'
            How = 'Triage the alerts in the Microsoft Defender portal, assign owners and resolve or escalate them.'
            Doc = 'investigate alerts Microsoft Defender XDR'
            Ps = "Get-MgSecurityAlertV2 -All | Where-Object { `$_.Status -ne 'resolved' -and `$_.Severity -eq 'high' } | Select-Object Title, Status, CreatedDateTime" }
        @{ Match = 'Secure Score'
            Why = 'Secure Score summarises how many recommended controls are in place. A low or falling score means growing exposure.'
            How = 'Work through the improvement actions on the Security page, starting with high points and low user impact.'
            Doc = 'Microsoft Secure Score improvement actions'
            Ps = "Get-MgSecuritySecureScore -Top 1 | Select-Object CurrentScore, MaxScore, CreatedDateTime" }
        @{ Match = 'cost about|disabled account\(s\) still hold licences'
            Why = 'Licences on disabled accounts are money spent on nobody.'
            How = 'Remove the licences, or remove the users from the licensing group if you use group-based licensing. Shared mailboxes under 50 GB do not need a licence.'
            Doc = 'remove licenses from users Microsoft 365'
            Ps = "Get-MgUser -All -Filter ""accountEnabled eq false"" -Property UserPrincipalName,AssignedLicenses |`n    Where-Object { `$_.AssignedLicenses.Count } | Select-Object UserPrincipalName" }
        @{ Match = 'licensed account\(s\) have not signed in'
            Why = 'Licensed accounts nobody uses cost money and are an unmonitored way in.'
            How = 'Confirm with managers whether they are leavers, shared or service accounts. Disable and reclaim licences where appropriate, or use access reviews.'
            Doc = 'find inactive user accounts Entra'
            Ps = "`$cutoff = (Get-Date).AddDays(-90).ToString('o')`nGet-MgUser -All -Filter ""signInActivity/lastSignInDateTime le `$cutoff"" -Property UserPrincipalName,SignInActivity" }
        @{ Match = '% used'
            Why = 'When a SKU runs out, new starters and group-based licensing assignments fail.'
            How = 'Buy more seats or reclaim licences from disabled and inactive accounts first.'
            Doc = 'group-based licensing errors not enough licenses'
            Ps = "Get-MgSubscribedSku | Select-Object SkuPartNumber, ConsumedUnits, @{n='Purchased';e={`$_.PrepaidUnits.Enabled}}" }
        @{ Match = 'subscription status'
            Why = 'A subscription in warning or suspended state will stop working when the grace period ends.'
            How = 'Check billing and renewal in the Microsoft 365 admin centre.'
            Doc = 'Microsoft 365 subscription expired grace period'
            Ps = "Get-MgSubscribedSku | Select-Object SkuPartNumber, CapabilityStatus" }
        @{ Match = 'invitation|guest'
            Why = 'Stale and never-redeemed guests keep access to Teams, sites and files long after a project ends.'
            How = 'Remove guests who never accepted their invitation, and set up access reviews or a guest expiry policy for the rest.'
            Doc = 'access reviews guest users'
            Ps = "Get-MgUser -All -Filter ""userType eq 'Guest'"" -Property Mail,ExternalUserState,CreatedDateTime |`n    Where-Object ExternalUserState -eq 'PendingAcceptance'" }
        @{ Match = 'non-compliant'
            Why = 'Non-compliant devices may be missing encryption, updates or protection. If Conditional Access requires compliance, users on them are blocked.'
            How = 'Open each device in Intune to see which setting fails, then remediate or retire it.'
            Doc = 'Intune monitor device compliance'
            Ps = "Get-MgDeviceManagementManagedDevice -All -Filter ""complianceState eq 'noncompliant'"" |`n    Select-Object DeviceName, UserPrincipalName, OperatingSystem" }
        @{ Match = 'not checked in'
            Why = 'Devices that no longer check in are usually lost, replaced or rebuilt, and they skew compliance reporting.'
            How = 'Confirm with the user, then retire or delete the stale records. Intune device clean-up rules can do this automatically.'
            Doc = 'Intune device cleanup rules'
            Ps = "Get-MgDeviceManagementManagedDevice -All | Where-Object { `$_.LastSyncDateTime -lt (Get-Date).AddDays(-30) } |`n    Select-Object DeviceName, UserPrincipalName, LastSyncDateTime" }
        @{ Match = 'not encrypted'
            Why = 'An unencrypted laptop that is lost or stolen exposes everything on it.'
            How = 'Deploy a BitLocker policy through Intune endpoint security, and require encryption in your compliance policy.'
            Doc = 'Intune BitLocker encryption policy'
            Ps = "Get-MgDeviceManagementManagedDevice -All -Filter ""operatingSystem eq 'Windows'"" | Where-Object { -not `$_.IsEncrypted } |`n    Select-Object DeviceName, UserPrincipalName" }
        @{ Match = 'Windows 10'
            Why = 'Windows 10 reached end of support in October 2025. Without ESU it receives no security updates.'
            How = 'Upgrade eligible hardware with an Intune feature update policy, replace incompatible devices, and enrol the remainder in ESU.'
            Doc = 'Intune Windows feature update policy'
            Ps = "Get-MgDeviceManagementManagedDevice -All -Filter ""operatingSystem eq 'Windows'"" | Where-Object OsVersion -like '10.0.19*' |`n    Select-Object DeviceName, OsVersion, UserPrincipalName" }
        @{ Match = 'high-risk permissions'
            Why = 'Apps holding permissions like Mail.ReadWrite or Files.ReadWrite.All can read or change data across the organisation. Consent phishing uses exactly this.'
            How = 'Review each app on the Apps & SSO page. Revoke consent for apps you do not recognise, restrict user consent to verified publishers, and enable the admin consent workflow.'
            Doc = 'investigate risky OAuth apps consent'
            Ps = "Get-MgOauth2PermissionGrant -All | Where-Object Scope -match 'Mail|Files|Sites|ReadWrite' |`n    Select-Object ClientId, ConsentType, Scope" }
        @{ Match = 'app registration\(s\) (have no owner|have not signed in)'
            Why = 'Unused or ownerless app registrations still hold credentials and permissions, and no one notices if they are abused.'
            How = 'Assign at least two owners to apps you keep. Remove credentials from unused apps, then delete them.'
            Doc = 'app registration ownership governance'
            Ps = "Get-MgApplication -All -ExpandProperty Owners | Where-Object { -not `$_.Owners } | Select-Object DisplayName, AppId" }
        @{ Match = 'app secret/certificate'
            Why = 'When a client secret or certificate expires, the integration that relies on it stops working, often with little warning.'
            How = 'Create a new credential, update the application or vendor that uses it, confirm it works, then remove the old one.'
            Doc = 'add client secret certificate app registration'
            Ps = "Get-MgApplication -All -Property DisplayName,PasswordCredentials,KeyCredentials | ForEach-Object {`n    `$app = `$_; `$_.PasswordCredentials + `$_.KeyCredentials |`n        Select-Object @{n='App';e={`$app.DisplayName}}, DisplayName, EndDateTime }" }
        @{ Match = 'SAML signing certificate'
            Why = 'When a SAML signing certificate expires, single sign-on to that application fails for everyone.'
            How = 'Create a new certificate on the enterprise app, send the new certificate or metadata to the vendor, make it active at an agreed time, then test sign-in.'
            Doc = 'manage certificates federated single sign-on'
            Ps = "Get-MgServicePrincipal -All -Filter ""preferredSingleSignOnMode eq 'saml'"" -Property DisplayName,PreferredTokenSigningKeyEndDateTime |`n    Sort-Object PreferredTokenSigningKeyEndDateTime" }
        @{ Match = 'no owner'
            Why = 'Groups and Teams without owners have nobody to approve access, review membership or respond to expiry notices.'
            How = 'Assign at least two owners, and turn on the Microsoft 365 ownerless group policy.'
            Doc = 'Microsoft 365 ownerless group policy'
            Ps = "Get-MgGroup -All -Filter ""groupTypes/any(g:g eq 'Unified')"" -ExpandProperty Owners | Where-Object { -not `$_.Owners } | Select-Object DisplayName" }
        @{ Match = 'service incident'
            Why = 'An open incident may explain the problems users are reporting right now.'
            How = 'Follow the incident in the Microsoft 365 admin centre and tell users if they are affected.'
            Doc = 'Microsoft 365 service health'
            Ps = "Get-MgServiceAnnouncementIssue -All -Filter ""isResolved eq false"" | Select-Object Id, Service, Title, Status" }
        @{ Match = 'Message centre'
            Why = 'Some Message centre posts announce changes that need action by a deadline.'
            How = 'Review the posts, plan the work, and assign owners.'
            Doc = 'Microsoft 365 Message center'
            Ps = "Get-MgServiceAnnouncementMessage -All | Where-Object ActionRequiredByDateTime | Select-Object Id, Title, ActionRequiredByDateTime" }
        @{ Match = 'mailbox'
            Why = 'Mailboxes that reach their quota stop sending, then stop receiving.'
            How = 'Enable archiving (and auto-expanding archiving), apply retention policies, or move the users to a larger plan.'
            Doc = 'enable auto-expanding archiving Exchange Online'
            Ps = "# Exchange Online PowerShell`nGet-EXOMailboxStatistics -Identity user@contoso.com | Select-Object TotalItemSize" }
    )

    $findings = New-Object System.Collections.Generic.List[object]
    function Add-Finding {
        param([ValidateSet('High', 'Medium', 'Low', 'Info')]$Severity, $Area, $Finding, $Detail = '')
        $order = @{ High = 0; Medium = 1; Low = 2; Info = 3 }[$Severity]
        $guide = $null
        foreach ($cand in $Guidance) { if ("$Finding" -match $cand.Match) { $guide = $cand; break } }
        $findings.Add([pscustomobject]@{
                Severity = $Severity; Area = $Area; Finding = $Finding; Detail = $Detail; _Order = $order
                _Why = $(if ($guide) { $guide.Why } else { '' })
                _How = $(if ($guide) { $guide.How } else { '' })
                _Doc = $(if ($guide) { Get-LearnUrl $guide.Doc } else { '' })
                _Ps  = $(if ($guide) { $guide.Ps } else { '' })
            })
    }

    # Common SKU part numbers -> friendly names (fallback if Microsoft's CSV can't be downloaded)
    $BuiltInSkuNames = @{
        'SPE_E5' = 'Microsoft 365 E5'; 'SPE_E3' = 'Microsoft 365 E3'; 'SPE_F1' = 'Microsoft 365 F3'
        'Microsoft_365_E5_(no_Teams)' = 'Microsoft 365 E5 (no Teams)'; 'Microsoft_365_E3_(no_Teams)' = 'Microsoft 365 E3 (no Teams)'
        'O365_w/o_Teams_Bundle_M5' = 'Microsoft 365 E5 (no Teams)'; 'O365_w/o_Teams_Bundle_M3' = 'Microsoft 365 E3 (no Teams)'
        'ENTERPRISEPACK' = 'Office 365 E3'; 'ENTERPRISEPREMIUM' = 'Office 365 E5'; 'STANDARDPACK' = 'Office 365 E1'
        'SPB' = 'Microsoft 365 Business Premium'; 'O365_BUSINESS_PREMIUM' = 'Microsoft 365 Business Standard'
        'O365_BUSINESS_ESSENTIALS' = 'Microsoft 365 Business Basic'; 'DESKLESSPACK' = 'Office 365 F3'
        'EMS' = 'Enterprise Mobility + Security E3'; 'EMSPREMIUM' = 'Enterprise Mobility + Security E5'
        'AAD_PREMIUM' = 'Microsoft Entra ID P1'; 'AAD_PREMIUM_P2' = 'Microsoft Entra ID P2'
        'INTUNE_A' = 'Microsoft Intune Plan 1'; 'IDENTITY_THREAT_PROTECTION' = 'Microsoft 365 E5 Security'
        'INFORMATION_PROTECTION_COMPLIANCE' = 'Microsoft 365 E5 Compliance'
        'ATP_ENTERPRISE' = 'Defender for Office 365 (Plan 1)'; 'THREAT_INTELLIGENCE' = 'Defender for Office 365 (Plan 2)'
        'WIN_DEF_ATP' = 'Microsoft Defender for Endpoint'; 'DEFENDER_ENDPOINT_P1' = 'Defender for Endpoint P1'
        'EXCHANGESTANDARD' = 'Exchange Online (Plan 1)'; 'EXCHANGEENTERPRISE' = 'Exchange Online (Plan 2)'
        'EXCHANGEARCHIVE_ADDON' = 'Exchange Online Archiving'; 'EXCHANGEDESKLESS' = 'Exchange Online Kiosk'
        'POWER_BI_PRO' = 'Power BI Pro'; 'PBI_PREMIUM_PER_USER' = 'Power BI Premium Per User'; 'POWER_BI_STANDARD' = 'Power BI (free)'
        'PROJECTPREMIUM' = 'Project Plan 5'; 'PROJECTPROFESSIONAL' = 'Project Plan 3'; 'PROJECT_P1' = 'Project Plan 1'
        'VISIOCLIENT' = 'Visio Plan 2'; 'VISIOONLINE_PLAN1' = 'Visio Plan 1'
        'MCOMEETADV' = 'Teams Audio Conferencing'; 'MCOEV' = 'Teams Phone Standard'; 'MCOPSTN1' = 'Domestic Calling Plan'
        'Microsoft_Teams_Rooms_Pro' = 'Teams Rooms Pro'; 'Microsoft_Teams_Rooms_Basic' = 'Teams Rooms Basic'
        'Microsoft_Teams_Premium' = 'Teams Premium'; 'Microsoft_Teams_Enterprise_New' = 'Microsoft Teams Enterprise'
        'Microsoft_365_Copilot' = 'Microsoft 365 Copilot'; 'FLOW_FREE' = 'Power Automate (free)'
        'POWERAPPS_DEV' = 'Power Apps Developer'; 'POWERAUTOMATE_ATTENDED_RPA' = 'Power Automate Premium'
        'WINDOWS_STORE' = 'Windows Store for Business'; 'STREAM' = 'Microsoft Stream'; 'RIGHTSMANAGEMENT' = 'Azure Information Protection P1'
        'Win10_VDA_E3' = 'Windows Enterprise E3'; 'WIN10_VDA_E5' = 'Windows Enterprise E5'
        'CCIBOTS_PRIVPREV_VIRAL' = 'Copilot Studio Viral Trial'; 'Microsoft_Teams_Exploratory_Dept' = 'Teams Exploratory'
    }

    $PrivilegedRoleNames = @(
        'Global Administrator', 'Privileged Role Administrator', 'Privileged Authentication Administrator',
        'Security Administrator', 'Conditional Access Administrator', 'Exchange Administrator', 'SharePoint Administrator',
        'User Administrator', 'Intune Administrator', 'Application Administrator', 'Cloud Application Administrator',
        'Authentication Administrator', 'Hybrid Identity Administrator', 'Billing Administrator', 'Teams Administrator',
        'Helpdesk Administrator', 'Groups Administrator', 'Authentication Policy Administrator', 'Domain Name Administrator',
        'External Identity Provider Administrator', 'Partner Tier2 Support', 'Directory Synchronization Accounts'
    )

    try {
        $sync.Status = 'Connecting to Microsoft Graph...'

        # ---- collection -----------------------------------------------------------------------
        Step 'Organisation' { , (Invoke-Graph 'v1.0/organization') }
        Step 'Domains' { , (Invoke-Graph 'v1.0/domains') }
        Step 'Security defaults' { Invoke-Graph 'v1.0/policies/identitySecurityDefaultsEnforcementPolicy' }

        $sync.SignInAvailable = $false
        Step 'Users' {
            $sel = 'id,displayName,userPrincipalName,mail,userType,accountEnabled,assignedLicenses,createdDateTime,department,jobTitle,officeLocation,country,companyName,onPremisesSyncEnabled,externalUserState,creationType'
            try {
                $u = Invoke-Graph "v1.0/users?`$select=$sel,signInActivity&`$top=500" -All
                $sync.SignInAvailable = $true
                , $u
            }
            catch {
                [void]$sync.Notes.Add("Last sign-in dates unavailable ($($_.Exception.Message)). This needs Entra ID P1 and the AuditLog.Read.All scope with a role such as Global Reader or Reports Reader.")
                , (Invoke-Graph "v1.0/users?`$select=$sel&`$top=999" -All)
            }
        }

        Step 'Licences' { , (Invoke-Graph 'v1.0/subscribedSkus') }

        Step 'Licence names' {
            if ($cfg.Demo) { return @{} }
            $url = 'https://download.microsoft.com/download/e/3/e/e3e9faf2-f28b-490a-9ada-c6089a1fc5b0/Product%20names%20and%20service%20plan%20identifiers%20for%20licensing.csv'
            $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20
            $content = $resp.Content
            if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }
            $content = $content.TrimStart([char]0xFEFF)
            $map = @{}
            foreach ($row in ($content | ConvertFrom-Csv)) {
                if ($row.String_Id -and -not $map.ContainsKey($row.String_Id)) { $map[$row.String_Id] = $row.Product_Display_Name }
            }
            $map
        }

        $sync.OwnersAvailable = $false
        Step 'Groups' {
            $sel = 'id,displayName,groupTypes,mailEnabled,securityEnabled,resourceProvisioningOptions,createdDateTime,visibility,mail,onPremisesSyncEnabled,membershipRule'
            try {
                $g = Invoke-Graph "v1.0/groups?`$select=$sel&`$expand=owners(`$select=id)&`$top=100" -All
                $sync.OwnersAvailable = $true
                , $g
            }
            catch { , (Invoke-Graph "v1.0/groups?`$select=$sel&`$top=999" -All) }
        }

        Step 'Role definitions' { , (Invoke-Graph 'v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName,isBuiltIn' -All) }
        Step 'Role assignments' { , (Invoke-Graph 'v1.0/roleManagement/directory/roleAssignments?$expand=principal' -All) }
        Step 'PIM eligible roles' { , (Invoke-Graph 'v1.0/roleManagement/directory/roleEligibilitySchedules?$expand=principal' -All) }
        Step 'MFA registration' { , (Invoke-Graph 'v1.0/reports/authenticationMethods/userRegistrationDetails' -All) }
        Step 'Conditional Access' { , (Invoke-Graph 'v1.0/identity/conditionalAccess/policies' -All) }
        Step 'Risky users' { , (Invoke-Graph "v1.0/identityProtection/riskyUsers?`$filter=riskState eq 'atRisk'" -All) }
        Step 'Secure Score' {
            # Full detail (every control) for the latest snapshot only - the history query asks for
            # just the score fields, which is far lighter. If $select isn't honoured, skip the trend.
            $latestRaw = Invoke-Graph 'v1.0/security/secureScores?$top=1'
            $latest = @($latestRaw | Where-Object { $null -ne $_ })
            $history = @()
            try {
                $historyRaw = Invoke-Graph 'v1.0/security/secureScores?$top=30&$select=id,createdDateTime,currentScore,maxScore'
                $latestId = if ($latest.Count) { $latest[0].id } else { '' }
                $history = @($historyRaw | Where-Object { $null -ne $_ -and $_.id -ne $latestId })
            } catch { }
            , ($latest + $history)
        }
        Step 'Secure Score controls' { , (Invoke-Graph 'v1.0/security/secureScoreControlProfiles' -All) }
        Step 'Security alerts' { , (Invoke-Graph 'v1.0/security/alerts_v2' -All -Max 2000) }
        Step 'Intune devices' {
            $sel = 'id,deviceName,operatingSystem,osVersion,complianceState,lastSyncDateTime,enrolledDateTime,userPrincipalName,model,manufacturer,isEncrypted,managedDeviceOwnerType,serialNumber,managementAgent,azureADDeviceId'
            , (Invoke-Graph "v1.0/deviceManagement/managedDevices?`$select=$sel" -All)
        }
        Step 'Compliance policies' { , (Invoke-Graph 'v1.0/deviceManagement/deviceCompliancePolicies' -All) }
        $sync.AppOwnersAvailable = $false
        Step 'App registrations' {
            $sel = 'id,appId,displayName,createdDateTime,passwordCredentials,keyCredentials,signInAudience'
            try {
                $apps = Invoke-Graph "v1.0/applications?`$select=$sel&`$expand=owners(`$select=id)&`$top=100" -All
                $sync.AppOwnersAvailable = $true
                , $apps
            }
            catch { , (Invoke-Graph "v1.0/applications?`$select=$sel&`$top=999" -All) }
        }
        Step 'Enterprise apps' { , (Invoke-Graph 'v1.0/servicePrincipals?$select=id,appId,displayName,tags,preferredSingleSignOnMode,preferredTokenSigningKeyEndDateTime,preferredTokenSigningKeyThumbprint,keyCredentials,servicePrincipalType,accountEnabled,appOwnerOrganizationId&$top=999' -All) }
        Step 'Service health' { , (Invoke-Graph 'v1.0/admin/serviceAnnouncement/healthOverviews?$select=service,status' -All) }
        Step 'Service issues' { , (Invoke-Graph "v1.0/admin/serviceAnnouncement/issues?`$filter=isResolved eq false" -All) }
        Step 'Message centre' { , (Invoke-Graph 'v1.0/admin/serviceAnnouncement/messages' -All -Max 500) }
        Step 'Usage - services' { , (Invoke-Graph "beta/reports/getOffice365ServicesUserCounts(period='D30')?`$format=application/json" -All) }
        Step 'Usage - mailboxes' { , (Invoke-Graph "beta/reports/getMailboxUsageDetail(period='D7')?`$format=application/json" -All) }
        Step 'Usage - OneDrive' { , (Invoke-Graph "beta/reports/getOneDriveUsageAccountDetail(period='D7')?`$format=application/json" -All) }
        Step 'Usage - SharePoint' { , (Invoke-Graph "beta/reports/getSharePointSiteUsageDetail(period='D7')?`$format=application/json" -All) }
        Step 'Me' { Invoke-Graph 'v1.0/me?$select=displayName,givenName,userPrincipalName' }
        Step 'Auth methods policy' { Invoke-Graph 'v1.0/policies/authenticationMethodsPolicy' }
        Step 'OAuth grants' { , (Invoke-Graph 'v1.0/oauth2PermissionGrants' -All) }
        Step 'Graph app permissions' {
            $graphSpRaw = Invoke-Graph "v1.0/servicePrincipals?`$filter=appId eq '00000003-0000-0000-c000-000000000000'&`$select=id,appRoles"
            $graphSp = @($graphSpRaw)[0]
            $roleNames = @{}
            foreach ($r in @($graphSp.appRoles)) { $roleNames["$($r.id)"] = $r.value }
            $assignRaw = Invoke-Graph "v1.0/servicePrincipals/$($graphSp.id)/appRoleAssignedTo?`$top=999" -All
            @{ Roles = $roleNames; Assignments = @($assignRaw) }
        }
        Step 'App sign-in activity' { , (Invoke-Graph 'beta/reports/servicePrincipalSignInActivities' -All) }
        Step 'SharePoint settings' { Invoke-Graph 'v1.0/admin/sharepoint/settings' }
        Step 'Autopilot devices' {
            # deploymentProfileAssignmentStatus is only returned by the beta endpoint; v1.0 leaves it out,
            # which made every device look unassigned. Fall back to v1.0 if beta is unavailable.
            try { , (Invoke-Graph 'beta/deviceManagement/windowsAutopilotDeviceIdentities' -All) }
            catch { , (Invoke-Graph 'v1.0/deviceManagement/windowsAutopilotDeviceIdentities' -All) }
        }
        Step 'Device configurations' { , (Invoke-Graph 'v1.0/deviceManagement/deviceConfigurations' -All) }
        Step 'App install status' {
            $appsRaw = Invoke-Graph "beta/deviceAppManagement/mobileApps?`$filter=isAssigned eq true&`$select=id,displayName" -All
            $statusList = New-Object System.Collections.Generic.List[object]
            foreach ($a in (@($appsRaw) | Select-Object -First 150)) {
                try {
                    $sum = Invoke-Graph "beta/deviceAppManagement/mobileApps/$($a.id)/installSummary"
                    $statusList.Add([pscustomobject]@{
                            Id = "$($a.id)"; Name = "$($a.displayName)"; Type = "$($a.'@odata.type')"
                            Installed = [int]$sum.installedDeviceCount; Failed = [int]$sum.failedDeviceCount; Pending = [int]$sum.pendingInstallDeviceCount
                            NotInstalled = [int]$sum.notInstalledDeviceCount; FailedUsers = [int]$sum.failedUserCount
                        })
                }
                catch { }
            }
            , $statusList.ToArray()
        }
        Step 'Defender devices' {
            $hq = 'DeviceInfo | where Timestamp > ago(30d) | summarize arg_max(Timestamp, *) by DeviceId | project DeviceName, OSPlatform, OnboardingStatus, SensorHealthState, ExposureLevel, Timestamp, AadDeviceId'
            $resp = Invoke-Graph 'v1.0/security/runHuntingQuery' -Method Post -Body @{ Query = $hq }
            , @($resp.results)
        }


        # ---- v1.1 additions ---------------------------------------------------------------------
        Step 'Sign-in logs' {
            $since = [datetime]::UtcNow.AddDays(-7).ToString('yyyy-MM-ddTHH:mm:ssZ')
            , (Invoke-Graph "v1.0/auditLogs/signIns?`$filter=createdDateTime ge $since&`$select=createdDateTime,userPrincipalName,userDisplayName,appDisplayName,clientAppUsed,location,status,isInteractive,conditionalAccessStatus&`$top=999" -All -Max 10000)
        }
        Step 'Guest invitations' {
            # Entra keeps directory audit logs for 30 days (7 on the free tier) and Graph rejects an older
            # start date outright, so ask for 30 and fall back to the earliest date the error names.
            $q = "v1.0/auditLogs/directoryAudits?`$filter=activityDisplayName eq 'Invite external user' and activityDateTime ge {0}&`$top=999"
            $since = [datetime]::UtcNow.AddDays(-30).AddMinutes(10)
            try { , (Invoke-Graph ($q -f $since.ToString('yyyy-MM-ddTHH:mm:ssZ')) -All -Max 2000) }
            catch {
                $msg = "$($_.Exception.Message) $($_.Exception.InnerException.Message)"
                if ($msg -notmatch 'Minimum allowed time') { throw }
                $min = [datetime]::UtcNow.AddDays(-7).AddMinutes(10)
                if ($msg -match 'is (\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}:\d{2} [AP]M)') { try { $min = [datetime]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture).AddMinutes(10) } catch { } }
                , (Invoke-Graph ($q -f $min.ToString('yyyy-MM-ddTHH:mm:ssZ')) -All -Max 2000)
            }
        }
        Step 'PIM activations' {
            $since = [datetime]::UtcNow.AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ssZ')
            , (Invoke-Graph "v1.0/auditLogs/directoryAudits?`$filter=category eq 'RoleManagement' and activityDisplayName eq 'Add member to role completed (PIM activation)' and activityDateTime ge $since&`$top=999" -All -Max 2000)
        }
        Step 'Authorization policy' { Invoke-Graph 'v1.0/policies/authorizationPolicy' }
        Step 'Admin consent policy' { Invoke-Graph 'v1.0/policies/adminConsentRequestPolicy' }
        Step 'Consent requests' { , (Invoke-Graph "v1.0/identityGovernance/appConsent/appConsentRequests?`$filter=userConsentRequests/any(u:u/status eq 'InProgress')" -All) }
        Step 'BitLocker keys' { , (Invoke-Graph 'v1.0/informationProtection/bitlocker/recoveryKeys?$select=id,deviceId,createdDateTime,volumeType' -All -Max 20000) }
        Step 'Copilot usage' {
            # The report moved to "v2", which takes a 28-day period and rejects 30. Tenants still on the
            # old version want 30, so try 28 first and fall back.
            try { , (Invoke-Graph "beta/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')?`$format=application/json" -All) }
            catch {
                if ("$($_.Exception.Message) $($_.Exception.InnerException.Message)" -notmatch 'HTTP 400') { throw }
                , (Invoke-Graph "beta/reports/getMicrosoft365CopilotUsageUserDetail(period='D30')?`$format=application/json" -All)
            }
        }
        Step 'Teams Rooms' { , (Invoke-Graph 'beta/teamwork/devices' -All) }
        Step 'Sensitivity labels' { , (Invoke-Graph 'beta/security/informationProtection/sensitivityLabels' -All) }
        Step 'Feature update profiles' { , (Invoke-Graph 'beta/deviceManagement/windowsFeatureUpdateProfiles' -All) }
        # ---- 2.0 -------------------------------------------------------------------------------------
        Step 'Apple push certificate' { Invoke-Graph 'beta/deviceManagement/applePushNotificationCertificate' }
        Step 'Apple enrolment tokens' { , (Invoke-Graph 'beta/deviceManagement/depOnboardingSettings' -All) }
        Step 'Apple VPP tokens' { , (Invoke-Graph 'beta/deviceAppManagement/vppTokens' -All) }
        Step 'Licence subscriptions' { , (Invoke-Graph 'v1.0/directory/subscriptions' -All) }
        Step 'Sharing links' {
            # "Anyone" and organisation-wide links on the top level of each site's libraries. Capped (50 sites,
            # 200 items a library, 150 seconds) so it never holds up a refresh on a large tenant.
            if ($cfg.Demo) { return , (Invoke-Graph 'aev/demo/sharinglinks') }
            $out = New-Object System.Collections.Generic.List[object]
            $deadline = (Get-Date).AddSeconds(150)
            $sites = @(Invoke-Graph 'v1.0/sites?search=*&$select=id,displayName,webUrl' -All -Max 200)
            foreach ($s in ($sites | Select-Object -First 50)) {
                if ((Get-Date) -gt $deadline) { break }
                $drives = @(); try { $drives = @(Invoke-Graph "v1.0/sites/$($s.id)/drives?`$select=id,name") } catch { continue }
                foreach ($dr in $drives) {
                    $items = @(); try { $items = @(Invoke-Graph "v1.0/drives/$($dr.id)/root/children?`$select=id,name,webUrl,shared&`$top=200") } catch { continue }
                    foreach ($it in ($items | Where-Object { $_.shared })) {
                        if ((Get-Date) -gt $deadline) { break }
                        $perms = @(); try { $perms = @(Invoke-Graph "v1.0/drives/$($dr.id)/items/$($it.id)/permissions") } catch { continue }
                        foreach ($pm in $perms) {
                            if ($pm.link -and "$($pm.link.scope)" -in 'anonymous', 'organization') {
                                $out.Add([pscustomobject]@{ site = $s.displayName; siteUrl = $s.webUrl; library = $dr.name; item = $it.name; itemUrl = $it.webUrl; scope = "$($pm.link.scope)"; type = "$($pm.link.type)"; expires = $pm.expirationDateTime; created = $null })
                            }
                        }
                    }
                }
            }
            , $out.ToArray()
        }
        Step 'Mail forwarding' {
            # Inbox rules that forward or redirect mail. Read per mailbox, so capped for large tenants.
            # With an interactive sign-in Graph only allows the signed-in user's own mailbox (every other
            # mailbox is HTTP 403, even for a Global Administrator), so the check needs app-only sign-in.
            if ($cfg.Delegated) { throw 'Needs app-only sign-in. With an interactive sign-in Microsoft Graph only lets AEV read your own inbox rules, so external forwarding is checked in scheduled reports that sign in with a certificate (see docs/PERMISSIONS.md).' }
            $out = New-Object System.Collections.Generic.List[object]
            $allUsers = Invoke-Graph "v1.0/users?`$filter=accountEnabled eq true and userType eq 'Member'&`$select=id,userPrincipalName,displayName,assignedLicenses&`$top=999" -All
            $us = @($allUsers | Where-Object { @($_.assignedLicenses).Count })
            $errs = 0
            foreach ($u in ($us | Select-Object -First 400)) {
                try {
                    $rules = Invoke-Graph "v1.0/users/$($u.id)/mailFolders/inbox/messageRules"
                    foreach ($r in @($rules)) {
                        if (-not $r.isEnabled) { continue }
                        $targets = @(@($r.actions.forwardTo) + @($r.actions.redirectTo) + @($r.actions.forwardAsAttachmentTo) | Where-Object { $_ } | ForEach-Object { "$($_.emailAddress.address)" })
                        if ($targets.Count) { $out.Add([pscustomobject]@{ User = $u.displayName; UPN = $u.userPrincipalName; Rule = $r.displayName; Targets = $targets }) }
                    }
                }
                catch { $errs++; if ($errs -gt 5 -and $out.Count -eq 0) { throw } }
            }
            , $out.ToArray()
        }

        $sync.Total = $StepList.Count + 1
        Invoke-AllSteps -Throttle 6

        # Phase 2: expand the groups used by enabled Conditional Access policies, for the MFA coverage
        # and break-glass checks. Depends on phase 1 data, so it runs afterwards.
        $caGroupIds = New-Object System.Collections.Generic.List[string]
        foreach ($pol in (Rows 'Conditional Access')) {
            if ($pol.state -ne 'enabled') { continue }
            foreach ($gid in (@($pol.conditions.users.includeGroups) + @($pol.conditions.users.excludeGroups))) {
                if ($gid -and -not $caGroupIds.Contains("$gid") -and $caGroupIds.Count -lt 60) { $caGroupIds.Add("$gid") }
            }
        }
        if ($caGroupIds.Count) {
            $sync.CaGroupIds = $caGroupIds.ToArray()
            $StepList.Clear()
            Step 'CA group members' {
                $map = @{}
                foreach ($gid in @($sync.CaGroupIds)) {
                    try {
                        $memberRaw = Invoke-Graph "v1.0/groups/$gid/transitiveMembers/microsoft.graph.user?`$select=id&`$top=999&`$count=true" -All -Advanced
                        $map[$gid] = @($memberRaw | ForEach-Object { "$($_.id)" })
                    }
                    catch { $map[$gid] = $null }
                }
                $map
            }
            $sync.Total = $sync.Total + 1
            Invoke-AllSteps -Throttle 6
        }
        $sync.StepStarted = $null
        $sync.Status = 'Building overview...'

        # ---- tenant -----------------------------------------------------------------------------
        $org = @(Rows 'Organisation') | Select-Object -First 1
        $domains = Rows 'Domains'
        $defaultDomain = ($domains | Where-Object { $_.isDefault } | Select-Object -First 1).id
        $initialDomain = ($domains | Where-Object { $_.isInitial } | Select-Object -First 1).id
        $syncEnabled = [bool]($org -and $org.onPremisesSyncEnabled)
        $lastSync = if ($org) { ConvertTo-DateSafe $org.onPremisesLastSyncDateTime } else { $null }
        $secDefaults = if (Has 'Security defaults') { [bool]$CollData['Security defaults'].isEnabled } else { $null }

        $tenantRows = @(
            [pscustomobject]@{ Setting = 'Organisation'; Value = "$($org.displayName)" }
            [pscustomobject]@{ Setting = 'Tenant ID'; Value = "$($org.id)" }
            [pscustomobject]@{ Setting = 'Created'; Value = (Format-Date (ConvertTo-DateSafe $org.createdDateTime)) }
            [pscustomobject]@{ Setting = 'Country'; Value = "$($org.countryLetterCode)" }
            [pscustomobject]@{ Setting = 'Default domain'; Value = "$defaultDomain" }
            [pscustomobject]@{ Setting = 'Initial domain'; Value = "$initialDomain" }
            [pscustomobject]@{ Setting = 'Directory sync enabled'; Value = "$syncEnabled" }
            [pscustomobject]@{ Setting = 'Last directory sync'; Value = (Format-Date $lastSync) }
            [pscustomobject]@{ Setting = 'Security defaults'; Value = $(if ($null -eq $secDefaults) { 'Unknown' } elseif ($secDefaults) { 'Enabled' } else { 'Disabled' }) }
            [pscustomobject]@{ Setting = 'Technical notification emails'; Value = (@($org.technicalNotificationMails) -join '; ') }
            [pscustomobject]@{ Setting = 'Signed in as'; Value = "$($cfg.Account)" }
            [pscustomobject]@{ Setting = 'Data collected'; Value = (Get-Date).ToString('yyyy-MM-dd HH:mm') }
        )
        $domainRows = foreach ($d in $domains) {
            [pscustomobject]@{
                Domain = $d.id; Verified = [bool]$d.isVerified; Default = [bool]$d.isDefault; Initial = [bool]$d.isInitial
                Authentication = "$($d.authenticationType)"; Services = (@($d.supportedServices) -join ', ')
            }
        }

        # ---- licences -----------------------------------------------------------------------------
        $nameMap = if (Has 'Licence names') { $CollData['Licence names'] } else { @{} }
        $skuName = @{}
        foreach ($s in (Rows 'Licences')) {
            $n = $null
            if ($nameMap.ContainsKey($s.skuPartNumber)) { $n = $nameMap[$s.skuPartNumber] }
            elseif ($BuiltInSkuNames.ContainsKey($s.skuPartNumber)) { $n = $BuiltInSkuNames[$s.skuPartNumber] }
            else { $n = $s.skuPartNumber }
            $skuName["$($s.skuId)"] = $n
        }

        # ---- users ------------------------------------------------------------------------------
        $signInKnown = [bool]$sync.SignInAvailable
        $userRows = foreach ($u in (Rows 'Users')) {
            $last = $null
            if ($u.signInActivity) {
                foreach ($p in 'lastSignInDateTime', 'lastNonInteractiveSignInDateTime', 'lastSuccessfulSignInDateTime') {
                    $dt = ConvertTo-DateSafe $u.signInActivity.$p
                    if ($dt -and (-not $last -or $dt -gt $last)) { $last = $dt }
                }
            }
            $lic = @($u.assignedLicenses | Where-Object { $_ })
            $licNames = @($lic | ForEach-Object { $k = "$($_.skuId)"; if ($skuName.ContainsKey($k)) { $skuName[$k] } else { $k } }) -join '; '
            $created = ConvertTo-DateSafe $u.createdDateTime
            [pscustomobject]@{
                Name            = $u.displayName
                UPN             = $u.userPrincipalName
                Type            = $(if ($u.userType) { $u.userType } else { 'Member' })
                Enabled         = [bool]$u.accountEnabled
                Licences        = $lic.Count
                LicenceNames    = $licNames
                LastSignIn      = Format-Date $last
                DaysSinceSignIn = Get-DaysSince $last
                Created         = Format-Date $created
                Source          = $(if ($u.onPremisesSyncEnabled) { 'AD sync' } else { 'Cloud' })
                Department      = $u.department
                JobTitle        = $u.jobTitle
                Office          = $u.officeLocation
                Country         = $u.country
                Company         = $u.companyName
                _SkuIds         = @($lic | ForEach-Object { "$($_.skuId)" })
                _SignInKnown    = $signInKnown
                _AgeDays        = Get-DaysSince $created
                _Link           = "https://entra.microsoft.com/#view/Microsoft_AAD_UsersAndTenants/UserProfileMenuBlade/~/overview/userId/$($u.id)"
            }
        }
        $userRows = @($userRows)
        $members  = @($userRows | Where-Object { $_.Type -eq 'Member' })
        $guests   = @($userRows | Where-Object { $_.Type -eq 'Guest' })
        $disabled = @($userRows | Where-Object { -not $_.Enabled })
        $licensedDisabled = @($userRows | Where-Object { -not $_.Enabled -and $_.Licences -gt 0 })
        $licensedInactive = @()
        $guestsInactive = @()
        if ($signInKnown) {
            $licensedInactive = @($userRows | Where-Object { $_.Enabled -and $_.Licences -gt 0 -and $_._AgeDays -ge $cfg.InactiveDays -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge $cfg.InactiveDays) })
            $guestsInactive = @($guests | Where-Object { $_.Enabled -and $_._AgeDays -ge $cfg.InactiveDays -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge $cfg.InactiveDays) })
        }

        $licenceRows = foreach ($s in (Rows 'Licences')) {
            $id = "$($s.skuId)"
            $purchased = [int]$s.prepaidUnits.enabled
            $assigned = [int]$s.consumedUnits
            $onDisabled = @($licensedDisabled | Where-Object { $_._SkuIds -contains $id }).Count
            $onInactive = @($licensedInactive | Where-Object { $_._SkuIds -contains $id }).Count
            $paid = ($purchased -gt 0 -and $purchased -lt 10000 -and $s.appliesTo -eq 'User' -and
                     $s.skuPartNumber -notmatch 'FREE|TRIAL|VIRAL|EXPLORATORY|WINDOWS_STORE|POWER_BI_STANDARD|STREAM|RIGHTSMANAGEMENT_ADHOC|DEVELOPER|_DEV$')
            [pscustomobject]@{
                Licence          = $skuName[$id]
                SkuPartNumber    = $s.skuPartNumber
                Purchased        = $purchased
                Assigned         = $assigned
                Available        = $purchased - $assigned
                UsedPercent      = Get-Pct $assigned $purchased
                OnDisabledUsers  = $onDisabled
                InactiveAssigned = $onInactive
                Warning          = [int]$s.prepaidUnits.warning
                Suspended        = [int]$s.prepaidUnits.suspended
                Status           = $s.capabilityStatus
                AppliesTo        = $s.appliesTo
                _Paid            = $paid
            }
        }
        $licenceRows = @($licenceRows | Sort-Object @{ e = { $_._Paid }; Descending = $true }, @{ e = { $_.Purchased }; Descending = $true })
        $paidSkus = @($licenceRows | Where-Object { $_._Paid })
        $paidPurchased = ($paidSkus | Measure-Object Purchased -Sum).Sum
        $paidAssigned  = ($paidSkus | Measure-Object Assigned -Sum).Sum
        $paidUnused    = ($paidSkus | ForEach-Object { [math]::Max(0, $_.Available) } | Measure-Object -Sum).Sum

        # ---- groups ------------------------------------------------------------------------------
        $ownersKnown = [bool]$sync.OwnersAvailable
        $groupRows = foreach ($g in (Rows 'Groups')) {
            $types = @($g.groupTypes)
            $isUnified = $types -contains 'Unified'
            $kind = if ($isUnified) { 'Microsoft 365' } elseif ($g.mailEnabled -and $g.securityEnabled) { 'Mail-enabled security' } elseif ($g.mailEnabled) { 'Distribution' } else { 'Security' }
            $owners = if ($ownersKnown) { @($g.owners | Where-Object { $_ }).Count } else { $null }
            [pscustomobject]@{
                Name       = $g.displayName
                Type       = $kind
                Team       = (@($g.resourceProvisioningOptions) -contains 'Team')
                Dynamic    = ($types -contains 'DynamicMembership')
                Owners     = $owners
                Visibility = $g.visibility
                Mail       = $g.mail
                Source     = $(if ($g.onPremisesSyncEnabled) { 'AD sync' } else { 'Cloud' })
                Created    = Format-Date (ConvertTo-DateSafe $g.createdDateTime)
                Rule       = $g.membershipRule
                _Link      = "https://entra.microsoft.com/#view/Microsoft_AAD_IAM/GroupDetailsMenuBlade/~/Overview/groupId/$($g.id)"
            }
        }
        $groupRows = @($groupRows)
        $teams = @($groupRows | Where-Object { $_.Team })
        $ownerlessM365 = @($groupRows | Where-Object { $_.Type -eq 'Microsoft 365' -and $_.Owners -eq 0 })
        $groupSummary = foreach ($t in 'Microsoft 365', 'Security', 'Mail-enabled security', 'Distribution') {
            $set = @($groupRows | Where-Object { $_.Type -eq $t })
            [pscustomobject]@{
                Type = $t; Groups = $set.Count
                Dynamic = @($set | Where-Object { $_.Dynamic }).Count
                SyncedFromAD = @($set | Where-Object { $_.Source -eq 'AD sync' }).Count
                Ownerless = $(if ($ownersKnown) { @($set | Where-Object { $_.Owners -eq 0 }).Count } else { $null })
            }
        }

        # ---- MFA registration ------------------------------------------------------------------
        $mfaRows = foreach ($r in (Rows 'MFA registration')) {
            [pscustomobject]@{
                Name           = $r.userDisplayName
                UPN            = $r.userPrincipalName
                UserType       = (ConvertTo-Words $r.userType)
                IsAdmin        = [bool]$r.isAdmin
                MfaRegistered  = [bool]$r.isMfaRegistered
                MfaCapable     = [bool]$r.isMfaCapable
                Passwordless   = [bool]$r.isPasswordlessCapable
                SsprRegistered = [bool]$r.isSsprRegistered
                DefaultMethod  = (ConvertTo-Words $r.defaultMfaMethod)
                Methods        = (@($r.methodsRegistered | ForEach-Object { ConvertTo-Words $_ }) -join ', ')
                _MethodList    = @($r.methodsRegistered)
            }
        }
        $mfaRows = @($mfaRows)
        $mfaByUpn = @{}
        foreach ($r in $mfaRows) { if ($r.UPN) { $mfaByUpn[$r.UPN.ToLower()] = $r.MfaRegistered } }
        $mfaMembers = @($mfaRows | Where-Object { $_.UserType -eq 'Member' })
        $mfaMembersNo = @($mfaMembers | Where-Object { -not $_.MfaRegistered })
        $adminsNoMfa = @($mfaRows | Where-Object { $_.IsAdmin -and -not $_.MfaRegistered })
        $methodCounts = @{}
        foreach ($r in $mfaMembers) { foreach ($m in $r._MethodList) { if ($m) { $methodCounts[$m] = 1 + [int]$methodCounts[$m] } } }
        $methodRows = foreach ($k in $methodCounts.Keys) {
            [pscustomobject]@{ Method = (ConvertTo-Words $k); Members = $methodCounts[$k]; PercentOfMembers = Get-Pct $methodCounts[$k] $mfaMembers.Count }
        }
        $methodRows = @($methodRows | Sort-Object Members -Descending)

        # ---- privileged roles -----------------------------------------------------------------
        $roleName = @{}
        foreach ($rd in (Rows 'Role definitions')) { $roleName["$($rd.id)"] = $rd.displayName }
        $roleRows = New-Object System.Collections.Generic.List[object]
        foreach ($set in @(@{ Name = 'Role assignments'; Kind = 'Active' }, @{ Name = 'PIM eligible roles'; Kind = 'Eligible (PIM)' })) {
            foreach ($a in (Rows $set.Name)) {
                $p = $a.principal
                $rn = $roleName["$($a.roleDefinitionId)"]
                if (-not $rn) { $rn = "$($a.roleDefinitionId)" }
                $ptype = Get-ODataType $p
                $upn = if ($p.userPrincipalName) { $p.userPrincipalName } elseif ($p.appId) { $p.appId } else { '' }
                $mfa = ''
                if ($ptype -eq 'User' -and $upn -and $mfaByUpn.ContainsKey($upn.ToLower())) { $mfa = $(if ($mfaByUpn[$upn.ToLower()]) { 'Yes' } else { 'No' }) }
                $end = ''
                if ($set.Kind -ne 'Active') {
                    $ed = ConvertTo-DateSafe $a.scheduleInfo.expiration.endDateTime
                    $end = if ($ed) { Format-Date $ed } else { 'Permanent' }
                }
                $roleRows.Add([pscustomobject]@{
                    Role          = $rn
                    Principal     = $p.displayName
                    UpnOrAppId    = $upn
                    PrincipalType = $ptype
                    Assignment    = $set.Kind
                    EligibleUntil = $end
                    MfaRegistered = $mfa
                    Scope         = $(if ($a.directoryScopeId -eq '/') { 'Tenant' } else { "$($a.directoryScopeId)" })
                    Privileged    = ($PrivilegedRoleNames -contains $rn)
                })
            }
        }
        $roleRows = @($roleRows | Sort-Object @{ e = { -not $_.Privileged } }, Role, Principal)
        $globalAdminsActive = @($roleRows | Where-Object { $_.Role -eq 'Global Administrator' -and $_.Assignment -eq 'Active' })
        $globalAdminsAll = @($roleRows | Where-Object { $_.Role -eq 'Global Administrator' } | Select-Object -ExpandProperty Principal -Unique)
        $privUsersNoMfa = @($roleRows | Where-Object { $_.Privileged -and $_.MfaRegistered -eq 'No' } | Select-Object -ExpandProperty Principal -Unique)

        # ---- Conditional Access -----------------------------------------------------------------
        $caRaw = Rows 'Conditional Access'
        $caRows = foreach ($p in $caRaw) {
            $c = $p.conditions
            $incU = @($c.users.includeUsers); $incG = @($c.users.includeGroups); $incR = @($c.users.includeRoles)
            $usersTxt = if ($incU -contains 'All') { 'All users' }
                        elseif ($incU -contains 'GuestsOrExternalUsers' -or $c.users.includeGuestsOrExternalUsers) { 'Guests / external' }
                        else { '{0} users, {1} groups, {2} roles' -f ($incU | Where-Object { $_ }).Count, ($incG | Where-Object { $_ }).Count, ($incR | Where-Object { $_ }).Count }
            $excl = @($c.users.excludeUsers | Where-Object { $_ }).Count + @($c.users.excludeGroups | Where-Object { $_ }).Count + @($c.users.excludeRoles | Where-Object { $_ }).Count
            $incA = @($c.applications.includeApplications)
            $appsTxt = if ($incA -contains 'All') { 'All apps' } elseif ($incA -contains 'Office365') { 'Office 365' }
                       elseif (@($c.applications.includeUserActions | Where-Object { $_ }).Count) { 'User actions: ' + (@($c.applications.includeUserActions) -join ', ') }
                       else { '{0} apps' -f ($incA | Where-Object { $_ }).Count }
            $grant = @($p.grantControls.builtInControls | Where-Object { $_ })
            if ($p.grantControls.authenticationStrength) { $grant += "Auth strength: $($p.grantControls.authenticationStrength.displayName)" }
            $session = @()
            if ($p.sessionControls) { foreach ($sp in $p.sessionControls.PSObject.Properties) { if ($null -ne $sp.Value -and $sp.Name -notlike '@*') { $session += (ConvertTo-Words $sp.Name) } } }
            $state = switch ($p.state) { 'enabled' { 'On' } 'disabled' { 'Off' } 'enabledForReportingButNotEnforced' { 'Report-only' } default { "$($p.state)" } }
            [pscustomobject]@{
                Policy      = $p.displayName
                State       = $state
                Users       = $usersTxt
                Exclusions  = $excl
                Apps        = $appsTxt
                ClientApps  = (@($c.clientAppTypes) -join ', ')
                Platforms   = (@($c.platforms.includePlatforms) -join ', ')
                Locations   = $(if ($c.locations) { (@($c.locations.includeLocations) -join ', ') } else { '' })
                Grant       = (($grant -join ', ') + $(if ($grant.Count -gt 1) { " ($($p.grantControls.operator))" } else { '' }))
                Session     = ($session -join ', ')
                Modified    = Format-Date (ConvertTo-DateSafe $(if ($p.modifiedDateTime) { $p.modifiedDateTime } else { $p.createdDateTime }))
                _AllUsers   = ($incU -contains 'All')
                _Mfa        = (($grant -contains 'mfa') -or [bool]$p.grantControls.authenticationStrength)
                _Block      = ($grant -contains 'block')
                _Legacy     = (@($c.clientAppTypes) -contains 'exchangeActiveSync' -or @($c.clientAppTypes) -contains 'other')
                _Link       = "https://entra.microsoft.com/#view/Microsoft_AAD_ConditionalAccess/PolicyBlade/policyId/$($p.id)"
            }
        }
        $caRows = @($caRows | Sort-Object State, Policy)
        $caOn = @($caRows | Where-Object { $_.State -eq 'On' })
        $caReport = @($caRows | Where-Object { $_.State -eq 'Report-only' })

        # ---- Secure Score -----------------------------------------------------------------------
        $scores = @(Rows 'Secure Score' | Sort-Object { ConvertTo-DateSafe $_.createdDateTime } -Descending)
        $ssPct = $null; $ssDelta = $null; $ssLatest = $null
        $controlRows = @()
        if ($scores.Count) {
            $ssLatest = $scores[0]
            $ssPct = Get-Pct $ssLatest.currentScore $ssLatest.maxScore
            $old = $scores | Where-Object { (ConvertTo-DateSafe $_.createdDateTime) -le $nowUtc.AddDays(-28) } | Select-Object -First 1
            if (-not $old) { $old = $scores[-1] }
            if ($old -and $old -ne $ssLatest) { $ssDelta = [math]::Round($ssPct - (Get-Pct $old.currentScore $old.maxScore), 1) }
            $profiles = @{}
            foreach ($cp in (Rows 'Secure Score controls')) { $profiles["$($cp.id)"] = $cp }
            $controlRows = foreach ($cs in @($ssLatest.controlScores)) {
                $pr = $profiles["$($cs.controlName)"]
                if ($pr -and $pr.deprecated) { continue }
                $max = if ($pr) { [double]$pr.maxScore } else { $null }
                $score = [math]::Round([double]$cs.score, 2)
                $avail = if ($null -ne $max) { [math]::Round($max - $score, 2) } else { $null }
                if ($null -ne $avail -and $avail -le 0) { continue }
                [pscustomobject]@{
                    Control         = $(if ($pr -and $pr.title) { $pr.title } else { $cs.controlName })
                    Category        = $cs.controlCategory
                    Score           = $score
                    MaxScore        = $max
                    PointsAvailable = $avail
                    UserImpact      = $(if ($pr) { $pr.userImpact } else { '' })
                    Cost            = $(if ($pr) { $pr.implementationCost } else { '' })
                    Service         = $(if ($pr) { $pr.service } else { '' })
                    _Link           = $(if ($pr) { $pr.actionUrl } else { '' })
                }
            }
            $controlRows = @($controlRows | Sort-Object PointsAvailable -Descending)
        }
        $ssAvgRows = @()
        if ($ssLatest) {
            $ssAvgRows = foreach ($a in @($ssLatest.averageComparativeScores)) {
                [pscustomobject]@{ ComparedWith = (ConvertTo-Words $a.basis); AverageScore = [math]::Round([double]$a.averageScore, 1); AveragePercent = Get-Pct $a.averageScore $ssLatest.maxScore }
            }
            $ssAvgRows = @([pscustomobject]@{ ComparedWith = 'This tenant'; AverageScore = [math]::Round([double]$ssLatest.currentScore, 1); AveragePercent = $ssPct }) + @($ssAvgRows)
        }

        # ---- alerts & risky users -----------------------------------------------------------------
        $alertRows = foreach ($a in (Rows 'Security alerts')) {
            if ($a.status -eq 'resolved') { continue }
            [pscustomobject]@{
                Title      = $a.title
                Severity   = (ConvertTo-Words $a.severity)
                Status     = (ConvertTo-Words $a.status)
                Source     = (ConvertTo-Words $a.serviceSource)
                Category   = $a.category
                Created    = Format-Date (ConvertTo-DateSafe $a.createdDateTime)
                LastUpdate = Format-Date (ConvertTo-DateSafe $a.lastUpdateDateTime)
                AssignedTo = $a.assignedTo
                _Link      = $a.alertWebUrl
                _Sev       = @{ high = 0; medium = 1; low = 2; informational = 3 }["$($a.severity)"]
            }
        }
        $alertRows = @($alertRows | Sort-Object _Sev, @{ e = { $_.Created }; Descending = $true })
        $alertsHigh = @($alertRows | Where-Object { $_.Severity -eq 'High' })

        $riskyRows = foreach ($r in (Rows 'Risky users')) {
            [pscustomobject]@{
                Name = $r.userDisplayName; UPN = $r.userPrincipalName
                RiskLevel = (ConvertTo-Words $r.riskLevel); RiskState = (ConvertTo-Words $r.riskState)
                RiskDetail = (ConvertTo-Words $r.riskDetail); Updated = Format-Date (ConvertTo-DateSafe $r.riskLastUpdatedDateTime)
            }
        }
        $riskyRows = @($riskyRows)

        # ---- devices -----------------------------------------------------------------------------
        function Get-WindowsRelease {
            param([string]$Version)
            $parts = $Version.Split('.')
            if ($parts.Count -lt 3) { return 'Windows (unknown)' }
            $build = 0; [void][int]::TryParse($parts[2], [ref]$build)
            $map11 = @{ 26200 = '25H2'; 26100 = '24H2'; 22631 = '23H2'; 22621 = '22H2'; 22000 = '21H2' }
            $map10 = @{ 19045 = '22H2'; 19044 = '21H2'; 19043 = '21H1'; 19042 = '20H2'; 19041 = '2004'; 18363 = '1909'; 17763 = '1809 / LTSC 2019'; 14393 = '1607 / LTSB 2016' }
            if ($build -ge 22000) { $r = $map11[$build]; if (-not $r) { $r = "build $build" }; return "Windows 11 $r" }
            if ($build -gt 0) { $r = $map10[$build]; if (-not $r) { $r = "build $build" }; return "Windows 10 $r" }
            'Windows (unknown)'
        }
        $deviceRows = foreach ($d in (Rows 'Intune devices')) {
            $sync_ = ConvertTo-DateSafe $d.lastSyncDateTime
            $os = "$($d.operatingSystem)"
            [pscustomobject]@{
                Device        = $d.deviceName
                User          = $d.userPrincipalName
                OS            = $os
                OsVersion     = $d.osVersion
                Release       = $(if ($os -eq 'Windows') { Get-WindowsRelease "$($d.osVersion)" } else { "$os $($d.osVersion)" })
                Compliance    = (ConvertTo-Words $d.complianceState)
                LastSync      = Format-Date $sync_
                DaysSinceSync = Get-DaysSince $sync_
                Encrypted     = [bool]$d.isEncrypted
                Ownership     = (ConvertTo-Words $d.managedDeviceOwnerType)
                Manufacturer  = $d.manufacturer
                Model         = $d.model
                Serial        = $d.serialNumber
                Enrolled      = Format-Date (ConvertTo-DateSafe $d.enrolledDateTime)
                Management    = (ConvertTo-Words $d.managementAgent)
                _AadId        = "$($d.azureADDeviceId)"
                _Link         = "https://intune.microsoft.com/#view/Microsoft_Intune_Devices/DeviceSettingsMenuBlade/~/overview/mdmDeviceId/$($d.id)"
            }
        }
        $deviceRows = @($deviceRows)
        $nonCompliant = @($deviceRows | Where-Object { $_.Compliance -eq 'Noncompliant' })
        $compliant = @($deviceRows | Where-Object { $_.Compliance -eq 'Compliant' })
        $staleDevices = @($deviceRows | Where-Object { $_.DaysSinceSync -ge $cfg.StaleDeviceDays })
        $winUnencrypted = @($deviceRows | Where-Object { $_.OS -eq 'Windows' -and -not $_.Encrypted })
        $win10 = @($deviceRows | Where-Object { $_.Release -like 'Windows 10*' })
        $win11 = @($deviceRows | Where-Object { $_.Release -like 'Windows 11*' })

        $osRows = foreach ($grp in ($deviceRows | Group-Object OS | Sort-Object Count -Descending)) {
            $c = @($grp.Group | Where-Object { $_.Compliance -eq 'Compliant' }).Count
            $n = @($grp.Group | Where-Object { $_.Compliance -eq 'Noncompliant' }).Count
            [pscustomobject]@{
                OS = $(if ($grp.Name) { $grp.Name } else { 'Unknown' }); Devices = $grp.Count; Compliant = $c; Noncompliant = $n
                OtherState = $grp.Count - $c - $n; CompliantPercent = Get-Pct $c $grp.Count
                Stale = @($grp.Group | Where-Object { $_.DaysSinceSync -ge $cfg.StaleDeviceDays }).Count
            }
        }
        $winRows = foreach ($grp in ($deviceRows | Where-Object { $_.OS -eq 'Windows' } | Group-Object Release | Sort-Object Name -Descending)) {
            [pscustomobject]@{ Release = $grp.Name; Devices = $grp.Count; Noncompliant = @($grp.Group | Where-Object { $_.Compliance -eq 'Noncompliant' }).Count }
        }
        $policyRows = foreach ($p in (Rows 'Compliance policies')) {
            [pscustomobject]@{
                Policy = $p.displayName; Platform = ((Get-ODataType $p) -replace ' Compliance Policy$', '')
                Created = Format-Date (ConvertTo-DateSafe $p.createdDateTime); Modified = Format-Date (ConvertTo-DateSafe $p.lastModifiedDateTime)
            }
        }

        # ---- apps & SSO ---------------------------------------------------------------------------
        $credRows = New-Object System.Collections.Generic.List[object]
        foreach ($app in (Rows 'App registrations')) {
            foreach ($kind in @(@{ P = 'passwordCredentials'; T = 'Secret' }, @{ P = 'keyCredentials'; T = 'Certificate' })) {
                foreach ($cr in @($app.($kind.P) | Where-Object { $_ })) {
                    $end = ConvertTo-DateSafe $cr.endDateTime
                    $days = Get-DaysUntil $end
                    $credRows.Add([pscustomobject]@{
                        App         = $app.displayName
                        AppId       = $app.appId
                        Type        = $kind.T
                        Description = $cr.displayName
                        Expires     = Format-Date $end
                        DaysLeft    = $days
                        Status      = $(if ($null -eq $days) { 'Unknown' } elseif ($days -lt 0) { 'Expired' } elseif ($days -le $cfg.CredDays) { 'Expiring' } else { 'OK' })
                        _Link       = "https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationMenuBlade/~/Credentials/appId/$($app.appId)"
                    })
                }
            }
        }
        $credRows = @($credRows | Sort-Object DaysLeft)
        $credExpiring = @($credRows | Where-Object { $_.Status -eq 'Expiring' })
        $credExpiredRecent = @($credRows | Where-Object { $_.Status -eq 'Expired' -and $_.DaysLeft -ge -90 })

        $sps = Rows 'Enterprise apps'
        $enterpriseApps = @($sps | Where-Object { @($_.tags) -contains 'WindowsAzureActiveDirectoryIntegratedApp' })
        $samlRows = foreach ($sp in ($sps | Where-Object { $_.preferredSingleSignOnMode -eq 'saml' })) {
            $end = ConvertTo-DateSafe $sp.preferredTokenSigningKeyEndDateTime
            if ($null -eq $end) {
                # preferredTokenSigningKeyEndDateTime is often empty, so read the signing certificate itself:
                # the active one matches preferredTokenSigningKeyThumbprint, otherwise take the latest signing certificate.
                $signKeys = @($sp.keyCredentials | Where-Object { $_ -and $_.usage -eq 'Verify' -and $_.endDateTime })
                $active = $null
                if ($sp.preferredTokenSigningKeyThumbprint) {
                    # customKeyIdentifier is the thumbprint as base64; the preferred thumbprint is hex
                    $active = $signKeys | Where-Object { try { ([BitConverter]::ToString([Convert]::FromBase64String("$($_.customKeyIdentifier)")) -replace '-') -eq "$($sp.preferredTokenSigningKeyThumbprint)" } catch { $false } } | Select-Object -First 1
                }
                if (-not $active) { $active = $signKeys | Sort-Object { ConvertTo-DateSafe $_.endDateTime } -Descending | Select-Object -First 1 }
                if ($active) { $end = ConvertTo-DateSafe $active.endDateTime }
            }
            $days = Get-DaysUntil $end
            [pscustomobject]@{
                App = $sp.displayName; AppId = $sp.appId; Enabled = [bool]$sp.accountEnabled
                CertExpires = Format-Date $end; DaysLeft = $days
                Status = $(if ($null -eq $days) { 'Unknown' } elseif ($days -lt 0) { 'Expired' } elseif ($days -le $cfg.CredDays) { 'Expiring' } else { 'OK' })
                _Link = "https://entra.microsoft.com/#view/Microsoft_AAD_IAM/ManagedAppMenuBlade/~/SignOn/objectId/$($sp.id)/appId/$($sp.appId)"
            }
        }
        $samlRows = @($samlRows | Sort-Object @{ e = { $null -eq $_.DaysLeft } }, DaysLeft)
        $samlAttention = @($samlRows | Where-Object { $_.Enabled -and $_.Status -in 'Expired', 'Expiring' })
        $ssoModeRows = foreach ($grp in ($enterpriseApps | Group-Object { if ($_.preferredSingleSignOnMode) { $_.preferredSingleSignOnMode } else { 'none / OIDC' } } | Sort-Object Count -Descending)) {
            [pscustomobject]@{ SsoMode = (ConvertTo-Words $grp.Name); Apps = $grp.Count }
        }

        # ---- service health -----------------------------------------------------------------------
        $healthRows = foreach ($h in (Rows 'Service health')) {
            [pscustomobject]@{ Service = $h.service; Status = (ConvertTo-Words $h.status); Healthy = ($h.status -eq 'serviceOperational') }
        }
        $healthRows = @($healthRows | Sort-Object Healthy, Service)
        $issueRows = foreach ($i in (Rows 'Service issues')) {
            [pscustomobject]@{
                Id = $i.id; Service = $i.service; Type = (ConvertTo-Words $i.classification); Title = $i.title
                Status = (ConvertTo-Words $i.status); Started = Format-Date (ConvertTo-DateSafe $i.startDateTime)
                LastUpdated = Format-Date (ConvertTo-DateSafe $i.lastModifiedDateTime); Impact = $i.impactDescription
                _Link = "https://admin.microsoft.com/#/servicehealth/:/alerts/$($i.id)"
            }
        }
        $issueRows = @($issueRows | Sort-Object Type, @{ e = { $_.LastUpdated }; Descending = $true })
        $incidents = @($issueRows | Where-Object { $_.Type -eq 'Incident' })
        $advisories = @($issueRows | Where-Object { $_.Type -eq 'Advisory' })
        $msgRows = foreach ($m in (Rows 'Message centre')) {
            $actBy = ConvertTo-DateSafe $m.actionRequiredByDateTime
            [pscustomobject]@{
                Id = $m.id; Title = $m.title; Services = (@($m.services) -join ', '); Category = (ConvertTo-Words $m.category)
                MajorChange = [bool]$m.isMajorChange; ActionBy = Format-Day $actBy; DaysUntilAction = Get-DaysUntil $actBy
                LastUpdated = Format-Date (ConvertTo-DateSafe $m.lastModifiedDateTime)
                _Link = "https://admin.microsoft.com/#/MessageCenter/:/messages/$($m.id)"
            }
        }
        $msgRows = @($msgRows | Sort-Object @{ e = { $_.LastUpdated }; Descending = $true })
        $msgActionSoon = @($msgRows | Where-Object { $null -ne $_.DaysUntilAction -and $_.DaysUntilAction -ge 0 -and $_.DaysUntilAction -le 30 })

        # ---- usage ---------------------------------------------------------------------------------
        $serviceNames = @{ exchange = 'Exchange'; oneDrive = 'OneDrive'; sharePoint = 'SharePoint'; skypeForBusiness = 'Skype for Business'; yammer = 'Viva Engage (Yammer)'; teams = 'Teams'; office365 = 'Any Microsoft 365 service' }
        $usageRows = @()
        $svc = @(Rows 'Usage - services') | Select-Object -First 1
        if ($svc) {
            $usageRows = foreach ($prop in $svc.PSObject.Properties) {
                if ($prop.Name -match '^(.+)Active$' -and $prop.Name -notmatch 'Inactive$') {
                    $key = $Matches[1]
                    $inactive = $svc.PSObject.Properties["$($key)Inactive"]
                    $act = [int]$prop.Value; $ina = if ($inactive) { [int]$inactive.Value } else { 0 }
                    [pscustomobject]@{
                        Service = $(if ($serviceNames.ContainsKey($key)) { $serviceNames[$key] } else { ConvertTo-Words $key })
                        Active30Days = $act; Inactive = $ina; ActivePercent = Get-Pct $act ($act + $ina)
                    }
                }
            }
            $usageRows = @($usageRows | Sort-Object Active30Days -Descending)
        }

        $concealed = $false
        $mbxRows = foreach ($m in (Rows 'Usage - mailboxes')) {
            if ($m.isDeleted) { continue }
            if ("$($m.userPrincipalName)" -match '^[0-9A-F]{32}$') { $concealed = $true }
            $used = [double]$m.storageUsedInBytes; $quota = [double]$m.prohibitSendReceiveQuotaInBytes
            [pscustomobject]@{
                Mailbox = $m.displayName; UPN = $m.userPrincipalName; Type = $m.recipientType
                StorageGB = ConvertTo-GB $used; QuotaGB = ConvertTo-GB $quota; UsedPercent = Get-Pct $used $quota
                Items = [int64]$m.itemCount; LastActivity = "$($m.lastActivityDate)"; HasArchive = [bool]$m.hasArchive
            }
        }
        $i = 0; $mbxRows = @($mbxRows | Sort-Object StorageGB -Descending | ForEach-Object { $i++; $_ | Add-Member -NotePropertyName _Rank -NotePropertyValue $i -PassThru })
        $mbxNearQuota = @($mbxRows | Where-Object { $_.UsedPercent -ge 90 })

        $odRows = foreach ($o in (Rows 'Usage - OneDrive')) {
            if ($o.isDeleted) { continue }
            [pscustomobject]@{
                Owner = $o.ownerDisplayName; UPN = $o.ownerPrincipalName; StorageGB = ConvertTo-GB $o.storageUsedInBytes
                AllocatedGB = ConvertTo-GB $o.storageAllocatedInBytes; UsedPercent = Get-Pct ([double]$o.storageUsedInBytes) ([double]$o.storageAllocatedInBytes)
                Files = [int64]$o.fileCount; ActiveFiles = [int64]$o.activeFileCount; LastActivity = "$($o.lastActivityDate)"; Url = $o.siteUrl
            }
        }
        $i = 0; $odRows = @($odRows | Sort-Object StorageGB -Descending | ForEach-Object { $i++; $_ | Add-Member -NotePropertyName _Rank -NotePropertyValue $i -PassThru })

        $spRows = foreach ($s in (Rows 'Usage - SharePoint')) {
            if ($s.isDeleted) { continue }
            $la = ConvertTo-DateSafe $s.lastActivityDate
            [pscustomobject]@{
                Site = $(if ($s.siteUrl) { $s.siteUrl } else { $s.siteId }); Owner = $s.ownerDisplayName; Template = $s.rootWebTemplate
                StorageGB = ConvertTo-GB $s.storageUsedInBytes; Files = [int64]$s.fileCount; ActiveFiles = [int64]$s.activeFileCount
                PageViews = [int64]$s.pageViewCount; LastActivity = "$($s.lastActivityDate)"; DaysInactive = Get-DaysSince $la
            }
        }
        $i = 0; $spRows = @($spRows | Sort-Object StorageGB -Descending | ForEach-Object { $i++; $_ | Add-Member -NotePropertyName _Rank -NotePropertyValue $i -PassThru })
        $spTotal = [math]::Round(($spRows | Measure-Object StorageGB -Sum).Sum, 1)
        $odTotal = [math]::Round(($odRows | Measure-Object StorageGB -Sum).Sum, 1)
        $mbxTotal = [math]::Round(($mbxRows | Measure-Object StorageGB -Sum).Sum, 1)
        if ($concealed) { [void]$sync.Notes.Add('Usage reports show concealed (hashed) user, group and site names. To see real names, turn off "Display concealed user, group, and site names in all reports" in Microsoft 365 admin centre > Settings > Org settings > Reports.') }

        try {
        # ---- shared lookups ------------------------------------------------------------------------
        function Get-LastSignIn {
            param($U)
            $last = $null
            if ($U.signInActivity) {
                foreach ($p in 'lastSignInDateTime', 'lastNonInteractiveSignInDateTime', 'lastSuccessfulSignInDateTime') {
                    $dt = ConvertTo-DateSafe $U.signInActivity.$p
                    if ($dt -and (-not $last -or $dt -gt $last)) { $last = $dt }
                }
            }
            $last
        }
        $rawUsers = Rows 'Users'
        $me = if (Has 'Me') { $CollData['Me'] } else { $null }
        $firstName = if ($me -and $me.givenName) { "$($me.givenName)" } elseif ($me -and $me.displayName) { ("$($me.displayName)" -split '\s+')[0] } else { '' }
        $spById = @{}
        foreach ($sp in $sps) { $spById["$($sp.id)"] = $sp }
        $MsTenantId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'
        $GaRoleId = '62e90394-69f5-4237-9190-012177145e10'
        $roleHolders = @{}   # role definition (template) id -> active principal ids
        foreach ($ra in (Rows 'Role assignments')) {
            $rid = "$($ra.roleDefinitionId)"
            if (-not $roleHolders.ContainsKey($rid)) { $roleHolders[$rid] = New-Object System.Collections.Generic.HashSet[string] }
            [void]$roleHolders[$rid].Add("$($ra.principalId)")
        }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'shared lookups': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- guests ----------------------------------------------------------------------------------
        $guestRows = foreach ($u in $rawUsers) {
            if ($u.userType -ne 'Guest') { continue }
            $last = Get-LastSignIn $u
            $created = ConvertTo-DateSafe $u.createdDateTime
            $mail = if ($u.mail) { "$($u.mail)" } else { ("$($u.userPrincipalName)" -replace '#EXT#@.*$', '') -replace '_(?=[^_]+$)', '@' }
            [pscustomobject]@{
                Name            = $u.displayName
                Email           = $mail
                Domain          = $(if ($mail -match '@(.+)$') { $Matches[1].ToLower() } else { '' })
                State           = $(if ($u.externalUserState -eq 'PendingAcceptance') { 'Pending acceptance' } elseif ($u.externalUserState) { ConvertTo-Words $u.externalUserState } else { 'Accepted' })
                Enabled         = [bool]$u.accountEnabled
                Invited         = Format-Date $created
                LastSignIn      = Format-Date $last
                DaysSinceSignIn = Get-DaysSince $last
                _AgeDays        = Get-DaysSince $created
                _SignInKnown    = $signInKnown
                _Link           = "https://entra.microsoft.com/#view/Microsoft_AAD_UsersAndTenants/UserProfileMenuBlade/~/overview/userId/$($u.id)"
            }
        }
        $guestRows = @($guestRows | Sort-Object Domain, Name)
        $guestsPendingOld = @($guestRows | Where-Object { $_.State -eq 'Pending acceptance' -and $_._AgeDays -ge 30 })
        $guestDomainRows = foreach ($grp in ($guestRows | Group-Object Domain | Sort-Object Count -Descending)) {
            [pscustomobject]@{
                Domain   = $(if ($grp.Name) { $grp.Name } else { '(unknown)' })
                Guests   = $grp.Count
                Pending  = @($grp.Group | Where-Object { $_.State -eq 'Pending acceptance' }).Count
                Inactive = $(if ($signInKnown) { @($grp.Group | Where-Object { $_._AgeDays -ge $cfg.InactiveDays -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge $cfg.InactiveDays) }).Count } else { $null })
            }
        }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'guests': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- app registrations: owners and last sign-in --------------------------------------------
        $appSignIn = @{}
        foreach ($act in (Rows 'App sign-in activity')) {
            if ($act.appId) { $appSignIn["$($act.appId)"] = ConvertTo-DateSafe $act.lastSignInActivity.lastSignInDateTime }
        }
        $appSignInKnown = Has 'App sign-in activity'
        $appOwnersKnown = [bool]$sync.AppOwnersAvailable
        $appRegRows = foreach ($app in (Rows 'App registrations')) {
            $last = $appSignIn["$($app.appId)"]
            $created = ConvertTo-DateSafe $app.createdDateTime
            [pscustomobject]@{
                App             = $app.displayName
                AppId           = $app.appId
                Audience        = $(switch ("$($app.signInAudience)") { 'AzureADMyOrg' { 'Single tenant' } 'AzureADMultipleOrgs' { 'Multitenant' } 'AzureADandPersonalMicrosoftAccount' { 'Multitenant and personal accounts' } 'PersonalMicrosoftAccount' { 'Personal accounts' } default { ConvertTo-Words $app.signInAudience } })
                Owners          = $(if ($appOwnersKnown) { @($app.owners | Where-Object { $_ }).Count } else { $null })
                Credentials     = @($app.passwordCredentials | Where-Object { $_ }).Count + @($app.keyCredentials | Where-Object { $_ }).Count
                LastSignIn      = Format-Date $last
                DaysSinceSignIn = Get-DaysSince $last
                Created         = Format-Date $created
                _AgeDays        = Get-DaysSince $created
                _Link           = "https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationMenuBlade/~/Overview/appId/$($app.appId)"
            }
        }
        $appRegRows = @($appRegRows | Sort-Object App)
        $appsOwnerless = @($appRegRows | Where-Object { $_.Owners -eq 0 })
        $appsStale = @()
        if ($appSignInKnown) { $appsStale = @($appRegRows | Where-Object { $_._AgeDays -ge 90 -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge 90) }) }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'app registrations: owners and last sign-in': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- OAuth consents and application permissions ----------------------------------------------
        $HighRiskScopes = @('Mail.Read', 'Mail.ReadWrite', 'Mail.Send', 'Mail.ReadBasic.All', 'MailboxSettings.ReadWrite', 'Files.Read.All', 'Files.ReadWrite.All',
            'Sites.Read.All', 'Sites.ReadWrite.All', 'Sites.FullControl.All', 'Sites.Manage.All', 'Directory.ReadWrite.All', 'User.ReadWrite.All', 'Group.ReadWrite.All',
            'Application.ReadWrite.All', 'AppRoleAssignment.ReadWrite.All', 'RoleManagement.ReadWrite.Directory', 'Contacts.ReadWrite', 'Calendars.ReadWrite',
            'Notes.ReadWrite.All', 'EWS.AccessAsUser.All', 'full_access_as_user', 'Chat.ReadWrite.All', 'ChannelMessage.Read.All', 'Policy.ReadWrite.ConditionalAccess',
            'Mail.ReadWrite.Shared', 'Mail.Send.Shared', 'Files.ReadWrite', 'Mail.Read.Shared')
        $grantAgg = @{}
        foreach ($gr in (Rows 'OAuth grants')) {
            $client = $spById["$($gr.clientId)"]
            if ($client -and $client.appOwnerOrganizationId -eq $MsTenantId) { continue }
            $gkey = "$($gr.clientId)|$($gr.resourceId)|$($gr.consentType)"
            if (-not $grantAgg.ContainsKey($gkey)) {
                $grantAgg[$gkey] = @{ Client = $client; ClientId = "$($gr.clientId)"; Resource = $spById["$($gr.resourceId)"]; Type = "$($gr.consentType)"; Scopes = New-Object System.Collections.Generic.List[string]; Users = 0 }
            }
            foreach ($sc in ("$($gr.scope)" -split '\s+')) { if ($sc -and -not $grantAgg[$gkey].Scopes.Contains($sc)) { $grantAgg[$gkey].Scopes.Add($sc) } }
            if ($gr.consentType -eq 'Principal') { $grantAgg[$gkey].Users = $grantAgg[$gkey].Users + 1 }
        }
        $consentList = New-Object System.Collections.Generic.List[object]
        foreach ($gkey in $grantAgg.Keys) {
            $agg = $grantAgg[$gkey]
            $scopes = @($agg.Scopes)
            $risky = @($scopes | Where-Object { $HighRiskScopes -contains $_ })
            $consentList.Add([pscustomobject]@{
                    App         = $(if ($agg.Client) { $agg.Client.displayName } else { $agg.ClientId })
                    Permission  = 'Delegated'
                    ConsentedBy = $(if ($agg.Type -eq 'AllPrincipals') { 'Admin (all users)' } else { "$($agg.Users) user(s)" })
                    Api         = $(if ($agg.Resource) { $agg.Resource.displayName } else { '' })
                    HighRisk    = ($risky -join ', ')
                    Risk        = $(if ($risky.Count -and $agg.Type -eq 'Principal') { 'High' } elseif ($risky.Count) { 'Medium' } else { 'Low' })
                    Scopes      = ($scopes -join ' ')
                    _AppId      = $(if ($agg.Client) { "$($agg.Client.appId)" } else { '' })
                    _Link       = $(if ($agg.Client) { "https://entra.microsoft.com/#view/Microsoft_AAD_IAM/ManagedAppMenuBlade/~/Permissions/objectId/$($agg.Client.id)/appId/$($agg.Client.appId)" } else { '' })
                })
        }
        $graphPerms = if (Has 'Graph app permissions') { $CollData['Graph app permissions'] } else { $null }
        if ($graphPerms) {
            $appPermAgg = @{}
            foreach ($asg in @($graphPerms.Assignments)) {
                if ($asg.principalType -ne 'ServicePrincipal') { continue }
                $client = $spById["$($asg.principalId)"]
                if ($client -and $client.appOwnerOrganizationId -eq $MsTenantId) { continue }
                $roleValue = $graphPerms.Roles["$($asg.appRoleId)"]
                if (-not $roleValue) { $roleValue = "$($asg.appRoleId)" }
                $pkey = "$($asg.principalId)"
                if (-not $appPermAgg.ContainsKey($pkey)) { $appPermAgg[$pkey] = @{ Name = "$($asg.principalDisplayName)"; Client = $client; Roles = New-Object System.Collections.Generic.List[string] } }
                $appPermAgg[$pkey].Roles.Add($roleValue)
            }
            foreach ($pkey in $appPermAgg.Keys) {
                $agg = $appPermAgg[$pkey]
                $roles = @($agg.Roles)
                $risky = @($roles | Where-Object { $HighRiskScopes -contains $_ -or $_ -match 'ReadWrite\.All$' })
                $consentList.Add([pscustomobject]@{
                        App         = $agg.Name
                        Permission  = 'Application'
                        ConsentedBy = 'Admin'
                        Api         = 'Microsoft Graph'
                        HighRisk    = ($risky -join ', ')
                        Risk        = $(if ($risky.Count) { 'High' } else { 'Low' })
                        Scopes      = ($roles -join ' ')
                        _AppId      = $(if ($agg.Client) { "$($agg.Client.appId)" } else { '' })
                        _Link       = $(if ($agg.Client) { "https://entra.microsoft.com/#view/Microsoft_AAD_IAM/ManagedAppMenuBlade/~/Permissions/objectId/$($agg.Client.id)/appId/$($agg.Client.appId)" } else { '' })
                    })
            }
        }
        $consentRows = @($consentList | Sort-Object @{ e = { @{ High = 0; Medium = 1; Low = 2 }[$_.Risk] } }, App)
        $consentHigh = @($consentRows | Where-Object { $_.Risk -eq 'High' })
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'OAuth consents and application permissions': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- authentication methods policy ----------------------------------------------------------
        $MethodNames = @{
            Fido2 = 'Passkeys (FIDO2)'; MicrosoftAuthenticator = 'Microsoft Authenticator'; Sms = 'SMS'; Voice = 'Voice call'; Email = 'Email one-time passcode'
            TemporaryAccessPass = 'Temporary Access Pass'; SoftwareOath = 'Software OATH tokens'; HardwareOath = 'Hardware OATH tokens'
            X509Certificate = 'Certificate-based authentication'; QRCodePin = 'QR code'
        }
        $amp = if (Has 'Auth methods policy') { $CollData['Auth methods policy'] } else { $null }
        $authMethodRows = @()
        $authPolicyRows = @()
        if ($amp) {
            $authMethodRows = foreach ($mc in @($amp.authenticationMethodConfigurations)) {
                $mid = "$($mc.id)"
                $targets = @($mc.includeTargets | Where-Object { $_ } | ForEach-Object { if ($_.id -eq 'all_users') { 'All users' } else { "$(ConvertTo-Words $_.targetType) $($_.id)" } })
                [pscustomobject]@{
                    Method   = $(if ($MethodNames.ContainsKey($mid)) { $MethodNames[$mid] } else { ConvertTo-Words $mid })
                    State    = (ConvertTo-Words $mc.state)
                    Strength = $(if ($mid -in 'Fido2', 'X509Certificate') { 'Phishing-resistant' } elseif ($mid -in 'Sms', 'Voice', 'Email') { 'Weak' } else { 'Standard' })
                    Targets  = ($targets -join ', ')
                }
            }
            $authMethodRows = @($authMethodRows | Sort-Object @{ e = { $_.State -ne 'Enabled' } }, Method)
            $campaign = $amp.registrationEnforcement.authenticationMethodsRegistrationCampaign
            $authPolicyRows = @(
                [pscustomobject]@{ Setting = 'Policy migration state'; Value = (ConvertTo-Words $amp.policyMigrationState) }
                [pscustomobject]@{ Setting = 'Registration campaign'; Value = $(if ($campaign) { ConvertTo-Words $campaign.state } else { 'Not configured' }) }
                [pscustomobject]@{ Setting = 'Passwordless-capable members'; Value = $(if ($mfaMembers.Count) { "$(Get-Pct @($mfaMembers | Where-Object { $_.Passwordless }).Count $mfaMembers.Count)%" } else { 'Unknown' }) }
            )
        }
        $weakMethodsOn = @($authMethodRows | Where-Object { $_.Strength -eq 'Weak' -and $_.State -eq 'Enabled' -and $_.Method -ne 'Email one-time passcode' })
        $passwordlessPct = if ($mfaMembers.Count) { Get-Pct @($mfaMembers | Where-Object { $_.Passwordless }).Count $mfaMembers.Count } else { $null }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'authentication methods policy': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- Conditional Access MFA coverage ---------------------------------------------------------
        $caSets = @{}
        $caMembers = if (Has 'CA group members') { $CollData['CA group members'] } else { @{} }
        foreach ($gid in @($caMembers.Keys)) {
            if ($null -eq $caMembers[$gid]) { continue }
            $memberSet = New-Object 'System.Collections.Generic.HashSet[string]'
            foreach ($mid in @($caMembers[$gid])) { if ($mid) { [void]$memberSet.Add("$mid") } }
            $caSets["$gid"] = $memberSet
        }
        function Test-InCaScope {
            param([string]$UserId, $UsersCond, [switch]$Exclude)
            $prefix = if ($Exclude) { 'exclude' } else { 'include' }
            $ids = @($UsersCond."$($prefix)Users")
            if (-not $Exclude -and $ids -contains 'All') { return $true }
            if ($ids -contains $UserId) { return $true }
            foreach ($gid in @($UsersCond."$($prefix)Groups")) { $hs = $caSets["$gid"]; if ($hs -and $hs.Contains($UserId)) { return $true } }
            foreach ($rid in @($UsersCond."$($prefix)Roles")) { $hs = $roleHolders["$rid"]; if ($hs -and $hs.Contains($UserId)) { return $true } }
            $false
        }
        $mfaPolicies = @($caRaw | Where-Object {
                $_.state -eq 'enabled' -and
                ((@($_.grantControls.builtInControls) -contains 'mfa') -or $_.grantControls.authenticationStrength) -and
                ((@($_.conditions.applications.includeApplications) -contains 'All') -or (@($_.conditions.applications.includeApplications) -contains 'Office365'))
            })
        $enabledMembers = @($rawUsers | Where-Object { $_.userType -ne 'Guest' -and $_.accountEnabled })
        $coverageList = New-Object System.Collections.Generic.List[object]
        $coveragePct = $null
        if ((Has 'Conditional Access') -and (Has 'Users') -and $enabledMembers.Count) {
            if ($secDefaults) { $coveragePct = 100 }
            else {
                $covered = 0
                foreach ($u in $enabledMembers) {
                    $uid = "$($u.id)"
                    $isCovered = $false
                    $excludedFrom = @()
                    foreach ($pol in $mfaPolicies) {
                        if (-not $isCovered) {
                            $inScope = Test-InCaScope $uid $pol.conditions.users
                            if ($inScope) {
                                $isExcluded = Test-InCaScope $uid $pol.conditions.users -Exclude
                                if ($isExcluded) { $excludedFrom += "$($pol.displayName)" } else { $isCovered = $true }
                            }
                        }
                    }
                    if ($isCovered) { $covered = $covered + 1 }
                    else {
                    $coverageList.Add([pscustomobject]@{
                            Name       = $u.displayName
                            UPN        = $u.userPrincipalName
                            Department = $u.department
                            Reason     = $(if ($excludedFrom.Count) { 'Excluded from: ' + ($excludedFrom -join ', ') } elseif (-not $mfaPolicies.Count) { 'No enabled policy requires MFA for all apps' } else { 'Not included in any MFA policy' })
                            Source     = $(if ($u.onPremisesSyncEnabled) { 'AD sync' } else { 'Cloud' })
                            _Link      = "https://entra.microsoft.com/#view/Microsoft_AAD_UsersAndTenants/UserProfileMenuBlade/~/overview/userId/$($u.id)"
                        })
                    }
                }
                $coveragePct = Get-Pct $covered $enabledMembers.Count
            }
        }
        $coverageRows = $coverageList.ToArray()
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'Conditional Access MFA coverage': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- break-glass accounts ----------------------------------------------------------------------
        $bgList = @(("$($cfg.BreakGlass)" -split '[,;\s]+') | Where-Object { $_ })
        $bgUsers = if ($bgList.Count) { @($rawUsers | Where-Object { $bgList -contains $_.userPrincipalName }) }
                   else { @($rawUsers | Where-Object { $_.userType -ne 'Guest' -and "$($_.userPrincipalName) $($_.displayName)" -match 'break.?glass|emergency.?(access|admin)|\bbg[-_.]?admin' }) }
        $enabledPolicies = @($caRaw | Where-Object { $_.state -eq 'enabled' })
        $bgRows = foreach ($u in $bgUsers) {
            $uid = "$($u.id)"
            $isGa = $roleHolders.ContainsKey($GaRoleId) -and $roleHolders[$GaRoleId].Contains($uid)
            $applying = @($enabledPolicies | Where-Object { (Test-InCaScope $uid $_.conditions.users) -and -not (Test-InCaScope $uid $_.conditions.users -Exclude) } | ForEach-Object { $_.displayName })
            $last = Get-LastSignIn $u
            [pscustomobject]@{
                Account         = $u.displayName
                UPN             = $u.userPrincipalName
                Enabled         = [bool]$u.accountEnabled
                GlobalAdmin     = $isGa
                PoliciesApplied = $applying.Count
                AppliedPolicies = ($applying -join ', ')
                LastSignIn      = Format-Date $last
                DaysSinceSignIn = Get-DaysSince $last
                Status          = $(if (-not $u.accountEnabled -or -not $isGa -or $applying.Count) { 'Warning' } else { 'OK' })
                _Link           = "https://entra.microsoft.com/#view/Microsoft_AAD_UsersAndTenants/UserProfileMenuBlade/~/overview/userId/$($u.id)"
            }
        }
        $bgRows = @($bgRows)
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'break-glass accounts': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- licence costs --------------------------------------------------------------------------------
        $cur = if ($cfg.Currency) { "$($cfg.Currency)" } else { '$' }
        $prices = $cfg.Prices
        $monthlyWaste = 0.0; $monthlySpare = 0.0; $pricedSkus = 0
        foreach ($l in $licenceRows) {
            $price = $null
            if ($prices -and $prices.ContainsKey("$($l.SkuPartNumber)")) { $price = [double]$prices["$($l.SkuPartNumber)"]; $pricedSkus++ }
            $waste = if ($null -ne $price) { [math]::Round($price * ($l.OnDisabledUsers + $l.InactiveAssigned), 2) } else { $null }
            $spare = if ($null -ne $price -and $l._Paid) { [math]::Round($price * [math]::Max(0, $l.Available), 2) } else { $null }
            if ($waste) { $monthlyWaste += $waste }
            if ($spare) { $monthlySpare += $spare }
            $l | Add-Member -NotePropertyName PricePerMonth -NotePropertyValue $price -Force
            $l | Add-Member -NotePropertyName WastePerMonth -NotePropertyValue $waste -Force
            $l | Add-Member -NotePropertyName SparePerMonth -NotePropertyValue $spare -Force
        }
        $monthlyWaste = [math]::Round($monthlyWaste, 0); $monthlySpare = [math]::Round($monthlySpare, 0)
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'licence costs': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- collaboration: Exchange (from usage reports) and SharePoint sharing ---------------------
        $userByUpn = @{}
        foreach ($u in $rawUsers) { if ($u.userPrincipalName) { $userByUpn["$($u.userPrincipalName)".ToLower()] = $u } }
        $sharedLicensedRows = foreach ($mb in $mbxRows) {
            if ("$($mb.Type)" -notmatch 'Shared') { continue }
            $owner = if ($mb.UPN) { $userByUpn["$($mb.UPN)".ToLower()] } else { $null }
            if (-not $owner) { continue }
            $lic = @($owner.assignedLicenses | Where-Object { $_ })
            if (-not $lic.Count) { continue }
            [pscustomobject]@{
                Mailbox      = $mb.Mailbox
                UPN          = $mb.UPN
                StorageGB    = $mb.StorageGB
                HasArchive   = $mb.HasArchive
                Licences     = $lic.Count
                LicenceNames = (@($lic | ForEach-Object { $k = "$($_.skuId)"; if ($skuName.ContainsKey($k)) { $skuName[$k] } else { $k } }) -join '; ')
                NeedsLicence = $(if ($mb.StorageGB -ge 50 -or $mb.HasArchive) { 'Probably (over 50 GB or archive)' } else { 'Probably not' })
                _Link        = "https://entra.microsoft.com/#view/Microsoft_AAD_UsersAndTenants/UserProfileMenuBlade/~/overview/userId/$($owner.id)"
            }
        }
        $sharedLicensedRows = @($sharedLicensedRows | Sort-Object StorageGB)
        $sharedReclaimable = @($sharedLicensedRows | Where-Object { $_.NeedsLicence -eq 'Probably not' })
        $mbxNoArchive = @($mbxRows | Where-Object { $_.UsedPercent -ge 80 -and -not $_.HasArchive })

        $spo = if (Has 'SharePoint settings') { $CollData['SharePoint settings'] } else { $null }
        $SharingNames = @{
            disabled = 'Only people in your organisation'; existingExternalUserSharingOnly = 'Existing guests only'
            externalUserSharingOnly = 'New and existing guests'; externalUserAndGuestSharing = 'Anyone (anonymous links)'
        }
        $spoRows = @()
        $anyoneLinks = $false
        if ($spo) {
            $anyoneLinks = ("$($spo.sharingCapability)" -eq 'externalUserAndGuestSharing')
            $spoRows = @(
                [pscustomobject]@{ Setting = 'External sharing (SharePoint and OneDrive)'; Value = $(if ($SharingNames.ContainsKey("$($spo.sharingCapability)")) { $SharingNames["$($spo.sharingCapability)"] } else { ConvertTo-Words $spo.sharingCapability }) }
                [pscustomobject]@{ Setting = 'Guests can reshare items they do not own'; Value = "$([bool]$spo.isResharingByExternalUsersEnabled)" }
                [pscustomobject]@{ Setting = 'Sharing domain restriction'; Value = (ConvertTo-Words $spo.sharingDomainRestrictionMode) }
                [pscustomobject]@{ Setting = 'Allowed domains'; Value = (@($spo.sharingAllowedDomainList) -join ', ') }
                [pscustomobject]@{ Setting = 'Blocked domains'; Value = (@($spo.sharingBlockedDomainList) -join ', ') }
                [pscustomobject]@{ Setting = 'Sync from unmanaged devices restricted'; Value = "$([bool]$spo.isUnmanagedSyncAppForTenantRestricted)" }
                [pscustomobject]@{ Setting = 'Loop components enabled'; Value = "$([bool]$spo.isLoopEnabled)" }
                [pscustomobject]@{ Setting = 'Deleted user OneDrive retention (days)'; Value = "$($spo.deletedUserPersonalSiteRetentionPeriodInDays)" }
                [pscustomobject]@{ Setting = 'Site creation by users'; Value = "$([bool]$spo.isSiteCreationEnabled)" }
            )
        }
        $publicTeams = @($groupRows | Where-Object { $_.Team -and $_.Visibility -eq 'Public' })
        $ownerlessTeams = @($groupRows | Where-Object { $_.Team -and $_.Owners -eq 0 })
        $teamRows = @($groupRows | Where-Object { $_.Team } | ForEach-Object {
                [pscustomobject]@{ Team = $_.Name; Visibility = $_.Visibility; Owners = $_.Owners; Mail = $_.Mail; Created = $_.Created; _Link = $_._Link }
            } | Sort-Object Visibility, Team)
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'collaboration: Exchange (from usage reports) and SharePoint sharing': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- Intune depth: Autopilot, update rings, app installs -----------------------------------------
        $autopilotRows = foreach ($ap in (Rows 'Autopilot devices')) {
            [pscustomobject]@{
                Serial        = $ap.serialNumber
                Model         = $ap.model
                Manufacturer  = $ap.manufacturer
                GroupTag      = $ap.groupTag
                Profile       = $(switch -Regex ("$($ap.deploymentProfileAssignmentStatus)") {
                        '^assignedInSync$' { 'Assigned'; break }
                        '^assignedOutOfSync$' { 'Assigned (out of sync)'; break }
                        '^assignedUnk' { 'Assigned (sync state unknown)'; break }   # Graph spells it assignedUnkownSyncState
                        '^assigned' { 'Assigned'; break }
                        '^notAssigned$' { 'Not assigned'; break }
                        '^pending$' { 'Pending'; break }
                        '^failed$' { 'Failed'; break }
                        default { 'Unknown' }
                    })
                Enrolment     = (ConvertTo-Words $ap.enrollmentState)
                LastContacted = Format-Date (ConvertTo-DateSafe $ap.lastContactedDateTime)
                User          = $ap.userPrincipalName
            }
        }
        $autopilotRows = @($autopilotRows)
        # Only a definite "not assigned" counts. Unknown (or a missing status) is not evidence of a problem.
        $autopilotNoProfile = @($autopilotRows | Where-Object { $_.Profile -eq 'Not assigned' })
        $autopilotFailed = @($autopilotRows | Where-Object { $_.Profile -eq 'Failed' })
        if ($autopilotRows.Count -and -not @($autopilotRows | Where-Object { $_.Profile -ne 'Unknown' }).Count) {
            [void]$sync.Notes.Add('Autopilot: Microsoft Graph did not return deployment profile status, so AEV cannot say which devices have a profile.')
        }
        $ringRows = foreach ($dc in (Rows 'Device configurations')) {
            if ("$($dc.'@odata.type')" -ne '#microsoft.graph.windowsUpdateForBusinessConfiguration') { continue }
            [pscustomobject]@{
                Ring                = $dc.displayName
                QualityDeferralDays = $dc.qualityUpdatesDeferralPeriodInDays
                FeatureDeferralDays = $dc.featureUpdatesDeferralPeriodInDays
                QualityPaused       = [bool]$dc.qualityUpdatesPaused
                FeaturePaused       = [bool]$dc.featureUpdatesPaused
                DeadlineDays        = $dc.deadlineForQualityUpdatesInDays
                Modified            = Format-Date (ConvertTo-DateSafe $dc.lastModifiedDateTime)
            }
        }
        $ringRows = @($ringRows)
        $ringsPaused = @($ringRows | Where-Object { $_.QualityPaused -or $_.FeaturePaused })
        $appInstallRows = @((Rows 'App install status') | ForEach-Object {
                $tot = $_.Installed + $_.Failed + $_.Pending + $_.NotInstalled
                [pscustomobject]@{
                    App = $_.Name; Type = ((ConvertTo-Words ($_.Type -replace '^#microsoft\.graph\.', '')) -replace ' App$', '')
                    Installed = $_.Installed; Failed = $_.Failed; Pending = $_.Pending; NotInstalled = $_.NotInstalled; FailedUsers = $_.FailedUsers
                    FailureRate = $(if ($tot) { Get-Pct $_.Failed $tot } else { 0 })
                    _Link = "https://intune.microsoft.com/#view/Microsoft_Intune_Apps/SettingsMenu/~/0/appId/$($_.Id)"
                }
            } | Sort-Object Failed -Descending)
        $appsFailing = @($appInstallRows | Where-Object { $_.Failed -gt 0 })
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'Intune depth: Autopilot, update rings, app installs': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
        # ---- Defender for Endpoint coverage (advanced hunting) -------------------------------------------
        $mdeRaw = Rows 'Defender devices'
        # An empty result means advanced hunting has no Defender for Endpoint device data (no DeviceInfo table, e.g. Plan 1
        # or Defender for Business), not that no device is onboarded, so coverage is unknown rather than 0%.
        $mdeKnown = (Has 'Defender devices') -and $mdeRaw.Count -gt 0
        if ((Has 'Defender devices') -and -not $mdeRaw.Count) { [void]$sync.Notes.Add('Defender devices: advanced hunting returned no Defender for Endpoint device data, so Defender coverage is not shown. This needs devices onboarded to Defender for Endpoint and a licence that includes advanced hunting (Plan 2 or Microsoft 365 E5).') }
        $mdeByName = @{}
        $mdeById = @{}
        $mdeRows = foreach ($md in $mdeRaw) {
            $onboarded = "$($md.OnboardingStatus)" -eq 'Onboarded'
            $short = ("$($md.DeviceName)" -split '\.')[0].ToLower()
            if ($short -and $onboarded) { $mdeByName[$short] = $md }
            if ($md.AadDeviceId -and $onboarded) { $mdeById["$($md.AadDeviceId)".ToLower()] = $md }
            [pscustomobject]@{
                Device     = $md.DeviceName
                Platform   = $md.OSPlatform
                Onboarding = (ConvertTo-Words $md.OnboardingStatus)
                Sensor     = (ConvertTo-Words $md.SensorHealthState)
                Exposure   = "$($md.ExposureLevel)"
                LastSeen   = Format-Date (ConvertTo-DateSafe $md.Timestamp)
            }
        }
        $mdeRows = @($mdeRows | Sort-Object @{ e = { @{ High = 0; Medium = 1; Low = 2 }["$($_.Exposure)"] } }, Device)
        $intuneWindows = @($deviceRows | Where-Object { $_.OS -eq 'Windows' -and $_.DaysSinceSync -lt $cfg.StaleDeviceDays })
        $notInMde = @()
        $mdeCoveragePct = $null
        if ($mdeKnown -and $intuneWindows.Count) {
            # Match on the Entra device ID first (survives renames), then fall back to the short device name.
            $notInMde = @($intuneWindows | Where-Object { -not (($_._AadId -and $mdeById.ContainsKey("$($_._AadId)".ToLower())) -or $mdeByName.ContainsKey(("$($_.Device)").ToLower())) } | ForEach-Object {
                    [pscustomobject]@{ Device = $_.Device; User = $_.User; Release = $_.Release; LastSync = $_.LastSync; Compliance = $_.Compliance; _Link = $_._Link }
                })
            $mdeCoveragePct = Get-Pct ($intuneWindows.Count - $notInMde.Count) $intuneWindows.Count
        }
        $mdeHighExposure = @($mdeRows | Where-Object { $_.Exposure -eq 'High' })
        $mdeSensorBad = @($mdeRows | Where-Object { $_.Sensor -match 'Inactive|Impaired|Misconfigured' })
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'Defender for Endpoint coverage (advanced hunting)': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }


        # ---- v1.1 insights ----------------------------------------------------------------------------
        $v11 = @{}
        function Try-Insight { param([string]$Name, [scriptblock]$Block) try { & $Block } catch { [void]$sync.Notes.Add("AEV could not build '$Name': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") } }
        $userByUpn = @{}; foreach ($ur in $userRows) { if ($ur.UPN) { $userByUpn[$ur.UPN.ToLower()] = $ur } }
        $tenantDomains = @((Rows 'Domains') | ForEach-Object { "$($_.id)".ToLower() })
        $DayNames = @('Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun')

        # Sign-in activity: countries, hour-of-week heatmap, legacy authentication
        $v11.SignInCountries = @(); $v11.SignInHeatmap = @(); $v11.LegacySignIns = @(); $v11.SignInTotal = $null; $v11.SignInFailedPct = $null
        $LegacyClients = @('Exchange ActiveSync', 'IMAP4', 'POP3', 'SMTP', 'Authenticated SMTP', 'Exchange Web Services', 'MAPI Over HTTP', 'Offline Address Book', 'Other clients', 'AutoDiscover', 'Outlook Anywhere (RPC over HTTP)', 'Exchange Online PowerShell')
        Try-Insight 'Sign-in activity' {
            if (-not (Has 'Sign-in logs')) { return }
            $si = @(Rows 'Sign-in logs')
            $v11.SignInTotal = $si.Count
            $failed = @($si | Where-Object { $_.status -and [int]$_.status.errorCode -ne 0 })
            $v11.SignInFailedPct = Get-Pct $failed.Count $si.Count
            $v11.SignInCountries = @($si | Group-Object { if ($_.location.countryOrRegion) { "$($_.location.countryOrRegion)" } else { 'Unknown' } } | ForEach-Object {
                    $f = @($_.Group | Where-Object { $_.status -and [int]$_.status.errorCode -ne 0 }).Count
                    [pscustomobject]@{ Country = $_.Name; SignIns = $_.Count; Failed = $f; FailedPercent = Get-Pct $f $_.Count; Users = @($_.Group | Select-Object -ExpandProperty userPrincipalName -Unique).Count }
                } | Sort-Object SignIns -Descending)
            $grid = @{}
            foreach ($s in $si) {
                $dt = ConvertTo-DateSafe $s.createdDateTime
                if (-not $dt) { continue }
                $lt = $dt.ToLocalTime()
                $dow = ([int]$lt.DayOfWeek + 6) % 7
                $k = "$($lt.Hour)|$dow"; $grid[$k] = 1 + [int]$grid[$k]
            }
            $v11.SignInHeatmap = @(0..23 | ForEach-Object {
                    $h = $_
                    $o = [ordered]@{ Hour = ('{0:D2}:00' -f $h) }
                    for ($dd = 0; $dd -lt 7; $dd++) { $o[$DayNames[$dd]] = [int]$grid["$h|$dd"] }
                    [pscustomobject]$o
                })
            $v11.LegacySignIns = @($si | Where-Object { $LegacyClients -contains "$($_.clientAppUsed)" } | Group-Object userPrincipalName, clientAppUsed | ForEach-Object {
                    $g = @($_.Group); $lastDt = ($g | ForEach-Object { ConvertTo-DateSafe $_.createdDateTime } | Sort-Object -Descending | Select-Object -First 1)
                    $ok = @($g | Where-Object { $_.status -and [int]$_.status.errorCode -eq 0 }).Count
                    [pscustomobject]@{ User = $g[0].userDisplayName; UPN = $g[0].userPrincipalName; Protocol = $g[0].clientAppUsed; App = $g[0].appDisplayName; Attempts = $g.Count; Succeeded = $ok; LastSeen = Format-Date $lastDt }
                } | Sort-Object Succeeded, Attempts -Descending)
            if ($v11.LegacySignIns.Count) {
                $succ = @($v11.LegacySignIns | Where-Object { $_.Succeeded -gt 0 })
                Add-Finding $(if ($succ.Count) { 'High' } else { 'Medium' }) 'Identity' "$($v11.LegacySignIns.Count) account(s) used legacy authentication in the last 7 days" "$($succ.Count) succeeded. Protocols: $((@($v11.LegacySignIns | Select-Object -ExpandProperty Protocol -Unique) -join ', '))"
            }
        }

        # Admin account hygiene
        $v11.AdminHygiene = @()
        Try-Insight 'Admin account hygiene' {
            $admins = @($roleRows | Where-Object { $_.Privileged -and $_.PrincipalType -eq 'User' -and $_.UpnOrAppId } | Group-Object UpnOrAppId)
            $v11.AdminHygiene = @($admins | ForEach-Object {
                    $u = $userByUpn["$($_.Name)".ToLower()]
                    $issues = New-Object System.Collections.Generic.List[string]
                    if ($u -and $u.Licences -gt 0) { $issues.Add('Licensed (mailbox / apps on admin account)') }
                    if ($u -and $u.Source -eq 'AD sync') { $issues.Add('Synced from on-premises AD') }
                    if (@($_.Group | Where-Object { $_.MfaRegistered -eq 'No' }).Count) { $issues.Add('No MFA registered') }
                    if (@($_.Group | Where-Object { $_.Assignment -eq 'Active' -and $_.Role -eq 'Global Administrator' }).Count -and $u -and $u.Licences -gt 0) { $issues.Add('Standing Global Admin on a daily-use account') }
                    [pscustomobject]@{ Admin = $_.Group[0].Principal; UPN = $_.Name; Roles = (@($_.Group | Select-Object -ExpandProperty Role -Unique) -join ', '); Licences = $(if ($u) { $u.LicenceNames } else { '' }); Source = $(if ($u) { $u.Source } else { '' }); Issues = ($issues -join '; '); _Ok = ($issues.Count -eq 0); _Link = $(if ($u) { $u._Link } else { '' }) }
                } | Sort-Object _Ok, Admin)
            $bad = @($v11.AdminHygiene | Where-Object { $_.Issues -match 'Licensed' })
            if ($bad.Count) { Add-Finding Medium 'Identity' "$($bad.Count) admin account(s) are also licensed daily-use accounts" 'Use separate, unlicensed, cloud-only accounts for privileged roles so a phished mailbox does not hand over admin rights.' }
            $syn = @($v11.AdminHygiene | Where-Object { $_.Issues -match 'Synced' })
            if ($syn.Count) { Add-Finding Medium 'Identity' "$($syn.Count) privileged account(s) are synced from on-premises AD" 'A compromise of on-premises AD would also give control of Microsoft 365. Privileged accounts should be cloud-only.' }
        }

        # Phishing-resistant MFA rollout
        $v11.PhishResistant = @(); $v11.PhishPct = $null; $v11.PhishAdmins = @()
        $PhishMethods = @('fido2', 'windowsHelloForBusiness', 'x509CertificateMultiFactor', 'x509CertificateSingleFactor', 'passKeyDeviceBound', 'passKeyDeviceBoundAuthenticator', 'passKeyDeviceBoundWindowsHello')
        Try-Insight 'Phishing-resistant MFA' {
            if (-not (Has 'MFA registration')) { return }
            $pm = @($mfaMembers | ForEach-Object {
                    $u = $userByUpn["$($_.UPN)".ToLower()]
                    [pscustomobject]@{ UPN = $_.UPN; IsAdmin = $_.IsAdmin; Dept = $(if ($u -and $u.Department) { $u.Department } else { '(none)' }); Phish = [bool](@($_._MethodList | Where-Object { $PhishMethods -contains $_ }).Count) }
                })
            $v11.PhishPct = Get-Pct @($pm | Where-Object { $_.Phish }).Count $pm.Count
            $v11.PhishResistant = @($pm | Group-Object Dept | ForEach-Object {
                    $y = @($_.Group | Where-Object { $_.Phish }).Count
                    [pscustomobject]@{ Department = $_.Name; Members = $_.Count; PhishingResistant = $y; Percent = Get-Pct $y $_.Count; Remaining = $_.Count - $y }
                } | Sort-Object Percent)
            $v11.PhishAdmins = @($pm | Where-Object { $_.IsAdmin -and -not $_.Phish } | ForEach-Object { [pscustomobject]@{ Admin = $_.UPN; Department = $_.Dept; Status = 'No phishing-resistant method' } })
            if ($v11.PhishAdmins.Count) { Add-Finding Medium 'Identity' "$($v11.PhishAdmins.Count) admin(s) have no phishing-resistant MFA method" 'Register a FIDO2 security key, passkey or Windows Hello for Business for every admin, then require phishing-resistant authentication strength for admin roles.' }
        }

        # Guest invitations - who invited whom
        $v11.GuestInvites = @(); $v11.GuestInviters = @()
        Try-Insight 'Guest invitations' {
            if (-not (Has 'Guest invitations')) { return }
            $v11.GuestInvites = @((Rows 'Guest invitations') | ForEach-Object {
                    $by = if ($_.initiatedBy.user.userPrincipalName) { $_.initiatedBy.user.userPrincipalName } elseif ($_.initiatedBy.app.displayName) { "app: $($_.initiatedBy.app.displayName)" } else { '' }
                    $tgt = @($_.targetResources | Where-Object { $_ } | Select-Object -First 1)
                    [pscustomobject]@{ Guest = $(if ($tgt) { "$($tgt[0].userPrincipalName)" -replace '#EXT#.*$', '' -replace '_(?=[^_]+$)', '@' } else { '' }); InvitedBy = $by; Date = Format-Date (ConvertTo-DateSafe $_.activityDateTime); Result = "$($_.result)" }
                } | Sort-Object Date -Descending)
            $v11.GuestInviters = @($v11.GuestInvites | Group-Object InvitedBy | ForEach-Object { [pscustomobject]@{ Inviter = $_.Name; Invitations = $_.Count; Last = ($_.Group | Select-Object -ExpandProperty Date | Sort-Object -Descending | Select-Object -First 1) } } | Sort-Object Invitations -Descending)
        }

        # PIM activation history
        $v11.PimActivations = @(); $v11.PimSummary = @()
        Try-Insight 'PIM activations' {
            if (-not (Has 'PIM activations')) { return }
            $v11.PimActivations = @((Rows 'PIM activations') | ForEach-Object {
                    $role = @($_.targetResources | Where-Object { $_.type -eq 'Role' } | Select-Object -First 1)
                    [pscustomobject]@{ User = "$($_.initiatedBy.user.userPrincipalName)"; Role = $(if ($role) { "$($role[0].displayName)" } else { '' }); Activated = Format-Date (ConvertTo-DateSafe $_.activityDateTime); Justification = "$($_.resultReason)" }
                } | Sort-Object Activated -Descending)
            $v11.PimSummary = @($v11.PimActivations | Group-Object User, Role | ForEach-Object { [pscustomobject]@{ User = $_.Group[0].User; Role = $_.Group[0].Role; Activations30d = $_.Count; Last = ($_.Group | Select-Object -ExpandProperty Activated | Sort-Object -Descending | Select-Object -First 1) } } | Sort-Object Activations30d -Descending)
            $heavy = @($v11.PimSummary | Where-Object { $_.Role -eq 'Global Administrator' -and $_.Activations30d -ge 15 })
            if ($heavy.Count) { Add-Finding Low 'Identity' "$($heavy.Count) user(s) activate Global Administrator almost daily" 'Frequent activation suggests a less privileged role would do the job. Review which tasks need Global Admin.' }
        }

        # App consent settings
        $v11.ConsentSettings = @(); $v11.ConsentRequests = @(); $authz = $null; $acp = $null
        Try-Insight 'Consent settings' {
            $authz = if (Has 'Authorization policy') { @($CollData['Authorization policy'])[0] } else { $null }
            $acp = if (Has 'Admin consent policy') { $CollData['Admin consent policy'] } else { $null }
            $list = New-Object System.Collections.Generic.List[object]
            if ($authz) {
                $grants = @($authz.defaultUserRolePermissions.permissionGrantPoliciesAssigned)
                $userConsent = if (-not $grants.Count) { 'Not allowed' } elseif ($grants -match 'legacy') { 'Allowed for all apps' } elseif ($grants -match 'low') { 'Allowed for verified publishers, low-risk permissions' } else { ($grants -join ', ') }
                $list.Add([pscustomobject]@{ Setting = 'Users can consent to apps'; Value = $userConsent; Recommended = 'Not allowed, or verified publishers only'; Ok = ($userConsent -ne 'Allowed for all apps') })
                $list.Add([pscustomobject]@{ Setting = 'Users can register applications'; Value = "$($authz.defaultUserRolePermissions.allowedToCreateApps)"; Recommended = 'False'; Ok = (-not $authz.defaultUserRolePermissions.allowedToCreateApps) })
                $list.Add([pscustomobject]@{ Setting = 'Users can create security groups'; Value = "$($authz.defaultUserRolePermissions.allowedToCreateSecurityGroups)"; Recommended = 'False'; Ok = (-not $authz.defaultUserRolePermissions.allowedToCreateSecurityGroups) })
                $list.Add([pscustomobject]@{ Setting = 'Who can invite guests'; Value = (ConvertTo-Words "$($authz.allowInvitesFrom)"); Recommended = 'Admins and guest inviters'; Ok = ("$($authz.allowInvitesFrom)" -in 'adminsAndGuestInviters', 'none') })
                $gr = switch ("$($authz.guestUserRoleId)") { 'a0b1b346-4d3e-4e8b-98f8-753987be4970' { 'Same as members' } '10dae51f-b6af-4016-8d66-8c2a99b929b3' { 'Limited (default)' } '2af84b1e-32c8-42b7-82bc-daa82404023b' { 'Restricted' } default { 'Unknown' } }
                $list.Add([pscustomobject]@{ Setting = 'Guest user access'; Value = $gr; Recommended = 'Limited or Restricted'; Ok = ($gr -ne 'Same as members') })
                $list.Add([pscustomobject]@{ Setting = 'Email-verified users can join'; Value = "$($authz.allowEmailVerifiedUsersToJoinOrganization)"; Recommended = 'False'; Ok = (-not $authz.allowEmailVerifiedUsersToJoinOrganization) })
            }
            if ($acp) { $list.Add([pscustomobject]@{ Setting = 'Admin consent request workflow'; Value = $(if ($acp.isEnabled) { "On ($(@($acp.reviewers).Count) reviewer(s))" } else { 'Off' }); Recommended = 'On'; Ok = [bool]$acp.isEnabled }) }
            $v11.Authz = $authz; $v11.Acp = $acp
            $v11.ConsentSettings = @($list | ForEach-Object { [pscustomobject]@{ Setting = $_.Setting; Value = $_.Value; Recommended = $_.Recommended; Status = $(if ($_.Ok) { 'OK' } else { 'Review' }) } })
            $v11.ConsentRequests = @((Rows 'Consent requests') | ForEach-Object { [pscustomobject]@{ App = $_.appDisplayName; AppId = $_.appId; Pending = @($_.userConsentRequests).Count; Scopes = (@($_.pendingScopes | ForEach-Object { $_.displayName }) -join ', ') } })
            if (@($list | Where-Object { $_.Setting -eq 'Users can consent to apps' -and -not $_.Ok }).Count) { Add-Finding High 'Apps' 'Users can consent to any app accessing company data' 'Illicit consent grants are a common way to steal mailbox and file access. Restrict user consent to verified publishers or turn it off, and enable the admin consent workflow.' }
            if ($acp -and -not $acp.isEnabled) { Add-Finding Low 'Apps' 'The admin consent request workflow is off' 'Without it users hit a dead end when an app needs consent, and tend to look for workarounds.' }
        }

        # Windows update compliance (patch level by release)
        $v11.UpdateCompliance = @(); $v11.FeatureProfiles = @(); $v11.UpdatePct = $null
        Try-Insight 'Update compliance' {
            $win = @($deviceRows | Where-Object { $_.OS -eq 'Windows' -and $_.OsVersion -match '^10\.0\.\d+\.\d+$' -and $_.DaysSinceSync -lt $cfg.StaleDeviceDays })
            $parsed = @($win | ForEach-Object { $p = $_.OsVersion.Split('.'); [pscustomobject]@{ Release = $_.Release; Build = [int]$p[2]; Ubr = [int]$p[3] } })
            $latest = @{}; foreach ($p in $parsed) { if (-not $latest.ContainsKey($p.Build) -or $p.Ubr -gt $latest[$p.Build]) { $latest[$p.Build] = $p.Ubr } }
            $onLatestTotal = 0
            $v11.UpdateCompliance = @($parsed | Group-Object Release | ForEach-Object {
                    $g = @($_.Group); $b = $g[0].Build; $top = $latest[$b]
                    $on = @($g | Where-Object { $_.Ubr -ge $top }).Count
                    [pscustomobject]@{ Release = $_.Name; Devices = $g.Count; LatestBuild = "10.0.$b.$top"; OnLatest = $on; Behind = $g.Count - $on; Percent = Get-Pct $on $g.Count }
                } | Sort-Object Release -Descending)
            $onLatestTotal = ($v11.UpdateCompliance | Measure-Object OnLatest -Sum).Sum
            $v11.UpdatePct = Get-Pct $onLatestTotal $parsed.Count
            $v11.FeatureProfiles = @((Rows 'Feature update profiles') | ForEach-Object { [pscustomobject]@{ Profile = $_.displayName; TargetVersion = $_.featureUpdateVersion; EndOfSupport = Format-Day (ConvertTo-DateSafe $_.endOfSupportDate); Modified = Format-Date (ConvertTo-DateSafe $_.lastModifiedDateTime) } })
            if ($parsed.Count -and $v11.UpdatePct -lt 70) { Add-Finding Medium 'Devices' "Only $($v11.UpdatePct)% of active Windows devices are on the latest patch for their release" 'Check update ring deadlines and paused rings, and look for devices failing to install the monthly cumulative update.' }
        }

        # BitLocker recovery key escrow
        $v11.BitLockerMissing = @(); $v11.BitLockerPct = $null
        Try-Insight 'BitLocker keys' {
            if (-not (Has 'BitLocker keys')) { return }
            $keyDevs = @{}; foreach ($k in (Rows 'BitLocker keys')) { if ($k.deviceId) { $keyDevs["$($k.deviceId)".ToLower()] = 1 + [int]$keyDevs["$($k.deviceId)".ToLower()] } }
            $winEnc = @($deviceRows | Where-Object { $_.OS -eq 'Windows' -and $_.Encrypted -and $_._AadId })
            $v11.BitLockerMissing = @($winEnc | Where-Object { -not $keyDevs.ContainsKey("$($_._AadId)".ToLower()) } | ForEach-Object { [pscustomobject]@{ Device = $_.Device; User = $_.User; Model = $_.Model; LastSync = $_.LastSync; Issue = 'Encrypted, but no recovery key escrowed to Entra ID'; _Link = $_._Link } })
            $v11.BitLockerPct = Get-Pct ($winEnc.Count - $v11.BitLockerMissing.Count) $winEnc.Count
            if ($v11.BitLockerMissing.Count) { Add-Finding Medium 'Devices' "$($v11.BitLockerMissing.Count) encrypted Windows device(s) have no BitLocker recovery key in Entra ID" 'If those devices lock, the helpdesk has no key to unlock them. Use an Intune BitLocker policy that requires key backup to Entra ID before encryption.' }
        }

        # Microsoft 365 Copilot adoption
        $v11.CopilotDept = @(); $v11.CopilotInactive = @(); $v11.CopilotActivePct = $null; $v11.CopilotLicensed = 0
        Try-Insight 'Copilot adoption' {
            $lic = @($userRows | Where-Object { $_.Enabled -and $_.LicenceNames -match 'Copilot' })
            $v11.CopilotLicensed = $lic.Count
            if (-not $lic.Count) { return }
            $act = @{}
            foreach ($r in (Rows 'Copilot usage')) {
                $d = ConvertTo-DateSafe $r.lastActivityDate
                if ($r.userPrincipalName -and $d) { $act["$($r.userPrincipalName)".ToLower()] = $d }
            }
            $rows = @($lic | ForEach-Object { $d = $act["$($_.UPN)".ToLower()]; [pscustomobject]@{ U = $_; Last = $d; Active = [bool]($d -and (Get-DaysSince $d) -le 30) } })
            $v11.CopilotActivePct = Get-Pct @($rows | Where-Object { $_.Active }).Count $rows.Count
            $v11.CopilotDept = @($rows | Group-Object { if ($_.U.Department) { $_.U.Department } else { '(none)' } } | ForEach-Object {
                    $a = @($_.Group | Where-Object { $_.Active }).Count
                    [pscustomobject]@{ Department = $_.Name; Licensed = $_.Count; Active30d = $a; Percent = Get-Pct $a $_.Count }
                } | Sort-Object Licensed -Descending)
            $v11.CopilotInactive = @($rows | Where-Object { -not $_.Active } | ForEach-Object { [pscustomobject]@{ User = $_.U.Name; UPN = $_.U.UPN; Department = $_.U.Department; LastCopilotUse = $(if ($_.Last) { Format-Day $_.Last } else { 'Never' }); _Link = $_.U._Link } })
            if ($v11.CopilotInactive.Count -ge 5) { Add-Finding Low 'Licences' "$($v11.CopilotInactive.Count) Copilot licence(s) not used in the last 30 days" 'Offer training to these users, or move the licences to people who will use them.' }
        }

        # Teams Rooms
        $v11.TeamsRooms = @()
        Try-Insight 'Teams Rooms' {
            $v11.TeamsRooms = @((Rows 'Teams Rooms') | ForEach-Object { [pscustomobject]@{ Room = $(if ($_.currentUser.displayName) { $_.currentUser.displayName } else { $_.companyAssetTag }); Type = (ConvertTo-Words "$($_.deviceType)"); Model = "$($_.hardwareDetail.manufacturer) $($_.hardwareDetail.model)".Trim(); Health = (ConvertTo-Words "$($_.healthStatus)"); Activity = (ConvertTo-Words "$($_.activityState)"); Updated = Format-Date (ConvertTo-DateSafe $_.lastModifiedDateTime) } } | Sort-Object @{ e = { $_.Health -eq 'Healthy' } }, Room)
            $bad = @($v11.TeamsRooms | Where-Object { $_.Health -in 'Critical', 'Offline', 'Non Urgent' })
            if ($bad.Count) { Add-Finding Low 'Devices' "$($bad.Count) Teams Rooms device(s) are unhealthy or offline" (($bad | Select-Object -First 8 -ExpandProperty Room) -join ', ') }
        }

        # Mail forwarding to external addresses
        $v11.Forwarding = @()
        Try-Insight 'External forwarding' {
            if (-not (Has 'Mail forwarding')) { return }
            $v11.Forwarding = @((Rows 'Mail forwarding') | ForEach-Object {
                    $ext = @($_.Targets | Where-Object { $dm = ("$_" -split '@')[-1].ToLower(); $tenantDomains -notcontains $dm })
                    if ($ext.Count) { [pscustomobject]@{ User = $_.User; UPN = $_.UPN; Rule = $_.Rule; ExternalTargets = ($ext -join ', '); InternalTargets = (@($_.Targets | Where-Object { $ext -notcontains $_ }) -join ', ') } }
                })
            if ($v11.Forwarding.Count) { Add-Finding High 'Collaboration' "$($v11.Forwarding.Count) inbox rule(s) forward mail to external addresses" 'Auto-forwarding is a classic sign of a compromised mailbox and a data-loss route. Check each rule with the user, and block external auto-forwarding in the outbound spam policy.' }
        }

        # Purview: sensitivity labels and DLP
        $v11.Labels = @(); $v11.DlpAlerts = @()
        Try-Insight 'Purview' {
            $v11.Labels = @((Rows 'Sensitivity labels') | ForEach-Object { [pscustomobject]@{ Label = $_.name; Priority = $_.sensitivity; Active = [bool]$_.isActive; AppliesTo = (@($_.contentFormats) -join ', '); Tooltip = $_.tooltip } } | Sort-Object Priority)
            $v11.DlpAlerts = @((Rows 'Security alerts') | Where-Object { "$($_.serviceSource)" -match 'dataLossPrevention|purview|insiderRisk' } | ForEach-Object { [pscustomobject]@{ Alert = $_.title; Severity = (ConvertTo-Words "$($_.severity)"); Status = (ConvertTo-Words "$($_.status)"); Source = (ConvertTo-Words "$($_.serviceSource)"); Created = Format-Date (ConvertTo-DateSafe $_.createdDateTime) } })
            if ((Has 'Sensitivity labels') -and -not $v11.Labels.Count) { Add-Finding Low 'Collaboration' 'No sensitivity labels are published' 'Labels let users classify and protect confidential documents and email. Start with a simple Public / Internal / Confidential set.' }
        }

        # Conditional Access What If - data for the in-app evaluator
        $v11.CaEval = $null
        Try-Insight 'What If data' {
            $groupMap = if (Has 'CA group members') { $CollData['CA group members'] } else { @{} }
            $userGroups = @{}
            foreach ($gk in @($groupMap.Keys)) { foreach ($uid in @($groupMap[$gk])) { if ($uid) { if (-not $userGroups.ContainsKey($uid)) { $userGroups[$uid] = New-Object System.Collections.Generic.List[string] }; $userGroups[$uid].Add($gk) } } }
            $roleIdByName = @{}; foreach ($rd in (Rows 'Role definitions')) { $roleIdByName[$rd.displayName] = "$($rd.id)" }
            $userRoles = @{}
            foreach ($set in @('Role assignments', 'PIM eligible roles')) { foreach ($a in (Rows $set)) { $pid_ = "$($a.principalId)"; if (-not $userRoles.ContainsKey($pid_)) { $userRoles[$pid_] = New-Object System.Collections.Generic.List[string] }; $userRoles[$pid_].Add("$($a.roleDefinitionId)") } }
            $groupNames = @{}; foreach ($g in (Rows 'Groups')) { $groupNames["$($g.id)"] = $g.displayName }
            $v11.CaEval = [pscustomobject]@{
                Policies = @($caRaw | ForEach-Object {
                        $c = $_.conditions
                        [pscustomobject]@{ Name = $_.displayName; State = "$($_.state)"
                            IncUsers = @($c.users.includeUsers); ExcUsers = @($c.users.excludeUsers); IncGroups = @($c.users.includeGroups); ExcGroups = @($c.users.excludeGroups); IncRoles = @($c.users.includeRoles); ExcRoles = @($c.users.excludeRoles)
                            Apps = @($c.applications.includeApplications | Where-Object { $_ }); ExcApps = @($c.applications.excludeApplications | Where-Object { $_ }); Platforms = @($c.platforms.includePlatforms | Where-Object { $_ }); ExcPlatforms = @($c.platforms.excludePlatforms | Where-Object { $_ }); ClientApps = @($c.clientAppTypes | Where-Object { $_ })
                            Locations = @($c.locations.includeLocations | Where-Object { $_ })
                            Grant = @($_.grantControls.builtInControls | Where-Object { $_ }); Operator = "$($_.grantControls.operator)"; Strength = "$($_.grantControls.authenticationStrength.displayName)"
                            Session = $(if ($_.sessionControls.signInFrequency) { "Sign-in every $($_.sessionControls.signInFrequency.value) $($_.sessionControls.signInFrequency.type)" } else { '' }) }
                    })
                Users = @((Rows 'Users') | ForEach-Object { [pscustomobject]@{ Id = "$($_.id)"; Name = $_.displayName; Upn = $_.userPrincipalName; Guest = ($_.userType -eq 'Guest'); Groups = $(if ($userGroups.ContainsKey("$($_.id)")) { $userGroups["$($_.id)"].ToArray() } else { @() }); Roles = $(if ($userRoles.ContainsKey("$($_.id)")) { $userRoles["$($_.id)"].ToArray() } else { @() }) } })
                GroupNames = $groupNames
            }
        }

        # ---- CIS Microsoft 365 Foundations benchmark (subset AEV can evaluate from read-only data) ---------
        $v11.Cis = @(); $v11.CisPct = $null
        Try-Insight 'CIS benchmark' {
            $ctlMax = @{}; foreach ($cp in (Rows 'Secure Score controls')) { $ctlMax["$($cp.id)"] = [double]$cp.maxScore }
            $ctlScore = @{}; if ($ssLatest) { foreach ($cs in @($ssLatest.controlScores)) { $ctlScore["$($cs.controlName)"] = [double]$cs.score } }
            function CtlState { param([string]$Name) if (-not $ctlScore.ContainsKey($Name) -or -not $ctlMax[$Name]) { return $null }; return ($ctlScore[$Name] -ge $ctlMax[$Name] - 0.01) }
            $list = New-Object System.Collections.Generic.List[object]
            function C { param($Id, $Title, $Level, $Result, $Evidence)
                $r = if ($null -eq $Result) { 'Not assessed' } elseif ($Result -is [string]) { $Result } elseif ($Result) { 'Pass' } else { 'Fail' }
                $list.Add([pscustomobject]@{ Control = $Id; Title = $Title; Level = $Level; Result = $r; Evidence = $Evidence })
            }
            $caMfaAdmins = @($caOn | Where-Object { $_._Mfa -and $_.Users -match 'role' })
            $caPhishAdmins = @($caRaw | Where-Object { $_.state -eq 'enabled' -and $_.grantControls.authenticationStrength -and @($_.conditions.users.includeRoles).Count })
            $adminsSynced = @($v11.AdminHygiene | Where-Object { $_.Issues -match 'Synced' })
            $adminsLicensed = @($v11.AdminHygiene | Where-Object { $_.Issues -match 'Licensed' })
            $gaCount = $globalAdminsAll.Count
            C '1.1.1' 'Administrative accounts are cloud-only' 'L1' $(if ($v11.AdminHygiene.Count) { -not $adminsSynced.Count } else { $null }) "$($adminsSynced.Count) privileged account(s) synced from AD"
            C '1.1.2' 'Two emergency access accounts are defined' 'L1' $(if (Has 'Users') { $bgRows.Count -ge 2 } else { $null }) "$($bgRows.Count) break-glass account(s) identified"
            C '1.1.3' 'Between two and four Global Admins are designated' 'L1' $(if (Has 'Role assignments') { $gaCount -ge 2 -and $gaCount -le 4 } else { $null }) "$gaCount Global Administrator(s)"
            C '1.1.4' 'Admin accounts use licences with a reduced application footprint' 'L1' $(if ($v11.AdminHygiene.Count) { -not $adminsLicensed.Count } else { $null }) "$($adminsLicensed.Count) admin(s) hold productivity licences"
            C '1.2.1' 'Only organisationally managed/approved public groups exist' 'L2' $(if (Has 'Groups') { $(if ($publicTeams.Count) { 'Review' } else { $true }) } else { $null }) "$($publicTeams.Count) public Team(s)"
            C '1.3.1' 'Passwords are set to never expire' 'L1' (CtlState 'PWAgePolicyNew') 'Secure Score: PWAgePolicyNew'
            C '1.3.3' 'External sharing of calendars is not available' 'L2' (CtlState 'exo_individualsharing') 'Secure Score: exo_individualsharing'
            C '2.1.1' 'Safe Links for Office applications is enabled' 'L2' (CtlState 'mdo_safelinksforemail') 'Secure Score: mdo_safelinksforemail'
            C '2.1.4' 'Safe Attachments policy is enabled' 'L2' (CtlState 'mdo_safeattachments') 'Secure Score: mdo_safeattachments'
            C '2.1.7' 'An anti-phishing policy has been created' 'L1' (CtlState 'mdo_antiphishingpolicies') 'Secure Score: mdo_antiphishingpolicies'
            C '2.4.4' 'Zero-hour auto purge for Teams/email is on' 'L1' (CtlState 'mdo_zapspam') 'Secure Score: mdo_zapspam'
            C '5.1.2.2' 'Third-party integrated applications are not allowed (user app registration)' 'L2' $(if ($v11.Authz) { -not $v11.Authz.defaultUserRolePermissions.allowedToCreateApps } else { $null }) $(if ($v11.Authz) { "allowedToCreateApps = $($v11.Authz.defaultUserRolePermissions.allowedToCreateApps)" } else { 'Authorization policy unavailable' })
            C '5.1.5.1' 'User consent to apps accessing company data is not allowed' 'L2' $(if ($v11.Authz) { -not (@($v11.Authz.defaultUserRolePermissions.permissionGrantPoliciesAssigned) -match 'legacy|low').Count } else { $null }) $(if ($v11.Authz) { "Grant policies: $((@($v11.Authz.defaultUserRolePermissions.permissionGrantPoliciesAssigned) -join ', '))" } else { '' })
            C '5.1.5.2' 'The admin consent workflow is enabled' 'L1' $(if ($v11.Acp) { [bool]$v11.Acp.isEnabled } else { $null }) $(if ($v11.Acp) { "isEnabled = $($v11.Acp.isEnabled)" } else { '' })
            C '5.1.6.2' 'Guest user access is restricted' 'L1' $(if ($v11.Authz) { "$($v11.Authz.guestUserRoleId)" -ne 'a0b1b346-4d3e-4e8b-98f8-753987be4970' } else { $null }) $(if ($v11.Authz) { "guestUserRoleId = $($v11.Authz.guestUserRoleId)" } else { '' })
            C '5.1.6.3' 'Guest invitations are limited to the Guest Inviter role' 'L2' $(if ($v11.Authz) { "$($v11.Authz.allowInvitesFrom)" -in 'adminsAndGuestInviters', 'none' } else { $null }) $(if ($v11.Authz) { "allowInvitesFrom = $($v11.Authz.allowInvitesFrom)" } else { '' })
            C '5.2.2.1' 'MFA is required for administrative roles' 'L1' $(if (Has 'Conditional Access') { [bool]$caMfaAdmins.Count -or [bool]@($caOn | Where-Object { $_._AllUsers -and $_._Mfa }).Count } else { $null }) "$($caMfaAdmins.Count) enabled role-targeted MFA policy(ies)"
            C '5.2.2.2' 'MFA is required for all users' 'L1' $(if (Has 'Conditional Access') { [bool]@($caOn | Where-Object { $_._AllUsers -and $_._Mfa }).Count } else { $null }) 'Enabled CA policy for all users requiring MFA'
            C '5.2.2.3' 'Conditional Access blocks legacy authentication' 'L1' $(if (Has 'Conditional Access') { [bool]@($caOn | Where-Object { $_._Legacy -and $_._Block }).Count } else { $null }) "$($v11.LegacySignIns.Count) legacy sign-in pattern(s) in the last 7 days"
            C '5.2.2.5' 'Phishing-resistant MFA strength is required for administrators' 'L2' $(if (Has 'Conditional Access') { [bool]$caPhishAdmins.Count } else { $null }) "$($caPhishAdmins.Count) policy(ies) using authentication strength for roles"
            C '5.2.2.6' 'Identity Protection user risk policies are enabled' 'L1' (CtlState 'UserRiskPolicy') 'Secure Score: UserRiskPolicy'
            C '5.2.2.7' 'Identity Protection sign-in risk policies are enabled' 'L1' (CtlState 'SigninRiskPolicy') 'Secure Score: SigninRiskPolicy'
            $weak = @($authMethodRows | Where-Object { $_.Method -match 'Sms|Voice' -and $_.State -eq 'Enabled' })
            C '5.2.3.5' 'Weak authentication methods (SMS, voice) are disabled' 'L1' $(if (Has 'Auth methods policy') { -not $weak.Count } else { $null }) $(if ($weak.Count) { "Enabled: $((@($weak | Select-Object -ExpandProperty Method) -join ', '))" } else { 'SMS and voice disabled' })
            $mfaCapPct = if ($mfaMembers.Count) { Get-Pct ($mfaMembers.Count - $mfaMembersNo.Count) $mfaMembers.Count } else { $null }
            C '5.2.3.4' 'All member users are MFA capable' 'L1' $(if ($null -ne $mfaCapPct) { $mfaCapPct -ge 99 } else { $null }) "$mfaCapPct% of members registered"
            C '6.1.1' 'Audit log search / mailbox auditing is enabled' 'L1' (CtlState 'exo_mailboxaudit') 'Secure Score: exo_mailboxaudit'
            C '6.2.1' 'All forms of mail forwarding to external domains are blocked' 'L1' $(if (Has 'Mail forwarding') { -not $v11.Forwarding.Count } else { $null }) "$($v11.Forwarding.Count) external forwarding rule(s) found"
            C '7.2.3' 'External content sharing is restricted' 'L1' $(if ($spo) { "$($spo.sharingCapability)" -ne 'externalUserAndGuestSharing' } else { $null }) $(if ($spo) { "sharingCapability = $($spo.sharingCapability)" } else { '' })
            C '7.2.5' 'Guests cannot share items they do not own' 'L2' $(if ($spo) { -not $spo.isResharingByExternalUsersEnabled } else { $null }) $(if ($spo) { "isResharingByExternalUsersEnabled = $($spo.isResharingByExternalUsersEnabled)" } else { '' })
            C '7.2.6' 'SharePoint external sharing is managed through domain lists' 'L2' $(if ($spo) { "$($spo.sharingDomainRestrictionMode)" -ne 'none' } else { $null }) $(if ($spo) { "sharingDomainRestrictionMode = $($spo.sharingDomainRestrictionMode)" } else { '' })
            C '7.3.2' 'OneDrive sync is restricted for unmanaged devices' 'L2' $(if ($spo) { [bool]$spo.isUnmanagedSyncAppForTenantRestricted } else { $null }) $(if ($spo) { "isUnmanagedSyncAppForTenantRestricted = $($spo.isUnmanagedSyncAppForTenantRestricted)" } else { '' })
            C '8.5.1' 'Anonymous users cannot join a meeting' 'L2' (CtlState 'meeting_restrictanonymousjoin_v1') 'Secure Score: meeting_restrictanonymousjoin_v1'
            $v11.Cis = @($list | Sort-Object @{ e = { switch ($_.Result) { 'Fail' { 0 } 'Review' { 1 } 'Pass' { 2 } default { 3 } } } }, Control)
            $assessed = @($v11.Cis | Where-Object { $_.Result -in 'Pass', 'Fail', 'Review' })
            $v11.CisPct = Get-Pct @($assessed | Where-Object { $_.Result -eq 'Pass' }).Count $assessed.Count
        }

        # ---- custom checks (plug-ins) ------------------------------------------------------------------
        $v11.Plugins = @()
        if ($cfg.PluginDir -and (Test-Path $cfg.PluginDir)) {
            $ctx = [pscustomobject]@{ Data = $CollData; Users = $userRows; Devices = $deviceRows; Roles = $roleRows; ConditionalAccess = $caRows; Licences = $licenceRows; Settings = $cfg }
            foreach ($pf in @(Get-ChildItem -Path $cfg.PluginDir -Filter '*.ps1' -File | Sort-Object Name)) {
                $sync.Status = "Running custom check $($pf.Name)..."
                $res = 'OK'; $n = 0
                try {
                    $out = @(& $pf.FullName -Context $ctx)
                    foreach ($o in $out) {
                        if (-not $o -or -not $o.Finding) { continue }
                        $sev = if ("$($o.Severity)" -in 'High', 'Medium', 'Low', 'Info') { "$($o.Severity)" } else { 'Info' }
                        Add-Finding $sev $(if ($o.Area) { "$($o.Area)" } else { 'Custom' }) "$($o.Finding)" "$($o.Detail)"
                        $n++
                    }
                }
                catch { $res = "Error: $($_.Exception.Message)" }
                $v11.Plugins += [pscustomobject]@{ Check = $pf.BaseName; File = $pf.Name; Findings = $n; Result = $res }
            }
        }

        # ---- 2.0: Apple tokens, renewals, email authentication, oversharing, unused admin rights, dormant apps, Copilot readiness
        $v2 = @{ Apple = @(); Renewals = @(); EmailAuth = @(); SharingLinks = @(); SharingSites = @(); UnusedAdmins = @(); DormantApps = @(); Copilot = @(); CopilotScore = $null }
        try {
            $apple = New-Object System.Collections.Generic.List[object]
            function Add-AppleRow {
                param($Name, $Type, $AppleId, $Expires, $LastSync, $State)
                $exp = ConvertTo-DateSafe $Expires
                $days = if ($exp) { [int][math]::Floor(($exp.ToUniversalTime() - $nowUtc).TotalDays) } else { $null }
                $status = if ($null -eq $days) { 'Unknown' } elseif ($days -lt 0 -or "$State" -eq 'expired') { 'Expired' } elseif ($days -le 30) { 'Expiring' } else { 'OK' }
                $apple.Add([pscustomobject]@{ Token = "$Name"; Type = $Type; AppleId = "$AppleId"; Expires = $(if ($exp) { Format-Day $exp } else { '' }); DaysLeft = $days; Status = $status; LastSync = $(if ($LastSync) { Format-Date (ConvertTo-DateSafe $LastSync) } else { '' }) })
            }
            if (Has 'Apple push certificate') {
                $apc = $CollData['Apple push certificate']
                if ($apc -and $apc.expirationDateTime) { Add-AppleRow 'Apple MDM push certificate' 'APNs certificate' $apc.appleIdentifier $apc.expirationDateTime $apc.lastModifiedDateTime '' }
            }
            foreach ($t in (Rows 'Apple enrolment tokens')) { Add-AppleRow $t.tokenName 'ABM enrolment token' $t.appleIdentifier $t.tokenExpirationDateTime $t.lastSuccessfulSyncDateTime '' }
            foreach ($t in (Rows 'Apple VPP tokens')) { Add-AppleRow $(if ($t.displayName) { $t.displayName } else { $t.organizationName }) 'VPP location token' $t.appleId $t.expirationDateTime $t.lastSyncDateTime $t.state }
            $v2.Apple = @($apple | Sort-Object @{ e = { if ($null -eq $_.DaysLeft) { 99999 } else { $_.DaysLeft } } })
            foreach ($a in @($v2.Apple | Where-Object { $_.Type -eq 'APNs certificate' -and $_.Status -in 'Expired', 'Expiring' })) {
                Add-Finding High 'Devices' $(if ($a.Status -eq 'Expired') { 'Apple MDM push certificate has expired' } else { "Apple MDM push certificate expires in $($a.DaysLeft) day(s)" }) "Renew it in Intune > Devices > Enrollment > Apple with the same Apple ID ($($a.AppleId)). If it lapses, every iPhone, iPad and Mac stops checking in to Intune."
            }
            $tokBad = @($v2.Apple | Where-Object { $_.Type -ne 'APNs certificate' -and $_.Status -in 'Expired', 'Expiring' })
            if ($tokBad.Count) { Add-Finding Medium 'Devices' "$($tokBad.Count) Apple enrolment or VPP token(s) expired or expiring" (($tokBad | ForEach-Object { if ($_.Status -eq 'Expired') { "$($_.Token) (expired)" } else { "$($_.Token) ($($_.DaysLeft) days)" } }) -join '; ') }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'Apple tokens': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
            $skuName = @{}; foreach ($l in @($licenceRows)) { $skuName["$($l.SkuPartNumber)"] = $l.Licence }
            $ren = foreach ($s in (Rows 'Licence subscriptions')) {
                if ("$($s.status)" -eq 'Deleted') { continue }
                $next = ConvertTo-DateSafe $s.nextLifecycleDateTime
                $days = if ($next) { [int][math]::Floor(($next.ToUniversalTime() - $nowUtc).TotalDays) } else { $null }
                $note = switch ("$($s.status)") { 'Warning' { 'Expired, in grace period: renew now' } 'Suspended' { 'Suspended: users are losing access' } 'LockedOut' { 'Locked out' } default { if ($s.isTrial) { 'Trial ends' } else { 'Renews or expires' } } }
                [pscustomobject]@{
                    Subscription  = $(if ($skuName["$($s.skuPartNumber)"]) { $skuName["$($s.skuPartNumber)"] } else { "$($s.skuPartNumber)" })
                    SkuPartNumber = "$($s.skuPartNumber)"
                    Status        = "$($s.status)"
                    Licences      = $s.totalLicenses
                    Trial         = [bool]$s.isTrial
                    Date          = $(if ($next) { Format-Day $next } else { '' })
                    DaysLeft      = $days
                    Note          = $note
                }
            }
            $v2.Renewals = @($ren | Sort-Object @{ e = { if ($null -eq $_.DaysLeft) { 99999 } else { $_.DaysLeft } } })
            $grace = @($v2.Renewals | Where-Object { $_.Status -in 'Warning', 'Suspended', 'LockedOut' })
            if ($grace.Count) { Add-Finding High 'Licences' "$($grace.Count) subscription(s) expired or suspended" (($grace | ForEach-Object { "$($_.Subscription) ($($_.Status.ToLower()))" }) -join '; ') }
            $trialEnd = @($v2.Renewals | Where-Object { $_.Trial -and $null -ne $_.DaysLeft -and $_.DaysLeft -le 14 -and $_.Status -eq 'Enabled' })
            if ($trialEnd.Count) { Add-Finding Medium 'Licences' "$($trialEnd.Count) trial subscription(s) end within 14 days" (($trialEnd | ForEach-Object { "$($_.Subscription) on $($_.Date)" }) -join '; ') }
            $due = @($v2.Renewals | Where-Object { -not $_.Trial -and $_.Status -eq 'Enabled' -and $null -ne $_.DaysLeft -and $_.DaysLeft -le 30 })
            if ($due.Count) { Add-Finding Low 'Licences' "$($due.Count) subscription(s) renew or expire in the next 30 days" (($due | ForEach-Object { "$($_.Subscription) on $($_.Date)" }) -join '; ') }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'renewals': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
            function Get-AevTxt { param([string]$Name) if ($cfg.Demo) { return @($DemoState.Data.DnsTxt[$Name] | Where-Object { $_ }) }; @(Resolve-DnsName -Name $Name -Type TXT -DnsOnly -ErrorAction Stop | Where-Object { $_.Type -eq 'TXT' } | ForEach-Object { $_.Strings -join '' }) }
            function Get-AevCname { param([string]$Name) if ($cfg.Demo) { return "$($DemoState.Data.DnsCname[$Name])" }; "$(@(Resolve-DnsName -Name $Name -Type CNAME -DnsOnly -ErrorAction Stop | Where-Object { $_.Type -eq 'CNAME' } | Select-Object -First 1).NameHost)" }
            if (-not $cfg.Demo -and -not (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)) { $CollErrors['Email DNS'] = 'DNS lookups need the Windows DnsClient module.' }
            else {
                $emailDomains = @((Rows 'Domains') | Where-Object { $_.isVerified -and @($_.supportedServices) -contains 'Email' })
                $ea = foreach ($dm in $emailDomains) {
                    $d = "$($dm.id)"; $moera = $d -like '*.onmicrosoft.com'
                    $txt = @(); try { $txt = @(Get-AevTxt $d) } catch { }
                    $spf = "$(@($txt | Where-Object { $_ -match '^v=spf1' }) | Select-Object -First 1)"
                    $dtx = @(); try { $dtx = @(Get-AevTxt "_dmarc.$d") } catch { }
                    $dmarc = "$(@($dtx | Where-Object { $_ -match '^v=DMARC1' }) | Select-Object -First 1)"
                    $dk1 = ''; $dk2 = ''
                    if (-not $moera) { try { $dk1 = Get-AevCname "selector1._domainkey.$d" } catch { }; try { $dk2 = Get-AevCname "selector2._domainkey.$d" } catch { } }
                    $spfPol = if (-not $spf) { 'Missing' } elseif ($spf -match '-all\s*$') { 'Hard fail (-all)' } elseif ($spf -match '~all\s*$') { 'Soft fail (~all)' } else { 'Weak (?all or +all)' }
                    $p = if ($dmarc -match '(?i)\bp\s*=\s*(\w+)') { $Matches[1].ToLower() } else { '' }
                    $dkim = if ($moera) { 'Microsoft managed' } elseif ($dk1 -and $dk2) { 'Enabled' } elseif ($dk1 -or $dk2) { 'Partial' } else { 'Not set up' }
                    $issues = @()
                    if (-not $spf) { $issues += 'no SPF' } elseif ($spfPol -like 'Weak*') { $issues += 'weak SPF' }
                    if (-not $dmarc) { $issues += 'no DMARC' } elseif ($p -eq 'none') { $issues += 'DMARC not enforced' }
                    if ($dkim -in 'Not set up', 'Partial') { $issues += 'DKIM not enabled' }
                    $status = if ($moera) { 'Microsoft domain' } elseif ($issues -contains 'no SPF' -or $issues -contains 'no DMARC') { 'Fail' } elseif ($issues.Count) { 'Weak' } else { 'Good' }
                    $fix = if ($moera) { '' } elseif (-not $spf) { "Publish TXT at $d`: v=spf1 include:spf.protection.outlook.com -all" } elseif (-not $dmarc) { "Publish TXT at _dmarc.$d`: v=DMARC1; p=quarantine; rua=mailto:dmarc@$d" } elseif ($p -eq 'none') { 'Move DMARC to p=quarantine, then p=reject once the reports look clean' } elseif ($dkim -in 'Not set up', 'Partial') { 'Publish the selector1 and selector2 CNAMEs, then turn on DKIM in Defender > Email authentication settings' } elseif ($spfPol -like 'Soft*') { 'Tighten SPF to -all once every sender is listed' } else { '' }
                    [pscustomobject]@{ Domain = $d; SPF = $spfPol; DKIM = $dkim; DMARC = $(if ($dmarc) { "p=$p" } else { 'Missing' }); Reports = $(if ($dmarc) { if ($dmarc -match '(?i)rua\s*=') { 'Yes' } else { 'No' } } else { '' }); Status = $status; Fix = $fix; SpfRecord = $spf; DmarcRecord = $dmarc }
                }
                $v2.EmailAuth = @($ea | Sort-Object @{ e = { @{ Fail = 0; Weak = 1; Good = 2 }["$($_.Status)"] } }, Domain)
                $own = @($v2.EmailAuth | Where-Object { $_.Status -ne 'Microsoft domain' })
                $fail = @($own | Where-Object { $_.Status -eq 'Fail' })
                if ($fail.Count) { Add-Finding High 'Collaboration' "$($fail.Count) email domain(s) missing SPF or DMARC" (($fail | ForEach-Object { $_.Domain }) -join ', ') }
                $none = @($own | Where-Object { $_.DMARC -eq 'p=none' })
                if ($none.Count) { Add-Finding Medium 'Collaboration' "DMARC is not enforced on $($none.Count) domain(s)" "$((($none | ForEach-Object { $_.Domain }) -join ', ')): p=none only reports spoofing, it does not stop it." }
                $nodk = @($own | Where-Object { $_.DKIM -in 'Not set up', 'Partial' })
                if ($nodk.Count) { Add-Finding Medium 'Collaboration' "DKIM signing is not enabled on $($nodk.Count) domain(s)" (($nodk | ForEach-Object { $_.Domain }) -join ', ') }
            }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'email authentication': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
            $sensitiveRx = '(?i)\b(HR|Finance|Legal|Litigation|Payroll|Salary|Board|Client|Contract|Confidential|Merger|Banking|Employment|Due diligence|Offer)'
            $v2.SharingLinks = @((Rows 'Sharing links') | ForEach-Object {
                    $ex = ConvertTo-DateSafe $_.expires
                    [pscustomobject]@{ Site = "$($_.site)"; Item = "$($_.item)"; Library = "$($_.library)"; Scope = $(if ($_.scope -eq 'anonymous') { 'Anyone' } else { 'Organisation' }); Access = (ConvertTo-Words "$($_.type)"); Expires = $(if ($ex) { Format-Day $ex } else { 'Never' }); Sensitive = [bool]("$($_.site) $($_.item)" -match $sensitiveRx); _Url = "$($_.itemUrl)"; _SiteUrl = "$($_.siteUrl)" }
                } | Sort-Object @{ e = { -not $_.Sensitive } }, @{ e = { $_.Scope -ne 'Anyone' } }, Site)
            $v2.SharingSites = @($v2.SharingLinks | Group-Object Site | ForEach-Object {
                    $g = @($_.Group); $any = @($g | Where-Object { $_.Scope -eq 'Anyone' }).Count; $orgN = @($g | Where-Object { $_.Scope -eq 'Organisation' }).Count
                    $sens = [bool]($_.Name -match $sensitiveRx) -or [bool]@($g | Where-Object { $_.Sensitive }).Count
                    [pscustomobject]@{ Site = $_.Name; AnyoneLinks = $any; OrgLinks = $orgN; EditLinks = @($g | Where-Object { $_.Access -eq 'Edit' }).Count; NoExpiry = @($g | Where-Object { $_.Expires -eq 'Never' }).Count; Sensitive = $sens; Risk = $(if ($sens -and $any) { 'High' } elseif ($any -or $orgN -gt 3) { 'Medium' } else { 'Low' }); _SiteUrl = $g[0]._SiteUrl }
                } | Sort-Object @{ e = { @{ High = 0; Medium = 1; Low = 2 }[$_.Risk] } }, @{ e = { $_.AnyoneLinks }; Descending = $true })
            $anyTotal = @($v2.SharingLinks | Where-Object { $_.Scope -eq 'Anyone' }).Count
            $anySens = @($v2.SharingLinks | Where-Object { $_.Scope -eq 'Anyone' -and $_.Sensitive }).Count
            if ($anySens) { Add-Finding High 'Collaboration' "$anySens 'Anyone' link(s) expose sensitive content" "Sites: $((@($v2.SharingSites | Where-Object { $_.Risk -eq 'High' } | ForEach-Object { $_.Site }) | Select-Object -First 6) -join ', '). Anyone with the link can open these without signing in." }
            elseif ($anyTotal) { Add-Finding Medium 'Collaboration' "$anyTotal 'Anyone' sharing link(s) found" "Across $(@($v2.SharingSites | Where-Object { $_.AnyoneLinks }).Count) site(s)." }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'oversharing': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
            $uBy = @{}; foreach ($u in @($userRows)) { if ($u.UPN) { $uBy["$($u.UPN)".ToLower()] = $u } }
            $bgUpns = @(@($bgRows) | ForEach-Object { "$($_.UPN)".ToLower() })
            $actd = @{}; foreach ($pa in @($v11.PimActivations)) { $actd["$("$($pa.User)".ToLower())|$($pa.Role)"] = $true }
            $pimKnown = Has 'PIM activations'
            $ua = foreach ($r in @($roleRows | Where-Object { $_.PrincipalType -eq 'User' })) {
                $upn = "$($r.UpnOrAppId)".ToLower()
                if ($bgUpns -contains $upn) { continue }
                $u = $uBy[$upn]; $days = if ($u) { $u.DaysSinceSignIn } else { $null }
                $signal = ''; $rec = ''
                if ($r.Assignment -eq 'Active' -and $u -and ($null -eq $days -or $days -ge 90)) { $signal = $(if ($null -eq $days) { 'Never signed in' } else { "No sign-in for $days days" }); $rec = 'Remove the role, or disable the account if it is no longer used' }
                elseif ($r.Assignment -ne 'Active' -and $pimKnown -and -not $actd["$upn|$($r.Role)"]) { $signal = 'Eligible, not activated in 30 days'; $rec = 'Check the role is still needed and remove it if not' }
                elseif ($r.Assignment -eq 'Active' -and $r.Role -in 'Global Administrator', 'Privileged Role Administrator', 'Privileged Authentication Administrator') { $signal = 'Standing access to a top-tier role'; $rec = 'Make it PIM-eligible so it is only active when needed' }
                if ($signal) { [pscustomobject]@{ Admin = $r.Principal; UPN = $r.UpnOrAppId; Role = $r.Role; Assignment = $r.Assignment; LastSignIn = $(if ($u) { $u.LastSignIn } else { '' }); Signal = $signal; Recommendation = $rec } }
            }
            $v2.UnusedAdmins = @($ua | Sort-Object @{ e = { if ($_.Signal -like 'No sign-in*' -or $_.Signal -eq 'Never signed in') { 0 } elseif ($_.Signal -like 'Eligible*') { 1 } else { 2 } } }, Admin)
            $unused = @($v2.UnusedAdmins | Where-Object { $_.Signal -notlike 'Standing*' })
            if ($unused.Count) { Add-Finding Medium 'Identity' "$($unused.Count) admin role assignment(s) look unused" (($unused | Select-Object -First 6 | ForEach-Object { "$($_.Admin): $($_.Role) ($($_.Signal.ToLower()))" }) -join '; ') }
            $standing = @($v2.UnusedAdmins | Where-Object { $_.Signal -like 'Standing*' })
            if ($standing.Count -gt 2) { Add-Finding Medium 'Identity' "$($standing.Count) people have standing access to top-tier admin roles" 'Global, Privileged Role and Privileged Authentication Administrator should be PIM-eligible, apart from break-glass accounts.' }

            $dormant = New-Object System.Collections.Generic.List[object]
            if ($appSignInKnown) {
                foreach ($c in @($consentRows | Where-Object { $_.Permission -eq 'Application' -and $_.Risk -eq 'High' })) {
                    $last = if ($c._AppId) { $appSignIn["$($c._AppId)"] } else { $null }
                    $days = Get-DaysSince $last
                    if ($null -eq $last -or $days -ge 90) { $dormant.Add([pscustomobject]@{ App = $c.App; Kind = 'Third-party app'; Holds = $c.HighRisk; LastSignIn = $(if ($last) { Format-Date $last } else { 'No sign-in recorded' }); DaysSinceSignIn = $days; Recommendation = 'Remove its application permissions, or delete the enterprise app if no one owns it' }) }
                }
                foreach ($a in @($appRegRows | Where-Object { $_.Credentials -gt 0 -and $_._AgeDays -ge 90 -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge 90) })) {
                    $dormant.Add([pscustomobject]@{ App = $a.App; Kind = 'App registration'; Holds = "$($a.Credentials) live secret(s) or certificate(s)"; LastSignIn = $(if ($a.LastSignIn) { $a.LastSignIn } else { 'No sign-in recorded' }); DaysSinceSignIn = $a.DaysSinceSignIn; Recommendation = 'Remove its secrets and certificates, or delete it' })
                }
            }
            $v2.DormantApps = @($dormant | Sort-Object Kind, App)
            if ($v2.DormantApps.Count) { Add-Finding Medium 'Apps' "$($v2.DormantApps.Count) powerful or credentialed app(s) have not signed in for 90 days" (($v2.DormantApps | Select-Object -First 6 | ForEach-Object { $_.App }) -join ', ') }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'unused admin rights and dormant apps': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        try {
            $cop = New-Object System.Collections.Generic.List[object]
            function Add-CopFactor { param($Factor, $Weight, $Score, $Detail, $Known = $true)
                $sc = [math]::Max(0, [math]::Min(100, [int][math]::Round($Score)))
                $cop.Add([pscustomobject]@{ Factor = $Factor; Score = $(if ($Known) { $sc } else { $null }); Weight = $Weight; Status = $(if (-not $Known) { 'Not assessed' } elseif ($sc -ge 80) { 'Ready' } elseif ($sc -ge 55) { 'Needs work' } else { 'Blocker' }); Detail = $Detail })
            }
            $anyL = @($v2.SharingLinks | Where-Object { $_.Scope -eq 'Anyone' }).Count; $anyS = @($v2.SharingLinks | Where-Object { $_.Scope -eq 'Anyone' -and $_.Sensitive }).Count; $orgL = @($v2.SharingLinks | Where-Object { $_.Scope -eq 'Organisation' }).Count
            Add-CopFactor 'Oversharing' 30 (100 - 12 * $anyS - 3 * ($anyL - $anyS) - 1 * $orgL) "$anyL Anyone link(s) ($anyS on sensitive sites) and $orgL organisation-wide link(s) in the sites scanned. Copilot can surface anything a user can open." (Has 'Sharing links')
            $spoRaw = $CollData['SharePoint settings']; $cap = "$($spoRaw.sharingCapability)"
            Add-CopFactor 'Sharing settings' 15 $(switch ($cap) { 'externalUserAndGuestSharing' { 40 } 'externalUserSharingOnly' { 75 } 'existingExternalUserSharingOnly' { 90 } 'disabled' { 100 } default { 60 } }) "Tenant external sharing: $(if ($cap) { ConvertTo-Words $cap } else { 'unknown' })." (Has 'SharePoint settings')
            $lc = @($v11.Labels).Count
            Add-CopFactor 'Sensitivity labels' 20 $(if ($lc) { 40 + 12 * $lc } else { 0 }) "$lc label(s) published. Labels let Copilot respect encryption and stop it summarising what users should not see." (Has 'Sensitivity labels')
            $enabledMembers = @($userRows | Where-Object { $_.Enabled -and $_.Type -eq 'Member' })
            $stale = @($enabledMembers | Where-Object { $null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge 90 }).Count
            $stalePct = Get-Pct $stale $enabledMembers.Count
            Add-CopFactor 'Stale accounts' 10 (100 - 4 * $stalePct) "$stale enabled member account(s) ($stalePct%) have not signed in for 90 days. They keep access Copilot would honour."
            if ($v11.CopilotLicensed) { Add-CopFactor 'Licence targeting' 15 $v11.CopilotActivePct "$($v11.CopilotActivePct)% of $($v11.CopilotLicensed) Copilot licences used in the last 30 days." }
            else { Add-CopFactor 'Licence targeting' 15 70 'No Copilot licences assigned yet. Start with a pilot group whose data is already well governed.' }
            $gst = @($guestRows); $gInactive = @($gst | Where-Object { $null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge 90 }).Count
            Add-CopFactor 'Guest access' 10 (100 - 2 * (Get-Pct $gInactive $gst.Count)) "$gInactive of $($gst.Count) guest(s) inactive for 90 days. Guests keep access to the files shared with them."
            $known = @($cop | Where-Object { $null -ne $_.Score })
            $wsum = ($known | Measure-Object Weight -Sum).Sum
            $v2.CopilotScore = if ($wsum) { [int][math]::Round((($known | ForEach-Object { $_.Score * $_.Weight }) | Measure-Object -Sum).Sum / $wsum) } else { $null }
            $v2.Copilot = @($cop | Sort-Object @{ e = { if ($null -eq $_.Score) { 999 } else { $_.Score } } })
            if ($null -ne $v2.CopilotScore -and $v2.CopilotScore -lt 60) { Add-Finding Medium 'Collaboration' "Copilot readiness score is $($v2.CopilotScore) out of 100" "Biggest blockers: $((@($v2.Copilot | Where-Object { $_.Status -eq 'Blocker' } | ForEach-Object { $_.Factor })) -join ', ')." }
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'Copilot readiness': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }

        # ---- health checks ------------------------------------------------------------------------
        if ($syncEnabled -and $lastSync -and ($nowUtc - $lastSync.ToUniversalTime()).TotalHours -gt 3) {
            Add-Finding High 'Tenant' 'Directory sync looks stalled' "Last Entra Connect / Cloud Sync run was $(Format-Date $lastSync) ($([int]($nowUtc - $lastSync.ToUniversalTime()).TotalHours) hours ago)."
        }
        if ($adminsNoMfa.Count) { Add-Finding High 'Identity' "$($adminsNoMfa.Count) admin account(s) have no MFA method registered" (($adminsNoMfa | Select-Object -First 10 -ExpandProperty UPN) -join ', ') }
        if (Has 'Conditional Access') {
            if (-not $caOn.Count -and -not $secDefaults) { Add-Finding High 'Identity' 'No Conditional Access policies are on and security defaults are off' 'Users may be able to sign in without MFA.' }
            elseif ($caOn.Count) {
                if (-not @($caOn | Where-Object { $_._AllUsers -and $_._Mfa }).Count) { Add-Finding Medium 'Identity' 'No enabled Conditional Access policy requires MFA for all users' 'Check that MFA is enforced by targeted policies instead.' }
                if (-not @($caOn | Where-Object { $_._Legacy -and $_._Block }).Count) { Add-Finding Medium 'Identity' 'No enabled Conditional Access policy blocks legacy authentication' 'Legacy protocols (EAS, IMAP, POP, SMTP AUTH) cannot do MFA.' }
            }
            if ($caReport.Count) { Add-Finding Info 'Identity' "$($caReport.Count) Conditional Access policy(ies) in report-only mode" (($caReport | Select-Object -ExpandProperty Policy) -join ', ') }
        }
        if (Has 'Role assignments') {
            if ($globalAdminsAll.Count -gt 5) { Add-Finding Medium 'Identity' "$($globalAdminsAll.Count) Global Administrators (active + eligible)" 'Microsoft recommends fewer than five.' }
            elseif ($globalAdminsAll.Count -lt 2) { Add-Finding Medium 'Identity' "Only $($globalAdminsAll.Count) Global Administrator" 'Keep at least two, including a break-glass account.' }
            if ($privUsersNoMfa.Count) { Add-Finding High 'Identity' "$($privUsersNoMfa.Count) privileged role holder(s) not MFA registered" (($privUsersNoMfa | Select-Object -First 10) -join ', ') }
        }
        if ($mfaMembers.Count) {
            $pctNo = Get-Pct $mfaMembersNo.Count $mfaMembers.Count
            if ($pctNo -gt 5) { Add-Finding Medium 'Identity' "$($mfaMembersNo.Count) member accounts ($pctNo%) have no MFA method registered" 'Includes service and shared accounts - review the list on the Identity page.' }
        }
        if ($riskyRows.Count) { Add-Finding High 'Security' "$($riskyRows.Count) user(s) currently flagged at risk by Entra ID Protection" (($riskyRows | Select-Object -First 10 -ExpandProperty UPN) -join ', ') }
        if ($alertsHigh.Count) { Add-Finding High 'Security' "$($alertsHigh.Count) unresolved high-severity security alert(s)" (($alertsHigh | Select-Object -First 5 -ExpandProperty Title) -join '; ') }
        if ($null -ne $ssPct -and $ssPct -lt 50) { Add-Finding Medium 'Security' "Microsoft Secure Score is $ssPct%" 'See the Security page for the actions worth the most points.' }
        if ($null -ne $ssDelta -and $ssDelta -le -3) { Add-Finding Medium 'Security' "Secure Score dropped $([math]::Abs($ssDelta)) points in the last 4 weeks" '' }
        if ($licensedDisabled.Count) { Add-Finding Medium 'Licences' "$($licensedDisabled.Count) disabled account(s) still hold licences" 'Reclaim these licences or confirm they are intentional (e.g. leavers on hold).' }
        if ($licensedInactive.Count) { Add-Finding Low 'Licences' "$($licensedInactive.Count) licensed account(s) have not signed in for $($cfg.InactiveDays)+ days" '' }
        foreach ($l in $paidSkus) {
            if ($l.UsedPercent -ge 98 -and $l.Purchased -ge 5) { Add-Finding Medium 'Licences' "$($l.Licence) is $($l.UsedPercent)% used" "$($l.Available) left of $($l.Purchased)." }
            if ($l.Status -in 'Warning', 'Suspended', 'LockedOut') { Add-Finding High 'Licences' "$($l.Licence) subscription status is $($l.Status)" 'Check renewal in the Microsoft 365 admin centre.' }
        }
        if ($guestsInactive.Count) { Add-Finding Low 'Users' "$($guestsInactive.Count) guest account(s) inactive for $($cfg.InactiveDays)+ days" 'Consider an access review or removing stale guests.' }
        if ($nonCompliant.Count) { Add-Finding Medium 'Devices' "$($nonCompliant.Count) Intune device(s) are non-compliant" '' }
        if ($staleDevices.Count) { Add-Finding Low 'Devices' "$($staleDevices.Count) device(s) have not checked in for $($cfg.StaleDeviceDays)+ days" '' }
        if ($winUnencrypted.Count) { Add-Finding Medium 'Devices' "$($winUnencrypted.Count) Windows device(s) report as not encrypted" '' }
        if ($win10.Count) { Add-Finding Medium 'Devices' "$($win10.Count) device(s) still on Windows 10" 'Windows 10 reached end of support in October 2025 (ESU only).' }
        if ($credExpiring.Count) { Add-Finding Medium 'Apps' "$($credExpiring.Count) app secret/certificate(s) expire within $($cfg.CredDays) days" (($credExpiring | Select-Object -First 8 | ForEach-Object { "$($_.App) ($($_.DaysLeft)d)" }) -join ', ') }
        if ($credExpiredRecent.Count) { Add-Finding Low 'Apps' "$($credExpiredRecent.Count) app secret/certificate(s) expired in the last 90 days" 'Confirm a replacement is in place, then remove the expired credential.' }
        if ($samlAttention.Count) { Add-Finding High 'Apps' "$($samlAttention.Count) SAML signing certificate(s) expired or expiring within $($cfg.CredDays) days" (($samlAttention | Select-Object -First 8 | ForEach-Object { "$($_.App) ($($_.DaysLeft)d)" }) -join ', ') }
        if ($ownerlessM365.Count) { Add-Finding Low 'Groups' "$($ownerlessM365.Count) Microsoft 365 group(s)/Team(s) have no owner" '' }
        if ($incidents.Count) { Add-Finding Medium 'Service health' "$($incidents.Count) open Microsoft 365 service incident(s)" (($incidents | Select-Object -First 5 | ForEach-Object { "$($_.Service): $($_.Title)" }) -join '; ') }
        if ($msgActionSoon.Count) { Add-Finding Low 'Service health' "$($msgActionSoon.Count) Message centre post(s) need action within 30 days" (($msgActionSoon | Select-Object -First 5 -ExpandProperty Title) -join '; ') }
        if ($mbxNearQuota.Count) { Add-Finding Low 'Usage' "$($mbxNearQuota.Count) mailbox(es) at 90%+ of quota" '' }
        if ($null -ne $coveragePct -and $coveragePct -lt 98 -and $coverageRows.Count) {
            Add-Finding $(if ($coveragePct -lt 85) { 'High' } else { 'Medium' }) 'Identity' "$($coverageRows.Count) enabled member account(s) are not covered by an MFA Conditional Access policy" "MFA policy coverage is $coveragePct%. See Identity > MFA coverage gaps."
        }
        if ((Has 'Users') -and -not $bgRows.Count) { Add-Finding Medium 'Identity' 'No break-glass (emergency access) account identified' 'Add your emergency access UPNs in Settings so AEV can check them, or create two cloud-only emergency accounts.' }
        foreach ($bg in $bgRows) {
            if ($bg.PoliciesApplied) { Add-Finding High 'Identity' "Break-glass account $($bg.UPN) is in scope of $($bg.PoliciesApplied) Conditional Access policy(ies)" $bg.AppliedPolicies }
            if (-not $bg.GlobalAdmin) { Add-Finding Medium 'Identity' "Break-glass account $($bg.UPN) is not an active Global Administrator" '' }
            if (-not $bg.Enabled) { Add-Finding Medium 'Identity' "Break-glass account $($bg.UPN) is disabled" '' }
            if ($null -ne $bg.DaysSinceSignIn -and $bg.DaysSinceSignIn -le 30) { Add-Finding Low 'Identity' "Break-glass account $($bg.UPN) signed in within the last 30 days" "Last sign-in $($bg.LastSignIn). Confirm this was an expected test." }
        }
        if ($weakMethodsOn.Count) { Add-Finding Low 'Identity' "Weak authentication methods are enabled: $(($weakMethodsOn | ForEach-Object { $_.Method }) -join ', ') (SMS/voice)" 'Prefer Microsoft Authenticator or passkeys.' }
        if ($consentHigh.Count) { Add-Finding High 'Apps' "$($consentHigh.Count) third-party app(s) hold high-risk permissions" (($consentHigh | Select-Object -First 6 | ForEach-Object { "$($_.App) ($($_.HighRisk))" }) -join '; ') }
        if ($appsStale.Count) { Add-Finding Low 'Apps' "$($appsStale.Count) app registration(s) have not signed in for 90+ days" 'Candidates for clean-up.' }
        if ($appsOwnerless.Count) { Add-Finding Low 'Apps' "$($appsOwnerless.Count) app registration(s) have no owner" '' }
        if ($guestsPendingOld.Count) { Add-Finding Low 'Users' "$($guestsPendingOld.Count) guest invitation(s) not accepted after 30+ days" 'Remove unredeemed guests.' }
        if ($monthlyWaste -gt 0) { Add-Finding Medium 'Licences' ("Licences on disabled and inactive accounts cost about {0}{1:N0} per month" -f $cur, $monthlyWaste) ("About {0}{1:N0} per year, based on the prices in Settings." -f $cur, ($monthlyWaste * 12)) }
        if ($sharedReclaimable.Count) { Add-Finding Low 'Licences' "$($sharedReclaimable.Count) shared mailbox(es) hold licences they probably do not need" 'Shared mailboxes under 50 GB without an archive do not need a licence.' }
        if ($anyoneLinks) { Add-Finding Medium 'Collaboration' 'SharePoint and OneDrive allow Anyone (anonymous) links' 'Files can be shared with no sign-in at all. Consider New and existing guests, or link expiry.' }
        if ($spo -and $spo.isResharingByExternalUsersEnabled) { Add-Finding Low 'Collaboration' 'Guests can reshare items they do not own' '' }
        if ($ownerlessTeams.Count) { Add-Finding Low 'Collaboration' "$($ownerlessTeams.Count) Team(s) have no owner" '' }
        if ($autopilotNoProfile.Count) { Add-Finding Low 'Devices' "$($autopilotNoProfile.Count) Autopilot device(s) have no deployment profile assigned" 'They will not get the Autopilot experience at reset or first boot.' }
        if ($autopilotFailed.Count) { Add-Finding Low 'Devices' "$($autopilotFailed.Count) Autopilot device(s) failed deployment profile assignment" 'Intune tried to assign a profile and could not. Check the device in Intune and reassign the profile.' }
        if ($ringsPaused.Count) { Add-Finding Medium 'Devices' "$($ringsPaused.Count) Windows update ring(s) are paused" (($ringsPaused | ForEach-Object { $_.Ring }) -join ', ') }
        $topFailing = @($appsFailing | Where-Object { $_.Failed -ge 5 })
        if ($topFailing.Count) { Add-Finding Low 'Devices' "$($topFailing.Count) Intune app(s) failing to install on 5+ devices" (($topFailing | Select-Object -First 5 | ForEach-Object { "$($_.App) ($($_.Failed))" }) -join ', ') }
        if ($null -ne $mdeCoveragePct -and $mdeCoveragePct -lt 95) { Add-Finding Medium 'Devices' "$($notInMde.Count) active Windows device(s) are not onboarded to Defender for Endpoint" "Defender coverage is $mdeCoveragePct% of active Intune Windows devices." }
        if ($mdeHighExposure.Count) { Add-Finding Medium 'Security' "$($mdeHighExposure.Count) device(s) have a high Defender exposure level" '' }
        if ($mdeSensorBad.Count) { Add-Finding Low 'Security' "$($mdeSensorBad.Count) Defender sensor(s) are inactive or impaired" '' }
        if (-not $findings.Count) { Add-Finding Info 'General' 'No issues found by the automated checks' '' }
        $findingRows = @($findings | Sort-Object _Order, Area)

        $gapRows = New-Object System.Collections.Generic.List[object]
        foreach ($k in ($CollErrors.Keys | Sort-Object)) {
            if ($k -eq 'Licence names') { continue }
            if ("$($CollErrors[$k])" -like 'Needs app-only sign-in*') { [void]$sync.Notes.Add("$($k): $($CollErrors[$k])"); continue }   # not a failure: the check cannot run in this sign-in mode
            $gapRows.Add([pscustomobject]@{ Area = $k; Problem = $CollErrors[$k] })
        }
        foreach ($n in $sync.Notes) { $gapRows.Add([pscustomobject]@{ Area = 'Note'; Problem = $n }) }

        # ---- tiles -------------------------------------------------------------------------------
        function Get-State { param($Value, $Good, $Warn, [switch]$LowerIsBetter)
            if ($null -eq $Value) { return 'na' }
            if ($LowerIsBetter) { if ($Value -le $Good) { 'good' } elseif ($Value -le $Warn) { 'warn' } else { 'bad' } }
            else { if ($Value -ge $Good) { 'good' } elseif ($Value -ge $Warn) { 'warn' } else { 'bad' } }
        }

        $tUsers = if (Has 'Users') { New-Tile 'Users' $members.Count "$($guests.Count) guests, $($disabled.Count) disabled" 'info' 'Users' } else { New-NaTile 'Users' 'Users' }
        $tLic = if (Has 'Licences') { New-Tile 'Paid licences used' ("{0}%" -f (Get-Pct $paidAssigned $paidPurchased)) "$paidAssigned of $paidPurchased assigned, $paidUnused spare" 'info' 'Licences' } else { New-NaTile 'Paid licences used' 'Licences' }
        $wasteCount = $licensedDisabled.Count + $licensedInactive.Count
        $tWaste = if (Has 'Users') { New-Tile 'Licence waste' $wasteCount ("$($licensedDisabled.Count) on disabled" + $(if ($signInKnown) { ", $($licensedInactive.Count) inactive $($cfg.InactiveDays)d+" } else { '' })) (Get-State $wasteCount 0 10 -LowerIsBetter) 'Users' } else { New-NaTile 'Licence waste' 'Users' }
        $tScore = if ($null -ne $ssPct) {
            $ssSub = '{0} / {1} points' -f [math]::Round($ssLatest.currentScore), [math]::Round($ssLatest.maxScore)
            if ($null -ne $ssDelta) { $ssSub += ' ({0}{1} in 4 wks)' -f $(if ($ssDelta -ge 0) { '+' } else { '' }), $ssDelta }
            New-Tile 'Secure Score' "$ssPct%" $ssSub (Get-State $ssPct 70 50) 'Security'
        } else { New-NaTile 'Secure Score' 'Security' }
        $mfaPct = if ($mfaMembers.Count) { Get-Pct ($mfaMembers.Count - $mfaMembersNo.Count) $mfaMembers.Count } else { $null }
        $tMfa = if ($null -ne $mfaPct) { New-Tile 'MFA registered' "$mfaPct%" "$($mfaMembersNo.Count) members without MFA, $($adminsNoMfa.Count) admins" $(if ($adminsNoMfa.Count) { 'bad' } else { Get-State $mfaPct 95 85 }) 'Identity' } else { New-NaTile 'MFA registered' 'Identity' }
        $tCa = if (Has 'Conditional Access') { New-Tile 'Conditional Access' $caOn.Count "on, $($caReport.Count) report-only, $(@($caRows).Count - $caOn.Count - $caReport.Count) off" $(if ($caOn.Count -or $secDefaults) { 'good' } else { 'bad' }) 'Identity' } else { New-NaTile 'Conditional Access' 'Identity' }
        $tGa = if (Has 'Role assignments') { New-Tile 'Global Admins' $globalAdminsAll.Count "$($globalAdminsActive.Count) active, rest PIM eligible" $(if ($globalAdminsAll.Count -ge 2 -and $globalAdminsAll.Count -le 5) { 'good' } else { 'warn' }) 'Identity' } else { New-NaTile 'Global Admins' 'Identity' }
        $tRisky = if (Has 'Risky users') { New-Tile 'Risky users' $riskyRows.Count 'currently at risk' (Get-State $riskyRows.Count 0 0 -LowerIsBetter) 'Security' } else { New-NaTile 'Risky users' 'Security' }
        $tAlerts = if (Has 'Security alerts') { New-Tile 'Open security alerts' $alertRows.Count "$($alertsHigh.Count) high severity" $(if ($alertsHigh.Count) { 'bad' } elseif ($alertRows.Count) { 'warn' } else { 'good' }) 'Security' } else { New-NaTile 'Open security alerts' 'Security' }
        $devPct = if ($deviceRows.Count) { Get-Pct $compliant.Count $deviceRows.Count } else { $null }
        $tDev = if (Has 'Intune devices') { New-Tile 'Device compliance' $(if ($null -ne $devPct) { "$devPct%" } else { '-' }) "$($deviceRows.Count) devices, $($nonCompliant.Count) non-compliant" (Get-State $devPct 95 85) 'Devices' } else { New-NaTile 'Device compliance' 'Devices' }
        $tStale = if (Has 'Intune devices') { New-Tile 'Stale devices' $staleDevices.Count "no check-in for $($cfg.StaleDeviceDays)+ days" (Get-State $staleDevices.Count 0 ([math]::Max(5, [int]($deviceRows.Count * 0.05))) -LowerIsBetter) 'Devices' } else { New-NaTile 'Stale devices' 'Devices' }
        $tWin = if (Has 'Intune devices') { New-Tile 'Windows 11' $(if (($win10.Count + $win11.Count) -gt 0) { "{0}%" -f (Get-Pct $win11.Count ($win10.Count + $win11.Count)) } else { '-' }) "$($win11.Count) on 11, $($win10.Count) still on 10" $(if ($win10.Count) { 'warn' } else { 'good' }) 'Devices' } else { New-NaTile 'Windows 11' 'Devices' }
        $tCred = if (Has 'App registrations') { New-Tile 'App credentials' $credExpiring.Count "expiring within $($cfg.CredDays) days, $($credExpiredRecent.Count) expired recently" $(if ($credExpiring.Count) { 'warn' } else { 'good' }) 'Apps & SSO' } else { New-NaTile 'App credentials' 'Apps & SSO' }
        $tSaml = if (Has 'Enterprise apps') { New-Tile 'SAML certificates' $samlAttention.Count "expired/expiring of $($samlRows.Count) SAML apps" $(if ($samlAttention.Count) { 'bad' } else { 'good' }) 'Apps & SSO' } else { New-NaTile 'SAML certificates' 'Apps & SSO' }
        $tHealth = if (Has 'Service issues') { New-Tile 'Service incidents' $incidents.Count "$($advisories.Count) advisories open" $(if ($incidents.Count) { 'bad' } elseif ($advisories.Count) { 'warn' } else { 'good' }) 'Service Health' } else { New-NaTile 'Service incidents' 'Service Health' }
        $tMsg = if (Has 'Message centre') { New-Tile 'Message centre' $msgActionSoon.Count 'posts need action within 30 days' $(if ($msgActionSoon.Count) { 'warn' } else { 'good' }) 'Service Health' } else { New-NaTile 'Message centre' 'Service Health' }
        $tSync = if (-not $org) { New-NaTile 'Directory sync' 'Tenant' } elseif (-not $syncEnabled) { New-Tile 'Directory sync' 'Cloud only' 'Directory sync not enabled' 'info' 'Tenant' } else {
            $hrs = if ($lastSync) { [int]($nowUtc - $lastSync.ToUniversalTime()).TotalMinutes } else { $null }
            New-Tile 'Directory sync' $(if ($null -ne $hrs) { if ($hrs -lt 120) { "$hrs min ago" } else { "{0:N0} h ago" -f ($hrs / 60) } } else { 'Unknown' }) "Last run $(Format-Date $lastSync)" $(if ($null -ne $hrs -and $hrs -le 180) { 'good' } else { 'bad' }) 'Tenant'
        }
        $tGroups = if (Has 'Groups') { New-Tile 'Groups' $groupRows.Count "$($teams.Count) Teams$(if ($ownersKnown) { ", $($ownerlessM365.Count) ownerless" })" $(if ($ownerlessM365.Count) { 'warn' } else { 'info' }) 'Groups & Teams' } else { New-NaTile 'Groups' 'Groups & Teams' }
        $tStorage = if (Has 'Usage - SharePoint') { New-Tile 'SharePoint storage' ("{0:N0} GB" -f $spTotal) ("OneDrive {0:N0} GB, mailboxes {1:N0} GB" -f $odTotal, $mbxTotal) 'info' 'Usage & Storage' } else { New-NaTile 'SharePoint storage' 'Usage & Storage' }

        $high = @($findingRows | Where-Object { $_.Severity -eq 'High' }).Count
        $med = @($findingRows | Where-Object { $_.Severity -eq 'Medium' }).Count
        $tFindings = New-Tile 'Health checks' ($high + $med) "$high high, $med medium priority" $(if ($high) { 'bad' } elseif ($med) { 'warn' } else { 'good' }) ''

        # ---- extra tiles ------------------------------------------------------------------------------
        $tSavings = if (-not (Has 'Licences')) { New-NaTile 'Potential savings' 'Licences' }
                    elseif (-not $pricedSkus) { New-Tile 'Potential savings' '-' 'Add licence prices in Settings to see this' 'na' 'Licences' }
                    else { New-Tile 'Potential savings' ('{0}{1:N0}/mo' -f $cur, $monthlyWaste) ('{0}{1:N0} a year from disabled and inactive accounts' -f $cur, ($monthlyWaste * 12)) $(if ($monthlyWaste -gt 0) { 'warn' } else { 'good' }) 'Licences' }
        $tCoverage = if ($null -ne $coveragePct) { New-Tile 'MFA policy coverage' "$coveragePct%" $(if ($secDefaults) { 'enforced by security defaults' } else { "$($coverageRows.Count) enabled members not covered" }) (Get-State $coveragePct 98 90) 'Identity' }
                     else { New-NaTile 'MFA policy coverage' 'Identity' }

        # ---- health score and chart data -------------------------------------------------------------
        $lowCount = @($findingRows | Where-Object { $_.Severity -eq 'Low' }).Count
        $healthScore = [int][math]::Round(100 / (1 + (((10 * $high) + (3 * $med) + $lowCount) / 100)))   # same curve as Get-AevHealthScore; this block runs in its own runspace
        $chartSecureScore = @(foreach ($sc in ($scores | Sort-Object { ConvertTo-DateSafe $_.createdDateTime })) {
                $dt = ConvertTo-DateSafe $sc.createdDateTime
                if ($dt -and $sc.maxScore) { [pscustomobject]@{ Label = $dt.ToString('d MMM'); Value = (Get-Pct $sc.currentScore $sc.maxScore) } }
            })
        $chartDeviceOs = @($osRows | ForEach-Object { [pscustomobject]@{ Label = $_.OS; Value = $_.Devices } })
        $chartLicences = @($paidSkus | Sort-Object Assigned -Descending | Select-Object -First 6 | ForEach-Object {
                [pscustomobject]@{ Label = $_.Licence; Value = $_.Assigned; Max = $_.Purchased; Text = "$($_.Assigned) of $($_.Purchased)" } })
        $chartFindingsByArea = @($findingRows | Where-Object { $_.Severity -in 'High', 'Medium', 'Low' } | Group-Object Area | Sort-Object Count -Descending |
                ForEach-Object { [pscustomobject]@{ Label = $_.Name; Value = $_.Count } })

        $history = @(); $prev = $null; $changeList = New-Object System.Collections.Generic.List[object]; $prevTaken = $null
        try {
        # ---- snapshots, history and change tracking -----------------------------------------------------
        function Get-MetricValue { param([bool]$Ok, $Value) if ($Ok) { $Value } else { $null } }
        $metrics = [ordered]@{
            SecureScorePct      = $ssPct
            MfaPct              = $mfaPct
            CaMfaCoveragePct    = $coveragePct
            DeviceCompliancePct = $devPct
            Win11Pct            = $(if (($win10.Count + $win11.Count) -gt 0) { Get-Pct $win11.Count ($win10.Count + $win11.Count) } else { $null })
            Members             = Get-MetricValue (Has 'Users') $members.Count
            Guests              = Get-MetricValue (Has 'Users') $guests.Count
            Disabled            = Get-MetricValue (Has 'Users') $disabled.Count
            LicenceWaste        = Get-MetricValue (Has 'Users') $wasteCount
            MonthlyWaste        = Get-MetricValue ([bool]$pricedSkus) $monthlyWaste
            GlobalAdmins        = Get-MetricValue (Has 'Role assignments') $globalAdminsAll.Count
            CaPoliciesOn        = Get-MetricValue (Has 'Conditional Access') $caOn.Count
            Devices             = Get-MetricValue (Has 'Intune devices') $deviceRows.Count
            NonCompliant        = Get-MetricValue (Has 'Intune devices') $nonCompliant.Count
            PriorityFindings    = $high + $med
            HighFindings        = $high
            MediumFindings      = $med
            AppCredExpiring     = Get-MetricValue (Has 'App registrations') $credExpiring.Count
            SamlAttention       = Get-MetricValue (Has 'Enterprise apps') $samlAttention.Count
            RiskyUsers          = Get-MetricValue (Has 'Risky users') $riskyRows.Count
            OpenAlerts          = Get-MetricValue (Has 'Security alerts') $alertRows.Count
            HealthScore         = $healthScore
        }
        $metrics['CisPct'] = $v11.CisPct
        $metrics['PhishPct'] = $v11.PhishPct
        $metrics['PatchedPct'] = $v11.UpdatePct
        $metrics['CopilotActivePct'] = $v11.CopilotActivePct
        $metrics['ExternalForwarding'] = $(if (Has 'Mail forwarding') { $v11.Forwarding.Count } else { $null })
        $sets = @{
            GlobalAdmins = $(if (Has 'Role assignments') { @($globalAdminsAll | ForEach-Object { "$_" } | Sort-Object) } else { $null })
            Privileged   = $(if (Has 'Role assignments') { @($roleRows | Where-Object { $_.Privileged } | ForEach-Object { "$($_.Role): $($_.Principal)" } | Sort-Object -Unique) } else { $null })
            Guests       = $(if (Has 'Users') { @($guests | ForEach-Object { "$($_.UPN)" }) } else { $null })
            Apps         = $(if (Has 'App registrations') { @((Rows 'App registrations') | ForEach-Object { "$($_.displayName)" } | Sort-Object -Unique) } else { $null })
            CaPolicies   = $(if (Has 'Conditional Access') { @($caRows | ForEach-Object { "$($_.Policy) [$($_.State)]" }) } else { $null })
            Findings     = @($findingRows | Where-Object { $_.Severity -in 'High', 'Medium' } | ForEach-Object { ($_.Finding -replace '\d+(\.\d+)?', 'N') } | Sort-Object -Unique)
        }

        $history = @()
        $prev = $null
        if ($cfg.Demo) {
            # Demo: synthesise two weeks of history so trends and change tracking have something to show.
            $trend = @{ SecureScorePct = 0.45; MfaPct = 0.25; CaMfaCoveragePct = 0.1; DeviceCompliancePct = 0.3; Win11Pct = 0.9; HealthScore = 0.8; PriorityFindings = -0.25; HighFindings = -0.08; MediumFindings = -0.17; LicenceWaste = -0.4; MonthlyWaste = -14; Members = -0.3; NonCompliant = -0.6; OpenAlerts = -0.2 }
            for ($dd = 13; $dd -ge 1; $dd--) {
                $mm = [ordered]@{}
                foreach ($mk in @($metrics.Keys)) {
                    $v = $metrics[$mk]
                    if ($null -ne $v -and $trend.ContainsKey($mk)) {
                        $v = [math]::Round([double]$v - $trend[$mk] * $dd, $(if ($mk -like '*Pct') { 1 } else { 0 }))
                        if ($mk -like '*Pct') { $v = [math]::Min(100, $v) }
                        if ($v -lt 0) { $v = 0 }
                    }
                    $mm[$mk] = $v
                }
                $ss = @{}
                foreach ($sk in @($sets.Keys)) { $ss[$sk] = $sets[$sk] }
                if ($dd -eq 1) {
                    $ga = @($sets.GlobalAdmins); if ($ga.Count -gt 1) { $ss['GlobalAdmins'] = @($ga | Select-Object -First ($ga.Count - 1)) }
                    $pv = @($sets.Privileged); if ($pv.Count -gt 1) { $ss['Privileged'] = @($pv | Select-Object -Skip 1) }
                    $ss['CaPolicies'] = @($sets.CaPolicies | ForEach-Object { $_ -replace '^(CA005.*)\[.*\]$', '$1[disabled]' })
                    $ss['Guests'] = @($sets.Guests | Select-Object -Skip 3)
                    $ss['Apps'] = @($sets.Apps | Select-Object -Skip 1)
                    $ss['Findings'] = @(@($sets.Findings | Select-Object -Skip 1) + @('Directory sync looks stalled', 'N Intune app(s) failing to install on N+ devices'))
                }
                $history += [pscustomobject]@{ Version = 1; Taken = (Get-Date).AddDays(-$dd).ToString('o'); Metrics = [pscustomobject]$mm; Sets = [pscustomobject]$ss }
            }
            $prev = $history[-1]
            $history += [pscustomobject]@{ Version = 1; Taken = (Get-Date).ToString('o'); Metrics = [pscustomobject]$metrics; Sets = [pscustomobject]$sets }
        }
        elseif ($cfg.SnapshotDir -and $org.id) {
            try {
                $snapDir = Join-Path $cfg.SnapshotDir "$($org.id)"
                if (-not (Test-Path $snapDir)) { New-Item -ItemType Directory -Path $snapDir -Force | Out-Null }
                $snapFiles = @(Get-ChildItem -Path $snapDir -Filter '*.json' | Sort-Object Name)
                foreach ($sf in ($snapFiles | Select-Object -Last 120)) {
                    try { $history += (Get-Content -Path $sf.FullName -Raw | ConvertFrom-Json) } catch { }
                }
                if ($history.Count) { $prev = $history[-1] }
                $snap = [pscustomobject]@{ Version = 1; Taken = (Get-Date).ToString('o'); Metrics = [pscustomobject]$metrics; Sets = [pscustomobject]$sets }
                $snap | ConvertTo-Json -Depth 6 -Compress | Set-Content -Path (Join-Path $snapDir ((Get-Date).ToString('yyyyMMdd-HHmmss') + '.json')) -Encoding UTF8
                if ($snapFiles.Count -gt 300) { $snapFiles | Select-Object -First ($snapFiles.Count - 300) | Remove-Item -Force -ErrorAction SilentlyContinue }
                $history += $snap
            }
            catch { [void]$sync.Notes.Add("Could not save the local history snapshot: $($_.Exception.Message)") }
        }

        $changeList = New-Object System.Collections.Generic.List[object]
        $prevTaken = $null
        if ($prev) {
            $prevTaken = ConvertTo-DateSafe $prev.Taken
            # Metric -> area, label, unit, higher-is-better ($null = neutral)
            $metricInfo = [ordered]@{
                HealthScore = @('Overview', 'Health score', '', $true); SecureScorePct = @('Security', 'Secure Score', '%', $true)
                MfaPct = @('Identity', 'MFA registered', '%', $true); CaMfaCoveragePct = @('Identity', 'MFA policy coverage', '%', $true)
                DeviceCompliancePct = @('Devices', 'Device compliance', '%', $true); Win11Pct = @('Devices', 'Windows 11 adoption', '%', $true)
                Members = @('Users', 'Members', '', $null); Guests = @('Users', 'Guests', '', $null); Disabled = @('Users', 'Disabled accounts', '', $null)
                LicenceWaste = @('Licences', 'Licences on disabled/inactive accounts', '', $false); MonthlyWaste = @('Licences', "Monthly licence waste ($cur)", '', $false)
                GlobalAdmins = @('Identity', 'Global Administrators', '', $false); CaPoliciesOn = @('Identity', 'Conditional Access policies on', '', $null)
                NonCompliant = @('Devices', 'Non-compliant devices', '', $false); HighFindings = @('Overview', 'High-priority findings', '', $false)
                MediumFindings = @('Overview', 'Medium-priority findings', '', $false); AppCredExpiring = @('Apps', 'Expiring app credentials', '', $false)
                SamlAttention = @('Apps', 'SAML certificates needing attention', '', $false); RiskyUsers = @('Security', 'Risky users', '', $false)
                OpenAlerts = @('Security', 'Open security alerts', '', $false)
            }
            foreach ($mk in $metricInfo.Keys) {
                $oldVal = $prev.Metrics.$mk; $newVal = $metrics[$mk]
                if ($null -eq $oldVal -or $null -eq $newVal) { continue }
                $delta = [math]::Round([double]$newVal - [double]$oldVal, 1)
                if ($delta -eq 0) { continue }
                $info = $metricInfo[$mk]
                $impact = if ($null -eq $info[3]) { 'Changed' } elseif (($delta -gt 0) -eq $info[3]) { 'Better' } else { 'Worse' }
                $changeList.Add([pscustomobject]@{
                        Area = $info[0]; Change = $info[1]; Detail = ''
                        From = "$oldVal$($info[2])"; To = "$newVal$($info[2])"; Delta = ('{0}{1}' -f $(if ($delta -gt 0) { '+' } else { '' }), $delta)
                        Impact = $impact; _Order = 0
                    })
            }
            $setInfo = [ordered]@{
                GlobalAdmins = @('Identity', 'Global Administrator'); Privileged = @('Identity', 'Privileged role assignment'); CaPolicies = @('Identity', 'Conditional Access policy')
                Apps = @('Apps', 'App registration'); Guests = @('Users', 'Guest'); Findings = @('Overview', 'Finding')
            }
            foreach ($sk in $setInfo.Keys) {
                if ($null -eq $sets[$sk] -or $null -eq $prev.Sets.$sk) { continue }
                $oldSet = @($prev.Sets.$sk | ForEach-Object { "$_" }); $newSet = @($sets[$sk])
                $oldHs = New-Object 'System.Collections.Generic.HashSet[string]'
                foreach ($x in $oldSet) { [void]$oldHs.Add("$x") }
                $newHs = New-Object 'System.Collections.Generic.HashSet[string]'
                foreach ($x in $newSet) { [void]$newHs.Add("$x") }
                $added = @($newSet | Where-Object { -not $oldHs.Contains($_) })
                $removed = @($oldSet | Where-Object { -not $newHs.Contains($_) })
                $info = $setInfo[$sk]
                foreach ($pair in @(@{ Items = $added; Verb = 'added' }, @{ Items = $removed; Verb = 'removed' })) {
                    $items = @($pair.Items)
                    if (-not $items.Count) { continue }
                    $impact = switch ($sk) {
                        'Findings' { if ($pair.Verb -eq 'added') { 'Worse' } else { 'Better' } }
                        { $_ -in 'GlobalAdmins', 'Privileged' } { if ($pair.Verb -eq 'added') { 'Review' } else { 'Changed' } }
                        default { 'Changed' }
                    }
                    $label = if ($sk -eq 'Findings') { if ($pair.Verb -eq 'added') { 'New issue' } else { 'Issue resolved' } } else { "$($info[1]) $($pair.Verb)" }
                    foreach ($it in ($items | Select-Object -First 12)) {
                        if ($sk -eq 'Findings') { $real = @($findingRows | Where-Object { ($_.Finding -replace '\d+(\.\d+)?', 'N') -eq "$it" } | Select-Object -First 1); if ($real.Count) { $it = "$($real[0].Finding)" } }
                        $changeList.Add([pscustomobject]@{ Area = $info[0]; Change = $label; Detail = $it; From = ''; To = ''; Delta = ''; Impact = $impact; _Order = 1 })
                    }
                    if ($items.Count -gt 12) {
                        $changeList.Add([pscustomobject]@{ Area = $info[0]; Change = $label; Detail = "... and $($items.Count - 12) more"; From = ''; To = ''; Delta = ''; Impact = $impact; _Order = 2 })
                    }
                }
            }
        }
        $changeRows = @($changeList | Sort-Object @{ e = { @{ Worse = 0; Review = 1; Better = 2; Changed = 3 }[$_.Impact] } }, _Order, Area)
        $historySeries = @($history | ForEach-Object { [pscustomobject]@{ Date = (ConvertTo-DateSafe $_.Taken); Metrics = $_.Metrics } } | Where-Object { $_.Date })
        }
        catch { [void]$sync.Notes.Add("AEV could not update change tracking: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }
        # Sparklines and deltas for tiles, from snapshot history.
        $tileMetric = @{
            'Secure Score' = 'SecureScorePct'; 'MFA registered' = 'MfaPct'; 'MFA policy coverage' = 'CaMfaCoveragePct'; 'Device compliance' = 'DeviceCompliancePct'
            'Windows 11' = 'Win11Pct'; 'Users' = 'Members'; 'Licence waste' = 'LicenceWaste'; 'Potential savings' = 'MonthlyWaste'; 'Global Admins' = 'GlobalAdmins'
            'Health checks' = 'PriorityFindings'; 'Risky users' = 'RiskyUsers'; 'Open security alerts' = 'OpenAlerts'; 'App credentials' = 'AppCredExpiring'
            'SAML certificates' = 'SamlAttention'; 'Stale devices' = $null
        }
        $lowerBetter = @('LicenceWaste', 'MonthlyWaste', 'GlobalAdmins', 'PriorityFindings', 'RiskyUsers', 'OpenAlerts', 'AppCredExpiring', 'SamlAttention', 'NonCompliant')
        function Add-TileTrend {
            param($Tile)
            if (-not $Tile) { return }
            $mk = $tileMetric["$($Tile.Title)"]
            $spark = @(); $delta = $null; $good = $null
            if ($mk) {
                $vals = @($history | ForEach-Object { $v = $_.Metrics.$mk; if ($null -ne $v) { [double]$v } })
                $spark = @($vals | Select-Object -Last 20)
                if ($spark.Count -ge 2) {
                    $delta = [math]::Round($spark[-1] - $spark[-2], 1)
                    if ($delta -ne 0) { $good = if ($lowerBetter -contains $mk) { $delta -lt 0 } else { $delta -gt 0 } }
                }
            }
            $Tile | Add-Member -NotePropertyName Spark -NotePropertyValue $spark -Force
            $Tile | Add-Member -NotePropertyName Delta -NotePropertyValue $delta -Force
            $Tile | Add-Member -NotePropertyName DeltaGood -NotePropertyValue $good -Force
        }
        foreach ($tileVar in @($tFindings, $tUsers, $tLic, $tWaste, $tSavings, $tScore, $tMfa, $tCoverage, $tCa, $tGa, $tRisky, $tAlerts, $tDev, $tStale, $tWin, $tCred, $tSaml, $tHealth, $tMsg, $tSync, $tGroups, $tStorage)) {
            Add-TileTrend $tileVar
        }
        $tChanges = New-Tile 'Changes since last refresh' $changeRows.Count $(if ($prevTaken) { "compared with $(Format-Date $prevTaken)" } else { 'first snapshot saved - changes appear next time' }) $(if (@($changeRows | Where-Object { $_.Impact -eq 'Worse' }).Count) { 'warn' } else { 'info' }) 'Changes'
        $tWorse = New-Tile 'Got worse' (@($changeRows | Where-Object { $_.Impact -in 'Worse', 'Review' }).Count) 'metrics or items to review' $(if (@($changeRows | Where-Object { $_.Impact -in 'Worse', 'Review' }).Count) { 'bad' } else { 'good' }) ''
        $tBetter = New-Tile 'Got better' (@($changeRows | Where-Object { $_.Impact -eq 'Better' }).Count) 'improvements since last time' 'good' ''
        $tSnapshots = New-Tile 'Snapshots kept' $historySeries.Count 'stored only on this PC' 'info' ''

        # ---- pages ---------------------------------------------------------------------------------
        $pages = @(
            [pscustomobject]@{ Name = 'Overview'; Subtitle = "$($org.displayName) - $defaultDomain"; Tiles = @($tFindings, $tUsers, $tLic, $tWaste, $tSavings, $tScore, $tMfa, $tCoverage, $tCa, $tGa, $tRisky, $tAlerts, $tDev, $tStale, $tWin, $tCred, $tSaml, $tHealth, $tMsg, $tSync, $tGroups, $tStorage); Sections = @(
                New-Section 'HealthChecks' 'Health checks' $findingRows 'Automated checks across the tenant, highest priority first.'
                New-Section 'DataGaps' 'Data gaps' $gapRows 'Areas that could not be read with this account, and why. Everything else on the dashboard is unaffected.'
            ) }
            [pscustomobject]@{ Name = 'Users'; Subtitle = 'Every user account in Entra ID'; Tiles = @(
                (New-Tile 'Members' $members.Count "$(@($members | Where-Object { $_.Source -eq 'AD sync' }).Count) synced from AD" 'info' '')
                (New-Tile 'Guests' $guests.Count "$($guestsInactive.Count) inactive $($cfg.InactiveDays)d+" $(if ($guestsInactive.Count) { 'warn' } else { 'info' }) '')
                (New-Tile 'Pending invitations' $guestsPendingOld.Count 'guests not accepted after 30+ days' $(if ($guestsPendingOld.Count) { 'warn' } else { 'good' }) '')
                (New-Tile 'Disabled' $disabled.Count "$($licensedDisabled.Count) still licensed" $(if ($licensedDisabled.Count) { 'warn' } else { 'info' }) '')
                (New-Tile "Inactive $($cfg.InactiveDays)d+ (licensed)" $(if ($signInKnown) { $licensedInactive.Count } else { 'n/a' }) $(if ($signInKnown) { 'enabled, licensed, no recent sign-in' } else { 'sign-in data unavailable' }) $(if (-not $signInKnown) { 'na' } elseif ($licensedInactive.Count) { 'warn' } else { 'good' }) '')
            ); Sections = @(
                New-Section 'Users' 'Users' $userRows 'Last sign-in uses the most recent interactive, non-interactive or successful sign-in.' @('Users')
                New-Section 'Guests' 'Guests' $guestRows 'External users invited into the tenant.' @('Users')
                New-Section 'GuestDomains' 'Guests by organisation' $guestDomainRows 'Which external organisations your guests come from.' @('Users')
            ) }
            [pscustomobject]@{ Name = 'Licences'; Subtitle = 'Subscriptions, assignment, waste and cost'; Tiles = @($tSavings, $tLic, $tWaste,
                (New-Tile 'Paid SKUs' $paidSkus.Count "$(@($licenceRows).Count) SKUs in total" 'info' '')
            ); Sections = @(
                New-Section 'Licences' 'Subscriptions' $licenceRows '"On disabled users" and "Inactive assigned" show licences that could probably be reclaimed. Prices come from Settings > Licence prices.' @('Licences')
            ) }
            [pscustomobject]@{ Name = 'Security'; Subtitle = 'Secure Score, alerts and risky users'; Tiles = @($tScore, $tAlerts, $tRisky); Sections = @(
                New-Section 'SecureScoreControls' 'Secure Score - improvement actions' $controlRows 'Actions not yet at full marks, sorted by points still available.' @('Secure Score', 'Secure Score controls')
                New-Section 'SecureScoreCompare' 'Secure Score - comparison' $ssAvgRows '' @('Secure Score')
                New-Section 'Alerts' 'Open security alerts (Defender XDR)' $alertRows '' @('Security alerts')
                New-Section 'RiskyUsers' 'Risky users (Entra ID Protection)' $riskyRows '' @('Risky users')
            ) }
            [pscustomobject]@{ Name = 'Identity'; Subtitle = 'MFA, Conditional Access, privileged and emergency access'; Tiles = @($tMfa, $tCoverage, $tCa, $tGa,
                (New-Tile 'Passwordless capable' $(if ($null -ne $passwordlessPct) { "$passwordlessPct%" } else { 'n/a' }) 'of members can sign in without a password' $(if ($null -eq $passwordlessPct) { 'na' } else { 'info' }) '')
                (New-Tile 'Break-glass accounts' $bgRows.Count $(if ($bgRows.Count) { "$(@($bgRows | Where-Object { $_.Status -eq 'OK' }).Count) configured correctly" } else { 'none identified' }) $(if (-not $bgRows.Count) { 'warn' } elseif (@($bgRows | Where-Object { $_.Status -ne 'OK' }).Count) { 'bad' } else { 'good' }) '')
                (New-Tile 'Privileged role holders' (@($roleRows | Where-Object { $_.Privileged } | Select-Object -ExpandProperty Principal -Unique).Count) "$(@($roleRows | Where-Object { $_.Assignment -ne 'Active' }).Count) PIM-eligible assignments" 'info' '')
                (New-Tile 'Security defaults' $(if ($null -eq $secDefaults) { 'n/a' } elseif ($secDefaults) { 'On' } else { 'Off' }) $(if ($secDefaults) { 'Conditional Access can''t be used alongside' } else { 'expected when Conditional Access is used' }) 'info' '')
            ); Sections = @(
                New-Section 'MfaUsers' 'MFA registration' $mfaRows 'From the authentication methods registration report.' @('MFA registration')
                New-Section 'MfaMethods' 'Registered methods (members)' $methodRows '' @('MFA registration')
                New-Section 'CaCoverage' 'MFA coverage gaps' $coverageRows 'Enabled members not covered by an enabled Conditional Access policy that requires MFA for all (or Office 365) apps.' @('Conditional Access', 'CA group members')
                New-Section 'CaPolicies' 'Conditional Access policies' $caRows '' @('Conditional Access')
                New-Section 'BreakGlass' 'Break-glass accounts' $bgRows 'Emergency access accounts should be enabled Global Admins, excluded from every Conditional Access policy, and rarely used. Set their UPNs in Settings for an exact check.' @('Users')
                New-Section 'AuthMethods' 'Authentication methods policy' $authMethodRows '' @('Auth methods policy')
                New-Section 'AuthPolicy' 'Authentication settings' $authPolicyRows '' @('Auth methods policy')
                New-Section 'PrivilegedRoles' 'Directory role assignments' $roleRows 'Active assignments plus PIM-eligible ones. Role-assignable groups are listed as the group, not its members.' @('Role assignments', 'PIM eligible roles')
            ) }
            [pscustomobject]@{ Name = 'Devices'; Subtitle = 'Intune-managed devices'; Tiles = @($tDev, $tStale, $tWin,
                (New-Tile 'Not encrypted (Windows)' $winUnencrypted.Count '' $(if ($winUnencrypted.Count) { 'warn' } else { 'good' }) '')
                (New-Tile 'Personal devices' (@($deviceRows | Where-Object { $_.Ownership -eq 'Personal' }).Count) 'BYOD enrolments' 'info' '')
                (New-Tile 'Defender coverage' $(if ($null -ne $mdeCoveragePct) { "$mdeCoveragePct%" } else { 'n/a' }) $(if ($null -ne $mdeCoveragePct) { "$($notInMde.Count) active Windows devices not onboarded" } else { $(if (Has 'Defender devices') { 'no Defender for Endpoint data in advanced hunting' } else { 'needs Defender + ThreatHunting.Read.All' }) }) $(if ($null -eq $mdeCoveragePct) { 'na' } else { Get-State $mdeCoveragePct 98 90 }) '')
                (New-Tile 'Autopilot devices' $(if (Has 'Autopilot devices') { $autopilotRows.Count } else { 'n/a' }) "$($autopilotNoProfile.Count) without a profile" $(if (-not (Has 'Autopilot devices')) { 'na' } elseif ($autopilotNoProfile.Count) { 'warn' } else { 'info' }) '')
                (New-Tile 'App install failures' $(if (Has 'App install status') { ($appsFailing | Measure-Object Failed -Sum).Sum } else { 'n/a' }) "across $($appsFailing.Count) apps" $(if (-not (Has 'App install status')) { 'na' } elseif ($appsFailing.Count) { 'warn' } else { 'good' }) '')
            ); Sections = @(
                New-Section 'DeviceOs' 'By operating system' $osRows '' @('Intune devices')
                New-Section 'WindowsReleases' 'Windows releases' $winRows '' @('Intune devices')
                New-Section 'Devices' 'Devices' $deviceRows '' @('Intune devices')
                New-Section 'CompliancePolicies' 'Compliance policies' $policyRows '' @('Compliance policies')
                New-Section 'Defender' 'Defender for Endpoint' $mdeRows 'Devices reporting to Microsoft Defender for Endpoint in the last 30 days (advanced hunting).' @('Defender devices')
                New-Section 'NotInDefender' 'Not onboarded to Defender' $notInMde 'Active Intune Windows devices that Defender for Endpoint does not report as onboarded (matched by Entra device ID, then name).' @('Defender devices', 'Intune devices')
                New-Section 'AppInstalls' 'App install status' $appInstallRows 'Assigned Intune apps, sorted by failed installs.' @('App install status')
                New-Section 'UpdateRings' 'Windows update rings' $ringRows '' @('Device configurations')
                New-Section 'Autopilot' 'Autopilot devices' $autopilotRows '' @('Autopilot devices')
            ) }
            [pscustomobject]@{ Name = 'Groups & Teams'; Subtitle = 'Microsoft 365 groups, Teams, security and distribution groups'; Tiles = @($tGroups,
                (New-Tile 'Teams' $teams.Count "$(@($teams | Where-Object { $_.Visibility -eq 'Public' }).Count) public" 'info' '')
                (New-Tile 'Ownerless M365 groups' $(if ($ownersKnown) { $ownerlessM365.Count } else { 'n/a' }) 'including Teams' $(if (-not $ownersKnown) { 'na' } elseif ($ownerlessM365.Count) { 'warn' } else { 'good' }) '')
            ); Sections = @(
                New-Section 'GroupSummary' 'Summary' $groupSummary '' @('Groups')
                New-Section 'Groups' 'Groups' $groupRows '' @('Groups')
            ) }
            [pscustomobject]@{ Name = 'Apps & SSO'; Subtitle = 'App registrations, enterprise apps, permissions and certificates'; Tiles = @($tCred, $tSaml,
                (New-Tile 'High-risk app permissions' $consentHigh.Count 'third-party apps with powerful access' $(if ($consentHigh.Count) { 'bad' } else { 'good' }) '')
                (New-Tile 'Stale app registrations' $(if ($appSignInKnown) { $appsStale.Count } else { 'n/a' }) 'no sign-in for 90+ days' $(if (-not $appSignInKnown) { 'na' } elseif ($appsStale.Count) { 'warn' } else { 'good' }) '')
                (New-Tile 'App registrations' (@(Rows 'App registrations').Count) '' 'info' '')
                (New-Tile 'Enterprise apps' $enterpriseApps.Count "$($samlRows.Count) using SAML" 'info' '')
            ); Sections = @(
                New-Section 'SamlCertificates' 'SAML signing certificates' $samlRows 'Active token-signing certificate per SAML enterprise app.' @('Enterprise apps')
                New-Section 'AppCredentials' 'App registration secrets and certificates' $credRows '' @('App registrations')
                New-Section 'Consents' 'App permissions and consents' $consentRows 'Third-party apps with delegated (user or admin consent) or application permissions. Microsoft first-party apps are hidden.' @('OAuth grants', 'Graph app permissions')
                New-Section 'AppRegistrations' 'App registrations' $appRegRows 'Ownership and last sign-in for each app registration.' @('App registrations', 'App sign-in activity')
                New-Section 'SsoModes' 'Enterprise apps by SSO mode' $ssoModeRows '' @('Enterprise apps')
            ) }
            [pscustomobject]@{ Name = 'Service Health'; Subtitle = 'Microsoft 365 service status and Message centre'; Tiles = @($tHealth, $tMsg,
                (New-Tile 'Services degraded' (@($healthRows | Where-Object { -not $_.Healthy }).Count) "of $($healthRows.Count) services" $(if (@($healthRows | Where-Object { -not $_.Healthy }).Count) { 'warn' } else { 'good' }) '')
            ); Sections = @(
                New-Section 'ServiceIssues' 'Open incidents and advisories' $issueRows '' @('Service issues')
                New-Section 'ServiceHealth' 'Service status' $healthRows '' @('Service health')
                New-Section 'MessageCentre' 'Message centre' $msgRows '' @('Message centre')
            ) }
            [pscustomobject]@{ Name = 'Usage & Storage'; Subtitle = 'Activity and storage from Microsoft 365 usage reports'; Tiles = @($tStorage,
                (New-Tile 'OneDrive storage' ("{0:N0} GB" -f $odTotal) "$($odRows.Count) accounts" 'info' '')
                (New-Tile 'Mailbox storage' ("{0:N0} GB" -f $mbxTotal) "$($mbxRows.Count) mailboxes, $($mbxNearQuota.Count) at 90%+ of quota" $(if ($mbxNearQuota.Count) { 'warn' } else { 'info' }) '')
            ); Sections = @(
                New-Section 'UsageServices' 'Active users by service (last 30 days)' $usageRows '' @('Usage - services')
                New-Section 'Mailboxes' 'Mailboxes' $mbxRows '' @('Usage - mailboxes')
                New-Section 'OneDrive' 'OneDrive accounts' $odRows '' @('Usage - OneDrive')
                New-Section 'SharePoint' 'SharePoint sites' $spRows '' @('Usage - SharePoint')
            ) }
            [pscustomobject]@{ Name = 'Collaboration'; Subtitle = 'Exchange Online, SharePoint, OneDrive and Teams'; Tiles = @(
                (New-Tile 'External sharing' $(if ($spo) { if ($anyoneLinks) { 'Anyone' } elseif ("$($spo.sharingCapability)" -eq 'disabled') { 'Internal' } else { 'Guests' } } else { 'n/a' }) $(if ($spo) { $SharingNames["$($spo.sharingCapability)"] } else { 'needs SharePointTenantSettings.Read.All' }) $(if (-not $spo) { 'na' } elseif ($anyoneLinks) { 'warn' } else { 'good' }) '')
                (New-Tile 'Licensed shared mailboxes' $sharedLicensedRows.Count "$($sharedReclaimable.Count) probably don't need one" $(if ($sharedReclaimable.Count) { 'warn' } else { 'good' }) '')
                (New-Tile 'Mailboxes near quota' $mbxNoArchive.Count '80%+ full with no archive' $(if ($mbxNoArchive.Count) { 'warn' } else { 'good' }) '')
                (New-Tile 'Public Teams' $publicTeams.Count "of $($teams.Count) Teams" 'info' '')
                (New-Tile 'Ownerless Teams' $(if ($ownersKnown) { $ownerlessTeams.Count } else { 'n/a' }) '' $(if (-not $ownersKnown) { 'na' } elseif ($ownerlessTeams.Count) { 'warn' } else { 'good' }) '')
            ); Sections = @(
                New-Section 'SharingSettings' 'SharePoint and OneDrive sharing' $spoRows '' @('SharePoint settings')
                New-Section 'SharedLicensed' 'Licensed shared mailboxes' $sharedLicensedRows 'Shared mailboxes with a licence assigned. Most do not need one.' @('Usage - mailboxes', 'Users')
                New-Section 'MailboxNoArchive' 'Mailboxes near quota without an archive' $mbxNoArchive '' @('Usage - mailboxes')
                New-Section 'TeamsList' 'Teams' $teamRows '' @('Groups')
            ) }
            [pscustomobject]@{ Name = 'Changes'; Subtitle = 'What changed since the last refresh, and trends over time'; Tiles = @($tChanges, $tWorse, $tBetter, $tSnapshots); Sections = @(
                New-Section 'Changes' 'Changes since last refresh' $changeRows $(if ($prevTaken) { "Compared with the snapshot from $(Format-Date $prevTaken)." } else { 'This is the first snapshot for this tenant. Refresh again later to see changes.' })
            ) }
            [pscustomobject]@{ Name = 'Tenant'; Subtitle = 'Organisation, domains and directory sync'; Tiles = @($tSync); Sections = @(
                New-Section 'TenantInfo' 'Organisation' $tenantRows '' @('Organisation')
                New-Section 'Domains' 'Domains' $domainRows '' @('Domains')
            ) }
        )


        # ---- v1.1: add the new sections and tiles to their pages ---------------------------------------
        function Add-ToPage {
            param([string]$Name, $Tiles = @(), $Sections = @())
            $pg = $pages | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
            if (-not $pg) { return }
            $pg.Tiles = @(@($pg.Tiles) + @($Tiles | Where-Object { $_ }))
            $pg.Sections = @(@($pg.Sections) + @($Sections | Where-Object { $_ }))
        }
        function PctTile { param($Title, $Pct, $Sub, $Good, $Warn) if ($null -eq $Pct) { New-NaTile $Title } else { New-Tile $Title "$Pct%" $Sub (Get-State $Pct $Good $Warn) '' } }
        Add-ToPage 'Security' -Tiles @(
            $(if ($null -ne $v11.SignInTotal) { New-Tile 'Sign-ins (7 days)' ('{0:N0}' -f $v11.SignInTotal) "$($v11.SignInFailedPct)% failed, $($v11.SignInCountries.Count) countries" $(if ($v11.SignInFailedPct -gt 10) { 'warn' } else { 'info' }) '' } else { New-NaTile 'Sign-ins (7 days)' })
            (New-Tile 'Legacy auth users' $(if (Has 'Sign-in logs') { $v11.LegacySignIns.Count } else { 'n/a' }) 'IMAP, POP, SMTP, EAS in the last 7 days' $(if (-not (Has 'Sign-in logs')) { 'na' } elseif (@($v11.LegacySignIns | Where-Object { $_.Succeeded }).Count) { 'bad' } elseif ($v11.LegacySignIns.Count) { 'warn' } else { 'good' }) '')
        ) -Sections @(
            New-Section 'SignInHeatmap' 'Sign-ins by hour and day (last 7 days, local time)' $v11.SignInHeatmap 'Each cell is the number of sign-ins in that hour. Activity at odd hours can point to automation, other time zones or compromise.' @('Sign-in logs')
            New-Section 'SignInCountries' 'Sign-ins by country (last 7 days)' $v11.SignInCountries '' @('Sign-in logs')
            New-Section 'LegacySignIns' 'Legacy authentication sign-ins (last 7 days)' $v11.LegacySignIns 'Protocols that cannot do MFA. Successful ones are the priority.' @('Sign-in logs')
        )
        Add-ToPage 'Identity' -Tiles @(
            (PctTile 'Phishing-resistant MFA' $v11.PhishPct 'of members have a passkey, FIDO2 key or Windows Hello' 60 25)
            (New-Tile 'Admin hygiene issues' (@($v11.AdminHygiene | Where-Object { -not $_._Ok }).Count) "of $($v11.AdminHygiene.Count) privileged users" $(if (@($v11.AdminHygiene | Where-Object { -not $_._Ok }).Count) { 'warn' } else { 'good' }) '')
            (New-Tile 'PIM activations (30d)' $(if (Has 'PIM activations') { $v11.PimActivations.Count } else { 'n/a' }) "$($v11.PimSummary.Count) user/role pairs" $(if (Has 'PIM activations') { 'info' } else { 'na' }) '')
        ) -Sections @(
            New-Section 'PhishResistant' 'Phishing-resistant MFA rollout by department' $v11.PhishResistant 'Members with a FIDO2 key, passkey, certificate or Windows Hello for Business registered.' @('MFA registration')
            New-Section 'PhishAdmins' 'Admins without phishing-resistant MFA' $v11.PhishAdmins '' @('MFA registration')
            New-Section 'AdminHygiene' 'Admin account hygiene' $v11.AdminHygiene 'Privileged accounts should be separate, unlicensed and cloud-only.' @('Role assignments', 'Users')
            New-Section 'PimSummary' 'PIM activations by user and role (30 days)' $v11.PimSummary '' @('PIM activations')
            New-Section 'PimActivations' 'PIM activation log (30 days)' $v11.PimActivations '' @('PIM activations')
        )
        Add-ToPage 'Users' -Sections @(
            New-Section 'GuestInviters' 'Who invites guests (last 30 days)' $v11.GuestInviters '' @('Guest invitations')
            New-Section 'GuestInvites' 'Guest invitations (last 30 days)' $v11.GuestInvites '' @('Guest invitations')
        )
        Add-ToPage 'Apps & SSO' -Sections @(
            New-Section 'ConsentSettings' 'App consent and user settings' $v11.ConsentSettings '' @('Authorization policy', 'Admin consent policy')
            New-Section 'ConsentRequests' 'Pending admin consent requests' $v11.ConsentRequests '' @('Consent requests')
        )
        Add-ToPage 'Devices' -Tiles @(
            (PctTile 'On latest patch' $v11.UpdatePct 'active Windows devices on the newest build for their release' 85 65)
            (PctTile 'BitLocker keys escrowed' $v11.BitLockerPct 'encrypted Windows devices with a key in Entra ID' 99 90)
            $(if ($v11.TeamsRooms.Count) { New-Tile 'Teams Rooms' $v11.TeamsRooms.Count "$(@($v11.TeamsRooms | Where-Object { $_.Health -ne 'Healthy' }).Count) need attention" $(if (@($v11.TeamsRooms | Where-Object { $_.Health -ne 'Healthy' }).Count) { 'warn' } else { 'good' }) '' })
        ) -Sections @(
            New-Section 'UpdateCompliance' 'Windows patch level by release' $v11.UpdateCompliance 'Latest build is the newest cumulative update seen in your estate for that release.' @('Intune devices')
            New-Section 'FeatureProfiles' 'Feature update profiles (Windows Autopatch / Intune)' $v11.FeatureProfiles '' @('Feature update profiles')
            New-Section 'BitLockerMissing' 'BitLocker recovery keys not escrowed' $v11.BitLockerMissing '' @('BitLocker keys', 'Intune devices')
            New-Section 'TeamsRooms' 'Teams Rooms and Teams devices' $v11.TeamsRooms '' @('Teams Rooms')
        )
        Add-ToPage 'Collaboration' -Tiles @(
            (New-Tile 'External forwarding' $(if (Has 'Mail forwarding') { $v11.Forwarding.Count } else { 'n/a' }) 'inbox rules sending mail outside' $(if (-not (Has 'Mail forwarding')) { 'na' } elseif ($v11.Forwarding.Count) { 'bad' } else { 'good' }) '')
            (New-Tile 'Sensitivity labels' $(if (Has 'Sensitivity labels') { $v11.Labels.Count } else { 'n/a' }) "$($v11.DlpAlerts.Count) open DLP alerts" $(if (-not (Has 'Sensitivity labels')) { 'na' } elseif (-not $v11.Labels.Count) { 'warn' } else { 'info' }) '')
        ) -Sections @(
            New-Section 'Forwarding' 'Mail forwarded to external addresses' $v11.Forwarding 'Enabled inbox rules that forward or redirect to a domain you do not own.' @('Mail forwarding')
            New-Section 'Labels' 'Sensitivity labels (Purview)' $v11.Labels '' @('Sensitivity labels')
            New-Section 'DlpAlerts' 'Data loss prevention alerts' $v11.DlpAlerts '' @('Security alerts')
        )
        Add-ToPage 'Usage & Storage' -Tiles @(
            $(if ($v11.CopilotLicensed) { PctTile 'Copilot active (30d)' $v11.CopilotActivePct "of $($v11.CopilotLicensed) licensed users" 70 40 })
        ) -Sections @(
            New-Section 'CopilotDept' 'Microsoft 365 Copilot adoption by department' $v11.CopilotDept '' @('Copilot usage')
            New-Section 'CopilotInactive' 'Copilot licences not used in 30 days' $v11.CopilotInactive '' @('Copilot usage')
        )
        # ---- 2.0 sections -----------------------------------------------------------------------------
        Add-ToPage 'Devices' -Tiles @(
            $(if ($v2.Apple.Count) { $ab = @($v2.Apple | Where-Object { $_.Status -in 'Expired', 'Expiring' }).Count; New-Tile 'Apple tokens' $v2.Apple.Count "$ab expired or expiring" $(if (@($v2.Apple | Where-Object { $_.Status -eq 'Expired' -or ($_.Type -eq 'APNs certificate' -and $_.Status -eq 'Expiring') }).Count) { 'bad' } elseif ($ab) { 'warn' } else { 'good' }) '' })
        ) -Sections @(
            New-Section 'AppleTokens' 'Apple push certificate and tokens' $v2.Apple 'When the push certificate lapses Intune stops managing Apple devices; expired enrolment and VPP tokens stop enrolment and app installs.' @('Apple push certificate', 'Apple enrolment tokens', 'Apple VPP tokens')
        )
        Add-ToPage 'Licences' -Tiles @(
            $(if ($v2.Renewals.Count) { $rs = @($v2.Renewals | Where-Object { $null -ne $_.DaysLeft -and $_.DaysLeft -le 30 }).Count; New-Tile 'Renewals in 30 days' $rs "$(@($v2.Renewals | Where-Object { $_.Trial }).Count) trial(s), $(@($v2.Renewals | Where-Object { $_.Status -ne 'Enabled' }).Count) in grace or suspended" $(if (@($v2.Renewals | Where-Object { $_.Status -ne 'Enabled' }).Count) { 'bad' } elseif ($rs) { 'warn' } else { 'good' }) '' })
        ) -Sections @(
            New-Section 'Renewals' 'Renewal calendar' $v2.Renewals 'Next renewal or expiry date for each subscription. Microsoft does not expose the auto-renew setting through Graph, so check it in Billing > Your products.' @('Licence subscriptions')
        )
        Add-ToPage 'Identity' -Sections @(
            New-Section 'UnusedAdmins' 'Unused admin rights' $v2.UnusedAdmins 'Active roles held by people who have not signed in for 90 days, eligible roles not activated in 30 days, and standing access to top-tier roles. Break-glass accounts are excluded.' @('Role assignments', 'Users', 'PIM activations')
        )
        Add-ToPage 'Apps & SSO' -Sections @(
            New-Section 'DormantApps' 'Dormant powerful apps' $v2.DormantApps 'Third-party apps with high-risk application permissions, and app registrations with live credentials, that have not signed in for 90 days.' @('App sign-in activity', 'Graph app permissions')
        )
        Add-ToPage 'Collaboration' -Tiles @(
            $(if ($v2.EmailAuth.Count) { $eg = @($v2.EmailAuth | Where-Object { $_.Status -eq 'Good' }).Count; $eo = @($v2.EmailAuth | Where-Object { $_.Status -ne 'Microsoft domain' }).Count; New-Tile 'Email authentication' "$eg/$eo" 'domains with SPF, DKIM and enforced DMARC' $(if (@($v2.EmailAuth | Where-Object { $_.Status -eq 'Fail' }).Count) { 'bad' } elseif ($eg -lt $eo) { 'warn' } else { 'good' }) '' })
            $(if (Has 'Sharing links') { $an = @($v2.SharingLinks | Where-Object { $_.Scope -eq 'Anyone' }).Count; New-Tile 'Anyone links' $an "$(@($v2.SharingSites | Where-Object { $_.Risk -eq 'High' }).Count) sensitive site(s) exposed" $(if (@($v2.SharingSites | Where-Object { $_.Risk -eq 'High' }).Count) { 'bad' } elseif ($an) { 'warn' } else { 'good' }) '' })
        ) -Sections @(
            New-Section 'EmailAuth' 'Email authentication (SPF, DKIM and DMARC)' $v2.EmailAuth 'Looked up from this PC with your own DNS resolver. Nothing is sent to a third-party service.' @('Domains', 'Email DNS')
            New-Section 'OversharingSites' 'Oversharing by site' $v2.SharingSites 'Sites with Anyone or organisation-wide links. Sensitive means the site or file name suggests HR, finance, legal or client material.' @('Sharing links')
            New-Section 'SharingLinks' 'Anyone and organisation-wide links' $v2.SharingLinks 'Top-level files and folders in each library of the first 50 sites. Turn on the full scan in Settings to go deeper.' @('Sharing links')
        )
        Add-ToPage 'Usage & Storage' -Tiles @(
            $(if ($null -ne $v2.CopilotScore) { New-Tile 'Copilot readiness' "$($v2.CopilotScore)/100" "$(@($v2.Copilot | Where-Object { $_.Status -eq 'Blocker' }).Count) blocker(s)" $(if ($v2.CopilotScore -ge 80) { 'good' } elseif ($v2.CopilotScore -ge 55) { 'warn' } else { 'bad' }) '' })
        ) -Sections @(
            New-Section 'CopilotReadiness' 'Copilot readiness' $v2.Copilot 'Weighted score from oversharing, sharing settings, sensitivity labels, stale accounts, licence targeting and guest access.' @('Sharing links', 'SharePoint settings', 'Sensitivity labels')
        )

        # ---- 2.0 frameworks: Cyber Essentials, CISA SCuBA and Zero Trust, mapped onto AEV's findings ---------
        $fw = @{ CE = @(); Scuba = @(); Zt = @(); Summary = @() }
        try {
            $fText = @($findingRows | ForEach-Object { [pscustomobject]@{ Text = "$($_.Finding)"; Area = "$($_.Area)"; Severity = "$($_.Severity)" } })
            function Test-Fw { param([string]$Rx) @($fText | Where-Object { $_.Text -match $Rx }) }
            $ceReq = @(
                ,@('Firewalls', 'Management ports are not open to the internet', 'management port|RDP|SSH|NSG', 'Azure')
                ,@('Firewalls', 'Device firewall is on and managed', 'firewall', 'Devices')
                ,@('Secure configuration', 'Legacy authentication is blocked', 'legacy auth', 'Identity')
                ,@('Secure configuration', 'Disk encryption is on and keys are escrowed', 'BitLocker|not encrypted|unencrypted', 'Devices')
                ,@('Secure configuration', 'Devices are checked by compliance policies', 'non-compliant|compliance', 'Devices')
                ,@('Secure configuration', 'External sharing is controlled', 'Anyone|sharing', 'Collaboration')
                ,@('Secure configuration', 'Email domains cannot be spoofed', 'SPF|DMARC|DKIM', 'Collaboration')
                ,@('Security update management', 'Operating systems are supported', 'out of support|end of support|Windows 10|2012|2016', 'Devices')
                ,@('Security update management', 'Updates install within 14 days', 'patch|behind|update ring|paused', 'Devices')
                ,@('User access control', 'Every user is covered by MFA', 'MFA|multi-factor', 'Identity')
                ,@('User access control', 'Admin accounts are separate and protected', 'admin|Global Admin|privileged', 'Identity')
                ,@('User access control', 'Unused accounts are removed', 'inactive|never signed in|stale|unused', 'Users')
                ,@('User access control', 'Emergency access accounts are set up', 'Break-glass|break glass|emergency', 'Identity')
                ,@('Malware protection', 'Every device is protected by Defender', 'Defender|onboarded|sensor', 'Devices')
                ,@('Malware protection', 'Malicious apps cannot be granted access', 'consent|third-party app|high-risk permission', 'Apps')
            )
            $fw.CE = @($ceReq | ForEach-Object {
                    $hit = @(Test-Fw $_[2])
                    $azureOnly = ($_[3] -eq 'Azure' -and -not @($fText | Where-Object { $_.Area -in 'Azure', 'Servers' }).Count -and -not $hit.Count)
                    [pscustomobject]@{ Area = $_[0]; Requirement = $_[1]; Result = $(if ($azureOnly) { 'Not assessed' } elseif (@($hit | Where-Object { $_.Severity -in 'High', 'Medium' }).Count) { 'Fail' } elseif ($hit.Count) { 'Review' } else { 'Pass' }); Evidence = $(if ($azureOnly) { 'Connect Azure to check network security groups' } elseif ($hit.Count) { (($hit | Select-Object -First 3 | ForEach-Object { $_.Text }) -join '; ') } else { 'No related issues found by AEV' }) }
                })
            $scubaReq = @(
                ,@('MS.AAD.1.1', 'Legacy authentication is blocked', 'legacy auth')
                ,@('MS.AAD.2.1', 'Users detected as high risk are blocked', 'risky user|high risk')
                ,@('MS.AAD.3.1', 'Phishing-resistant MFA is enforced for all users', 'phishing-resistant|MFA')
                ,@('MS.AAD.3.6', 'Phishing-resistant MFA is required for highly privileged roles', 'Admins without phishing|admin.*MFA')
                ,@('MS.AAD.5.1', 'Only administrators can register applications', 'register app|app registration')
                ,@('MS.AAD.5.2', 'Only administrators can consent to applications', 'consent to any app|user consent')
                ,@('MS.AAD.7.1', 'Between two and eight Global Administrators', 'Global Admin')
                ,@('MS.AAD.7.3', 'Privileged users are cloud-only', 'synced from|on-premises admin|cloud-only')
                ,@('MS.AAD.7.4', 'Permanent active assignment only for emergency access', 'standing access|permanent')
                ,@('MS.AAD.8.1', 'Guest users have limited access', 'guest access|guest user')
                ,@('MS.EXO.1.1', 'Automatic forwarding to external domains is disabled', 'forward')
                ,@('MS.EXO.2.2', 'An SPF policy is published for each domain', 'SPF')
                ,@('MS.EXO.3.1', 'DKIM is enabled for all domains', 'DKIM')
                ,@('MS.EXO.4.1', 'A DMARC policy is published for every domain', 'DMARC')
                ,@('MS.SHAREPOINT.1.1', 'External sharing is limited', 'Anyone|external sharing')
                ,@('MS.DEFENDER.1.1', 'Standard and strict preset policies are enabled', 'preset')
            )
            $fw.Scuba = @($scubaReq | ForEach-Object {
                    $hit = @(Test-Fw $_[2]); $na = ($_[0] -eq 'MS.DEFENDER.1.1')
                    [pscustomobject]@{ Control = $_[0]; Requirement = $_[1]; Result = $(if ($na) { 'Not assessed' } elseif (@($hit | Where-Object { $_.Severity -in 'High', 'Medium' }).Count) { 'Fail' } elseif ($hit.Count) { 'Review' } else { 'Pass' }); Evidence = $(if ($na) { 'Needs Exchange Online PowerShell' } elseif ($hit.Count) { (($hit | Select-Object -First 2 | ForEach-Object { $_.Text }) -join '; ') } else { 'No related issues found by AEV' }) }
                })
            $ztMap = [ordered]@{ Identity = @('Identity', 'Users', 'Tenant'); Devices = @('Devices'); Data = @('Collaboration', 'Usage'); Apps = @('Apps'); Infrastructure = @('Azure', 'Servers'); 'Security operations' = @('Security') }
            $fw.Zt = @(foreach ($pk in $ztMap.Keys) {
                    $fs = @($fText | Where-Object { $ztMap[$pk] -contains $_.Area })
                    $hi = @($fs | Where-Object { $_.Severity -eq 'High' }).Count; $md = @($fs | Where-Object { $_.Severity -eq 'Medium' }).Count; $lo = @($fs | Where-Object { $_.Severity -eq 'Low' }).Count
                    [pscustomobject]@{ Pillar = $pk; High = $hi; Medium = $md; Low = $lo; Score = [math]::Max(0, 100 - 12 * $hi - 5 * $md - 2 * $lo) }
                })
            function FwScore { param($Rows) $a = @($Rows | Where-Object { $_.Result -in 'Pass', 'Fail', 'Review' }); if ($a.Count) { [int][math]::Round(100.0 * @($a | Where-Object { $_.Result -eq 'Pass' }).Count / $a.Count) } else { $null } }
            $fw.Summary = @(
                [pscustomobject]@{ Framework = 'CIS Microsoft 365 Foundations'; Controls = @($v11.Cis).Count; Pass = @($v11.Cis | Where-Object { $_.Result -eq 'Pass' }).Count; Fail = @($v11.Cis | Where-Object { $_.Result -eq 'Fail' }).Count; Review = @($v11.Cis | Where-Object { $_.Result -eq 'Review' }).Count; Score = (FwScore $v11.Cis) }
                [pscustomobject]@{ Framework = 'Cyber Essentials'; Controls = $fw.CE.Count; Pass = @($fw.CE | Where-Object { $_.Result -eq 'Pass' }).Count; Fail = @($fw.CE | Where-Object { $_.Result -eq 'Fail' }).Count; Review = @($fw.CE | Where-Object { $_.Result -eq 'Review' }).Count; Score = (FwScore $fw.CE) }
                [pscustomobject]@{ Framework = 'CISA SCuBA'; Controls = $fw.Scuba.Count; Pass = @($fw.Scuba | Where-Object { $_.Result -eq 'Pass' }).Count; Fail = @($fw.Scuba | Where-Object { $_.Result -eq 'Fail' }).Count; Review = @($fw.Scuba | Where-Object { $_.Result -eq 'Review' }).Count; Score = (FwScore $fw.Scuba) }
                [pscustomobject]@{ Framework = 'Microsoft Zero Trust'; Controls = $fw.Zt.Count; Pass = @($fw.Zt | Where-Object { $_.Score -ge 80 }).Count; Fail = @($fw.Zt | Where-Object { $_.Score -lt 60 }).Count; Review = @($fw.Zt | Where-Object { $_.Score -ge 60 -and $_.Score -lt 80 }).Count; Score = [int][math]::Round((@($fw.Zt | Measure-Object Score -Average).Average)) }
            )
        }
        catch { [void]$sync.Notes.Add("AEV could not build 'frameworks': $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))") }
        $cisFail = @($v11.Cis | Where-Object { $_.Result -eq 'Fail' }).Count
        $benchPage = [pscustomobject]@{ Name = 'Benchmarks'; Subtitle = 'CIS, Cyber Essentials, CISA SCuBA and Zero Trust - mapped from read-only checks'; Tiles = @(
                (PctTile 'CIS score' $v11.CisPct 'of assessed controls pass' 85 60)
                (New-Tile 'Failing controls' $cisFail "of $(@($v11.Cis | Where-Object { $_.Result -in 'Pass','Fail','Review' }).Count) assessed" $(if ($cisFail) { 'bad' } else { 'good' }) '')
                (New-Tile 'Needs review' (@($v11.Cis | Where-Object { $_.Result -eq 'Review' }).Count) 'judgement calls' 'info' '')
                (New-Tile 'Not assessed' (@($v11.Cis | Where-Object { $_.Result -eq 'Not assessed' }).Count) 'data not available' 'na' '')
            ); Sections = @(
                New-Section 'Cis' 'CIS controls' $v11.Cis 'Based on CIS Microsoft 365 Foundations Benchmark v4. AEV only reads data, so controls that need Exchange or Teams PowerShell are shown as Not assessed. Use this as a guide, not an audit.'
                New-Section 'Frameworks' 'Frameworks at a glance' $fw.Summary 'How the tenant measures up against each framework AEV maps its checks to.'
                New-Section 'CyberEssentials' 'Cyber Essentials' $fw.CE 'AEV checks mapped to the five Cyber Essentials control areas. Use it as evidence for your self-assessment, not as a certificate.'
                New-Section 'Scuba' 'CISA SCuBA baseline' $fw.Scuba 'Aligned to the CISA SCuBA Microsoft 365 baselines, using CISA control IDs. Check the current baseline version before relying on it.'
                New-Section 'ZeroTrust' 'Zero Trust pillars' $fw.Zt 'Findings grouped by Microsoft Zero Trust pillar.'
                New-Section 'Plugins' 'Custom checks' $v11.Plugins 'Your own checks from the plug-ins folder (Settings > Custom checks).'
            ) }
        $ci = [array]::IndexOf(@($pages | ForEach-Object { $_.Name }), 'Changes')
        if ($ci -gt 0) { $pages = @($pages | Select-Object -First $ci) + $benchPage + @($pages | Select-Object -Skip $ci) } else { $pages = @($pages) + $benchPage }

        $sync.Model = [pscustomobject]@{
            TenantName = "$($org.displayName)"
            TenantId   = "$($org.id)"
            Domain     = "$defaultDomain"
            Account    = $cfg.Account
            Collected  = (Get-Date)
            Pages      = $pages
            FirstName  = $firstName
            Currency   = $cur
            Health     = [pscustomobject]@{ Score = $healthScore; High = $high; Medium = $med; Low = $lowCount }
            Charts     = [pscustomobject]@{ SecureScore = $chartSecureScore; DeviceOs = $chartDeviceOs; Licences = $chartLicences; FindingsByArea = $chartFindingsByArea }
            History    = $historySeries
            PreviousSnapshot = $prevTaken
            Changes    = $changeRows
            IsDemo     = [bool]$cfg.Demo
            CaEval     = $v11.CaEval
            Metrics    = [pscustomobject]$metrics
            Cis        = $v11.Cis
        }
        $sync.Step = $sync.Total
    }
    catch {
        $line = if ($_.InvocationInfo) { "Line $($_.InvocationInfo.ScriptLineNumber): $("$($_.InvocationInfo.Line)".Trim())" } else { '' }
        $sync.Fatal = "$($_.Exception.Message)`n$line`n$($_.ScriptStackTrace)"
    }
    finally {
        $sync.Done = $true
    }
}

# ---------------------------------------------------------------------------------------------
# Shared helpers (used by the app and by headless -Report mode)
# ---------------------------------------------------------------------------------------------
# ---------------------------------------------------------------------------------------------
# Licence prices (%APPDATA%\AEV\prices.json) and local history (%LOCALAPPDATA%\AEV\history)
# ---------------------------------------------------------------------------------------------
$PricesPath = Join-Path $SettingsDir 'prices.json'
$HistoryDir = Join-Path $env:LOCALAPPDATA 'AEV\history'
$DefaultPrices = [ordered]@{
    SPE_E5 = 57; SPE_E3 = 36; SPE_F1 = 8; ENTERPRISEPREMIUM = 38; ENTERPRISEPACK = 23; STANDARDPACK = 10
    SPB = 22; O365_BUSINESS_PREMIUM = 12.5; O365_BUSINESS_ESSENTIALS = 6
    EMS = 10.6; EMSPREMIUM = 16.4; AAD_PREMIUM = 6; AAD_PREMIUM_P2 = 9; INTUNE_A = 8
    IDENTITY_THREAT_PROTECTION = 12; INFORMATION_PROTECTION_COMPLIANCE = 12; ATP_ENTERPRISE = 2; THREAT_INTELLIGENCE = 5
    EXCHANGESTANDARD = 4; EXCHANGEENTERPRISE = 8; POWER_BI_PRO = 14; PBI_PREMIUM_PER_USER = 24
    PROJECTPREMIUM = 55; PROJECTPROFESSIONAL = 30; PROJECT_P1 = 10; VISIOCLIENT = 15; VISIOONLINE_PLAN1 = 5
    Microsoft_365_Copilot = 30; Microsoft_Teams_Premium = 10; MCOEV = 10
}
function Initialize-PricesFile {
    if (Test-Path $PricesPath) { return }
    try {
        if (-not (Test-Path $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
        [ordered]@{
            _readme = 'Monthly price per licence, keyed by SKU part number (see the Licences page). Approximate US list prices to start with - edit to match your agreement. The currency symbol is set in AEV Settings.'
            Prices  = $DefaultPrices
        } | ConvertTo-Json -Depth 4 | Set-Content -Path $PricesPath -Encoding UTF8
    } catch { }
}
function Get-AevPrices {
    Initialize-PricesFile
    $h = @{}
    try {
        $j = Get-Content -Path $PricesPath -Raw | ConvertFrom-Json
        foreach ($prop in $j.Prices.PSObject.Properties) { $n = 0.0; if ([double]::TryParse("$($prop.Value)", [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { $h[$prop.Name] = $n } }
    }
    catch { foreach ($k in $DefaultPrices.Keys) { $h[$k] = [double]$DefaultPrices[$k] } }
    $h
}

function Get-GraphToken {
    $resp = Invoke-MgGraphRequest -Method GET -Uri 'https://graph.microsoft.com/v1.0/organization?$select=id' -OutputType HttpResponseMessage
    $token = $resp.RequestMessage.Headers.Authorization.Parameter
    if (-not $token) { throw 'Could not get an access token from the Microsoft Graph session.' }
    $token
}


function ConvertTo-HtmlText { param($Text) [System.Net.WebUtility]::HtmlEncode([string]$Text) }

function Get-ModelSectionRows {
    param($Model, [string]$Key)
    foreach ($p in $Model.Pages) { foreach ($s in $p.Sections) { if ($s.Key -eq $Key) { return , @($s.Rows) } } }
    , @()
}

function ConvertTo-AevReportHtml {
    param($Model)
    $m = $Model
    $overview = $m.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    $colour = @{ good = '#0F7B0F'; warn = '#C27C00'; bad = '#C42B1C'; info = '#0067C0'; na = '#9E9E9E' }

    $tilesHtml = foreach ($t in $overview.Tiles) {
        '<div class="tile"><div class="dot" style="background:{0}"></div><div class="tt">{1}</div><div class="tv">{2}</div><div class="ts">{3}</div></div>' -f $colour[[string]$t.State], (ConvertTo-HtmlText $t.Title), (ConvertTo-HtmlText $t.Value), (ConvertTo-HtmlText $t.Sub)
    }
    $parts = @(
        @{ Key = 'Changes'; Title = 'Changes since last refresh'; Filter = { $_.Impact -in 'Worse', 'Review', 'Better' }; Max = 40 }
        @{ Key = 'HealthChecks'; Title = 'Health checks'; Filter = { $true }; Max = 200 }
        @{ Key = 'CaCoverage'; Title = 'MFA coverage gaps'; Filter = { $true }; Max = 100 }
        @{ Key = 'Consents'; Title = 'High-risk app permissions'; Filter = { $_.Risk -eq 'High' }; Max = 50 }
        @{ Key = 'BreakGlass'; Title = 'Break-glass accounts'; Filter = { $true }; Max = 10 }
        @{ Key = 'Licences'; Title = 'Paid licences'; Filter = { $_._Paid }; Max = 100 }
        @{ Key = 'ServiceIssues'; Title = 'Open service incidents and advisories'; Filter = { $true }; Max = 50 }
        @{ Key = 'SecureScoreControls'; Title = 'Top Secure Score improvement actions'; Filter = { $true }; Max = 15 }
        @{ Key = 'PrivilegedRoles'; Title = 'Global Administrators'; Filter = { $_.Role -eq 'Global Administrator' }; Max = 50 }
        @{ Key = 'CaPolicies'; Title = 'Conditional Access policies'; Filter = { $true }; Max = 200 }
        @{ Key = 'SamlCertificates'; Title = 'SAML certificates needing attention'; Filter = { $_.Status -in 'Expired', 'Expiring' }; Max = 50 }
        @{ Key = 'AppCredentials'; Title = 'App credentials needing attention'; Filter = { $_.Status -in 'Expired', 'Expiring' -and $_.DaysLeft -ge -90 }; Max = 50 }
        @{ Key = 'ArcServers'; Title = 'Servers needing attention'; Filter = { $_.Status -ne 'Connected' -or $_.Critical -gt 0 -or $_.Support -like 'Out of support*' -or ($_.Support -eq 'Ends 12 Jan 2027' -and $_.ESU -ne 'Enabled') }; Max = 100 }
        @{ Key = 'DeviceOs'; Title = 'Devices by operating system'; Filter = { $true }; Max = 50 }
        @{ Key = 'WindowsReleases'; Title = 'Windows releases'; Filter = { $true }; Max = 50 }
        @{ Key = 'UsageServices'; Title = 'Active users by service (30 days)'; Filter = { $true }; Max = 20 }
        @{ Key = 'DataGaps'; Title = 'Data gaps'; Filter = { $true }; Max = 50 }
    )
    $sectionsHtml = foreach ($part in $parts) {
        $all = Get-ModelSectionRows $m $part.Key
        $rows = @($all | Where-Object $part.Filter | Select-Object -First $part.Max)
        if ($part.Key -eq 'DataGaps' -and -not $rows.Count) { continue }
        $body = if ($rows.Count) { ($rows | Select-Object -Property * -ExcludeProperty '_*' | ConvertTo-Html -Fragment) -join "`n" } else { '<p class="none">None.</p>' }
        "<section><h2>$(ConvertTo-HtmlText $part.Title)</h2>`n$body</section>"
    }
    $logo = '<svg width="40" height="40" viewBox="0 0 64 64"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#0A5BD3"/><stop offset="1" stop-color="#13B5C9"/></linearGradient></defs><rect width="64" height="64" rx="14" fill="url(#g)"/><path d="M32 13 49 22.5 32 32 15 22.5Z" fill="#fff"/><path d="M15 24.5 31 33.5V51L15 42Z" fill="#fff" fill-opacity=".8"/><path d="M49 24.5V42L33 51V33.5Z" fill="#fff" fill-opacity=".56"/></svg>'

    $html = @"
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>AEV report - $(ConvertTo-HtmlText $m.TenantName)</title>
<style>
:root{--bg:#F3F3F3;--card:#fff;--border:#E5E5E5;--text:#1B1B1B;--muted:#5C5C5C;--faint:#8A8A8A}
*{box-sizing:border-box}body{font-family:'Segoe UI Variable Text','Segoe UI',system-ui,sans-serif;background:var(--bg);color:var(--text);margin:0;padding:36px 44px;font-size:14px}
header{display:flex;gap:16px;align-items:center;margin-bottom:28px}h1{margin:0;font-size:26px;font-weight:600}.sub{color:var(--muted);margin-top:4px}
h2{font-size:16px;font-weight:600;margin:0 0 12px}
section{background:var(--card);border:1px solid var(--border);border-radius:8px;padding:18px 20px;margin-top:16px;overflow-x:auto}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:12px}
.tile{background:var(--card);border:1px solid var(--border);border-radius:8px;padding:14px 16px;position:relative}
.dot{position:absolute;top:16px;right:16px;width:8px;height:8px;border-radius:50%}
.tt{font-size:12.5px;color:var(--muted)}.tv{font-size:26px;font-weight:600;margin:6px 0 2px}.ts{font-size:12px;color:var(--faint)}
table{border-collapse:collapse;width:100%;font-size:12.5px}th{text-align:left;color:var(--muted);font-weight:600;padding:8px 10px;border-bottom:1px solid var(--border);white-space:nowrap}
td{padding:7px 10px;border-bottom:1px solid #F0F0F0;vertical-align:top}tr:last-child td{border-bottom:none}
.none{color:var(--faint);margin:0}.score{background:var(--card);border:1px solid var(--border);border-radius:12px;padding:10px 18px;text-align:center}.sv{font-size:30px;font-weight:600}.sl{font-size:12px;color:var(--muted)}footer{margin-top:28px;color:var(--faint);font-size:12px}
</style></head><body>
<header>$logo<div style="flex:1"><h1>Microsoft cloud estate report</h1><div class="sub">$(ConvertTo-HtmlText $m.TenantName) &middot; $(ConvertTo-HtmlText $m.Domain) &middot; $($m.Collected.ToString('d MMMM yyyy, HH:mm')) &middot; $(ConvertTo-HtmlText $m.Account)</div></div><div class="score"><div class="sv">$($m.Health.Score)</div><div class="sl">health score</div></div></header>
<div class="tiles">
$($tilesHtml -join "`n")
</div>
$($sectionsHtml -join "`n")
<footer>Generated by AEV - Azure Estate Viewer $AppVersion. Read-only snapshot; figures reflect the permissions of the account that ran it.</footer>
</body></html>
"@
    $html = $html -replace '<td>High</td>', '<td style="color:#C42B1C;font-weight:600">High</td>' -replace '<td>Medium</td>', '<td style="color:#9D5D00;font-weight:600">Medium</td>'

    $html
}


function Get-SafeFileName { param([string]$Text) (($Text -replace '[^\w\-]+', '-').Trim('-')) }

# ---------------------------------------------------------------------------------------------
# JSON and Markdown export
# The JSON is a stable, versioned format (aev-export, schemaVersion 1) for pipelines and IaC
# tooling: tenant and run details at the top, then every page and table AEV shows. Internal
# fields (names starting with _) are left out. -Format JsonRaw still writes the internal model.
# ---------------------------------------------------------------------------------------------
$AevExportSchemaVersion = 2
function ConvertTo-AevExportValue {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToString('o') }
    if ($Value -is [datetimeoffset]) { return $Value.ToString('o') }
    if ($Value -is [enum]) { return "$Value" }
    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [ValueType]) { return $Value }
    if ($Value -is [System.Collections.IDictionary]) { $o = [ordered]@{}; foreach ($k in @($Value.Keys)) { if ("$k" -notlike '_*') { $o["$k"] = ConvertTo-AevExportValue $Value[$k] } }; return $o }
    if ($Value -is [System.Collections.IEnumerable]) { return , @(foreach ($v in $Value) { ConvertTo-AevExportValue $v }) }
    $o = [ordered]@{}
    foreach ($pr in $Value.PSObject.Properties) { if ($pr.Name -notlike '_*') { $o[$pr.Name] = ConvertTo-AevExportValue $pr.Value } }
    $o
}
function ConvertTo-AevExportRow {
    param($Row)
    $o = [ordered]@{}
    foreach ($pr in $Row.PSObject.Properties) { if ($pr.Name -notlike '_*') { $o[$pr.Name] = ConvertTo-AevExportValue $pr.Value } }
    $o
}
function Get-AevFindingRows { param($Model) $r = Get-ModelSectionRows $Model 'HealthChecks'; $r }
function ConvertTo-AevExportObject {
    param($Model)
    $m = $Model
    $overview = $m.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    [ordered]@{
        schema        = 'aev-export'
        schemaVersion = $AevExportSchemaVersion
        aevVersion    = $AppVersion
        generated     = (Get-Date).ToUniversalTime().ToString('o')
        collected     = $(if ($m.Collected) { ([datetime]$m.Collected).ToUniversalTime().ToString('o') } else { $null })
        collectedBy   = "$($m.Account)"
        demo          = [bool]$m.IsDemo
        tenant        = [ordered]@{ name = "$($m.TenantName)"; id = "$($m.TenantId)"; domain = "$($m.Domain)" }
        health        = [ordered]@{ score = $m.Health.Score; high = $m.Health.High; medium = $m.Health.Medium; low = $m.Health.Low }
        overview      = @(foreach ($t in @($overview.Tiles | Where-Object { $_ })) { [ordered]@{ title = "$($t.Title)"; value = "$($t.Value)"; detail = "$($t.Sub)"; state = "$($t.State)" } })
        pages         = @(foreach ($pg in @($m.Pages)) {
                [ordered]@{
                    name     = "$($pg.Name)"
                    subtitle = "$($pg.Subtitle)"
                    tiles    = @(foreach ($t in @($pg.Tiles | Where-Object { $_ })) { [ordered]@{ title = "$($t.Title)"; value = "$($t.Value)"; detail = "$($t.Sub)"; state = "$($t.State)" } })
                    sections = @(foreach ($sec in @($pg.Sections | Where-Object { $_ })) {
                            $rows = @($sec.Rows | Where-Object { $null -ne $_ })
                            [ordered]@{
                                key         = "$($sec.Key)"
                                title       = "$($sec.Title)"
                                description = "$($sec.Description)"
                                error       = $(if ($sec.Error) { "$($sec.Error)" } else { $null })
                                rowCount    = $rows.Count
                                rows        = @(foreach ($r in $rows) { ConvertTo-AevExportRow $r })
                            }
                        })
                }
            })
        # schema 2: findings with their guidance, snapshot history for trends, and the Conditional Access
        # model the 360 pages and What If use
        findings      = @(foreach ($f in (Get-AevFindingRows $m)) {
                [ordered]@{ key = ("$($f.Area)|" + ("$($f.Finding)" -replace '\d+(\.\d+)?', 'N')); severity = "$($f.Severity)"; originalSeverity = $(if ($f.PSObject.Properties['_OrigSeverity']) { "$($f._OrigSeverity)" } else { "$($f.Severity)" }); area = "$($f.Area)"; finding = "$($f.Finding)"; detail = $(if ($f.PSObject.Properties['_OrigDetail']) { "$($f._OrigDetail)" } else { "$($f.Detail)" }); why = "$($f._Why)"; how = "$($f._How)"; doc = "$($f._Doc)"; powershell = "$($f._Ps)" }
            })
        history       = $(if ($m.History) { ConvertTo-AevExportValue $m.History } else { @() })
        caModel       = $(if ($m.CaEval) { ConvertTo-AevExportValue $m.CaEval } else { $null })
    }
}
function ConvertTo-AevJson {
    param($Model)
    ConvertTo-AevExportObject $Model | ConvertTo-Json -Depth 12
}
function ConvertTo-MarkdownCell {
    param($Value)
    $t = if ($null -eq $Value) { '' }
    elseif ($Value -is [datetime]) { $Value.ToString('yyyy-MM-dd HH:mm') }
    elseif ($Value -is [string]) { $Value }
    elseif ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [System.Collections.IDictionary])) { (@($Value) | ForEach-Object { "$_" }) -join ', ' }
    else { "$Value" }
    $t = $t -replace '\\', '\\' -replace '\|', '\|' -replace '\r?\n', '<br>'
    $t.Trim()
}
function ConvertTo-MarkdownTable {
    param($Rows)
    $rows = @($Rows | Where-Object { $null -ne $_ })
    if (-not $rows.Count) { return '_None._' }
    $props = New-Object System.Collections.Generic.List[string]
    foreach ($r in $rows) { foreach ($pr in $r.PSObject.Properties) { if ($pr.Name -notlike '_*' -and -not $props.Contains($pr.Name)) { $props.Add($pr.Name) } } }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('| ' + (($props | ForEach-Object { ConvertTo-MarkdownCell $_ }) -join ' | ') + ' |')
    [void]$sb.AppendLine('|' + (($props | ForEach-Object { ' --- ' }) -join '|') + '|')
    foreach ($r in $rows) { [void]$sb.AppendLine('| ' + (($props | ForEach-Object { ConvertTo-MarkdownCell $r.$_ }) -join ' | ') + ' |') }
    $sb.ToString().TrimEnd()
}
function ConvertTo-AevMarkdown {
    param($Model)
    $m = $Model
    $nl = "`n"
    $sb = New-Object System.Text.StringBuilder
    $overview = $m.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    $collected = if ($m.Collected) { ([datetime]$m.Collected).ToString('d MMMM yyyy, HH:mm') } else { '' }
    [void]$sb.Append("# Microsoft cloud estate report: $(ConvertTo-MarkdownCell $m.TenantName)$nl$nl")
    [void]$sb.Append("| | |$nl| --- | --- |$nl")
    [void]$sb.Append("| Tenant | $(ConvertTo-MarkdownCell $m.TenantName) |$nl| Domain | $(ConvertTo-MarkdownCell $m.Domain) |$nl| Tenant ID | $(ConvertTo-MarkdownCell $m.TenantId) |$nl")
    [void]$sb.Append("| Collected | $collected |$nl| Collected by | $(ConvertTo-MarkdownCell $m.Account) |$nl| AEV version | $AppVersion |$nl")
    [void]$sb.Append("| Health score | $($m.Health.Score) ($($m.Health.High) high, $($m.Health.Medium) medium, $($m.Health.Low) low) |$nl$nl")
    $tiles = @($overview.Tiles | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Metric = $_.Title; Value = $_.Value; Detail = $_.Sub } })
    if ($tiles.Count) { [void]$sb.Append("## Summary$nl$nl$(ConvertTo-MarkdownTable $tiles)$nl$nl") }
    $pages = @($m.Pages | Where-Object { @($_.Sections | Where-Object { $_ }).Count })
    [void]$sb.Append("## Contents$nl$nl")
    foreach ($pg in $pages) { $anchor = ("$($pg.Name)".ToLower() -replace '[^a-z0-9 \-]', '' -replace ' ', '-'); [void]$sb.Append("- [$($pg.Name)](#$anchor)$nl") }
    [void]$sb.Append($nl)
    foreach ($pg in $pages) {
        [void]$sb.Append("## $($pg.Name)$nl$nl")
        if ($pg.Subtitle) { [void]$sb.Append("_$(ConvertTo-MarkdownCell $pg.Subtitle)_$nl$nl") }
        foreach ($sec in @($pg.Sections | Where-Object { $_ })) {
            [void]$sb.Append("### $(ConvertTo-MarkdownCell $sec.Title)$nl$nl")
            if ($sec.Description) { [void]$sb.Append("$(ConvertTo-MarkdownCell $sec.Description)$nl$nl") }
            if ($sec.Error) { [void]$sb.Append("> **Data gap:** $(ConvertTo-MarkdownCell $sec.Error)$nl$nl") }
            [void]$sb.Append("$(ConvertTo-MarkdownTable $sec.Rows)$nl$nl")
        }
    }
    [void]$sb.Append("---${nl}${nl}_Generated by AEV - Azure Estate Viewer $AppVersion. Read-only snapshot; figures reflect the permissions of the account that ran it._$nl")
    $sb.ToString()
}

# ---------------------------------------------------------------------------------------------
# Excel export: a dependency-free .xlsx writer (Office Open XML, inline strings)
# ---------------------------------------------------------------------------------------------
function ConvertTo-XmlText {
    param($Value)
    $t = [string]$Value
    $t = [regex]::Replace($t, '[\x00-\x08\x0B\x0C\x0E-\x1F]', '')
    [System.Security.SecurityElement]::Escape($t)
}
function Get-XlsxColumnName {
    param([int]$Index)   # 1-based
    $name = ''
    while ($Index -gt 0) { $m = ($Index - 1) % 26; $name = ([string][char](65 + $m)) + $name; $Index = [int][math]::Floor(($Index - 1) / 26) }
    $name
}
function Export-AevXlsx {
    param($Model, [string]$Path)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $sheets = New-Object System.Collections.Generic.List[object]
    $overview = $Model.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    $summary = @([pscustomobject]@{ Metric = 'Health score'; Value = "$($Model.Health.Score)"; Detail = "$($Model.Health.High) high, $($Model.Health.Medium) medium, $($Model.Health.Low) low" })
    $summary += @($overview.Tiles | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Metric = $_.Title; Value = $_.Value; Detail = $_.Sub } })
    $sheets.Add(@{ Name = 'Summary'; Rows = $summary })
    $used = @{ 'summary' = $true }
    foreach ($pg in $Model.Pages) {
        foreach ($sec in $pg.Sections) {
            $rows = @($sec.Rows)
            if (-not $rows.Count) { continue }
            $nm = ("$($sec.Title)" -replace '[\[\]\*\?/\\:]', ' ').Trim()
            if ($nm.Length -gt 28) { $nm = $nm.Substring(0, 28).Trim() }
            $base = $nm; $n = 2
            while ($used.ContainsKey($nm.ToLower())) { $nm = "$base $n"; $n++ }
            $used[$nm.ToLower()] = $true
            $sheets.Add(@{ Name = $nm; Rows = $rows })
        }
    }
    if (Test-Path $Path) { Remove-Item $Path -Force }
    $zip = [System.IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        function Add-ZipText { param($Zip, [string]$Name, [string]$Text)
            $entry = $Zip.CreateEntry($Name, [System.IO.Compression.CompressionLevel]::Optimal)
            $w = [System.IO.StreamWriter]::new($entry.Open(), [Text.UTF8Encoding]::new($false))
            $w.Write($Text); $w.Dispose()
        }
        $ct = New-Object System.Text.StringBuilder
        [void]$ct.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>')
        for ($i = 1; $i -le $sheets.Count; $i++) { [void]$ct.Append("<Override PartName=`"/xl/worksheets/sheet$i.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml`"/>") }
        [void]$ct.Append('</Types>')
        Add-ZipText $zip '[Content_Types].xml' $ct.ToString()
        Add-ZipText $zip '_rels/.rels' '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'
        $wb = New-Object System.Text.StringBuilder
        $rels = New-Object System.Text.StringBuilder
        [void]$wb.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>')
        [void]$rels.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">')
        for ($i = 1; $i -le $sheets.Count; $i++) {
            [void]$wb.Append("<sheet name=`"$(ConvertTo-XmlText $sheets[$i - 1].Name)`" sheetId=`"$i`" r:id=`"rId$i`"/>")
            [void]$rels.Append("<Relationship Id=`"rId$i`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet`" Target=`"worksheets/sheet$i.xml`"/>")
        }
        [void]$wb.Append('</sheets></workbook>')
        [void]$rels.Append("<Relationship Id=`"rId$($sheets.Count + 1)`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles`" Target=`"styles.xml`"/></Relationships>")
        Add-ZipText $zip 'xl/workbook.xml' $wb.ToString()
        Add-ZipText $zip 'xl/_rels/workbook.xml.rels' $rels.ToString()
        Add-ZipText $zip 'xl/styles.xml' '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF0A5BD3"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/></cellXfs></styleSheet>'

        for ($i = 1; $i -le $sheets.Count; $i++) {
            $rows = @($sheets[$i - 1].Rows)
            $props = @($rows[0].PSObject.Properties | Where-Object { $_.Name -notlike '_*' } | ForEach-Object { $_.Name })
            $sb = New-Object System.Text.StringBuilder
            $lastCol = Get-XlsxColumnName ([math]::Max(1, $props.Count))
            [void]$sb.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">')
            [void]$sb.Append('<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols>')
            for ($c = 1; $c -le $props.Count; $c++) {
                $maxLen = [math]::Max($props[$c - 1].Length, (($rows | Select-Object -First 200 | ForEach-Object { "$($_.($props[$c - 1]))".Length } | Measure-Object -Maximum).Maximum))
                [void]$sb.Append("<col min=`"$c`" max=`"$c`" width=`"$([math]::Min(60, [math]::Max(10, $maxLen + 2)))`" customWidth=`"1`"/>")
            }
            [void]$sb.Append('</cols><sheetData><row r="1">')
            for ($c = 1; $c -le $props.Count; $c++) {
                $hdr = $props[$c - 1] -creplace '(?<=[a-z0-9])(?=[A-Z])', ' '
                [void]$sb.Append("<c r=`"$(Get-XlsxColumnName $c)1`" t=`"inlineStr`" s=`"1`"><is><t>$(ConvertTo-XmlText $hdr)</t></is></c>")
            }
            [void]$sb.Append('</row>')
            $r = 1
            foreach ($row in $rows) {
                $r++
                [void]$sb.Append("<row r=`"$r`">")
                for ($c = 1; $c -le $props.Count; $c++) {
                    $v = $row.($props[$c - 1])
                    if ($null -eq $v -or "$v" -eq '') { continue }
                    $ref = "$(Get-XlsxColumnName $c)$r"
                    if ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal]) {
                        [void]$sb.Append("<c r=`"$ref`"><v>$([string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0}', $v))</v></c>")
                    }
                    elseif ($v -is [bool]) { [void]$sb.Append("<c r=`"$ref`" t=`"inlineStr`"><is><t>$(if ($v) { 'Yes' } else { 'No' })</t></is></c>") }
                    else {
                        $txt = if ($v -is [array]) { ($v -join '; ') } else { "$v" }
                        [void]$sb.Append("<c r=`"$ref`" t=`"inlineStr`"><is><t xml:space=`"preserve`">$(ConvertTo-XmlText $txt)</t></is></c>")
                    }
                }
                [void]$sb.Append('</row>')
            }
            [void]$sb.Append("</sheetData><autoFilter ref=`"A1:$lastCol$r`"/></worksheet>")
            Add-ZipText $zip "xl/worksheets/sheet$i.xml" $sb.ToString()
        }
    }
    finally { $zip.Dispose() }
}

# ---------------------------------------------------------------------------------------------
# PDF export via Microsoft Edge (headless print-to-PDF)
# ---------------------------------------------------------------------------------------------
function Get-EdgePath {
    foreach ($p in @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe", "$env:LOCALAPPDATA\Microsoft\Edge\Application\msedge.exe")) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    $null
}
function Get-EdgePdfPolicyBlock {
    # Organisations can switch off what AEV relies on for PDFs. Say so plainly instead of a vague failure.
    foreach ($hive in 'HKLM:', 'HKCU:') {
        try {
            $p = Get-ItemProperty -Path "$hive\SOFTWARE\Policies\Microsoft\Edge" -ErrorAction Stop
            if ($null -ne $p.HeadlessModeEnabled -and [int]$p.HeadlessModeEnabled -eq 0) { return "Your organisation's Microsoft Edge policy turns off headless mode (HeadlessModeEnabled), which AEV uses to create PDFs." }
            if ($null -ne $p.PrintingEnabled -and [int]$p.PrintingEnabled -eq 0) { return "Your organisation's Microsoft Edge policy turns off printing (PrintingEnabled), which AEV uses to create PDFs." }
        } catch { }
    }
    $null
}
function Invoke-EdgePrintToPdf {
    # One headless Edge run. Returns whether a real PDF appeared, plus what Edge said, for the log.
    param([string]$Edge, [string]$Uri, [string]$OutFile, [string]$ProfileDir, [string[]]$Extra = @())
    $edgeArgs = @('--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check', '--disable-extensions',
        "--user-data-dir=`"$ProfileDir`"", '--no-pdf-header-footer', '--virtual-time-budget=5000', "--print-to-pdf=`"$OutFile`"") + $Extra + @("`"$Uri`"")
    $psi = [Diagnostics.ProcessStartInfo]::new($Edge)
    $psi.Arguments = $edgeArgs -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true
    $proc = [Diagnostics.Process]::Start($psi)
    $errTask = $proc.StandardError.ReadToEndAsync(); $outTask = $proc.StandardOutput.ReadToEndAsync()
    $exited = $proc.WaitForExit(90000)
    if (-not $exited) { try { $proc.Kill() } catch { } }
    # Edge can finish writing just after the main process exits
    $good = $false
    for ($i = 0; $i -lt 20 -and -not $good; $i++) {
        try { if ((Test-Path $OutFile) -and (Get-Item $OutFile).Length -gt 4) { $fs = [IO.File]::OpenRead($OutFile); try { $hd = [byte[]]::new(4); [void]$fs.Read($hd, 0, 4); $good = ([Text.Encoding]::ASCII.GetString($hd) -eq '%PDF') } finally { $fs.Dispose() } } } catch { }
        if (-not $good) { Start-Sleep -Milliseconds 250 }
    }
    $said = ''
    foreach ($t in $errTask, $outTask) { try { if ($t.Wait(2000)) { $said += $t.Result } } catch { } }
    $code = $null; try { if ($exited) { $code = $proc.ExitCode } } catch { }
    [pscustomobject]@{ Ok = $good; TimedOut = (-not $exited); ExitCode = $code; Output = ($said -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 12) -join "`n" }
}
function Export-AevPdf {
    param([string]$Html, [string]$Path)
    $edge = Get-EdgePath
    if (-not $edge) { throw 'Microsoft Edge was not found, so the PDF could not be created. Export HTML and print it to PDF instead.' }
    $block = Get-EdgePdfPolicyBlock
    if ($block) { throw $block }
    # Edge writes to a plain temporary folder first, so the destination (OneDrive, a network drive,
    # a protected Documents folder) cannot stop it. AEV then copies the finished file into place.
    $work = Join-Path ([IO.Path]::GetTempPath()) ("aev-pdf-{0}" -f ([guid]::NewGuid().ToString('N')))
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $tmp = Join-Path $work 'report.html'
    $pdf = Join-Path $work 'report.pdf'
    [IO.File]::WriteAllText($tmp, $Html, ([Text.UTF8Encoding]::new($false)))
    try {
        $uri = ([uri]$tmp).AbsoluteUri
        $log = New-Object System.Collections.Generic.List[string]
        # Second try without the sandbox: some security products stop Edge's sandboxed renderer from
        # starting. The page is AEV's own local report, with nothing loaded from the internet.
        $tries = @(@{ Name = 'standard'; Extra = @() }, @{ Name = 'no sandbox'; Extra = @('--no-sandbox') })
        $done = $false
        foreach ($t in $tries) {
            if (Test-Path $pdf) { Remove-Item $pdf -Force -ErrorAction SilentlyContinue }
            $r = Invoke-EdgePrintToPdf $edge $uri $pdf (Join-Path $work "profile-$($t.Name -replace ' ', '')") $t.Extra
            $log.Add("Edge PDF ($($t.Name)): ok=$($r.Ok) timedOut=$($r.TimedOut) exit=$($r.ExitCode)$(if ($r.Output) { "`n$($r.Output)" })")
            if ($r.Ok) { $done = $true; break }
        }
        if (-not $done) {
            Write-AevLog ("PDF export failed. Edge: $edge`n" + ($log -join "`n"))
            throw 'Microsoft Edge could not create the PDF on this PC.'
        }
        try { Copy-Item -LiteralPath $pdf -Destination $Path -Force -ErrorAction Stop }
        catch { throw "The PDF was created but could not be saved to $Path. $($_.Exception.Message)" }
    }
    finally {
        Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---------------------------------------------------------------------------------------------
# Headless report mode (-Report): collect, write files, optionally email. No UI.
# ---------------------------------------------------------------------------------------------
function Send-AevReportMail {
    param($Model, [string[]]$To, [string]$From, [string[]]$Attachments)
    $top = @(($Model.Pages | Where-Object { $_.Name -eq 'Overview' }).Sections | Where-Object { $_.Key -eq 'HealthChecks' } | ForEach-Object { $_.Rows } |
            Where-Object { $_.Severity -in 'High', 'Medium' } | Select-Object -First 10)
    $items = ($top | ForEach-Object { "<li><b>$(ConvertTo-HtmlText $_.Severity)</b> - $(ConvertTo-HtmlText $_.Finding)</li>" }) -join ''
    if ($script:HeadlessAlerts) { $items = "<li style='color:#C50F1F'><b>Alerts:</b> $(ConvertTo-HtmlText ($script:HeadlessAlerts -join '; '))</li>" + $items }
    $body = "<div style=`"font-family:Segoe UI,Arial,sans-serif;font-size:14px`"><h2 style=`"margin:0 0 6px`">AEV estate report - $(ConvertTo-HtmlText $Model.TenantName)</h2>" +
            "<p>Health score <b>$($Model.Health.Score)</b> &middot; $($Model.Health.High) high, $($Model.Health.Medium) medium priority findings.</p>" +
            $(if ($items) { "<p>Top priorities:</p><ul>$items</ul>" } else { '<p>No high or medium priority issues.</p>' }) +
            '<p style="color:#8A8A8A">The full report is attached. Generated by AEV - Azure Estate Viewer.</p></div>'
    $att = @(foreach ($f in $Attachments) {
            if (-not (Test-Path $f)) { continue }
            $bytes = [IO.File]::ReadAllBytes($f)
            if ($bytes.Length -gt 3MB) { continue }
            @{ '@odata.type' = '#microsoft.graph.fileAttachment'; name = [IO.Path]::GetFileName($f); contentBytes = [Convert]::ToBase64String($bytes) }
        })
    $msg = @{
        message         = @{
            subject      = "$(if ($script:HeadlessAlerts) { '[ALERT] ' })AEV report - $($Model.TenantName) - health score $($Model.Health.Score)"
            body         = @{ contentType = 'HTML'; content = $body }
            toRecipients = @($To | ForEach-Object { @{ emailAddress = @{ address = $_ } } })
            attachments  = $att
        }
        saveToSentItems = $true
    }
    $uri = if ($From) { "https://graph.microsoft.com/v1.0/users/$From/sendMail" } else { 'https://graph.microsoft.com/v1.0/me/sendMail' }
    Invoke-MgGraphRequest -Method POST -Uri $uri -Body ($msg | ConvertTo-Json -Depth 10) -ContentType 'application/json' | Out-Null
}

function Invoke-AevHeadless {
    $outDir = if ($OutputPath) { $OutputPath } else { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'AEV Reports' }
    if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
    $tid = Get-AevSetting 'TenantId'; $cid = Get-AevSetting 'ClientId'
    $connect = @{ NoWelcome = $true; ErrorAction = 'Stop' }
    if ($ManagedIdentity) { $connect['Identity'] = $true }
    elseif ($CertificateThumbprint) {
        if (-not $tid -or -not $cid) { throw '-TenantId and -ClientId are required with -CertificateThumbprint (app-only sign-in).' }
        $connect['TenantId'] = $tid; $connect['ClientId'] = $cid; $connect['CertificateThumbprint'] = $CertificateThumbprint
    }
    else {
        Assert-AevTenantForClient $tid $cid
        $connect['Scopes'] = Get-AevSignInScopes $cid $(if ($MailTo) { @('Mail.Send') } else { @() })
        if ($tid) { $connect['TenantId'] = $tid }
        if ($cid) { $connect['ClientId'] = $cid }
    }
    if ($Demo) { Write-Host "AEV $AppVersion - building a report from the built-in demo tenant..."; $ctx = $null }
    else {
        Write-Host "AEV $AppVersion - signing in..."
        try { if ($CertificateThumbprint -or $ManagedIdentity) { Connect-MgGraph @connect } else { Use-AevBrowserSignIn { Connect-MgGraph @connect } } }
        catch { $hint = Get-AevSignInHint "$($_.Exception.Message) $($_.ErrorDetails.Message)"; if ($hint) { throw "$($_.Exception.Message) $hint" } else { throw } }
        $ctx = Get-MgContext
        if ($MailTo -and $cid -and -not $CertificateThumbprint -and -not $ManagedIdentity -and @($ctx.Scopes) -notcontains 'Mail.Send') { Write-Warning 'Your app registration has no consented Mail.Send permission, so the report may not email. Add Mail.Send (delegated) and grant admin consent.' }
    }
    $sync = [hashtable]::Synchronized(@{
            Status = ''; Step = 0; Total = 1; Done = $false; Model = $null; Fatal = $null
            Errors = @{}; Notes = New-Object System.Collections.ArrayList; SignInAvailable = $false; OwnersAvailable = $false
        })
    $cfg = @{
        Demo = [bool]$Demo; Delegated = (-not $Demo -and "$($ctx.AuthType)" -eq 'Delegated')
        Token = $(if ($Demo) { $null } else { Get-GraphToken }); Account = $(if ($Demo) { 'alex.morgan@harbourline.example' } elseif ($ctx.Account) { $ctx.Account } else { "app:$($ctx.ClientId)" }); Version = $AppVersion
        InactiveDays = [int](Get-AevSetting 'InactiveDays'); StaleDeviceDays = [int](Get-AevSetting 'StaleDeviceDays'); CredDays = [int](Get-AevSetting 'CredentialExpiryDays')
        Prices = Get-AevPrices; Currency = "$($script:Settings.Currency)"; BreakGlass = "$($script:Settings.BreakGlass)"; SnapshotDir = $(if ($Demo) { $null } else { $HistoryDir }); PluginDir = $(if ($Demo) { $null } else { $PluginDir })
    }
    Write-Host 'Reading the estate (this can take a few minutes)...'
    & $CollectorScript $sync $cfg
    if (-not $sync.Model) { throw "Collection failed: $($sync.Fatal)" }
    $m = $sync.Model
    if ($Demo) {
        # the demo tenant comes with its Azure estate and 64 Arc servers, as in the app
        $azSync = [hashtable]::Synchronized(@{ Status = ''; Done = $false; Result = $null; Fatal = $null })
        try { & $AzureCollectorScript $azSync @{ Token = 'demo'; Version = $AppVersion; Demo = $true; RequiredTags = "$($script:Settings.RequiredTags)" }; if ($azSync.Result) { Merge-AevAzure $m $azSync.Result } } catch { Write-Warning "Demo Azure data: $($_.Exception.Message)" }
    }
    $script:HeadlessAlerts = @(Get-AevNotifications $m $script:Settings.Notify)
    foreach ($al in $script:HeadlessAlerts) { Write-Warning "ALERT: $al" }
    $base = Join-Path $outDir ('AEV-{0}-{1}' -f (Get-SafeFileName $m.TenantName), (Get-Date -Format 'yyyyMMdd-HHmm'))
    $written = New-Object System.Collections.Generic.List[string]
    $html = Add-AevBranding $(if ($Only -eq 'Credentials') { ConvertTo-CredentialReportHtml $m } else { ConvertTo-AevReportHtml $m })
    foreach ($fmt in @($Format)) {
        switch ($fmt) {
            'Html' { [IO.File]::WriteAllText("$base.html", $html, ([Text.UTF8Encoding]::new($false))); $written.Add("$base.html") }
            'Pdf' { try { Export-AevPdf $html "$base.pdf"; $written.Add("$base.pdf") } catch { Write-Warning "$($_.Exception.Message) The HTML report was saved instead."; if (-not (Test-Path "$base.html")) { [IO.File]::WriteAllText("$base.html", $html, ([Text.UTF8Encoding]::new($false))); $written.Add("$base.html") } } }
            'Xlsx' { Export-AevXlsx $m "$base.xlsx"; $written.Add("$base.xlsx") }
            'Json' { [IO.File]::WriteAllText("$base.json", (ConvertTo-AevJson $m), ([Text.UTF8Encoding]::new($false))); $written.Add("$base.json") }
            'JsonRaw' { $m | ConvertTo-Json -Depth 8 | Set-Content -Path "$base-raw.json" -Encoding UTF8; $written.Add("$base-raw.json") }
            'Md' { [IO.File]::WriteAllText("$base.md", (ConvertTo-AevMarkdown $m), ([Text.UTF8Encoding]::new($false))); $written.Add("$base.md") }
            'UiModel' { [IO.File]::WriteAllText("$base-ui.json", ((Get-AevUiPayload $m -Demo:$Demo) | ConvertTo-Json -Depth 12 -Compress), ([Text.UTF8Encoding]::new($false))); $written.Add("$base-ui.json") }
            'Board' {
                $bh = Add-AevBranding (ConvertTo-AevBoardHtml $m)
                [IO.File]::WriteAllText("$base-board.html", $bh, ([Text.UTF8Encoding]::new($false)))
                try { Export-AevPdf $bh "$base-board.pdf"; $written.Add("$base-board.pdf") } catch { Write-Warning $_.Exception.Message; $written.Add("$base-board.html") }
            }
            'Csv' {
                $csvDir = "$base-csv"
                New-Item -ItemType Directory -Path $csvDir -Force | Out-Null
                foreach ($pg in $m.Pages) { foreach ($sec in $pg.Sections) {
                        if (@($sec.Rows).Count) { @($sec.Rows) | Select-Object -Property * -ExcludeProperty '_*' | Export-Csv -Path (Join-Path $csvDir ((Get-SafeFileName "$($pg.Name)-$($sec.Title)") + '.csv')) -NoTypeInformation -Encoding UTF8 }
                    } }
                $written.Add($csvDir)
            }
        }
    }
    if ($MailTo -and -not $Demo) {
        try { Send-AevReportMail $m $MailTo $MailFrom @($written | Where-Object { $_ -match '\.(html|pdf)$' }); Write-Host "Emailed the report to $($MailTo -join ', ')" }
        catch { Write-Warning "Could not send the email: $($_.Exception.Message)" }
    }
    try {
        $alerts = @(Get-AevNotifications $m $script:Settings.Notify)
        if ($alerts.Count -and -not $Demo) { $sentTo = @(Send-AevWebhooks "AEV - $($m.TenantName)" $alerts); if ($sentTo.Count) { Write-Host "Posted $($alerts.Count) alert(s) to $($sentTo -join ', ')" } }
    } catch { Write-Warning "Alert channels: $($_.Exception.Message)" }
    Write-Host ("Health score {0} ({1} high, {2} medium). Data gaps: {3}." -f $m.Health.Score, $m.Health.High, $m.Health.Medium, @($sync.Errors.Keys).Count)
    $written | ForEach-Object { Write-Host "  $_" }
    try { Disconnect-MgGraph | Out-Null } catch { }
}


# ---------------------------------------------------------------------------------------------
# v1.4 shared (app and headless): settings shapes, row lookups, branding, webhooks, credentials report
# ---------------------------------------------------------------------------------------------
function Get-AevHealthScore {
    # 100 with nothing to fix, falling on a curve so that a tenant with a long list still moves
    # when something is fixed (the old straight-line score sat at 0 for any busy tenant).
    param([int]$High, [int]$Medium, [int]$Low)
    $penalty = (10 * $High) + (3 * $Medium) + $Low
    [int][math]::Round(100 / (1 + ($penalty / 200)))
}
function ConvertTo-AevHash {
    param($Value)
    $h = @{}
    if ($Value -is [System.Collections.IDictionary]) { foreach ($k in @($Value.Keys)) { $h["$k"] = $Value[$k] } }
    elseif ($Value -and $Value -isnot [string] -and $Value -isnot [array]) { foreach ($p in $Value.PSObject.Properties) { $h[$p.Name] = $p.Value } }
    $h
}
foreach ($k in 'Risk', 'Actions', 'Webhooks', 'Brand') { $script:Settings[$k] = ConvertTo-AevHash $script:Settings[$k] }
$script:Settings.CustomBoards = @($script:Settings.CustomBoards | Where-Object { $_ -and $_.Name })
$script:Settings.TvBoards = @($script:Settings.TvBoards | Where-Object { $_ })

function Get-AnyRows {
    # Rows of a section by key, wherever in the model it lives.
    param($Model, [string]$Key)
    if (-not $Model) { return @() }
    foreach ($pg in @($Model.Pages)) {
        foreach ($sec in @($pg.Sections)) { if ($sec -and $sec.Key -eq $Key) { return @($sec.Rows) } }
    }
    @()
}
function Get-RowValue {
    param($Row, [string]$Name)
    if ($null -eq $Row) { return $null }
    $p = $Row.PSObject.Properties[$Name]
    if ($p) { $p.Value } else { $null }
}

function Add-AevBranding {
    # White-label: put the organisation's name, colour and logo at the top of an exported report.
    param([string]$Html)
    try {
        $b = $script:Settings.Brand
        $company = "$($b.Company)".Trim(); $logo = "$($b.LogoPath)".Trim(); $colour = "$($b.Colour)".Trim()
        if (-not $company -and -not $logo) { return $Html }
        if ($colour -notmatch '^#[0-9a-fA-F]{6}$') { $colour = '#0F6CBD' }
        $img = ''
        if ($logo -and (Test-Path -LiteralPath $logo)) {
            $ext = [IO.Path]::GetExtension($logo).TrimStart('.').ToLower()
            $mime = switch ($ext) { 'svg' { 'image/svg+xml' } 'jpg' { 'image/jpeg' } 'jpeg' { 'image/jpeg' } default { 'image/png' } }
            if ((Get-Item -LiteralPath $logo).Length -lt 600kb) {
                $img = '<img alt="" style="height:34px;margin-right:14px" src="data:{0};base64,{1}">' -f $mime, [Convert]::ToBase64String([IO.File]::ReadAllBytes($logo))
            }
        }
        $bar = '<div style="display:flex;align-items:center;padding:12px 28px;border-bottom:3px solid {0};font:600 15px Segoe UI,Arial,sans-serif;color:#1a1a1a;background:#fff">{1}<span>{2}</span><span style="margin-left:auto;font-weight:400;font-size:12px;color:#666">Prepared {3}</span></div>' -f $colour, $img, [System.Net.WebUtility]::HtmlEncode($company), (Get-Date -Format 'd MMMM yyyy')
        $m = [regex]::Match($Html, '<body[^>]*>')
        if ($m.Success) { return $Html.Insert($m.Index + $m.Length, $bar) }
    } catch { }
    $Html
}

function Send-AevWebhooks {
    # Posts a short alert to the channels the user configured (Teams, Slack, or any JSON webhook).
    # Only runs when the user has entered a URL. Returns the channel names that accepted the message.
    param([string]$Title, [string[]]$Lines)
    $sent = @()
    $w = $script:Settings.Webhooks
    if (-not $w) { return $sent }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $text = ($Lines | Where-Object { $_ }) -join "`n"
    foreach ($kind in 'Teams', 'Slack', 'Generic') {
        $url = "$($w.$kind)".Trim()
        if ($url -notmatch '^https://') { continue }
        try {
            $payload = switch ($kind) {
                'Teams' {
                    @{ type = 'message'; attachments = @(@{ contentType = 'application/vnd.microsoft.card.adaptive'; content = @{
                                    '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'; type = 'AdaptiveCard'; version = '1.4'
                                    body = @(@{ type = 'TextBlock'; text = $Title; weight = 'Bolder'; size = 'Medium'; wrap = $true }) + @($Lines | Where-Object { $_ } | ForEach-Object { @{ type = 'TextBlock'; text = "- $_"; wrap = $true } })
                                } }) }
                }
                'Slack' { @{ text = "*$Title*`n$text" } }
                default { @{ source = 'AEV'; title = $Title; lines = @($Lines | Where-Object { $_ }); text = $text; sent = (Get-Date).ToUniversalTime().ToString('o') } }
            }
            Invoke-RestMethod -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Depth 10 -Compress))) -TimeoutSec 10 | Out-Null
            $sent += $kind
        }
        catch { try { Write-AevLog "Webhook ($kind): $($_.Exception.Message)" } catch { } }
    }
    $sent
}

function Get-CredentialItems {
    # Every secret and certificate that has expired recently or expires soon, from all three sources.
    param($Model)
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($r in (Get-AnyRows $Model 'AppCredentials')) {
        if ("$($r.Status)" -in 'Expired', 'Expiring') {
            $name = Get-RowValue $r 'App'; if (-not $name) { $name = Get-RowValue $r 'Application' }; if (-not $name) { $name = Get-RowValue $r 'Name' }
            $items.Add([pscustomobject]@{ Source = 'App registration'; Name = "$name"; Detail = "$(Get-RowValue $r 'Type') $(Get-RowValue $r 'Credential')".Trim(); Expires = "$(Get-RowValue $r 'Expires')"; DaysLeft = (Get-RowValue $r 'DaysLeft'); Status = "$($r.Status)" })
        }
    }
    foreach ($r in (Get-AnyRows $Model 'SamlCertificates')) {
        if ("$($r.Status)" -in 'Expired', 'Expiring') {
            $name = Get-RowValue $r 'App'; if (-not $name) { $name = Get-RowValue $r 'Application' }; if (-not $name) { $name = Get-RowValue $r 'Name' }
            $items.Add([pscustomobject]@{ Source = 'SAML signing certificate'; Name = "$name"; Detail = 'Single sign-on stops for everyone when this lapses'; Expires = "$(Get-RowValue $r 'CertExpires')"; DaysLeft = (Get-RowValue $r 'DaysLeft'); Status = "$($r.Status)" })
        }
    }
    foreach ($r in (Get-AnyRows $Model 'AzKeyVaultItems')) {
        $d = Get-RowValue $r 'DaysLeft'
        if ($null -ne $d -and "$d" -ne '') {
            $items.Add([pscustomobject]@{ Source = 'Azure Key Vault'; Name = "$(Get-RowValue $r 'Name')"; Detail = "$(Get-RowValue $r 'Vault') $(Get-RowValue $r 'Type')".Trim(); Expires = "$(Get-RowValue $r 'Expires')"; DaysLeft = $d; Status = $(if ([double]$d -lt 0) { 'Expired' } else { 'Expiring' }) })
        }
    }
    @($items | Sort-Object { $v = 0.0; if ([double]::TryParse("$($_.DaysLeft)", [ref]$v)) { $v } else { 99999 } })
}
function ConvertTo-CredentialReportHtml {
    param($Model)
    $items = @(Get-CredentialItems $Model)
    $enc = { param($t) [System.Net.WebUtility]::HtmlEncode("$t") }
    $rows = foreach ($i in $items) {
        $col = if ($i.Status -eq 'Expired') { '#C42B1C' } else { '#C27C00' }
        '<tr><td><span style="display:inline-block;padding:2px 9px;border-radius:10px;color:#fff;background:{0};font-size:12px">{1}</span></td><td>{2}</td><td><b>{3}</b><br><span style="color:#666">{4}</span></td><td>{5}</td><td style="text-align:right">{6}</td></tr>' -f $col, (& $enc $i.Status), (& $enc $i.Source), (& $enc $i.Name), (& $enc $i.Detail), (& $enc $i.Expires), (& $enc $i.DaysLeft)
    }
    $expired = @($items | Where-Object { $_.Status -eq 'Expired' }).Count
    @"
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Expiring credentials - $(& $enc $Model.TenantName)</title>
<style>body{font:14px 'Segoe UI',Arial,sans-serif;color:#1a1a1a;margin:0;background:#f5f5f5}.wrap{max-width:980px;margin:0 auto;padding:28px}h1{font-size:26px;margin:0 0 4px}
.sub{color:#666;margin-bottom:18px}.kpis{display:flex;gap:12px;margin-bottom:18px}.k{background:#fff;border:1px solid #e3e3e3;border-radius:8px;padding:14px 18px;min-width:150px}.k b{display:block;font-size:28px}
table{width:100%;border-collapse:collapse;background:#fff;border:1px solid #e3e3e3;border-radius:8px}th{text-align:left;font-size:12px;color:#666;padding:10px 12px;border-bottom:1px solid #e3e3e3}td{padding:10px 12px;border-bottom:1px solid #f0f0f0;vertical-align:top}
.foot{color:#888;font-size:12px;margin-top:16px}</style></head><body><div class="wrap">
<h1>Expiring credentials</h1><div class="sub">$(& $enc $Model.TenantName) &middot; collected $($Model.Collected.ToString('d MMMM yyyy HH:mm'))$(if ($Model.IsDemo) { ' &middot; demo data' })</div>
<div class="kpis"><div class="k"><b>$($items.Count)</b>need attention</div><div class="k"><b style="color:#C42B1C">$expired</b>already expired</div><div class="k"><b style="color:#C27C00">$($items.Count - $expired)</b>expiring soon</div></div>
$(if ($items.Count) { '<table><tr><th>Status</th><th>Source</th><th>Name</th><th>Expires</th><th style="text-align:right">Days left</th></tr>' + ($rows -join '') + '</table>' } else { '<div class="k">Nothing is expiring in the window you set. Good news.</div>' })
<div class="foot">App registration secrets and certificates, SAML signing certificates and Azure Key Vault items. Generated by AEV (read-only). Treat this report as confidential.</div>
</div></body></html>
"@
}


# ---------------------------------------------------------------------------------------------
# v1.1 shared: board one-pager, notification rules
# ---------------------------------------------------------------------------------------------
$MetricInfo = [ordered]@{
    HealthScore = @('Health score', 'up'); SecureScorePct = @('Secure Score %', 'up'); CisPct = @('CIS benchmark %', 'up'); MfaPct = @('MFA registered %', 'up')
    CaMfaCoveragePct = @('MFA policy coverage %', 'up'); PhishPct = @('Phishing-resistant MFA %', 'up'); DeviceCompliancePct = @('Device compliance %', 'up'); PatchedPct = @('Windows on latest patch %', 'up')
    CopilotActivePct = @('Copilot active %', 'up'); Members = @('Members', 'none'); Guests = @('Guests', 'none'); Disabled = @('Disabled accounts', 'down'); GlobalAdmins = @('Global Admins', 'down')
    PriorityFindings = @('Priority findings', 'down'); HighFindings = @('High findings', 'down'); MediumFindings = @('Medium findings', 'down'); LicenceWaste = @('Wasted licences', 'down'); MonthlyWaste = @('Monthly licence waste', 'down')
    NonCompliant = @('Non-compliant devices', 'down'); AppCredExpiring = @('App credentials expiring', 'down'); SamlAttention = @('SAML certs needing attention', 'down'); RiskyUsers = @('Risky users', 'down'); OpenAlerts = @('Open alerts', 'down')
    ExternalForwarding = @('External forwarding rules', 'down'); CaPoliciesOn = @('CA policies on', 'up'); Devices = @('Devices', 'none')
}
function Get-ModelFindings {
    param($Model)
    $ov = $Model.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    $hc = if ($ov) { $ov.Sections | Where-Object { $_.Key -eq 'HealthChecks' } | Select-Object -First 1 } else { $null }
    if ($hc) { @($hc.Rows) } else { @() }
}
function ConvertTo-AevBoardHtml {
    param($Model)
    $h = { param($t) [System.Net.WebUtility]::HtmlEncode([string]$t) }
    $f = Get-ModelFindings $Model
    $met = $Model.Metrics
    $areas = @('Identity', 'Security', 'Devices', 'Apps', 'Collaboration', 'Licences', 'Users', 'Azure', 'Servers', 'Tenant')
    $rag = foreach ($a in $areas) {
        $af = @($f | Where-Object { $_.Area -eq $a })
        $hi = @($af | Where-Object { $_.Severity -eq 'High' }).Count; $md = @($af | Where-Object { $_.Severity -eq 'Medium' }).Count
        $st = if ($hi) { 'R' } elseif ($md) { 'A' } else { 'G' }
        $top = @($af | Sort-Object _Order | Select-Object -First 1)
        "<div class='rag $st'><div class='dot'></div><div><b>$(& $h $a)</b><span>$(if ($top) { & $h $top[0].Finding } else { 'No high or medium findings' })</span></div></div>"
    }
    $kpi = foreach ($k in @('HealthScore', 'SecureScorePct', 'CisPct', 'MfaPct', 'CaMfaCoveragePct', 'DeviceCompliancePct', 'PatchedPct', 'MonthlyWaste')) {
        $v = if ($met) { $met.$k } else { $null }
        if ($null -eq $v) { continue }
        $txt = if ($k -like '*Pct') { "$v%" } elseif ($k -eq 'MonthlyWaste') { '{0}{1:N0}' -f $Model.Currency, $v } else { "$v" }
        "<div class='kpi'><div class='v'>$(& $h $txt)</div><div class='l'>$(& $h $MetricInfo[$k][0])</div></div>"
    }
    $pri = foreach ($x in ($f | Where-Object { $_.Severity -in 'High', 'Medium' } | Sort-Object _Order | Select-Object -First 6)) { "<li><span class='sev $($x.Severity)'>$($x.Severity)</span>$(& $h $x.Finding)<small> - $(& $h $x.Area)</small></li>" }
    $chg = foreach ($c in (@($Model.Changes) | Where-Object { $_.Impact -in 'Worse', 'Better' } | Select-Object -First 6)) { "<li class='$($c.Impact)'>$(& $h $c.Change)$(if ($c.Delta) { " ($(& $h $c.Delta))" })</li>" }
    $score = if ($Model.Health) { $Model.Health.Score } else { '' }
    @"
<!DOCTYPE html><html><head><meta charset="utf-8"><title>AEV board summary - $(& $h $Model.TenantName)</title><style>
@page { size: A4 landscape; margin: 12mm }
body { font-family: 'Segoe UI', Arial, sans-serif; color: #1b1b1b; margin: 0; font-size: 12px }
.top { display: flex; justify-content: space-between; align-items: flex-end; border-bottom: 3px solid #0f6cbd; padding-bottom: 8px }
h1 { font-size: 24px; margin: 0; font-weight: 600 } .sub { color: #616161; font-size: 12px }
.score { text-align: right } .score b { font-size: 40px; color: #0f6cbd; line-height: 1 } .score span { display: block; color: #616161 }
.grid { display: grid; grid-template-columns: 1.15fr 1fr; gap: 16px; margin-top: 14px }
h2 { font-size: 13px; text-transform: uppercase; letter-spacing: .06em; color: #616161; margin: 0 0 8px }
.rags { display: grid; grid-template-columns: 1fr 1fr; gap: 8px }
.rag { display: flex; gap: 10px; align-items: flex-start; border: 1px solid #e5e5e5; border-radius: 8px; padding: 8px 10px }
.rag .dot { width: 14px; height: 14px; border-radius: 50%; flex: none; margin-top: 2px } .rag b { display: block; font-size: 13px } .rag span { color: #424242; font-size: 11px }
.R .dot { background: #c50f1f } .A .dot { background: #f7a600 } .G .dot { background: #107c10 }
.kpis { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; margin-bottom: 14px }
.kpi { background: #f5f8fc; border-radius: 8px; padding: 10px } .kpi .v { font-size: 20px; font-weight: 600 } .kpi .l { color: #616161; font-size: 11px }
ul { margin: 0; padding: 0; list-style: none } li { padding: 5px 0; border-bottom: 1px solid #eee } li small { color: #757575 }
.sev { display: inline-block; width: 52px; font-size: 10px; font-weight: 700; text-transform: uppercase } .sev.High { color: #c50f1f } .sev.Medium { color: #b35c00 }
li.Worse::before { content: '\25BC  '; color: #c50f1f } li.Better::before { content: '\25B2  '; color: #107c10 }
.foot { margin-top: 12px; color: #9e9e9e; font-size: 10px }
</style></head><body>
<div class="top"><div><h1>$(& $h $Model.TenantName) - Microsoft cloud estate</h1><div class="sub">Board summary - $((Get-Date).ToString('d MMMM yyyy'))$(if ($Model.IsDemo) { ' - DEMO DATA' })</div></div><div class="score"><b>$score</b><span>Health score / 100</span></div></div>
<div class="grid"><div><h2>Status by area</h2><div class="rags">$($rag -join '')</div></div>
<div><h2>Key measures</h2><div class="kpis">$($kpi -join '')</div><h2>Top priorities</h2><ul>$($pri -join '')</ul>$(if ($chg) { "<h2 style='margin-top:12px'>Since last report</h2><ul>$($chg -join '')</ul>" })</div></div>
<div class="foot">Generated by AEV $AppVersion (Azure Estate Viewer) from read-only Microsoft Graph and Azure data. Red = high-priority findings, amber = medium, green = none.</div>
</body></html>
"@
}
function Get-AevNotifications {
    param($Model, $Rules)
    $out = New-Object System.Collections.Generic.List[string]
    if (-not $Rules -or -not $Rules.Enabled -or -not $Model.Metrics) { return $out }
    $hist = @($Model.History)
    if ($hist.Count -lt 2) { return $out }
    $prev = $hist[-2].Metrics; $cur = $Model.Metrics
    function Num { param($o, $k) if ($o -and $null -ne $o.$k) { [double]$o.$k } else { $null } }
    $a = Num $prev 'SecureScorePct'; $b = Num $cur 'SecureScorePct'
    if ($null -ne $a -and $null -ne $b -and ($a - $b) -ge [double]$Rules.ScoreDrop) { $out.Add("Secure Score dropped from $a% to $b%") }
    $a = Num $prev 'GlobalAdmins'; $b = Num $cur 'GlobalAdmins'
    if ($Rules.NewGlobalAdmin -and $null -ne $a -and $null -ne $b -and $b -gt $a) { $out.Add("Global Admins went from $a to $b") }
    $a = Num $prev 'HighFindings'; $b = Num $cur 'HighFindings'
    if ($Rules.NewHigh -and $null -ne $a -and $null -ne $b -and $b -gt $a) { $out.Add("$($b - $a) new high-priority finding(s)") }
    $a = Num $prev 'MonthlyWaste'; $b = Num $cur 'MonthlyWaste'
    if ($Rules.WasteRise -and $a -and $null -ne $b -and $b -gt $a * 1.1) { $out.Add(('Monthly licence waste rose to {0}{1:N0}' -f $Model.Currency, $b)) }
    $a = Num $prev 'ExternalForwarding'; $b = Num $cur 'ExternalForwarding'
    if ($Rules.NewForwarding -and $null -ne $a -and $null -ne $b -and $b -gt $a) { $out.Add("New external mail forwarding rule(s): $a -> $b") }
    $a = Num $prev 'CisPct'; $b = Num $cur 'CisPct'
    if ($Rules.CisDrop -and $null -ne $a -and $null -ne $b -and $b -lt $a) { $out.Add("CIS benchmark score fell from $a% to $b%") }
    $out
}

$AzureCollectorScript = {
    param($sync, $cfg)
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $arm = 'https://management.azure.com'
    $errs = @{}
    function Invoke-Arm {
        param([string]$Path, [string]$Method = 'Get', $Body = $null)
        if ($cfg.Demo) { Start-Sleep -Milliseconds 40; return (Get-DemoArm $Path $Method $Body) }
        $uri = if ($Path -like 'https://*') { $Path } else { "$arm$Path" }
        $h = @{ Authorization = "Bearer $($cfg.Token)" }
        for ($attempt = 1; $attempt -le 4; $attempt++) {
            try {
                $p = @{ Method = $Method; Uri = $uri; Headers = $h; TimeoutSec = 120; UserAgent = "AEV/$($cfg.Version)" }
                if ($null -ne $Body) { $p['Body'] = ($Body | ConvertTo-Json -Depth 10 -Compress); $p['ContentType'] = 'application/json' }
                return Invoke-RestMethod @p
            }
            catch {
                $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch { }
                if (($code -eq 429 -or $code -ge 500) -and $attempt -lt 4) { Start-Sleep -Seconds (5 * $attempt); continue }
                $msg = $_.ErrorDetails.Message
                try { $j = $msg | ConvertFrom-Json; if ($j.error.message) { $msg = $j.error.message } } catch { }
                if (-not $msg) { $msg = $_.Exception.Message }
                throw "HTTP $code - $msg"
            }
        }
    }

    # Demo Azure estate (fictional). Shaped like ARM / Resource Graph responses.
    $AzDemo = @{ Data = $null }
    function New-AzDemoData {
        $rng = [System.Random]::new(4242)
        $now = [datetime]::UtcNow
        function Pick { param($Arr) $Arr[$rng.Next($Arr.Count)] }
        function Chance { param([double]$P) $rng.NextDouble() -lt $P }
        $subs = @(
            [pscustomobject]@{ subscriptionId = '11111111-1111-4111-8111-111111111111'; displayName = 'HBL-Prod-UKSouth'; state = 'Enabled' }
            [pscustomobject]@{ subscriptionId = '22222222-2222-4222-8222-222222222222'; displayName = 'HBL-Hybrid-Arc'; state = 'Enabled' }
            [pscustomobject]@{ subscriptionId = '33333333-3333-4333-8333-333333333333'; displayName = 'HBL-DevTest'; state = 'Enabled' }
            [pscustomobject]@{ subscriptionId = '44444444-4444-4444-8444-444444444444'; displayName = 'HBL-Connectivity'; state = 'Enabled' }
        )
        $D = @{ Subs = $subs }
        $D.Cost = @{ '11111111-1111-4111-8111-111111111111' = 18420.55; '22222222-2222-4222-8222-222222222222' = 2310.10; '33333333-3333-4333-8333-333333333333' = 3954.80; '44444444-4444-4444-8444-444444444444' = 6120.35 }
        $D.Types = @(@('microsoft.compute/disks', 96), @('microsoft.network/networkinterfaces', 61), @('microsoft.hybridcompute/machines', 64), @('microsoft.compute/virtualmachines', 38), @('microsoft.storage/storageaccounts', 27), @('microsoft.network/networksecuritygroups', 24), @('microsoft.keyvault/vaults', 9), @('microsoft.network/publicipaddresses', 11), @('microsoft.web/sites', 14), @('microsoft.sql/servers/databases', 12), @('microsoft.recoveryservices/vaults', 4), @('microsoft.network/virtualnetworks', 6) | ForEach-Object { [pscustomobject]@{ type = $_[0]; Count = $_[1] } })
        $loc = @('uksouth', 'uksouth', 'ukwest', 'westeurope')
        $D.Vms = @(1..38 | ForEach-Object {
                $sid = (Pick @($subs[0], $subs[0], $subs[2])).subscriptionId
                $name = ('hbl-{0}-{1:D2}' -f (Pick @('app', 'web', 'sql', 'file', 'avd', 'ctx', 'dc', 'print')), $_)
                [pscustomobject]@{ name = $name; resourceGroup = 'rg-' + ($name -replace '-\d+$', ''); subscriptionId = $sid; location = (Pick $loc); size = (Pick @('Standard_D4s_v5', 'Standard_D2s_v5', 'Standard_E8s_v5', 'Standard_B2ms')); os = $(if ($name -match 'sql|dc|file|print|ctx') { 'Windows' } else { Pick @('Windows', 'Linux') }); power = $(if ($_ -in 7, 19, 31) { 'VM stopped' } elseif (Chance 0.15) { 'VM deallocated' } else { 'VM running' }); id = "/subscriptions/$sid/resourceGroups/rg-demo/providers/Microsoft.Compute/virtualMachines/$name" }
            })
        $osList = @('Windows Server 2022 Datacenter', 'Windows Server 2022 Datacenter', 'Windows Server 2022 Standard', 'Windows Server 2019 Datacenter', 'Windows Server 2019 Standard', 'Windows Server 2016 Standard', 'Windows Server 2016 Datacenter', 'Windows Server 2012 R2 Standard', 'Windows Server 2025 Datacenter', 'Ubuntu 22.04', 'Red Hat Enterprise Linux 9.4')
        $sidArc = $subs[1].subscriptionId
        $D.Arc = @(1..64 | ForEach-Object {
                $os = Pick $osList
                if ($_ -in 3, 17) { $os = 'Windows Server 2012 R2 Standard' }
                if ($_ -in 5, 9, 22, 30, 41, 48, 55) { $os = 'Windows Server 2016 Standard' }
                $linux = $os -notmatch 'Windows'
                $role = if ($linux) { Pick @('web', 'proxy', 'mon', 'app') } else { Pick @('file', 'app', 'sql', 'dc', 'print', 'rds', 'mgmt', 'cert') }
                $name = ('{0}-{1}-{2:D2}' -f (Pick @('LON', 'LON', 'LON', 'MAN', 'EDI', 'DUB', 'SGP', 'DXB')), $role.ToUpper(), $_)
                $status = if ($_ -in 12, 27, 44) { 'Disconnected' } elseif ($_ -eq 59) { 'Expired' } else { 'Connected' }
                $agent = if ($_ -in 8, 33, 50, 61) { '1.39.02628.1214' } else { Pick @('1.49.03012.2010', '1.49.03012.2010', '1.48.02963.1950') }
                [pscustomobject]@{ name = $name; resourceGroup = 'rg-arc-' + $name.Substring(0, 3).ToLower(); subscriptionId = $sidArc; location = 'uksouth'; status = $status; os = $os; osSku = $os; osType = $(if ($linux) { 'linux' } else { 'windows' }); osVersion = $(if ($linux) { '5.15' } else { '10.0.' + (Pick @('17763', '20348', '14393', '26100')) }); lastChange = $now.AddDays(-1 * $(if ($status -eq 'Connected') { $rng.Next(30) } else { 8 + $rng.Next(40) })).ToString('o'); agent = $agent; domain = $(if ($linux) { '' } else { 'corp.harbourline.example' }); cores = (Pick @(2, 4, 4, 8, 16)); memGB = (Pick @(8, 16, 16, 32, 64)); cloud = $(if (Chance 0.1) { 'AWS' } else { 'N/A' }); id = "/subscriptions/$sidArc/resourceGroups/rg-arc/providers/Microsoft.HybridCompute/machines/$name" }
            })
        $ext = New-Object System.Collections.Generic.List[object]
        $patch = New-Object System.Collections.Generic.List[object]
        $esu = New-Object System.Collections.Generic.List[object]
        $sql = New-Object System.Collections.Generic.List[object]
        $k = 0
        foreach ($m in $D.Arc) {
            $k++
            $mid = $m.id.ToLower()
            $win = $m.osType -eq 'windows'
            if (-not ($k -in 14, 36, 52)) { $ext.Add([pscustomobject]@{ machineId = $mid; name = $(if ($win) { 'AzureMonitorWindowsAgent' } else { 'AzureMonitorLinuxAgent' }); state = $(if ($k -eq 21) { 'Failed' } else { 'Succeeded' }); publisher = 'Microsoft.Azure.Monitor'; extType = $(if ($win) { 'AzureMonitorWindowsAgent' } else { 'AzureMonitorLinuxAgent' }); version = '1.30' }) }
            if (-not ($k -in 6, 14, 29, 36, 47)) { $ext.Add([pscustomobject]@{ machineId = $mid; name = $(if ($win) { 'MDE.Windows' } else { 'MDE.Linux' }); state = $(if ($k -eq 38) { 'Failed' } else { 'Succeeded' }); publisher = 'Microsoft.Azure.AzureDefenderForServers'; extType = $(if ($win) { 'MDE.Windows' } else { 'MDE.Linux' }); version = '1.0' }) }
            if ($m.status -eq 'Connected') {
                $crit = if ($m.os -match '2012|2016') { $rng.Next(0, 4) } elseif (Chance 0.12) { $rng.Next(1, 3) } else { 0 }
                $patch.Add([pscustomobject]@{ machineId = $mid; critical = $crit; security = $(if (Chance 0.35) { $rng.Next(1, 6) } else { 0 }); other = $rng.Next(0, 9); rebootPending = (Chance 0.1); assessed = $now.AddHours(-1 * $rng.Next(2, 30)).ToString('o'); assessStatus = 'Succeeded' })
            }
            if ($m.os -match '2016') { $esu.Add([pscustomobject]@{ machineId = $mid; esu = $(if ($k -in 5, 22, 41) { 'Assigned' } else { 'NotAssigned' }); eligibility = 'Eligible' }) }
            elseif ($m.os -match '2012') { $esu.Add([pscustomobject]@{ machineId = $mid; esu = 'NotAssigned'; eligibility = 'Eligible' }) }
            elseif ($win) { $esu.Add([pscustomobject]@{ machineId = $mid; esu = ''; eligibility = 'Ineligible' }) }
            if ($m.name -match '-SQL-') { $sql.Add([pscustomobject]@{ name = "$($m.name)\MSSQLSERVER"; hostId = $mid; version = (Pick @('SQL Server 2019', 'SQL Server 2022', 'SQL Server 2016')); edition = (Pick @('Standard', 'Enterprise')); status = 'Connected'; license = (Pick @('PAYG', 'Paid', 'LicenseOnly')); subscriptionId = $sidArc; id = "$($m.id)/sqlinstance" }) }
        }
        $D.Ext = $ext.ToArray(); $D.Patch = $patch.ToArray(); $D.Esu = $esu.ToArray(); $D.Sql = $sql.ToArray()
        $D.Advisor = @(
            @('Cost', 'High', 'Right-size or shut down underutilised virtual machines', 'Resize to a smaller SKU', 'hbl-app-04', 6240),
            @('Cost', 'High', 'Buy reserved virtual machine instances to save money over pay-as-you-go', 'Purchase a 3-year reservation', 'HBL-Prod-UKSouth', 14800),
            @('Cost', 'Medium', 'Delete unattached managed disks', 'Delete the disk', 'disk-old-app-01', 410),
            @('Security', 'High', 'Machines should have vulnerability findings resolved', 'Remediate the findings', 'LON-FILE-05', $null),
            @('Security', 'High', 'Storage accounts should restrict network access', 'Configure firewall rules', 'sthblarchive01', $null),
            @('Security', 'Medium', 'Key vaults should have soft delete enabled', 'Enable soft delete', 'kv-hbl-legacy', $null),
            @('HighAvailability', 'Medium', 'Use Availability zones for better resiliency', 'Deploy across zones', 'hbl-sql-03', $null),
            @('HighAvailability', 'Medium', 'Enable Backups on your virtual machines', 'Enable backup', 'hbl-web-11', $null),
            @('OperationalExcellence', 'Low', 'Enable diagnostic settings on key vaults', 'Send logs to Log Analytics', 'kv-hbl-prod', $null),
            @('Performance', 'Low', 'Upgrade to Premium SSD for better performance', 'Change disk SKU', 'hbl-sql-02', $null)
        ) | ForEach-Object { [pscustomobject]@{ category = $_[0]; impact = $_[1]; problem = $_[2]; solution = $_[3]; resource = $_[4]; subscriptionId = $subs[0].subscriptionId; savings = $_[5]; currency = $(if ($_[5]) { 'GBP' } else { '' }) } }
        $D.Disks = @(1..6 | ForEach-Object { [pscustomobject]@{ name = "disk-orphan-$_"; resourceGroup = 'rg-legacy'; subscriptionId = $subs[(($_ % 2) * 2)].subscriptionId; location = 'uksouth'; sizeGB = (Pick @(128, 256, 512, 1024)); sku = (Pick @('Premium_LRS', 'StandardSSD_LRS')); id = "/subscriptions/x/resourceGroups/rg-legacy/providers/Microsoft.Compute/disks/disk-orphan-$_" } })
        $D.Pips = @(1..3 | ForEach-Object { [pscustomobject]@{ name = "pip-unused-$_"; resourceGroup = 'rg-network'; subscriptionId = $subs[3].subscriptionId; location = 'uksouth'; sku = 'Standard'; id = "/subscriptions/x/resourceGroups/rg-network/providers/Microsoft.Network/publicIPAddresses/pip-unused-$_" } })

        # ---- v1.1 demo Azure data ----
        $conn = @($D.Arc | Where-Object { $_.status -eq 'Connected' })
        $runs = New-Object System.Collections.Generic.List[object]
        $k = 0
        foreach ($m in $conn) {
            $k++
            if ($k % 9 -eq 0) { continue }
            foreach ($x in 1..(1 + $rng.Next(4))) {
                $failed = ($k % 13 -eq 0 -and $x -eq 1)
                $runs.Add([pscustomobject]@{ machineId = $m.id.ToLower(); start = $now.AddDays(-(($x - 1) * 7 + $rng.Next(3))).AddHours(-$rng.Next(12)).ToString('o'); status = $(if ($failed) { 'Failed' } elseif (Chance 0.08) { 'CompletedWithWarnings' } else { 'Succeeded' }); installed = $(if ($failed) { 0 } else { $rng.Next(1, 9) }); failed = $(if ($failed) { $rng.Next(1, 4) } else { 0 }); pending = $rng.Next(0, 2); reboot = (Pick @('Completed', 'NotNeeded', 'Required')); by = (Pick @('Platform', 'User')) })
            }
        }
        $D.PatchRuns = $runs.ToArray()
        $D.Mcfg = @(
            [pscustomobject]@{ id = "/subscriptions/$sidArc/resourcegroups/rg-patching/providers/microsoft.maintenance/maintenanceconfigurations/mc-servers-wave1"; name = 'mc-servers-wave1'; scope = 'InGuestPatch'; recur = '1Month Second Tuesday Offset4'; start = '2026-01-17 22:00'; duration = '03:55'; tz = 'GMT Standard Time'; subscriptionId = $sidArc }
            [pscustomobject]@{ id = "/subscriptions/$sidArc/resourcegroups/rg-patching/providers/microsoft.maintenance/maintenanceconfigurations/mc-servers-wave2"; name = 'mc-servers-wave2'; scope = 'InGuestPatch'; recur = '1Month Second Tuesday Offset11'; start = '2026-01-24 22:00'; duration = '03:55'; tz = 'GMT Standard Time'; subscriptionId = $sidArc }
            [pscustomobject]@{ id = "/subscriptions/$sidArc/resourcegroups/rg-patching/providers/microsoft.maintenance/maintenanceconfigurations/mc-domain-controllers"; name = 'mc-domain-controllers'; scope = 'InGuestPatch'; recur = '1Month Second Tuesday Offset5'; start = '2026-01-18 02:00'; duration = '02:00'; tz = 'GMT Standard Time'; subscriptionId = $sidArc }
        )
        $k = 0
        $D.Massign = @($conn | ForEach-Object { $k++; if ($k % 6 -ne 0) { [pscustomobject]@{ machineId = $_.id.ToLower(); cfg = $(if ($_.name -match '-DC-') { $D.Mcfg[2].id } elseif ($k % 2) { $D.Mcfg[0].id } else { $D.Mcfg[1].id }) } } })
        $k = 0
        $D.Backup = @(@($D.Vms | ForEach-Object { $k++; if ($k % 5 -ne 0) { [pscustomobject]@{ src = $_.id.ToLower(); item = $_.name; status = $(if ($k -in 6, 17) { 'Failed' } elseif ($k -eq 23) { 'CompletedWithWarnings' } else { 'Completed' }); last = $now.AddHours(-$rng.Next(4, 30)).ToString('o'); health = 'Passed'; vault = 'rsv-hbl-uks-prod'; policy = (Pick @('DefaultPolicy', 'Enhanced-Daily-30d', 'Enhanced-Daily-90d')); workload = 'VM' } } }) +
            @(1..3 | ForEach-Object { [pscustomobject]@{ src = "/subscriptions/x/sql/db$_"; item = "hbl-sql-0$_;MSSQLSERVER;PracticeDB$_"; status = 'Completed'; last = $now.AddHours(-3).ToString('o'); health = 'Passed'; vault = 'rsv-hbl-uks-prod'; policy = 'SQL-Hourly-Log'; workload = 'SQLDataBase' } }))
        $D.Resv = @(
            [pscustomobject]@{ properties = [pscustomobject]@{ displayName = 'RI-D4sv5-UKS-3yr'; reservedResourceType = 'VirtualMachines'; skuDescription = 'Standard_D4s_v5'; quantity = 12; expiryDateTime = $now.AddDays(410).ToString('o'); displayProvisioningState = 'Succeeded'; utilization = [pscustomobject]@{ aggregates = @([pscustomobject]@{ grain = 7; value = 96.4 }) } } }
            [pscustomobject]@{ properties = [pscustomobject]@{ displayName = 'RI-E8sv5-UKS-1yr'; reservedResourceType = 'VirtualMachines'; skuDescription = 'Standard_E8s_v5'; quantity = 4; expiryDateTime = $now.AddDays(38).ToString('o'); displayProvisioningState = 'Succeeded'; utilization = [pscustomobject]@{ aggregates = @([pscustomobject]@{ grain = 7; value = 61.2 }) } } }
            [pscustomobject]@{ properties = [pscustomobject]@{ displayName = 'RI-SQL-MI-GP-1yr'; reservedResourceType = 'SqlDatabases'; skuDescription = 'SQL MI General Purpose 8 vCore'; quantity = 1; expiryDateTime = $now.AddDays(190).ToString('o'); displayProvisioningState = 'Succeeded'; utilization = [pscustomobject]@{ aggregates = @([pscustomobject]@{ grain = 7; value = 100 }) } } }
        )
        $D.Plans = @([pscustomobject]@{ properties = [pscustomobject]@{ displayName = 'SP-Compute-3yr'; commitment = [pscustomobject]@{ currencyCode = 'GBP'; amount = 4.5; grain = 'Hourly' }; expiryDateTime = $now.AddDays(800).ToString('o'); displayProvisioningState = 'Succeeded'; utilization = [pscustomobject]@{ aggregates = @([pscustomobject]@{ grain = 7; value = 88.7 }) } } })
        $D.CostMonthly = @{}
        foreach ($sb in $subs) {
            $base = [double]$D.Cost[$sb.subscriptionId] * 1.35
            $D.CostMonthly[$sb.subscriptionId] = @(5..0 | ForEach-Object { $mo = (Get-Date -Day 1).Date.AddMonths(-$_); $f = if ($_ -eq 0) { $now.Day / [datetime]::DaysInMonth($now.Year, $now.Month) } else { 1 }; , @([math]::Round($base * (0.86 + (5 - $_) * 0.03 + $rng.NextDouble() * 0.05) * $f, 2), $mo.ToString('yyyy-MM-ddT00:00:00'), 'GBP') })
        }
        $D.PolicyAssign = @(@('mcsb', 'Microsoft cloud security benchmark', 'Default'), @('iso27001', 'ISO 27001:2013', 'DoNotEnforce'), @('allowed-locations', 'Allowed locations (UK and EU)', 'Default'), @('require-tags', 'Require owner tag on resource groups', 'Default'), @('deploy-ama', 'Deploy Azure Monitor Agent to Arc servers', 'Default'), @('vm-backup', 'Configure backup on VMs with tag', 'Default') | ForEach-Object { [pscustomobject]@{ id = "/subscriptions/$($subs[0].subscriptionId)/providers/microsoft.authorization/policyassignments/$($_[0])"; displayName = $_[1]; enforcement = $_[2]; scope = "/subscriptions/$($subs[0].subscriptionId)" } })
        $D.PolicyStates = @($D.PolicyAssign | ForEach-Object { $nc = switch -Regex ($_.displayName) { 'benchmark' { 148 } 'ISO' { 96 } 'locations' { 0 } 'tag' { 23 } 'Monitor' { 9 } default { 7 } }; [pscustomobject]@{ assignment = $_.id; NonCompliant = $nc; Compliant = 220 + $rng.Next(400); Resources = 300 + $rng.Next(200) } })
        $D.Vaults = @(@('kv-hbl-prod', $true), @('kv-hbl-apps', $true), @('kv-hbl-certs', $true), @('kv-hbl-legacy', $false), @('kv-hbl-dev', $false), @('kv-hbl-arc', $true) | ForEach-Object { [pscustomobject]@{ name = $_[0]; id = "/subscriptions/$($subs[0].subscriptionId)/resourceGroups/rg-security/providers/Microsoft.KeyVault/vaults/$($_[0])"; resourceGroup = 'rg-security'; subscriptionId = $subs[0].subscriptionId; softDelete = $true; purge = $_[1]; rbac = $_[1]; publicAccess = $(if ($_[1]) { 'Disabled' } else { 'Enabled' }) } })
        $D.Secrets = @{}
        $secNames = @('sql-admin-password', 'graph-client-secret', 'docusign-api-key', 'wildcard-harbourline-example', 'sftp-key', 'storage-connection', 'intapp-integration', 'smtp-relay', 'workday-sso-cert', 'backup-encryption-key')
        foreach ($v in $D.Vaults) {
            $D.Secrets[$v.id.ToLower()] = @(1..(3 + $rng.Next(5)) | ForEach-Object { $nm = Pick $secNames; $days = Pick @(-3, 9, 21, 45, 120, 200, 365, $null, $null); [pscustomobject]@{ name = $nm; properties = [pscustomobject]@{ contentType = $(if ($nm -match 'cert|wildcard') { 'application/x-pkcs12' } else { '' }); attributes = [pscustomobject]@{ enabled = $true; exp = $(if ($null -ne $days) { [DateTimeOffset]::new($now.AddDays($days)).ToUnixTimeSeconds() } else { $null }) } } } } | Group-Object name | ForEach-Object { $_.Group[0] })
        }
        $tagTypes = @('microsoft.storage/storageaccounts', 'microsoft.web/sites', 'microsoft.network/publicipaddresses', 'microsoft.compute/virtualmachines', 'microsoft.keyvault/vaults', 'microsoft.sql/servers/databases', 'microsoft.network/networksecuritygroups', 'microsoft.hybridcompute/machines')
        $D.Untagged = @(1..142 | ForEach-Object { $tt = Pick $tagTypes; $sb = Pick $subs; [pscustomobject]@{ name = ('{0}-{1:D3}' -f ($tt -split '/')[-1].Substring(0, 4), $_); type = $tt; resourceGroup = (Pick @('rg-app', 'rg-legacy', 'rg-dev-sandbox', 'rg-network', 'rg-arc-lon')); subscriptionId = $sb.subscriptionId; id = "/subscriptions/$($sb.subscriptionId)/resourceGroups/rg/providers/$tt/x$_"; tk = $(if (Chance 0.5) { '["owner"]' } elseif (Chance 0.3) { '["costcentre"]' } else { '["environment"]' }) } })
        $pubVms = @($D.Vms | Select-Object -First 5)
        $D.Nics = @($pubVms | ForEach-Object { [pscustomobject]@{ nic = "$($_.name)-nic"; vmId = $_.id.ToLower(); pipId = "/subscriptions/x/resourcegroups/rg/providers/microsoft.network/publicipaddresses/$($_.name)-pip"; nsgId = $(if ($_.name -match 'web') { '/subscriptions/x/resourcegroups/rg-network/providers/microsoft.network/networksecuritygroups/nsg-web' } else { '/subscriptions/x/resourcegroups/rg-network/providers/microsoft.network/networksecuritygroups/nsg-mgmt-legacy' }); subscriptionId = $subs[0].subscriptionId } })
        $D.NsgRules = @(
            [pscustomobject]@{ nsg = 'nsg-mgmt-legacy'; nsgId = '/subscriptions/x/resourcegroups/rg-network/providers/microsoft.network/networksecuritygroups/nsg-mgmt-legacy'; rule = 'Allow-RDP-Any'; port = '3389'; ports = '[]'; priority = 100; subscriptionId = $subs[0].subscriptionId; resourceGroup = 'rg-network' }
            [pscustomobject]@{ nsg = 'nsg-mgmt-legacy'; nsgId = '/subscriptions/x/resourcegroups/rg-network/providers/microsoft.network/networksecuritygroups/nsg-mgmt-legacy'; rule = 'Allow-SSH-Temp'; port = '22'; ports = '[]'; priority = 110; subscriptionId = $subs[0].subscriptionId; resourceGroup = 'rg-network' }
            [pscustomobject]@{ nsg = 'nsg-web'; nsgId = '/subscriptions/x/resourcegroups/rg-network/providers/microsoft.network/networksecuritygroups/nsg-web'; rule = 'Allow-HTTPS'; port = '443'; ports = '[]'; priority = 100; subscriptionId = $subs[0].subscriptionId; resourceGroup = 'rg-network' }
            [pscustomobject]@{ nsg = 'nsg-devtest'; nsgId = '/subscriptions/x/resourcegroups/rg-dev/providers/microsoft.network/networksecuritygroups/nsg-devtest'; rule = 'Allow-All-Dev'; port = '*'; ports = '[]'; priority = 4000; subscriptionId = $subs[2].subscriptionId; resourceGroup = 'rg-dev' }
            [pscustomobject]@{ nsg = 'nsg-sql'; nsgId = '/subscriptions/x/resourcegroups/rg-data/providers/microsoft.network/networksecuritygroups/nsg-sql'; rule = 'Allow-SQL-Partner'; port = ''; ports = '["1433","1434"]'; priority = 200; subscriptionId = $subs[0].subscriptionId; resourceGroup = 'rg-data' }
        )
        $D.Mdc = @([pscustomobject]@{ subscriptionId = $subs[0].subscriptionId; pct = 71.4 }, [pscustomobject]@{ subscriptionId = $subs[1].subscriptionId; pct = 58.2 }, [pscustomobject]@{ subscriptionId = $subs[2].subscriptionId; pct = 46.9 }, [pscustomobject]@{ subscriptionId = $subs[3].subscriptionId; pct = 80.3 })
        $D
    }
    function Get-DemoArm {
        param([string]$Path, [string]$Method, $Body)
        if (-not $AzDemo.Data) {
            try { $AzDemo.Data = New-AzDemoData }
            catch { throw "The demo Azure data could not be built: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))" }
        }
        $D = $AzDemo.Data
        if ($Path -match '^/subscriptions\?') { return [pscustomobject]@{ value = @($D.Subs) } }
        if ($Path -like '/providers/Microsoft.Capacity/reservations*') { return [pscustomobject]@{ value = @($D.Resv) } }
        if ($Path -like '/providers/Microsoft.BillingBenefits/savingsPlans*') { return [pscustomobject]@{ value = @($D.Plans) } }
        if ($Path -match '^(/subscriptions/.+/vaults/[^/]+)/secrets\?') { return [pscustomobject]@{ value = @($D.Secrets[$Matches[1].ToLower()]) } }
        if ($Path -match '^/subscriptions/([^/]+)/providers/Microsoft\.CostManagement' -and "$($Body.dataset.granularity)" -eq 'Monthly') {
            return [pscustomobject]@{ properties = [pscustomobject]@{ columns = @([pscustomobject]@{ name = 'Cost' }, [pscustomobject]@{ name = 'BillingMonth' }, [pscustomobject]@{ name = 'Currency' }); rows = @($D.CostMonthly[$Matches[1]]) } }
        }
        if ($Path -match '^/subscriptions/([^/]+)/providers/Microsoft\.CostManagement') {
            $c = $D.Cost[$Matches[1]]
            return [pscustomobject]@{ properties = [pscustomobject]@{ rows = @(, @($c, 'GBP')) } }
        }
        if ($Path -like '*Microsoft.ResourceGraph*') {
            $q = "$($Body.query)"
            $rows = switch -Regex ($q) {
                'bag_keys' { $D.Untagged; break }
                'patchinstallationresults' { $D.PatchRuns; break }
                'maintenanceconfigurations' { $D.Mcfg; break }
                'configurationassignments' { $D.Massign; break }
                'protecteditems' { $D.Backup; break }
                'policystates' { $D.PolicyStates; break }
                'policyassignments' { $D.PolicyAssign; break }
                'keyvault/vaults' { $D.Vaults; break }
                'networksecuritygroups' { $D.NsgRules; break }
                'networkinterfaces' { $D.Nics; break }
                'summarize Count=count\(\) by type' { $D.Types; break }
                'machines/extensions' { $D.Ext; break }
                'patchassessmentresults' { $D.Patch; break }
                'licenseprofiles' { $D.Esu; break }
                'sqlserverinstances' { $D.Sql; break }
                "hybridcompute/machines'" { $D.Arc; break }
                'virtualmachines' { $D.Vms; break }
                'AdvisorResources' { $D.Advisor; break }
                'compute/disks' { $D.Disks; break }
                'publicipaddresses' { $D.Pips; break }
                'securescores' { $D.Mdc; break }
                default { @() }
            }
            return [pscustomobject]@{ data = @($rows); '$skipToken' = $null }
        }
        throw 'HTTP 404 - Not available in the demo tenant'
    }
    function Invoke-Arg {
        param([string]$Query, [string[]]$Subs)
        $rows = New-Object System.Collections.Generic.List[object]
        $skip = $null
        do {
            $body = @{ subscriptions = $Subs; query = $Query; options = @{ '$top' = 1000; resultFormat = 'objectArray' } }
            if ($skip) { $body.options['$skipToken'] = $skip }
            $r = Invoke-Arm '/providers/Microsoft.ResourceGraph/resources?api-version=2022-10-01' 'Post' $body
            foreach ($x in @($r.data)) { if ($null -ne $x) { $rows.Add($x) } }
            $skip = $r.'$skipToken'
        } while ($skip -and $rows.Count -lt 20000)
        , $rows.ToArray()
    }
    function Step {
        param([string]$Name, [scriptblock]$Block)
        $sync.Status = "Azure: $Name..."
        try { $r = & $Block; return $r } catch { $errs[$Name] = "$($_.Exception.Message)"; return }
    }
    function Pct { param($a, $b) if ($b) { [math]::Round(100.0 * $a / $b, 1) } else { 0 } }
    function ConvertTo-WordsLocal { param($Text) $x = "$Text" -creplace '(?<=[a-z])(?=[A-Z])', ' '; if ($x) { $x.Substring(0, 1).ToUpper() + $x.Substring(1) } else { '' } }
    function Tile { param($Title, $Value, $Sub = '', $State = 'info') [pscustomobject]@{ Title = $Title; Value = "$Value"; Sub = $Sub; State = $State; Target = '' } }

    try {
        $subsRaw = Step 'Subscriptions' { (Invoke-Arm '/subscriptions?api-version=2022-12-01').value }
        $subs = @($subsRaw | Where-Object { $_ -and $_.state -eq 'Enabled' })
        if (-not $subs.Count) { throw 'This account cannot see any enabled Azure subscriptions.' }
        $subIds = @($subs | ForEach-Object { "$($_.subscriptionId)" })
        $subName = @{}; foreach ($s in $subs) { $subName["$($s.subscriptionId)"] = $s.displayName }

        $types = @(Step 'Resource types' { Invoke-Arg 'Resources | summarize Count=count() by type | order by Count desc' $subIds })
        $vms = @(Step 'Virtual machines' { Invoke-Arg "Resources | where type =~ 'microsoft.compute/virtualmachines' | extend power=tostring(properties.extended.instanceView.powerState.displayStatus), size=tostring(properties.hardwareProfile.vmSize), os=tostring(properties.storageProfile.osDisk.osType) | project name, resourceGroup, subscriptionId, location, size, os, power, id" $subIds })
        $arc = @(Step 'Arc servers' { Invoke-Arg "Resources | where type =~ 'microsoft.hybridcompute/machines' | project name, resourceGroup, subscriptionId, location, status=tostring(properties.status), os=tostring(properties.osName), osSku=tostring(properties.osSku), osType=tolower(tostring(properties.osType)), osVersion=tostring(properties.osVersion), lastChange=tostring(properties.lastStatusChange), agent=tostring(properties.agentVersion), domain=tostring(properties.domainName), cores=toint(properties.detectedProperties.coreCount), memGB=todouble(properties.detectedProperties.totalPhysicalMemoryInGigabytes), cloud=tostring(properties.detectedProperties.cloudprovider), id" $subIds })
        $advisor = @(Step 'Advisor' { Invoke-Arg "AdvisorResources | where type == 'microsoft.advisor/recommendations' | extend category=tostring(properties.category), impact=tostring(properties.impact), problem=tostring(properties.shortDescription.problem), solution=tostring(properties.shortDescription.solution), resource=tostring(properties.impactedValue), savings=todouble(properties.extendedProperties.annualSavingsAmount), currency=tostring(properties.extendedProperties.savingsCurrency) | project category, impact, problem, solution, resource, subscriptionId, savings, currency" $subIds })
        $disks = @(Step 'Unattached disks' { Invoke-Arg "Resources | where type =~ 'microsoft.compute/disks' and tostring(properties.diskState) =~ 'Unattached' | project name, resourceGroup, subscriptionId, location, sizeGB=toint(properties.diskSizeGB), sku=tostring(sku.name), id" $subIds })
        $pips = @(Step 'Unused public IPs' { Invoke-Arg "Resources | where type =~ 'microsoft.network/publicipaddresses' and isnull(properties.ipConfiguration) and isnull(properties.natGateway) | project name, resourceGroup, subscriptionId, location, sku=tostring(sku.name), id" $subIds })
        $mdc = @(Step 'Defender for Cloud' { Invoke-Arg "SecurityResources | where type == 'microsoft.security/securescores' | extend pct=round(todouble(properties.score.percentage)*100, 1) | project subscriptionId, pct" $subIds })

        $cost = @{}; $costCurrency = ''
        foreach ($sid in ($subIds | Select-Object -First 25)) {
            $sync.Status = "Azure: cost for $($subName[$sid])..."
            try {
                $body = @{ type = 'ActualCost'; timeframe = 'MonthToDate'; dataset = @{ granularity = 'None'; aggregation = @{ totalCost = @{ name = 'Cost'; function = 'Sum' } } } }
                $r = Invoke-Arm "/subscriptions/$sid/providers/Microsoft.CostManagement/query?api-version=2023-03-01" 'Post' $body
                $row = @($r.properties.rows)[0]
                if ($row) { $cost[$sid] = [math]::Round([double]$row[0], 2); if (-not $costCurrency) { $costCurrency = "$($row[1])" } } else { $cost[$sid] = 0 }
            }
            catch { $errs['Cost'] = "$($_.Exception.Message)" }
        }

        $mdcBySub = @{}; foreach ($x in $mdc) { $mdcBySub["$($x.subscriptionId)"] = $x.pct }
        $subRows = @($subs | ForEach-Object {
                $sid = "$($_.subscriptionId)"
                [pscustomobject]@{
                    Subscription = $_.displayName; SubscriptionId = $sid; State = $_.state
                    CostMonthToDate = $(if ($cost.ContainsKey($sid)) { $cost[$sid] } else { $null }); Currency = $costCurrency
                    DefenderScore = $mdcBySub[$sid]
                    _Link = "https://portal.azure.com/#@/resource/subscriptions/$sid/overview"
                }
            } | Sort-Object CostMonthToDate -Descending)
        $vmRows = @($vms | ForEach-Object {
                [pscustomobject]@{ VM = $_.name; Power = ($_.power -replace '^VM ', ''); Size = $_.size; OS = $_.os; Location = $_.location; ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" }
            } | Sort-Object Power, VM)
        $arcRows = @($arc | ForEach-Object {
                [pscustomobject]@{ Server = $_.name; Status = $_.status; OS = $_.os; Version = $_.osVersion; Agent = $_.agent; LastChange = $_.lastChange; ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" }
            } | Sort-Object Status, Server)
        $advRows = @($advisor | ForEach-Object {
                [pscustomobject]@{ Severity = $_.impact; Category = $_.category; Recommendation = $_.problem; Solution = $_.solution; Resource = $_.resource; Subscription = $subName["$($_.subscriptionId)"]; AnnualSavings = $(if ($_.savings) { [math]::Round([double]$_.savings, 0) } else { $null }); Currency = $_.currency }
            } | Sort-Object @{ e = { @{ High = 0; Medium = 1; Low = 2 }["$($_.Severity)"] } }, Category)
        $diskRows = @($disks | ForEach-Object { [pscustomobject]@{ Disk = $_.name; SizeGB = $_.sizeGB; Sku = $_.sku; Location = $_.location; ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" } })
        $pipRows = @($pips | ForEach-Object { [pscustomobject]@{ PublicIp = $_.name; Sku = $_.sku; Location = $_.location; ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" } })
        $typeRows = @($types | Select-Object -First 40 | ForEach-Object { [pscustomobject]@{ ResourceType = $_.type; Count = [int]$_.Count } })

        $running = @($vmRows | Where-Object { $_.Power -eq 'running' }).Count
        $stoppedBilled = @($vmRows | Where-Object { $_.Power -eq 'stopped' })
        $arcDisconnected = @($arcRows | Where-Object { $_.Status -ne 'Connected' })
        $advHigh = @($advRows | Where-Object { $_.Severity -eq 'High' })
        $advSavings = [math]::Round((($advRows | Where-Object { $_.AnnualSavings } | Measure-Object AnnualSavings -Sum).Sum), 0)
        $totalCost = [math]::Round((($subRows | Where-Object { $null -ne $_.CostMonthToDate } | Measure-Object CostMonthToDate -Sum).Sum), 0)
        $mdcAvg = if ($mdc.Count) { [math]::Round((($mdc | Measure-Object pct -Average).Average), 1) } else { $null }
        $resCount = ($typeRows | Measure-Object Count -Sum).Sum

        $tiles = @(
            (Tile 'Month-to-date cost' $(if ($cost.Count) { '{0} {1:N0}' -f $costCurrency, $totalCost } else { 'n/a' }) "across $($cost.Count) subscription(s)" $(if ($cost.Count) { 'info' } else { 'na' }))
            (Tile 'Subscriptions' $subs.Count "$resCount resources" 'info')
            (Tile 'Virtual machines' $vmRows.Count "$running running, $($stoppedBilled.Count) stopped but still billed" $(if ($stoppedBilled.Count) { 'warn' } else { 'info' }))
            ((Tile 'Arc servers' $arcRows.Count "$($arcDisconnected.Count) not connected - see the Servers page" $(if ($arcDisconnected.Count) { 'warn' } else { 'good' })) | ForEach-Object { $_.Target = 'Servers'; $_ })
            (Tile 'Advisor recommendations' $advRows.Count "$($advHigh.Count) high impact" $(if ($advHigh.Count) { 'warn' } else { 'good' }))
            (Tile 'Advisor savings' $(if ($advSavings) { '{0:N0}/yr' -f $advSavings } else { '-' }) 'estimated by Azure Advisor' $(if ($advSavings) { 'warn' } else { 'good' }))
            (Tile 'Orphaned resources' ($diskRows.Count + $pipRows.Count) "$($diskRows.Count) disks, $($pipRows.Count) public IPs" $(if ($diskRows.Count + $pipRows.Count) { 'warn' } else { 'good' }))
            (Tile 'Defender for Cloud' $(if ($null -ne $mdcAvg) { "$mdcAvg%" } else { 'n/a' }) 'average secure score' $(if ($null -eq $mdcAvg) { 'na' } elseif ($mdcAvg -ge 70) { 'good' } elseif ($mdcAvg -ge 50) { 'warn' } else { 'bad' }))
        )
        function Sec { param($Key, $Title, $Rows, $Desc = '', $ErrKey = '') [pscustomobject]@{ Key = $Key; Title = $Title; Description = $Desc; Rows = @($Rows | Where-Object { $_ }); Error = $(if ($ErrKey -and $errs.ContainsKey($ErrKey)) { "$ErrKey - $($errs[$ErrKey])" } else { '' }) } }
        $sections = @(
            (Sec 'AzSubscriptions' 'Subscriptions' $subRows 'Month-to-date actual cost from Cost Management.' 'Cost')
            (Sec 'AzAdvisor' 'Advisor recommendations' $advRows '' 'Advisor')
            (Sec 'AzVms' 'Virtual machines' $vmRows '"Stopped" VMs are still billed for compute - deallocate them instead.' 'Virtual machines')
            (Sec 'AzDisks' 'Unattached managed disks' $diskRows '' 'Unattached disks')
            (Sec 'AzPips' 'Unused public IP addresses' $pipRows '' 'Unused public IPs')
            (Sec 'AzTypes' 'Resources by type' $typeRows '' 'Resource types')
        )

        # ---- Servers (Azure Arc): extensions, patching, ESU, SQL -----------------------------------
        $arcExt = @(Step 'Arc extensions' { Invoke-Arg "Resources | where type =~ 'microsoft.hybridcompute/machines/extensions' | extend machineId=tolower(substring(id, 0, indexof(tolower(id), '/extensions/'))) | project machineId, name, state=tostring(properties.provisioningState), publisher=tostring(properties.publisher), extType=tostring(properties.type), version=tostring(properties.typeHandlerVersion)" $subIds })
        $arcPatch = @(Step 'Arc patch assessment' { Invoke-Arg "PatchAssessmentResources | where type =~ 'microsoft.hybridcompute/machines/patchassessmentresults' | extend machineId=tolower(substring(id, 0, indexof(tolower(id), '/patchassessmentresults/'))), c=properties.availablePatchCountByClassification | project machineId, critical=toint(c.critical), security=toint(c.security), other=toint(c.other)+toint(c.updateRollup)+toint(c.featurePack)+toint(c.servicePack)+toint(c.definition)+toint(c.tools)+toint(c.updates), rebootPending=tobool(properties.rebootPending), assessed=tostring(properties.lastModifiedDateTime), assessStatus=tostring(properties.status)" $subIds })
        $arcEsu = @(Step 'Arc ESU' { Invoke-Arg "Resources | where type =~ 'microsoft.hybridcompute/machines/licenseprofiles' | extend machineId=tolower(substring(id, 0, indexof(tolower(id), '/licenseprofiles/'))) | project machineId, esu=tostring(properties.esuProfile.licenseAssignmentState), eligibility=tostring(properties.esuProfile.esuEligibility)" $subIds })
        $arcSql = @(Step 'Arc SQL Server' { Invoke-Arg "Resources | where type =~ 'microsoft.azurearcdata/sqlserverinstances' | project name, hostId=tolower(tostring(properties.containerResourceId)), version=tostring(properties.version), edition=tostring(properties.edition), status=tostring(properties.status), license=tostring(properties.licenseType), subscriptionId, id" $subIds })

        $extByMachine = @{}
        foreach ($x in $arcExt) { $k = "$($x.machineId)"; if (-not $extByMachine.ContainsKey($k)) { $extByMachine[$k] = New-Object System.Collections.Generic.List[object] }; $extByMachine[$k].Add($x) }
        $patchByMachine = @{}; foreach ($x in $arcPatch) { $patchByMachine["$($x.machineId)"] = $x }
        $esuByMachine = @{}; foreach ($x in $arcEsu) { $esuByMachine["$($x.machineId)"] = $x }
        $sqlByMachine = @{}; foreach ($x in $arcSql) { $sqlByMachine["$($x.hostId)"] = 1 + [int]$sqlByMachine["$($x.hostId)"] }

        $agentVersions = @($arc | ForEach-Object { try { [version]("$($_.agent)" -replace '[^\d\.].*$', '') } catch { $null } } | Where-Object { $_ })
        $newestAgent = $agentVersions | Sort-Object -Descending | Select-Object -First 1
        function Get-ServerSupport {
            param([string]$Os)
            if ($Os -notmatch 'Windows') { return '' }
            if ($Os -match '2008') { return 'Out of support' }
            if ($Os -match '2012') { return 'Out of support (ESU ended Oct 2026)' }
            if ($Os -match '2016') { return 'Ends 12 Jan 2027' }
            if ($Os -match '2019') { return 'Ends 9 Jan 2029' }
            if ($Os -match '2022') { return 'Ends 14 Oct 2031' }
            if ($Os -match '2025') { return 'Ends Nov 2034' }
            ''
        }
        $serverRows = @($arc | ForEach-Object {
                $mid = "$($_.id)".ToLower()
                $exts = @($extByMachine[$mid] | Where-Object { $_ })
                $pt = $patchByMachine[$mid]
                $esu = $esuByMachine[$mid]
                $osName = if ($_.osSku) { "$($_.osSku)" } else { "$($_.os)" }
                $isWin = ("$($_.osType)" -eq 'windows') -or ($osName -match 'Windows')
                $agentV = $null; try { $agentV = [version]("$($_.agent)" -replace '[^\d\.].*$', '') } catch { }
                $outdated = $false
                if ($agentV -and $newestAgent) { $outdated = ($agentV.Major -lt $newestAgent.Major) -or ($agentV.Major -eq $newestAgent.Major -and $agentV.Minor -le ($newestAgent.Minor - 3)) }
                [pscustomobject]@{
                    Server         = $_.name
                    Status         = $_.status
                    OS             = $osName
                    Family         = $(if ($isWin) { 'Windows' } else { 'Linux' })
                    Support        = (Get-ServerSupport $osName)
                    ESU            = $(if ($esu -and $esu.esu) { if ($esu.esu -match 'Assigned') { 'Enabled' } else { ConvertTo-WordsLocal $esu.esu } } elseif ($esu -and $esu.eligibility -match '^Eligible') { 'Eligible, not enabled' } else { '' })
                    Critical       = $(if ($pt) { [int]$pt.critical } else { $null })
                    Security       = $(if ($pt) { [int]$pt.security } else { $null })
                    OtherUpdates   = $(if ($pt) { [int]$pt.other } else { $null })
                    RebootPending  = $(if ($pt) { [bool]$pt.rebootPending } else { $null })
                    LastAssessed   = $(if ($pt -and $pt.assessed) { ([datetime]$pt.assessed).ToString('yyyy-MM-dd HH:mm') } else { '' })
                    Monitoring     = [bool](@($exts | Where-Object { $_.extType -match 'AzureMonitor(Windows|Linux)Agent' -and $_.state -eq 'Succeeded' }).Count)
                    Defender       = [bool](@($exts | Where-Object { $_.extType -match '^MDE\.(Windows|Linux)$' -and $_.state -eq 'Succeeded' }).Count)
                    FailedExtensions = @($exts | Where-Object { $_.state -eq 'Failed' }).Count
                    SqlInstances   = [int]$sqlByMachine[$mid]
                    Agent          = $_.agent
                    AgentOutdated  = $outdated
                    Cores          = $_.cores
                    MemoryGB       = $(if ($_.memGB) { [math]::Round([double]$_.memGB, 0) } else { $null })
                    Domain         = $_.domain
                    Cloud          = $_.cloud
                    Location       = $_.location
                    ResourceGroup  = $_.resourceGroup
                    Subscription   = $subName["$($_.subscriptionId)"]
                    LastChange     = $(if ($_.lastChange) { try { ([datetime]$_.lastChange).ToString('yyyy-MM-dd HH:mm') } catch { "$($_.lastChange)" } } else { '' })
                    _Link          = "https://portal.azure.com/#@/resource$($_.id)/overview"
                }
            } | Sort-Object @{ e = { $_.Status -eq 'Connected' } }, Server)
        $extFailRows = @($arcExt | Where-Object { $_.state -eq 'Failed' } | ForEach-Object {
                [pscustomobject]@{ Server = (("$($_.machineId)" -split '/')[-1]); Extension = $_.name; Type = $_.extType; Version = $_.version; State = $_.state }
            })
        $sqlRows = @($arcSql | ForEach-Object {
                [pscustomobject]@{ Instance = $_.name; Host = (("$($_.hostId)" -split '/')[-1]); Version = $_.version; Edition = $_.edition; License = $_.license; Status = $_.status; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)/overview" }
            })

        $srvConnected = @($serverRows | Where-Object { $_.Status -eq 'Connected' })
        $srvDisconnected = @($serverRows | Where-Object { $_.Status -ne 'Connected' })
        $srvCritical = @($serverRows | Where-Object { $_.Critical -gt 0 })
        $srvSecurity = @($serverRows | Where-Object { $_.Security -gt 0 })
        $srvReboot = @($serverRows | Where-Object { $_.RebootPending })
        $srvAssessed = @($serverRows | Where-Object { $null -ne $_.Critical })
        $srv2012 = @($serverRows | Where-Object { $_.Support -like 'Out of support*' })
        $srv2016NoEsu = @($serverRows | Where-Object { $_.Support -like 'Ends 12 Jan 2027' -and $_.ESU -ne 'Enabled' })
        $srv2016 = @($serverRows | Where-Object { $_.Support -like 'Ends 12 Jan 2027' })
        $srvNoMon = @($srvConnected | Where-Object { -not $_.Monitoring })
        $srvNoMde = @($srvConnected | Where-Object { -not $_.Defender })
        $srvOutdated = @($serverRows | Where-Object { $_.AgentOutdated })
        $srvExtFail = @($serverRows | Where-Object { $_.FailedExtensions -gt 0 })

        $srvTiles = @(
            (Tile 'Arc servers' $serverRows.Count "$(@($serverRows | Where-Object { $_.Family -eq 'Windows' }).Count) Windows, $(@($serverRows | Where-Object { $_.Family -eq 'Linux' }).Count) Linux" 'info')
            (Tile 'Connected' $(if ($serverRows.Count) { '{0:N0}%' -f (Pct $srvConnected.Count $serverRows.Count) } else { '-' }) "$($srvDisconnected.Count) disconnected or expired" $(if ($srvDisconnected.Count) { 'warn' } else { 'good' }))
            (Tile 'Missing critical updates' $srvCritical.Count "servers, $($srvSecurity.Count) missing security updates" $(if ($srvCritical.Count) { 'bad' } elseif ($srvSecurity.Count) { 'warn' } else { 'good' }))
            (Tile 'Reboot pending' $srvReboot.Count "of $($srvAssessed.Count) assessed servers" $(if ($srvReboot.Count) { 'warn' } else { 'good' }))
            (Tile 'Out of support' $srv2012.Count 'Windows Server 2012 and older' $(if ($srv2012.Count) { 'bad' } else { 'good' }))
            (Tile 'Server 2016 ESU' $(if ($srv2016.Count) { "$($srv2016.Count - $srv2016NoEsu.Count)/$($srv2016.Count)" } else { '-' }) 'ESU enabled - support ends 12 Jan 2027' $(if ($srv2016NoEsu.Count) { 'warn' } else { 'good' }))
            (Tile 'Monitoring agent' $(if ($srvConnected.Count) { '{0:N0}%' -f (Pct ($srvConnected.Count - $srvNoMon.Count) $srvConnected.Count) } else { '-' }) "$($srvNoMon.Count) connected servers without AMA" $(if ($srvNoMon.Count) { 'warn' } else { 'good' }))
            (Tile 'Defender extension' $(if ($srvConnected.Count) { '{0:N0}%' -f (Pct ($srvConnected.Count - $srvNoMde.Count) $srvConnected.Count) } else { '-' }) "$($srvNoMde.Count) without the MDE extension" $(if ($srvNoMde.Count) { 'warn' } else { 'good' }))
            (Tile 'Agent out of date' $srvOutdated.Count "newest seen: $newestAgent" $(if ($srvOutdated.Count) { 'warn' } else { 'good' }))
            (Tile 'SQL Server instances' $sqlRows.Count 'discovered by Azure Arc' 'info')
        )
        $statusSegs = @($serverRows | Group-Object Status | Sort-Object Count -Descending | ForEach-Object {
                [pscustomobject]@{ Label = $(if ($_.Name) { $_.Name } else { 'Unknown' }); Value = $_.Count; Key = $(switch ($_.Name) { 'Connected' { 'Good' } 'Disconnected' { 'Bad' } 'Expired' { 'Warn' } default { 'Na' } }) }
            })
        $osBars = @($serverRows | Group-Object OS | Sort-Object Count -Descending | Select-Object -First 7 | ForEach-Object {
                [pscustomobject]@{ Label = $_.Name; Value = $_.Count; Max = $serverRows.Count; Text = "$($_.Count)"; Key = $(if ((Get-ServerSupport $_.Name) -like 'Out of support*') { 'Bad' } elseif ((Get-ServerSupport $_.Name) -like 'Ends 12 Jan 2027') { 'Warn' } else { 'Chart1' }) }
            })
        $patchBars = @(
            [pscustomobject]@{ Label = 'Critical updates'; Value = (($srvAssessed | Measure-Object Critical -Sum).Sum); Key = 'Bad' }
            [pscustomobject]@{ Label = 'Security updates'; Value = (($srvAssessed | Measure-Object Security -Sum).Sum); Key = 'Warn' }
            [pscustomobject]@{ Label = 'Other updates'; Value = (($srvAssessed | Measure-Object OtherUpdates -Sum).Sum); Key = 'Chart1' }
        )
        $patchMax = [math]::Max(1, (($patchBars | Measure-Object Value -Maximum).Maximum))
        foreach ($pb in $patchBars) { $pb | Add-Member -NotePropertyName Max -NotePropertyValue $patchMax; $pb | Add-Member -NotePropertyName Text -NotePropertyValue ('{0:N0}' -f [int]$pb.Value) }

        $srvSections = @(
            (Sec 'ArcServers' 'Servers' $serverRows 'Every Azure Arc-enabled server, with connection, patching, ESU, monitoring and Defender status.' 'Arc servers')
            (Sec 'ArcExtFail' 'Failed extensions' $extFailRows '' 'Arc extensions')
            (Sec 'ArcSql' 'SQL Server instances' $sqlRows '' 'Arc SQL Server')
        )
        $srvCharts = [pscustomobject]@{ Status = $statusSegs; Os = $osBars; Patches = $patchBars }
        $doc = { param($t) 'https://learn.microsoft.com/search/?terms=' + [uri]::EscapeDataString($t) }
        $f = New-Object System.Collections.Generic.List[object]
        function AddF { param($Sev, $Text, $Detail, $Why, $How, $DocTerms, $Ps, $Area = 'Azure')
            $f.Add([pscustomobject]@{ Severity = $Sev; Area = $Area; Finding = $Text; Detail = $Detail; _Order = @{ High = 0; Medium = 1; Low = 2; Info = 3 }[$Sev]; _Why = $Why; _How = $How; _Doc = (& $doc $DocTerms); _Ps = $Ps })
        }
        if ($stoppedBilled.Count) { AddF 'Medium' "$($stoppedBilled.Count) Azure VM(s) are stopped but not deallocated" (($stoppedBilled | Select-Object -First 8 | ForEach-Object { $_.VM }) -join ', ') 'A VM stopped from inside the OS keeps its compute allocation and is still billed.' 'Stop the VM from the portal, CLI or PowerShell so it shows as Deallocated, or use auto-shutdown.' 'Azure VM stopped vs deallocated billing' "Get-AzVM -Status | Where-Object PowerState -eq 'VM stopped' | Stop-AzVM -Force" }
        if ($srvDisconnected.Count) { AddF 'Medium' "$($srvDisconnected.Count) Azure Arc server(s) are not connected" (($srvDisconnected | Select-Object -First 8 | ForEach-Object { "$($_.Server) ($($_.Status))" }) -join ', ') 'Disconnected Arc servers stop receiving policy, updates, Defender and ESU management.' 'Check the Connected Machine agent service (himds) and outbound connectivity, then run azcmagent check on the server.' 'troubleshoot Azure Arc connected machine agent' "azcmagent show`nazcmagent check" 'Servers' }
        if ($srv2012.Count) { AddF 'High' "$($srv2012.Count) server(s) run Windows Server 2012 or older and are out of support" (($srv2012 | Select-Object -First 8 | ForEach-Object { "$($_.Server) ($($_.OS))" }) -join ', ') 'Windows Server 2012/2012 R2 ESU ended in October 2026. These servers get no security updates at all.' 'Upgrade in place or migrate the workload to a supported version, or isolate the server until it is retired.' 'Windows Server 2012 end of extended security updates' "Get-AzConnectedMachine | Where-Object OSSku -match '2012' | Select-Object Name, OSSku, Status" 'Servers' }
        if ($srv2016NoEsu.Count) { AddF 'Medium' "$($srv2016NoEsu.Count) Windows Server 2016 server(s) have no ESU licence - support ends 12 Jan 2027" (($srv2016NoEsu | Select-Object -First 8 | ForEach-Object { $_.Server }) -join ', ') 'Windows Server 2016 extended support ends on 12 January 2027. Without Extended Security Updates these servers stop receiving security fixes.' 'Upgrade the servers, or create and link a Windows Server 2016 ESU licence to them through Azure Arc before the deadline.' 'Windows Server 2016 extended security updates Azure Arc' "Get-AzConnectedMachine | Where-Object OSSku -match '2016' | Select-Object Name, Status" 'Servers' }
        if ($srvCritical.Count) { AddF 'Medium' "$($srvCritical.Count) server(s) are missing critical updates" (($srvCritical | Sort-Object Critical -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Server) ($($_.Critical))" }) -join ', ') 'Missing critical updates are the most common way into servers.' 'Schedule a maintenance configuration in Azure Update Manager, or patch them in your usual tool and re-assess.' 'Azure Update Manager schedule patching Arc servers' "# Azure Resource Graph`nPatchAssessmentResources | where type =~ 'microsoft.hybridcompute/machines/patchassessmentresults' | where toint(properties.availablePatchCountByClassification.critical) > 0" 'Servers' }
        if ($srvReboot.Count) { AddF 'Low' "$($srvReboot.Count) server(s) have a reboot pending" '' 'Updates are not fully applied until the server restarts.' 'Restart the servers in their next maintenance window.' 'Azure Update Manager reboot pending' "PatchAssessmentResources | where tobool(properties.rebootPending)" 'Servers' }
        if ($srvNoMon.Count) { AddF 'Low' "$($srvNoMon.Count) connected server(s) have no Azure Monitor Agent" '' 'Without a monitoring agent you get no performance data, event logs or Sentinel/Defender data from the server.' 'Deploy the Azure Monitor Agent with a data collection rule, ideally through Azure Policy.' 'install Azure Monitor Agent Azure Arc servers policy' "Get-AzConnectedMachineExtension -ResourceGroupName <rg> -MachineName <server>" 'Servers' }
        if ($srvNoMde.Count) { AddF 'Low' "$($srvNoMde.Count) connected server(s) have no Defender for Endpoint extension" 'If Defender is deployed another way (e.g. MECM or a script), you can ignore this.' 'Servers without Defender for Endpoint have no EDR coverage.' 'Enable Defender for Servers on the subscription so the MDE extension deploys automatically.' 'Defender for Servers Azure Arc MDE extension' "Get-AzConnectedMachineExtension -ResourceGroupName <rg> -MachineName <server> | Where-Object Name -like 'MDE*'" 'Servers' }
        if ($srvOutdated.Count) { AddF 'Low' "$($srvOutdated.Count) server(s) run an out-of-date Azure Arc agent" "Newest version seen: $newestAgent" 'Old agents miss fixes and new features, and very old versions stop being supported.' 'Turn on automatic agent upgrades, or update the Connected Machine agent through your patching tool.' 'Azure Arc connected machine agent automatic upgrade' "azcmagent version" 'Servers' }
        if ($srvExtFail.Count) { AddF 'Low' "$($srvExtFail.Count) server(s) have failed Arc extensions" '' 'Failed extensions mean that monitoring, Defender or update management is not working on those servers.' 'Open the extension on the server in the portal to see the error, then remove and redeploy it.' 'troubleshoot Azure Arc VM extensions' "Get-AzConnectedMachineExtension -ResourceGroupName <rg> -MachineName <server> | Where-Object ProvisioningState -eq 'Failed'" 'Servers' }
        if ($advHigh.Count) { AddF 'Medium' "$($advHigh.Count) high-impact Azure Advisor recommendation(s)" (($advHigh | Select-Object -First 5 | ForEach-Object { $_.Recommendation }) -join '; ') 'Advisor flags cost, security, reliability and performance risks across your subscriptions.' 'Review them on the Azure page or in Azure Advisor and action or postpone each one.' 'Azure Advisor recommendations' "Get-AzAdvisorRecommendation | Where-Object Impact -eq 'High' | Select-Object Category, ShortDescription" }
        if ($diskRows.Count -or $pipRows.Count) { AddF 'Low' "$($diskRows.Count + $pipRows.Count) orphaned Azure resource(s) (unattached disks, unused public IPs)" '' 'Unattached disks and unused public IPs keep costing money after the VM is gone.' 'Snapshot anything you might need, then delete them.' 'find and delete unattached Azure managed disks' "Get-AzDisk | Where-Object DiskState -eq 'Unattached' | Select-Object Name, ResourceGroupName, DiskSizeGB" }
        foreach ($x in $mdc) { if ($x.pct -lt 50) { AddF 'Medium' "Defender for Cloud secure score is $($x.pct)% on $($subName["$($x.subscriptionId)"])" '' 'A low Defender for Cloud score means many recommended security controls are missing on that subscription.' 'Work through the recommendations in Defender for Cloud, starting with the highest score impact.' 'Defender for Cloud secure score recommendations' "Get-AzSecuritySecureScore" } }


        # ---- v1.1 Azure: patch history, maintenance, backup, reservations, cost trend, policy, Key Vault,
        #      tags, public exposure, Arc SQL lifecycle -------------------------------------------------------
        $arcById = @{}; foreach ($m in $arc) { $arcById["$($m.id)".ToLower()] = $m }
        $vmById = @{}; foreach ($m in $vms) { $vmById["$($m.id)".ToLower()] = $m }
        function NameOf { param($Id) $k = "$Id".ToLower(); if ($arcById.ContainsKey($k)) { $arcById[$k].name } elseif ($vmById.ContainsKey($k)) { $vmById[$k].name } else { ("$Id" -split '/')[-1] } }

        # 1. Patch installation history (Azure Update Manager keeps about 30 days)
        $patchRuns = @(Step 'Patch history' { Invoke-Arg "PatchInstallationResources | where type =~ 'microsoft.hybridcompute/machines/patchinstallationresults' or type =~ 'microsoft.compute/virtualmachines/patchinstallationresults' | extend machineId=tolower(substring(id, 0, indexof(tolower(id), '/patchinstallationresults/'))) | project machineId, start=tostring(properties.startDateTime), status=tostring(properties.status), installed=toint(properties.installedPatchCount), failed=toint(properties.failedPatchCount), pending=toint(properties.pendingPatchCount), reboot=tostring(properties.rebootStatus), by=tostring(properties.startedBy)" $subIds })
        $patchRunRows = @($patchRuns | ForEach-Object { [pscustomobject]@{ Server = (NameOf $_.machineId); Started = $(try { ([datetime]$_.start).ToLocalTime().ToString('yyyy-MM-dd HH:mm') } catch { $_.start }); Status = $_.status; Installed = [int]$_.installed; Failed = [int]$_.failed; Pending = [int]$_.pending; Reboot = $_.reboot; StartedBy = $_.by } } | Sort-Object Started -Descending)
        $patchSummary = @($patchRunRows | Group-Object Server | ForEach-Object {
                $g = @($_.Group | Sort-Object Started -Descending)
                [pscustomobject]@{ Server = $_.Name; Runs = $g.Count; LastRun = $g[0].Started; LastStatus = $g[0].Status; Installed30d = ($g | Measure-Object Installed -Sum).Sum; Failed30d = ($g | Measure-Object Failed -Sum).Sum }
            } | Sort-Object Failed30d -Descending)
        $patchFailing = @($patchSummary | Where-Object { $_.LastStatus -match 'Failed' })
        $seen = @{}; foreach ($p in $patchSummary) { $seen[$p.Server] = 1 }
        $patchNever = @($arc | Where-Object { $_.status -eq 'Connected' -and -not $seen.ContainsKey($_.name) } | ForEach-Object { [pscustomobject]@{ Server = $_.name; OS = $_.os; Issue = 'No update installation in the last 30 days' } })

        # 2. Maintenance configurations (patch schedules)
        $mcfgs = @(Step 'Maintenance configurations' { Invoke-Arg "Resources | where type =~ 'microsoft.maintenance/maintenanceconfigurations' | project id=tolower(id), name, scope=tostring(properties.maintenanceScope), recur=tostring(properties.maintenanceWindow.recurEvery), start=tostring(properties.maintenanceWindow.startDateTime), duration=tostring(properties.maintenanceWindow.duration), tz=tostring(properties.maintenanceWindow.timeZone), subscriptionId" $subIds })
        $massign = @(Step 'Maintenance assignments' { Invoke-Arg "MaintenanceResources | where type =~ 'microsoft.maintenance/configurationassignments' | project machineId=tolower(tostring(properties.resourceId)), cfg=tolower(tostring(properties.maintenanceConfigurationId))" $subIds })
        $assignedTo = @{}; foreach ($a in $massign) { if ($a.machineId) { $assignedTo[$a.machineId] = $a.cfg } }
        $mcfgRows = @($mcfgs | ForEach-Object { $id = $_.id; [pscustomobject]@{ Schedule = $_.name; Scope = $_.scope; Recurs = $_.recur; Starts = $_.start; Duration = $_.duration; TimeZone = $_.tz; Machines = @($massign | Where-Object { $_.cfg -eq $id }).Count; Subscription = $subName["$($_.subscriptionId)"] } })
        $noSchedule = @($arc | Where-Object { $_.status -eq 'Connected' -and -not $assignedTo.ContainsKey("$($_.id)".ToLower()) } | ForEach-Object { [pscustomobject]@{ Server = $_.name; OS = $_.os; ResourceGroup = $_.resourceGroup; Issue = 'No maintenance configuration (patch schedule) assigned'; _Link = "https://portal.azure.com/#@/resource$($_.id)" } })

        # 3. Azure Backup coverage
        $bitems = @(Step 'Backup items' { Invoke-Arg "RecoveryServicesResources | where type =~ 'microsoft.recoveryservices/vaults/backupfabrics/protectioncontainers/protecteditems' | project src=tolower(tostring(properties.sourceResourceId)), item=tostring(properties.friendlyName), status=tostring(properties.lastBackupStatus), last=tostring(properties.lastBackupTime), health=tostring(properties.healthStatus), vault=tostring(split(id, '/')[8]), policy=tostring(properties.policyName), workload=tostring(properties.workloadType)" $subIds })
        $bySrc = @{}; foreach ($b in $bitems) { if ($b.src) { $bySrc[$b.src] = $b } }
        $backupRows = @($vms | ForEach-Object {
                $b = $bySrc["$($_.id)".ToLower()]
                [pscustomobject]@{ VM = $_.name; Protected = [bool]$b; LastBackup = $(if ($b -and $b.last) { try { ([datetime]$b.last).ToLocalTime().ToString('yyyy-MM-dd HH:mm') } catch { $b.last } } else { '' }); LastStatus = $(if ($b) { $b.status } else { 'Not protected' }); Vault = $(if ($b) { $b.vault } else { '' }); Policy = $(if ($b) { $b.policy } else { '' }); Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" }
            } | Sort-Object Protected, LastStatus, VM)
        $otherBackup = @($bitems | Where-Object { -not $vmById.ContainsKey($_.src) } | ForEach-Object { [pscustomobject]@{ Item = $_.item; Workload = $_.workload; LastBackup = $_.last; LastStatus = $_.status; Vault = $_.vault; Policy = $_.policy } })
        $vmUnprotected = @($backupRows | Where-Object { -not $_.Protected })
        $backupFailed = @($backupRows | Where-Object { $_.Protected -and $_.LastStatus -notmatch 'Completed|Success' })

        # 4. Reservations and savings plans
        $resv = @(Step 'Reservations' { (Invoke-Arm '/providers/Microsoft.Capacity/reservations?api-version=2022-11-01').value })
        $plans = @(Step 'Savings plans' { (Invoke-Arm '/providers/Microsoft.BillingBenefits/savingsPlans?api-version=2022-11-01').value })
        $commitRows = @(@($resv | Where-Object { $_ } | ForEach-Object { $p = $_.properties; $u = @($p.utilization.aggregates | Where-Object { $_.grain -eq 7 } | Select-Object -First 1); [pscustomobject]@{ Name = $p.displayName; Kind = 'Reservation'; Resource = "$($p.reservedResourceType) $($p.skuDescription)".Trim(); Quantity = $p.quantity; Expires = $(try { ([datetime]$p.expiryDateTime).ToString('yyyy-MM-dd') } catch { '' }); DaysLeft = $(try { [int]([datetime]$p.expiryDateTime - [datetime]::UtcNow).TotalDays } catch { $null }); Utilisation7d = $(if ($u) { [math]::Round([double]$u[0].value, 1) } else { $null }); State = $p.displayProvisioningState } }) +
            @($plans | Where-Object { $_ } | ForEach-Object { $p = $_.properties; $u = @($p.utilization.aggregates | Where-Object { $_.grain -eq 7 } | Select-Object -First 1); [pscustomobject]@{ Name = $p.displayName; Kind = 'Savings plan'; Resource = "$($p.commitment.currencyCode) $($p.commitment.amount)/$($p.commitment.grain)"; Quantity = 1; Expires = $(try { ([datetime]$p.expiryDateTime).ToString('yyyy-MM-dd') } catch { '' }); DaysLeft = $(try { [int]([datetime]$p.expiryDateTime - [datetime]::UtcNow).TotalDays } catch { $null }); Utilisation7d = $(if ($u) { [math]::Round([double]$u[0].value, 1) } else { $null }); State = $p.displayProvisioningState } }) | Sort-Object DaysLeft)
        $commitLow = @($commitRows | Where-Object { $null -ne $_.Utilisation7d -and $_.Utilisation7d -lt 80 })
        $commitExpiring = @($commitRows | Where-Object { $null -ne $_.DaysLeft -and $_.DaysLeft -le 60 -and $_.DaysLeft -ge 0 })

        # 5. Cost trend (6 months) and month-end forecast
        $trendRows = New-Object System.Collections.Generic.List[object]
        $today = [datetime]::UtcNow.Date
        $from = (Get-Date -Year $today.Year -Month $today.Month -Day 1).Date.AddMonths(-5)
        foreach ($sid in ($subIds | Select-Object -First 25)) {
            $sync.Status = "Azure: cost history for $($subName[$sid])..."
            try {
                $body = @{ type = 'ActualCost'; timeframe = 'Custom'; timePeriod = @{ from = $from.ToString('yyyy-MM-dd'); to = $today.ToString('yyyy-MM-dd') }; dataset = @{ granularity = 'Monthly'; aggregation = @{ totalCost = @{ name = 'Cost'; function = 'Sum' } } } }
                $r = Invoke-Arm "/subscriptions/$sid/providers/Microsoft.CostManagement/query?api-version=2023-03-01" 'Post' $body
                $cols = @($r.properties.columns | ForEach-Object { "$($_.name)" })
                $ci = [array]::IndexOf($cols, 'Cost'); if ($ci -lt 0) { $ci = 0 }
                $mi = [array]::IndexOf($cols, 'BillingMonth'); if ($mi -lt 0) { $mi = 1 }
                foreach ($row in @($r.properties.rows)) {
                    $mon = "$($row[$mi])"; $md = $null
                    try { $md = [datetime]$mon } catch { try { $md = [datetime]::ParseExact($mon.Substring(0, 8), 'yyyyMMdd', $null) } catch { } }
                    if ($md) { $trendRows.Add([pscustomobject]@{ Sub = $sid; Month = $md.ToString('yyyy-MM'); Cost = [math]::Round([double]$row[$ci], 2) }) }
                }
            }
            catch { $errs['Cost history'] = "$($_.Exception.Message)" }
        }
        $months = @($trendRows | Select-Object -ExpandProperty Month -Unique | Sort-Object)
        $costTrendRows = @($subIds | Where-Object { $sx = $_; @($trendRows | Where-Object { $_.Sub -eq $sx }).Count -or $cost.ContainsKey($sx) } | ForEach-Object {
                $sid2 = $_
                $o = [ordered]@{ Subscription = $subName[$sid2] }
                foreach ($mo in $months) { $o[$mo] = [math]::Round((($trendRows | Where-Object { $_.Sub -eq $sid2 -and $_.Month -eq $mo } | Measure-Object Cost -Sum).Sum), 0) }
                $mtd = if ($cost.ContainsKey($sid2)) { $cost[$sid2] } else { 0 }
                $dim = [datetime]::DaysInMonth($today.Year, $today.Month)
                $o['ForecastThisMonth'] = [math]::Round($mtd / [math]::Max(1, $today.Day) * $dim, 0)
                [pscustomobject]$o
            })
        $costTrendRows = @($costTrendRows | Where-Object { $_ })
        $monthTotals = @($months | ForEach-Object { $mo = $_; [pscustomobject]@{ Month = $mo; Cost = [math]::Round((($trendRows | Where-Object { $_.Month -eq $mo } | Measure-Object Cost -Sum).Sum), 0) } })
        $forecastTotal = ($costTrendRows | Measure-Object ForecastThisMonth -Sum).Sum
        $lastFull = if ($monthTotals.Count -ge 2) { $monthTotals[-2].Cost } else { $null }

        # 6. Azure Policy compliance
        $pstates = @(Step 'Policy compliance' { Invoke-Arg "PolicyResources | where type =~ 'microsoft.policyinsights/policystates' | extend s=tostring(properties.complianceState) | summarize NonCompliant=countif(s =~ 'NonCompliant'), Compliant=countif(s =~ 'Compliant'), Resources=dcount(tostring(properties.resourceId)) by assignment=tolower(tostring(properties.policyAssignmentId))" $subIds })
        $passign = @(Step 'Policy assignments' { Invoke-Arg "PolicyResources | where type =~ 'microsoft.authorization/policyassignments' | project id=tolower(id), displayName=tostring(properties.displayName), enforcement=tostring(properties.enforcementMode), scope=tostring(properties.scope)" $subIds })
        $pname = @{}; foreach ($a in $passign) { $pname[$a.id] = $a }
        $policyRows = @($pstates | ForEach-Object {
                $a = $pname[$_.assignment]
                [pscustomobject]@{ Assignment = $(if ($a -and $a.displayName) { $a.displayName } else { ("$($_.assignment)" -split '/')[-1] }); NonCompliant = [int]$_.NonCompliant; Compliant = [int]$_.Compliant; CompliancePercent = Pct ([int]$_.Compliant) ([int]$_.Compliant + [int]$_.NonCompliant); Enforcement = $(if ($a) { $a.enforcement } else { '' }); Scope = $(if ($a) { ($a.scope -replace '^/subscriptions/([^/]+).*$', '$1') } else { '' }) }
            } | Sort-Object NonCompliant -Descending)
        $policyPct = if ($policyRows.Count) { Pct (($policyRows | Measure-Object Compliant -Sum).Sum) ((($policyRows | Measure-Object Compliant -Sum).Sum) + (($policyRows | Measure-Object NonCompliant -Sum).Sum)) } else { $null }

        # 7. Key Vault: expiring secrets and certificates, vault protection
        $vaults = @(Step 'Key vaults' { Invoke-Arg "Resources | where type =~ 'microsoft.keyvault/vaults' | project name, id, resourceGroup, subscriptionId, softDelete=tobool(properties.enableSoftDelete), purge=tobool(properties.enablePurgeProtection), rbac=tobool(properties.enableRbacAuthorization), publicAccess=tostring(properties.publicNetworkAccess)" $subIds })
        $kvItems = New-Object System.Collections.Generic.List[object]
        foreach ($v in ($vaults | Select-Object -First 40)) {
            $sync.Status = "Azure: Key Vault $($v.name)..."
            try {
                $sec = Invoke-Arm "$($v.id)/secrets?api-version=2023-07-01"
                foreach ($x in @($sec.value)) {
                    $exp = $x.properties.attributes.exp
                    $ed = if ($exp) { [DateTimeOffset]::FromUnixTimeSeconds([int64]$exp).UtcDateTime } else { $null }
                    $kvItems.Add([pscustomobject]@{ Vault = $v.name; Name = $x.name; Kind = $(if ("$($x.properties.contentType)" -match 'pkcs12|pem') { 'Certificate' } else { 'Secret' }); Enabled = [bool]$x.properties.attributes.enabled; Expires = $(if ($ed) { $ed.ToString('yyyy-MM-dd') } else { 'Never' }); DaysLeft = $(if ($ed) { [int]($ed - [datetime]::UtcNow).TotalDays } else { $null }); Subscription = $subName["$($v.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($v.id)/secrets" })
                }
            }
            catch { $errs['Key Vault secrets'] = "Some vaults could not be listed (needs Key Vault Reader or Reader on the vault): $($_.Exception.Message)" }
        }
        $kvRows = @($kvItems | Sort-Object @{ e = { if ($null -eq $_.DaysLeft) { 99999 } else { $_.DaysLeft } } })
        $kvExpiring = @($kvRows | Where-Object { $_.Enabled -and $null -ne $_.DaysLeft -and $_.DaysLeft -le 30 })
        $kvVaultRows = @($vaults | ForEach-Object { [pscustomobject]@{ Vault = $_.name; SoftDelete = [bool]$_.softDelete; PurgeProtection = [bool]$_.purge; RbacAuthorisation = [bool]$_.rbac; PublicNetworkAccess = $_.publicAccess; ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" } } | Sort-Object PurgeProtection, Vault)
        $kvNoPurge = @($kvVaultRows | Where-Object { -not $_.PurgeProtection })

        # 8. Tag hygiene
        $reqTags = @("$($cfg.RequiredTags)" -split '[,;]' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
        if (-not $reqTags.Count) { $reqTags = @('owner', 'costcentre') }
        $tagCond = ($reqTags | ForEach-Object { "not(tk contains '`"$_`"')" }) -join ' or '
        $untagged = @(Step 'Tag hygiene' { Invoke-Arg "Resources | where type !in~ ('microsoft.compute/disks', 'microsoft.network/networkinterfaces', 'microsoft.compute/virtualmachines/extensions', 'microsoft.hybridcompute/machines/extensions', 'microsoft.network/networkwatchers') | extend tk=tolower(tostring(bag_keys(tags))) | where $tagCond | project name, type, resourceGroup, subscriptionId, id, tk" $subIds })
        $tagRows = @($untagged | Select-Object -First 3000 | ForEach-Object { $tk = "$($_.tk)"; [pscustomobject]@{ Resource = $_.name; Type = $_.type; Missing = (@($reqTags | Where-Object { $tk -notmatch ('"' + [regex]::Escape($_) + '"') }) -join ', '); ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"]; _Link = "https://portal.azure.com/#@/resource$($_.id)" } })
        $tagSummary = @($tagRows | Group-Object Subscription | ForEach-Object { [pscustomobject]@{ Subscription = $_.Name; ResourcesMissingTags = $_.Count; TopTypes = (@($_.Group | Group-Object Type | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { "$(("$($_.Name)" -split '/')[-1]) ($($_.Count))" }) -join ', ') } } | Sort-Object ResourcesMissingTags -Descending)
        $tagPct = if ($resCount) { [math]::Round(100 - (100.0 * $untagged.Count / [math]::Max(1, $resCount)), 1) } else { $null }

        # 9. Public exposure: VMs with public IPs and NSG rules open to the internet
        $nics = @(Step 'Public IP NICs' { Invoke-Arg "Resources | where type =~ 'microsoft.network/networkinterfaces' | mv-expand ipc=properties.ipConfigurations | where isnotempty(ipc.properties.publicIPAddress.id) | project nic=name, vmId=tolower(tostring(properties.virtualMachine.id)), pipId=tolower(tostring(ipc.properties.publicIPAddress.id)), nsgId=tolower(tostring(properties.networkSecurityGroup.id)), subscriptionId" $subIds })
        $openRules = @(Step 'Open NSG rules' { Invoke-Arg "Resources | where type =~ 'microsoft.network/networksecuritygroups' | mv-expand r=properties.securityRules | where tostring(r.properties.direction) =~ 'Inbound' and tostring(r.properties.access) =~ 'Allow' and (tostring(r.properties.sourceAddressPrefix) in ('*', 'Internet', '0.0.0.0/0', 'Any')) | project nsg=name, nsgId=tolower(id), rule=tostring(r.name), port=tostring(r.properties.destinationPortRange), ports=tostring(r.properties.destinationPortRanges), priority=toint(r.properties.priority), subscriptionId, resourceGroup" $subIds })
        $mgmtPorts = @(22, 3389, 5985, 5986, 1433, 3306, 445)
        function Test-PortRisk { param([string]$Spec)
            $hits = New-Object System.Collections.Generic.List[string]
            foreach ($part in ($Spec -replace '[\[\]"]', '' -split ',')) {
                $p = $part.Trim(); if (-not $p) { continue }
                if ($p -eq '*') { return 'All ports' }
                if ($p -match '^(\d+)-(\d+)$') { foreach ($mp in $mgmtPorts) { if ($mp -ge [int]$Matches[1] -and $mp -le [int]$Matches[2]) { $hits.Add("$mp") } } }
                elseif ($p -match '^\d+$' -and $mgmtPorts -contains [int]$p) { $hits.Add($p) }
            }
            ($hits | Select-Object -Unique) -join ', '
        }
        $exposureRows = @($openRules | ForEach-Object {
                $risk = Test-PortRisk "$($_.port),$($_.ports)"
                if ($risk) {
                    $nsgId = $_.nsgId
                    $vmsOn = @($nics | Where-Object { $_.nsgId -eq $nsgId -and $_.vmId } | ForEach-Object { NameOf $_.vmId })
                    [pscustomobject]@{ NSG = $_.nsg; Rule = $_.rule; Priority = $_.priority; Ports = (@($_.port, ($_.ports -replace '[\[\]"]', '')) | Where-Object { $_ }) -join ','; ExposedManagement = $risk; VMsWithPublicIP = ($vmsOn -join ', '); ResourceGroup = $_.resourceGroup; Subscription = $subName["$($_.subscriptionId)"] }
                }
            } | Sort-Object @{ e = { -not $_.VMsWithPublicIP } }, NSG)
        $pipVmRows = @($nics | Where-Object { $_.vmId } | ForEach-Object { [pscustomobject]@{ VM = (NameOf $_.vmId); NIC = $_.nic; PublicIp = ("$($_.pipId)" -split '/')[-1]; NSG = $(if ($_.nsgId) { ("$($_.nsgId)" -split '/')[-1] } else { '(none on NIC)' }); Subscription = $subName["$($_.subscriptionId)"] } })
        $exposedVms = @($exposureRows | Where-Object { $_.VMsWithPublicIP })

        # 10. Arc SQL Server lifecycle and licensing
        $SqlEnd = [ordered]@{ '2008' = '2019-07-09'; '2012' = '2022-07-12'; '2014' = '2024-07-09'; '2016' = '2026-07-14'; '2017' = '2027-10-12'; '2019' = '2030-01-08'; '2022' = '2033-01-11'; '2025' = '2036-01-06' }
        foreach ($r in $sqlRows) {
            $yr = if ("$($r.Version)" -match '(20\d\d)') { $Matches[1] } else { '' }
            $end = if ($yr -and $SqlEnd.Contains($yr)) { [datetime]$SqlEnd[$yr] } else { $null }
            $sup = if (-not $end) { 'Unknown' } elseif ($end -lt [datetime]::UtcNow) { "Out of support since $($end.ToString('d MMM yyyy'))" } else { "Supported until $($end.ToString('d MMM yyyy'))" }
            $lic = switch -Regex ("$($r.License)") { '^PAYG$' { 'Pay-as-you-go via Azure' } '^Paid$' { 'Software Assurance / subscription' } 'LicenseOnly' { 'Licence only (no SA)' } default { "$($r.License)" } }
            $r | Add-Member -NotePropertyName Support -NotePropertyValue $sup -Force
            $r | Add-Member -NotePropertyName LicenceType -NotePropertyValue $lic -Force
        }
        $sqlOld = @($sqlRows | Where-Object { $_.Support -like 'Out of support*' })

        # ---- tiles, sections, findings -------------------------------------------------------------------
        $tiles = @($tiles) + @(
            (Tile 'Forecast this month' $(if ($costTrendRows.Count) { '{0} {1:N0}' -f $costCurrency, $forecastTotal } else { 'n/a' }) $(if ($lastFull) { 'last month {0:N0}' -f $lastFull } else { 'straight-line from month to date' }) $(if (-not $costTrendRows.Count) { 'na' } elseif ($lastFull -and $forecastTotal -gt $lastFull * 1.15) { 'warn' } else { 'info' }))
            (Tile 'Backup coverage' $(if ($vms.Count) { "$(Pct ($vms.Count - $vmUnprotected.Count) $vms.Count)%" } else { 'n/a' }) "$($vmUnprotected.Count) VM(s) unprotected, $($backupFailed.Count) failing" $(if (-not $vms.Count) { 'na' } elseif ($vmUnprotected.Count -or $backupFailed.Count) { 'warn' } else { 'good' }))
            (Tile 'Reservations and plans' $commitRows.Count "$($commitLow.Count) under 80% used, $($commitExpiring.Count) expiring" $(if ($commitLow.Count -or $commitExpiring.Count) { 'warn' } else { 'info' }))
            (Tile 'Policy compliance' $(if ($null -ne $policyPct) { "$policyPct%" } else { 'n/a' }) "$($policyRows.Count) assignment(s)" $(if ($null -eq $policyPct) { 'na' } elseif ($policyPct -ge 90) { 'good' } elseif ($policyPct -ge 70) { 'warn' } else { 'bad' }))
            (Tile 'Key Vault expiring' $kvExpiring.Count "secrets/certificates within 30 days, $($kvNoPurge.Count) vault(s) without purge protection" $(if ($kvExpiring.Count) { 'bad' } elseif ($kvNoPurge.Count) { 'warn' } else { 'good' }))
            (Tile 'Tag coverage' $(if ($null -ne $tagPct) { "$tagPct%" } else { 'n/a' }) "required: $($reqTags -join ', ')" $(if ($null -eq $tagPct) { 'na' } elseif ($tagPct -ge 90) { 'good' } elseif ($tagPct -ge 60) { 'warn' } else { 'bad' }))
            (Tile 'Internet-exposed management' $exposureRows.Count "$($exposedVms.Count) rule(s) on VMs with public IPs" $(if ($exposedVms.Count) { 'bad' } elseif ($exposureRows.Count) { 'warn' } else { 'good' }))
        )
        $sections = @($sections) + @(
            (Sec 'AzCostTrend' 'Cost by month and forecast' $costTrendRows 'Actual cost per month (Cost Management). Forecast is a straight line from month-to-date spend.' 'Cost history')
            (Sec 'AzCostMonths' 'Total cost by month' $monthTotals '' 'Cost history')
            (Sec 'AzExposure' 'NSG rules open to the internet on management ports' $exposureRows 'Inbound Allow rules from Any/Internet on SSH, RDP, WinRM, SMB or database ports. Use Azure Bastion or just-in-time access instead.' 'Open NSG rules')
            (Sec 'AzPublicVms' 'VMs with public IP addresses' $pipVmRows '' 'Public IP NICs')
            (Sec 'AzBackup' 'Azure Backup coverage (VMs)' $backupRows '' 'Backup items')
            (Sec 'AzBackupOther' 'Other protected items' $otherBackup 'SQL in VM, file shares and other workloads in Recovery Services vaults.' 'Backup items')
            (Sec 'AzCommitments' 'Reservations and savings plans' $commitRows 'Utilisation is the 7-day average. Below 80% means you are paying for capacity you do not use.' 'Reservations')
            (Sec 'AzPolicy' 'Azure Policy compliance by assignment' $policyRows '' 'Policy compliance')
            (Sec 'AzKeyVaultItems' 'Key Vault secrets and certificates by expiry' $kvRows 'Metadata only - AEV never reads secret values.' 'Key Vault secrets')
            (Sec 'AzKeyVaults' 'Key vaults' $kvVaultRows '' 'Key vaults')
            (Sec 'AzTagSummary' 'Missing required tags by subscription' $tagSummary "Required tags: $($reqTags -join ', ') (change in Settings)." 'Tag hygiene')
            (Sec 'AzUntagged' 'Resources missing required tags' $tagRows '' 'Tag hygiene')
        )
        $srvTiles = @($srvTiles) + @(
            (Tile 'Patch runs (30d)' $patchRunRows.Count "$($patchFailing.Count) server(s) with a failed last run" $(if ($patchFailing.Count) { 'warn' } else { 'info' }))
            (Tile 'No patch schedule' $noSchedule.Count 'connected servers without a maintenance configuration' $(if ($noSchedule.Count) { 'warn' } else { 'good' }))
            (Tile 'SQL out of support' $sqlOld.Count "of $($sqlRows.Count) SQL Server instance(s)" $(if ($sqlOld.Count) { 'bad' } else { 'good' }))
        )
        $srvSections = @($srvSections) + @(
            (Sec 'ArcPatchSummary' 'Patch history by server (30 days)' $patchSummary 'From Azure Update Manager installation results.' 'Patch history')
            (Sec 'ArcPatchRuns' 'Patch installation runs' $patchRunRows '' 'Patch history')
            (Sec 'ArcPatchNever' 'Connected servers with no update installs in 30 days' $patchNever '' 'Patch history')
            (Sec 'ArcSchedules' 'Maintenance configurations (patch schedules)' $mcfgRows '' 'Maintenance configurations')
            (Sec 'ArcNoSchedule' 'Servers without a patch schedule' $noSchedule '' 'Maintenance assignments')
        )
        if ($exposedVms.Count) { AddF 'High' "$($exposedVms.Count) NSG rule(s) expose management ports to the internet on VMs with public IPs" (($exposedVms | Select-Object -First 6 | ForEach-Object { "$($_.NSG)/$($_.Rule) ($($_.ExposedManagement))" }) -join '; ') 'RDP and SSH open to the internet are scanned constantly and are one of the most common ways into a network.' 'Remove the rules and use Azure Bastion, just-in-time VM access or a VPN.' 'Azure Bastion just-in-time VM access' 'Get-AzNetworkSecurityGroup | Get-AzNetworkSecurityRuleConfig | Where-Object { $_.Direction -eq "Inbound" -and $_.SourceAddressPrefix -in "*","Internet" }' }
        if ($vmUnprotected.Count) { AddF 'Medium' "$($vmUnprotected.Count) Azure VM(s) have no Azure Backup" (($vmUnprotected | Select-Object -First 8 | ForEach-Object { $_.VM }) -join ', ') 'Without backup, ransomware, accidental deletion or a bad update can mean permanent data loss.' 'Enable Azure Backup with a policy that matches your retention needs, or confirm another backup product covers them.' 'Azure Backup enable VM backup' '' }
        if ($backupFailed.Count) { AddF 'Medium' "$($backupFailed.Count) VM backup(s) did not complete last time" (($backupFailed | Select-Object -First 8 | ForEach-Object { "$($_.VM) ($($_.LastStatus))" }) -join ', ') 'A backup that fails silently is the same as no backup when you need it.' 'Open the backup item in the Recovery Services vault and check the job error.' 'Azure Backup troubleshoot VM backup failures' '' }
        if ($kvExpiring.Count) { AddF 'High' "$($kvExpiring.Count) Key Vault secret(s) or certificate(s) expire within 30 days" (($kvExpiring | Select-Object -First 8 | ForEach-Object { "$($_.Vault)/$($_.Name) ($($_.DaysLeft)d)" }) -join ', ') 'Expired secrets and certificates cause outages for the apps that depend on them.' 'Rotate them now and set up Key Vault expiry notifications via Event Grid.' 'Key Vault secret expiry notification Event Grid' '' }
        if ($kvNoPurge.Count) { AddF 'Low' "$($kvNoPurge.Count) key vault(s) have purge protection off" '' 'Without purge protection a deleted vault or secret can be permanently destroyed straight away, by mistake or by an attacker.' 'Turn on purge protection (it cannot be turned off again).' 'Key Vault purge protection' '' }
        if ($commitLow.Count) { AddF 'Medium' "$($commitLow.Count) reservation(s) or savings plan(s) are under 80% used" (($commitLow | ForEach-Object { "$($_.Name) ($($_.Utilisation7d)%)" }) -join ', ') 'Unused reserved capacity is money spent for nothing.' 'Exchange the reservation for a better-fitting size, or change its scope to shared.' 'Azure reservation exchange' '' }
        if ($commitExpiring.Count) { AddF 'Low' "$($commitExpiring.Count) reservation(s) or savings plan(s) expire within 60 days" (($commitExpiring | ForEach-Object { "$($_.Name) ($($_.Expires))" }) -join ', ') 'When a reservation lapses the resources fall back to pay-as-you-go pricing.' 'Renew or turn on auto-renew if you still need the capacity.' 'Azure reservation renew' '' }
        if ($null -ne $policyPct -and $policyPct -lt 80) { AddF 'Medium' "Azure Policy compliance is $policyPct%" (($policyRows | Select-Object -First 4 | ForEach-Object { "$($_.Assignment) ($($_.NonCompliant))" }) -join '; ') 'Non-compliant resources break the guardrails you set for security and cost.' 'Start with the assignments that have the most non-compliant resources, and use remediation tasks where available.' 'Azure Policy remediation' '' }
        if ($null -ne $tagPct -and $tagPct -lt 70) { AddF 'Low' "$($untagged.Count) Azure resource(s) are missing required tags" "Required: $($reqTags -join ', ')" 'Without owner and cost-centre tags nobody can say who a resource belongs to or who pays for it.' 'Add an Azure Policy that requires or inherits the tags, then backfill.' 'Azure Policy require tag inherit tag' '' }
        if ($lastFull -and $forecastTotal -gt $lastFull * 1.15) { AddF 'Low' "Azure spend is forecast to be $([math]::Round(100.0 * ($forecastTotal - $lastFull) / $lastFull))% higher than last month" ('Forecast {0:N0} vs {1:N0}' -f $forecastTotal, $lastFull) 'A sudden rise usually means something new was deployed, scaled up or left running.' 'Use Cost analysis grouped by resource to find what changed, and set a budget alert.' 'Azure Cost Management budgets' '' }
        if ($sqlOld.Count) { AddF 'High' "$($sqlOld.Count) SQL Server instance(s) are out of support" (($sqlOld | Select-Object -First 8 | ForEach-Object { "$($_.Instance) ($($_.Version))" }) -join ', ') 'Out-of-support SQL Server gets no security updates.' 'Upgrade, or enrol in Extended Security Updates through Azure Arc.' 'SQL Server extended security updates Azure Arc' '' 'Servers' }
        if ($noSchedule.Count -ge 3) { AddF 'Low' "$($noSchedule.Count) connected server(s) have no patch schedule" '' 'Without a maintenance configuration, servers are only patched if someone remembers to.' 'Create a maintenance configuration in Azure Update Manager and assign the servers, or use dynamic scopes.' 'Azure Update Manager schedule patching maintenance configuration' '' 'Servers' }
        $sync.Charts = [pscustomobject]@{ CostMonths = $monthTotals }

        $sync.Result = [pscustomobject]@{
            Pages    = @(
                [pscustomobject]@{ Name = 'Azure'; Subtitle = "Subscriptions, resources, cost and recommendations - $($subs.Count) subscription(s)"; Tiles = $tiles; Sections = $sections }
                [pscustomobject]@{ Name = 'Servers'; Subtitle = "Azure Arc-enabled servers - $($serverRows.Count) server(s) across $($subs.Count) subscription(s)"; Tiles = $srvTiles; Sections = $srvSections; Charts = $srvCharts }
            )
            Findings = $f.ToArray()
            Errors   = $errs
        }
    }
    catch { $sync.Fatal = "$($_.Exception.Message)" }
    finally { $sync.Done = $true }
}

# Azure and Arc results merged into a model (used by the classic UI, the 2.0 UI and headless demo reports)
function Merge-AevAzure {
    param($Model, $Result)
    $m = $Model
    if (-not $m) { return }
    $pages = @($m.Pages | Where-Object { $_.Name -notin 'Azure', 'Servers' })
    $azPages = if ($Result) { @($Result.Pages) } else {
        @(
            [pscustomobject]@{ Name = 'Azure'; Subtitle = 'Subscriptions, resources, cost and recommendations'; Tiles = @(); Sections = @(); NeedsConnect = $true }
            [pscustomobject]@{ Name = 'Servers'; Subtitle = 'Azure Arc-enabled servers: connection, patching, ESU, monitoring and Defender'; Tiles = @(); Sections = @(); NeedsConnect = $true }
        )
    }
    $names = @($pages | ForEach-Object { $_.Name })
    $idx = [array]::IndexOf($names, 'Changes')
    if ($idx -le 0) { $m.Pages = @($pages) + $azPages }
    else { $m.Pages = @($pages | Select-Object -First $idx) + $azPages + @($pages | Select-Object -Skip $idx) }
    $ov = $m.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    $hc = $ov.Sections | Where-Object { $_.Key -eq 'HealthChecks' } | Select-Object -First 1
    if ($hc) {
        $rows = @($hc.Rows | Where-Object { $_.Area -notin 'Azure', 'Servers' -and $_.Finding -ne 'No issues found by the automated checks' })
        if ($Result) { $rows += @($Result.Findings) }
        if (-not $rows.Count) { $rows = @($hc.Rows | Where-Object { $_.Area -notin 'Azure', 'Servers' }) }
        $hc.Rows = @($rows | Sort-Object _Order, Area)
        $hi = @($hc.Rows | Where-Object { $_.Severity -eq 'High' }).Count
        $md = @($hc.Rows | Where-Object { $_.Severity -eq 'Medium' }).Count
        $lo = @($hc.Rows | Where-Object { $_.Severity -eq 'Low' }).Count
        $m.Health = [pscustomobject]@{ Score = (Get-AevHealthScore $hi $md $lo); High = $hi; Medium = $md; Low = $lo }
        # keep the latest snapshot in step with what is on screen, so trends and deltas agree with the score
        $hist = @($m.History)
        if ($hist.Count) {
            $setM = { param($o, $k, $v) if ($o -is [System.Collections.IDictionary]) { $o[$k] = $v } elseif ($o.PSObject.Properties[$k]) { $o.$k = $v } else { $o | Add-Member -NotePropertyName $k -NotePropertyValue $v -Force } }
            $getM = { param($o, $k) if ($o -is [System.Collections.IDictionary]) { $o[$k] } else { $o.$k } }
            $last = $hist[-1].Metrics; $old = & $getM $last 'HealthScore'
            $new = Get-AevHealthScore $hi $md $lo
            & $setM $last 'HealthScore' $new; & $setM $last 'HighFindings' $hi; & $setM $last 'MediumFindings' $md; & $setM $last 'PriorityFindings' ($hi + $md)
            # the change list compares against the previous snapshot, so its score lines follow too
            if ($hist.Count -gt 1) {
                $pm = $hist[-2].Metrics; $ch = ($m.Pages | Where-Object { $_.Name -eq 'Changes' } | Select-Object -First 1).Sections | Where-Object { $_.Key -eq 'Changes' } | Select-Object -First 1
                if ($ch) {
                    foreach ($pair in @(@('HealthScore', 'Health score', $true, $new), @('HighFindings', 'High-priority findings', $false, $hi), @('MediumFindings', 'Medium-priority findings', $false, $md))) {
                        $was = & $getM $pm $pair[0]
                        if ($m.IsDemo -and $pair[0] -eq 'HealthScore' -and $null -ne $old -and $null -ne $was) { $was = [math]::Max(0, [math]::Min(100, [math]::Round([double]$was + [double]$new - [double]$old))) }
                        $rows = @($ch.Rows | Where-Object { $_.Change -ne $pair[1] })
                        if ($null -ne $was -and [double]$was -ne [double]$pair[3]) {
                            $d = [math]::Round([double]$pair[3] - [double]$was, 1)
                            $rows += [pscustomobject]@{ Area = 'Overview'; Change = $pair[1]; Detail = ''; From = "$was"; To = "$($pair[3])"; Delta = $(if ($d -gt 0) { "+$d" } else { "$d" }); Impact = $(if (($d -gt 0) -eq $pair[2]) { 'Better' } else { 'Worse' }); _Order = 0 }
                        }
                        $ch.Rows = @($rows)
                    }
                }
            }
            if ($m.IsDemo -and $null -ne $old) { $shift = [double]$new - [double]$old; foreach ($h in ($hist | Select-Object -SkipLast 1)) { $v = & $getM $h.Metrics 'HealthScore'; if ($null -ne $v) { & $setM $h.Metrics 'HealthScore' ([math]::Max(0, [math]::Min(100, [math]::Round([double]$v + $shift)))) } } }
        }
        # frameworks: the Azure-only Cyber Essentials check and the Zero Trust infrastructure pillar
        $bm = $m.Pages | Where-Object { $_.Name -eq 'Benchmarks' } | Select-Object -First 1
        if ($bm -and $Result) {
            $az = @($Result.Findings)
            $ce = $bm.Sections | Where-Object { $_.Key -eq 'CyberEssentials' } | Select-Object -First 1
            foreach ($r in @($ce.Rows | Where-Object { $_.Requirement -eq 'Management ports are not open to the internet' })) {
                $hit = @($az | Where-Object { "$($_.Finding) $($_.Detail)" -match 'management port|RDP|SSH|NSG' })
                $r.Result = $(if (@($hit | Where-Object { $_.Severity -in 'High', 'Medium' }).Count) { 'Fail' } elseif ($hit.Count) { 'Review' } else { 'Pass' })
                $r.Evidence = $(if ($hit.Count) { (($hit | Select-Object -First 2 | ForEach-Object { $_.Finding }) -join '; ') } else { 'No NSG rules expose management ports' })
            }
            $zt = $bm.Sections | Where-Object { $_.Key -eq 'ZeroTrust' } | Select-Object -First 1
            foreach ($r in @($zt.Rows | Where-Object { $_.Pillar -eq 'Infrastructure' })) {
                $r.High = @($az | Where-Object { $_.Severity -eq 'High' }).Count; $r.Medium = @($az | Where-Object { $_.Severity -eq 'Medium' }).Count; $r.Low = @($az | Where-Object { $_.Severity -eq 'Low' }).Count
                $r.Score = [math]::Max(0, 100 - 12 * $r.High - 5 * $r.Medium - 2 * $r.Low)
            }
            $sum = $bm.Sections | Where-Object { $_.Key -eq 'Frameworks' } | Select-Object -First 1
            foreach ($r in @($sum.Rows)) {
                if ($r.Framework -eq 'Cyber Essentials' -and $ce) { $rs = @($ce.Rows); $r.Pass = @($rs | Where-Object { $_.Result -eq 'Pass' }).Count; $r.Fail = @($rs | Where-Object { $_.Result -eq 'Fail' }).Count; $r.Review = @($rs | Where-Object { $_.Result -eq 'Review' }).Count; $a = $r.Pass + $r.Fail + $r.Review; $r.Score = $(if ($a) { [int][math]::Round(100.0 * $r.Pass / $a) } else { $null }) }
                if ($r.Framework -eq 'Microsoft Zero Trust' -and $zt) { $rs = @($zt.Rows | Where-Object { $_.Pillar -ne 'Summary' }); $r.Pass = @($rs | Where-Object { $_.Score -ge 80 }).Count; $r.Fail = @($rs | Where-Object { $_.Score -lt 60 }).Count; $r.Review = @($rs | Where-Object { $_.Score -ge 60 -and $_.Score -lt 80 }).Count; $r.Score = [int][math]::Round((@($rs | Measure-Object Score -Average).Average)) }
            }
        }
        $t = @($ov.Tiles | Where-Object { $_.Title -eq 'Health checks' }) | Select-Object -First 1
        if ($t) { $t.Value = "$($hi + $md)"; $t.Sub = "$hi high, $md medium priority"; $t.State = $(if ($hi) { 'bad' } elseif ($md) { 'warn' } else { 'good' }) }
    }
}

# What the 2.0 interface receives: the stable export plus the session, settings and tracker it needs.
function Get-AevUiPayload {
    param($Model, [switch]$Demo)
    $data = ConvertTo-AevExportObject $Model
    $data['demo'] = [bool]$Demo
    $ctx = $null; if (-not $Demo) { try { $ctx = Get-MgContext } catch { } }
    $data['session'] = [ordered]@{
        account = $(if ($ctx) { "$($ctx.Account)" } else { "$($Model.Account)" }); authType = $(if ($ctx) { "$($ctx.AuthType)" } else { 'Demo' })
        scopes = @($(if ($ctx) { @($ctx.Scopes) } else { @($Scopes) })); required = @($Scopes); clientId = "$(Get-AevSetting 'ClientId')"; tenantId = "$(Get-AevSetting 'TenantId')"
        store = [bool]$script:IsStore; azure = [bool](@($Model.Pages | Where-Object { $_.Name -eq 'Azure' -and -not $_.NeedsConnect }).Count)
    }
    $data['settings'] = [ordered]@{
        inactiveDays = [int]$script:Settings.InactiveDays; staleDeviceDays = [int]$script:Settings.StaleDeviceDays; credentialExpiryDays = [int]$script:Settings.CredentialExpiryDays
        currency = "$($script:Settings.Currency)"; breakGlass = "$($script:Settings.BreakGlass)"; requiredTags = "$($script:Settings.RequiredTags)"
        brandCompany = "$($script:Settings.Brand.Company)"; brandColour = "$($script:Settings.Brand.Colour)"; ticketUrl = "$($script:Settings.TicketUrl)"
        notify = $script:Settings.Notify; webhooks = [ordered]@{ teams = [bool]"$($script:Settings.Webhooks.Teams)"; slack = [bool]"$($script:Settings.Webhooks.Slack)"; generic = [bool]"$($script:Settings.Webhooks.Generic)" }
    }
    $data['tracker'] = [ordered]@{ actions = $script:Settings.Actions; risk = $script:Settings.Risk }
    $data
}

if ($Report) {
    if (-not (Test-TermsAccepted)) {
        if ($AcceptTerms) { Set-TermsAccepted 'AcceptTerms switch (report)' }
        else {
            $msg = "AEV Terms of Use version $TermsVersion have not been accepted for this user. Run AEV once and accept them, or add -AcceptTerms to confirm you have read and accept TERMS.md."
            Write-Error $msg
            try { [Console]::Error.WriteLine($msg) } catch { }
            exit 3
        }
    }
    try { Invoke-AevHeadless; exit 0 }
    catch { Write-Error $_.Exception.Message; exit 1 }
}

# ---------------------------------------------------------------------------------------------
# UI definition (Fluent / Windows 11 style). Colours are DynamicResources set by Set-AevTheme.
# ---------------------------------------------------------------------------------------------
[xml]$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AEV - Azure Estate Viewer" Width="1480" Height="920" MinWidth="1040" MinHeight="660"
        WindowStartupLocation="CenterScreen" ResizeMode="CanResize"
        Background="{DynamicResource WindowBg}" Foreground="{DynamicResource TextPrimary}"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14"
        UseLayoutRounding="True" SnapsToDevicePixels="True">

  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="46" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>

  <Window.Resources>
    <FontFamily x:Key="IconFont">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <FontFamily x:Key="DisplayFont">Segoe UI Variable Display, Segoe UI</FontFamily>

    <!-- App logo: an isometric cube on an accent gradient -->
    <DrawingImage x:Key="AppLogo">
      <DrawingImage.Drawing>
        <DrawingGroup>
          <GeometryDrawing Geometry="M14,0 H50 A14,14 0 0 1 64,14 V50 A14,14 0 0 1 50,64 H14 A14,14 0 0 1 0,50 V14 A14,14 0 0 1 14,0 Z">
            <GeometryDrawing.Brush>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                <GradientStop Color="#0A5BD3" Offset="0"/>
                <GradientStop Color="#13B5C9" Offset="1"/>
              </LinearGradientBrush>
            </GeometryDrawing.Brush>
          </GeometryDrawing>
          <GeometryDrawing Brush="#FFFFFFFF" Geometry="M32,13 L49,22.5 L32,32 L15,22.5 Z"/>
          <GeometryDrawing Brush="#CCFFFFFF" Geometry="M15,24.5 L31,33.5 L31,51 L15,42 Z"/>
          <GeometryDrawing Brush="#8FFFFFFF" Geometry="M49,24.5 L49,42 L33,51 L33,33.5 Z"/>
        </DrawingGroup>
      </DrawingImage.Drawing>
    </DrawingImage>

    <!-- Buttons -->
    <Style x:Key="AccentButton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource AccentText}"/>
      <Setter Property="Background" Value="{DynamicResource Accent}"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="16,0"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.9"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.78"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="StandardButton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Background" Value="{DynamicResource ControlBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="12,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource ControlHover}"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.8"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SubtleButton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtlePressed}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="IconButton" TargetType="Button" BasedOn="{StaticResource SubtleButton}">
      <Setter Property="FontFamily" Value="{StaticResource IconFont}"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Width" Value="38"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
    </Style>

    <Style x:Key="CaptionButton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="FontFamily" Value="{StaticResource IconFont}"/>
      <Setter Property="FontSize" Value="10"/>
      <Setter Property="Width" Value="46"/>
      <Setter Property="Height" Value="46"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtlePressed}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="CloseButton" TargetType="Button" BasedOn="{StaticResource CaptionButton}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="Transparent">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#C42B1C"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#B22A1B"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Text input -->
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="CaretBrush" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="SelectionBrush" Value="{DynamicResource Accent}"/>
      <Setter Property="Background" Value="{DynamicResource InputBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource InputBorder}"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Grid>
              <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4"/>
              <Border x:Name="FocusLine" BorderBrush="{DynamicResource Accent}" BorderThickness="0,0,0,2" CornerRadius="0,0,4,4" Visibility="Collapsed"/>
              <Grid Margin="{TemplateBinding Padding}">
                <TextBlock x:Name="Hint" Text="{TemplateBinding Tag}" Foreground="{DynamicResource TextTertiary}" VerticalAlignment="Center" Visibility="Collapsed" IsHitTestVisible="False"/>
                <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
              </Grid>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="Text" Value=""><Setter TargetName="Hint" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource InputHover}"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="FocusLine" Property="Visibility" Value="Visible"/>
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource InputFocusBg}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="PlainTextBox" TargetType="TextBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="SelectionBrush" Value="{DynamicResource Accent}"/>
      <Setter Property="CaretBrush" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <ScrollViewer x:Name="PART_ContentHost" Focusable="False" HorizontalScrollBarVisibility="Disabled" VerticalScrollBarVisibility="Disabled"/>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ComboBox -->
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Grid Margin="0,1">
              <Border x:Name="Bd" Background="Transparent" CornerRadius="4"/>
              <Border x:Name="Pill" Width="3" Height="14" CornerRadius="1.5" Background="{DynamicResource Accent}" HorizontalAlignment="Left" Visibility="Collapsed"/>
              <ContentPresenter Margin="{TemplateBinding Padding}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleSelected}"/>
                <Setter TargetName="Pill" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Padding" Value="11,0,34,0"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Focusable="False" ClickMode="Press" Cursor="Hand"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="Bd" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" CornerRadius="4">
                      <TextBlock Text="&#xE70D;" FontFamily="{StaticResource IconFont}" FontSize="10" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0" Foreground="{DynamicResource TextSecondary}"/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource ControlHover}"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter IsHitTestVisible="False" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" HorizontalAlignment="Left"
                                Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
              <Popup x:Name="PART_Popup" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade" VerticalOffset="2"
                     IsOpen="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}}">
                <Border Margin="8,0,8,12" Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="8" Padding="4"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="380">
                  <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="4" Direction="270" Opacity="0.2"/></Border.Effect>
                  <ScrollViewer VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Thin, modern scroll bars -->
    <Style x:Key="ScrollThumb" TargetType="Thumb">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Thumb">
            <Border x:Name="Bd" Background="{DynamicResource ScrollThumb}" CornerRadius="3" Margin="3"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TextSecondary}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ScrollPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="12"/>
      <Setter Property="MinWidth" Value="12"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
              <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}"/></Track.Thumb>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="12"/>
          <Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track" IsDirectionReversed="False">
                  <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                  <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}"/></Track.Thumb>
                  <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <!-- Tooltip -->
    <Style TargetType="ToolTip">
      <Setter Property="HasDropShadow" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToolTip">
            <Border Margin="8" Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="6" Padding="10,6" MaxWidth="420">
              <Border.Effect><DropShadowEffect BlurRadius="12" ShadowDepth="2" Direction="270" Opacity="0.16"/></Border.Effect>
              <ContentPresenter TextElement.Foreground="{DynamicResource TextPrimary}" TextElement.FontSize="12.5">
                <ContentPresenter.Resources>
                  <Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
                </ContentPresenter.Resources>
              </ContentPresenter>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Progress bar (thin, accent) -->
    <Style x:Key="FluentProgress" TargetType="ProgressBar">
      <Setter Property="Foreground" Value="{DynamicResource Accent}"/>
      <Setter Property="Background" Value="{DynamicResource Divider}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="2"/>
              <Border x:Name="PART_Indicator" Background="{TemplateBinding Foreground}" CornerRadius="2" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Navigation -->
    <Style x:Key="NavList" TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBox">
            <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="NavItem" TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Height" Value="38"/>
      <Setter Property="Margin" Value="6,1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Grid>
              <Border x:Name="Bd" Background="Transparent" CornerRadius="5"/>
              <Border x:Name="Pill" Width="3" Height="16" CornerRadius="1.5" Background="{DynamicResource Accent}" HorizontalAlignment="Left" Visibility="Collapsed"/>
              <ContentPresenter VerticalAlignment="Center" Margin="12,0,10,0"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleSelected}"/>
                <Setter TargetName="Pill" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Data grid -->
    <Style TargetType="DataGrid">
      <Setter Property="AutoGenerateColumns" Value="True"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="HeadersVisibility" Value="Column"/>
      <Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="{DynamicResource Divider}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="RowBackground" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="CanUserResizeRows" Value="False"/>
      <Setter Property="SelectionMode" Value="Extended"/>
      <Setter Property="SelectionUnit" Value="FullRow"/>
      <Setter Property="ClipboardCopyMode" Value="IncludeHeader"/>
      <Setter Property="MaxHeight" Value="520"/>
      <Setter Property="RowHeight" Value="36"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="MaxColumnWidth" Value="460"/>
      <Setter Property="MinColumnWidth" Value="60"/>
      <Setter Property="VerticalScrollBarVisibility" Value="Auto"/>
      <Setter Property="HorizontalScrollBarVisibility" Value="Auto"/>
      <Setter Property="EnableRowVirtualization" Value="True"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Height" Value="38"/>
      <Setter Property="Padding" Value="14,0,10,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridColumnHeader">
            <Grid>
              <Border Background="{TemplateBinding Background}" BorderBrush="{DynamicResource Divider}" BorderThickness="0,0,0,1" Padding="{TemplateBinding Padding}">
                <DockPanel>
                  <TextBlock x:Name="SortGlyph" DockPanel.Dock="Right" FontFamily="{StaticResource IconFont}" FontSize="9" Margin="6,0,0,0" VerticalAlignment="Center" Visibility="Collapsed" Text="&#xE70E;"/>
                  <ContentPresenter VerticalAlignment="Center"/>
                </DockPanel>
              </Border>
              <Thumb x:Name="PART_RightHeaderGripper" HorizontalAlignment="Right" Width="8" Cursor="SizeWE" Opacity="0"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="SortDirection" Value="Ascending">
                <Setter TargetName="SortGlyph" Property="Visibility" Value="Visible"/>
                <Setter TargetName="SortGlyph" Property="Text" Value="&#xE70E;"/>
              </Trigger>
              <Trigger Property="SortDirection" Value="Descending">
                <Setter TargetName="SortGlyph" Property="Visibility" Value="Visible"/>
                <Setter TargetName="SortGlyph" Property="Text" Value="&#xE70D;"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{DynamicResource AccentSoft}"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="Padding" Value="14,0,10,0"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridCell">
            <Border Background="Transparent" Padding="{TemplateBinding Padding}">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/></Trigger>
      </Style.Triggers>
    </Style>

    <!-- Cards -->
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource CardBg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource CardBorder}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="FeatureCard" TargetType="Border" BasedOn="{StaticResource Card}">
      <Setter Property="Padding" Value="16,14"/>
      <Setter Property="Margin" Value="0,0,12,12"/>
    </Style>
    <Style x:Key="FeatureIcon" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource IconFont}"/>
      <Setter Property="FontSize" Value="20"/>
      <Setter Property="Foreground" Value="{DynamicResource Accent}"/>
    </Style>
    <Style x:Key="FeatureTitle" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,10,0,2"/>
    </Style>
    <Style x:Key="FeatureText" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <Style x:Key="SettingTitle" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/>
    </Style>
    <Style x:Key="SettingText" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,2,0,0"/>
    </Style>
    <Style x:Key="SettingRow" TargetType="Border" BasedOn="{StaticResource Card}">
      <Setter Property="Padding" Value="18,14"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
      <Setter Property="MinHeight" Value="68"/>
    </Style>
    <Style x:Key="SectionLabel" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="2,22,0,8"/>
    </Style>

    <!-- Menus, checkboxes, search launcher, chip button -->
    <Style TargetType="ContextMenu">
      <Setter Property="OverridesDefaultStyle" Value="True"/>
      <Setter Property="HasDropShadow" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ContextMenu">
            <Border Margin="8" Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="8" Padding="4" MinWidth="220">
              <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="4" Direction="270" Opacity="0.2"/></Border.Effect>
              <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="460">
                <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle"/>
              </ScrollViewer>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="MenuItem">
            <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="8,7,16,7" Margin="0,1">
              <DockPanel>
                <TextBlock x:Name="Check" Width="22" FontFamily="{StaticResource IconFont}" FontSize="12" Text="&#xE73E;" VerticalAlignment="Center" Visibility="Hidden" Foreground="{DynamicResource Accent}"/>
                <ContentPresenter ContentSource="Header" RecognizesAccessKey="True" VerticalAlignment="Center"/>
              </DockPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="Check" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="{x:Static MenuItem.SeparatorStyleKey}" TargetType="Separator">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Separator"><Border Height="1" Margin="6,4" Background="{DynamicResource Divider}"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="Box" Width="20" Height="20" CornerRadius="4" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" Background="{DynamicResource ControlBg}" VerticalAlignment="Center">
                <TextBlock x:Name="Mark" Text="&#xE73E;" FontFamily="{StaticResource IconFont}" FontSize="12" Foreground="{DynamicResource AccentText}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Box" Property="Background" Value="{DynamicResource Accent}"/>
                <Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource Accent}"/>
                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SearchLaunch" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Height="32" CornerRadius="6" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" Background="{DynamicResource InputBg}" Padding="12,0,6,0">
              <DockPanel>
                <Border DockPanel.Dock="Right" CornerRadius="4" Padding="6,1" Background="{DynamicResource NeutralSoft}" VerticalAlignment="Center">
                  <TextBlock Text="Ctrl+K" FontSize="11" Foreground="{DynamicResource TextSecondary}"/>
                </Border>
                <TextBlock Text="&#xE721;" FontFamily="{StaticResource IconFont}" FontSize="13" VerticalAlignment="Center" Foreground="{DynamicResource TextSecondary}"/>
                <TextBlock Text="Search people, devices, groups, apps..." Margin="10,0,0,0" FontSize="13" VerticalAlignment="Center" Foreground="{DynamicResource TextTertiary}" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource InputHover}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ChipButton" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="16" Background="{DynamicResource SubtleHover}" Padding="{TemplateBinding Padding}">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleSelected}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SearchItem" TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" Background="Transparent" CornerRadius="6" Padding="10,7" Margin="0,1">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource SubtleHover}"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource AccentSoft}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="RootBorder" BorderBrush="{DynamicResource WindowBorder}" BorderThickness="1">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="46"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>

      <!-- Title bar -->
      <Grid Grid.Row="0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,0,0">
          <Button x:Name="BtnNavToggle" Style="{StaticResource IconButton}" Content="&#xE700;" ToolTip="Expand or collapse navigation"/>
          <Image Source="{StaticResource AppLogo}" Width="18" Height="18" Margin="10,0,10,0"/>
          <TextBlock Text="AEV" FontSize="13" FontWeight="SemiBold" VerticalAlignment="Center"/>
          <TextBlock Text="Azure Estate Viewer" FontSize="12" Foreground="{DynamicResource TextSecondary}" Margin="8,1,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <Button x:Name="BtnSearch" Grid.Column="1" Style="{StaticResource SearchLaunch}" Width="420" MaxWidth="420" Margin="16,0" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed" ToolTip="Search everything (Ctrl+K)"/>
        <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Top">
          <Button x:Name="TenantChip" Style="{StaticResource ChipButton}" Visibility="Collapsed" Margin="0,7,6,0" Height="32" Padding="4,0,10,0">
            <StackPanel Orientation="Horizontal">
              <Border Width="24" Height="24" CornerRadius="12" Background="{DynamicResource Accent}" VerticalAlignment="Center">
                <TextBlock x:Name="AvatarText" Foreground="{DynamicResource AccentText}" FontSize="10" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <StackPanel Margin="8,0,0,0" VerticalAlignment="Center">
                <TextBlock x:Name="TenantTitle" FontSize="12" FontWeight="SemiBold" MaxWidth="220" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="AccountTitle" FontSize="10.5" Foreground="{DynamicResource TextSecondary}" MaxWidth="220" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
              <TextBlock Text="&#xE70D;" FontFamily="{StaticResource IconFont}" FontSize="9" Margin="10,0,0,0" VerticalAlignment="Center" Foreground="{DynamicResource TextSecondary}"/>
            </StackPanel>
          </Button>
          <Button x:Name="BtnSignOut" Style="{StaticResource IconButton}" Content="&#xE748;" ToolTip="Sign out" Visibility="Collapsed" Margin="0,6,0,0"/>
          <Button x:Name="BtnTheme" Style="{StaticResource IconButton}" Content="&#xE706;" ToolTip="Switch light / dark theme" Margin="0,6,8,0"/>
          <Button x:Name="BtnMin" Style="{StaticResource CaptionButton}" Content="&#xE921;" ToolTip="Minimise"/>
          <Button x:Name="BtnMax" Style="{StaticResource CaptionButton}" Content="&#xE922;" ToolTip="Maximise"/>
          <Button x:Name="BtnClose" Style="{StaticResource CloseButton}" Content="&#xE8BB;" ToolTip="Close"/>
        </StackPanel>
      </Grid>

      <!-- Body -->
      <Grid Grid.Row="1">
        <Grid.ColumnDefinitions>
          <ColumnDefinition x:Name="NavColumn" Width="264"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <DockPanel Grid.Column="0" Margin="0,2,0,10">
          <StackPanel DockPanel.Dock="Bottom">
            <Border Height="1" Background="{DynamicResource Divider}" Margin="14,6,14,6"/>
            <ListBox x:Name="NavFooter" Style="{StaticResource NavList}" ItemContainerStyle="{StaticResource NavItem}"/>
            <TextBlock x:Name="StatusText" Margin="20,10,14,0" FontSize="11.5" Foreground="{DynamicResource TextTertiary}" TextWrapping="Wrap" Text="Not signed in"/>
          </StackPanel>
          <ListBox x:Name="Nav" Style="{StaticResource NavList}" ItemContainerStyle="{StaticResource NavItem}"/>
        </DockPanel>

        <!-- Content layer -->
        <Border Grid.Column="1" Background="{DynamicResource LayerBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1,1,0,0" CornerRadius="8,0,0,0">
          <Grid ClipToBounds="True">
            <ContentControl x:Name="PageHost" Visibility="Collapsed" Focusable="False"/>

            <!-- Landing -->
            <ScrollViewer x:Name="LandingView" VerticalScrollBarVisibility="Auto">
              <Grid>
                <Ellipse Width="620" Height="620" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-240,-160,0" IsHitTestVisible="False">
                  <Ellipse.Fill>
                    <RadialGradientBrush>
                      <GradientStop Color="#550A5BD3" Offset="0"/>
                      <GradientStop Color="#000A5BD3" Offset="1"/>
                    </RadialGradientBrush>
                  </Ellipse.Fill>
                </Ellipse>
                <Ellipse Width="520" Height="520" HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="-180,0,0,-220" IsHitTestVisible="False">
                  <Ellipse.Fill>
                    <RadialGradientBrush>
                      <GradientStop Color="#4013B5C9" Offset="0"/>
                      <GradientStop Color="#0013B5C9" Offset="1"/>
                    </RadialGradientBrush>
                  </Ellipse.Fill>
                </Ellipse>
                <StackPanel MaxWidth="1180" Margin="48,44,48,40" VerticalAlignment="Center">
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="1.05*"/>
                      <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center" Margin="0,0,36,0">
                      <Border HorizontalAlignment="Left" CornerRadius="12" Padding="10,4" Background="{DynamicResource AccentSoft}">
                        <TextBlock Text="Open source  &#183;  Read-only  &#183;  Runs on your PC" FontSize="12" FontWeight="SemiBold" Foreground="{DynamicResource Accent}"/>
                      </Border>
                      <TextBlock Text="Your whole Microsoft cloud estate, in one window." FontFamily="{StaticResource DisplayFont}" FontSize="42" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,18,0,0" LineHeight="50"/>
                      <TextBlock Text="AEV pulls identity, security, licences, devices, apps and service health from Microsoft Graph, then tells you what needs attention and how to fix it."
                                 FontSize="16" Foreground="{DynamicResource TextSecondary}" TextWrapping="Wrap" Margin="0,14,0,0" LineHeight="24"/>
                      <StackPanel Orientation="Horizontal" Margin="0,28,0,0">
                        <Button x:Name="BtnSignIn" Style="{StaticResource AccentButton}" Height="42" Padding="24,0">
                          <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE77B;" FontFamily="{StaticResource IconFont}" FontSize="16" VerticalAlignment="Center"/>
                            <TextBlock Text="Sign in with Microsoft" Margin="10,0,0,0" FontWeight="SemiBold" VerticalAlignment="Center"/>
                          </StackPanel>
                        </Button>
                        <Button x:Name="BtnDemo" Style="{StaticResource SubtleButton}" Height="42" Margin="8,0,0,0" Padding="18,0" ToolTip="Open AEV on a fictional company with realistic sample data. No sign-in needed.">
                          <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE768;" FontFamily="{StaticResource IconFont}" FontSize="14" VerticalAlignment="Center"/>
                            <TextBlock Text="Explore the demo" Margin="8,0,0,0" FontWeight="SemiBold" VerticalAlignment="Center"/>
                          </StackPanel>
                        </Button>
                        <Button x:Name="BtnLandingSettings" Style="{StaticResource SubtleButton}" Height="42" Margin="8,0,0,0" Content="Sign-in options"/>
                      </StackPanel>
                      <StackPanel Orientation="Horizontal" Margin="2,18,0,0">
                        <TextBlock Text="&#xE72E;" FontFamily="{StaticResource IconFont}" FontSize="13" Foreground="{DynamicResource TextTertiary}" VerticalAlignment="Center"/>
                        <TextBlock Text="Delegated, read-only permissions. Nothing in your tenant is changed and no data leaves your PC."
                                   FontSize="12.5" Foreground="{DynamicResource TextTertiary}" Margin="8,0,0,0" VerticalAlignment="Center" TextWrapping="Wrap"/>
                      </StackPanel>
                    </StackPanel>

                    <!-- Dashboard preview illustration -->
                    <Grid Grid.Column="1" Height="360" VerticalAlignment="Center" IsHitTestVisible="False">
                      <Border Width="400" Height="290" CornerRadius="14" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,6,0,0"
                              Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" Opacity="0.7" RenderTransformOrigin="0.5,0.5">
                        <Border.RenderTransform><RotateTransform Angle="5"/></Border.RenderTransform>
                      </Border>
                      <Border Width="420" Height="300" CornerRadius="14" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,20"
                              Background="{DynamicResource CardBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1">
                        <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="10" Direction="270" Opacity="0.18"/></Border.Effect>
                        <Canvas Width="420" Height="300" ClipToBounds="True">
                          <Ellipse Canvas.Left="18" Canvas.Top="16" Width="9" Height="9" Fill="#FF5F57"/>
                          <Ellipse Canvas.Left="32" Canvas.Top="16" Width="9" Height="9" Fill="#FEBC2E"/>
                          <Ellipse Canvas.Left="46" Canvas.Top="16" Width="9" Height="9" Fill="#28C840"/>
                          <Rectangle Canvas.Left="18" Canvas.Top="40" Width="384" Height="1" Fill="{DynamicResource Divider}"/>
                          <!-- side nav -->
                          <Rectangle Canvas.Left="18" Canvas.Top="58" Width="70" Height="8" RadiusX="4" RadiusY="4" Fill="{DynamicResource AccentSoft}"/>
                          <Rectangle Canvas.Left="18" Canvas.Top="76" Width="58" Height="8" RadiusX="4" RadiusY="4" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="18" Canvas.Top="94" Width="64" Height="8" RadiusX="4" RadiusY="4" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="18" Canvas.Top="112" Width="52" Height="8" RadiusX="4" RadiusY="4" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="18" Canvas.Top="130" Width="60" Height="8" RadiusX="4" RadiusY="4" Fill="{DynamicResource NeutralSoft}"/>
                          <!-- tiles -->
                          <Rectangle Canvas.Left="104" Canvas.Top="56" Width="92" Height="58" RadiusX="8" RadiusY="8" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="114" Canvas.Top="66" Width="16" Height="16" RadiusX="4" RadiusY="4" Fill="{DynamicResource GoodSoft}"/>
                          <Rectangle Canvas.Left="114" Canvas.Top="90" Width="44" Height="12" RadiusX="3" RadiusY="3" Fill="{DynamicResource Good}"/>
                          <Rectangle Canvas.Left="206" Canvas.Top="56" Width="92" Height="58" RadiusX="8" RadiusY="8" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="216" Canvas.Top="66" Width="16" Height="16" RadiusX="4" RadiusY="4" Fill="{DynamicResource WarnSoft}"/>
                          <Rectangle Canvas.Left="216" Canvas.Top="90" Width="34" Height="12" RadiusX="3" RadiusY="3" Fill="{DynamicResource Warn}"/>
                          <Rectangle Canvas.Left="308" Canvas.Top="56" Width="94" Height="58" RadiusX="8" RadiusY="8" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="318" Canvas.Top="66" Width="16" Height="16" RadiusX="4" RadiusY="4" Fill="{DynamicResource BadSoft}"/>
                          <Rectangle Canvas.Left="318" Canvas.Top="90" Width="26" Height="12" RadiusX="3" RadiusY="3" Fill="{DynamicResource Bad}"/>
                          <!-- line chart card -->
                          <Rectangle Canvas.Left="104" Canvas.Top="126" Width="194" Height="150" RadiusX="8" RadiusY="8" Fill="{DynamicResource NeutralSoft}" Opacity="0.6"/>
                          <Path Canvas.Left="0" Canvas.Top="0" Fill="{DynamicResource Chart1}" Opacity="0.15" Data="M 116,250 L 116,226 L 142,214 L 166,220 L 190,196 L 216,200 L 240,176 L 264,170 L 286,152 L 286,250 Z"/>
                          <Path Canvas.Left="0" Canvas.Top="0" Stroke="{DynamicResource Chart1}" StrokeThickness="2.5" StrokeLineJoin="Round" Data="M 116,226 L 142,214 L 166,220 L 190,196 L 216,200 L 240,176 L 264,170 L 286,152"/>
                          <Ellipse Canvas.Left="281" Canvas.Top="147" Width="10" Height="10" Fill="{DynamicResource Chart1}" Stroke="{DynamicResource CardBg}" StrokeThickness="2"/>
                          <!-- donut card -->
                          <Rectangle Canvas.Left="308" Canvas.Top="126" Width="94" Height="150" RadiusX="8" RadiusY="8" Fill="{DynamicResource NeutralSoft}" Opacity="0.6"/>
                          <Path Stroke="{DynamicResource Chart1}" StrokeThickness="10" Data="M 355,162 A 28,28 0 1 1 330.8,204"/>
                          <Path Stroke="{DynamicResource Chart2}" StrokeThickness="10" Data="M 329.2,201 A 28,28 0 0 1 335,170"/>
                          <Path Stroke="{DynamicResource Chart3}" StrokeThickness="10" Data="M 337,168 A 28,28 0 0 1 352,162.2"/>
                          <Rectangle Canvas.Left="322" Canvas.Top="234" Width="66" Height="7" RadiusX="3" RadiusY="3" Fill="{DynamicResource NeutralSoft}"/>
                          <Rectangle Canvas.Left="322" Canvas.Top="248" Width="50" Height="7" RadiusX="3" RadiusY="3" Fill="{DynamicResource NeutralSoft}"/>
                        </Canvas>
                      </Border>
                      <!-- floating score chip -->
                      <Border HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="0,0,0,0" CornerRadius="12" Padding="14,10"
                              Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1">
                        <Border.Effect><DropShadowEffect BlurRadius="20" ShadowDepth="4" Direction="270" Opacity="0.18"/></Border.Effect>
                        <StackPanel Orientation="Horizontal">
                          <Border Width="34" Height="34" CornerRadius="17" Background="{DynamicResource GoodSoft}">
                            <TextBlock Text="&#xE73E;" FontFamily="{StaticResource IconFont}" FontSize="15" Foreground="{DynamicResource Good}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                          </Border>
                          <StackPanel Margin="10,0,0,0" VerticalAlignment="Center">
                            <TextBlock Text="Health score 86" FontWeight="SemiBold" FontSize="13"/>
                            <TextBlock Text="2 issues to review" FontSize="11.5" Foreground="{DynamicResource TextSecondary}"/>
                          </StackPanel>
                        </StackPanel>
                      </Border>
                    </Grid>
                  </Grid>

                  <UniformGrid Columns="3" Margin="0,40,-12,0">
                    <Border Style="{StaticResource FeatureCard}"><StackPanel>
                      <TextBlock Style="{StaticResource FeatureIcon}" Text="&#xE8D7;"/>
                      <TextBlock Style="{StaticResource FeatureTitle}" Text="Identity &amp; access"/>
                      <TextBlock Style="{StaticResource FeatureText}" Text="MFA coverage gaps, Conditional Access, break-glass checks, Global Admins and PIM."/>
                    </StackPanel></Border>
                    <Border Style="{StaticResource FeatureCard}"><StackPanel>
                      <TextBlock Style="{StaticResource FeatureIcon}" Text="&#xEA18;"/>
                      <TextBlock Style="{StaticResource FeatureTitle}" Text="Security posture"/>
                      <TextBlock Style="{StaticResource FeatureText}" Text="Secure Score trend, the actions worth most points, risky apps, alerts and risky users."/>
                    </StackPanel></Border>
                    <Border Style="{StaticResource FeatureCard}"><StackPanel>
                      <TextBlock Style="{StaticResource FeatureIcon}" Text="&#xE8C7;"/>
                      <TextBlock Style="{StaticResource FeatureTitle}" Text="Licences &amp; savings"/>
                      <TextBlock Style="{StaticResource FeatureText}" Text="See what licences on disabled and inactive accounts are costing you each month."/>
                    </StackPanel></Border>
                    <Border Style="{StaticResource FeatureCard}"><StackPanel>
                      <TextBlock Style="{StaticResource FeatureIcon}" Text="&#xE81C;"/>
                      <TextBlock Style="{StaticResource FeatureTitle}" Text="Change tracking"/>
                      <TextBlock Style="{StaticResource FeatureText}" Text="Every refresh is compared with the last: new admins, new issues, trends over time."/>
                    </StackPanel></Border>
                    <Border Style="{StaticResource FeatureCard}"><StackPanel>
                      <TextBlock Style="{StaticResource FeatureIcon}" Text="&#xEB95;"/>
                      <TextBlock Style="{StaticResource FeatureTitle}" Text="Apps &amp; certificates"/>
                      <TextBlock Style="{StaticResource FeatureText}" Text="Never miss an expiring app secret or SAML signing certificate again."/>
                    </StackPanel></Border>
                    <Border Style="{StaticResource FeatureCard}"><StackPanel>
                      <TextBlock Style="{StaticResource FeatureIcon}" Text="&#xE90F;"/>
                      <TextBlock Style="{StaticResource FeatureTitle}" Text="Fix-it guidance"/>
                      <TextBlock Style="{StaticResource FeatureText}" Text="Each finding explains why it matters, how to fix it, and gives a PowerShell starting point."/>
                    </StackPanel></Border>
                  </UniformGrid>
                </StackPanel>
              </Grid>
            </ScrollViewer>

            <!-- Loading (skeleton) -->
            <Grid x:Name="LoadingView" Visibility="Collapsed">
              <ScrollViewer VerticalScrollBarVisibility="Disabled">
                <StackPanel Margin="36,26,24,32">
                  <Border Style="{StaticResource Card}" Padding="18,14" Margin="0,0,12,20">
                    <DockPanel>
                      <Grid Width="28" Height="28" RenderTransformOrigin="0.5,0.5" VerticalAlignment="Center">
                        <Grid.RenderTransform><RotateTransform x:Name="SpinnerRotate" Angle="0"/></Grid.RenderTransform>
                        <Ellipse Stroke="{DynamicResource Divider}" StrokeThickness="3"/>
                        <Path Stroke="{DynamicResource Accent}" StrokeThickness="3" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M 14,1.5 A 12.5,12.5 0 0 1 26.5,14"/>
                      </Grid>
                      <StackPanel Margin="16,0,0,0" VerticalAlignment="Center">
                        <DockPanel>
                          <TextBlock x:Name="LoadingPct" DockPanel.Dock="Right" FontSize="12" Foreground="{DynamicResource TextSecondary}"/>
                          <TextBlock Text="Reading your estate" FontSize="15" FontWeight="SemiBold"/>
                        </DockPanel>
                        <TextBlock x:Name="LoadingStep" Text="Starting" FontSize="12.5" Foreground="{DynamicResource TextSecondary}" Margin="0,2,0,8" TextTrimming="CharacterEllipsis"/>
                        <ProgressBar x:Name="LoadingBar" Style="{StaticResource FluentProgress}" Height="4" Maximum="100"/>
                      </StackPanel>
                    </DockPanel>
                  </Border>
                  <StackPanel x:Name="SkeletonHost"/>
                </StackPanel>
              </ScrollViewer>
            </Grid>

            <!-- Settings -->
            <ScrollViewer x:Name="SettingsView" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
              <StackPanel Margin="36,28,36,36" MaxWidth="1000" HorizontalAlignment="Stretch">
                <TextBlock Text="Settings" FontFamily="{StaticResource DisplayFont}" FontSize="28" FontWeight="SemiBold"/>
                <TextBlock Style="{StaticResource SectionLabel}" Text="Appearance"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <ComboBox x:Name="SetTheme" DockPanel.Dock="Right" Width="220" VerticalAlignment="Center">
                      <ComboBoxItem Content="Use system setting"/>
                      <ComboBoxItem Content="Light"/>
                      <ComboBoxItem Content="Dark"/>
                    </ComboBox>
                    <TextBlock Text="&#xE790;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="App theme"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Follows your Windows theme and accent colour by default."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <ComboBox x:Name="SetMica" DockPanel.Dock="Right" Width="220" VerticalAlignment="Center">
                      <ComboBoxItem Content="On (Windows 11)"/>
                      <ComboBoxItem Content="Off"/>
                    </ComboBox>
                    <TextBlock Text="&#xE771;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Mica backdrop"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Translucent Windows 11 material behind the window. Takes effect next time AEV starts."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <ComboBox x:Name="SetDensity" DockPanel.Dock="Right" Width="220" VerticalAlignment="Center">
                      <ComboBoxItem Content="Comfortable"/>
                      <ComboBoxItem Content="Compact"/>
                    </ComboBox>
                    <TextBlock Text="&#xE8FD;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Table density"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Compact fits more rows on screen."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <TextBlock Style="{StaticResource SectionLabel}" Text="Licence costs"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetCurrency" DockPanel.Dock="Right" Width="120" VerticalAlignment="Center" Tag="$"/>
                    <TextBlock Text="&#xE8C7;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Currency symbol"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Shown in front of licence costs and savings, for example $, &#163; or &#8364;."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <Button x:Name="BtnEditPrices" DockPanel.Dock="Right" Style="{StaticResource StandardButton}" Content="Edit prices" VerticalAlignment="Center"/>
                    <TextBlock Text="&#xE70F;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Licence prices"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Monthly price per licence, by SKU part number. Starts with approximate US list prices - edit them to match your agreement and currency."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <TextBlock Style="{StaticResource SectionLabel}" Text="Checks"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetBreakGlass" DockPanel.Dock="Right" Width="380" VerticalAlignment="Center" Tag="breakglass1@contoso.onmicrosoft.com, ..."/>
                    <TextBlock Text="&#xE7BA;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Break-glass accounts"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Emergency access UPNs, comma separated. If blank, AEV looks for names like 'breakglass' or 'emergency'."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <TextBlock Style="{StaticResource SectionLabel}" Text="Automation"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <Button x:Name="BtnScheduleReport" DockPanel.Dock="Right" Style="{StaticResource StandardButton}" Content="Schedule a report..." VerticalAlignment="Center"/>
                    <TextBlock Text="&#xE823;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Scheduled reports"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Create a Windows scheduled task that runs AEV headless and saves (or emails) HTML, PDF, Excel and board reports."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <Button x:Name="BtnNotifyRules" DockPanel.Dock="Right" Style="{StaticResource StandardButton}" Content="Edit rules..." VerticalAlignment="Center"/>
                    <TextBlock Text="&#xEA8F;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Notification rules"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Get a Windows notification after a refresh when something important changes - Secure Score drops, a new Global Admin, new high-priority findings."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <Button x:Name="BtnOpenChecks" DockPanel.Dock="Right" Style="{StaticResource SubtleButton}" Content="Open checks folder" VerticalAlignment="Center"/>
                    <TextBlock Text="&#xE943;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Custom checks"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Drop your own .ps1 checks into the plug-ins folder. Each one receives the collected data and returns findings. A sample is created for you."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <Button x:Name="BtnRequiredTags" DockPanel.Dock="Right" Style="{StaticResource SubtleButton}" Content="Edit tags..." VerticalAlignment="Center"/>
                    <TextBlock Text="&#xE8EC;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Required Azure tags"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Tag names every Azure resource should have, used by the tag hygiene check."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <TextBlock Style="{StaticResource SectionLabel}" Text="History"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                      <Button x:Name="BtnOpenHistory" Style="{StaticResource SubtleButton}" Content="Open folder"/>
                      <Button x:Name="BtnClearHistory" Style="{StaticResource StandardButton}" Content="Clear history" Margin="8,0,0,0"/>
                    </StackPanel>
                    <TextBlock Text="&#xE81C;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Snapshots"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Each refresh saves a small snapshot on this PC (never uploaded) for change tracking and trends. The newest 300 per tenant are kept."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <TextBlock Style="{StaticResource SectionLabel}" Text="Thresholds"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetInactive" DockPanel.Dock="Right" Width="120" VerticalAlignment="Center"/>
                    <TextBlock Text="&#xE77B;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Inactive account (days)"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="No sign-in for this long counts as inactive. 7 to 730."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetStale" DockPanel.Dock="Right" Width="120" VerticalAlignment="Center"/>
                    <TextBlock Text="&#xE770;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Stale device (days)"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="No Intune check-in for this long counts as stale. 1 to 365."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetCred" DockPanel.Dock="Right" Width="120" VerticalAlignment="Center"/>
                    <TextBlock Text="&#xEB95;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Certificate and secret warning (days)"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Flag app secrets, certificates and SAML signing certificates expiring within this window. 7 to 365."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <TextBlock Style="{StaticResource SectionLabel}" Text="Sign-in"/>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetTenant" DockPanel.Dock="Right" Width="320" VerticalAlignment="Center" Tag="contoso.onmicrosoft.com"/>
                    <TextBlock Text="&#xE774;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="Tenant"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Tenant ID or domain. Optional with the default sign-in. Required if you use your own app registration below."/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <Border Style="{StaticResource SettingRow}">
                  <DockPanel>
                    <TextBox x:Name="SetClient" DockPanel.Dock="Right" Width="320" VerticalAlignment="Center" Tag="00000000-0000-0000-0000-000000000000"/>
                    <TextBlock Text="&#xE8D7;" FontFamily="{StaticResource IconFont}" FontSize="18" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Style="{StaticResource SettingTitle}" Text="App registration (client ID)"/>
                      <TextBlock Style="{StaticResource SettingText}" Text="Optional. Use your own Entra app registration instead of Microsoft Graph Command Line Tools. AEV then signs in with only the permissions consented on it. Needs a tenant ID and both redirect URIs: http://localhost and ms-appx-web://Microsoft.AAD.BrokerPlugin/&lt;client-id&gt;."/>
                    </StackPanel>
                  </DockPanel>
                </Border>

                <StackPanel Orientation="Horizontal" Margin="0,20,0,0">
                  <Button x:Name="BtnSaveSettings" Style="{StaticResource AccentButton}" Content="Save"/>
                  <Button x:Name="BtnOpenSettingsFolder" Style="{StaticResource SubtleButton}" Content="Open settings folder" Margin="8,0,0,0"/>
                </StackPanel>
                <TextBlock x:Name="SettingsNote" FontSize="12" Foreground="{DynamicResource TextTertiary}" Margin="2,12,0,0" TextWrapping="Wrap"
                           Text="Threshold changes apply at the next refresh. Sign-in changes apply at the next sign-in."/>
              </StackPanel>
            </ScrollViewer>

            <!-- About -->
            <ScrollViewer x:Name="AboutView" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
              <StackPanel Margin="36,28,36,36" MaxWidth="1000" HorizontalAlignment="Stretch">
                <TextBlock Text="About" FontFamily="{StaticResource DisplayFont}" FontSize="28" FontWeight="SemiBold"/>
                <Border Style="{StaticResource Card}" Padding="22" Margin="0,22,0,0">
                  <DockPanel>
                    <Image Source="{StaticResource AppLogo}" Width="64" Height="64" VerticalAlignment="Top"/>
                    <StackPanel Margin="20,0,0,0">
                      <TextBlock Text="AEV - Azure Estate Viewer" FontSize="20" FontWeight="SemiBold"/>
                      <TextBlock x:Name="AboutVersion" Foreground="{DynamicResource TextSecondary}" Margin="0,2,0,0"/>
                      <TextBlock TextWrapping="Wrap" Margin="0,12,0,0" Foreground="{DynamicResource TextSecondary}"
                                 Text="An open-source, all-in-one dashboard for your Microsoft cloud estate. Built with PowerShell and WPF, powered by Microsoft Graph."/>
                      <TextBlock Margin="0,6,0,0" Foreground="{DynamicResource TextSecondary}"><Run Text="An "/><Hyperlink x:Name="LinkAzureBlog" NavigateUri="https://azureblog.co.uk/aev/" Foreground="{DynamicResource Accent}">azureblog.co.uk</Hyperlink><Run Text=" project by Usamah Ali."/></TextBlock>
                      <StackPanel Orientation="Horizontal" Margin="0,16,0,0">
                        <Button x:Name="BtnGitHub" Style="{StaticResource StandardButton}">
                          <StackPanel Orientation="Horizontal">
                            <TextBlock Text="&#xE8A7;" FontFamily="{StaticResource IconFont}" FontSize="13" VerticalAlignment="Center"/>
                            <TextBlock Text="View on GitHub" Margin="8,0,0,0" VerticalAlignment="Center"/>
                          </StackPanel>
                        </Button>
                        <Button x:Name="BtnIssues" Style="{StaticResource SubtleButton}" Content="Report an issue" Margin="8,0,0,0"/>
                        <Button x:Name="BtnAzureBlog" Style="{StaticResource SubtleButton}" Content="azureblog.co.uk" Margin="8,0,0,0"/>
                        <Button x:Name="BtnCheckUpdates" Style="{StaticResource SubtleButton}" Content="Check for updates" Margin="8,0,0,0"/>
                      </StackPanel>
                      <TextBlock x:Name="UpdateText" FontSize="12" Foreground="{DynamicResource TextSecondary}" Margin="2,10,0,0" TextWrapping="Wrap"/>
                    </StackPanel>
                  </DockPanel>
                </Border>
                <TextBlock Style="{StaticResource SectionLabel}" Text="Privacy"/>
                <Border Style="{StaticResource Card}" Padding="20,16">
                  <TextBlock TextWrapping="Wrap" Foreground="{DynamicResource TextSecondary}"
                             Text="AEV runs entirely on your PC. Data goes only between your PC and Microsoft (Microsoft Graph and, if you connect Azure, Azure Resource Manager), using your own sign-in. The optional update check asks api.github.com for the latest version and sends no tenant data. There is no telemetry and no AEV server. Nothing is stored except your settings, snapshots, logs and any exports you choose to save."/>
                </Border>
                <TextBlock Style="{StaticResource SectionLabel}" Text="Permissions (read-only, delegated)"/>
                <Border Style="{StaticResource Card}" Padding="20,16">
                  <TextBlock x:Name="AboutScopes" TextWrapping="Wrap" Foreground="{DynamicResource TextSecondary}" FontFamily="Cascadia Mono, Consolas" FontSize="12"/>
                </Border>
                <TextBlock Style="{StaticResource SectionLabel}" Text="Licence"/>
                <Border Style="{StaticResource Card}" Padding="20,16">
                  <TextBlock TextWrapping="Wrap" Foreground="{DynamicResource TextSecondary}"
                             Text="Released under the MIT License. AEV is an independent project and is not affiliated with, sponsored or endorsed by Microsoft. Microsoft, Azure, Entra, Intune and Microsoft 365 are trademarks of the Microsoft group of companies."/>
                </Border>
                <TextBlock Style="{StaticResource SectionLabel}" Text="Terms of use"/>
                <Border Style="{StaticResource Card}" Padding="20,16">
                  <DockPanel>
                    <Button x:Name="BtnViewTerms" DockPanel.Dock="Right" Style="{StaticResource StandardButton}" Content="View terms" VerticalAlignment="Center" Margin="16,0,0,0"/>
                    <TextBlock x:Name="AboutTerms" TextWrapping="Wrap" Foreground="{DynamicResource TextSecondary}" VerticalAlignment="Center"/>
                  </DockPanel>
                </Border>
              </StackPanel>
            </ScrollViewer>

            <!-- Demo tenant pill -->
            <Border x:Name="DemoBanner" Visibility="Collapsed" HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="24,0,0,22" Panel.ZIndex="5"
                    CornerRadius="20" Padding="14,6,6,6" Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource AccentSoft}" BorderThickness="1">
              <Border.Effect><DropShadowEffect BlurRadius="22" ShadowDepth="4" Direction="270" Opacity="0.16"/></Border.Effect>
              <StackPanel Orientation="Horizontal">
                <Border CornerRadius="9" Padding="8,2" Background="{DynamicResource AccentSoft}" VerticalAlignment="Center">
                  <TextBlock Text="DEMO" FontSize="11" FontWeight="Bold" Foreground="{DynamicResource Accent}"/>
                </Border>
                <TextBlock Text="Harbourline Group is a fictional tenant. Everything here is sample data." FontSize="12.5" Foreground="{DynamicResource TextSecondary}" VerticalAlignment="Center" Margin="10,0,12,0"/>
                <Button x:Name="BtnDemoSignIn" Style="{StaticResource AccentButton}" Height="30" Padding="14,0" Content="Sign in to your tenant"/>
                <Button x:Name="BtnDemoExit" Style="{StaticResource SubtleButton}" Height="30" Padding="12,0" Margin="4,0,0,0" Content="Exit demo"/>
              </StackPanel>
            </Border>

            <!-- Thin progress line while refreshing -->
            <ProgressBar x:Name="TopProgress" Style="{StaticResource FluentProgress}" Height="3" VerticalAlignment="Top" Maximum="100" Visibility="Collapsed" Background="Transparent"/>

            <!-- Details drawer -->
            <Grid x:Name="DetailsLayer" Visibility="Collapsed">
              <Border x:Name="DetailsScrim" Background="{DynamicResource Scrim}"/>
              <Border x:Name="DetailsPanel" HorizontalAlignment="Right" Width="460" Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1,0,0,0">
                <Border.RenderTransform><TranslateTransform x:Name="DetailsShift" X="0"/></Border.RenderTransform>
                <Border.Effect><DropShadowEffect BlurRadius="28" ShadowDepth="0" Opacity="0.22"/></Border.Effect>
                <DockPanel>
                  <Grid DockPanel.Dock="Top" Margin="24,20,14,6">
                    <StackPanel Margin="0,0,46,0">
                      <TextBlock x:Name="DetailsKicker" FontSize="12" Foreground="{DynamicResource TextSecondary}"/>
                      <TextBlock x:Name="DetailsTitle" FontFamily="{StaticResource DisplayFont}" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,2,0,0"/>
                    </StackPanel>
                    <Button x:Name="BtnDetailsClose" Style="{StaticResource IconButton}" Content="&#xE711;" HorizontalAlignment="Right" VerticalAlignment="Top" ToolTip="Close (Esc)"/>
                  </Grid>
                  <Border DockPanel.Dock="Bottom" BorderBrush="{DynamicResource Divider}" BorderThickness="0,1,0,0" Padding="24,14,24,18">
                    <StackPanel Orientation="Horizontal">
                      <Button x:Name="BtnDetailsOpen" Style="{StaticResource AccentButton}" Visibility="Collapsed" Margin="0,0,8,0">
                        <StackPanel Orientation="Horizontal">
                          <TextBlock Text="&#xE8A7;" FontFamily="{StaticResource IconFont}" FontSize="13" VerticalAlignment="Center"/>
                          <TextBlock Text="Open in portal" Margin="8,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                      </Button>
                      <Button x:Name="BtnDetailsCopy" Style="{StaticResource StandardButton}">
                        <StackPanel Orientation="Horizontal">
                          <TextBlock Text="&#xE8C8;" FontFamily="{StaticResource IconFont}" FontSize="13" VerticalAlignment="Center"/>
                          <TextBlock Text="Copy details" Margin="8,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                      </Button>
                    </StackPanel>
                  </Border>
                  <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel x:Name="DetailsBody" Margin="24,8,24,16"/>
                  </ScrollViewer>
                </DockPanel>
              </Border>
            </Grid>

            <!-- Toast -->
            <Border x:Name="Toast" Visibility="Collapsed" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="24" MaxWidth="560"
                    Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="8" Padding="14,10,8,10">
              <Border.Effect><DropShadowEffect BlurRadius="20" ShadowDepth="3" Direction="270" Opacity="0.2"/></Border.Effect>
              <DockPanel>
                <TextBlock x:Name="ToastIcon" Text="&#xE73E;" FontFamily="{StaticResource IconFont}" FontSize="16" VerticalAlignment="Center" Foreground="{DynamicResource Good}"/>
                <Button x:Name="ToastClose" DockPanel.Dock="Right" Style="{StaticResource IconButton}" Content="&#xE711;" FontSize="11" Width="30" Height="30"/>
                <Button x:Name="ToastAction" DockPanel.Dock="Right" Style="{StaticResource SubtleButton}" Visibility="Collapsed" Margin="8,0,0,0" Foreground="{DynamicResource Accent}"/>
                <TextBlock x:Name="ToastText" Margin="12,0,0,0" VerticalAlignment="Center" TextWrapping="Wrap" FontSize="13"/>
              </DockPanel>
            </Border>
          </Grid>
        </Border>
      </Grid>

      <!-- Global search -->
      <Grid x:Name="SearchLayer" Grid.RowSpan="2" Visibility="Collapsed">
        <Border x:Name="SearchScrim" Background="{DynamicResource Scrim}"/>
        <Border VerticalAlignment="Top" HorizontalAlignment="Center" Width="700" Margin="0,64,0,0" Padding="12"
                Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="10">
          <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="8" Direction="270" Opacity="0.25"/></Border.Effect>
          <StackPanel>
            <Grid>
              <TextBox x:Name="SearchBox" Height="42" FontSize="15" Padding="40,0,12,0" Tag="Search people, devices, groups, apps, policies..."/>
              <TextBlock Text="&#xE721;" FontFamily="{StaticResource IconFont}" FontSize="15" Margin="14,0,0,0" VerticalAlignment="Center" HorizontalAlignment="Left" Foreground="{DynamicResource TextSecondary}" IsHitTestVisible="False"/>
            </Grid>
            <ListBox x:Name="SearchResults" Style="{StaticResource NavList}" ItemContainerStyle="{StaticResource SearchItem}" MaxHeight="440" Margin="0,8,0,0"/>
            <TextBlock x:Name="SearchHint" Margin="6,8,6,2" FontSize="11.5" Foreground="{DynamicResource TextTertiary}" TextWrapping="Wrap"
                       Text="Searches every table AEV loaded. Up and Down to move, Enter to open, Esc to close."/>
          </StackPanel>
        </Border>
      </Grid>

      <!-- Dialog -->
      <Grid x:Name="DialogLayer" Grid.RowSpan="2" Visibility="Collapsed">
        <Border Background="{DynamicResource Scrim}"/>
        <Border HorizontalAlignment="Center" VerticalAlignment="Center" Width="540" MaxHeight="660"
                Background="{DynamicResource FlyoutBg}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="10">
          <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="8" Direction="270" Opacity="0.25"/></Border.Effect>
          <DockPanel>
            <TextBlock x:Name="DialogTitle" DockPanel.Dock="Top" FontFamily="{StaticResource DisplayFont}" FontSize="20" FontWeight="SemiBold" Margin="24,20,24,4" TextWrapping="Wrap"/>
            <Border DockPanel.Dock="Bottom" BorderBrush="{DynamicResource Divider}" BorderThickness="0,1,0,0" Padding="24,14">
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="DialogOk" Style="{StaticResource AccentButton}" Content="Save" MinWidth="100"/>
                <Button x:Name="DialogCancel" Style="{StaticResource StandardButton}" Content="Cancel" MinWidth="100" Margin="8,0,0,0"/>
              </StackPanel>
            </Border>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <ContentControl x:Name="DialogBody" Margin="24,8,24,18" Focusable="False"/>
            </ScrollViewer>
          </DockPanel>
        </Border>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

if (-not (Test-TermsAccepted)) {
    if ($AcceptTerms) { Set-TermsAccepted 'AcceptTerms switch' }
    elseif (-not (Show-TermsDialog -Required)) { exit 0 }
}
$Window = [Windows.Markup.XamlReader]::Load([System.Xml.XmlNodeReader]::new($Xaml))
$Ui = @{}
foreach ($n in @(
        'RootBorder', 'BtnNavToggle', 'TenantChip', 'AvatarText', 'TenantTitle', 'AccountTitle', 'BtnSignOut', 'BtnTheme', 'BtnMin', 'BtnMax', 'BtnClose',
        'NavColumn', 'Nav', 'NavFooter', 'StatusText', 'PageHost', 'LandingView', 'LoadingView', 'SettingsView', 'AboutView', 'TopProgress',
        'SpinnerRotate', 'LoadingStep', 'LoadingBar', 'LoadingPct', 'SkeletonHost', 'BtnSignIn', 'BtnLandingSettings', 'BtnDemo', 'DemoBanner', 'BtnDemoExit', 'BtnDemoSignIn',
        'SetMica', 'SetCurrency', 'BtnEditPrices', 'SetBreakGlass', 'BtnOpenHistory', 'BtnClearHistory', 'SetDensity',
        'BtnSearch', 'SearchLayer', 'SearchScrim', 'SearchBox', 'SearchResults', 'SearchHint',
        'DialogLayer', 'DialogTitle', 'DialogOk', 'DialogCancel', 'DialogBody', 'BtnCheckUpdates', 'UpdateText',
        'SetTheme', 'SetInactive', 'SetStale', 'SetCred', 'SetTenant', 'SetClient', 'BtnSaveSettings', 'BtnOpenSettingsFolder',
        'AboutVersion', 'AboutScopes', 'BtnGitHub', 'BtnIssues', 'BtnAzureBlog', 'LinkAzureBlog', 'BtnViewTerms', 'AboutTerms',
        'BtnScheduleReport', 'BtnNotifyRules', 'BtnOpenChecks', 'BtnRequiredTags',
        'DetailsLayer', 'DetailsScrim', 'DetailsPanel', 'DetailsShift', 'DetailsKicker', 'DetailsTitle', 'BtnDetailsClose', 'BtnDetailsOpen', 'BtnDetailsCopy', 'DetailsBody',
        'Toast', 'ToastIcon', 'ToastText', 'ToastAction', 'ToastClose')) {
    $Ui[$n] = $Window.FindName($n)
}
$Window.Title = "$AppName - $AppFullName"
try { $Window.Icon = $Window.Resources['AppLogo'] } catch { }

$script:Model       = $null
$script:Pages       = @{}
$script:PageSearch  = @{}
$script:Sync        = $null
$script:Job         = $null
$script:Busy        = $false
$script:DemoMode    = $false
$script:CurrentPage = 'Overview'
$script:SuppressNav = $false
$script:DetailsItem = $null
$script:IconFont    = [Windows.Media.FontFamily]::new('Segoe Fluent Icons, Segoe MDL2 Assets')
$script:DisplayFont = [Windows.Media.FontFamily]::new('Segoe UI Variable Display, Segoe UI')

# ---------------------------------------------------------------------------------------------
# Theme
# ---------------------------------------------------------------------------------------------
$PaletteLight = @{
    WindowBg = '#F3F3F3'; LayerBg = '#F9F9F9'; CardBg = '#FFFFFF'; CardHover = '#FBFBFB'; CardBorder = '#E5E5E5'; FlyoutBg = '#FCFCFC'
    WindowBorder = '#CFCFCF'; Divider = '#EBEBEB'
    TextPrimary = '#1B1B1B'; TextSecondary = '#5C5C5C'; TextTertiary = '#8A8A8A'
    SubtleHover = '#0A000000'; SubtleSelected = '#0F000000'; SubtlePressed = '#06000000'
    InputBg = '#FFFFFF'; InputHover = '#FAFAFA'; InputFocusBg = '#FFFFFF'; InputBorder = '#D4D4D4'
    ControlBg = '#FFFFFF'; ControlHover = '#F6F6F6'; ControlBorder = '#D9D9D9'
    ScrollThumb = '#A8A8A8'; Scrim = '#33000000'
    Good = '#0F7B0F'; GoodSoft = '#DFF6DD'; Warn = '#9D5D00'; WarnSoft = '#FFF4CE'; Bad = '#C42B1C'; BadSoft = '#FDE7E9'
    Neutral = '#5C5C5C'; NeutralSoft = '#F0F0F0'; Na = '#9E9E9E'; NaSoft = '#F2F2F2'
    OnStatus = '#FFFFFF'
    Chart1 = '#257DE0'; Chart2 = '#F47230'; Chart3 = '#00B894'; Chart4 = '#F2A600'; Chart5 = '#EE7FAC'; Chart6 = '#008A17'; Chart7 = '#6A4CE2'; Chart8 = '#EC4647'
}
$PaletteDark = @{
    WindowBg = '#202020'; LayerBg = '#282828'; CardBg = '#2E2E2E'; CardHover = '#333333'; CardBorder = '#3A3A3A'; FlyoutBg = '#2C2C2C'
    WindowBorder = '#414141'; Divider = '#3A3A3A'
    TextPrimary = '#FFFFFF'; TextSecondary = '#CFCFCF'; TextTertiary = '#9B9B9B'
    SubtleHover = '#0FFFFFFF'; SubtleSelected = '#15FFFFFF'; SubtlePressed = '#0AFFFFFF'
    InputBg = '#2D2D2D'; InputHover = '#323232'; InputFocusBg = '#1F1F1F'; InputBorder = '#474747'
    ControlBg = '#363636'; ControlHover = '#3C3C3C'; ControlBorder = '#454545'
    ScrollThumb = '#6E6E6E'; Scrim = '#66000000'
    Good = '#6CCB5F'; GoodSoft = '#2D3A2B'; Warn = '#FCE100'; WarnSoft = '#433519'; Bad = '#FF99A4'; BadSoft = '#442726'
    Neutral = '#CFCFCF'; NeutralSoft = '#3A3A3A'; Na = '#7A7A7A'; NaSoft = '#333333'
    OnStatus = '#1B1B1B'
    Chart1 = '#338CED'; Chart2 = '#E76624'; Chart3 = '#00A888'; Chart4 = '#D28E05'; Chart5 = '#E24D8B'; Chart6 = '#0AAC23'; Chart7 = '#9887EF'; Chart8 = '#EB6263'
}

function New-Brush {
    param([string]$Hex)
    $b = ([Windows.Media.BrushConverter]::new()).ConvertFromString($Hex)
    $b.Freeze(); $b
}
function New-ColorBrush {
    param([Windows.Media.Color]$Color)
    $b = [Windows.Media.SolidColorBrush]::new($Color)
    $b.Freeze(); $b
}
function Merge-Color {
    param([Windows.Media.Color]$Color, [Windows.Media.Color]$Target, [double]$Amount)
    [Windows.Media.Color]::FromRgb(
        [byte][math]::Round($Color.R + ($Target.R - $Color.R) * $Amount),
        [byte][math]::Round($Color.G + ($Target.G - $Color.G) * $Amount),
        [byte][math]::Round($Color.B + ($Target.B - $Color.B) * $Amount))
}
function Get-SystemAccent {
    try {
        $v = Get-ItemPropertyValue -Path 'HKCU:\Software\Microsoft\Windows\DWM' -Name AccentColor -ErrorAction Stop
        $bytes = [BitConverter]::GetBytes([int]$v)   # stored as 0xAABBGGRR
        return [Windows.Media.Color]::FromRgb($bytes[0], $bytes[1], $bytes[2])
    }
    catch { return [Windows.Media.Color]::FromRgb(0, 120, 212) }
}
function Test-SystemDark {
    try { return ((Get-ItemPropertyValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop) -eq 0) }
    catch { return $false }
}
function Set-AevTheme {
    $mode = $script:Settings.Theme
    $dark = if ($mode -eq 'Dark') { $true } elseif ($mode -eq 'Light') { $false } else { Test-SystemDark }
    $script:IsDark = $dark
    $palette = if ($dark) { $PaletteDark } else { $PaletteLight }
    foreach ($k in $palette.Keys) { $Window.Resources[$k] = New-Brush $palette[$k] }
    $sys = Get-SystemAccent
    $accent = if ($dark) { Merge-Color $sys ([Windows.Media.Colors]::White) 0.45 } else { Merge-Color $sys ([Windows.Media.Colors]::Black) 0.12 }
    $soft = [Windows.Media.Color]::FromArgb($(if ($dark) { 0x40 } else { 0x22 }), $accent.R, $accent.G, $accent.B)
    $Window.Resources['Accent'] = New-ColorBrush $accent
    $Window.Resources['AccentSoft'] = New-ColorBrush $soft
    $Window.Resources['AccentText'] = New-Brush $(if ($dark) { '#000000' } else { '#FFFFFF' })
    $Window.Resources['Info'] = $Window.Resources['Accent']
    $Window.Resources['InfoSoft'] = $Window.Resources['AccentSoft']
    if ($script:MicaOn) {
        $Window.Resources['WindowBg'] = New-Brush '#00000000'
        $Window.Resources['LayerBg'] = New-Brush $(if ($dark) { '#4D2C2C2C' } else { '#80FFFFFF' })
        $Window.Resources['WindowBorder'] = New-Brush '#00000000'
    }
    if ($script:Hwnd -and $script:Hwnd -ne [IntPtr]::Zero) {
        try { $dm = [int]$dark; [void][AevNative2]::DwmSetWindowAttribute($script:Hwnd, 20, [ref]$dm, 4) } catch { }
    }
    $Ui.BtnTheme.Content = [string][char]$(if ($dark) { 0xE706 } else { 0xE708 })
}

# ---------------------------------------------------------------------------------------------
# Small element helpers (colours always by resource reference, so theme switches are live)
# ---------------------------------------------------------------------------------------------
function New-Thickness { param($L, $T, $R, $B) [Windows.Thickness]::new($L, $T, $R, $B) }
function Set-Res {
    param($Element, $Property, [string]$Key)
    $Element.SetResourceReference($Property, $Key)
}
function New-Text {
    param([string]$Text, [double]$Size = 14, [string]$Color = 'TextPrimary', [string]$Weight = 'Normal', [switch]$Wrap, [switch]$Display)
    $tb = [Windows.Controls.TextBlock]::new()
    $tb.Text = $Text; $tb.FontSize = $Size
    $tb.FontWeight = [Windows.FontWeights]::$Weight
    if ($Display) { $tb.FontFamily = $script:DisplayFont }
    if ($Wrap) { $tb.TextWrapping = 'Wrap' }
    Set-Res $tb ([Windows.Controls.TextBlock]::ForegroundProperty) $Color
    $tb
}
function New-Glyph {
    param([int]$Code, [double]$Size = 16, [string]$Color = 'TextPrimary')
    $tb = [Windows.Controls.TextBlock]::new()
    $tb.Text = [string][char]$Code
    $tb.FontFamily = $script:IconFont; $tb.FontSize = $Size
    $tb.VerticalAlignment = 'Center'
    Set-Res $tb ([Windows.Controls.TextBlock]::ForegroundProperty) $Color
    $tb
}
function New-Card {
    param($Padding = (New-Thickness 0 0 0 0))
    $b = [Windows.Controls.Border]::new()
    $b.Style = $Window.Resources['Card']
    $b.Padding = $Padding
    $b
}
function New-ButtonWithIcon {
    param([int]$Glyph, [string]$Text, [string]$Style = 'SubtleButton')
    $btn = [Windows.Controls.Button]::new()
    $btn.Style = $Window.Resources[$Style]
    $sp = [Windows.Controls.StackPanel]::new()
    $sp.Orientation = 'Horizontal'
    $g = [Windows.Controls.TextBlock]::new()
    $g.Text = [string][char]$Glyph; $g.FontFamily = $script:IconFont; $g.FontSize = 13; $g.VerticalAlignment = 'Center'
    [void]$sp.Children.Add($g)
    if ($Text) {
        $t = [Windows.Controls.TextBlock]::new()
        $t.Text = $Text; $t.Margin = (New-Thickness 8 0 0 0); $t.VerticalAlignment = 'Center'
        [void]$sp.Children.Add($t)
        try { [Windows.Automation.AutomationProperties]::SetName($btn, $Text) } catch { }
    }
    $btn.Content = $sp
    $btn
}
function New-InfoBar {
    param([string]$Kind = 'Warn', [string]$Title, [string]$Message)
    $b = [Windows.Controls.Border]::new()
    $b.CornerRadius = [Windows.CornerRadius]::new(6)
    $b.Padding = (New-Thickness 14 10 14 10)
    $b.BorderThickness = (New-Thickness 1 1 1 1)
    Set-Res $b ([Windows.Controls.Border]::BackgroundProperty) "${Kind}Soft"
    Set-Res $b ([Windows.Controls.Border]::BorderBrushProperty) 'CardBorder'
    $dp = [Windows.Controls.DockPanel]::new()
    $code = switch ($Kind) { 'Bad' { 0xEA39 } 'Good' { 0xE73E } 'Info' { 0xE946 } default { 0xE7BA } }
    $ic = New-Glyph $code 16 $Kind
    $ic.VerticalAlignment = 'Top'; $ic.Margin = (New-Thickness 0 1 12 0)
    [void]$dp.Children.Add($ic)
    $sp = [Windows.Controls.StackPanel]::new()
    if ($Title) { [void]$sp.Children.Add((New-Text $Title 13.5 'TextPrimary' 'SemiBold' -Wrap)) }
    if ($Message) { [void]$sp.Children.Add((New-Text $Message 12.5 'TextSecondary' -Wrap)) }
    [void]$dp.Children.Add($sp)
    $b.Child = $dp
    $b
}


# ---------------------------------------------------------------------------------------------
# Charts (native WPF shapes). Colours by resource key so they follow the theme.
# Categorical series use Chart1..Chart8 in fixed order; status uses Good/Warn/Bad.
# ---------------------------------------------------------------------------------------------
function New-Point { param([double]$X, [double]$Y) [Windows.Point]::new($X, $Y) }
function Set-CanvasPos { param($Element, [double]$X, [double]$Y) [Windows.Controls.Canvas]::SetLeft($Element, $X); [Windows.Controls.Canvas]::SetTop($Element, $Y) }

function New-ArcPath {
    param([double]$Cx, [double]$Cy, [double]$R, [double]$StartDeg, [double]$EndDeg, [double]$Thickness, [string]$Key)
    $a0 = $StartDeg * [math]::PI / 180; $a1 = $EndDeg * [math]::PI / 180
    $fig = [Windows.Media.PathFigure]::new()
    $fig.StartPoint = New-Point ($Cx + $R * [math]::Cos($a0)) ($Cy + $R * [math]::Sin($a0))
    $fig.IsClosed = $false
    $large = ($EndDeg - $StartDeg) -gt 180
    $arc = [Windows.Media.ArcSegment]::new((New-Point ($Cx + $R * [math]::Cos($a1)) ($Cy + $R * [math]::Sin($a1))), [Windows.Size]::new($R, $R), 0, $large, [Windows.Media.SweepDirection]::Clockwise, $true)
    [void]$fig.Segments.Add($arc)
    $geo = [Windows.Media.PathGeometry]::new()
    [void]$geo.Figures.Add($fig)
    $path = [Windows.Shapes.Path]::new()
    $path.Data = $geo
    $path.StrokeThickness = $Thickness
    $path.StrokeStartLineCap = 'Flat'; $path.StrokeEndLineCap = 'Flat'
    Set-Res $path ([Windows.Shapes.Shape]::StrokeProperty) $Key
    $path
}

function New-Donut {
    param($Segments, [double]$Size = 140, [double]$Thickness = 16, [string]$CenterValue = '', [string]$CenterLabel = '')
    $grid = [Windows.Controls.Grid]::new()
    $grid.Width = $Size; $grid.Height = $Size
    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.Width = $Size; $canvas.Height = $Size
    $segs = @($Segments | Where-Object { [double]$_.Value -gt 0 })
    $total = [double](($segs | Measure-Object Value -Sum).Sum)
    $r = ($Size - $Thickness) / 2; $c = $Size / 2

    $track = [Windows.Shapes.Ellipse]::new()
    $track.Width = $Size; $track.Height = $Size; $track.StrokeThickness = $Thickness
    Set-Res $track ([Windows.Shapes.Shape]::StrokeProperty) $(if ($segs.Count -eq 1) { $segs[0].Key } else { 'NeutralSoft' })
    if ($segs.Count -eq 1) { $track.ToolTip = "$($segs[0].Label): $($segs[0].Value) (100%)" }
    [void]$canvas.Children.Add($track)

    if ($segs.Count -gt 1 -and $total -gt 0) {
        $angle = -90.0
        $gap = (2.0 / $r) * 180 / [math]::PI
        foreach ($s in $segs) {
            $sweep = 360.0 * [double]$s.Value / $total
            $a0 = $angle + $gap / 2; $a1 = $angle + $sweep - $gap / 2
            if ($a1 -le $a0) { $a1 = $a0 + 0.6 }
            if ($a1 - $a0 -ge 359.9) { $a1 = $a0 + 359.9 }
            $p = New-ArcPath $c $c $r $a0 $a1 $Thickness $s.Key
            $p.ToolTip = '{0}: {1:N0} ({2:N0}%)' -f $s.Label, [double]$s.Value, (100 * [double]$s.Value / $total)
            [void]$canvas.Children.Add($p)
            $angle += $sweep
        }
    }
    [void]$grid.Children.Add($canvas)
    $center = [Windows.Controls.StackPanel]::new()
    $center.HorizontalAlignment = 'Center'; $center.VerticalAlignment = 'Center'; $center.IsHitTestVisible = $false
    if ($CenterValue) { $cv = New-Text $CenterValue 22 'TextPrimary' 'SemiBold' -Display; $cv.HorizontalAlignment = 'Center'; [void]$center.Children.Add($cv) }
    if ($CenterLabel) { $cl = New-Text $CenterLabel 11 'TextSecondary'; $cl.HorizontalAlignment = 'Center'; [void]$center.Children.Add($cl) }
    [void]$grid.Children.Add($center)
    Add-GrowOnLoad $grid 'Pop'
    $grid
}

function New-Legend {
    param($Segments)
    $sp = [Windows.Controls.StackPanel]::new()
    $sp.VerticalAlignment = 'Center'
    $total = [double](($Segments | Measure-Object Value -Sum).Sum)
    foreach ($s in $Segments) {
        $row = [Windows.Controls.DockPanel]::new()
        $row.Margin = (New-Thickness 0 3 0 3)
        $sw = [Windows.Controls.Border]::new()
        $sw.Width = 10; $sw.Height = 10; $sw.CornerRadius = [Windows.CornerRadius]::new(3); $sw.VerticalAlignment = 'Center'
        Set-Res $sw ([Windows.Controls.Border]::BackgroundProperty) $s.Key
        [void]$row.Children.Add($sw)
        $pct = if ($total -gt 0) { 100 * [double]$s.Value / $total } else { 0 }
        $val = New-Text ('{0:N0}  ({1:N0}%)' -f [double]$s.Value, $pct) 12 'TextSecondary'
        [Windows.Controls.DockPanel]::SetDock($val, 'Right')
        $val.Margin = (New-Thickness 10 0 0 0)
        [void]$row.Children.Add($val)
        $lbl = New-Text $s.Label 12.5 'TextPrimary'
        $lbl.Margin = (New-Thickness 8 0 0 0); $lbl.TextTrimming = 'CharacterEllipsis'
        [void]$row.Children.Add($lbl)
        [void]$sp.Children.Add($row)
    }
    $sp
}

function New-BarList {
    param($Items, [string]$Key = 'Chart1')
    $sp = [Windows.Controls.StackPanel]::new()
    foreach ($it in $Items) {
        $row = [Windows.Controls.StackPanel]::new()
        $row.Margin = (New-Thickness 0 4 0 6)
        $head = [Windows.Controls.DockPanel]::new()
        $vt = New-Text "$($it.Text)" 12 'TextSecondary'
        [Windows.Controls.DockPanel]::SetDock($vt, 'Right')
        [void]$head.Children.Add($vt)
        $lt = New-Text "$($it.Label)" 12.5 'TextPrimary'
        $lt.TextTrimming = 'CharacterEllipsis'; $lt.Margin = (New-Thickness 0 0 10 0)
        [void]$head.Children.Add($lt)
        [void]$row.Children.Add($head)

        $max = [double]$it.Max; $val = [math]::Min([double]$it.Value, [math]::Max($max, 0))
        if ($max -le 0) { $max = 1; $val = 0 }
        $bar = [Windows.Controls.Grid]::new()
        $bar.Height = 8; $bar.Margin = (New-Thickness 0 5 0 0)
        $c0 = [Windows.Controls.ColumnDefinition]::new(); $c0.Width = [Windows.GridLength]::new($val, 'Star')
        $c1 = [Windows.Controls.ColumnDefinition]::new(); $c1.Width = [Windows.GridLength]::new([math]::Max(0, $max - $val), 'Star')
        [void]$bar.ColumnDefinitions.Add($c0); [void]$bar.ColumnDefinitions.Add($c1)
        $track = [Windows.Controls.Border]::new()
        $track.CornerRadius = [Windows.CornerRadius]::new(4)
        Set-Res $track ([Windows.Controls.Border]::BackgroundProperty) 'NeutralSoft'
        [Windows.Controls.Grid]::SetColumnSpan($track, 2)
        [void]$bar.Children.Add($track)
        $fill = [Windows.Controls.Border]::new()
        $fill.CornerRadius = [Windows.CornerRadius]::new(4)
        $fillKey = if ($it.Key) { $it.Key } else { $Key }
        Set-Res $fill ([Windows.Controls.Border]::BackgroundProperty) $fillKey
        Add-GrowOnLoad $fill 'X' (70 * $sp.Children.Count)
        [void]$bar.Children.Add($fill)
        $bar.ToolTip = "$($it.Label): $($it.Text)"
        [void]$row.Children.Add($bar)
        [void]$sp.Children.Add($row)
    }
    $sp
}

function New-Sparkline {
    param($Values, [double]$Width = 72, [double]$Height = 26, [string]$Key = 'Accent')
    $vals = @($Values | ForEach-Object { [double]$_ })
    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.Width = $Width; $canvas.Height = $Height
    if ($vals.Count -lt 2) { return $canvas }
    $min = ($vals | Measure-Object -Minimum).Minimum; $max = ($vals | Measure-Object -Maximum).Maximum
    if ($max -eq $min) { $max = $min + 1; $min = $min - 1 }
    $pl = [Windows.Shapes.Polyline]::new()
    $pl.StrokeThickness = 1.6; $pl.StrokeLineJoin = 'Round'; $pl.StrokeStartLineCap = 'Round'; $pl.StrokeEndLineCap = 'Round'
    Set-Res $pl ([Windows.Shapes.Shape]::StrokeProperty) $Key
    $n = $vals.Count
    $last = $null
    for ($i = 0; $i -lt $n; $i++) {
        $x = 2 + $i * ($Width - 6) / ($n - 1)
        $y = $Height - 3 - (($vals[$i] - $min) / ($max - $min)) * ($Height - 6)
        $last = New-Point $x $y
        [void]$pl.Points.Add($last)
    }
    [void]$canvas.Children.Add($pl)
    $dot = [Windows.Shapes.Ellipse]::new()
    $dot.Width = 5; $dot.Height = 5
    Set-Res $dot ([Windows.Shapes.Shape]::FillProperty) $Key
    Set-CanvasPos $dot ($last.X - 2.5) ($last.Y - 2.5)
    [void]$canvas.Children.Add($dot)
    $canvas
}

function New-LineChart {
    param($Points, [double]$Height = 170, [string]$Key = 'Chart1', [string]$Suffix = '', $YMin = $null, $YMax = $null, [string]$EmptyText = 'Not enough data yet')
    $pts = @($Points | Where-Object { $null -ne $_.Value })
    if ($pts.Count -lt 2) {
        $empty = New-Text $EmptyText 12.5 'TextTertiary' -Wrap
        $empty.Margin = (New-Thickness 0 18 0 18); $empty.HorizontalAlignment = 'Center'; $empty.TextAlignment = 'Center'
        return $empty
    }
    $chart = [Windows.Controls.Grid]::new()
    $chart.Height = $Height
    $chart.Tag = @{ Points = $pts; Key = $Key; Suffix = $Suffix; YMin = $YMin; YMax = $YMax }
    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.ClipToBounds = $false
    [void]$chart.Children.Add($canvas)
    $chart.Add_SizeChanged({ try { Update-LineChart $this } catch { } })
    $chart
}

function Update-LineChart {
    param($Chart)
    $d = $Chart.Tag
    $canvas = $Chart.Children[0]
    $canvas.Children.Clear()
    $w = $Chart.ActualWidth; $h = $Chart.ActualHeight
    if ($w -lt 60 -or $h -lt 40) { return }
    $pts = @($d.Points); $n = $pts.Count
    $vals = @($pts | ForEach-Object { [double]$_.Value })
    $lo = ($vals | Measure-Object -Minimum).Minimum; $hi = ($vals | Measure-Object -Maximum).Maximum
    $pad = [math]::Max(1, ($hi - $lo) * 0.15)
    $min = if ($null -ne $d.YMin) { [double]$d.YMin } else { [math]::Floor($lo - $pad) }
    $max = if ($null -ne $d.YMax) { [double]$d.YMax } else { [math]::Ceiling($hi + $pad) }
    if ($d.Suffix -eq '%') { $min = [math]::Max(0, $min); $max = [math]::Min(100, $max) }
    if ($max -le $min) { $max = $min + 1 }
    $left = 38.0; $right = 12.0; $top = 8.0; $bottom = 22.0
    $pw = $w - $left - $right; $ph = $h - $top - $bottom
    $toX = { param($i) $left + $pw * $i / ($n - 1) }.GetNewClosure()
    $toY = { param($v) $top + $ph * (1 - (($v - $min) / ($max - $min))) }.GetNewClosure()

    for ($k = 0; $k -le 2; $k++) {
        $gv = $min + ($max - $min) * $k / 2
        $gy = & $toY $gv
        $ln = [Windows.Shapes.Line]::new()
        $ln.X1 = $left; $ln.X2 = $left + $pw; $ln.Y1 = $gy; $ln.Y2 = $gy; $ln.StrokeThickness = 1
        Set-Res $ln ([Windows.Shapes.Shape]::StrokeProperty) 'Divider'
        [void]$canvas.Children.Add($ln)
        $lbl = New-Text ('{0:N0}{1}' -f $gv, $d.Suffix) 11 'TextTertiary'
        $lbl.Width = $left - 8; $lbl.TextAlignment = 'Right'
        Set-CanvasPos $lbl 0 ($gy - 8)
        [void]$canvas.Children.Add($lbl)
    }

    $area = [Windows.Shapes.Polygon]::new()
    $line = [Windows.Shapes.Polyline]::new()
    for ($i = 0; $i -lt $n; $i++) {
        $p = New-Point (& $toX $i) (& $toY $vals[$i])
        [void]$area.Points.Add($p); [void]$line.Points.Add($p)
    }
    [void]$area.Points.Add((New-Point (& $toX ($n - 1)) ($top + $ph)))
    [void]$area.Points.Add((New-Point $left ($top + $ph)))
    Set-Res $area ([Windows.Shapes.Shape]::FillProperty) $d.Key
    $area.Opacity = 0.12
    [void]$canvas.Children.Add($area)
    $line.StrokeThickness = 2; $line.StrokeLineJoin = 'Round'; $line.StrokeStartLineCap = 'Round'; $line.StrokeEndLineCap = 'Round'
    Set-Res $line ([Windows.Shapes.Shape]::StrokeProperty) $d.Key
    [void]$canvas.Children.Add($line)

    $endDot = [Windows.Shapes.Ellipse]::new()
    $endDot.Width = 9; $endDot.Height = 9; $endDot.StrokeThickness = 2
    Set-Res $endDot ([Windows.Shapes.Shape]::FillProperty) $d.Key
    Set-Res $endDot ([Windows.Shapes.Shape]::StrokeProperty) 'CardBg'
    Set-CanvasPos $endDot ((& $toX ($n - 1)) - 4.5) ((& $toY $vals[$n - 1]) - 4.5)
    [void]$canvas.Children.Add($endDot)

    $labelIdx = @(0, ($n - 1))
    if ($n -ge 5) { $labelIdx = @(0, [int][math]::Floor(($n - 1) / 2), ($n - 1)) }
    foreach ($li in $labelIdx) {
        $xl = New-Text "$($pts[$li].Label)" 11 'TextTertiary'
        $xl.Width = 80
        $xl.TextAlignment = $(if ($li -eq 0) { 'Left' } elseif ($li -eq $n - 1) { 'Right' } else { 'Center' })
        $xx = & $toX $li
        $xpos = if ($li -eq 0) { $xx } elseif ($li -eq $n - 1) { $xx - 80 } else { $xx - 40 }
        Set-CanvasPos $xl $xpos ($top + $ph + 5)
        [void]$canvas.Children.Add($xl)
    }

    # Hover layer: crosshair, dot and tooltip
    $cross = [Windows.Shapes.Line]::new()
    $cross.Y1 = $top; $cross.Y2 = $top + $ph; $cross.StrokeThickness = 1; $cross.Visibility = 'Collapsed'; $cross.IsHitTestVisible = $false
    Set-Res $cross ([Windows.Shapes.Shape]::StrokeProperty) 'TextTertiary'
    $hdot = [Windows.Shapes.Ellipse]::new()
    $hdot.Width = 9; $hdot.Height = 9; $hdot.StrokeThickness = 2; $hdot.Visibility = 'Collapsed'; $hdot.IsHitTestVisible = $false
    Set-Res $hdot ([Windows.Shapes.Shape]::FillProperty) $d.Key
    Set-Res $hdot ([Windows.Shapes.Shape]::StrokeProperty) 'CardBg'
    $tip = [Windows.Controls.Border]::new()
    $tip.CornerRadius = [Windows.CornerRadius]::new(6); $tip.Padding = (New-Thickness 8 4 8 4); $tip.BorderThickness = (New-Thickness 1 1 1 1)
    $tip.Visibility = 'Collapsed'; $tip.IsHitTestVisible = $false
    Set-Res $tip ([Windows.Controls.Border]::BackgroundProperty) 'FlyoutBg'
    Set-Res $tip ([Windows.Controls.Border]::BorderBrushProperty) 'CardBorder'
    $tipText = New-Text '' 12 'TextPrimary'
    $tip.Child = $tipText
    [void]$canvas.Children.Add($cross); [void]$canvas.Children.Add($hdot); [void]$canvas.Children.Add($tip)

    $hit = [Windows.Shapes.Rectangle]::new()
    $hit.Width = $pw + 12; $hit.Height = $ph + 8
    $hit.Fill = [Windows.Media.Brushes]::Transparent
    Set-CanvasPos $hit ($left - 6) ($top - 4)
    $hit.Tag = @{ Cross = $cross; Dot = $hdot; Tip = $tip; Text = $tipText; Left = $left; Pw = $pw; N = $n; Pts = $pts; Vals = $vals; Suffix = $d.Suffix; ToY = $toY; Top = $top; W = $w }
    $hit.Add_MouseMove({
            param($s, $e)
            $t = $this.Tag
            $x = $e.GetPosition($this).X + $t.Left - 6
            $i = [int][math]::Round((($x - $t.Left) / $t.Pw) * ($t.N - 1))
            $i = [math]::Max(0, [math]::Min($t.N - 1, $i))
            $px = $t.Left + $t.Pw * $i / ($t.N - 1)
            $py = & $t.ToY $t.Vals[$i]
            $t.Cross.X1 = $px; $t.Cross.X2 = $px; $t.Cross.Visibility = 'Visible'
            Set-CanvasPos $t.Dot ($px - 4.5) ($py - 4.5); $t.Dot.Visibility = 'Visible'
            $t.Text.Text = '{0}:  {1:N1}{2}' -f $t.Pts[$i].Label, $t.Vals[$i], $t.Suffix
            $t.Tip.Visibility = 'Visible'
            $t.Tip.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
            $tw = $t.Tip.DesiredSize.Width
            $tx = if ($px + 12 + $tw -gt $t.W) { $px - 12 - $tw } else { $px + 12 }
            Set-CanvasPos $t.Tip $tx ([math]::Max(0, $py - 30))
        })
    $hit.Add_MouseLeave({ $t = $this.Tag; $t.Cross.Visibility = 'Collapsed'; $t.Dot.Visibility = 'Collapsed'; $t.Tip.Visibility = 'Collapsed' })
    [void]$canvas.Children.Add($hit)
}

function New-Gauge {
    param([double]$Score, [double]$Size = 156)
    $grid = [Windows.Controls.Grid]::new()
    $grid.Width = $Size; $grid.Height = $Size * 0.86
    $canvas = [Windows.Controls.Canvas]::new()
    $thick = 12.0; $r = ($Size - $thick) / 2; $c = $Size / 2
    $statusKey = if ($Score -ge 80) { 'Good' } elseif ($Score -ge 60) { 'Warn' } else { 'Bad' }
    [void]$canvas.Children.Add((New-ArcPath $c $c $r 135 405 $thick 'NeutralSoft'))
    if ($Score -gt 0) {
        $val = New-ArcPath $c $c $r 135 (135 + 270 * [math]::Min(100, $Score) / 100) $thick $statusKey
        $val.StrokeStartLineCap = 'Round'; $val.StrokeEndLineCap = 'Round'
        [void]$canvas.Children.Add($val)
    }
    [void]$grid.Children.Add($canvas)
    $center = [Windows.Controls.StackPanel]::new()
    $center.HorizontalAlignment = 'Center'; $center.VerticalAlignment = 'Top'; $center.Margin = (New-Thickness 0 ($Size * 0.27) 0 0); $center.IsHitTestVisible = $false
    $num = New-Text ('{0:N0}' -f $Score) 38 'TextPrimary' 'SemiBold' -Display
    $num.HorizontalAlignment = 'Center'
    [void]$center.Children.Add($num)
    $of = New-Text 'out of 100' 11.5 'TextSecondary'
    $of.HorizontalAlignment = 'Center'
    [void]$center.Children.Add($of)
    [void]$grid.Children.Add($center)
    $grid
}

function New-StatusPill {
    param([string]$Text, [string]$Kind = 'Neutral')
    $b = [Windows.Controls.Border]::new()
    $b.CornerRadius = [Windows.CornerRadius]::new(10); $b.Padding = (New-Thickness 9 2 9 2)
    $b.HorizontalAlignment = 'Left'; $b.VerticalAlignment = 'Center'
    Set-Res $b ([Windows.Controls.Border]::BackgroundProperty) "${Kind}Soft"
    $b.Child = (New-Text $Text 12 $Kind 'SemiBold')
    $b
}

function New-ChartCard {
    param([string]$Title, [string]$Subtitle, $Content, [string]$LinkText, [string]$LinkPage)
    $card = New-Card (New-Thickness 20 16 20 16)
    $sp = [Windows.Controls.StackPanel]::new()
    $head = [Windows.Controls.DockPanel]::new()
    if ($LinkText) {
        $lb = [Windows.Controls.Button]::new()
        $lb.Style = $Window.Resources['SubtleButton']; $lb.Height = 28; $lb.Padding = (New-Thickness 8 0 8 0)
        $lb.Content = $LinkText; $lb.Tag = $LinkPage
        Set-Res $lb ([Windows.Controls.Control]::ForegroundProperty) 'Accent'
        $lb.Add_Click({ Select-Page ([string]$this.Tag) })
        [Windows.Controls.DockPanel]::SetDock($lb, 'Right')
        [void]$head.Children.Add($lb)
    }
    $tsp = [Windows.Controls.StackPanel]::new()
    [void]$tsp.Children.Add((New-Text $Title 15 'TextPrimary' 'SemiBold'))
    if ($Subtitle) { $st = New-Text $Subtitle 12 'TextSecondary'; $st.Margin = (New-Thickness 0 2 0 0); [void]$tsp.Children.Add($st) }
    [void]$head.Children.Add($tsp)
    [void]$sp.Children.Add($head)
    $body = [Windows.Controls.ContentControl]::new()
    $body.Margin = (New-Thickness 0 14 0 0); $body.Focusable = $false
    $body.Content = $Content
    [void]$sp.Children.Add($body)
    $card.Child = $sp
    Add-HoverLift $card
    $card
}

function New-ColumnsGrid {
    param([object[]]$Children, [double[]]$Weights, [double]$Gap = 16)
    $g = [Windows.Controls.Grid]::new()
    for ($i = 0; $i -lt $Children.Count; $i++) {
        $cd = [Windows.Controls.ColumnDefinition]::new()
        $wgt = if ($Weights -and $Weights.Count -gt $i) { $Weights[$i] } else { 1 }
        $cd.Width = [Windows.GridLength]::new($wgt, 'Star')
        [void]$g.ColumnDefinitions.Add($cd)
        $el = $Children[$i]
        $el.Margin = (New-Thickness 0 0 $(if ($i -lt $Children.Count - 1) { $Gap } else { 0 }) 0)
        [Windows.Controls.Grid]::SetColumn($el, $i)
        [void]$g.Children.Add($el)
    }
    $g
}

# ---------------------------------------------------------------------------------------------
# Navigation
# ---------------------------------------------------------------------------------------------
$PageIcons = [ordered]@{
    'Overview' = 0xE80F; 'Dashboards' = 0xE8A9; 'Actions' = 0xE8FD; 'Insights' = 0xE945; 'Portfolio' = 0xE8F1; 'Users' = 0xE716; 'Licences' = 0xE8C7; 'Security' = 0xEA18; 'Identity' = 0xE8D7
    'Devices' = 0xE770; 'Groups & Teams' = 0xE902; 'Apps & SSO' = 0xE71D; 'Collaboration' = 0xE8BD; 'Service Health' = 0xE95E
    'Usage & Storage' = 0xE9D2; 'Azure' = 0xE753; 'Servers' = 0xE950; 'Benchmarks' = 0xE9D5; 'Changes' = 0xE81C; 'Tenant' = 0xE774
}
$FooterIcons = [ordered]@{ 'Settings' = 0xE713; 'About' = 0xE946 }
$AreaToPage = @{
    'Identity' = 'Identity'; 'Security' = 'Security'; 'Licences' = 'Licences'; 'Users' = 'Users'; 'Devices' = 'Devices'
    'Apps' = 'Apps & SSO'; 'Groups' = 'Groups & Teams'; 'Service health' = 'Service Health'; 'Usage' = 'Usage & Storage'; 'Tenant' = 'Tenant'
    'Collaboration' = 'Collaboration'; 'Azure' = 'Azure'; 'Servers' = 'Servers'; 'Custom' = 'Benchmarks'
}
$script:NavLabels = New-Object System.Collections.Generic.List[object]
$script:NavBadges = @{}
$script:NavItems  = @{}

function New-NavItem {
    param([string]$Name, [int]$Glyph)
    $item = [Windows.Controls.ListBoxItem]::new()
    $item.Tag = $Name
    $item.ToolTip = $Name
    try { [Windows.Automation.AutomationProperties]::SetName($item, $Name) } catch { }
    $g = [Windows.Controls.Grid]::new()
    foreach ($w in 'Auto', '*', 'Auto') {
        $cd = [Windows.Controls.ColumnDefinition]::new()
        $cd.Width = $(if ($w -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto })
        [void]$g.ColumnDefinitions.Add($cd)
    }
    $icon = New-Glyph $Glyph 16
    $icon.Width = 20
    [void]$g.Children.Add($icon)
    $label = New-Text $Name 14
    $label.Margin = (New-Thickness 14 0 0 0); $label.VerticalAlignment = 'Center'; $label.TextTrimming = 'CharacterEllipsis'
    [Windows.Controls.Grid]::SetColumn($label, 1)
    [void]$g.Children.Add($label)
    $script:NavLabels.Add($label)
    $badge = [Windows.Controls.Border]::new()
    $badge.CornerRadius = [Windows.CornerRadius]::new(9); $badge.MinWidth = 20; $badge.Height = 18; $badge.Padding = (New-Thickness 6 0 6 0)
    $badge.Visibility = 'Collapsed'; $badge.VerticalAlignment = 'Center'
    $bt = New-Text '' 11 'AccentText' 'SemiBold'
    $bt.HorizontalAlignment = 'Center'; $bt.VerticalAlignment = 'Center'
    $badge.Child = $bt
    [Windows.Controls.Grid]::SetColumn($badge, 2)
    [void]$g.Children.Add($badge)
    $script:NavBadges[$Name] = @{ Border = $badge; Text = $bt }
    $item.Content = $g
    $script:NavItems[$Name] = $item
    $item
}

foreach ($k in $PageIcons.Keys) {
    $it = New-NavItem $k $PageIcons[$k]
    if ($k -ne 'Overview') { $it.IsEnabled = $false }
    [void]$Ui.Nav.Items.Add($it)
}
foreach ($k in $FooterIcons.Keys) { [void]$Ui.NavFooter.Items.Add((New-NavItem $k $FooterIcons[$k])) }

function Set-NavCollapsed {
    param([bool]$Collapsed)
    $Ui.NavColumn.Width = [Windows.GridLength]::new($(if ($Collapsed) { 56 } else { 264 }))
    foreach ($l in $script:NavLabels) { $l.Visibility = $(if ($Collapsed) { 'Collapsed' } else { 'Visible' }) }
    foreach ($b in $script:NavBadges.Values) { if ($Collapsed) { $b.Border.Margin = (New-Thickness -8 -14 0 0) } else { $b.Border.Margin = (New-Thickness 0 0 0 0) } }
    $Ui.StatusText.Visibility = $(if ($Collapsed) { 'Collapsed' } else { 'Visible' })
}

function Set-NavBadge {
    param([string]$Name, [int]$Count, [string]$Kind = 'Bad')
    $b = $script:NavBadges[$Name]
    if (-not $b) { return }
    if ($Count -gt 0) {
        $b.Text.Text = $(if ($Count -gt 99) { '99+' } else { "$Count" })
        Set-Res $b.Border ([Windows.Controls.Border]::BackgroundProperty) $Kind
        Set-Res $b.Text ([Windows.Controls.TextBlock]::ForegroundProperty) 'OnStatus'
        $b.Border.Visibility = 'Visible'
    }
    else { $b.Border.Visibility = 'Collapsed' }
}

function Hide-AllViews {
    foreach ($v in 'PageHost', 'LandingView', 'LoadingView', 'SettingsView', 'AboutView') { $Ui[$v].Visibility = 'Collapsed' }
}

function Invoke-EntranceAnimation {
    param($Element, [int]$DelayMs = 0, [double]$Offset = 12, [int]$DurationMs = 260)
    if (-not $Element) { return }
    try {
    if (-not ($Element.RenderTransform -is [Windows.Media.TranslateTransform])) { $Element.RenderTransform = [Windows.Media.TranslateTransform]::new() }
    $ease = [Windows.Media.Animation.CubicEase]::new()
    $ease.EasingMode = 'EaseOut'
    $dur = [Windows.Duration]::new([TimeSpan]::FromMilliseconds($DurationMs))
    $fade = [Windows.Media.Animation.DoubleAnimation]::new(0, 1, $dur)
    $fade.BeginTime = [TimeSpan]::FromMilliseconds($DelayMs); $fade.EasingFunction = $ease
    $slide = [Windows.Media.Animation.DoubleAnimation]::new($Offset, 0, $dur)
    $slide.BeginTime = [TimeSpan]::FromMilliseconds($DelayMs); $slide.EasingFunction = $ease
    $Element.Opacity = 0
    $Element.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
    $Element.RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $slide)
    }
    catch {
        # Animations are cosmetic: never let them break the page.
        try { $Element.BeginAnimation([Windows.UIElement]::OpacityProperty, $null); $Element.Opacity = 1 } catch { }
    }
}

function Show-Page {
    param([string]$Name)
    Hide-Details
    Hide-AllViews
    switch ($Name) {
        'Settings' { Update-SettingsView; $Ui.SettingsView.Visibility = 'Visible'; Invoke-EntranceAnimation $Ui.SettingsView 0 10 220; return }
        'About' { $Ui.AboutView.Visibility = 'Visible'; Invoke-EntranceAnimation $Ui.AboutView 0 10 220; return }
    }
    if ($script:Pages.ContainsKey($Name)) {
        $Ui.PageHost.Content = $script:Pages[$Name]
        $Ui.PageHost.Visibility = 'Visible'
        $script:CurrentPage = $Name
        Invoke-EntranceAnimation $Ui.PageHost 0 14 240
        try {
            $tileList = $script:PageTiles[$Name]
            if ($tileList) {
                $tileArray = $tileList.ToArray()
                for ($k = 0; $k -lt $tileArray.Length; $k++) {
                    $delay = 70 + (28 * $k)
                    if ($delay -gt 600) { $delay = 600 }
                    Invoke-EntranceAnimation $tileArray[$k] $delay 8 260
                }
            }
        } catch { Write-AevLog "Tile animation skipped: $($_.Exception.Message)" }
    }
    elseif ($script:Busy) { $Ui.LoadingView.Visibility = 'Visible' }
    else { $Ui.LandingView.Visibility = 'Visible'; Invoke-EntranceAnimation $Ui.LandingView 0 10 300 }
}

function Select-Page {
    param([string]$Name)
    if ($FooterIcons.Contains($Name)) { $Ui.NavFooter.SelectedItem = $script:NavItems[$Name]; return }
    if ($script:NavItems.ContainsKey($Name) -and $script:NavItems[$Name].IsEnabled) { $Ui.Nav.SelectedItem = $script:NavItems[$Name] }
}

# ---------------------------------------------------------------------------------------------
# Tiles
# ---------------------------------------------------------------------------------------------
$TileIcons = @{
    'Health checks' = 0xE9D9; 'Users' = 0xE716; 'Members' = 0xE716; 'Guests' = 0xE8FA; 'Disabled' = 0xE8F8; 'Pending invitations' = 0xE8FA
    'Paid licences used' = 0xE8C7; 'Paid SKUs' = 0xE8C7; 'Licence waste' = 0xE74D; 'Potential savings' = 0xE8C7; 'Secure Score' = 0xEA18; 'MFA registered' = 0xE72E
    'MFA policy coverage' = 0xE72E; 'Passwordless capable' = 0xE8D7; 'Break-glass accounts' = 0xE7BA
    'Conditional Access' = 0xE8D7; 'Global Admins' = 0xE7EF; 'Privileged role holders' = 0xE7EF; 'Security defaults' = 0xEA18
    'Risky users' = 0xE7BA; 'Open security alerts' = 0xEA8F; 'Device compliance' = 0xE770; 'Stale devices' = 0xE823; 'Windows 11' = 0xE770
    'Not encrypted (Windows)' = 0xE72E; 'Personal devices' = 0xE8EA; 'App credentials' = 0xE8D7; 'SAML certificates' = 0xEB95
    'High-risk app permissions' = 0xE7BA; 'Stale app registrations' = 0xE823
    'App registrations' = 0xE71D; 'Enterprise apps' = 0xE71D; 'Service incidents' = 0xE7BA; 'Message centre' = 0xE8BD; 'Services degraded' = 0xE95E
    'Directory sync' = 0xE895; 'Groups' = 0xE902; 'Teams' = 0xE902; 'Ownerless M365 groups' = 0xE902
    'SharePoint storage' = 0xEDA2; 'OneDrive storage' = 0xEDA2; 'Mailbox storage' = 0xE715
    'Changes since last refresh' = 0xE81C; 'Got worse' = 0xE70D; 'Got better' = 0xE70E; 'Snapshots kept' = 0xE81C
}
$StateKeys = @{ good = 'Good'; warn = 'Warn'; bad = 'Bad'; info = 'Info'; na = 'Na' }
$DefaultPinnedTiles = @('Secure Score', 'MFA policy coverage', 'MFA registered', 'Device compliance', 'Potential savings', 'Licence waste', 'Global Admins',
    'Open security alerts', 'Risky users', 'SAML certificates', 'App credentials', 'Service incidents', 'Windows 11', 'Directory sync')

function Get-PinnedTiles {
    $p = @($script:Settings.PinnedTiles | Where-Object { $_ })
    if ($p.Count) { return $p }
    $DefaultPinnedTiles
}

function New-TileElement {
    param($Tile, [string]$PageName)
    $code = $TileIcons[$Tile.Title]
    if (-not $code -and $Tile.Target) { $code = $PageIcons[$Tile.Target] }
    if (-not $code) { $code = $PageIcons[$PageName] }
    if (-not $code) { $code = 0xE9D2 }
    $stateKey = $StateKeys[[string]$Tile.State]
    if (-not $stateKey) { $stateKey = 'Info' }

    $card = New-Card (New-Thickness 16 14 16 12)
    $card.Width = 244; $card.Height = 140; $card.Margin = (New-Thickness 0 0 12 12)
    $card.RenderTransform = [Windows.Media.TranslateTransform]::new()
    $grid = [Windows.Controls.Grid]::new()
    foreach ($h in 'Auto', 'Auto', '*') {
        $rd = [Windows.Controls.RowDefinition]::new()
        $rd.Height = $(if ($h -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto })
        [void]$grid.RowDefinitions.Add($rd)
    }

    $top = [Windows.Controls.DockPanel]::new()
    $iconBox = [Windows.Controls.Border]::new()
    $iconBox.Width = 32; $iconBox.Height = 32; $iconBox.CornerRadius = [Windows.CornerRadius]::new(8)
    Set-Res $iconBox ([Windows.Controls.Border]::BackgroundProperty) "${stateKey}Soft"
    $ig = New-Glyph $code 15 $stateKey
    $ig.HorizontalAlignment = 'Center'
    $iconBox.Child = $ig
    [void]$top.Children.Add($iconBox)
    if ($Tile.Target -and $Tile.Target -ne $PageName) {
        $chev = New-Glyph 0xE76C 10 'TextTertiary'
        [Windows.Controls.DockPanel]::SetDock($chev, 'Right')
        [void]$top.Children.Add($chev)
    }
    $title = New-Text $Tile.Title 13 'TextSecondary'
    $title.Margin = (New-Thickness 10 0 0 0); $title.VerticalAlignment = 'Center'; $title.TextTrimming = 'CharacterEllipsis'
    [void]$top.Children.Add($title)
    [void]$grid.Children.Add($top)

    $valueRow = [Windows.Controls.StackPanel]::new()
    $valueRow.Orientation = 'Horizontal'; $valueRow.Margin = (New-Thickness 0 8 0 0)
    $value = New-Text $Tile.Value 28 $(if ($Tile.State -eq 'na') { 'TextTertiary' } else { 'TextPrimary' }) 'SemiBold' -Display
    if ($Tile.State -ne 'na') { $value.Tag = "$($Tile.Value)"; $value.Add_Loaded({ Start-CountUp $this ([string]$this.Tag) 800 }) }
    $value.TextTrimming = 'CharacterEllipsis'; $value.MaxWidth = 150
    [void]$valueRow.Children.Add($value)
    if ($null -ne $Tile.Delta -and [double]$Tile.Delta -ne 0) {
        $kind = if ($null -eq $Tile.DeltaGood) { 'Neutral' } elseif ($Tile.DeltaGood) { 'Good' } else { 'Bad' }
        $pill = [Windows.Controls.Border]::new()
        $pill.CornerRadius = [Windows.CornerRadius]::new(9); $pill.Padding = (New-Thickness 6 1 7 1); $pill.Margin = (New-Thickness 8 0 0 0); $pill.VerticalAlignment = 'Center'
        Set-Res $pill ([Windows.Controls.Border]::BackgroundProperty) "${kind}Soft"
        $psp = [Windows.Controls.StackPanel]::new()
        $psp.Orientation = 'Horizontal'
        [void]$psp.Children.Add((New-Glyph $(if ([double]$Tile.Delta -gt 0) { 0xE70E } else { 0xE70D }) 8 $kind))
        $dt = New-Text ('{0:0.#}' -f [math]::Abs([double]$Tile.Delta)) 11.5 $kind 'SemiBold'
        $dt.Margin = (New-Thickness 4 0 0 0)
        [void]$psp.Children.Add($dt)
        $pill.Child = $psp
        $pill.ToolTip = 'Change since the previous refresh'
        [void]$valueRow.Children.Add($pill)
    }
    [Windows.Controls.Grid]::SetRow($valueRow, 1)
    [void]$grid.Children.Add($valueRow)

    $bottom = [Windows.Controls.DockPanel]::new()
    $bottom.Margin = (New-Thickness 0 4 0 0)
    if (@($Tile.Spark).Count -ge 2) {
        $spark = New-Sparkline $Tile.Spark 64 24 'Accent'
        $spark.VerticalAlignment = 'Bottom'; $spark.Margin = (New-Thickness 8 0 0 0)
        $spark.ToolTip = 'Trend across recent refreshes'
        [Windows.Controls.DockPanel]::SetDock($spark, 'Right')
        [void]$bottom.Children.Add($spark)
    }
    $sub = New-Text $Tile.Sub 12 'TextTertiary' -Wrap
    $sub.TextTrimming = 'CharacterEllipsis'; $sub.MaxHeight = 34
    [void]$bottom.Children.Add($sub)
    [Windows.Controls.Grid]::SetRow($bottom, 2)
    [void]$grid.Children.Add($bottom)

    $card.Child = $grid
    $card.ToolTip = "$($Tile.Title): $($Tile.Value)`n$($Tile.Sub)"
    if ($Tile.Target -and $Tile.Target -ne $PageName) {
        $card.Cursor = 'Hand'
        $card.Tag = $Tile.Target
        $card.Add_MouseEnter({ Set-Res $this ([Windows.Controls.Border]::BackgroundProperty) 'CardHover' })
        $card.Add_MouseLeave({ Set-Res $this ([Windows.Controls.Border]::BackgroundProperty) 'CardBg' })
        $card.Add_MouseLeftButtonUp({ Select-Page $this.Tag })
        Add-HoverLift $card
    }
    if (-not $script:PageTiles.ContainsKey($PageName)) { $script:PageTiles[$PageName] = New-Object System.Collections.Generic.List[object] }
    $script:PageTiles[$PageName].Add($card)
    $card
}

# ---------------------------------------------------------------------------------------------
# Grids: status pills, filtering, search, export, details
# ---------------------------------------------------------------------------------------------
$PillProps = @('Severity', 'Status', 'Compliance', 'State', 'RiskLevel', 'Assignment', 'Risk', 'Impact')
$PillMap = [ordered]@{
    Bad  = @('High', 'Expired', 'Noncompliant', 'Error', 'Incident', 'Suspended', 'Locked Out', 'LockedOut', 'Service Degradation', 'Service Interruption', 'At Risk', 'Confirmed Compromised', 'Worse', 'Disconnected', 'Failed')
    Warn = @('Medium', 'Expiring', 'Warning', 'Report-only', 'In Grace Period', 'Investigating', 'Advisory', 'Restoring Service', 'Extended Recovery', 'Conflict', 'New', 'Unknown', 'Review', 'Pending acceptance')
    Good = @('OK', 'Compliant', 'On', 'Service Operational', 'Enabled', 'Resolved', 'Service Restored', 'Remediated', 'Dismissed', 'Better', 'Accepted', 'Connected', 'Succeeded')
    Info = @('Low', 'Info', 'Eligible (PIM)', 'In Progress', 'Verifying Service', 'Informational', 'Changed')
}
$script:PillTriggers = (
    @(foreach ($kind in $PillMap.Keys) {
            foreach ($val in $PillMap[$kind]) {
                $v = [System.Security.SecurityElement]::Escape($val)
                "<DataTrigger Binding=""{Binding __PROP__}"" Value=""$v""><Setter TargetName=""P"" Property=""Background"" Value=""{DynamicResource ${kind}Soft}""/><Setter TargetName=""T"" Property=""Foreground"" Value=""{DynamicResource $kind}""/></DataTrigger>"
            }
        }) -join "`n")

function New-PillColumn {
    param([string]$Prop, [string]$Header)
    $h = [System.Security.SecurityElement]::Escape($Header)
    $xaml = @"
<DataGridTemplateColumn xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
                        Header="$h" SortMemberPath="$Prop" CanUserSort="True">
  <DataGridTemplateColumn.CellTemplate>
    <DataTemplate>
      <Border x:Name="P" CornerRadius="10" Padding="9,2" HorizontalAlignment="Left" VerticalAlignment="Center" Background="{DynamicResource NeutralSoft}">
        <TextBlock x:Name="T" Text="{Binding $Prop}" FontSize="12" FontWeight="SemiBold" Foreground="{DynamicResource Neutral}"/>
      </Border>
      <DataTemplate.Triggers>
        <DataTrigger Binding="{Binding $Prop}" Value=""><Setter TargetName="P" Property="Visibility" Value="Collapsed"/></DataTrigger>
        <DataTrigger Binding="{Binding $Prop}" Value="{x:Null}"><Setter TargetName="P" Property="Visibility" Value="Collapsed"/></DataTrigger>
        $($script:PillTriggers -replace '__PROP__', $Prop)
      </DataTemplate.Triggers>
    </DataTemplate>
  </DataGridTemplateColumn.CellTemplate>
</DataGridTemplateColumn>
"@
    [Windows.Markup.XamlReader]::Parse($xaml)
}

function Update-SectionView {
    param($Ctx)
    $items = $Ctx.Data
    if ($Ctx.Combo -and $Ctx.Combo.SelectedItem) {
        $sel = [string]$Ctx.Combo.SelectedItem
        $filter = $null
        if ($sel.StartsWith($script:StarPrefix)) {
            $sv = Get-SavedViews $Ctx.Key | Where-Object { $_.Name -eq $sel.Substring($script:StarPrefix.Length) } | Select-Object -First 1
            if ($sv) {
                $filter = $Ctx.Views[[string]$sv.Filter]
                if (-not $Ctx.Applying -and $Ctx.Search.Text -ne "$($sv.Search)") { $Ctx.Applying = $true; $Ctx.Search.Text = "$($sv.Search)"; $Ctx.Applying = $false }
            }
        }
        else { $filter = $Ctx.Views[$sel] }
        if ($filter) { $items = @($items | Where-Object $filter) }
    }
    $q = $Ctx.Search.Text.Trim()
    if ($q) {
        $items = @($items | Where-Object {
                foreach ($p in $_.PSObject.Properties) { if ($p.Name -notlike '_*' -and "$($p.Value)" -like "*$q*") { return $true } }
                $false
            })
    }
    $items = @($items)
    $Ctx.Current = $items
    $Ctx.Grid.ItemsSource = $items
    $Ctx.Count.Text = $(if ($items.Count -eq @($Ctx.Data).Count) { "$($items.Count)" } else { "$($items.Count) of $(@($Ctx.Data).Count)" })
    $Ctx.Empty.Visibility = $(if ($items.Count) { 'Collapsed' } else { 'Visible' })
    $Ctx.Grid.Visibility = $(if ($items.Count) { 'Visible' } else { 'Collapsed' })
}

function Export-SectionCsv {
    param($Ctx)
    $dlg = [Microsoft.Win32.SaveFileDialog]::new()
    $dlg.Filter = 'CSV file (*.csv)|*.csv'
    $dlg.FileName = ('AEV-{0}-{1}.csv' -f ($Ctx.Title -replace '[^\w\-]+', '-').Trim('-'), (Get-Date -Format 'yyyyMMdd'))
    if ($dlg.ShowDialog($Window)) {
        @($Ctx.Current) | Select-Object -Property * -ExcludeProperty '_*' | Export-Csv -Path $dlg.FileName -NoTypeInformation -Encoding UTF8
        Show-Toast "Exported $(@($Ctx.Current).Count) rows to $([IO.Path]::GetFileName($dlg.FileName))" 'Good' 'Open' $dlg.FileName
    }
}

function Show-Details {
    param($Item, [string]$Kicker)
    if (-not $Item) { return }
    $script:DetailsItem = $Item
    $Ui.DetailsBody.Children.Clear()
    $props = @($Item.PSObject.Properties | Where-Object { $_.Name -notlike '_*' })
    $titleProp = $props | Where-Object { "$($_.Value)" -ne '' } | Select-Object -First 1
    $Ui.DetailsTitle.Text = "$($titleProp.Value)"
    $Ui.DetailsKicker.Text = $Kicker
    foreach ($p in $props) {
        $row = [Windows.Controls.StackPanel]::new()
        $row.Margin = (New-Thickness 0 10 0 4)
        [void]$row.Children.Add((New-Text ($p.Name -creplace '(?<=[a-z0-9])(?=[A-Z])', ' ') 12 'TextSecondary'))
        $val = "$($p.Value)"
        if ($p.Value -is [bool]) { $val = $(if ($p.Value) { 'Yes' } else { 'No' }) }
        if ($val -eq '') { $val = '-' }
        $v = [Windows.Controls.TextBox]::new()
        $v.Style = $Window.Resources['PlainTextBox']
        $v.Text = $val
        $v.Margin = (New-Thickness 0 2 0 0)
        [void]$row.Children.Add($v)
        [void]$Ui.DetailsBody.Children.Add($row)
    }
    if ($Item.PSObject.Properties['_Why'] -and "$($Item._Why)") {
        $guide = [Windows.Controls.StackPanel]::new()
        $guide.Margin = (New-Thickness 0 18 0 0)
        $sep = [Windows.Controls.Border]::new()
        $sep.Height = 1; $sep.Margin = (New-Thickness 0 0 0 14)
        Set-Res $sep ([Windows.Controls.Border]::BackgroundProperty) 'Divider'
        [void]$guide.Children.Add($sep)
        foreach ($blk in @(@{ T = 'Why it matters'; V = "$($Item._Why)"; G = 0xE946 }, @{ T = 'How to fix'; V = "$($Item._How)"; G = 0xE90F })) {
            if (-not $blk.V) { continue }
            $hd = [Windows.Controls.StackPanel]::new()
            $hd.Orientation = 'Horizontal'; $hd.Margin = (New-Thickness 0 4 0 4)
            [void]$hd.Children.Add((New-Glyph $blk.G 14 'Accent'))
            $ht = New-Text $blk.T 14 'TextPrimary' 'SemiBold'
            $ht.Margin = (New-Thickness 8 0 0 0)
            [void]$hd.Children.Add($ht)
            [void]$guide.Children.Add($hd)
            $bt = New-Text $blk.V 13 'TextSecondary' -Wrap
            $bt.Margin = (New-Thickness 22 0 0 12)
            [void]$guide.Children.Add($bt)
        }
        if ("$($Item._Ps)") {
            $hd = [Windows.Controls.StackPanel]::new()
            $hd.Orientation = 'Horizontal'; $hd.Margin = (New-Thickness 0 4 0 6)
            [void]$hd.Children.Add((New-Glyph 0xE756 14 'Accent'))
            $ht = New-Text 'PowerShell starting point (Microsoft Graph SDK)' 14 'TextPrimary' 'SemiBold'
            $ht.Margin = (New-Thickness 8 0 0 0)
            [void]$hd.Children.Add($ht)
            [void]$guide.Children.Add($hd)
            $code = [Windows.Controls.Border]::new()
            $code.CornerRadius = [Windows.CornerRadius]::new(6); $code.Padding = (New-Thickness 12 10 12 10); $code.Margin = (New-Thickness 0 0 0 10)
            Set-Res $code ([Windows.Controls.Border]::BackgroundProperty) 'NeutralSoft'
            $ctb = [Windows.Controls.TextBox]::new()
            $ctb.Style = $Window.Resources['PlainTextBox']
            $ctb.FontFamily = [Windows.Media.FontFamily]::new('Cascadia Mono, Consolas')
            $ctb.FontSize = 12
            $ctb.Text = "$($Item._Ps)"
            $code.Child = $ctb
            [void]$guide.Children.Add($code)
        }
        $btns = [Windows.Controls.StackPanel]::new()
        $btns.Orientation = 'Horizontal'
        if ("$($Item._Doc)") {
            $lb = New-ButtonWithIcon 0xE8A7 'Learn more' 'StandardButton'
            $lb.Tag = "$($Item._Doc)"
            $lb.Add_Click({ Start-Process ([string]$this.Tag) })
            [void]$btns.Children.Add($lb)
        }
        if ("$($Item._Ps)") {
            $cb = New-ButtonWithIcon 0xE8C8 'Copy PowerShell' 'SubtleButton'
            $cb.Margin = (New-Thickness 8 0 0 0)
            $cb.Tag = "$($Item._Ps)"
            $cb.Add_Click({ [Windows.Clipboard]::SetText([string]$this.Tag); Show-Toast 'PowerShell copied to clipboard' 'Good' })
            [void]$btns.Children.Add($cb)
        }
        [void]$guide.Children.Add($btns)
        [void]$Ui.DetailsBody.Children.Add($guide)
    }
    $link = if ($Item.PSObject.Properties['_Link']) { "$($Item._Link)" } else { '' }
    $Ui.BtnDetailsOpen.Visibility = $(if ($link -match '^https://') { 'Visible' } else { 'Collapsed' })
    $Ui.BtnDetailsOpen.Tag = $link
    $script:DetailsOpenedAt = [datetime]::UtcNow
    $Ui.DetailsLayer.Visibility = 'Visible'
    $anim = [Windows.Media.Animation.DoubleAnimation]::new(460, 0, ([Windows.Duration]::new([TimeSpan]::FromMilliseconds(220))))
    $ease = [Windows.Media.Animation.CubicEase]::new()
    $ease.EasingMode = 'EaseOut'
    $anim.EasingFunction = $ease
    $Ui.DetailsShift.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $anim)
}

function Hide-Details {
    $Ui.DetailsLayer.Visibility = 'Collapsed'
    $script:DetailsItem = $null
}

function New-SectionElement {
    param($Section, [string]$PageName)
    $card = New-Card
    $card.Margin = (New-Thickness 0 0 0 16)
    $stack = [Windows.Controls.StackPanel]::new()
    $card.Child = $stack

    $ctx = @{ Key = "$($Section.Key)"; Title = $Section.Title; Data = @($Section.Rows); Views = $script:ViewDefs[$Section.Key]; Combo = $null; Search = $null; Applying = $false }

    # Header
    $header = [Windows.Controls.DockPanel]::new()
    $header.Margin = (New-Thickness 20 16 16 4)
    $tools = [Windows.Controls.StackPanel]::new()
    $tools.Orientation = 'Horizontal'; $tools.VerticalAlignment = 'Top'
    [Windows.Controls.DockPanel]::SetDock($tools, 'Right')

    if ($ctx.Data.Count -gt 0) {
        if ($ctx.Views) {
            $combo = [Windows.Controls.ComboBox]::new()
            $combo.Width = 210; $combo.Margin = (New-Thickness 8 0 0 0)
            $combo.Tag = $ctx
            $combo.ToolTip = 'Filter (saved views are marked with a star)'
            $ctx.Combo = $combo
            Set-SectionComboItems $ctx
            [void]$tools.Children.Add($combo)
        }
        $searchGrid = [Windows.Controls.Grid]::new()
        $searchGrid.Width = 200; $searchGrid.Margin = (New-Thickness 8 0 0 0)
        $search = [Windows.Controls.TextBox]::new()
        $search.Padding = (New-Thickness 10 0 32 0)
        $search.Tag = 'Search'
        $search.Resources.Add('ctx', $ctx)
        $ctx.Search = $search
        [void]$searchGrid.Children.Add($search)
        $sg = New-Glyph 0xE721 13 'TextTertiary'
        $sg.HorizontalAlignment = 'Right'; $sg.Margin = (New-Thickness 0 0 11 0); $sg.IsHitTestVisible = $false
        [void]$searchGrid.Children.Add($sg)
        [void]$tools.Children.Add($searchGrid)
        if (-not $script:PageSearch.ContainsKey($PageName)) { $script:PageSearch[$PageName] = $search }

        $mkIcon = {
            param([int]$Glyph, [string]$Tip)
            $b = New-ButtonWithIcon $Glyph '' 'SubtleButton'
            $b.Width = 34; $b.Padding = (New-Thickness 0 0 0 0); $b.Margin = (New-Thickness 4 0 0 0)
            $b.ToolTip = $Tip
            $b
        }
        if ($ctx.Views) {
            $bSave = & $mkIcon 0xE734 'Save this view, or remove the selected saved view'
            $bSave.Tag = $ctx
            $bSave.Add_Click({ try { Invoke-SavedViewButton $this.Tag } catch { Show-Error $_ } })
            [void]$tools.Children.Add($bSave)
        }
        $bCols = & $mkIcon 0xE8FD 'Choose columns'
        $bCols.Tag = $ctx
        $bCols.Add_Click({ try { Show-ColumnMenu $this $this.Tag } catch { Show-Error $_ } })
        [void]$tools.Children.Add($bCols)
        if ($SectionPs.ContainsKey($ctx.Key)) {
            $bPs = & $mkIcon 0xE756 'Copy a PowerShell command that lists this data'
            $bPs.Tag = $SectionPs[$ctx.Key]
            $bPs.Add_Click({ [Windows.Clipboard]::SetText([string]$this.Tag); Show-Toast 'PowerShell copied to clipboard (Microsoft Graph SDK)' 'Good' })
            [void]$tools.Children.Add($bPs)
        }
        $btn = & $mkIcon 0xEDE1 'Export the current view to CSV'
        $btn.Tag = $ctx
        $btn.Add_Click({ try { Export-SectionCsv $this.Tag } catch { Show-Error $_ } })
        [void]$tools.Children.Add($btn)
    }
    [void]$header.Children.Add($tools)

    $titleBlock = [Windows.Controls.StackPanel]::new()
    $titleRow = [Windows.Controls.StackPanel]::new()
    $titleRow.Orientation = 'Horizontal'
    [void]$titleRow.Children.Add((New-Text $Section.Title 16 'TextPrimary' 'SemiBold'))
    $countPill = [Windows.Controls.Border]::new()
    $countPill.CornerRadius = [Windows.CornerRadius]::new(10); $countPill.Padding = (New-Thickness 8 1 8 1)
    $countPill.Margin = (New-Thickness 10 0 0 0); $countPill.VerticalAlignment = 'Center'
    Set-Res $countPill ([Windows.Controls.Border]::BackgroundProperty) 'NeutralSoft'
    $count = New-Text "$($ctx.Data.Count)" 11.5 'TextSecondary' 'SemiBold'
    $countPill.Child = $count
    $ctx.Count = $count
    [void]$titleRow.Children.Add($countPill)
    [void]$titleBlock.Children.Add($titleRow)
    $descText = $Section.Description
    if ($ctx.Data.Count -gt 0) { $descText = (@($descText, 'Double-click a row for details.') | Where-Object { $_ }) -join ' ' }
    if ($descText) {
        $d = New-Text $descText 12.5 'TextSecondary' -Wrap
        $d.Margin = (New-Thickness 0 4 0 0)
        [void]$titleBlock.Children.Add($d)
    }
    [void]$header.Children.Add($titleBlock)
    [void]$stack.Children.Add($header)

    if ($Section.Error) {
        $ib = New-InfoBar 'Warn' 'Some data could not be read' $Section.Error
        $ib.Margin = (New-Thickness 20 10 20 6)
        [void]$stack.Children.Add($ib)
    }

    # Empty state
    $empty = [Windows.Controls.StackPanel]::new()
    $empty.HorizontalAlignment = 'Center'; $empty.Margin = (New-Thickness 0 22 0 26)
    $eg = New-Glyph $(if ($Section.Error) { 0xE7BA } else { 0xE73E }) 22 $(if ($Section.Error) { 'TextTertiary' } else { 'Good' })
    $eg.HorizontalAlignment = 'Center'
    [void]$empty.Children.Add($eg)
    $et = New-Text $(if ($Section.Error) { 'No data' } elseif ($ctx.Data.Count) { 'No rows match this filter' } else { 'Nothing to show' }) 13 'TextSecondary'
    $et.HorizontalAlignment = 'Center'; $et.Margin = (New-Thickness 0 8 0 0)
    [void]$empty.Children.Add($et)
    $ctx.Empty = $empty
    [void]$stack.Children.Add($empty)

    if ($ctx.Data.Count -eq 0) { return $card }
    $empty.Visibility = 'Collapsed'

    $grid = [Windows.Controls.DataGrid]::new()
    $grid.Margin = (New-Thickness 6 8 6 8)
    $grid.Tag = $Section.Title
    $grid.Resources.Add('ctx', $ctx)
    if ($script:Settings.Density -eq 'Compact') { $grid.RowHeight = 28; $grid.FontSize = 12.5 }
    $grid.Add_AutoGeneratingColumn({
            param($s, $e)
            if ($e.PropertyName -like '_*') { $e.Cancel = $true; return }
            $header = ($e.PropertyName -creplace '(?<=[a-z0-9])(?=[A-Z])', ' ')
            if ($PillProps -contains $e.PropertyName) {
                try { $e.Column = New-PillColumn $e.PropertyName $header } catch { $e.Column.Header = $header }
            }
            else { $e.Column.Header = $header }
            $c = $this.Resources['ctx']
            if ($c -and (@($script:Settings.HiddenColumns[$c.Key]) -contains $e.PropertyName)) { $e.Column.Visibility = 'Collapsed' }
        })
    $grid.Add_MouseDoubleClick({
            param($s, $e)
            $row = $null
            try {
                $src = $e.OriginalSource
                while ($src -and -not ($src -is [Windows.Controls.DataGridRow])) {
                    if ($src -is [Windows.Controls.Primitives.DataGridColumnHeader] -or $src -is [Windows.Controls.Primitives.ScrollBar]) { return }
                    if ($src -is [Windows.Media.Visual]) { $src = [Windows.Media.VisualTreeHelper]::GetParent($src) }
                    else { $src = [Windows.LogicalTreeHelper]::GetParent($src) }
                }
                $row = $src
            } catch { $row = $null }
            if ($row) { $e.Handled = $true; Show-Details $row.Item "$($this.Tag)" }
        })
    $grid.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'Return' -and $this.SelectedItem) { Show-Details $this.SelectedItem "$($this.Tag)"; $e.Handled = $true }
        })
    $ctx.Grid = $grid
    [void]$stack.Children.Add($grid)

    if ($ctx.Combo) { $ctx.Combo.Add_SelectionChanged({ try { Update-SectionView $this.Tag } catch { Show-Error $_ } }) }
    $ctx.Search.Add_TextChanged({ try { Update-SectionView $this.Resources['ctx'] } catch { Show-Error $_ } })
    Update-SectionView $ctx
    $card
}

# ---------------------------------------------------------------------------------------------
# Pages
# ---------------------------------------------------------------------------------------------
function New-PageHeader {
    param([string]$Title, [string]$Subtitle, [switch]$Customise)
    $head = [Windows.Controls.DockPanel]::new()
    $head.Margin = (New-Thickness 0 0 12 18)
    $cmds = [Windows.Controls.StackPanel]::new()
    $cmds.Orientation = 'Horizontal'; $cmds.VerticalAlignment = 'Center'
    [Windows.Controls.DockPanel]::SetDock($cmds, 'Right')
    $refresh = New-ButtonWithIcon 0xE72C 'Refresh' 'SubtleButton'
    $refresh.ToolTip = 'Reload everything from Microsoft Graph (F5)'
    $refresh.Add_Click({ Invoke-Refresh })
    [void]$cmds.Children.Add($refresh)
    if ($Customise) {
        $cust = New-ButtonWithIcon 0xE70F 'Customise' 'SubtleButton'
        $cust.Margin = (New-Thickness 4 0 0 0)
        $cust.ToolTip = 'Choose the tiles on your homepage'
        $cust.Add_Click({ Show-PinnedTilesDialog })
        [void]$cmds.Children.Add($cust)
    }
    $export = New-ButtonWithIcon 0xEDE1 'Export' 'StandardButton'
    $export.Margin = (New-Thickness 8 0 0 0)
    $export.ToolTip = 'Export a report: HTML, PDF, Excel, JSON or Markdown'
    $export.Add_Click({ Show-ExportMenu $this })
    [void]$cmds.Children.Add($export)
    [void]$head.Children.Add($cmds)
    $titles = [Windows.Controls.StackPanel]::new()
    [void]$titles.Children.Add((New-Text $Title 28 'TextPrimary' 'SemiBold' -Display))
    if ($Subtitle) {
        $st = New-Text $Subtitle 13.5 'TextSecondary'
        $st.Margin = (New-Thickness 0 2 0 0)
        [void]$titles.Children.Add($st)
    }
    [void]$head.Children.Add($titles)
    $head
}

function New-ListRow {
    param($Content, $Tag, [scriptblock]$OnClick)
    $b = [Windows.Controls.Border]::new()
    $b.CornerRadius = [Windows.CornerRadius]::new(6); $b.Padding = (New-Thickness 10 8 10 8); $b.Margin = (New-Thickness -10 0 -10 2)
    $b.Background = [Windows.Media.Brushes]::Transparent
    $b.Child = $Content
    if ($OnClick) {
        $b.Cursor = 'Hand'
        $b.Tag = $Tag
        $b.Add_MouseEnter({ Set-Res $this ([Windows.Controls.Border]::BackgroundProperty) 'SubtleHover' })
        $b.Add_MouseLeave({ $this.Background = [Windows.Media.Brushes]::Transparent })
        $b.Add_MouseLeftButtonUp($OnClick)
    }
    $b
}

function Get-ImpactVisual {
    param([string]$Impact)
    switch ($Impact) {
        'Worse' { @{ Glyph = 0xE7BA; Key = 'Bad' } }
        'Review' { @{ Glyph = 0xE7BA; Key = 'Warn' } }
        'Better' { @{ Glyph = 0xE73E; Key = 'Good' } }
        default { @{ Glyph = 0xE946; Key = 'Info' } }
    }
}

function Get-ChangeText {
    param($Change)
    if ($Change.From -or $Change.To) { return "$($Change.Change): $($Change.From) to $($Change.To)" }
    "$($Change.Change): $($Change.Detail)"
}

function New-OverviewPage {
    param($Page)
    $m = $script:Model
    $sv = [Windows.Controls.ScrollViewer]::new()
    $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Focusable = $false
    $stack = [Windows.Controls.StackPanel]::new()
    $stack.Margin = (New-Thickness 36 26 24 32)

    $hour = (Get-Date).Hour
    $greet = if ($hour -lt 12) { 'Good morning' } elseif ($hour -lt 18) { 'Good afternoon' } else { 'Good evening' }
    $title = if ($m.FirstName) { "$greet, $($m.FirstName)" } else { $greet }
    $meta = '{0}  {2}  refreshed {1}' -f $m.TenantName, $m.Collected.ToString('ddd d MMM, HH:mm'), [char]0xB7
    [void]$stack.Children.Add((New-PageHeader $title $meta -Customise))

    $findings = @($Page.Sections | Where-Object { $_.Key -eq 'HealthChecks' } | ForEach-Object { $_.Rows })
    $high = [int]$m.Health.High; $med = [int]$m.Health.Medium; $low = [int]$m.Health.Low

    # ---- Row A: the answer first - how healthy, what to fix first --------------------------------
    $score = [double]$m.Health.Score
    $statusText = if ($score -ge 80) { 'Good' } elseif ($score -ge 60) { 'Fair' } else { 'Needs attention' }
    $statusKind = if ($score -ge 80) { 'Good' } elseif ($score -ge 60) { 'Warn' } else { 'Bad' }
    $todo = @($findings | Where-Object { $_.Severity -in 'High', 'Medium' })
    $areas = @($todo | ForEach-Object { "$($_.Area)" } | Sort-Object -Unique).Count

    $hero = New-Card (New-Thickness 24 22 24 20)
    try { $hero.Background = [Windows.Media.LinearGradientBrush]::new($Window.Resources["$($statusKind)Soft"].Color, $Window.Resources['CardBg'].Color, [Windows.Point]::new(0, 0), [Windows.Point]::new(0.7, 1)) } catch { }
    $hg = [Windows.Controls.Grid]::new()
    foreach ($w in 'Auto', '*') { $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = $(if ($w -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto }); [void]$hg.ColumnDefinitions.Add($cd) }
    foreach ($i in 0..2) { $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = [Windows.GridLength]::Auto; [void]$hg.RowDefinitions.Add($rd) }
    $gcol = [Windows.Controls.StackPanel]::new(); $gcol.Margin = (New-Thickness 0 0 22 0); $gcol.VerticalAlignment = 'Center'
    $gauge = New-Gauge $score 136
    $gauge.HorizontalAlignment = 'Center'
    $gcol.ToolTip = 'Health score out of 100. High findings cost the most, then medium, then low. Every fix moves the score. Accepted risks do not count.'
    [void]$gcol.Children.Add($gauge)
    $pill = New-StatusPill $statusText $statusKind; $pill.HorizontalAlignment = 'Center'; $pill.Margin = (New-Thickness 0 2 0 0)
    [void]$gcol.Children.Add($pill)
    [void]$hg.Children.Add($gcol)
    $hsp = [Windows.Controls.StackPanel]::new(); $hsp.VerticalAlignment = 'Center'
    [void]$hsp.Children.Add((New-Text 'Estate health' 12.5 'TextSecondary' 'SemiBold'))
    $headline = if ($high) { "$high high-priority issue$(if ($high -ne 1) { 's' }) need$(if ($high -eq 1) { 's' }) attention" } elseif ($med) { "No high-priority issues, $med to review" } else { 'Looking good - no significant issues found' }
    $hl = New-Text $headline 23 'TextPrimary' 'SemiBold' -Wrap -Display
    $hl.Margin = (New-Thickness 0 3 0 6)
    [void]$hsp.Children.Add($hl)
    $summary = if ($todo.Count) { "$($todo.Count) thing$(if ($todo.Count -ne 1) { 's' }) to fix across $areas area$(if ($areas -ne 1) { 's' }). $(if ($high) { 'Start with the list on the right.' } else { 'None are urgent.' })" } else { 'Nothing needs fixing today. The trends below show how the estate is moving.' }
    [void]$hsp.Children.Add((New-Text $summary 13.5 'TextSecondary' -Wrap))
    [Windows.Controls.Grid]::SetColumn($hsp, 1); [void]$hg.Children.Add($hsp)
    $counts = [Windows.Controls.WrapPanel]::new(); $counts.Margin = (New-Thickness 0 16 0 0)
    foreach ($sev in @(@{ N = 'High'; K = 'Bad'; C = $high }, @{ N = 'Medium'; K = 'Warn'; C = $med }, @{ N = 'Low'; K = 'Info'; C = $low })) {
        $box = [Windows.Controls.Border]::new()
        $box.CornerRadius = [Windows.CornerRadius]::new(8); $box.Padding = (New-Thickness 14 6 16 6); $box.Margin = (New-Thickness 0 0 8 6)
        $box.Cursor = 'Hand'; $box.ToolTip = "See every $($sev.N.ToLower()) finding"; $box.Add_MouseLeftButtonUp({ Select-Page 'Actions' })
        Set-Res $box ([Windows.Controls.Border]::BackgroundProperty) $(if ($sev.C) { "$($sev.K)Soft" } else { 'NeutralSoft' })
        $bsp = [Windows.Controls.StackPanel]::new()
        $bsp.Orientation = 'Horizontal'
        [void]$bsp.Children.Add((New-Text "$($sev.C)" 20 $(if ($sev.C) { $sev.K } else { 'TextTertiary' }) 'SemiBold' -Display))
        $lbl = New-Text $sev.N 12.5 'TextSecondary' 'SemiBold'
        $lbl.Margin = (New-Thickness 8 0 0 0); $lbl.VerticalAlignment = 'Center'
        [void]$bsp.Children.Add($lbl)
        $box.Child = $bsp
        [void]$counts.Children.Add($box)
    }
    [Windows.Controls.Grid]::SetRow($counts, 1); [Windows.Controls.Grid]::SetColumnSpan($counts, 2); [void]$hg.Children.Add($counts)
    $qa = [Windows.Controls.WrapPanel]::new(); $qa.Margin = (New-Thickness 0 8 0 0)
    if ($todo.Count) {
        $bFix = New-ButtonWithIcon 0xE8FD 'Plan the fixes' 'AccentButton'; $bFix.Margin = (New-Thickness 0 0 8 4); $bFix.Add_Click({ Select-Page 'Actions' }); $bFix.ToolTip = 'Give each finding an owner and a due date'
        [void]$qa.Children.Add($bFix)
    }
    $bDash = New-ButtonWithIcon 0xE8A9 'Dashboards' $(if ($todo.Count) { 'StandardButton' } else { 'AccentButton' }); $bDash.Margin = (New-Thickness 0 0 8 4); $bDash.Add_Click({ Select-Page 'Dashboards' }); $bDash.ToolTip = 'One-screen dashboards (Ctrl+D)'
    $bTv = New-ButtonWithIcon 0xE7F4 'TV mode' 'SubtleButton'; $bTv.Margin = (New-Thickness 0 0 0 4); $bTv.Add_Click({ Show-TvMode }); $bTv.ToolTip = 'Full-screen wallboard (F11)'
    [void]$qa.Children.Add($bDash); [void]$qa.Children.Add($bTv)
    [Windows.Controls.Grid]::SetRow($qa, 2); [Windows.Controls.Grid]::SetColumnSpan($qa, 2); [void]$hg.Children.Add($qa)
    $hero.Child = $hg

    $ffList = [Windows.Controls.StackPanel]::new()
    if ($todo.Count) {
        foreach ($f in ($todo | Select-Object -First 4)) {
            $dpr = [Windows.Controls.DockPanel]::new()
            $dot = [Windows.Shapes.Ellipse]::new(); $dot.Width = 8; $dot.Height = 8; $dot.VerticalAlignment = 'Top'; $dot.Margin = (New-Thickness 0 6 10 0)
            Set-Res $dot ([Windows.Shapes.Shape]::FillProperty) $(if ($f.Severity -eq 'High') { 'Bad' } else { 'Warn' })
            [void]$dpr.Children.Add($dot)
            $tsp = [Windows.Controls.StackPanel]::new()
            $ft = New-Text $f.Finding 13 'TextPrimary' -Wrap; $ft.MaxHeight = 36; $ft.TextTrimming = 'CharacterEllipsis'; $ft.ToolTip = "$($f.Finding)"
            [void]$tsp.Children.Add($ft)
            [void]$tsp.Children.Add((New-Text "$($f.Severity)  $([char]0xB7)  $($f.Area)" 11.5 'TextTertiary'))
            [void]$dpr.Children.Add($tsp)
            [void]$ffList.Children.Add((New-ListRow $dpr $f { Show-Details $this.Tag 'Health check' }))
        }
    }
    else {
        $ok = [Windows.Controls.StackPanel]::new()
        $ok.HorizontalAlignment = 'Center'; $ok.Margin = (New-Thickness 0 22 0 22)
        $og = New-Glyph 0xE73E 24 'Good'; $og.HorizontalAlignment = 'Center'
        [void]$ok.Children.Add($og)
        $otx = New-Text 'Nothing urgent to fix' 13 'TextSecondary'
        $otx.HorizontalAlignment = 'Center'; $otx.Margin = (New-Thickness 0 8 0 0)
        [void]$ok.Children.Add($otx)
        [void]$ffList.Children.Add($ok)
    }
    $ffCard = New-ChartCard 'Fix first' 'Click one for the fix' $ffList $(if ($todo.Count -gt 4) { "All $($todo.Count)" } else { 'Actions' }) 'Actions'
    $rowA = New-ColumnsGrid @($hero, $ffCard) @(1.5, 1)
    $rowA.Margin = (New-Thickness 0 0 12 16)
    [void]$stack.Children.Add($rowA)

    # ---- pinned tiles --------------------------------------------------------------------------
    $pinned = Get-PinnedTiles
    $wrap = [Windows.Controls.WrapPanel]::new()
    $wrap.Margin = (New-Thickness 0 0 0 4)
    # tiles share the full width, so there is never a ragged gap on the right
    $wrap.Add_SizeChanged({
            $w = $this.ActualWidth; if ($w -lt 120) { return }
            $n = [math]::Max(1, [math]::Floor($w / 232)); $cw = [math]::Floor($w / $n) - 12
            foreach ($ch in $this.Children) { if ([math]::Abs([double]$ch.Width - $cw) -gt 0.5) { $ch.Width = $cw } }
        })
    foreach ($name in $pinned) {
        $t = @($Page.Tiles | Where-Object { $_ -and $_.Title -eq $name }) | Select-Object -First 1
        if ($t) { [void]$wrap.Children.Add((New-TileElement $t 'Overview')) }
    }
    # first six tiles by default: a first screen, not a wall of numbers
    $tileBox = [Windows.Controls.StackPanel]::new()
    [void]$tileBox.Children.Add($wrap)
    if ($wrap.Children.Count -gt 6) {
        if (-not $script:OvAllTiles) { for ($ti = 6; $ti -lt $wrap.Children.Count; $ti++) { $wrap.Children[$ti].Visibility = 'Collapsed' } }
        $more = New-ButtonWithIcon $(if ($script:OvAllTiles) { 0xE70E } else { 0xE70D }) $(if ($script:OvAllTiles) { 'Show fewer' } else { "Show all $($wrap.Children.Count) tiles" }) 'SubtleButton'
        $more.HorizontalAlignment = 'Left'; $more.Margin = (New-Thickness 0 0 0 12); $more.Tag = $wrap
        $more.Add_Click({
                $script:OvAllTiles = -not $script:OvAllTiles
                $wp = $this.Tag
                for ($ti = 6; $ti -lt $wp.Children.Count; $ti++) { $wp.Children[$ti].Visibility = $(if ($script:OvAllTiles) { 'Visible' } else { 'Collapsed' }) }
                try { $this.Content.Children[0].Text = [string][char]$(if ($script:OvAllTiles) { 0xE70E } else { 0xE70D }); $this.Content.Children[1].Text = $(if ($script:OvAllTiles) { 'Show fewer' } else { "Show all $($wp.Children.Count) tiles" }) } catch { }
            })
        [void]$tileBox.Children.Add($more)
    }

    # ---- Row B: charts ------------------------------------------------------------------------
    $ssChart = New-LineChart $m.Charts.SecureScore 176 'Chart1' '%' $null $null 'Secure Score history is not available for this account.'
    $ssCard = New-ChartCard 'Secure Score trend' 'Last 30 days, % of maximum' $ssChart 'Details' 'Security'

    $os = @($m.Charts.DeviceOs | Sort-Object Value -Descending)
    $segs = New-Object System.Collections.Generic.List[object]
    $i = 0
    foreach ($o in ($os | Select-Object -First 5)) { $i++; $segs.Add([pscustomobject]@{ Label = $o.Label; Value = $o.Value; Key = "Chart$i" }) }
    if ($os.Count -gt 5) { $segs.Add([pscustomobject]@{ Label = 'Other'; Value = (($os | Select-Object -Skip 5 | Measure-Object Value -Sum).Sum); Key = 'Na' }) }
    if ($segs.Count) {
        $devTotal = ($os | Measure-Object Value -Sum).Sum
        $dp = [Windows.Controls.DockPanel]::new()
        $donut = New-Donut $segs 136 16 ('{0:N0}' -f $devTotal) 'devices'
        [void]$dp.Children.Add($donut)
        $legend = New-Legend $segs
        $legend.Margin = (New-Thickness 20 0 0 0)
        [void]$dp.Children.Add($legend)
        $devContent = $dp
    }
    else { $devContent = New-Text 'No Intune devices found, or device data is not available.' 12.5 'TextTertiary' -Wrap }
    $devCard = New-ChartCard 'Devices by platform' 'Intune-managed devices' $devContent 'Details' 'Devices'

    $lic = @($m.Charts.Licences)
    if ($lic.Count) {
        $items = @($lic | ForEach-Object {
                $pct = if ([double]$_.Max -gt 0) { 100 * [double]$_.Value / [double]$_.Max } else { 0 }
                [pscustomobject]@{ Label = $_.Label; Value = $_.Value; Max = $_.Max; Text = ('{0}  ({1:N0}%)' -f $_.Text, $pct); Key = $(if ($pct -ge 98) { 'Warn' } else { 'Chart1' }) }
            })
        $licContent = New-BarList $items
    }
    else { $licContent = New-Text 'No paid subscriptions found, or licence data is not available.' 12.5 'TextTertiary' -Wrap }
    $licCard = New-ChartCard 'Licence utilisation' 'Assigned of purchased, top paid SKUs' $licContent 'Details' 'Licences'

    try { $rowB = New-ColumnsGrid @($ssCard, $devCard, $licCard) @(1.15, 1, 1) }
    catch { Write-AevLog "Overview charts: $($_.Exception.Message) $(Get-ErrorDetail $_)"; $rowB = New-InfoBar 'Warn' 'Charts could not be drawn' "$($_.Exception.Message) $(Get-ErrorDetail $_)" }
    $rowB.Margin = (New-Thickness 0 0 12 16)

    # ---- Row C: worth knowing + recent changes ------------------------------------------------------
    # the three or four facts a head of IT asks about straight after "are we OK?"
    $wk = New-Object System.Collections.Generic.List[object]
    try {
        $save = 0; foreach ($r in @(Get-LicenceOptimiser)) { $save += [double]$r._Monthly }
        if ($save -gt 0) { $wk.Add(@{ G = 0xE8C7; K = 'Good'; V = ('{0}{1:N0}' -f $m.Currency, $save); T = 'a month on licences nobody uses, spare seats included'; P = 'Insights' }) }
    } catch { Write-AevLog "Overview savings: $($_.Exception.Message)" }
    try {
        $cred = @(Get-CredentialItems $m)
        $exp = @($cred | Where-Object { "$($_.Status)" -eq 'Expired' }).Count
        if ($cred.Count) { $wk.Add(@{ G = 0xE8D7; K = $(if ($exp) { 'Bad' } else { 'Warn' }); V = "$($cred.Count)"; T = "secret$(if ($cred.Count -ne 1) { 's' }) and certificate$(if ($cred.Count -ne 1) { 's' }) expired or expiring$(if ($exp) { " ($exp already expired)" })"; P = 'Insights' }) }
    } catch { Write-AevLog "Overview credentials: $($_.Exception.Message)" }
    try {
        $ap = @(Get-AttackPaths).Count
        if ($ap) { $wk.Add(@{ G = 0xE7BA; K = 'Bad'; V = "$ap"; T = "attack path$(if ($ap -ne 1) { 's' }) an intruder could follow"; P = 'Insights' }) }
    } catch { Write-AevLog "Overview attack paths: $($_.Exception.Message)" }
    try {
        $un = @($todo | Where-Object { -not "$((Get-ActionEntry $_).Owner)" }).Count
        if ($todo.Count) { $wk.Add(@{ G = 0xE77B; K = $(if ($un) { 'Warn' } else { 'Good' }); V = "$un"; T = "of $($todo.Count) findings have no owner yet"; P = 'Actions' }) }
    } catch { Write-AevLog "Overview owners: $($_.Exception.Message)" }
    $wkList = [Windows.Controls.StackPanel]::new()
    foreach ($x in $wk) {
        $dpr = [Windows.Controls.DockPanel]::new()
        $ib = [Windows.Controls.Border]::new(); $ib.Width = 34; $ib.Height = 34; $ib.CornerRadius = [Windows.CornerRadius]::new(8); $ib.Margin = (New-Thickness 0 0 12 0); $ib.VerticalAlignment = 'Center'
        Set-Res $ib ([Windows.Controls.Border]::BackgroundProperty) "$($x.K)Soft"
        $ig = New-Glyph $x.G 16 $x.K; $ig.HorizontalAlignment = 'Center'; $ig.VerticalAlignment = 'Center'; $ib.Child = $ig
        [void]$dpr.Children.Add($ib)
        $chev = New-Glyph 0xE76C 11 'TextTertiary'; $chev.VerticalAlignment = 'Center'; $chev.Margin = (New-Thickness 8 0 0 0)
        [Windows.Controls.DockPanel]::SetDock($chev, 'Right'); [void]$dpr.Children.Add($chev)
        $tsp = [Windows.Controls.StackPanel]::new(); $tsp.VerticalAlignment = 'Center'
        [void]$tsp.Children.Add((New-Text $x.V 18 'TextPrimary' 'SemiBold' -Display))
        [void]$tsp.Children.Add((New-Text $x.T 12.5 'TextSecondary' -Wrap))
        [void]$dpr.Children.Add($tsp)
        [void]$wkList.Children.Add((New-ListRow $dpr $x.P { Select-Page ([string]$this.Tag) }))
    }
    if (-not $wk.Count) { $e0 = New-Text 'Nothing to flag. Savings, expiring credentials and attack paths show here when AEV finds any.' 13 'TextSecondary' -Wrap; $e0.Margin = (New-Thickness 0 12 0 12); [void]$wkList.Children.Add($e0) }
    $prioCard = New-ChartCard 'Worth knowing' 'Money, expiry dates and exposure' $wkList 'Insights' 'Insights'

    $chg = @($m.Changes | Select-Object -First 5)
    $chgList = [Windows.Controls.StackPanel]::new()
    if ($chg.Count) {
        foreach ($c in $chg) {
            $vis = Get-ImpactVisual $c.Impact
            $dpc = [Windows.Controls.DockPanel]::new()
            $gl = New-Glyph $vis.Glyph 14 $vis.Key
            $gl.VerticalAlignment = 'Top'; $gl.Margin = (New-Thickness 0 2 0 0)
            [void]$dpc.Children.Add($gl)
            $ar = New-Text $c.Area 12 'TextTertiary'
            [Windows.Controls.DockPanel]::SetDock($ar, 'Right'); $ar.Margin = (New-Thickness 10 1 0 0)
            [void]$dpc.Children.Add($ar)
            $ct = New-Text (Get-ChangeText $c) 13 'TextPrimary' -Wrap
            $ct.Margin = (New-Thickness 12 0 0 0)
            [void]$dpc.Children.Add($ct)
            [void]$chgList.Children.Add((New-ListRow $dpc $c $null))
        }
    }
    else {
        $msg = if ($m.PreviousSnapshot) { 'Nothing has changed since the last refresh.' } else { 'First snapshot saved. Changes since this refresh will show here next time.' }
        $e = New-Text $msg 13 'TextSecondary' -Wrap
        $e.Margin = (New-Thickness 0 12 0 12)
        [void]$chgList.Children.Add($e)
    }
    $chgCard = New-ChartCard 'Recent changes' $(if ($m.PreviousSnapshot) { "Since $(([datetime]$m.PreviousSnapshot).ToString('ddd d MMM, HH:mm'))" } else { 'Compared with your last refresh' }) $chgList 'View all' 'Changes'

    $rowC = New-ColumnsGrid @($prioCard, $chgCard) @(1, 1)
    $rowC.Margin = (New-Thickness 0 0 12 16)
    [void]$stack.Children.Add($rowC)
    [void]$stack.Children.Add($tileBox)
    [void]$stack.Children.Add($rowB)

    # ---- data gaps banner + sections -----------------------------------------------------------------
    $gaps = @($Page.Sections | Where-Object { $_.Key -eq 'DataGaps' } | ForEach-Object { $_.Rows })
    $realGaps = @($gaps | Where-Object { $_.Area -ne 'Note' })
    if ($realGaps.Count) {
        $ib = New-InfoBar 'Warn' "$($realGaps.Count) area(s) couldn't be read with this account" 'The rest of the dashboard is unaffected. See Data gaps at the bottom of this page for the reasons and fixes.'
        $ib.Margin = (New-Thickness 0 0 12 16)
        [void]$stack.Children.Add($ib)
    }
    $sections = [Windows.Controls.StackPanel]::new()
    $sections.Margin = (New-Thickness 0 0 12 0)
    foreach ($s in $Page.Sections) {
        if ($s.Key -eq 'DataGaps' -and @($s.Rows).Count -eq 0) { continue }
        [void]$sections.Children.Add((New-SectionElement $s 'Overview'))
    }
    [void]$stack.Children.Add($sections)
    $sv.Content = $stack
    $sv
}

function New-ServerCharts {
    param($Charts)
    $st = @($Charts.Status)
    $statusContent = if ($st.Count) {
        $dp = [Windows.Controls.DockPanel]::new()
        $tot = ($st | Measure-Object Value -Sum).Sum
        [void]$dp.Children.Add((New-Donut $st 132 16 ('{0:N0}' -f $tot) 'servers'))
        $lg = New-Legend $st
        $lg.Margin = (New-Thickness 20 0 0 0)
        [void]$dp.Children.Add($lg)
        $dp
    } else { New-Text 'No Arc servers found.' 12.5 'TextTertiary' }
    $c1 = New-ChartCard 'Connection status' 'Azure Arc agent heartbeat' $statusContent
    $c2 = New-ChartCard 'Operating systems' 'Red: out of support. Amber: support ends 12 Jan 2027.' $(if (@($Charts.Os).Count) { New-BarList @($Charts.Os) } else { New-Text 'No data.' 12.5 'TextTertiary' })
    $c3 = New-ChartCard 'Missing updates' 'Across all assessed servers (Azure Update Manager)' $(if (@($Charts.Patches).Count) { New-BarList @($Charts.Patches) } else { New-Text 'No assessment data.' 12.5 'TextTertiary' })
    $row = New-ColumnsGrid @($c1, $c2, $c3) @(1, 1.1, 1)
    $row.Margin = (New-Thickness 0 0 12 16)
    $row
}

function New-HistoryCharts {
    param($Model)
    $hist = @($Model.History | Sort-Object Date)
    if ($hist.Count -lt 2) {
        $ib = New-InfoBar 'Info' 'Trends appear after a couple of refreshes' 'AEV saves a small snapshot on this PC each time you refresh, and draws trends from them.'
        $ib.Margin = (New-Thickness 0 0 12 16)
        return $ib
    }
    $defs = @(
        @{ T = 'Health score'; M = 'HealthScore'; S = ''; K = 'Chart1' }
        @{ T = 'Secure Score'; M = 'SecureScorePct'; S = '%'; K = 'Chart1' }
        @{ T = 'MFA registered'; M = 'MfaPct'; S = '%'; K = 'Chart1' }
        @{ T = 'Device compliance'; M = 'DeviceCompliancePct'; S = '%'; K = 'Chart1' }
    )
    $cards = foreach ($d in $defs) {
        $pts = @($hist | ForEach-Object { $v = $_.Metrics.($d.M); if ($null -ne $v) { [pscustomobject]@{ Label = ([datetime]$_.Date).ToString('d MMM'); Value = [double]$v } } })
        New-ChartCard $d.T "$($pts.Count) snapshots" (New-LineChart $pts 150 $d.K $d.S $null $null 'Not enough data yet')
    }
    $cards = @($cards)
    $outer = [Windows.Controls.StackPanel]::new()
    $r1 = New-ColumnsGrid @($cards[0], $cards[1]) @(1, 1)
    $r1.Margin = (New-Thickness 0 0 12 16)
    $r2 = New-ColumnsGrid @($cards[2], $cards[3]) @(1, 1)
    $r2.Margin = (New-Thickness 0 0 12 16)
    [void]$outer.Children.Add($r1); [void]$outer.Children.Add($r2)
    $outer
}

function New-PageElement {
    param($Page)
    if ($Page.Name -eq 'Overview') { return New-OverviewPage $Page }
    if ($Page.Name -in 'Azure', 'Servers' -and ($Page.NeedsConnect -or $script:AzureBusy)) { return New-AzureConnectPage $Page }
    $sv = [Windows.Controls.ScrollViewer]::new()
    $sv.VerticalScrollBarVisibility = 'Auto'
    $sv.Focusable = $false
    $stack = [Windows.Controls.StackPanel]::new()
    $stack.Margin = (New-Thickness 36 26 24 32)
    [void]$stack.Children.Add((New-PageHeader $Page.Name $Page.Subtitle))

    if (@($Page.Tiles).Count) {
        $wrap = [Windows.Controls.WrapPanel]::new()
        $wrap.Margin = (New-Thickness 0 0 0 8)
        foreach ($t in $Page.Tiles) { if ($t) { [void]$wrap.Children.Add((New-TileElement $t $Page.Name)) } }
        [void]$stack.Children.Add($wrap)
    }
    if ($Page.Name -eq 'Changes') {
        [void]$stack.Children.Add((New-HistoryCharts $script:Model))
        try { $cc = New-CompareCard $script:Model; if ($cc) { [void]$stack.Children.Add($cc) } } catch { Write-AevLog "Compare card: $($_.Exception.Message) $(Get-ErrorDetail $_)" }
    }
    if ($Page.Name -eq 'Identity' -and $script:Model.CaEval) {
        try { [void]$stack.Children.Add((New-WhatIfCard $script:Model.CaEval)) } catch { Write-AevLog "What If card: $($_.Exception.Message) $(Get-ErrorDetail $_)" }
    }
    if ($Page.Name -eq 'Servers' -and $Page.Charts) {
        try { [void]$stack.Children.Add((New-ServerCharts $Page.Charts)) }
        catch { Write-AevLog "Server charts: $($_.Exception.Message) $(Get-ErrorDetail $_)" }
    }

    $sections = [Windows.Controls.StackPanel]::new()
    $sections.Margin = (New-Thickness 0 0 12 0)
    foreach ($s in $Page.Sections) {
        if ($s.Key -eq 'DataGaps' -and @($s.Rows).Count -eq 0) { continue }
        [void]$sections.Children.Add((New-SectionElement $s $Page.Name))
    }
    [void]$stack.Children.Add($sections)
    $sv.Content = $stack
    $sv
}

# ---------------------------------------------------------------------------------------------
# Skeleton loading (first load)
# ---------------------------------------------------------------------------------------------
function New-SkeletonBlock {
    param([double]$Width = [double]::NaN, [double]$Height = 20, $Margin = (New-Thickness 0 0 0 0), [double]$Radius = 8)
    $b = [Windows.Controls.Border]::new()
    $b.Width = $Width; $b.Height = $Height; $b.Margin = $Margin
    $b.CornerRadius = [Windows.CornerRadius]::new($Radius)
    Set-Res $b ([Windows.Controls.Border]::BackgroundProperty) 'NeutralSoft'
    $b
}

function Initialize-Skeleton {
    $host_ = $Ui.SkeletonHost
    $host_.Children.Clear()
    [void]$host_.Children.Add((New-SkeletonBlock 340 30 (New-Thickness 0 0 0 8) 6))
    [void]$host_.Children.Add((New-SkeletonBlock 260 14 (New-Thickness 0 0 0 22) 6))
    $rowA = New-ColumnsGrid @((New-SkeletonBlock ([double]::NaN) 176), (New-SkeletonBlock ([double]::NaN) 176)) @(2.1, 1)
    $rowA.Margin = (New-Thickness 0 0 12 16)
    [void]$host_.Children.Add($rowA)
    $wrap = [Windows.Controls.WrapPanel]::new()
    for ($k = 0; $k -lt 8; $k++) { [void]$wrap.Children.Add((New-SkeletonBlock 244 140 (New-Thickness 0 0 12 12))) }
    [void]$host_.Children.Add($wrap)
    $rowB = New-ColumnsGrid @((New-SkeletonBlock ([double]::NaN) 250), (New-SkeletonBlock ([double]::NaN) 250), (New-SkeletonBlock ([double]::NaN) 250)) @(1.15, 1, 1)
    $rowB.Margin = (New-Thickness 0 4 12 16)
    [void]$host_.Children.Add($rowB)
}

function Start-SkeletonPulse {
    $pulse = [Windows.Media.Animation.DoubleAnimation]::new(1, 0.45, [Windows.Duration]::new([TimeSpan]::FromMilliseconds(900)))
    $pulse.AutoReverse = $true
    $pulse.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $Ui.SkeletonHost.BeginAnimation([Windows.UIElement]::OpacityProperty, $pulse)
}
function Stop-SkeletonPulse { $Ui.SkeletonHost.BeginAnimation([Windows.UIElement]::OpacityProperty, $null) }

function Initialize-ViewDefs {
    $script:ViewDefs = @{
        HealthChecks        = [ordered]@{ 'All' = { $true }; 'High' = { $_.Severity -eq 'High' }; 'Medium' = { $_.Severity -eq 'Medium' }; 'Low' = { $_.Severity -eq 'Low' }; 'Info' = { $_.Severity -eq 'Info' } }
        Users               = [ordered]@{
            'All users' = { $true }
            'Members' = { $_.Type -eq 'Member' }
            'Guests' = { $_.Type -eq 'Guest' }
            'Disabled' = { -not $_.Enabled }
            'Licensed but disabled' = { (-not $_.Enabled) -and $_.Licences -gt 0 }
            "Licensed, inactive $($script:CurInactive)+ days" = { $_._SignInKnown -and $_.Enabled -and $_.Licences -gt 0 -and $_._AgeDays -ge $script:CurInactive -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge $script:CurInactive) }
            "Guests inactive $($script:CurInactive)+ days" = { $_._SignInKnown -and $_.Type -eq 'Guest' -and $_.Enabled -and $_._AgeDays -ge $script:CurInactive -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge $script:CurInactive) }
            'Never signed in' = { $_._SignInKnown -and -not $_.LastSignIn }
            'Unlicensed members' = { $_.Type -eq 'Member' -and $_.Licences -eq 0 }
            'Synced from AD' = { $_.Source -eq 'AD sync' }
            'Cloud only' = { $_.Source -eq 'Cloud' }
        }
        Licences            = [ordered]@{ 'Paid SKUs' = { $_._Paid }; 'All SKUs' = { $true }; 'Over 90% used' = { $_.UsedPercent -ge 90 }; 'Possible waste' = { $_.OnDisabledUsers -gt 0 -or $_.InactiveAssigned -gt 0 } }
        SecureScoreControls = [ordered]@{ 'All' = { $true }; 'Low user impact' = { $_.UserImpact -eq 'Low' }; 'Identity' = { $_.Category -eq 'Identity' }; 'Data' = { $_.Category -eq 'Data' }; 'Device' = { $_.Category -eq 'Device' }; 'Apps' = { $_.Category -eq 'Apps' } }
        Alerts              = [ordered]@{ 'All open' = { $true }; 'High' = { $_.Severity -eq 'High' }; 'Medium' = { $_.Severity -eq 'Medium' }; 'New (untriaged)' = { $_.Status -eq 'New' } }
        MfaUsers            = [ordered]@{
            'Members not MFA registered' = { $_.UserType -eq 'Member' -and -not $_.MfaRegistered }
            'Admins not MFA registered' = { $_.IsAdmin -and -not $_.MfaRegistered }
            'Admins' = { $_.IsAdmin }
            'Not passwordless capable (members)' = { $_.UserType -eq 'Member' -and -not $_.Passwordless }
            'All members' = { $_.UserType -eq 'Member' }
            'Guests' = { $_.UserType -eq 'Guest' }
            'Everyone' = { $true }
        }
        CaPolicies          = [ordered]@{ 'All' = { $true }; 'On' = { $_.State -eq 'On' }; 'Report-only' = { $_.State -eq 'Report-only' }; 'Off' = { $_.State -eq 'Off' } }
        PrivilegedRoles     = [ordered]@{
            'Privileged roles' = { $_.Privileged }
            'Global Administrators' = { $_.Role -eq 'Global Administrator' }
            'Eligible (PIM)' = { $_.Assignment -ne 'Active' }
            'Active (standing)' = { $_.Assignment -eq 'Active' }
            'Groups and apps' = { $_.PrincipalType -ne 'User' }
            'Not MFA registered' = { $_.MfaRegistered -eq 'No' }
            'All roles' = { $true }
        }
        Devices             = [ordered]@{
            'All' = { $true }
            'Non-compliant' = { $_.Compliance -eq 'Noncompliant' }
            "Stale ($($script:CurStale)+ days)" = { $_.DaysSinceSync -ge $script:CurStale }
            'Not encrypted' = { -not $_.Encrypted }
            'Windows' = { $_.OS -eq 'Windows' }
            'Windows 10' = { $_.Release -like 'Windows 10*' }
            'Windows 11' = { $_.Release -like 'Windows 11*' }
            'iOS / iPadOS' = { $_.OS -match 'iOS|iPadOS' }
            'Android' = { $_.OS -like 'Android*' }
            'macOS' = { $_.OS -eq 'macOS' }
            'Personal' = { $_.Ownership -eq 'Personal' }
        }
        Groups              = [ordered]@{
            'All' = { $true }
            'Microsoft 365' = { $_.Type -eq 'Microsoft 365' }
            'Teams' = { $_.Team }
            'Security' = { $_.Type -eq 'Security' }
            'Mail-enabled security' = { $_.Type -eq 'Mail-enabled security' }
            'Distribution' = { $_.Type -eq 'Distribution' }
            'Dynamic' = { $_.Dynamic }
            'Ownerless M365 / Teams' = { $_.Type -eq 'Microsoft 365' -and $_.Owners -eq 0 }
            'Synced from AD' = { $_.Source -eq 'AD sync' }
        }
        AppCredentials      = [ordered]@{ 'Needs attention' = { $_.Status -in 'Expired', 'Expiring' -and $_.DaysLeft -ge -90 }; "Expiring within $($script:CurCred) days" = { $_.Status -eq 'Expiring' }; 'Expired' = { $_.Status -eq 'Expired' }; 'All' = { $true } }
        SamlCertificates    = [ordered]@{ 'All' = { $true }; 'Needs attention' = { $_.Status -in 'Expired', 'Expiring' }; 'Enabled apps only' = { $_.Enabled } }
        ServiceIssues       = [ordered]@{ 'All' = { $true }; 'Incidents' = { $_.Type -eq 'Incident' }; 'Advisories' = { $_.Type -eq 'Advisory' } }
        ServiceHealth       = [ordered]@{ 'All' = { $true }; 'Not healthy' = { -not $_.Healthy } }
        MessageCentre       = [ordered]@{ 'All' = { $true }; 'Action required' = { $_.ActionBy }; 'Action due in 30 days' = { $null -ne $_.DaysUntilAction -and $_.DaysUntilAction -ge 0 -and $_.DaysUntilAction -le 30 }; 'Major changes' = { $_.MajorChange } }
        Mailboxes           = [ordered]@{ 'Top 50 by size' = { $_._Rank -le 50 }; 'At 90%+ of quota' = { $_.UsedPercent -ge 90 }; 'All' = { $true } }
        OneDrive            = [ordered]@{ 'Top 50 by size' = { $_._Rank -le 50 }; 'All' = { $true } }
        SharePoint          = [ordered]@{ 'Top 50 by size' = { $_._Rank -le 50 }; 'Inactive 180+ days' = { $_.DaysInactive -ge 180 }; 'All' = { $true } }
        Guests              = [ordered]@{
            'All guests' = { $true }
            'Pending acceptance' = { $_.State -eq 'Pending acceptance' }
            'Pending 30+ days' = { $_.State -eq 'Pending acceptance' -and $_._AgeDays -ge 30 }
            "Inactive $($script:CurInactive)+ days" = { $_._SignInKnown -and $_._AgeDays -ge $script:CurInactive -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge $script:CurInactive) }
            'Never signed in' = { $_._SignInKnown -and -not $_.LastSignIn }
            'Disabled' = { -not $_.Enabled }
        }
        CaCoverage          = [ordered]@{ 'All gaps' = { $true }; 'Excluded from a policy' = { $_.Reason -like 'Excluded*' }; 'Not included' = { $_.Reason -notlike 'Excluded*' }; 'Synced from AD' = { $_.Source -eq 'AD sync' }; 'Cloud only' = { $_.Source -eq 'Cloud' } }
        AuthMethods         = [ordered]@{ 'All methods' = { $true }; 'Enabled' = { $_.State -eq 'Enabled' }; 'Weak and enabled' = { $_.Strength -eq 'Weak' -and $_.State -eq 'Enabled' } }
        Consents            = [ordered]@{ 'All' = { $true }; 'High risk' = { $_.Risk -eq 'High' }; 'High or medium risk' = { $_.Risk -in 'High', 'Medium' }; 'Delegated' = { $_.Permission -eq 'Delegated' }; 'Application' = { $_.Permission -eq 'Application' }; 'User consented' = { $_.ConsentedBy -like '*user(s)' } }
        AppRegistrations    = [ordered]@{ 'All' = { $true }; 'No owner' = { $_.Owners -eq 0 }; 'No sign-in for 90+ days' = { $_._AgeDays -ge 90 -and ($null -eq $_.DaysSinceSignIn -or $_.DaysSinceSignIn -ge 90) }; 'Has credentials' = { $_.Credentials -gt 0 }; 'Multi-tenant' = { $_.Audience -notlike '*My Org*' } }
        ArcServers          = [ordered]@{
            'All servers' = { $true }
            'Disconnected or expired' = { $_.Status -ne 'Connected' }
            'Missing critical updates' = { $_.Critical -gt 0 }
            'Missing security updates' = { $_.Security -gt 0 }
            'Reboot pending' = { $_.RebootPending }
            'Out of support' = { $_.Support -like 'Out of support*' }
            'Server 2016 without ESU' = { $_.Support -eq 'Ends 12 Jan 2027' -and $_.ESU -ne 'Enabled' }
            'No monitoring agent' = { $_.Status -eq 'Connected' -and -not $_.Monitoring }
            'No Defender extension' = { $_.Status -eq 'Connected' -and -not $_.Defender }
            'Agent out of date' = { $_.AgentOutdated }
            'Failed extensions' = { $_.FailedExtensions -gt 0 }
            'Windows' = { $_.Family -eq 'Windows' }
            'Linux' = { $_.Family -eq 'Linux' }
            'Running SQL Server' = { $_.SqlInstances -gt 0 }
        }
        Changes             = [ordered]@{ 'All changes' = { $true }; 'Got worse' = { $_.Impact -eq 'Worse' }; 'To review' = { $_.Impact -eq 'Review' }; 'Got better' = { $_.Impact -eq 'Better' } }
    }
}

function Show-Model {
    param($Model)
    $script:Model = $Model
    $script:Pages = @{}
    $script:PageSearch = @{}
    $script:PageTiles = @{}
    $script:SearchIndex = $null
    Merge-AzureIntoModel
    try { Update-RiskAcceptance $Model } catch { Write-AevLog "Risk register: $($_.Exception.Message)" }
    Initialize-ViewDefs
    foreach ($p in $Model.Pages) {
        try { $script:Pages[$p.Name] = New-PageElement $p }
        catch {
            $detail = Get-ErrorDetail $_
            Write-AevLog "Page '$($p.Name)' failed: $($_.Exception.Message)`r`n$detail`r`n$($_.ScriptStackTrace)"
            $sv = [Windows.Controls.ScrollViewer]::new()
            $sp = [Windows.Controls.StackPanel]::new(); $sp.Margin = (New-Thickness 36 26 36 32)
            [void]$sp.Children.Add((New-PageHeader $p.Name $p.Subtitle))
            [void]$sp.Children.Add((New-InfoBar 'Bad' "This page could not be drawn: $($_.Exception.Message)" "$detail`nPlease report this on GitHub with the contents of %LOCALAPPDATA%\AEV\aev.log."))
            $sv.Content = $sp
            $script:Pages[$p.Name] = $sv
        }
    }
    try { $script:Pages['Dashboards'] = New-DashboardsPage }
    catch { Write-AevLog "Dashboards failed: $($_.Exception.Message)`r`n$(Get-ErrorDetail $_)" }
    try { Invoke-AfterModel } catch { Write-AevLog "v1.4 pages: $($_.Exception.Message)" }
    foreach ($k in $PageIcons.Keys) { $script:NavItems[$k].IsEnabled = $script:Pages.ContainsKey($k) }

    # Badges: high + medium findings per area
    $findings = @(($Model.Pages | Where-Object { $_.Name -eq 'Overview' }).Sections | Where-Object { $_.Key -eq 'HealthChecks' } | ForEach-Object { $_.Rows })
    foreach ($k in $PageIcons.Keys) { Set-NavBadge $k 0 }
    $hiTotal = @($findings | Where-Object { $_.Severity -eq 'High' }).Count
    $medTotal = @($findings | Where-Object { $_.Severity -eq 'Medium' }).Count
    Set-NavBadge 'Overview' ($hiTotal + $medTotal) $(if ($hiTotal) { 'Bad' } else { 'Warn' })
    foreach ($grp in ($findings | Where-Object { $_.Severity -in 'High', 'Medium' } | Group-Object Area)) {
        $page = $AreaToPage[$grp.Name]
        if ($page) { Set-NavBadge $page $grp.Count $(if (@($grp.Group | Where-Object { $_.Severity -eq 'High' }).Count) { 'Bad' } else { 'Warn' }) }
    }

    $Ui.TenantTitle.Text = $(if ($Model.IsDemo) { "$($Model.TenantName) $([char]0x2013) demo" } else { $Model.TenantName })
    $Ui.AccountTitle.Text = $(if ($Model.IsDemo) { 'Sample data - nothing here is real' } else { $Model.Account })
    try { $Ui.DemoBanner.Visibility = $(if ($Model.IsDemo) { 'Visible' } else { 'Collapsed' }) } catch { }
    $words = @(($Model.TenantName -split '\s+') | Where-Object { $_ -match '^\w' })
    $Ui.AvatarText.Text = (($words | Select-Object -First 2 | ForEach-Object { $_.Substring(0, 1).ToUpper() }) -join '')
    $Ui.TenantChip.Visibility = 'Visible'
    $Ui.TenantChip.ToolTip = "$($Model.TenantName) ($($Model.TenantId))`nSigned in as $($Model.Account)"
    $Ui.BtnSignOut.Visibility = 'Visible'
    $Ui.BtnSearch.Visibility = 'Visible'

    $target = if ($script:Pages.ContainsKey($script:CurrentPage) -and $Ui.NavFooter.SelectedItem -eq $null) { $script:CurrentPage } else { 'Overview' }
    if ($Ui.NavFooter.SelectedItem) { return }
    if ($Ui.Nav.SelectedItem -and [string]$Ui.Nav.SelectedItem.Tag -eq $target) { Show-Page $target } else { Select-Page $target }
}


# ---------------------------------------------------------------------------------------------
# Dialog (generic)
# ---------------------------------------------------------------------------------------------
$script:StarPrefix = "$([char]0x2605) "
$script:DialogOnOk = $null
$script:DialogState = @{}
function Show-AevDialog {
    param([string]$Title, $Body, [string]$OkText = 'Save', [scriptblock]$OnOk, [string]$CancelText = 'Cancel')
    $Ui.DialogTitle.Text = $Title
    $Ui.DialogBody.Content = $Body
    $Ui.DialogOk.Content = $OkText
    $Ui.DialogCancel.Content = $CancelText
    $Ui.DialogOk.Visibility = $(if ($OnOk) { 'Visible' } else { 'Collapsed' })
    $script:DialogOnOk = $OnOk
    $Ui.DialogLayer.Visibility = 'Visible'
    Invoke-EntranceAnimation $Ui.DialogLayer 0 6 180
}
function Hide-AevDialog {
    $Ui.DialogLayer.Visibility = 'Collapsed'
    $Ui.DialogBody.Content = $null
    $script:DialogOnOk = $null
}
function New-DialogField {
    param([string]$Label, [string]$Value = '', [string]$Hint = '')
    $sp = [Windows.Controls.StackPanel]::new()
    $sp.Margin = (New-Thickness 0 6 0 6)
    [void]$sp.Children.Add((New-Text $Label 13 'TextPrimary' 'SemiBold'))
    $tb = [Windows.Controls.TextBox]::new()
    $tb.Margin = (New-Thickness 0 6 0 0); $tb.Text = $Value; $tb.Tag = $Hint
    [void]$sp.Children.Add($tb)
    @{ Panel = $sp; Box = $tb }
}

# ---------------------------------------------------------------------------------------------
# Global search (Ctrl+K)
# ---------------------------------------------------------------------------------------------
$script:SearchIndex = $null
function Build-SearchIndex {
    $list = New-Object System.Collections.Generic.List[object]
    if (-not $script:Model) { return $list }
    $skip = @('DataGaps', 'TenantInfo', 'AuthPolicy', 'SharingSettings', 'SecureScoreCompare', 'GroupSummary', 'DeviceOs', 'WindowsReleases', 'UsageServices', 'MfaMethods', 'SsoModes', 'GuestDomains')
    foreach ($pg in $script:Model.Pages) {
        foreach ($sec in $pg.Sections) {
            if ($skip -contains $sec.Key) { continue }
            foreach ($row in @($sec.Rows)) {
                $vals = @($row.PSObject.Properties | Where-Object { $_.Name -notlike '_*' -and "$($_.Value)" -ne '' } | ForEach-Object { "$($_.Value)" })
                if (-not $vals.Count) { continue }
                $list.Add([pscustomobject]@{
                        Title = $vals[0]; Sub = ((@($sec.Title) + @($vals | Select-Object -Skip 1 -First 2)) -join "  $([char]0xB7)  ")
                        Page = $pg.Name; Section = $sec.Title; Item = $row
                        Text = ($vals -join ' ').ToLowerInvariant(); TitleLower = $vals[0].ToLowerInvariant()
                    })
            }
        }
    }
    $list
}
function Show-GlobalSearch {
    if (-not $script:Model) { return }
    $Ui.SearchLayer.Visibility = 'Visible'
    Invoke-EntranceAnimation $Ui.SearchLayer 0 -8 160
    if (-not $script:SearchIndex) {
        $Ui.SearchHint.Text = 'Indexing...'
        $Window.Dispatcher.Invoke([action] {}, 'Background')
        $script:SearchIndex = Build-SearchIndex
        $Ui.SearchHint.Text = "Searching $($script:SearchIndex.Count) items across every page. Up and Down to move, Enter to open, Esc to close."
    }
    $Ui.SearchBox.Text = ''
    $Ui.SearchResults.Items.Clear()
    [void]$Ui.SearchBox.Focus()
}
function Hide-GlobalSearch { $Ui.SearchLayer.Visibility = 'Collapsed' }
function Update-GlobalSearch {
    $q = $Ui.SearchBox.Text.Trim().ToLowerInvariant()
    $Ui.SearchResults.Items.Clear()
    try { Add-PaletteCommands $q } catch { }
    if ($q.Length -lt 2 -or -not $script:SearchIndex) { return }
    $tokens = @($q -split '\s+' | Where-Object { $_ })
    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $script:SearchIndex) {
        $ok = $true
        foreach ($tk in $tokens) { if (-not $entry.Text.Contains($tk)) { $ok = $false; break } }
        if ($ok) { $hits.Add($entry); if ($hits.Count -ge 400) { break } }
    }
    $ranked = @($hits | Sort-Object @{ e = { if ($_.TitleLower.StartsWith($q)) { 0 } elseif ($_.TitleLower.Contains($q)) { 1 } else { 2 } } } | Select-Object -First 50)
    foreach ($h in $ranked) {
        $item = [Windows.Controls.ListBoxItem]::new()
        $item.Tag = $h
        $g = [Windows.Controls.DockPanel]::new()
        $code = $PageIcons[$h.Page]; if (-not $code) { $code = 0xE721 }
        $ic = New-Glyph $code 15 'TextSecondary'
        $ic.Width = 26; $ic.VerticalAlignment = 'Top'; $ic.Margin = (New-Thickness 0 2 0 0)
        [void]$g.Children.Add($ic)
        $pgLabel = New-Text $h.Page 11.5 'TextTertiary'
        [Windows.Controls.DockPanel]::SetDock($pgLabel, 'Right'); $pgLabel.Margin = (New-Thickness 10 2 0 0)
        [void]$g.Children.Add($pgLabel)
        $tsp = [Windows.Controls.StackPanel]::new()
        $tt = New-Text $h.Title 14 'TextPrimary'
        $tt.TextTrimming = 'CharacterEllipsis'
        [void]$tsp.Children.Add($tt)
        $st = New-Text $h.Sub 12 'TextSecondary'
        $st.TextTrimming = 'CharacterEllipsis'
        [void]$tsp.Children.Add($st)
        [void]$g.Children.Add($tsp)
        $item.Content = $g
        [void]$Ui.SearchResults.Items.Add($item)
    }
    if ($Ui.SearchResults.Items.Count) { $Ui.SearchResults.SelectedIndex = 0 }
    $Ui.SearchHint.Text = $(if ($hits.Count -ge 400) { 'Showing the best 50 of 400+ matches. Keep typing to narrow it down.' } elseif ($ranked.Count) { "$($hits.Count) match$(if ($hits.Count -ne 1) { 'es' }). Enter to open." } elseif ($Ui.SearchResults.Items.Count) { 'Enter to run. Type > to see every command.' } else { 'No matches.' })
}
function Open-SearchResult {
    $sel = $Ui.SearchResults.SelectedItem
    if (-not $sel) { return }
    $h = $sel.Tag
    if ($h.PSObject.Properties['Command']) { Hide-GlobalSearch; try { & $h.Command } catch { Show-Error $_ }; return }
    Hide-GlobalSearch
    Select-Page $h.Page
    if ($script:CurrentPage -ne $h.Page) { Show-Page $h.Page }
    Show-Details $h.Item $h.Section
}
$script:SearchTimer = [Windows.Threading.DispatcherTimer]::new()
$script:SearchTimer.Interval = [TimeSpan]::FromMilliseconds(160)
$script:SearchTimer.Add_Tick({ $script:SearchTimer.Stop(); try { Update-GlobalSearch } catch { } })

# ---------------------------------------------------------------------------------------------
# Section tools: saved views, column chooser, copy as PowerShell
# ---------------------------------------------------------------------------------------------
$SectionPs = @{
    Users            = "Get-MgUser -All -Property DisplayName,UserPrincipalName,UserType,AccountEnabled,AssignedLicenses,SignInActivity |`n    Select-Object DisplayName, UserPrincipalName, UserType, AccountEnabled, @{n='LastSignIn';e={`$_.SignInActivity.LastSignInDateTime}}"
    Guests           = "Get-MgUser -All -Filter ""userType eq 'Guest'"" -Property DisplayName,Mail,ExternalUserState,CreatedDateTime,SignInActivity |`n    Select-Object DisplayName, Mail, ExternalUserState, CreatedDateTime"
    Licences         = "Get-MgSubscribedSku | Select-Object SkuPartNumber, ConsumedUnits, @{n='Purchased';e={`$_.PrepaidUnits.Enabled}}, CapabilityStatus"
    MfaUsers         = "Get-MgReportAuthenticationMethodUserRegistrationDetail -All |`n    Select-Object UserPrincipalName, IsAdmin, IsMfaRegistered, IsPasswordlessCapable, MethodsRegistered"
    CaPolicies       = "Get-MgIdentityConditionalAccessPolicy -All | Select-Object DisplayName, State, ModifiedDateTime"
    PrivilegedRoles  = "Get-MgRoleManagementDirectoryRoleAssignment -All -ExpandProperty Principal,RoleDefinition |`n    Select-Object @{n='Role';e={`$_.RoleDefinition.DisplayName}}, @{n='Principal';e={`$_.Principal.AdditionalProperties.displayName}}"
    Devices          = "Get-MgDeviceManagementManagedDevice -All |`n    Select-Object DeviceName, UserPrincipalName, OperatingSystem, OsVersion, ComplianceState, LastSyncDateTime, IsEncrypted"
    Groups           = "Get-MgGroup -All -Property DisplayName,GroupTypes,MailEnabled,SecurityEnabled,Visibility,ResourceProvisioningOptions |`n    Select-Object DisplayName, GroupTypes, MailEnabled, SecurityEnabled, Visibility"
    AppCredentials   = "Get-MgApplication -All -Property DisplayName,AppId,PasswordCredentials,KeyCredentials | ForEach-Object {`n    `$app = `$_; `$_.PasswordCredentials + `$_.KeyCredentials | Select-Object @{n='App';e={`$app.DisplayName}}, DisplayName, EndDateTime }"
    SamlCertificates = "Get-MgServicePrincipal -All -Filter ""preferredSingleSignOnMode eq 'saml'"" -Property DisplayName,AppId,PreferredTokenSigningKeyEndDateTime |`n    Sort-Object PreferredTokenSigningKeyEndDateTime"
    Consents         = "Get-MgOauth2PermissionGrant -All | Select-Object ClientId, ConsentType, PrincipalId, Scope"
    AppRegistrations = "Get-MgApplication -All -ExpandProperty Owners | Select-Object DisplayName, AppId, SignInAudience, @{n='Owners';e={`$_.Owners.Count}}"
    Alerts           = "Get-MgSecurityAlertV2 -All | Where-Object Status -ne 'resolved' | Select-Object Title, Severity, Status, ServiceSource, CreatedDateTime"
    RiskyUsers       = "Get-MgRiskyUser -All -Filter ""riskState eq 'atRisk'"" | Select-Object UserPrincipalName, RiskLevel, RiskLastUpdatedDateTime"
    ServiceIssues    = "Get-MgServiceAnnouncementIssue -All -Filter ""isResolved eq false"" | Select-Object Id, Service, Classification, Title, Status"
    MessageCentre    = "Get-MgServiceAnnouncementMessage -All | Select-Object Id, Title, Category, ActionRequiredByDateTime, LastModifiedDateTime"
    Domains          = "Get-MgDomain | Select-Object Id, IsVerified, IsDefault, AuthenticationType"
    Autopilot        = "`$u = 'beta/deviceManagement/windowsAutopilotDeviceIdentities'; `$ap = do { `$r = Invoke-MgGraphRequest -Uri `$u -OutputType PSObject; `$r.value; `$u = `$r.'@odata.nextLink' } while (`$u); `$ap | Select-Object serialNumber, model, groupTag, deploymentProfileAssignmentStatus"
    TeamsList        = "Get-MgGroup -All -Filter ""resourceProvisioningOptions/Any(x:x eq 'Team')"" -Property DisplayName,Visibility | Select-Object DisplayName, Visibility"
}

function Get-SavedViews {
    param([string]$Key)
    @($script:Settings.SavedViews[$Key] | Where-Object { $_ -and $_.Name })
}
function Set-SectionComboItems {
    param($Ctx, [string]$SelectName)
    $Ctx.Combo.Items.Clear()
    foreach ($k in $Ctx.Views.Keys) { [void]$Ctx.Combo.Items.Add($k) }
    foreach ($sv in (Get-SavedViews $Ctx.Key)) { [void]$Ctx.Combo.Items.Add($script:StarPrefix + $sv.Name) }
    if ($SelectName -and $Ctx.Combo.Items.Contains($SelectName)) { $Ctx.Combo.SelectedItem = $SelectName } else { $Ctx.Combo.SelectedIndex = 0 }
}
function Invoke-SavedViewButton {
    param($Ctx)
    $sel = [string]$Ctx.Combo.SelectedItem
    if ($sel.StartsWith($script:StarPrefix)) {
        $name = $sel.Substring($script:StarPrefix.Length)
        $answer = [Windows.MessageBox]::Show($Window, "Remove the saved view '$name'?", "$AppName - $AppFullName", 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
        $script:Settings.SavedViews[$Ctx.Key] = @(Get-SavedViews $Ctx.Key | Where-Object { $_.Name -ne $name })
        Save-AevSettings
        Set-SectionComboItems $Ctx
        Show-Toast "Removed saved view '$name'" 'Info'
        return
    }
    $field = New-DialogField 'Name' $(if ($Ctx.Search.Text) { "$sel - $($Ctx.Search.Text)" } else { $sel }) 'e.g. London leavers with licences'
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text "Saves the current filter ($sel)$(if ($Ctx.Search.Text) { " and search '$($Ctx.Search.Text)'" }) for the $($Ctx.Title) table." 13 'TextSecondary' -Wrap))
    [void]$body.Children.Add($field.Panel)
    $script:DialogState = @{ Ctx = $Ctx; Box = $field.Box; Filter = $sel; Search = $Ctx.Search.Text }
    Show-AevDialog 'Save view' $body 'Save' {
        $st = $script:DialogState
        $name = $st.Box.Text.Trim()
        if (-not $name) { Show-Toast 'Give the view a name.' 'Warn'; return $false }
        $list = @(Get-SavedViews $st.Ctx.Key | Where-Object { $_.Name -ne $name })
        $list += [pscustomobject]@{ Name = $name; Filter = $st.Filter; Search = $st.Search }
        $script:Settings.SavedViews[$st.Ctx.Key] = $list
        Save-AevSettings
        Set-SectionComboItems $st.Ctx ($script:StarPrefix + $name)
        Show-Toast "Saved view '$name'" 'Good'
    }
    [void]$field.Box.Focus()
}
function Show-ColumnMenu {
    param($Button, $Ctx)
    $menu = [Windows.Controls.ContextMenu]::new()
    $hidden = @($script:Settings.HiddenColumns[$Ctx.Key])
    foreach ($col in $Ctx.Grid.Columns) {
        $prop = "$($col.SortMemberPath)"
        if (-not $prop) { continue }
        $mi = [Windows.Controls.MenuItem]::new()
        $mi.Header = "$($col.Header)"; $mi.IsCheckable = $true; $mi.StaysOpenOnClick = $true
        $mi.IsChecked = ($col.Visibility -eq 'Visible')
        $mi.Tag = @{ Col = $col; Ctx = $Ctx; Prop = $prop }
        $mi.Add_Click({
                $t = $this.Tag
                $t.Col.Visibility = $(if ($this.IsChecked) { 'Visible' } else { 'Collapsed' })
                $h = @($script:Settings.HiddenColumns[$t.Ctx.Key] | Where-Object { $_ -and $_ -ne $t.Prop })
                if (-not $this.IsChecked) { $h += $t.Prop }
                $script:Settings.HiddenColumns[$t.Ctx.Key] = $h
                Save-AevSettings
            })
        [void]$menu.Items.Add($mi)
    }
    [void]$menu.Items.Add([Windows.Controls.Separator]::new())
    $all = [Windows.Controls.MenuItem]::new()
    $all.Header = 'Show all columns'; $all.Tag = $Ctx
    $all.Add_Click({ $c = $this.Tag; foreach ($col in $c.Grid.Columns) { $col.Visibility = 'Visible' }; $script:Settings.HiddenColumns[$c.Key] = @(); Save-AevSettings })
    [void]$menu.Items.Add($all)
    $menu.PlacementTarget = $Button
    $menu.Placement = 'Bottom'
    $menu.IsOpen = $true
}

# ---------------------------------------------------------------------------------------------
# Pinned tiles
# ---------------------------------------------------------------------------------------------
function Show-PinnedTilesDialog {
    if (-not $script:Model) { return }
    $ov = $script:Model.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    $pinned = Get-PinnedTiles
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Choose the tiles shown on your homepage. Everything else is still on its own page.' 13 'TextSecondary' -Wrap))
    $boxes = New-Object System.Collections.Generic.List[object]
    $grid = [Windows.Controls.Primitives.UniformGrid]::new()
    $grid.Columns = 2; $grid.Margin = (New-Thickness 0 12 0 0)
    foreach ($t in @($ov.Tiles | Where-Object { $_ })) {
        $cb = [Windows.Controls.CheckBox]::new()
        $cb.Content = $t.Title; $cb.IsChecked = ($pinned -contains $t.Title); $cb.Margin = (New-Thickness 0 6 12 6); $cb.Tag = $t.Title
        $boxes.Add($cb)
        [void]$grid.Children.Add($cb)
    }
    [void]$body.Children.Add($grid)
    $reset = [Windows.Controls.Button]::new()
    $reset.Style = $Window.Resources['SubtleButton']; $reset.Content = 'Reset to default'; $reset.HorizontalAlignment = 'Left'; $reset.Margin = (New-Thickness -10 10 0 0)
    Set-Res $reset ([Windows.Controls.Control]::ForegroundProperty) 'Accent'
    $reset.Add_Click({ foreach ($b in $script:DialogState.Boxes) { $b.IsChecked = ($DefaultPinnedTiles -contains $b.Tag) } })
    [void]$body.Children.Add($reset)
    $script:DialogState = @{ Boxes = $boxes }
    Show-AevDialog 'Customise homepage tiles' $body 'Save' {
        $script:Settings.PinnedTiles = @($script:DialogState.Boxes | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
        Save-AevSettings
        Show-Model $script:Model
        Show-Toast 'Homepage updated' 'Good'
    }
}

# ---------------------------------------------------------------------------------------------
# Export (HTML / PDF / Excel)
# ---------------------------------------------------------------------------------------------
function Show-ExportMenu {
    param($Button)
    $menu = [Windows.Controls.ContextMenu]::new()
    foreach ($opt in @(@{ H = 'HTML report (.html)'; F = 'Html' }, @{ H = 'PDF report (.pdf)'; F = 'Pdf' }, @{ H = 'Excel workbook, every table (.xlsx)'; F = 'Xlsx' }, @{ H = 'Board one-pager (.pdf)'; F = 'Board' }, @{ H = 'JSON data, every table (.json)'; F = 'Json' }, @{ H = 'Markdown report, every table (.md)'; F = 'Md' })) {
        $mi = [Windows.Controls.MenuItem]::new()
        $mi.Header = $opt.H; $mi.Tag = $opt.F
        $mi.Add_Click({ try { Export-Report ([string]$this.Tag) } catch { Show-Error $_ } })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Button
    $menu.Placement = 'Bottom'
    $menu.IsOpen = $true
}
function Export-Report {
    param([ValidateSet('Html', 'Pdf', 'Xlsx', 'Board', 'Json', 'Md')][string]$Kind)
    if (-not $script:Model) { return }
    $m = $script:Model
    $ext = @{ Html = 'html'; Pdf = 'pdf'; Xlsx = 'xlsx'; Board = 'pdf'; Json = 'json'; Md = 'md' }[$Kind]
    $dlg = [Microsoft.Win32.SaveFileDialog]::new()
    $dlg.Filter = @{ Html = 'HTML report (*.html)|*.html'; Pdf = 'PDF document (*.pdf)|*.pdf'; Xlsx = 'Excel workbook (*.xlsx)|*.xlsx'; Board = 'PDF document (*.pdf)|*.pdf'; Json = 'JSON data (*.json)|*.json'; Md = 'Markdown (*.md)|*.md' }[$Kind]
    $dlg.FileName = ('AEV-{0}-{1}{3}.{2}' -f (Get-SafeFileName $m.TenantName), (Get-Date -Format 'yyyyMMdd-HHmm'), $ext, $(if ($Kind -eq 'Board') { '-board' } else { '' }))
    $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
    if (-not $dlg.ShowDialog($Window)) { return }
    $Window.Cursor = 'Wait'
    try {
        switch ($Kind) {
            'Html' { [IO.File]::WriteAllText($dlg.FileName, (Add-AevBranding (ConvertTo-AevReportHtml $m)), ([Text.UTF8Encoding]::new($false))) }
            'Xlsx' { Export-AevXlsx $m $dlg.FileName }
            'Json' { [IO.File]::WriteAllText($dlg.FileName, (ConvertTo-AevJson $m), ([Text.UTF8Encoding]::new($false))) }
            'Md' { [IO.File]::WriteAllText($dlg.FileName, (ConvertTo-AevMarkdown $m), ([Text.UTF8Encoding]::new($false))) }
            default {
                $isBoard = ($Kind -eq 'Board')
                Show-Toast $(if ($isBoard) { 'Creating board summary...' } else { 'Creating PDF...' }) 'Info'; $Window.Dispatcher.Invoke([action] {}, 'Background')
                $html = Add-AevBranding $(if ($isBoard) { ConvertTo-AevBoardHtml $m } else { ConvertTo-AevReportHtml $m })
                try { Export-AevPdf $html $dlg.FileName }
                catch {
                    # Never leave the user with nothing: save the same report as a web page and open it,
                    # so they can print it to PDF themselves.
                    $why = $_.Exception.Message
                    Write-AevLog "PDF export: $why"
                    $alt = [IO.Path]::ChangeExtension($dlg.FileName, '.html')
                    [IO.File]::WriteAllText($alt, $html, ([Text.UTF8Encoding]::new($false)))
                    try { Start-Process $alt } catch { }
                    [Windows.MessageBox]::Show($Window, "$why`n`nThe report has been saved as a web page instead and opened in your browser:`n$alt`n`nTo get a PDF, press Ctrl+P there and choose 'Save as PDF' (or 'Microsoft Print to PDF').`n`nDetails were saved to %LOCALAPPDATA%\AEV\aev.log", "$AppName - PDF export", 'OK', 'Information') | Out-Null
                    return
                }
            }
        }
        Show-Toast "Saved $([IO.Path]::GetFileName($dlg.FileName))" 'Good' 'Open' $dlg.FileName
    }
    finally { $Window.Cursor = $null }
}

# ---------------------------------------------------------------------------------------------
# Multi-tenant switcher
# ---------------------------------------------------------------------------------------------
function Show-TenantMenu {
    $menu = [Windows.Controls.ContextMenu]::new()
    $current = if ($script:Model) { "$($script:Model.TenantId)" } else { '' }
    $saved = @($script:Settings.Tenants)
    foreach ($t in $saved) {
        $mi = [Windows.Controls.MenuItem]::new()
        $mi.Header = "$($t.Name)  ($($t.Domain))"; $mi.Tag = $t
        $mi.IsChecked = ("$($t.TenantId)" -eq $current)
        $mi.Add_Click({ $t = $this.Tag; if ("$($t.TenantId)" -ne "$($script:Model.TenantId)") { Switch-Tenant "$($t.TenantId)" "$($t.ClientId)" } })
        [void]$menu.Items.Add($mi)
    }
    if ($saved.Count) { [void]$menu.Items.Add([Windows.Controls.Separator]::new()) }
    $isSaved = @($saved | Where-Object { "$($_.TenantId)" -eq $current }).Count -gt 0
    if ($script:Model -and -not $isSaved -and -not $script:DemoMode) {
        $save = [Windows.Controls.MenuItem]::new()
        $save.Header = 'Save this tenant for quick switching'
        $save.Add_Click({
                $m = $script:Model
                $script:Settings.Tenants = @($script:Settings.Tenants) + [pscustomobject]@{ Name = $m.TenantName; TenantId = $m.TenantId; Domain = $m.Domain; ClientId = "$(Get-AevSetting 'ClientId')" }
                Save-AevSettings
                Show-Toast "Saved $($m.TenantName)" 'Good'
            })
        [void]$menu.Items.Add($save)
    }
    $other = [Windows.Controls.MenuItem]::new()
    $other.Header = 'Sign in to another tenant...'
    $other.Add_Click({ Show-OtherTenantDialog })
    [void]$menu.Items.Add($other)
    if ($isSaved) {
        $forget = [Windows.Controls.MenuItem]::new()
        $forget.Header = 'Forget this tenant'
        $forget.Add_Click({
                $script:Settings.Tenants = @($script:Settings.Tenants | Where-Object { "$($_.TenantId)" -ne "$($script:Model.TenantId)" })
                Save-AevSettings
                Show-Toast 'Tenant removed from the list' 'Info'
            })
        [void]$menu.Items.Add($forget)
    }
    [void]$menu.Items.Add([Windows.Controls.Separator]::new())
    $out = [Windows.Controls.MenuItem]::new()
    $out.Header = $(if ($script:DemoMode) { 'Exit demo' } else { 'Sign out' })
    $out.Add_Click({ Invoke-SignOut })
    [void]$menu.Items.Add($out)
    $menu.PlacementTarget = $Ui.TenantChip
    $menu.Placement = 'Bottom'
    $menu.IsOpen = $true
}
function Show-OtherTenantDialog {
    $f1 = New-DialogField 'Tenant ID or domain' '' 'contoso.onmicrosoft.com'
    $f2 = New-DialogField 'App registration client ID (optional)' "$(Get-AevSetting 'ClientId')" 'Leave blank to use Microsoft Graph Command Line Tools'
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'AEV signs out of the current tenant and signs you in to this one. Use an account that has access there (for example as a guest admin or GDAP partner).' 13 'TextSecondary' -Wrap))
    [void]$body.Children.Add($f1.Panel); [void]$body.Children.Add($f2.Panel)
    $script:DialogState = @{ T = $f1.Box; C = $f2.Box }
    Show-AevDialog 'Sign in to another tenant' $body 'Sign in' {
        $t = $script:DialogState.T.Text.Trim()
        if (-not $t) { Show-Toast 'Enter a tenant ID or domain.' 'Warn'; return $false }
        $c = $script:DialogState.C.Text.Trim()
        Hide-AevDialog
        Switch-Tenant $t $c
    }
    [void]$f1.Box.Focus()
}
function Switch-Tenant {
    param([string]$TenantId, [string]$ClientId)
    $script:DemoMode = $false
    try { $Ui.DemoBanner.Visibility = 'Collapsed' } catch { }
    Stop-Collection
    $script:Timer.Stop()
    try { Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null } catch { }
    $script:SessionOverrides['TenantId'] = $TenantId
    if ($ClientId) { $script:SessionOverrides['ClientId'] = $ClientId } else { $script:SessionOverrides.Remove('ClientId') }
    $script:Model = $null; $script:Pages = @{}; $script:PageSearch = @{}; $script:SearchIndex = $null
    $script:AzureResult = $null
    foreach ($k in $PageIcons.Keys) { $script:NavItems[$k].IsEnabled = ($k -eq 'Overview'); Set-NavBadge $k 0 }
    $Ui.TenantChip.Visibility = 'Collapsed'; $Ui.BtnSignOut.Visibility = 'Collapsed'; $Ui.BtnSearch.Visibility = 'Collapsed'
    Set-Busy $false
    Select-Page 'Overview'
    Invoke-SignIn
}

# ---------------------------------------------------------------------------------------------
# Update check (GitHub releases)
# ---------------------------------------------------------------------------------------------
$script:UpdateSync = $null
function Start-UpdateCheck {
    param([switch]$Manual)
    if ($script:IsStore) { if ($Manual) { $Ui.UpdateText.Text = 'This is the Microsoft Store edition. Updates arrive through the Store automatically.' }; return }
    if ($RepoUrl -match '<|>') { if ($Manual) { $Ui.UpdateText.Text = 'Update checks are turned off in this build (no repository configured).' }; return }
    if ($RepoUrl -notmatch 'github\.com/([^/]+)/([^/]+?)/?$') { return }
    $api = "https://api.github.com/repos/$($Matches[1])/$($Matches[2])/releases/latest"
    $script:UpdateSync = [hashtable]::Synchronized(@{ Done = $false; Tag = $null; Url = $null; Error = $null; Manual = [bool]$Manual })
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
            param($s, $u, $v)
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                $r = Invoke-RestMethod -Uri $u -UserAgent "AEV/$v" -TimeoutSec 15
                $s.Tag = "$($r.tag_name)"; $s.Url = "$($r.html_url)"
            }
            catch { $s.Error = $_.Exception.Message }
            finally { $s.Done = $true }
        }).AddArgument($script:UpdateSync).AddArgument($api).AddArgument($AppVersion)
    $script:UpdatePs = $ps
    [void]$ps.BeginInvoke()
    if ($Manual) { $Ui.UpdateText.Text = 'Checking...' }
    $script:UpdateTimer.Start()
}
$script:UpdateTimer = [Windows.Threading.DispatcherTimer]::new()
$script:UpdateTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:UpdateTimer.Add_Tick({
        $s = $script:UpdateSync
        if (-not $s -or -not $s.Done) { return }
        $script:UpdateTimer.Stop()
        try { $script:UpdatePs.Dispose() } catch { }
        if ($s.Error) { if ($s.Manual) { $Ui.UpdateText.Text = "Could not check for updates: $($s.Error)" }; return }
        $latest = $null; $mine = $null
        try { $latest = [version](($s.Tag -replace '^[vV]', '') -replace '[^\d\.].*$', ''); $mine = [version]$AppVersion } catch { }
        if ($latest -and $mine -and $latest -gt $mine) {
            $Ui.UpdateText.Text = "Version $latest is available."
            Show-Toast "AEV $latest is available (you have $AppVersion)." 'Info' 'Update now' 'aev:update'
        }
        elseif ($s.Manual) { $Ui.UpdateText.Text = "You're on the latest version ($AppVersion)." }
    })

# ---------------------------------------------------------------------------------------------
# Azure (optional): Az.Accounts sign-in, then ARM REST - Resource Graph, Cost Management, Advisor
# ---------------------------------------------------------------------------------------------
$script:AzureResult = $null
$script:AzureBusy = $false
$script:AzureSync = $null



# Azure sign-in runs in a separate PowerShell process. Az.Accounts and Microsoft.Graph.Authentication
# ship conflicting versions of Azure.Identity/Azure.Core and cannot both load in one process.
$AzTokenScript = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    if (-not (Get-Module -ListAvailable -Name Az.Accounts)) {
        if (-not __INSTALL__) { throw 'AZ_MODULE_MISSING' }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Install-Module Az.Accounts -Scope CurrentUser -Force -AllowClobber
    }
    Import-Module Az.Accounts -WarningAction SilentlyContinue
    try { Update-AzConfig -LoginExperienceV2 Off -Scope Process -WarningAction SilentlyContinue | Out-Null } catch { }
    try { Update-AzConfig -EnableLoginByWam $false -Scope Process -WarningAction SilentlyContinue | Out-Null } catch { }
    try { Update-AzConfig -DisplayBreakingChangeWarning $false -Scope Process -WarningAction SilentlyContinue | Out-Null } catch { }
    $tenant = '__TENANT__'
    $interactive = __INTERACTIVE__
    function Connect-AevAzure {
        if (-not $interactive) { throw 'AZ_NEEDS_SIGNIN' }
        # Drop any saved context first: a stale one makes Connect-AzAccount and Get-AzAccessToken reuse a dead cache entry
        try { Clear-AzContext -Scope Process -Force -ErrorAction SilentlyContinue | Out-Null } catch { }
        $p = @{ WarningAction = 'SilentlyContinue'; SkipContextPopulation = $true }
        if ($tenant) { $p.Tenant = $tenant }
        try { Connect-AzAccount @p | Out-Null }
        catch {
            if ($_.Exception.Message -match 'SkipContextPopulation') { $p.Remove('SkipContextPopulation'); Connect-AzAccount @p | Out-Null } else { throw }
        }
    }
    function Get-AevArmToken { Get-AzAccessToken -ResourceUrl 'https://management.azure.com/' -WarningAction SilentlyContinue -ErrorAction Stop }
    $ctx = $null
    try { $ctx = Get-AzContext -ErrorAction SilentlyContinue } catch { }
    $t = $null
    if (-not $ctx -or -not $ctx.Account -or ($tenant -and "$($ctx.Tenant.Id)" -ne $tenant)) {
        Connect-AevAzure
        $t = Get-AevArmToken
    }
    else {
        # A saved context can point at a token cache that no longer holds the account
        # (SharedTokenCacheCredential / "No accounts were found in the cache", WAM vs browser sign-in, expired refresh token).
        try { $t = Get-AevArmToken }
        catch {
            $first = $_.Exception.Message
            if (-not $interactive) { throw 'AZ_NEEDS_SIGNIN' }
            try { Connect-AevAzure; $t = Get-AevArmToken }
            catch { throw "$($_.Exception.Message) (first attempt: $first)" }
        }
    }
    if (-not $t) { throw 'Azure did not return an access token.' }
    $tok = $t.Token
    if ($tok -is [securestring]) { $tok = [Net.NetworkCredential]::new('', $tok).Password }
    [Console]::Out.WriteLine('AEVTOKEN:' + $tok)
}
catch { [Console]::Out.WriteLine('AEVERROR:' + $_.Exception.Message) }
'@

function Get-AzChildHost {
    $cur = (Get-Process -Id $PID).Path
    if ($cur -match 'pwsh(\.exe)?$') { return $cur }
    Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
}

$script:AzTokenJob = $null
function Start-AzTokenProcess {
    param([switch]$Interactive, [switch]$Install)
    if ($script:AzTokenJob) { return }
    $tenant = if ($script:Model) { ("$($script:Model.TenantId)" -replace '[^0-9a-fA-F-]', '') } else { '' }
    $code = $AzTokenScript.Replace('__INSTALL__', $(if ($Install) { '$true' } else { '$false' })).Replace('__INTERACTIVE__', $(if ($Interactive) { '$true' } else { '$false' })).Replace('__TENANT__', $tenant)
    $psi = [Diagnostics.ProcessStartInfo]::new((Get-AzChildHost))
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($psi)
    $script:AzTokenJob = @{ Proc = $proc; Out = $proc.StandardOutput.ReadToEndAsync(); Err = $proc.StandardError.ReadToEndAsync(); Started = [datetime]::UtcNow; Interactive = [bool]$Interactive }
    $script:AzureBusy = $true
    if ($Interactive) { Show-Toast 'Sign in to Azure in the browser window that opens...' 'Info' }
    if ($script:Model -and $script:CurrentPage -eq 'Azure') { $script:Pages.Remove('Azure'); $script:Pages['Azure'] = New-AzureConnectPage ([pscustomobject]@{ Subtitle = 'Waiting for Azure sign-in...' }); Show-Page 'Azure' }
    $script:AzTokenTimer.Start()
}

$script:AzTokenTimer = [Windows.Threading.DispatcherTimer]::new()
$script:AzTokenTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:AzTokenTimer.Add_Tick({
        $j = $script:AzTokenJob
        if (-not $j) { $script:AzTokenTimer.Stop(); return }
        if (-not $j.Proc.HasExited) {
            if (([datetime]::UtcNow - $j.Started).TotalMinutes -gt 6) { try { $j.Proc.Kill() } catch { } } else { return }
        }
        $script:AzTokenTimer.Stop()
        $script:AzTokenJob = $null
        $script:AzureBusy = $false
        $out = ''; $err = ''
        try { $out = $j.Out.Result } catch { }
        try { $err = $j.Err.Result } catch { }
        $tokenLine = @($out -split "`r?`n" | Where-Object { $_ -like 'AEVTOKEN:*' }) | Select-Object -First 1
        $errLine = @($out -split "`r?`n" | Where-Object { $_ -like 'AEVERROR:*' }) | Select-Object -First 1
        if ($tokenLine) {
            $script:Settings.AzureAutoConnect = $true
            Save-AevSettings
            try { Start-AzureCollection ($tokenLine.Substring(9).Trim()) } catch { Show-Error $_ }
            return
        }
        $why = if ($errLine) { $errLine.Substring(9).Trim() } elseif ($err) { $err.Trim() } else { 'Azure sign-in did not complete.' }
        if ($script:Model) { Show-Model $script:Model }
        if (-not $j.Interactive) { return }   # silent auto-refresh: stay quiet
        if ($why -eq 'AZ_MODULE_MISSING') { $why = 'The Az.Accounts module is not installed.' }
        try { Write-AevLog "Azure sign-in failed: $why $err" } catch { }
        if ($why -match 'SharedTokenCacheCredential|No accounts were found|AZ_NEEDS_SIGNIN') { $why = "Your saved Azure sign-in has expired and a fresh sign-in did not complete. Click Connect to Azure again and finish signing in in the browser window.`n`n$why" }
        elseif ($why -match 'User canceled|cancell?ed|timed? ?out') { $why = "The Azure sign-in was cancelled or timed out. Click Connect to Azure to try again.`n`n$why" }
        Show-Error "Could not connect to Azure:`n$why"
    })

function Invoke-AzureConnect {
    if ($script:AzureBusy) { return }
    if ($script:DemoMode) { Start-AzureCollection -Token 'demo' -Demo; return }
    $install = $false
    if (-not (Get-Module -ListAvailable -Name Az.Accounts)) {
        $answer = [Windows.MessageBox]::Show($Window, "The Azure view needs the Az.Accounts PowerShell module.`n`nInstall it now for your account only? (No admin rights needed.)", "$AppName - $AppFullName", 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
        $install = $true
    }
    Start-AzTokenProcess -Interactive -Install:$install
}

function Start-AzureCollection {
    param([string]$Token, [switch]$Demo)
    if ($script:AzureSync -and -not $script:AzureSync.Done) { return }
    $token = $Token
    $script:AzureIsDemo = [bool]$Demo
    $script:AzureSync = [hashtable]::Synchronized(@{ Status = 'Azure: starting...'; Done = $false; Result = $null; Fatal = $null })
    $ps = [powershell]::Create()
    [void]$ps.AddScript($AzureCollectorScript.ToString()).AddArgument($script:AzureSync).AddArgument(@{ Token = $token; Version = $AppVersion; Demo = [bool]$Demo; RequiredTags = "$($script:Settings.RequiredTags)" })
    $script:AzurePs = $ps
    $script:AzureHandle = $ps.BeginInvoke()
    $script:AzureBusy = $true
    if ($script:Model) { Show-Model $script:Model }
    $script:AzureTimer.Start()
}

$script:AzureTimer = [Windows.Threading.DispatcherTimer]::new()
$script:AzureTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$script:AzureTimer.Add_Tick({
        $s = $script:AzureSync
        if (-not $s) { $script:AzureTimer.Stop(); return }
        if (-not $script:Busy) { $Ui.StatusText.Text = $s.Status }
        if (-not ($s.Done -or $script:AzureHandle.IsCompleted)) { return }
        $script:AzureTimer.Stop()
        $script:AzureBusy = $false
        try { $script:AzurePs.Dispose() } catch { }
        if ($script:AzureIsDemo -ne [bool]$script:DemoMode) { return }
        if ($s.Result) {
            $script:AzureResult = $s.Result
            if ($script:Model) { Merge-AzureIntoModel; Show-Model $script:Model }
            Show-Toast 'Azure data loaded' 'Good'
            $Ui.StatusText.Text = "Azure refreshed $((Get-Date).ToString('HH:mm'))"
        }
        else {
            if ($script:Model) { Show-Model $script:Model }
            Show-Error "Could not read Azure: $(if ($s.Fatal) { $s.Fatal } else { 'unknown error' })"
        }
    })

function Merge-AzureIntoModel { Merge-AevAzure $script:Model $script:AzureResult }

function New-AzureConnectPage {
    param($Page)
    $sv = [Windows.Controls.ScrollViewer]::new()
    $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Focusable = $false
    $stack = [Windows.Controls.StackPanel]::new()
    $stack.Margin = (New-Thickness 36 26 24 32)
    $pageName = if ($Page.Name) { "$($Page.Name)" } else { 'Azure' }
    [void]$stack.Children.Add((New-PageHeader $pageName $Page.Subtitle))
    $card = New-Card (New-Thickness 28 24 28 24)
    $card.Margin = (New-Thickness 0 0 12 16); $card.MaxWidth = 860; $card.HorizontalAlignment = 'Left'
    $sp = [Windows.Controls.StackPanel]::new()
    $ic = New-Glyph 0xE753 30 'Accent'
    $ic.HorizontalAlignment = 'Left'
    [void]$sp.Children.Add($ic)
    $t = New-Text $(if ($script:AzTokenJob) { 'Waiting for Azure sign-in in your browser...' } elseif ($script:AzureBusy) { 'Reading your Azure estate...' } else { 'Connect Azure to add subscriptions, cost and recommendations' }) 20 'TextPrimary' 'SemiBold' -Wrap -Display
    $t.Margin = (New-Thickness 0 12 0 6)
    [void]$sp.Children.Add($t)
    [void]$sp.Children.Add((New-Text 'AEV signs in to Azure Resource Manager separately (through the Az.Accounts module) with read access. It then shows month-to-date cost, VMs that are stopped but still billed, Arc server health, Advisor recommendations and savings, orphaned disks and IPs, and Defender for Cloud scores. Azure findings join the health checks on the Overview.' 13.5 'TextSecondary' -Wrap))
    $btn = New-ButtonWithIcon 0xE753 $(if ($script:AzureBusy) { 'Working...' } else { 'Connect Azure' }) 'AccentButton'
    $btn.Height = 38; $btn.Margin = (New-Thickness 0 18 0 0); $btn.HorizontalAlignment = 'Left'; $btn.IsEnabled = -not $script:AzureBusy
    $btn.Add_Click({ Invoke-AzureConnect })
    [void]$sp.Children.Add($btn)
    $req = New-Text 'Needs the Reader role (or better) on the subscriptions, plus Cost Management Reader for cost data.' 12 'TextTertiary' -Wrap
    $req.Margin = (New-Thickness 0 12 0 0)
    [void]$sp.Children.Add($req)
    $card.Child = $sp
    [void]$stack.Children.Add($card)
    $sv.Content = $stack
    $sv
}

# ---------------------------------------------------------------------------------------------
# Settings & about
# ---------------------------------------------------------------------------------------------
function Update-SettingsView {
    $script:LoadingSettings = $true
    $Ui.SetTheme.SelectedIndex = @{ System = 0; Light = 1; Dark = 2 }[[string]$script:Settings.Theme]
    $Ui.SetInactive.Text = "$(Get-AevSetting 'InactiveDays')"
    $Ui.SetStale.Text = "$(Get-AevSetting 'StaleDeviceDays')"
    $Ui.SetCred.Text = "$(Get-AevSetting 'CredentialExpiryDays')"
    $Ui.SetTenant.Text = "$(Get-AevSetting 'TenantId')"
    $Ui.SetClient.Text = "$(Get-AevSetting 'ClientId')"
    $Ui.SetMica.SelectedIndex = $(if ($script:Settings.UseMica) { 0 } else { 1 })
    $Ui.SetDensity.SelectedIndex = $(if ($script:Settings.Density -eq 'Compact') { 1 } else { 0 })
    $Ui.SetCurrency.Text = "$($script:Settings.Currency)"
    $Ui.SetBreakGlass.Text = "$($script:Settings.BreakGlass)"
    $script:LoadingSettings = $false
}

function Save-SettingsFromView {
    $checks = @(
        @{ Box = $Ui.SetInactive; Key = 'InactiveDays'; Min = 7; Max = 730; Label = 'Inactive account days' }
        @{ Box = $Ui.SetStale; Key = 'StaleDeviceDays'; Min = 1; Max = 365; Label = 'Stale device days' }
        @{ Box = $Ui.SetCred; Key = 'CredentialExpiryDays'; Min = 7; Max = 365; Label = 'Certificate warning days' }
    )
    foreach ($c in $checks) {
        $n = 0
        if (-not [int]::TryParse($c.Box.Text.Trim(), [ref]$n) -or $n -lt $c.Min -or $n -gt $c.Max) {
            Show-Toast "$($c.Label) must be a whole number from $($c.Min) to $($c.Max)." 'Bad'
            $c.Box.Focus() | Out-Null
            return
        }
        $script:Settings[$c.Key] = $n
        $script:SessionOverrides.Remove($c.Key)
    }
    if ($Ui.SetClient.Text.Trim() -and -not $Ui.SetTenant.Text.Trim()) { Show-Toast 'Add your tenant ID or domain too. Your own app registration needs it to sign in.' 'Warn'; return }
    $script:Settings.TenantId = $Ui.SetTenant.Text.Trim(); $script:SessionOverrides.Remove('TenantId')
    $script:Settings.ClientId = $Ui.SetClient.Text.Trim(); $script:SessionOverrides.Remove('ClientId')
    $script:Settings.Currency = $(if ($Ui.SetCurrency.Text.Trim()) { $Ui.SetCurrency.Text.Trim() } else { '$' })
    $script:Settings.BreakGlass = $Ui.SetBreakGlass.Text.Trim()
    Save-AevSettings
    Show-Toast 'Settings saved. Changes to checks and costs apply at the next refresh.' 'Good'
}

$Ui.AboutVersion.Text = "Version $AppVersion  $([char]0xB7)  PowerShell $($PSVersionTable.PSVersion)"
$termsWhen = ''
try { if ($script:Settings.TermsAcceptedAt) { $termsWhen = ([datetime]::Parse("$($script:Settings.TermsAcceptedAt)")).ToLocalTime().ToString('d MMMM yyyy') } } catch { }
$Ui.AboutTerms.Text = "AEV Terms of Use, version $TermsVersion ($TermsDate)." + $(if ($termsWhen) { " Accepted on $termsWhen by $($script:Settings.TermsAcceptedBy)." } else { '' })
$Ui.AboutScopes.Text = ($Scopes -join "`n")

# ---------------------------------------------------------------------------------------------
# Toasts & errors
# ---------------------------------------------------------------------------------------------
$script:ToastTimer = [Windows.Threading.DispatcherTimer]::new()
$script:ToastTimer.Interval = [TimeSpan]::FromSeconds(6)
$script:ToastTimer.Add_Tick({ $script:ToastTimer.Stop(); $Ui.Toast.Visibility = 'Collapsed' })

function Show-Toast {
    param([string]$Text, [string]$Kind = 'Good', [string]$ActionText, [string]$ActionTarget)
    $Ui.ToastText.Text = $Text
    $Ui.ToastIcon.Text = [string][char]$(switch ($Kind) { 'Bad' { 0xEA39 } 'Warn' { 0xE7BA } 'Info' { 0xE946 } default { 0xE73E } })
    Set-Res $Ui.ToastIcon ([Windows.Controls.TextBlock]::ForegroundProperty) $Kind
    if ($ActionText) { $Ui.ToastAction.Content = $ActionText; $Ui.ToastAction.Tag = $ActionTarget; $Ui.ToastAction.Visibility = 'Visible' }
    else { $Ui.ToastAction.Visibility = 'Collapsed' }
    $Ui.Toast.Visibility = 'Visible'
    $fade = [Windows.Media.Animation.DoubleAnimation]::new(0, 1, ([Windows.Duration]::new([TimeSpan]::FromMilliseconds(160))))
    $Ui.Toast.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
    $script:ToastTimer.Stop(); $script:ToastTimer.Start()
}

function Write-AevLog {
    param([string]$Text)
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'AEV'
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path (Join-Path $dir 'aev.log') -Value ("[{0}] v{1} {2}" -f (Get-Date -Format 's'), $AppVersion, $Text) -Encoding UTF8
    } catch { }
}
function Get-ErrorDetail {
    param($Err)
    if ($Err -isnot [System.Management.Automation.ErrorRecord] -or -not $Err.InvocationInfo) { return '' }
    "Line $($Err.InvocationInfo.ScriptLineNumber): $("$($Err.InvocationInfo.Line)".Trim())"
}
function Show-Error {
    param($Err)
    $msg = if ($Err -is [System.Management.Automation.ErrorRecord]) { $Err.Exception.Message } else { "$Err" }
    $detail = Get-ErrorDetail $Err
    $stack = if ($Err -is [System.Management.Automation.ErrorRecord]) { $Err.ScriptStackTrace } else { '' }
    Write-AevLog "$msg`r`n$detail`r`n$stack"
    $Ui.StatusText.Text = "Error: $msg"
    if ($SelfTest) { $script:SelfTestFailures.Add("Show-Error: $msg :: $detail"); return }
    $text = $msg + $(if ($detail) { "`n`n$detail" } else { '' }) + "`n`nDetails were saved to %LOCALAPPDATA%\AEV\aev.log"
    [Windows.MessageBox]::Show($Window, $text, "$AppName - $AppFullName", 'OK', 'Error') | Out-Null
}


# ---------------------------------------------------------------------------------------------
# v1.1 UI: Conditional Access What If, snapshot compare, automation dialogs, notifications
# ---------------------------------------------------------------------------------------------
function New-Combo {
    param($Items, [int]$Selected = 0, [double]$Width = 220, [switch]$Editable)
    $cb = [Windows.Controls.ComboBox]::new()
    foreach ($i in $Items) { [void]$cb.Items.Add($i) }
    if ($cb.Items.Count -gt $Selected) { $cb.SelectedIndex = $Selected }
    $cb.Width = $Width; $cb.Margin = (New-Thickness 0 4 12 0)
    if ($Editable) { $cb.IsEditable = $true; $cb.IsTextSearchEnabled = $true }
    $cb
}
function New-LabeledControl {
    param([string]$Label, $Control)
    $sp = [Windows.Controls.StackPanel]::new()
    $sp.Margin = (New-Thickness 0 0 0 8)
    [void]$sp.Children.Add((New-Text $Label 12 'TextSecondary' 'SemiBold'))
    [void]$sp.Children.Add($Control)
    $sp
}

# ---- Conditional Access What If ---------------------------------------------------------------
function Invoke-CaWhatIf {
    param($Eval, $User, [string]$App, [string]$Platform, [string]$Client)
    $rows = New-Object System.Collections.Generic.List[object]
    $grants = New-Object System.Collections.Generic.List[string]
    $blocked = $false; $depends = $false
    $clientMap = @{ 'Browser' = 'browser'; 'Mobile apps and desktop clients' = 'mobileAppsAndDesktopClients'; 'Exchange ActiveSync' = 'exchangeActiveSync'; 'Other (IMAP, POP, SMTP...)' = 'other' }
    $cl = $clientMap[$Client]
    foreach ($p in $Eval.Policies) {
        if ($p.State -eq 'disabled') { continue }
        $why = ''
        $inc = ($p.IncUsers -contains 'All') -or ($p.IncUsers -contains $User.Id) -or ($User.Guest -and ($p.IncUsers -contains 'GuestsOrExternalUsers')) -or [bool]@($p.IncGroups | Where-Object { $User.Groups -contains $_ }).Count -or [bool]@($p.IncRoles | Where-Object { $User.Roles -contains $_ }).Count
        $exc = ($p.ExcUsers -contains $User.Id) -or ($User.Guest -and ($p.ExcUsers -contains 'GuestsOrExternalUsers')) -or [bool]@($p.ExcGroups | Where-Object { $User.Groups -contains $_ }).Count -or [bool]@($p.ExcRoles | Where-Object { $User.Roles -contains $_ }).Count
        $appOk = ($p.Apps -contains 'All') -or ($App -eq 'Office 365' -and ($p.Apps -contains 'Office365')) -or ($App -eq 'Microsoft Admin Portals' -and ($p.Apps -contains 'MicrosoftAdminPortals'))
        $platOk = (-not @($p.Platforms).Count) -or ($p.Platforms -contains 'all') -or ($p.Platforms -contains $Platform.ToLower())
        if (@($p.ExcPlatforms) -contains $Platform.ToLower()) { $platOk = $false }
        $clientOk = (-not @($p.ClientApps).Count) -or ($p.ClientApps -contains 'all') -or ($p.ClientApps -contains $cl)
        $applies = 'Yes'
        if (-not $inc) { $applies = 'No'; $why = 'User not included' }
        elseif ($exc) { $applies = 'No'; $why = 'User excluded' }
        elseif (-not $appOk) { $applies = 'No'; $why = 'App not in scope' }
        elseif (-not $platOk) { $applies = 'No'; $why = 'Platform not in scope' }
        elseif (-not $clientOk) { $applies = 'No'; $why = 'Client app not in scope' }
        elseif (@($p.Locations).Count -and -not (@($p.Locations) -contains 'All')) { $applies = 'Depends'; $why = 'Depends on sign-in location'; $depends = $true }
        $grantTxt = (@($p.Grant) + @($(if ($p.Strength) { "strength: $($p.Strength)" })) | Where-Object { $_ }) -join " $($p.Operator) "
        if ($applies -eq 'Yes' -and $p.State -eq 'enabled') {
            if ($p.Grant -contains 'block') { $blocked = $true } else { foreach ($g in @($p.Grant)) { if ($g) { $grants.Add($g) } }; if ($p.Strength) { $grants.Add("authentication strength '$($p.Strength)'") } }
        }
        $rows.Add([pscustomobject]@{ Policy = $p.Name; State = $(switch ($p.State) { 'enabled' { 'On' } 'enabledForReportingButNotEnforced' { 'Report-only' } default { $p.State } }); Applies = $applies; Reason = $(if ($applies -eq 'Yes') { 'All conditions match' } else { $why }); Grant = $grantTxt; Session = $p.Session; _Order = $(switch ($applies) { 'Yes' { 0 } 'Depends' { 1 } default { 2 } }) })
    }
    $summary = if ($blocked) { 'Blocked - at least one enabled policy blocks this sign-in.' }
    elseif ($grants.Count) { "Allowed if the user satisfies: $((($grants | Select-Object -Unique) | ForEach-Object { ConvertTo-WordsUi $_ }) -join ', ')." }
    else { 'Allowed with no Conditional Access requirements. If this should be protected, that is a gap.' }
    if ($depends) { $summary += ' Some policies depend on the sign-in location, which AEV cannot evaluate.' }
    [pscustomobject]@{ Summary = $summary; Blocked = $blocked; Gap = (-not $blocked -and -not $grants.Count); Rows = @($rows | Sort-Object _Order, Policy) }
}
function ConvertTo-WordsUi { param($t) switch ("$t") { 'mfa' { 'MFA' } 'compliantDevice' { 'compliant device' } 'domainJoinedDevice' { 'hybrid-joined device' } 'approvedApplication' { 'approved app' } 'compliantApplication' { 'app protection policy' } 'passwordChange' { 'password change' } default { "$t" } } }
function New-WhatIfCard {
    param($Eval)
    $card = New-Card (New-Thickness 20 16 20 16)
    $card.Margin = (New-Thickness 0 4 12 16)
    $sp = [Windows.Controls.StackPanel]::new()
    $hdr = [Windows.Controls.StackPanel]::new(); $hdr.Orientation = 'Horizontal'
    [void]$hdr.Children.Add((New-Glyph 0xE9CE 18 'Accent'))
    $t = New-Text 'Conditional Access What If' 16 'TextPrimary' 'SemiBold'; $t.Margin = (New-Thickness 10 0 0 0)
    [void]$hdr.Children.Add($t)
    [void]$sp.Children.Add($hdr)
    $d = New-Text 'Pick a user and a sign-in scenario to see which policies apply and what the user must do. Evaluated on this PC from the policies AEV loaded.' 12.5 'TextSecondary' -Wrap
    $d.Margin = (New-Thickness 0 4 0 10)
    [void]$sp.Children.Add($d)
    $wrap = [Windows.Controls.WrapPanel]::new()
    $users = @($Eval.Users | Sort-Object Name)
    $cbUser = New-Combo @($users | ForEach-Object { "$($_.Name)  <$($_.Upn)>" }) 0 320 -Editable
    $cbApp = New-Combo @('All cloud apps', 'Office 365', 'Microsoft Admin Portals', 'Another app') 1 180
    $cbPlat = New-Combo @('Windows', 'macOS', 'iOS', 'Android', 'Linux') 0 120
    $cbClient = New-Combo @('Browser', 'Mobile apps and desktop clients', 'Exchange ActiveSync', 'Other (IMAP, POP, SMTP...)') 1 230
    [void]$wrap.Children.Add((New-LabeledControl 'User' $cbUser)); [void]$wrap.Children.Add((New-LabeledControl 'Cloud app' $cbApp))
    [void]$wrap.Children.Add((New-LabeledControl 'Device platform' $cbPlat)); [void]$wrap.Children.Add((New-LabeledControl 'Client app' $cbClient))
    $btn = New-ButtonWithIcon 0xE768 'Evaluate' 'AccentButton'
    $btn.Height = 32; $btn.Margin = (New-Thickness 0 20 0 0); $btn.VerticalAlignment = 'Top'
    [void]$wrap.Children.Add($btn)
    [void]$sp.Children.Add($wrap)
    $result = [Windows.Controls.StackPanel]::new()
    [void]$sp.Children.Add($result)
    $card.Child = $sp
    $btn.Tag = @{ Eval = $Eval; Users = $users; U = $cbUser; A = $cbApp; P = $cbPlat; C = $cbClient; Out = $result }
    $btn.Add_Click({
            try {
                $c = $this.Tag
                $idx = $c.U.SelectedIndex
                if ($idx -lt 0) { $txt = "$($c.U.Text)"; $idx = [array]::IndexOf(@($c.Users | ForEach-Object { "$($_.Name)  <$($_.Upn)>" }), $txt) }
                if ($idx -lt 0) { Show-Toast 'Pick a user from the list.' 'Warn'; return }
                $r = Invoke-CaWhatIf $c.Eval $c.Users[$idx] "$($c.A.SelectedItem)" "$($c.P.SelectedItem)" "$($c.C.SelectedItem)"
                $c.Out.Children.Clear()
                $ib = New-InfoBar $(if ($r.Blocked) { 'Bad' } elseif ($r.Gap) { 'Warn' } else { 'Good' }) 'Result' $r.Summary
                $ib.Margin = (New-Thickness 0 8 0 8)
                [void]$c.Out.Children.Add($ib)
                [void]$c.Out.Children.Add((New-SectionElement ([pscustomobject]@{ Key = 'WhatIf'; Title = 'Policy evaluation'; Description = ''; Rows = $r.Rows; Error = '' }) 'Identity'))
            }
            catch { Show-Error $_ }
        })
    $card
}

# ---- Snapshot compare ---------------------------------------------------------------------------
function Get-CompareRows {
    param($A, $B)
    foreach ($k in $MetricInfo.Keys) {
        $va = $A.Metrics.$k; $vb = $B.Metrics.$k
        if ($null -eq $va -and $null -eq $vb) { continue }
        $delta = if ($null -ne $va -and $null -ne $vb) { [math]::Round([double]$vb - [double]$va, 1) } else { $null }
        $dir = $MetricInfo[$k][1]
        $verdict = if ($null -eq $delta -or $delta -eq 0 -or $dir -eq 'none') { '' } elseif (($dir -eq 'up' -and $delta -gt 0) -or ($dir -eq 'down' -and $delta -lt 0)) { 'Better' } else { 'Worse' }
        [pscustomobject]@{ Measure = $MetricInfo[$k][0]; Before = $va; After = $vb; Change = $(if ($null -ne $delta) { '{0:+0.#;-0.#;0}' -f $delta } else { '' }); Verdict = $verdict }
    }
}
function New-CompareCard {
    param($Model)
    $hist = @($Model.History | Where-Object { $_.Date } | Sort-Object Date -Descending)
    if ($hist.Count -lt 2) { return $null }
    $card = New-Card (New-Thickness 20 16 20 16)
    $card.Margin = (New-Thickness 0 4 12 16)
    $sp = [Windows.Controls.StackPanel]::new()
    [void]$sp.Children.Add((New-Text 'Compare two snapshots' 16 'TextPrimary' 'SemiBold'))
    $d = New-Text 'Pick any two refreshes - for example last month against today - to see how every measure moved.' 12.5 'TextSecondary' -Wrap
    $d.Margin = (New-Thickness 0 4 0 10); [void]$sp.Children.Add($d)
    $labels = @($hist | ForEach-Object { $_.Date.ToLocalTime().ToString('ddd d MMM yyyy  HH:mm') })
    $olderIdx = [math]::Min($hist.Count - 1, [math]::Max(1, @($hist | Where-Object { $_.Date -gt $hist[0].Date.AddDays(-30) }).Count - 1))
    $cbA = New-Combo $labels $olderIdx 240; $cbB = New-Combo $labels 0 240
    $wrap = [Windows.Controls.WrapPanel]::new()
    [void]$wrap.Children.Add((New-LabeledControl 'Before' $cbA)); [void]$wrap.Children.Add((New-LabeledControl 'After' $cbB))
    [void]$sp.Children.Add($wrap)
    $out = [Windows.Controls.StackPanel]::new()
    [void]$sp.Children.Add($out)
    $card.Child = $sp
    $ctx = @{ H = $hist; A = $cbA; B = $cbB; Out = $out }
    $render = {
        param($c)
        $c.Out.Children.Clear()
        $ra = $c.H[[math]::Max(0, $c.A.SelectedIndex)]; $rb = $c.H[[math]::Max(0, $c.B.SelectedIndex)]
        $rows = @(Get-CompareRows $ra $rb)
        $w = @($rows | Where-Object { $_.Verdict -eq 'Worse' }).Count; $b = @($rows | Where-Object { $_.Verdict -eq 'Better' }).Count
        $ib = New-InfoBar $(if ($w -gt $b) { 'Warn' } else { 'Good' }) "$b better, $w worse" "Comparing $($ra.Date.ToLocalTime().ToString('d MMM yyyy')) with $($rb.Date.ToLocalTime().ToString('d MMM yyyy'))."
        $ib.Margin = (New-Thickness 0 4 0 8)
        [void]$c.Out.Children.Add($ib)
        [void]$c.Out.Children.Add((New-SectionElement ([pscustomobject]@{ Key = 'Compare'; Title = 'Measures'; Description = ''; Rows = $rows; Error = '' }) 'Changes'))
    }
    $ctx.Render = $render
    $cbA.Tag = $ctx; $cbB.Tag = $ctx
    $cbA.Add_SelectionChanged({ try { & $this.Tag.Render $this.Tag } catch { Write-AevLog "Compare: $($_.Exception.Message)" } })
    $cbB.Add_SelectionChanged({ try { & $this.Tag.Render $this.Tag } catch { Write-AevLog "Compare: $($_.Exception.Message)" } })
    & $render $ctx
    $card
}

# ---- Notifications ------------------------------------------------------------------------------
function Show-DesktopNotification {
    param([string]$Title, [string]$Text)
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing -ErrorAction Stop
        $ni = [System.Windows.Forms.NotifyIcon]::new()
        $ni.Icon = [System.Drawing.SystemIcons]::Information
        $ni.Visible = $true
        $ni.ShowBalloonTip(8000, $Title, $Text, [System.Windows.Forms.ToolTipIcon]::Info)
        $t = [Windows.Threading.DispatcherTimer]::new(); $t.Interval = [TimeSpan]::FromSeconds(12); $t.Tag = $ni
        $t.Add_Tick({ try { $this.Tag.Dispose() } catch { }; $this.Stop() })
        $t.Start()
    }
    catch { Write-AevLog "Notification: $($_.Exception.Message)" }
}
function Invoke-NotifyRules {
    param($Model)
    $n = @(Get-AevNotifications $Model $script:Settings.Notify)
    if (-not $n.Count) { return }
    Show-Toast ("$($n.Count) alert(s): " + ($n -join '; ')) 'Warn'
    if ($script:Settings.Notify.Desktop) { Show-DesktopNotification "AEV - $($Model.TenantName)" ($n -join "`n") }
    Write-AevLog "Notifications: $($n -join ' | ')"
    try { if (-not $Model.IsDemo) { [void](Send-AevWebhooks "AEV - $($Model.TenantName)" $n) } } catch { }
}
function Show-NotifyDialog {
    $r = $script:Settings.Notify
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'After each refresh AEV compares the result with the previous snapshot and alerts you when a rule trips.' 13 'TextSecondary' -Wrap))
    $boxes = @{}
    foreach ($def in @(@('Enabled', 'Turn notification rules on'), @('NewGlobalAdmin', 'A Global Administrator is added'), @('NewHigh', 'New high-priority findings appear'), @('WasteRise', 'Monthly licence waste rises by more than 10%'), @('NewForwarding', 'A new external mail forwarding rule appears'), @('CisDrop', 'The CIS benchmark score falls'), @('Desktop', 'Also show a Windows notification'))) {
        $cb = [Windows.Controls.CheckBox]::new(); $cb.Content = $def[1]; $cb.IsChecked = [bool]$r.($def[0]); $cb.Margin = (New-Thickness 0 8 0 0)
        [void]$body.Children.Add($cb); $boxes[$def[0]] = $cb
    }
    $f = New-DialogField 'Alert when Secure Score drops by at least (points %)' "$($r.ScoreDrop)" '3'
    [void]$body.Children.Add($f.Panel)
    $script:DialogState = @{ Boxes = $boxes; Drop = $f.Box }
    Show-AevDialog 'Notification rules' $body 'Save' {
        $n = [ordered]@{}
        foreach ($k in $script:DialogState.Boxes.Keys) { $n[$k] = [bool]$script:DialogState.Boxes[$k].IsChecked }
        $v = 0.0; if (-not [double]::TryParse($script:DialogState.Drop.Text, [ref]$v)) { $v = 3 }
        $n['ScoreDrop'] = $v
        $script:Settings.Notify = $n
        Save-AevSettings
        Hide-AevDialog
        Show-Toast 'Notification rules saved' 'Good'
    }
}

# ---- Custom checks folder -----------------------------------------------------------------------
$SampleCheck = @'
<#
    AEV custom check - sample. Every .ps1 in this folder runs after each refresh.
    It receives -Context with: Data (raw Graph results by step name), Users, Devices, Roles,
    ConditionalAccess, Licences and Settings. Return objects with Severity (High/Medium/Low/Info),
    Area, Finding and Detail. Findings appear in Health checks and on the Benchmarks page.
    Keep checks read-only: they run with your own permissions.
#>
param($Context)

# Example: accounts with a job title containing "contractor" that are not guests
$contractors = @($Context.Users | Where-Object { $_.JobTitle -match 'contractor' -and $_.Type -eq 'Member' })
if ($contractors.Count) {
    [pscustomobject]@{
        Severity = 'Low'; Area = 'Users'
        Finding  = "$($contractors.Count) contractor(s) have member accounts"
        Detail   = 'Consider guest accounts or access reviews for contractors.'
    }
}
'@
function Open-ChecksFolder {
    if (-not (Test-Path $PluginDir)) { New-Item -ItemType Directory -Path $PluginDir -Force | Out-Null }
    $sample = Join-Path $PluginDir 'Sample-Contractors.ps1.example'
    if (-not (Test-Path $sample)) { Set-Content -Path $sample -Value $SampleCheck -Encoding UTF8 }
    Start-Process explorer.exe $PluginDir
    Show-Toast 'Rename the .example file to .ps1 to switch the sample on.' 'Info'
}
function Show-TagsDialog {
    $f = New-DialogField 'Required tag names (comma separated)' "$($script:Settings.RequiredTags)" 'owner,costcentre'
    $script:DialogState = @{ T = $f.Box }
    Show-AevDialog 'Required Azure tags' $f.Panel 'Save' {
        $script:Settings.RequiredTags = $script:DialogState.T.Text.Trim()
        Save-AevSettings; Hide-AevDialog
        Show-Toast 'Saved. Refresh Azure to re-check tags.' 'Good'
    }
}

# ---- Scheduled report wizard ----------------------------------------------------------------------
function Show-ScheduleDialog {
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Creates a Windows scheduled task for your account that runs AEV in headless mode.' 13 'TextSecondary' -Wrap))
    $fTime = New-DialogField 'Time (24-hour)' '07:30' '07:30'
    $cbFreq = New-Combo @('Every day', 'Weekdays', 'Every Monday', 'First Monday of the month') 2 240
    $fmt = @{}
    $fmtPanel = [Windows.Controls.WrapPanel]::new()
    foreach ($x in @('Html', 'Pdf', 'Xlsx', 'Board')) { $cb = [Windows.Controls.CheckBox]::new(); $cb.Content = $(if ($x -eq 'Board') { 'Board one-pager (PDF)' } else { $x.ToUpper() }); $cb.IsChecked = ($x -in 'Html', 'Board'); $cb.Margin = (New-Thickness 0 6 16 0); [void]$fmtPanel.Children.Add($cb); $fmt[$x] = $cb }
    $fOut = New-DialogField 'Save reports to' (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'AEV Reports') ''
    $fMail = New-DialogField 'Email to (optional, comma separated)' '' 'it-leadership@contoso.com'
    $fFrom = New-DialogField 'Send from mailbox (needed for certificate sign-in)' '' ''
    $fCert = New-DialogField 'Certificate thumbprint (optional, for unattended app-only sign-in)' '' ''
    [void]$body.Children.Add($fTime.Panel)
    [void]$body.Children.Add((New-LabeledControl 'How often' $cbFreq))
    [void]$body.Children.Add((New-LabeledControl 'Formats' $fmtPanel))
    foreach ($x in @($fOut, $fMail, $fFrom, $fCert)) { [void]$body.Children.Add($x.Panel) }
    $note = New-Text 'Without a certificate, the task runs only while you are signed in to Windows and may ask you to sign in. For fully unattended runs, use an app registration with a certificate (see docs/PERMISSIONS.md).' 12 'TextTertiary' -Wrap
    $note.Margin = (New-Thickness 0 6 0 0); [void]$body.Children.Add($note)
    $script:DialogState = @{ Time = $fTime.Box; Freq = $cbFreq; Fmt = $fmt; Out = $fOut.Box; Mail = $fMail.Box; From = $fFrom.Box; Cert = $fCert.Box }
    Show-AevDialog 'Schedule a report' $body 'Create task' {
        $st = $script:DialogState
        $at = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($st.Time.Text.Trim(), 'HH:mm', $null, 'None', [ref]$at)) { Show-Toast 'Enter the time as HH:mm, for example 07:30.' 'Warn'; return $false }
        $formats = @($st.Fmt.Keys | Where-Object { $st.Fmt[$_].IsChecked })
        if (-not $formats.Count) { Show-Toast 'Pick at least one format.' 'Warn'; return $false }
        $a = New-Object System.Collections.Generic.List[string]
        $a.Add('-Report'); $a.Add('-Format'); $a.Add(($formats -join ','))
        $a.Add('-OutputPath'); $a.Add(('"{0}"' -f $st.Out.Text.Trim()))
        $tid = Get-AevSetting 'TenantId'; $cid = Get-AevSetting 'ClientId'
        if ($script:Model -and -not $tid) { $tid = $script:Model.TenantId }
        if ($tid) { $a.Add('-TenantId'); $a.Add($tid) }
        if ($cid) { $a.Add('-ClientId'); $a.Add($cid) }
        if ($st.Cert.Text.Trim()) { $a.Add('-CertificateThumbprint'); $a.Add($st.Cert.Text.Trim()) }
        if ($st.Mail.Text.Trim()) { $a.Add('-MailTo'); $a.Add(($st.Mail.Text.Trim() -replace '\s', '')) }
        if ($st.From.Text.Trim()) { $a.Add('-MailFrom'); $a.Add($st.From.Text.Trim()) }
        $taskDir = [IO.Path]::GetDirectoryName($SelfPath)
        if ($script:IsStore) { $exe = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\aev.exe'; $argLine = $a -join ' '; $taskDir = $env:USERPROFILE }   # the alias survives Store updates; the package folder does not
        elseif ($SelfPath -like '*.exe') { $exe = $SelfPath; $argLine = $a -join ' ' }
        else { $exe = (Get-Command powershell.exe).Source; $argLine = ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" ' -f $SelfPath) + ($a -join ' ') }
        try {
            $action = New-ScheduledTaskAction -Execute $exe -Argument $argLine -WorkingDirectory $taskDir
            $trigger = switch ($st.Freq.SelectedIndex) {
                0 { New-ScheduledTaskTrigger -Daily -At $at }
                1 { New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday, Tuesday, Wednesday, Thursday, Friday -At $at }
                3 { New-ScheduledTaskTrigger -Weekly -WeeksInterval 4 -DaysOfWeek Monday -At $at }
                default { New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At $at }
            }
            $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 1)
            $name = "AEV report - $(if ($script:Model) { $script:Model.TenantName } else { 'tenant' })"
            Register-ScheduledTask -TaskName $name -TaskPath '\AEV\' -Action $action -Trigger $trigger -Settings $settings -Description 'Azure Estate Viewer scheduled report (read-only).' -Force | Out-Null
            Hide-AevDialog
            Show-Toast "Scheduled task '$name' created" 'Good' 'Open Task Scheduler' 'taskschd.msc'
        }
        catch { Show-Error "Could not create the scheduled task:`n$($_.Exception.Message)"; return $false }
    }
}


# ---------------------------------------------------------------------------------------------
# v1.2 UI: motion helpers, one-screen dashboards, TV mode
# ---------------------------------------------------------------------------------------------
function New-Ease { $e = [Windows.Media.Animation.CubicEase]::new(); $e.EasingMode = 'EaseOut'; $e }
function Start-Anim {
    param($Target, $Property, [double]$From, [double]$To, [int]$Ms = 300, [int]$Delay = 0)
    try {
        $a = [Windows.Media.Animation.DoubleAnimation]::new($To, [Windows.Duration]::new([TimeSpan]::FromMilliseconds($Ms)))
        if (-not [double]::IsNaN($From)) { $a.From = $From }
        $a.BeginTime = [TimeSpan]::FromMilliseconds($Delay); $a.EasingFunction = (New-Ease)
        $Target.BeginAnimation($Property, $a)
    } catch { }
}
# Hover lift: the element rises a little and gains a soft shadow
function Add-HoverLift {
    param($El)
    try {
        if (-not ($El.RenderTransform -is [Windows.Media.TranslateTransform])) { $El.RenderTransform = [Windows.Media.TranslateTransform]::new() }
        $fx = [Windows.Media.Effects.DropShadowEffect]::new()
        $fx.BlurRadius = 24; $fx.ShadowDepth = 6; $fx.Direction = 270; $fx.Opacity = 0; $fx.Color = [Windows.Media.Colors]::Black
        $El.Effect = $fx
        $El.Add_MouseEnter({ Start-Anim $this.RenderTransform ([Windows.Media.TranslateTransform]::YProperty) ([double]::NaN) -3 160; Start-Anim $this.Effect ([Windows.Media.Effects.DropShadowEffect]::OpacityProperty) ([double]::NaN) .16 160 })
        $El.Add_MouseLeave({ Start-Anim $this.RenderTransform ([Windows.Media.TranslateTransform]::YProperty) ([double]::NaN) 0 200; Start-Anim $this.Effect ([Windows.Media.Effects.DropShadowEffect]::OpacityProperty) ([double]::NaN) 0 200 })
    } catch { }
}
# Number count-up: animates the first number in a string from 0 to its value
function Start-CountUp {
    param($Tb, [string]$Final, [int]$Ms = 850, [int]$Delay = 0)
    try {
        $m = [regex]::Match($Final, '-?[\d,]*\.?\d+')
        if (-not $m.Success) { $Tb.Text = $Final; return }
        $raw = $m.Value
        $num = [double]($raw -replace ',', '')
        $dec = if ($raw.Contains('.')) { $raw.Split('.')[1].Length } else { 0 }
        $st = @{ Tb = $Tb; Pre = $Final.Substring(0, $m.Index); Suf = $Final.Substring($m.Index + $m.Length); Num = $num; Dec = $dec; Comma = $raw.Contains(','); Ms = $Ms; Start = [datetime]::Now.AddMilliseconds($Delay); Final = $Final }
        $fmt = { param($s, $v) $txt = if ($s.Comma) { $v.ToString("N$($s.Dec)") } else { $v.ToString("F$($s.Dec)") }; "$($s.Pre)$txt$($s.Suf)" }
        $st.Fmt = $fmt
        $Tb.Text = & $fmt $st 0
        $t = [Windows.Threading.DispatcherTimer]::new()
        $t.Interval = [TimeSpan]::FromMilliseconds(16); $t.Tag = $st
        $t.Add_Tick({
                $s = $this.Tag
                $p = ([datetime]::Now - $s.Start).TotalMilliseconds / $s.Ms
                if ($p -lt 0) { return }
                if ($p -ge 1) { $s.Tb.Text = $s.Final; $this.Stop(); return }
                $e = 1 - [math]::Pow(1 - $p, 3)
                $s.Tb.Text = & $s.Fmt $s ($s.Num * $e)
            })
        $t.Start()
    } catch { $Tb.Text = $Final }
}
# Grow / pop-in animations, re-run every time the element is shown
function Add-GrowOnLoad {
    param($El, [string]$Mode = 'X', [int]$Delay = 0)
    try {
        $El.RenderTransformOrigin = [Windows.Point]::new($(if ($Mode -eq 'X') { 0 } else { .5 }), .5)
        $El.RenderTransform = [Windows.Media.ScaleTransform]::new(1, 1)
        $El.Resources['aevGrow'] = @{ Mode = $Mode; Delay = $Delay }
        $El.Add_Loaded({
                $c = $this.Resources['aevGrow']; $st = $this.RenderTransform
                if ($c.Mode -eq 'X') { Start-Anim $st ([Windows.Media.ScaleTransform]::ScaleXProperty) 0 1 700 $c.Delay }
                else { Start-Anim $st ([Windows.Media.ScaleTransform]::ScaleXProperty) .82 1 600 $c.Delay; Start-Anim $st ([Windows.Media.ScaleTransform]::ScaleYProperty) .82 1 600 $c.Delay; Start-Anim $this ([Windows.UIElement]::OpacityProperty) 0 1 450 $c.Delay }
            })
    } catch { }
}

# ---- dashboard data helpers ---------------------------------------------------------------------
function Get-DPage { param([string]$Name) $script:Model.Pages | Where-Object { $_.Name -eq $Name } | Select-Object -First 1 }
function Get-DTile { param([string]$Page, [string]$Title) $p = Get-DPage $Page; if ($p) { @($p.Tiles) | Where-Object { $_ -and $_.Title -eq $Title } | Select-Object -First 1 } }
function Get-DRows { param([string]$Page, [string]$Key) $p = Get-DPage $Page; if (-not $p) { return @() }; $s = @($p.Sections) | Where-Object { $_.Key -eq $Key } | Select-Object -First 1; if ($s) { @($s.Rows) } else { @() } }
function Get-DSeries { param([string]$Metric) @($script:Model.History | ForEach-Object { if ($_.Metrics -and $null -ne $_.Metrics.$Metric) { [pscustomobject]@{ Date = $_.Date; Label = $_.Date.ToString('d MMM'); Value = [double]$_.Metrics.$Metric } } }) }
function Get-DFindings { @(Get-DRows 'Overview' 'HealthChecks') }
function Get-RowProps { param($Row) @($Row.PSObject.Properties | Where-Object { $_.Name -notlike '_*' }) }

# ---- widgets --------------------------------------------------------------------------------------
$DashCell = @{ W = 300.0; H = 170.0 }
function New-DashFrame { param([int]$Cs, [int]$Rs) $g = [Windows.Controls.Grid]::new(); $g.Width = $DashCell.W * $Cs + 24 * ($Cs - 1); $g.Height = $DashCell.H * $Rs + 70 * ($Rs - 1); $g }
function New-DashWidget {
    param([string]$Title, $Content, [string]$Target, [int]$Cs = 1, [int]$Rs = 1, [string]$Accent = '')
    $card = New-Card (New-Thickness 18 14 18 14)
    $card.Margin = (New-Thickness 6 6 6 6)
    $dock = [Windows.Controls.DockPanel]::new()
    $head = [Windows.Controls.DockPanel]::new(); $head.Margin = (New-Thickness 0 0 0 8)
    [Windows.Controls.DockPanel]::SetDock($head, 'Top')
    if ($Target) { $arrow = New-Glyph 0xE76C 11 'TextTertiary'; [Windows.Controls.DockPanel]::SetDock($arrow, 'Right'); [void]$head.Children.Add($arrow) }
    if ($Accent) { $dot = [Windows.Shapes.Ellipse]::new(); $dot.Width = 8; $dot.Height = 8; $dot.Margin = (New-Thickness 0 0 8 0); $dot.VerticalAlignment = 'Center'; Set-Res $dot ([Windows.Shapes.Shape]::FillProperty) $Accent; [void]$head.Children.Add($dot) }
    $tt = New-Text $Title 13 'TextSecondary' 'SemiBold'; $tt.TextTrimming = 'CharacterEllipsis'
    [void]$head.Children.Add($tt)
    [void]$dock.Children.Add($head)
    $vb = [Windows.Controls.Viewbox]::new(); $vb.Stretch = 'Uniform'; $vb.StretchDirection = 'Both'
    $vb.Child = $Content
    [void]$dock.Children.Add($vb)
    $card.Child = $dock
    if ($Target) {
        $card.Cursor = 'Hand'; $card.Tag = $Target
        $card.ToolTip = "Open $Target"
        $card.Add_MouseLeftButtonUp({ if ($script:TvWindow) { return }; Select-Page ([string]$this.Tag) })
    }
    Add-HoverLift $card
    $card
}
function New-DashKpi {
    param([string]$Page, [string]$TileTitle, [string]$Metric, [switch]$LowerIsBetter, [string]$Label)
    $t = Get-DTile $Page $TileTitle
    $f = New-DashFrame 1 1
    $sp = [Windows.Controls.StackPanel]::new(); $sp.VerticalAlignment = 'Center'
    $state = if ($t) { $StateKeys[[string]$t.State] } else { 'Na' }; if (-not $state) { $state = 'Info' }
    $val = New-Text $(if ($t) { $t.Value } else { 'n/a' }) 46 $(if ($t -and $t.State -ne 'na') { 'TextPrimary' } else { 'TextTertiary' }) 'SemiBold' -Display
    if ($t) { $vt = $val; $vt.Tag = $t.Value; $vt.Add_Loaded({ Start-CountUp $this ([string]$this.Tag) 900 }) }
    $row = [Windows.Controls.DockPanel]::new()
    $bar = [Windows.Controls.Border]::new(); $bar.Width = 5; $bar.CornerRadius = [Windows.CornerRadius]::new(3); $bar.Margin = (New-Thickness 0 6 14 6)
    Set-Res $bar ([Windows.Controls.Border]::BackgroundProperty) $state
    [void]$row.Children.Add($bar)
    $inner = [Windows.Controls.StackPanel]::new()
    [void]$inner.Children.Add($val)
    $sub = New-Text $(if ($t) { $t.Sub } else { 'Not available for this tenant' }) 13 'TextSecondary'; $sub.TextTrimming = 'CharacterEllipsis'; $sub.MaxWidth = 250
    [void]$inner.Children.Add($sub)
    [void]$row.Children.Add($inner)
    [void]$sp.Children.Add($row)
    if ($Metric) {
        $ser = @(Get-DSeries $Metric)
        if ($ser.Count -ge 2) {
            $d = $ser[-1].Value - $ser[-2].Value
            $foot = [Windows.Controls.DockPanel]::new(); $foot.Margin = (New-Thickness 19 10 0 0)
            $good = if ($LowerIsBetter) { $d -lt 0 } else { $d -gt 0 }
            $kind = if ($d -eq 0) { 'Neutral' } elseif ($good) { 'Good' } else { 'Bad' }
            $arrowTxt = if ($d -gt 0) { "$([char]0x25B2) +" } elseif ($d -lt 0) { "$([char]0x25BC) " } else { '' }
            $chip = New-StatusPill ('{0}{1:0.#}' -f $arrowTxt, $d) $kind
            [Windows.Controls.DockPanel]::SetDock($chip, 'Left'); [void]$foot.Children.Add($chip)
            $sl = New-Sparkline @($ser | Select-Object -Last 14 | ForEach-Object { $_.Value }) 150 30 $(if ($kind -eq 'Bad') { 'Bad' } else { 'Accent' })
            $sl.HorizontalAlignment = 'Right'
            [void]$foot.Children.Add($sl)
            [void]$sp.Children.Add($foot)
        }
    }
    [void]$f.Children.Add($sp)
    $f
}
function New-DashDonut {
    param($Segments, [string]$CenterValue, [string]$CenterLabel, [int]$Cs = 2, [int]$Rs = 1)
    $f = New-DashFrame $Cs $Rs
    $segs = @($Segments | Where-Object { $_ -and [double]$_.Value -gt 0 })
    if (-not $segs.Count) { [void]$f.Children.Add((New-DashEmpty 'No data yet')); return $f }
    $dp = [Windows.Controls.DockPanel]::new(); $dp.VerticalAlignment = 'Center'; $dp.HorizontalAlignment = 'Center'
    $size = [math]::Min($f.Height, 190)
    $dn = New-Donut $segs $size 22 $CenterValue $CenterLabel
    Add-GrowOnLoad $dn 'Pop'
    [void]$dp.Children.Add($dn)
    $lg = New-Legend $segs; $lg.Margin = (New-Thickness 26 0 0 0)
    $lg.LayoutTransform = [Windows.Media.ScaleTransform]::new(1.15, 1.15)
    [void]$dp.Children.Add($lg)
    [void]$f.Children.Add($dp)
    $f
}
function New-DashBars {
    param($Items, [int]$Cs = 2, [int]$Rs = 1, [int]$Max = 5)
    $f = New-DashFrame $Cs $Rs
    $its = @($Items | Where-Object { $_ } | Select-Object -First $Max)
    if (-not $its.Count) { [void]$f.Children.Add((New-DashEmpty 'No data yet')); return $f }
    $bl = New-BarList $its
    $bl.VerticalAlignment = 'Center'
    $bl.LayoutTransform = [Windows.Media.ScaleTransform]::new(1.25, 1.25)
    [void]$f.Children.Add($bl)
    $f
}
function New-DashTable {
    param($Rows, [string[]]$Cols, [int]$Cs = 2, [int]$Rs = 1, [int]$Max = 5, [string]$Empty = 'Nothing to show - good news')
    $f = New-DashFrame $Cs $Rs
    $rows = @($Rows | Where-Object { $_ } | Select-Object -First $Max)
    if (-not $rows.Count) { [void]$f.Children.Add((New-DashEmpty $Empty 'Good')); return $f }
    if (-not $Cols) { $Cols = @(Get-RowProps $rows[0] | Select-Object -First 3 | ForEach-Object { $_.Name }) }
    $g = [Windows.Controls.Grid]::new(); $g.VerticalAlignment = 'Top'
    for ($c = 0; $c -lt $Cols.Count; $c++) { $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = [Windows.GridLength]::new($(if ($c -eq 0) { 1.6 } else { 1 }), 'Star'); [void]$g.ColumnDefinitions.Add($cd) }
    for ($r = 0; $r -le $rows.Count; $r++) { [void]$g.RowDefinitions.Add([Windows.Controls.RowDefinition]::new()) }
    for ($c = 0; $c -lt $Cols.Count; $c++) {
        $h = New-Text ($Cols[$c] -creplace '(?<=[a-z])(?=[A-Z])', ' ') 13 'TextTertiary' 'SemiBold'; $h.Margin = (New-Thickness 0 0 12 8)
        [Windows.Controls.Grid]::SetColumn($h, $c); [void]$g.Children.Add($h)
    }
    for ($r = 0; $r -lt $rows.Count; $r++) {
        for ($c = 0; $c -lt $Cols.Count; $c++) {
            $v = "$($rows[$r].($Cols[$c]))"
            $kind = if ($v -match '^(High|Fail|Failed|Critical|Out of support|Disconnected|Bad)') { 'Bad' } elseif ($v -match '^(Medium|Warning|Review|Expiring)') { 'Warn' } elseif ($v -match '^(Low|Pass|OK|Healthy|Connected)$') { 'Good' } else { '' }
            $cell = if ($kind -and $c -gt 0) { New-StatusPill $v $kind } else { $tx = New-Text $v 14 $(if ($c -eq 0) { 'TextPrimary' } else { 'TextSecondary' }); $tx.TextTrimming = 'CharacterEllipsis'; $tx }
            $cell.Margin = (New-Thickness 0 5 12 5)
            [Windows.Controls.Grid]::SetColumn($cell, $c); [Windows.Controls.Grid]::SetRow($cell, $r + 1)
            Invoke-EntranceAnimation $cell (60 * $r) 8 300
            [void]$g.Children.Add($cell)
        }
    }
    [void]$f.Children.Add($g)
    $f
}
function New-DashEmpty {
    param([string]$Text, [string]$Kind = 'Na')
    $sp = [Windows.Controls.StackPanel]::new(); $sp.HorizontalAlignment = 'Center'; $sp.VerticalAlignment = 'Center'
    $g = New-Glyph $(if ($Kind -eq 'Good') { 0xE73E } else { 0xE9CE }) 34 $(if ($Kind -eq 'Good') { 'Good' } else { 'TextTertiary' }); $g.HorizontalAlignment = 'Center'
    [void]$sp.Children.Add($g)
    $t = New-Text $Text 15 'TextTertiary'; $t.HorizontalAlignment = 'Center'; $t.Margin = (New-Thickness 0 10 0 0)
    [void]$sp.Children.Add($t)
    $sp
}
function New-DashLine {
    param($Points, [string]$Suffix = '', [int]$Cs = 2, [int]$Rs = 2, [string]$Key = 'Chart1')
    $f = New-DashFrame $Cs $Rs
    $lc = New-LineChart @($Points) ($f.Height - 10) $Key $Suffix $null $null 'Needs at least two refreshes'
    $lc.VerticalAlignment = 'Center'
    Add-GrowOnLoad $lc 'Pop'
    [void]$f.Children.Add($lc)
    $f
}
function New-DashHealth {
    $m = $script:Model
    $f = New-DashFrame 2 1
    $dp = [Windows.Controls.DockPanel]::new(); $dp.VerticalAlignment = 'Center'
    $gauge = New-Gauge ([double]$m.Health.Score) 170
    Add-GrowOnLoad $gauge 'Pop'
    [void]$dp.Children.Add($gauge)
    $sp = [Windows.Controls.StackPanel]::new(); $sp.Margin = (New-Thickness 26 0 0 0); $sp.VerticalAlignment = 'Center'
    $high = [int]$m.Health.High; $med = [int]$m.Health.Medium; $low = [int]$m.Health.Low
    $hl = if ($high) { "$high high-priority issue$(if ($high -ne 1) { 's' })" } elseif ($med) { "No high-priority issues" } else { 'Looking good' }
    [void]$sp.Children.Add((New-Text $hl 26 'TextPrimary' 'SemiBold' -Display))
    [void]$sp.Children.Add((New-Text "$($m.TenantName)  $([char]0xB7)  refreshed $($m.Collected.ToString('HH:mm'))" 13 'TextSecondary'))
    $wp = [Windows.Controls.WrapPanel]::new(); $wp.Margin = (New-Thickness 0 14 0 0)
    foreach ($x in @(@('High', $high, 'Bad'), @('Medium', $med, 'Warn'), @('Low', $low, 'Info'))) { $p = New-StatusPill "$($x[1]) $($x[0].ToLower())" $(if ($x[1]) { $x[2] } else { 'Neutral' }); $p.Margin = (New-Thickness 0 0 8 0); $p.LayoutTransform = [Windows.Media.ScaleTransform]::new(1.2, 1.2); [void]$wp.Children.Add($p) }
    [void]$sp.Children.Add($wp)
    [void]$dp.Children.Add($sp)
    [void]$f.Children.Add($dp)
    $f
}
function New-DashRag {
    $f = New-DashFrame 2 1
    $find = Get-DFindings
    $areas = @('Identity', 'Security', 'Devices', 'Apps', 'Collaboration', 'Licences', 'Users', 'Azure', 'Servers', 'Tenant')
    $ug = [Windows.Controls.Primitives.UniformGrid]::new(); $ug.Columns = 5; $ug.Rows = 2
    $i = 0
    foreach ($a in $areas) {
        $af = @($find | Where-Object { $_.Area -eq $a })
        $k = if (@($af | Where-Object { $_.Severity -eq 'High' }).Count) { 'Bad' } elseif (@($af | Where-Object { $_.Severity -eq 'Medium' }).Count) { 'Warn' } else { 'Good' }
        $b = [Windows.Controls.Border]::new(); $b.CornerRadius = [Windows.CornerRadius]::new(10); $b.Margin = (New-Thickness 4 4 4 4); $b.Padding = (New-Thickness 10 8 10 8)
        Set-Res $b ([Windows.Controls.Border]::BackgroundProperty) "${k}Soft"
        $sp = [Windows.Controls.StackPanel]::new()
        $dot = [Windows.Shapes.Ellipse]::new(); $dot.Width = 14; $dot.Height = 14; $dot.HorizontalAlignment = 'Left'
        Set-Res $dot ([Windows.Shapes.Shape]::FillProperty) $k
        [void]$sp.Children.Add($dot)
        $n = New-Text $a 14 'TextPrimary' 'SemiBold'; $n.Margin = (New-Thickness 0 6 0 0); [void]$sp.Children.Add($n)
        $c = New-Text $(if ($af.Count) { "$($af.Count) finding$(if ($af.Count -ne 1) { 's' })" } else { 'Clear' }) 12 'TextSecondary'; [void]$sp.Children.Add($c)
        $b.Child = $sp
        Add-GrowOnLoad $b 'Pop' (40 * $i); $i++
        $pg = $AreaToPage[$a]; if ($pg) { $b.Cursor = 'Hand'; $b.Tag = $pg; $b.ToolTip = "Open $pg"; $b.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; if (-not $script:TvWindow) { Select-Page ([string]$this.Tag) } }) }
        [void]$ug.Children.Add($b)
    }
    [void]$f.Children.Add($ug)
    $f
}
function New-DashPriorities {
    $rows = @(Get-DFindings | Where-Object { $_.Severity -in 'High', 'Medium' } | Sort-Object _Order | Select-Object -First 5)
    New-DashTable $rows @('Finding', 'Severity', 'Area') 2 1 5 'No high or medium findings'
}
function New-DashHeat {
    param([int]$Cs = 1, [int]$Rs = 1)
    $f = New-DashFrame $Cs $Rs
    $rows = @(Get-DRows 'Security' 'SignInHeatmap')
    if (-not $rows.Count) { [void]$f.Children.Add((New-DashEmpty 'Sign-in logs not available')); return $f }
    $days = @('Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun')
    $max = 1.0; foreach ($r in $rows) { foreach ($d in $days) { if ([double]$r.$d -gt $max) { $max = [double]$r.$d } } }
    $ug = [Windows.Controls.Primitives.UniformGrid]::new(); $ug.Columns = 24; $ug.Rows = 7
    $ug.Width = $f.Width; $ug.Height = $f.Height - 6
    foreach ($d in $days) {
        foreach ($r in $rows) {
            $v = [double]$r.$d
            $cell = [Windows.Shapes.Rectangle]::new(); $cell.RadiusX = 2; $cell.RadiusY = 2; $cell.Margin = (New-Thickness 1 1 1 1)
            Set-Res $cell ([Windows.Shapes.Shape]::FillProperty) 'Chart1'
            $cell.Opacity = .08 + .92 * [math]::Sqrt($v / $max)
            $cell.ToolTip = "$d $($r.Hour): $([int]$v) sign-ins"
            [void]$ug.Children.Add($cell)
        }
    }
    [void]$f.Children.Add($ug)
    $f
}
function ConvertTo-BarItems {
    param($Rows, [string]$LabelProp, [string]$ValueProp, [double]$Max = -1, [string]$Suffix = '', [string]$Key = 'Chart1', [switch]$Pct)
    $rs = @($Rows | Where-Object { $_ })
    if (-not $rs.Count) { return @() }
    $mx = if ($Max -gt 0) { $Max } else { [double](($rs | ForEach-Object { [double]$_.$ValueProp } | Measure-Object -Maximum).Maximum) }
    @($rs | ForEach-Object {
            $v = [double]$_.$ValueProp
            $k = if ($Pct) { if ($v -ge 90) { 'Good' } elseif ($v -ge 60) { 'Warn' } else { 'Bad' } } else { $Key }
            [pscustomobject]@{ Label = "$($_.$LabelProp)"; Value = $v; Max = $mx; Text = ('{0:N0}{1}' -f $v, $Suffix); Key = $k }
        })
}
function New-AzureNeeded {
    param([int]$Cs = 2, [int]$Rs = 1)
    $f = New-DashFrame $Cs $Rs
    $sp = [Windows.Controls.StackPanel]::new(); $sp.HorizontalAlignment = 'Center'; $sp.VerticalAlignment = 'Center'
    $g = New-Glyph 0xE753 36 'Accent'; $g.HorizontalAlignment = 'Center'; [void]$sp.Children.Add($g)
    $t = New-Text 'Connect Azure to see this' 16 'TextSecondary'; $t.HorizontalAlignment = 'Center'; $t.Margin = (New-Thickness 0 10 0 12); [void]$sp.Children.Add($t)
    $b = New-ButtonWithIcon 0xE753 'Connect Azure' 'AccentButton'; $b.HorizontalAlignment = 'Center'
    $b.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-AzureConnect })
    [void]$sp.Children.Add($b)
    [void]$f.Children.Add($sp)
    $f
}

# ---- boards -----------------------------------------------------------------------------------------
# Each widget: @(Column, Row, ColSpan, RowSpan, Title, Target, Builder, Accent)
$DashBoards = [ordered]@{
    'Executive' = @{ Glyph = 0xE80F; Sub = 'The whole estate at a glance'; Widgets = {
            @(
                @(0, 0, 2, 1, 'Estate health', 'Overview', { New-DashHealth }, 'Accent'),
                @(2, 0, 1, 1, 'Secure Score', 'Security', { New-DashKpi 'Security' 'Secure Score' 'SecureScorePct' }, 'Chart1'),
                @(3, 0, 1, 1, 'CIS benchmark', 'Benchmarks', { New-DashKpi 'Benchmarks' 'CIS score' 'CisPct' }, 'Chart7'),
                @(0, 1, 1, 1, 'MFA policy coverage', 'Identity', { New-DashKpi 'Identity' 'MFA policy coverage' 'CaMfaCoveragePct' }, 'Chart3'),
                @(1, 1, 1, 1, 'Device compliance', 'Devices', { New-DashKpi 'Devices' 'Device compliance' 'DeviceCompliancePct' }, 'Chart6'),
                @(2, 1, 1, 1, 'Licence savings', 'Licences', { New-DashKpi 'Licences' 'Potential savings' 'MonthlyWaste' -LowerIsBetter }, 'Chart2'),
                @(3, 1, 1, 1, 'Azure forecast', 'Azure', { New-DashKpi 'Azure' 'Forecast this month' }, 'Chart4'),
                @(0, 2, 2, 1, 'Status by area', '', { New-DashRag }, ''),
                @(2, 2, 2, 1, 'Top priorities', 'Overview', { New-DashPriorities }, 'Bad')
            ) } }
    'Security' = @{ Glyph = 0xEA18; Sub = 'Threats, alerts and sign-in behaviour'; Widgets = {
            $sevSegs = @(@('High', 'Bad'), @('Medium', 'Warn'), @('Low', 'Chart1'), @('Informational', 'Na') | ForEach-Object { $s = $_; [pscustomobject]@{ Label = $s[0]; Value = @(Get-DRows 'Security' 'Alerts' | Where-Object { "$($_.Severity)" -eq $s[0] }).Count; Key = $s[1] } })
            @(
                @(0, 0, 1, 1, 'Secure Score', 'Security', { New-DashKpi 'Security' 'Secure Score' 'SecureScorePct' }, 'Chart1'),
                @(1, 0, 1, 1, 'Open security alerts', 'Security', { New-DashKpi 'Security' 'Open security alerts' 'OpenAlerts' -LowerIsBetter }, 'Bad'),
                @(2, 0, 1, 1, 'Risky users', 'Security', { New-DashKpi 'Security' 'Risky users' 'RiskyUsers' -LowerIsBetter }, 'Warn'),
                @(3, 0, 1, 1, 'Legacy authentication', 'Security', { New-DashKpi 'Security' 'Legacy auth users' }, 'Chart2'),
                @(0, 1, 2, 2, 'Secure Score trend', 'Security', { New-DashLine $script:Model.Charts.SecureScore '%' 2 2 }, 'Chart1'),
                @(2, 1, 2, 1, 'Alerts by severity', 'Security', { param($d) New-DashDonut $d.S $d.C 'open' }, 'Bad', @{ S = $sevSegs; C = "$(@(Get-DRows 'Security' 'Alerts').Count)" }),
                @(2, 2, 1, 1, 'Sign-ins by country', 'Security', { New-DashBars (ConvertTo-BarItems (Get-DRows 'Security' 'SignInCountries') 'Country' 'SignIns') 1 1 4 }, 'Chart3'),
                @(3, 2, 1, 1, 'Sign-ins by hour (7 days)', 'Security', { New-DashHeat }, 'Chart1')
            ) } }
    'Identity' = @{ Glyph = 0xE8D7; Sub = 'MFA, Conditional Access and privileged access'; Widgets = {
            @(
                @(0, 0, 1, 1, 'MFA registered', 'Identity', { New-DashKpi 'Identity' 'MFA registered' 'MfaPct' }, 'Chart3'),
                @(1, 0, 1, 1, 'MFA policy coverage', 'Identity', { New-DashKpi 'Identity' 'MFA policy coverage' 'CaMfaCoveragePct' }, 'Chart1'),
                @(2, 0, 1, 1, 'Phishing-resistant MFA', 'Identity', { New-DashKpi 'Identity' 'Phishing-resistant MFA' 'PhishPct' }, 'Chart7'),
                @(3, 0, 1, 1, 'Global Admins', 'Identity', { New-DashKpi 'Identity' 'Global Admins' 'GlobalAdmins' -LowerIsBetter }, 'Warn'),
                @(0, 1, 2, 1, 'Phishing-resistant MFA by department', 'Identity', { New-DashBars (ConvertTo-BarItems (Get-DRows 'Identity' 'PhishResistant') 'Department' 'Percent' 100 '%' -Pct) 2 1 5 }, 'Chart7'),
                @(2, 1, 2, 1, 'MFA coverage gaps', 'Identity', { New-DashTable (Get-DRows 'Identity' 'CaCoverage') $null 2 1 4 'Every member is covered by an MFA policy' }, 'Bad'),
                @(0, 2, 2, 1, 'Admin account hygiene', 'Identity', { New-DashTable @(Get-DRows 'Identity' 'AdminHygiene' | Where-Object { $_.Issues }) @('Admin', 'Issues') 2 1 4 'All admin accounts look clean' }, 'Warn'),
                @(2, 2, 2, 1, 'Break-glass accounts', 'Identity', { New-DashTable (Get-DRows 'Identity' 'BreakGlass') $null 2 1 4 'No break-glass accounts identified' }, 'Chart2')
            ) } }
    'Endpoints' = @{ Glyph = 0xE770; Sub = 'Intune compliance, patching, encryption and Defender'; Widgets = {
            $osSegs = @(); $i = 0; foreach ($o in @($script:Model.Charts.DeviceOs | Sort-Object Value -Descending | Select-Object -First 5)) { $i++; $osSegs += [pscustomobject]@{ Label = $o.Label; Value = $o.Value; Key = "Chart$i" } }
            $devTotal = (@($script:Model.Charts.DeviceOs) | Measure-Object Value -Sum).Sum
            @(
                @(0, 0, 1, 1, 'Device compliance', 'Devices', { New-DashKpi 'Devices' 'Device compliance' 'DeviceCompliancePct' }, 'Chart6'),
                @(1, 0, 1, 1, 'Windows 11', 'Devices', { New-DashKpi 'Devices' 'Windows 11' }, 'Chart1'),
                @(2, 0, 1, 1, 'On latest patch', 'Devices', { New-DashKpi 'Devices' 'On latest patch' 'PatchedPct' }, 'Chart3'),
                @(3, 0, 1, 1, 'BitLocker keys escrowed', 'Devices', { New-DashKpi 'Devices' 'BitLocker keys escrowed' }, 'Chart7'),
                @(0, 1, 2, 1, 'Devices by platform', 'Devices', { param($d) New-DashDonut $d.S $d.T 'devices' }, 'Chart1', @{ S = $osSegs; T = ('{0:N0}' -f $devTotal) }),
                @(2, 1, 2, 1, 'Patch level by Windows release', 'Devices', { New-DashBars (ConvertTo-BarItems (Get-DRows 'Devices' 'UpdateCompliance') 'Release' 'Percent' 100 '% on latest' -Pct) 2 1 4 }, 'Chart3'),
                @(0, 2, 2, 1, 'Not onboarded to Defender', 'Devices', { New-DashTable (Get-DRows 'Devices' 'NotInDefender') $null 2 1 4 'Every device is onboarded' }, 'Bad'),
                @(2, 2, 2, 1, 'App install failures', 'Devices', { New-DashTable @(Get-DRows 'Devices' 'AppInstalls' | Sort-Object { - [double]$_.Failed }) $null 2 1 4 'No app install failures' }, 'Warn')
            ) } }
    'Cost' = @{ Glyph = 0xE8C7; Sub = 'Licence waste, Azure spend and commitments'; Widgets = {
            $az = [bool](Get-DPage 'Azure') -and -not (Get-DPage 'Azure').NeedsConnect
            @(
                @(0, 0, 1, 1, 'Licence savings', 'Licences', { New-DashKpi 'Licences' 'Potential savings' 'MonthlyWaste' -LowerIsBetter }, 'Chart2'),
                @(1, 0, 1, 1, 'Wasted licences', 'Licences', { New-DashKpi 'Licences' 'Licence waste' 'LicenceWaste' -LowerIsBetter }, 'Bad'),
                @(2, 0, 1, 1, 'Azure month to date', 'Azure', { New-DashKpi 'Azure' 'Month-to-date cost' }, 'Chart1'),
                @(3, 0, 1, 1, 'Azure forecast', 'Azure', { New-DashKpi 'Azure' 'Forecast this month' }, 'Chart4'),
                @(0, 1, 2, 2, 'Azure cost by month', 'Azure', { param($d) if ($d.Az) { New-DashLine @(Get-DRows 'Azure' 'AzCostMonths' | ForEach-Object { [pscustomobject]@{ Label = $_.Month; Value = [double]$_.Cost } }) '' 2 2 'Chart4' } else { New-AzureNeeded 2 2 } }, 'Chart4', @{ Az = $az }),
                @(2, 1, 2, 1, 'Licence utilisation', 'Licences', { $l = @($script:Model.Charts.Licences | Select-Object -First 5 | ForEach-Object { $p = if ([double]$_.Max -gt 0) { 100 * [double]$_.Value / [double]$_.Max } else { 0 }; [pscustomobject]@{ Label = $_.Label; Value = $_.Value; Max = $_.Max; Text = ('{0}  ({1:N0}%)' -f $_.Text, $p); Key = $(if ($p -ge 98) { 'Warn' } else { 'Chart1' }) } }); New-DashBars $l 2 1 5 }, 'Chart1'),
                @(2, 2, 1, 1, 'Copilot adoption', 'Usage & Storage', { New-DashKpi 'Usage & Storage' 'Copilot active (30d)' 'CopilotActivePct' }, 'Chart7'),
                @(3, 2, 1, 1, 'Reservations and plans', 'Azure', { New-DashKpi 'Azure' 'Reservations and plans' }, 'Chart3')
            ) } }
    'Infrastructure' = @{ Glyph = 0xE950; Sub = 'Azure and Azure Arc servers'; Widgets = {
            $srv = Get-DPage 'Servers'
            $ok = $srv -and -not $srv.NeedsConnect
            @(
                @(0, 0, 1, 1, 'Arc servers', 'Servers', { New-DashKpi 'Servers' 'Arc servers' }, 'Chart1'),
                @(1, 0, 1, 1, 'Missing critical updates', 'Servers', { New-DashKpi 'Servers' 'Missing critical updates' }, 'Bad'),
                @(2, 0, 1, 1, 'Backup coverage', 'Azure', { New-DashKpi 'Azure' 'Backup coverage' }, 'Chart3'),
                @(3, 0, 1, 1, 'Internet-exposed management', 'Azure', { New-DashKpi 'Azure' 'Internet-exposed management' }, 'Bad'),
                @(0, 1, 2, 1, 'Server connection status', 'Servers', { param($d) if ($d.Ok) { New-DashDonut @($d.Srv.Charts.Status) ('{0}' -f (@($d.Srv.Charts.Status) | Measure-Object Value -Sum).Sum) 'servers' } else { New-AzureNeeded 2 1 } }, 'Chart1', @{ Ok = [bool]($ok -and $srv.Charts); Srv = $srv }),
                @(2, 1, 2, 1, 'Servers by operating system', 'Servers', { param($d) if ($d.Ok) { New-DashBars @($d.Srv.Charts.Os) 2 1 5 } else { New-AzureNeeded 2 1 } }, 'Chart7', @{ Ok = [bool]($ok -and $srv.Charts); Srv = $srv }),
                @(0, 2, 2, 1, 'Key Vault secrets expiring', 'Azure', { New-DashTable @(Get-DRows 'Azure' 'AzKeyVaultItems' | Where-Object { $null -ne $_.DaysLeft } | Sort-Object { [double]$_.DaysLeft }) @('Name', 'Vault', 'DaysLeft') 2 1 4 'No secrets expiring soon' }, 'Warn'),
                @(2, 2, 2, 1, 'Exposed to the internet', 'Azure', { New-DashTable (Get-DRows 'Azure' 'AzExposure') @('NSG', 'Rule', 'ExposedManagement') 2 1 4 'No management ports open to the internet' }, 'Bad')
            ) } }
}
$script:DashBoard = 'Executive'
function New-DashBoardGrid {
    param([string]$Name)
    $grid = [Windows.Controls.Grid]::new()
    for ($c = 0; $c -lt 4; $c++) { $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = [Windows.GridLength]::new(1, 'Star'); [void]$grid.ColumnDefinitions.Add($cd) }
    for ($r = 0; $r -lt 3; $r++) { $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = [Windows.GridLength]::new(1, 'Star'); [void]$grid.RowDefinitions.Add($rd) }
    $def = $DashBoards[$Name]
    $widgets = @(& $def.Widgets)
    $i = 0
    foreach ($w in $widgets) {
        try { $content = if ($w.Count -gt 8) { & $w[6] $w[8] } else { & $w[6] } }
        catch { Write-AevLog "Dashboard widget '$($w[4])': $($_.Exception.Message) $(Get-ErrorDetail $_)"; $content = New-DashFrame $w[2] $w[3]; [void]$content.Children.Add((New-DashEmpty 'Could not draw this widget')) }
        $card = New-DashWidget $w[4] $content $w[5] $w[2] $w[3] $w[7]
        [Windows.Controls.Grid]::SetColumn($card, $w[0]); [Windows.Controls.Grid]::SetRow($card, $w[1])
        [Windows.Controls.Grid]::SetColumnSpan($card, $w[2]); [Windows.Controls.Grid]::SetRowSpan($card, $w[3])
        Invoke-EntranceAnimation $card (40 * $i) 14 320
        [void]$grid.Children.Add($card)
        $i++
    }
    $grid
}
function New-DashboardsPage {
    $root = [Windows.Controls.Grid]::new()
    $root.Margin = (New-Thickness 30 22 24 18)
    foreach ($h in 'Auto', 'Auto', '*') { $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = $(if ($h -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto }); [void]$root.RowDefinitions.Add($rd) }
    # header
    $head = [Windows.Controls.Grid]::new()
    foreach ($w in 'Auto', '*') { $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = $(if ($w -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto }); [void]$head.ColumnDefinitions.Add($cd) }
    $ttl = [Windows.Controls.StackPanel]::new(); $ttl.Margin = (New-Thickness 0 0 16 0)
    [void]$ttl.Children.Add((New-Text 'Dashboards' 28 'TextPrimary' 'SemiBold' -Display))
    $script:DashSub = New-Text $DashBoards[$script:DashBoard].Sub 13 'TextSecondary'
    [void]$ttl.Children.Add($script:DashSub)
    [void]$head.Children.Add($ttl)
    # actions wrap onto a second line on a narrow window instead of covering the title
    $acts = [Windows.Controls.WrapPanel]::new(); $acts.HorizontalAlignment = 'Right'; $acts.VerticalAlignment = 'Center'
    try { Add-DashHeaderExtras $acts } catch { Write-AevLog "Dashboard header: $($_.Exception.Message)" }
    $snap = New-ButtonWithIcon 0xE722 'Save as image' 'SubtleButton'; $snap.Margin = (New-Thickness 0 2 8 2); $snap.ToolTip = 'Save the current dashboard as a PNG'
    $snap.Add_Click({ Save-DashboardImage })
    [void]$acts.Children.Add($snap)
    $tv = New-ButtonWithIcon 0xE7F4 'TV mode' 'AccentButton'; $tv.Margin = (New-Thickness 0 2 0 2); $tv.ToolTip = 'Full-screen wallboard that cycles through every dashboard (F11)'
    $tv.Add_Click({ Show-TvMode })
    [void]$acts.Children.Add($tv)
    [Windows.Controls.Grid]::SetColumn($acts, 1); [void]$head.Children.Add($acts)
    [void]$root.Children.Add($head)
    # tabs (segmented control)
    $seg = [Windows.Controls.Border]::new(); $seg.CornerRadius = [Windows.CornerRadius]::new(10); $seg.Padding = (New-Thickness 4 4 4 4); $seg.Margin = (New-Thickness 0 14 0 8); $seg.HorizontalAlignment = 'Left'
    Set-Res $seg ([Windows.Controls.Border]::BackgroundProperty) 'NeutralSoft'
    $tabs = [Windows.Controls.WrapPanel]::new()
    $script:DashTabs = @{}
    foreach ($k in $DashBoards.Keys) {
        $b = New-ButtonWithIcon $DashBoards[$k].Glyph $k $(if ($k -eq $script:DashBoard) { 'AccentButton' } else { 'SubtleButton' })
        $b.Margin = (New-Thickness 0 0 4 0); $b.Height = 34; $b.Padding = (New-Thickness 14 0 14 0); $b.Tag = $k
        $b.Add_Click({ Switch-Dashboard ([string]$this.Tag) })
        $script:DashTabs[$k] = $b
        [void]$tabs.Children.Add($b)
    }
    $seg.Child = $tabs
    [Windows.Controls.Grid]::SetRow($seg, 1); [void]$root.Children.Add($seg)
    $script:DashHost = [Windows.Controls.ContentControl]::new(); $script:DashHost.Focusable = $false
    $script:DashHost.Content = New-DashBoardGrid $script:DashBoard
    [Windows.Controls.Grid]::SetRow($script:DashHost, 2); [void]$root.Children.Add($script:DashHost)
    $root
}
function Switch-Dashboard {
    param([string]$Name)
    if (-not $DashBoards.Contains($Name)) { return }
    $script:DashBoard = $Name
    foreach ($k in $script:DashTabs.Keys) { $script:DashTabs[$k].Style = $Window.Resources[$(if ($k -eq $Name) { 'AccentButton' } else { 'SubtleButton' })] }
    $script:DashSub.Text = $DashBoards[$Name].Sub
    try { $script:DashHost.Content = New-DashBoardGrid $Name } catch { Show-Error $_ }
}
function Save-DashboardImage {
    try {
        $el = $script:DashHost
        $w = [int][math]::Max(1, $el.ActualWidth); $h = [int][math]::Max(1, $el.ActualHeight)
        $dpi = 144
        $bmp = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]($w * $dpi / 96), [int]($h * $dpi / 96), $dpi, $dpi, [Windows.Media.PixelFormats]::Pbgra32)
        $bg = [Windows.Shapes.Rectangle]::new(); $bg.Width = $w; $bg.Height = $h
        $vis = [Windows.Media.DrawingVisual]::new(); $dc = $vis.RenderOpen()
        $dc.DrawRectangle($Window.Resources['WindowBg'], $null, [Windows.Rect]::new(0, 0, $w, $h))
        $dc.DrawRectangle([Windows.Media.VisualBrush]::new($el), $null, [Windows.Rect]::new(0, 0, $w, $h)); $dc.Close()
        $bmp.Render($vis)
        $dlg = [Microsoft.Win32.SaveFileDialog]::new()
        $dlg.Filter = 'PNG image (*.png)|*.png'
        $dlg.FileName = ('AEV-{0}-{1}-{2}.png' -f $script:DashBoard, (Get-SafeFileName $script:Model.TenantName), (Get-Date -Format 'yyyyMMdd-HHmm'))
        if (-not $dlg.ShowDialog($Window)) { return }
        $enc = [Windows.Media.Imaging.PngBitmapEncoder]::new(); $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $fs = [IO.File]::Create($dlg.FileName); try { $enc.Save($fs) } finally { $fs.Dispose() }
        Show-Toast 'Dashboard saved' 'Good' 'Open' $dlg.FileName
    } catch { Show-Error $_ }
}

# ---- TV mode: full-screen wallboard cycling through every dashboard --------------------------------------
$script:TvWindow = $null
function Show-TvMode {
    if (-not $script:Model) { return }
    if ($script:TvWindow) { $script:TvWindow.Activate(); return }
    try {
        Enter-TvTheme
        $tv = [Windows.Window]::new()
        $tv.WindowStyle = 'None'; $tv.ResizeMode = 'NoResize'; $tv.WindowState = 'Maximized'; $tv.Title = 'AEV wallboard'
        $tv.Resources.MergedDictionaries.Add($Window.Resources)
        $tv.SetResourceReference([Windows.Controls.Control]::BackgroundProperty, 'WindowBg')
        $tv.FontFamily = $Window.FontFamily
        $root = [Windows.Controls.Grid]::new(); $root.Margin = (New-Thickness 36 26 36 26)
        foreach ($h in 'Auto', '*', 'Auto') { $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = $(if ($h -eq '*') { [Windows.GridLength]::new(1, 'Star') } else { [Windows.GridLength]::Auto }); [void]$root.RowDefinitions.Add($rd) }
        $head = [Windows.Controls.DockPanel]::new(); $head.Margin = (New-Thickness 6 0 6 14)
        $clock = New-Text (Get-Date -Format 'HH:mm') 34 'TextPrimary' 'SemiBold' -Display
        [Windows.Controls.DockPanel]::SetDock($clock, 'Right'); [void]$head.Children.Add($clock)
        $logo = [Windows.Controls.Image]::new(); $logo.Width = 40; $logo.Height = 40; $logo.Margin = (New-Thickness 0 0 14 0)
        try { $logo.Source = $Window.Icon } catch { }
        [void]$head.Children.Add($logo)
        $tsp = [Windows.Controls.StackPanel]::new(); $tsp.VerticalAlignment = 'Center'
        $title = New-Text '' 30 'TextPrimary' 'SemiBold' -Display; [void]$tsp.Children.Add($title)
        [void]$tsp.Children.Add((New-Text "$($script:Model.TenantName)  $([char]0xB7)  refreshed $($script:Model.Collected.ToString('ddd HH:mm'))$(if ($script:Model.IsDemo) { '  ' + [char]0xB7 + '  demo data' })" 14 'TextSecondary'))
        [void]$head.Children.Add($tsp)
        [void]$root.Children.Add($head)
        $hostCc = [Windows.Controls.ContentControl]::new(); $hostCc.Focusable = $false
        [Windows.Controls.Grid]::SetRow($hostCc, 1); [void]$root.Children.Add($hostCc)
        $foot = [Windows.Controls.DockPanel]::new(); $foot.Margin = (New-Thickness 6 12 6 0)
        $hint = New-Text 'Esc to exit   ' 12.5 'TextTertiary'; [Windows.Controls.DockPanel]::SetDock($hint, 'Right'); [void]$foot.Children.Add($hint)
        $hint2 = New-Text "$([char]0x2190) $([char]0x2192) to switch   Space to pause   " 12.5 'TextTertiary'; [Windows.Controls.DockPanel]::SetDock($hint2, 'Right'); [void]$foot.Children.Add($hint2)
        $dots = [Windows.Controls.StackPanel]::new(); $dots.Orientation = 'Horizontal'
        [void]$foot.Children.Add($dots)
        $progress = [Windows.Controls.Border]::new(); $progress.Height = 3; $progress.HorizontalAlignment = 'Left'; $progress.CornerRadius = [Windows.CornerRadius]::new(2); $progress.Margin = (New-Thickness 0 10 0 0)
        Set-Res $progress ([Windows.Controls.Border]::BackgroundProperty) 'Accent'
        $fsp = [Windows.Controls.StackPanel]::new(); [void]$fsp.Children.Add($foot); [void]$fsp.Children.Add($progress)
        [Windows.Controls.Grid]::SetRow($fsp, 2); [void]$root.Children.Add($fsp)
        $tv.Content = $root
        $names = @(Get-TvBoardNames)
        $st = @{ Names = $names; Index = [math]::Max(0, [array]::IndexOf($names, $script:DashBoard)); Host = $hostCc; Title = $title; Dots = $dots; Clock = $clock; Progress = $progress; Root = $root; Started = [datetime]::Now; Seconds = 20; Paused = $false }
        $show = {
            param($s)
            $n = $s.Names[$s.Index]
            $s.Title.Text = "$n dashboard"
            $s.Host.Content = New-DashBoardGrid $n
            Invoke-EntranceAnimation $s.Host 0 18 420
            $s.Dots.Children.Clear()
            for ($i = 0; $i -lt $s.Names.Count; $i++) { $d = [Windows.Shapes.Ellipse]::new(); $d.Width = $(if ($i -eq $s.Index) { 22 } else { 8 }); $d.Height = 8; $d.Margin = (New-Thickness 0 0 6 0); Set-Res $d ([Windows.Shapes.Shape]::FillProperty) $(if ($i -eq $s.Index) { 'Accent' } else { 'NeutralSoft' }); [void]$s.Dots.Children.Add($d) }
            $s.Started = [datetime]::Now
        }
        $st.Show = $show
        & $show $st
        $timer = [Windows.Threading.DispatcherTimer]::new(); $timer.Interval = [TimeSpan]::FromMilliseconds(200); $timer.Tag = $st
        $timer.Add_Tick({
                $s = $this.Tag
                $s.Clock.Text = (Get-Date -Format 'HH:mm')
                if ($s.Paused) { return }
                $p = ([datetime]::Now - $s.Started).TotalSeconds / $s.Seconds
                $s.Progress.Width = [math]::Max(0, $s.Root.ActualWidth * [math]::Min(1, $p))
                if ($p -ge 1) { $s.Index = ($s.Index + 1) % $s.Names.Count; & $s.Show $s }
            })
        $tv.Tag = @{ State = $st; Timer = $timer }
        $tv.Add_PreviewKeyDown({
                param($snd, $e)
                $s = $this.Tag.State
                switch ($e.Key) {
                    'Escape' { $this.Close() }
                    'F11' { $this.Close() }
                    'Right' { $s.Index = ($s.Index + 1) % $s.Names.Count; & $s.Show $s }
                    'Left' { $s.Index = ($s.Index - 1 + $s.Names.Count) % $s.Names.Count; & $s.Show $s }
                    'Space' { $s.Paused = -not $s.Paused; if (-not $s.Paused) { $s.Started = [datetime]::Now } }
                }
                $e.Handled = $true
            })
        $tv.Add_Closed({ try { $this.Tag.Timer.Stop() } catch { }; $script:TvWindow = $null; Exit-TvTheme })
        $script:TvWindow = $tv
        $timer.Start()
        $tv.Show()
    } catch { $script:TvWindow = $null; Exit-TvTheme; Show-Error $_ }
}

# =============================================================================================
# v1.4: Actions (remediation tracker, risk register, tickets), Portfolio (multi-tenant), shared UI bits
# =============================================================================================
function Get-FindingKey { param($Finding) ("$($Finding.Area)|" + ("$($Finding.Finding)" -replace '\d+(\.\d+)?', 'N')) }
function Get-AllFindings { @(Get-AnyRows $script:Model 'HealthChecks') }
function Get-RiskEntry {
    # The active risk acceptance for a finding, or $null (expired acceptances don't count).
    param($Finding)
    $r = $script:Settings.Risk[(Get-FindingKey $Finding)]
    if (-not $r) { return $null }
    $until = $null
    try { if ("$($r.Until)") { $until = [datetime]::Parse("$($r.Until)") } } catch { }
    if ($until -and $until -lt (Get-Date).Date) { return $null }
    $r
}
function Update-RiskAcceptance {
    # Accepted risks stop counting against the health score and drop out of the priorities list.
    param($Model)
    $ov = $Model.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
    if (-not $ov) { return }
    $sec = @($ov.Sections) | Where-Object { $_.Key -eq 'HealthChecks' } | Select-Object -First 1
    if (-not $sec) { return }
    $order = @{ High = 0; Medium = 1; Low = 2; Info = 3 }
    foreach ($f in @($sec.Rows)) {
        if (-not $f.PSObject.Properties['_OrigSeverity']) {
            Add-Member -InputObject $f -NotePropertyName '_OrigSeverity' -NotePropertyValue "$($f.Severity)"
            Add-Member -InputObject $f -NotePropertyName '_OrigDetail' -NotePropertyValue "$($f.Detail)"
        }
        $r = Get-RiskEntry $f
        if ($r) {
            $f.Severity = 'Info'; $f._Order = 3
            $f.Detail = ("Risk accepted$(if ("$($r.Until)") { " until $($r.Until)" })$(if ("$($r.By)") { " by $($r.By)" }): $($r.Reason). " + $f._OrigDetail).Trim()
        }
        else { $f.Severity = $f._OrigSeverity; $f._Order = $order["$($f._OrigSeverity)"]; $f.Detail = $f._OrigDetail }
    }
    $sec.Rows = @($sec.Rows | Sort-Object _Order)
    $h = @($sec.Rows | Where-Object { $_.Severity -eq 'High' }).Count
    $m = @($sec.Rows | Where-Object { $_.Severity -eq 'Medium' }).Count
    $l = @($sec.Rows | Where-Object { $_.Severity -eq 'Low' }).Count
    try { $Model.Health.High = $h; $Model.Health.Medium = $m; $Model.Health.Low = $l; $Model.Health.Score = Get-AevHealthScore $h $m $l } catch { }
}

function New-MiniTable {
    # A light read-only table for cards: header row, text cells, status-style pills for known words.
    param($Rows, [string[]]$Cols, [int]$Max = 12, [hashtable]$Headers = @{}, [double[]]$Widths = @())
    $g = [Windows.Controls.Grid]::new()
    for ($ci = 0; $ci -lt $Cols.Count; $ci++) { $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = [Windows.GridLength]::new($(if ($Widths.Count -gt $ci) { $Widths[$ci] } else { 1 }), 'Star'); [void]$g.ColumnDefinitions.Add($cd) }
    $rows = @($Rows | Select-Object -First $Max)
    for ($r = 0; $r -le $rows.Count; $r++) { $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = [Windows.GridLength]::Auto; [void]$g.RowDefinitions.Add($rd) }
    for ($c = 0; $c -lt $Cols.Count; $c++) {
        $label = if ($Headers.ContainsKey($Cols[$c])) { $Headers[$Cols[$c]] } else { ($Cols[$c] -creplace '([a-z])([A-Z])', '$1 $2') }
        $h = New-Text $label 12 'TextTertiary' 'SemiBold'; $h.Margin = (New-Thickness 0 0 12 8)
        [Windows.Controls.Grid]::SetColumn($h, $c); [void]$g.Children.Add($h)
    }
    $kinds = @{ Pass = 'Good'; Gap = 'Bad'; Review = 'Warn'; High = 'Bad'; Medium = 'Warn'; Low = 'Info'; Info = 'Neutral'; Expired = 'Bad'; Expiring = 'Warn'; 'At risk' = 'Bad'; 'Needs attention' = 'Warn'; Healthy = 'Good'; Open = 'Neutral'; 'In progress' = 'Info'; Blocked = 'Bad'; Done = 'Good'; Worse = 'Bad'; Better = 'Good' }
    for ($r = 0; $r -lt $rows.Count; $r++) {
        for ($c = 0; $c -lt $Cols.Count; $c++) {
            $v = "$(Get-RowValue $rows[$r] $Cols[$c])"
            $el = if ($kinds.ContainsKey($v)) { $p = New-StatusPill $v $kinds[$v]; $p.HorizontalAlignment = 'Left'; $p } else { $t = New-Text $v 13 'TextPrimary' -Wrap; $t }
            $el.Margin = (New-Thickness 0 5 12 5); $el.VerticalAlignment = 'Top'
            [Windows.Controls.Grid]::SetColumn($el, $c); [Windows.Controls.Grid]::SetRow($el, $r + 1); [void]$g.Children.Add($el)
        }
    }
    if (-not $rows.Count) { return (New-Text 'Nothing to show here. Good news.' 13 'TextSecondary') }
    if (@($Rows).Count -gt $Max) {
        $sp = [Windows.Controls.StackPanel]::new(); [void]$sp.Children.Add($g)
        [void]$sp.Children.Add((New-Text "Showing $Max of $(@($Rows).Count)." 12 'TextTertiary'))
        return $sp
    }
    $g
}
function New-StatCard {
    param([string]$Label, [string]$Value, [string]$Sub = '', [string]$Kind = 'TextPrimary')
    $card = New-Card (New-Thickness 18 14 18 14); $card.Margin = (New-Thickness 0 0 12 12); $card.MinWidth = 170
    $sp = [Windows.Controls.StackPanel]::new()
    [void]$sp.Children.Add((New-Text $Label 12.5 'TextSecondary' 'SemiBold'))
    $v = New-Text $Value 30 $Kind 'SemiBold' -Display; $v.Margin = (New-Thickness 0 2 0 0); [void]$sp.Children.Add($v)
    if ($Sub) { [void]$sp.Children.Add((New-Text $Sub 12 'TextTertiary')) }
    $card.Child = $sp
    try { Add-HoverLift $card } catch { }
    $card
}
function New-PageShell {
    # Scrolling page with the standard header; returns @{ Root; Body }
    param([string]$Title, [string]$Subtitle)
    $sv = [Windows.Controls.ScrollViewer]::new(); $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = [Windows.Controls.StackPanel]::new(); $sp.Margin = (New-Thickness 36 26 36 32)
    [void]$sp.Children.Add((New-PageHeader $Title $Subtitle))
    $sv.Content = $sp
    @{ Root = $sv; Body = $sp }
}
function Update-CustomPage {
    # Rebuild one of the v1.4 pages in place after its data changed.
    param([string]$Name)
    try {
        $el = switch ($Name) { 'Actions' { New-ActionsPage } 'Portfolio' { New-PortfolioPage } 'Insights' { New-InsightsPage } 'Dashboards' { New-DashboardsPage } }
        if ($el) { $script:Pages[$Name] = $el; if ($script:CurrentPage -eq $Name) { Show-Page $Name } }
    } catch { Write-AevLog "Page '$Name': $($_.Exception.Message) $(Get-ErrorDetail $_)" }
}

# ---- Actions: owners, due dates, status, tickets, accepted risks --------------------------------
function Get-ActionEntry { param($Finding) $a = $script:Settings.Actions[(Get-FindingKey $Finding)]; if ($a) { $a } else { @{ Owner = ''; Due = ''; Status = 'Open'; Ticket = ''; Notes = '' } } }
function Get-FindingTicketText {
    param($Finding)
    $sev = if ($Finding.PSObject.Properties['_OrigSeverity']) { $Finding._OrigSeverity } else { $Finding.Severity }
    $detail = if ($Finding.PSObject.Properties['_OrigDetail']) { $Finding._OrigDetail } else { $Finding.Detail }
    $lines = @("[$sev] $($Finding.Finding)", '', "Area: $($Finding.Area)", "Tenant: $($script:Model.TenantName)", '')
    if ("$detail") { $lines += @('Detail:', "$detail", '') }
    if ("$($Finding._Why)") { $lines += @('Why it matters:', "$($Finding._Why)", '') }
    if ("$($Finding._How)") { $lines += @('How to fix:', "$($Finding._How)", '') }
    if ("$($Finding._Doc)") { $lines += @("Microsoft guidance: $($Finding._Doc)", '') }
    $lines += "Raised from AEV $AppVersion on $(Get-Date -Format 'd MMMM yyyy')."
    $lines -join "`r`n"
}
function New-FindingTicket {
    param($Finding)
    $body = Get-FindingTicketText $Finding
    try { [Windows.Clipboard]::SetText($body) } catch { }
    $tpl = "$($script:Settings.TicketUrl)".Trim()
    if ($tpl -match '^https://') {
        $title = "$($Finding.Finding)"; if ($title.Length -gt 150) { $title = $title.Substring(0, 150) }
        $short = if ($body.Length -gt 1500) { $body.Substring(0, 1500) } else { $body }
        $url = $tpl.Replace('{title}', [uri]::EscapeDataString($title)).Replace('{body}', [uri]::EscapeDataString($short))
        Start-Process $url
        Show-Toast 'Opened your ticket system. The full text is also on the clipboard.' 'Good'
    }
    else { Show-Toast 'Ticket text copied. Paste it into your ticket system (set a ticket link in Actions to open it automatically).' 'Good' }
}
function Show-TicketSettingsDialog {
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Paste the "new ticket" link for your system. AEV fills in {title} and {body} and opens it in your browser, so you stay signed in as yourself. Nothing is sent by AEV.' 13 'TextSecondary' -Wrap))
    $f = New-DialogField 'New ticket link' "$($script:Settings.TicketUrl)" ''
    [void]$body.Children.Add($f.Panel)
    [void]$body.Children.Add((New-Text 'Examples' 12 'TextSecondary' 'SemiBold'))
    foreach ($ex in @(
            'ServiceNow:  https://YOURINSTANCE.service-now.com/incident.do?sys_id=-1&sysparm_query=short_description={title}^description={body}',
            'Jira:  https://YOURSITE.atlassian.net/secure/CreateIssueDetails!init.jspa?pid=10000&issuetype=10001&summary={title}&description={body}',
            'Azure DevOps:  https://dev.azure.com/ORG/PROJECT/_workitems/create/Issue?[System.Title]={title}&[System.Description]={body}',
            'GitHub:  https://github.com/OWNER/REPO/issues/new?title={title}&body={body}')) {
        $t = New-Text $ex 11.5 'TextTertiary' -Wrap; $t.Margin = (New-Thickness 0 4 0 0); [void]$body.Children.Add($t)
    }
    $script:DialogState = @{ Url = $f.Box }
    Show-AevDialog 'Ticket system' $body 'Save' {
        $script:Settings.TicketUrl = $script:DialogState.Url.Text.Trim()
        Save-AevSettings; Hide-AevDialog; Show-Toast 'Ticket link saved' 'Good'
    }
}
function Show-FindingDialog {
    param($Finding)
    $a = Get-ActionEntry $Finding
    $r = $script:Settings.Risk[(Get-FindingKey $Finding)]
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text "$($Finding.Finding)" 14 'TextPrimary' 'SemiBold' -Wrap))
    $fOwner = New-DialogField 'Owner' "$($a.Owner)" ''
    $fDue = New-DialogField 'Due date (yyyy-mm-dd)' "$($a.Due)" ''
    $fTicket = New-DialogField 'Ticket reference or link' "$($a.Ticket)" ''
    $fNotes = New-DialogField 'Notes' "$($a.Notes)" ''
    $status = New-Combo @('Open', 'In progress', 'Blocked', 'Done') ([math]::Max(0, [array]::IndexOf(@('Open', 'In progress', 'Blocked', 'Done'), "$($a.Status)"))) 200
    $status.HorizontalAlignment = 'Left'
    foreach ($x in $fOwner.Panel, $fDue.Panel, (New-LabeledControl 'Status' $status), $fTicket.Panel, $fNotes.Panel) { [void]$body.Children.Add($x) }
    $sep = [Windows.Controls.Border]::new(); $sep.Height = 1; $sep.Margin = (New-Thickness 0 12 0 10); Set-Res $sep ([Windows.Controls.Border]::BackgroundProperty) 'CardBorder'
    [void]$body.Children.Add($sep)
    $cb = [Windows.Controls.CheckBox]::new(); $cb.Content = 'Accept this risk (it stops counting against the health score)'; $cb.IsChecked = [bool]$r
    [void]$body.Children.Add($cb)
    $fReason = New-DialogField 'Reason (shown in the risk register and in reports)' "$(if ($r) { $r.Reason })" ''
    $fUntil = New-DialogField 'Review date (yyyy-mm-dd). The finding comes back after this date.' "$(if ($r) { $r.Until } else { (Get-Date).AddMonths(6).ToString('yyyy-MM-dd') })" ''
    [void]$body.Children.Add($fReason.Panel); [void]$body.Children.Add($fUntil.Panel)
    $script:DialogState = @{ F = $Finding; Owner = $fOwner.Box; Due = $fDue.Box; Ticket = $fTicket.Box; Notes = $fNotes.Box; Status = $status; Accept = $cb; Reason = $fReason.Box; Until = $fUntil.Box }
    Show-AevDialog 'Manage finding' $body 'Save' {
        $s = $script:DialogState
        $key = Get-FindingKey $s.F
        foreach ($box in $s.Due, $s.Until) {
            $txt = $box.Text.Trim(); $d = [datetime]::MinValue
            if ($txt -and -not [datetime]::TryParse($txt, [ref]$d)) { Show-Toast "'$txt' is not a date. Use yyyy-mm-dd." 'Warn'; return $false }
        }
        if ($s.Accept.IsChecked -and -not $s.Reason.Text.Trim()) { Show-Toast 'Give a reason for accepting the risk.' 'Warn'; return $false }
        $script:Settings.Actions[$key] = @{ Owner = $s.Owner.Text.Trim(); Due = $s.Due.Text.Trim(); Status = "$($s.Status.SelectedItem)"; Ticket = $s.Ticket.Text.Trim(); Notes = $s.Notes.Text.Trim(); Finding = "$($s.F.Finding)"; Updated = (Get-Date).ToString('yyyy-MM-dd') }
        if ($s.Accept.IsChecked) { $script:Settings.Risk[$key] = @{ Reason = $s.Reason.Text.Trim(); Until = $s.Until.Text.Trim(); By = "$env:USERNAME"; On = (Get-Date).ToString('yyyy-MM-dd'); Finding = "$($s.F.Finding)" } }
        else { $script:Settings.Risk.Remove($key) }
        Save-AevSettings
        Hide-AevDialog
        try { Show-Model $script:Model } catch { Show-Error $_ }
        Show-Toast 'Saved' 'Good'
    }
}
function New-ActionsPage {
    $shell = New-PageShell 'Actions' 'Who is fixing what, by when - and the risks you have chosen to accept'
    $body = $shell.Body
    $all = @(Get-AllFindings)
    $today = (Get-Date).Date
    $work = @($all | Where-Object { $_.Severity -in 'High', 'Medium' })
    $accepted = @($all | Where-Object { Get-RiskEntry $_ })
    $entries = @($work | ForEach-Object { $a = Get-ActionEntry $_; [pscustomobject]@{ F = $_; A = $a; Overdue = $(try { "$($a.Due)" -and "$($a.Status)" -ne 'Done' -and ([datetime]::Parse("$($a.Due)") -lt $today) } catch { $false }) } })
    $cmds = [Windows.Controls.WrapPanel]::new(); $cmds.Margin = (New-Thickness 0 0 0 4)
    $bT = New-ButtonWithIcon 0xE8A7 'Ticket system' 'StandardButton'; $bT.Margin = (New-Thickness 0 0 8 8); $bT.Add_Click({ Show-TicketSettingsDialog }); [void]$cmds.Children.Add($bT)
    $bE = New-ButtonWithIcon 0xE896 'Export tracker (CSV)' 'StandardButton'; $bE.Margin = (New-Thickness 0 0 8 8); $bE.Add_Click({ Export-ActionTracker }); [void]$cmds.Children.Add($bE)
    [void]$body.Children.Add($cmds)
    $stats = [Windows.Controls.WrapPanel]::new()
    [void]$stats.Children.Add((New-StatCard 'To fix' "$($work.Count)" 'high and medium findings'))
    [void]$stats.Children.Add((New-StatCard 'Unassigned' "$(@($entries | Where-Object { -not "$($_.A.Owner)" }).Count)" 'no owner yet' $(if (@($entries | Where-Object { -not "$($_.A.Owner)" }).Count) { 'Warn' } else { 'Good' })))
    [void]$stats.Children.Add((New-StatCard 'In progress' "$(@($entries | Where-Object { "$($_.A.Status)" -eq 'In progress' }).Count)" 'being worked on' 'Info'))
    [void]$stats.Children.Add((New-StatCard 'Overdue' "$(@($entries | Where-Object { $_.Overdue }).Count)" 'past the due date' $(if (@($entries | Where-Object { $_.Overdue }).Count) { 'Bad' } else { 'Good' })))
    [void]$stats.Children.Add((New-StatCard 'Risks accepted' "$($accepted.Count)" 'not counted in the score'))
    [void]$body.Children.Add($stats)

    # What changed since the last refresh
    $changes = @($script:Model.Changes | Where-Object { $_ } | Select-Object -First 6)
    if ($changes.Count) {
        $cc = New-ChartCard 'What changed' "Since the previous refresh$(if ($script:Model.PreviousSnapshot) { " ($(([datetime]$script:Model.PreviousSnapshot).ToString('d MMM HH:mm')))" })" (New-MiniTable $changes @('Impact', 'Area', 'Change', 'Detail', 'Delta') 6 @{} @(0.9, 0.9, 1.4, 2.8, 0.6)) 'All changes' 'Changes'
        $cc.Margin = (New-Thickness 0 4 0 16); [void]$body.Children.Add($cc)
    }

    [void]$body.Children.Add((New-Text 'Remediation tracker' 18 'TextPrimary' 'SemiBold' -Display))
    $list = [Windows.Controls.StackPanel]::new(); $list.Margin = (New-Thickness 0 10 0 0)
    $i = 0
    foreach ($e in ($entries | Sort-Object @{ e = { -not $_.Overdue } }, @{ e = { $_.F._Order } } | Select-Object -First 60)) {
        $card = New-Card (New-Thickness 16 12 16 12); $card.Margin = (New-Thickness 0 0 0 8)
        $dp = [Windows.Controls.DockPanel]::new()
        $btns = [Windows.Controls.StackPanel]::new(); $btns.Orientation = 'Horizontal'; $btns.VerticalAlignment = 'Center'
        [Windows.Controls.DockPanel]::SetDock($btns, 'Right')
        $b1 = New-ButtonWithIcon 0xE70F 'Manage' 'StandardButton'; $b1.Tag = $e.F; $b1.ToolTip = 'Set an owner, due date and status, or accept the risk'; $b1.Add_Click({ Show-FindingDialog $this.Tag }); [void]$btns.Children.Add($b1)
        $b2 = New-ButtonWithIcon 0xE8A7 'Ticket' 'SubtleButton'; $b2.Tag = $e.F; $b2.Margin = (New-Thickness 6 0 0 0); $b2.ToolTip = 'Copy as a ticket and open your ticket system'; $b2.Add_Click({ New-FindingTicket $this.Tag }); [void]$btns.Children.Add($b2)
        [void]$dp.Children.Add($btns)
        $pill = New-StatusPill "$($e.F.Severity)" $(if ($e.F.Severity -eq 'High') { 'Bad' } else { 'Warn' }); $pill.VerticalAlignment = 'Top'; $pill.Margin = (New-Thickness 0 2 12 0); $pill.MinWidth = 62
        [void]$dp.Children.Add($pill)
        $sp = [Windows.Controls.StackPanel]::new(); $sp.Margin = (New-Thickness 0 0 12 0)
        [void]$sp.Children.Add((New-Text "$($e.F.Finding)" 14 'TextPrimary' 'SemiBold' -Wrap))
        $meta = @("$($e.F.Area)")
        $meta += $(if ("$($e.A.Owner)") { "Owner: $($e.A.Owner)" } else { 'No owner' })
        if ("$($e.A.Due)") { $meta += "Due $($e.A.Due)$(if ($e.Overdue) { ' (overdue)' })" }
        $meta += "$($e.A.Status)"
        if ("$($e.A.Ticket)") { $meta += "$($e.A.Ticket)" }
        [void]$sp.Children.Add((New-Text ($meta -join "  $([char]0xB7)  ") 12.5 $(if ($e.Overdue) { 'Bad' } else { 'TextSecondary' }) -Wrap))
        [void]$dp.Children.Add($sp)
        $card.Child = $dp
        try { Invoke-EntranceAnimation $card ([math]::Min(400, 25 * $i)) 10 240 } catch { }
        [void]$list.Children.Add($card); $i++
    }
    if (-not $entries.Count) { [void]$list.Children.Add((New-InfoBar 'Good' 'Nothing to fix' 'There are no high or medium findings right now.')) }
    [void]$body.Children.Add($list)

    [void]$body.Children.Add((New-Text 'Risk register' 18 'TextPrimary' 'SemiBold' -Display))
    $reg = @($accepted | ForEach-Object { $r = Get-RiskEntry $_; [pscustomobject]@{ Finding = "$($_.Finding)"; Area = "$($_.Area)"; WasSeverity = "$($_._OrigSeverity)"; Reason = "$($r.Reason)"; AcceptedBy = "$($r.By)"; On = "$($r.On)"; ReviewBy = "$($r.Until)"; _F = $_ } })
    $rc = New-Card (New-Thickness 18 14 18 14); $rc.Margin = (New-Thickness 0 10 0 0)
    if ($reg.Count) {
        $rsp = [Windows.Controls.StackPanel]::new()
        [void]$rsp.Children.Add((New-MiniTable $reg @('WasSeverity', 'Finding', 'Reason', 'AcceptedBy', 'ReviewBy') 40 @{ WasSeverity = 'Severity'; AcceptedBy = 'Accepted by'; ReviewBy = 'Review by' } @(0.8, 2.4, 2, 1, 0.9)))
        [void]$rsp.Children.Add((New-Text 'To withdraw an acceptance, find it in Overview > Health checks (it shows as Info), or let its review date pass.' 12 'TextTertiary' -Wrap))
        $rw = [Windows.Controls.WrapPanel]::new(); $rw.Margin = (New-Thickness 0 8 0 0)
        foreach ($x in $reg) { $b = New-ButtonWithIcon 0xE7A7 "Withdraw: $(if ($x.Finding.Length -gt 46) { $x.Finding.Substring(0, 46) + '...' } else { $x.Finding })" 'SubtleButton'; $b.Tag = $x._F; $b.Margin = (New-Thickness 0 0 8 6); $b.Add_Click({ $script:Settings.Risk.Remove((Get-FindingKey $this.Tag)); Save-AevSettings; try { Show-Model $script:Model } catch { }; Show-Toast 'Risk acceptance withdrawn' 'Info' }); [void]$rw.Children.Add($b) }
        [void]$rsp.Children.Add($rw)
        $rc.Child = $rsp
    }
    else { $rc.Child = (New-Text 'No risks have been accepted. Use Manage on a finding to accept a risk with a reason and a review date.' 13 'TextSecondary' -Wrap) }
    [void]$body.Children.Add($rc)
    $shell.Root
}
function Export-ActionTracker {
    try {
        $dlg = [Microsoft.Win32.SaveFileDialog]::new(); $dlg.Filter = 'CSV (*.csv)|*.csv'
        $dlg.FileName = ('AEV-actions-{0}-{1}.csv' -f (Get-SafeFileName $script:Model.TenantName), (Get-Date -Format 'yyyyMMdd'))
        if (-not $dlg.ShowDialog($Window)) { return }
        @(Get-AllFindings | ForEach-Object { $a = Get-ActionEntry $_; $r = Get-RiskEntry $_
                [pscustomobject]@{ Severity = "$(if ($_.PSObject.Properties['_OrigSeverity']) { $_._OrigSeverity } else { $_.Severity })"; Area = $_.Area; Finding = $_.Finding; Owner = $a.Owner; Due = $a.Due; Status = $a.Status; Ticket = $a.Ticket; Notes = $a.Notes; RiskAccepted = [bool]$r; RiskReason = $(if ($r) { $r.Reason }); RiskReviewBy = $(if ($r) { $r.Until }) } }) |
            Export-Csv -Path $dlg.FileName -NoTypeInformation -Encoding UTF8
        Show-Toast 'Tracker exported' 'Good' 'Open' $dlg.FileName
    } catch { Show-Error $_ }
}

# ---- Portfolio: every tenant you have looked at, side by side -------------------------------------
function Get-PortfolioTenants {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $script:Model) { return @() }
    $curSeries = @(Get-DSeriesRaw 'HealthScore' | ForEach-Object { $_.Value })
    $curMetrics = $null
    try { $curMetrics = @($script:Model.History)[-1].Metrics } catch { }
    # the open tenant shows what is on screen now (Azure findings and accepted risks included), not the last saved snapshot
    $live = {
        param($m)
        $o = [ordered]@{}
        if ($m) { foreach ($p in $m.PSObject.Properties) { $o[$p.Name] = $p.Value } }
        try { $hl = $script:Model.Health; if ($null -ne $hl.Score) { $o['HealthScore'] = $hl.Score; $o['HighFindings'] = $hl.High; $o['MediumFindings'] = $hl.Medium; $o['PriorityFindings'] = [int]$hl.High + [int]$hl.Medium } } catch { }
        [pscustomobject]$o
    }
    $curMetrics = & $live $curMetrics
    if ($script:Model.IsDemo) {
        $out.Add([pscustomobject]@{ Name = $script:Model.TenantName; TenantId = $script:Model.TenantId; Taken = $script:Model.Collected; Metrics = $curMetrics; Sets = $null; Series = $curSeries; Current = $true })
        $i = 0
        foreach ($d in @(@('Harbourline Asia Pacific', 9, 5), @('Harbourline Europe', -6, -4), @('Northgate Chambers (acquired)', -19, -11), @('Harbourline Ventures', 4, 2))) {
            $mm = [ordered]@{}
            if ($curMetrics) { foreach ($p in $curMetrics.PSObject.Properties) {
                    $v = $p.Value
                    if ($null -ne $v -and $MetricInfo.Contains($p.Name)) {
                        $dir = $MetricInfo[$p.Name][1]
                        if ($p.Name -like '*Pct' -or $p.Name -eq 'HealthScore') { $v = [math]::Max(5, [math]::Min(100, [math]::Round([double]$v + $d[1] * $(if ($p.Name -eq 'HealthScore') { 1 } else { 0.6 }), 1))) }
                        elseif ($dir -eq 'down') { $v = [math]::Max(0, [math]::Round([double]$v * (1 - $d[1] / 40.0))) }
                        else { $v = [math]::Round([double]$v * (0.35 + 0.2 * $i)) }
                    }
                    $mm[$p.Name] = $v
                } }
            $out.Add([pscustomobject]@{ Name = $d[0]; TenantId = "demo-$i"; Taken = (Get-Date).AddHours( - (3 + 9 * $i)); Metrics = [pscustomobject]$mm; Sets = $null; Series = @($curSeries | ForEach-Object { [math]::Max(5, [math]::Min(100, $_ + $d[1] + $d[2] * 0.2)) }); Current = $false })
            $i++
        }
        return $out.ToArray()
    }
    if (-not (Test-Path $HistoryDir)) { return @() }
    foreach ($dir in (Get-ChildItem -Path $HistoryDir -Directory -ErrorAction SilentlyContinue)) {
        try {
            $files = @(Get-ChildItem -Path $dir.FullName -Filter '*.json' | Sort-Object Name | Select-Object -Last 30)
            if (-not $files.Count) { continue }
            $snaps = @($files | ForEach-Object { try { Get-Content -Path $_.FullName -Raw | ConvertFrom-Json } catch { } } | Where-Object { $_ -and $_.Metrics })
            if (-not $snaps.Count) { continue }
            $last = $snaps[-1]
            $name = $dir.Name
            $nf = Join-Path $dir.FullName 'tenant.txt'
            if (Test-Path $nf) { $name = "$(Get-Content -Path $nf -TotalCount 1)".Trim() }
            else { $t = @($script:Settings.Tenants | Where-Object { "$($_.TenantId)" -eq $dir.Name })[0]; if ($t) { $name = "$($t.Name)" } }
            $out.Add([pscustomobject]@{ Name = $name; TenantId = $dir.Name; Taken = $(try { [datetime]::Parse("$($last.Taken)") } catch { $files[-1].LastWriteTime }); Metrics = $(if ($dir.Name -eq "$($script:Model.TenantId)") { & $live $last.Metrics } else { $last.Metrics }); Sets = $last.Sets
                    Series = @($snaps | ForEach-Object { if ($null -ne $_.Metrics.HealthScore) { [double]$_.Metrics.HealthScore } }); Current = ($dir.Name -eq "$($script:Model.TenantId)") })
        } catch { }
    }
    @($out | Sort-Object @{ e = { -not $_.Current } }, Name)
}
function Save-TenantName {
    try {
        if (-not $script:Model -or $script:Model.IsDemo -or -not "$($script:Model.TenantId)") { return }
        $dir = Join-Path $HistoryDir "$($script:Model.TenantId)"
        if (Test-Path $dir) { Set-Content -Path (Join-Path $dir 'tenant.txt') -Value "$($script:Model.TenantName)" -Encoding UTF8 }
    } catch { }
}
function Format-MetricValue { param($Value, [string]$Key) if ($null -eq $Value -or "$Value" -eq '') { return '-' }; if ($Key -like '*Pct') { return "$Value%" }; if ($Key -eq 'MonthlyWaste') { return ('{0}{1:N0}' -f $script:Model.Currency, [double]$Value) }; "$Value" }
function Update-PortfolioCompare {
    try {
        $ts = @($script:PortfolioTenants); $a = $ts[$script:PfA.SelectedIndex]; $b = $ts[$script:PfB.SelectedIndex]
        if (-not $a -or -not $b) { return }
        $rows = foreach ($k in $MetricInfo.Keys) {
            $va = Get-RowValue $a.Metrics $k; $vb = Get-RowValue $b.Metrics $k
            if ($null -eq $va -and $null -eq $vb) { continue }
            $verdict = ''
            if ($null -ne $va -and $null -ne $vb -and $MetricInfo[$k][1] -ne 'none' -and [double]$va -ne [double]$vb) {
                $aBetter = if ($MetricInfo[$k][1] -eq 'up') { [double]$va -gt [double]$vb } else { [double]$va -lt [double]$vb }
                $verdict = if ($aBetter) { 'Better' } else { 'Worse' }
            }
            [pscustomobject]@{ Measure = $MetricInfo[$k][0]; A = (Format-MetricValue $va $k); B = (Format-MetricValue $vb $k); Verdict = $verdict }
        }
        $script:PfCompareHost.Content = New-MiniTable @($rows) @('Measure', 'A', 'B', 'Verdict') 40 @{ A = $a.Name; B = $b.Name; Verdict = "$($a.Name) is" } @(1.6, 1.2, 1.2, 1)
    } catch { Write-AevLog "Portfolio compare: $($_.Exception.Message)" }
}
function Update-PortfolioDrift {
    try {
        $ts = @($script:PortfolioTenants); $base = $ts[$script:PfBase.SelectedIndex]
        if (-not $base) { return }
        $sp = [Windows.Controls.StackPanel]::new()
        foreach ($t in ($ts | Where-Object { $_.TenantId -ne $base.TenantId })) {
            $rows = New-Object System.Collections.Generic.List[object]
            foreach ($k in $MetricInfo.Keys) {
                $dirn = $MetricInfo[$k][1]; if ($dirn -eq 'none') { continue }
                $vb = Get-RowValue $base.Metrics $k; $vt = Get-RowValue $t.Metrics $k
                if ($null -eq $vb -or $null -eq $vt) { continue }
                $gap = if ($dirn -eq 'up') { [double]$vb - [double]$vt } else { [double]$vt - [double]$vb }
                $tol = if ($k -like '*Pct' -or $k -eq 'HealthScore') { 5 } else { [math]::Max(1, [math]::Abs([double]$vb) * 0.2) }
                if ($gap -gt $tol) { $rows.Add([pscustomobject]@{ Drift = $MetricInfo[$k][0]; Baseline = (Format-MetricValue $vb $k); ThisTenant = (Format-MetricValue $vt $k); _Gap = $gap }) }
            }
            foreach ($setName in 'CaPolicies') {
                $bs = @(Get-RowValue $base.Sets $setName); $tsn = @(Get-RowValue $t.Sets $setName)
                foreach ($missing in @($bs | Where-Object { $_ -and ($tsn -notcontains $_) } | Select-Object -First 6)) { $rows.Add([pscustomobject]@{ Drift = 'Conditional Access policy missing'; Baseline = "$missing"; ThisTenant = 'Not found'; _Gap = 50 }) }
            }
            [void]$sp.Children.Add((New-Text "$($t.Name)" 14 'TextPrimary' 'SemiBold'))
            $tbl = if ($rows.Count) { New-MiniTable @($rows | Sort-Object _Gap -Descending) @('Drift', 'Baseline', 'ThisTenant') 10 @{ ThisTenant = 'This tenant' } } else { New-Text 'In line with the baseline.' 13 'Good' }
            $tbl.Margin = (New-Thickness 0 6 0 16); [void]$sp.Children.Add($tbl)
        }
        if ($ts.Count -lt 2) { [void]$sp.Children.Add((New-Text 'Sign in to a second tenant to compare against a baseline.' 13 'TextSecondary')) }
        $script:PfDriftHost.Content = $sp
    } catch { Write-AevLog "Portfolio drift: $($_.Exception.Message)" }
}
function New-PortfolioPage {
    $shell = New-PageShell 'Portfolio' 'Every tenant you manage on one screen, from the last time AEV looked at each'
    $body = $shell.Body
    $ts = @(Get-PortfolioTenants); $script:PortfolioTenants = $ts
    if ($script:Model.IsDemo) { [void]$body.Children.Add((New-InfoBar 'Info' 'Sample portfolio' 'These tenants are fictional. With real sign-ins, each tenant you open in AEV appears here automatically from its saved snapshots.')); $body.Children[$body.Children.Count - 1].Margin = (New-Thickness 0 0 0 14) }
    $avg = if ($ts.Count) { [math]::Round((@($ts | ForEach-Object { [double](Get-RowValue $_.Metrics 'HealthScore') }) | Measure-Object -Average).Average) } else { 0 }
    $stats = [Windows.Controls.WrapPanel]::new()
    [void]$stats.Children.Add((New-StatCard 'Tenants' "$($ts.Count)" 'with saved snapshots'))
    [void]$stats.Children.Add((New-StatCard 'Average health' "$avg" 'out of 100' $(if ($avg -ge 80) { 'Good' } elseif ($avg -ge 60) { 'Warn' } else { 'Bad' })))
    [void]$stats.Children.Add((New-StatCard 'High findings' "$((@($ts | ForEach-Object { [double](Get-RowValue $_.Metrics 'HighFindings') }) | Measure-Object -Sum).Sum)" 'across all tenants' 'Bad'))
    $stale = @($ts | Where-Object { $_.Taken -lt (Get-Date).AddDays(-7) }).Count
    [void]$stats.Children.Add((New-StatCard 'Stale' "$stale" 'not refreshed for 7 days' $(if ($stale) { 'Warn' } else { 'Good' })))
    [void]$body.Children.Add($stats)

    $cols = @(@('Tenant', 2.6), @('Health', 0.8), @('Secure', 0.9), @('High', 0.6), @('Med', 0.6), @('MFA', 0.8), @('Devices', 0.9), @('Trend', 1), @('Seen', 1), @('', 1))
    $tips = @('', 'AEV health score out of 100', 'Microsoft Secure Score', 'High findings', 'Medium findings', 'Members covered by an MFA policy', 'Device compliance', 'Health score over time', 'When AEV last refreshed this tenant', '')
    $grid = [Windows.Controls.Grid]::new()
    foreach ($c in $cols) { $cd = [Windows.Controls.ColumnDefinition]::new(); $cd.Width = [Windows.GridLength]::new($c[1], 'Star'); [void]$grid.ColumnDefinitions.Add($cd) }
    for ($r = 0; $r -le $ts.Count; $r++) { $rd = [Windows.Controls.RowDefinition]::new(); $rd.Height = [Windows.GridLength]::Auto; [void]$grid.RowDefinitions.Add($rd) }
    for ($c = 0; $c -lt $cols.Count; $c++) { $h = New-Text $cols[$c][0] 12 'TextTertiary' 'SemiBold'; $h.Margin = (New-Thickness 0 0 8 10); if ($tips[$c]) { $h.ToolTip = $tips[$c] }; [Windows.Controls.Grid]::SetColumn($h, $c); [void]$grid.Children.Add($h) }
    $ri = 1
    foreach ($t in ($ts | Sort-Object { [double](Get-RowValue $_.Metrics 'HealthScore') })) {
        $hs = Get-RowValue $t.Metrics 'HealthScore'
        $cells = @(
            $(& { $n = New-Text "$($t.Name)" 14 'TextPrimary' 'SemiBold'; $n.TextTrimming = 'CharacterEllipsis'; $n.ToolTip = "$($t.Name)$(if ($t.Current) { ' (open now)' })"; $n }),
            $(New-Text (Format-MetricValue $hs 'HealthScore') 20 $(if ($null -eq $hs) { 'TextTertiary' } elseif ([double]$hs -ge 80) { 'Good' } elseif ([double]$hs -ge 60) { 'Warn' } else { 'Bad' }) 'SemiBold' -Display),
            $(New-Text (Format-MetricValue (Get-RowValue $t.Metrics 'SecureScorePct') 'SecureScorePct') 14),
            $(New-Text (Format-MetricValue (Get-RowValue $t.Metrics 'HighFindings') 'x') 14 $(if ([double](Get-RowValue $t.Metrics 'HighFindings') -gt 0) { 'Bad' } else { 'TextPrimary' }) 'SemiBold'),
            $(New-Text (Format-MetricValue (Get-RowValue $t.Metrics 'MediumFindings') 'x') 14),
            $(New-Text (Format-MetricValue (Get-RowValue $t.Metrics 'CaMfaCoveragePct') 'CaMfaCoveragePct') 14),
            $(New-Text (Format-MetricValue (Get-RowValue $t.Metrics 'DeviceCompliancePct') 'DeviceCompliancePct') 14),
            $(if (@($t.Series).Count -ge 2) { New-Sparkline @($t.Series) 52 24 'Accent' } else { New-Text 'no history' 12 'TextTertiary' }),
            $(& { $x = New-Text $t.Taken.ToString('d MMM') 13 $(if ($t.Taken -lt (Get-Date).AddDays(-7)) { 'Warn' } else { 'TextSecondary' }); $x.ToolTip = $t.Taken.ToString('d MMM yyyy HH:mm'); $x })
        )
        for ($c = 0; $c -lt $cells.Count; $c++) { $cells[$c].VerticalAlignment = 'Center'; if ($c -gt 0) { $cells[$c].HorizontalAlignment = 'Left' }; $cells[$c].Margin = (New-Thickness 0 9 8 9); [Windows.Controls.Grid]::SetColumn($cells[$c], $c); [Windows.Controls.Grid]::SetRow($cells[$c], $ri); [void]$grid.Children.Add($cells[$c]) }
        if (-not $t.Current -and -not $script:Model.IsDemo) {
            $b = New-ButtonWithIcon 0xE8AB 'Open' 'StandardButton'; $b.Tag = $t.TenantId; $b.VerticalAlignment = 'Center'; $b.HorizontalAlignment = 'Left'; $b.ToolTip = 'Sign in to this tenant'
            $b.Add_Click({ $id = [string]$this.Tag; $sv = @($script:Settings.Tenants | Where-Object { "$($_.TenantId)" -eq $id })[0]; Switch-Tenant $id $(if ($sv) { "$($sv.ClientId)" } else { '' }) })
            [Windows.Controls.Grid]::SetColumn($b, 9); [Windows.Controls.Grid]::SetRow($b, $ri); [void]$grid.Children.Add($b)
        }
        $ri++
    }
    $card = New-ChartCard 'All tenants' 'Worst health first. Open a tenant to refresh it.' $grid
    $card.Margin = (New-Thickness 0 4 0 16); [void]$body.Children.Add($card)

    $names = @($ts | ForEach-Object { $_.Name })
    # compare
    $script:PfA = New-Combo $names 0 260; $script:PfB = New-Combo $names $(if ($ts.Count -gt 1) { 1 } else { 0 }) 260
    $script:PfCompareHost = [Windows.Controls.ContentControl]::new(); $script:PfCompareHost.Focusable = $false; $script:PfCompareHost.Margin = (New-Thickness 0 12 0 0)
    $csp = [Windows.Controls.StackPanel]::new()
    $pick = [Windows.Controls.WrapPanel]::new(); [void]$pick.Children.Add($script:PfA); $vs = New-Text 'compared with' 13 'TextSecondary'; $vs.VerticalAlignment = 'Center'; $vs.Margin = (New-Thickness 0 4 12 0); [void]$pick.Children.Add($vs); [void]$pick.Children.Add($script:PfB)
    [void]$csp.Children.Add($pick); [void]$csp.Children.Add($script:PfCompareHost)
    $script:PfA.Add_SelectionChanged({ Update-PortfolioCompare }); $script:PfB.Add_SelectionChanged({ Update-PortfolioCompare })
    $cc = New-ChartCard 'Compare two tenants' 'Side by side on every headline measure' $csp; $cc.Margin = (New-Thickness 0 0 0 16); [void]$body.Children.Add($cc)
    # drift
    $script:PfBase = New-Combo $names 0 260
    $script:PfDriftHost = [Windows.Controls.ContentControl]::new(); $script:PfDriftHost.Focusable = $false; $script:PfDriftHost.Margin = (New-Thickness 0 12 0 0)
    $dsp = [Windows.Controls.StackPanel]::new(); [void]$dsp.Children.Add((New-LabeledControl 'Baseline (your best-run tenant)' $script:PfBase)); [void]$dsp.Children.Add($script:PfDriftHost)
    $script:PfBase.Add_SelectionChanged({ Update-PortfolioDrift })
    $dc = New-ChartCard 'Baseline drift' 'Where the other tenants fall short of your baseline' $dsp; [void]$body.Children.Add($dc)
    Update-PortfolioCompare; Update-PortfolioDrift
    $shell.Root
}
# ---- Insights: analysis built from the data AEV already collected -----------------------------------
function Get-CaGapRows {
    $all = @(Get-AnyRows $script:Model 'CaPolicies')
    if (-not $all.Count) { return @() }
    $on = @($all | Where-Object { "$($_.State)" -eq 'On' })
    $mfaAll = @($on | Where-Object { $_._AllUsers -and $_._Mfa })
    $rows = New-Object System.Collections.Generic.List[object]
    $add = { param($Control, $Ok, $PassText, $GapText, [string]$GapKind = 'Gap') $rows.Add([pscustomobject]@{ Control = $Control; Result = $(if ($Ok) { 'Pass' } else { $GapKind }); Detail = $(if ($Ok) { $PassText } else { $GapText }) }) }
    & $add 'Require MFA for all users' ($mfaAll.Count -gt 0) "Enforced by: $($mfaAll[0].Policy)" 'No enabled policy requires MFA for all users. Create one from the "Require multifactor authentication for all users" template.'
    $leg = @($on | Where-Object { $_._Block -and $_._Legacy })
    & $add 'Block legacy authentication' ($leg.Count -gt 0) "Enforced by: $($leg[0].Policy)" 'Legacy protocols (IMAP, POP, SMTP AUTH, EAS) bypass MFA. Add a policy that blocks "Other clients" and Exchange ActiveSync.'
    $adm = @($on | Where-Object { $_._Mfa -and "$($_.Users)" -match ', [1-9]\d* roles' })
    & $add 'Require MFA for administrators' ($adm.Count -gt 0 -or $mfaAll.Count -gt 0) "Covered by: $(@($adm + $mfaAll)[0].Policy)" 'No policy targets directory roles with MFA.'
    $str = @($on | Where-Object { "$($_.Grant)" -match 'Auth strength' })
    & $add 'Phishing-resistant MFA for administrators' ($str.Count -gt 0) "Authentication strength used in: $($str[0].Policy)" 'No policy uses an authentication strength. Require phishing-resistant MFA (passkeys, FIDO2, Windows Hello) for admin roles.' 'Review'
    $dev = @($on | Where-Object { "$($_.Grant)" -match 'compliantDevice|domainJoinedDevice' })
    & $add 'Require a compliant or hybrid-joined device' ($dev.Count -gt 0) "Enforced by: $($dev[0].Policy)" 'No policy requires a managed device, so company data can be reached from any PC or phone.'
    $gst = @($on | Where-Object { $_._Mfa -and "$($_.Users)" -match 'Guests' })
    & $add 'Require MFA for guests' ($gst.Count -gt 0 -or $mfaAll.Count -gt 0) "Covered by: $(@($gst + $mfaAll)[0].Policy)" 'Guests are not required to use MFA.'
    $ses = @($on | Where-Object { "$($_.Session)" -match 'requency|ersistent' })
    & $add 'Limit session lifetime' ($ses.Count -gt 0) "Session controls in: $($ses[0].Policy)" 'No policy sets sign-in frequency or blocks persistent browser sessions. Consider it for admins and unmanaged devices.' 'Review'
    $ro = @($all | Where-Object { "$($_.State)" -eq 'Report-only' })
    & $add 'No policies stuck in report-only' ($ro.Count -eq 0) 'Every policy is either on or off.' "$($ro.Count) policy(ies) are report-only and enforce nothing: $((@($ro | Select-Object -First 4 | ForEach-Object { $_.Policy })) -join '; ')" 'Review'
    $ex = @($on | Where-Object { [double]"0$($_.Exclusions)" -ge 3 })
    & $add 'Exclusions kept small' ($ex.Count -eq 0) 'No enabled policy has more than two exclusions.' "$($ex.Count) policy(ies) have 3 or more exclusions. Check each excluded account still needs it: $((@($ex | Select-Object -First 4 | ForEach-Object { $_.Policy })) -join '; ')" 'Review'
    $rows.ToArray()
}
function Get-AttackPaths {
    $paths = New-Object System.Collections.Generic.List[object]
    $roles = @(Get-AnyRows $script:Model 'PrivilegedRoles' | Where-Object { $_.Privileged })
    $risky = @{}; foreach ($r in (Get-AnyRows $script:Model 'RiskyUsers')) { if ("$($r.UPN)") { $risky["$($r.UPN)".ToLower()] = "$(Get-RowValue $r 'RiskLevel')" } }
    $legacy = @{}; foreach ($r in (Get-AnyRows $script:Model 'LegacySignIns')) { if ("$($r.UPN)") { $legacy["$($r.UPN)".ToLower()] = "$(Get-RowValue $r 'Protocol')" } }
    $seen = @{}
    foreach ($g in ($roles | Group-Object UpnOrAppId)) {
        $first = $g.Group[0]; $who = "$($first.Principal)"; $key = "$($g.Name)".ToLower()
        $roleTxt = (@($g.Group | Select-Object -ExpandProperty Role -Unique | Select-Object -First 2) -join ', ')
        $isUser = "$($first.PrincipalType)" -notmatch 'Service|App|Group'
        if ($isUser -and $first.MfaRegistered -eq 'No' -and -not $seen["mfa$key"]) { $seen["mfa$key"] = 1; $paths.Add([pscustomobject]@{ Sev = 0; Steps = @($who, 'No MFA registered', $roleTxt, 'One stolen password gives full control'); Fix = 'Register MFA for this admin today, then require phishing-resistant MFA for admin roles.' }) }
        if ($risky.ContainsKey($key)) { $paths.Add([pscustomobject]@{ Sev = 0; Steps = @($who, "Flagged risky ($($risky[$key]))", $roleTxt, 'A possibly compromised account holds admin rights'); Fix = 'Investigate the risk in Entra ID Protection, reset credentials and revoke sessions.' }) }
        if ($legacy.ContainsKey($key)) { $paths.Add([pscustomobject]@{ Sev = 1; Steps = @($who, "Signs in with $($legacy[$key])", 'MFA bypassed', $roleTxt); Fix = 'Stop this admin using legacy protocols and block legacy authentication with Conditional Access.' }) }
        if (-not $isUser -and "$($first.PrincipalType)" -match 'Service|App') { $paths.Add([pscustomobject]@{ Sev = 1; Steps = @("App: $who", 'Secret or certificate is the only protection', $roleTxt, 'Anyone holding the secret is an admin'); Fix = 'Check this app still needs the role, keep its credentials short-lived, and prefer a managed identity.' }) }
    }
    $fwd = @(Get-AnyRows $script:Model 'Forwarding')
    if ($fwd.Count) { $paths.Add([pscustomobject]@{ Sev = 1; Steps = @("$($fwd.Count) mailbox(es)", 'Auto-forward to external addresses', 'Mail leaves the organisation unseen', 'Classic sign of a compromised mailbox'); Fix = 'Review each rule on the Collaboration page and block automatic external forwarding in Exchange.' }) }
    @($paths | Sort-Object Sev | Select-Object -First 10)
}
function Get-HygieneRows {
    $users = @(Get-AnyRows $script:Model 'Users' | Where-Object { $_.Enabled -and "$($_.Type)" -ne 'Guest' })
    if (-not $users.Count) { return @() }
    $noCa = @{}; foreach ($r in (Get-AnyRows $script:Model 'CaCoverage')) { if ("$($r.UPN)") { $noCa["$($r.UPN)".ToLower()] = 1 } }
    $noMfa = @{}
    foreach ($r in (Get-AnyRows $script:Model 'MfaUsers')) {
        $p = @($r.PSObject.Properties | Where-Object { $_.Name -match '^(Mfa)?Registered$|^MfaRegistered$' })[0]
        if ($p -and "$($r.UPN)" -and ($p.Value -eq $false -or "$($p.Value)" -eq 'No')) { $noMfa["$($r.UPN)".ToLower()] = 1 }
    }
    $risky = @{}; foreach ($r in (Get-AnyRows $script:Model 'RiskyUsers')) { if ("$($r.UPN)") { $risky["$($r.UPN)".ToLower()] = 1 } }
    $priv = @{}; foreach ($r in (Get-AnyRows $script:Model 'PrivilegedRoles' | Where-Object { $_.Privileged })) { if ("$($r.UpnOrAppId)") { $priv["$($r.UpnOrAppId)".ToLower()] = 1 } }
    $inactive = 90; try { $inactive = [int](Get-AevSetting 'InactiveDays') } catch { }
    foreach ($u in $users) {
        $k = "$($u.UPN)".ToLower(); $score = 100; $issues = @()
        if ($noMfa.ContainsKey($k)) { $score -= 35; $issues += 'No MFA registered' }
        if ($noCa.ContainsKey($k)) { $score -= 20; $issues += 'Not covered by an MFA policy' }
        if ($null -ne $u.DaysSinceSignIn -and "$($u.DaysSinceSignIn)" -ne '' -and [double]$u.DaysSinceSignIn -ge $inactive) { $score -= 20; $issues += "Inactive $($u.DaysSinceSignIn) days" }
        elseif (($null -eq $u.DaysSinceSignIn -or "$($u.DaysSinceSignIn)" -eq '') -and $u._SignInKnown -and [double]"0$($u._AgeDays)" -gt 30) { $score -= 10; $issues += 'Never signed in' }
        if ($risky.ContainsKey($k)) { $score -= 25; $issues += 'Flagged risky' }
        if ($priv.ContainsKey($k) -and $issues.Count) { $score -= 15; $issues += 'Holds a privileged role' }
        [pscustomobject]@{ Name = "$($u.Name)"; UPN = "$($u.UPN)"; Score = [math]::Max(0, $score); Band = $(if ($score -ge 80) { 'Healthy' } elseif ($score -ge 50) { 'Needs attention' } else { 'At risk' }); Issues = ($issues -join ', ') }
    }
}
function Get-LicenceOptimiser {
    $prices = $null; try { $prices = Get-AevPrices } catch { }
    foreach ($l in (Get-AnyRows $script:Model 'Licences' | Where-Object { $_._Paid })) {
        $reclaim = [int]"0$($l.OnDisabledUsers)" + [int]"0$($l.InactiveAssigned)"
        $spare = [math]::Max(0, [int]"0$($l.Available)")
        if (($reclaim + $spare) -le 0) { continue }
        $price = $null
        try { if ($prices -is [System.Collections.IDictionary]) { $price = $prices["$($l.SkuPartNumber)"] } elseif ($prices) { $price = Get-RowValue $prices "$($l.SkuPartNumber)" } } catch { }
        $monthly = if ($null -ne $price) { [math]::Round(($reclaim + $spare) * [double]$price) } else { $null }
        $advice = @()
        if ($reclaim) { $advice += "Remove from $reclaim disabled or inactive account(s)" }
        if ($spare) { $advice += "Drop $spare unassigned at renewal" }
        [pscustomobject]@{ Licence = "$($l.Licence)"; ReclaimNow = $reclaim; Unassigned = $spare; Monthly = $(if ($null -ne $monthly) { '{0}{1:N0}' -f $script:Model.Currency, $monthly } else { 'add a price' }); Annual = $(if ($null -ne $monthly) { '{0}{1:N0}' -f $script:Model.Currency, ($monthly * 12) } else { '-' }); Advice = ($advice -join '; '); _Monthly = [double]"0$monthly" }
    }
}
function Get-CostAnomalies {
    $months = @(Get-AnyRows $script:Model 'AzCostMonths' | Where-Object { $_.Month -and $null -ne $_.Cost } | Sort-Object Month)
    $out = @()
    for ($i = 1; $i -lt $months.Count; $i++) {
        $prev = [double]$months[$i - 1].Cost; $cur = [double]$months[$i].Cost
        if ($prev -le 0) { continue }
        $pct = [math]::Round(100 * ($cur - $prev) / $prev, 1)
        $out += [pscustomobject]@{ Month = "$($months[$i].Month)"; Cost = ('{0}{1:N0}' -f $script:Model.Currency, $cur); Change = ('{0}{1}%' -f $(if ($pct -gt 0) { '+' } else { '' }), $pct); Verdict = $(if ($pct -ge 15) { 'High' } elseif ($pct -ge 8) { 'Medium' } else { 'Info' }); _Pct = $pct }
    }
    $out
}
$CountryGeo = @{
    CZ = @('Czechia', 49.8, 15.5); TW = @('Taiwan', 23.7, 121); MA = @('Morocco', 32, -6); BS = @('Bahamas', 24.5, -77.5); GY = @('Guyana', 5, -59); AT = @('Austria', 47.5, 14.5); FI = @('Finland', 64, 26)
    HU = @('Hungary', 47, 19.5); SK = @('Slovakia', 48.7, 19.5); BG = @('Bulgaria', 42.7, 25.5); HR = @('Croatia', 45.2, 15.5); RS = @('Serbia', 44, 21); SI = @('Slovenia', 46.1, 14.8); LT = @('Lithuania', 55.2, 24)
    LV = @('Latvia', 56.9, 24.6); EE = @('Estonia', 58.6, 25); IS = @('Iceland', 65, -18); LU = @('Luxembourg', 49.8, 6.1); CY = @('Cyprus', 35, 33); MT = @('Malta', 35.9, 14.4); BY = @('Belarus', 53.7, 28)
    MD = @('Moldova', 47.2, 28.5); GE = @('Georgia', 42.3, 43.4); AM = @('Armenia', 40.1, 45); AZ = @('Azerbaijan', 40.3, 47.6); KZ = @('Kazakhstan', 48, 67); UZ = @('Uzbekistan', 41.4, 64.6); QA = @('Qatar', 25.3, 51.2)
    KW = @('Kuwait', 29.3, 47.5); BH = @('Bahrain', 26, 50.5); OM = @('Oman', 21, 57); JO = @('Jordan', 31, 36); LB = @('Lebanon', 33.9, 35.9); TN = @('Tunisia', 34, 9); DZ = @('Algeria', 28, 3); GH = @('Ghana', 7.9, -1)
    ET = @('Ethiopia', 9, 39.5); TZ = @('Tanzania', -6.4, 35); UG = @('Uganda', 1.4, 32.3); MU = @('Mauritius', -20.3, 57.6); LK = @('Sri Lanka', 7.9, 80.7); BD = @('Bangladesh', 23.7, 90.3); NP = @('Nepal', 28.4, 84.1)
    KH = @('Cambodia', 12.6, 105); MM = @('Myanmar', 21, 96); MO = @('Macao', 22.2, 113.5); MN = @('Mongolia', 46.9, 103.8); PE = @('Peru', -9.2, -75); VE = @('Venezuela', 7, -66); EC = @('Ecuador', -1.8, -78.2)
    UY = @('Uruguay', -32.5, -55.8); CR = @('Costa Rica', 9.7, -84); PA = @('Panama', 8.5, -80); JM = @('Jamaica', 18.1, -77.3); TT = @('Trinidad and Tobago', 10.7, -61.2); 'DO' = @('Dominican Republic', 18.7, -70.2); PR = @('Puerto Rico', 18.2, -66.5)
    GB = @('United Kingdom', 54, -2); IE = @('Ireland', 53, -8); US = @('United States', 39, -98); CA = @('Canada', 56, -106); FR = @('France', 46, 2); DE = @('Germany', 51, 10); ES = @('Spain', 40, -4)
    IT = @('Italy', 42, 12); NL = @('Netherlands', 52, 5); BE = @('Belgium', 50.5, 4.5); CH = @('Switzerland', 47, 8); SE = @('Sweden', 62, 15); NO = @('Norway', 62, 10); DK = @('Denmark', 56, 10)
    PL = @('Poland', 52, 19); PT = @('Portugal', 39.5, -8); GR = @('Greece', 39, 22); TR = @('Turkey', 39, 35); RU = @('Russia', 60, 90); UA = @('Ukraine', 49, 32); RO = @('Romania', 46, 25)
    AE = @('United Arab Emirates', 24, 54); SA = @('Saudi Arabia', 24, 45); IL = @('Israel', 31, 35); EG = @('Egypt', 27, 30); NG = @('Nigeria', 9, 8); ZA = @('South Africa', -29, 24); KE = @('Kenya', 0, 38)
    IN = @('India', 21, 78); PK = @('Pakistan', 30, 70); CN = @('China', 35, 103); HK = @('Hong Kong', 22.3, 114.2); SG = @('Singapore', 1.3, 103.8); JP = @('Japan', 36, 138); KR = @('South Korea', 36, 128)
    TH = @('Thailand', 15, 101); VN = @('Vietnam', 16, 107); MY = @('Malaysia', 4, 102); ID = @('Indonesia', -2, 118); PH = @('Philippines', 13, 122); AU = @('Australia', -25, 134); NZ = @('New Zealand', -41, 174)
    BR = @('Brazil', -10, -52); MX = @('Mexico', 23, -102); AR = @('Argentina', -34, -64); CL = @('Chile', -33, -71); CO = @('Colombia', 4, -73); IR = @('Iran', 32, 53); KP = @('North Korea', 40, 127)
}
# Simplified Natural Earth 110m land outline (public domain), pre-projected to an 860 x 339 equirectangular frame, 84N to 58S.
$WorldLandPath = 'M268,329 275,331 267,333 257,331 252,327 260,330 264,326 268,329ZM777,298 784,298 784,301 783,303 779,305 776,299 777,298ZM843,298 846,299 843,304 843,305 840,306 838,310 832,312 828,311 829,308 837,303 841,298 843,298ZM847,287 852,291 856,291 850,299 848,299 848,296 845,295 847,290 842,283 846,285 847,287ZM550,233 550,238 549,238 543,260 538,262 535,260 534,251 536,248 535,242 536,239 544,235 548,229 550,233ZM773,233 777,236 780,246 786,249 788,254 790,254 796,263 797,268 795,276 787,291 780,294 776,292 776,291 773,293 766,291 763,287 760,286 760,283 757,285 759,279 755,284 751,278 744,276 731,277 725,281 716,282 712,284 709,284 705,282 707,277 704,269 701,263 702,264 701,262 703,263 701,259 703,252 703,254 709,250 719,248 724,240 726,241 725,240 730,235 734,234 740,236 742,230 747,229 745,227 746,227 753,230 756,229 757,230 754,236 765,243 769,236 770,227 771,227 773,233ZM727,225 725,225 726,223 731,221 734,221 727,225ZM689,217 695,216 706,221 694,220 682,217 683,215 689,217ZM793,214 788,216 784,214 788,213 790,214 793,210 793,214ZM742,208 743,210 737,209 736,209 736,207 742,208ZM750,203 751,207 754,209 756,206 760,205 775,210 779,214 783,215 782,218 785,222 790,225 783,225 779,220 776,219 771,223 762,220 759,221 761,218 759,213 749,209 748,210 745,207 749,206 746,206 742,203 746,201 750,203ZM729,197 725,200 717,200 719,204 725,202 720,205 724,213 722,213 723,211 720,211 719,207 717,208 718,214 715,213 715,209 714,207 717,199 719,197 724,198 729,197ZM683,215 680,215 675,211 666,196 658,189 658,187 663,188 678,200 677,202 683,208 683,215ZM712,196 714,198 711,199 707,210 704,210 701,208 693,208 690,200 692,196 694,197 700,193 709,184 715,188 710,193 712,196ZM732,180 732,183 731,186 731,183 729,184 730,187 727,186 725,182 723,183 722,184 722,181 730,179 730,177 732,180ZM624,186 622,186 621,184 621,177 623,178 625,183 624,186ZM720,156 722,156 723,160 721,163 721,166 726,168 726,171 725,169 718,167 719,166 717,165 716,161 717,162 718,156 720,156ZM257,153 263,154 267,156 260,157 259,159 252,157 257,156 255,154 257,153ZM694,156 690,156 689,154 693,153 695,154 694,156ZM240,146 253,152 244,153 246,152 241,149 235,146 227,148 233,145 240,146ZM719,146 718,148 717,146 718,142 721,141 719,146ZM752,119 751,121 746,122 748,119 752,119ZM467,109 466,113 463,112 460,111 460,110 467,109ZM452,102 453,107 450,107 449,103 452,102ZM767,112 765,117 758,118 754,121 753,118 743,120 745,121 742,126 739,121 747,116 754,116 757,111 758,113 763,109 765,102 768,102 769,105 767,112ZM774,95 777,95 778,97 772,100 768,99 767,101 764,101 764,99 768,97 769,92 774,95ZM135,85 130,84 123,79 130,80 135,85ZM296,80 294,82 296,81 303,84 303,89 301,89 300,87 298,89 296,87 288,87 293,79 297,77 296,80ZM773,79 776,84 772,83 771,86 773,90 771,89 769,91 770,82 768,77 768,73 771,72 770,71 771,71 773,79ZM414,76 406,77 408,74 407,72 412,69 416,70 414,76ZM423,61 420,63 425,63 423,67 425,67 431,74 434,75 433,77 433,78 416,81 422,78 417,76 420,76 419,73 423,73 423,72 418,70 418,67 417,68 415,65 418,61 423,61ZM227,44 239,48 233,49 231,48 226,50 225,49 222,49 224,48 225,44 227,44ZM395,42 395,43 397,45 385,49 376,48 378,47 373,46 377,45 372,44 374,42 381,44 395,42ZM860,36 872,40 874,42 873,40 879,41 884,43 878,44 877,47 864,44 863,43 860,43 861,44 860,45 854,46 858,50 858,52 845,53 837,58 833,56 821,58 817,61 820,63 820,66 817,67 816,69 817,70 813,71 812,74 809,74 805,79 801,68 802,65 805,62 808,62 821,55 823,51 813,56 811,53 804,54 798,58 800,59 791,60 792,58 788,58 770,60 753,70 760,72 764,71 768,74 768,76 765,85 760,90 752,97 749,98 746,97 735,106 739,113 738,117 732,118 731,113 733,112 728,110 729,106 727,105 719,108 722,104 721,103 712,107 711,108 714,111 722,111 723,112 719,113 715,117 721,125 720,127 722,129 721,133 713,142 707,146 695,149 694,152 693,152 692,149 689,149 683,153 682,155 690,164 691,168 691,173 681,180 681,177 677,175 675,171 671,170 671,169 669,169 667,178 676,187 679,197 672,194 669,185 665,181 665,182 666,173 662,160 658,163 655,162 655,157 648,146 646,146 646,148 638,149 637,152 626,161 622,163 621,176 615,182 606,162 604,150 598,151 595,148 596,146 589,140 577,141 567,139 565,136 561,137 553,134 550,129 545,129 551,141 552,138 553,139 554,143 559,143 565,138 566,143 570,144 573,147 568,152 568,155 562,159 555,161 555,163 546,167 534,170 532,160 523,150 522,144 513,134 513,130 511,135 507,129 515,143 515,145 518,148 520,156 524,163 533,171 532,173 537,176 552,172 552,175 544,190 526,207 524,212 524,221 527,226 527,236 526,239 513,248 515,258 508,262 508,268 502,275 492,282 484,281 477,284 474,281 474,276 466,265 464,253 458,244 459,235 463,229 462,221 458,213 451,203 453,193 450,189 447,190 444,190 440,186 436,186 425,189 419,188 411,190 400,183 395,175 390,171 388,165 391,162 391,157 389,148 396,138 407,129 408,123 413,119 416,115 425,117 434,113 453,111 457,112 455,120 476,128 478,127 478,124 481,122 499,127 504,125 511,127 516,118 516,113 508,114 496,113 493,106 500,102 504,102 510,100 522,103 526,103 530,100 518,93 523,88 514,90 517,93 511,95 508,92 510,91 503,89 499,93 496,99 499,103 493,105 490,103 487,103 488,105 487,105 484,104 487,111 485,110 485,114 484,114 476,104 477,101 461,91 459,92 460,95 474,105 470,104 469,106 471,108 468,110 467,105 451,95 446,98 437,98 437,101 432,103 429,107 430,108 425,113 420,113 417,115 414,112 409,113 409,109 407,108 409,103 408,98 411,96 425,97 427,95 427,91 419,86 419,84 426,84 425,82 428,83 433,81 434,79 439,77 441,74 449,73 451,72 449,68 450,64 455,63 454,65 456,66 453,68 456,72 460,70 464,72 472,70 477,71 481,69 482,63 484,63 488,64 488,61 486,59 500,57 497,56 485,58 481,56 481,50 491,45 487,43 483,44 481,47 473,51 471,54 475,57 470,60 468,67 461,68 455,59 450,61 444,61 442,53 455,47 465,39 476,34 497,31 505,32 502,33 504,34 507,34 526,38 528,41 526,42 509,41 513,43 513,47 518,48 517,46 519,45 525,47 527,46 525,44 531,42 535,43 536,41 534,37 540,38 542,39 539,39 539,41 541,41 558,36 560,36 558,38 570,36 573,38 576,36 573,35 575,34 594,38 595,37 590,35 589,31 597,26 603,27 604,28 602,30 604,32 603,36 606,37 600,42 603,43 609,39 608,37 609,36 606,34 608,32 605,30 609,28 608,27 611,28 610,30 612,31 611,29 615,28 625,29 622,25 637,24 635,23 638,21 671,18 679,15 686,18 695,17 703,19 691,23 700,24 701,25 706,24 724,26 724,25 733,25 737,26 738,28 737,29 744,32 746,29 764,30 762,28 766,27 787,28 795,31 810,31 812,32 812,34 814,35 831,34 835,37 838,36 836,34 837,33 860,36ZM202,36 195,36 192,35 194,34 195,33 202,36ZM214,35 214,37 217,35 221,40 226,36 226,34 233,34 236,35 234,38 236,39 231,42 225,42 221,46 207,52 205,55 204,60 207,60 210,64 233,69 234,73 239,78 242,75 239,70 247,66 242,60 245,58 243,52 254,51 259,55 264,55 264,60 268,62 276,56 283,65 282,66 293,70 297,73 297,76 287,81 271,81 260,89 266,85 275,83 277,84 274,86 276,90 283,91 285,88 287,91 274,97 272,96 272,94 276,92 270,93 261,98 263,101 254,103 258,103 253,103 251,108 250,106 251,109 249,112 248,107 248,110 246,109 248,110 249,116 236,125 239,136 238,140 235,139 232,131 229,129 227,130 224,128 217,128 217,131 215,131 206,130 199,133 197,135 196,147 200,154 204,157 210,156 213,154 214,150 222,149 218,163 227,162 231,164 230,174 235,180 240,178 246,180 251,174 259,171 260,172 258,173 259,179 260,177 259,174 262,173 263,172 267,175 275,176 282,175 280,176 281,177 285,178 285,180 289,181 293,186 301,187 307,191 311,196 310,201 314,201 314,203 316,202 323,204 324,207 334,207 345,213 347,218 346,222 338,232 336,243 332,253 330,255 323,256 316,260 314,262 313,269 301,283 296,284 290,281 294,289 288,293 281,293 282,298 280,298 274,299 275,301 278,302 274,304 273,308 269,309 269,311 273,313 265,322 267,326 261,327 259,329 250,324 249,317 253,313 249,312 252,306 255,307 256,302 255,301 254,304 252,304 255,294 254,289 259,278 262,248 262,244 259,242 248,236 239,218 236,215 236,212 239,207 237,206 237,203 246,191 243,181 240,179 238,181 239,183 237,183 236,182 231,180 227,176 227,178 225,177 225,174 221,169 212,167 204,162 199,163 183,157 178,153 179,149 177,146 169,139 169,137 162,131 158,125 156,125 156,129 169,145 167,146 162,141 162,138 155,134 157,132 154,130 150,122 142,118 133,104 134,92 132,86 136,86 137,88 137,84 126,79 125,76 122,75 110,62 79,55 76,56 76,57 68,59 70,54 62,59 64,60 62,62 52,67 36,71 53,63 55,60 43,60 43,58 39,58 33,54 37,50 46,48 44,47 46,46 36,47 28,44 37,42 44,43 32,37 43,33 56,30 104,36 120,33 122,34 124,32 130,35 133,33 133,35 140,34 155,36 158,37 155,38 167,38 170,40 172,38 170,37 172,37 176,36 188,39 195,39 195,37 197,37 200,38 200,40 205,36 200,33 200,31 203,29 208,30 211,33 209,34 214,35ZM157,26 156,27 165,28 167,26 172,29 173,28 171,26 178,27 180,31 189,34 185,35 185,36 174,36 159,37 153,35 150,34 161,33 148,32 147,31 153,30 145,30 148,27 157,26ZM248,26 239,27 237,25 238,24 248,26ZM223,26 225,27 233,24 237,27 237,29 244,27 253,30 257,30 268,33 270,35 266,36 282,41 277,45 271,42 268,42 267,44 274,47 276,49 275,51 266,48 272,53 260,50 251,46 242,46 244,45 253,44 256,39 241,33 236,34 218,32 216,32 219,31 215,31 215,28 219,25 225,24 223,26ZM190,24 198,25 196,26 199,27 199,29 195,30 185,27 190,27 187,25 190,24ZM207,27 202,29 201,26 202,24 214,24 207,27ZM142,30 136,31 129,29 134,25 132,23 140,23 154,25 145,27 142,30ZM777,20 775,22 762,22 757,21 762,19 777,20ZM195,17 197,18 196,21 189,21 189,20 185,20 185,18 195,17ZM171,19 177,19 176,21 158,23 163,21 152,21 149,21 154,18 169,20 166,18 171,19ZM567,32 558,32 553,29 564,22 563,21 576,18 594,18 570,23 562,28 563,30 567,32ZM204,16 211,17 217,20 236,20 239,21 238,22 209,22 206,18 198,17 204,16ZM152,15 150,18 140,19 137,19 141,17 152,15ZM681,14 668,15 674,11 682,13 681,14ZM474,10 481,12 475,13 471,17 461,14 455,10 474,10ZM491,9 495,9 492,11 474,10 471,9 479,8 491,9ZM552,8 544,10 537,8 552,8ZM669,12 657,12 648,9 659,7 669,10 669,12ZM222,10 225,11 213,14 206,13 207,11 200,10 199,9 204,7 209,7 222,10ZM266,2 282,4 268,6 274,6 260,10 246,11 250,11 248,12 250,13 239,16 244,17 238,19 216,18 216,17 220,16 219,15 227,15 220,13 227,11 222,9 234,8 221,8 211,5 241,2 266,2ZM365,1 380,3 355,5 375,5 377,5 375,7 392,5 401,6 382,9 388,9 383,13 383,15 386,17 378,18 383,19 383,21 381,21 384,23 378,23 381,24 380,25 374,26 377,28 371,28 377,30 378,32 374,32 369,30 370,32 367,33 377,33 364,37 354,38 348,41 335,44 332,49 328,51 329,53 326,57 319,55 312,54 302,43 303,41 301,40 303,37 307,36 308,34 299,34 300,31 307,32 297,29 299,27 293,22 284,19 266,19 259,17 271,16 255,13 273,11 267,9 286,5 310,4 324,6 318,3 326,2 365,1Z'
function New-SignInMap {
    $rows = @(Get-AnyRows $script:Model 'SignInCountries')
    if (-not $rows.Count) { return (New-Text 'No sign-in data. This needs Entra ID P1 and permission to read sign-in logs.' 13 'TextSecondary' -Wrap) }
    $W = 860.0; $H = 339.0; $top = 84.0; $bottom = -58.0
    $cv = [Windows.Controls.Canvas]::new(); $cv.Width = $W; $cv.Height = $H; $cv.ClipToBounds = $true
    try {
        $land = [Windows.Shapes.Path]::new(); $land.Data = [Windows.Media.Geometry]::Parse($WorldLandPath); $land.Opacity = 0.13
        Set-Res $land ([Windows.Shapes.Shape]::FillProperty) 'TextPrimary'; [void]$cv.Children.Add($land)
    }
    catch { }
    $byName = @{}; foreach ($k in $CountryGeo.Keys) { $byName[$CountryGeo[$k][0].ToLower()] = $CountryGeo[$k] }
    $max = [math]::Max(1, (@($rows | ForEach-Object { [double]"0$($_.SignIns)" }) | Measure-Object -Maximum).Maximum)
    $unplaced = @()
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($r in ($rows | Sort-Object { [double]"0$($_.SignIns)" } -Descending)) {
        $c = "$($r.Country)".Trim(); $geo = $null
        if ($CountryGeo.ContainsKey($c.ToUpper())) { $geo = $CountryGeo[$c.ToUpper()] } elseif ($byName.ContainsKey($c.ToLower())) { $geo = $byName[$c.ToLower()] }
        if (-not $geo) { $unplaced += "$(if ($c) { $c } else { 'Unknown' }) ($($r.SignIns))"; continue }
        $failPct = [double]"0$($r.FailedPercent)"
        $size = 12 + 40 * [math]::Sqrt([double]"0$($r.SignIns)" / $max)
        $x = ($geo[2] + 180) / 360 * $W; $y = ($top - [math]::Max($bottom, [math]::Min($top, $geo[1]))) / ($top - $bottom) * $H
        $kind = if ($failPct -ge 50) { 'Bad' } elseif ($failPct -ge 15) { 'Warn' } else { 'Accent' }
        $dot = [Windows.Shapes.Ellipse]::new(); $dot.Width = $size; $dot.Height = $size; $dot.Opacity = 0.82; $dot.StrokeThickness = 1.5
        Set-Res $dot ([Windows.Shapes.Shape]::FillProperty) $kind; Set-Res $dot ([Windows.Shapes.Shape]::StrokeProperty) 'CardBg'
        $dot.ToolTip = "$($geo[0]): $($r.SignIns) sign-ins, $($r.Failed) failed ($failPct%), $($r.Users) user(s)"
        Set-CanvasPos $dot ($x - $size / 2) ($y - $size / 2); [void]$cv.Children.Add($dot)
        try { Add-GrowOnLoad $dot 'Pop' } catch { }
        $items.Add([pscustomobject]@{ Name = "$($geo[0])"; X = $x; Y = $y; R = $size / 2; Kind = $kind; Rank = $(if ($kind -eq 'Accent') { 1 } else { 0 }) })
    }
    # Labels: red and amber first, then by size. A label is only drawn where it doesn't cover another label or bubble,
    # so close neighbours (much of Europe, the Gulf, South East Asia) keep their names on hover instead of overprinting.
    $taken = New-Object System.Collections.Generic.List[object]
    $overlaps = { param($a, $b) $a[0] -lt $b[2] -and $a[2] -gt $b[0] -and $a[1] -lt $b[3] -and $a[3] -gt $b[1] }
    $order = @($items | Sort-Object Rank, @{ e = { $_.R }; Descending = $true })
    $biggest = @($items | Sort-Object R -Descending | Select-Object -First 8)
    foreach ($it in $order) {
        $lb = New-Text $it.Name 11 'TextSecondary' 'SemiBold'; $lb.Padding = [Windows.Thickness]::new(3, 0, 3, 1)
        try { Set-Res $lb ([Windows.Controls.TextBlock]::BackgroundProperty) 'CardBg' } catch { }
        $lb.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
        $lw = $lb.DesiredSize.Width; if (-not $lw) { $lw = $it.Name.Length * 6.4 + 6 }
        $lh = 15.0
        $spots = @(@(($it.X + $it.R + 3), ($it.Y - $lh / 2)), @(($it.X - $it.R - 3 - $lw), ($it.Y - $lh / 2)), @(($it.X - $lw / 2), ($it.Y - $it.R - $lh)), @(($it.X - $lw / 2), ($it.Y + $it.R)))
        $placed = $null
        foreach ($pass in 1, 2) {
            if ($pass -eq 2 -and $it.Kind -eq 'Accent' -and $biggest -notcontains $it) { break }
            foreach ($sp0 in $spots) {
                $rect = @($sp0[0], $sp0[1], ($sp0[0] + $lw), ($sp0[1] + $lh))
                if ($rect[0] -lt 0 -or $rect[2] -gt $W -or $rect[1] -lt 0 -or $rect[3] -gt $H) { continue }
                $clash = $false
                foreach ($t in $taken) { if (& $overlaps $rect $t) { $clash = $true; break } }
                if (-not $clash -and $pass -eq 1) {
                    foreach ($o in $items) {
                        if ($o -eq $it) { continue }
                        if (& $overlaps $rect @(($o.X - $o.R), ($o.Y - $o.R), ($o.X + $o.R), ($o.Y + $o.R))) { $clash = $true; break }
                    }
                }
                if (-not $clash) { $placed = $rect; break }
            }
            if ($placed) { break }
        }
        if (-not $placed) { continue }
        $taken.Add($placed)
        Set-CanvasPos $lb $placed[0] $placed[1]; [void]$cv.Children.Add($lb)
    }
    $sp = [Windows.Controls.StackPanel]::new()
    $vb = [Windows.Controls.Viewbox]::new(); $vb.Stretch = 'Uniform'; $vb.MaxHeight = 380; $vb.Child = $cv; [void]$sp.Children.Add($vb)
    [void]$sp.Children.Add((New-Text ("Bubble size shows sign-in volume over the last 7 days. Amber means 15% or more failed, red means half or more. Hover a bubble for its numbers; where countries sit close together, only the larger or riskier ones are labelled." + $(if ($unplaced.Count) { " Not plotted: $($unplaced -join ', ')." } else { '' })) 12 'TextTertiary' -Wrap))
    $sp
}
function New-PathChain {
    param($Path)
    $wp = [Windows.Controls.WrapPanel]::new(); $wp.Margin = (New-Thickness 0 0 0 2)
    $n = @($Path.Steps).Count
    for ($i = 0; $i -lt $n; $i++) {
        $kind = if ($i -eq $n - 1) { $(if ($Path.Sev -eq 0) { 'Bad' } else { 'Warn' }) } elseif ($i -eq 0) { 'Info' } else { 'Neutral' }
        $p = New-StatusPill "$($Path.Steps[$i])" $kind; $p.Margin = (New-Thickness 0 0 0 4); [void]$wp.Children.Add($p)
        if ($i -lt $n - 1) { $a = New-Glyph 0xE72A 11 'TextTertiary'; $a.Margin = (New-Thickness 8 0 8 4); [void]$wp.Children.Add($a) }
    }
    $sp = [Windows.Controls.StackPanel]::new(); $sp.Margin = (New-Thickness 0 0 0 12)
    [void]$sp.Children.Add($wp); [void]$sp.Children.Add((New-Text "Fix: $($Path.Fix)" 12.5 'TextSecondary' -Wrap))
    $sp
}
function Export-CredentialReport {
    try {
        $dlg = [Microsoft.Win32.SaveFileDialog]::new(); $dlg.Filter = 'Web page (*.html)|*.html'
        $dlg.FileName = ('AEV-expiring-credentials-{0}-{1}.html' -f (Get-SafeFileName $script:Model.TenantName), (Get-Date -Format 'yyyyMMdd'))
        if (-not $dlg.ShowDialog($Window)) { return }
        [IO.File]::WriteAllText($dlg.FileName, (Add-AevBranding (ConvertTo-CredentialReportHtml $script:Model)), ([Text.UTF8Encoding]::new($false)))
        Show-Toast 'Credentials report saved' 'Good' 'Open' $dlg.FileName
    } catch { Show-Error $_ }
}
function New-InsightsPage {
    $shell = New-PageShell 'Insights' 'What an auditor or an attacker would notice first'
    $body = $shell.Body
    $add = { param($Card) $Card.Margin = (New-Thickness 0 0 0 16); [void]$body.Children.Add($Card) }
    $safe = { param([string]$Title, [scriptblock]$Build) try { & $Build } catch { Write-AevLog "Insights '$Title': $($_.Exception.Message) $(Get-ErrorDetail $_)"; & $add (New-ChartCard $Title 'Could not be worked out from this data' (New-Text "$($_.Exception.Message)" 12.5 'TextSecondary' -Wrap)) } }

    & $safe 'Attack paths' {
        $paths = @(Get-AttackPaths)
        $sp = [Windows.Controls.StackPanel]::new()
        if ($paths.Count) { foreach ($p in $paths) { [void]$sp.Children.Add((New-PathChain $p)) } } else { [void]$sp.Children.Add((New-Text 'No risky combinations found: every privileged account has MFA, none are flagged risky and none use legacy sign-in.' 13 'Good' -Wrap)) }
        & $add (New-ChartCard 'Attack paths' 'Weaknesses that combine into a route to admin rights or data loss' $sp 'Identity' 'Identity')
    }
    & $safe 'Conditional Access gap analysis' {
        $gaps = @(Get-CaGapRows)
        $c = if ($gaps.Count) { New-MiniTable $gaps @('Result', 'Control', 'Detail') 20 @{} @(0.6, 1.5, 2.6) } else { New-Text 'No Conditional Access policies were returned. This needs Entra ID P1 and permission to read policies.' 13 'TextSecondary' -Wrap }
        if ($gaps.Count) { $c.ColumnDefinitions[0].Width = [Windows.GridLength]::new(0.5, 'Star'); $c.ColumnDefinitions[1].Width = [Windows.GridLength]::new(1.4, 'Star'); $c.ColumnDefinitions[2].Width = [Windows.GridLength]::new(3, 'Star') }
        $pass = @($gaps | Where-Object { $_.Result -eq 'Pass' }).Count
        & $add (New-ChartCard 'Conditional Access gap analysis' $(if ($gaps.Count) { "$pass of $($gaps.Count) recommended controls are in place" } else { 'Measured against Microsoft''s recommended policy templates' }) $c 'Policies' 'Identity')
    }
    & $safe 'Identity hygiene' {
        $hy = @(Get-HygieneRows)
        if ($hy.Count) {
            $avg = [math]::Round(($hy | Measure-Object Score -Average).Average)
            $sp = [Windows.Controls.StackPanel]::new()
            $st = [Windows.Controls.WrapPanel]::new()
            [void]$st.Children.Add((New-StatCard 'Average score' "$avg" 'out of 100' $(if ($avg -ge 85) { 'Good' } elseif ($avg -ge 65) { 'Warn' } else { 'Bad' })))
            foreach ($band in @(@('Healthy', 'Good'), @('Needs attention', 'Warn'), @('At risk', 'Bad'))) { [void]$st.Children.Add((New-StatCard $band[0] "$(@($hy | Where-Object { $_.Band -eq $band[0] }).Count)" 'enabled members' $band[1])) }
            [void]$sp.Children.Add($st)
            $worst = @($hy | Where-Object { $_.Score -lt 80 } | Sort-Object Score | Select-Object -First 12)
            if ($worst.Count) { [void]$sp.Children.Add((New-MiniTable $worst @('Band', 'Name', 'Score', 'Issues') 12 @{} @(1.2, 1.4, 0.5, 2.4))) }
            & $add (New-ChartCard 'Identity hygiene score' 'Every enabled member scored on MFA, policy coverage, activity and risk. Lowest first.' $sp 'Users' 'Users')
        }
    }
    & $safe 'Licence optimiser' {
        $lo = @(Get-LicenceOptimiser | Sort-Object _Monthly -Descending)
        $total = ($lo | Measure-Object _Monthly -Sum).Sum
        $c = if ($lo.Count) { New-MiniTable $lo @('Licence', 'ReclaimNow', 'Unassigned', 'Monthly', 'Annual', 'Advice') 15 @{ ReclaimNow = 'Reclaim'; Unassigned = 'Spare'; Monthly = 'A month'; Annual = 'A year' } @(1.6, 0.7, 0.6, 0.8, 0.8, 3) } else { New-Text 'Every paid licence is assigned to an active account. Nothing to reclaim.' 13 'Good' }
        & $add (New-ChartCard 'Licence optimiser' $(if ($total) { 'Up to {0}{1:N0} a month ({0}{2:N0} a year) if you act on all of this' -f $script:Model.Currency, $total, ($total * 12) } else { 'Licences on disabled or inactive accounts, and seats nobody is using' }) $c 'Licences' 'Licences')
    }
    & $safe 'Azure cost anomalies' {
        $ca = @(Get-CostAnomalies)
        if ($ca.Count) {
            $flag = @($ca | Where-Object { $_._Pct -ge 8 })
            & $add (New-ChartCard 'Azure cost anomalies' $(if ($flag.Count) { "$($flag.Count) month(s) rose by 8% or more" } else { 'Spend is steady month to month' }) (New-MiniTable @($ca | Sort-Object Month -Descending) @('Verdict', 'Month', 'Cost', 'Change') 8 @{ Verdict = 'Flag' }) 'Azure' 'Azure')
        }
        else { & $add (New-ChartCard 'Azure cost anomalies' 'Month-on-month jumps in Azure spend' (New-Text 'Connect Azure on the Azure page to see this.' 13 'TextSecondary')) }
    }
    & $safe 'Sign-in map' { & $add (New-ChartCard 'Where sign-ins come from' 'Last 7 days, by country' (New-SignInMap) 'Sign-ins' 'Security') }
    & $safe 'Expiring credentials' {
        $cr = @(Get-CredentialItems $script:Model)
        $sp = [Windows.Controls.StackPanel]::new()
        $b = New-ButtonWithIcon 0xE896 'Save as a report' 'StandardButton'; $b.HorizontalAlignment = 'Left'; $b.Margin = (New-Thickness 0 0 0 10); $b.Add_Click({ Export-CredentialReport }); [void]$sp.Children.Add($b)
        [void]$sp.Children.Add((New-MiniTable $cr @('Status', 'Source', 'Name', 'Expires', 'DaysLeft') 12 @{ DaysLeft = 'Days left' }))
        [void]$sp.Children.Add((New-Text 'To email only this report on a schedule: AEV.ps1 -Report -Only Credentials -MailTo you@yourcompany.com' 12 'TextTertiary' -Wrap))
        & $add (New-ChartCard 'Expiring secrets and certificates' "$($cr.Count) need attention across app registrations, SAML and Key Vault" $sp 'Apps' 'Apps & SSO')
    }
    # Admin tools
    $tools = [Windows.Controls.WrapPanel]::new()
    foreach ($t in @(
            @(0xE9D9, 'Check my setup', { Show-SetupCheck }), @(0xE789, 'Alert channels', { Show-AlertChannelsDialog }), @(0xE790, 'Report branding', { Show-BrandDialog }),
            @(0xE8D7, 'Read-only app registration', { Show-AppRegDialog }), @(0xE753, 'Run in Azure', { Show-CloudRunnerDialog }), @(0xE7F4, 'Wallboard settings', { Show-TvSettingsDialog }))) {
        $b = New-ButtonWithIcon $t[0] $t[1] 'StandardButton'; $b.Margin = (New-Thickness 0 0 8 8); $b.Tag = $t[2]; $b.Add_Click({ try { & $this.Tag } catch { Show-Error $_ } }); [void]$tools.Children.Add($b)
    }
    & $add (New-ChartCard 'Admin tools' 'Set-up helpers. All of these are also in the command palette (Ctrl+K).' $tools)
    $shell.Root
}

# ---- Dashboards: time range, Trends board, custom boards, HTML sharing ------------------------------
function Get-DSeriesRaw { param([string]$Metric) @($script:Model.History | ForEach-Object { if ($_.Metrics -and $null -ne $_.Metrics.$Metric) { [pscustomobject]@{ Date = $_.Date; Label = $_.Date.ToString('d MMM'); Value = [double]$_.Metrics.$Metric } } }) }
function Get-DSeries {
    # Replaces the v1.2 helper: honours the time range chosen on the Dashboards page.
    param([string]$Metric)
    $all = @(Get-DSeriesRaw $Metric)
    $days = 0; try { $days = [int]$script:Settings.DashRange } catch { }
    if ($days -gt 0 -and $all.Count) {
        $from = (Get-Date).AddDays(-$days)
        $cut = @($all | Where-Object { $_.Date -ge $from })
        if ($cut.Count -ge 2) { return $cut }
    }
    $all
}
$DashBoards['Trends'] = @{ Glyph = 0xE9D2; Sub = 'How the estate is moving over time'; Widgets = {
        @(
            @(0, 0, 2, 1, 'Health score', 'Overview', { New-DashLine (Get-DSeries 'HealthScore') '' 2 1 'Accent' }, 'Accent'),
            @(2, 0, 2, 1, 'Secure Score %', 'Security', { New-DashLine (Get-DSeries 'SecureScorePct') '%' 2 1 'Chart1' }, 'Chart1'),
            @(0, 1, 2, 1, 'MFA policy coverage %', 'Identity', { New-DashLine (Get-DSeries 'CaMfaCoveragePct') '%' 2 1 'Chart3' }, 'Chart3'),
            @(2, 1, 2, 1, 'Device compliance %', 'Devices', { New-DashLine (Get-DSeries 'DeviceCompliancePct') '%' 2 1 'Chart5' }, 'Chart5'),
            @(0, 2, 2, 1, 'Priority findings', 'Actions', { New-DashLine (Get-DSeries 'PriorityFindings') '' 2 1 'Bad' }, 'Bad'),
            @(2, 2, 2, 1, 'Monthly licence waste', 'Licences', { New-DashLine (Get-DSeries 'MonthlyWaste') '' 2 1 'Chart7' }, 'Chart7')
        ) } }
$script:BuiltInBoards = @($DashBoards.Keys)
function Get-WidgetCatalogue {
    $cat = [ordered]@{}
    foreach ($bn in $script:BuiltInBoards) {
        try { foreach ($w in @(& $DashBoards[$bn].Widgets)) { $cat["$bn | $($w[4])"] = $w } } catch { }
    }
    $cat
}
function Get-CustomBoardWidgets {
    param([string]$Name)
    $def = @($script:Settings.CustomBoards | Where-Object { "$($_.Name)" -eq $Name })[0]
    if (-not $def) { return @() }
    $cat = Get-WidgetCatalogue
    $used = New-Object 'bool[,]' 4, 3
    $out = @()
    foreach ($id in @($def.Items)) {
        if (-not $cat.Contains("$id")) { continue }
        $w = @($cat["$id"]); $cs = [math]::Min(4, [int]$w[2]); $rs = [math]::Min(3, [int]$w[3]); $placed = $false
        for ($r = 0; $r -le 3 - $rs -and -not $placed; $r++) {
            for ($c = 0; $c -le 4 - $cs -and -not $placed; $c++) {
                $free = $true
                for ($rr = $r; $rr -lt $r + $rs; $rr++) { for ($cc = $c; $cc -lt $c + $cs; $cc++) { if ($used[$cc, $rr]) { $free = $false } } }
                if ($free) {
                    for ($rr = $r; $rr -lt $r + $rs; $rr++) { for ($cc = $c; $cc -lt $c + $cs; $cc++) { $used[$cc, $rr] = $true } }
                    $n = @($w); $n[0] = $c; $n[1] = $r; $n[2] = $cs; $n[3] = $rs
                    $out += , $n; $placed = $true
                }
            }
        }
    }
    $out
}
function Register-CustomBoards {
    foreach ($k in @($DashBoards.Keys)) { if ($script:BuiltInBoards -notcontains $k) { $DashBoards.Remove($k) } }
    foreach ($b in @($script:Settings.CustomBoards)) {
        $name = "$($b.Name)".Trim()
        if (-not $name -or $DashBoards.Contains($name)) { continue }
        $DashBoards[$name] = @{ Glyph = 0xE734; Sub = 'Your own board'; Custom = $true; Widgets = [scriptblock]::Create("Get-CustomBoardWidgets '" + ($name -replace "'", "''") + "'") }
    }
    if (-not $DashBoards.Contains($script:DashBoard)) { $script:DashBoard = 'Executive' }
}
Register-CustomBoards
function Show-BoardBuilder {
    $cat = Get-WidgetCatalogue
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Name your board and tick the widgets you want. AEV fits them onto one screen in the order shown (a screen holds 12 single-size widgets; larger ones take more room).' 13 'TextSecondary' -Wrap))
    $f = New-DialogField 'Board name' '' ''
    [void]$body.Children.Add($f.Panel)
    $sv = [Windows.Controls.ScrollViewer]::new(); $sv.MaxHeight = 300; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Margin = (New-Thickness 0 8 0 0)
    $list = [Windows.Controls.StackPanel]::new(); $boxes = @(); $lastBoard = ''
    foreach ($id in $cat.Keys) {
        $bn = ($id -split ' \| ', 2)[0]
        if ($bn -ne $lastBoard) { $h = New-Text $bn 12 'TextTertiary' 'SemiBold'; $h.Margin = (New-Thickness 0 10 0 2); [void]$list.Children.Add($h); $lastBoard = $bn }
        $w = $cat[$id]
        $cb = [Windows.Controls.CheckBox]::new(); $cb.Content = "$($w[4])$(if ([int]$w[2] * [int]$w[3] -gt 1) { "  ($($w[2])x$($w[3]))" })"; $cb.Tag = $id; $cb.Margin = (New-Thickness 0 5 0 0)
        [void]$list.Children.Add($cb); $boxes += $cb
    }
    $sv.Content = $list; [void]$body.Children.Add($sv)
    $script:DialogState = @{ Name = $f.Box; Boxes = $boxes }
    Show-AevDialog 'New dashboard' $body 'Create' {
        $name = ($script:DialogState.Name.Text.Trim() -replace '[^\w \-]', '')
        $items = @($script:DialogState.Boxes | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
        if (-not $name) { Show-Toast 'Give the board a name.' 'Warn'; return $false }
        if ($script:BuiltInBoards -contains $name) { Show-Toast 'That name is taken by a built-in board.' 'Warn'; return $false }
        if (-not $items.Count) { Show-Toast 'Tick at least one widget.' 'Warn'; return $false }
        $script:Settings.CustomBoards = @($script:Settings.CustomBoards | Where-Object { "$($_.Name)" -ne $name }) + [pscustomobject]@{ Name = $name; Items = $items }
        Save-AevSettings; Register-CustomBoards; $script:DashBoard = $name
        Hide-AevDialog; Update-CustomPage 'Dashboards'; Show-Toast "Board '$name' created" 'Good'
    }
    [void]$f.Box.Focus()
}
function Remove-CurrentBoard {
    $name = $script:DashBoard
    if ($script:BuiltInBoards -contains $name) { Show-Toast 'Built-in boards cannot be deleted. Open one of your own boards first.' 'Info'; return }
    if ([Windows.MessageBox]::Show($Window, "Delete the board '$name'?", $AppName, 'YesNo', 'Question') -ne 'Yes') { return }
    $script:Settings.CustomBoards = @($script:Settings.CustomBoards | Where-Object { "$($_.Name)" -ne $name })
    Save-AevSettings; Register-CustomBoards; Update-CustomPage 'Dashboards'
}
function Add-DashHeaderExtras {
    # Left to right: time range, new board, delete board, share.
    param($Panel)
    $ranges = @(@('All history', 0), @('Last 7 days', 7), @('Last 30 days', 30), @('Last 90 days', 90))
    $cur = 0; try { $cur = [int]$script:Settings.DashRange } catch { }
    $cb = New-Combo @($ranges | ForEach-Object { $_[0] }) ([math]::Max(0, [array]::IndexOf(@(0, 7, 30, 90), $cur))) 140
    $cb.Margin = (New-Thickness 0 2 8 2); $cb.VerticalAlignment = 'Center'; $cb.ToolTip = 'Time range for trend lines and sparklines'
    $cb.Add_SelectionChanged({ $script:Settings.DashRange = @(0, 7, 30, 90)[[math]::Max(0, $this.SelectedIndex)]; Save-AevSettings; Switch-Dashboard $script:DashBoard })
    [void]$Panel.Children.Add($cb)
    $mk = { param($Glyph, $Text, $Tip, $Action) $b = New-ButtonWithIcon $Glyph $Text 'SubtleButton'; $b.Margin = (New-Thickness 0 2 8 2); $b.ToolTip = $Tip; $b.Tag = $Action; $b.Add_Click({ try { & $this.Tag } catch { Show-Error $_ } }); [void]$Panel.Children.Add($b) }
    & $mk 0xE710 'New board' 'Build your own dashboard from any of the widgets' { Show-BoardBuilder }
    & $mk 0xE74D '' 'Delete this board (your own boards only)' { Remove-CurrentBoard }
    & $mk 0xE72D 'Share' 'Save an interactive web page of the estate that anyone can open - no AEV needed' { Export-DashboardHtml }
}
function ConvertTo-DashboardHtml {
    param($m)
    & {
        $enc = { param($t) [System.Net.WebUtility]::HtmlEncode("$t") }
        $col = @{ good = '#0F7B0F'; warn = '#C27C00'; bad = '#C42B1C'; info = '#0F6CBD'; na = '#9E9E9E' }
        $ov = $m.Pages | Where-Object { $_.Name -eq 'Overview' } | Select-Object -First 1
        $tiles = (@($ov.Tiles | Where-Object { $_ }) | ForEach-Object { '<div class="t"><i style="background:{0}"></i><span>{1}</span><b>{2}</b><small>{3}</small></div>' -f $col["$($_.State)"], (& $enc $_.Title), (& $enc $_.Value), (& $enc $_.Subtitle) }) -join ''
        $svg = {
            param($Key, $Name, $Suffix)
            $pts = @(Get-DSeriesRaw $Key); if ($pts.Count -lt 2) { return '' }
            $vals = @($pts | ForEach-Object { $_.Value }); $mn = ($vals | Measure-Object -Minimum).Minimum; $mx = ($vals | Measure-Object -Maximum).Maximum; if ($mx -eq $mn) { $mx = $mn + 1 }
            $w = 320.0; $h = 90.0; $i = 0
            $poly = (@($vals | ForEach-Object { $x = [math]::Round($i * $w / ($vals.Count - 1), 1); $y = [math]::Round($h - 6 - ($_ - $mn) / ($mx - $mn) * ($h - 12), 1); $i++; "$x,$y" })) -join ' '
            '<div class="c"><span>{0}</span><b>{1}{2}</b><svg viewBox="0 0 320 90" preserveAspectRatio="none"><polyline points="{3}" fill="none" stroke="#0F6CBD" stroke-width="2.5" stroke-linejoin="round"/></svg><small>{4} to {5}</small></div>' -f (& $enc $Name), $vals[-1], $Suffix, $poly, $pts[0].Label, $pts[-1].Label
        }
        $charts = (@(@('HealthScore', 'Health score', ''), @('SecureScorePct', 'Secure Score', '%'), @('CaMfaCoveragePct', 'MFA policy coverage', '%'), @('DeviceCompliancePct', 'Device compliance', '%'), @('PriorityFindings', 'Priority findings', ''), @('MonthlyWaste', 'Monthly licence waste', '')) | ForEach-Object { & $svg $_[0] $_[1] $_[2] }) -join ''
        $rows = (@(Get-AllFindings) | ForEach-Object { '<tr data-s="{0}"><td><em class="{0}">{0}</em></td><td>{1}</td><td><b>{2}</b><br><small>{3}</small></td><td><small>{4}</small></td></tr>' -f "$($_.Severity)", (& $enc $_.Area), (& $enc $_.Finding), (& $enc $_.Detail), (& $enc $_._How) }) -join ''
        $html = @"
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>$(& $enc $m.TenantName) - estate dashboard</title>
<style>:root{--bg:#f3f3f3;--card:#fff;--fg:#1a1a1a;--mut:#666;--line:#e3e3e3}body.d{--bg:#1c1c1c;--card:#2b2b2b;--fg:#fff;--mut:#bbb;--line:#3d3d3d}
body{margin:0;background:var(--bg);color:var(--fg);font:14px 'Segoe UI',Arial,sans-serif}.w{max-width:1280px;margin:0 auto;padding:26px}h1{font-size:28px;margin:0}h2{font-size:17px;margin:26px 0 10px}.s{color:var(--mut);margin:4px 0 0}
.top{display:flex;align-items:center;gap:20px}.score{margin-left:auto;text-align:center;background:var(--card);border:1px solid var(--line);border-radius:12px;padding:10px 22px}.score b{font-size:40px;display:block;line-height:1}
.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:12px}.t,.c{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px 14px}.t i{display:block;width:26px;height:4px;border-radius:2px;margin-bottom:8px}
.t span,.c span{color:var(--mut);font-size:12.5px;font-weight:600;display:block}.t b,.c b{font-size:24px;display:block;margin:2px 0}small{color:var(--mut)}.g2{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:12px}.c svg{width:100%;height:90px;display:block}
.bar{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:10px}.bar input{flex:1;min-width:200px;padding:8px 10px;border:1px solid var(--line);border-radius:6px;background:var(--card);color:var(--fg)}button{padding:7px 14px;border:1px solid var(--line);border-radius:6px;background:var(--card);color:var(--fg);cursor:pointer}button.on{background:#0F6CBD;color:#fff;border-color:#0F6CBD}
table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--line);border-radius:10px;overflow:hidden}td{padding:10px 12px;border-top:1px solid var(--line);vertical-align:top}em{font-style:normal;color:#fff;border-radius:10px;padding:2px 10px;font-size:12px}.High{background:#C42B1C}.Medium{background:#C27C00}.Low{background:#0F6CBD}.Info{background:#8a8a8a}
.f{color:var(--mut);font-size:12px;margin-top:22px}@media print{.bar,.tg{display:none}}</style></head><body><div class="w">
<div class="top"><div><h1>$(& $enc $m.TenantName)</h1><p class="s">Estate dashboard &middot; collected $($m.Collected.ToString('d MMMM yyyy HH:mm'))$(if ($m.IsDemo) { ' &middot; demo data' })</p></div><div class="score"><b>$($m.Health.Score)</b>health score</div><button class="tg" onclick="document.body.classList.toggle('d')">Light / dark</button></div>
<h2>Headline numbers</h2><div class="g">$tiles</div>
$(if ($charts) { "<h2>Trends</h2><div class=`"g2`">$charts</div>" })
<h2>Findings</h2><div class="bar"><input id="q" placeholder="Filter findings..." oninput="f()"><button class="on" data-v="" onclick="s(this)">All</button><button data-v="High" onclick="s(this)">High ($($m.Health.High))</button><button data-v="Medium" onclick="s(this)">Medium ($($m.Health.Medium))</button><button data-v="Low" onclick="s(this)">Low</button></div>
<table id="tb">$rows</table>
<p class="f">Generated by AEV $AppVersion (read-only). This page is self-contained: it works offline and sends nothing anywhere. It contains security-sensitive detail, so share it carefully.</p></div>
<script>var sv='';function s(b){sv=b.dataset.v;document.querySelectorAll('.bar button').forEach(function(x){x.classList.toggle('on',x===b)});f()}function f(){var q=document.getElementById('q').value.toLowerCase();document.querySelectorAll('#tb tr').forEach(function(r){r.style.display=((!sv||r.dataset.s===sv)&&(!q||r.textContent.toLowerCase().indexOf(q)>=0))?'':'none'})}</script></body></html>
"@
        Add-AevBranding $html
    }
}
function Export-DashboardHtml {
    try {
        $dlg = [Microsoft.Win32.SaveFileDialog]::new(); $dlg.Filter = 'Web page (*.html)|*.html'
        $dlg.FileName = ('AEV-dashboard-{0}-{1}.html' -f (Get-SafeFileName $script:Model.TenantName), (Get-Date -Format 'yyyyMMdd'))
        if (-not $dlg.ShowDialog($Window)) { return }
        [IO.File]::WriteAllText($dlg.FileName, (ConvertTo-DashboardHtml $script:Model), ([Text.UTF8Encoding]::new($false)))
        Show-Toast 'Interactive dashboard saved' 'Good' 'Open' $dlg.FileName
    } catch { Show-Error $_ }
}

# ---- Live wallboard: board selection, dark wallboard, auto-refresh ----------------------------------
function Get-TvBoardNames {
    $pick = @($script:Settings.TvBoards | Where-Object { $DashBoards.Contains("$_") })
    if ($pick.Count) { $pick } else { @($DashBoards.Keys) }
}
function Enter-TvTheme {
    $script:TvRestoreTheme = $null
    try { if ($script:Settings.TvDark -and -not $script:IsDark) { $script:TvRestoreTheme = "$($script:Settings.Theme)"; $script:Settings.Theme = 'Dark'; Set-AevTheme } } catch { }
}
function Exit-TvTheme {
    try { if ($null -ne $script:TvRestoreTheme) { $script:Settings.Theme = $script:TvRestoreTheme; $script:TvRestoreTheme = $null; Set-AevTheme } } catch { }
}
function Show-TvSettingsDialog {
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Choose what the wallboard (F11) shows and how often AEV refreshes the data behind it.' 13 'TextSecondary' -Wrap))
    $mins = @(0, 15, 30, 60, 120)
    $cur = 0; try { $cur = [int]$script:Settings.AutoRefreshMin } catch { }
    $cbR = New-Combo @('Off', 'Every 15 minutes', 'Every 30 minutes', 'Every hour', 'Every 2 hours') ([math]::Max(0, [array]::IndexOf($mins, $cur))) 220
    [void]$body.Children.Add((New-LabeledControl 'Refresh the data automatically' $cbR))
    $dk = [Windows.Controls.CheckBox]::new(); $dk.Content = 'Always use the dark theme on the wallboard'; $dk.IsChecked = [bool]$script:Settings.TvDark; $dk.Margin = (New-Thickness 0 4 0 8)
    [void]$body.Children.Add($dk)
    [void]$body.Children.Add((New-Text 'Boards to cycle (none ticked means all)' 12 'TextSecondary' 'SemiBold'))
    $boxes = @()
    foreach ($k in $DashBoards.Keys) { $cb = [Windows.Controls.CheckBox]::new(); $cb.Content = "$k"; $cb.Tag = "$k"; $cb.IsChecked = (@($script:Settings.TvBoards) -contains "$k"); $cb.Margin = (New-Thickness 0 5 0 0); [void]$body.Children.Add($cb); $boxes += $cb }
    $script:DialogState = @{ Refresh = $cbR; Dark = $dk; Boxes = $boxes; Mins = $mins }
    Show-AevDialog 'Wallboard settings' $body 'Save' {
        $s = $script:DialogState
        $script:Settings.AutoRefreshMin = $s.Mins[[math]::Max(0, $s.Refresh.SelectedIndex)]
        $script:Settings.TvDark = [bool]$s.Dark.IsChecked
        $script:Settings.TvBoards = @($s.Boxes | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
        Save-AevSettings; Hide-AevDialog; Show-Toast 'Wallboard settings saved' 'Good'
    }
}
$script:AutoRefreshTimer = [Windows.Threading.DispatcherTimer]::new()
$script:AutoRefreshTimer.Interval = [TimeSpan]::FromMinutes(1)
$script:AutoRefreshTimer.Add_Tick({
        try {
            $n = 0; try { $n = [int]$script:Settings.AutoRefreshMin } catch { }
            if ($n -le 0 -or -not $script:Model -or $script:Busy -or $script:DemoMode) { return }
            if ($Ui.DialogLayer.Visibility -eq 'Visible') { return }
            if (((Get-Date) - $script:Model.Collected).TotalMinutes -ge $n) { $script:AutoRefreshed = $true; Invoke-Refresh }
        } catch { }
    })
$script:AutoRefreshTimer.Start()

function Invoke-AfterModel {
    # Runs at the end of Show-Model: build the v1.4 pages and keep the wallboard current.
    try { Save-TenantName } catch { }
    foreach ($n in 'Actions', 'Insights', 'Portfolio') {
        try { $script:Pages[$n] = switch ($n) { 'Actions' { New-ActionsPage } 'Insights' { New-InsightsPage } 'Portfolio' { New-PortfolioPage } } }
        catch { Write-AevLog "Page '$n' failed: $($_.Exception.Message)`r`n$(Get-ErrorDetail $_)" }
    }
    try {
        if ($script:AutoRefreshed -and $script:TvWindow) { $script:AutoRefreshed = $false; $script:TvWindow.Close(); Show-TvMode }
        $script:AutoRefreshed = $false
    } catch { }
}
# ---- Admin tools: setup check, alert channels, branding, app registration, cloud runner ---------------
function New-CodeBox {
    param([string]$Text, [double]$Height = 260)
    $tb = [Windows.Controls.TextBox]::new()
    $tb.Text = $Text; $tb.IsReadOnly = $true; $tb.AcceptsReturn = $true; $tb.TextWrapping = 'NoWrap'; $tb.Height = $Height
    $tb.FontFamily = [Windows.Media.FontFamily]::new('Cascadia Mono, Consolas'); $tb.FontSize = 12
    $tb.VerticalScrollBarVisibility = 'Auto'; $tb.HorizontalScrollBarVisibility = 'Auto'; $tb.Margin = (New-Thickness 0 8 0 0)
    $tb
}
function Test-TcpPort {
    param([string]$HostName, [int]$Port = 443, [int]$TimeoutMs = 3000)
    $c = [Net.Sockets.TcpClient]::new()
    try { $ar = $c.BeginConnect($HostName, $Port, $null, $null); if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }; $c.EndConnect($ar); return $true }
    catch { return $false } finally { $c.Close() }
}
function Get-SetupChecks {
    $rows = New-Object System.Collections.Generic.List[object]
    $add = { param($Check, $Ok, $Detail, [string]$Fail = 'Gap') $rows.Add([pscustomobject]@{ Result = $(if ($Ok) { 'Pass' } else { $Fail }); Check = $Check; Detail = "$Detail" }) }
    & $add 'AEV version' $true "$AppVersion ($(if ($script:IsStore) { 'Microsoft Store' } elseif ($Host.Name -like '*PS2EXE*' -or -not $PSCommandPath) { 'AEV.exe' } else { 'AEV.ps1' }))"
    & $add 'PowerShell' ($PSVersionTable.PSVersion -ge [version]'5.1') "$($PSVersionTable.PSVersion) on $([Environment]::OSVersion.VersionString)"
    $pol = ''; try { $pol = "$(Get-ExecutionPolicy -Scope Process)" } catch { }
    & $add 'Scripts allowed for AEV' ($pol -in 'Bypass', 'Unrestricted', 'RemoteSigned') "Process execution policy: $pol" 'Review'
    $gm = @(Get-Module -ListAvailable -Name Microsoft.Graph.Authentication | Sort-Object Version -Descending)[0]
    & $add 'Microsoft Graph module' ([bool]$gm) $(if ($gm) { "Version $($gm.Version)" } else { 'Not installed. Restart AEV and choose Yes to install it.' })
    $am = @(Get-Module -ListAvailable -Name Az.Accounts | Sort-Object Version -Descending)[0]
    & $add 'Az.Accounts module (Azure view)' ([bool]$am) $(if ($am) { "Version $($am.Version)" } else { 'Not installed. AEV offers to install it when you connect Azure.' }) 'Review'
    $edge = $null; try { $edge = Get-EdgePath } catch { }
    $edgeBlock = $null; try { $edgeBlock = Get-EdgePdfPolicyBlock } catch { }
    & $add 'Microsoft Edge (PDF export)' ([bool]$edge -and -not $edgeBlock) $(if ($edgeBlock) { $edgeBlock } elseif ($edge) { 'Found' } else { 'Not found. PDF and board exports need Edge.' }) 'Review'
    $writable = $false; try { $probe = Join-Path $SettingsDir '.probe'; if (-not (Test-Path $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }; Set-Content -Path $probe -Value 'x'; Remove-Item $probe -Force; $writable = $true } catch { }
    & $add 'Settings folder writable' $writable $SettingsDir
    foreach ($h in @(@('login.microsoftonline.com', 'Microsoft sign-in'), @('graph.microsoft.com', 'Microsoft Graph'), @('management.azure.com', 'Azure Resource Manager'), @('api.github.com', 'Update check'))) {
        $ok = Test-TcpPort $h[0]
        & $add "Network: $($h[1])" $ok $(if ($ok) { "$($h[0]) reachable on 443" } else { "Cannot reach $($h[0]):443. Check your proxy or firewall." }) $(if ($h[0] -eq 'api.github.com' -or $h[0] -eq 'management.azure.com') { 'Review' } else { 'Gap' })
    }
    $ctx = $null; try { $ctx = Get-MgContext } catch { }
    if ($ctx) {
        $have = @($ctx.Scopes); $missing = @($Scopes | Where-Object { $have -notcontains $_ })
        & $add 'Signed in' $true "$($ctx.Account) in tenant $($ctx.TenantId)"
        & $add 'Read-only permissions granted' (-not $missing.Count) $(if ($missing.Count) { "Not granted: $($missing -join ', '). Those views show as data gaps." } else { "All $(@($Scopes).Count) read-only permissions are granted." }) 'Review'
    }
    else { & $add 'Signed in' $script:DemoMode $(if ($script:DemoMode) { 'Demo tenant (no sign-in)' } else { 'Not signed in yet' }) 'Review' }
    $rows.ToArray()
}
function Get-DiagnosticsText {
    param($Checks)
    $lines = @("AEV diagnostics  $(Get-Date -Format 's')", '')
    foreach ($c in $Checks) { $lines += ('[{0}] {1}: {2}' -f $c.Result, $c.Check, $c.Detail) }
    $lines += @('', 'Last log lines:')
    try { $log = Join-Path $env:LOCALAPPDATA 'AEV\aev.log'; if (Test-Path $log) { $lines += @(Get-Content -Path $log -Tail 40) } } catch { }
    $text = $lines -join "`r`n"
    # Redact anything that identifies the tenant or a person before it goes into a public issue.
    $text = [regex]::Replace($text, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', '<guid>')
    $text = [regex]::Replace($text, '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}', '<user>')
    $text = $text.Replace("$env:USERNAME", '<me>').Replace("$env:COMPUTERNAME", '<pc>')
    $text
}
function Show-SetupCheck {
    Show-Toast 'Checking your setup...' 'Info'; $Window.Dispatcher.Invoke([action] {}, 'Background')
    $checks = @(Get-SetupChecks)
    $body = [Windows.Controls.StackPanel]::new()
    $bad = @($checks | Where-Object { $_.Result -eq 'Gap' }).Count
    [void]$body.Children.Add((New-InfoBar $(if ($bad) { 'Bad' } else { 'Good' }) $(if ($bad) { "$bad thing(s) need fixing" } else { 'Everything AEV needs is in place' }) 'Copy the diagnostics and paste them into a GitHub issue if you need help. Tenant IDs, email addresses, your user name and PC name are removed.'))
    $sv = [Windows.Controls.ScrollViewer]::new(); $sv.MaxHeight = 360; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Margin = (New-Thickness 0 12 0 0)
    $t = New-MiniTable $checks @('Result', 'Check', 'Detail') 30 @{} @(0.6, 1.6, 2.6)
    try { $t.ColumnDefinitions[0].Width = [Windows.GridLength]::new(0.5, 'Star'); $t.ColumnDefinitions[2].Width = [Windows.GridLength]::new(2.2, 'Star') } catch { }
    $sv.Content = $t; [void]$body.Children.Add($sv)
    $script:DialogState = @{ Checks = $checks }
    Show-AevDialog 'Check my setup' $body 'Copy diagnostics' {
        try { [Windows.Clipboard]::SetText((Get-DiagnosticsText $script:DialogState.Checks)); Show-Toast 'Diagnostics copied (personal details removed)' 'Good' } catch { Show-Error $_ }
        return $false
    } 'Close'
}
function Show-AlertChannelsDialog {
    $w = $script:Settings.Webhooks
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'When a notification rule trips, AEV can also post a short alert to a channel. Paste an incoming webhook link. Alerts name the tenant and the rule (for example "New Global Administrator: Jane Doe"), so only use channels your admins can see.' 13 'TextSecondary' -Wrap))
    $fT = New-DialogField 'Microsoft Teams (Workflows "post to a channel when a webhook request is received")' "$($w.Teams)" ''
    $fS = New-DialogField 'Slack incoming webhook' "$($w.Slack)" ''
    $fG = New-DialogField 'Any other system (receives JSON: title, lines, text)' "$($w.Generic)" ''
    foreach ($f in $fT, $fS, $fG) { [void]$body.Children.Add($f.Panel) }
    [void]$body.Children.Add((New-Text 'Saving sends a test message to each channel. Scheduled reports (-Report) post to the same channels.' 12 'TextTertiary' -Wrap))
    $script:DialogState = @{ T = $fT.Box; S = $fS.Box; G = $fG.Box }
    Show-AevDialog 'Alert channels' $body 'Save and test' {
        $s = $script:DialogState
        foreach ($b in $s.T, $s.S, $s.G) { $u = $b.Text.Trim(); if ($u -and $u -notmatch '^https://') { Show-Toast 'Webhook links must start with https://' 'Warn'; return $false } }
        $script:Settings.Webhooks = @{ Teams = $s.T.Text.Trim(); Slack = $s.S.Text.Trim(); Generic = $s.G.Text.Trim() }
        Save-AevSettings; Hide-AevDialog
        $any = @($script:Settings.Webhooks.Values | Where-Object { $_ }).Count
        if (-not $any) { Show-Toast 'Alert channels cleared' 'Info'; return }
        $sent = @(Send-AevWebhooks 'AEV test alert' @("This channel will receive alerts for $(if ($script:Model) { $script:Model.TenantName } else { 'your tenant' }).", 'You can change the rules under Settings > Notification rules.'))
        if ($sent.Count -eq $any) { Show-Toast "Test sent to $($sent -join ', ')" 'Good' } else { Show-Toast "Only $($sent.Count) of $any channel(s) accepted the test. See aev.log for the reason." 'Warn' }
    }
}
function Show-BrandDialog {
    $b = $script:Settings.Brand
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Put your own name, colour and logo at the top of exported reports, board summaries and shared dashboards. Useful for MSPs and for reports that go to leadership.' 13 'TextSecondary' -Wrap))
    $f1 = New-DialogField 'Organisation name' "$($b.Company)" ''
    $f2 = New-DialogField 'Accent colour (hex, for example #0F6CBD)' "$($b.Colour)" ''
    $f3 = New-DialogField 'Logo file (PNG, JPG or SVG, under 600 KB)' "$($b.LogoPath)" ''
    foreach ($f in $f1, $f2, $f3) { [void]$body.Children.Add($f.Panel) }
    $pick = New-ButtonWithIcon 0xE8E5 'Browse...' 'StandardButton'; $pick.HorizontalAlignment = 'Left'
    $pick.Add_Click({ $d = [Microsoft.Win32.OpenFileDialog]::new(); $d.Filter = 'Images (*.png;*.jpg;*.jpeg;*.svg)|*.png;*.jpg;*.jpeg;*.svg'; if ($d.ShowDialog($Window)) { $script:DialogState.Logo.Text = $d.FileName } })
    [void]$body.Children.Add($pick)
    $script:DialogState = @{ Company = $f1.Box; Colour = $f2.Box; Logo = $f3.Box }
    Show-AevDialog 'Report branding' $body 'Save' {
        $s = $script:DialogState
        $col = $s.Colour.Text.Trim()
        if ($col -and $col -notmatch '^#[0-9a-fA-F]{6}$') { Show-Toast 'Use a six-digit hex colour such as #0F6CBD.' 'Warn'; return $false }
        $logo = $s.Logo.Text.Trim().Trim('"')
        if ($logo -and -not (Test-Path -LiteralPath $logo)) { Show-Toast 'That logo file was not found.' 'Warn'; return $false }
        $script:Settings.Brand = @{ Company = $s.Company.Text.Trim(); Colour = $col; LogoPath = $logo }
        Save-AevSettings; Hide-AevDialog; Show-Toast 'Branding saved. It appears on your next export.' 'Good'
    }
}
function Show-AppRegDialog {
    $scopeList = (@($Scopes) | ForEach-Object { "'$_'" }) -join ', '
    $code = @"
# Creates a single-tenant app registration for AEV with read-only delegated permissions only.
# Run this yourself in PowerShell as an Application Administrator or Global Administrator.
# AEV never runs it for you: AEV itself only ever reads.
Connect-MgGraph -Scopes 'Application.ReadWrite.All' -NoWelcome
`$graphAppId = '00000003-0000-0000-c000-000000000000'
`$sp = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/servicePrincipals(appId='`$graphAppId')?```$select=id,oauth2PermissionScopes"
`$want = @($scopeList)
`$access = @(foreach (`$s in `$want) { `$m = `$sp.oauth2PermissionScopes | Where-Object { `$_.value -eq `$s }; if (`$m) { @{ id = `$m.id; type = 'Scope' } } else { Write-Warning "Scope not found: `$s" } })
`$body = @{
    displayName            = 'AEV (read-only)'
    signInAudience         = 'AzureADMyOrg'
    isFallbackPublicClient = `$true
    publicClient           = @{ redirectUris = @('http://localhost') }
    requiredResourceAccess = @(@{ resourceAppId = `$graphAppId; resourceAccess = `$access })
}
`$app = Invoke-MgGraphRequest -Method POST -Uri 'https://graph.microsoft.com/v1.0/applications' -Body (`$body | ConvertTo-Json -Depth 6) -ContentType 'application/json'
# The Windows sign-in broker needs its own redirect URI, which includes the new client ID
`$redirect = @{ publicClient = @{ redirectUris = @('http://localhost', "ms-appx-web://Microsoft.AAD.BrokerPlugin/`$(`$app.appId)") } }
Invoke-MgGraphRequest -Method PATCH -Uri "https://graph.microsoft.com/v1.0/applications/`$(`$app.id)" -Body (`$redirect | ConvertTo-Json -Depth 4) -ContentType 'application/json' | Out-Null
"Created. Client ID: `$(`$app.appId)   Tenant ID: `$((Get-MgContext).TenantId)"
"Next: in the Entra admin centre open App registrations > 'AEV (read-only)' > API permissions and select Grant admin consent."
"Then in AEV open Settings, paste the Client ID and the Tenant ID, and sign in. AEV only uses the permissions you consent, so you can remove any you don't want first."
"To remove AEV's access later, delete the app registration 'AEV (read-only)' in the Entra admin centre."
"@
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Prefer not to consent to Microsoft''s shared Graph PowerShell app? This script creates your own app registration that can only read, and only in your tenant. You stay in control and can delete it at any time. AEV does not run it: copy it, read it, then run it yourself.' 13 'TextSecondary' -Wrap))
    [void]$body.Children.Add((New-CodeBox $code 280))
    $script:DialogState = @{ Text = $code }
    Show-AevDialog 'Read-only app registration' $body 'Copy script' { try { [Windows.Clipboard]::SetText($script:DialogState.Text); Show-Toast 'Script copied' 'Good' } catch { Show-Error $_ }; return $false } 'Close'
}
function Show-CloudRunnerDialog {
    $runbook = @"
# AEV scheduled report as an Azure Automation runbook (PowerShell 5.1 or 7.2 runtime). Experimental.
# One-off set-up:
#   1. Create an Automation account and turn on its system-assigned managed identity.
#   2. Add the Microsoft.Graph.Authentication module to the account (Modules > Add from gallery).
#   3. Grant the managed identity the read-only Graph application permissions AEV needs
#      (docs/PERMISSIONS.md lists them) and the Reader role on your subscriptions.
#   4. Paste this runbook, publish it and link a schedule.
`$ErrorActionPreference = 'Stop'
`$work = Join-Path `$env:TEMP 'aev'; New-Item -ItemType Directory -Path `$work -Force | Out-Null
`$base = 'https://github.com/cloudwithusamah/AEV/releases/latest/download'
Invoke-WebRequest "`$base/AEV.ps1" -OutFile (Join-Path `$work 'AEV.ps1') -UseBasicParsing
Invoke-WebRequest "`$base/SHA256SUMS.txt" -OutFile (Join-Path `$work 'SHA256SUMS.txt') -UseBasicParsing
`$want = (Get-Content (Join-Path `$work 'SHA256SUMS.txt') | Where-Object { `$_ -match '\sAEV\.ps1\s*`$' }) -split '\s+' | Select-Object -First 1
if (`$want -and (Get-FileHash (Join-Path `$work 'AEV.ps1') -Algorithm SHA256).Hash -ne `$want.ToUpper()) { throw 'AEV.ps1 failed its checksum.' }
& (Join-Path `$work 'AEV.ps1') -Report -ManagedIdentity -AcceptTerms -Format Html,Board -OutputPath `$work ``
    -MailTo 'it-team@yourcompany.com' -MailFrom 'reports@yourcompany.com'
Get-ChildItem `$work -Filter *.html | ForEach-Object { Write-Output "Wrote `$(`$_.Name)" }
"@
    $body = [Windows.Controls.StackPanel]::new()
    [void]$body.Children.Add((New-Text 'Run AEV''s scheduled report in Azure so no PC has to stay on. It signs in with the Automation account''s managed identity (no secrets to store) using the new -ManagedIdentity switch. This is experimental: test it in a non-production Automation account first.' 13 'TextSecondary' -Wrap))
    [void]$body.Children.Add((New-CodeBox $runbook 290))
    [void]$body.Children.Add((New-Text 'By using -AcceptTerms in a runbook you accept the AEV Terms of Use on behalf of your organisation.' 12 'TextTertiary' -Wrap))
    $script:DialogState = @{ Text = $runbook }
    Show-AevDialog 'Run in Azure (experimental)' $body 'Copy runbook' { try { [Windows.Clipboard]::SetText($script:DialogState.Text); Show-Toast 'Runbook copied' 'Good' } catch { Show-Error $_ }; return $false } 'Close'
}

# ---- In-app update ----------------------------------------------------------------------------------
function Invoke-AevSelfUpdate {
    if ($script:IsStore) { try { Start-Process 'ms-windows-store://downloadsandupdates' } catch { Show-Toast 'Open the Microsoft Store and choose Downloads to update AEV.' 'Info' }; return }
    $msg = "AEV will close, download the latest release from GitHub, check its SHA256 checksum, install it to your profile (no admin rights) and reopen.`n`nIt uses the same installer as the one-line PowerShell install. Continue?"
    if ([Windows.MessageBox]::Show($Window, $msg, "$AppName - update", 'YesNo', 'Question') -ne 'Yes') { return }
    try {
        $cmd = "Write-Host 'Waiting for AEV to close...'; try { Wait-Process -Id $PID -Timeout 30 -ErrorAction SilentlyContinue } catch { }; [Net.ServicePointManager]::SecurityProtocol = 'Tls12'; Invoke-Expression (Invoke-RestMethod 'https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1'); Start-Sleep -Seconds 4"
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ('"{0}"' -f $cmd))
        $Window.Close()
    } catch { Show-Error $_ }
}

# ---- Command palette: actions in Ctrl+K, alongside search ---------------------------------------------
function Get-PaletteCommands {
    $cmds = New-Object System.Collections.Generic.List[object]
    $add = { param($Title, $Sub, $Run, [int]$Glyph = 0xE756) $cmds.Add([pscustomobject]@{ Title = $Title; Sub = $Sub; Command = $Run; Glyph = $Glyph }) }
    if ($script:Model) {
        foreach ($k in $PageIcons.Keys) { if ($script:Pages.ContainsKey($k)) { & $add "Go to $k" 'Page' ([scriptblock]::Create("Select-Page '" + ($k -replace "'", "''") + "'")) $PageIcons[$k] } }
        & $add 'Refresh now' 'Collect the latest data (F5)' { Invoke-Refresh }
        & $add 'Wallboard (TV mode)' 'Full-screen dashboards (F11)' { Show-TvMode }
        & $add 'Wallboard settings' 'Auto-refresh, boards to cycle, dark wallboard' { Show-TvSettingsDialog }
        & $add 'New dashboard' 'Build your own board from any widget' { Select-Page 'Dashboards'; Show-BoardBuilder }
        & $add 'Share dashboard as a web page' 'Interactive HTML anyone can open' { Export-DashboardHtml }
        & $add 'Expiring credentials report' 'Secrets and certificates only' { Export-CredentialReport }
        & $add 'Export action tracker' 'Owners, due dates and accepted risks as CSV' { Export-ActionTracker }
        & $add 'Export report' 'HTML, PDF, Excel, JSON, Markdown or board summary' { Show-ExportMenu }
        & $add 'Switch tenant' 'Saved tenants and sign-in' { Show-TenantMenu }
    }
    & $add 'Check my setup' 'Modules, permissions, network - and copy diagnostics' { Show-SetupCheck }
    & $add 'Alert channels' 'Teams, Slack and webhooks' { Show-AlertChannelsDialog }
    & $add 'Notification rules' 'What triggers an alert' { Show-NotifyDialog }
    & $add 'Report branding' 'Your name, colour and logo on exports' { Show-BrandDialog }
    & $add 'Ticket system' 'Where the Ticket button opens' { Show-TicketSettingsDialog }
    & $add 'Read-only app registration' 'Script to create your own least-privilege app' { Show-AppRegDialog }
    & $add 'Run in Azure' 'Azure Automation runbook for scheduled reports' { Show-CloudRunnerDialog }
    & $add 'Schedule a report' 'Windows Task Scheduler wizard' { Show-ScheduleDialog }
    & $add 'Update AEV' 'Install the latest release now' { Invoke-AevSelfUpdate }
    & $add 'Check for updates' 'Ask GitHub for the latest version' { Start-UpdateCheck -Manual; Show-Toast 'Checking for updates...' 'Info' }
    & $add 'Switch light / dark theme' 'Toggle the theme' { $Ui.BtnTheme.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) }
    $cmds.ToArray()
}
function Add-PaletteCommands {
    # Called by Update-GlobalSearch before data results: type ">" to list every command.
    param([string]$Query)
    $q = $Query.TrimStart('>').Trim()
    $listAll = $Query.StartsWith('>')
    if (-not $listAll -and $q.Length -lt 2) { return }
    $tokens = @($q -split '\s+' | Where-Object { $_ })
    $n = 0
    foreach ($c in (Get-PaletteCommands)) {
        $hay = "$($c.Title) $($c.Sub)".ToLowerInvariant(); $ok = $true
        foreach ($tk in $tokens) { if (-not $hay.Contains($tk)) { $ok = $false; break } }
        if (-not $ok) { continue }
        $item = [Windows.Controls.ListBoxItem]::new(); $item.Tag = $c
        $g = [Windows.Controls.DockPanel]::new()
        $ic = New-Glyph $c.Glyph 15 'Accent'; $ic.Width = 26; $ic.VerticalAlignment = 'Top'; $ic.Margin = (New-Thickness 0 2 0 0); [void]$g.Children.Add($ic)
        $lab = New-Text 'Command' 11.5 'TextTertiary'; [Windows.Controls.DockPanel]::SetDock($lab, 'Right'); $lab.Margin = (New-Thickness 10 2 0 0); [void]$g.Children.Add($lab)
        $sp = [Windows.Controls.StackPanel]::new(); [void]$sp.Children.Add((New-Text $c.Title 14 'TextPrimary')); [void]$sp.Children.Add((New-Text $c.Sub 12 'TextSecondary')); [void]$g.Children.Add($sp)
        $item.Content = $g
        [void]$Ui.SearchResults.Items.Add($item)
        $n++; if (-not $listAll -and $n -ge 6) { break }
    }
    if ($Ui.SearchResults.Items.Count) { $Ui.SearchResults.SelectedIndex = 0; $Ui.SearchHint.Text = 'Enter to run. Type > to see every command.' }
}

# ---------------------------------------------------------------------------------------------
# Sign-in and collection
# ---------------------------------------------------------------------------------------------
function Set-Busy {
    param([bool]$Busy)
    $script:Busy = $Busy
    $connected = [bool](Get-MgContext) -or [bool]$script:DemoMode
    $Ui.BtnSignIn.IsEnabled = -not $Busy
    try { $Ui.BtnDemo.IsEnabled = -not $Busy } catch { }
    $Ui.BtnSignOut.IsEnabled = -not $Busy
    $Ui.TopProgress.Visibility = $(if ($Busy -and $script:Model) { 'Visible' } else { 'Collapsed' })
    if ($Busy) {
        $spin = [Windows.Media.Animation.DoubleAnimation]::new(0, 360, ([Windows.Duration]::new([TimeSpan]::FromSeconds(0.9))))
        $spin.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $Ui.SpinnerRotate.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $spin)
        if (-not $script:Model) { Start-SkeletonPulse }
    }
    else {
        $Ui.SpinnerRotate.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
        Stop-SkeletonPulse
    }
    if (-not $connected -and -not $Busy) { $Ui.StatusText.Text = 'Not signed in' }
}

function Start-Collection {
    param([switch]$Demo)
    if ($Demo) { $script:DemoMode = $true }
    $ctx = $null; $missing = @()
    if (-not $script:DemoMode) {
        $ctx = Get-MgContext
        if (-not $ctx) { throw 'Not signed in.' }
        $missing = @($Scopes | Where-Object { $ctx.Scopes -notcontains $_ })
    }
    $script:CurInactive = [int](Get-AevSetting 'InactiveDays')
    $script:CurStale = [int](Get-AevSetting 'StaleDeviceDays')
    $script:CurCred = [int](Get-AevSetting 'CredentialExpiryDays')

    $cfg = @{
        Demo            = [bool]$script:DemoMode
        Delegated       = (-not $script:DemoMode -and "$($ctx.AuthType)" -eq 'Delegated')
        Token           = $(if ($script:DemoMode) { $null } else { Get-GraphToken })
        Account         = $(if ($script:DemoMode) { 'alex.morgan@harbourline.example' } else { $ctx.Account })
        Version         = $AppVersion
        InactiveDays    = $script:CurInactive
        StaleDeviceDays = $script:CurStale
        CredDays        = $script:CurCred
        Prices          = Get-AevPrices
        Currency        = "$($script:Settings.Currency)"
        BreakGlass      = "$($script:Settings.BreakGlass)"
        SnapshotDir     = $(if ($script:DemoMode) { $null } else { $HistoryDir })
        PluginDir       = $(if ($script:DemoMode) { $null } else { $PluginDir })
    }
    $script:Sync = [hashtable]::Synchronized(@{
            Status = 'Starting...'; Step = 0; Total = 28; Done = $false; Model = $null; Fatal = $null
            Errors = @{}; Notes = New-Object System.Collections.ArrayList
            SignInAvailable = $false; OwnersAvailable = $false
        })
    if ($missing.Count) { [void]$script:Sync.Notes.Add("These permissions were not granted, so related areas may be empty: $($missing -join ', '). An admin can grant consent and you can sign in again.") }

    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($CollectorScript.ToString()).AddArgument($script:Sync).AddArgument($cfg)
    $script:Job = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke() }

    Set-Busy $true
    if (-not $script:Model) {
        $Ui.LoadingBar.Value = 0
        $Ui.LoadingPct.Text = ''
        Initialize-Skeleton
        if (-not $Ui.NavFooter.SelectedItem) { Hide-AllViews; $Ui.LoadingView.Visibility = 'Visible' }
    }
    $script:Timer.Start()
}

function Stop-Collection {
    if ($script:Job) {
        try { $script:Job.PS.Stop() } catch { }
        try { $script:Job.PS.Dispose(); $script:Job.RS.Close(); $script:Job.RS.Dispose() } catch { }
        $script:Job = $null
    }
}

function Invoke-SignIn {
    if ($script:Busy) { return }
    if ($script:DemoMode) { Invoke-SignOut -Quiet }
    try {
        $Ui.StatusText.Text = 'Waiting for sign-in...'
        $Ui.BtnSignIn.IsEnabled = $false
        $Window.Dispatcher.Invoke([action] {}, 'Background')
        $t = Get-AevSetting 'TenantId'; $c = Get-AevSetting 'ClientId'
        Assert-AevTenantForClient $t $c
        $params = @{ Scopes = (Get-AevSignInScopes $c); NoWelcome = $true; ErrorAction = 'Stop' }
        if ($t) { $params['TenantId'] = $t }
        if ($c) { $params['ClientId'] = $c }
        try { Use-AevBrowserSignIn { Connect-MgGraph @params } }
        catch { $hint = Get-AevSignInHint "$($_.Exception.Message) $($_.ErrorDetails.Message)"; if ($hint) { throw "$($_.Exception.Message)`n`n$hint" } else { throw } }
        Start-Collection
    }
    catch { Set-Busy $false; Show-Error $_ }
}

function Invoke-Demo {
    if ($script:Busy) { return }
    try {
        if (Get-MgContext) { Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null }
        $script:AzureResult = $null
        Start-Collection -Demo
    }
    catch { Set-Busy $false; Show-Error $_ }
}

function Invoke-Refresh {
    if ($script:Busy) { return }
    if ($script:DemoMode) { try { Start-Collection -Demo } catch { Set-Busy $false; Show-Error $_ }; return }
    if (-not (Get-MgContext)) { Invoke-SignIn; return }
    try { Start-Collection } catch { Set-Busy $false; Show-Error $_ }
}

function Invoke-SignOut {
    param([switch]$Quiet)
    try {
        $wasDemo = [bool]$script:DemoMode
        $script:DemoMode = $false
        Stop-Collection
        $script:Timer.Stop()
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
        $script:Model = $null; $script:Pages = @{}; $script:PageSearch = @{}
        foreach ($k in $PageIcons.Keys) { $script:NavItems[$k].IsEnabled = ($k -eq 'Overview'); Set-NavBadge $k 0 }
        $Ui.TenantChip.Visibility = 'Collapsed'; $Ui.BtnSignOut.Visibility = 'Collapsed'; $Ui.BtnSearch.Visibility = 'Collapsed'
        $Ui.DemoBanner.Visibility = 'Collapsed'
        $script:SearchIndex = $null; $script:AzureResult = $null
        $script:SessionOverrides.Remove('TenantId'); $script:SessionOverrides.Remove('ClientId')
        Set-Busy $false
        $Ui.NavFooter.SelectedItem = $null
        if ($Ui.Nav.SelectedItem -eq $script:NavItems['Overview']) { Show-Page 'Overview' } else { Select-Page 'Overview' }
        if (-not $Quiet) { Show-Toast $(if ($wasDemo) { 'Left the demo' } else { 'Signed out' }) 'Info' }
    }
    catch { Show-Error $_ }
}

$script:Timer = [Windows.Threading.DispatcherTimer]::new()
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:Timer.Add_Tick({
        try {
            $s = $script:Sync
            if (-not $s) { $script:Timer.Stop(); return }
            $pct = [math]::Min(100, 100.0 * $s.Step / [math]::Max(1, $s.Total))
            $statusText = $s.Status
            if ($s.StepStarted) {
                $elapsed = ([datetime]::UtcNow - [datetime]$s.StepStarted).TotalSeconds
                if ($elapsed -ge 3) { $statusText = '{0} ({1:N0}s)' -f $statusText, $elapsed }
            }
            $Ui.LoadingStep.Text = $statusText
            $Ui.LoadingBar.Value = $pct
            $Ui.LoadingPct.Text = '{0:N0}%' -f $pct
            $Ui.TopProgress.Value = $pct
            $Ui.StatusText.Text = $statusText

            $finished = $s.Done -or ($script:Job -and $script:Job.Handle.IsCompleted)
            if (-not $finished) { return }

            $script:Timer.Stop()
            $streamErrors = ''
            if ($script:Job) { $streamErrors = ($script:Job.PS.Streams.Error | ForEach-Object { $_.ToString() }) -join "`n" }
            Stop-Collection
            Set-Busy $false

            if ($s.Model) {
                Show-Model $s.Model
                $gaps = @($s.Errors.Keys | Where-Object { $_ -ne 'Licence names' }).Count
                $Ui.StatusText.Text = "Refreshed $($s.Model.Collected.ToString('HH:mm'))" + $(if ($gaps) { "  $([char]0xB7)  $gaps data gap$(if ($gaps -ne 1) { 's' })" } else { '' })
                Show-Toast $(if ($s.Model.IsDemo) { 'Demo loaded - everything here is sample data' } else { "Loaded $($s.Model.TenantName)" }) 'Good'
                try { Invoke-NotifyRules $s.Model } catch { Write-AevLog "Notify rules: $($_.Exception.Message)" }
                if ($s.Model.IsDemo) {
                    if (-not $script:AzureBusy -and -not $script:AzureResult) { try { Start-AzureCollection -Token 'demo' -Demo } catch { } }
                }
                elseif ($script:Settings.AzureAutoConnect -and -not $script:AzureBusy) {
                    try { if (Get-Module -ListAvailable -Name Az.Accounts) { Start-AzTokenProcess } } catch { }
                }
            }
            else {
                $msg = if ($s.Fatal) { $s.Fatal } elseif ($streamErrors) { $streamErrors } else { 'Collection stopped unexpectedly.' }
                if (-not $script:Model) { Show-Page 'Overview' }
                Show-Error "Could not build the overview:`n$msg"
            }
        }
        catch { $script:Timer.Stop(); Set-Busy $false; Show-Error $_ }
    })

# ---------------------------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------------------------
$Ui.Nav.Add_SelectionChanged({
        if ($script:SuppressNav) { return }
        $it = $Ui.Nav.SelectedItem
        if ($it) {
            $script:SuppressNav = $true; $Ui.NavFooter.SelectedItem = $null; $script:SuppressNav = $false
            Show-Page ([string]$it.Tag)
        }
    })
$Ui.NavFooter.Add_SelectionChanged({
        if ($script:SuppressNav) { return }
        $it = $Ui.NavFooter.SelectedItem
        if ($it) {
            $script:SuppressNav = $true; $Ui.Nav.SelectedItem = $null; $script:SuppressNav = $false
            Show-Page ([string]$it.Tag)
        }
    })

$Ui.BtnSignIn.Add_Click({ Invoke-SignIn })
$Ui.BtnDemo.Add_Click({ Invoke-Demo })
$Ui.BtnScheduleReport.Add_Click({ try { Show-ScheduleDialog } catch { Show-Error $_ } })
$Ui.BtnNotifyRules.Add_Click({ try { Show-NotifyDialog } catch { Show-Error $_ } })
$Ui.BtnOpenChecks.Add_Click({ try { Open-ChecksFolder } catch { Show-Error $_ } })
$Ui.BtnRequiredTags.Add_Click({ try { Show-TagsDialog } catch { Show-Error $_ } })
$Ui.BtnDemoExit.Add_Click({ Invoke-SignOut })
$Ui.BtnDemoSignIn.Add_Click({ Invoke-SignIn })
$Ui.BtnLandingSettings.Add_Click({ Select-Page 'Settings' })
$Ui.BtnSignOut.Add_Click({ Invoke-SignOut })
$Ui.BtnNavToggle.Add_Click({
        $script:Settings.NavCollapsed = -not [bool]$script:Settings.NavCollapsed
        Set-NavCollapsed ([bool]$script:Settings.NavCollapsed)
        Save-AevSettings
    })
$Ui.BtnTheme.Add_Click({
        $script:Settings.Theme = $(if ($script:IsDark) { 'Light' } else { 'Dark' })
        Set-AevTheme; Save-AevSettings
        if ($script:Model) { Show-Model $script:Model }
    })
$Ui.SetTheme.Add_SelectionChanged({
        if ($script:LoadingSettings) { return }
        $script:Settings.Theme = @('System', 'Light', 'Dark')[$Ui.SetTheme.SelectedIndex]
        Set-AevTheme; Save-AevSettings
        if ($script:Model) {
            # Re-render pages in the background so badge contrast follows the theme; stay on Settings.
            $script:Pages = @{}
            Show-Model $script:Model
        }
    })
$Ui.BtnSaveSettings.Add_Click({ try { Save-SettingsFromView } catch { Show-Error $_ } })
$Ui.BtnEditPrices.Add_Click({ Initialize-PricesFile; Start-Process notepad.exe ('"{0}"' -f (Get-AevRealPath $PricesPath)) })
$Ui.BtnOpenHistory.Add_Click({
        if (-not (Test-Path $HistoryDir)) { New-Item -ItemType Directory -Path $HistoryDir -Force | Out-Null }
        Start-Process explorer.exe $HistoryDir
    })
$Ui.BtnClearHistory.Add_Click({
        $answer = [Windows.MessageBox]::Show($Window, 'Delete all saved snapshots on this PC? Change tracking and trends start again from the next refresh.', "$AppName - $AppFullName", 'YesNo', 'Warning')
        if ($answer -eq 'Yes') {
            try { if (Test-Path $HistoryDir) { Get-ChildItem -Path $HistoryDir -Recurse -Filter '*.json' | Remove-Item -Force }; Show-Toast 'History cleared' 'Good' } catch { Show-Error $_ }
        }
    })
$Ui.SetMica.Add_SelectionChanged({
        if ($script:LoadingSettings) { return }
        $script:Settings.UseMica = ($Ui.SetMica.SelectedIndex -eq 0)
        Save-AevSettings
        Show-Toast 'Mica setting saved. Restart AEV to apply it.' 'Info'
    })
$Ui.BtnOpenSettingsFolder.Add_Click({
        if (-not (Test-Path $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
        Start-Process explorer.exe $SettingsDir
    })
$Ui.BtnGitHub.Add_Click({ Start-Process $RepoUrl })
$Ui.BtnAzureBlog.Add_Click({ Start-Process 'https://azureblog.co.uk/aev/' })
$Ui.LinkAzureBlog.Add_RequestNavigate({ param($src, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
$Ui.BtnViewTerms.Add_Click({ try { [void](Show-TermsDialog -Owner $Window) } catch { Show-Error $_ } })
$Ui.BtnIssues.Add_Click({ Start-Process "$RepoUrl/issues" })

$Ui.BtnDetailsClose.Add_Click({ Hide-Details })
$Ui.DetailsScrim.Add_MouseLeftButtonDown({
        # Ignore the tail of the double-click that opened the drawer.
        if ($script:DetailsOpenedAt -and ([datetime]::UtcNow - $script:DetailsOpenedAt).TotalMilliseconds -lt 400) { return }
        Hide-Details
    })
$Ui.BtnDetailsOpen.Add_Click({ if ($Ui.BtnDetailsOpen.Tag) { Start-Process ([string]$Ui.BtnDetailsOpen.Tag) } })
$Ui.BtnDetailsCopy.Add_Click({
        if (-not $script:DetailsItem) { return }
        $lines = foreach ($p in $script:DetailsItem.PSObject.Properties) { if ($p.Name -notlike '_*') { "$($p.Name): $($p.Value)" } }
        [Windows.Clipboard]::SetText(($lines -join "`r`n"))
        Show-Toast 'Copied to clipboard' 'Good'
    })

$Ui.ToastClose.Add_Click({ $script:ToastTimer.Stop(); $Ui.Toast.Visibility = 'Collapsed' })
$Ui.ToastAction.Add_Click({
        $target = [string]$Ui.ToastAction.Tag
        $Ui.Toast.Visibility = 'Collapsed'
        if ($target -eq 'aev:update') { Invoke-AevSelfUpdate } elseif ($target) { Start-Process $target }
    })

# Window chrome
$Ui.BtnMin.Add_Click({ $Window.WindowState = 'Minimized' })
$Ui.BtnMax.Add_Click({ $Window.WindowState = $(if ($Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) })
$Ui.BtnClose.Add_Click({ $Window.Close() })
$Window.Add_StateChanged({
        if ($Window.WindowState -eq 'Maximized') {
            $r = [Windows.SystemParameters]::WindowResizeBorderThickness
            $Ui.RootBorder.Margin = (New-Thickness ($r.Left + 4) ($r.Top + 4) ($r.Right + 4) ($r.Bottom + 4))
            $Ui.RootBorder.BorderThickness = (New-Thickness 0 0 0 0)
            $Ui.BtnMax.Content = [string][char]0xE923; $Ui.BtnMax.ToolTip = 'Restore down'
        }
        else {
            $Ui.RootBorder.Margin = (New-Thickness 0 0 0 0)
            $Ui.RootBorder.BorderThickness = (New-Thickness 1 1 1 1)
            $Ui.BtnMax.Content = [string][char]0xE922; $Ui.BtnMax.ToolTip = 'Maximise'
        }
    })
$Window.Add_SourceInitialized({
        try {
            $hwnd = [Windows.Interop.WindowInteropHelper]::new($Window).Handle
            $script:Hwnd = $hwnd
            $pref = 2   # DWMWCP_ROUND
            [void][AevNative2]::DwmSetWindowAttribute($hwnd, 33, [ref]$pref, 4)
            $dm = [int]$script:IsDark
            [void][AevNative2]::DwmSetWindowAttribute($hwnd, 20, [ref]$dm, 4)
        } catch { }
        if ($script:MicaOn) {
            try {
                [Windows.Interop.HwndSource]::FromHwnd($script:Hwnd).CompositionTarget.BackgroundColor = [Windows.Media.Colors]::Transparent
                $r1 = [AevNative2]::ExtendFrameFully($script:Hwnd)
                $backdrop = 2   # DWMSBT_MAINWINDOW (Mica)
                $r2 = [AevNative2]::DwmSetWindowAttribute($script:Hwnd, 38, [ref]$backdrop, 4)
                if ($r1 -ne 0 -or $r2 -ne 0) { throw "DWM returned $r1 / $r2" }
                try { [AevNative2]::HideNativeCaptionButtons($script:Hwnd) } catch { }
            }
            catch {
                $script:MicaOn = $false
                try { [System.Windows.Shell.WindowChrome]::GetWindowChrome($Window).GlassFrameThickness = [Windows.Thickness]::new(0) } catch { }
                Set-AevTheme
            }
        }
    })

# Search, dialog, tenant, density and update events
$Ui.BtnSearch.Add_Click({ Show-GlobalSearch })
$Ui.SearchScrim.Add_MouseLeftButtonUp({ Hide-GlobalSearch })
$Ui.SearchBox.Add_TextChanged({ $script:SearchTimer.Stop(); $script:SearchTimer.Start() })
$Ui.SearchBox.Add_PreviewKeyDown({
        param($s, $e)
        $n = $Ui.SearchResults.Items.Count
        if ($e.Key -eq 'Down' -and $n) { $Ui.SearchResults.SelectedIndex = [math]::Min($n - 1, $Ui.SearchResults.SelectedIndex + 1); $Ui.SearchResults.ScrollIntoView($Ui.SearchResults.SelectedItem); $e.Handled = $true }
        elseif ($e.Key -eq 'Up' -and $n) { $Ui.SearchResults.SelectedIndex = [math]::Max(0, $Ui.SearchResults.SelectedIndex - 1); $Ui.SearchResults.ScrollIntoView($Ui.SearchResults.SelectedItem); $e.Handled = $true }
        elseif ($e.Key -eq 'Return') { $script:SearchTimer.Stop(); if (-not $n) { Update-GlobalSearch }; Open-SearchResult; $e.Handled = $true }
    })
$Ui.SearchResults.Add_MouseLeftButtonUp({ Open-SearchResult })
$Ui.DialogOk.Add_Click({
        try {
            $ok = $true
            if ($script:DialogOnOk) { $r = & $script:DialogOnOk; if ($r -eq $false) { $ok = $false } }
            if ($ok -and $Ui.DialogLayer.Visibility -eq 'Visible') { Hide-AevDialog }
        } catch { Show-Error $_ }
    })
$Ui.DialogCancel.Add_Click({ Hide-AevDialog })
$Ui.TenantChip.Add_Click({ Show-TenantMenu })
$Ui.SetDensity.Add_SelectionChanged({
        if ($script:LoadingSettings) { return }
        $script:Settings.Density = @('Comfortable', 'Compact')[$Ui.SetDensity.SelectedIndex]
        Save-AevSettings
        if ($script:Model) { $script:Pages = @{}; Show-Model $script:Model }
    })
$Ui.BtnCheckUpdates.Add_Click({ Start-UpdateCheck -Manual })

# Keyboard shortcuts: F5 refresh, Ctrl+K global search, Ctrl+F table search, Esc close
$Window.Add_PreviewKeyDown({
        param($s, $e)
        $ctrl = ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control)
        if ($e.Key -eq 'Escape' -and $Ui.DialogLayer.Visibility -eq 'Visible') { Hide-AevDialog; $e.Handled = $true; return }
        if ($e.Key -eq 'Escape' -and $Ui.SearchLayer.Visibility -eq 'Visible') { Hide-GlobalSearch; $e.Handled = $true; return }
        if ($e.Key -eq 'K' -and $ctrl) { Show-GlobalSearch; $e.Handled = $true; return }
        if ($Ui.DialogLayer.Visibility -eq 'Visible' -or $Ui.SearchLayer.Visibility -eq 'Visible') { return }
        if ($e.Key -eq 'F5') { Invoke-Refresh; $e.Handled = $true }
        elseif ($e.Key -eq 'F11' -and $script:Model) { Show-TvMode; $e.Handled = $true }
        elseif ($e.Key -eq 'D' -and $ctrl -and $script:Model) { Select-Page 'Dashboards'; $e.Handled = $true }
        elseif ($ctrl -and "$($e.Key)" -match '^D([1-9])$' -and $script:Model) {
            $names = @($PageIcons.Keys); $ix = [int]$Matches[1] - 1
            if ($ix -lt $names.Count) { Select-Page $names[$ix] }
            $e.Handled = $true
        }
        elseif ($e.Key -eq 'Escape' -and $Ui.DetailsLayer.Visibility -eq 'Visible') { Hide-Details; $e.Handled = $true }
        elseif ($e.Key -eq 'F' -and ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control)) {
            $box = $script:PageSearch[$script:CurrentPage]
            if ($box -and $Ui.PageHost.Visibility -eq 'Visible') { [void]$box.Focus(); $box.SelectAll() }
            $e.Handled = $true
        }
    })

$Window.Add_Closing({
        $script:Timer.Stop()
        Stop-Collection
    })

# ---------------------------------------------------------------------------------------------
# Self-test (-Demo -SelfTest): builds every page, board and dialog against the demo tenant and
# exits non-zero if anything throws. Used by CI so UI code is exercised before every release.
# ---------------------------------------------------------------------------------------------
$script:SelfTestFailures = New-Object System.Collections.Generic.List[string]
$script:SelfTestPassed = 0
function Test-AevStep {
    param([string]$Name, [scriptblock]$Body)
    try { $null = & $Body; $script:SelfTestPassed++ }
    catch { $script:SelfTestFailures.Add("$Name :: $($_.Exception.Message) :: $(Get-ErrorDetail $_)") }
    try { $Window.Dispatcher.Invoke([action] {}, 'Background') } catch { }
}
function Save-AevShot {
    # Self-test only: save a PNG of the window so a person can check how a page looks.
    param([string]$Name)
    if (-not $OutputPath) { return }
    try {
        for ($i = 0; $i -lt 16; $i++) { $Window.Dispatcher.Invoke([action] {}, 'Background'); Start-Sleep -Milliseconds 60 }
        $el = $Window.Content
        $w = [int]$el.ActualWidth; $h = [int]$el.ActualHeight
        if ($w -lt 10 -or $h -lt 10) { return }
        $bmp = [Windows.Media.Imaging.RenderTargetBitmap]::new($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
        $vis = [Windows.Media.DrawingVisual]::new(); $dc = $vis.RenderOpen()
        $dc.DrawRectangle((New-Brush $(if ($script:IsDark) { '#202020' } else { '#F3F3F3' })), $null, [Windows.Rect]::new(0, 0, $w, $h))
        $dc.DrawRectangle([Windows.Media.VisualBrush]::new($el), $null, [Windows.Rect]::new(0, 0, $w, $h)); $dc.Close()
        $bmp.Render($vis)
        $dir = Join-Path $OutputPath 'shots'; New-Item -ItemType Directory -Path $dir -Force | Out-Null
        if ($Name -like 'store-*') { $enc = [Windows.Media.Imaging.PngBitmapEncoder]::new(); $ext = 'png' } else { $enc = [Windows.Media.Imaging.JpegBitmapEncoder]::new(); $enc.QualityLevel = 82; $ext = 'jpg' }
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $fs = [IO.File]::Create((Join-Path $dir "$Name.$ext")); try { $enc.Save($fs) } finally { $fs.Dispose() }
    } catch { }
}
function Find-AevText {
    # Self-test only: first TextBlock under $Root whose text is $Text.
    param($Root, [string]$Text)
    if ($Root -is [Windows.Controls.TextBlock] -and $Root.Text -eq $Text) { return $Root }
    $n = 0; try { $n = [Windows.Media.VisualTreeHelper]::GetChildrenCount($Root) } catch { }
    for ($i = 0; $i -lt $n; $i++) { $f = Find-AevText ([Windows.Media.VisualTreeHelper]::GetChild($Root, $i)) $Text; if ($f) { return $f } }
    $null
}
function Invoke-AevSelfTest {
    try { $Window.WindowState = 'Normal'; $Window.Width = 1500; $Window.Height = 940 } catch { }
    Test-AevStep 'model loaded' { if (-not $script:Model) { throw 'no model' } }
    foreach ($k in $PageIcons.Keys) {
        Test-AevStep "page exists: $k" { if (-not $script:Pages.ContainsKey($k)) { throw 'page was not built' } }
        Test-AevStep "page shows: $k" { Show-Page $k; $Ui.PageHost.UpdateLayout() }
    }
    foreach ($n in 'Actions', 'Insights', 'Portfolio', 'Dashboards') { Test-AevStep "builds cleanly: $n" { $el = switch ($n) { 'Actions' { New-ActionsPage } 'Insights' { New-InsightsPage } 'Portfolio' { New-PortfolioPage } 'Dashboards' { New-DashboardsPage } }; $script:Pages[$n] = $el; if (-not $el) { throw 'returned nothing' } } }
    foreach ($b in @($DashBoards.Keys)) {
        $i = 0
        foreach ($w in @(& $DashBoards[$b].Widgets)) { $i++; $script:StW = $w; Test-AevStep "widget: $b / $($w[4])" { $w = $script:StW; $c = if ($w.Count -gt 8) { & $w[6] $w[8] } else { & $w[6] }; if (-not $c) { throw 'no content' } } }
        Test-AevStep "board: $b" { Switch-Dashboard $b; $Ui.PageHost.UpdateLayout() }
    }
    Test-AevStep 'insights: CA gaps' { $r = @(Get-CaGapRows); if (-not $r.Count) { throw 'no rows for the demo tenant' } }
    Test-AevStep 'insights: attack paths' { $null = @(Get-AttackPaths) }
    Test-AevStep 'insights: hygiene' { $r = @(Get-HygieneRows); if (-not $r.Count) { throw 'no rows for the demo tenant' } }
    Test-AevStep 'insights: licence optimiser' { $null = @(Get-LicenceOptimiser) }
    Test-AevStep 'insights: cost anomalies' { $null = @(Get-CostAnomalies) }
    Test-AevStep 'insights: sign-in map' { $null = New-SignInMap }
    Test-AevStep 'credentials report' { $h = ConvertTo-CredentialReportHtml $script:Model; if ($h -notmatch '</html>') { throw 'no html' } }
    Test-AevStep 'branding' { $script:Settings.Brand = @{ Company = 'Contoso'; Colour = '#0F6CBD'; LogoPath = '' }; $h = Add-AevBranding '<html><body><p>x</p></body></html>'; $script:Settings.Brand = @{ Company = ''; Colour = ''; LogoPath = '' }; if ($h -notmatch 'Contoso') { throw 'brand bar missing' } }
    Test-AevStep 'portfolio data' { $t = @(Get-PortfolioTenants); if ($t.Count -lt 2) { throw 'demo portfolio should have several tenants' } }
    Test-AevStep 'risk acceptance' {
        $f = @(Get-AllFindings | Where-Object { $_.Severity -eq 'High' })[0]; if (-not $f) { throw 'demo has no high finding' }
        $before = $script:Model.Health.High; $key = Get-FindingKey $f
        $script:Settings.Risk[$key] = @{ Reason = 'self-test'; Until = (Get-Date).AddDays(30).ToString('yyyy-MM-dd'); By = 'ci'; On = '' }
        Update-RiskAcceptance $script:Model
        $during = $script:Model.Health.High
        $script:Settings.Risk.Remove($key); Update-RiskAcceptance $script:Model
        if ($during -ne ($before - 1) -or $script:Model.Health.High -ne $before) { throw "high count went $before -> $during -> $($script:Model.Health.High)" }
    }
    Test-AevStep 'custom board' {
        $cat = Get-WidgetCatalogue; if ($cat.Count -lt 10) { throw 'catalogue too small' }
        $saved = $script:Settings.CustomBoards
        $script:Settings.CustomBoards = @([pscustomobject]@{ Name = 'Self test'; Items = @($cat.Keys | Select-Object -First 5) })
        Register-CustomBoards
        $g = New-DashBoardGrid 'Self test'; $n = $g.Children.Count
        $script:Settings.CustomBoards = $saved; Register-CustomBoards
        if ($n -lt 3) { throw "only $n widgets placed" }
    }
    Test-AevStep 'time range' { $script:Settings.DashRange = 7; $a = @(Get-DSeries 'HealthScore').Count; $script:Settings.DashRange = 0; $b = @(Get-DSeries 'HealthScore').Count; if ($a -gt $b -or $b -lt 2) { throw "7 days gave $a points, all history gave $b" } }
    Test-AevStep 'command palette' { $c = @(Get-PaletteCommands); if ($c.Count -lt 20) { throw 'too few commands' }; $Ui.SearchResults.Items.Clear(); Add-PaletteCommands '>'; if ($Ui.SearchResults.Items.Count -lt 20) { throw 'palette did not list commands' }; $Ui.SearchResults.Items.Clear() }
    Test-AevStep 'ticket text' { $t = Get-FindingTicketText (@(Get-AllFindings)[0]); if ($t.Length -lt 40) { throw 'ticket text too short' } }
    Test-AevStep 'diagnostics redaction' { $t = Get-DiagnosticsText @([pscustomobject]@{ Result = 'Pass'; Check = 'x'; Detail = 'someone@contoso.com 11111111-2222-3333-4444-555555555555' }); if ($t -match 'contoso\.com|11111111-2222') { throw 'personal details were not removed' } }
    foreach ($d in @(@('finding dialog', { Show-FindingDialog (@(Get-AllFindings)[0]) }), @('wallboard settings', { Show-TvSettingsDialog }), @('alert channels', { Show-AlertChannelsDialog }), @('branding dialog', { Show-BrandDialog }),
            @('app registration', { Show-AppRegDialog }), @('cloud runner', { Show-CloudRunnerDialog }), @('board builder', { Show-BoardBuilder }), @('ticket settings', { Show-TicketSettingsDialog }))) {
        $script:StD = $d[1]
        Test-AevStep "dialog: $($d[0])" { & $script:StD; if ($Ui.DialogLayer.Visibility -ne 'Visible') { throw 'dialog did not open' }; $Ui.DialogLayer.UpdateLayout(); Hide-AevDialog }
    }
    Test-AevStep 'wallboard opens' { Show-TvMode; if (-not $script:TvWindow) { throw 'wallboard did not open' }; $script:TvWindow.UpdateLayout(); $script:TvWindow.Close() }
    Test-AevStep 'shared dashboard html' { $h = ConvertTo-DashboardHtml $script:Model; if ($h -notmatch '</html>' -or $h -notmatch '<polyline' -or $h -notmatch 'data-s="High"') { throw 'dashboard page is missing tiles, trends or findings' } }
    Test-AevStep 'setup checks' { $c = @(Get-SetupChecks); if ($c.Count -lt 8) { throw 'too few checks' } }
    Test-AevStep 'dialog: setup check' { Show-SetupCheck; if ($Ui.DialogLayer.Visibility -ne 'Visible') { throw 'dialog did not open' }; Hide-AevDialog }
    Test-AevStep 'webhook payloads (no channels set)' { $r = @(Send-AevWebhooks 'x' @('y')); if ($r.Count) { throw 'sent with no channels configured' } }
    Test-AevStep 'compare and drift' { Show-Page 'Portfolio'; $script:PfB.SelectedIndex = 2; $script:PfBase.SelectedIndex = 1; if (-not $script:PfCompareHost.Content -or -not $script:PfDriftHost.Content) { throw 'compare or drift did not render' } }
    foreach ($pg in 'Overview', 'Actions', 'Insights', 'Portfolio') {
        Select-Page $pg; Show-Page $pg; Save-AevShot "page-$pg"
        try { $sv = $script:Pages[$pg]; if ($sv -is [Windows.Controls.ScrollViewer] ) { foreach ($off in $(if ($pg -eq 'Overview') { 560, 1120 } else { 800, 1600, 2400 })) { if ($sv.ScrollableHeight -ge ($off - 700)) { $sv.ScrollToVerticalOffset($off); Save-AevShot "page-$pg-$off" } }; $sv.ScrollToVerticalOffset(0) } } catch { }
    }
    Select-Page 'Dashboards'; Show-Page 'Dashboards'
    foreach ($b in 'Executive', 'Security', 'Cost', 'Trends') { Switch-Dashboard $b; Save-AevShot "board-$b" }
    try {
        Select-Page 'Insights'; Show-Page 'Insights'
        for ($i = 0; $i -lt 10; $i++) { $Window.Dispatcher.Invoke([action] {}, 'Background') }
        $t = Find-AevText $Window 'Where sign-ins come from'
        $sv = $script:Pages['Insights']
        if ($t -and $sv -is [Windows.Controls.ScrollViewer]) {
            $pt = $t.TranslatePoint([Windows.Point]::new(0, 0), $sv)
            $sv.ScrollToVerticalOffset($sv.VerticalOffset + $pt.Y - 20); Save-AevShot 'map-signins'
        }
    } catch { }
    try { Show-FindingDialog (@(Get-AllFindings)[0]); Save-AevShot 'dialog-finding'; Hide-AevDialog } catch { }
    try { Show-SetupCheck; Save-AevShot 'dialog-setup'; Hide-AevDialog } catch { }
    try { Show-GlobalSearch; $Ui.SearchBox.Text = '>'; Update-GlobalSearch; Save-AevShot 'palette'; Hide-GlobalSearch } catch { }
    if ($script:IsStore) {
        Test-AevStep 'store: modules ship in the package' {
            foreach ($mn in 'Microsoft.Graph.Authentication', 'Az.Accounts') {
                $mod = @(Get-Module -ListAvailable -Name $mn | Where-Object { $_.ModuleBase -like "$($script:BundledModules)*" })
                if (-not $mod.Count) { throw "$mn was not found under $($script:BundledModules)" }
            }
        }
        Test-AevStep 'store: Graph module loaded from the package' { $gm = Get-Module Microsoft.Graph.Authentication; if (-not $gm -or $gm.ModuleBase -notlike "$($script:BundledModules)*") { throw "loaded from $($gm.ModuleBase)" } }
        Test-AevStep 'store: no self-update' { Start-UpdateCheck -Manual; if ($Ui.UpdateText.Text -notlike '*Store*') { throw 'update check still runs' } }
        Test-AevStep 'store: settings are writable' { Save-AevSettings }
    }
    # full-size screenshots for the Store listing (only on a screen big enough to be worth it)
    try {
        if ([Windows.SystemParameters]::PrimaryScreenWidth -ge 1900) {
            $Ui.DemoBanner.Visibility = 'Collapsed'; $Window.WindowState = 'Maximized'
            $n = 0
            foreach ($shot in @(@('Overview', ''), @('Dashboards', 'Executive'), @('Actions', ''), @('Insights', ''), @('Portfolio', ''), @('Dashboards', 'Security'), @('Dashboards', 'Trends'))) {
                $n++; Select-Page $shot[0]; Show-Page $shot[0]; if ($shot[1]) { Switch-Dashboard $shot[1] }
                try { $Ui.Toast.Visibility = 'Collapsed' } catch { }
                Save-AevShot ("store-{0}-{1}" -f $n, $(if ($shot[1]) { $shot[1] } else { $shot[0] }).ToLower())
            }
            # pages are rebuilt on a theme change, exactly as the theme button does it
            $oldTheme = "$($script:Settings.Theme)"; $script:Settings.Theme = 'Dark'; Set-AevTheme
            $script:Pages = @{}; Show-Model $script:Model; $Ui.DemoBanner.Visibility = 'Collapsed'
            Select-Page 'Overview'; Show-Page 'Overview'; try { $Ui.Toast.Visibility = 'Collapsed' } catch { }; Save-AevShot 'store-8-overview-dark'
            Select-Page 'Dashboards'; Show-Page 'Dashboards'; Switch-Dashboard 'Executive'; Save-AevShot 'store-9-executive-dark'
            $script:Settings.Theme = $oldTheme; Set-AevTheme
            $script:Pages = @{}; Show-Model $script:Model
            $Window.WindowState = 'Normal'; $Ui.DemoBanner.Visibility = 'Visible'
        }
    } catch { Write-AevLog "Store screenshots: $($_.Exception.Message)" }
    Test-AevStep 'pdf export (Edge)' {
        if (-not (Get-EdgePath)) { return }
        $pp = Join-Path ([IO.Path]::GetTempPath()) "aev selftest $([guid]::NewGuid().ToString('N').Substring(0,6)).pdf"
        try {
            Export-AevPdf (Add-AevBranding (ConvertTo-AevReportHtml $script:Model)) $pp
            $hd = [IO.File]::ReadAllBytes($pp)[0..3]; if ([Text.Encoding]::ASCII.GetString($hd) -ne '%PDF') { throw 'not a PDF' }
            if ((Get-Item $pp).Length -lt 20000) { throw "PDF is suspiciously small ($((Get-Item $pp).Length) bytes)" }
        } finally { Remove-Item $pp -Force -ErrorAction SilentlyContinue }
    }
    Test-AevStep 'autopilot profile status' {
        $rows = @(Get-AnyRows $script:Model 'Autopilot')
        if (-not $rows.Count) { throw 'no Autopilot rows in the demo' }
        if (@($rows | Where-Object { $_.Profile -eq 'Unknown' -or $_.Profile -like '*unkown*' }).Count) { throw 'status not mapped to a friendly label' }
        $notAssigned = @($rows | Where-Object { $_.Profile -eq 'Not assigned' }).Count
        $f = @(Get-AllFindings | Where-Object { $_.Finding -like '*Autopilot device(s) have no deployment profile*' })
        if ($notAssigned -and -not $f.Count) { throw 'finding missing' }
        if ($f.Count -and "$($f[0].Finding)" -notmatch "^$notAssigned ") { throw "finding says '$($f[0].Finding)' but $notAssigned are not assigned" }
    }
    Test-AevStep 'report html' { $h = Add-AevBranding (ConvertTo-AevReportHtml $script:Model); if ($h -notmatch '</html>') { throw 'no html' } }
}
$script:SelfTestTimer = [Windows.Threading.DispatcherTimer]::new()
$script:SelfTestTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:SelfTestStart = [datetime]::Now
$script:SelfTestTimer.Add_Tick({
        try {
            $age = ([datetime]::Now - $script:SelfTestStart).TotalSeconds
            if ($age -gt 240) { $script:SelfTestTimer.Stop(); $script:SelfTestFailures.Add('Timed out waiting for the demo tenant to load'); $Window.Close(); return }
            if (-not $script:Model -or $script:Busy) { return }
            if ($script:AzureBusy -and $age -lt 90) { return }
            $script:SelfTestTimer.Stop()
            try { Invoke-AevSelfTest } catch { $script:SelfTestFailures.Add("Self-test crashed: $($_.Exception.Message) :: $(Get-ErrorDetail $_)") }
            $Window.Close()
        } catch { try { $script:SelfTestTimer.Stop(); $script:SelfTestFailures.Add("Self-test timer: $($_.Exception.Message)"); $Window.Close() } catch { } }
    })

# ---------------------------------------------------------------------------------------------
# AEV 2.0 interface: the same collector, drawn with HTML in WebView2 from the ui folder.
# The page talks to PowerShell only through WebView2 web messages (Invoke-AevUiMessage).
# -ClassicUI, a missing WebView2 runtime or a failed start falls back to the 1.x interface.
# ---------------------------------------------------------------------------------------------
$script:UiDir = Join-Path $script:AppDir 'ui'
$script:Wv2LibDirs = @((Join-Path $script:AppDir 'lib\webview2'), (Join-Path $env:LOCALAPPDATA 'AEV\lib\webview2'))
$script:V2Failed = $false
function Import-AevWebView2 {
    if ('Microsoft.Web.WebView2.Wpf.WebView2' -as [type]) { return $true }
    foreach ($d in $script:Wv2LibDirs) {
        $core = Join-Path $d 'Microsoft.Web.WebView2.Core.dll'; $wpf = Join-Path $d 'Microsoft.Web.WebView2.Wpf.dll'
        if (-not ((Test-Path $core) -and (Test-Path $wpf))) { continue }
        try {
            Add-Type -Path $core; Add-Type -Path $wpf
            $arch = if ([Environment]::Is64BitProcess) { 'win-x64' } else { 'win-x86' }
            $native = Join-Path $d "runtimes\$arch\native"
            if (Test-Path (Join-Path $native 'WebView2Loader.dll')) { [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($native) }
            return $true
        }
        catch { Write-AevLog "WebView2 could not be loaded from $d`: $($_.Exception.Message)" }
    }
    $false
}
function Test-AevV2 {
    if (-not (Test-Path (Join-Path $script:UiDir 'index.html'))) { return $false }
    if (-not (Import-AevWebView2)) { return $false }
    try { [bool][Microsoft.Web.WebView2.Core.CoreWebView2Environment]::GetAvailableBrowserVersionString() } catch { $false }
}
function Send-AevUi {
    param([hashtable]$Message)
    if ($script:V2Core) { $script:V2Core.PostWebMessageAsJson(($Message | ConvertTo-Json -Depth 6 -Compress)) }
}
function Send-AevUiModel {
    if (-not $script:Model -or -not $script:V2Core) { return }
    $data = Get-AevUiPayload $script:Model -Demo:([bool]$script:DemoMode)
    $data['portfolio'] = @(try { @(Get-PortfolioTenants) | ForEach-Object { [ordered]@{ name = "$($_.Name)"; tenantId = "$($_.TenantId)"; current = [bool]$_.Current; taken = $(if ($_.Taken) { ([datetime]$_.Taken).ToUniversalTime().ToString('o') } else { $null }); metrics = (ConvertTo-AevExportValue $_.Metrics); series = @($_.Series) } } } catch { })
    $data['schedules'] = @(try { @(Get-ScheduledTask -TaskPath '\AEV\' -ErrorAction Stop) | ForEach-Object { $i = $_ | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue; [ordered]@{ name = "$($_.TaskName)"; state = "$($_.State)"; next = $(if ($i.NextRunTime) { $i.NextRunTime.ToString('o') } else { $null }); last = $(if ($i.LastRunTime -and $i.LastRunTime.Year -gt 2000) { $i.LastRunTime.ToString('o') } else { $null }); result = $i.LastTaskResult; command = "$($_.Actions[0].Arguments)" } } } catch { })
    $data['azureBusy'] = [bool]$script:AzureBusy
    $script:V2Core.PostWebMessageAsJson('{"type":"model","data":' + ($data | ConvertTo-Json -Depth 12 -Compress) + '}')
}
function Stop-AevV2Collection {
    if ($script:V2Timer) { $script:V2Timer.Stop() }
    if ($script:Job) { try { $script:Job.PS.Stop() } catch { }; try { $script:Job.PS.Dispose(); $script:Job.RS.Close(); $script:Job.RS.Dispose() } catch { }; $script:Job = $null }
}
function Start-AevV2Collection {
    param([switch]$Demo)
    Stop-AevV2Collection
    $script:DemoMode = [bool]$Demo
    $ctx = $null
    if (-not $script:DemoMode) { $ctx = Get-MgContext; if (-not $ctx) { Send-AevUi @{ type = 'welcome' }; return } }
    $cfg = @{
        Demo = [bool]$script:DemoMode; Delegated = (-not $script:DemoMode -and "$($ctx.AuthType)" -eq 'Delegated')
        Token = $(if ($script:DemoMode) { $null } else { Get-GraphToken }); Account = $(if ($script:DemoMode) { 'alex.morgan@harbourline.example' } else { $ctx.Account }); Version = $AppVersion
        InactiveDays = [int](Get-AevSetting 'InactiveDays'); StaleDeviceDays = [int](Get-AevSetting 'StaleDeviceDays'); CredDays = [int](Get-AevSetting 'CredentialExpiryDays')
        Prices = Get-AevPrices; Currency = "$($script:Settings.Currency)"; BreakGlass = "$($script:Settings.BreakGlass)"
        SnapshotDir = $(if ($script:DemoMode) { $null } else { $HistoryDir }); PluginDir = $(if ($script:DemoMode) { $null } else { $PluginDir })
    }
    $script:Sync = [hashtable]::Synchronized(@{ Status = 'Starting...'; Step = 0; Total = 40; Done = $false; Model = $null; Fatal = $null; Errors = @{}; Notes = New-Object System.Collections.ArrayList; SignInAvailable = $false; OwnersAvailable = $false })
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'MTA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($CollectorScript.ToString()).AddArgument($script:Sync).AddArgument($cfg)
    $script:Job = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke() }
    if (-not $script:V2Timer) {
        $script:V2Timer = [Windows.Threading.DispatcherTimer]::new()
        $script:V2Timer.Interval = [TimeSpan]::FromMilliseconds(250)
        $script:V2Timer.Add_Tick({
                try {
                    $s = $script:Sync; if (-not $s) { $script:V2Timer.Stop(); return }
                    $pct = [int][math]::Min(100, 100.0 * $s.Step / [math]::Max(1, $s.Total))
                    $sig = "$($s.Status)|$pct"; if ($sig -ne $script:V2LastProgress) { $script:V2LastProgress = $sig; Send-AevUi @{ type = 'progress'; text = "$($s.Status)"; pct = $pct } }
                    if (-not $s.Done) { return }
                    $script:V2Timer.Stop()
                    try { $script:Job.PS.EndInvoke($script:Job.Handle) | Out-Null } catch { }
                    try { $script:Job.PS.Dispose(); $script:Job.RS.Close(); $script:Job.RS.Dispose() } catch { }
                    $script:Job = $null
                    if ($s.Fatal) { Send-AevUi @{ type = 'welcome'; error = "AEV could not read the estate: $($s.Fatal)" }; return }
                    $script:Model = $s.Model
                    try { Update-RiskAcceptance $script:Model } catch { }
                    if ($script:AzureResult -and -not $script:DemoMode) { try { Merge-AzureIntoModel } catch { } }
                    Send-AevUiModel
                    # Azure follows on its own: the demo estate straight away, a real one if the user connected before
                    if ($script:DemoMode) { $script:AzureResult = $null; try { Start-AzureCollection -Token 'demo' -Demo } catch { Write-AevLog "Demo Azure: $($_.Exception.Message)" } }
                    elseif ($script:Settings.AzureAutoConnect -and -not $script:AzureResult) { try { if (Get-Module -ListAvailable -Name Az.Accounts) { Start-AzTokenProcess } } catch { } }
                }
                catch { Write-AevLog "V2 timer: $($_.Exception.Message)"; $script:V2Timer.Stop() }
            })
    }
    $script:V2Timer.Start()
}
function Invoke-AevV2SignIn {
    if ($script:GraphModuleMissing) { Send-AevUi @{ type = 'welcome'; error = 'The Microsoft.Graph.Authentication module is not installed. Restart AEV and choose Yes to install it, or explore the demo.' }; return }
    $t = Get-AevSetting 'TenantId'; $c = Get-AevSetting 'ClientId'
    try {
        Assert-AevTenantForClient $t $c
        $params = @{ Scopes = (Get-AevSignInScopes $c); NoWelcome = $true; ErrorAction = 'Stop' }
        if ($t) { $params['TenantId'] = $t }
        if ($c) { $params['ClientId'] = $c }
        Send-AevUi @{ type = 'progress'; text = 'Waiting for you to sign in...'; pct = 0 }
        Use-AevBrowserSignIn { Connect-MgGraph @params }
    }
    catch {
        $hint = Get-AevSignInHint "$($_.Exception.Message) $($_.ErrorDetails.Message)"
        Send-AevUi @{ type = 'welcome'; error = "$($_.Exception.Message) $hint".Trim() }; return
    }
    Start-AevV2Collection
}
function Export-AevEvidencePack {
    # Cyber Essentials evidence pack: one page per control area with the result and the evidence AEV found.
    if (-not $script:Model) { return }
    $m = $script:Model
    $rows = Get-ModelSectionRows $m 'CyberEssentials'
    $areas = @($rows | ForEach-Object { $_.Area } | Select-Object -Unique)
    $body = foreach ($a in $areas) {
        $rs = @($rows | Where-Object { $_.Area -eq $a })
        "<section><h2>$(ConvertTo-HtmlText $a)</h2><table><tr><th>Requirement</th><th>Result</th><th>Evidence</th></tr>" + (($rs | ForEach-Object { "<tr><td>$(ConvertTo-HtmlText $_.Requirement)</td><td class='r-$($_.Result -replace ' ', '')'>$(ConvertTo-HtmlText $_.Result)</td><td>$(ConvertTo-HtmlText $_.Evidence)</td></tr>" }) -join '') + '</table></section>'
    }
    $html = "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><title>Cyber Essentials evidence - $(ConvertTo-HtmlText $m.TenantName)</title><style>body{font-family:'Segoe UI',sans-serif;margin:36px;color:#1b1b1b}h1{font-size:24px;margin:0}h2{font-size:16px;margin:24px 0 8px}.sub{color:#5c5c5c;margin:4px 0 20px}table{border-collapse:collapse;width:100%;font-size:12.5px}th,td{border-bottom:1px solid #e5e5e5;padding:7px 8px;text-align:left;vertical-align:top}th{color:#5c5c5c}.r-Pass{color:#0F7B0F;font-weight:600}.r-Fail{color:#C42B1C;font-weight:600}.r-Review{color:#9D5D00;font-weight:600}footer{margin-top:28px;color:#8a8a8a;font-size:11.5px}</style></head><body><h1>Cyber Essentials evidence pack</h1><div class='sub'>$(ConvertTo-HtmlText $m.TenantName) &middot; $($m.Collected.ToString('d MMMM yyyy, HH:mm'))</div>$($body -join '')<footer>Generated by AEV $AppVersion from read-only data. Evidence for a self-assessment, not a certificate.</footer></body></html>"
    $dlg = [Microsoft.Win32.SaveFileDialog]::new()
    $dlg.Filter = 'PDF document (*.pdf)|*.pdf'
    $dlg.FileName = 'AEV-{0}-cyber-essentials-{1}.pdf' -f (Get-SafeFileName $m.TenantName), (Get-Date -Format 'yyyyMMdd')
    if (-not $dlg.ShowDialog($script:V2Win)) { return }
    $html = Add-AevBranding $html
    try { Export-AevPdf $html $dlg.FileName }
    catch { $alt = [IO.Path]::ChangeExtension($dlg.FileName, '.html'); [IO.File]::WriteAllText($alt, $html, [Text.UTF8Encoding]::new($false)); Start-Process $alt }
    Send-AevUi @{ type = 'toast'; text = "Saved $([IO.Path]::GetFileName($dlg.FileName))" }
}
function Invoke-AevUiMessage {
    param([string]$Json)
    $m = $Json | ConvertFrom-Json
    switch ("$($m.type)") {
        'ready' {
            Set-AevV2Chrome "$($m.theme)"
            if ($script:Model) { Send-AevUiModel }
            elseif ($Demo) { Start-AevV2Collection -Demo }
            elseif (Get-MgContext) { Start-AevV2Collection }
            else { Send-AevUi @{ type = 'welcome' } }
        }
        'demo' { Start-AevV2Collection -Demo }
        'signIn' { Invoke-AevV2SignIn }
        'signOut' { Stop-AevV2Collection; Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null; $script:Model = $null; Send-AevUi @{ type = 'welcome' } }
        'refresh' { if ($script:DemoMode) { Start-AevV2Collection -Demo } elseif (Get-MgContext) { Start-AevV2Collection } else { Send-AevUi @{ type = 'welcome' } } }
        'window' {
            switch ("$($m.action)") {
                'drag' { try { [AevDrag]::Begin([Windows.Interop.WindowInteropHelper]::new($script:V2Win).Handle) } catch { try { $script:V2Win.DragMove() } catch { } } }
                'min' { $script:V2Win.WindowState = 'Minimized' }
                'max' { $script:V2Win.WindowState = $(if ($script:V2Win.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) }
                'close' { $script:V2Win.Close() }
            }
        }
        'openUrl' { if ("$($m.url)" -match '^https://[^\s"]+$') { Start-Process "$($m.url)" } }
        'openPortal' {
            $u = switch ("$($m.kind)") {
                'user' { "https://entra.microsoft.com/#view/Microsoft_AAD_UsersAndTenants/UserManagementMenuBlade/~/AllUsers/menuId/?search=$([uri]::EscapeDataString("$($m.upn)"))" }
                'device' { "https://intune.microsoft.com/#view/Microsoft_Intune_DeviceSettings/DevicesMenu/~/allDevices?search=$([uri]::EscapeDataString("$($m.name)"))" }
                'app' { if ($m.appId) { "https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationMenuBlade/~/Overview/appId/$($m.appId)" } else { 'https://entra.microsoft.com/#view/Microsoft_AAD_IAM/StartboardApplicationsMenuBlade/~/AppAppsPreview' } }
                default { 'https://entra.microsoft.com' }
            }
            Start-Process $u
        }
        'export' {
            $Window = $script:V2Win
            switch ("$($m.kind)") {
                'Credentials' { Export-CredentialReport }
                'EvidencePack' { Export-AevEvidencePack }
                default { if ("$($m.kind)" -in 'Html', 'Pdf', 'Xlsx', 'Board', 'Json', 'Md') { Export-Report "$($m.kind)" } }
            }
        }
        'saveFile' {
            $dlg = [Microsoft.Win32.SaveFileDialog]::new()
            $dlg.FileName = Get-SafeFileName ([IO.Path]::GetFileNameWithoutExtension("$($m.name)")); $dlg.DefaultExt = '.csv'
            $dlg.Filter = 'CSV file (*.csv)|*.csv'
            if ($dlg.ShowDialog($script:V2Win)) { [IO.File]::WriteAllText($dlg.FileName, "$($m.text)", [Text.UTF8Encoding]::new($true)); Send-AevUi @{ type = 'toast'; text = "Saved $([IO.Path]::GetFileName($dlg.FileName))" } }
        }
        'saveState' { try { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null; ($m.state | ConvertTo-Json -Depth 8) | Set-Content -Path (Join-Path $SettingsDir 'v2-state.json') -Encoding UTF8 } catch { } }
        'theme' { Set-AevV2Chrome "$($m.theme)"; $script:Settings.Theme = $(if ("$($m.theme)" -eq 'dark') { 'Dark' } else { 'Light' }); try { Save-AevSettings } catch { } }
        'tvMode' { $script:V2Win.WindowState = 'Maximized'; Send-AevUi @{ type = 'toast'; text = 'TV mode: press F11 or Esc to leave' } }
        'addTenant' { $Window = $script:V2Win; try { Show-OtherTenantDialog } catch { Write-AevLog "addTenant: $($_.Exception.Message)" } }
        'scheduleWizard' { $Window = $script:V2Win; try { Show-ScheduleDialog } catch { Write-AevLog "schedule: $($_.Exception.Message)" } }
        'classic' { $script:V2Failed = $true; $script:V2Win.Close() }
        'connectAzure' { $Window = $script:V2Win; Invoke-AzureConnect }
        'setAction' {
            $key = "$($m.key)"; if (-not $key) { return }
            if ($m.action) { $script:Settings.Actions[$key] = @{ Owner = "$($m.action.Owner)"; Due = "$($m.action.Due)"; Status = "$($m.action.Status)"; Ticket = "$($m.action.Ticket)"; Notes = "$($m.action.Notes)"; Finding = "$($m.action.Finding)"; Updated = (Get-Date).ToString('yyyy-MM-dd HH:mm') } }
            else { $script:Settings.Actions.Remove($key) }
            Save-AevSettings
        }
        'setRisk' {
            $key = "$($m.key)"; if (-not $key) { return }
            if ($m.risk) { $script:Settings.Risk[$key] = @{ Reason = "$($m.risk.Reason)"; Until = "$($m.risk.Until)"; By = "$env:USERNAME"; On = (Get-Date).ToString('yyyy-MM-dd'); Finding = "$($m.risk.Finding)" } }
            else { $script:Settings.Risk.Remove($key) }
            Save-AevSettings
            if ($script:Model) { Update-RiskAcceptance $script:Model; Send-AevUiModel }
        }
        'setSettings' {
            $v = $m.values
            foreach ($k in 'InactiveDays', 'StaleDeviceDays', 'CredentialExpiryDays') { if ($null -ne $v.$k -and [int]$v.$k -gt 0) { $script:Settings[$k] = [int]$v.$k } }
            foreach ($k in 'Currency', 'BreakGlass', 'RequiredTags', 'TicketUrl', 'TenantId', 'ClientId') { if ($null -ne $v.$k) { $script:Settings[$k] = "$($v.$k)".Trim() } }
            if ($null -ne $v.BrandCompany) { $script:Settings.Brand.Company = "$($v.BrandCompany)".Trim() }
            if ($null -ne $v.BrandColour) { $script:Settings.Brand.Colour = "$($v.BrandColour)".Trim() }
            if ($v.Notify) { foreach ($p in $v.Notify.PSObject.Properties) { $script:Settings.Notify[$p.Name] = $p.Value } }
            if ($v.Webhooks) { foreach ($p in $v.Webhooks.PSObject.Properties) { if ("$($p.Value)") { $script:Settings.Webhooks[$p.Name] = "$($p.Value)".Trim() } } }
            Save-AevSettings
            Send-AevUi @{ type = 'toast'; text = 'Settings saved. Thresholds apply at the next refresh.' }
        }
        'customChecks' { try { New-Item -ItemType Directory -Path $PluginDir -Force | Out-Null; Start-Process explorer.exe $PluginDir } catch { } }
        'openLog' { try { Start-Process notepad.exe (Join-Path $env:LOCALAPPDATA 'AEV\aev.log') } catch { } }
        'setupScript' { try { Start-Process 'https://github.com/cloudwithusamah/AEV/blob/main/docs/PERMISSIONS.md#use-your-own-app-registration' } catch { } }
        default { Write-AevLog "Unknown UI message: $($m.type)" }
    }
}
# The window behind the page: its colour shows in the resize border, so it follows the theme
function Set-AevV2Chrome {
    param([string]$Theme)
    if (-not $script:V2Win) { return }
    $hex = if ($Theme -eq 'dark') { '#0C0D10' } else { '#E9EBEF' }
    $script:V2Win.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($hex)
    try { $c = [System.Drawing.ColorTranslator]::FromHtml($hex); $script:V2View.DefaultBackgroundColor = $c } catch { }
}
function Show-AevV2Shell {
    Add-Type -AssemblyName System.Drawing
    $win = [Windows.Window]::new()
    $win.Title = "$AppName - $AppFullName"; $win.Width = 1480; $win.Height = 940; $win.MinWidth = 1024; $win.MinHeight = 640
    $win.WindowStartupLocation = 'CenterScreen'
    try { $win.Icon = $Window.Icon } catch { }
    $chrome = [System.Windows.Shell.WindowChrome]::new()
    $chrome.CaptionHeight = 0; $chrome.ResizeBorderThickness = [Windows.Thickness]::new(6); $chrome.GlassFrameThickness = [Windows.Thickness]::new(0); $chrome.UseAeroCaptionButtons = $false; $chrome.CornerRadius = [Windows.CornerRadius]::new(8)
    [System.Windows.Shell.WindowChrome]::SetWindowChrome($win, $chrome)
    $wv = [Microsoft.Web.WebView2.Wpf.WebView2]::new()
    $cp = [Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties]::new()
    $cp.UserDataFolder = Join-Path $env:LOCALAPPDATA 'AEV\WebView2'
    $wv.CreationProperties = $cp
    # WebView2 is a child window and would swallow the resize border, so it sits just inside it.
    # Maximised, a chrome-less window hangs over the screen edge by the same border, so the inset makes up for it.
    $wv.Margin = [Windows.Thickness]::new(6)
    $win.Add_StateChanged({ $script:V2View.Margin = $(if ($script:V2Win.WindowState -eq 'Maximized') { [Windows.SystemParameters]::WindowResizeBorderThickness } else { [Windows.Thickness]::new(6) }) })
    $win.Content = $wv
    $script:V2Win = $win; $script:V2View = $wv; $script:V2Core = $null
    Set-AevV2Chrome $(if ("$($script:Settings.Theme)" -eq 'Dark') { 'dark' } else { 'light' })
    $wv.Add_CoreWebView2InitializationCompleted({
            param($snd, $e)
            if (-not $e.IsSuccess) { Write-AevLog "WebView2 start failed: $($e.InitializationException.Message)"; $script:V2Failed = $true; $script:V2Win.Close(); return }
            $c = $script:V2View.CoreWebView2; $script:V2Core = $c
            $c.SetVirtualHostNameToFolderMapping('aev.app', $script:UiDir, [Microsoft.Web.WebView2.Core.CoreWebView2HostResourceAccessKind]::Deny)
            $dev = [bool]$env:AEV_DEVTOOLS
            $c.Settings.AreDevToolsEnabled = $dev; $c.Settings.AreDefaultContextMenusEnabled = $dev; $c.Settings.IsStatusBarEnabled = $false; $c.Settings.AreBrowserAcceleratorKeysEnabled = $dev
            $c.add_NewWindowRequested({ param($s2, $a) $a.Handled = $true; if ("$($a.Uri)" -match '^https://') { Start-Process "$($a.Uri)" } })
            $c.add_NavigationStarting({ param($s2, $a) if ("$($a.Uri)" -notlike 'https://aev.app/*') { $a.Cancel = $true; if ("$($a.Uri)" -match '^https://') { Start-Process "$($a.Uri)" } } })
            $c.add_WebMessageReceived({ param($s2, $a) try { Invoke-AevUiMessage $a.WebMessageAsJson } catch { Write-AevLog "UI message failed: $($_.Exception.Message)"; Send-AevUi @{ type = 'toast'; text = "Something went wrong: $($_.Exception.Message)" } } })
            $c.Navigate('https://aev.app/index.html')
        })
    $win.Add_Loaded({ [void]$script:V2View.EnsureCoreWebView2Async() })
    $win.Add_Closing({ Stop-AevV2Collection })
    [void]$win.ShowDialog()
}

if (-not $ClassicUI -and -not $SelfTest -and (Test-AevV2)) {
    # The classic helpers (Azure, exports, dialogs) report through these; while the 2.0 window is up they go to the page.
    $script:ClassicFns = @{}
    foreach ($fn in 'Show-Toast', 'Show-Error', 'Show-Model') { $script:ClassicFns[$fn] = (Get-Item "function:$fn" -ErrorAction SilentlyContinue).ScriptBlock }
    $script:V2Mode = $true
    function Show-Toast { param($Text, $Kind, $Action, $Arg) Send-AevUi @{ type = 'toast'; text = "$Text" } }
    function Show-Error { param($Err) $msg = if ($Err -is [System.Management.Automation.ErrorRecord]) { $Err.Exception.Message } else { "$Err" }; Write-AevLog $msg; Send-AevUi @{ type = 'error'; text = $msg } }
    function Show-Model { param($Model) Send-AevUiModel }
    Show-AevV2Shell
    if (-not $script:V2Failed) { return }
    # fall back to the classic interface with its own helpers
    $script:V2Mode = $false
    foreach ($fn in $script:ClassicFns.Keys) { if ($script:ClassicFns[$fn]) { Set-Item -Path "function:script:$fn" -Value $script:ClassicFns[$fn] } }
}

# ---------------------------------------------------------------------------------------------
# Start (classic 1.x interface)
# ---------------------------------------------------------------------------------------------
$script:PageTiles = @{}
$script:Hwnd = [IntPtr]::Zero
$script:MicaOn = $false
try {
    $build = [int](Get-ItemPropertyValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuild -ErrorAction Stop)
    if ($script:Settings.UseMica -and $build -ge 22621) {
        $script:MicaOn = $true
        [System.Windows.Shell.WindowChrome]::GetWindowChrome($Window).GlassFrameThickness = [Windows.Thickness]::new(-1)
    }
} catch { $script:MicaOn = $false }
Set-AevTheme
Set-NavCollapsed ([bool]$script:Settings.NavCollapsed)
$Ui.Nav.SelectedItem = $script:NavItems['Overview']
Show-Page 'Overview'
$Window.Add_ContentRendered({
        try { Start-UpdateCheck } catch { }
        if ($Demo) { try { Invoke-Demo } catch { Show-Error $_ } }
        if ($SelfTest) { $script:SelfTestStart = [datetime]::Now; $script:SelfTestTimer.Start() }
    })
[void]$Window.ShowDialog()
if ($SelfTest) {
    $lines = @("AEV $AppVersion self-test$(if ($script:IsStore) { ' (store edition)' }): $($script:SelfTestPassed) passed, $($script:SelfTestFailures.Count) failed") + @($script:SelfTestFailures | ForEach-Object { "FAIL  $_" })
    try { if ($OutputPath) { New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null; Set-Content -Path (Join-Path $OutputPath 'selftest.txt') -Value $lines -Encoding UTF8 } } catch { }
    $lines | ForEach-Object { [Console]::Out.WriteLine($_) }
    if ($script:SelfTestFailures.Count -or -not $script:SelfTestPassed) { exit 1 } else { exit 0 }
}
