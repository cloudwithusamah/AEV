# AEV Terms of Use

**Version 1.1 · 3 December 2026**

AEV shows these terms the first time each person opens it, and again whenever the version changes. You can read them at any time in AEV under **Settings > About > Terms of use**.

## 1. About AEV
AEV (Azure Estate Viewer) is free, open-source software released under the MIT License. It is an azureblog.co.uk project, created and maintained by Usamah Ali ("we"). It gives you a read-only view of a Microsoft 365, Entra ID, Intune and Azure environment, health checks, dashboards and reports. These terms explain how you may use it and what you are responsible for. They sit alongside the MIT License, which still applies to the source code.

## 2. Authorised use only
- Only connect AEV to tenants, subscriptions and resources that you own, or that the owner has authorised you to review.
- Follow your organisation's policies, any agreement with your client or employer, and Microsoft's own terms for the services you connect to.
- Do not use AEV to access, collect or monitor information you are not entitled to see.

## 3. Read-only, but you are responsible for changes you make
- AEV asks Microsoft for read-only permissions and does not change your tenant, devices or Azure resources. An automatic test on every build checks that this stays true.
- Some findings include suggested fixes and PowerShell. These are examples only. Review and test them, and follow your change process, before you run anything. You are responsible for any change you make, with or without AEV's suggestions.

## 4. Your data and privacy
- AEV runs on your own computer. Data goes between your computer and Microsoft (Microsoft Graph and Azure Resource Manager) using your own sign-in.
- AEV has no telemetry, no analytics and no AEV server. The only other connections are to GitHub (an optional update check, and downloading an update if you ask for one, neither of which sends tenant data) and to any alert webhook or ticket system link that you choose to set up yourself.
- Your settings are stored in %APPDATA%\AEV, and snapshots and logs in %LOCALAPPDATA%\AEV, on your computer only. You can delete them at any time.
- Reports, exports, screenshots and scheduled emails can contain personal data (such as names, email addresses and sign-in locations) and security-sensitive information about weaknesses in your environment. Store and share them securely and in line with your data protection obligations, such as UK GDPR. For any data you collect with AEV, you or your organisation is the data controller.

## 5. Not professional advice
- Health scores, findings, CIS benchmark results, cost and savings figures, and recommendations are indicative only.
- Results depend on the permissions, licences and data Microsoft makes available, and Microsoft's services change over time. Results may be incomplete or inaccurate.
- AEV is not an audit, a penetration test, a certification, or a guarantee of security or compliance. Check important findings in the Microsoft admin portals and get professional advice where you need it.

## 6. No warranty and limitation of liability
- AEV is provided "as is", without warranty of any kind, express or implied, including fitness for a particular purpose.
- To the fullest extent permitted by law, Usamah Ali, azureblog.co.uk and the AEV contributors are not liable for any loss or damage arising from your use of AEV, including lost data, business interruption, security incidents or costs.
- Nothing in these terms limits any liability that cannot be limited by law.

## 7. Trademarks
AEV is an independent project and is not affiliated with, sponsored or endorsed by Microsoft. Microsoft, Microsoft 365, Azure, Entra, Intune and Defender are trademarks of the Microsoft group of companies. CIS and CIS Benchmarks are trademarks of the Center for Internet Security, Inc. AEV's benchmark checks are its own interpretation and are not certified by CIS.

## 8. Changes to these terms
If these terms change, AEV will ask you to read and accept the new version before you continue. The current terms are always in TERMS.md in the AEV repository.

## 9. Accepting these terms
By selecting "Agree and continue" you confirm that you have read and accept these terms, and that you are authorised to review the environments you connect AEV to. If you do not agree, select "Decline" and do not use AEV.
