<#
    Reset-CPSLaptop.ps1
    -------------------
    Gets a CPS laptop ready for its next job. Behind CPS MENU.cmd option R.

    A laptop comes back from a show with the client's presentations on the
    desktop, videos in Downloads, recordings in C:\CPS\Recordings and the
    last client's file names in every "recent" list. This clears all of that
    and puts the CPS settings back, WITHOUT signing anything out.

    WHAT IT WIPES (in the CPS and Client accounts only)
    ---------------------------------------------------
      - Desktop (shortcuts are kept), Documents, Downloads, Pictures, Videos,
        Music
      - C:\CPS\Recordings - after showing what is there and asking you to
        type DELETE
      - the recycle bin and temp files
      - "recent files" lists: Windows (Quick access, jump lists) and Office
        (Word, Excel, PowerPoint)

    WHAT IT PUTS BACK
    -----------------
      The settings tasks listed in ResetTasks in CPS-Config.ps1: by default
      the stick's Wi-Fi networks, folders, power, screen saver, update restarts, wallpaper and lock screen
      (for every account), taskbar on the main display only (for every
      account), OBS profile and scenes, firewall rules and the AI settings.

    WHAT IT NEVER TOUCHES
    ---------------------
      - Anything that keeps you signed in: Office, Dropbox, Chrome, and every
        other app's settings in AppData (apart from temp files and the recent
        lists above). No credentials, no browser data.
      - Installed software.
      - Dropbox and OneDrive folders, wherever they are - even inside
        Documents. Deleting a synced file deletes it from the cloud and from
        every other machine too.
      - Anything reached through a junction or symbolic link. Windows
        PowerShell 5.1's Remove-Item -Recurse follows a junction and deletes
        what it points at, so this script never uses it on user folders and
        never goes through a link at all.
      - C:\CPS\Logs.

    USAGE
    -----
        CPS MENU.cmd -> R                       the normal way
        .\Reset-CPSLaptop.ps1 -WhatIf           show what would go, change nothing
        .\Reset-CPSLaptop.ps1 -KeepRecordings   leave C:\CPS\Recordings alone
        .\Reset-CPSLaptop.ps1 -Yes              no questions (automated tests)
#>

[CmdletBinding()]
param(
    [switch] $WhatIf,
    [switch] $KeepRecordings,
    [switch] $Yes
)

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
$script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' )
. ( Join-Path $here 'CPS-AppCatalog.ps1' )
. ( Join-Path $here 'CPS-Tasks.ps1' )


# ===========================================================================
# ELEVATION
# ===========================================================================
# Same approach as Handback-CPS.ps1: ask, rather than print a red line in a
# window that then closes and looks like a crash.

$id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object System.Security.Principal.WindowsPrincipal( $id )
if ( -not $pr.IsInRole( [System.Security.Principal.WindowsBuiltInRole]::Administrator ) ) {
    Write-Host 'This needs to run as administrator. Asking for permission...' -ForegroundColor 'Yellow'
    try {
        $argList = @( '-ExecutionPolicy', 'Bypass', '-NoProfile', '-File', "`"$PSCommandPath`"" )
        if ( $WhatIf )         { $argList += '-WhatIf' }
        if ( $KeepRecordings ) { $argList += '-KeepRecordings' }
        if ( $Yes )            { $argList += '-Yes' }
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb 'RunAs' -PassThru
        $child.WaitForExit()
        exit $child.ExitCode
    } catch {
        Write-Host ''
        Write-Host '   PERMISSION WAS REFUSED - nothing has been changed.' -ForegroundColor 'Red'
        Write-Host '   Try again and choose Yes when Windows asks.' -ForegroundColor 'Yellow'
        Write-Host ''
        Start-Sleep -Seconds 15
        exit 1
    }
}

$logDir = 'C:\CPS\Logs'
if ( $script:CPSConfigCache.LogDir ) { $logDir = $script:CPSConfigCache.LogDir }
Initialize-CPSLog -LogDir $logDir

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS RESET - READY FOR THE NEXT JOB' -ForegroundColor 'Cyan'
Write-Host "   $env:COMPUTERNAME" -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''
if ( $WhatIf ) {
    Write-Host '   DRY RUN - nothing will actually be changed.' -ForegroundColor 'Cyan'
    Write-Host ''
}

$script:failures = 0


# ===========================================================================
# WHICH ACCOUNTS
# ===========================================================================
# Only the CPS accounts. A laptop may have other accounts on it (a member of
# staff's own login, say) and those are nobody's business but theirs.

$accountNames = @()
if ( $script:CPSConfigCache.ResetAccounts ) {
    $accountNames = @( $script:CPSConfigCache.ResetAccounts )
} else {
    foreach ( $n in @( $script:CPSConfigCache.AdminAccountName, $script:CPSConfigCache.ClientAccountName ) ) {
        if ( $n ) { $accountNames += $n }
    }
}
if ( $accountNames.Count -eq 0 ) { $accountNames = @( 'CPS', 'Client' ) }

$profiles = @()
foreach ( $p in @( Get-CimInstance -ClassName 'Win32_UserProfile' -ErrorAction SilentlyContinue ) ) {
    if ( $p.Special ) { continue }
    $name = Split-Path -Leaf $p.LocalPath
    # Profile folders can get a suffix (Client.LAPTOP-12) if one was ever
    # recreated, so match on the account the SID belongs to, not the folder.
    $account = $null
    try {
        $account = ( New-Object System.Security.Principal.SecurityIdentifier( $p.SID ) ).Translate( [System.Security.Principal.NTAccount] ).Value
        $account = ( $account -split '\\' )[-1]
    } catch { $account = $name }
    if ( $accountNames -contains $account ) {
        $profiles += [pscustomobject] @{
            Account = $account
            SID     = $p.SID
            Path    = $p.LocalPath
            Loaded  = [bool] $p.Loaded
        }
    }
}

if ( $profiles.Count -eq 0 ) {
    Write-CPSLog "No profiles found for $( $accountNames -join ' or ' ) - nothing to wipe. Settings will still be put back." -Level 'WARN'
} else {
    Write-CPSLog ( 'Accounts to reset: {0}' -f ( ( $profiles | ForEach-Object { $_.Account } ) -join ', ' ) ) -Level 'INFO'
}

# Someone else signed in (fast user switching) holds their files open, and
# their registry is live. Most things still work, but say so up front.
$me = $env:USERNAME
$others = @( $profiles | Where-Object { $_.Loaded -and $_.Account -ne $me } )
if ( $others.Count -gt 0 ) {
    $names = ( $others | ForEach-Object { $_.Account } ) -join ', '
    Write-Host ''
    Write-Host "   $names is still signed in on this laptop." -ForegroundColor 'Yellow'
    Write-Host '   Files they have open cannot be deleted. Best to sign them out first:' -ForegroundColor 'Yellow'
    Write-Host '   Start -> your name -> click their name -> Sign out.' -ForegroundColor 'Yellow'
    Write-Host ''
    if ( -not $Yes -and -not $WhatIf ) {
        $answer = Read-Host '   Carry on anyway? (Y/N)'
        if ( $answer -notmatch '^[Yy]' ) {
            Write-CPSLog 'Stopped so other accounts can be signed out. Nothing changed.' -Level 'INFO'
            exit 0
        }
    }
}


# ===========================================================================
# THINGS THAT MUST NEVER BE DELETED
# ===========================================================================

function Get-CPSSyncFolders {
    <#
        Every Dropbox and OneDrive folder for a profile, wherever the user put
        it. Dropbox records its own location in info.json; OneDrive in the
        user's registry. The default locations are added as well, in case
        either app is not running or was set up differently.
    #>
    param( $UserProfile )

    $found = New-Object System.Collections.Generic.List[string]

    foreach ( $info in @(
        ( Join-Path $UserProfile.Path 'AppData\Local\Dropbox\info.json' ),
        ( Join-Path $UserProfile.Path 'AppData\Roaming\Dropbox\info.json' )
    ) ) {
        if ( Test-Path -LiteralPath $info ) {
            try {
                $json = Get-Content -LiteralPath $info -Raw | ConvertFrom-Json
                foreach ( $acct in $json.PSObject.Properties ) {
                    if ( $acct.Value.path ) { $found.Add( [string] $acct.Value.path ) }
                }
            } catch { }
        }
    }

    foreach ( $dir in @( Get-ChildItem -LiteralPath $UserProfile.Path -Directory -Force -ErrorAction SilentlyContinue ) ) {
        if ( $dir.Name -like 'Dropbox*' -or $dir.Name -like 'OneDrive*' ) { $found.Add( $dir.FullName ) }
    }

    # OneDrive accounts (personal and business) record their folder here.
    $hive = Get-CPSUserHive $UserProfile
    if ( $hive ) {
        try {
            foreach ( $acct in @( Get-ChildItem -LiteralPath "$( $hive.Root )\Software\Microsoft\OneDrive\Accounts" -ErrorAction SilentlyContinue ) ) {
                $folder = ( Get-ItemProperty -LiteralPath $acct.PSPath -Name 'UserFolder' -ErrorAction SilentlyContinue ).UserFolder
                if ( $folder ) { $found.Add( [string] $folder ) }
            }
        } catch { }
    }

    return @( $found | Where-Object { $_ } | ForEach-Object { $_.TrimEnd( '\' ) } | Select-Object -Unique )
}

function Test-CPSProtected {
    <# True if Path is, or is inside, or contains, a protected folder. #>
    param( [string] $Path, [string[]] $Protected )
    $p = $Path.TrimEnd( '\' )
    foreach ( $root in $Protected ) {
        if ( $p -ieq $root ) { return $true }
        if ( $p.StartsWith( "$root\", [System.StringComparison]::OrdinalIgnoreCase ) ) { return $true }
        if ( $root.StartsWith( "$p\", [System.StringComparison]::OrdinalIgnoreCase ) ) { return $true }
    }
    return $false
}


# ===========================================================================
# USER REGISTRY HIVES
# ===========================================================================
# A signed-in user's registry is already mounted at HKU\<SID>. Anyone else's
# has to be loaded from their NTUSER.DAT, and MUST be unloaded again - a hive
# left mounted locks the file and can stop that account signing in.

$script:LoadedHives = @{}

function Get-CPSUserHive {
    param( $UserProfile )

    if ( $script:LoadedHives.ContainsKey( $UserProfile.SID ) ) { return $script:LoadedHives[$UserProfile.SID] }

    if ( Test-Path -LiteralPath "Registry::HKEY_USERS\$( $UserProfile.SID )" ) {
        $h = [pscustomobject] @{ Root = "Registry::HKEY_USERS\$( $UserProfile.SID )"; Mount = $null }
        $script:LoadedHives[$UserProfile.SID] = $h
        return $h
    }

    $file = Join-Path $UserProfile.Path 'NTUSER.DAT'
    if ( -not ( Test-Path -LiteralPath $file ) ) { return $null }

    $mount = "HKU\CPSReset_$( $UserProfile.Account -replace '[^A-Za-z0-9]', '' )"
    $null = & reg.exe load $mount $file 2>&1
    if ( $LASTEXITCODE -ne 0 ) {
        Write-CPSLog "Could not open the settings of '$( $UserProfile.Account )' - their recent lists and wallpaper are left as they are" -Level 'WARN'
        return $null
    }
    $h = [pscustomobject] @{ Root = "Registry::$( $mount -replace '^HKU', 'HKEY_USERS' )"; Mount = $mount }
    $script:LoadedHives[$UserProfile.SID] = $h
    return $h
}

function Close-CPSUserHives {
    foreach ( $h in @( $script:LoadedHives.Values ) ) {
        if ( -not $h.Mount ) { continue }
        # PowerShell keeps handles into the hive until they are collected.
        [gc]::Collect()
        [gc]::WaitForPendingFinalizers()
        Start-Sleep -Milliseconds 500
        $null = & reg.exe unload $h.Mount 2>&1
        if ( $LASTEXITCODE -ne 0 ) {
            Start-Sleep -Seconds 2
            [gc]::Collect()
            $null = & reg.exe unload $h.Mount 2>&1
        }
        if ( $LASTEXITCODE -ne 0 ) {
            Write-CPSLog "Could not close $( $h.Mount ) - restart the laptop before signing in to that account" -Level 'WARN'
        }
    }
    $script:LoadedHives = @{}
}


# ===========================================================================
# DELETING SAFELY
# ===========================================================================

$script:deletedFiles = 0
$script:deletedBytes = [long] 0
$script:keptInUse    = 0

function Clear-CPSFolder {
    <#
        Empties a folder, leaving the folder itself.

          - Never goes through a junction or symbolic link (see the top).
          - Never enters a protected (Dropbox / OneDrive) folder.
          - Keeps desktop.ini, which holds the folder's name and icon.
          - -KeepShortcuts keeps .lnk and .url files at the top level.
          - A file that is in use is counted and left; the rest carries on.
    #>
    param(
        [string]   $Path,
        [string[]] $Protected = @(),
        [switch]   $KeepShortcuts,
        # Delete the files in this folder only; leave subfolders alone.
        [switch]   $NoSubfolders,
        [switch]   $Top = $true
    )

    if ( -not ( Test-Path -LiteralPath $Path ) ) { return }
    $dirInfo = New-Object System.IO.DirectoryInfo( $Path )
    if ( $dirInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint ) { return }

    $entries = @()
    try { $entries = @( $dirInfo.GetFileSystemInfos() ) } catch { return }

    foreach ( $entry in $entries ) {
        if ( Test-CPSProtected -Path $entry.FullName -Protected $Protected ) {
            Write-CPSLog "Left alone (synced folder): $( $entry.FullName )" -Level 'SKIP'
            continue
        }
        if ( $entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint ) { continue }

        if ( $entry -is [System.IO.DirectoryInfo] ) {
            if ( $NoSubfolders ) { continue }
            Clear-CPSFolder -Path $entry.FullName -Protected $Protected -Top:$false
            if ( -not $WhatIf ) {
                try {
                    # Non-recursive: only succeeds if it is now empty, so a
                    # folder holding an in-use file simply stays.
                    $entry.Attributes = [System.IO.FileAttributes]::Directory
                    $entry.Delete( $false )
                } catch { }
            }
            continue
        }

        if ( $entry.Name -ieq 'desktop.ini' ) { continue }
        if ( $KeepShortcuts -and $Top -and ( $entry.Extension -ieq '.lnk' -or $entry.Extension -ieq '.url' ) ) { continue }

        $size = $entry.Length
        if ( $WhatIf ) {
            $script:deletedFiles++
            $script:deletedBytes += $size
            continue
        }
        try {
            $entry.Attributes = [System.IO.FileAttributes]::Normal
            $entry.Delete()
            $script:deletedFiles++
            $script:deletedBytes += $size
        } catch {
            $script:keptInUse++
        }
    }
}

function Format-CPSSize {
    param( [long] $Bytes )
    if ( $Bytes -ge 1GB ) { return '{0:N1} GB' -f ( $Bytes / 1GB ) }
    if ( $Bytes -ge 1MB ) { return '{0:N0} MB' -f ( $Bytes / 1MB ) }
    return '{0:N0} KB' -f ( $Bytes / 1KB )
}


# ===========================================================================
# 1. RECORDINGS
# ===========================================================================
# Done FIRST, so that if someone backs out here nothing else has happened yet.

Write-Host ''
Write-Host '  Recordings' -ForegroundColor 'Cyan'

$recDir = 'C:\CPS\Recordings'
if ( $script:CPSConfigCache.RecordingsDir ) { $recDir = $script:CPSConfigCache.RecordingsDir }

if ( $KeepRecordings ) {
    Write-CPSLog 'Recordings kept (-KeepRecordings)' -Level 'SKIP'
} elseif ( -not ( Test-Path -LiteralPath $recDir ) ) {
    Write-CPSLog "No recordings folder ($recDir)" -Level 'SKIP'
} else {
    $recFiles = @( Get-ChildItem -LiteralPath $recDir -File -Recurse -Force -ErrorAction SilentlyContinue )
    if ( $recFiles.Count -eq 0 ) {
        Write-CPSLog 'No recordings on this laptop' -Level 'SKIP'
    } else {
        $bytes = [long] ( $recFiles | Measure-Object -Property 'Length' -Sum ).Sum
        Write-Host ''
        Write-Host '   ***********************************************' -ForegroundColor 'Red'
        Write-Host "   $( $recFiles.Count ) RECORDINGS ON THIS LAPTOP  ($( Format-CPSSize $bytes ))" -ForegroundColor 'Red'
        Write-Host '   ***********************************************' -ForegroundColor 'Red'
        $recFiles | Sort-Object -Property 'LastWriteTime' -Descending | Select-Object -First 5 | ForEach-Object {
            Write-Host ( '     {0}   {1}' -f $_.LastWriteTime.ToString( 'yyyy-MM-dd HH:mm' ), $_.Name ) -ForegroundColor 'Gray'
        }
        Write-Host ''

        $delete = $true
        if ( -not $Yes -and -not $WhatIf ) {
            Write-Host '   Copy them off NOW if anyone needs them.' -ForegroundColor 'Yellow'
            $answer = Read-Host '   Type DELETE to delete them, or press Enter to keep them'
            # Exact match, fail closed: anything that is not a clear DELETE keeps them.
            $delete = ( $answer -ceq 'DELETE' )
        }
        if ( $delete ) {
            $before = $script:deletedFiles
            Clear-CPSFolder -Path $recDir
            Write-CPSLog ( '{0} recordings {1}' -f ( $script:deletedFiles - $before ), $( if ( $WhatIf ) { 'would be deleted' } else { 'deleted' } ) ) -Level 'OK'
        } else {
            Write-CPSLog 'Recordings kept' -Level 'SKIP'
        }
    }
}


# ===========================================================================
# 2. FILES IN THE CPS ACCOUNTS
# ===========================================================================

Write-Host ''
Write-Host '  Files' -ForegroundColor 'Cyan'

$userFolders = @( 'Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music' )

foreach ( $prof in $profiles ) {
    $protected = Get-CPSSyncFolders $prof
    foreach ( $sync in $protected ) { Write-CPSLog "$( $prof.Account ): will not touch $sync" -Level 'INFO' }

    $before = $script:deletedFiles
    $beforeBytes = $script:deletedBytes
    foreach ( $folder in $userFolders ) {
        $path = Join-Path $prof.Path $folder
        if ( Test-CPSProtected -Path $path -Protected $protected ) {
            # Desktop or Documents moved into OneDrive ("backup") - wiping it
            # would wipe the cloud copy.
            Write-CPSLog "$( $prof.Account ): $folder is inside a synced folder - left alone" -Level 'WARN'
            continue
        }
        Clear-CPSFolder -Path $path -Protected $protected -KeepShortcuts:( $folder -eq 'Desktop' )
    }

    # Temp files. Plenty are in use at any moment; those are simply skipped.
    Clear-CPSFolder -Path ( Join-Path $prof.Path 'AppData\Local\Temp' ) -Protected $protected

    # Windows recent items: Quick access history and taskbar jump lists.
    # Files only - Windows expects these folders to exist.
    foreach ( $recent in @(
        'AppData\Roaming\Microsoft\Windows\Recent\AutomaticDestinations',
        'AppData\Roaming\Microsoft\Windows\Recent\CustomDestinations',
        'AppData\Roaming\Microsoft\Windows\Recent',
        'AppData\Roaming\Microsoft\Office\Recent'
    ) ) {
        Clear-CPSFolder -Path ( Join-Path $prof.Path $recent ) -Protected $protected -NoSubfolders
    }

    $n = $script:deletedFiles - $before
    $size = Format-CPSSize ( $script:deletedBytes - $beforeBytes )
    Write-CPSLog ( '{0}: {1} files {2} ({3})' -f $prof.Account, $n, $( if ( $WhatIf ) { 'would be deleted' } else { 'deleted' } ), $size ) -Level 'OK'
}

if ( $script:keptInUse -gt 0 ) {
    Write-CPSLog "$( $script:keptInUse ) files were in use and were left (mostly temp files - harmless)" -Level 'INFO'
}


# ===========================================================================
# 3. RECENT FILE LISTS IN THE REGISTRY
# ===========================================================================
# What Word, Excel, PowerPoint and Explorer show under "Recent". Only the
# lists themselves - never the Office identity or licence keys, which is what
# keeps Office signed in.

Write-Host ''
Write-Host '  Recent file lists' -ForegroundColor 'Cyan'

$mruKeys = @(
    'Software\Microsoft\Windows\CurrentVersion\Explorer\RecentDocs'
    'Software\Microsoft\Windows\CurrentVersion\Explorer\RunMRU'
    'Software\Microsoft\Windows\CurrentVersion\Explorer\TypedPaths'
    'Software\Microsoft\Windows\CurrentVersion\Explorer\ComDlg32\OpenSavePidlMRU'
    'Software\Microsoft\Windows\CurrentVersion\Explorer\ComDlg32\LastVisitedPidlMRU'
)
$officeApps = @( 'Word', 'Excel', 'PowerPoint' )

foreach ( $prof in $profiles ) {
    $hive = Get-CPSUserHive $prof
    if ( -not $hive ) { continue }
    $cleared = 0

    $targets = New-Object System.Collections.Generic.List[string]
    foreach ( $k in $mruKeys ) { $targets.Add( "$( $hive.Root )\$k" ) }

    # Office keeps a list per version and per signed-in identity:
    #   Software\Microsoft\Office\16.0\PowerPoint\User MRU\<identity>\File MRU
    # The whole "User MRU" key and the older plain "File MRU" are cleared.
    foreach ( $ver in @( Get-ChildItem -LiteralPath "$( $hive.Root )\Software\Microsoft\Office" -ErrorAction SilentlyContinue ) ) {
        if ( $ver.PSChildName -notmatch '^\d+\.\d+$' ) { continue }
        foreach ( $app in $officeApps ) {
            $targets.Add( "$( $hive.Root )\Software\Microsoft\Office\$( $ver.PSChildName )\$app\User MRU" )
            $targets.Add( "$( $hive.Root )\Software\Microsoft\Office\$( $ver.PSChildName )\$app\File MRU" )
            $targets.Add( "$( $hive.Root )\Software\Microsoft\Office\$( $ver.PSChildName )\$app\Place MRU" )
        }
    }

    foreach ( $t in $targets ) {
        if ( -not ( Test-Path -LiteralPath $t ) ) { continue }
        if ( $WhatIf ) { $cleared++; continue }
        try {
            Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction 'Stop'
            $cleared++
        } catch {
            Write-CPSLog "$( $prof.Account ): could not clear $( Split-Path -Leaf $t ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
    Write-CPSLog "$( $prof.Account ): $cleared recent lists $( if ( $WhatIf ) { 'would be ' } )cleared" -Level 'OK'
}


# ===========================================================================
# 4. RECYCLE BIN
# ===========================================================================

Write-Host ''
Write-Host '  Recycle bin' -ForegroundColor 'Cyan'

foreach ( $prof in $profiles ) {
    foreach ( $drive in @( Get-PSDrive -PSProvider 'FileSystem' -ErrorAction SilentlyContinue |
                           Where-Object { $_.Root -match '^[A-Z]:\\$' } ) ) {
        $bin = Join-Path $drive.Root ( '$Recycle.Bin\' + $prof.SID )
        if ( -not ( Test-Path -LiteralPath $bin ) ) { continue }
        $before = $script:deletedFiles
        Clear-CPSFolder -Path $bin
        $n = $script:deletedFiles - $before
        if ( $n -gt 0 ) { Write-CPSLog "$( $prof.Account ): emptied the recycle bin on $( $drive.Root ) ($n items)" -Level 'OK' }
    }
}


# ===========================================================================
# 5. PUT THE CPS SETTINGS BACK
# ===========================================================================
# The same tasks as a fresh build, taken from the catalogue so there is only
# one copy of each.

Write-Host ''
Write-Host '  CPS settings' -ForegroundColor 'Cyan'

$taskKeys = @( 'Folders', 'Power', 'NoScreensaver', 'WindowsUpdate', 'Wallpaper', 'ObsSettings', 'Firewall', 'DisableAI' )
if ( $script:CPSConfigCache.ResetTasks ) { $taskKeys = @( $script:CPSConfigCache.ResetTasks ) }

$catalog = Get-CPSTweakCatalog
foreach ( $key in $taskKeys ) {
    $task = $catalog | Where-Object { $_.Key -eq $key } | Select-Object -First 1
    if ( -not $task ) {
        Write-CPSLog "Unknown settings task '$key' in ResetTasks - skipped" -Level 'WARN'
        continue
    }
    if ( $WhatIf ) {
        Write-CPSLog "Would apply: $( $task.Name )" -Level 'INFO'
        continue
    }
    Write-CPSLog "Applying: $( $task.Name )" -Level 'INFO'
    try {
        & $task.Action
    } catch {
        $script:failures++
        Write-CPSLog "$( $task.Name ) failed - $( $_.Exception.Message )" -Level 'FAIL'
    }
}

# Set-CPSWallpaper covers the account running this and any account created
# later. The OTHER existing account (Client, usually) needs it set directly in
# its own settings, or it keeps whatever the last job changed it to.
$wallpaper = 'C:\CPS\Wallpaper.jpg'
if ( ( $taskKeys -contains 'Wallpaper' ) -and ( Test-Path -LiteralPath $wallpaper ) ) {
    foreach ( $prof in $profiles ) {
        if ( $prof.Account -eq $me ) { continue }
        if ( $WhatIf ) { Write-CPSLog "Would set the wallpaper for $( $prof.Account )" -Level 'INFO'; continue }
        $hive = Get-CPSUserHive $prof
        if ( -not $hive ) { continue }
        try {
            $desk = "$( $hive.Root )\Control Panel\Desktop"
            if ( -not ( Test-Path -LiteralPath $desk ) ) { New-Item -Path $desk -Force | Out-Null }
            Set-ItemProperty -LiteralPath $desk -Name 'WallPaper'      -Value $wallpaper -Force -ErrorAction 'Stop'
            Set-ItemProperty -LiteralPath $desk -Name 'WallpaperStyle' -Value '10'       -Force
            Set-ItemProperty -LiteralPath $desk -Name 'TileWallpaper'  -Value '0'        -Force
            Write-CPSLog "Wallpaper set for $( $prof.Account )" -Level 'OK'
        } catch {
            Write-CPSLog "Could not set the wallpaper for $( $prof.Account ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
}

Close-CPSUserHives


# ===========================================================================
# DONE
# ===========================================================================

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
if ( $WhatIf ) {
    Write-Host ( '   DRY RUN: {0} files ({1}) would be deleted.' -f $script:deletedFiles, ( Format-CPSSize $script:deletedBytes ) ) -ForegroundColor 'Cyan'
} elseif ( $script:failures -gt 0 ) {
    Write-Host '   FINISHED WITH PROBLEMS - scroll up for the red lines.' -ForegroundColor 'Red'
} else {
    Write-Host '   DONE - this laptop is ready for the next job.' -ForegroundColor 'Green'
    Write-Host ( '   {0} files removed ({1}).' -f $script:deletedFiles, ( Format-CPSSize $script:deletedBytes ) ) -ForegroundColor 'Green'
    Write-Host '   Office, Dropbox and Chrome are still signed in.' -ForegroundColor 'Green'
}
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host "   Log: $script:CPSLogFile" -ForegroundColor 'DarkGray'
Write-Host ''

if ( $script:failures -gt 0 ) { exit 1 }
exit 0
