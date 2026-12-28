<#
    CPS-LocalSettings.ps1
    ---------------------
    Reads and writes CPS-Local.ps1, the settings file that belongs to ONE
    stick: the admin password, the GitHub token, the Wi-Fi networks, and any
    setting that stick overrides.

    Shared by Setup-CPSStick.ps1 (menu option 6) and Update-CPSKit.ps1 (which
    carries old settings across the first time a stick updates itself).

    WHY EDIT THE FILE AS TEXT
    -------------------------
    CPS-Local.ps1 is a PowerShell file people can open in Notepad and add their
    own lines to. Regenerating it from a hashtable would throw away their
    comments and ordering, so a setting is changed by replacing just that
    setting's text, or adding it just before the closing brace if it is not
    there yet.

    PowerShell's own parser finds where a setting starts and ends, so a value
    written over several lines by hand (a list of Wi-Fi networks, say) is
    replaced whole, and an example inside a comment is never touched.
#>

function Get-CPSLocalPath {
    param( [string] $SystemDir )
    return ( Join-Path $SystemDir 'CPS-Local.ps1' )
}

function ConvertTo-CPSLiteral {
    <#
        Turns a value into PowerShell source text. Supports the types a
        setting can sensibly hold: $null, true/false, numbers, text, lists of
        those, and tables of those (one Wi-Fi network is a table). Anything
        else returns $null and the caller skips it.

        -Indent is the indentation of the line the value starts on. A list of
        tables is written one table per line, indented one step further.
    #>
    param(
        $Value,
        [int] $Indent = 4
    )

    if ( $null -eq $Value )   { return '$null' }
    if ( $Value -is [bool] )  { if ( $Value ) { return '$true' } else { return '$false' } }
    if ( $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] ) {
        return ( [string]::Format( [Globalization.CultureInfo]::InvariantCulture, '{0}', $Value ) )
    }
    if ( $Value -is [string] ) {
        # Single quotes: nothing inside is expanded, and a ' is escaped by
        # doubling it. That is the whole of the escaping rules. Curly quotes
        # count as quotes to PowerShell too, so they are doubled as well.
        $escaped = $Value -replace "(['\u2018\u2019\u201A\u201B])", '$1$1'
        return "'" + $escaped + "'"
    }
    if ( $Value -is [System.Collections.IDictionary] ) {
        # An [ordered] table keeps its order; a plain one is sorted so the
        # file does not reshuffle every time it is saved.
        $keys = @( $Value.Keys )
        if ( $Value -is [hashtable] ) { $keys = @( $keys | Sort-Object ) }
        $parts = @()
        foreach ( $k in $keys ) {
            if ( [string] $k -notmatch '^[A-Za-z_][A-Za-z0-9_]*$' ) { return $null }
            $inner = ConvertTo-CPSLiteral -Value $Value[$k] -Indent ( $Indent + 4 )
            if ( $null -eq $inner ) { return $null }
            $parts += "$k = $inner"
        }
        if ( $parts.Count -eq 0 ) { return '@{}' }
        return '@{ ' + ( $parts -join '; ' ) + ' }'
    }
    if ( $Value -is [System.Collections.IList] ) {
        $items = @()
        $multiLine = $false
        foreach ( $item in $Value ) {
            if ( $item -is [System.Collections.IDictionary] ) { $multiLine = $true }
            $inner = ConvertTo-CPSLiteral -Value $item -Indent ( $Indent + 4 )
            if ( $null -eq $inner ) { return $null }
            $items += $inner
        }
        if ( $items.Count -eq 0 ) { return '@()' }
        if ( -not $multiLine ) { return '@( ' + ( $items -join ', ' ) + ' )' }
        $pad   = ' ' * ( $Indent + 4 )
        $close = ' ' * $Indent
        return "@(`r`n" + ( ( $items | ForEach-Object { $pad + $_ } ) -join "`r`n" ) + "`r`n$close)"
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

function Get-CPSLocalTableAst {
    <#
        Parses the text of CPS-Local.ps1 and returns the settings table (the
        first @{ } in the file), or $null if the file does not parse or has
        no table.
    #>
    param( [string] $Text )

    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput( $Text, [ref] $tokens, [ref] $errors )
    if ( $errors -and $errors.Count -gt 0 ) { return $null }
    return $ast.Find( { param( $node ) $node -is [System.Management.Automation.Language.HashtableAst] }, $true )
}

function Set-CPSLocalSetting {
    <#
        Sets one key in CPS-Local.ps1, creating the file if needed.
        Returns $true on success. The file is only written if the result
        still loads and holds the new key, so a failed edit never leaves a
        broken settings file behind.
    #>
    param(
        [string] $SystemDir,
        [string] $Key,
        $Value
    )

    if ( $Key -notmatch '^[A-Za-z_][A-Za-z0-9_]*$' ) { return $false }
    $literal = ConvertTo-CPSLiteral -Value $Value -Indent 4
    if ( $null -eq $literal ) { return $false }

    $path = New-CPSLocalFile $SystemDir
    $text = [System.IO.File]::ReadAllText( $path )

    $table = Get-CPSLocalTableAst $text
    if ( $null -eq $table ) { return $false }

    $pair = $null
    foreach ( $kv in $table.KeyValuePairs ) {
        $name = $null
        if ( $kv.Item1 -is [System.Management.Automation.Language.StringConstantExpressionAst] ) { $name = $kv.Item1.Value }
        if ( $name -and $name -eq $Key ) { $pair = $kv }
    }

    $line = "$Key = $literal"
    if ( $pair ) {
        # Replace from the start of the key to the end of its value. The
        # indentation in front and any comment after it are left alone.
        $start = $pair.Item1.Extent.StartOffset
        $end   = $pair.Item2.Extent.EndOffset
        $text  = $text.Substring( 0, $start ) + $line + $text.Substring( $end )
    } else {
        $close = $table.Extent.EndOffset - 1      # the closing brace
        $text  = $text.Substring( 0, $close ).TrimEnd() + "`r`n    $line`r`n" + $text.Substring( $close )
    }

    # Prove the new text still loads and returns a table holding the key
    # BEFORE writing it over the old file.
    try {
        $check = & ( [scriptblock]::Create( $text ) )
        if ( -not ( $check -is [hashtable] ) -or -not $check.ContainsKey( $Key ) ) { return $false }
    } catch {
        return $false
    }

    try {
        [System.IO.File]::WriteAllText( $path, $text, ( New-Object System.Text.UTF8Encoding( $false ) ) )
    } catch {
        return $false
    }

    $reread = Read-CPSLocalSettings $SystemDir
    return ( $reread.ContainsKey( $Key ) )
}


function ConvertTo-CPSModelList {
    <#
        A models setting as a tidy list of @{ Id = '8DF7'; Name = '...' },
        whether it was written as tables or as plain codes. Upper case, no
        duplicates, and only codes matching $Pattern.
    #>
    param( $Models, [string] $Pattern )
    $out  = @()
    $seen = @{}
    foreach ( $m in @( $Models ) ) {
        if ( $null -eq $m ) { continue }
        $id = ''; $name = ''
        if ( $m -is [System.Collections.IDictionary] ) { $id = "$( $m.Id )"; $name = "$( $m.Name )" } else { $id = "$m" }
        $id = $id.Trim().ToUpperInvariant()
        if ( $id -notmatch $Pattern -or $seen.ContainsKey( $id ) ) { continue }
        $seen[$id] = $true
        $out += [ordered] @{ Id = $id; Name = $name.Trim() }
    }
    return $out
}

function Get-CPSHPModelList {
    <# HPModels. Ids are HP's 4-character platform IDs. #>
    param( $Config )
    return ( ConvertTo-CPSModelList -Models $Config.HPModels -Pattern '^[0-9A-F]{4}$' )
}

function Get-CPSLenovoModelList {
    <# LenovoModels. Ids are Lenovo's 4-character machine types, e.g. 21HM. #>
    param( $Config )
    return ( ConvertTo-CPSModelList -Models $Config.LenovoModels -Pattern '^[0-9A-Z]{4}$' )
}
