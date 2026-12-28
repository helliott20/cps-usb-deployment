<#
    CPS-FastDrivers.ps1
    -------------------
    The "fast drivers" test method (FastDrivers = $true, menu option 6), and
    the driver-matching it is built on.

    THE NORMAL METHOD
    -----------------
    Windows Setup finishes, Windows Update puts its own (often older) drivers
    on during the first session, then the build runs the maker's tool over the
    top: HP Image Assistant plus HP's audio package, or Lenovo's equivalent.

    THE FAST METHOD
    ---------------
      1. During Windows Setup (Install-CPSSetupDrivers.ps1), the driver
         packages an earlier build of the same model saved on the stick are
         unpacked and installed, but only the drivers inside them that match a
         device in this laptop. HP's audio package holds 69 drivers for many
         models; the ProBook 4 G1ah uses 11.
      2. Windows Update is told to leave drivers alone until the build has
         finished, so it cannot put an older set on in between.
      3. The build still runs the maker's tool as the final check. Whatever
         is already right is left alone; anything that is not goes on the
         normal way. So if step 1 did nothing, the build is what it was before.
      4. Windows Update's drivers are switched back on at the end.

    With no saved packages for the model (its first build), step 1 and 2 do
    nothing at all and the build is the normal one.

    Dot-sourced by CPS-Drivers.ps1.
#>

# Where the Windows Update settings live. A variable so tools\Test-Kit.ps1 can
# try the on/off functions somewhere harmless.
$script:CPSDriverHoldRoot  = 'HKLM:\SOFTWARE'
$script:CPSDriverHoldTask  = 'CPS - driver updates back on'
# What Install-CPSSetupDrivers.ps1 installed, for the build to read.
$script:CPSSetupDriverFile = Join-Path "$env:ProgramData" 'CPS\SetupDrivers.json'


function Test-CPSFastDrivers {
    $cfg = $script:CPSConfigCache
    return [bool] ( $cfg -and $cfg.ContainsKey( 'FastDrivers' ) -and $cfg.FastDrivers )
}


# ===========================================================================
# WINDOWS UPDATE: HOLD DRIVERS DURING THE BUILD
# ===========================================================================

function Test-CPSDriverUpdatesHeld {
    try {
        return ( ( Get-ItemProperty -LiteralPath "$script:CPSDriverHoldRoot\CPS" -Name 'DriverUpdatesHeld' -ErrorAction Stop ).DriverUpdatesHeld -eq 1 )
    } catch { return $false }
}


function Suspend-CPSDriverUpdates {
    <#
        Tells Windows Update not to install drivers. Remembered in
        HKLM\SOFTWARE\CPS, so Resume-CPSDriverUpdates only ever undoes what
        this did.
    #>
    $wu     = "$script:CPSDriverHoldRoot\Policies\Microsoft\Windows\WindowsUpdate"
    $search = "$script:CPSDriverHoldRoot\Microsoft\Windows\CurrentVersion\DriverSearching"
    $mark   = "$script:CPSDriverHoldRoot\CPS"
    foreach ( $k in @( $wu, $search, $mark ) ) {
        if ( -not ( Test-Path -LiteralPath $k ) ) { New-Item -Path $k -Force -ErrorAction Stop | Out-Null }
    }
    # Marked first: if this stops half way, the build still puts it all back.
    Set-ItemProperty -LiteralPath $mark   -Name 'DriverUpdatesHeld'                 -Type 'DWord' -Value 1 -Force -ErrorAction Stop
    Set-ItemProperty -LiteralPath $wu     -Name 'ExcludeWUDriversInQualityUpdate'   -Type 'DWord' -Value 1 -Force -ErrorAction Stop
    Set-ItemProperty -LiteralPath $search -Name 'SearchOrderConfig'                 -Type 'DWord' -Value 0 -Force -ErrorAction Stop
}


function Resume-CPSDriverUpdates {
    <#
        Lets Windows Update install drivers again, if a CPS script stopped it.
        Returns $true if there was anything to undo. Safe to call any time.
    #>
    if ( -not ( Test-CPSDriverUpdatesHeld ) ) { return $false }
    Remove-ItemProperty -LiteralPath "$script:CPSDriverHoldRoot\Policies\Microsoft\Windows\WindowsUpdate" -Name 'ExcludeWUDriversInQualityUpdate' -Force -ErrorAction SilentlyContinue
    # 1 is what Windows ships with.
    Set-ItemProperty -LiteralPath "$script:CPSDriverHoldRoot\Microsoft\Windows\CurrentVersion\DriverSearching" -Name 'SearchOrderConfig' -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty -LiteralPath "$script:CPSDriverHoldRoot\CPS" -Name 'DriverUpdatesHeld' -Force -ErrorAction SilentlyContinue
    if ( Get-Command 'Unregister-ScheduledTask' -ErrorAction SilentlyContinue ) {
        Unregister-ScheduledTask -TaskName $script:CPSDriverHoldTask -Confirm:$false -ErrorAction SilentlyContinue
    }
    return $true
}


function Register-CPSDriverHoldSafety {
    <#
        A one-off scheduled task that switches Windows Update's drivers back
        on after 12 hours (or at the next start after that), in case the build
        is closed half way through and never gets to do it. Needs nothing from
        the stick or from C:\CPS.
    #>
    if ( -not ( Test-CPSDriverUpdatesHeld ) ) { return }
    try {
        if ( Get-ScheduledTask -TaskName $script:CPSDriverHoldTask -ErrorAction SilentlyContinue ) { return }
        $cmd = '/c reg delete HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate /v ExcludeWUDriversInQualityUpdate /f' +
               ' & reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching /v SearchOrderConfig /t REG_DWORD /d 1 /f' +
               ' & reg delete HKLM\SOFTWARE\CPS /v DriverUpdatesHeld /f' +
               " & schtasks /delete /tn `"$script:CPSDriverHoldTask`" /f"
        $action    = New-ScheduledTaskAction -Execute ( Join-Path $env:SystemRoot 'System32\cmd.exe' ) -Argument $cmd
        $trigger   = New-ScheduledTaskTrigger -Once -At ( Get-Date ).AddHours( 12 )
        $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType 'ServiceAccount' -RunLevel 'Highest'
        $settings  = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName $script:CPSDriverHoldTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
    } catch {
        Write-CPSLog "Could not set the timer that switches driver updates back on - $( $_.Exception.Message )" -Level 'WARN'
    }
}


# ===========================================================================
# WHICH DRIVERS IN A PACKAGE DOES THIS LAPTOP NEED?
# ===========================================================================

function Get-CPSDeviceIdSet {
    <#
        Every hardware and compatible ID of every device in this laptop, upper
        case. Read from the registry, which works during Windows Setup too.
    #>
    $set  = New-Object 'System.Collections.Generic.HashSet[string]' ( [StringComparer]::OrdinalIgnoreCase )
    $root = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey( 'SYSTEM\CurrentControlSet\Enum' )
    if ( $root ) {
        foreach ( $bus in $root.GetSubKeyNames() ) {
            try {
                $busKey = $root.OpenSubKey( $bus )
                foreach ( $dev in $busKey.GetSubKeyNames() ) {
                    $devKey = $busKey.OpenSubKey( $dev )
                    foreach ( $inst in $devKey.GetSubKeyNames() ) {
                        try {
                            $k = $devKey.OpenSubKey( $inst )
                            foreach ( $v in @( 'HardwareID', 'CompatibleIDs' ) ) {
                                foreach ( $id in @( $k.GetValue( $v ) ) ) { if ( $id ) { [void] $set.Add( "$id" ) } }
                            }
                            $k.Close()
                        } catch { }
                    }
                    $devKey.Close()
                }
                $busKey.Close()
            } catch { }
        }
        $root.Close()
    }
    return ,$set
}


function Read-CPSInf {
    <#
        What one driver's .inf file is for:
          Ids         every hardware ID it lists
          Components  devices it creates when it installs (a sound driver adds
                      its effects software as "SWC\..." devices this way),
                      which other drivers in the same package then match
          Name, DriverVer  to look it up in Windows' driver store
    #>
    param( [Parameter(Mandatory)] [string] $Path )

    $bytes = [System.IO.File]::ReadAllBytes( $Path )
    $enc   = [System.Text.Encoding]::Default
    if ( $bytes.Length -ge 2 ) {
        if     ( $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE ) { $enc = [System.Text.Encoding]::Unicode }
        elseif ( $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF ) { $enc = [System.Text.Encoding]::BigEndianUnicode }
        elseif ( $bytes[1] -eq 0 )                            { $enc = [System.Text.Encoding]::Unicode }
    }
    $text = $enc.GetString( $bytes ).Replace( "`r", '' )
    $text = [regex]::Replace( $text, '(?m);.*$', '' )

    $strings = @{}
    foreach ( $m in [regex]::Matches( $text, '(?m)^[ \t]*([^=\s\[\]]+)[ \t]*=[ \t]*"?([^"\n]*?)"?[ \t]*$' ) ) {
        $strings[ $m.Groups[1].Value.ToLowerInvariant() ] = $m.Groups[2].Value
    }
    $resolve = {
        param( [string] $s )
        foreach ( $t in [regex]::Matches( $s, '%([^%]+)%' ) ) {
            $key = $t.Groups[1].Value.ToLowerInvariant()
            if ( $strings.ContainsKey( $key ) ) { $s = $s.Replace( $t.Value, $strings[$key] ) }
        }
        return $s
    }

    $ids = New-Object 'System.Collections.Generic.HashSet[string]' ( [StringComparer]::OrdinalIgnoreCase )
    # After a comma on a "name = section, ID, ID" line.
    foreach ( $line in [regex]::Matches( $text, '(?m)^[^=\n]+=[^,\n]*,([^\n]+)$' ) ) {
        $rest = $line.Groups[1].Value
        if ( $rest.IndexOf( '\' ) -lt 0 -and $rest.IndexOf( '*' ) -lt 0 -and $rest.IndexOf( '%' ) -lt 0 ) { continue }
        foreach ( $tok in $rest.Split( ',' ) ) {
            $tok = $tok.Trim().Trim( '"' ).Trim()
            if ( -not $tok ) { continue }
            if ( $tok.IndexOf( '%' ) -ge 0 ) { $tok = ( & $resolve $tok ).Trim() }
            if ( $tok -match '^(\*\w+|[\w{}\-]+\\[^\\].*)$' ) { [void] $ids.Add( $tok ) }
        }
    }

    $components = @()
    foreach ( $m in [regex]::Matches( $text, '(?im)^[ \t]*ComponentIDs[ \t]*=[ \t]*([^\n]+)$' ) ) {
        foreach ( $c in $m.Groups[1].Value.Split( ',' ) ) {
            $c = ( & $resolve $c ).Trim().Trim( '"' ).Trim()
            if ( $c ) { $components += "SWC\$c" }
        }
    }

    $ver = ''
    $m = [regex]::Match( $text, '(?im)^[ \t]*DriverVer[ \t]*=[ \t]*([^\n]+)$' )
    if ( $m.Success ) { $ver = ( ( & $resolve $m.Groups[1].Value ) -replace '\s', '' ) }

    return @{ Path = $Path; Name = [System.IO.Path]::GetFileName( $Path ); DriverVer = $ver; Ids = $ids; Components = $components }
}


function Select-CPSMatchingInf {
    <#
        From a list of Read-CPSInf results, those for a device in $DeviceIds,
        plus those for devices the chosen ones will create. In the order they
        should go on.
    #>
    param( [object[]] $Infs, $DeviceIds )

    $have = New-Object 'System.Collections.Generic.HashSet[string]' ( [StringComparer]::OrdinalIgnoreCase )
    foreach ( $d in $DeviceIds ) { [void] $have.Add( "$d" ) }

    $chosen = @()
    $left   = @( $Infs | Where-Object { $_ } )
    do {
        $new  = @( $left | Where-Object { $_.Ids.Overlaps( $have ) } )
        $left = @( $left | Where-Object { $new -notcontains $_ } )
        foreach ( $n in $new ) {
            $chosen += $n
            foreach ( $c in $n.Components ) { [void] $have.Add( $c ) }
        }
    } while ( $new.Count -gt 0 -and $left.Count -gt 0 )
    return $chosen
}


function Test-CPSDriverStored {
    <# Is exactly this version of this driver in Windows' driver store? #>
    param( [string] $Name, [string] $DriverVer )
    if ( -not $Name -or -not $DriverVer ) { return $false }
    $store = Join-Path $env:SystemRoot 'System32\DriverStore\FileRepository'
    foreach ( $dir in @( Get-ChildItem -LiteralPath $store -Filter "${Name}_*" -Directory -ErrorAction SilentlyContinue ) ) {
        $inf = Join-Path $dir.FullName $Name
        try { if ( ( Test-Path -LiteralPath $inf ) -and ( Read-CPSInf -Path $inf ).DriverVer -eq $DriverVer ) { return $true } } catch { }
    }
    return $false
}


function Install-CPSMatchingDrivers {
    <#
        .SYNOPSIS
        Installs the drivers under $Folder that match this laptop, one by one,
        with Windows' own pnputil. Ones already there at the same version are
        left alone.

        .OUTPUTS
        @{ Total; Matched; Added; Already; Failed; Restart; Infs = @( @{ Name; DriverVer } ) }
    #>
    param( [Parameter(Mandatory)] [string] $Folder )

    $r = @{ Total = 0; Matched = 0; Added = 0; Already = 0; Failed = 0; Restart = $false; Infs = @() }
    $all = @()
    foreach ( $f in @( Get-ChildItem -LiteralPath $Folder -Filter '*.inf' -File -Recurse -ErrorAction SilentlyContinue | Sort-Object FullName ) ) {
        try { $all += Read-CPSInf -Path $f.FullName } catch { Write-CPSLog "    could not read $( $f.Name ) - $( $_.Exception.Message )" -Level 'INFO' }
    }
    $r.Total = $all.Count
    $chosen  = @( Select-CPSMatchingInf -Infs $all -DeviceIds ( Get-CPSDeviceIdSet ) )
    $r.Matched = $chosen.Count

    foreach ( $inf in $chosen ) {
        $r.Infs += @{ Name = $inf.Name; DriverVer = $inf.DriverVer }
        if ( Test-CPSDriverStored -Name $inf.Name -DriverVer $inf.DriverVer ) { $r.Already++; continue }

        $p = Start-Process -FilePath 'pnputil.exe' -ArgumentList @( '/add-driver', "`"$( $inf.Path )`"", '/install' ) -PassThru -WindowStyle 'Hidden'
        $null = $p.Handle
        if ( -not $p.WaitForExit( 10 * 60 * 1000 ) ) {
            try { $p.Kill() } catch { }
            $r.Failed++
            Write-CPSLog "    $( $inf.Name ) $( $inf.DriverVer ) - stopped after 10 minutes" -Level 'WARN'
            continue
        }
        # 0 done, 3010 done but wants a restart, 259 added but the device
        # already has one Windows ranks as good.
        switch ( $p.ExitCode ) {
            0       { $r.Added++ }
            259     { $r.Added++ }
            3010    { $r.Added++; $r.Restart = $true }
            default { $r.Failed++ }
        }
        $lvl = $( if ( $p.ExitCode -in @( 0, 259, 3010 ) ) { 'INFO' } else { 'WARN' } )
        Write-CPSLog "    $( $inf.Name ) $( $inf.DriverVer ) - pnputil code $( $p.ExitCode )" -Level $lvl
    }
    return $r
}


# ===========================================================================
# PACKAGES SAVED ON THE STICK
# ===========================================================================

function Get-CPSSavedPackages {
    <#
        The driver packages saved on this stick for this laptop's model:
        @( @{ Id; File; Arguments } ), where Arguments unpack it to '{0}'.
        Empty for a model that has not been built from this stick yet.
    #>
    param( [hashtable] $Hardware )
    $out = @()
    if ( $Hardware.IsHP -and $Hardware.PlatformId ) {
        $dir = Join-Path $script:HPDir "SoftPaqs\$( $Hardware.PlatformId )"
        foreach ( $f in @( Get-ChildItem -LiteralPath $dir -Filter 'sp*.exe' -File -ErrorAction SilentlyContinue ) ) {
            $out += @{ Id = $f.BaseName; File = $f.FullName; Arguments = '/s /e /f "{0}"' }
        }
    } elseif ( $Hardware.IsLenovo -and $Hardware.LenovoType ) {
        $dir = Join-Path $script:LenovoDir "Packages\$( $Hardware.LenovoType )"
        foreach ( $d in @( Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue ) ) {
            $f = Get-ChildItem -LiteralPath $d.FullName -Filter '*.exe' -File -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 1
            if ( $f ) { $out += @{ Id = $d.Name; File = $f.FullName; Arguments = $script:LenovoExtractArgs } }
        }
    }
    return $out
}


function Expand-CPSSavedPackages {
    <#
        Unpacks packages into $Destination\<Id>, up to three at a time.
        Returns the Ids that produced any files.
    #>
    param( [object[]] $Packages, [string] $Destination, [int] $TimeoutSeconds = 600 )

    [void] [System.IO.Directory]::CreateDirectory( $Destination )
    $until   = ( Get-Date ).AddSeconds( $TimeoutSeconds )
    $running = @()
    foreach ( $pkg in @( $Packages ) ) {
        while ( @( $running | Where-Object { -not $_.HasExited } ).Count -ge 3 -and ( Get-Date ) -lt $until ) { Start-Sleep -Milliseconds 200 }
        if ( ( Get-Date ) -ge $until ) { break }
        try {
            $running += Start-Process -FilePath $pkg.File -ArgumentList ( $pkg.Arguments -f ( Join-Path $Destination $pkg.Id ) ) -PassThru -WindowStyle 'Hidden' -ErrorAction Stop
        } catch {
            Write-CPSLog "  $( $pkg.Id ) could not be unpacked - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
    while ( @( $running | Where-Object { -not $_.HasExited } ).Count -gt 0 -and ( Get-Date ) -lt $until ) { Start-Sleep -Milliseconds 200 }
    foreach ( $p in $running ) { if ( -not $p.HasExited ) { try { $p.Kill() } catch { } } }

    return @( $Packages | Where-Object {
        @( Get-ChildItem -LiteralPath ( Join-Path $Destination $_.Id ) -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 ).Count -gt 0
    } | ForEach-Object { $_.Id } )
}


function Install-CPSSavedPackages {
    <#
        .SYNOPSIS
        Unpacks every package saved on the stick for this model onto C: and
        installs the drivers in them that match. Used during Windows Setup by
        the fast method, and by an offline Lenovo build.

        .OUTPUTS
        @{ Packages = @( @{ Id; Ok; Infs } ); Added; Already; Failed; Restart }
    #>
    param( [hashtable] $Hardware, [string] $WorkDir )

    $sum  = @{ Packages = @(); Added = 0; Already = 0; Failed = 0; Restart = $false }
    $pkgs = @( Get-CPSSavedPackages -Hardware $Hardware )
    if ( $pkgs.Count -eq 0 ) { return $sum }

    if ( Test-Path -LiteralPath $WorkDir ) { Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $good  = @( Expand-CPSSavedPackages -Packages $pkgs -Destination $WorkDir )
    Write-CPSLog "Unpacked $( $good.Count ) of $( $pkgs.Count ) saved package(s) in $( [int] $clock.Elapsed.TotalSeconds ) seconds" -Level 'INFO'

    foreach ( $id in $good ) {
        Write-CPSLog "  $id" -Level 'INFO'
        $r = Install-CPSMatchingDrivers -Folder ( Join-Path $WorkDir $id )
        Write-CPSLog "  ${id}: $( $r.Matched ) of $( $r.Total ) drivers are for this laptop - $( $r.Added ) installed, $( $r.Already ) already there, $( $r.Failed ) failed" -Level $( if ( $r.Failed ) { 'WARN' } else { 'INFO' } )
        $sum.Added   += $r.Added
        $sum.Already += $r.Already
        $sum.Failed  += $r.Failed
        if ( $r.Restart ) { $sum.Restart = $true }
        $sum.Packages += @{ Id = $id; Ok = ( $r.Matched -gt 0 -and $r.Failed -eq 0 ); Infs = @( $r.Infs ) }
    }
    Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    return $sum
}


function Test-CPSSetupInstalled {
    <#
        Did Windows Setup install every matching driver of this package, and
        are they all still in the driver store at that version?
    #>
    param( [string] $Id )
    try {
        $state = Get-Content -LiteralPath $script:CPSSetupDriverFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        $pkg   = @( $state.Packages | Where-Object { $_.Id -eq $Id -and $_.Ok } ) | Select-Object -First 1
        if ( -not $pkg -or @( $pkg.Infs ).Count -eq 0 ) { return $false }
        foreach ( $i in @( $pkg.Infs ) ) { if ( -not ( Test-CPSDriverStored -Name $i.Name -DriverVer $i.DriverVer ) ) { return $false } }
        return $true
    } catch { return $false }
}


function Copy-CPSNewFiles {
    <#
        Copies files at the top of $From that $To does not have yet (or has
        at a different size). Returns how many were copied.
    #>
    param( [string] $From, [string] $To, [string] $Filter = '*' )
    $n = 0
    [void] [System.IO.Directory]::CreateDirectory( $To )
    foreach ( $f in @( Get-ChildItem -LiteralPath $From -Filter $Filter -File -ErrorAction SilentlyContinue ) ) {
        $dest = Join-Path $To $f.Name
        if ( ( Test-Path -LiteralPath $dest ) -and ( Get-Item -LiteralPath $dest ).Length -eq $f.Length ) { continue }
        try {
            # Under another name until it is whole, so pulling the stick out
            # half way never leaves a broken package behind.
            Copy-Item -LiteralPath $f.FullName -Destination "$dest.partial" -Force -ErrorAction Stop
            Move-Item -LiteralPath "$dest.partial" -Destination $dest -Force -ErrorAction Stop
            $n++
        } catch {
            Remove-Item -LiteralPath "$dest.partial" -Force -ErrorAction SilentlyContinue
            Write-CPSLog "  could not copy $( $f.Name ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
    return $n
}
