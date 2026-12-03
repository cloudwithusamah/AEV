# Publishing AEV to the Microsoft Store

AEV ships to the Store as an MSIX package. Microsoft signs the package during publishing, so Store
users never see a SmartScreen warning and no code-signing certificate is needed.

## How the Store edition differs

It is the same `AEV.exe`. When it runs from a Store package it:

- loads `Microsoft.Graph.Authentication` and `Az.Accounts` from the `Modules` folder inside the package, so nothing is downloaded or installed at run time;
- switches off the in-app updater (the Store updates the app);
- schedules reports through the `aev` command, which keeps working after an update.

Settings and history live in the package's own data folder and are removed if the app is uninstalled.

## One-time setup

1. In [Partner Center](https://partner.microsoft.com/dashboard/apps-and-games/overview) choose **New product > MSIX or PWA app** and reserve the name (see `store/listing/LISTING.md`).
2. Open the app, then **Product management > Product identity**. Copy `Package/Identity/Name`, `Package/Identity/Publisher` and `Package/Properties/PublisherDisplayName` into `store/identity.json`, with the reserved name as `DisplayName`. These values are public, not secrets.
3. Commit and push. CI builds the package with the real identity.

## Each release

1. Push the change (or tag the release). In **Actions**, open the newest **CI** run and download two artifacts: `aev-store-package` and `aev-store-screenshots`.
2. In Partner Center start a submission (or an update) and upload `AEV-<version>-store.msix` under **Packages**.
3. Fill in the listing from `store/listing/LISTING.md`. On an update only "What's new" usually changes.
4. Paste the certification notes, then **Submit to the Store**. Certification normally takes one to three working days.

The version in the package is the AEV version plus `.0` (1.4.1 becomes 1.4.1.0). The Store only accepts a version higher than the one already published.

## Building and testing locally

```powershell
.\build\Build-Exe.ps1
.\store\Build-Msix.ps1 -TestSign
```

This needs the Windows SDK (`winget install Microsoft.WindowsSDK.10.0.26100`). `-TestSign` also writes
`dist\AEV-<version>-test.msix` and `dist\AEV-test.cer`. To install the test package, import the certificate
into **Local Machine > Trusted People** from an elevated PowerShell window, then double-click the package:

```powershell
Import-Certificate -FilePath .\dist\AEV-test.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople
```

Never upload the test package. Upload the unsigned `-store.msix`.

CI does all of this on every change: it builds the package, installs it on the runner and runs the full
interface self-test from inside the package.
