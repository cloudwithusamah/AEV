# Code signing policy

Free code signing provided by [SignPath.io](https://signpath.io), certificate by [SignPath Foundation](https://signpath.org).

> **Status:** application to the SignPath Foundation open-source programme in progress. Until it's approved, release binaries are unsigned.

## What is signed

Only release artifacts built from this repository are signed:

- `AEV.exe`, built from the tagged source by the [Release workflow](../.github/workflows/release.yml) on GitHub-hosted Windows runners
- `AEV.ps1`, the PowerShell script the exe is built from

Nothing built on a personal computer is ever signed. Every signed release corresponds to a public tag (`v*`) in this repository, and the build log for it is public on the Actions tab.

## Team roles

| Role | Member |
|---|---|
| Committers and reviewers | [Usamah Ali (@cloudwithusamah)](https://github.com/cloudwithusamah) |
| Approvers | [Usamah Ali (@cloudwithusamah)](https://github.com/cloudwithusamah) |

All team members use multi-factor authentication on GitHub and SignPath. Every signing request is approved manually by an approver before the certificate is used.

## Privacy

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

AEV connects only to Microsoft's sign-in service, Microsoft Graph and Azure Resource Manager, using the signed-in user's own account, to read the environment the user chooses to review. It can optionally check GitHub for a newer release, which sends no tenant data. See [PRIVACY.md](../PRIVACY.md) for the full privacy policy.

## Reporting a problem

If you believe a signed AEV binary was not built from this repository, or you find a security issue, please report it privately as described in [SECURITY.md](../SECURITY.md).
