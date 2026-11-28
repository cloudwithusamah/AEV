# Contributing to AEV

Thanks for helping make AEV better. Bug reports, ideas and pull requests are all welcome.

## Ground rules

- **Read-only, always.** AEV must never change anything in a tenant. Only use Graph `GET` requests and `*.Read*` permissions.
- **No telemetry.** Data travels only between the user's PC and Microsoft (Graph and Azure Resource Manager).
- **Terms changes.** If you change TERMS.md, update `$TermsText` in AEV.ps1 to match and bump `$TermsVersion` so every user is asked to accept again.
- **Degrade gracefully.** Every new data source goes through `Step` in the collector, so a missing role or licence becomes a *Data gap* rather than a crash.
- **Keep it a single script.** `AEV.ps1` should run on its own with only `Microsoft.Graph.Authentication`.

## How the code is laid out

`AEV.ps1` is split into clearly marked regions:

1. **Pre-flight and settings**: OS/STA checks, module install, `%APPDATA%\AEV\settings.json`.
2. **Collector** (`$CollectorScript`): runs in a background runspace. It calls Graph with `Invoke-Graph`, then builds a model of pages → tiles + sections → rows.
3. **XAML**: window, styles and fixed views. Colours are `DynamicResource` keys set by `Set-AevTheme`.
4. **UI logic**: navigation, tiles, grids, details drawer, toasts, export, events.

### Adding a new metric

1. Add a `Step 'Name' { ... }` call that fetches the data.
2. Shape it into `[pscustomobject]` rows. Properties starting with `_` are hidden from grids and exports. `_Link` powers *Open in portal*.
3. Add a `New-Section` to a page (and a tile and/or `Add-Finding` health check if useful).
4. Optional: add filter views for the section key in `Initialize-ViewDefs`.
5. If it needs a new permission, add it to `$Scopes`, `docs/PERMISSIONS.md` and the README.

## Before you open a pull request

- [ ] Test on **Windows PowerShell 5.1** and **PowerShell 7**.
- [ ] Check both **light and dark** themes.
- [ ] Try an account that **lacks** the new permission and confirm a clean data gap.
- [ ] CI is green (parse check, XAML load, PSScriptAnalyzer).
- [ ] Update `CHANGELOG.md`.

## Style

- 4-space indentation, UTF-8 with BOM, CRLF (see `.editorconfig`).
- Approved PowerShell verbs for new functions.
- Keep the script ASCII-only. Use `[char]0x....` for symbols, so it parses correctly under Windows PowerShell 5.1 even if the BOM is lost.
