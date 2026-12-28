# Privacy

AEV is a desktop tool. It has **no server, no telemetry and no analytics**. The project maintainers never receive your data.

## What AEV connects to

| Destination | Why | What is sent |
|---|---|---|
| Microsoft Graph (`graph.microsoft.com`) | Reading your Microsoft 365, Entra ID and Intune configuration | Read-only requests made with your own sign-in |
| Azure Resource Manager (`management.azure.com`) | The optional Azure view | Read-only requests made with your own sign-in |
| Exchange Online (`outlook.office365.com`) | Only if you choose *Connect Exchange Online* | Read-only requests made with your own sign-in |
| Your PC's DNS server | Checking SPF, DKIM and DMARC | Lookups for your own email domains |
| Microsoft sign-in (`login.microsoftonline.com`) | Signing in | Handled by Microsoft's own sign-in libraries |
| GitHub (`api.github.com`) | Optional update check | A request for the latest release version. No tenant data. |
| PowerShell Gallery | Only if you agree to install a missing module | Standard module download |
| GitHub (`raw.githubusercontent.com`, `github.com`) | Only if you choose *Update now* | Downloads the installer and the new release. No tenant data. |
| Your alert webhooks (Teams, Slack or other) | Only if you add a webhook link under Alert channels | A short alert: tenant name and the rule that tripped, for example "New Global Administrator: Jane Doe" |
| Your ticket system | Only when you click *Ticket* and have set a ticket link | Opens in your browser with the finding's title and text in the link |

## What AEV stores on your computer

| Location | Contents |
|---|---|
| `%APPDATA%\AEV\settings.json` | Your settings, saved views, saved tenants, action tracker, accepted risks, webhook links and when you accepted the terms |
| `%APPDATA%\AEV\v2-state.json` | Your plan, boards, watch list, pinned questions, column choices, notes you write on people and things, questionnaire answers you edit and the steps you tick off in a stolen account check |
| `%LOCALAPPDATA%\AEV\history` | Snapshots taken at each refresh: headline numbers, the names of open issues, Global Admins and policies, and a copy of policy settings, used by the time machine and Setting changes |
| `%LOCALAPPDATA%\AEV\WebView2` | The working folder of the Microsoft Edge WebView2 control that draws the interface |
| `%LOCALAPPDATA%\AEV\aev.log` | Error log. It does not contain tokens. |
| Microsoft's token caches | Managed by the Microsoft Graph and Az PowerShell modules |
| Wherever you choose | Any reports and exports you save |

Delete these folders to remove everything AEV has stored.

**Snapshots you share.** *Reports > Snapshot to share* writes one web file with the data inside it. With *Hide names* on, people, devices, servers, sites, files, apps, groups, addresses, IPs and domains are swapped for made-up names. Policy names, job titles, departments and numbers stay, so read it through before you send it. With real names on, treat the file like the data itself.

## Microsoft Store edition

The version from the Microsoft Store works the same way, with three differences:

- **No update check.** It never contacts GitHub. Windows and the Microsoft Store install updates, under the [Microsoft Privacy Statement](https://privacy.microsoft.com/privacystatement).
- **No module downloads.** The Microsoft Graph and Az.Accounts modules are inside the package, so it never contacts the PowerShell Gallery.
- **Where data is stored.** Windows keeps the files listed above in the app's own folder, under `%LOCALAPPDATA%\Packages\AzureBlog.AEV_k40qt6jzt45bj`, instead of `%APPDATA%\AEV` and `%LOCALAPPDATA%\AEV`. Uninstalling the app removes them.

Microsoft, not AEV, may collect installation and usage data about apps installed from the Store, as described in the Microsoft Privacy Statement. AEV itself still has no telemetry.

## Reports and exports

Reports, exports and scheduled emails can contain personal data (names, email addresses, sign-in locations) and details of security weaknesses. Treat them as confidential and handle them in line with your organisation's data protection policies. For any data you collect with AEV, you or your organisation is the data controller.
