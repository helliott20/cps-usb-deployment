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
      5. The per-stick settings code works: writing, re-reading, quoting,
         and the Wi-Fi network list and the profiles built from it.
      6. The answer-file template round trip works, the stick Wi-Fi call is
         added to an answer file correctly, and the kit's template
         (if there is one) holds no secrets.
      7. Installers run the way a build runs them: output into the app's
         log file and off the screen, exit codes kept, and the build waits
         for installers that hand over to a second copy of themselves.
      8. The taskbar-on-the-main-display-only setting reaches the current
         user and a hive file standing in for the Default profile, and the
         hive is unloaded afterwards. Needs administrator (GitHub's runners
         are); skipped otherwise.
      9. Drivers: the HP and Lenovo model lists, reading a Lenovo package,
         picking the drivers in a package that match a laptop, and holding
         back Windows Update's drivers and letting them go again.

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
    'password in a schneegans URL'        = 'AccountPassword\d=(?!CHANGE_ME|@@CPS_)[A-Za-z0-9%._~!*()-]+'
    'Wi-Fi key in a WLAN profile'         = 'keyMaterial(>|%3E|&gt;)(?!CHANGE_ME|@@CPS_)[^<%&\s.]+'
    'Wi-Fi password in a settings file'   = "(?<![A-Za-z])Password\s*=\s*'(?!CHANGE_ME')[^']+'"
    'password in an answer file'          = '<(Administrator)?Password>\s*<Value>(?!@@CPS_)[^<]+</Value>'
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

    # --- Wi-Fi networks ---
    . ( Join-Path $kit 'System\CPS-Tasks.ps1' )
    Remove-Item -LiteralPath ( Join-Path $sandbox 'CPS-Local.ps1' ) -Force

    # Awkward characters again, in the password and the name.
    $wifiPw = "a'b`$c&d<e>`"f `$1 [x]"
    $homeName = "Harry's home"
    $nets = @(
        [ordered] @{ Name = 'CPS Test'; Password = $wifiPw; Security = 'WPA2'; Hidden = $false; Enabled = $true }
        [ordered] @{ Name = $homeName; Password = ''; Security = 'Open'; Hidden = $true; Enabled = $false }
    )
    $okW1 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'WifiNetworks' -Value $nets
    $okW2 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'WifiNetworks' -Value $nets   # replace, not duplicate
    $cfg  = & ( Join-Path $sandbox 'CPS-Config.ps1' )
    $all  = @( Get-CPSWifiNetworks -Config $cfg -IncludeDisabled )
    $on   = @( Get-CPSWifiNetworks -Config $cfg )
    if ( $okW1 -and $okW2 -and $all.Count -eq 2 -and $on.Count -eq 1 -and
         $all[0].Name -ceq 'CPS Test' -and $all[0].Password -ceq $wifiPw -and $all[0].Security -eq 'WPA2' -and
         $all[1].Name -ceq $homeName -and $all[1].Security -eq 'Open' -and $all[1].Hidden -and -not $all[1].Enabled ) {
        Pass 'Wi-Fi networks write, re-read and keep their order and options'
    } else {
        Fail "Wi-Fi round trip failed (ok $okW1/$okW2, $( $all.Count ) networks, $( $on.Count ) enabled)"
    }
    $count = ( [regex]::Matches( [System.IO.File]::ReadAllText( ( Join-Path $sandbox 'CPS-Local.ps1' ) ), '(?m)^\s*WifiNetworks\s*=' ) ).Count
    if ( $count -eq 1 ) { Pass 'setting the Wi-Fi list twice replaces it' } else { Fail "WifiNetworks appears $count times" }

    # A list written over several lines by hand is replaced whole, and the
    # settings around it survive.
    $handText = "@{`r`n    WifiNetworks = @(`r`n        @{ Name = 'Old one'; Password = 'CHANGE_ME' }`r`n        @{ Name = 'Old two'; Password = 'CHANGE_ME' }`r`n    )`r`n    ZeroTouch = `$true   # keep me`r`n}`r`n"
    [System.IO.File]::WriteAllText( ( Join-Path $sandbox 'CPS-Local.ps1' ), $handText )
    $newPw = 'x' * 12
    $okW3 = Set-CPSLocalSetting -SystemDir $sandbox -Key 'WifiNetworks' -Value @( [ordered] @{ Name = 'New'; Password = $newPw } )
    $cfg  = & ( Join-Path $sandbox 'CPS-Config.ps1' )
    $all  = @( Get-CPSWifiNetworks -Config $cfg -IncludeDisabled )
    $after = [System.IO.File]::ReadAllText( ( Join-Path $sandbox 'CPS-Local.ps1' ) )
    if ( $okW3 -and $all.Count -eq 1 -and $all[0].Name -eq 'New' -and $all[0].Password -ceq $newPw -and $all[0].Enabled -and
         $cfg.ZeroTouch -eq $true -and $after -match '# keep me' -and $after -notmatch 'Old one' ) {
        Pass 'a hand-written multi-line Wi-Fi list is replaced whole'
    } else {
        Fail "replacing a multi-line Wi-Fi list failed (ok $okW3, $( $all.Count ) networks, ZeroTouch $( $cfg.ZeroTouch ))"
    }

    # The profile XML netsh imports.
    $nsUri = 'http://www.microsoft.com/networking/WLAN/profile/v1'
    $net1 = [pscustomobject] @{ Name = 'CPS Test'; Password = $wifiPw; Security = 'WPA2'; Hidden = $false; Enabled = $true }
    $net2 = [pscustomobject] @{ Name = $homeName; Password = ''; Security = 'Open'; Hidden = $true; Enabled = $true }
    $net3 = [pscustomobject] @{ Name = 'Six'; Password = $newPw; Security = 'WPA3'; Hidden = $false; Enabled = $true }
    $docs = foreach ( $n in $net1, $net2, $net3 ) {
        $d = New-Object System.Xml.XmlDocument
        $d.LoadXml( ( New-CPSWifiProfileXml -Network $n ) )
        $m = New-Object System.Xml.XmlNamespaceManager( $d.NameTable )
        $m.AddNamespace( 'w', $nsUri )
        ,@( $d, $m )
    }
    $k = 'key' + 'Material'
    $x1 = $docs[0]; $x2 = $docs[1]; $x3 = $docs[2]
    if ( $x1[0].SelectSingleNode( "//w:sharedKey/w:$k", $x1[1] ).InnerText -ceq $wifiPw -and
         $x1[0].SelectSingleNode( '//w:authentication', $x1[1] ).InnerText -eq 'WPA2PSK' -and
         $x1[0].SelectSingleNode( '//w:SSID/w:name', $x1[1] ).InnerText -ceq 'CPS Test' -and
         $x1[0].SelectSingleNode( '//w:SSID/w:hex', $x1[1] ).InnerText -eq '4350532054657374' -and
         -not $x1[0].SelectSingleNode( '//w:nonBroadcast', $x1[1] ) -and
         $x2[0].SelectSingleNode( '//w:authentication', $x2[1] ).InnerText -eq 'open' -and
         -not $x2[0].SelectSingleNode( '//w:sharedKey', $x2[1] ) -and
         $x2[0].SelectSingleNode( '//w:nonBroadcast', $x2[1] ).InnerText -eq 'true' -and
         $x3[0].SelectSingleNode( '//w:authentication', $x3[1] ).InnerText -eq 'WPA3SAE' ) {
        Pass 'Wi-Fi profile XML is built correctly (WPA2, WPA3, open and hidden)'
    } else {
        Fail 'Wi-Fi profile XML is wrong'
    }
} catch {
    Fail "settings tests crashed: $( $_.Exception.Message )"
} finally {
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction 'SilentlyContinue'
}


# --- 6. Answer-file template ------------------------------------------------------
try {
    . ( Join-Path $kit 'System\CPS-AnswerFile.ps1' )
    # A made-up answer file with the secrets in every form the generator
    # uses. Element names come from variables so the secret scan above does
    # not flag this test itself.
    $pw  = "Pa`$`$ w0rd&<x>'q"
    $key = 'Wifi&Key "123"'
    $v   = 'Value'
    $km  = 'keyMaterial'
    function ConvertTo-Obscured { param( $s, $suffix ) [Convert]::ToBase64String( [Text.Encoding]::Unicode.GetBytes( $s + $suffix ) ) }
    $x2k = [Security.SecurityElement]::Escape( [Security.SecurityElement]::Escape( $key ) )
    $real = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
<!--https://schneegans.de/windows/unattend-generator/?AccountPassword0=$( [Uri]::EscapeDataString( $pw ) )&WifiKey=$( [Net.WebUtility]::UrlEncode( $key ) )-->
<settings pass="oobeSystem"><component>
<UserAccounts><AdministratorPassword><$v>$( ConvertTo-Obscured $pw 'AdministratorPassword' )</$v><PlainText>false</PlainText></AdministratorPassword>
<LocalAccounts><LocalAccount><Password>
  <$v>$( ConvertTo-Obscured $pw 'Password' )</$v>
  <PlainText>false</PlainText>
</Password><Name>CPS</Name></LocalAccount></LocalAccounts></UserAccounts>
<AutoLogon><Password><$v>$( ConvertTo-Obscured $pw 'Password' )</$v><PlainText>false</PlainText></Password></AutoLogon>
</component></settings>
<Extensions xmlns="https://schneegans.de/windows/unattend-generator/">
<File path="C:\Windows\Setup\Scripts\Wifi.xml"><![CDATA[<WLANProfile><name>CPS Wi-Fi Network</name><$km>$key</$km></WLANProfile>]]></File>
<File path="x.ps1">`$p = '&lt;WLANProfile&gt;&lt;name&gt;CPS Wi-Fi Network&lt;/name&gt;&lt;$km&gt;$x2k&lt;/$km&gt;'</File>
</Extensions>
</unattend>
"@
    $tpl = ConvertTo-CPSAnswerTemplate $real
    $leaks = @( @( $pw, $key, ( ConvertTo-Obscured $pw 'Password' ), ( ConvertTo-Obscured $pw 'AdministratorPassword' ), [Uri]::EscapeDataString( $pw ) ) | Where-Object { $tpl.Contains( $_ ) } )
    if ( $leaks.Count -eq 0 ) { Pass 'answer-file template has no secrets' } else { Fail 'answer-file template still contains a secret' }
    if ( ( Get-CPSTemplateWifiName $tpl ) -eq 'CPS Wi-Fi Network' ) { Pass 'answer-file template records the Wi-Fi network' } else { Fail 'answer-file template lost the Wi-Fi network name' }
    $back = ConvertFrom-CPSAnswerTemplate -Template $tpl -AdminPassword $pw -WifiKey $key
    $got = Get-CPSAnswerSecrets $back
    if ( $got.Passwords.Count -eq 1 -and $got.Passwords[0] -ceq $pw -and $got.WifiKeys.Count -eq 1 -and $got.WifiKeys[0] -ceq $key -and
         $back.Contains( "<$km>$key</$km>" ) -and $back.Contains( $x2k ) ) { Pass 'answer file made from the template has the password and Wi-Fi key back' }
    else { Fail 'answer file made from the template is wrong' }

    # The stick's own Wi-Fi during Windows Setup: a call to Add-CPSWifi.ps1
    # added to the specialize pass, after the commands already there.
    $wcmNs = 'http://schemas.microsoft.com/WMIConfig/2002/State'
    $spec = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="$wcmNs">
<settings pass="specialize"><component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"><RunSynchronous>
<RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>cmd /c one</Path></RunSynchronousCommand>
<RunSynchronousCommand wcm:action="add"><Order>12</Order><Path>cmd /c two</Path></RunSynchronousCommand>
</RunSynchronous></component></settings>
</unattend>
"@
    $hooked = Add-CPSAnswerWifiHook $spec
    $again  = Add-CPSAnswerWifiHook $hooked
    $hx = New-Object System.Xml.XmlDocument; $hx.LoadXml( $hooked )
    $nsU = New-Object System.Xml.XmlNamespaceManager( $hx.NameTable )
    $nsU.AddNamespace( 'u', 'urn:schemas-microsoft-com:unattend' )
    $cmds = @( $hx.SelectNodes( "//u:settings[@pass='specialize']//u:RunSynchronousCommand", $nsU ) )
    $last = $cmds[-1]
    if ( $cmds.Count -eq 3 -and $last.SelectSingleNode( 'u:Order', $nsU ).InnerText -eq '13' -and
         $last.SelectSingleNode( 'u:Path', $nsU ).InnerText -eq ( Get-CPSWifiHookCommand ) -and
         $last.GetAttribute( 'action', $wcmNs ) -eq 'add' -and
         ( Get-CPSWifiHookCommand ).Length -le 259 -and
         $again -ceq $hooked -and $hooked -match '^<\?xml[^>]*utf-8' ) {
        Pass 'answer file gets the stick Wi-Fi call in its specialize pass, once'
    } else {
        Fail "adding the stick Wi-Fi call to the answer file went wrong ($( $cmds.Count ) commands)"
    }
    # An answer file with no specialize pass at all still gets one.
    $bare = Add-CPSAnswerWifiHook "<?xml version=`"1.0`" encoding=`"utf-8`"?>`r`n<unattend xmlns=`"urn:schemas-microsoft-com:unattend`"></unattend>"
    $bx = New-Object System.Xml.XmlDocument; $bx.LoadXml( $bare )
    $nsU = New-Object System.Xml.XmlNamespaceManager( $bx.NameTable )
    $nsU.AddNamespace( 'u', 'urn:schemas-microsoft-com:unattend' )
    if ( @( $bx.SelectNodes( "//u:settings[@pass='specialize']/u:component[@name='Microsoft-Windows-Deployment']/u:RunSynchronous/u:RunSynchronousCommand", $nsU ) ).Count -eq 1 ) {
        Pass 'answer file with no specialize pass gets one for the stick Wi-Fi call'
    } else {
        Fail 'answer file with no specialize pass did not get the stick Wi-Fi call'
    }

    # Every stick script (Wi-Fi, the apps needed before the first sign-in,
    # then the saved drivers) is added once, in order, and an answer file that already has
    # the Wi-Fi call only gets the missing ones.
    $both = Add-CPSAnswerHooks $spec
    $bx2 = New-Object System.Xml.XmlDocument; $bx2.LoadXml( $both )
    $nsU = New-Object System.Xml.XmlNamespaceManager( $bx2.NameTable )
    $nsU.AddNamespace( 'u', 'urn:schemas-microsoft-com:unattend' )
    $paths = @( $bx2.SelectNodes( "//u:settings[@pass='specialize']//u:RunSynchronousCommand/u:Path", $nsU ) | ForEach-Object { $_.InnerText } )
    $fromWifi = Add-CPSAnswerHooks $hooked
    $longest = ( $CPSAnswerHooks | ForEach-Object { ( Get-CPSAnswerHookCommand -Script $_.Script ).Length } | Measure-Object -Maximum ).Maximum
    if ( $paths.Count -eq 5 -and $paths[2] -like '*Add-CPSWifi.ps1*' -and $paths[3] -like '*Install-CPSEarlyApps.ps1*' -and $paths[4] -like '*Install-CPSSetupDrivers.ps1*' -and
         ( Add-CPSAnswerHooks $both ) -ceq $both -and @( Get-CPSMissingAnswerHooks $both ).Count -eq 0 -and
         @( Get-CPSMissingAnswerHooks $hooked ).Count -eq 2 -and $fromWifi.Contains( 'Install-CPSEarlyApps.ps1' ) -and $fromWifi.Contains( 'Install-CPSSetupDrivers.ps1' ) -and
         $longest -le 259 ) {
        Pass 'answer file gets the Wi-Fi, early-apps and saved-drivers calls once each, in order'
    } else {
        Fail "adding the stick's setup scripts to the answer file went wrong ($( $paths.Count ) commands)"
    }
    foreach ( $h in $CPSAnswerHooks ) {
        if ( -not ( Test-Path -LiteralPath ( Join-Path $kit "System\$( $h.Script )" ) ) ) { Fail "the answer file is set to call System\$( $h.Script ), which is not in the kit" }
    }

    # The real template in the kit, once there is one.
    $kitTemplate = Join-Path $kit 'System\autounattend.template.xml'
    if ( Test-Path -LiteralPath $kitTemplate ) {
        $t = [System.IO.File]::ReadAllText( $kitTemplate )
        $s = Get-CPSAnswerSecrets $t
        if ( $s.Passwords.Count -eq 0 -and $s.WifiKeys.Count -eq 0 ) { Pass 'autounattend.template.xml holds no password or Wi-Fi key' }
        else { Fail 'autounattend.template.xml contains a password or Wi-Fi key - remake it with tools\New-AnswerTemplate.ps1' }
        try { [void] ( ConvertFrom-CPSAnswerTemplate -Template $t -AdminPassword 'test-only-1' -WifiKey 'test-only-2' ); Pass 'autounattend.template.xml fills in to a valid answer file' }
        catch { Fail "autounattend.template.xml does not fill in: $( $_.Exception.Message )" }
    }
} catch {
    Fail "answer-file template tests crashed: $( $_.Exception.Message )"
}



# --- 7. Running installers -------------------------------------------------------
# A stand-in for d&b's ArrayCalc bootstrapper: a windowed program that attaches
# itself to its parent's console and prints its log there, and that can
# relaunch itself and exit at once, leaving the copy to do the work. The build
# must keep that output off the screen and in the app's log file, and must not
# move on to the next app until the copy has finished.
Write-Host ''
try {
    . ( Join-Path $kit 'System\CPS-Tasks.ps1' )
    $box = Join-Path ( [System.IO.Path]::GetTempPath() ) ( 'CPSInstTest_' + [guid]::NewGuid().ToString( 'N' ) )
    New-Item -Path $box -ItemType 'Directory' -Force | Out-Null
    $fakeExe = Join-Path $box 'FakeSetup.exe'
    $src = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
public static class FakeSetup {
    [DllImport("kernel32.dll")] static extern bool AttachConsole(int pid);
    [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    public static int Main(string[] args) {
        string mode = args.Length > 0 ? args[0] : "";
        if (mode == "relaunch") {
            ProcessStartInfo psi = new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName, "child \"" + args[1] + "\"");
            psi.UseShellExecute = false;
            Process.Start(psi);
            return 0;
        }
        if (mode == "stdout") {
            Console.Out.WriteLine("[Info] plain output");
            Console.Out.Flush();
            return 0;
        }
        bool attached = AttachConsole(-1);
        IntPtr w = GetConsoleWindow();
        if (mode == "/q") { File.WriteAllText(args[1], "attached=" + attached + " visible=" + (w != IntPtr.Zero && IsWindowVisible(w))); }
        Console.Out.WriteLine("[Info] [bootstrapper]: fake installer output");
        Console.Out.Flush();
        Thread.Sleep(3000);
        if (mode == "child") { File.WriteAllText(args[1], "done"); return 0; }
        return 3010;
    }
}
'@
    Add-Type -TypeDefinition $src -OutputAssembly $fakeExe -OutputType 'WindowsApplication'

    # Like ArrayCalc: attaches to its parent's console. Exit code kept, and it
    # waited for the program. What it prints goes to an invisible console
    # (cmd.exe's, started with no window), not the build screen.
    $log1 = Join-Path $box 'logs\Plain.log'
    $report = Join-Path $box 'console.txt'
    $t = [System.Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-CPSInstaller -FilePath $fakeExe -Arguments "/q `"$report`"" -TimeoutMinutes 2 -LogPath $log1
    $t.Stop()
    if ( $r.Success -and $r.ExitCode -eq 3010 -and $r.RebootNeeded ) { Pass 'installer exit code 3010 comes back as success, reboot pending' }
    else { Fail "installer exit code came back wrong: $( $r.ExitCode ) $( $r.Error )" }
    if ( $t.Elapsed.TotalSeconds -ge 2.5 ) { Pass 'waits for a windowed installer to finish' }
    else { Fail "returned after $( [int] $t.Elapsed.TotalMilliseconds ) ms, before the installer finished" }
    $seen = $( if ( Test-Path -LiteralPath $report ) { [System.IO.File]::ReadAllText( $report ) } else { 'no report' } )
    if ( $seen -match 'visible=False' ) { Pass "an installer that grabs its parent's console gets an invisible one ($seen)" }
    else { Fail "an installer that grabs its parent's console can show on screen: $seen" }
    $logText = $( if ( Test-Path -LiteralPath $log1 ) { [System.IO.File]::ReadAllText( $log1 ) } else { '' } )

    # Ordinary output goes into the app's log file.
    $logS = Join-Path $box 'logs\Stdout.log'
    $r = Invoke-CPSInstaller -FilePath $fakeExe -Arguments 'stdout' -TimeoutMinutes 2 -LogPath $logS
    $sText = $( if ( Test-Path -LiteralPath $logS ) { [System.IO.File]::ReadAllText( $logS ) } else { '' } )
    if ( $sText -match 'plain output' ) { Pass "installer output goes to the app's log file" }
    else { Fail "installer output did not reach the app's log file. Log: $sText" }
    if ( $logText -match 'Command: ' -and $logText -match 'Exit code 3010' ) { Pass 'app log records the command and the exit code' }
    else { Fail 'app log is missing the command or the exit code' }

    # Relaunching installer: the first process exits at once, the copy works on.
    $marker = Join-Path $box 'child-finished.txt'
    $r = Invoke-CPSInstaller -FilePath $fakeExe -Arguments "relaunch `"$marker`"" -TimeoutMinutes 2 -LogPath ( Join-Path $box 'logs\Relaunch.log' )
    if ( Test-Path -LiteralPath $marker ) { Pass 'waits for an installer that relaunches itself' }
    else { Fail 'moved on while the relaunched installer was still running' }
    Start-Sleep -Seconds 4   # let a straggler finish before the folder goes

    # Quotes in the switches survive the trip through cmd.exe.
    $r = Invoke-CPSInstaller -FilePath ( Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' ) `
                             -Arguments '-NoProfile -Command "Write-Output ''quoted ok''; exit 7"' -TimeoutMinutes 2 -LogPath ( Join-Path $box 'logs\Quotes.log' )
    $qText = [System.IO.File]::ReadAllText( ( Join-Path $box 'logs\Quotes.log' ) )
    if ( -not $r.Success -and $r.ExitCode -eq 7 -and $qText -match 'quoted ok' ) { Pass 'quoted switches and failure exit codes come through' }
    else { Fail "quoted switches or exit code went wrong: code $( $r.ExitCode ), log: $qText" }

    # The one-line-per-step console output and its log lines.
    $script:CPSLogFile = Join-Path $box 'Deploy_test.log'
    Start-CPSStep -Label '1/1  Test app'
    Write-CPSLog 'detail that belongs in the file only' -Level 'INFO'
    Write-CPSLog 'a warning worth showing' -Level 'WARN'
    Show-CPSStepLine -Counter '1/1' -Name 'Test app' -Level 'WARN' -Result 'Installed but not detected' -Elapsed ( [TimeSpan]::FromSeconds( 75 ) ) 6>$null
    $script:CPSLogFile = $null
    $dText = [System.IO.File]::ReadAllText( ( Join-Path $box 'Deploy_test.log' ) )
    if ( $dText -match 'detail that belongs in the file only' -and $dText -match 'RESULT: Test app - Installed but not detected \(1:15\)' ) { Pass 'step details and result line reach the log' }
    else { Fail "step log is wrong: $dText" }
    if ( -not $script:CPSConsoleQuiet ) { Pass 'console is no longer quiet after a step' } else { Fail 'console left quiet after a step' }

    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
} catch {
    Fail "installer tests crashed: $( $_.Exception.Message ) at $( $_.InvocationInfo.PositionMessage ) $( $_.ScriptStackTrace )"
}

# --- 8. Portable apps ------------------------------------------------------------
# Apps with no installer (PDF to PowerPoint) are copied into Program Files.
# The file on the stick may be the program, or the zip it came in (even a
# zip inside a zip), and handback must remove it without touching anything
# outside its own folder.
Write-Host ''
$pfSaved = $env:ProgramFiles
try {
    . ( Join-Path $kit 'System\CPS-AppCatalog.ps1' )
    . ( Join-Path $kit 'System\CPS-Tasks.ps1' )
    $known = @( 'msi', 'exe', 'exeTry', 'zipmsi', 'office', 'portable' )
    foreach ( $app in Get-CPSAppCatalog ) {
        if ( $known -notcontains $app.Install.Type ) { Fail "$( $app.Key ) has an unknown install type '$( $app.Install.Type )'" }
        if ( $app.Install.Type -eq 'portable' -and -not ( $app.Install.ExeName -and $app.Install.Folder -and $app.Install.Shortcut ) ) {
            Fail "$( $app.Key ) is portable but lacks ExeName, Folder or Shortcut"
        }
    }
    $pdf = @( Get-CPSAppCatalog | Where-Object { $_.Key -eq 'PdfToPowerPoint' } )
    if ( $pdf.Count -eq 1 -and $pdf[0].Install.Type -eq 'portable' -and
         'PDF to PowerPoint.exe' -like $pdf[0].FilePattern -and 'PDF-to-PowerPoint-Windows.zip' -like $pdf[0].FilePattern ) {
        Pass 'PDF to PowerPoint is in the catalogue and finds its .exe or its .zip'
    } else { Fail 'PDF to PowerPoint is missing from the catalogue or its FilePattern misses the .exe or .zip' }

    if ( $pdf.Count -eq 1 -and $pdf[0].Source.Type -eq 'GitHubLatest' -and $pdf[0].Source.Repo -eq 'helliott20/pdf2pptx' -and
         $pdf[0].Source.AlwaysCheck -and 'PDF-to-PowerPoint-Windows.zip' -like $pdf[0].Source.AssetMatch -and
         $pdf[0].File -like $pdf[0].FilePattern ) {
        Pass 'PDF to PowerPoint comes from its GitHub release and is checked every time'
    } else { Fail 'PDF to PowerPoint is not set to download from helliott20/pdf2pptx with AlwaysCheck' }

    # VLC: the MSI (its ProgIds are the ones CPS-DefaultApps.xml names),
    # installed during Windows Setup, found under the name it is saved as.
    $vlc = @( Get-CPSAppCatalog | Where-Object { $_.Key -eq 'VLC' } )
    if ( $vlc.Count -eq 1 -and $vlc[0].Install.Type -eq 'msi' -and $vlc[0].EarlyInstall -and $vlc[0].Source.Type -eq 'VideoLAN' -and
         $vlc[0].File -like $vlc[0].FilePattern -and 'vlc-3.0.24-win64.msi' -like $vlc[0].FilePattern -and $vlc[0].PostInstall ) {
        Pass 'VLC is in the catalogue as an MSI installed during Windows Setup'
    } else { Fail 'VLC is missing from the catalogue, or is not the EarlyInstall MSI from VideoLAN' }
    foreach ( $app in @( Get-CPSAppCatalog | Where-Object { $_.EarlyInstall } ) ) {
        if ( $app.Install.Type -notin @( 'msi', 'exe' ) ) { Fail "$( $app.Key ) is EarlyInstall but Install-CPSEarlyApps.ps1 only runs msi and exe installers" }
    }

    # The default apps file: valid, and naming what the kit relies on. It
    # REPLACES Windows' own list, so pictures must be in it (RJC, Dec 2026).
    try {
        $assoc = [xml] [System.IO.File]::ReadAllText( ( Join-Path $kit 'System\CPS-DefaultApps.xml' ) )
        $map = @{}
        foreach ( $n in $assoc.DefaultAssociations.Association ) { $map[ $n.Identifier ] = $n.ProgId }
        $vlcWrong = @( $map.Keys | Where-Object { $map[$_] -like 'VLC*' -and $map[$_] -ne ( 'VLC{0}.Document' -f $_ ) } )
        if ( $map['http'] -eq 'ChromeHTML' -and $map['.pdf'] -eq 'ChromePDF' -and
             $map['.jpg'] -eq 'AppX43hnxtbyyps62jhe9sqpdzxn1790zetc' -and $map['.png'] -eq $map['.jpg'] -and
             $map['.mp4'] -eq 'VLC.mp4.Document' -and $map['.mp3'] -eq 'VLC.mp3.Document' -and $vlcWrong.Count -eq 0 ) {
            Pass 'CPS-DefaultApps.xml sets Chrome, Photos for pictures and VLC (MSI ProgIds) for video and audio'
        } else { Fail "CPS-DefaultApps.xml is missing a default the kit relies on, or has a VLC ProgId that is not VLC.<ext>.Document ($( $vlcWrong -join ', ' ))" }
    } catch { Fail "CPS-DefaultApps.xml does not load: $( $_.Exception.Message )" }

    $box = Join-Path ( [System.IO.Path]::GetTempPath() ) ( 'CPSPortTest_' + [guid]::NewGuid().ToString( 'N' ) )
    $stick = Join-Path $box 'stick'
    New-Item -Path ( Join-Path $stick 'inner' ) -ItemType 'Directory' -Force | Out-Null
    $exeName = 'PDF to PowerPoint.exe'
    $fake = Join-Path $stick $exeName
    [System.IO.File]::WriteAllBytes( $fake, [byte[]]( 1..200 | ForEach-Object { $_ % 256 } ) )

    # SHA-256 comparison against GitHub's digest.
    . ( Join-Path $kit 'System\CPS-Download.ps1' )
    $hash = ( Get-FileHash -LiteralPath $fake -Algorithm 'SHA256' ).Hash.ToLowerInvariant()
    if ( ( Test-CPSSameFile -Path $fake -Sha256 $hash ) -and -not ( Test-CPSSameFile -Path $fake -Sha256 ( '0' * 64 ) ) -and
         -not ( Test-CPSSameFile -Path ( Join-Path $box 'missing.zip' ) -Sha256 $hash ) ) {
        Pass "the stick's copy is compared with GitHub's SHA-256"
    } else { Fail 'Test-CPSSameFile gets the SHA-256 comparison wrong' }

    # A half-finished download is never taken for the installer.
    $savedSoftware = $script:SoftwareDir
    $script:SoftwareDir = $stick
    $partialFile = Join-Path $stick 'PDF-to-PowerPoint-Windows.zip.partial'
    [System.IO.File]::WriteAllBytes( $partialFile, [byte[]] @( 1, 2, 3 ) )
    $picked = Find-CPSInstaller -App $pdf[0]
    $script:SoftwareDir = $savedSoftware
    Remove-Item -LiteralPath $partialFile -Force
    if ( $picked -and $picked -notlike '*.partial' ) { Pass 'a half-finished download is never picked as the installer' }
    else { Fail "Find-CPSInstaller picked '$picked'" }
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
    Copy-Item -LiteralPath $fake -Destination ( Join-Path $stick 'inner' )
    $innerZip = Join-Path $stick 'PDF-to-PowerPoint-Windows.zip'
    [System.IO.Compression.ZipFile]::CreateFromDirectory( ( Join-Path $stick 'inner' ), $innerZip )
    New-Item -Path ( Join-Path $stick 'outer' ) -ItemType 'Directory' -Force | Out-Null
    Copy-Item -LiteralPath $innerZip -Destination ( Join-Path $stick 'outer' )
    $outerZip = Join-Path $stick 'outer.zip'
    [System.IO.Compression.ZipFile]::CreateFromDirectory( ( Join-Path $stick 'outer' ), $outerZip )

    $env:ProgramFiles = Join-Path $box 'Program Files'
    $folder = Join-Path $env:ProgramFiles 'PDF to PowerPoint'
    $log = Join-Path $box 'logs\PdfToPowerPoint.log'
    $okAll = $true
    foreach ( $src in @( $fake, $innerZip, $outerZip ) ) {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
        $r = Install-CPSPortableApp -Source $src -ExeName $exeName -Folder $folder -LogPath $log
        $copied = Join-Path $folder $exeName
        if ( -not ( $r.Success -and ( Test-Path -LiteralPath $copied ) -and ( Get-Item -LiteralPath $copied ).Length -eq 200 -and
                    -not ( Test-Path -LiteralPath "$copied.partial" ) ) ) {
            $okAll = $false; Fail "portable copy from $( Split-Path -Leaf $src ) failed: $( $r.Error )"
        }
    }
    if ( $okAll ) { Pass 'portable app copies from the .exe, its zip, and a zip in a zip' }
    $lText = $( if ( Test-Path -LiteralPath $log ) { [System.IO.File]::ReadAllText( $log ) } else { '' } )
    if ( $lText -match 'Copy to:' -and $lText -match 'Copied' ) { Pass "portable copy is recorded in the app's log" } else { Fail "portable app log is wrong: $lText" }

    $bad = Join-Path $box 'empty.zip'
    New-Item -Path ( Join-Path $box 'empty' ) -ItemType 'Directory' -Force | Out-Null
    [System.IO.Compression.ZipFile]::CreateFromDirectory( ( Join-Path $box 'empty' ), $bad )
    $r = Install-CPSPortableApp -Source $bad -ExeName $exeName -Folder ( Join-Path $env:ProgramFiles 'Other' ) -LogPath $log
    if ( -not $r.Success -and $r.Error -match 'no ' ) { Pass 'a zip without the program fails clearly' } else { Fail "a zip without the program did not fail clearly: $( $r.Error )" }

    $refused = $false
    try { [void] ( Remove-CPSPortableApp -Folder $env:ProgramFiles ) } catch { $refused = $true }
    if ( $refused -and ( Test-Path -LiteralPath $folder ) ) { Pass 'handback refuses to delete Program Files itself' } else { Fail 'handback would delete Program Files itself' }
    if ( ( Remove-CPSPortableApp -Folder $folder -ShortcutName 'CPS test shortcut that does not exist' ) -and -not ( Test-Path -LiteralPath $folder ) ) {
        Pass 'handback removes a portable app'
    } else { Fail 'handback did not remove the portable app' }
    if ( -not ( Remove-CPSPortableApp -Folder $folder ) ) { Pass 'removing it twice is fine' } else { Fail 'second removal claimed to remove something' }

    $env:ProgramFiles = $pfSaved
    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
} catch {
    Fail "portable app tests crashed: $( $_.Exception.Message ) at $( $_.InvocationInfo.PositionMessage )"
} finally {
    $env:ProgramFiles = $pfSaved
}

# --- 8b. Focusrite Control 2 and its driver ---------------------------------------
# Comes from Focusrite's evergreen link, installs silently with a time limit,
# checks its driver went on, and handback removes the app and its drivers.
Write-Host ''
try {
    . ( Join-Path $kit 'System\CPS-AppCatalog.ps1' )
    . ( Join-Path $kit 'System\CPS-Tasks.ps1' )
    $fr = @( Get-CPSAppCatalog | Where-Object { $_.Key -eq 'FocusriteControl' } )
    if ( $fr.Count -eq 1 -and $fr[0].Source.Type -eq 'Direct' -and $fr[0].Source.AlwaysCheck -and
         $fr[0].Source.Url -like 'https://releases.focusrite.com/*/latest/Focusrite-Control-2.exe' -and
         $fr[0].File -like $fr[0].FilePattern -and 'Focusrite Control 2 1.1232.exe' -like $fr[0].FilePattern ) {
        Pass 'Focusrite Control 2 comes from Focusrite''s latest link and is checked every time'
    } else { Fail 'Focusrite Control 2 is missing from the catalogue or not set to download from Focusrite''s latest link' }
    if ( $fr.Count -eq 1 -and $fr[0].Install.Type -eq 'exe' -and $fr[0].Install.Args -match '/VERYSILENT' -and
         $fr[0].Install.Args -match '/SUPPRESSMSGBOXES' -and [int] $fr[0].Install.TimeoutMinutes -gt 0 -and
         $fr[0].PostInstall -and $fr[0].DriverProvider -eq 'Focusrite*' ) {
        Pass 'Focusrite Control 2 installs silently, checks its driver and has its drivers removed at handback'
    } else { Fail 'Focusrite Control 2 install switches, time limit, driver check or DriverProvider are wrong' }

    $handback = Get-Content -LiteralPath ( Join-Path $kit 'System\Handback-CPS.ps1' ) -Raw
    if ( $handback -match "'FocusriteControl'\s*=\s*'Focusrite'" -and $handback -match 'Remove-CPSDriverPackages' ) {
        Pass 'handback uninstalls Focusrite Control 2 and removes its drivers'
    } else { Fail 'handback does not uninstall Focusrite Control 2 or remove its drivers' }

    $none = Get-CPSDriverPackages -Provider 'CPS test provider that does not exist*'
    if ( $null -ne $none -and $none.Count -eq 0 ) { Pass 'reading the driver store for a provider with no drivers gives an empty list' }
    else { Fail 'Get-CPSDriverPackages did not return an empty list' }
    if ( ( Remove-CPSDriverPackages -Provider 'CPS test provider that does not exist*' ) -eq 0 ) { Pass 'removing drivers that are not there removes nothing' }
    else { Fail 'Remove-CPSDriverPackages claimed to remove drivers that are not there' }
} catch {
    Fail "Focusrite tests crashed: $( $_.Exception.Message ) at $( $_.InvocationInfo.PositionMessage )"
}

# --- 9. Taskbar on the main display only ------------------------------------------
# A hive file made with reg save stands in for C:\Users\Default\NTUSER.DAT.
Write-Host ''
$isAdmin = ( New-Object System.Security.Principal.WindowsPrincipal( [System.Security.Principal.WindowsIdentity]::GetCurrent() ) ).IsInRole( [System.Security.Principal.WindowsBuiltInRole]::Administrator )
if ( -not $isAdmin ) {
    Write-Host '  SKIP  taskbar setting tests (need administrator to load a hive)' -ForegroundColor 'Yellow'
} else {
    $adv    = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $before = Get-ItemProperty -LiteralPath $adv -Name 'MMTaskbarEnabled' -ErrorAction SilentlyContinue
    $box    = Join-Path ( [System.IO.Path]::GetTempPath() ) ( 'CPSHiveTest_' + [guid]::NewGuid().ToString( 'N' ) )
    try {
        . ( Join-Path $kit 'System\CPS-AppCatalog.ps1' )
        . ( Join-Path $kit 'System\CPS-Tasks.ps1' )
        New-Item -Path $box -ItemType 'Directory' -Force | Out-Null
        $hive   = Join-Path $box 'NTUSER.DAT'
        $tmpKey = 'HKCU\Software\CPSKitTest_' + [guid]::NewGuid().ToString( 'N' )
        $null = & reg.exe add $tmpKey /f 2>&1
        $null = & reg.exe save $tmpKey $hive /y 2>&1
        $null = & reg.exe delete $tmpKey /f 2>&1

        Set-CPSTaskbarMainDisplayOnly -Accounts @() -DefaultHive $hive

        $cur = ( Get-ItemProperty -LiteralPath $adv -Name 'MMTaskbarEnabled' -ErrorAction SilentlyContinue ).MMTaskbarEnabled
        if ( $cur -eq 0 ) { Pass 'taskbar on the main display only for the current user' }
        else { Fail "current user's MMTaskbarEnabled is '$cur', not 0" }

        if ( -not ( Test-Path -LiteralPath 'Registry::HKEY_USERS\CPSTaskbarDefault' ) ) { Pass 'Default profile hive unloaded afterwards' }
        else { Fail 'Default profile hive was left loaded' }

        $script:hiveValue = $null
        $read = Invoke-CPSOnHiveFile -HiveFile $hive -Mount 'CPSKitTestRead' -Action {
            param( $Root )
            $script:hiveValue = ( Get-ItemProperty -LiteralPath "$Root\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name 'MMTaskbarEnabled' -ErrorAction 'Stop' ).MMTaskbarEnabled
        }
        if ( $read -and $script:hiveValue -eq 0 ) { Pass 'taskbar on the main display only for new accounts (Default profile)' }
        else { Fail "Default profile hive has MMTaskbarEnabled '$( $script:hiveValue )' (read ok: $read)" }

        $catalogKeys = @( Get-CPSTweakCatalog | ForEach-Object { $_.Key } )
        if ( $catalogKeys.IndexOf( 'TaskbarMainDisplay' ) -ge 0 -and $catalogKeys.IndexOf( 'TaskbarMainDisplay' ) -lt $catalogKeys.IndexOf( 'TaskbarPins' ) ) { Pass 'TaskbarMainDisplay runs before TaskbarPins restarts Explorer' }
        else { Fail 'TaskbarMainDisplay is missing from the settings tasks or runs after TaskbarPins' }
        $unknown = @( ( & ( Join-Path $kit 'System\CPS-Config.ps1' ) -DefaultsOnly ).ResetTasks | Where-Object { $catalogKeys -notcontains $_ } )
        if ( $unknown.Count -eq 0 ) { Pass 'every ResetTasks key is a settings task' }
        else { Fail "ResetTasks names unknown settings tasks: $( $unknown -join ', ' )" }
    } catch {
        Fail "taskbar setting tests crashed: $( $_.Exception.Message ) at $( $_.InvocationInfo.PositionMessage )"
    } finally {
        if ( $before ) { Set-ItemProperty -LiteralPath $adv -Name 'MMTaskbarEnabled' -Value $before.MMTaskbarEnabled -Type 'DWord' -Force }
        else { Remove-ItemProperty -LiteralPath $adv -Name 'MMTaskbarEnabled' -Force -ErrorAction SilentlyContinue }
        Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- 9. Drivers ------------------------------------------------------------------
$box = Join-Path ( [System.IO.Path]::GetTempPath() ) "cps-kit-drivers-$PID"
try {
    $sys = Join-Path $kit 'System'
    . ( Join-Path $sys 'CPS-AppCatalog.ps1' )
    . ( Join-Path $sys 'CPS-Download.ps1' )
    . ( Join-Path $sys 'CPS-Tasks.ps1' )
    . ( Join-Path $sys 'CPS-Drivers.ps1' )
    [void] [System.IO.Directory]::CreateDirectory( $box )
    $script:CPSLogFile = Join-Path $box 'test.log'
    $script:CPSConsoleQuiet = $true

    $need = @( 'Install-CPSLaptopDrivers', 'Install-CPSLaptopSavedDrivers', 'Install-CPSLenovoDrivers', 'Install-CPSMatchingDrivers' )
    $gone = @( $need | Where-Object { -not ( Get-Command $_ -ErrorAction SilentlyContinue ) } )
    if ( $gone.Count -eq 0 ) { Pass 'CPS-Drivers.ps1 loads the Lenovo and fast-drivers parts' } else { Fail "CPS-Drivers.ps1 did not load $( $gone -join ', ' )" }

    $defaults = & ( Join-Path $sys 'CPS-Config.ps1' ) -DefaultsOnly
    if ( $defaults.FastDrivers -eq $false -and $defaults.LenovoDrivers -eq $true ) { Pass 'fast drivers are off and Lenovo drivers on by default' } else { Fail 'FastDrivers must default to off and LenovoDrivers to on' }

    # Model lists: written as tables or plain codes, tidied, no duplicates.
    $lists = @{ HPModels = @( @{ Id = '8df7'; Name = 'ProBook' }, '8DF7', '21HM' ); LenovoModels = @( '21hm', @{ Id = '83A1'; Name = 'V15' }, 'toolong' ) }
    $h = @( Get-CPSHPModelList -Config $lists | ForEach-Object { $_.Id } ) -join ','
    $l = @( Get-CPSLenovoModelList -Config $lists | ForEach-Object { $_.Id } ) -join ','
    if ( $h -eq '8DF7' -and $l -eq '21HM,83A1' ) { Pass 'HP and Lenovo model lists are read and tidied' } else { Fail "model lists came out as HP '$h', Lenovo '$l'" }

    # A package made like HP's audio one: a driver for this laptop, one for
    # another, an extension that creates a software device, the driver for
    # that device, and one that only matches because of it.
    $pk = Join-Path $box 'pkg'
    [void] [System.IO.Directory]::CreateDirectory( $pk )
    $infs = @{
        'codec.inf'  = "[Version]`r`nDriverVer = 01/02/2026, 6.0.1.2`r`n[Models.NTamd64]`r`n%Dev% = Install, HDAUDIO\FUNC_01&VEN_10EC&DEV_0236&SUBSYS_103C8DEC ; a comment, PCI\VEN_FFFF`r`n[Strings]`r`nDev = `"Codec; with, punctuation`"`r`n"
        'other.inf'  = "[Version]`r`nDriverVer=01/02/2026,1.0.0.0`r`n[Models.NTamd64]`r`n%Dev% = Install, HDAUDIO\FUNC_01&VEN_10EC&DEV_0236&SUBSYS_103C8DEC1`r`n[Strings]`r`nDev=`"Other`"`r`n"
        'ext.inf'    = "[Version]`r`nClass=Extension`r`nDriverVer=%Ver%`r`n[M.NTamd64]`r`n%Dev%=I,%HwId%`r`n[C]`r`nComponentIDs = VEN_10EC&AID_0001`r`n[Strings]`r`nDev=`"Ext`"`r`nHwId=`"PCI\VEN_1022&DEV_15E2`"`r`nVer=`"03/04/2026,2.0.0.0`"`r`n"
        'apo.inf'    = "[Version]`r`nDriverVer=01/02/2026,3.0.0.0`r`n[M.NTamd64]`r`n%Dev%=I,SWC\VEN_10EC&AID_0001`r`n[C]`r`nComponentIDs=VEN_10EC&HID_0002`r`n[Strings]`r`nDev=`"Apo`"`r`n"
        'svc.inf'    = "[Version]`r`nDriverVer=01/02/2026,4.0.0.0`r`n[M.NTamd64]`r`n%Dev%=I,SWC\ven_10ec&hid_0002`r`n[Strings]`r`nDev=`"Svc`"`r`n"
        'intel.inf'  = "[Version]`r`nDriverVer=01/02/2026,5.0.0.0`r`n[M.NTamd64]`r`n%Dev%=I,PCI\VEN_8086&DEV_51C8`r`n[Strings]`r`nDev=`"Intel`"`r`n"
    }
    foreach ( $k in $infs.Keys ) {
        # Drivers come in both encodings.
        $enc = $( if ( $k -eq 'ext.inf' ) { [System.Text.Encoding]::Unicode } else { [System.Text.Encoding]::ASCII } )
        [System.IO.File]::WriteAllText( ( Join-Path $pk $k ), $infs[$k], $enc )
    }
    $read = @( Get-ChildItem -LiteralPath $pk -Filter '*.inf' | Sort-Object Name | ForEach-Object { Read-CPSInf -Path $_.FullName } )
    $devs = @( 'HDAUDIO\FUNC_01&VEN_10EC&DEV_0236&SUBSYS_103C8DEC', 'PCI\VEN_1022&DEV_15E2', 'PCI\VEN_FFFF' )
    $got  = @( Select-CPSMatchingInf -Infs $read -DeviceIds $devs | ForEach-Object { $_.Name } )
    if ( ( $got -join ',' ) -eq 'codec.inf,ext.inf,apo.inf,svc.inf' ) { Pass 'only the drivers for this laptop are picked from a package, with the ones they bring with them' }
    else { Fail "picking drivers from a package gave: $( $got -join ',' )" }
    $v = @( $read | Where-Object { $_.Name -in @( 'codec.inf', 'ext.inf' ) } | ForEach-Object { $_.DriverVer } ) -join ' '
    if ( $v -eq '01/02/2026,6.0.1.2 03/04/2026,2.0.0.0' ) { Pass 'driver versions are read from .inf files' } else { Fail "driver versions came out as '$v'" }
    if ( @( Select-CPSMatchingInf -Infs $read -DeviceIds @( 'USB\VID_0000' ) ).Count -eq 0 ) { Pass 'a package with nothing for this laptop installs nothing' } else { Fail 'drivers were picked for a laptop that has none of the devices' }
    if ( ( Get-CPSDeviceIdSet ).Count -gt 10 ) { Pass "this computer's device IDs can be read from the registry" } else { Fail 'reading device IDs from the registry found almost nothing' }

    # Windows Update's drivers held back and let go, tried under HKCU.
    $realRoot = $script:CPSDriverHoldRoot
    $script:CPSDriverHoldRoot = 'HKCU:\Software\CPSKitTest'
    try {
        $wu = "$script:CPSDriverHoldRoot\Policies\Microsoft\Windows\WindowsUpdate"
        $ds = "$script:CPSDriverHoldRoot\Microsoft\Windows\CurrentVersion\DriverSearching"
        $before = Resume-CPSDriverUpdates
        Suspend-CPSDriverUpdates
        Set-ItemProperty -LiteralPath $wu -Name 'SetAutoRestartDeadline' -Type 'DWord' -Value 0
        $on = ( Test-CPSDriverUpdatesHeld ) -and ( Get-ItemProperty -LiteralPath $wu ).ExcludeWUDriversInQualityUpdate -eq 1 -and ( Get-ItemProperty -LiteralPath $ds ).SearchOrderConfig -eq 0
        $undone = Resume-CPSDriverUpdates
        $wuAfter = Get-ItemProperty -LiteralPath $wu
        $off = -not ( Test-CPSDriverUpdatesHeld ) -and $null -eq $wuAfter.ExcludeWUDriversInQualityUpdate -and $wuAfter.SetAutoRestartDeadline -eq 0 -and ( Get-ItemProperty -LiteralPath $ds ).SearchOrderConfig -eq 1
        if ( -not $before -and $on -and $undone -and $off ) { Pass 'Windows Update drivers are held back and let go again, leaving other settings alone' }
        else { Fail "holding back Windows Update drivers went wrong (before $before, on $on, undone $undone, off $off)" }
    } finally {
        $script:CPSDriverHoldRoot = $realRoot
        Remove-Item -LiteralPath 'HKCU:\Software\CPSKitTest' -Recurse -Force -ErrorAction SilentlyContinue
    }

    # A Lenovo package description, cut down from a real one.
    $lx = Join-Path $box 'nzawl15w_2_.xml'
    [System.IO.File]::WriteAllText( $lx, '<?xml version="1.0" encoding="utf-8"?><Package name="WLAN_NZAWL" id="nzawl15w" version="24.70.0.3"><Title default="EN"><Desc id="EN">Intel AX211 WLAN Driver</Desc></Title><PackageType type="2" /><Files><Installer><File><Name>nzawl15w.exe</Name><CRC>AB12</CRC><Size>16970528</Size></File></Installer></Files></Package>' )
    $lp = Read-CPSLenovoPackage -Path $lx
    if ( $lp.Id -eq 'nzawl15w' -and $lp.IsDriver -and $lp.File -eq 'nzawl15w.exe' -and $lp.Sha256 -eq 'AB12' -and $lp.Size -eq 16970528 -and $lp.Title -eq 'Intel AX211 WLAN Driver' ) { Pass 'a Lenovo driver package is read' } else { Fail 'reading a Lenovo driver package went wrong' }

    # Packages kept on the stick: only the package's own files, and a new
    # version replaces the old one.
    $from = Join-Path $box 'dl'; $to = Join-Path $box 'stick'
    foreach ( $d in @( "$from\new1", "$to\old1", "$to\else1" ) ) { [void] [System.IO.Directory]::CreateDirectory( $d ) }
    'exe' | Set-Content -LiteralPath "$from\new1\new1.exe"
    'inf' | Set-Content -LiteralPath "$from\new1\unpacked.inf"
    'WLAN'  | Set-Content -LiteralPath "$to\old1\cps-package.txt"
    'AUDIO' | Set-Content -LiteralPath "$to\else1\cps-package.txt"
    $n = Save-CPSLenovoPackagesToStick -From $from -To $to -Updates @( [pscustomobject] @{ ID = 'new1'; Name = 'WLAN'; Files = @( 'new1.exe' ) } )
    if ( $n -eq 1 -and ( Test-Path "$to\new1\new1.exe" ) -and -not ( Test-Path "$to\new1\unpacked.inf" ) -and -not ( Test-Path "$to\old1" ) -and ( Test-Path "$to\else1" ) ) { Pass 'Lenovo packages are kept on the stick, newest version only' }
    else { Fail 'keeping Lenovo packages on the stick went wrong' }
} catch {
    Fail "driver tests crashed: $( $_.Exception.Message ) at $( $_.InvocationInfo.PositionMessage )"
} finally {
    $script:CPSConsoleQuiet = $false
    Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ( $failures.Count -gt 0 ) {
    Write-Host "$( $failures.Count ) problem(s) found." -ForegroundColor 'Red'
    exit 1
}
Write-Host 'All checks passed.' -ForegroundColor 'Green'
exit 0
