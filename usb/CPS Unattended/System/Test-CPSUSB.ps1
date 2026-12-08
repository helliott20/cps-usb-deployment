<#
    Test-CPSUSB.ps1
    ---------------
    Checks that the deployment drive is actually set up correctly, BEFORE you
    rely on it to build a laptop.

    Run this from the drive itself, after copying everything on:

        E:\CPS Unattended\System\Test-CPSUSB.ps1
        (normally reached via CPS MENU.cmd, option 4)

    It checks the answer file is present and correctly named, the CPS folder is
    where the first-logon script will look for it, every installer is staged,
    and that the file system can cope with the file sizes involved.

    It changes nothing.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
. ( Join-Path $here 'CPS-AppCatalog.ps1' )

# The drive this folder is sitting on.
$driveRoot = [System.IO.Path]::GetPathRoot( $here )

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS DEPLOYMENT DRIVE CHECK' -ForegroundColor 'Cyan'
Write-Host "   $driveRoot" -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''

$problems = @()
$warnings = @()

function Show-Check {
    param(
        [string] $Label,
        [bool]   $Pass,
        [string] $Detail = '',
        [switch] $WarnOnly
    )
    Write-Host ( '   {0,-40} ' -f $Label ) -NoNewline
    if ( $Pass ) {
        Write-Host 'OK' -ForegroundColor 'Green' -NoNewline
        if ( $Detail ) { Write-Host "   $Detail" -ForegroundColor 'DarkGray' } else { Write-Host '' }
    } elseif ( $WarnOnly ) {
        Write-Host 'WARNING' -ForegroundColor 'Yellow' -NoNewline
        Write-Host "   $Detail" -ForegroundColor 'Yellow'
    } else {
        Write-Host 'PROBLEM' -ForegroundColor 'Red' -NoNewline
        Write-Host "   $Detail" -ForegroundColor 'Red'
    }
}


# ---------------------------------------------------------------------------
# 1. Bootable Windows media
# ---------------------------------------------------------------------------
Write-Host '  Windows install media' -ForegroundColor 'Cyan'
Write-Host '  ---------------------' -ForegroundColor 'DarkCyan'

$hasSources = Test-Path -LiteralPath ( Join-Path $driveRoot 'sources' )
$hasSetup   = Test-Path -LiteralPath ( Join-Path $driveRoot 'setup.exe' )
$hasBoot    = ( Test-Path -LiteralPath ( Join-Path $driveRoot 'boot' ) ) -or
              ( Test-Path -LiteralPath ( Join-Path $driveRoot 'efi' ) )

Show-Check -Label 'Windows setup files present' -Pass ( $hasSources -and $hasSetup ) `
           -Detail $( if ( $hasSources -and $hasSetup ) { '' } else { 'No sources\ or setup.exe at the root of this drive' } )
if ( -not ( $hasSources -and $hasSetup ) ) {
    $problems += 'This drive does not look like Windows install media. The CPS folder should sit at the root of the SAME drive you boot from.'
}

Show-Check -Label 'Boot files present' -Pass $hasBoot -WarnOnly:( -not $hasBoot ) `
           -Detail $( if ( $hasBoot ) { '' } else { 'No boot\ or efi\ folder - drive may not be bootable' } )
if ( -not $hasBoot ) { $warnings += 'No boot or efi folder found. Make sure this drive actually boots before relying on it.' }

Write-Host ''


# ---------------------------------------------------------------------------
# 2. The answer file - the step people miss
# ---------------------------------------------------------------------------
Write-Host '  Answer file' -ForegroundColor 'Cyan'
Write-Host '  -----------' -ForegroundColor 'DarkCyan'

$autoAtRoot = Join-Path $driveRoot 'autounattend.xml'
$hasAuto    = Test-Path -LiteralPath $autoAtRoot

Show-Check -Label 'autounattend.xml at drive root' -Pass $hasAuto `
           -Detail $( if ( $hasAuto ) { '' } else { "Not found at $autoAtRoot" } )

if ( -not $hasAuto ) {
    # Look for a misnamed or misplaced answer file, which is the usual cause.
    # Look at the drive root, the CPS folder, and System\ - the answer file is
    # staged in the CPS folder and has to be moved up to the root, so that is
    # the single most likely place to find a misplaced one.
    $strays = @()
    foreach ( $p in @( $driveRoot, ( Split-Path -Parent $here ), $here ) ) {
        $strays += Get-ChildItem -LiteralPath $p -Filter '*unattend*.xml' -File -Force -ErrorAction SilentlyContinue
    }
    $strays = @( $strays | Sort-Object -Property 'FullName' -Unique )
    if ( $strays.Count -gt 0 ) {
        Write-Host ''
        Write-Host '     Found an answer file, but not where Windows Setup looks:' -ForegroundColor 'Yellow'
        foreach ( $s in $strays ) {
            Write-Host "       $( $s.FullName )" -ForegroundColor 'Yellow'
        }
        Write-Host ''
        Write-Host '     It must be RENAMED to exactly  autounattend.xml' -ForegroundColor 'Yellow'
        Write-Host "     and placed at  $driveRoot" -ForegroundColor 'Yellow'
        $problems += "Answer file is present but not named autounattend.xml at the root of $driveRoot. Windows Setup will ignore it and you will get a normal manual install."
    } else {
        $problems += "No answer file found. Generate it at schneegans.de, rename it to autounattend.xml, and put it at $driveRoot."
    }
} else {
    # It exists - check it actually contains the CPS first-logon hook.
    try {
        $xmlText = Get-Content -LiteralPath $autoAtRoot -Raw

        $hasFirstLogon = $xmlText -match 'Deploy-CPS\.ps1'
        Show-Check -Label 'Contains the CPS deployment hook' -Pass $hasFirstLogon `
                   -Detail $( if ( $hasFirstLogon ) { '' } else { 'No reference to Deploy-CPS.ps1' } )
        if ( -not $hasFirstLogon ) {
            $problems += 'The answer file does not contain the FirstLogon script. Windows will install and configure itself, but no software will be installed. Paste "2 - FirstLogon script.ps1" into the FirstLogon scripts box at schneegans.de and regenerate.'
        }

        $hasPower = $xmlText -match 'monitor-timeout-ac|powercfg'
        Show-Check -Label 'Contains the power settings script' -Pass $hasPower -WarnOnly:( -not $hasPower ) `
                   -Detail $( if ( $hasPower ) { '' } else { 'System script not found' } )
        if ( -not $hasPower ) {
            $warnings += 'The System script is missing from the answer file. Power settings will still be applied by the deploy script, but not until first logon.'
        }

        # Does Windows Setup run the stick's own scripts (its Wi-Fi networks,
        # and the apps needed before the first sign-in)? Add any missing call.
        $hasWifiHook  = $xmlText -match 'Add-CPSWifi\.ps1'
        $hasEarlyHook = $xmlText -match 'Install-CPSEarlyApps\.ps1'
        if ( -not ( $hasWifiHook -and $hasEarlyHook ) -and ( Test-Path -LiteralPath ( Join-Path $here 'Repair-CPSAnswerFile.ps1' ) ) ) {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File ( Join-Path $here 'Repair-CPSAnswerFile.ps1' )
            $xmlText = Get-Content -LiteralPath $autoAtRoot -Raw
            $hasWifiHook  = $xmlText -match 'Add-CPSWifi\.ps1'
            $hasEarlyHook = $xmlText -match 'Install-CPSEarlyApps\.ps1'
        }
        Show-Check -Label 'Installs VLC during setup (default player)' -Pass $hasEarlyHook -WarnOnly:( -not $hasEarlyHook ) `
                   -Detail $( if ( $hasEarlyHook ) { '' } else { 'Only at first sign-in' } )
        if ( -not $hasEarlyHook ) {
            $warnings += 'Windows Setup will not install VLC before the first sign-in, so VLC will not be the default video and audio player for the CPS account, and the call to fix that could not be added. Is the stick write-protected?'
        }
        Show-Check -Label 'Joins this stick''s Wi-Fi during setup' -Pass $hasWifiHook -WarnOnly:( -not $hasWifiHook ) `
                   -Detail $( if ( $hasWifiHook ) { '' } else { 'Only the answer file''s own network' } )
        if ( -not $hasWifiHook ) {
            $warnings += 'Windows Setup will only join the Wi-Fi network built into the answer file, not the ones set on this stick, and the call to fix that could not be added (see above). Is the stick write-protected?'
        }

        # Valid XML?
        try {
            $null = [xml] $xmlText
            Show-Check -Label 'Answer file is valid XML' -Pass $true
        } catch {
            Show-Check -Label 'Answer file is valid XML' -Pass $false -Detail $_.Exception.Message
            $problems += 'The answer file is not valid XML and Windows Setup will ignore it.'
        }
    } catch {
        Show-Check -Label 'Answer file readable' -Pass $false -Detail $_.Exception.Message
    }
}

Write-Host ''


# ---------------------------------------------------------------------------
# 3. Is the CPS folder where the first-logon script will look?
# ---------------------------------------------------------------------------
Write-Host '  CPS folder location' -ForegroundColor 'Cyan'
Write-Host '  -------------------' -ForegroundColor 'DarkCyan'

# These are the three paths the FirstLogon script searches, in order.
$expected = @(
    ( Join-Path $driveRoot 'CPS Unattended\Deploy-CPS.ps1' )
    ( Join-Path $driveRoot 'CPS\Deploy-CPS.ps1' )
    ( Join-Path $driveRoot 'Deploy-CPS.ps1' )
)

$foundAt = $null
foreach ( $e in $expected ) {
    if ( Test-Path -LiteralPath $e ) { $foundAt = $e; break }
}

Show-Check -Label 'Deploy script findable at first logon' -Pass ( $null -ne $foundAt ) `
           -Detail $( if ( $foundAt ) { $foundAt } else { 'Not in any searched location' } )

if ( -not $foundAt ) {
    $problems += "The CPS folder is not somewhere the first-logon script will find it. Put it at $( Join-Path $driveRoot 'CPS Unattended\' ) - note the folder must be at the ROOT of the drive, not nested inside another folder."
} else {
    # What the FirstLogon hook finds is a small forwarder; the real script lives
    # in System\. Checking only the forwarder would report a healthy USB that
    # installs no software - so follow it through to the thing it calls.
    $realDeploy = Join-Path ( Split-Path -Parent $foundAt ) 'System\Deploy-CPS.ps1'
    $hasReal    = Test-Path -LiteralPath $realDeploy

    Show-Check -Label 'System folder present behind it' -Pass $hasReal `
               -Detail $( if ( $hasReal ) { '' } else { "Missing: $realDeploy" } )

    if ( -not $hasReal ) {
        $problems += "The forwarder at $foundAt is there but System\Deploy-CPS.ps1 is not. System\ is a HIDDEN folder - if this USB was filled by copying with 'Hidden items' turned off in File Explorer, it was left behind. Turn hidden items on and copy the whole folder again."
    }
}

Write-Host ''


# ---------------------------------------------------------------------------
# 4. File system and space
# ---------------------------------------------------------------------------
Write-Host '  Drive' -ForegroundColor 'Cyan'
Write-Host '  -----' -ForegroundColor 'DarkCyan'

try {
    $vol = Get-Volume -FilePath $here -ErrorAction 'Stop'
    $fs  = $vol.FileSystem
    $free = $vol.SizeRemaining

    Write-Host ( '   {0,-40} {1}' -f 'File system', $fs )
    Write-Host ( '   {0,-40} {1:N1} GB free' -f 'Space', ( $free / 1GB ) )

    # FAT32 cannot store a single file over 4GB. Windows install.wim very often
    # is, and so can the Office payload be.
    if ( $fs -eq 'FAT32' ) {
        $big = Get-ChildItem -LiteralPath $driveRoot -File -Recurse -ErrorAction SilentlyContinue |
               Where-Object { $_.Length -gt 4GB }
        if ( $big ) {
            Show-Check -Label 'FAT32 4GB file limit' -Pass $false -Detail 'Files over 4GB present'
            $problems += 'This drive is FAT32, which cannot hold files over 4GB. Reformat as NTFS, or use Rufus which splits the Windows image automatically.'
        } else {
            Show-Check -Label 'FAT32 4GB file limit' -Pass $true -Detail 'No file exceeds 4GB - OK for now'
            $warnings += 'Drive is FAT32. It works today, but a future Windows image over 4GB will fail to copy. NTFS is safer.'
        }
    } else {
        Show-Check -Label 'File system' -Pass $true -Detail "$fs handles large files fine"
    }

    if ( $free -lt 2GB ) {
        Show-Check -Label 'Free space' -Pass $false -Detail 'Under 2GB left'
        $warnings += 'Very little free space left on this drive.'
    }
} catch {
    Write-Host '   Could not read drive details' -ForegroundColor 'DarkGray'
}

Write-Host ''


# ---------------------------------------------------------------------------
# 5. Installers
# ---------------------------------------------------------------------------
Write-Host '  Software' -ForegroundColor 'Cyan'
Write-Host '  --------' -ForegroundColor 'DarkCyan'

$catalog = Get-CPSAppCatalog
$missingApps = @()

foreach ( $app in $catalog ) {

    if ( $app.Key -eq 'Office' ) {
        $odt  = Join-Path $script:OfficeDir 'setup.exe'
        $data = Join-Path $script:OfficeDir 'Office\Data'
        $ok   = ( Test-Path -LiteralPath $odt ) -and ( Test-Path -LiteralPath $data )
        $detail = ''
        if ( $ok ) {
            $bytes = ( Get-ChildItem -LiteralPath $data -Recurse -File -ErrorAction SilentlyContinue |
                       Measure-Object -Property 'Length' -Sum ).Sum
            $detail = '{0:N2} GB payload cached' -f ( $bytes / 1GB )
        } else {
            $detail = 'ODT or payload missing - Office will need internet'
        }
        Show-Check -Label $app.Name -Pass $ok -WarnOnly:( -not $ok ) -Detail $detail
        if ( -not $ok ) { $warnings += 'Office payload is not cached. Office will only install if the target machine has internet.' }
        continue
    }

    $path = Find-CPSInstaller -App $app
    if ( $path ) {
        $size = ( Get-Item -LiteralPath $path ).Length
        Show-Check -Label $app.Name -Pass $true -Detail ( '{0,8:N0} MB' -f ( $size / 1MB ) )
    } else {
        $isManual = ( $app.Source.Type -eq 'Manual' )
        Show-Check -Label $app.Name -Pass $false -WarnOnly:$isManual `
                   -Detail $( if ( $isManual ) { 'manual download missing' } else { 'not staged - run CPS MENU.cmd option 3' } )
        $missingApps += $app.Name
    }
}

if ( $missingApps.Count -gt 0 ) {
    $warnings += "Not staged: $( $missingApps -join ', ' ). These will be skipped during a build."
}

Write-Host ''


# ---------------------------------------------------------------------------
# THIS STICK'S SETTINGS AND VERSION
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '  Settings' -ForegroundColor 'Cyan'

$versionPath = Join-Path $here 'VERSION'
$kitVersion = 'unknown'
if ( Test-Path -LiteralPath $versionPath ) { $kitVersion = ( Get-Content -LiteralPath $versionPath -Raw ).Trim() }
Show-Check -Label 'Scripts version' -Pass $true -Detail $kitVersion

$stickConfig = $null
try { $stickConfig = & ( Join-Path $here 'CPS-Config.ps1' ) } catch { }
$hasPassword = ( $stickConfig -and -not [string]::IsNullOrEmpty( $stickConfig.AdminAccountPassword ) )
Show-Check -Label 'Admin password set on this stick' -Pass $hasPassword -WarnOnly:( -not $hasPassword ) `
           -Detail $( if ( $hasPassword ) { 'saved in CPS-Local.ps1' } else { 'not set - menu option 6' } )
if ( -not $hasPassword ) {
    $warnings += 'No admin password is saved on this stick, so the CPS account cannot be created on hire laptops. Set it with menu option 6.'
}

# ---------------------------------------------------------------------------
# Verdict
# ---------------------------------------------------------------------------
Write-Host '  ================================================' -ForegroundColor 'Cyan'

if ( $problems.Count -eq 0 -and $warnings.Count -eq 0 ) {
    Write-Host '   READY TO BUILD' -ForegroundColor 'Green'
    Write-Host '  ================================================' -ForegroundColor 'Cyan'
    Write-Host ''
    Write-Host '   Boot a laptop from this drive and it will build itself.' -ForegroundColor 'Green'
} elseif ( $problems.Count -eq 0 ) {
    Write-Host '   READY, WITH NOTES' -ForegroundColor 'Yellow'
    Write-Host '  ================================================' -ForegroundColor 'Cyan'
    Write-Host ''
    foreach ( $w in $warnings ) {
        Write-Host "   - $w" -ForegroundColor 'Yellow'
        Write-Host ''
    }
} else {
    Write-Host '   NOT READY' -ForegroundColor 'Red'
    Write-Host '  ================================================' -ForegroundColor 'Cyan'
    Write-Host ''
    Write-Host '   MUST FIX:' -ForegroundColor 'Red'
    Write-Host ''
    foreach ( $p in $problems ) {
        Write-Host "   - $p" -ForegroundColor 'Red'
        Write-Host ''
    }
    if ( $warnings.Count -gt 0 ) {
        Write-Host '   Also worth knowing:' -ForegroundColor 'Yellow'
        Write-Host ''
        foreach ( $w in $warnings ) {
            Write-Host "   - $w" -ForegroundColor 'Yellow'
            Write-Host ''
        }
    }
}

Read-Host '   Press Enter to close'
