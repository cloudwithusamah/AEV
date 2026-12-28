# Microsoft Store listing for AEV

Everything to paste into Partner Center, in the order the submission asks for it.
Regenerate the images with `python store/make-assets.py`. Screenshots come from the
`aev-store-screenshots` artifact of the CI run.

## Product name

Reserve **AEV**. If it is taken, reserve **AEV Estate Viewer**.
Avoid a name that starts with "Azure" or "Microsoft": the Store rejects names that
suggest a Microsoft product. Naming the services AEV works with in the description is fine.

Whatever you reserve goes into `store/identity.json` as `DisplayName`, exactly as reserved.

## Pricing and availability

- Markets: all
- Visibility: Public audience
- Price: Free
- Free trial: not applicable

## Properties

- Category: **Developer tools** (second choice: Utilities & tools)
- Privacy policy URL: `https://github.com/cloudwithusamah/AEV/blob/main/PRIVACY.md`
- Website: `https://azureblog.co.uk/aev/`
- Support contact: `https://github.com/cloudwithusamah/AEV/issues`
- System requirements: none needed. If asked: Windows 10 version 1809 or later, 4 GB memory, keyboard and mouse.

## Age ratings

Answer "No" to every content question (no violence, no user-to-user communication, no purchases,
no location sharing, no unrestricted web access). The result should be the lowest rating (3+ / Everyone).

## Packages

Upload `AEV-<version>-store.msix` from the `aev-store-package` artifact.
Device families: Windows 10/11 Desktop only.

### Restricted capability: runFullTrust

Partner Center asks why the package uses `runFullTrust`. Paste:

> AEV is a classic Windows desktop (WPF) application packaged with MSIX. It needs runFullTrust
> because it is a full-trust desktop app: it hosts Windows PowerShell 5.1 in-process to call
> Microsoft Graph and Azure Resource Manager with the signed-in administrator's own account, and
> saves reports to folders the user chooses. It is read-only: it never changes anything in the
> tenant. It has no drivers, no services and no background tasks.

## Store listing (English, United Kingdom)

### Description

```
AEV shows your whole Microsoft cloud estate on one screen: Microsoft 365, Entra ID, Intune, Azure and Azure Arc servers. Sign in with your own admin account and in about a minute you have a health score, a short list of what to fix first, and dashboards you can put on a wall.

It is read-only. AEV never changes anything in your tenant. It runs on your PC, signs in as you, and your data stays on your machine. There is no AEV cloud service and no telemetry.

WHAT YOU GET

- Your estate drawn as a place. Each block is an area, and a red roof means something there needs you. Click anything to see what is behind it.
- A health score out of 100 and a plain-English list of what to fix first, with why it matters, how to fix it and a week-by-week plan.
- A map of how people, roles, policies and apps connect, what one stolen account could reach, and where to cut the route.
- Security: a world map of sign-ins, unusual sign-ins, who Conditional Access really covers, and who a new policy would affect before you turn it on.
- Help desk: type a name to see why they can't sign in and what to say, or check whether an account is stolen.
- People: compare two people, check a leaver, check a new starter, review guests.
- Devices: Intune compliance, Windows versions and patch levels, Defender coverage.
- Licences and Azure: what you pay for, what is unused, what you could save and where spend is heading.
- Apps: a risk ranking, and secrets and certificates about to expire.
- Security questionnaires answered from your own tenant, ready to edit and save as Word.
- Deadlines: your own expiry dates, Microsoft's changes and Windows end of support on one page.
- A time machine: slide back to see what changed and who changed it.
- Ask in plain words: "guests not seen for 90 days". It is worked out on your PC, with no AI service.
- Boards for a wall or a call, and reports in Word, PDF, Excel, HTML and JSON, on demand or on a schedule.
- 35 offline admin tools.

TRY IT WITHOUT SIGNING IN

AEV includes a complete fictional tenant. Choose "Explore the demo" on the first screen to see every page with sample data. No account needed.

WHO IT IS FOR

IT managers, heads of IT, Microsoft 365 and Azure administrators, security teams and managed service providers who want one honest view of the estate without building it themselves.

WHAT IT NEEDS

A Microsoft 365 or Azure tenant and an account that can read it (Global Reader is enough for almost everything). The first time you sign in, Microsoft asks you to consent to read-only permissions.

AEV is free and open source under the MIT licence. It is an independent project from azureblog.co.uk and is not affiliated with or endorsed by Microsoft.
```

### What's new in this version

```
A new AEV. Your estate drawn as a place you can click into, a side panel behind every number, a map of what one stolen account could reach, sign-ins on a world map, policy impact before you turn a policy on, a help desk page that says why someone can't sign in, a stolen account check, security questionnaires, a week-by-week plan, a time machine, questions in plain words, boards, Word reports and a snapshot you can share with names hidden. Still read-only. The 1.x interface is one click away in Settings.
```

### Product features (one per box)

```
Read-only: never changes anything in your tenant
Health score and a "fix first" list in about a minute
Microsoft 365, Entra ID, Intune, Azure and Arc servers in one place
Conditional Access gap analysis and attack paths
Expiring secrets, certificates and SAML signing certificates in one report
Licence optimiser with monthly and annual savings
A week-by-week plan with owners and a forecast score
Multi-tenant portfolio with comparison and drift
Boards for a wall or a call
Reports in Word, PDF, Excel, HTML and JSON, on demand or scheduled
Alerts to Teams, Slack or any webhook
Built-in demo tenant: explore everything without signing in
Runs locally: no cloud service, no telemetry
Free and open source (MIT)
```

### Short description

```
A read-only dashboard for your Microsoft 365, Entra ID, Intune and Azure estate. Health score, what to fix first, dashboards and reports. Runs locally, free and open source.
```

### Search terms (seven, one per box)

```
Microsoft 365 admin
Entra ID
Intune
Azure dashboard
tenant report
IT admin
security posture
```

### Copyright and trademark info

```
(c) 2026 Usamah Ali, azureblog.co.uk. MIT Licence. Microsoft, Microsoft 365, Azure, Entra and Intune are trademarks of the Microsoft group of companies. AEV is not affiliated with or endorsed by Microsoft.
```

### Additional licence terms

```
AEV is provided under the MIT Licence: https://github.com/cloudwithusamah/AEV/blob/main/LICENSE
Terms of use: https://github.com/cloudwithusamah/AEV/blob/main/TERMS.md
```

### Screenshots (upload in this order, with these captions)

| File | Caption |
|---|---|
| 1-today.png | Your estate as a place. Red roofs need you first |
| 2-sign-in-map.png | Where people sign in, and who was refused |
| 3-reach.png | What an attacker could reach from one account |
| 4-plan.png | Drag fixes into weeks and watch the score |
| 5-person.png | Click anyone for the whole story |
| 6-coverage.png | Who Conditional Access really covers |
| 7-board.png | Boards for a wall or a call |
| 8-today-dark.png | Dark, true black and high contrast too |

They are in `store/listing/screenshots`, 1920 x 1080, taken from the demo tenant.

### Store logos

- 1:1 box art: `store-box-art-1080x1080.png`
- 2:3 poster art: `store-poster-720x1080.png`
- 1:1 app tile icon: `store-app-tile-300x300.png`

## Submission options

- Publishing hold: publish as soon as it passes certification.

### Notes for certification (important: paste all of this)

```
AEV is a read-only reporting tool for Microsoft 365 / Azure administrators.

HOW TO TEST WITHOUT AN ACCOUNT
1. Start AEV and accept the Terms of Use.
2. On the first screen choose "Explore the demo".
A complete fictional tenant ("Harbourline Group") loads with sample data. Every page, dashboard, report and export works in the demo. No sign-in, test account or network access is needed.

SIGNING IN (optional)
"Sign in" uses the tester's own Microsoft Entra work account through the standard Microsoft sign-in window. AEV asks only for read-only Microsoft Graph permissions. It has no accounts of its own and no backend service, so there are no test credentials to give you.

THINGS THE REVIEWER MAY ASK ABOUT
- The app is a WPF desktop application that hosts Windows PowerShell 5.1 in-process. That is why it declares runFullTrust.
- The package contains two Microsoft PowerShell modules, unmodified, from the PowerShell Gallery (Microsoft.Graph.Authentication and Az.Accounts). They are loaded from inside the package. The Store edition does not download or install any code at run time.
- The Store edition has no self-updater. The "Check for updates" button only shows a message that updates arrive through the Store.
- "Schedule a report" (optional, off by default) creates a Windows scheduled task for the current user that runs the app's own "aev" alias. Nothing is scheduled unless the user asks for it.
- Alerts to Teams/Slack and ticket links are off unless the user enters their own webhook or ticket address.
- No telemetry or analytics. Privacy policy: https://github.com/cloudwithusamah/AEV/blob/main/PRIVACY.md
- Source code: https://github.com/cloudwithusamah/AEV
```
