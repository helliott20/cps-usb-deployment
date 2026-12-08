<#
    New-CPSStick.ps1
    ----------------
    Makes a new CPS USB stick from start to finish, on any Windows PC:

      1. You pick the USB stick from a list. Only USB disks are offered, never
         the PC's own drives, never the stick this is running from, and
         nothing is wiped until you type ERASE.
      2. If the stick already has the Windows installer on it, Windows is
         kept and only the CPS files are added or updated. Nothing is wiped.
      3. Otherwise it writes the Windows 11 installer: from an ISO already on
         this PC if there is one (Downloads, Desktop, Documents, or next to
         this kit), or downloaded from Microsoft if not.
      4. Copies the CPS kit, then brings it up to the latest release.
      5. Copies this stick's settings (admin password, Wi-Fi networks, token)
         and autounattend.xml from the stick it is running from, from another
         CPS stick that is plugged in, or asks for the settings. With no
         answer file to copy, it makes one from the kit's password-free
         template (System\autounattend.template.xml, see CPS-AnswerFile.ps1)
         using the new stick's password and Wi-Fi key.
      6. Copies the installers across from this stick if it has them, then
         runs the software update (menu option 3) and the stick check
         (option 4).

    Run it with "Make a CPS stick.cmd" at the root of a stick or of the
    release zip, or with CPS MENU.cmd option 9. It asks for administrator
    rights itself.

    HOW THE STICK IS LAID OUT
    -------------------------
    A wiped stick gets two partitions:

      CPS-BOOT   2 GB, FAT32   Starts the Windows installer. Every PC's UEFI
                               can boot FAT32, with Secure Boot on.
      CPS        the rest, NTFS  The whole Windows installer, the CPS kit,
                               the installers and autounattend.xml. NTFS
                               because install.wim and some installers are
                               bigger than FAT32's 4 GB file limit.

    The answer file's Windows PE script looks for sources\install.wim on
    every drive letter, so Setup finds the image on the CPS partition. Nothing
    is split or re-compressed, and the stick stays writable for option 3.

    Copying a stick with File Explorer does not copy the boot partition, so
    use this script (it copies the settings and installers too) to make more.

    PARAMETERS
    ----------
    -IsoPath          Use this Windows 11 ISO, without looking for one.
    -Language         ISO language to download. Default 'English International'.
    -SkipDownloads    Do not run the software update (option 3) at the end.
    -SkipCheck        Do not run the stick check (option 4) at the end.
    -AllowLargeDisk   Also offer USB disks over 256 GB (portable hard drives).
#>

[CmdletBinding()]
param(
    [string] $IsoPath,
    [string] $Language = 'English International',
    [switch] $SkipDownloads,
    [switch] $SkipCheck,
    [switch] $AllowLargeDisk
)

$ErrorActionPreference = 'Continue'

$systemDir  = Split-Path -Parent $PSCommandPath          # ...\CPS Unattended\System
$kitDir     = Split-Path -Parent $systemDir              # ...\CPS Unattended
$sourceRoot = Split-Path -Parent $kitDir                 # stick root, or the unzipped release

$MinDiskBytes   = 28GB      # a "32 GB" stick. Windows + installers is ~14 GB and growing.
$MaxDiskBytes   = 256GB * 1.08
$BootPartMB     = 2048
$MicrosoftPage  = 'https://www.microsoft.com/software-download/windows11'
$FidoUrl        = 'https://raw.githubusercontent.com/pbatard/Fido/master/Fido.ps1'


# ===========================================================================
# ADMINISTRATOR
# ===========================================================================
# Partitioning a disk and mounting an ISO both need it. Ask once, here,
# rather than fail halfway.
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal( $identity )
if ( -not $principal.IsInRole( [Security.Principal.WindowsBuiltInRole]::Administrator ) ) {
    $argList = @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$PSCommandPath`"" )
    foreach ( $key in $PSBoundParameters.Keys ) {
        $value = $PSBoundParameters[$key]
        if ( $value -is [switch] ) { if ( $value ) { $argList += "-$key" } }
        else { $argList += "-$key"; $argList += "`"$value`"" }
    }
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb 'RunAs' -ErrorAction 'Stop'
    } catch {
        Write-Host ''
        Write-Host '   This needs administrator rights to set up a USB stick.' -ForegroundColor 'Red'
        Write-Host '   Click Yes when Windows asks. Nothing was changed.' -ForegroundColor 'Red'
        Write-Host ''
        Read-Host '   Press Enter to close' | Out-Null
    }
    exit 0
}

$logFile = Join-Path $env:TEMP ( 'CPS-NewStick-{0:yyyyMMdd-HHmmss}.log' -f ( Get-Date ) )
try { Start-Transcript -LiteralPath $logFile -ErrorAction 'Stop' | Out-Null } catch { $logFile = $null }

if ( Test-Path -LiteralPath ( Join-Path $systemDir 'CPS-Download.ps1' ) ) {
    . ( Join-Path $systemDir 'CPS-Download.ps1' )
}
if ( Test-Path -LiteralPath ( Join-Path $systemDir 'CPS-AnswerFile.ps1' ) ) {
    . ( Join-Path $systemDir 'CPS-AnswerFile.ps1' )
}


# ===========================================================================
# SMALL HELPERS
# ===========================================================================

function Write-Title {
    param( [string] $Text )
    Write-Host ''
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Write-Host "    $Text" -ForegroundColor 'Cyan'
    Write-Host '  ==========================================================' -ForegroundColor 'Cyan'
    Write-Host ''
}

function Write-Step {
    param( [string] $Text )
    Write-Host ''
    Write-Host "  $Text" -ForegroundColor 'Cyan'
    Write-Host ( '  ' + ( '-' * $Text.Length ) ) -ForegroundColor 'DarkCyan'
}

function Write-Say {
    param( [string] $Text, [string] $Colour = 'Gray' )
    Write-Host "   $Text" -ForegroundColor $Colour
}

function Format-Size {
    param( [double] $Bytes )
    if ( $Bytes -ge 1GB ) { return '{0:N1} GB' -f ( $Bytes / 1GB ) }
    if ( $Bytes -ge 1MB ) { return '{0:N0} MB' -f ( $Bytes / 1MB ) }
    return '{0:N0} KB' -f ( $Bytes / 1KB )
}

function Read-YesNo {
    param( [string] $Prompt, [bool] $Default = $true )
    $hint = $( if ( $Default ) { '(Y/n)' } else { '(y/N)' } )
    while ( $true ) {
        $answer = ( Read-Host "   $Prompt $hint" ).Trim()
        if ( $answer -eq '' ) { return $Default }
        if ( $answer -match '^(y|yes)$' ) { return $true }
        if ( $answer -match '^(n|no)$' )  { return $false }
    }
}

function Stop-NewStick {
    param( [string] $Message, [int] $Code = 1 )
    if ( $Message ) {
        Write-Host ''
        Write-Say $Message 'Red'
    }
    if ( $logFile ) {
        Write-Say "A log of this run is in $logFile" 'DarkGray'
        try { Stop-Transcript | Out-Null } catch { }
    }
    Write-Host ''
    Read-Host '   Press Enter to close' | Out-Null
    exit $Code
}

function Invoke-Robocopy {
    <#
        Copies a folder with robocopy. Returns $true on success: robocopy's
        exit codes 0-7 all mean "copied, or nothing needed copying".
    #>
    param(
        [string]   $From,
        [string]   $To,
        [string[]] $Files = @( '*.*' ),
        [string[]] $Extra = @(),
        [switch]   $ShowProgress
    )
    $robo = @( $From.TrimEnd( '\' ), $To.TrimEnd( '\' ) ) + $Files + @( '/E', '/R:2', '/W:2', '/NJH', '/NJS', '/NDL' ) + $Extra
    if ( -not $ShowProgress ) { $robo += @( '/NFL', '/NP' ) }
    # Folders are passed without a trailing backslash: in a quoted path with
    # spaces, "C:\My Folder\" escapes the closing quote. A drive root has no
    # spaces, so it is never quoted and gets its backslash back ("E:" alone
    # would mean the current folder on E:).
    $robo[0] = $robo[0] -replace '^([A-Za-z]:)$', '$1\'
    $robo[1] = $robo[1] -replace '^([A-Za-z]:)$', '$1\'
    & robocopy.exe @robo | Out-Host
    return ( $LASTEXITCODE -lt 8 )
}

function Get-KnownFolder {
    param( [string] $ShellName, [string] $Fallback )
    try {
        $path = ( New-Object -ComObject 'Shell.Application' ).NameSpace( "shell:$ShellName" ).Self.Path
        if ( $path -and ( Test-Path -LiteralPath $path ) ) { return $path }
    } catch { }
    return $Fallback
}

function Get-DriveRoot {
    param( $Letter )
    if ( -not $Letter -or $Letter -eq [char] 0 ) { return $null }
    return ( '{0}:\' -f $Letter )
}


# ===========================================================================
# WHAT IS ON A DISK
# ===========================================================================

function Get-CPSDiskVolumes {
    <# Every partition on a disk that has a drive letter, with what it holds. #>
    param( [int] $DiskNumber )
    $result = @()
    foreach ( $p in @( Get-Partition -DiskNumber $DiskNumber -ErrorAction 'SilentlyContinue' | Sort-Object 'PartitionNumber' ) ) {
        $root = Get-DriveRoot $p.DriveLetter
        $vol  = $null
        try { $vol = $p | Get-Volume -ErrorAction 'Stop' } catch { }
        $info = [pscustomobject] @{
            Partition  = $p
            Root       = $root
            Label      = $( if ( $vol ) { $vol.FileSystemLabel } else { '' } )
            FileSystem = $( if ( $vol ) { $vol.FileSystem } else { '' } )
            Used       = $( if ( $vol ) { $vol.Size - $vol.SizeRemaining } else { 0 } )
            Free       = $( if ( $vol ) { $vol.SizeRemaining } else { 0 } )
            HasWindows = $false
            KitVersion = $null
        }
        if ( $root ) {
            $hasImage = ( Test-Path -LiteralPath ( Join-Path $root 'sources\install.wim' ) ) -or
                        ( Test-Path -LiteralPath ( Join-Path $root 'sources\install.esd' ) ) -or
                        ( Test-Path -LiteralPath ( Join-Path $root 'sources\install.swm' ) )
            $info.HasWindows = $hasImage -and ( Test-Path -LiteralPath ( Join-Path $root 'setup.exe' ) )
            $ver = Join-Path $root 'CPS Unattended\System\VERSION'
            if ( Test-Path -LiteralPath $ver ) {
                try { $info.KitVersion = ( [System.IO.File]::ReadAllText( $ver ) ).Trim() } catch { $info.KitVersion = '?' }
            }
        }
        $result += $info
    }
    return $result
}

function Get-CPSCandidateDisks {
    <#
        USB disks that could be the new stick. Anything that is (or holds)
        Windows on this PC, the stick this script is running from, and
        anything too small or suspiciously large is listed separately with
        the reason, and never offered.
    #>
    $sourceDisk = $null
    $letter = $kitDir.Substring( 0, 1 )
    try { $sourceDisk = ( Get-Partition -DriveLetter $letter -ErrorAction 'Stop' ).DiskNumber } catch { }
    $systemLetter = $env:SystemDrive.Substring( 0, 1 )

    $offer = @(); $refused = @()
    foreach ( $d in @( Get-Disk -ErrorAction 'SilentlyContinue' | Sort-Object 'Number' ) ) {
        if ( @( 'USB', 'SD', 'MMC' ) -notcontains [string] $d.BusType ) { continue }
        $vols = @( Get-CPSDiskVolumes $d.Number )
        $why = $null
        if ( $d.IsBoot -or $d.IsSystem )                           { $why = 'Windows on this PC runs from it' }
        elseif ( @( $vols | Where-Object { $_.Root -and $_.Root.Substring( 0, 1 ) -eq $systemLetter } ).Count ) { $why = 'Windows on this PC runs from it' }
        elseif ( $null -ne $sourceDisk -and $d.Number -eq $sourceDisk ) { $why = 'this is the stick the script is running from' }
        elseif ( $d.Size -lt $MinDiskBytes )                       { $why = 'too small - a CPS stick needs 32 GB or more' }
        elseif ( $d.Size -gt $MaxDiskBytes -and -not $AllowLargeDisk ) { $why = 'over 256 GB, so probably a backup drive, not a USB stick' }
        elseif ( $d.IsReadOnly )                                   { $why = 'it is write-protected' }
        $entry = [pscustomobject] @{ Disk = $d; Volumes = $vols; Reason = $why }
        if ( $why ) { $refused += $entry } else { $offer += $entry }
    }
    return [pscustomobject] @{ Offer = $offer; Refused = $refused }
}

function Format-CPSDiskLine {
    param( $Entry )
    $d = $Entry.Disk
    $name = ( '{0}' -f $d.FriendlyName ).Trim()
    if ( $name.Length -gt 28 ) { $name = $name.Substring( 0, 28 ) }
    $parts = @()
    foreach ( $v in $Entry.Volumes ) {
        $bit = $( if ( $v.Root ) { $v.Root.TrimEnd( '\' ) } else { '(no letter)' } )
        if ( $v.Label ) { $bit += " $($v.Label)" }
        if ( $v.FileSystem ) { $bit += " $($v.FileSystem)" }
        if ( $v.Used -gt 50MB ) { $bit += ", $( Format-Size $v.Used ) used" }
        $parts += $bit
    }
    if ( -not $parts ) { $parts = @( 'empty' ) }
    $line = '{0,-28}  {1,9}   {2}' -f $name, ( Format-Size $d.Size ), ( $parts -join ';  ' )
    $tags = @()
    if ( @( $Entry.Volumes | Where-Object { $_.HasWindows } ).Count ) { $tags += 'Windows installer' }
    $kit = @( $Entry.Volumes | Where-Object { $_.KitVersion } | Select-Object -First 1 )
    if ( $kit ) { $tags += "CPS kit $( $kit[0].KitVersion )" }
    if ( $tags ) { $line += "   [$( $tags -join ', ' )]" }
    return $line
}

function Test-CPSSameDisk {
    <#
        Just before anything is written: is disk N still the stick that was
        chosen? Guards against sticks being swapped or renumbered while the
        ISO was being found or downloaded.
    #>
    param( $Chosen )
    $now = Get-Disk -Number $Chosen.Number -ErrorAction 'SilentlyContinue'
    if ( -not $now ) { return $false }
    if ( @( 'USB', 'SD', 'MMC' ) -notcontains [string] $now.BusType ) { return $false }
    if ( $now.IsBoot -or $now.IsSystem ) { return $false }
    if ( $now.Size -ne $Chosen.Size ) { return $false }
    if ( "$( $now.UniqueId )" -ne "$( $Chosen.UniqueId )" ) { return $false }
    if ( "$( $now.SerialNumber )" -ne "$( $Chosen.SerialNumber )" ) { return $false }
    return $true
}


# ===========================================================================
# THE WINDOWS 11 ISO
# ===========================================================================

function Get-CPSIsoFolders {
    $folders = @(
        $sourceRoot,
        ( Split-Path -Parent $sourceRoot ),
        ( Get-KnownFolder 'Downloads' ( Join-Path $env:USERPROFILE 'Downloads' ) ),
        ( Get-KnownFolder 'Desktop'   ( Join-Path $env:USERPROFILE 'Desktop' ) ),
        ( Get-KnownFolder 'Personal'  ( Join-Path $env:USERPROFILE 'Documents' ) )
    )
    return @( $folders | Where-Object { $_ -and ( Test-Path -LiteralPath $_ ) } | Select-Object -Unique )
}

function Find-CPSIsoFiles {
    <# ISOs on this PC, Windows 11 ones (by name) first, newest first. #>
    $found = @()
    foreach ( $folder in Get-CPSIsoFolders ) {
        $found += @( Get-ChildItem -LiteralPath $folder -Filter '*.iso' -File -ErrorAction 'SilentlyContinue' )
    }
    $found = @( $found | Sort-Object 'FullName' -Unique )
    $win11 = @( $found | Where-Object { $_.Name -match '(?i)win(dows)?[ _.-]?11' } | Sort-Object 'LastWriteTime' -Descending )
    $other = @( $found | Where-Object { $_.Name -notmatch '(?i)win(dows)?[ _.-]?11' } | Sort-Object 'LastWriteTime' -Descending )
    return @( $win11 + $other )
}

function Mount-CPSIso {
    <#
        Mounts an ISO and checks it is a 64-bit Windows 11 installer.
        Returns the drive root, or $null (and dismounts) if it is not.
    #>
    param( [string] $Path )
    try {
        # Already open in File Explorer? Use it as it is.
        $image = Get-DiskImage -ImagePath $Path -ErrorAction 'SilentlyContinue'
        if ( -not ( $image -and $image.Attached ) ) {
            $image = Mount-DiskImage -ImagePath $Path -StorageType 'ISO' -Access 'ReadOnly' -PassThru -ErrorAction 'Stop'
        }
    } catch {
        Write-Say "Could not open $Path : $( $_.Exception.Message )" 'Red'
        return $null
    }
    $root = $null
    for ( $i = 0; $i -lt 20 -and -not $root; $i++ ) {
        $letter = ( $image | Get-Volume -ErrorAction 'SilentlyContinue' ).DriveLetter
        $root = Get-DriveRoot $letter
        if ( -not $root ) { Start-Sleep -Milliseconds 500 }
    }

    $problem = $null
    if ( -not $root ) { $problem = 'Windows did not give it a drive letter.' }
    else {
        $setup = Join-Path $root 'setup.exe'
        $hasImage = ( Test-Path -LiteralPath ( Join-Path $root 'sources\install.wim' ) ) -or
                    ( Test-Path -LiteralPath ( Join-Path $root 'sources\install.esd' ) )
        if ( -not ( Test-Path -LiteralPath $setup ) -or -not $hasImage -or
             -not ( Test-Path -LiteralPath ( Join-Path $root 'sources\boot.wim' ) ) ) {
            $problem = 'It is not a Windows installer ISO.'
        } elseif ( -not ( Test-Path -LiteralPath ( Join-Path $root 'efi\boot\bootx64.efi' ) ) ) {
            $problem = 'It is not the 64-bit (x64) Windows installer.'
        } else {
            $build = ( Get-Item -LiteralPath $setup ).VersionInfo.FileBuildPart
            if ( $build -lt 22000 ) { $problem = "It is Windows 10 (build $build), not Windows 11." }
        }
    }
    if ( $problem ) {
        Write-Say "$( Split-Path -Leaf $Path ): $problem" 'Yellow'
        Dismount-DiskImage -ImagePath $Path -ErrorAction 'SilentlyContinue' | Out-Null
        return $null
    }
    return $root
}

function Get-CPSIsoUrl {
    <#
        Asks Microsoft for a download link the same way their download page
        does, using Fido (by the author of Rufus). Microsoft sometimes refuses
        scripted requests; then this returns $null and the page is opened.
    #>
    $fido = Join-Path $env:TEMP 'CPS-Fido.ps1'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $FidoUrl -OutFile $fido -UseBasicParsing -TimeoutSec 60 -ErrorAction 'Stop'
    } catch {
        Write-Say "Could not fetch the download helper: $( $_.Exception.Message )" 'Yellow'
        return $null
    }
    try {
        $output = & powershell.exe -NoProfile -ExecutionPolicy 'Bypass' -File $fido -Win 'Windows 11' -Lang $Language -Arch 'x64' -GetUrl 2>&1
        $url = @( $output | ForEach-Object { "$_".Trim() } | Where-Object { $_ -match '^https://\S+\.iso(\?\S*)?$' } | Select-Object -Last 1 )
        if ( $url ) { return $url[0] }
        Write-Say 'Microsoft did not give a download link:' 'Yellow'
        foreach ( $line in @( $output | Select-Object -Last 3 ) ) { Write-Say "  $line" 'DarkGray' }
    } finally {
        Remove-Item -LiteralPath $fido -Force -ErrorAction 'SilentlyContinue'
    }
    return $null
}

function Get-CPSWindowsIso {
    <# Returns the path of a Windows 11 ISO: found, downloaded, or browsed for. #>

    if ( $IsoPath ) {
        if ( Test-Path -LiteralPath $IsoPath ) { return ( Resolve-Path -LiteralPath $IsoPath ).Path }
        Write-Say "Cannot find $IsoPath - looking for another one." 'Yellow'
    }

    $found = @( Find-CPSIsoFiles )
    if ( $found.Count -gt 0 ) {
        Write-Say 'Found these ISO files on this PC:'
        for ( $i = 0; $i -lt [Math]::Min( $found.Count, 9 ); $i++ ) {
            $f = $found[$i]
            Write-Say ( '  {0}   {1}   ({2}, {3:d MMM yyyy})' -f ( $i + 1 ), $f.FullName, ( Format-Size $f.Length ), $f.LastWriteTime ) 'White'
        }
        Write-Say '  D   Download Windows 11 from Microsoft instead' 'White'
        Write-Host ''
        while ( $true ) {
            $pick = ( Read-Host '   Which one? (Enter for 1)' ).Trim()
            if ( $pick -eq '' ) { $pick = '1' }
            if ( $pick -match '^[dD]$' ) { break }
            $n = 0
            if ( [int]::TryParse( $pick, [ref] $n ) -and $n -ge 1 -and $n -le [Math]::Min( $found.Count, 9 ) ) {
                return $found[$n - 1].FullName
            }
        }
    } else {
        Write-Say 'No Windows ISO on this PC (looked in Downloads, Desktop, Documents'
        Write-Say 'and next to the CPS kit), so it will be downloaded from Microsoft.'
    }

    # --- Download it --------------------------------------------------------
    $downloads = Get-KnownFolder 'Downloads' ( Join-Path $env:USERPROFILE 'Downloads' )
    $drive = Get-PSDrive -Name $downloads.Substring( 0, 1 ) -ErrorAction 'SilentlyContinue'
    if ( $drive -and $drive.Free -lt 9GB ) {
        Write-Say "Only $( Format-Size $drive.Free ) free on $( $downloads.Substring( 0, 2 ) ) - the ISO needs about 8 GB." 'Red'
    }
    Write-Host ''
    Write-Say "Asking Microsoft for the Windows 11 ($Language, 64-bit) download..."
    $url = Get-CPSIsoUrl
    if ( $url ) {
        $name = [System.IO.Path]::GetFileName( ( [Uri] $url ).AbsolutePath )
        if ( $name -notlike '*.iso' ) { $name = 'Win11_x64.iso' }
        $target = Join-Path $downloads $name
        Write-Say "Downloading to $target"
        Write-Say 'About 7 GB: from 10 minutes to an hour, depending on the connection.' 'DarkGray'
        $ok = $false
        if ( Get-Command 'Save-CPSDownload' -ErrorAction 'SilentlyContinue' ) {
            $r = Save-CPSDownload -Url $url -Destination $target -DisplayName 'Windows 11'
            $ok = $r.Success
            if ( -not $ok ) { Write-Say "Download failed: $( $r.Error )" 'Yellow' }
        } else {
            try { Start-BitsTransfer -Source $url -Destination $target -ErrorAction 'Stop'; $ok = $true }
            catch { Write-Say "Download failed: $( $_.Exception.Message )" 'Yellow' }
        }
        if ( $ok -and ( Test-Path -LiteralPath $target ) ) {
            Write-Say 'Downloaded. It stays in Downloads, so the next stick is quicker.' 'Green'
            return $target
        }
    }

    # --- Microsoft said no: let the browser do it ---------------------------
    Write-Host ''
    Write-Say 'Opening Microsoft''s download page in your browser instead.' 'White'
    Write-Say 'On that page, under "Download Windows 11 Disk Image (ISO)":' 'White'
    Write-Say '  choose Windows 11, then English International, then Download.' 'White'
    Write-Say "Save it to your Downloads folder ($downloads)." 'White'
    try { Start-Process $MicrosoftPage } catch { Write-Say "Open $MicrosoftPage in a browser." 'White' }
    while ( $true ) {
        Write-Host ''
        $answer = ( Read-Host '   When the download has FINISHED press Enter (or paste the ISO''s path, or Q to stop)' ).Trim().Trim( '"' )
        if ( $answer -match '^[qQ]$' ) { return $null }
        if ( $answer -and ( Test-Path -LiteralPath $answer ) ) { return ( Resolve-Path -LiteralPath $answer ).Path }
        $latest = @( Get-ChildItem -LiteralPath $downloads -Filter '*.iso' -File -ErrorAction 'SilentlyContinue' |
                     Sort-Object 'LastWriteTime' -Descending | Select-Object -First 1 )
        if ( $latest -and ( ( Get-Date ) - $latest[0].LastWriteTime ).TotalHours -lt 12 ) {
            if ( Read-YesNo "Use $( $latest[0].Name ) ($( Format-Size $latest[0].Length ))?" ) { return $latest[0].FullName }
        } else {
            Write-Say 'No new ISO in Downloads yet. Is it still downloading?' 'Yellow'
        }
    }
}


# ===========================================================================
# WRITING WINDOWS TO THE STICK
# ===========================================================================

function Write-CPSWindowsStick {
    <#
        Wipes the chosen disk and writes the two partitions (see the top of
        this file). Returns the root of the CPS partition, or $null.
    #>
    param( $Chosen, [string] $IsoRoot )

    if ( -not ( Test-CPSSameDisk $Chosen ) ) {
        Write-Say 'The USB stick list changed since you chose (a stick was unplugged or swapped).' 'Red'
        Write-Say 'Nothing was wiped. Run this again and choose the stick again.' 'Red'
        return $null
    }

    Write-Say 'Wiping the stick and making the two partitions...'
    $script = @(
        "select disk $( $Chosen.Number )",
        'clean',
        'convert mbr',
        "create partition primary size=$BootPartMB",
        'format fs=fat32 quick label=CPS-BOOT',
        'active',
        'assign',
        'create partition primary',
        'format fs=ntfs quick label=CPS',
        'assign',
        'rescan'
    )
    $scriptFile = Join-Path $env:TEMP ( 'cps-diskpart-{0}.txt' -f [guid]::NewGuid().ToString( 'N' ) )
    [System.IO.File]::WriteAllLines( $scriptFile, $script )
    try {
        & diskpart.exe /s $scriptFile | Out-Null
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath $scriptFile -Force -ErrorAction 'SilentlyContinue'
    }
    if ( $code -ne 0 ) {
        Write-Say "diskpart could not set up the stick (exit code $code)." 'Red'
        Write-Say 'Unplug it, plug it back in and try again. Some cheap sticks cannot hold two partitions.' 'Red'
        return $null
    }

    # Drive letters can take a few seconds to appear.
    $bootRoot = $null; $mainRoot = $null
    for ( $i = 0; $i -lt 30 -and -not ( $bootRoot -and $mainRoot ); $i++ ) {
        Start-Sleep -Seconds 1
        try { Update-HostStorageCache -ErrorAction 'SilentlyContinue' } catch { }
        $parts = @( Get-Partition -DiskNumber $Chosen.Number -ErrorAction 'SilentlyContinue' | Sort-Object 'PartitionNumber' )
        if ( $parts.Count -ge 2 ) {
            foreach ( $p in $parts[0..1] ) {
                if ( -not ( Get-DriveRoot $p.DriveLetter ) ) {
                    try { $p | Add-PartitionAccessPath -AssignDriveLetter -ErrorAction 'Stop' } catch { }
                }
            }
            $parts = @( Get-Partition -DiskNumber $Chosen.Number -ErrorAction 'SilentlyContinue' | Sort-Object 'PartitionNumber' )
            $bootRoot = Get-DriveRoot $parts[0].DriveLetter
            $mainRoot = Get-DriveRoot $parts[1].DriveLetter
        }
    }
    if ( -not ( $bootRoot -and $mainRoot ) ) {
        Write-Say 'The partitions were made but Windows did not give them drive letters.' 'Red'
        Write-Say 'Unplug the stick, plug it back in, then run this again.' 'Red'
        return $null
    }
    Write-Say "Boot partition $( $bootRoot.TrimEnd( '\' ) ), CPS partition $( $mainRoot.TrimEnd( '\' ) )." 'Green'

    $isoDir = $IsoRoot.TrimEnd( '\' )
    Write-Say 'Copying the Windows start-up files to CPS-BOOT (a minute or two)...'
    if ( -not ( Invoke-Robocopy -From $isoDir -To $bootRoot -Extra @( '/XF', 'install.wim', 'install.esd', 'install.swm' ) ) ) {
        Write-Say 'Copying to CPS-BOOT failed.' 'Red'; return $null
    }
    [System.IO.File]::WriteAllText( ( Join-Path $bootRoot 'README - the CPS files are on the CPS drive.txt' ),
        "This part of the stick only starts the Windows installer.`r`nThe CPS menu, the installers and autounattend.xml are on the drive called CPS.`r`nLeave this drive as it is.`r`n" )

    Write-Say 'Copying the Windows installer to CPS (about 7 GB - 5 to 20 minutes)...'
    if ( -not ( Invoke-Robocopy -From $isoDir -To $mainRoot -Extra @( '/XF', 'install.wim', 'install.esd' ) ) ) {
        Write-Say 'Copying the Windows files to CPS failed.' 'Red'; return $null
    }
    if ( -not ( Invoke-Robocopy -From ( Join-Path $isoDir 'sources' ) -To ( Join-Path $mainRoot 'sources' ) -Files @( 'install.wim', 'install.esd' ) -ShowProgress ) ) {
        Write-Say 'Copying the Windows image to CPS failed. Is the stick full or faulty?' 'Red'; return $null
    }

    # Files copied off an ISO are read-only. Option 3 and updates need to
    # be able to write, and a read-only autounattend.xml is a nuisance.
    & attrib.exe -R ( Join-Path $bootRoot '*' ) /S /D 2>&1 | Out-Null
    & attrib.exe -R ( Join-Path $mainRoot '*' ) /S /D 2>&1 | Out-Null

    # Older PCs booting in legacy BIOS mode need the boot code too. UEFI
    # (every CPS laptop) does not, so a failure here is only a warning.
    $bootsect = Join-Path $IsoRoot 'boot\bootsect.exe'
    if ( Test-Path -LiteralPath $bootsect ) {
        & $bootsect /nt60 $bootRoot.TrimEnd( '\' ) /mbr 2>&1 | Out-Null
        if ( $LASTEXITCODE -ne 0 ) { Write-Say 'Could not add legacy BIOS boot code (UEFI boot is unaffected).' 'DarkGray' }
    }

    Write-Say 'Windows 11 installer written.' 'Green'
    return $mainRoot
}


# ===========================================================================
# SETTINGS AND ANSWER FILE
# ===========================================================================

function Find-CPSOtherSticks {
    <# Drive roots of other plugged-in drives that hold a CPS kit or answer file. #>
    param( [string[]] $Exclude )
    $roots = @()
    foreach ( $v in @( Get-Volume -ErrorAction 'SilentlyContinue' | Where-Object { $_.DriveLetter } ) ) {
        $root = Get-DriveRoot $v.DriveLetter
        if ( $Exclude -contains $root ) { continue }
        if ( ( Test-Path -LiteralPath ( Join-Path $root 'CPS Unattended\System\CPS-Local.ps1' ) ) -or
             ( Test-Path -LiteralPath ( Join-Path $root 'autounattend.xml' ) ) ) { $roots += $root }
    }
    return $roots
}

function Test-CPSAnswerFile {
    param( [string] $Path )
    try {
        $xml = New-Object System.Xml.XmlDocument
        $xml.Load( $Path )
        return ( $xml.DocumentElement.LocalName -eq 'unattend' )
    } catch { return $false }
}

function Select-CPSAnswerFile {
    <# A file picker, falling back to typing the path. #>
    try {
        Add-Type -AssemblyName 'System.Windows.Forms' -ErrorAction 'Stop'
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.Title  = 'Choose the CPS answer file (autounattend.xml)'
        $dialog.Filter = 'Answer file (*.xml)|*.xml|All files (*.*)|*.*'
        $dialog.InitialDirectory = Get-KnownFolder 'Downloads' $env:USERPROFILE
        if ( $dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK ) { return $dialog.FileName }
        return $null
    } catch {
        $typed = ( Read-Host '   Path to autounattend.xml (Enter to skip)' ).Trim().Trim( '"' )
        if ( $typed ) { return $typed }
        return $null
    }
}


function Save-CPSTemplateIfMissing {
    <#
        If this kit has no answer-file template yet, saves one (no secrets)
        made from the real answer file just copied, so it can be added to the
        kit and future sticks can be made without an answer file to hand.
    #>
    param( [string] $AnswerPath )
    if ( Test-Path -LiteralPath ( Join-Path $systemDir 'autounattend.template.xml' ) ) { return }
    if ( -not ( Get-Command 'ConvertTo-CPSAnswerTemplate' -ErrorAction 'SilentlyContinue' ) ) { return }
    try {
        $template = ConvertTo-CPSAnswerTemplate ( [System.IO.File]::ReadAllText( $AnswerPath ) )
        $out = Join-Path ( Get-KnownFolder 'Desktop' $env:USERPROFILE ) 'autounattend.template.xml'
        [System.IO.File]::WriteAllText( $out, $template, ( New-Object System.Text.UTF8Encoding( $false ) ) )
        Write-Say "Also saved a copy with the password and Wi-Fi key taken out: $out" 'DarkGray'
        Write-Say 'Send it to Harry: once it is in the kit, sticks can be made without an answer file.' 'DarkGray'
    } catch {
        Write-Say "(Could not make a password-free template: $( $_.Exception.Message ))" 'DarkGray'
    }
}

function Find-CPSAnswerFilesOnPC {
    <# Answer files saved on this PC, newest first. #>
    $folders = @()
    foreach ( $f in @( ( Get-KnownFolder 'Downloads' ( Join-Path $env:USERPROFILE 'Downloads' ) ),
                       ( Get-KnownFolder 'Desktop'   ( Join-Path $env:USERPROFILE 'Desktop' ) ),
                       ( Get-KnownFolder 'Personal'  ( Join-Path $env:USERPROFILE 'Documents' ) ) ) ) {
        $folders += $f
        $folders += ( Join-Path $f 'CPS Unattended' )
    }
    $found = @()
    foreach ( $folder in $folders ) {
        foreach ( $name in @( 'autounattend.xml', 'latest-unattended.xml' ) ) {
            $p = Join-Path $folder $name
            if ( Test-Path -LiteralPath $p ) { $found += Get-Item -LiteralPath $p }
        }
    }
    return @( $found | Sort-Object 'FullName' -Unique | Sort-Object 'LastWriteTime' -Descending )
}

function Write-CPSAnswerFile {
    <#
        Puts autounattend.xml on the new stick when there was no other stick
        to copy it from: made from the kit's template with this stick's own
        password and Wi-Fi key, or one saved on this PC, or one chosen by hand.
    #>
    param( [string] $SystemDir, [string] $Destination )

    $template = Join-Path $SystemDir 'autounattend.template.xml'
    $helpers  = Join-Path $SystemDir 'CPS-AnswerFile.ps1'
    if ( ( Test-Path -LiteralPath $template ) -and ( Test-Path -LiteralPath $helpers ) ) {
        . $helpers
        $text  = [System.IO.File]::ReadAllText( $template )
        $needs = @( Get-CPSTemplateNeeds $text )
        for ( $attempt = 1; $attempt -le 2; $attempt++ ) {
            $config   = & ( Join-Path $SystemDir 'CPS-Config.ps1' )
            $password = [string] $config.AdminAccountPassword
            $wifiName = Get-CPSTemplateWifiName $text
            $wifiKey  = $null
            foreach ( $net in @( $config.WifiNetworks ) ) {
                if ( $net -and $net.Name -eq $wifiName -and $net.Password ) { $wifiKey = [string] $net.Password; break }
            }
            $missing = @()
            if ( $needs -contains 'CPS_ADMIN_PASSWORD' -and -not $password ) { $missing += 'the admin password (Passwords tab)' }
            if ( $needs -contains 'CPS_WIFI_KEY' -and -not $wifiKey ) { $missing += "the Wi-Fi network ""$wifiName"" with its password (Wi-Fi networks tab)" }
            if ( -not $missing ) {
                try {
                    $answer = ConvertFrom-CPSAnswerTemplate -Template $text -AdminPassword $password -WifiKey $wifiKey
                    [System.IO.File]::WriteAllText( $Destination, $answer, ( New-Object System.Text.UTF8Encoding( $false ) ) )
                    Write-Say 'Answer file made from the kit''s template, with this stick''s password and Wi-Fi.' 'Green'
                    return
                } catch {
                    Write-Say "Could not make the answer file from the template: $( $_.Exception.Message )" 'Yellow'
                    break
                }
            }
            if ( $attempt -eq 1 ) {
                Write-Say "To make the answer file, the settings need $( $missing -join ' and ' )." 'Yellow'
                Write-Say 'The settings window opens now - add them and Save.' 'Yellow'
                & powershell.exe -NoProfile -ExecutionPolicy 'Bypass' -STA -File ( Join-Path $SystemDir 'Setup-CPSStick.ps1' )
            } else {
                Write-Say "Still missing $( $missing -join ' and ' )." 'Yellow'
            }
        }
    }

    # No template (or it could not be filled in): one saved on this PC?
    foreach ( $f in Find-CPSAnswerFilesOnPC ) {
        if ( -not ( Test-CPSAnswerFile $f.FullName ) ) { continue }
        if ( Read-YesNo ( 'Use the answer file {0} (saved {1:d MMM yyyy})?' -f $f.FullName, $f.LastWriteTime ) ) {
            Copy-Item -LiteralPath $f.FullName -Destination $Destination -Force
            & attrib.exe -R $Destination 2>&1 | Out-Null
            Write-Say 'Answer file copied to the stick.' 'Green'
            Save-CPSTemplateIfMissing $Destination
            return
        }
    }

    while ( $true ) {
        Write-Say 'Choose the answer file (autounattend.xml) in the window that opens. It is at the' 'Yellow'
        Write-Say 'root of any working CPS stick. Without it Windows asks every setup question.' 'Yellow'
        $picked = Select-CPSAnswerFile
        if ( -not $picked ) {
            Write-Say 'Skipped. Put autounattend.xml at the root of the CPS drive before using the stick.' 'Yellow'
            return
        }
        if ( Test-CPSAnswerFile $picked ) {
            Copy-Item -LiteralPath $picked -Destination $Destination -Force
            & attrib.exe -R $Destination 2>&1 | Out-Null
            Write-Say 'Answer file copied to the stick.' 'Green'
            Save-CPSTemplateIfMissing $Destination
            return
        }
        Write-Say "$picked is not a Windows answer file." 'Red'
    }
}


# ===========================================================================
# START
# ===========================================================================

Clear-Host
Write-Title 'MAKE A NEW CPS USB STICK'
Write-Say 'This sets up a USB stick from start to finish: the Windows 11' 'White'
Write-Say 'installer, the CPS scripts, this stick''s settings and the answer' 'White'
Write-Say 'file, then the software download and the check.' 'White'
Write-Host ''
Write-Say 'You need: a USB stick of 32 GB or more, and internet.' 'White'
Write-Say 'Plug the new stick in now if you have not already.' 'White'


# --- 1. Choose the stick ------------------------------------------------------
Write-Step '1. Which USB stick?'
$chosen = $null
while ( -not $chosen ) {
    $disks = Get-CPSCandidateDisks
    foreach ( $r in $disks.Refused ) {
        Write-Say ( 'Not offered: {0}  ({1})' -f ( Format-CPSDiskLine $r ), $r.Reason ) 'DarkGray'
    }
    if ( $disks.Offer.Count -eq 0 ) {
        Write-Host ''
        Write-Say 'No USB stick that could be used is plugged in.' 'Yellow'
        $again = ( Read-Host '   Plug one in and press Enter to look again, or Q to stop' ).Trim()
        if ( $again -match '^[qQ]$' ) { Stop-NewStick 'Stopped. Nothing was changed.' 0 }
        continue
    }
    Write-Host ''
    for ( $i = 0; $i -lt $disks.Offer.Count; $i++ ) {
        Write-Say ( '  {0}   {1}' -f ( $i + 1 ), ( Format-CPSDiskLine $disks.Offer[$i] ) ) 'White'
    }
    Write-Host ''
    $pick = ( Read-Host '   Type the number of the NEW stick (R to look again, Q to stop)' ).Trim()
    if ( $pick -match '^[qQ]$' ) { Stop-NewStick 'Stopped. Nothing was changed.' 0 }
    $n = 0
    if ( [int]::TryParse( $pick, [ref] $n ) -and $n -ge 1 -and $n -le $disks.Offer.Count ) {
        $chosen = $disks.Offer[$n - 1]
    }
}
$disk = $chosen.Disk
$windowsVolume = @( $chosen.Volumes | Where-Object { $_.HasWindows } | Select-Object -First 1 )


# --- 2. Keep Windows, or wipe? ------------------------------------------------
$wipe = $true
if ( $windowsVolume ) {
    Write-Host ''
    Write-Say "This stick already has the Windows installer on it ($( $windowsVolume[0].Root.TrimEnd( '\' ) ))." 'Green'
    Write-Say '  K   Keep Windows and just add or update the CPS files   (nothing is deleted)' 'White'
    Write-Say '  W   Wipe the stick and write Windows 11 again' 'White'
    while ( $true ) {
        $a = ( Read-Host '   K or W? (Enter for K)' ).Trim()
        if ( $a -eq '' -or $a -match '^[kK]$' ) { $wipe = $false; break }
        if ( $a -match '^[wW]$' ) { break }
    }
}

# Settings and answer file already on a stick that is about to be wiped are
# kept for the new one, so wiping an old CPS stick loses nothing but files
# that can be downloaded again.
$keptLocal  = $null
$keptAnswer = $null
if ( $wipe ) {
    foreach ( $v in $chosen.Volumes ) {
        if ( -not $v.Root ) { continue }
        $local  = Join-Path $v.Root 'CPS Unattended\System\CPS-Local.ps1'
        $answer = Join-Path $v.Root 'autounattend.xml'
        if ( -not $keptLocal -and ( Test-Path -LiteralPath $local ) ) {
            $keptLocal = Join-Path $env:TEMP ( 'cps-local-{0}.ps1' -f [guid]::NewGuid().ToString( 'N' ) )
            Copy-Item -LiteralPath $local -Destination $keptLocal -Force
        }
        if ( -not $keptAnswer -and ( Test-Path -LiteralPath $answer ) ) {
            $keptAnswer = Join-Path $env:TEMP ( 'cps-answer-{0}.xml' -f [guid]::NewGuid().ToString( 'N' ) )
            Copy-Item -LiteralPath $answer -Destination $keptAnswer -Force
        }
    }

    Write-Host ''
    Write-Host '   ********************************************************' -ForegroundColor 'Red'
    Write-Host '    EVERYTHING ON THIS STICK WILL BE DELETED' -ForegroundColor 'Red'
    Write-Host '   ********************************************************' -ForegroundColor 'Red'
    Write-Say ( Format-CPSDiskLine $chosen ) 'White'
    if ( $keptLocal -or $keptAnswer ) {
        Write-Say 'Its CPS settings and answer file will be put back afterwards.' 'DarkGray'
    }
    Write-Host ''
    $confirm = ( Read-Host '   Type ERASE to carry on, or anything else to stop' ).Trim()
    if ( $confirm -cne 'ERASE' -and $confirm -cne 'erase' ) {
        foreach ( $f in @( $keptLocal, $keptAnswer ) ) { if ( $f ) { Remove-Item -LiteralPath $f -Force -ErrorAction 'SilentlyContinue' } }
        Stop-NewStick 'Stopped. Nothing was changed.' 0
    }
}


# --- 3. Windows ---------------------------------------------------------------
$target = $null
try {
    if ( $wipe ) {
        Write-Step '2. Windows 11 installer'
        $isoRoot = $null; $iso = $null
        while ( -not $isoRoot ) {
            $iso = Get-CPSWindowsIso
            if ( -not $iso ) { Stop-NewStick 'Stopped before anything was written. The stick was not touched.' 1 }
            Write-Say "Checking $iso ..."
            $isoRoot = Mount-CPSIso $iso
            if ( -not $isoRoot ) { $IsoPath = $null; Write-Say 'Choose a different ISO.' 'Yellow' }
        }
        try {
            $target = Write-CPSWindowsStick -Chosen $disk -IsoRoot $isoRoot
        } finally {
            Dismount-DiskImage -ImagePath $iso -ErrorAction 'SilentlyContinue' | Out-Null
        }
        if ( -not $target ) { Stop-NewStick 'The stick could not be written.' 1 }
    } else {
        $target = $windowsVolume[0].Root
        Write-Step '2. Windows 11 installer'
        Write-Say "Keeping the Windows installer already on $( $target.TrimEnd( '\' ) )." 'Green'
        if ( $windowsVolume[0].FileSystem -eq 'FAT32' ) {
            Write-Say 'That drive is FAT32, so no single file on it can be over 4 GB.' 'Yellow'
            Write-Say 'The check at the end will say if that is a problem. W (wipe) avoids it.' 'Yellow'
        }
    }

    $newKit    = Join-Path $target 'CPS Unattended'
    $newSystem = Join-Path $newKit 'System'


    # --- 4. CPS kit -----------------------------------------------------------
    Write-Step '3. CPS scripts'
    if ( Test-Path -LiteralPath ( Join-Path $newSystem 'VERSION' ) ) {
        Write-Say 'The CPS scripts are already on the stick - updating them.'
    } else {
        Write-Say "Copying the CPS scripts from $kitDir ..."
        $ok = Invoke-Robocopy -From $kitDir -To $newKit -Extra @(
            '/XD', ( Join-Path $kitDir 'Software' ), ( Join-Path $kitDir '.previous-version' ),
            '/XF', 'CPS-Local.ps1', '*.partial', '*.cmd.new' )
        $branding = Join-Path $kitDir 'Software\Branding'
        if ( Test-Path -LiteralPath $branding ) {
            $ok = ( Invoke-Robocopy -From $branding -To ( Join-Path $newKit 'Software\Branding' ) ) -and $ok
        }
        [void] [System.IO.Directory]::CreateDirectory( ( Join-Path $newKit 'Software' ) )
        if ( -not $ok ) { Stop-NewStick 'Could not copy the CPS scripts to the stick.' 1 }
    }
    foreach ( $launcher in @( 'Start CPS.cmd', 'Make a CPS stick.cmd' ) ) {
        $from = Join-Path $sourceRoot $launcher
        $to   = Join-Path $target $launcher
        if ( ( Test-Path -LiteralPath $from ) -and -not ( Test-Path -LiteralPath $to ) ) {
            Copy-Item -LiteralPath $from -Destination $to -Force
        }
    }
    & attrib.exe +H $newSystem 2>&1 | Out-Null
    & attrib.exe +H ( Join-Path $newKit 'Deploy-CPS.ps1' ) 2>&1 | Out-Null


    # --- 5. Settings ----------------------------------------------------------
    Write-Step '4. This stick''s settings and answer file'
    $otherSticks = @( Find-CPSOtherSticks -Exclude @( $chosen.Volumes | ForEach-Object { $_.Root } ) )

    $newLocal = Join-Path $newSystem 'CPS-Local.ps1'
    $settingsDone = $false
    if ( Test-Path -LiteralPath $newLocal ) {
        Write-Say 'Settings: keeping the ones already on the stick.' 'Green'
        $settingsDone = $true
    } else {
        $from = $null; $what = $null
        $here = Join-Path $systemDir 'CPS-Local.ps1'
        if ( Test-Path -LiteralPath $here ) { $from = $here; $what = "copied from $( [System.IO.Path]::GetPathRoot( $kitDir ) )" }
        elseif ( $keptLocal ) { $from = $keptLocal; $what = 'put back from before the wipe' }
        else {
            foreach ( $root in $otherSticks ) {
                $candidate = Join-Path $root 'CPS Unattended\System\CPS-Local.ps1'
                if ( ( Test-Path -LiteralPath $candidate ) -and ( Read-YesNo "Copy the settings (admin password, Wi-Fi) from the CPS stick on $( $root.TrimEnd( '\' ) )?" ) ) {
                    $from = $candidate; $what = "copied from $( $root.TrimEnd( '\' ) )"; break
                }
            }
        }
        if ( $from ) {
            Copy-Item -LiteralPath $from -Destination $newLocal -Force
            Write-Say "Settings (admin password, Wi-Fi networks, token): $what." 'Green'
            $settingsDone = $true
        } else {
            Write-Say 'Settings: none to copy - you will be asked for them in a moment.' 'Yellow'
        }
    }

    $newAnswer = Join-Path $target 'autounattend.xml'
    $answerPending = $false
    if ( Test-Path -LiteralPath $newAnswer ) {
        Write-Say 'Answer file: keeping the one already on the stick.' 'Green'
    } else {
        $candidates = @()
        $srcDrive = [System.IO.Path]::GetPathRoot( $kitDir )
        foreach ( $p in @( ( Join-Path $sourceRoot 'autounattend.xml' ), ( Join-Path $srcDrive 'autounattend.xml' ) ) ) {
            if ( ( Test-Path -LiteralPath $p ) -and ( $candidates -notcontains $p ) ) { $candidates += $p }
        }
        if ( $keptAnswer ) { $candidates += $keptAnswer }
        foreach ( $root in $otherSticks ) {
            $p = Join-Path $root 'autounattend.xml'
            if ( ( Test-Path -LiteralPath $p ) -and ( $candidates -notcontains $p ) ) { $candidates += $p }
        }
        $answerFrom = $null
        foreach ( $c in $candidates ) {
            if ( -not ( Test-CPSAnswerFile $c ) ) { continue }
            $label = $( if ( $c -eq $keptAnswer ) { 'the one that was on this stick before the wipe' } else { $c } )
            if ( $candidates.Count -eq 1 -or ( Read-YesNo "Use the answer file $label ?" ) ) { $answerFrom = $c; break }
        }
        if ( $answerFrom ) {
            Copy-Item -LiteralPath $answerFrom -Destination $newAnswer -Force
            & attrib.exe -R $newAnswer 2>&1 | Out-Null
            Write-Say 'Answer file copied to the stick.' 'Green'
            Save-CPSTemplateIfMissing $newAnswer
        } else {
            # Made from the template once the settings are in, below.
            $answerPending = $true
            Write-Say 'Answer file: no other stick to copy it from - it is made in step 6.' 'DarkGray'
        }
    }
} finally {
    foreach ( $f in @( $keptLocal, $keptAnswer ) ) { if ( $f ) { Remove-Item -LiteralPath $f -Force -ErrorAction 'SilentlyContinue' } }
}


# --- 6. Latest release ----------------------------------------------------------
Write-Step '5. Latest CPS release'
$updater = Join-Path $newSystem 'Update-CPSKit.ps1'
if ( Test-Path -LiteralPath $updater ) {
    & powershell.exe -NoProfile -ExecutionPolicy 'Bypass' -File $updater
    if ( $LASTEXITCODE -ne 0 ) { Write-Say 'Could not update the scripts - the stick keeps the version just copied. Option 8 tries again.' 'Yellow' }
    # The updater writes a new menu as "CPS MENU.cmd.new" for a running menu
    # to swap in. No menu is running from the new stick, so swap it now.
    $pending = Join-Path $newKit 'CPS MENU.cmd.new'
    if ( Test-Path -LiteralPath $pending ) {
        Move-Item -LiteralPath $pending -Destination ( Join-Path $newKit 'CPS MENU.cmd' ) -Force
    }
}

if ( -not $settingsDone ) {
    Write-Step '6. Settings for the new stick'
    & powershell.exe -NoProfile -ExecutionPolicy 'Bypass' -STA -File ( Join-Path $newSystem 'Setup-CPSStick.ps1' ) -FirstRun
}

if ( $answerPending ) {
    Write-Step '6. Answer file'
    Write-CPSAnswerFile -SystemDir $newSystem -Destination $newAnswer
}

# Whichever way the answer file arrived, have Windows Setup run the stick's
# own setup scripts too: its Wi-Fi networks, and the apps that must be there
# before the first sign-in (see $CPSAnswerHooks in CPS-AnswerFile.ps1).
if ( ( Test-Path -LiteralPath $newAnswer ) -and ( Get-Command 'Update-CPSAnswerFileWifi' -ErrorAction 'SilentlyContinue' ) ) {
    try {
        if ( ( Update-CPSAnswerFileWifi -Path $newAnswer ) -eq 'added' ) {
            Write-Say 'Answer file: Windows Setup will now join this stick''s Wi-Fi networks and install VLC before the first sign-in.' 'Green'
        }
    } catch {
        Write-Say "Could not add the stick's setup scripts (Wi-Fi, VLC) to the answer file: $( $_.Exception.Message )" 'Yellow'
        Write-Say 'Open option 6 on the new stick and choose Save to try again.' 'DarkGray'
    }
}


# --- 7. Installers ---------------------------------------------------------------
Write-Step '7. Software for the stick'
$srcSoftware = Join-Path $kitDir 'Software'
$newSoftware = Join-Path $newKit 'Software'
$srcFiles = @( Get-ChildItem -LiteralPath $srcSoftware -File -Recurse -Force -ErrorAction 'SilentlyContinue' | Where-Object { $_.Name -notlike '*.partial' } )
$srcBytes = ( $srcFiles | Measure-Object -Property 'Length' -Sum ).Sum
if ( $srcFiles.Count -gt 5 -and $srcBytes -gt 100MB -and ( $srcSoftware -ne $newSoftware ) ) {
    Write-Say "$( Format-Size $srcBytes ) of installers are on $( [System.IO.Path]::GetPathRoot( $kitDir ).TrimEnd( '\' ) ) (including any added by hand, like Dante Controller)."
    if ( Read-YesNo 'Copy them across? Much quicker than downloading them all again.' ) {
        Write-Say 'Copying the installers...'
        if ( -not ( Invoke-Robocopy -From $srcSoftware -To $newSoftware -Extra @( '/XF', '*.partial' ) -ShowProgress ) ) {
            Write-Say 'Some installers did not copy. The download below fetches what is missing.' 'Yellow'
        }
    }
}

if ( $SkipDownloads ) {
    Write-Say 'Skipping the software download (-SkipDownloads). Run option 3 on the new stick later.' 'Yellow'
} else {
    Write-Say 'Running menu option 3 on the new stick: downloads whatever is missing or out of date.'
    Write-Say 'Up to an hour for an empty stick (about 6 GB), a few minutes if the installers were copied.' 'DarkGray'
    & powershell.exe -NoProfile -ExecutionPolicy 'Bypass' -File ( Join-Path $newSystem 'Refresh-Installers.ps1' )
    if ( $LASTEXITCODE -ne 0 ) { Write-Say 'Some downloads failed. Run option 3 from the new stick to try them again.' 'Yellow' }
}


# --- 8. Check ------------------------------------------------------------------
Write-Host ''
Write-Say 'Dante Controller and Sennheiser Wireless Systems Manager cannot be downloaded' 'White'
Write-Say 'automatically. If they did not come across from another stick, add them by' 'White'
Write-Say 'hand - the check below says if they are missing and where they go.' 'White'

if ( -not $SkipCheck ) {
    Write-Step '8. Checking the new stick (menu option 4)'
    & powershell.exe -NoProfile -ExecutionPolicy 'Bypass' -File ( Join-Path $newSystem 'Test-CPSUSB.ps1' )
}

Write-Title 'NEW STICK READY'
Write-Say "The CPS files are on $( $target.TrimEnd( '\' ) ). Open Start CPS.cmd there for the menu." 'Green'
if ( $wipe ) {
    Write-Say 'The small CPS-BOOT drive only starts the Windows installer - leave it alone.' 'DarkGray'
    Write-Say 'To make more sticks, use option 9 or "Make a CPS stick.cmd", not a File Explorer copy:' 'DarkGray'
    Write-Say 'a File Explorer copy does not include the boot partition.' 'DarkGray'
}
Stop-NewStick '' 0
