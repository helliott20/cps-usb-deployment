<#
    CPS-Drivers.ps1
    ---------------
    Hardware drivers. This file is the HP half, using HP Image Assistant
    (HPIA), HP's own tool for working out exactly which drivers a particular
    model needs and installing them silently. CPS-Lenovo.ps1 is the Lenovo
    half and CPS-FastDrivers.ps1 the faster method being tested; both are
    loaded from here. Install-CPSLaptopDrivers at the end picks the right one.

    WHY THIS EXISTS
    ---------------
    A clean Windows install on an HP laptop gets Microsoft's generic drivers,
    or whatever Windows Update offers, which is not always what HP ship. The
    symptom that started this: on some HP models the sound only works after
    someone opens the Windows Sound dialog. That is the classic sign of the
    audio stack (Realtek codec plus Intel Smart Sound, plus HP's audio
    extension drivers) being half installed. HP's own driver set fixes it.

    HOW IT RUNS
    -----------
    Called from the "HP and Lenovo drivers" tick box in the deployment window. On a
    laptop that is not an HP it does nothing.

      1. Finds HPIA on the USB (Software\HP\HPIA\hp-hpia-*.exe). Menu option 3
         keeps it current. If it is missing and there is internet, it fetches
         the latest straight from HP.
      2. Unpacks HPIA onto the laptop's own disk (running it from the USB is
         slow and it writes next to itself).
      3. Runs it silently for the Drivers category only. No BIOS, no firmware,
         no HP software bloat.
      4. Keeps the driver packs (SoftPaqs) it downloaded on the USB, in
         Software\HP\SoftPaqs\<model id>\, so the next build of the same model
         does not download them again.
      5. Logs what it installed, then lists any device Windows still has no
         working driver for, and the state of the sound devices.

    HPIA ONLY SUPPORTS HP'S BUSINESS RANGE (EliteBook, ProBook, ZBook, Elite
    and Pro desktops). On a consumer HP (Pavilion, Envy, Victus, HP 15 and so
    on) it says "platform not supported". For those this falls back to asking
    Windows Update for any drivers it has for the machine.

    INTERNET
    --------
    HPIA needs the internet to work out what a model needs. Builds are
    otherwise offline (OnlineTopUp), but drivers are the exception, because
    they depend on the exact hardware in front of you and cannot sensibly be
    pre-loaded for every model. With no internet this step says so and skips;
    run the build again, or tick only "HP and Lenovo drivers", once the laptop is online.
    Turn it off entirely with HPDrivers = $false (menu option 6).

    Dot-sourced by Deploy-CPS.ps1 and Refresh-Installers.ps1, after
    CPS-AppCatalog.ps1, CPS-Download.ps1 and CPS-Tasks.ps1.
#>

# HP publish the current HPIA on this page. There is no "latest" link, so the
# refresh reads the page and picks out the download link.
$script:HPIAPageUrl     = 'https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html'
# Used if that page cannot be read. Bump it now and then; the page wins anyway.
$script:HPIAFallbackUrl = 'https://hpia.hpcloud.hp.com/downloads/hpia/hp-hpia-5.3.7.exe'

$script:HPDir   = Join-Path $script:SoftwareDir 'HP'

# Get-CPSHPModelList and Set-CPSLocalSetting, for the HP models list.
if ( -not ( Get-Command 'Get-CPSHPModelList' -ErrorAction SilentlyContinue ) ) {
    . ( Join-Path $PSScriptRoot 'CPS-LocalSettings.ps1' )
}
$script:HPIADir = Join-Path $script:HPDir 'HPIA'

# Lenovo laptops, and the fast-drivers test method. Both guarded: a stick part
# way through an update can be missing them, and HP builds must still work.
foreach ( $cpsPart in @( 'CPS-Lenovo.ps1', 'CPS-FastDrivers.ps1' ) ) {
    if ( Test-Path -LiteralPath ( Join-Path $PSScriptRoot $cpsPart ) ) { . ( Join-Path $PSScriptRoot $cpsPart ) }
}

# What HPIA's exit codes mean, from the HPIA user guide (chapter 7).
$script:HPIAExitCodes = @{
    0     = @{ Level = 'OK';   Text = 'drivers installed (or nothing was needed)' }
    256   = @{ Level = 'OK';   Text = 'this laptop already has every driver HP recommend' }
    257   = @{ Level = 'OK';   Text = 'nothing needed installing' }
    3010  = @{ Level = 'OK';   Text = 'drivers installed - a RESTART is needed to finish' }
    3011  = @{ Level = 'WARN'; Text = 'drivers installed, but one could not be installed silently and was skipped' }
    3020  = @{ Level = 'WARN'; Text = 'one or more drivers FAILED to install' }
    4096  = @{ Level = 'WARN'; Text = 'HP do not support this model in HPIA (usually a consumer model)' }
    4097  = @{ Level = 'FAIL'; Text = 'HPIA rejected the command line - tell Harry' }
    4098  = @{ Level = 'WARN'; Text = 'HPIA could not reach the internet' }
    4102  = @{ Level = 'WARN'; Text = 'HPIA needs TLS 1.2, which is turned off on this machine' }
    4103  = @{ Level = 'WARN'; Text = 'HPIA lost its connection to HP part way through' }
    4104  = @{ Level = 'WARN'; Text = 'HP have no driver list for this exact Windows version, so a generic one was used' }
    8192  = @{ Level = 'FAIL'; Text = 'HPIA failed' }
    8195  = @{ Level = 'FAIL'; Text = 'HPIA could not create its download folder' }
    8196  = @{ Level = 'WARN'; Text = 'HPIA could not download its list of supported models' }
    8199  = @{ Level = 'WARN'; Text = 'a driver download failed' }
    8200  = @{ Level = 'WARN'; Text = 'a driver could not be unpacked' }
}


function Get-CPSHardwareInfo {
    <#
        .SYNOPSIS
        Who made this machine, which model it is, HP's 4-character platform
        ID (the motherboard product code HP key everything on), and Lenovo's
        4-character machine type (the start of the model number). A Lenovo's
        Model is its friendly name, with the model number after it.
    #>
    [CmdletBinding()]
    param()

    $info = @{ Manufacturer = ''; Model = ''; PlatformId = ''; IsHP = $false; IsLenovo = $false; LenovoType = '' }
    try {
        $cs = Get-CimInstance -ClassName 'Win32_ComputerSystem' -ErrorAction Stop
        $info.Manufacturer = "$( $cs.Manufacturer )".Trim()
        $info.Model        = "$( $cs.Model )".Trim()
    } catch { }
    try {
        $bb = Get-CimInstance -ClassName 'Win32_BaseBoard' -ErrorAction Stop
        $info.PlatformId = "$( $bb.Product )".Trim()
    } catch { }
    # The same facts straight from the registry, in case WMI is not answering
    # (during Windows Setup, say).
    try {
        $bios = Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction Stop
        if ( -not $info.Manufacturer ) { $info.Manufacturer = "$( $bios.SystemManufacturer )".Trim() }
        if ( -not $info.Model )        { $info.Model        = "$( $bios.SystemProductName )".Trim() }
        if ( -not $info.PlatformId )   { $info.PlatformId   = "$( $bios.BaseBoardProduct )".Trim() }
    } catch { }

    $info.IsHP     = ( $info.Manufacturer -match '^(HP|Hewlett[- ]Packard)' )
    $info.IsLenovo = ( $info.Manufacturer -match '^Lenovo' )
    if ( $info.IsLenovo ) {
        $number = $info.Model
        if ( $number -match '^([0-9A-Za-z]{4})' ) { $info.LenovoType = $Matches[1].ToUpperInvariant() }
        try {
            $friendly = "$( ( Get-CimInstance -ClassName 'Win32_ComputerSystemProduct' -ErrorAction Stop ).Version )".Trim()
            if ( $friendly -and $friendly -ne $number ) { $info.Model = "$friendly ($number)" }
        } catch { }
    }
    return $info
}


function Get-CPSHPIALatestUrl {
    <#
        .SYNOPSIS
        Reads HP's HPIA page for the current download link.
        Returns @{ Url; Version } and falls back to the pinned link.
    #>
    [CmdletBinding()]
    param()

    try {
        $page = Invoke-WebRequest -Uri $script:HPIAPageUrl -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        $m = [regex]::Matches( $page.Content, 'https://hpia\.hpcloud\.hp\.com/downloads/hpia/hp-hpia-([\d\.]+)\.exe' )
        if ( $m.Count -gt 0 ) {
            # The page lists the newest first, but sort anyway in case it changes.
            $best = $m | Sort-Object -Property @{ Expression = { [version] $_.Groups[1].Value } } -Descending |
                    Select-Object -First 1
            return @{ Url = $best.Value; Version = $best.Groups[1].Value }
        }
    } catch { }

    $v = [regex]::Match( $script:HPIAFallbackUrl, 'hp-hpia-([\d\.]+)\.exe' ).Groups[1].Value
    return @{ Url = $script:HPIAFallbackUrl; Version = $v }
}


function Find-CPSHPIAPackage {
    <# The newest hp-hpia-*.exe on the USB, or $null. #>
    if ( -not ( Test-Path -LiteralPath $script:HPIADir ) ) { return $null }
    $all = @( Get-ChildItem -LiteralPath $script:HPIADir -Filter 'hp-hpia-*.exe' -File -ErrorAction SilentlyContinue )
    if ( $all.Count -eq 0 ) { return $null }
    $best = $all | Sort-Object -Property @{ Expression = {
                $v = [regex]::Match( $_.Name, 'hp-hpia-([\d\.]+)\.exe' ).Groups[1].Value
                if ( $v ) { [version] $v } else { [version] '0.0' }
            } } -Descending | Select-Object -First 1
    return $best.FullName
}


function Update-CPSHPIAOnStick {
    <#
        .SYNOPSIS
        STAGE 1 (menu option 3). Puts the current HPIA on the USB and removes
        older copies. Returns a summary hashtable for the refresh report.
    #>
    [CmdletBinding()]
    param( [switch] $Force )

    $latest  = Get-CPSHPIALatestUrl
    $name    = Split-Path -Leaf $latest.Url
    $dest    = Join-Path $script:HPIADir $name

    if ( ( Test-Path -LiteralPath $dest ) -and -not $Force ) {
        return @{ Name = 'HP Image Assistant'; Result = "already current ($( $latest.Version ))"; Level = 'SKIP' }
    }

    $r = Save-CPSDownload -Url $latest.Url -Destination $dest -DisplayName "HP Image Assistant $( $latest.Version )"
    if ( -not $r.Success ) {
        $have = Find-CPSHPIAPackage
        $msg  = "could not download - $( $r.Error )"
        if ( $have ) { $msg += " (keeping $( Split-Path -Leaf $have ))" }
        return @{ Name = 'HP Image Assistant'; Result = $msg; Level = 'WARN' }
    }

    # Only one copy is needed. Older ones just take up space on every clone.
    Get-ChildItem -LiteralPath $script:HPIADir -Filter 'hp-hpia-*.exe' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne $name } |
        Remove-Item -Force -ErrorAction SilentlyContinue

    return @{ Name = 'HP Image Assistant'; Result = "cached $( $latest.Version ) ($( Format-CPSBytes $r.Bytes ))"; Level = 'OK' }
}


function Test-CPSFolderWritable {
    param( [string] $Path )
    try {
        [void] [System.IO.Directory]::CreateDirectory( $Path )
        $probe = Join-Path $Path ".cps-write-test-$( [guid]::NewGuid().ToString( 'N' ) )"
        [System.IO.File]::WriteAllText( $probe, 'x' )
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}


function Write-CPSDriverHealth {
    <#
        .SYNOPSIS
        Logs any device that still has no working driver, and the sound
        devices with their driver versions. This is what to send Harry if a
        model still has driver trouble after a build.
    #>
    [CmdletBinding()]
    param()

    try {
        $bad = @( Get-PnpDevice -PresentOnly -ErrorAction Stop |
                  Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' } )
        if ( $bad.Count -eq 0 ) {
            Write-CPSLog 'Every device has a working driver' -Level 'OK'
        } else {
            Write-CPSLog "$( $bad.Count ) device(s) still have a driver problem:" -Level 'WARN'
            foreach ( $d in $bad ) {
                Write-CPSLog "  $( $d.FriendlyName ) [$( $d.Class )] status $( $d.Status ) - $( $d.InstanceId )" -Level 'WARN'
            }
        }
    } catch {
        Write-CPSLog "Could not list devices - $( $_.Exception.Message )" -Level 'WARN'
    }

    try {
        $audio = @( Get-CimInstance -ClassName 'Win32_PnPSignedDriver' -ErrorAction Stop |
                    Where-Object { $_.DeviceClass -in @( 'MEDIA', 'AUDIOENDPOINT', 'AUDIOPROCESSINGOBJECT' ) -or
                                   $_.DeviceName -match 'Smart Sound|Realtek|Fortemedia|Audio' } |
                    Sort-Object -Property 'DeviceName' -Unique )
        if ( $audio.Count -gt 0 ) {
            Write-CPSLog 'Sound drivers now on this laptop:' -Level 'INFO'
            foreach ( $a in $audio ) {
                Write-CPSLog ( '  {0}  -  {1} {2}' -f $a.DeviceName, $a.Manufacturer, $a.DriverVersion ) -Level 'INFO'
            }
        }
    } catch { }
}


function Install-CPSSoundDiag {
    <#
        .SYNOPSIS
        Sets up evidence gathering for the first-boot sound bug (no sound
        until the Sound panel is opened). Read only: it changes nothing about
        the sound. See Get-CPSSoundDiag.ps1.

        Copies Get-CPSSoundDiag.ps1 to C:\CPS, writes C:\CPS\Sound-Check.cmd
        (run it while the laptop is silent) and registers the
        "CPS - sound diagnostics" task, which takes a snapshot at each of
        the first five logons.
    #>
    $src = Join-Path $PSScriptRoot 'Get-CPSSoundDiag.ps1'
    $dst = 'C:\CPS\Get-CPSSoundDiag.ps1'
    $ps  = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if ( -not ( Test-Path -LiteralPath $src ) ) { Write-CPSLog 'Get-CPSSoundDiag.ps1 is missing from the stick' -Level 'WARN'; return }
    try {
        [void] [System.IO.Directory]::CreateDirectory( 'C:\CPS\Logs' )
        Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
        Set-Content -LiteralPath 'C:\CPS\Sound-Check.cmd' -Encoding Ascii -Value @(
            '@echo off'
            'rem Run while the laptop is silent, before opening the Sound settings.'
            "`"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$dst`" -Stage check"
        )
        Unregister-ScheduledTask -TaskName 'CPS - wake sound' -Confirm:$false -ErrorAction SilentlyContinue
        $action    = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dst`" -Stage logon"
        $trigger   = New-ScheduledTaskTrigger -AtLogOn
        $trigger.Delay = 'PT20S'
        $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType 'ServiceAccount' -RunLevel 'Highest'
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ( New-TimeSpan -Minutes 5 )
        Register-ScheduledTask -TaskName 'CPS - sound diagnostics' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
        Write-CPSLog 'Sound diagnostics: snapshots at the first logons; run C:\CPS\Sound-Check.cmd while the laptop is silent' -Level 'INFO'
    } catch {
        Write-CPSLog "Sound diagnostics could not be set up - $( $_.Exception.Message )" -Level 'WARN'
    }
}


function Invoke-CPSSoundSnapshot {
    param( [string] $Stage )
    $diagFile = Join-Path $PSScriptRoot 'Get-CPSSoundDiag.ps1'
    if ( -not ( Test-Path -LiteralPath $diagFile ) ) { return }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try { & $ps -NoProfile -ExecutionPolicy Bypass -File $diagFile -Stage $Stage | Out-Null } catch { }
}


function Install-CPSHPAudioSoftPaq {
    <#
        .SYNOPSIS
        Installs HP's current audio driver SoftPaq for this model with HP's
        own installer, whatever HP Image Assistant thinks.

        .DESCRIPTION
        Windows Update puts the sound drivers on a fresh ProBook piece by
        piece, and not the set HP currently ship: an older AMD audio
        co-processor driver (6.0.3.122 against HP's 6.2610.1.6, without its
        extension) and an older Fortemedia effects driver (6124 against
        6128). HP Image Assistant then skips HP's audio SoftPaq, because it
        only compares the Realtek driver's version, which is the same.
        This installs the SoftPaq HP list for the model, so the laptop gets
        the exact set HP tested together.

        Uses a copy kept on the USB (Software\HP\SoftPaqs\<model>\) when
        there is no internet. Logs and carries on if anything fails.
    #>
    param( [hashtable] $Hardware )
    if ( -not $Hardware.IsHP -or "$( $Hardware.PlatformId )" -notmatch '^[0-9A-Fa-f]{4}$' ) { return }
    $plat  = "$( $Hardware.PlatformId )".ToUpperInvariant()
    $cache = Join-Path $script:HPDir "SoftPaqs\$plat"
    if ( -not ( Test-CPSFolderWritable -Path $cache ) ) { $cache = Join-Path $env:TEMP 'CPS-HPAudio' }
    [void] [System.IO.Directory]::CreateDirectory( $cache )

    $sp = $null
    try {
        $sp = @( Get-CPSHPSoftPaqs -PlatformId $plat -Category 'Driver - Audio' -NamePattern 'Audio Driver' ) | Select-Object -First 1
    } catch {
        Write-CPSLog "HP audio driver: could not read HP's list for $plat - $( $_.Exception.Message )" -Level 'INFO'
    }

    $exe = $null
    if ( $sp ) {
        $exe = Join-Path $cache "$( $sp.Id ).exe"
        $ok = ( Test-Path -LiteralPath $exe ) -and ( -not $sp.Sha256 -or ( Get-FileHash -LiteralPath $exe -Algorithm 'SHA256' ).Hash -eq $sp.Sha256 )
        if ( -not $ok ) {
            Write-CPSLog "HP audio driver: downloading $( $sp.Id ) ($( $sp.Name ) $( $sp.Version ), $( [math]::Round( $sp.Size / 1MB ) ) MB)..." -Level 'INFO'
            $r = Save-CPSDownload -Url $sp.Url -Destination $exe -DisplayName $sp.Name
            if ( -not $r.Success -or ( $sp.Sha256 -and ( Get-FileHash -LiteralPath $exe -Algorithm 'SHA256' ).Hash -ne $sp.Sha256 ) ) {
                Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
                Write-CPSLog "HP audio driver: the download of $( $sp.Id ) failed or was corrupt" -Level 'WARN'
                $exe = $null
            }
        }
    }
    if ( -not $exe ) {
        # Offline: the newest audio SoftPaq kept on the USB, if any.
        $exe = Get-ChildItem -LiteralPath $cache -Filter 'sp*.exe' -File -ErrorAction SilentlyContinue |
            Where-Object { ( Get-Item $_.FullName ).VersionInfo.FileDescription -match 'Audio' } |
            Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
        if ( -not $exe ) { Write-CPSLog 'HP audio driver: none on the USB and no internet - skipped' -Level 'WARN'; return }
    }

    $id   = [System.IO.Path]::GetFileNameWithoutExtension( $exe )
    $fast = ( Get-Command 'Test-CPSFastDrivers' -ErrorAction SilentlyContinue ) -and ( Test-CPSFastDrivers )
    if ( $fast -and ( Test-CPSSetupInstalled -Id $id ) ) {
        Write-CPSLog "HP audio driver: $id already went on during Windows Setup, and every part of it is there" -Level 'OK'
        return
    }
    $work = Join-Path $env:TEMP "CPS-$id"
    if ( Test-Path -LiteralPath $work ) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    $p = Start-Process -FilePath $exe -ArgumentList @( '/s', '/e', '/f', "`"$work`"" ) -PassThru -WindowStyle 'Hidden'
    if ( -not $p.WaitForExit( 600000 ) ) { try { $p.Kill() } catch { } }

    # Fast method: just the drivers in it that are for this laptop. HP's own
    # installer is a plain "pnputil" over all of them, for every model.
    if ( $fast ) {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Install-CPSMatchingDrivers -Folder $work
        Write-CPSLog "HP audio driver: $id - $( $r.Matched ) of $( $r.Total ) drivers are for this laptop, $( $r.Added ) installed, $( $r.Already ) already there, $( $r.Failed ) failed ($( [int] $clock.Elapsed.TotalSeconds ) s)" -Level 'INFO'
        if ( $r.Matched -gt 0 -and $r.Failed -eq 0 ) {
            Write-CPSLog "HP audio driver: $id is on$( if ( $r.Restart ) { ' - restart needed' } )" -Level 'OK'
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
            return
        }
        Write-CPSLog 'HP audio driver: using HP''s full installer instead' -Level 'INFO'
    }

    # HP's own silent install command, from the SoftPaq's .cva file.
    $cmd = 'HPUP.exe'
    $cva = Get-ChildItem -LiteralPath $work -Filter '*.cva' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ( $cva ) {
        $line = Get-Content -LiteralPath $cva.FullName | Where-Object { $_ -match '^\s*SilentInstall\s*=' } | Select-Object -First 1
        if ( $line ) { $cmd = ( $line -replace '^\s*SilentInstall\s*=\s*', '' ).Trim().Trim( '"' ) }
    }
    $file = $cmd; $cmdArgs = ''
    if ( $cmd -match '^(\S+\.exe)\s+(.*)$' ) { $file = $Matches[1]; $cmdArgs = $Matches[2] }
    $setup = Join-Path $work $file
    if ( -not ( Test-Path -LiteralPath $setup ) ) {
        Write-CPSLog "HP audio driver: $file not found in $id - skipped" -Level 'WARN'
        return
    }

    Write-CPSLog "HP audio driver: installing $id with HP's installer (a few minutes)..." -Level 'INFO'
    $started = Get-Date
    $sp2 = @{ FilePath = $setup; WorkingDirectory = $work; PassThru = $true; WindowStyle = 'Hidden' }
    if ( $cmdArgs ) { $sp2.ArgumentList = $cmdArgs }
    $p = Start-Process @sp2
    if ( -not $p.WaitForExit( 1200000 ) ) {
        try { $p.Kill() } catch { }
        Write-CPSLog "HP audio driver: $id was still running after 20 minutes and was stopped" -Level 'WARN'
        return
    }
    $code = $p.ExitCode
    $mins = [math]::Round( ( ( Get-Date ) - $started ).TotalMinutes, 1 )
    $lvl  = if ( $code -in @( 0, 3010, 1641 ) ) { 'OK' } else { 'WARN' }
    Write-CPSLog "HP audio driver: $id finished with code $code ($mins min)$( if ( $code -eq 3010 ) { ' - restart needed' } )" -Level $lvl
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}


function Reset-CPSAudioServices {
    <#
        .SYNOPSIS
        Restarts the Windows audio services after new sound drivers go on.

        .DESCRIPTION
        "Sound only works once you open the Sound dialog" means the speakers
        and headphones were not set up when Windows started; opening the
        dialog forces it to enumerate them. A freshly installed audio driver
        stack can leave things in exactly that state until the next restart.
        Restarting the two audio services makes Windows enumerate the devices
        again now, so the first logon after the build has working sound.
        Harmless if nothing was wrong.
    #>
    try {
        Restart-Service -Name 'AudioEndpointBuilder' -Force -ErrorAction Stop   # also restarts Audiosrv, which depends on it
        Start-Service -Name 'Audiosrv' -ErrorAction SilentlyContinue
        Write-CPSLog 'Restarted the Windows audio services so the sound devices are picked up' -Level 'OK'
    } catch {
        Write-CPSLog "Could not restart the audio services - $( $_.Exception.Message )" -Level 'WARN'
    }
}


function Install-CPSWindowsUpdateDrivers {
    <#
        .SYNOPSIS
        Fallback for machines HPIA does not cover: installs whatever drivers
        Windows Update offers for this hardware, using the Windows Update API
        directly (no extra modules needed).
    #>
    [CmdletBinding()]
    param( [switch] $ListOnly )

    # The fast method may have told Windows Update to leave drivers alone.
    if ( -not $ListOnly -and ( Get-Command 'Resume-CPSDriverUpdates' -ErrorAction SilentlyContinue ) ) { $null = Resume-CPSDriverUpdates }

    Write-CPSLog 'Asking Windows Update for drivers for this laptop (can take a few minutes)...' -Level 'INFO'
    try {
        $session  = New-Object -ComObject 'Microsoft.Update.Session'
        $searcher = $session.CreateUpdateSearcher()
        $found    = $searcher.Search( "IsInstalled=0 and Type='Driver' and IsHidden=0" )

        if ( $found.Updates.Count -eq 0 ) {
            Write-CPSLog 'Windows Update has no further drivers for this laptop' -Level 'OK'
            return
        }

        $toGet = New-Object -ComObject 'Microsoft.Update.UpdateColl'
        foreach ( $u in $found.Updates ) {
            # Makers send BIOS and firmware updates this way too. Drivers only.
            if ( "$( $u.DriverClass )" -eq 'Firmware' ) { Write-CPSLog "  left alone: $( $u.Title ) (firmware)" -Level 'INFO'; continue }
            if ( -not $u.EulaAccepted ) { try { $u.AcceptEula() } catch { } }
            [void] $toGet.Add( $u )
            Write-CPSLog "  found: $( $u.Title )" -Level 'INFO'
        }
        if ( $ListOnly -or $toGet.Count -eq 0 ) { return }

        $dl = $session.CreateUpdateDownloader()
        $dl.Updates = $toGet
        [void] $dl.Download()

        $inst = $session.CreateUpdateInstaller()
        $inst.Updates = $toGet
        $res = $inst.Install()

        # ResultCode: 2 succeeded, 3 succeeded with errors, 4 failed, 5 aborted.
        for ( $i = 0; $i -lt $toGet.Count; $i++ ) {
            $code  = $res.GetUpdateResult( $i ).ResultCode
            $level = $( if ( $code -eq 2 ) { 'OK' } else { 'WARN' } )
            $word  = switch ( $code ) { 2 { 'installed' } 3 { 'installed with errors' } 4 { 'FAILED' } 5 { 'aborted' } default { "result $code" } }
            Write-CPSLog "  $word : $( $toGet.Item( $i ).Title )" -Level $level
        }
        if ( $res.RebootRequired ) { Write-CPSLog 'A restart is needed to finish the driver install' -Level 'INFO' }
    } catch {
        Write-CPSLog "Windows Update driver search failed - $( $_.Exception.Message )" -Level 'WARN'
    }
}


function Install-CPSHPDrivers {
    <#
        .SYNOPSIS
        The HP half of the "HP and Lenovo drivers" tick box, and of menu option D. See the top of this file.

        .PARAMETER ListOnly
        Only work out what this laptop is missing and log it. Installs
        nothing and downloads only HP's list for this model.

        .OUTPUTS
        @{ Code = HPIA exit code; Count = drivers recommended }
    #>
    [CmdletBinding()]
    param( [switch] $ListOnly )

    $cfg = $script:CPSConfigCache
    if ( $cfg -and $cfg.ContainsKey( 'HPDrivers' ) -and -not $cfg.HPDrivers ) {
        Write-CPSLog 'HP drivers are turned off (HPDrivers = $false in the settings)' -Level 'SKIP'
        return
    }

    $hw = Get-CPSHardwareInfo
    Write-CPSLog "This laptop: $( $hw.Manufacturer ) $( $hw.Model ) (platform $( $hw.PlatformId ))" -Level 'INFO'
    if ( -not $hw.IsHP ) {
        Write-CPSLog 'Not an HP - nothing to do' -Level 'SKIP'
        return
    }
    Add-CPSHPModelToStick -Hardware $hw

    $timeoutMinutes = 45
    if ( $cfg -and $cfg.HPDriversTimeoutMinutes ) { $timeoutMinutes = [int] $cfg.HPDriversTimeoutMinutes }
    $category = 'Drivers'
    if ( $cfg -and $cfg.HPDriversCategory ) { $category = [string] $cfg.HPDriversCategory }

    $testTimeout = 5
    if ( $cfg -and $cfg.OnlineTestTimeoutSeconds ) { $testTimeout = [int] $cfg.OnlineTestTimeoutSeconds }
    $online = Test-CPSInternet -TimeoutSeconds $testTimeout
    if ( -not $online ) {
        Write-CPSLog 'No internet, and HP Image Assistant needs it to work out which drivers this model needs' -Level 'WARN'
        Write-CPSLog '  connect the laptop to Wi-Fi, then run CPS MENU and tick only "HP and Lenovo drivers"' -Level 'INFO'
        throw 'no internet - HP drivers not installed'
    }

    # --- Local working folders on the laptop ---------------------------------
    $work    = Join-Path $env:ProgramData 'CPS\HPIA'
    $tool    = Join-Path $work 'Tool'
    $extract = Join-Path $work 'Extract'
    $logRoot = 'C:\CPS\Logs'
    if ( $cfg -and $cfg.LogDir ) { $logRoot = $cfg.LogDir }
    $report  = Join-Path $logRoot ( 'HPIA_' + ( Get-Date -Format 'yyyy-MM-dd_HH-mm-ss' ) )
    foreach ( $d in @( $work, $extract, $report ) ) { [void] [System.IO.Directory]::CreateDirectory( $d ) }

    # --- 1. Find HPIA --------------------------------------------------------
    $pkg = Find-CPSHPIAPackage
    if ( $pkg ) {
        Write-CPSLog "Using $( Split-Path -Leaf $pkg ) from the USB" -Level 'INFO'
    } else {
        Write-CPSLog 'HP Image Assistant is not on the USB (menu option 3 puts it there) - fetching it from HP' -Level 'WARN'
        $latest = Get-CPSHPIALatestUrl
        $pkg = Join-Path $work ( Split-Path -Leaf $latest.Url )
        $r = Save-CPSDownload -Url $latest.Url -Destination $pkg -DisplayName 'HP Image Assistant'
        if ( -not $r.Success ) { throw "could not download HP Image Assistant - $( $r.Error )" }
    }

    # --- 2. Unpack it onto this laptop ---------------------------------------
    if ( Test-Path -LiteralPath $tool ) { Remove-Item -LiteralPath $tool -Recurse -Force -ErrorAction SilentlyContinue }
    $p = Start-Process -FilePath $pkg -ArgumentList @( '/s', '/e', '/f', "`"$tool`"" ) -PassThru -WindowStyle 'Hidden'
    if ( -not $p.WaitForExit( 300000 ) ) { try { $p.Kill() } catch { } }
    $exe = Get-ChildItem -LiteralPath $tool -Filter 'HPImageAssistant.exe' -File -Recurse -ErrorAction SilentlyContinue |
           Select-Object -First 1
    if ( -not $exe ) { throw "could not unpack HP Image Assistant from $( Split-Path -Leaf $pkg )" }

    # --- 3. Where to keep the driver packs -----------------------------------
    # On the USB if we can, so the next build of this model reuses them.
    $cache = $null
    if ( $hw.PlatformId ) {
        $stickCache = Join-Path $script:HPDir "SoftPaqs\$( $hw.PlatformId )"
        if ( Test-CPSFolderWritable -Path $stickCache ) { $cache = $stickCache }
    }
    if ( $cache ) {
        $have = @( Get-ChildItem -LiteralPath $cache -Filter 'sp*.exe' -File -ErrorAction SilentlyContinue ).Count
        Write-CPSLog "Driver packs are kept on the USB in Software\HP\SoftPaqs\$( $hw.PlatformId ) ($have already there)" -Level 'INFO'
    } else {
        $cache = Join-Path $work 'SoftPaqs'
        [void] [System.IO.Directory]::CreateDirectory( $cache )
        Write-CPSLog 'The USB is not writable, so driver packs go on the laptop and will be downloaded again next time' -Level 'INFO'
    }

    # Fast method: HPIA works from a copy on the laptop's own disk. It unpacks
    # each pack next to where it was downloaded, which is slow on a USB stick.
    $keepIn = $null
    if ( $stickCache -and $cache -eq $stickCache -and -not $ListOnly -and
         ( Get-Command 'Test-CPSFastDrivers' -ErrorAction SilentlyContinue ) -and ( Test-CPSFastDrivers ) ) {
        $keepIn = $stickCache
        $cache  = Join-Path $work 'SoftPaqs'
        $clock  = [System.Diagnostics.Stopwatch]::StartNew()
        $n = Copy-CPSNewFiles -From $keepIn -To $cache
        Write-CPSLog "Fast drivers: copied $n saved file(s) to this laptop in $( [int] $clock.Elapsed.TotalSeconds ) seconds" -Level 'INFO'
    }

    # --- 4. Run it -----------------------------------------------------------
    if ( -not $ListOnly ) { Invoke-CPSSoundSnapshot -Stage 'hp-before' }
    $hpiaArgs = @(
        '/Operation:Analyze'
        "/Action:$( if ( $ListOnly ) { 'List' } else { 'Install' } )"
        "/Category:$category"
        '/Selection:All'
        '/Silent'
        '/Debug'
        "/ReportFolder:`"$report`""
        "/LogFolder:`"$report`""
        "/SoftpaqDownloadFolder:`"$cache`""
        "/SoftpaqExtractFolder:`"$extract`""
    )
    if ( $ListOnly ) {
        Write-CPSLog "Asking HP Image Assistant what this laptop is missing ($category). A minute or two..." -Level 'INFO'
    } else {
        Write-CPSLog "Running HP Image Assistant ($category). This usually takes 5-20 minutes..." -Level 'INFO'
    }
    $started = Get-Date
    $p = Start-Process -FilePath $exe.FullName -ArgumentList $hpiaArgs -PassThru -WindowStyle 'Hidden'
    # Touch .Handle so ExitCode is still readable after the process ends.
    $null = $p.Handle
    $finished = $p.WaitForExit( $timeoutMinutes * 60 * 1000 )
    if ( -not $finished ) { try { $p.Kill() } catch { } }
    if ( $keepIn ) {
        $n = Copy-CPSNewFiles -From $cache -To $keepIn -Filter 'sp*.exe'
        if ( $n -gt 0 ) { Write-CPSLog "Saved $n new driver pack(s) on the USB for the next build of this model" -Level 'INFO' }
        Remove-Item -LiteralPath $cache -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ( -not $finished ) {
        Write-CPSLog "HP Image Assistant was still running after $timeoutMinutes minutes and was stopped" -Level 'FAIL'
        Write-CPSLog "  its log is in $report" -Level 'INFO'
        Write-CPSDriverHealth
        throw "HP Image Assistant timed out"
    }
    $code = $p.ExitCode
    $mins = [math]::Round( ( ( Get-Date ) - $started ).TotalMinutes, 1 )

    $meaning = $script:HPIAExitCodes[ [int] $code ]
    if ( -not $meaning ) { $meaning = @{ Level = 'WARN'; Text = "finished with code $code" } }
    Write-CPSLog "HP Image Assistant: $( $meaning.Text ) (code $code, $mins min)" -Level $meaning.Level

    # --- 5. What it did ------------------------------------------------------
    $count = Write-CPSHPIAReport -ReportFolder $report

    if ( $code -eq 4096 ) {
        Install-CPSWindowsUpdateDrivers -ListOnly:$ListOnly
    }

    if ( -not $ListOnly ) {
        Invoke-CPSSoundSnapshot -Stage 'hp-after'
        Install-CPSHPAudioSoftPaq -Hardware $hw
        Invoke-CPSSoundSnapshot -Stage 'hp-audio'
        Reset-CPSAudioServices
        Install-CPSSoundDiag
    }
    Write-CPSDriverHealth
    Write-CPSLog "Full HP Image Assistant report and log: $report" -Level 'INFO'

    # Tidy up the unpacked copies; the cache on the USB stays.
    Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue

    if ( $meaning.Level -eq 'FAIL' ) { throw $meaning.Text }
    return @{ Code = [int] $code; Count = [int] $count }
}


function Write-CPSHPIAReport {
    <#
        .SYNOPSIS
        Logs each driver HPIA recommended and whether it went on, from the
        JSON report it writes. Best effort - the full report stays in the log
        folder regardless.
    #>
    param( [string] $ReportFolder )

    $json = Get-ChildItem -LiteralPath $ReportFolder -Filter '*.json' -File -Recurse -ErrorAction SilentlyContinue |
            Sort-Object -Property 'Length' -Descending | Select-Object -First 1
    if ( -not $json ) { return 0 }
    $recs = @()
    try {
        $data = Get-Content -LiteralPath $json.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        $recs = @( $data.HPIA.Recommendations | Where-Object { $_ } )
        if ( $recs.Count -eq 0 ) { return 0 }
        foreach ( $r in $recs ) {
            $status = "$( $r.RecommendationValue )"
            if ( $r.Remediation -and $r.Remediation.Status ) { $status = "$( $r.Remediation.Status )" }
            $name = "$( $r.Name )"
            if ( -not $name -and $r.Solution -and $r.Solution.Softpaq ) { $name = "$( $r.Solution.Softpaq.Name )" }
            $ver  = ''
            if ( $r.ReferenceVersion ) { $ver = "$( $r.ReferenceVersion )" }
            if ( $r.SoftPaqId )        { $ver = "$ver ($( $r.SoftPaqId ))".Trim() }
            if ( -not $ver -and $r.Solution -and $r.Solution.Softpaq ) { $ver = "$( $r.Solution.Softpaq.Version ) ($( $r.Solution.Softpaq.Id ))" }
            $level = $( if ( $status -match 'fail|error' ) { 'WARN' } else { 'INFO' } )
            Write-CPSLog "  $name $ver - $status" -Level $level
        }
    } catch {
        Write-CPSLog "Could not read the HPIA report - $( $_.Exception.Message )" -Level 'INFO'
    }
    return $recs.Count
}


# ===========================================================================
# DRIVERS ALREADY SAVED ON THE STICK - OFFLINE, INCLUDING WI-FI
# ===========================================================================
# A fresh Windows install on a ProBook 4 G1ah has no Wi-Fi driver, and HPIA
# needs the internet, so the first build of a model has to be online some
# other way (network cable, or a phone's USB tethering). That build's HPIA
# run saves every driver it downloads on the stick, in
# Software\HP\SoftPaqs\<platform>\.
#
# From then on, a build that starts with no internet installs those saved
# drivers first - Wi-Fi included - straight from the stick. The Wi-Fi step
# then connects and HPIA runs as normal.

function Install-CPSHPCachedDrivers {
    <#
        .SYNOPSIS
        The HP half of the "Drivers saved on this stick" tick box. Unpacks each SoftPaq
        HPIA saved for this model and installs its drivers with pnputil.
        Only does anything when there is no internet (with internet, HPIA
        installs them a step later anyway).
    #>
    [CmdletBinding()]
    param( [switch] $EvenIfOnline )

    $hw = Get-CPSHardwareInfo
    if ( -not $hw.IsHP ) {
        Write-CPSLog "Not an HP ($( $hw.Manufacturer ) $( $hw.Model )) - nothing to do" -Level 'SKIP'
        return
    }

    if ( -not $EvenIfOnline ) {
        $testTimeout = 5
        if ( $script:CPSConfigCache -and $script:CPSConfigCache.OnlineTestTimeoutSeconds ) { $testTimeout = [int] $script:CPSConfigCache.OnlineTestTimeoutSeconds }
        if ( Test-CPSInternet -TimeoutSeconds $testTimeout ) {
            Write-CPSLog 'Already online - HP Image Assistant will install the drivers in a moment' -Level 'SKIP'
            return
        }
    }

    $cache = $null
    if ( $hw.PlatformId ) { $cache = Join-Path $script:HPDir "SoftPaqs\$( $hw.PlatformId )" }
    $paqs = @()
    if ( $cache -and ( Test-Path -LiteralPath $cache ) ) {
        $paqs = @( Get-ChildItem -LiteralPath $cache -Filter 'sp*.exe' -File -ErrorAction SilentlyContinue )
    }
    if ( $paqs.Count -eq 0 ) {
        Write-CPSLog "No drivers saved on this stick for $( $hw.Model ) (platform $( $hw.PlatformId )) yet" -Level 'WARN'
        Write-CPSLog '  if Wi-Fi does not work: connect a network cable or a phone (USB tethering) for this build.' -Level 'INFO'
        Write-CPSLog '  HP Image Assistant then saves the drivers on the stick, and the next build of this model will not need it.' -Level 'INFO'
        return
    }

    # Fast method: only the drivers for this laptop, and only if Windows Setup
    # did not already put them on.
    if ( ( Get-Command 'Test-CPSFastDrivers' -ErrorAction SilentlyContinue ) -and ( Test-CPSFastDrivers ) ) {
        $r = Install-CPSSavedPackages -Hardware $hw -WorkDir ( Join-Path $env:ProgramData 'CPS\HPIA\Offline' )
        Write-CPSLog "Saved drivers: $( $r.Added ) installed, $( $r.Already ) already there, $( $r.Failed ) failed" -Level $( if ( $r.Failed ) { 'WARN' } else { 'OK' } )
        return
    }

    Write-CPSLog "Installing $( $paqs.Count ) driver package(s) saved on the stick for $( $hw.Model ). A few minutes..." -Level 'INFO'
    $work = Join-Path $env:ProgramData 'CPS\HPIA\Offline'
    if ( Test-Path -LiteralPath $work ) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    [void] [System.IO.Directory]::CreateDirectory( $work )

    # Unpack them all, then install every driver in one pnputil pass.
    foreach ( $sp in $paqs ) {
        $dest = Join-Path $work $sp.BaseName
        $p = Start-Process -FilePath $sp.FullName -ArgumentList @( '/s', '/e', '/f', "`"$dest`"" ) -PassThru -WindowStyle 'Hidden'
        if ( -not $p.WaitForExit( 300000 ) ) { try { $p.Kill() } catch { } }
    }
    $infCount = @( Get-ChildItem -LiteralPath $work -Filter '*.inf' -File -Recurse -ErrorAction SilentlyContinue ).Count
    if ( $infCount -eq 0 ) {
        Write-CPSLog 'The saved packages held no drivers that can be installed this way' -Level 'WARN'
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        return
    }

    $log = Join-Path $env:TEMP 'cps-pnputil.log'
    $p = Start-Process -FilePath 'pnputil.exe' -ArgumentList @( '/add-driver', "`"$work\*.inf`"", '/subdirs', '/install' ) `
                       -PassThru -WindowStyle 'Hidden' -RedirectStandardOutput $log
    $null = $p.Handle
    if ( -not $p.WaitForExit( 30 * 60 * 1000 ) ) {
        try { $p.Kill() } catch { }
        Write-CPSLog 'Installing the saved drivers took over 30 minutes and was stopped' -Level 'WARN'
    }
    $code = $p.ExitCode

    $text = ''
    try { $text = Get-Content -LiteralPath $log -Raw -ErrorAction Stop } catch { }
    Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
    $summary = [regex]::Match( $text, '(?ims)Total driver packages:.*' ).Value.Trim()
    if ( $summary ) { foreach ( $line in $summary -split "`r?`n" ) { if ( $line.Trim() ) { Write-CPSLog "  $( $line.Trim() )" -Level 'INFO' } } }

    # 0 done, 3010 done but restart needed, 259 nothing new to install.
    switch ( $code ) {
        0       { Write-CPSLog 'Saved drivers installed' -Level 'OK' }
        3010    { Write-CPSLog 'Saved drivers installed - a restart is needed to finish' -Level 'OK' }
        259     { Write-CPSLog 'This laptop already had every saved driver' -Level 'OK' }
        default { Write-CPSLog "pnputil finished with code $code - some drivers may not have gone on (see C:\Windows\INF\setupapi.dev.log)" -Level 'WARN' }
    }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue

    # Give a newly installed Wi-Fi adapter a moment to appear before the
    # Wi-Fi step looks for it.
    for ( $i = 0; $i -lt 10; $i++ ) {
        if ( Get-Command 'Test-CPSWifiAvailable' -ErrorAction SilentlyContinue ) {
            if ( Test-CPSWifiAvailable ) { Write-CPSLog 'Wi-Fi adapter is working' -Level 'OK'; return }
        }
        Start-Sleep -Seconds 2
    }
    Write-CPSLog 'Still no Wi-Fi adapter - the saved drivers did not include one for this laptop' -Level 'WARN'
}


# ===========================================================================
# WI-FI AND NETWORK DRIVERS FOR WINDOWS SETUP ($WinPEDriver$)
# ===========================================================================
# Windows Setup looks for a folder called $WinPEDriver$ at the root of the
# stick and installs any driver in it that matches the laptop. Putting the
# Wi-Fi and network drivers there means a fresh install has Wi-Fi from its
# first boot, even on a model built for the first time.
#
# Menu option 3 fills it. For each HP model - those in the HPModels setting
# (menu option 6, "Laptop models"), plus any model HPIA has already saved
# drivers for on this stick - it reads
# HP's own driver list for that model and downloads just the current
# Wi-Fi and Ethernet drivers (tens of MB, not the 1.2 GB driver pack), into
# $WinPEDriver$\HP <model>\<softpaq>\.

function Get-CPSStickRoot {
    <# The root of the stick (where autounattend.xml lives), or $null if the kit is not at the top of a drive. #>
    $parent = Split-Path -Parent $script:CPSRoot
    $root   = [System.IO.Path]::GetPathRoot( $script:CPSRoot )
    if ( $parent -and $root -and ( $parent.TrimEnd( '\' ) -eq $root.TrimEnd( '\' ) ) ) { return $root }
    return $null
}


function Expand-CPSCabXml {
    <#
        .SYNOPSIS
        Unpacks a .cab and returns the XML file inside it. HP's lists are LZX
        cabs; expand.exe usually does it, with extrac32.exe and Windows'
        own cab folder view as fall-backs. Throws, with what each one said,
        if none of them works.
    #>
    param( [string] $Cab, [string] $Destination )

    $tried = @()
    $sys   = Join-Path $env:SystemRoot 'System32'
    $find  = { Get-ChildItem -LiteralPath $Destination -Filter '*.xml' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 }

    $size = 0
    try { $size = ( Get-Item -LiteralPath $Cab -ErrorAction Stop ).Length } catch { }
    $head = ''
    try { $b = [System.IO.File]::ReadAllBytes( $Cab ); $head = [System.Text.Encoding]::ASCII.GetString( $b, 0, [Math]::Min( 4, $b.Length ) ) } catch { }
    if ( $head -ne 'MSCF' ) { throw "the driver list downloaded is not a cab ($size bytes)" }

    # 1. expand.exe
    [void] [System.IO.Directory]::CreateDirectory( $Destination )
    try {
        $out = & ( Join-Path $sys 'expand.exe' ) $Cab '-F:*' $Destination 2>&1 | Out-String
        $f = & $find
        if ( $f ) { return $f }
        $tried += "expand.exe (exit $LASTEXITCODE): $( ( $out -replace '\s+', ' ' ).Trim() )"
    } catch { $tried += "expand.exe: $( $_.Exception.Message )" }

    # 2. extrac32.exe
    try {
        $out = & ( Join-Path $sys 'extrac32.exe' ) '/Y' '/E' '/L' $Destination $Cab 2>&1 | Out-String
        $f = & $find
        if ( $f ) { return $f }
        $tried += "extrac32.exe (exit $LASTEXITCODE)"
    } catch { $tried += "extrac32.exe: $( $_.Exception.Message )" }

    # 3. Explorer's cab view
    try {
        $shell = New-Object -ComObject 'Shell.Application'
        $src = $shell.NameSpace( $Cab )
        $dst = $shell.NameSpace( $Destination )
        if ( $src -and $dst ) {
            $dst.CopyHere( $src.Items(), 0x614 )
            for ( $i = 0; $i -lt 30; $i++ ) {
                $f = & $find
                if ( $f ) { return $f }
                Start-Sleep -Seconds 1
            }
        }
        $tried += 'Shell.Application: no file'
    } catch { $tried += "Shell.Application: $( $_.Exception.Message )" }

    throw "the driver list did not unpack ($size bytes; $( $tried -join ' | ' ))"
}


function Get-CPSHPNetworkSoftPaqs {
    <#
        .SYNOPSIS
        The current Wi-Fi and Ethernet driver SoftPaqs for one platform.
    #>
    [CmdletBinding()]
    param( [Parameter(Mandatory)] [string] $PlatformId )
    Get-CPSHPSoftPaqs -PlatformId $PlatformId -Category 'Driver - Network' -NamePattern 'Wireless LAN|WLAN|Wi-?Fi|Ethernet Controller'
}


function Get-CPSHPSoftPaqs {
    <#
        .SYNOPSIS
        Reads HP's reference list for one platform and returns its current
        SoftPaqs in one category: @( @{ Id; Name; Version; Url; Sha256; Size } ).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $PlatformId,
        [Parameter(Mandatory)] [string] $Category,
        [string] $NamePattern = '.'
    )

    $plat = $PlatformId.Trim().ToLowerInvariant()
    $tmp  = Join-Path $env:TEMP ( 'cps-hpref-' + [guid]::NewGuid().ToString( 'N' ) )
    [void] [System.IO.Directory]::CreateDirectory( $tmp )
    try {
        # Newest Windows 11 release HP have a list for.
        $cab = Join-Path $tmp 'ref.cab'
        $got = $false
        foreach ( $rel in @( '26h2', '25h2', '24h2', '23h2' ) ) {
            $url = "https://hpia.hpcloud.hp.com/ref/$plat/${plat}_64_11.0.$rel.cab"
            try {
                Invoke-WebRequest -Uri $url -OutFile $cab -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
                $got = $true
                break
            } catch { }
        }
        if ( -not $got ) { throw "HP have no Windows 11 driver list for model $PlatformId" }

        $xmlFile = Expand-CPSCabXml -Cab $cab -Destination ( Join-Path $tmp 'x' )
        $xml = New-Object System.Xml.XmlDocument
        $xml.Load( $xmlFile.FullName )

        $out = @()
        # Solutions only - Solutions-Superseded holds the older versions.
        foreach ( $u in @( $xml.SelectNodes( '/ImagePal/Solutions/UpdateInfo' ) ) ) {
            if ( $u.Category -ne $Category ) { continue }
            if ( $u.Name -notmatch $NamePattern ) { continue }
            $link = "$( $u.Url )"
            if ( $link -notmatch '^https?://' ) { $link = "https://$link" }
            $out += @{ Id = "$( $u.Id )"; Name = "$( $u.Name )"; Version = "$( $u.Version )"; Url = $link; Sha256 = "$( $u.SHA256 )"; Size = [long] "0$( $u.Size )" }
        }
        return $out
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}


function Update-CPSWinPENetworkDrivers {
    <#
        .SYNOPSIS
        STAGE 1 (menu option 3). Keeps $WinPEDriver$ at the stick root stocked
        with the current Wi-Fi and Ethernet drivers for every known HP model.
        Returns summary hashtables for the refresh report.
    #>
    [CmdletBinding()]
    param( [switch] $Force )

    $root = Get-CPSStickRoot
    if ( -not $root ) {
        return @( @{ Name = 'Wi-Fi drivers for setup'; Result = 'skipped - the kit is not at the top of a USB stick'; Level = 'SKIP' } )
    }
    $winpe = Join-Path $root '$WinPEDriver$'

    # Models: the setting, plus every model HPIA has saved drivers for here.
    $models = @()
    if ( $script:CPSConfigCache ) { $models += @( Get-CPSHPModelList -Config $script:CPSConfigCache | ForEach-Object { $_.Id } ) }
    $models += @( Get-ChildItem -LiteralPath ( Join-Path $script:HPDir 'SoftPaqs' ) -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name } )
    $models = @( $models | Where-Object { "$_" -match '^[0-9A-Fa-f]{4}$' } | ForEach-Object { "$_".ToUpperInvariant() } | Sort-Object -Unique )
    if ( $models.Count -eq 0 ) { return @() }

    $out = @()
    foreach ( $m in $models ) {
        $label = "Wi-Fi drivers for setup ($m)"
        try {
            $paqs = @( Get-CPSHPNetworkSoftPaqs -PlatformId $m )
        } catch {
            $out += @{ Name = $label; Result = "$( $_.Exception.Message )"; Level = 'WARN' }
            continue
        }
        if ( $paqs.Count -eq 0 ) {
            $out += @{ Name = $label; Result = 'HP list no Wi-Fi or Ethernet drivers for this model'; Level = 'WARN' }
            continue
        }

        $dir = Join-Path $winpe "HP $m"
        [void] [System.IO.Directory]::CreateDirectory( $dir )
        $fetched = 0; $failed = @()
        foreach ( $sp in $paqs ) {
            $dest = Join-Path $dir $sp.Id
            if ( -not $Force -and ( Test-Path -LiteralPath ( Join-Path $dest 'cps-done.txt' ) ) ) { continue }

            $exe = Join-Path $env:TEMP "$( $sp.Id ).exe"
            $r = Save-CPSDownload -Url $sp.Url -Destination $exe -DisplayName $sp.Name
            if ( -not $r.Success ) { $failed += $sp.Name; continue }
            if ( $sp.Sha256 -and ( Get-FileHash -LiteralPath $exe -Algorithm 'SHA256' ).Hash -ne $sp.Sha256 ) {
                Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
                $failed += "$( $sp.Name ) (corrupt download)"
                continue
            }
            if ( Test-Path -LiteralPath $dest ) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue }
            $p = Start-Process -FilePath $exe -ArgumentList @( '/s', '/e', '/f', "`"$dest`"" ) -PassThru -WindowStyle 'Hidden'
            if ( -not $p.WaitForExit( 600000 ) ) { try { $p.Kill() } catch { } }
            Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue

            if ( @( Get-ChildItem -LiteralPath $dest -Filter '*.inf' -File -Recurse -ErrorAction SilentlyContinue ).Count -eq 0 ) {
                Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
                $failed += "$( $sp.Name ) (no driver inside)"
                continue
            }
            "$( $sp.Name ) - $( Get-Date -Format 'yyyy-MM-dd' )" | Set-Content -LiteralPath ( Join-Path $dest 'cps-done.txt' ) -Encoding 'UTF8'
            $fetched++
        }

        # Drop versions HP have since replaced, so Setup only sees current ones.
        $keep = @( $paqs | ForEach-Object { $_.Id } )
        Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $keep -notcontains $_.Name } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

        $names = ( $paqs | ForEach-Object { $_.Name } ) -join ', '
        if ( $failed.Count -gt 0 ) {
            $out += @{ Name = $label; Result = "not all fetched: $( $failed -join ', ' )"; Level = 'WARN' }
        } elseif ( $fetched -gt 0 ) {
            $out += @{ Name = $label; Result = "updated: $names"; Level = 'OK' }
        } else {
            $out += @{ Name = $label; Result = "already current: $names"; Level = 'SKIP' }
        }
    }
    return $out
}


function Add-CPSHPModelToStick {
    <#
        Adds this laptop's model to the stick's HPModels list (CPS-Local.ps1)
        if it is not there yet, so the next menu option 3 fetches its Wi-Fi
        driver for Windows Setup. Best effort: a read-only stick just skips it.
    #>
    param( [hashtable] $Hardware )
    if ( -not $Hardware.PlatformId -or "$( $Hardware.PlatformId )" -notmatch '^[0-9A-Fa-f]{4}$' ) { return }
    $id = "$( $Hardware.PlatformId )".ToUpperInvariant()
    $cfg = $script:CPSConfigCache
    if ( -not $cfg ) { return }
    $list = @( Get-CPSHPModelList -Config $cfg )
    if ( @( $list | Where-Object { $_.Id -eq $id } ).Count -gt 0 ) { return }

    $list += [ordered] @{ Id = $id; Name = "$( $Hardware.Model )" }
    $systemDir = Join-Path $script:CPSRoot 'System'
    try {
        if ( Set-CPSLocalSetting -SystemDir $systemDir -Key 'HPModels' -Value @( $list ) ) {
            $cfg.HPModels = @( $list )
            Write-CPSLog "New HP model - added $( $Hardware.Model ) ($id) to this stick's laptop models list. Run menu option 3 to fetch its Wi-Fi driver for Windows Setup." -Level 'INFO'
        }
    } catch { }
}

# ===========================================================================
# WHICHEVER MAKE THIS IS
# ===========================================================================
# What the build's tick boxes and menu option D call.

function Install-CPSLaptopDrivers {
    <# The drivers this laptop's maker recommends. Returns @{ Code; Count }, or nothing if there was nothing to do. #>
    param( [switch] $ListOnly )
    $hw = Get-CPSHardwareInfo
    if ( $hw.IsHP ) { return ( Install-CPSHPDrivers -ListOnly:$ListOnly ) }
    if ( $hw.IsLenovo -and ( Get-Command 'Install-CPSLenovoDrivers' -ErrorAction SilentlyContinue ) ) { return ( Install-CPSLenovoDrivers -ListOnly:$ListOnly ) }
    Write-CPSLog "Not an HP or a Lenovo ($( $hw.Manufacturer ) $( $hw.Model )) - Windows Update looks after its drivers" -Level 'SKIP'
}


function Install-CPSLaptopSavedDrivers {
    <# The drivers saved on this stick, for a laptop that is not online yet. #>
    param( [switch] $EvenIfOnline )
    $hw = Get-CPSHardwareInfo
    if ( $hw.IsHP ) { Install-CPSHPCachedDrivers -EvenIfOnline:$EvenIfOnline; return }
    if ( $hw.IsLenovo -and ( Get-Command 'Install-CPSLenovoCachedDrivers' -ErrorAction SilentlyContinue ) ) { Install-CPSLenovoCachedDrivers -EvenIfOnline:$EvenIfOnline; return }
    Write-CPSLog "Not an HP or a Lenovo ($( $hw.Manufacturer ) $( $hw.Model )) - nothing to do" -Level 'SKIP'
}
