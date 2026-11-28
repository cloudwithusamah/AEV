#Requires -Version 5.1
<#
.SYNOPSIS
    Replaces the <your-github-user> placeholder in every file with your GitHub user or organisation.
.EXAMPLE
    .\build\Set-RepoOwner.ps1 -Owner contoso
#>
[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9-]+$')][string]$Owner)

$root = Split-Path -Parent $PSScriptRoot
$files = Get-ChildItem -Path $root -Recurse -File -Include *.ps1, *.md, *.yml |
    Where-Object { $_.FullName -notmatch '\\(\.git|dist|out)\\' -and $_.Name -ne 'Set-RepoOwner.ps1' }
foreach ($f in $files) {
    $raw = [IO.File]::ReadAllText($f.FullName)
    if ($raw -notmatch '<your-github-user>') { continue }
    $enc = if ($f.Extension -eq '.ps1') { [Text.UTF8Encoding]::new($true) } else { [Text.UTF8Encoding]::new($false) }
    [IO.File]::WriteAllText($f.FullName, $raw.Replace('<your-github-user>', $Owner), $enc)
    Write-Host "Updated $($f.FullName.Substring($root.Length + 1))"
}
