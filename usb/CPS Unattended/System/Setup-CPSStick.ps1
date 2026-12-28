<#
    Setup-CPSStick.ps1
    ------------------
    Sets this stick's own settings: the CPS admin password, the Wi-Fi
    networks laptops are given, a few build options and, if the GitHub
    repository is private, the token the updater uses. Behind CPS MENU.cmd
    option 6, and run automatically the first time a stick is used.

    Opens a settings window. If the window cannot open (no desktop, say) it
    falls back to the older text menu, which can also be asked for with
    -Console.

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
    -FirstRun    For a stick with no settings yet: opens the window on the
                 Passwords tab (or, in the text menu, asks for the admin
                 password once), then returns to the menu.
    -Console     Use the text menu instead of the window.
#>

[CmdletBinding()]
param(
    [switch] $FirstRun,
    [switch] $Console
)

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
. ( Join-Path $here 'CPS-LocalSettings.ps1' )
# For Get-CPSWifiNetworks, which tidies the Wi-Fi list the same way a build does.
. ( Join-Path $here 'CPS-Tasks.ps1' )
# For Update-CPSAnswerFileWifi: saving makes the stick's answer file add
# these Wi-Fi networks during Windows Setup (and run the stick's other setup
# scripts, see $CPSAnswerHooks in CPS-AnswerFile.ps1).
if ( Test-Path -LiteralPath ( Join-Path $here 'CPS-AnswerFile.ps1' ) ) { . ( Join-Path $here 'CPS-AnswerFile.ps1' ) }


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
    $wifi = @( Get-CPSWifiNetworks -Config $config )
    Write-Host ( '     Wi-Fi networks     ' ) -NoNewline
    if ( $wifi.Count -gt 0 ) { Write-Host ( ( $wifi | ForEach-Object { $_.Name } ) -join ', ' ) -ForegroundColor 'Green' } else { Write-Host 'none' -ForegroundColor 'DarkGray' }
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
# SETTINGS WINDOW
# ===========================================================================
# The normal way in. Everything here is saved to CPS-Local.ps1 with
# Set-CPSLocalSetting, and only the settings that were actually changed are
# written, so a stick never pins a default it did not mean to change.

function New-CPSControl {
    param(
        [string] $Type,
        [int] $X, [int] $Y, [int] $Width, [int] $Height,
        [string] $Text = ''
    )
    $c = New-Object "System.Windows.Forms.$Type"
    $c.Location = New-Object System.Drawing.Point( $X, $Y )
    $c.Size     = New-Object System.Drawing.Size( $Width, $Height )
    if ( $Text ) { $c.Text = $Text }
    return $c
}

$script:CPSSecurityKeys   = @( 'WPA2', 'WPA3', 'Open' )
$script:CPSSecurityLabels = [ordered] @{
    'WPA2' = 'WPA2 / WPA3 - most networks'
    'WPA3' = 'WPA3 only'
    'Open' = 'Open - no password'
}

function Show-CPSWifiDialog {
    <#
        Add or edit one network. Returns the network, or $null if cancelled.
    #>
    param(
        $Owner,
        $Network,
        [string[]] $OtherNames = @()
    )

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text            = $( if ( $Network ) { 'Edit Wi-Fi network' } else { 'Add a Wi-Fi network' } )
    $dlg.ClientSize      = New-Object System.Drawing.Size( 420, 290 )
    $dlg.StartPosition   = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.ShowInTaskbar   = $false
    $dlg.Font            = New-Object System.Drawing.Font( 'Segoe UI', 9 )

    $dlg.Controls.Add( ( New-CPSControl 'Label' 16 16 380 18 'Network name (exactly as Windows shows it):' ) )
    $nameBox = New-CPSControl 'TextBox' 16 36 388 24
    $dlg.Controls.Add( $nameBox )

    $dlg.Controls.Add( ( New-CPSControl 'Label' 16 70 380 18 'Security:' ) )
    $secBox = New-CPSControl 'ComboBox' 16 90 388 24
    $secBox.DropDownStyle = 'DropDownList'
    foreach ( $label in $script:CPSSecurityLabels.Values ) { [void] $secBox.Items.Add( $label ) }
    $dlg.Controls.Add( $secBox )

    $dlg.Controls.Add( ( New-CPSControl 'Label' 16 124 380 18 'Password:' ) )
    $pwBox = New-CPSControl 'TextBox' 16 144 300 24
    $pwBox.UseSystemPasswordChar = $true
    $dlg.Controls.Add( $pwBox )
    $showPw = New-CPSControl 'CheckBox' 326 146 80 20 'Show'
    $showPw.Add_CheckedChanged( { $pwBox.UseSystemPasswordChar = -not $showPw.Checked } )
    $dlg.Controls.Add( $showPw )

    $hidden = New-CPSControl 'CheckBox' 16 180 388 20 'Hidden network (it does not show its name)'
    $dlg.Controls.Add( $hidden )
    $enabled = New-CPSControl 'CheckBox' 16 204 388 20 'Put this network on laptops'
    $dlg.Controls.Add( $enabled )

    $ok = New-CPSControl 'Button' 222 246 88 28 'OK'
    $cancel = New-CPSControl 'Button' 316 246 88 28 'Cancel'
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add( $ok ); $dlg.Controls.Add( $cancel )
    $dlg.AcceptButton = $ok
    $dlg.CancelButton = $cancel

    if ( $Network ) {
        $nameBox.Text     = $Network.Name
        $pwBox.Text       = $Network.Password
        $hidden.Checked   = [bool] $Network.Hidden
        $enabled.Checked  = [bool] $Network.Enabled
        $secBox.SelectedIndex = $script:CPSSecurityKeys.IndexOf( [string] $Network.Security )
    } else {
        $enabled.Checked = $true
        $secBox.SelectedIndex = 0
    }
    if ( $secBox.SelectedIndex -lt 0 ) { $secBox.SelectedIndex = 0 }

    $secBox.Add_SelectedIndexChanged( {
        $isOpen = ( $secBox.SelectedIndex -eq 2 )
        $pwBox.Enabled  = -not $isOpen
        $showPw.Enabled = -not $isOpen
    } )
    $pwBox.Enabled  = ( $secBox.SelectedIndex -ne 2 )
    $showPw.Enabled = $pwBox.Enabled

    $result = @{ Network = $null }
    $ok.Add_Click( {
        $name = $nameBox.Text.Trim()
        $security = $script:CPSSecurityKeys[ $secBox.SelectedIndex ]
        $problem = $null
        if ( -not $name ) {
            $problem = 'Type the network name.'
        } elseif ( [System.Text.Encoding]::UTF8.GetByteCount( $name ) -gt 32 ) {
            $problem = 'That network name is too long - Wi-Fi names are at most 32 characters.'
        } elseif ( $OtherNames | Where-Object { $_ -eq $name } ) {
            $problem = "There is already a network called '$name' in the list."
        } elseif ( $security -ne 'Open' -and ( $pwBox.Text.Length -lt 8 -or $pwBox.Text.Length -gt 63 ) ) {
            $problem = 'Wi-Fi passwords are 8 to 63 characters long. Check it, or choose Open if the network has no password.'
        }
        if ( $problem ) {
            [void] [System.Windows.Forms.MessageBox]::Show( $dlg, $problem, 'Wi-Fi network', 'OK', 'Warning' )
            return
        }
        $pw = $pwBox.Text
        if ( $security -eq 'Open' ) { $pw = '' }
        $result.Network = [pscustomobject] @{
            Name     = $name
            Password = $pw
            Security = $security
            Hidden   = $hidden.Checked
            Enabled  = $enabled.Checked
        }
        $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $dlg.Close()
    } )

    [void] $dlg.ShowDialog( $Owner )
    $dlg.Dispose()
    return $result.Network
}

function ConvertTo-CPSWifiSetting {
    # The list as it is saved in CPS-Local.ps1: one [ordered] table each.
    param( $Networks )
    $out = New-Object System.Collections.ArrayList
    foreach ( $n in @( $Networks ) ) {
        if ( -not $n ) { continue }
        [void] $out.Add( [ordered] @{
            Name     = [string] $n.Name
            Password = [string] $n.Password
            Security = [string] $n.Security
            Hidden   = [bool] $n.Hidden
            Enabled  = [bool] $n.Enabled
        } )
    }
    return ,$out
}

function Show-CPSSettingsWindow {
    param( [switch] $FirstRun )

    Add-Type -AssemblyName 'System.Windows.Forms'
    Add-Type -AssemblyName 'System.Drawing'
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $null   = New-CPSLocalFile $here
    $config = & ( Join-Path $here 'CPS-Config.ps1' ) 3>$null
    $startNetworks = @( Get-CPSWifiNetworks -Config $config -IncludeDisabled )
    $startWifiText = ConvertTo-CPSLiteral -Value ( ConvertTo-CPSWifiSetting $startNetworks )
    $startModels   = @( Get-CPSHPModelList -Config $config )
    $startModelsText = ConvertTo-CPSLiteral -Value @( $startModels )
    $startLenovo     = @( Get-CPSLenovoModelList -Config $config )
    $startLenovoText = ConvertTo-CPSLiteral -Value @( $startLenovo )

    $form = New-Object System.Windows.Forms.Form
    $form.Text            = 'CPS stick settings'
    $form.ClientSize      = New-Object System.Drawing.Size( 640, 540 )
    $form.StartPosition   = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox     = $false
    $form.BackColor       = [System.Drawing.Color]::White
    $form.Font            = New-Object System.Drawing.Font( 'Segoe UI', 9 )
    $form.TopMost         = $true

    $header = New-CPSControl 'Label' 16 12 600 30 $( if ( $FirstRun ) { 'First-time setup for this USB stick' } else { 'Settings for this USB stick' } )
    $header.Font = New-Object System.Drawing.Font( 'Segoe UI', 15, [System.Drawing.FontStyle]::Bold )
    $form.Controls.Add( $header )
    $sub = New-CPSControl 'Label' 18 44 600 34 'Saved on this stick only, never uploaded to GitHub. Copies of this stick get them too, so treat the stick like a key.'
    $sub.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add( $sub )

    $tabs = New-CPSControl 'TabControl' 14 82 612 400
    $form.Controls.Add( $tabs )

    # --- Wi-Fi ----------------------------------------------------------------
    $tabWifi = New-Object System.Windows.Forms.TabPage
    $tabWifi.Text = 'Wi-Fi networks'
    $tabWifi.BackColor = [System.Drawing.Color]::White
    $tabs.TabPages.Add( $tabWifi )

    $tabWifi.Controls.Add( ( New-CPSControl 'Label' 10 10 580 36 'Laptops set up from this stick save these networks and join them automatically, trying them from the top down.' ) )

    $list = New-CPSControl 'ListView' 10 50 470 250
    $list.View          = 'Details'
    $list.FullRowSelect = $true
    $list.CheckBoxes    = $true
    $list.HideSelection = $false
    $list.MultiSelect   = $false
    [void] $list.Columns.Add( 'Network name', 210 )
    [void] $list.Columns.Add( 'Security', 165 )
    [void] $list.Columns.Add( 'Hidden', 70 )
    $tabWifi.Controls.Add( $list )

    $setItem = {
        param( $item, $net )
        $item.Text = $net.Name
        while ( $item.SubItems.Count -lt 3 ) { [void] $item.SubItems.Add( '' ) }
        $item.SubItems[1].Text = $script:CPSSecurityLabels[ $net.Security ]
        $item.SubItems[2].Text = $( if ( $net.Hidden ) { 'Yes' } else { '' } )
        $item.Checked = [bool] $net.Enabled
        $item.Tag = $net
    }
    foreach ( $net in $startNetworks ) {
        $item = New-Object System.Windows.Forms.ListViewItem
        & $setItem $item $net
        [void] $list.Items.Add( $item )
    }

    $currentNames = {
        param( $except )
        @( foreach ( $i in $list.Items ) { if ( $i -ne $except ) { $i.Text } } )
    }

    $btnAdd  = New-CPSControl 'Button' 490 50 100 28 'Add...'
    $btnEdit = New-CPSControl 'Button' 490 84 100 28 'Edit...'
    $btnDel  = New-CPSControl 'Button' 490 118 100 28 'Remove'
    $btnUp   = New-CPSControl 'Button' 490 170 100 28 'Move up'
    $btnDown = New-CPSControl 'Button' 490 204 100 28 'Move down'
    foreach ( $b in $btnAdd, $btnEdit, $btnDel, $btnUp, $btnDown ) { $tabWifi.Controls.Add( $b ) }

    $btnAdd.Add_Click( {
        $net = Show-CPSWifiDialog -Owner $form -Network $null -OtherNames ( & $currentNames $null )
        if ( $net ) {
            $item = New-Object System.Windows.Forms.ListViewItem
            & $setItem $item $net
            [void] $list.Items.Add( $item )
            $item.Selected = $true
        }
    } )
    $editSelected = {
        if ( $list.SelectedItems.Count -eq 0 ) { return }
        $item = $list.SelectedItems[0]
        $old  = $item.Tag
        $old.Enabled = $item.Checked
        $net = Show-CPSWifiDialog -Owner $form -Network $old -OtherNames ( & $currentNames $item )
        if ( $net ) { & $setItem $item $net }
    }
    # Not on double-click: a ListView with tick boxes also flips the tick
    # on a double-click, which would quietly switch the network on or off.
    $btnEdit.Add_Click( $editSelected )
    $btnDel.Add_Click( {
        if ( $list.SelectedItems.Count -eq 0 ) { return }
        $item = $list.SelectedItems[0]
        $answer = [System.Windows.Forms.MessageBox]::Show( $form, "Remove '$( $item.Text )' from this stick?", 'Remove network', 'YesNo', 'Question' )
        if ( $answer -eq 'Yes' ) { $list.Items.Remove( $item ) }
    } )
    $move = {
        param( [int] $step )
        if ( $list.SelectedItems.Count -eq 0 ) { return }
        $item = $list.SelectedItems[0]
        $to = $item.Index + $step
        if ( $to -lt 0 -or $to -ge $list.Items.Count ) { return }
        $list.Items.Remove( $item )
        [void] $list.Items.Insert( $to, $item )
        $item.Selected = $true
        $item.EnsureVisible()
    }
    $btnUp.Add_Click( { & $move -1 } )
    $btnDown.Add_Click( { & $move 1 } )

    $wifiNote = New-CPSControl 'Label' 10 308 580 60 ( 'Untick a network to keep it here but leave it off laptops. ' +
        'Add your home network for testing and untick it (or remove it) before the stick is copied for staff. ' +
        'The clean-up (menu option 2) takes these networks off a laptop again.' )
    $wifiNote.ForeColor = [System.Drawing.Color]::DimGray
    $tabWifi.Controls.Add( $wifiNote )

    # --- Laptop models ----------------------------------------------------------
    $tabHp = New-Object System.Windows.Forms.TabPage
    $tabHp.Text = 'Laptop models'
    $tabHp.BackColor = [System.Drawing.Color]::White
    $tabs.TabPages.Add( $tabHp )

    $tabHp.Controls.Add( ( New-CPSControl 'Label' 10 10 580 36 'The HP and Lenovo models CPS uses. Menu option 3 puts each one''s Wi-Fi driver on this stick so Windows Setup has Wi-Fi straight away.' ) )

    $hpList = New-CPSControl 'ListView' 10 50 470 250
    $hpList.View          = 'Details'
    $hpList.FullRowSelect = $true
    $hpList.HideSelection = $false
    $hpList.MultiSelect   = $false
    [void] $hpList.Columns.Add( 'Model code', 90 )
    [void] $hpList.Columns.Add( 'Make', 70 )
    [void] $hpList.Columns.Add( 'Name', 285 )
    $tabHp.Controls.Add( $hpList )

    $addModel = {
        param( [string] $make, [string] $id, [string] $name )
        $id = $id.Trim().ToUpperInvariant()
        foreach ( $i in $hpList.Items ) {
            if ( $i.Text -eq $id -and $i.SubItems[1].Text -eq $make ) { $i.Selected = $true; $i.EnsureVisible(); return $false }
        }
        $item = New-Object System.Windows.Forms.ListViewItem( $id )
        [void] $item.SubItems.Add( $make )
        [void] $item.SubItems.Add( $name.Trim() )
        [void] $hpList.Items.Add( $item )
        $item.Selected = $true
        $item.EnsureVisible()
        return $true
    }
    foreach ( $m in $startModels ) { $null = & $addModel 'HP' $m.Id $m.Name }
    foreach ( $m in $startLenovo ) { $null = & $addModel 'Lenovo' $m.Id $m.Name }

    $btnHpThis = New-CPSControl 'Button' 490 50 100 42 'Add this laptop'
    $btnHpAdd  = New-CPSControl 'Button' 490 98 100 28 'Add HP...'
    $btnLnAdd  = New-CPSControl 'Button' 490 132 100 28 'Add Lenovo...'
    $btnHpDel  = New-CPSControl 'Button' 490 166 100 28 'Remove'
    foreach ( $b in $btnHpThis, $btnHpAdd, $btnLnAdd, $btnHpDel ) { $tabHp.Controls.Add( $b ) }

    $btnHpThis.Add_Click( {
        $maker = ''; $model = ''; $board = ''
        try { $cs = Get-CimInstance -ClassName 'Win32_ComputerSystem' -ErrorAction Stop; $maker = "$( $cs.Manufacturer )".Trim(); $model = "$( $cs.Model )".Trim() } catch { }
        try { $board = "$( ( Get-CimInstance -ClassName 'Win32_BaseBoard' -ErrorAction Stop ).Product )".Trim() } catch { }
        $make = ''; $code = ''
        if ( $maker -match '^(HP|Hewlett[- ]Packard)' -and $board -match '^[0-9A-Fa-f]{4}$' ) {
            $make = 'HP'; $code = $board
        } elseif ( $maker -match '^Lenovo' -and $model -match '^([0-9A-Za-z]{4})' ) {
            $make = 'Lenovo'; $code = $Matches[1]
            # Lenovo keep the name people know it by somewhere else.
            try { $friendly = "$( ( Get-CimInstance -ClassName 'Win32_ComputerSystemProduct' -ErrorAction Stop ).Version )".Trim(); if ( $friendly ) { $model = $friendly } } catch { }
        } else {
            [void] [System.Windows.Forms.MessageBox]::Show( $form, "This computer is not an HP or Lenovo laptop ($maker $model), so there is nothing to add.", 'Laptop models', 'OK', 'Information' )
            return
        }
        if ( -not ( & $addModel $make $code $model ) ) {
            [void] [System.Windows.Forms.MessageBox]::Show( $form, "$model ($( $code.ToUpperInvariant() )) is already in the list.", 'Laptop models', 'OK', 'Information' )
        }
    } )
    $btnHpAdd.Add_Click( {
        Add-Type -AssemblyName 'Microsoft.VisualBasic'
        $id = [Microsoft.VisualBasic.Interaction]::InputBox(
            "HP's 4-character model code, e.g. 8DF7.`r`n`r`nThe build log shows it as ""platform ...""; on the laptop itself, use Add this laptop instead.",
            'Add an HP model', '' )
        if ( -not $id ) { return }
        if ( $id.Trim() -notmatch '^[0-9A-Fa-f]{4}$' ) {
            [void] [System.Windows.Forms.MessageBox]::Show( $form, 'A model code is exactly 4 letters and numbers, like 8DF7.', 'Laptop models', 'OK', 'Warning' )
            return
        }
        $name = [Microsoft.VisualBasic.Interaction]::InputBox( 'A name to recognise it by (optional), e.g. HP ProBook 4 G1ah 14', 'Add an HP model', '' )
        $null = & $addModel 'HP' $id $name
    } )
    $btnLnAdd.Add_Click( {
        Add-Type -AssemblyName 'Microsoft.VisualBasic'
        $id = [Microsoft.VisualBasic.Interaction]::InputBox(
            "Lenovo's machine type, e.g. 21HM: the first 4 characters of the model number on the label underneath (MTM 21HMCTO1WW).`r`n`r`nPasting the whole model number is fine. On the laptop itself, use Add this laptop instead.",
            'Add a Lenovo model', '' )
        if ( -not $id ) { return }
        if ( $id.Trim() -notmatch '^([0-9A-Za-z]{4})([0-9A-Za-z]{6})?$' ) {
            [void] [System.Windows.Forms.MessageBox]::Show( $form, 'A machine type is 4 letters and numbers, like 21HM.', 'Laptop models', 'OK', 'Warning' )
            return
        }
        $id = $Matches[1]
        $name = [Microsoft.VisualBasic.Interaction]::InputBox( 'A name to recognise it by (optional), e.g. ThinkPad X1 Carbon Gen 11', 'Add a Lenovo model', '' )
        $null = & $addModel 'Lenovo' $id $name
    } )
    $btnHpDel.Add_Click( {
        if ( $hpList.SelectedItems.Count -eq 0 ) { return }
        $item = $hpList.SelectedItems[0]
        $answer = [System.Windows.Forms.MessageBox]::Show( $form, "Remove $( $item.SubItems[1].Text ) $( $item.Text ) $( $item.SubItems[2].Text ) from the list?", 'Laptop models', 'YesNo', 'Question' )
        if ( $answer -eq 'Yes' ) { $hpList.Items.Remove( $item ) }
    } )

    $hpNote = New-CPSControl 'LinkLabel' 10 308 580 60 ( 'A build adds a new model here by itself the first time it installs the drivers on one, ' +
        'so you only need this to get a model ready before its first build. Each model is a few tens of MB on the stick.' )
    $hpNote.LinkArea = New-Object System.Windows.Forms.LinkArea( 0, 0 )
    $hpNote.ForeColor = [System.Drawing.Color]::DimGray
    $tabHp.Controls.Add( $hpNote )

    # --- Passwords ------------------------------------------------------------
    $tabPw = New-Object System.Windows.Forms.TabPage
    $tabPw.Text = 'Passwords'
    $tabPw.BackColor = [System.Drawing.Color]::White
    $tabs.TabPages.Add( $tabPw )

    $tabPw.Controls.Add( ( New-CPSControl 'Label' 10 12 580 36 'CPS administrator password, put on laptops when the CPS account is created. It must match the password in the answer file (autounattend.xml).' ) )
    $tabPw.Controls.Add( ( New-CPSControl 'Label' 10 56 130 20 'Admin password:' ) )
    $adminBox = New-CPSControl 'TextBox' 150 53 300 24
    $adminBox.UseSystemPasswordChar = $true
    $adminBox.Text = [string] $config.AdminAccountPassword
    $tabPw.Controls.Add( $adminBox )
    $tabPw.Controls.Add( ( New-CPSControl 'Label' 10 88 130 20 'Type it again:' ) )
    $adminBox2 = New-CPSControl 'TextBox' 150 85 300 24
    $adminBox2.UseSystemPasswordChar = $true
    $adminBox2.Text = [string] $config.AdminAccountPassword
    $tabPw.Controls.Add( $adminBox2 )
    $showAdmin = New-CPSControl 'CheckBox' 460 55 120 20 'Show'
    $showAdmin.Add_CheckedChanged( {
        $adminBox.UseSystemPasswordChar  = -not $showAdmin.Checked
        $adminBox2.UseSystemPasswordChar = -not $showAdmin.Checked
    } )
    $tabPw.Controls.Add( $showAdmin )
    if ( -not $config.AdminAccountPassword ) {
        $warn = New-CPSControl 'Label' 150 114 430 20 'Not set yet. Without it, creating accounts on hire laptops stops.'
        $warn.ForeColor = [System.Drawing.Color]::DarkOrange
        $tabPw.Controls.Add( $warn )
    }

    $tabPw.Controls.Add( ( New-CPSControl 'Label' 10 160 580 36 'GitHub token. Only needed if the GitHub repository is PRIVATE: a fine-grained token for this one repository with Contents read-only. Leave empty otherwise.' ) )
    $tabPw.Controls.Add( ( New-CPSControl 'Label' 10 204 130 20 'GitHub token:' ) )
    $tokenBox = New-CPSControl 'TextBox' 150 201 300 24
    $tokenBox.UseSystemPasswordChar = $true
    $tokenBox.Text = [string] $config.GitHubToken
    $tabPw.Controls.Add( $tokenBox )
    $showToken = New-CPSControl 'CheckBox' 460 203 120 20 'Show'
    $showToken.Add_CheckedChanged( { $tokenBox.UseSystemPasswordChar = -not $showToken.Checked } )
    $tabPw.Controls.Add( $showToken )

    # --- Builds ---------------------------------------------------------------
    $tabBuild = New-Object System.Windows.Forms.TabPage
    $tabBuild.Text = 'Builds and updates'
    $tabBuild.BackColor = [System.Drawing.Color]::White
    $tabs.TabPages.Add( $tabBuild )

    $zeroTouch = New-CPSControl 'CheckBox' 10 14 580 20 'Zero touch: a fresh Windows build installs everything without showing the picker'
    $zeroTouch.Checked = [bool] $config.ZeroTouch
    $tabBuild.Controls.Add( $zeroTouch )

    $tabBuild.Controls.Add( ( New-CPSControl 'Label' 28 44 370 20 'Otherwise the picker starts on its own after (seconds, 0 = never):' ) )
    $timeout = New-CPSControl 'NumericUpDown' 400 42 80 24
    $timeout.Minimum = 0; $timeout.Maximum = 3600
    $timeout.Value = [decimal] [Math]::Max( 0, [Math]::Min( 3600, [int] $config.PickerTimeoutSeconds ) )
    $tabBuild.Controls.Add( $timeout )

    $hp = New-CPSControl 'CheckBox' 10 84 580 20 'Install HP drivers with HP Image Assistant on HP laptops (needs internet)'
    $hp.Checked = [bool] $config.HPDrivers
    $tabBuild.Controls.Add( $hp )

    $lenovo = New-CPSControl 'CheckBox' 10 110 580 20 'Install Lenovo drivers with Lenovo''s own tool on Lenovo laptops (needs internet)'
    $lenovo.Checked = [bool] $config.LenovoDrivers
    $tabBuild.Controls.Add( $lenovo )

    $fast = New-CPSControl 'CheckBox' 10 136 580 20 'TEST: fast drivers - Windows Setup installs the drivers saved on this stick'
    $fast.Checked = [bool] $config.FastDrivers
    $tabBuild.Controls.Add( $fast )
    $fastNote = New-CPSControl 'Label' 28 158 550 34 'From the second build of a model. The normal driver step still runs and fixes anything missing. Being tested: leave off on sticks for staff.'
    $fastNote.ForeColor = [System.Drawing.Color]::DimGray
    $tabBuild.Controls.Add( $fastNote )

    $topUp = New-CPSControl 'CheckBox' 10 202 580 20 'Let builds download software that is missing from the stick (normally off)'
    $topUp.Checked = [bool] $config.OnlineTopUp
    $tabBuild.Controls.Add( $topUp )

    $tabBuild.Controls.Add( ( New-CPSControl 'Label' 10 242 200 20 'Script updates (menu 3 and 8):' ) )
    $channel = New-CPSControl 'ComboBox' 210 239 300 24
    $channel.DropDownStyle = 'DropDownList'
    [void] $channel.Items.Add( 'Released versions (normal)' )
    [void] $channel.Items.Add( 'Latest test version (main branch)' )
    $channel.SelectedIndex = $( if ( $config.UpdateChannel -eq 'main' ) { 1 } else { 0 } )
    $tabBuild.Controls.Add( $channel )

    $notepad = New-CPSControl 'LinkLabel' 10 330 580 20 'Open every setting in Notepad (advanced)'
    $tabBuild.Controls.Add( $notepad )

    # --- Buttons --------------------------------------------------------------
    $save   = New-CPSControl 'Button' 430 496 96 30 'Save'
    $close  = New-CPSControl 'Button' 532 496 96 30 'Cancel'
    $save.Font = New-Object System.Drawing.Font( 'Segoe UI', 9, [System.Drawing.FontStyle]::Bold )
    $close.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add( $save ); $form.Controls.Add( $close )
    $form.CancelButton = $close

    $notepad.Add_LinkClicked( {
        $answer = [System.Windows.Forms.MessageBox]::Show( $form,
            "This closes the settings window WITHOUT saving it and opens the settings file in Notepad.`r`n`r`nCarry on?",
            'Open in Notepad', 'YesNo', 'Question' )
        if ( $answer -eq 'Yes' ) {
            $form.Tag = 'notepad'
            $form.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
            $form.Close()
        }
    } )

    $save.Add_Click( {
        if ( $adminBox.Text -cne $adminBox2.Text ) {
            $tabs.SelectedTab = $tabPw
            [void] [System.Windows.Forms.MessageBox]::Show( $form, 'The two admin passwords do not match.', 'Settings', 'OK', 'Warning' )
            return
        }

        $changes = [ordered] @{}
        if ( $adminBox.Text -cne [string] $config.AdminAccountPassword ) { $changes['AdminAccountPassword'] = $adminBox.Text }
        if ( $tokenBox.Text.Trim() -cne [string] $config.GitHubToken )   { $changes['GitHubToken'] = $tokenBox.Text.Trim() }
        if ( $zeroTouch.Checked -ne [bool] $config.ZeroTouch )           { $changes['ZeroTouch'] = $zeroTouch.Checked }
        if ( [int] $timeout.Value -ne [int] $config.PickerTimeoutSeconds ) { $changes['PickerTimeoutSeconds'] = [int] $timeout.Value }
        if ( $hp.Checked -ne [bool] $config.HPDrivers )                  { $changes['HPDrivers'] = $hp.Checked }
        if ( $lenovo.Checked -ne [bool] $config.LenovoDrivers )          { $changes['LenovoDrivers'] = $lenovo.Checked }
        if ( $fast.Checked -ne [bool] $config.FastDrivers )              { $changes['FastDrivers'] = $fast.Checked }
        if ( $topUp.Checked -ne [bool] $config.OnlineTopUp )             { $changes['OnlineTopUp'] = $topUp.Checked }
        $newChannel = $( if ( $channel.SelectedIndex -eq 1 ) { 'main' } else { 'release' } )
        if ( $newChannel -ne [string] $config.UpdateChannel )            { $changes['UpdateChannel'] = $newChannel }

        $nets = @( foreach ( $i in $list.Items ) {
            $n = $i.Tag
            $n.Enabled = $i.Checked
            $n
        } )
        $wifi = ConvertTo-CPSWifiSetting $nets
        if ( ( ConvertTo-CPSLiteral -Value $wifi ) -cne $startWifiText ) { $changes['WifiNetworks'] = $wifi }

        $models = @( foreach ( $i in $hpList.Items ) { if ( $i.SubItems[1].Text -eq 'HP' ) { [ordered] @{ Id = $i.Text; Name = $i.SubItems[2].Text } } } )
        if ( ( ConvertTo-CPSLiteral -Value @( $models ) ) -cne $startModelsText ) { $changes['HPModels'] = @( $models ) }
        $lnModels = @( foreach ( $i in $hpList.Items ) { if ( $i.SubItems[1].Text -eq 'Lenovo' ) { [ordered] @{ Id = $i.Text; Name = $i.SubItems[2].Text } } } )
        if ( ( ConvertTo-CPSLiteral -Value @( $lnModels ) ) -cne $startLenovoText ) { $changes['LenovoModels'] = @( $lnModels ) }

        $failed = @()
        foreach ( $key in $changes.Keys ) {
            if ( -not ( Set-CPSLocalSetting -SystemDir $here -Key $key -Value $changes[$key] ) ) { $failed += $key }
        }
        if ( $failed.Count -gt 0 ) {
            [void] [System.Windows.Forms.MessageBox]::Show( $form,
                ( "Could not save: {0}`r`n`r`nIs the stick write-protected or full? If it keeps happening, use 'Open every setting in Notepad' on the Builds tab." -f ( $failed -join ', ' ) ),
                'Settings', 'OK', 'Error' )
            return
        }
        # Make sure Windows Setup joins the stick's networks too, not just the
        # one in the answer file. Adds a call to Add-CPSWifi.ps1 to the answer
        # file the first time; after that there is nothing to change in it.
        if ( Get-Command 'Update-CPSAnswerFileWifi' -ErrorAction 'SilentlyContinue' ) {
            $answerPath = Join-Path ( Split-Path -Parent ( Split-Path -Parent $here ) ) 'autounattend.xml'
            try {
                $null = Update-CPSAnswerFileWifi -Path $answerPath
            } catch {
                [void] [System.Windows.Forms.MessageBox]::Show( $form,
                    ( "Settings saved, but the answer file could not be updated, so Windows Setup will only know the CPS network:`r`n`r`n{0}" -f $_.Exception.Message ),
                    'Settings', 'OK', 'Warning' )
            }
        }
        $form.Tag = $changes.Count
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    } )

    if ( $FirstRun ) { $tabs.SelectedTab = $tabPw }
    [void] $form.ShowDialog()
    $outcome = $form.Tag
    $form.Dispose()
    return $outcome
}

function Open-CPSSettingsInNotepad {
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

function Invoke-CPSSettingsWindow {
    <#
        Shows the window. Returns $true if it ran (saved or cancelled), $false
        if it could not open, so the caller falls back to the text menu.
    #>
    param( [switch] $FirstRun )
    try {
        $outcome = Show-CPSSettingsWindow -FirstRun:$FirstRun
    } catch {
        Write-Host ''
        Write-Host "   The settings window could not open: $( $_.Exception.Message )" -ForegroundColor 'Yellow'
        Write-Host '   Using the text version instead.' -ForegroundColor 'Yellow'
        Start-Sleep -Seconds 3
        return $false
    }
    if ( $outcome -eq 'notepad' ) {
        Open-CPSSettingsInNotepad
    } elseif ( $outcome -is [int] ) {
        if ( $outcome -gt 0 ) { Write-Host '   Settings saved.' -ForegroundColor 'Green' }
        else { Write-Host '   Nothing changed.' -ForegroundColor 'DarkGray' }
        Start-Sleep -Seconds 1
    }
    return $true
}


# ===========================================================================
# FIRST RUN
# ===========================================================================
if ( $FirstRun ) {
    $null = New-CPSLocalFile $here
    if ( -not $Console -and ( Invoke-CPSSettingsWindow -FirstRun ) ) { exit 0 }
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
if ( -not $Console -and ( Invoke-CPSSettingsWindow ) ) { exit 0 }

while ( $true ) {
    Clear-Host
    Write-Host ''
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Write-Host '    SETTINGS FOR THIS STICK' -ForegroundColor 'Cyan'
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Show-State
    Write-Host '     1   Set the admin password'
    Write-Host '     2   Set the GitHub token'
    Write-Host '     3   Open all settings in Notepad   (Wi-Fi networks and the rest)'
    Write-Host ''
    Write-Host '     0   Back to the main menu'
    Write-Host ''
    $choice = Read-Host '   What would you like to do?'
    switch ( $choice.Trim() ) {
        '1' { Set-AdminPassword; Start-Sleep -Seconds 2 }
        '2' { Set-GitHubToken;   Start-Sleep -Seconds 2 }
        '3' { Open-CPSSettingsInNotepad }
        '0' { exit 0 }
        ''  { exit 0 }
    }
}
