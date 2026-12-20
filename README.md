<div align="center">

<img src="assets/aev-256.png" width="112" alt="AEV logo"/>

# AEV - Azure Estate Viewer

**Your whole Microsoft cloud estate in one window.**
Identity, security, licences, devices, apps and service health, in a fast, native-feeling Windows app.

[![CI](https://github.com/cloudwithusamah/AEV/actions/workflows/ci.yml/badge.svg)](https://github.com/cloudwithusamah/AEV/actions/workflows/ci.yml)
![Platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D4)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE)
![License](https://img.shields.io/badge/license-MIT-green)
[![azureblog.co.uk](https://img.shields.io/badge/an-azureblog.co.uk%20project-0A5BD3)](https://azureblog.co.uk)

<a href="https://apps.microsoft.com/detail/9MXNKCJM8B5L"><img src="https://get.microsoft.com/images/en-us%20dark.svg" width="200" alt="Get it from Microsoft"/></a>

<sub>Created and maintained by Usamah Ali · <a href="https://azureblog.co.uk/aev/">azureblog.co.uk/aev</a></sub>

<a href="https://www.youtube.com/watch?v=q52TcU0AYB4"><img src="assets/video-poster.png" alt="Watch the 2-minute AEV tour on YouTube" width="820"></a>

<sub>▶ <a href="https://www.youtube.com/watch?v=q52TcU0AYB4">Watch the 2-minute tour on YouTube</a></sub>

<br/>

<a href="https://youtu.be/Q4u_OuHKCB4"><img src="assets/deep-dive-poster.jpg" alt="AEV: A Deep Dive, every feature explained, on YouTube" width="820"></a>

<sub>▶ <a href="https://youtu.be/Q4u_OuHKCB4">Watch the deep dive: every feature explained in 10 minutes</a></sub>

</div>

<!-- Screenshots: save docs/screenshots/overview-light.png and overview-dark.png after your first run, then remove this comment wrapper.
<p align="center">
  <img src="docs/screenshots/overview-light.png" width="49%" alt="AEV overview, light theme"/>
  <img src="docs/screenshots/overview-dark.png" width="49%" alt="AEV overview, dark theme"/>
</p>
-->

---

## Why AEV?

Most IT teams answer "how healthy is our tenant?" by clicking through half a dozen admin portals. AEV does it in one sign-in:

- **One view of everything.** Entra ID, Microsoft 365, Intune, Defender and Service Health together.
- **Answers, not just data.** 50+ automated health checks flag what needs attention, and each one explains why it matters, how to fix it, and gives a PowerShell starting point.
- **Knows what changed.** Every refresh is compared with the last one: new Global Admins, new issues, Secure Score drops, and trends over time.
- **Read-only and private.** AEV uses your own sign-in with read-only Graph permissions. It runs entirely on your PC, with no server and no telemetry.
- **Zero infrastructure.** A single PowerShell script, or a signed `.exe`. Nothing to host and no agents to deploy.
- **Feels like Windows.** Fluent design, light and dark themes, your accent colour, Windows 11 rounded corners.

## Features

| | |
|---|---|
| **Overview** | Personal homepage: health score dial, estate health summary, pinned tiles with sparklines and deltas, Secure Score trend, devices by platform, licence utilisation, top priorities, recent changes |
| **Users** | Members, guests, disabled, never signed in, inactive accounts, licensed-but-disabled accounts, guest lifecycle by organisation, unredeemed invitations |
| **Licences** | Purchased vs assigned per SKU, spare seats, licences wasted on disabled or inactive accounts, **estimated monthly savings** from your own price list |
| **Security** | Secure Score with trend and comparison to similar tenants, improvement actions ranked by points, Defender XDR alerts, risky users, **sign-in heatmap**, sign-ins by country, **legacy authentication** use |
| **Identity** | MFA registration, **MFA policy coverage gaps** (who no enabled CA policy protects), Conditional Access, break-glass account checks, authentication methods policy, privileged roles including PIM, **Conditional Access What If**, admin account hygiene, phishing-resistant MFA rollout, PIM activation history |
| **Devices** | Intune compliance, stale and unencrypted devices, Windows 10 to 11 by release, **Defender for Endpoint coverage and exposure**, app install failures, update rings, Autopilot, **patch level by release**, BitLocker keys not escrowed, Teams Rooms health |
| **Groups & Teams** | Group types, Teams, dynamic groups, ownerless Microsoft 365 groups |
| **Apps & SSO** | Expiring app secrets and certificates, SAML signing-certificate expiry, **risky OAuth consents and application permissions**, stale and ownerless app registrations |
| **Collaboration** | SharePoint/OneDrive external sharing, licensed shared mailboxes, mailboxes near quota, public and ownerless Teams, **mail forwarded externally** (scheduled reports with app-only sign-in), sensitivity labels, DLP alerts |
| **Service Health** | Open incidents and advisories, per-service status, Message centre deadlines |
| **Usage & Storage** | Active users per workload, mailbox, OneDrive and SharePoint storage, sites with no recent activity, **Microsoft 365 Copilot adoption** |
| **Azure** (optional) | Month-to-date cost, **6-month trend and forecast**, VMs stopped but still billed, Advisor, orphaned disks and IPs, Defender for Cloud, **Backup coverage**, **reservations and savings plans**, **Policy compliance**, **Key Vault expiry**, **tag hygiene**, **internet-exposed management ports** |
| **Servers** (optional) | Every **Azure Arc**-enabled server: connection status, OS and support end date, ESU licence status for 2012/2016, missing critical and security updates, pending reboots, **patch history and schedules**, Azure Monitor and Defender agent coverage, failed extensions, outdated agents, SQL Server instances with **support dates** |
| **Dashboards** | Six one-screen dashboards (Executive, Security, Identity, Endpoints, Cost, Infrastructure) that always fit the window, plus a full-screen **TV mode** wallboard that cycles through them |
| **Benchmarks** | 30+ CIS Microsoft 365 Foundations controls scored pass/fail from read-only data, plus your own custom checks |
| **Changes** | What changed since the last refresh, trend charts, and **compare any two snapshots** side by side |
| **Tenant** | Organisation details, domains, directory sync status |

Plus:
- **Global search** (`Ctrl+K`) across every user, device, group, app and policy AEV loaded.
- **Filter views, saved views, column chooser** and instant search on every table, plus compact or comfortable density.
- **Details drawer.** Double-click any row for the full record, with **Open in portal** deep links to Entra, Intune, Azure and the M365 admin centre.
- **Copy as PowerShell** on tables and findings: the Microsoft Graph SDK command that lists the same data.
- **Export** any table to CSV, or the whole estate to an **HTML report, a PDF, an Excel workbook** with every table as a sheet, **JSON** in a stable, versioned format for pipelines and IaC tooling, or **Markdown** for wikis and client reports.
- **Multi-tenant switcher** in the title bar for MSPs and multi-tenant organisations.
- **Actions:** a remediation tracker with owners, due dates and tickets, plus a risk register for findings you choose to accept.
- **Portfolio:** every tenant you manage on one screen, with side-by-side comparison and baseline drift.
- **Insights:** attack paths, Conditional Access gap analysis, identity hygiene scores, a licence optimiser, Azure cost anomalies and a sign-in map.
- **Alerts to Teams, Slack or any webhook**, and an expiring credentials report you can schedule on its own (`-Report -Only Credentials`).
- **Build your own dashboards**, pick a time range, share an interactive web page, and run a live auto-refreshing wallboard.
- **Command palette (Ctrl+K)**, a setup checker with redacted diagnostics, and a script to create your own read-only app registration.
- **Headless mode** for scheduled reports, with optional email delivery, plus a **scheduled report wizard** in Settings.
- **Board one-pager**: one A4 page with red/amber/green status per area, key measures and top priorities.
- **Notification rules**: a Windows notification (and `[ALERT]` emails) when Secure Score drops, a Global Admin appears, new high findings show up and more.
- **Custom checks**: drop your own `.ps1` checks into a folder and they appear alongside the built-in ones. See [checks/](checks/).
- Fluent design: Mica backdrop on Windows 11, light/dark themes following Windows, your accent colour, smooth animations, skeleton loading.
- Keyboard shortcuts: `Ctrl+K` search everything, `F5` refresh, `Ctrl+F` search the current table, `Esc` close, `Enter` open a row.

## Try the demo first

Watch the two-minute tour: [docs/media/AEV-demo.mp4](docs/media/AEV-demo.mp4).

No tenant handy, or want to see AEV before you consent to anything? Click **Explore the demo** on the start screen, or run:

```powershell
.\AEV.ps1 -Demo
```

The demo opens AEV on *Harbourline Group*, a fictional 420-person firm with realistic sample data in every view: users and guests, licences with waste, Conditional Access gaps, Secure Score history, Intune devices, risky app consents, service incidents, plus an Azure estate with 64 Arc servers. Change tracking and trends are pre-populated. No sign-in, no Graph module and no network calls are needed, and nothing is written to disk. `-Demo` also works with `-Report`, so you can see what the HTML, PDF and Excel reports look like.

## Download

### Microsoft Store (recommended)

**[Get AEV from the Microsoft Store](https://apps.microsoft.com/detail/9MXNKCJM8B5L)**, or search for "AEV" in the Store app.

This is the easiest way to run AEV. Microsoft signs it, so there is no SmartScreen warning, Windows keeps it up to date, and it includes the PowerShell modules it needs, so nothing is installed on first run. It is the same app as the GitHub download. The two editions keep their settings separately. See [docs/STORE.md](docs/STORE.md) for how the Store edition differs.

### From GitHub

**[Download the latest release](https://github.com/cloudwithusamah/AEV/releases/latest)** · [Watch the tour](https://www.youtube.com/watch?v=q52TcU0AYB4) · [Watch the deep dive](https://youtu.be/Q4u_OuHKCB4) · [Product page](https://azureblog.co.uk/aev/) and choose `AEV.exe` (or `AEV-<version>.zip`, which also includes the script, docs and sample checks). `SHA256SUMS.txt` lets you check the files haven't been altered.

### Install with PowerShell

**One line (recommended).** Downloads the latest `AEV.exe`, checks it against the release's SHA256 checksum, installs it for your account only (no admin rights) and adds a Start menu shortcut. Run it again at any time to update.

```powershell
irm https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1 | iex
```

Prefer to read it first? [`install.ps1`](install.ps1) is short. Download it, read it, then run it:

```powershell
irm https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1 -OutFile install.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Desktop
```

**Install the script instead of the exe.** No SmartScreen prompt, and you run exactly the code you can read on GitHub:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1))) -Script -Desktop
```

**Just download it.** The latest release always has the same download links:

```powershell
# The exe
Invoke-WebRequest https://github.com/cloudwithusamah/AEV/releases/latest/download/AEV.exe -OutFile AEV.exe
Unblock-File .\AEV.exe

# Or the script, run straight from PowerShell
Invoke-WebRequest https://github.com/cloudwithusamah/AEV/releases/latest/download/AEV.ps1 -OutFile AEV.ps1
powershell -ExecutionPolicy Bypass -File .\AEV.ps1

# Check a download against the published checksums
(Invoke-WebRequest https://github.com/cloudwithusamah/AEV/releases/latest/download/SHA256SUMS.txt).Content
(Get-FileHash .\AEV.exe -Algorithm SHA256).Hash
```

### Why does Windows warn me?

The [Microsoft Store version](https://apps.microsoft.com/detail/9MXNKCJM8B5L) is signed by Microsoft and never shows this. For the GitHub download, new apps without a code-signing reputation can show **"Windows protected your PC"** (Microsoft Defender SmartScreen). Select **More info > Run anyway**, or run `AEV.ps1` directly from PowerShell instead.

Free code signing for AEV's Windows releases is being set up through [SignPath.io](https://signpath.io), with a certificate from [SignPath Foundation](https://signpath.org). Once that's in place, `AEV.exe` will be signed and the warning will go away. See the [code signing policy](docs/CODE_SIGNING.md).

## Quick start

1. **Download** `AEV.exe` (or `AEV.ps1`) from the [latest release](https://github.com/cloudwithusamah/AEV/releases/latest).
2. **Run it.** If the `Microsoft.Graph.Authentication` module isn't installed, AEV offers to install it for your account (no admin rights needed).
3. **Sign in with Microsoft.** The first sign-in asks for consent to read-only permissions. If you're not an admin, see [Permissions](docs/PERMISSIONS.md).

```powershell
# Or run straight from source
.\AEV.ps1
.\AEV.ps1 -TenantId contoso.onmicrosoft.com -InactiveDays 60
```

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1 or PowerShell 7+
- An account with **Global Reader**, which covers almost everything. Areas your account can't read appear under *Data gaps* and the rest still loads.
- Some views need specific licences: last sign-in dates and MFA registration need Entra ID P1, risky users needs Entra ID P2, devices need Intune, Defender coverage needs Defender for Endpoint.
- Optional: the **Az.Accounts** module and Azure Reader for the Azure view (AEV offers to install it). Microsoft Edge for PDF export.

## Permissions and privacy

AEV requests **delegated, read-only** Microsoft Graph permissions only. It can't change anything in your tenant, and it can only see what the signed-in account can already see.

Data moves only between your PC and Microsoft (Graph, and Azure Resource Manager if you connect Azure). AEV has no backend, no telemetry and no analytics. It stores your settings (`%APPDATA%\AEV\settings.json`), snapshots and logs (`%LOCALAPPDATA%\AEV`), Microsoft's standard token caches and any exports you save. See **[PRIVACY.md](PRIVACY.md)**.

The full permission list, the reason for each one, and how to use your own app registration are in **[docs/PERMISSIONS.md](docs/PERMISSIONS.md)**.

## Health checks

AEV flags (among others):

- Directory sync stalled
- Admins or privileged role holders with no MFA method
- No Conditional Access policy requiring MFA for all users, or blocking legacy auth
- Global Administrator count outside 2-5
- Users at risk, unresolved high-severity alerts
- Secure Score below 50% or falling
- Licences on disabled or inactive accounts, SKUs nearly used up, subscriptions in warning
- Stale guests
- Non-compliant, stale, unencrypted or Windows 10 devices
- App secrets, certificates and SAML signing certificates expired or expiring
- Ownerless Microsoft 365 groups and Teams
- Open service incidents, Message centre action deadlines, mailboxes near quota

## Scheduled reports (headless mode)

Run AEV without the window to produce reports on a schedule:

```powershell
# Interactive sign-in, write HTML + PDF + Excel to a folder
.\AEV.ps1 -Report -Format Html,Pdf,Xlsx -OutputPath D:\Reports

# Unattended (Task Scheduler): app-only sign-in with a certificate, then email the report.
# Add -AcceptTerms if the terms haven't been accepted interactively for the account the task runs as.
.\AEV.ps1 -Report -TenantId <tenant-id> -ClientId <app-id> -CertificateThumbprint <thumbprint> `
    -Format Html,Pdf -MailTo it-leadership@contoso.com -MailFrom reports@contoso.com
```

Formats: `Html`, `Pdf` (uses Microsoft Edge), `Xlsx`, `Csv` (one file per table), `Json` (stable, versioned `aev-export` format for pipelines), `Md` (Markdown, every table in one document), `Board` and `JsonRaw` (AEV's internal model; can change between releases). Each run also saves a snapshot, so change tracking keeps working. For app-only setup see [docs/PERMISSIONS.md](docs/PERMISSIONS.md#unattended-reports-app-only).

## Settings

Open **Settings** in the app to change the theme, Mica, table density, thresholds, licence currency and prices, break-glass accounts, the local snapshot history, and an optional tenant ID or custom app registration. Command-line parameters override saved settings for that session.

Settings live in `%APPDATA%\AEV`, snapshots in `%LOCALAPPDATA%\AEV\history`. Nothing is uploaded anywhere.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| Ctrl+K | Search everything |
| Ctrl+D | Dashboards |
| Ctrl+1 to Ctrl+9 | Jump to a page |
| F11 | TV mode (Esc to exit, arrow keys to switch, Space to pause) |
| F5 | Refresh |
| Ctrl+F | Filter the current page |

## Publishing and releases

See [docs/RELEASING.md](docs/RELEASING.md). Tag `v*` and GitHub Actions builds `AEV.exe`, runs the demo smoke test and publishes the release with a zip bundle and checksums.

## Build the .exe

```powershell
.\build\Build-Exe.ps1
```

This produces `dist\AEV.exe` with the AEV icon, using [ps2exe](https://github.com/MScholtes/PS2EXE). Pushing a `v*` tag builds the exe and attaches it to a GitHub release automatically. Sign release binaries with a code-signing certificate to avoid SmartScreen and antivirus false positives.

## Roadmap

- [ ] Exchange Online PowerShell checks (external forwarding, mailbox auditing)
- [ ] Azure in headless reports
- [ ] Teams policy and meeting settings checks
- [ ] Custom checks (bring your own rules)
- [ ] Signed MSIX package and winget

Ideas and votes welcome in [Issues](https://github.com/cloudwithusamah/AEV/issues).

## How AEV is built

AEV was built with help from AI coding tools. Every health check is reviewed and tested against real tenants, the app only uses read-only permissions, and the full source is here so you can check exactly what it does before you run it.

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). For security issues, please follow [SECURITY.md](SECURITY.md).

## Code signing policy

Free code signing provided by [SignPath.io](https://signpath.io), certificate by [SignPath Foundation](https://signpath.org) (application in progress). Details: [docs/CODE_SIGNING.md](docs/CODE_SIGNING.md).

## Terms of use

The first time you open AEV it asks you to read and accept the **[Terms of Use](TERMS.md)**: authorised use only, read-only, your data stays on your PC, results are indicative, and the software is provided as is. Scheduled `-Report` runs need the terms accepted once interactively, or `-AcceptTerms` on the command line.

## Licence

[MIT](LICENSE). See also [TERMS.md](TERMS.md), [PRIVACY.md](PRIVACY.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

---

<sub>AEV is an <a href="https://azureblog.co.uk">azureblog.co.uk</a> project. It is independent and is not affiliated with, sponsored or endorsed by Microsoft. Microsoft, Azure, Microsoft Entra, Intune and Microsoft 365 are trademarks of the Microsoft group of companies. Portal deep links point to Microsoft's public portals and may change as Microsoft updates them.</sub>
