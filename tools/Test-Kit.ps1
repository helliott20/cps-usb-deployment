<#
    Test-Kit.ps1
    ------------
    Checks the kit before it is released. Run by GitHub Actions on every push
    (in Windows PowerShell 5.1, the version the kit actually runs on), and
    worth running by hand before you push:

        powershell -ExecutionPolicy Bypass -File tools\Test-Kit.ps1

    It checks:
      1. Every .ps1 parses.
      2. Every .cmd has Windows (CRLF) line endings - cmd.exe misbehaves
         without them.
      3. No secrets have crept in: passwords, Wi-Fi keys, GitHub tokens, or
         the per-stick files that hold them.
      4. VERSION is a proper version number (and matches the tag, on a
         release).
      5. The per-stick settings code works: writing, re-reading, quoting.

    Exit code 0 if everything passed, 1 if anything failed.
#>

[CmdletBinding()]
param(
    # On a release build: the tag being released, e.g. v1.2.0
    [string] $Tag
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
$kit      = Join-Path $repoRoot 'usb\CPS Unattended'
$failures = New-Object System.Collections.Generic.List[string]

function Pass { param( [string] $Text ) Write-Host "  PASS  $Text" -ForegroundColor 'Green' }
function Fail { param( [string] $Text ) Write-Host "  FAIL  $Text" -ForegroundColor 'Red'; $failures.Add( $Text ) }

Write-Host ''
Write-Host "Testing the kit in $repoRoot  (PowerShell $( $PSVersionTable.PSVersion ))"
Write-Host ''

# Files git is tracking, so untracked local files (a real CPS-Local.ps1 you
# are testing with, say) do not trip the secret check.
$tracked = @( & git -C $repoRoot ls-files )
if ( $LASTEXITCODE -ne 0 -or $tracked.Count -eq 0 ) { throw 'Could not list the files in git.' }
$trackedFull = $tracked | ForEach-Object { Join-Path $repoRoot ( $_ -replace '/', '\' ) }


# --- 1. Every script parses ---------------------------------------------------
foreach ( $file in $trackedFull | Where-Object { $_ -like '*.ps1' } ) {
    $tokens = $null; $errors = $null
    [void] [System.Management.Automation.Language.Parser]::ParseFile( $file, [ref] $tokens, [ref] $errors )
    $name = $file.Substring( $repoRoot.Length + 1 )
    if ( $errors -and $errors.Count -gt 0 ) {
        foreach ( $e in $errors ) { Fail "$name line $( $e.Extent.StartLineNumber ): $( $e.Message )" }
    } else {
        Pass "parses: $name"
    }
}


# --- 2. Batch files have CRLF line endings ---------------------------------------
foreach ( $file in $trackedFull | Where-Object { $_ -like '*.cmd' -or $_ -like '*.bat' } ) {
    $bytes = [System.IO.File]::ReadAllBytes( $file )
    $text  = [System.Text.Encoding]::ASCII.GetString( $bytes )
    $bareLf = ( [regex]::Matches( $text, "(?<!`r)`n" ) ).Count
    $name = $file.Substring( $repoRoot.Length + 1 )
    if ( $bareLf -gt 0 ) { Fail "$name has $bareLf lines ending in LF only (needs CRLF)" } else { Pass "CRLF: $name" }
}


# --- 3. No secrets ---------------------------------------------------------------
# Files that must never be committed at all.
$forbiddenNames = @( 'CPS-Local.ps1', 'autounattend.xml', 'latest-unattended.xml', 'Settings URL.txt' )
foreach ( $rel in $tracked ) {
    if ( $forbiddenNames -contains ( Split-Path -Leaf $rel ) ) { Fail "$rel must not be committed - it holds secrets" }
}

# Patterns that only appear when a real secret has been pasted in.
$secretPatterns = [ordered] @{
    'admin password in a settings file'   = "AdminAccountPassword\s*=\s*'[^']+'"
    'GitHub token in a settings file'     = "GitHubToken\s*=\s*'[^']+'"
    'GitHub token'                        = '(ghp_|github_pat_|gho_|ghs_)[A-Za-z0-9_]{20,}'
    'password in a schneegans URL'        = 'AccountPassword\d=(?!CHANGE_ME)[A-Za-z0-9%._~!*()-]+'
    'Wi-Fi key in a WLAN profile'         = 'keyMaterial(>|%3E|&gt;)(?!CHANGE_ME)[^<%&\s.]+'
    'password in an answer file'          = '<Password>\s*<Value>[^<]+</Value>'
}
$textFiles = $trackedFull | Where-Object { $_ -notmatch '\.(jpg|jpeg|png|ico|zip|exe|msi)$' }
$found = $false
foreach ( $file in $textFiles ) {
    $text = [System.IO.File]::ReadAllText( $file )
    foreach ( $label in $secretPatterns.Keys ) {
        if ( $text -match $secretPatterns[$label] ) {
            Fail "$( $file.Substring( $repoRoot.Length + 1 ) ): looks like a $label"
            $found = $true
        }
    }
}
if ( -not $found ) { Pass 'no secrets found' }


# --- 4. Version ------------------------------------------------------------------
$versionText = ( [System.IO.File]::ReadAllText( ( Join-Path $kit 'System\VERSION' ) ) ).Trim()
if ( $versionText -match '^\d+\.\d+\.\d+$' ) { Pass "VERSION is $versionText" } else { Fail "VERSION '$versionText' is not x.y.z" }
if ( $Tag ) {
    if ( ( $Tag -replace '^v', '' ) -eq $versionText ) { Pass "tag $Tag matches VERSION" }
    else { Fail "tag $Tag does not match VERSION $versionText - run tools\New-Release.ps1 rather than tagging by hand" }
}

$changelog = [System.IO.File]::ReadAllText( ( Join-Path $repoRoot 'CHANGELOG.md' ) )
if ( $changelog -match ( '(?m)^## \[' + [regex]::Escape( $versionText ) + '\]' ) ) { Pass "CHANGELOG has an entry for $versionText" }
else { Fail "CHANGELOG.md has no '## [$versionText]' section" }


# --- 5. Per-stick settings --------------------------------------------------------
$sandbox = Join-Path ( [System.IO.Path]::GetTempPath() ) ( 'cps-test-' + [guid]::NewGuid().ToString( 'N' ) )
try {
    [void] [System.IO.Directory]::CreateDirectory( $sandbox )
    foreach ( $f in 'CPS-Config.ps1', 'CPS-Local.example.ps1', 'CPS-LocalSettings.ps1' ) {
        Copy-Item -LiteralPath ( Join-Path $kit "System\$f" ) -Destination $sandbox
    }
    . ( Join-Path $sandbox 'CPS-LocalSettings.ps1' )

    $defaults = & ( Join-Path $sandbox 'CPS-Config.ps1' )
    if ( $defaults.AdminAccountPassword -eq '' -and $defaults.GitHubToken -eq '' ) { Pass 'defaults hold no secrets' }
    else { Fail 'CPS-Config.ps1 defaults contain a password or token' }

    # Awkward characters on purpose: quotes, dollar signs, regex specials.
    $tricky = "it's `$1 a [test] & `$(nope)"
    $ok1 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'AdminAccountPassword' -Value $tricky
    $ok2 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'ZeroTouch' -Value $true
    $ok3 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'PickerTimeoutSeconds' -Value 30
    $ok4 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'AdminAccountPassword' -Value $tricky   # replace, not duplicate

    $merged = & ( Join-Path $sandbox 'CPS-Config.ps1' )
    if ( $ok1 -and $ok2 -and $ok3 -and $ok4 -and
         $merged.AdminAccountPassword -ceq $tricky -and
         $merged.ZeroTouch -eq $true -and
         $merged.PickerTimeoutSeconds -eq 30 ) { Pass 'local settings write, re-read and override the defaults' }
    else { Fail "local settings round trip failed (got password '$( $merged.AdminAccountPassword )', ZeroTouch $( $merged.ZeroTouch ), timeout $( $merged.PickerTimeoutSeconds ))" }

    $count = ( [regex]::Matches( [System.IO.File]::ReadAllText( ( Join-Path $sandbox 'CPS-Local.ps1' ) ), '(?m)^\s*AdminAccountPassword\s*=' ) ).Count
    if ( $count -eq 1 ) { Pass 'setting a key twice replaces it' } else { Fail "AdminAccountPassword appears $count times" }

    $pure = & ( Join-Path $sandbox 'CPS-Config.ps1' ) -DefaultsOnly
    if ( $pure.AdminAccountPassword -eq '' ) { Pass '-DefaultsOnly ignores CPS-Local.ps1' } else { Fail '-DefaultsOnly still applied CPS-Local.ps1' }

    # A broken local file must not stop a build.
    [System.IO.File]::WriteAllText( ( Join-Path $sandbox 'CPS-Local.ps1' ), '@{ this is not valid' )
    $survived = & ( Join-Path $sandbox 'CPS-Config.ps1' ) 3>$null
    if ( $survived -is [hashtable] -and $survived.ContainsKey( 'ZeroTouch' ) ) { Pass 'a broken CPS-Local.ps1 falls back to the defaults' }
    else { Fail 'a broken CPS-Local.ps1 broke CPS-Config.ps1' }
} catch {
    Fail "settings tests crashed: $( $_.Exception.Message )"
} finally {
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction 'SilentlyContinue'
}


Write-Host ''
if ( $failures.Count -gt 0 ) {
    Write-Host "$( $failures.Count ) problem(s) found." -ForegroundColor 'Red'
    exit 1
}
Write-Host 'All checks passed.' -ForegroundColor 'Green'
exit 0
