<#
    CPS-Drivers.ps1
    ---------------
    Hardware drivers. At the moment that means HP laptops, using HP Image
    Assistant (HPIA), HP's own tool for working out exactly which drivers a
    particular model needs and installing them silently.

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
    Called from the "HP drivers" tick box in the deployment window. On a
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
    run the build again, or tick only "HP drivers", once the laptop is online.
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
$script:HPIADir = Join-Path $script:HPDir 'HPIA'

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
        Who made this machine, which model it is, and HP's 4-character
        platform ID (the motherboard product code HP key everything on).
    #>
    [CmdletBinding()]
    param()

    $info = @{ Manufacturer = ''; Model = ''; PlatformId = ''; IsHP = $false }
    try {
        $cs = Get-CimInstance -ClassName 'Win32_ComputerSystem' -ErrorAction Stop
        $info.Manufacturer = "$( $cs.Manufacturer )".Trim()
        $info.Model        = "$( $cs.Model )".Trim()
    } catch { }
    try {
        $bb = Get-CimInstance -ClassName 'Win32_BaseBoard' -ErrorAction Stop
        $info.PlatformId = "$( $bb.Product )".Trim()
    } catch { }

    $info.IsHP = ( $info.Manufacturer -match '^(HP|Hewlett[- ]Packard)' )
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

    Write-CPSLog 'Asking Windows Update for drivers for this laptop instead (can take a few minutes)...' -Level 'INFO'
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
            if ( -not $u.EulaAccepted ) { try { $u.AcceptEula() } catch { } }
            [void] $toGet.Add( $u )
            Write-CPSLog "  found: $( $u.Title )" -Level 'INFO'
        }
        if ( $ListOnly ) { return }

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
        The "HP drivers" tick box, and menu option D. See the top of this file.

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

    $timeoutMinutes = 45
    if ( $cfg -and $cfg.HPDriversTimeoutMinutes ) { $timeoutMinutes = [int] $cfg.HPDriversTimeoutMinutes }
    $category = 'Drivers'
    if ( $cfg -and $cfg.HPDriversCategory ) { $category = [string] $cfg.HPDriversCategory }

    $testTimeout = 5
    if ( $cfg -and $cfg.OnlineTestTimeoutSeconds ) { $testTimeout = [int] $cfg.OnlineTestTimeoutSeconds }
    $online = Test-CPSInternet -TimeoutSeconds $testTimeout
    if ( -not $online ) {
        Write-CPSLog 'No internet, and HP Image Assistant needs it to work out which drivers this model needs' -Level 'WARN'
        Write-CPSLog '  connect the laptop to Wi-Fi, then run CPS MENU and tick only "HP drivers"' -Level 'INFO'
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

    # --- 4. Run it -----------------------------------------------------------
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
    if ( -not $p.WaitForExit( $timeoutMinutes * 60 * 1000 ) ) {
        try { $p.Kill() } catch { }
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

    if ( -not $ListOnly ) { Reset-CPSAudioServices }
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
# HP DRIVER PACKS - OFFLINE DRIVERS, INCLUDING WI-FI
# ===========================================================================
# HPIA needs the internet, but a fresh Windows install on a ProBook 4 G1ah has
# no Wi-Fi driver, so it cannot get online to fetch one. HP publish a "driver
# pack" per model: every driver for it, as plain INF files. Menu option 3
# downloads the pack for each model in HPDriverPackPlatforms and unpacks it
# onto the stick; the first step of a build installs it with pnputil, with no
# internet needed. Wi-Fi then works, and HPIA tops up anything newer.
#
# Packs are big (about 1.2 GB download, a few GB unpacked), so only the models
# listed are fetched. A model is identified by HP's 4-character platform ID,
# which the build log prints ("platform 8DF7").

$script:HPDriverPackCatalogUrl = 'https://hpia.hpcloud.hp.com/downloads/driverpackcatalog/HPClientDriverPackCatalog.cab'
$script:HPDriverPackDir        = Join-Path $script:HPDir 'DriverPacks'


function Get-CPSHPDriverPackInfo {
    <#
        .SYNOPSIS
        Looks up the newest Windows 11 driver pack for one HP platform ID in
        HP's driver pack catalogue. Returns @{ Id; Name; Url; Size; SHA256; OS }
        or $null.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [xml] $Catalog,
        [Parameter(Mandatory)] [string] $PlatformId
    )

    $root  = $Catalog.SelectSingleNode( '//HPClientDriverPackCatalog' )
    $want  = $PlatformId.Trim().ToUpperInvariant()
    $packs = @( $root.ProductOSDriverPackList.ProductOSDriverPack | Where-Object {
                    $_.Architecture -eq '64-bit' -and
                    $_.OSName -like 'Windows 11*' -and
                    ( @( "$( $_.SystemId )".Split( ',' ) | ForEach-Object { $_.Trim().ToUpperInvariant() } ) -contains $want )
                } )
    if ( $packs.Count -eq 0 ) { return $null }

    # "Windows 11 64-bit, 25H2" - the release names sort correctly as text.
    $best = $packs | Sort-Object -Property 'OSName' -Descending | Select-Object -First 1
    $sp = @( $root.SoftPaqList.SoftPaq | Where-Object { $_.Id -eq $best.SoftPaqId } ) | Select-Object -First 1
    if ( -not $sp ) { return $null }

    return @{
        Id     = "$( $sp.Id )"
        Name   = "$( $sp.Name )"
        Url    = "$( $sp.Url )"
        Size   = [long] $sp.Size
        SHA256 = "$( $sp.SHA256 )"
        OS     = "$( $best.OSName )"
        Model  = "$( $best.SystemName )"
    }
}


function Get-CPSHPDriverPackCatalog {
    <# Downloads and unpacks HP's driver pack catalogue. Returns [xml] or throws. #>
    $tmp = Join-Path $env:TEMP ( 'cps-hpdp-' + [guid]::NewGuid().ToString( 'N' ) )
    [void] [System.IO.Directory]::CreateDirectory( $tmp )
    try {
        $cab = Join-Path $tmp 'catalog.cab'
        Invoke-WebRequest -Uri $script:HPDriverPackCatalogUrl -OutFile $cab -UseBasicParsing -TimeoutSec 120 -ErrorAction Stop
        $null = & expand.exe "$cab" '-F:*' "$tmp" 2>&1
        $xmlFile = Get-ChildItem -LiteralPath $tmp -Filter '*.xml' -File | Select-Object -First 1
        if ( -not $xmlFile ) { throw 'the catalogue did not unpack' }
        $xml = New-Object System.Xml.XmlDocument
        $xml.Load( $xmlFile.FullName )
        return $xml
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}


function Update-CPSHPDriverPacksOnStick {
    <#
        .SYNOPSIS
        STAGE 1 (menu option 3). Makes sure Software\HP\DriverPacks\<platform>\
        holds the current driver pack for every platform in
        HPDriverPackPlatforms. Returns summary hashtables for the report.
    #>
    [CmdletBinding()]
    param(
        [string[]] $Platforms = @(),
        [switch] $Force
    )

    $out = @()
    $Platforms = @( $Platforms | Where-Object { $_ } | ForEach-Object { "$_".Trim().ToUpperInvariant() } | Sort-Object -Unique )
    if ( $Platforms.Count -eq 0 ) { return $out }

    try {
        $catalog = Get-CPSHPDriverPackCatalog
    } catch {
        return @( @{ Name = 'HP driver packs'; Result = "could not get HP's list - $( $_.Exception.Message )"; Level = 'WARN' } )
    }

    foreach ( $plat in $Platforms ) {
        $label = "HP driver pack $plat"
        $info  = Get-CPSHPDriverPackInfo -Catalog $catalog -PlatformId $plat
        if ( -not $info ) {
            $out += @{ Name = $label; Result = 'HP have no Windows 11 driver pack for this model'; Level = 'WARN' }
            continue
        }

        $dest   = Join-Path $script:HPDriverPackDir $plat
        $marker = Join-Path $dest 'cps-driverpack.json'
        if ( -not $Force -and ( Test-Path -LiteralPath $marker ) ) {
            try {
                $have = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
                if ( $have.Id -eq $info.Id ) {
                    $out += @{ Name = $label; Result = "already current ($( $info.Id ), $( $info.OS ))"; Level = 'SKIP' }
                    continue
                }
            } catch { }
        }

        Write-Host "     $label - $( $info.Name ), $( Format-CPSBytes $info.Size ). This takes a while." -ForegroundColor 'Gray'

        # Download to the PC's own disk first, check it, then unpack onto the stick.
        $exe = Join-Path $env:TEMP "$( $info.Id ).exe"
        $r = Save-CPSDownload -Url $info.Url -Destination $exe -DisplayName $info.Name
        if ( -not $r.Success ) {
            $out += @{ Name = $label; Result = "download failed - $( $r.Error )"; Level = 'WARN' }
            continue
        }
        if ( $info.SHA256 ) {
            $hash = ( Get-FileHash -LiteralPath $exe -Algorithm 'SHA256' ).Hash
            if ( $hash -ne $info.SHA256 ) {
                Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
                $out += @{ Name = $label; Result = 'download was corrupt (checksum did not match) - try again'; Level = 'WARN' }
                continue
            }
        }

        $partial = "$dest.partial"
        if ( Test-Path -LiteralPath $partial ) { Remove-Item -LiteralPath $partial -Recurse -Force -ErrorAction SilentlyContinue }
        Write-Host '     Unpacking onto the stick...' -ForegroundColor 'Gray'
        $p = Start-Process -FilePath $exe -ArgumentList @( '/s', '/e', '/f', "`"$partial`"" ) -PassThru -WindowStyle 'Hidden'
        $null = $p.Handle
        if ( -not $p.WaitForExit( 60 * 60 * 1000 ) ) { try { $p.Kill() } catch { } }
        Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue

        $infs = @( Get-ChildItem -LiteralPath $partial -Filter '*.inf' -File -Recurse -ErrorAction SilentlyContinue )
        if ( $infs.Count -eq 0 ) {
            Remove-Item -LiteralPath $partial -Recurse -Force -ErrorAction SilentlyContinue
            $out += @{ Name = $label; Result = 'could not unpack it (is the stick full?)'; Level = 'WARN' }
            continue
        }

        @{ Id = $info.Id; Name = $info.Name; Model = $info.Model; OS = $info.OS; Fetched = ( Get-Date -Format 'yyyy-MM-dd' ) } |
            ConvertTo-Json | Set-Content -LiteralPath ( Join-Path $partial 'cps-driverpack.json' ) -Encoding 'UTF8'

        if ( Test-Path -LiteralPath $dest ) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue }
        Rename-Item -LiteralPath $partial -NewName ( Split-Path -Leaf $dest )
        $out += @{ Name = $label; Result = "cached $( $info.Id ) ($( $info.OS ), $( $infs.Count ) drivers)"; Level = 'OK' }
    }
    return $out
}


function Install-CPSHPDriverPack {
    <#
        .SYNOPSIS
        The "HP drivers from this stick" tick box. Installs this model's
        driver pack from the stick with pnputil. Needs no internet - this is
        what gets Wi-Fi working on a fresh build.
    #>
    [CmdletBinding()]
    param()

    $hw = Get-CPSHardwareInfo
    if ( -not $hw.IsHP ) {
        Write-CPSLog "Not an HP ($( $hw.Manufacturer ) $( $hw.Model )) - nothing to do" -Level 'SKIP'
        return
    }
    Write-CPSLog "This laptop: $( $hw.Model ) (platform $( $hw.PlatformId ))" -Level 'INFO'

    $dir = $null
    if ( $hw.PlatformId ) { $dir = Join-Path $script:HPDriverPackDir $hw.PlatformId.ToUpperInvariant() }
    if ( -not $dir -or -not ( Test-Path -LiteralPath $dir ) ) {
        Write-CPSLog "No driver pack for platform $( $hw.PlatformId ) on this stick - Wi-Fi may not work until HP drivers are installed online" -Level 'WARN'
        Write-CPSLog "  to fix: add '$( $hw.PlatformId )' to HPDriverPackPlatforms (CPS-Config.ps1) and run menu option 3" -Level 'INFO'
        return
    }

    $label = Split-Path -Leaf $dir
    $marker = Join-Path $dir 'cps-driverpack.json'
    if ( Test-Path -LiteralPath $marker ) {
        try { $m = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json; $label = "$( $m.Name ) ($( $m.Id ))" } catch { }
    }
    Write-CPSLog "Installing $label from the stick. A few minutes..." -Level 'INFO'

    $log = Join-Path $env:TEMP 'cps-pnputil.log'
    $p = Start-Process -FilePath 'pnputil.exe' -ArgumentList @( '/add-driver', "`"$dir\*.inf`"", '/subdirs', '/install' ) `
                       -PassThru -WindowStyle 'Hidden' -RedirectStandardOutput $log
    $null = $p.Handle
    if ( -not $p.WaitForExit( 30 * 60 * 1000 ) ) {
        try { $p.Kill() } catch { }
        throw 'installing the driver pack took over 30 minutes and was stopped'
    }
    $code = $p.ExitCode

    $text = ''
    try { $text = Get-Content -LiteralPath $log -Raw -ErrorAction Stop } catch { }
    Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
    $summary = [regex]::Match( $text, '(?ims)Total driver packages:.*' ).Value.Trim()
    if ( $summary ) { foreach ( $line in $summary -split "`r?`n" ) { if ( $line.Trim() ) { Write-CPSLog "  $( $line.Trim() )" -Level 'INFO' } } }

    # 0 done, 3010 done but restart needed, 259 nothing new to install.
    switch ( $code ) {
        0       { Write-CPSLog 'Driver pack installed' -Level 'OK' }
        3010    { Write-CPSLog 'Driver pack installed - a restart is needed to finish' -Level 'OK' }
        259     { Write-CPSLog 'This laptop already had every driver in the pack' -Level 'OK' }
        default { Write-CPSLog "pnputil finished with code $code - some drivers may not have gone on (see C:\Windows\INF\setupapi.dev.log)" -Level 'WARN' }
    }

    # Give a newly installed Wi-Fi adapter a moment to appear before the
    # Wi-Fi step looks for it.
    for ( $i = 0; $i -lt 10; $i++ ) {
        if ( Get-Command 'Test-CPSWifiAvailable' -ErrorAction SilentlyContinue ) {
            if ( Test-CPSWifiAvailable ) { Write-CPSLog 'Wi-Fi adapter is working' -Level 'OK'; break }
        }
        Start-Sleep -Seconds 2
    }
}
