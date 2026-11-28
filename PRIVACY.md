# Privacy

AEV is a desktop tool. It has **no server, no telemetry and no analytics**. The project maintainers never receive your data.

## What AEV connects to

| Destination | Why | What is sent |
|---|---|---|
| Microsoft Graph (`graph.microsoft.com`) | Reading your Microsoft 365, Entra ID and Intune configuration | Read-only requests made with your own sign-in |
| Azure Resource Manager (`management.azure.com`) | The optional Azure view | Read-only requests made with your own sign-in |
| Microsoft sign-in (`login.microsoftonline.com`) | Signing in | Handled by Microsoft's own sign-in libraries |
| GitHub (`api.github.com`) | Optional update check | A request for the latest release version. No tenant data. |
| PowerShell Gallery | Only if you agree to install a missing module | Standard module download |

## What AEV stores on your computer

| Location | Contents |
|---|---|
| `%APPDATA%\AEV\settings.json` | Your settings, saved views, saved tenants and when you accepted the terms |
| `%LOCALAPPDATA%\AEV\history` | Daily snapshots of headline numbers, used for trends and Compare |
| `%LOCALAPPDATA%\AEV\aev.log` | Error log. It does not contain tokens. |
| Microsoft's token caches | Managed by the Microsoft Graph and Az PowerShell modules |
| Wherever you choose | Any reports and exports you save |

Delete these folders to remove everything AEV has stored.

## Reports and exports

Reports, exports and scheduled emails can contain personal data (names, email addresses, sign-in locations) and details of security weaknesses. Treat them as confidential and handle them in line with your organisation's data protection policies. For any data you collect with AEV, you or your organisation is the data controller.
