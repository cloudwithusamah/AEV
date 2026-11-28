# Security policy

## Reporting a vulnerability

Please **don't** open a public issue for security problems. Use GitHub's **[private vulnerability reporting](https://github.com/cloudwithusamah/AEV/security/advisories/new)** instead.

Include what you found, steps to reproduce, and the AEV version. You should get an acknowledgement within a few days.

## Scope

AEV is a read-only client that runs on the user's PC with delegated Microsoft Graph permissions. Relevant reports include:

- Anything that could cause AEV to write to or change a tenant
- Leaking tokens or tenant data outside the user's PC and Microsoft Graph
- Code execution through crafted tenant data (e.g. names rendered in the UI or HTML report)
- Issues in the build or release pipeline

## Supported versions

Only the latest release receives fixes.
