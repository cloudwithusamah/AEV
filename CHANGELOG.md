# Changelog

All notable changes to AEV are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and AEV uses [Semantic Versioning](https://semver.org/).

## [2.0.0] - 2027-01-15 (unreleased)

### Added
- **A new interface.** Your estate drawn as a place: eight areas as blocks of buildings, a red roof for each high-priority issue. Drawn with HTML in Microsoft Edge WebView2 inside the same app. Themes: light, dark, true black and high contrast, with a choice of accent colour. `-ClassicUI` (or a missing WebView2 runtime) opens the 1.x interface.
- **Everything opens.** Every number, dot, bar, row and name opens a side panel with what is behind it, and most things in the panel open too. Any panel can fill the window, and tables have a column picker.
- **Still read-only, and now tested for it.** An automatic check reads AEV's code on every build and fails if a write permission, a changing request or a changing command is ever added.
- **Estate map**: how people, roles, policies, groups and apps connect. **What one account can reach**: pick a person or app and see what an attacker would get. **Attack routes** drawn step by step, with the best place to cut each one.
- **Security**: a world map of sign-ins, unusual sign-ins (impossible travel, new countries, password guessing, odd hours), which departments Conditional Access really covers for each way of signing in, and **policy impact**: who a policy would touch, using sign-ins that already happened, before you turn it on.
- **People**: compare two people ("why can she open it and I can't?"), a leaver check that lists what is left behind with steps to copy, a starter check, guests to review, and admins ranked by exposure. Group membership and app access are read live, only when you open someone.
- **Where is this group used?** Policies, licences, apps, Intune and nested groups.
- **Fix list**: quick wins placed by work and effect, a **plan** you drag into weeks with a forecast score, and a **fix pack** with steps, PowerShell to read and run yourself, how to undo each fix and a change request.
- **Full pages** for every person, device, app and group: what stands out, a timeline, what they can reach and the Conditional Access policies that apply.
- **Boards** (Executive, Security, Cost, Devices or your own, by drag and drop) and a **present mode** for walls and calls (F11).
- **Ask in plain words**: "guests not seen for 90 days", "people in Finance without MFA". Worked out on your PC with no AI service, and it shows how it read the question. Pin answers to Today.
- **Time machine**: slide back through saved snapshots to see what was fixed, what is new and who changed what.
- **Help desk**: type a name and AEV works through what it knows (account, sign-ins, risk, MFA, policies, devices, mailbox, licence and Microsoft's own incidents), says the likely cause, what to tell the person and what to paste into the ticket. The leaver, starter and compare pages live here too.
- **Is this account stolen?** The evidence for and against, then what to do in order with commands to read and run yourself, and a Word record of what you did.
- **Emergency accounts**: whether each one is set up safely, and **the climb to passkeys**: where each person is, from no MFA to phishing-resistant.
- **Brief me**: the morning in a few full-screen cards. The score, what to do first, sign-ins to look at and what is running out.
- **Replay**: play the sign-ins AEV kept back on the map, hour by hour, and **Sign-in flow**: follow them from country to result.
- **Tidy up**: guests, devices, licences, disks and more that look finished with, and **Paying twice**: add-ons that someone's main licence already includes.
- **Security questionnaires**: AEV answers the questions insurers, auditors and clients ask most, shows its evidence, lets you edit each answer and saves it as Word or PDF.
- **Calendar** view of deadlines, with a file to add them to your own calendar. **Fleet**: every model you look after, how old they are and which give trouble.
- **Notes**: keep a note on any person, device, app or policy. Notes stay on your PC.
- **Better tables**: filter, group, sort or hide from any column heading, and select rows to copy, compare, export or turn into PowerShell.
- **Deadlines**: your own expiry dates, Microsoft's message centre matched to what you have, and Windows end-of-support dates, on one page.
- **Licence planner and Azure forecast**: try a change and see the saving and what people would lose, and where Azure spend is heading.
- **App risk ranking** by permissions, secrets, ownership and use.
- **Reports**: a board pack, an as-built document and a weekly summary, as Word or PDF.
- **Snapshot to share**: this whole interface in one web file, with people, devices, servers, sites, apps, addresses and domains swapped for made-up names if you choose.
- **Watch list**: star a person, device, app, group or policy and see on Today when it changes.
- **Hide names**: one button blurs people, devices and addresses for screenshots and calls.
- **Tenants side by side**, a first-run tour, and a Today page you can rearrange.
- **Config history** (TenantTrail, folded in): AEV saves Conditional Access, named locations, authentication strengths and methods, tenant and cross-tenant settings, compliance policies and device configurations at every refresh, compares them with the last copy, and shows what changed, who changed it (from the Entra and Intune audit logs) and whether it weakened or strengthened security. A change that weakens security is a finding.
- **Sign-in errors explained**: failed sign-ins grouped by AADSTS code with what each one means and what to do, on the People page and on every person's page.
- **Access settings**: named locations, authentication strengths, cross-tenant access and access reviews. New read-only permission: AccessReview.Read.All.
- **Exchange Online** (optional, needs the ExchangeOnlineManagement module): mail flow rules, connectors, mailbox forwarding, delegations, DKIM, automatic forwarding and the preset security policies, with findings.
- **Toolbox**: 35 azureblog.co.uk tools running offline. The Conditional Access matrix, secret expiry checker, dynamic group tester, SKU lookup, email security check and change request writer open pre-filled with the tenant's data; the change request writer can start from any finding.
- **Apple push certificate, ABM and VPP token expiry**, with findings when they expire or are within 30 days.
- **Licence renewal calendar** from directory subscriptions: renewals, trials ending, grace and suspended.
- **SPF, DKIM and DMARC** for every email domain, looked up with the PC's own DNS resolver.
- **Oversharing report**: Anyone and organisation-wide links on the first 50 sites, by site, with sensitive sites flagged. Needs `Sites.Read.All`.
- **Unused admin rights and dormant apps**: roles held by people who have not signed in for 90 days, eligible roles never activated, standing access to top-tier roles, and powerful apps with no sign-ins.
- **Copilot readiness score** from oversharing, sharing settings, sensitivity labels, stale accounts, licence targeting and guest access.
- **Frameworks**: checks mapped to Cyber Essentials, CISA SCuBA and Microsoft Zero Trust as well as CIS, with a Cyber Essentials evidence pack. Azure results update the Cyber Essentials firewall check and the Zero Trust infrastructure pillar once Azure is connected.
- Guidance (why, how and PowerShell) for nine more findings, so every finding now explains itself.
- JSON export schema 2 adds findings with guidance, snapshot history and the Conditional Access model.

### Changed
- **The one-line install and in-app update now bring the whole app.** They download the release zip (the program, the interface and the WebView2 files) instead of `AEV.exe` alone. If you download by hand, use the zip: `AEV.exe` on its own opens the classic interface.
- Counts read properly: "3 apps", not "3 app(s)".
- **The health score is on a curve.** It is 100 with nothing to fix and falls more slowly as issues pile up, so a busy tenant still moves when something is fixed instead of sitting at 0.

### Fixed
- **Hotpatched devices are no longer counted as behind on updates**. They sit on a lower build number than the standard update for the same month and are just as secure.
- Windows 11 26H2 and 26H1 are recognised by name.
- A snapshot taken with Azure or Exchange connected is no longer compared with one taken without them, so the time machine doesn't report changes that never happened.
- The health score could drop to 0 after Azure was added, because the merge used the old straight-line formula.
- The latest snapshot, the change list and the Health checks tile now include Azure findings once Azure has been read.
- App registration audience showed as "Azure ADMy Org"; it now reads Single tenant, Multitenant and so on.
- Demo: Azure cost and Key Vault data were empty because one demo route matched every subscription call.

## [1.4.9] - 2026-12-20

### Added
- **JSON and Markdown export** ([#21](https://github.com/cloudwithusamah/AEV/issues/21)). Both are in the app's Export menu and available headless as `-Format Json` and `-Format Md`.
  - **JSON is now a stable, versioned format** (`"schema": "aev-export"`, `"schemaVersion": 1`) for pipelines, IaC tooling and your own reports. Tenant, collection time, AEV version and health score sit at the top, then every page and table AEV shows, each with a key, title, row count and any data gap. Internal fields are left out and dates are ISO 8601. New fields may be added in later versions, but existing ones won't be renamed or removed without a new schema version.
  - **Markdown** writes one document with a summary, a contents list and a table for every section, so it drops straight into a wiki, a repo or a client report.
  - `-Format JsonRaw` still writes AEV's internal model, as `-Format Json` did before, for anyone relying on it. Its structure can change between releases.

### Fixed
- **Conditional Access What If showed "Depends on sign-in location" for policies with no location condition** ([#26](https://github.com/cloudwithusamah/AEV/issues/26)). An empty location list was read as one blank location, so these policies were marked as depending on location instead of applying. Blank entries are now dropped, as for the other conditions.

Thanks to @peshke for reporting #26 with the cause and fix, and to @duffvader5 for the export request.

## [1.4.8] - 2026-12-15

### Fixed
- **Conditional Access What If showed "Platform not in scope" for policies with no platform condition** ([#23](https://github.com/cloudwithusamah/AEV/issues/23)). An empty platform condition was read as a list with one blank entry, so the policy looked limited to specific platforms and users it protects were shown as unprotected. Blank entries are now dropped from the platform, app and client app lists.
- **The "No MFA registered" attack path never appeared for privileged users** ([#24](https://github.com/cloudwithusamah/AEV/issues/24)). MFA status is stored as Yes or No but was compared with a true/false value, so the check never matched. Admins known to have no MFA registered now show up as an attack path.

Thanks to @peshke for reporting both, with the cause and a fix.

## [1.4.7] - 2026-12-14

### Fixed
- **Your own app registration now signs in with only the permissions you consented.** AEV used to request its full list of 25 permissions at every sign-in, so a reduced, read-only app registration showed non-admin users an "Approval required" prompt they couldn't get past. With a custom client ID AEV now asks only for what an admin has already consented on that app, and anything left out shows under Data gaps, as the documentation describes. The default Microsoft Graph Command Line Tools sign-in is unchanged.
- **`MailboxSettings.Read` is no longer requested at an interactive sign-in.** It only works with app-only sign-in, which still uses it for the external forwarding check.
- **Single-tenant app registrations failed with `AADSTS50194` when the tenant was left blank.** A tenant ID is now required whenever a client ID is set: Settings won't save without one, sign-in explains what to add, and the hint no longer says to leave it blank.
- **The built-in app registration script missed the Windows sign-in broker redirect URI,** so sign-in failed with `AADSTS900971`. The script now adds both `http://localhost` and `ms-appx-web://Microsoft.AAD.BrokerPlugin/<client-id>`, and reminds you to grant admin consent.
- Common sign-in errors (`AADSTS50194`, `AADSTS900971`, `AADSTS50011`, `AADSTS7000218`) now come with a plain-English fix, and PERMISSIONS.md has a troubleshooting table and explains how to use a reduced permission set.

Thanks to the user who tested the Store version with a dedicated read-only app registration and reported all three.

## [1.4.6] - 2026-12-10

### Changed
- **The "Where sign-ins come from" map is easier to read.** Bubbles now sit on a world outline instead of a bare grid, and country names no longer print on top of each other: a label is only drawn where it won't cover another label or bubble, with red and amber countries and the largest bubbles labelled first. Every country still shows its numbers on hover.
- About 60 more countries can be placed on the map, so fewer end up under "Not plotted".

## [1.4.5] - 2026-12-10

### Fixed
- **SAML signing certificates showed "Unknown" with no expiry date.** Microsoft Graph often leaves an enterprise app's preferred signing certificate end date empty, so AEV had no date to show. AEV now reads the expiry from the signing certificate itself: the one matching the app's preferred signing thumbprint, or the latest signing certificate if it can't tell. Apps that still have no date are listed after the ones that do, so expiring certificates stay at the top. Thanks to the r/Intune user who reported it with a screenshot.
- **Defender coverage listed every Windows device as not onboarded on tenants without advanced hunting data.** Defender for Endpoint Plan 1 and Defender for Business don't provide the DeviceInfo table, so the query returned nothing and AEV read that as 0% coverage. An empty result now means coverage is unknown: the tile shows n/a and a note under Data gaps explains why. Devices are now matched to Intune by Entra device ID first and by name second, so renamed devices still match, and only devices Defender reports as onboarded count as covered. Thanks to the user who reported it and checked their tenant.

## [1.4.4] - 2026-12-08

### Fixed
- **Every Autopilot device was reported as having no deployment profile.** Microsoft Graph only returns a device's deployment profile status from its beta endpoint, and AEV read the stable one, so the status was always blank. AEV now reads beta (falling back to the stable endpoint if beta is unavailable), counts only devices that are definitely "not assigned", reports failed assignments separately, and shows readable labels such as "Assigned (sync state unknown)". The suggested PowerShell, which had the same problem because the Graph SDK cmdlet leaves the property out, now queries beta directly. Thanks to the user who reported it with a careful investigation.

## [1.4.3] - 2026-12-07

### Fixed
- **PDF export could fail with "Edge did not produce a PDF file"** ([#14](https://github.com/cloudwithusamah/AEV/issues/14)). AEV now has Edge write the PDF to a temporary folder and copies it into place, so a OneDrive, network or protected destination folder cannot stop it. If the first attempt fails it tries again without Edge's sandbox, which some security products block. If an organisation's Edge policy turns off headless mode or printing, AEV says so. And if a PDF still cannot be made, AEV saves the same report as a web page and opens it, ready to print to PDF, instead of leaving you with nothing. What Edge reported is written to the log, and "Check my setup" now flags the Edge policies.
- Scheduled PDF reports save the HTML report instead when a PDF cannot be made.
- The interface self-test now creates a real PDF on every build.

## [1.4.2] - 2026-12-03

### Fixed
- **Guest invitations always showed under Data gaps** ([#7](https://github.com/cloudwithusamah/AEV/issues/7)). AEV asked for 90 days of directory audit logs, but Entra ID keeps 30 (7 on the free tier) and rejects an older start date. It now asks for 30 days and falls back to the earliest date Entra allows. The sections are labelled "last 30 days".
- **Copilot usage always showed under Data gaps** ([#8](https://github.com/cloudwithusamah/AEV/issues/8)). Microsoft moved the Copilot usage report to a version that takes a 28-day period and rejects 30. AEV now asks for 28 days and falls back to 30 on tenants still on the old version.
- **Mail forwarding failed with "access denied" on interactive sign-in** ([#9](https://github.com/cloudwithusamah/AEV/issues/9)). Microsoft Graph only lets a signed-in person read their own inbox rules, even as a Global Administrator, so this check can only run with app-only sign-in. AEV now skips it on interactive sign-in and says why in a note, instead of reporting a failure. The External forwarding tile and CIS 6.2.1 show "n/a" rather than a misleading zero. README and docs/PERMISSIONS.md say so too.

Thanks to livewire-it on GitHub for three precise reports.

## [1.4.1] - 2026-12-03

### Added
- **Microsoft Store edition.** The same app, packaged for the Store: installed and updated by Windows, signed by Microsoft (no SmartScreen warning), and with the Microsoft Graph and Az.Accounts PowerShell modules inside the package, so it never downloads or installs anything at run time. In-app updating is switched off in this edition because the Store handles it. Scheduled reports use the `aev` command, which survives updates.
- A `Modules` folder beside AEV is now used automatically when present, which also helps on PCs that cannot reach the PowerShell Gallery.
- CI builds the Store package, installs it and runs the full interface self-test from inside the package on every change.

## [1.4.0] - 2026-12-03

The biggest release so far. Three new pages, live dashboards, and the features people asked for on Reddit and GitHub.

### Added
- **Actions page.** A remediation tracker for every high and medium finding: owner, due date, status, ticket reference and notes, with overdue items first. Export it as CSV.
- **Accept a risk.** Give a reason and a review date and the finding stops counting against the health score. Accepted risks are listed in a risk register and come back automatically when the review date passes.
- **Ticket from a finding.** One click copies the finding, why it matters and how to fix it, and opens your ticket system (ServiceNow, Jira, Azure DevOps, GitHub or any link with `{title}` and `{body}`).
- **What changed.** A digest of changes since the previous refresh at the top of the Actions page.
- **Portfolio page (multi-tenant).** Every tenant you have opened in AEV on one screen: health, Secure Score, findings, MFA coverage, compliance, trend and when it was last refreshed. Compare any two tenants side by side, and measure the others against a baseline tenant to see drift.
- **Insights page.** Attack paths (weaknesses that combine into a route to admin rights), Conditional Access gap analysis against Microsoft's recommended templates, an identity hygiene score for every member, a licence optimiser with monthly and annual savings, Azure cost anomalies, and a map of where sign-ins come from.
- **Expiring credentials report.** App registration secrets and certificates, SAML signing certificates and Key Vault items in one report. Save it from Insights, or schedule it with `-Report -Only Credentials`.
- **Alerts to Teams, Slack or any webhook** when a notification rule trips, from the app and from scheduled reports.
- **Dashboards:** a Trends board, a time-range picker (7, 30, 90 days or all history), build your own boards from any widget, and share a self-contained interactive web page of the estate.
- **Live wallboard.** Auto-refresh every 15 minutes to 2 hours, choose which boards cycle, and an always-dark option for wall screens.
- **Command palette.** Ctrl+K now runs actions as well as searching. Type `>` to list every command.
- **Check my setup.** Tests modules, permissions, network and policy in one click, and copies diagnostics with tenant IDs, email addresses and your user name removed.
- **Read-only app registration.** Generates a script that creates your own single-tenant, read-only app, for organisations that will not consent to the shared Graph PowerShell app. AEV never runs it for you.
- **Run in Azure (experimental).** A `-ManagedIdentity` switch and a ready-made Azure Automation runbook for scheduled reports with no PC left on.
- **Report branding.** Your organisation's name, colour and logo on exported reports, board summaries and shared dashboards.
- **Update from inside AEV.** The update notice now has an *Update now* button that runs the checksum-verified installer.
- Screen reader names on navigation items and buttons.
- `-SelfTest`: builds every page, dashboard and dialog against the demo tenant. CI now runs it on every change, so interface code is exercised before each release.

### Changed
- **Overview rebuilt as a first screen.** The health score, the headline and a "Fix first" list sit at the top, followed by "Worth knowing" (money on unused licences, expiring secrets and certificates, attack paths, findings with no owner) and recent changes. Tiles now fill the full width and show the first six, with a button for the rest.
- **Health score is now a curve, not a straight line.** The old score took a fixed amount off for each finding and sat at 0 for any busy tenant, so fixing things changed nothing. It now falls more slowly the longer the list, which means every fix moves the number. Your score will change once after this update, and the trend line will show a step on that day.
- **Terms of Use 1.1.** The privacy section now covers alert webhooks, ticket links and in-app updates, which only run if you set them up or ask for them. AEV asks you to accept the new terms once.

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
