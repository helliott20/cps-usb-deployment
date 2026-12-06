<#
    New-Release.ps1
    ---------------
    Prepares a release. Run it from the repository on your own PC once the
    changes are on main:

        powershell -ExecutionPolicy Bypass -File tools\New-Release.ps1 -Version 1.1.0

    It:
      1. Checks you are on main with nothing uncommitted.
      2. Writes the version into usb\CPS Unattended\System\VERSION.
      3. Turns the "## [Unreleased]" section of CHANGELOG.md into
         "## [1.1.0] - <today>" and starts a fresh Unreleased section.
      4. Runs tools\Test-Kit.ps1.
      5. Commits and tags v1.1.0.

    Then push it:

        git push --follow-tags

    GitHub Actions builds the zip and publishes the release. Every stick picks
    it up the next time someone runs option 3 or 8.

    VERSION NUMBERS
    ---------------
    MAJOR.MINOR.PATCH
      PATCH  a fix, nothing new           1.0.0 -> 1.0.1
      MINOR  something added              1.0.1 -> 1.1.0
      MAJOR  something a stick user must  1.1.0 -> 2.0.0
             do differently (e.g. regenerate the answer file)
#>

[CmdletBinding()]
param(
    [Parameter( Mandatory )]
    [ValidatePattern( '^\d+\.\d+\.\d+$' )]
    [string] $Version
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
Set-Location -LiteralPath $repoRoot

$branch = ( & git rev-parse --abbrev-ref HEAD ).Trim()
if ( $branch -ne 'main' ) { throw "Releases are made from main. You are on '$branch'." }
if ( & git status --porcelain ) { throw 'There are uncommitted changes. Commit or stash them first.' }
if ( & git tag --list "v$Version" ) { throw "v$Version has already been released." }

$versionFile = Join-Path $repoRoot 'usb\CPS Unattended\System\VERSION'
$current = ( [System.IO.File]::ReadAllText( $versionFile ) ).Trim()
if ( [version] $Version -le [version] $current ) { throw "$Version is not newer than the current $current." }

$changelogPath = Join-Path $repoRoot 'CHANGELOG.md'
$changelog = [System.IO.File]::ReadAllText( $changelogPath )
$heading = '## [Unreleased]'
$at = $changelog.IndexOf( $heading )
if ( $at -lt 0 ) { throw "CHANGELOG.md has no '$heading' section." }
$after = $changelog.Substring( $at + $heading.Length )
$next = $after.IndexOf( "`n## [" )
$body = if ( $next -ge 0 ) { $after.Substring( 0, $next ) } else { $after }
if ( -not $body.Trim() ) { throw 'The Unreleased section of CHANGELOG.md is empty. Say what changed first.' }

$today = ( Get-Date ).ToString( 'yyyy-MM-dd' )
$changelog = $changelog.Substring( 0, $at ) + "$heading`r`n`r`n## [$Version] - $today" + $after
[System.IO.File]::WriteAllText( $changelogPath, $changelog )
[System.IO.File]::WriteAllText( $versionFile, $Version )

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File ( Join-Path $repoRoot 'tools\Test-Kit.ps1' ) -Tag "v$Version"
if ( $LASTEXITCODE -ne 0 ) {
    & git checkout -- $versionFile $changelogPath
    throw 'The checks failed, so nothing was released. The version and changelog have been put back.'
}

& git add -- $versionFile $changelogPath
& git commit -m "Release v$Version"
& git tag -a "v$Version" -m "v$Version"

Write-Host ''
Write-Host "Ready. Now run:  git push --follow-tags" -ForegroundColor 'Green'
