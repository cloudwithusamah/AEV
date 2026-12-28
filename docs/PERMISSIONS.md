# Permissions

AEV uses **delegated, read-only** Microsoft Graph permissions. Delegated means AEV acts as the signed-in user: it can never see more than that account can already see, and it can't change anything.

## Graph permissions requested

| Permission | Used for |
|---|---|
| `User.Read.All` | User list, account status, licences assigned |
| `Directory.Read.All` | Domains, directory roles, organisation details |
| `Group.Read.All` | Groups, Teams, owners |
| `Organization.Read.All` | Tenant details, subscriptions (SKUs), directory sync status |
| `AuditLog.Read.All` | Last sign-in dates, MFA registration report |
| `Reports.Read.All` | Usage reports (active users, mailbox/OneDrive/SharePoint storage) |
| `Policy.Read.All` | Conditional Access policies, security defaults |
| `RoleManagement.Read.Directory` | Active and PIM-eligible role assignments |
| `IdentityRiskyUser.Read.All` | Risky users (Entra ID Protection) |
| `SecurityEvents.Read.All` | Microsoft Secure Score and improvement actions |
| `SecurityAlert.Read.All` | Defender XDR alerts |
| `DeviceManagementManagedDevices.Read.All` | Intune managed devices |
| `DeviceManagementConfiguration.Read.All` | Intune compliance policies |
| `Application.Read.All` | App registrations, enterprise apps, SAML certificates |
| `ServiceHealth.Read.All` | Microsoft 365 service health and incidents |
| `ServiceMessage.Read.All` | Message centre posts |
| `SharePointTenantSettings.Read.All` | SharePoint and OneDrive sharing settings |
| `DeviceManagementServiceConfig.Read.All` | Windows Autopilot devices |
| `DeviceManagementApps.Read.All` | Intune app install status |
| `AccessReview.Read.All` | Access reviews |
| `Sites.Read.All` | Anyone and organisation-wide sharing links on SharePoint sites |
| `ThreatHunting.Read.All` | Defender for Endpoint coverage (advanced hunting) |
| `BitLockerKey.ReadBasic.All` | Which devices have a BitLocker recovery key escrowed (key metadata only, never the key itself) |
| `TeamworkDevice.Read.All` | Teams Rooms and Teams device health |
| `MailboxSettings.Read` | Inbox rules that forward mail to external addresses. **App-only sign-in only, never requested at an interactive sign-in:** with an interactive sign-in Microsoft Graph lets AEV read just your own mailbox, so AEV skips this check and says so under Data gaps. It runs in scheduled reports that sign in with a certificate. |
| `InformationProtectionPolicy.Read` | Published sensitivity labels |
| `ConsentRequest.Read.All` | Pending admin consent requests |

`AuditLog.Read.All` also covers the new sign-in heatmap, legacy authentication, guest invitation and PIM activation views (last 7 to 90 days of audit data, which needs Entra ID P1). `Policy.Read.All` covers app consent settings.

If you consented to AEV 1.0, sign out and in again so Entra asks for the new permissions. Anything not granted shows up under **Data gaps** and the rest of AEV keeps working.

### Using a reduced permission set

You don't have to grant every permission above. With your own app registration (Option B below), AEV signs in asking only for the permissions an admin has already consented on that app (Microsoft Graph's `.default` scope), so users never see an "Approval required" prompt for permissions you left out. Each permission you leave out simply shows its views under **Data gaps**.

With the default Microsoft Graph Command Line Tools app there's no app-level consent to fall back on, so AEV requests the full read-only list above.
| `Mail.Send` *(only with `-Report -MailTo`)* | Emailing scheduled reports |

## Directory role

**Global Reader** is enough for almost everything, including Intune, security and usage reports. Narrower combinations also work, for example Reports Reader + Security Reader + Intune read-only, with gaps reported in the app.

## Licensing

| Feature | Needs |
|---|---|
| Last sign-in dates, MFA registration report | Microsoft Entra ID P1 |
| Risky users | Microsoft Entra ID P2 |
| Devices, compliance policies | Microsoft Intune |
| Defender alerts | A Microsoft Defender workload |
| Defender for Endpoint coverage | Defender for Endpoint P2 (advanced hunting) |

If a feature isn't licensed, AEV shows it under **Data gaps** and the rest of the dashboard still loads.

## Granting consent

### Option A: Microsoft Graph Command Line Tools (quickest)

By default AEV signs in through Microsoft's first-party *Microsoft Graph Command Line Tools* app. An administrator signs in once and grants tenant-wide consent for the permissions above. After that, any user with the right role can run AEV.

### Option B: your own app registration (recommended for organisations)

This gives you an auditable, dedicated app that you can limit to named users.

The quickest way is AEV's built-in script: the **Read-only app registration** admin tool on the Overview page copies a PowerShell script that creates the app with both redirect URIs and the read-only permissions. To set it up by hand:

1. **Entra admin centre → App registrations → New registration.** Name: `AEV - Azure Estate Viewer`. Supported account types: *this organisational directory only*.
2. **Authentication → Add a platform → Mobile and desktop applications.** Add **both** of these redirect URIs. Without them sign-in fails with `AADSTS900971` (no reply address):
   - `http://localhost` (browser sign-in)
   - `ms-appx-web://Microsoft.AAD.BrokerPlugin/<your-client-id>` (the Windows sign-in broker, used by the Microsoft Store version)
3. **API permissions → Add → Microsoft Graph → Delegated.** Add the permissions from the table above that you want AEV to have (all of them, or a reduced set), then **Grant admin consent**.
4. **Enterprise applications → AEV → Properties.** Set *Assignment required* to **Yes**, then assign the users or groups who should use AEV.
5. In AEV, open **Settings**, paste the client ID into **App registration (client ID)** and your tenant ID or domain into **Tenant**, or run:
   ```powershell
   .\AEV.ps1 -ClientId <client-id> -TenantId <tenant-id>
   ```

The tenant is required with your own app registration. A single-tenant app can't sign in through Microsoft's shared `/common` endpoint, so leaving it blank fails with `AADSTS50194`.

No client secret or certificate is needed. AEV is a public client and uses interactive sign-in.

### Sign-in errors

| Error | Fix |
|---|---|
| `AADSTS50194` | Add your tenant ID or domain in **Settings → Tenant**. |
| `AADSTS900971` or `AADSTS50011` | Add both redirect URIs from step 2. |
| `AADSTS7000218` | Set **Allow public client flows** to *Yes* under Authentication. |
| "Approval required" | You're on AEV 1.4.6 or earlier, which requested every permission. Update to 1.4.7 or later, or grant admin consent for the full list. |

## Azure view (optional)

The Azure page signs in to Azure Resource Manager separately, through the **Az.Accounts** module (AEV offers to install it for your account). It only reads data.

| Data | Needs |
|---|---|
| Subscriptions, VMs, Arc servers, disks, public IPs, Advisor, Defender for Cloud | **Reader** on the subscriptions (or a management group) |
| Month-to-date cost, 6-month trend, forecast | **Cost Management Reader** (or Reader) on each subscription |
| Patch history, maintenance schedules, Azure Backup, Azure Policy, tags, NSG exposure | **Reader** (Resource Graph) |
| Reservations and savings plans | **Reservations Reader** at tenant level, or Reader on the reservation orders |
| Key Vault secret and certificate expiry | **Reader** on the vault. AEV lists metadata through Azure Resource Manager and never reads secret values |

## Unattended reports (app-only)

For a scheduled `-Report` with no one signed in, use certificate-based app-only sign-in:

1. Create an app registration, upload a certificate's public key under **Certificates & secrets**, and keep the certificate (with its private key) in the scheduled task account's certificate store.
2. Under **API permissions**, add the **Application** versions of the permissions above, plus `Mail.Send` if you use `-MailTo`, and grant admin consent.
3. Limit `Mail.Send` to the sending mailbox with an Exchange Online **application access policy** (or RBAC for Applications).
4. Run:
   ```powershell
   .\AEV.ps1 -Report -TenantId <tenant-id> -ClientId <app-id> -CertificateThumbprint <thumbprint> -MailTo it@contoso.com -MailFrom reports@contoso.com
   ```

A few delegated-only data points (such as your own name for the greeting) are skipped in app-only mode.
