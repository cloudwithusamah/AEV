# Publishing AEV on GitHub

This guide takes you from the AEV folder on your PC to a public GitHub repository with a published release, `AEV.exe` built by GitHub Actions, and the repository page set up properly. Allow about 30 minutes the first time.

GitHub Actions builds the exe on a Windows runner, so you don't need ps2exe on your own machine.

## 1. Install the tools (once)

Open **Windows Terminal** and run:

```powershell
winget install --id Git.Git -e
winget install --id GitHub.cli -e      # optional, but makes setup quicker
```

Close and reopen the terminal, then tell Git who you are. To keep your real email address private, use your GitHub "noreply" address. It's under **GitHub > Settings > Emails**, and looks like `12345678+yourname@users.noreply.github.com`.

```powershell
git config --global user.name  "Usamah Ali"
git config --global user.email "12345678+yourname@users.noreply.github.com"
git config --global init.defaultBranch main
```

## 2. Prepare the folder

1. Extract `AEV.zip` to a working folder, for example `C:\Source\AEV`. Don't use a OneDrive-synced folder.
2. Unblock the files Windows marked as downloaded:

   ```powershell
   cd C:\Source\AEV
   Get-ChildItem -Recurse | Unblock-File
   ```

   The links already point to `github.com/cloudwithusamah/AEV`. If you ever move the repository, run `.\build\Set-RepoOwner.ps1` with the new owner.

3. Check nothing private is in the folder. There should be no `dist`, `out`, exports, screenshots of real tenants or `.env` files. `.gitignore` already excludes build output and exports.

## 3. Create the repository

Choose **one** of the following.

### Option A: GitHub website

1. Go to <https://github.com/new>.
2. **Repository name:** `AEV`
3. **Description:** `See your whole Microsoft 365, Entra ID, Intune and Azure estate in one window. Read-only, runs on your PC, free and open source.`
4. Choose **Public**.
5. Leave **Add a README**, **.gitignore** and **licence** unticked. They're already in the folder, and adding them here causes a conflict on the first push.
6. Select **Create repository**.

Then push from the terminal:

```powershell
cd C:\Source\AEV
git init -b main
git add .
git status                         # check the file list looks right
git commit -m "AEV 1.3.0"
git remote add origin https://github.com/cloudwithusamah/AEV.git
git push -u origin main
```

The first push opens a browser window so Git Credential Manager can sign you in to GitHub.

### Option B: GitHub CLI (one command)

```powershell
cd C:\Source\AEV
gh auth login                      # GitHub.com > HTTPS > Login with a web browser
git init -b main
git add .
git commit -m "AEV 1.3.0"
gh repo create AEV --public --source . --remote origin --push `
  --description "See your whole Microsoft 365, Entra ID, Intune and Azure estate in one window. Read-only, runs on your PC, free and open source."
```

## 4. Set up the repository page

On the repository page on github.com:

**About** (the cog next to *About* on the right of the Code tab)
- Description: as above.
- Website: `https://azureblog.co.uk` (or the AEV page on the blog, once it's up).
- Topics: `powershell` `wpf` `microsoft-365` `microsoft-graph` `entra-id` `intune` `azure` `azure-arc` `security-tools` `cis-benchmark` `sysadmin` `dashboard`
- Tick **Releases**. Untick **Packages** and **Deployments**.

**Settings > General**
- **Social preview:** upload `assets/social-preview.png`. This image appears when the link is shared on LinkedIn, X, Teams and Slack.
- **Features:** keep **Issues** on and turn on **Discussions** (the issue form links to it). Turn off **Wiki** and **Projects** unless you'll use them.
- **Pull requests:** tick **Allow squash merging** only, and **Automatically delete head branches**.

**Settings > Code security**
- Turn on **Private vulnerability reporting** (SECURITY.md links to it).
- Turn on **Dependabot alerts** and **Dependabot security updates**.
- Check **Secret scanning** and **Push protection** are on (they are by default for public repositories).

**Settings > Rules > Rulesets > New branch ruleset** (recommended)
- Name: `Protect main`. Enforcement: **Active**. Target: **Default branch**.
- Tick **Restrict deletions**, **Block force pushes** and **Require status checks to pass**, then add the **validate** check (from the CI workflow). It appears in the list after CI has run once.
- If other people will contribute, also tick **Require a pull request before merging**.

**Settings > Actions > General**
- Leave **Workflow permissions** on *Read repository contents*. The release workflow asks for write access itself.

## 5. Check CI passes

Open the **Actions** tab. The **CI** workflow runs on every push to `main`. It:

- parses the script in Windows PowerShell 5.1 and PowerShell 7,
- loads the WPF window,
- runs the demo tenant headless (`tests\Test-Demo.ps1`) and fails if any view comes back empty,
- runs PSScriptAnalyzer.

The demo HTML, Excel and board PDF are attached to each run under **Artifacts**. Fix anything red before releasing.

## 6. Publish the first release

```powershell
git tag -a v1.3.0 -m "AEV 1.3.0"
git push origin v1.3.0
```

The tag must match `$AppVersion` in AEV.ps1, with a leading `v`. The **Release** workflow then:

1. runs the demo smoke test,
2. builds `AEV.exe` with ps2exe (icon, version and product info stamped),
3. packages `AEV-1.3.0.zip` (exe, script, docs, terms, sample custom checks),
4. adds a sample demo report, a board one-pager and `SHA256SUMS.txt`,
5. publishes a GitHub release with notes generated from the commits.

When it finishes, open **Releases**, edit the new release, and paste the 1.3.0 section of CHANGELOG.md at the top of the notes.

You can also run it from **Actions > Release > Run workflow** to get the build as an artifact without publishing anything.

## 7. Add the video and screenshots to the README

GitHub doesn't play videos linked by relative path, so upload the video through the web editor:

1. Open `README.md` on github.com and select the pencil (**Edit**).
2. Drag `docs/media/AEV-demo.mp4` (under 10 MB) into the editor where you want it, just under the badges. GitHub uploads it and inserts a `https://github.com/user-attachments/...` link that plays inline.
3. Commit the change, then run `git pull` on your PC.

For screenshots, run `.\AEV.ps1 -Demo`, capture views with **Win+Shift+S**, save them to `docs/screenshots/`, and reference them in the README:

```markdown
![Dashboards](docs/screenshots/dashboards.png)
```

The demo tenant is fictional, so screenshots never expose real data.

## 8. Releasing an update

1. Make your changes and test them with `.\tests\Test-Demo.ps1` and `.\AEV.ps1 -Demo`.
2. Add a section to the top of CHANGELOG.md.
3. Bump `$AppVersion` in AEV.ps1 (for example `1.3.1` for fixes, `1.4.0` for features).
4. Commit, push and tag:

   ```powershell
   git add .
   git commit -m "AEV 1.3.1: <short summary>"
   git push
   git tag -a v1.3.1 -m "AEV 1.3.1"
   git push origin v1.3.1
   ```

AEV's built-in update check (**Settings > About > Check for updates**) reads the latest GitHub release, so users are told about the new version automatically.

If you change TERMS.md, also update `$TermsText` in AEV.ps1 and bump `$TermsVersion`. Every user is then asked to accept the new terms the next time they open AEV.

## Code signing (recommended)

Unsigned exes trigger SmartScreen warnings ("Windows protected your PC"), and some antivirus products flag ps2exe output. Before the "Package release bundle" step, sign the exe:

```powershell
Set-AuthenticodeSignature -FilePath dist\AEV.exe -Certificate $cert -TimestampServer http://timestamp.digicert.com
```

Store the certificate as a repository secret, or use Azure Trusted Signing. Also sign `AEV.ps1` if your users run it under an `AllSigned` execution policy. Until it's signed, tell users they can choose **More info > Run anyway**, or run `AEV.ps1` directly.

## Build locally

```powershell
.\tests\Test-Demo.ps1              # headless demo smoke test, writes out\demo
.\build\Build-Exe.ps1              # dist\AEV.exe
.\build\New-ReleaseBundle.ps1      # dist\AEV-<version>.zip + checksums
```
