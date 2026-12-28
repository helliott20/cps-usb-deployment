<#
    CPS-Lenovo.ps1
    --------------
    Drivers for Lenovo laptops, the way CPS-Drivers.ps1 does HP's.

    THE TOOL
    --------
    Lenovo.Client.Update, a PowerShell module written and signed by Lenovo's
    deployment team: Lenovo's equivalent of HP Image Assistant. It reads
    Lenovo's list for the exact model, tests which drivers this laptop needs,
    checks every download is signed by Lenovo, and installs them silently.
    Guide: https://docs.lenovocdrt.com/guides/lcu/

    Menu option 3 keeps the current version on the stick as one file, in
    Software\Lenovo\. If it is not there, the build fetches it.

    WHAT A BUILD DOES
    -----------------
      1. Works out the model. Lenovo go by "machine type": the first four
         characters of the model number (21HM in 21HMCTO1WW).
      2. Runs the module in a separate process (Invoke-CPSLenovoUpdate.ps1),
         so it can be given a time limit. Drivers only: never BIOS, firmware
         or Lenovo's own apps, and never a package that restarts the laptop
         by itself.
      3. Keeps the packages it downloads on the stick, in
         Software\Lenovo\Packages\<machine type>\, for the next build.
      4. A Lenovo with no list (some home models) gets its drivers from
         Windows Update instead. One whose Windows 11 list has no sound driver
         (the ThinkPad E590: Lenovo only list one for Windows 10) gets
         whatever Windows Update has on top of Lenovo's.

    Dot-sourced by CPS-Drivers.ps1.
#>

$script:LenovoDir         = Join-Path $script:SoftwareDir 'Lenovo'
$script:LenovoCatalogBase = 'https://download.lenovo.com/catalog'
# Lenovo's packages all unpack this way (from the packages' own ExtractCommand).
$script:LenovoExtractArgs = '/VERYSILENT /DIR="{0}" /EXTRACT="YES"'
$script:LenovoToolFeed    = 'https://www.powershellgallery.com/api/v2/FindPackagesById()?id=''Lenovo.Client.Update''&$filter=IsLatestVersion'
$script:LenovoToolUrl     = 'https://www.powershellgallery.com/api/v2/package/Lenovo.Client.Update/{0}'
# Used if the feed cannot be read. The feed wins anyway.
$script:LenovoToolFallbackVersion = '1.0.7'


# ===========================================================================
# LENOVO'S TOOL
# ===========================================================================

function Get-CPSLenovoToolLatest {
    <# @{ Version; Url; Sha512 } of the current Lenovo.Client.Update. #>
    try {
        $page = Invoke-WebRequest -Uri $script:LenovoToolFeed -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        $xml = New-Object System.Xml.XmlDocument
        $xml.LoadXml( "$( $page.Content )".TrimStart( [char] 0xFEFF ) )
        $ver  = "$( $xml.SelectSingleNode( "//*[local-name()='properties']/*[local-name()='Version']" ).InnerText )"
        $hash = "$( $xml.SelectSingleNode( "//*[local-name()='properties']/*[local-name()='PackageHash']" ).InnerText )"
        $alg  = "$( $xml.SelectSingleNode( "//*[local-name()='properties']/*[local-name()='PackageHashAlgorithm']" ).InnerText )"
        if ( $ver -match '^\d+(\.\d+)+$' ) {
            return @{ Version = $ver; Url = ( $script:LenovoToolUrl -f $ver ); Sha512 = $( if ( $alg -eq 'SHA512' ) { $hash } else { '' } ) }
        }
    } catch { }
    $ver = $script:LenovoToolFallbackVersion
    return @{ Version = $ver; Url = ( $script:LenovoToolUrl -f $ver ); Sha512 = '' }
}


function Find-CPSLenovoTool {
    <# The newest Lenovo.Client.Update.*.nupkg on the stick, or $null. #>
    $all = @( Get-ChildItem -LiteralPath $script:LenovoDir -Filter 'Lenovo.Client.Update.*.nupkg' -File -ErrorAction SilentlyContinue )
    if ( $all.Count -eq 0 ) { return $null }
    return ( $all | Sort-Object -Property @{ Expression = {
                $v = [regex]::Match( $_.Name, '(\d+(\.\d+)+)\.nupkg$' ).Groups[1].Value
                if ( $v ) { [version] $v } else { [version] '0.0' }
            } } -Descending | Select-Object -First 1 ).FullName
}


function Save-CPSLenovoTool {
    <# Downloads the current version into $Folder and checks it. Returns @{ Path; Version; Error }. #>
    param( [string] $Folder, [hashtable] $Latest )
    $dest = Join-Path $Folder "Lenovo.Client.Update.$( $Latest.Version ).nupkg"
    $r = Save-CPSDownload -Url $Latest.Url -Destination $dest -DisplayName "Lenovo driver tool $( $Latest.Version )"
    if ( -not $r.Success ) { return @{ Path = $null; Error = $r.Error } }
    if ( $Latest.Sha512 ) {
        $sha = [System.Security.Cryptography.SHA512]::Create()
        try { $got = [Convert]::ToBase64String( $sha.ComputeHash( [System.IO.File]::ReadAllBytes( $dest ) ) ) } finally { $sha.Dispose() }
        if ( $got -cne $Latest.Sha512 ) {
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
            return @{ Path = $null; Error = 'the download was corrupt' }
        }
    }
    return @{ Path = $dest; Error = $null }
}


function Update-CPSLenovoToolOnStick {
    <# STAGE 1 (menu option 3). Returns a summary hashtable for the refresh report. #>
    param( [switch] $Force )
    $name   = 'Lenovo driver tool'
    $latest = Get-CPSLenovoToolLatest
    $have   = Find-CPSLenovoTool
    if ( $have -and -not $Force -and ( Split-Path -Leaf $have ) -eq "Lenovo.Client.Update.$( $latest.Version ).nupkg" ) {
        return @{ Name = $name; Result = "already current ($( $latest.Version ))"; Level = 'SKIP' }
    }
    $r = Save-CPSLenovoTool -Folder $script:LenovoDir -Latest $latest
    if ( -not $r.Path ) {
        $msg = "could not download - $( $r.Error )"
        if ( $have ) { $msg += " (keeping $( Split-Path -Leaf $have ))" }
        return @{ Name = $name; Result = $msg; Level = 'WARN' }
    }
    Get-ChildItem -LiteralPath $script:LenovoDir -Filter 'Lenovo.Client.Update.*.nupkg' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -ne $r.Path } | Remove-Item -Force -ErrorAction SilentlyContinue
    return @{ Name = $name; Result = "cached $( $latest.Version )"; Level = 'OK' }
}


function Expand-CPSLenovoTool {
    <#
        Unpacks the .nupkg (a zip) into $Destination and returns the path of
        the module's .psd1. Throws unless every script and DLL in it carries a
        valid Lenovo signature: it runs as administrator.
    #>
    param( [string] $Package, [string] $Destination )
    if ( Test-Path -LiteralPath $Destination ) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
    [void] [System.IO.Directory]::CreateDirectory( $Destination )
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
    [System.IO.Compression.ZipFile]::ExtractToDirectory( $Package, $Destination )

    $psd = Join-Path $Destination 'Lenovo.Client.Update.psd1'
    if ( -not ( Test-Path -LiteralPath $psd ) ) { throw "$( Split-Path -Leaf $Package ) does not hold Lenovo's module" }
    $bad = @()
    foreach ( $f in @( Get-ChildItem -LiteralPath $Destination -File -Recurse | Where-Object { $_.Extension -in @( '.ps1', '.psm1', '.psd1', '.dll', '.exe' ) } ) ) {
        $s = Get-AuthenticodeSignature -LiteralPath $f.FullName
        if ( $s.Status -ne 'Valid' -or "$( $s.SignerCertificate.Subject )" -notmatch 'O="?Lenovo' ) { $bad += "$( $f.Name ) ($( $s.Status ))" }
    }
    if ( $bad.Count -gt 0 ) { throw "Lenovo's driver tool failed its signature check: $( ( $bad | Select-Object -First 3 ) -join ', ' )" }
    return $psd
}


# ===========================================================================
# LENOVO'S LIST FOR A MODEL
# ===========================================================================

function Get-CPSLenovoCatalog {
    <#
        Lenovo's Windows 11 package list for one machine type:
        @( @{ Url; Category; Sha256 } ), or $null if Lenovo have no list for
        it. Throws if Lenovo could not be reached.
    #>
    param( [Parameter(Mandatory)] [string] $Type )
    $url = "$script:LenovoCatalogBase/$( $Type.ToUpperInvariant() )_Win11.xml"
    $tmp = Join-Path $env:TEMP ( 'cps-lenovo-' + [guid]::NewGuid().ToString( 'N' ) + '.xml' )
    try {
        try {
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        } catch {
            $status = 0
            try { $status = [int] $_.Exception.Response.StatusCode } catch { }
            if ( $status -in @( 403, 404 ) ) { return $null }
            throw
        }
        $xml = New-Object System.Xml.XmlDocument
        $xml.Load( $tmp )
        $out = @()
        foreach ( $p in @( $xml.SelectNodes( '/packages/package' ) ) ) {
            $out += @{ Url = "$( $p.location )".Trim(); Category = "$( $p.category )"; Sha256 = "$( $p.SelectSingleNode( 'checksum' ).InnerText )" }
        }
        return ,$out
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}


function Read-CPSLenovoPackage {
    <#
        The parts of a Lenovo package's .xml the kit needs:
        @{ Id; Title; Version; IsDriver; File; Sha256; Size }
    #>
    param( [Parameter(Mandatory)] [string] $Path )
    $xml = New-Object System.Xml.XmlDocument
    $xml.Load( $Path )
    $p = $xml.DocumentElement
    $f = $p.SelectSingleNode( 'Files/Installer/File' )
    return @{
        Id       = $p.GetAttribute( 'id' )
        Version  = $p.GetAttribute( 'version' )
        Title    = "$( $p.SelectSingleNode( 'Title/Desc' ).InnerText )".Trim()
        IsDriver = ( $p.SelectSingleNode( 'PackageType' ).GetAttribute( 'type' ) -eq '2' )
        File     = "$( $f.SelectSingleNode( 'Name' ).InnerText )".Trim()
        Sha256   = "$( $f.SelectSingleNode( 'CRC' ).InnerText )".Trim()
        Size     = [long] "0$( $f.SelectSingleNode( 'Size' ).InnerText )"
    }
}


function Update-CPSWinPELenovoDrivers {
    <#
        .SYNOPSIS
        STAGE 1 (menu option 3). Puts the Wi-Fi and Ethernet drivers of every
        Lenovo on the list in $WinPEDriver$, so Windows Setup has Wi-Fi.
        Returns summary hashtables for the refresh report.
    #>
    param( [switch] $Force )

    $models = @()
    if ( $script:CPSConfigCache ) { $models += @( Get-CPSLenovoModelList -Config $script:CPSConfigCache | ForEach-Object { $_.Id } ) }
    $models += @( Get-ChildItem -LiteralPath ( Join-Path $script:LenovoDir 'Packages' ) -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name } )
    $models = @( $models | Where-Object { "$_" -match '^[0-9A-Za-z]{4}$' } | ForEach-Object { "$_".ToUpperInvariant() } | Sort-Object -Unique )
    if ( $models.Count -eq 0 ) { return @() }

    $root = Get-CPSStickRoot
    if ( -not $root ) {
        return @( @{ Name = 'Lenovo Wi-Fi drivers for setup'; Result = 'skipped - the kit is not at the top of a USB stick'; Level = 'SKIP' } )
    }

    # One folder for all of them: models share packages (both E590 types use
    # the same ones), and Windows Setup should not load the same driver twice.
    $out = @(); $keep = @(); $got = @(); $allRead = $true
    $dir = Join-Path $root '$WinPEDriver$\Lenovo'
    [void] [System.IO.Directory]::CreateDirectory( $dir )
    foreach ( $m in $models ) {
        $label = "Wi-Fi drivers for setup (Lenovo $m)"
        try { $list = Get-CPSLenovoCatalog -Type $m } catch {
            $out += @{ Name = $label; Result = "could not read Lenovo's list - $( $_.Exception.Message )"; Level = 'WARN' }
            $allRead = $false
            continue
        }
        if ( $null -eq $list ) {
            $out += @{ Name = $label; Result = 'Lenovo have no driver list for this model - check the code in option 6'; Level = 'WARN' }
            continue
        }

        $names = @(); $failed = @(); $fetched = 0
        foreach ( $e in @( $list | Where-Object { $_.Category -match 'Networking.*(Wireless LAN|LAN Ethernet)' } ) ) {
            $tmpXml = Join-Path $env:TEMP ( Split-Path -Leaf $e.Url )
            $tmpExe = $null
            try {
                Invoke-WebRequest -Uri $e.Url -OutFile $tmpXml -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
                if ( $e.Sha256 -and ( Get-FileHash -LiteralPath $tmpXml -Algorithm 'SHA256' ).Hash -ne $e.Sha256 ) { throw 'corrupt download' }
                $pkg = Read-CPSLenovoPackage -Path $tmpXml
                if ( -not $pkg.IsDriver -or $pkg.Id -notmatch '^[\w\-]+$' -or $pkg.File -notmatch '^[\w\-.]+\.exe$' ) { continue }
                $names += $pkg.Title
                $keep  += $pkg.Id
                $dest   = Join-Path $dir $pkg.Id
                if ( ( -not $Force -or $got -contains $pkg.Id ) -and ( Test-Path -LiteralPath ( Join-Path $dest 'cps-done.txt' ) ) ) { continue }

                $tmpExe = Join-Path $env:TEMP $pkg.File
                $r = Save-CPSDownload -Url ( $e.Url.Substring( 0, $e.Url.LastIndexOf( '/' ) + 1 ) + $pkg.File ) -Destination $tmpExe -DisplayName $pkg.Title
                if ( -not $r.Success ) { throw $r.Error }
                if ( ( Get-FileHash -LiteralPath $tmpExe -Algorithm 'SHA256' ).Hash -ne $pkg.Sha256 ) { throw 'corrupt download' }
                if ( Test-Path -LiteralPath $dest ) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue }
                $p = Start-Process -FilePath $tmpExe -ArgumentList ( $script:LenovoExtractArgs -f $dest ) -PassThru -WindowStyle 'Hidden' -ErrorAction Stop
                if ( -not $p.WaitForExit( 600000 ) ) { try { $p.Kill() } catch { } }
                if ( @( Get-ChildItem -LiteralPath $dest -Filter '*.inf' -File -Recurse -ErrorAction SilentlyContinue ).Count -eq 0 ) {
                    Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
                    throw 'no driver inside'
                }
                "$( $pkg.Title ) - $( Get-Date -Format 'yyyy-MM-dd' )" | Set-Content -LiteralPath ( Join-Path $dest 'cps-done.txt' ) -Encoding 'UTF8'
                $fetched++
                $got += $pkg.Id
            } catch {
                $failed += "$( Split-Path -Leaf $e.Url ) ($( $_.Exception.Message ))"
            } finally {
                foreach ( $t in @( $tmpXml, $tmpExe ) ) { if ( $t ) { Remove-Item -LiteralPath $t -Force -ErrorAction SilentlyContinue } }
            }
        }

        if ( $failed.Count -gt 0 ) {
            $out += @{ Name = $label; Result = "not all fetched: $( $failed -join ', ' )"; Level = 'WARN' }
            $allRead = $false
            continue
        }
        if ( $names.Count -eq 0 )  { $out += @{ Name = $label; Result = 'Lenovo list no Wi-Fi or Ethernet drivers for this model'; Level = 'WARN' } }
        elseif ( $fetched -gt 0 )  { $out += @{ Name = $label; Result = "updated: $( $names -join ', ' )"; Level = 'OK' } }
        else                       { $out += @{ Name = $label; Result = "already current: $( $names -join ', ' )"; Level = 'SKIP' } }
    }
    # Drop versions Lenovo have since replaced, once every list has been read.
    if ( $allRead ) {
        Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue | Where-Object { $keep -notcontains $_.Name } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $out
}


# ===========================================================================
# THE BUILD STEP
# ===========================================================================

function Add-CPSLenovoModelToStick {
    <# Adds this laptop to the stick's LenovoModels list if it is not there yet. Best effort. #>
    param( [hashtable] $Hardware )
    $id  = $Hardware.LenovoType
    $cfg = $script:CPSConfigCache
    if ( -not $id -or -not $cfg ) { return }
    $list = @( Get-CPSLenovoModelList -Config $cfg )
    if ( @( $list | Where-Object { $_.Id -eq $id } ).Count -gt 0 ) { return }
    $list += [ordered] @{ Id = $id; Name = "$( $Hardware.Model )" }
    try {
        if ( Set-CPSLocalSetting -SystemDir ( Join-Path $script:CPSRoot 'System' ) -Key 'LenovoModels' -Value @( $list ) ) {
            $cfg.LenovoModels = @( $list )
            Write-CPSLog "New Lenovo model - added $( $Hardware.Model ) ($id) to this stick's laptop models list. Run menu option 3 to fetch its Wi-Fi driver for Windows Setup." -Level 'INFO'
        }
    } catch { }
}


function Save-CPSLenovoPackagesToStick {
    <#
        Keeps the packages this build used on the stick, one folder per
        package, and drops older versions of the same package.
    #>
    param( [string] $From, [string] $To, [object[]] $Updates )
    $saved = 0
    foreach ( $u in @( $Updates ) ) {
        $src = Join-Path $From "$( $u.ID )"
        if ( -not ( Test-Path -LiteralPath $src ) ) { continue }
        $dst = Join-Path $To "$( $u.ID )"
        # Only the package itself: installing it unpacked the driver alongside.
        $n = 0
        foreach ( $f in @( $u.Files | Where-Object { $_ } ) ) { $n += Copy-CPSNewFiles -From $src -To $dst -Filter $f }
        "$( $u.Name )" | Set-Content -LiteralPath ( Join-Path $dst 'cps-package.txt' ) -Encoding 'UTF8' -ErrorAction SilentlyContinue
        if ( $n -gt 0 ) { $saved++ }
        if ( -not $u.Name ) { continue }
        foreach ( $old in @( Get-ChildItem -LiteralPath $To -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "$( $u.ID )" } ) ) {
            $tag = "$( Get-Content -LiteralPath ( Join-Path $old.FullName 'cps-package.txt' ) -TotalCount 1 -ErrorAction SilentlyContinue )".Trim()
            if ( $tag -eq "$( $u.Name )" ) { Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
    return $saved
}


function Install-CPSLenovoDrivers {
    <#
        .SYNOPSIS
        The Lenovo half of the "HP and Lenovo drivers" tick box, and of menu
        option D. See the top of this file.

        .OUTPUTS
        @{ Code; Count }, with HPIA's codes so both makes can be treated the
        same: 0 done, 256 nothing needed, 3010 done but restart, 3020 some
        failed, 4096 Lenovo have no list (Windows Update used instead).
    #>
    [CmdletBinding()]
    param( [switch] $ListOnly )

    $cfg = $script:CPSConfigCache
    if ( $cfg -and $cfg.ContainsKey( 'LenovoDrivers' ) -and -not $cfg.LenovoDrivers ) {
        Write-CPSLog 'Lenovo drivers are turned off (LenovoDrivers = $false in the settings)' -Level 'SKIP'
        return
    }
    $hw = Get-CPSHardwareInfo
    Write-CPSLog "This laptop: $( $hw.Manufacturer ) $( $hw.Model ) (machine type $( $hw.LenovoType ))" -Level 'INFO'
    if ( -not $hw.IsLenovo ) { Write-CPSLog 'Not a Lenovo - nothing to do' -Level 'SKIP'; return }

    $testTimeout = 5
    if ( $cfg -and $cfg.OnlineTestTimeoutSeconds ) { $testTimeout = [int] $cfg.OnlineTestTimeoutSeconds }
    if ( -not ( Test-CPSInternet -TimeoutSeconds $testTimeout ) ) {
        Write-CPSLog 'No internet, and Lenovo''s tool needs it to work out which drivers this model needs' -Level 'WARN'
        Write-CPSLog '  connect the laptop to Wi-Fi, then run CPS MENU and tick only "HP and Lenovo drivers"' -Level 'INFO'
        throw 'no internet - Lenovo drivers not installed'
    }

    # --- 1. Do Lenovo have a list for it? ------------------------------------
    $list = $null
    if ( $hw.LenovoType ) {
        try { $list = Get-CPSLenovoCatalog -Type $hw.LenovoType }
        catch { throw "could not read Lenovo's driver list - $( $_.Exception.Message )" }
    }
    if ( $null -eq $list ) {
        Write-CPSLog "Lenovo have no driver list for this model (machine type '$( $hw.LenovoType )')" -Level 'WARN'
        Install-CPSWindowsUpdateDrivers -ListOnly:$ListOnly
        if ( -not $ListOnly ) { Reset-CPSAudioServices }
        Write-CPSDriverHealth
        return @{ Code = 4096; Count = 0 }
    }
    Add-CPSLenovoModelToStick -Hardware $hw

    # --- 2. Lenovo's tool, unpacked onto this laptop -------------------------
    $work = Join-Path $env:ProgramData 'CPS\Lenovo'
    $pkgs = Join-Path $work 'Packages'
    foreach ( $d in @( $work, $pkgs ) ) { [void] [System.IO.Directory]::CreateDirectory( $d ) }
    $tool = Find-CPSLenovoTool
    if ( $tool ) {
        Write-CPSLog "Using $( Split-Path -Leaf $tool ) from the USB" -Level 'INFO'
    } else {
        Write-CPSLog 'Lenovo''s driver tool is not on the USB (menu option 3 puts it there) - fetching it' -Level 'INFO'
        $r = Save-CPSLenovoTool -Folder $work -Latest ( Get-CPSLenovoToolLatest )
        if ( -not $r.Path ) { throw "could not download Lenovo's driver tool - $( $r.Error )" }
        $tool = $r.Path
    }
    $module = Expand-CPSLenovoTool -Package $tool -Destination ( Join-Path $work 'Lenovo.Client.Update' )

    # --- 3. Packages saved on the stick by an earlier build ------------------
    $stick = Join-Path $script:LenovoDir "Packages\$( $hw.LenovoType )"
    if ( -not $ListOnly ) {
        if ( Test-CPSFolderWritable -Path $stick ) {
            $have = @( Get-ChildItem -LiteralPath $stick -Directory -ErrorAction SilentlyContinue ).Count
            Write-CPSLog "Driver packages are kept on the USB in Software\Lenovo\Packages\$( $hw.LenovoType ) ($have already there)" -Level 'INFO'
        } else {
            $stick = $null
            Write-CPSLog 'The USB is not writable, so the drivers will be downloaded again next time' -Level 'INFO'
        }
    }

    # --- 4. Run it -----------------------------------------------------------
    $minutes = 45
    if ( $cfg -and $cfg.LenovoDriversTimeoutMinutes ) { $minutes = [int] $cfg.LenovoDriversTimeoutMinutes }
    $logRoot = 'C:\CPS\Logs'
    if ( $cfg -and $cfg.LogDir ) { $logRoot = $cfg.LogDir }
    [void] [System.IO.Directory]::CreateDirectory( $logRoot )
    $log    = Join-Path $logRoot ( 'Lenovo_' + ( Get-Date -Format 'yyyy-MM-dd_HH-mm-ss' ) + '.log' )
    $result = Join-Path $work 'result.json'
    Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue

    $workerArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$( Join-Path $PSScriptRoot 'Invoke-CPSLenovoUpdate.ps1' )`" -Module `"$module`" -Packages `"$pkgs`" -Result `"$result`" -LogPath `"$log`" -Model $( $hw.LenovoType )"
    if ( $stick )    { $workerArgs += " -StickPackages `"$stick`"" }
    if ( $ListOnly ) { $workerArgs += ' -ListOnly' }
    Write-CPSLog $( if ( $ListOnly ) { 'Asking Lenovo what this laptop is missing. A minute or two...' } else { 'Running Lenovo''s driver tool. This usually takes 5-20 minutes...' } ) -Level 'INFO'
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $workerArgs -PassThru -WindowStyle 'Hidden'
    $null = $p.Handle
    $timedOut = -not $p.WaitForExit( $minutes * 60 * 1000 )
    if ( $timedOut ) { try { $p.Kill() } catch { } }

    # --- 5. What it did ------------------------------------------------------
    # Written after every package, so it is there even if the time ran out.
    $data = $null
    try { $data = Get-Content -LiteralPath $result -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
    $updates = @(); if ( $data ) { $updates = @( $data.Updates | Where-Object { $_ } ) }
    foreach ( $u in $updates ) {
        Write-CPSLog "  $( $u.Title ) $( $u.Version ) ($( $u.ID )) - $( $u.Status )" -Level $( if ( $u.Status -match '^FAILED' ) { 'WARN' } else { 'INFO' } )
    }
    if ( $data ) { foreach ( $s in @( $data.Skipped | Where-Object { $_ } ) ) { Write-CPSLog "  left alone: $s" -Level 'INFO' } }

    if ( $stick -and $updates.Count -gt 0 ) {
        $n = Save-CPSLenovoPackagesToStick -From $pkgs -To $stick -Updates $updates
        if ( $n -gt 0 ) { Write-CPSLog "Saved $n driver package(s) on the USB for the next build of this model" -Level 'INFO' }
    }
    if ( @( $list | Where-Object { $_.Category -eq 'Audio' } ).Count -eq 0 ) {
        Write-CPSLog 'Lenovo list no Windows 11 sound driver for this model, so Windows Update is asked too' -Level 'INFO'
        Install-CPSWindowsUpdateDrivers -ListOnly:$ListOnly
    }
    if ( -not $ListOnly ) { Reset-CPSAudioServices }
    Write-CPSDriverHealth
    Write-CPSLog "Lenovo's full log: $log" -Level 'INFO'
    Remove-Item -LiteralPath $pkgs -Recurse -Force -ErrorAction SilentlyContinue

    $mins = [math]::Round( $clock.Elapsed.TotalMinutes, 1 )
    if ( $timedOut ) { throw "Lenovo's driver tool was still running after $minutes minutes and was stopped" }
    if ( -not $data )      { throw "Lenovo's driver tool stopped without a result (code $( $p.ExitCode ))" }
    if ( $data.Error )     { throw "Lenovo's driver tool: $( $data.Error )" }

    $failed = @( $updates | Where-Object { $_.Status -match '^FAILED' } ).Count
    $code = 0
    if     ( $updates.Count -eq 0 )   { $code = 256;  Write-CPSLog "This laptop already has every driver Lenovo recommend ($mins min)" -Level 'OK' }
    elseif ( $ListOnly )              { Write-CPSLog "$( $updates.Count ) driver(s) missing or out of date" -Level 'INFO' }
    elseif ( $failed -gt 0 )          { $code = 3020; Write-CPSLog "$failed of $( $updates.Count ) Lenovo driver(s) FAILED to install ($mins min)" -Level 'WARN' }
    elseif ( $data.RestartNeeded )    { $code = 3010; Write-CPSLog "$( $updates.Count ) Lenovo driver(s) installed - a RESTART is needed to finish ($mins min)" -Level 'OK' }
    else                              { Write-CPSLog "$( $updates.Count ) Lenovo driver(s) installed ($mins min)" -Level 'OK' }
    return @{ Code = $code; Count = $updates.Count }
}


function Install-CPSLenovoCachedDrivers {
    <#
        .SYNOPSIS
        The Lenovo half of the "drivers saved on this stick" tick box: with no
        internet, installs the drivers an earlier build saved, Wi-Fi included.
    #>
    param( [switch] $EvenIfOnline )
    $hw = Get-CPSHardwareInfo
    if ( -not $hw.IsLenovo ) { Write-CPSLog 'Not a Lenovo - nothing to do' -Level 'SKIP'; return }
    if ( -not $EvenIfOnline ) {
        $testTimeout = 5
        if ( $script:CPSConfigCache -and $script:CPSConfigCache.OnlineTestTimeoutSeconds ) { $testTimeout = [int] $script:CPSConfigCache.OnlineTestTimeoutSeconds }
        if ( Test-CPSInternet -TimeoutSeconds $testTimeout ) {
            Write-CPSLog 'Already online - Lenovo''s driver tool will install the drivers in a moment' -Level 'SKIP'
            return
        }
    }
    if ( @( Get-CPSSavedPackages -Hardware $hw ).Count -eq 0 ) {
        Write-CPSLog "No drivers saved on this stick for $( $hw.Model ) (machine type $( $hw.LenovoType )) yet" -Level 'WARN'
        Write-CPSLog '  if Wi-Fi does not work: connect a network cable or a phone (USB tethering) for this build.' -Level 'INFO'
        Write-CPSLog '  The build then saves the drivers on the stick, and the next build of this model will not need it.' -Level 'INFO'
        return
    }
    $r = Install-CPSSavedPackages -Hardware $hw -WorkDir ( Join-Path $env:ProgramData 'CPS\Lenovo\Offline' )
    Write-CPSLog "Saved drivers: $( $r.Added ) installed, $( $r.Already ) already there, $( $r.Failed ) failed$( if ( $r.Restart ) { ' - a restart is needed to finish' } )" -Level $( if ( $r.Failed ) { 'WARN' } else { 'OK' } )
    for ( $i = 0; $i -lt 10; $i++ ) {
        if ( ( Get-Command 'Test-CPSWifiAvailable' -ErrorAction SilentlyContinue ) -and ( Test-CPSWifiAvailable ) ) { Write-CPSLog 'Wi-Fi adapter is working' -Level 'OK'; return }
        Start-Sleep -Seconds 2
    }
    Write-CPSLog 'Still no Wi-Fi adapter - the saved drivers did not include one for this laptop' -Level 'WARN'
}
