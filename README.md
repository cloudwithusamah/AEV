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

<p align="center">
  <img src="docs/screenshots/today.png" width="820" alt="The Today screen: the estate drawn as eight blocks of buildings, with red roofs for high-priority issues and the health score beside it"/>
</p>
<p align="center">
  <img src="docs/screenshots/sign-in-map.png" width="49%" alt="A world map of sign-ins, with refused attempts in red"/>
  <img src="docs/screenshots/reach.png" width="49%" alt="What an attacker could reach from one stolen account"/>
</p>
<p align="center">
  <img src="docs/screenshots/plan.png" width="49%" alt="The plan: fixes dragged into weeks with a forecast score"/>
  <img src="docs/screenshots/today-dark.png" width="49%" alt="The Today screen in dark"/>
</p>

---

## Why AEV?

Most IT teams answer "how healthy is our tenant?" by clicking through half a dozen admin portals. AEV does it in one sign-in:

- **One view of everything.** Entra ID, Microsoft 365, Intune, Defender and Service Health together.
- **Answers, not just data.** 50+ automated health checks flag what needs attention, and each one explains why it matters, how to fix it, and gives a PowerShell starting point.
- **Knows what changed.** Every refresh is compared with the last one: new Global Admins, new issues, Secure Score drops, and trends over time.
- **Read-only and private.** AEV uses your own sign-in with read-only Graph permissions, and [a test on every build](tests/Test-ReadOnly.ps1) fails if that ever stops being true. It runs entirely on your PC, with no server and no telemetry.
- **Zero infrastructure.** A PowerShell script or an `.exe`. Nothing to host and no agents to deploy.

## Features

Everything you see opens: click a number, a dot, a bar or a name to see what is behind it.

| | |
|---|---|
| **Today** | Your estate drawn as a place, with a red roof for each high-priority issue. The score, quick wins, what is running out and what changed. Rearrange it to suit you |
| **Fix list** | 75+ checks, each with why, how, PowerShell, an owner and a due date. Quick wins, a week-by-week plan with a forecast score, a fix pack to hand over, and what to tidy up |
| **Help desk** | "Why can't they sign in?" Type a name for the likely cause, what to say and what to put in the ticket. **Check whether an account is stolen** and what to do in order. Leavers, starters and comparing two people |
| **Estate map** | How people, roles, policies, groups and apps connect, what one stolen account could reach, and the routes an attacker could take with the best place to cut each one |
| **Boards** | Executive, Security, Cost and Devices, or build your own by drag and drop. Present mode for walls and calls |
| **People** | Everyone, admins ranked by exposure, MFA and the climb to passkeys, emergency accounts, guests to review |
| **Security** | Sign-in map with replay, sign-in flow, unusual sign-ins, **who Conditional Access really covers**, **policy impact before you turn it on**, What If, Secure Score and alerts |
| **Devices** | Compliance, patch level (hotpatch included), Defender coverage, Apple tokens, app installs, Autopilot, Teams Rooms |
| **Apps** | Risk ranking, expiring secrets and certificates, permissions, dormant apps |
| **Data and sharing** | Oversharing, Copilot readiness, SPF, DKIM and DMARC, mailboxes, labels, optional Exchange Online |
| **Licences and cost** | Waste, licences you pay for twice, renewals and a planner that shows the saving and what people would lose |
| **Azure and servers** (optional) | Cost and forecast, Advisor, exposure, backup, Key Vault, tags and policy, Azure Arc servers and patching |
| **Deadlines** | Your expiry dates, Microsoft's changes matched to what you have, and Windows end of support, as a list or a calendar |
| **Time machine** | Slide back to see what was fixed, what is new and who changed which setting |
| **Frameworks** | CIS, Cyber Essentials, CISA SCuBA and Zero Trust, with an evidence pack, and answers to the security questionnaires insurers and clients send. Add your own checks in [checks/](checks/) |
| **Ask** | "People in Finance without MFA". Worked out on your PC, with no AI service |
| **Toolbox** | 35 azureblog.co.uk tools, offline, filled in with your tenant where it helps |

Plus:
- **Reports**: board pack, as-built document and weekly summary in Word or PDF, plus HTML, Excel, CSV, Markdown and a stable JSON format for pipelines. **Scheduled**, with email and alerts to Teams, Slack or any webhook.
- **Snapshot to share**: the whole interface in one web file, with names hidden if you choose.
- **Hide names** for screenshots and calls. Light, dark, true black and high contrast.
- **Several tenants** side by side, for MSPs and groups.
- **The classic 1.x interface** is still there with `-ClassicUI`.

## Try the demo first

Watch the two-minute tour: [docs/media/AEV-demo.mp4](docs/media/AEV-demo.mp4).

No tenant handy, or want to see AEV before you consent to anything? Click **Explore the demo** on the start screen, or run:

```powershell
.\AEV.ps1 -Demo
```

The demo opens AEV on *Harbourline Group*, a fictional 420-person firm with realistic sample data in every view: users and guests, licences with waste, Conditional Access gaps, Secure Score history, Intune devices, risky app consents, service incidents, plus an Azure estate with 64 Arc servers. Change tracking and trends are pre-populated. No sign-in, no Graph module and no network calls are needed. Only the choices you make while you look around, such as notes and boards, are kept on your PC. `-Demo` also works with `-Report`, so you can see what the HTML, PDF and Excel reports look like.

## Download

### Microsoft Store (recommended)

**[Get AEV from the Microsoft Store](https://apps.microsoft.com/detail/9MXNKCJM8B5L)**, or search for "AEV" in the Store app.

This is the easiest way to run AEV. Microsoft signs it, so there is no SmartScreen warning, Windows keeps it up to date, and it includes the PowerShell modules it needs, so nothing is installed on first run. It is the same app as the GitHub download. The two editions keep their settings separately. See [docs/STORE.md](docs/STORE.md) for how the Store edition differs.

### From GitHub

**[Download the latest release](https://github.com/cloudwithusamah/AEV/releases/latest)** · [Watch the tour](https://www.youtube.com/watch?v=q52TcU0AYB4) · [Watch the deep dive](https://youtu.be/Q4u_OuHKCB4) · [Product page](https://azureblog.co.uk/aev/) and choose `AEV-<version>.zip`. Unzip the whole folder and run `AEV.exe`: the new interface lives in the `ui` and `lib` folders beside it. `AEV.exe` on its own opens the classic interface. `SHA256SUMS.txt` lets you check the files haven't been altered.

### Install with PowerShell

**One line (recommended).** Downloads the latest release zip, checks it against the release's SHA256 checksum, installs it for your account only (no admin rights) and adds a Start menu shortcut. Run it again at any time to update.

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

**Check a download** against the published checksums:

```powershell
(Invoke-WebRequest https://github.com/cloudwithusamah/AEV/releases/latest/download/SHA256SUMS.txt).Content
Get-FileHash .\AEV-*.zip -Algorithm SHA256
```

### Why does Windows warn me?

The [Microsoft Store version](https://apps.microsoft.com/detail/9MXNKCJM8B5L) is signed by Microsoft and never shows this. For the GitHub download, new apps without a code-signing reputation can show **"Windows protected your PC"** (Microsoft Defender SmartScreen). Select **More info > Run anyway**, or run `AEV.ps1` directly from PowerShell instead.

Free code signing for AEV's Windows releases is being set up through [SignPath.io](https://signpath.io), with a certificate from [SignPath Foundation](https://signpath.org). Once that's in place, `AEV.exe` will be signed and the warning will go away. See the [code signing policy](docs/CODE_SIGNING.md).

## Quick start

1. **Get it** from the [Microsoft Store](https://apps.microsoft.com/detail/9MXNKCJM8B5L), the one-line install, or the zip on the [latest release](https://github.com/cloudwithusamah/AEV/releases/latest).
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
- The 2.0 interface uses the Microsoft Edge WebView2 runtime, which is part of Windows 11 and comes with Edge on Windows 10.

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

Open **Settings** to change the look, thresholds, alerts, report branding, break-glass accounts and the ticket link. Command-line parameters override saved settings for that session.

Settings live in `%APPDATA%\AEV`, snapshots in `%LOCALAPPDATA%\AEV\history`. Nothing is uploaded anywhere.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| Ctrl+K | Search, or ask a question |
| Enter | Open the selected row or item |
| Esc | Close the panel, or leave present mode |
| Alt+Left | Back |
| F5 | Refresh |
| F11 | Present the Executive board |

## Publishing and releases

See [docs/RELEASING.md](docs/RELEASING.md). Tag `v*` and GitHub Actions builds `AEV.exe`, runs the demo smoke test and publishes the release with a zip bundle and checksums.

## Build the .exe

```powershell
.\build\Build-Exe.ps1
```

This produces `dist\AEV.exe` with the AEV icon, using [ps2exe](https://github.com/MScholtes/PS2EXE). Pushing a `v*` tag builds the exe and attaches it to a GitHub release automatically. Sign release binaries with a code-signing certificate to avoid SmartScreen and antivirus false positives.

## Ideas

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
