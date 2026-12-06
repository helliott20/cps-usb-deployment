<#
    Setup-CPSStick.ps1
    ------------------
    Sets this stick's own settings: the CPS admin password and, if the GitHub
    repository is private, the token the updater uses. Behind CPS MENU.cmd
    option 6, and run automatically the first time a stick is used.

    Everything is saved to System\CPS-Local.ps1 on this stick only. It is
    never uploaded and never replaced by an update, and it travels with the
    stick when the stick is copied.

    WHY NOT HASH OR ENCRYPT IT
    --------------------------
    The deploy script needs the REAL password to create the CPS account on a
    hire laptop, and the updater needs the real token to talk to GitHub. A
    hash cannot be turned back into either. Encrypting it would need the key
    on the same stick, unattended, on any laptop - which protects nothing.
    The stick itself is the thing to keep safe.

    PARAMETERS
    ----------
    -FirstRun    Short version for a stick with no settings yet: asks for the
                 essentials once, then returns to the menu.
#>

[CmdletBinding()]
param(
    [switch] $FirstRun
)

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
. ( Join-Path $here 'CPS-LocalSettings.ps1' )


function Read-CPSSecret {
    <#
        Reads a value without echoing it, then returns it as plain text
        (which is what it has to be stored as - see the note at the top).
    #>
    param( [string] $Prompt )
    $secure = Read-Host -Prompt $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR( $secure )
    try     { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR( $bstr ) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR( $bstr ) }
}

function Show-State {
    $config = & ( Join-Path $here 'CPS-Config.ps1' )
    $pw    = -not [string]::IsNullOrEmpty( $config.AdminAccountPassword )
    $token = -not [string]::IsNullOrEmpty( $config.GitHubToken )

    Write-Host ''
    Write-Host '   This stick:' -ForegroundColor 'Cyan'
    Write-Host ( '     Admin password     ' ) -NoNewline
    if ( $pw ) { Write-Host 'set' -ForegroundColor 'Green' } else { Write-Host 'NOT SET' -ForegroundColor 'Yellow' }
    Write-Host ( '     GitHub token       ' ) -NoNewline
    if ( $token ) { Write-Host 'set' -ForegroundColor 'Green' } else { Write-Host 'not set  (only needed if the repository is private)' -ForegroundColor 'DarkGray' }
    Write-Host ( '     Updates from       {0}  ({1})' -f $config.UpdateRepo, $config.UpdateChannel ) -ForegroundColor 'DarkGray'
    Write-Host ''
}

function Set-AdminPassword {
    Write-Host ''
    Write-Host '   The password for the CPS administrator account that is put on' -ForegroundColor 'White'
    Write-Host '   hire laptops. It must match the one in the answer file.' -ForegroundColor 'White'
    Write-Host '   Nothing is shown as you type. Press Enter on its own to cancel.' -ForegroundColor 'DarkGray'
    Write-Host ''
    $first = Read-CPSSecret '   Admin password'
    if ( [string]::IsNullOrEmpty( $first ) ) { Write-Host '   Not changed.' -ForegroundColor 'DarkGray'; return }
    $second = Read-CPSSecret '   Type it again'
    if ( $first -cne $second ) {
        Write-Host '   Those did not match - not changed.' -ForegroundColor 'Yellow'
        return
    }
    if ( Set-CPSLocalSetting -SystemDir $here -Key 'AdminAccountPassword' -Value $first ) {
        Write-Host '   Saved.' -ForegroundColor 'Green'
    } else {
        Write-Host '   Could not save it. Is the stick write-protected?' -ForegroundColor 'Red'
    }
}

function Set-GitHubToken {
    Write-Host ''
    Write-Host '   Only needed if the GitHub repository is PRIVATE.' -ForegroundColor 'White'
    Write-Host '   Make one at github.com -> Settings -> Developer settings ->' -ForegroundColor 'White'
    Write-Host '   Fine-grained tokens: this repository only, Contents: Read-only.' -ForegroundColor 'White'
    Write-Host '   Paste it with a right-click. Nothing is shown.' -ForegroundColor 'DarkGray'
    Write-Host '   Press Enter on its own to cancel, or type CLEAR to remove it.' -ForegroundColor 'DarkGray'
    Write-Host ''
    $token = ( Read-CPSSecret '   GitHub token' ).Trim()
    if ( [string]::IsNullOrEmpty( $token ) ) { Write-Host '   Not changed.' -ForegroundColor 'DarkGray'; return }
    if ( $token -ceq 'CLEAR' ) { $token = '' }
    if ( Set-CPSLocalSetting -SystemDir $here -Key 'GitHubToken' -Value $token ) {
        Write-Host '   Saved.' -ForegroundColor 'Green'
    } else {
        Write-Host '   Could not save it. Is the stick write-protected?' -ForegroundColor 'Red'
    }
}


# ===========================================================================
# FIRST RUN
# ===========================================================================
if ( $FirstRun ) {
    $null = New-CPSLocalFile $here
    Write-Host ''
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Write-Host '    FIRST-TIME SETUP FOR THIS STICK' -ForegroundColor 'Cyan'
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Write-Host ''
    Write-Host '   This stick has no settings of its own yet. This takes a' -ForegroundColor 'White'
    Write-Host '   minute and only happens once - copies of this stick keep' -ForegroundColor 'White'
    Write-Host '   the settings.' -ForegroundColor 'White'
    Write-Host ''
    Write-Host '   If you do not know the password, press Enter to skip and' -ForegroundColor 'DarkGray'
    Write-Host '   ask Harry. Everything except creating accounts on hire' -ForegroundColor 'DarkGray'
    Write-Host '   laptops works without it.' -ForegroundColor 'DarkGray'

    $config = & ( Join-Path $here 'CPS-Config.ps1' )
    if ( [string]::IsNullOrEmpty( $config.AdminAccountPassword ) ) { Set-AdminPassword }
    Write-Host ''
    Write-Host '   Done. You can change these any time with option 6.' -ForegroundColor 'Green'
    Write-Host ''
    Start-Sleep -Seconds 2
    exit 0
}


# ===========================================================================
# SETTINGS MENU
# ===========================================================================
while ( $true ) {
    Clear-Host
    Write-Host ''
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Write-Host '    SETTINGS FOR THIS STICK' -ForegroundColor 'Cyan'
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Show-State
    Write-Host '     1   Set the admin password'
    Write-Host '     2   Set the GitHub token'
    Write-Host '     3   Open all settings in Notepad   (for Harry)'
    Write-Host ''
    Write-Host '     0   Back to the main menu'
    Write-Host ''
    $choice = Read-Host '   What would you like to do?'
    switch ( $choice.Trim() ) {
        '1' { Set-AdminPassword; Start-Sleep -Seconds 2 }
        '2' { Set-GitHubToken;   Start-Sleep -Seconds 2 }
        '3' {
            $path = New-CPSLocalFile $here
            Write-Host ''
            Write-Host '   Opening this stick''s settings. The defaults, with an' -ForegroundColor 'White'
            Write-Host '   explanation of every option, are in CPS-Config.ps1 -' -ForegroundColor 'White'
            Write-Host '   copy a line across to change it on this stick.' -ForegroundColor 'White'
            Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$( Join-Path $here 'CPS-Config.ps1' )`""
            Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$path`"" -Wait
            $check = & ( Join-Path $here 'CPS-Config.ps1' ) 3>&1 | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }
            if ( $check ) {
                Write-Host ''
                Write-Host "   WARNING: $( $check[0].Message )" -ForegroundColor 'Red'
                Write-Host '   Open it again and fix it before using this stick.' -ForegroundColor 'Red'
                Read-Host '   Press Enter to carry on' | Out-Null
            }
        }
        '0' { exit 0 }
        ''  { exit 0 }
    }
}
