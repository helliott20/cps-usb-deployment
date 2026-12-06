<#
    CPS-LocalSettings.ps1
    ---------------------
    Reads and writes CPS-Local.ps1, the settings file that belongs to ONE
    stick: the admin password, the GitHub token, and any setting that stick
    overrides.

    Shared by Setup-CPSStick.ps1 (menu option 6) and Update-CPSKit.ps1 (which
    carries old settings across the first time a stick updates itself).

    WHY EDIT THE FILE AS TEXT
    -------------------------
    CPS-Local.ps1 is a PowerShell file people can open in Notepad and add their
    own lines to. Regenerating it from a hashtable would throw away their
    comments and ordering, so a setting is changed by replacing its one line,
    or adding a line just before the closing brace if it is not there yet.
#>

function Get-CPSLocalPath {
    param( [string] $SystemDir )
    return ( Join-Path $SystemDir 'CPS-Local.ps1' )
}

function ConvertTo-CPSLiteral {
    <#
        Turns a value into PowerShell source text. Only the simple types a
        setting can sensibly hold are supported; anything else returns $null
        and the caller skips it.
    #>
    param( $Value )

    if ( $null -eq $Value )   { return '$null' }
    if ( $Value -is [bool] )  { if ( $Value ) { return '$true' } else { return '$false' } }
    if ( $Value -is [int] -or $Value -is [long] -or $Value -is [double] ) {
        return ( [string]::Format( [Globalization.CultureInfo]::InvariantCulture, '{0}', $Value ) )
    }
    if ( $Value -is [string] ) {
        # Single quotes: nothing inside is expanded, and a ' is escaped by
        # doubling it. That is the whole of the escaping rules.
        return "'" + $Value.Replace( "'", "''" ) + "'"
    }
    return $null
}

function New-CPSLocalFile {
    param( [string] $SystemDir )

    $path = Get-CPSLocalPath $SystemDir
    if ( Test-Path -LiteralPath $path ) { return $path }

    $example = Join-Path $SystemDir 'CPS-Local.example.ps1'
    if ( Test-Path -LiteralPath $example ) {
        $text = [System.IO.File]::ReadAllText( $example )
    } else {
        $text = "@{`r`n}`r`n"
    }
    # No BOM: PowerShell 5.1 copes either way, but Notepad and git diff
    # behave better without one.
    [System.IO.File]::WriteAllText( $path, $text, ( New-Object System.Text.UTF8Encoding( $false ) ) )
    return $path
}

function Read-CPSLocalSettings {
    param( [string] $SystemDir )

    $path = Get-CPSLocalPath $SystemDir
    if ( -not ( Test-Path -LiteralPath $path ) ) { return @{} }
    try {
        $value = & $path
        if ( $value -is [hashtable] ) { return $value }
    } catch { }
    return @{}
}

function Set-CPSLocalSetting {
    <#
        Sets one key in CPS-Local.ps1, creating the file if needed.
        Returns $true on success.
    #>
    param(
        [string] $SystemDir,
        [string] $Key,
        $Value
    )

    $literal = ConvertTo-CPSLiteral $Value
    if ( $null -eq $literal ) { return $false }

    $path = New-CPSLocalFile $SystemDir
    $text = [System.IO.File]::ReadAllText( $path )
    $line = "    $Key = $literal"

    # Only look inside the settings table itself. The comment block above it
    # shows example lines (ZeroTouch = $true) that must not be "updated".
    $tableStart = [regex]::Match( $text, '(?m)^[ \t]*@\{' )
    if ( -not $tableStart.Success ) { return $false }
    $head = $text.Substring( 0, $tableStart.Index )
    $body = $text.Substring( $tableStart.Index )

    # An existing, uncommented line for this key.
    $pattern = '(?m)^[ \t]*' + [regex]::Escape( $Key ) + '[ \t]*=.*$'
    $regex   = New-Object System.Text.RegularExpressions.Regex( $pattern )

    if ( $regex.IsMatch( $body ) ) {
        # A MatchEvaluator, not a replacement string: a password containing
        # $1 or $& would otherwise be interpreted as a regex substitution.
        $body = $regex.Replace( $body, [System.Text.RegularExpressions.MatchEvaluator] ( { param( $m ) $line }.GetNewClosure() ), 1 )
        $text = $head + $body
    } else {
        $close = $text.LastIndexOf( '}' )
        if ( $close -lt 0 ) { return $false }
        $text = $text.Substring( 0, $close ).TrimEnd() + "`r`n$line`r`n" + $text.Substring( $close )
    }

    try {
        [System.IO.File]::WriteAllText( $path, $text, ( New-Object System.Text.UTF8Encoding( $false ) ) )
    } catch {
        return $false
    }

    # Prove the file still parses and returns a table. If not, something in
    # the edit went wrong; say so rather than leave a broken settings file.
    $check = Read-CPSLocalSettings $SystemDir
    return ( $check.ContainsKey( $Key ) )
}
