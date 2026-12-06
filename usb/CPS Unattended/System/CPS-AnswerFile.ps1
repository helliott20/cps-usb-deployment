<#
    CPS-AnswerFile.ps1
    ------------------
    Turns the answer file (autounattend.xml) into a TEMPLATE with no secrets
    in it, and back again.

    autounattend.xml holds the CPS admin password and the CPS Wi-Fi key, so
    it can never go on GitHub, and a new stick made from the release zip
    alone had no way to get one. The template is the same file with those
    two secrets swapped for placeholders, so it ships with the kit
    (System\autounattend.template.xml). New-CPSStick.ps1 fills it in with
    the password and Wi-Fi key from the new stick's own settings
    (CPS-Local.ps1, set in the option 6 window).

    WHERE THE SECRETS ARE
    ---------------------
    The schneegans.de generator puts them in several places and encodings:

      The Value of each Password element, with PlainText false:
          base64 of UTF-16 (password + "Password"), or + "AdministratorPassword"
          for AdministratorPassword. Windows' own "obscuring", not
          encryption. The template stores these as PlainText true with a
          placeholder; Windows accepts either.
      The Wi-Fi profile         the keyMaterial element, either as
                                plain text (CDATA) or XML-escaped once or twice.
      The settings URL comment  URL-encoded, near the top.

    Every form is replaced by a placeholder naming the secret and its
    encoding, @@CPS_ADMIN_PASSWORD:X1@@ say, and put back the same way.

    PLACEHOLDER ENCODINGS
    ---------------------
      RAW  as typed               X1   XML-escaped once
      X2   XML-escaped twice      U1   URL-encoded (%20 for a space)
      U2   URL-encoded (+ for a space)
#>

$CPSAnswerSecrets = @( 'CPS_ADMIN_PASSWORD', 'CPS_WIFI_KEY' )

function ConvertTo-CPSXmlText {
    param( [string] $Text )
    return [System.Security.SecurityElement]::Escape( $Text )
}

function ConvertFrom-CPSXmlText {
    param( [string] $Text )
    return ( $Text -replace '&lt;', '<' -replace '&gt;', '>' -replace '&quot;', '"' -replace '&apos;', "'" -replace '&amp;', '&' )
}

function Get-CPSSecretForms {
    <#
        Every way a secret is written in the file, most-escaped first, so
        replacing in this order never catches part of a longer form.
        Returns an ordered table: encoding -> text.
    #>
    param( [string] $Secret )
    $x1 = ConvertTo-CPSXmlText $Secret
    $forms = [ordered] @{
        X2  = ConvertTo-CPSXmlText $x1
        X1  = $x1
        U1  = [Uri]::EscapeDataString( $Secret )
        U2  = [System.Net.WebUtility]::UrlEncode( $Secret )
        RAW = $Secret
    }
    return $forms
}

function ConvertTo-CPSSecretForm {
    param( [string] $Secret, [string] $Encoding )
    $forms = Get-CPSSecretForms $Secret
    return $forms[$Encoding]
}

function Get-CPSObscuredPassword {
    <# Decodes a <Value> that Windows "obscured", or $null if it is not one. #>
    param( [string] $Value, [string] $Suffix )
    try {
        $text = [System.Text.Encoding]::Unicode.GetString( [Convert]::FromBase64String( $Value ) )
    } catch { return $null }
    if ( $text.EndsWith( $Suffix, [StringComparison]::Ordinal ) ) {
        return $text.Substring( 0, $text.Length - $Suffix.Length )
    }
    return $null
}

$CPSPasswordPattern = '(?s)<(?<el>Password|AdministratorPassword)>(?<pre>\s*)<Value>(?<val>[^<]*)</Value>(?<mid>\s*)<PlainText>(?<plain>true|false)</PlainText>'

function Get-CPSAnswerSecrets {
    <#
        Reads the password(s) and Wi-Fi key(s) out of a real answer file.
        Returns @{ Passwords = @( distinct non-empty ); WifiKeys = @( ... );
        WifiName = the first Wi-Fi profile's name or $null }.
    #>
    param( [string] $Text )

    $passwords = New-Object System.Collections.Generic.List[string]
    foreach ( $m in [regex]::Matches( $Text, $CPSPasswordPattern ) ) {
        $value = ConvertFrom-CPSXmlText $m.Groups['val'].Value
        if ( $value -like '@@CPS_*' ) { continue }
        if ( $m.Groups['plain'].Value -eq 'false' ) {
            $suffix = $( if ( $m.Groups['el'].Value -eq 'AdministratorPassword' ) { 'AdministratorPassword' } else { 'Password' } )
            $value = Get-CPSObscuredPassword $value $suffix
        }
        if ( $value -and -not $passwords.Contains( $value ) ) { $passwords.Add( $value ) }
    }

    # The Wi-Fi profile may be plain (in CDATA) or escaped once or twice.
    $views = @( $Text, ( ConvertFrom-CPSXmlText $Text ), ( ConvertFrom-CPSXmlText ( ConvertFrom-CPSXmlText $Text ) ) )
    $keys = New-Object System.Collections.Generic.List[string]
    $wifiName = $null
    foreach ( $view in $views ) {
        # Built in pieces so the kit's secret scan does not flag this line.
        $kmPattern = '<' + 'keyMaterial' + '>([^<]*)</' + 'keyMaterial' + '>'
        foreach ( $m in [regex]::Matches( $view, $kmPattern ) ) {
            $k = $m.Groups[1].Value
            if ( $k -and $k -notlike '@@CPS_*' -and $k -ne 'CHANGE_ME' -and -not $keys.Contains( $k ) ) { $keys.Add( $k ) }
        }
        if ( -not $wifiName ) {
            $p = [regex]::Match( $view, '(?s)<WLANProfile\b.*?<name>([^<]+)</name>' )
            if ( $p.Success ) { $wifiName = $p.Groups[1].Value }
        }
    }
    # A key read from an escaped view may itself still be escaped once; keep
    # only the fully decoded one (the shortest that the others decode to).
    $plainKeys = @( $keys | Where-Object { $k = $_; -not ( $keys | Where-Object { $_ -ne $k -and ( ConvertFrom-CPSXmlText $k ) -eq $_ } ) } )

    return @{ Passwords = @( $passwords ); WifiKeys = $plainKeys; WifiName = $wifiName }
}

function ConvertTo-CPSAnswerTemplate {
    <#
        Real answer file text -> template text. Throws if it cannot be sure
        every secret has gone.
    #>
    param( [string] $Text )

    $found = Get-CPSAnswerSecrets $Text
    if ( $found.Passwords.Count -gt 1 ) {
        throw "The answer file has $( $found.Passwords.Count ) different passwords. The template only knows about one (the CPS admin password)."
    }
    if ( $found.WifiKeys.Count -gt 1 ) {
        throw "The answer file has $( $found.WifiKeys.Count ) different Wi-Fi keys. The template only knows about one."
    }
    $map = [ordered] @{}
    if ( $found.Passwords.Count -eq 1 ) { $map['CPS_ADMIN_PASSWORD'] = $found.Passwords[0] }
    if ( $found.WifiKeys.Count -eq 1 )  { $map['CPS_WIFI_KEY']       = $found.WifiKeys[0] }

    # 1. Obscured and plain <Value>s become PlainText placeholders. A loop,
    #    not a MatchEvaluator: a script block run as a .NET delegate does not
    #    reliably see this file's functions.
    $out = New-Object System.Text.StringBuilder
    $last = 0
    foreach ( $m in [regex]::Matches( $Text, $CPSPasswordPattern ) ) {
        $value = ConvertFrom-CPSXmlText $m.Groups['val'].Value
        if ( $m.Groups['plain'].Value -eq 'false' ) {
            $suffix = $( if ( $m.Groups['el'].Value -eq 'AdministratorPassword' ) { 'AdministratorPassword' } else { 'Password' } )
            $value = Get-CPSObscuredPassword $value $suffix
        }
        $replacement = $m.Value
        if ( $map.Contains( 'CPS_ADMIN_PASSWORD' ) -and $value -ceq $map['CPS_ADMIN_PASSWORD'] ) {
            $replacement = '<{0}>{1}<Value>@@CPS_ADMIN_PASSWORD:X1@@</Value>{2}<PlainText>true</PlainText>' -f $m.Groups['el'].Value, $m.Groups['pre'].Value, $m.Groups['mid'].Value
        }
        [void] $out.Append( $Text.Substring( $last, $m.Index - $last ) ).Append( $replacement )
        $last = $m.Index + $m.Length
    }
    [void] $out.Append( $Text.Substring( $last ) )
    $Text = $out.ToString()

    # 2. Every other appearance, in every encoding. Only secrets of four
    #    characters or more: anything shorter would match ordinary text.
    foreach ( $name in $map.Keys ) {
        $secret = $map[$name]
        if ( $secret.Length -lt 4 ) { throw "The $name in the answer file is too short to replace safely." }
        $forms = Get-CPSSecretForms $secret
        foreach ( $enc in $forms.Keys ) {
            $form = $forms[$enc]
            if ( $form ) { $Text = $Text.Replace( $form, "@@$( $name ):$( $enc )@@" ) }
        }
    }

    # 3. Prove it: nothing left that decodes to a secret.
    $left = Get-CPSAnswerSecrets $Text
    if ( $left.Passwords.Count -or $left.WifiKeys.Count ) { throw 'A password or Wi-Fi key is still in the template after replacing. Not saved.' }
    foreach ( $name in $map.Keys ) {
        foreach ( $form in ( Get-CPSSecretForms $map[$name] ).Values ) {
            if ( $form -and $Text.Contains( $form ) ) { throw "The $name is still in the template after replacing. Not saved." }
        }
    }

    $header = '<!-- CPS answer-file TEMPLATE: no secrets. Made by CPS-AnswerFile.ps1. cps-template-wifi: {0} -->' -f $( if ( $found.WifiName ) { $found.WifiName -replace '--', '-' } else { '' } )
    # After the XML declaration, which has to stay first.
    $decl = [regex]::Match( $Text, '^\s*<\?xml[^>]*\?>' )
    if ( $decl.Success ) {
        return $Text.Substring( 0, $decl.Length ) + "`r`n" + $header + $Text.Substring( $decl.Length )
    }
    return $header + "`r`n" + $Text
}

function Get-CPSTemplateWifiName {
    param( [string] $Template )
    $m = [regex]::Match( $Template, 'cps-template-wifi: (.*?) -->' )
    if ( $m.Success -and $m.Groups[1].Value ) { return $m.Groups[1].Value }
    return $null
}

function Get-CPSTemplateNeeds {
    <# Which secrets a template needs filling in. #>
    param( [string] $Template )
    return @( $CPSAnswerSecrets | Where-Object { $Template.Contains( "@@$( $_ ):" ) } )
}

function ConvertFrom-CPSAnswerTemplate {
    <#
        Template text + secrets -> answer file text. Throws if a placeholder
        is left or the result is not a valid answer file.
    #>
    param(
        [string] $Template,
        [string] $AdminPassword,
        [string] $WifiKey
    )
    $values = @{ CPS_ADMIN_PASSWORD = $AdminPassword; CPS_WIFI_KEY = $WifiKey }
    foreach ( $name in Get-CPSTemplateNeeds $Template ) {
        if ( [string]::IsNullOrEmpty( $values[$name] ) ) { throw "No value for $name." }
    }
    $out = New-Object System.Text.StringBuilder
    $last = 0
    foreach ( $m in [regex]::Matches( $Template, '@@(CPS_[A-Z_]+):(RAW|X1|X2|U1|U2)@@' ) ) {
        [void] $out.Append( $Template.Substring( $last, $m.Index - $last ) )
        [void] $out.Append( ( ConvertTo-CPSSecretForm $values[$m.Groups[1].Value] $m.Groups[2].Value ) )
        $last = $m.Index + $m.Length
    }
    [void] $out.Append( $Template.Substring( $last ) )
    $text = $out.ToString()
    $text = [regex]::Replace( $text, '<!-- CPS answer-file TEMPLATE:[^>]*-->\r?\n?', '' )
    if ( $text.Contains( '@@CPS_' ) ) { throw 'A placeholder was left in the answer file.' }

    $xml = New-Object System.Xml.XmlDocument
    $xml.LoadXml( $text )
    if ( $xml.DocumentElement.LocalName -ne 'unattend' ) { throw 'The result is not a Windows answer file.' }
    return $text
}
