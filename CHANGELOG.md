# Changelog

All notable changes to AEV are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and AEV uses [Semantic Versioning](https://semver.org/).

## [1.3.3] - 2026-12-03

### Added
- **Install with PowerShell.** `irm https://raw.githubusercontent.com/cloudwithusamah/AEV/main/install.ps1 | iex` downloads the latest release, verifies its SHA256 checksum, installs it for the current user and adds a Start menu shortcut. `-Script` installs AEV.ps1 instead of the exe, and `-Desktop` adds a desktop shortcut. Run it again to update.
- `AEV.ps1` released on its own is now included in `SHA256SUMS.txt`, and `install.ps1` is attached to each release.

### Fixed
- **No icon on AEV.exe.** Every size in the icon was PNG-compressed, which Windows Explorer often won't show for the small sizes it uses. The small sizes are now standard bitmaps, with PNG only at 256 px.
- **AEV.exe couldn't load the Microsoft Graph module** on PCs with Windows' default PowerShell execution policy ("... Microsoft.Graph.Authentication.psm1 cannot be loaded because running scripts is disabled on this system"). AEV now allows scripts for its own process only, which needs no admin rights and changes nothing on the PC, and passes the same setting to the Azure sign-in helper. If Group Policy enforces a stricter policy, AEV explains what to ask IT for instead of showing a raw error.

## [1.3.2] - 2026-12-03

### Fixed
- **Sign in** in `AEV.exe` still failed with "A window handle must be configured" for most people after 1.3.1 ([#5](https://github.com/cloudwithusamah/AEV/issues/5)). From Microsoft.Graph.Authentication 2.34.0, the Windows sign-in broker (WAM) is always used with the default Microsoft Graph Command Line Tools app, and the setting 1.3.1 relied on is ignored. AEV now gives the broker a window to attach to: a hidden console window owned by AEV's main window, the same set-up Windows Terminal and VS Code use. The Microsoft sign-in window opens over AEV.
- Clearer messages when sign-in fails because the organisation requires admin consent, and sign-in errors are now written to the log.

## [1.3.1] - 2026-12-01

### Fixed
- **Sign in** failed in `AEV.exe` with "InteractiveBrowserCredential authentication failed: A window handle must be configured" ([#5](https://github.com/cloudwithusamah/AEV/issues/5)). Recent versions of the Microsoft.Graph.Authentication module sign in through the Windows sign-in broker (WAM) by default, and WAM needs a parent window that the exe doesn't have. AEV now uses the normal browser sign-in for its own connection and puts your Graph sign-in setting back afterwards.

## [1.3.0] - 2026-11-28

### Added
- **Terms of Use on first run.** AEV now shows its terms the first time each person opens it, with a summary of the key points (read-only, stays on your PC, authorised use only, provided as is). The person must scroll to the end and tick the box before *Agree and continue* is enabled. *Decline* closes AEV. Acceptance is recorded in your settings with the date, the Windows account and the terms version. If the terms change, AEV asks again.
- **Settings > About > Terms of use** shows when you accepted and opens the terms at any time, with *Save a copy*.
- `-AcceptTerms` switch for scheduled `-Report` runs and managed deployments. Headless runs exit with code 3 if the terms haven't been accepted.
- AEV is now an azureblog.co.uk project: About page credit and link, publisher details in the terms and in the exe file properties.
- TERMS.md, PRIVACY.md, CODE_OF_CONDUCT.md, a feature request template, a pull request template and Dependabot for GitHub Actions.

### Changed
- The About page privacy text now mentions Azure Resource Manager and the optional update check.

## [1.2.1] - 2026-11-28

### Fixed
- **Connect to Azure** failed with "SharedTokenCacheCredential authentication unavailable. No accounts were found in the cache" when the PC had an old saved Azure sign-in whose token was no longer available (for example one made through the Windows sign-in broker, or one that had expired). AEV now detects this, clears the stale session and opens a fresh browser sign-in. It also skips listing every subscription during sign-in, so connecting is faster.
- Azure sign-in errors are now written to the log with a plain-English explanation in the message.

## [1.2.0] - 2026-11-28

### Added
- **Dashboards page:** six one-screen dashboards (Executive, Security, Identity, Endpoints, Cost, Infrastructure). Every widget scales to fit the window, so a whole dashboard is always visible without scrolling. Click any widget to jump to the detail page.
- **TV mode** (F11): a full-screen wallboard that cycles through every dashboard every 20 seconds, with a live clock and progress bar. Arrow keys switch, Space pauses, Esc exits.
- **Save dashboard as image** (PNG, high DPI) for slides and emails.
- **Motion and feedback:** numbers count up, bars grow, donuts and gauges pop in, cards lift with a soft shadow on hover, and status-by-area tiles open the right page.
- Overview hero with an accent gradient and quick actions (Open dashboards, TV mode).
- Keyboard shortcuts: Ctrl+D dashboards, Ctrl+1-9 jump to pages, F11 TV mode.

## [1.1.0] - 2026-11-28

### Added
- **Servers (Azure Arc):** patch installation history (30 days), servers with no recent installs, maintenance configurations and servers with no patch schedule, SQL Server support end dates and licence type.
- **Azure:** 6-month cost trend with month-end forecast, Azure Backup coverage and failed backups, reservations and savings plans (utilisation, expiry), Azure Policy compliance by assignment, Key Vault secret/certificate expiry and purge protection, tag hygiene against your required tags, NSG rules exposing management ports to the internet.
- **Security:** sign-in heatmap by hour and day, sign-ins by country, legacy authentication sign-ins.
- **Identity:** Conditional Access What If (pick a user, app, platform and client to see which policies apply), admin account hygiene, phishing-resistant MFA rollout by department, PIM activation history.
- **Users / Apps:** who invites guests, app consent settings and pending admin consent requests.
- **Devices:** Windows patch level by release, feature update profiles, BitLocker recovery keys not escrowed, Teams Rooms health.
- **Collaboration / Usage:** inbox rules forwarding externally, sensitivity labels and DLP alerts, Microsoft 365 Copilot adoption by department.
- **Benchmarks page:** 30+ CIS Microsoft 365 Foundations v4 controls scored from read-only data.
- **Compare snapshots:** pick any two refreshes and see every measure side by side.
- **Scheduled report wizard:** creates a Windows scheduled task for headless reports.
- **Custom checks:** drop `.ps1` plug-ins into `%APPDATA%\AEV\checks`; examples in `checks/`.
- **Board one-pager:** a single A4 page with RAG status by area, key measures, top priorities and changes (`-Format Board` or Export).
- **Notification rules:** Windows notifications and `[ALERT]` report emails when Secure Score drops, a Global Admin is added, new high findings appear and more.
- **Built-in demo tenant** (`-Demo`) covers every view, including Azure and Arc.
- `tests/Test-Demo.ps1` smoke test, CI demo run with report artifacts, release bundle with checksums, `docs/RELEASING.md`.

### Fixed
- The demo tenant loaded with no data (a licence-less sample user crashed the generator).
- `-Format` and `-MailTo` now accept comma-separated values, which is how Task Scheduler passes them.
- Report mode in the packaged exe writes to a log file instead of showing message boxes.

## [1.0.0] - 2026-11-28

### Added
- First public release.
- Views: Overview, Users, Licences, Security, Identity, Devices, Groups & Teams, Apps & SSO, Collaboration, Service Health, Usage & Storage, Azure (optional), Changes, Tenant.
- Homepage with health score dial, pinned tiles with sparklines and deltas, Secure Score trend, devices by platform, licence utilisation, top priorities and recent changes.
- 50+ automated health checks, each with why it matters, how to fix it, a Microsoft Learn link and a PowerShell starting point.
- MFA policy coverage gaps, break-glass account checks, authentication methods policy, risky OAuth consents and application permissions, stale and ownerless app registrations, guest lifecycle.
- Licence cost estimates and monthly savings from an editable price list.
- Change tracking and trends from local snapshots.
- Defender for Endpoint coverage and exposure, Intune app install failures, update rings and Autopilot.
- SharePoint/OneDrive sharing settings, licensed shared mailboxes, public and ownerless Teams.
- Optional Azure view: cost, VMs, Advisor, orphaned resources, Defender for Cloud.
- Servers view for Azure Arc: status, OS support dates, ESU licence status, missing critical/security updates, pending reboots, monitoring and Defender agent coverage, failed extensions, outdated agents, SQL Server instances.
- Built-in demo tenant (`-Demo` or **Explore the demo**): a fictional company with sample data across every view, including Azure and Arc, with no sign-in needed.
- Global search (Ctrl+K), saved views, column chooser, density, Copy as PowerShell, details drawer with portal deep links.
- Export to HTML, PDF and Excel; CSV per table.
- Multi-tenant switcher, headless report mode with app-only sign-in and email delivery, update check.
- Fluent / Windows 11 interface: Mica, light and dark themes, system accent colour, animations, skeleton loading.
