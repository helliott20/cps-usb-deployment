<#
    Prepare-Release.ps1
    -------------------
    Works out the next version number and writes it into the repository:

      - usb\CPS Unattended\System\VERSION   gets the new number
      - CHANGELOG.md                        the "Unreleased" notes become the
                                            new version's section, dated today
      - release-notes.md                    that section, for the GitHub release

    Used by the Release workflow (Actions -> Release -> Run workflow), which then
    checks, commits, tags and publishes. Nothing is committed here, so it is
    safe to run on your own PC to see what it would do:

        pwsh tools/Prepare-Release.ps1 -DryRun

    HOW THE NUMBER IS CHOSEN  (MAJOR.MINOR.PATCH)
    ---------------------------------------------
    -Bump auto (the default) looks at what has changed since the last release:

      MAJOR  something people using the stick must do differently. Write
             "BREAKING" in the changelog entry or a commit message to ask
             for it (for example, the answer file has to be regenerated).
      MINOR  something new: the Unreleased notes have an "### Added"
             section, or a commit since the last release starts with Add,
             feat or New.
      PATCH  anything else - fixes and small changes.

    -Bump patch|minor|major overrides that.

    The FIRST release (no v* tag exists yet) uses the number already in
    VERSION as it is, and folds any Unreleased notes into that version's
    section, since nothing before it was ever published.
#>

[CmdletBinding()]
param(
    [ValidateSet( 'auto', 'patch', 'minor', 'major' )]
    [string] $Bump = 'auto',

    # Show the result without changing any file.
    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
$repoRoot      = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
$versionFile   = Join-Path $repoRoot 'usb/CPS Unattended/System/VERSION'
$changelogFile = Join-Path $repoRoot 'CHANGELOG.md'
$notesFile     = Join-Path $repoRoot 'release-notes.md'

function Invoke-Git {
    $out = & git -C $repoRoot @args
    if ( $LASTEXITCODE -ne 0 ) { throw "git $( $args -join ' ' ) failed" }
    return $out
}


# ===========================================================================
# THE CHANGELOG, IN PIECES
# ===========================================================================
# Keep a Changelog layout:
#   ## [Unreleased]
#   ### Added
#   - ...
#   ## [1.0.0] - 2026-12-06
#   intro text
#   ### Added
#   - ...

$changelog = [System.IO.File]::ReadAllText( $changelogFile ) -replace "`r`n", "`n"

function Get-Section {
    <# Returns @{ Start; End; Heading; Body } for "## [Name]", or $null. #>
    param( [string] $Text, [string] $Name )
    $m = [regex]::Match( $Text, '(?m)^## \[' + [regex]::Escape( $Name ) + '\][^\n]*\n?' )
    if ( -not $m.Success ) { return $null }
    $bodyStart = $m.Index + $m.Length
    $next = [regex]::Match( $Text.Substring( $bodyStart ), '(?m)^## \[' )
    $end = if ( $next.Success ) { $bodyStart + $next.Index } else { $Text.Length }
    return @{
        Start   = $m.Index
        End     = $end
        Heading = $m.Value.TrimEnd( "`n" )
        Body    = $Text.Substring( $bodyStart, $end - $bodyStart ).Trim( "`n" )
    }
}

function Split-Body {
    <#
        Splits a section body into its intro text and its "### Heading" groups,
        in order: @{ Intro = '...'; Groups = [ordered] @{ 'Added' = @(lines) } }
    #>
    param( [string] $Body )
    $intro  = New-Object System.Collections.Generic.List[string]
    $groups = [ordered] @{}
    $current = $null
    foreach ( $line in ( $Body -split "`n" ) ) {
        if ( $line -match '^### (.+?)\s*$' ) {
            $current = $Matches[1]
            if ( -not $groups.Contains( $current ) ) { $groups[$current] = New-Object System.Collections.Generic.List[string] }
            continue
        }
        if ( $null -eq $current ) { $intro.Add( $line ) } else { $groups[$current].Add( $line ) }
    }
    return @{ Intro = ( $intro -join "`n" ).Trim( "`n" ); Groups = $groups }
}

function Join-Body {
    param( [string] $Intro, $Groups )
    $parts = New-Object System.Collections.Generic.List[string]
    if ( $Intro ) { $parts.Add( $Intro ) }
    foreach ( $name in $Groups.Keys ) {
        $lines = ( $Groups[$name] -join "`n" ).Trim( "`n" )
        if ( $lines ) { $parts.Add( "### $name`n$lines" ) }
    }
    return ( $parts -join "`n`n" )
}

$unreleased = Get-Section $changelog 'Unreleased'
if ( -not $unreleased ) { throw "CHANGELOG.md has no '## [Unreleased]' section." }


# ===========================================================================
# WHAT IS THE NEXT VERSION?
# ===========================================================================

$current = ( [System.IO.File]::ReadAllText( $versionFile ) ).Trim()
if ( $current -notmatch '^\d+\.\d+\.\d+$' ) { throw "VERSION '$current' is not x.y.z" }

$lastTag = @( Invoke-Git tag --list 'v*.*.*' --sort=-v:refname ) | Select-Object -First 1
$firstRelease = -not $lastTag

if ( $firstRelease ) {
    $next   = $current
    $level  = 'first release'
    $commits = @( Invoke-Git log --format='%s%n%b' )
} else {
    $commits = @( Invoke-Git log "$lastTag..HEAD" --format='%s%n%b' )
    if ( -not ( $commits -join '' ).Trim() ) {
        throw "Nothing has changed since $lastTag, so there is nothing to release."
    }

    $level = $Bump
    if ( $level -eq 'auto' ) {
        $text = $unreleased.Body + "`n" + ( $commits -join "`n" )
        $subjects = @( Invoke-Git log "$lastTag..HEAD" --format='%s' )
        if ( $text -cmatch 'BREAKING' -or ( $subjects -match '^[a-z]+(\([^)]*\))?!:' ) ) {
            $level = 'major'
        } elseif ( $unreleased.Body -match '(?m)^### Added' -or ( $subjects -match '^(feat|add|new)\b' ) ) {
            $level = 'minor'
        } else {
            $level = 'patch'
        }
    }

    $base = [version] ( $lastTag -replace '^v', '' )
    $next = switch ( $level ) {
        'major' { '{0}.0.0' -f ( $base.Major + 1 ) }
        'minor' { '{0}.{1}.0' -f $base.Major, ( $base.Minor + 1 ) }
        default { '{0}.{1}.{2}' -f $base.Major, $base.Minor, ( $base.Build + 1 ) }
    }
}

if ( ( Invoke-Git tag --list "v$next" ) ) { throw "v$next has already been released." }
$today = ( Get-Date ).ToString( 'yyyy-MM-dd' )


# ===========================================================================
# THE NEW CHANGELOG SECTION
# ===========================================================================

$newBody = $unreleased.Body
if ( -not $newBody.Trim() ) {
    # Nobody wrote notes. List the commits rather than publish an empty release.
    $subjects = if ( $lastTag ) { @( Invoke-Git log "$lastTag..HEAD" --no-merges --format='%s' ) } else { @() }
    $subjects = @( $subjects | Where-Object { $_ -and $_ -notmatch '^Release v' } )
    if ( $subjects.Count -gt 0 ) {
        $newBody = "### Changed`n" + ( ( $subjects | ForEach-Object { "- $_" } ) -join "`n" )
    }
}

$existing = Get-Section $changelog $next
if ( $existing ) {
    # First release: a section for this number already exists. Fold the
    # Unreleased notes into it, group by group, newest first.
    $old = Split-Body $existing.Body
    $new = Split-Body $newBody
    $merged = [ordered] @{}
    foreach ( $name in @( @( $new.Groups.Keys ) + @( $old.Groups.Keys ) ) ) {
        if ( $merged.Contains( $name ) ) { continue }
        $lines = New-Object System.Collections.Generic.List[string]
        if ( $new.Groups.Contains( $name ) ) { foreach ( $l in $new.Groups[$name] ) { if ( $l.Trim() ) { $lines.Add( $l ) } } }
        if ( $old.Groups.Contains( $name ) ) { foreach ( $l in $old.Groups[$name] ) { if ( $l.Trim() ) { $lines.Add( $l ) } } }
        $merged[$name] = $lines
    }
    $intro = ( @( $old.Intro, $new.Intro ) | Where-Object { $_ } ) -join "`n`n"
    $sectionBody = Join-Body -Intro $intro -Groups $merged

    # Remove the old section; it is rebuilt below in the Unreleased slot.
    $changelog = $changelog.Remove( $existing.Start, $existing.End - $existing.Start )
    $unreleased = Get-Section $changelog 'Unreleased'
} else {
    $sectionBody = $newBody.Trim( "`n" )
}

$replacement = "## [Unreleased]`n`n## [$next] - $today`n`n$sectionBody`n`n"
$changelog = $changelog.Substring( 0, $unreleased.Start ) + $replacement + $changelog.Substring( $unreleased.End ).TrimStart( "`n" )
$changelog = ( $changelog.TrimEnd( "`n" ) + "`n" )


# ===========================================================================
# WRITE
# ===========================================================================

Write-Host ''
Write-Host ( '  Last release:  {0}' -f $( if ( $lastTag ) { $lastTag } else { 'none' } ) )
Write-Host ( '  Change:        {0}' -f $level )
Write-Host ( '  New version:   {0}' -f $next ) -ForegroundColor 'Green'
Write-Host ''
Write-Host $sectionBody
Write-Host ''

if ( $DryRun ) {
    Write-Host '  Dry run - no files changed.' -ForegroundColor 'Cyan'
    return
}

$crlf = { param( $t ) ( $t -replace "`r`n", "`n" ) -replace "`n", "`r`n" }
$utf8 = New-Object System.Text.UTF8Encoding( $false )
[System.IO.File]::WriteAllText( $changelogFile, ( & $crlf $changelog ), $utf8 )
[System.IO.File]::WriteAllText( $versionFile, $next, $utf8 )
[System.IO.File]::WriteAllText( $notesFile, ( & $crlf $sectionBody ), $utf8 )

if ( $env:GITHUB_OUTPUT ) {
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "version=$next"
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "tag=v$next"
}
