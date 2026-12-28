<#
    CPS-Tasks.ps1
    -------------
    The system configuration tasks. Each function here is called by one of the
    tick boxes in the right-hand column of the deployment window.

    Every function is written to be SAFE TO RUN TWICE. If something is already
    done, it says so and moves on rather than failing. That matters because
    you will re-run this on machines that have been partly set up before.

    Dot-sourced by Deploy-CPS.ps1 and Handback-CPS.ps1.
#>

# ---------------------------------------------------------------------------
# LOGGING
# ---------------------------------------------------------------------------

$script:CPSLogFile = $null

function Initialize-CPSLog {
    param( [string] $LogDir = 'C:\CPS\Logs' )

    try {
        if ( -not ( Test-Path -LiteralPath $LogDir ) ) {
            New-Item -Path $LogDir -ItemType 'Directory' -Force | Out-Null
        }
        $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
        $script:CPSLogFile = Join-Path $LogDir "Deploy_$stamp.log"
        "CPS deployment log started $( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' )" |
            Out-File -FilePath $script:CPSLogFile -Encoding 'UTF8'
    } catch {
        # If C:\CPS is not writable for some reason, fall back to the temp folder
        # rather than losing the log entirely.
        $script:CPSLogFile = Join-Path $env:TEMP 'CPS-Deploy.log'
    }
}

function Write-CPSLog {
    <#
        Writes one line to the console and to the log file.

        While $script:CPSConsoleQuiet is $true (Deploy-CPS.ps1 sets it while
        it works through one app or one setting), INFO / OK / SKIP lines go to
        the log file only, so the console shows one line per step instead of a
        running commentary. WARN and FAIL lines are held back and shown,
        indented, under that step's line by Show-CPSStepLine - so a problem is
        never hidden, and it appears next to the step it belongs to.
    #>
    param(
        [Parameter(Mandatory)] [AllowEmptyString()] [string] $Message,
        [ValidateSet( 'INFO', 'OK', 'WARN', 'FAIL', 'SKIP' )] [string] $Level = 'INFO'
    )

    $line = '{0}  [{1,-4}]  {2}' -f ( Get-Date -Format 'HH:mm:ss' ), $Level, $Message

    if ( $script:CPSLogFile ) {
        try { $line | Out-File -FilePath $script:CPSLogFile -Append -Encoding 'UTF8' } catch { }
    }

    if ( $script:CPSConsoleQuiet ) {
        if ( $Level -in @( 'WARN', 'FAIL' ) ) {
            if ( $null -eq $script:CPSConsoleHeld ) { $script:CPSConsoleHeld = New-Object System.Collections.Generic.List[object] }
            $script:CPSConsoleHeld.Add( @{ Level = $Level; Message = $Message.Trim() } )
        }
        return
    }

    $colour = switch ( $Level ) {
        'OK'   { 'Green' }
        'WARN' { 'Yellow' }
        'FAIL' { 'Red' }
        'SKIP' { 'DarkGray' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $colour
}


function Format-CPSDuration {
    # 0:42, 3:05, 1:02:10 - short enough for a console column.
    param( [TimeSpan] $Span )
    if ( $Span.TotalHours -ge 1 ) { return '{0}:{1:mm\:ss}' -f [int][math]::Floor( $Span.TotalHours ), $Span }
    return '{0}:{1:ss}' -f [int][math]::Floor( $Span.TotalMinutes ), $Span
}


function Start-CPSStep {
    <#
        Marks the start of one step (an app or a setting) in the log file, and
        turns the console quiet until Show-CPSStepLine prints the step's line.
    #>
    param( [Parameter(Mandatory)] [string] $Label )

    $script:CPSConsoleQuiet = $false
    $script:CPSConsoleHeld  = New-Object System.Collections.Generic.List[object]
    if ( $script:CPSLogFile ) {
        try {
            @( '', "---- $Label $( '-' * [math]::Max( 4, 70 - $Label.Length ) )" ) |
                Out-File -FilePath $script:CPSLogFile -Append -Encoding 'UTF8'
        } catch { }
    }
    $script:CPSConsoleQuiet = $true
}


function Show-CPSStepLine {
    <#
        Prints the one console line for a finished step, then any warnings or
        failures that were held back while it ran. Also writes the same line to
        the log file, so the log reads the same way as the screen.

          3/12  Google Chrome                       OK     0:42  Installed
         10/12  d&b ArrayCalc                       FAIL   3:41  No working silent switch
                ! d&b ArrayCalc - none of the silent switches worked ...
                  details: C:\CPS\Logs\Deploy_2026-12-06_22-01-13\ArrayCalc.log
    #>
    param(
        [string] $Counter = '',
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $Level,
        [string] $Result = '',
        [TimeSpan] $Elapsed = [TimeSpan]::Zero,
        [string] $DetailPath = ''
    )

    $script:CPSConsoleQuiet = $false

    $status = $( if ( $Level -eq 'INFO' ) { '--' } else { $Level } )
    $shown  = $Name
    if ( $shown.Length -gt 36 ) { $shown = $shown.Substring( 0, 35 ) + '~' }
    $text = '  {0,6}  {1,-36}  {2,-4}  {3,7}  {4}' -f $Counter, $shown, $status, ( Format-CPSDuration $Elapsed ), $Result

    $colour = switch ( $Level ) {
        'OK'   { 'Green' }
        'WARN' { 'Yellow' }
        'FAIL' { 'Red' }
        default { 'DarkGray' }
    }
    Write-Host $text -ForegroundColor $colour

    $logLines = @( ( '{0}  [{1,-4}]  RESULT: {2} - {3} ({4})' -f ( Get-Date -Format 'HH:mm:ss' ), $status, $Name, $Result, ( Format-CPSDuration $Elapsed ) ) )

    $held = @()
    # ToArray(), not @( ): Windows PowerShell 5.1 throws "Argument types do
    # not match" on @( ) round a generic List.
    if ( $null -ne $script:CPSConsoleHeld ) { $held = $script:CPSConsoleHeld.ToArray() }
    foreach ( $h in $held ) {
        $c = $( if ( $h.Level -eq 'FAIL' ) { 'Red' } else { 'Yellow' } )
        Write-Host ( '          ! {0}' -f $h.Message ) -ForegroundColor $c
    }
    if ( $DetailPath -and $Level -in @( 'WARN', 'FAIL' ) ) {
        Write-Host ( '            details: {0}' -f $DetailPath ) -ForegroundColor 'DarkGray'
    }
    if ( $DetailPath ) {
        $logLines += ( '          installer output: {0}' -f $DetailPath )
    }

    if ( $script:CPSLogFile ) {
        try { $logLines | Out-File -FilePath $script:CPSLogFile -Append -Encoding 'UTF8' } catch { }
    }
    $script:CPSConsoleHeld = $null
}


# ---------------------------------------------------------------------------
# RUNNING INSTALLERS
# ---------------------------------------------------------------------------

# What Write-Progress should show while an installer runs. Deploy-CPS.ps1 sets
# it per app; Invoke-CPSInstaller adds the running file and elapsed time as the
# bar's "current operation" line so a long install visibly ticks over.
$script:CPSProgress = $null

function Update-CPSProcessTree {
    <#
        Adds to $Known every process started since $Since whose parent is
        already in $Known. Called repeatedly while an installer runs, so it
        builds up the installer's whole family: the bootstrapper, whatever it
        relaunches itself as, and the msiexec it hands over to.
    #>
    param(
        [Parameter(Mandatory)] [hashtable] $Known,
        [Parameter(Mandatory)] [datetime] $Since,

        # The installer's own file name and folder. A process started since
        # $Since that has the same name, or runs from the same folder, belongs
        # to the install even if the parent that started it had already gone
        # before we looked (a bootstrapper that relaunches itself and exits).
        [string] $SameName = '',
        [string] $SameFolder = ''
    )

    $all = @( Get-CimInstance -ClassName 'Win32_Process' -ErrorAction SilentlyContinue |
              Where-Object { -not $_.CreationDate -or $_.CreationDate -ge $Since } )
    do {
        $added = $false
        foreach ( $p in $all ) {
            $id = [int] $p.ProcessId
            if ( $Known.ContainsKey( $id ) ) { continue }
            $belongs = $Known.ContainsKey( [int] $p.ParentProcessId )
            if ( -not $belongs -and $SameName -and $p.Name -eq $SameName ) { $belongs = $true }
            if ( -not $belongs -and $SameFolder -and $p.ExecutablePath -and
                 $p.ExecutablePath.StartsWith( $SameFolder.TrimEnd( '\' ) + '\', [System.StringComparison]::OrdinalIgnoreCase ) ) { $belongs = $true }
            if ( -not $belongs ) { continue }
            $Known[ $id ] = [string] $p.Name
            $added = $true
        }
    } while ( $added )
}


function Add-CPSInstallerLog {
    <#
        Appends lines to an installer's log file. Opened shared, because a
        process the installer left running may still hold the same file open
        for its own output; and never throws, because a log line is not worth
        failing an install over.
    #>
    param( [string] $Path, [string[]] $Lines )
    if ( -not $Path ) { return }
    try {
        $fs = New-Object System.IO.FileStream( $Path, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite )
        try {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes( ( $Lines -join "`r`n" ) + "`r`n" )
            $fs.Write( $bytes, 0, $bytes.Length )
        } finally {
            $fs.Dispose()
        }
    } catch { }
}


function Test-CPSMsiBusy {
    # Windows Installer holds this mutex while any MSI install is running.
    try {
        $m = [System.Threading.Mutex]::OpenExisting( 'Global\_MSIExecute' )
        $m.Dispose()
        return $true
    } catch {
        return $false
    }
}


function Stop-CPSProcessTree {
    param( [int[]] $Ids )
    foreach ( $id in $Ids ) {
        try { & "$env:SystemRoot\System32\taskkill.exe" /PID $id /T /F 2>&1 | Out-Null } catch { }
    }
}


function Invoke-CPSInstaller {
    <#
        Runs one installer, keeps its output off the screen, waits until it
        has REALLY finished, and interprets its exit code.

          0    = installed
          3010 = installed, wants a reboot (perfectly fine, we reboot at the end)
          1641 = installed and is rebooting

        OUTPUT. Some installers - d&b's ArrayCalc bootstrapper is the one that
        did it - attach themselves to the console of whatever started them and
        print their own log straight into the build window. So the installer
        is started through a hidden cmd.exe: its "parent console" is then an
        invisible one, and anything it prints to standard output or standard
        error is redirected into -LogPath instead.

        FINISHED MEANS FINISHED. Some bootstrappers relaunch themselves (or
        hand over to msiexec) and the first process exits straight away. The
        build used to take that as "done" and move on, so the next app's
        progress bar was showing while the previous one was still installing
        - and two MSI installs at once fail with code 1618. So this follows
        the installer's whole process family, waits for any installer-looking
        process in it to finish, and then waits for Windows Installer itself
        to go idle before returning.
    #>
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [string] $Arguments = '',
        [int] $TimeoutMinutes = 30,

        # Where to run it FROM. Leave blank and it defaults to the folder the
        # installer itself is in, which is what you almost always want.
        #
        # This matters for anything extracted from an archive. ArrayCalc unzips
        # to a folder containing the installer plus its payload, and installers
        # of that shape routinely look for their own files relative to the
        # CURRENT DIRECTORY rather than to the executable. Without this, the
        # installer inherits whatever directory PowerShell happened to be in -
        # usually C:\Windows\System32 after elevation - and launches, finds
        # nothing, and fails in a way that is very hard to read from a log.
        [string] $WorkingDirectory = '',

        # File that receives the installer's own console output. Appended to,
        # so several attempts at one app end up in one file.
        [string] $LogPath = ''
    )

    $leaf = Split-Path -Leaf $FilePath

    try {
        $wd = $WorkingDirectory
        if ( [string]::IsNullOrWhiteSpace( $wd ) ) {
            # Skipped for bare command names like 'msiexec.exe', which have no
            # directory part - the caller passes -WorkingDirectory for those.
            $parent = Split-Path -Parent $FilePath
            if ( $parent -and ( Test-Path -LiteralPath $parent -PathType 'Container' ) ) { $wd = $parent }
        }

        if ( $LogPath ) {
            try {
                $logParent = Split-Path -Parent $LogPath
                if ( $logParent -and -not ( Test-Path -LiteralPath $logParent ) ) {
                    New-Item -Path $logParent -ItemType 'Directory' -Force | Out-Null
                }
                Add-CPSInstallerLog -Path $LogPath -Lines @( '', "===== $( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' )", "Command: `"$FilePath`" $Arguments", '' )
                if ( -not ( Test-Path -LiteralPath $LogPath ) ) { $LogPath = '' }
            } catch {
                $LogPath = ''
            }
        }

        # cmd.exe would read %, ^, &, |, < and > in the arguments as its own
        # syntax. None of the catalogue's switches use them, but if one ever
        # does, run the installer directly rather than mangle its command line
        # (its output may then reach the console, which is the lesser evil).
        $viaCmd = [bool] $LogPath -and ( $Arguments -notmatch '[%^&|<>]' ) -and
                  ( $FilePath -notmatch '[%"]' ) -and ( $LogPath -notmatch '[%"]' )

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow  = $true
        if ( $wd -and ( Test-Path -LiteralPath $wd -PathType 'Container' ) ) { $psi.WorkingDirectory = $wd }

        if ( $viaCmd ) {
            # /d  skip AutoRun   /s /c  run the rest exactly as written
            # <nul  nothing can sit waiting for keyboard input
            $psi.FileName  = Join-Path $env:SystemRoot 'System32\cmd.exe'
            $psi.Arguments = '/d /s /c ""{0}" {1} <nul >>"{2}" 2>&1"' -f $FilePath, $Arguments, $LogPath
        } else {
            $psi.FileName  = $FilePath
            $psi.Arguments = $Arguments
        }

        $since = ( Get-Date ).AddSeconds( -2 )
        $proc  = [System.Diagnostics.Process]::Start( $psi )
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $limit = [TimeSpan]::FromMinutes( $TimeoutMinutes )

        $family   = @{ $proc.Id = $leaf }
        # msiexec is shared by every MSI install on the machine, so its name
        # is no clue; its folder is System32, which is no clue either.
        $treeArgs = @{ Known = $family; Since = $since }
        if ( $leaf -ne 'msiexec.exe' ) {
            $treeArgs.SameName = $leaf
            $folder = Split-Path -Parent $FilePath
            if ( $folder -and $folder -notlike "$env:SystemRoot*" ) { $treeArgs.SameFolder = $folder }
        }
        $lastScan = [TimeSpan]::FromSeconds( -10 )
        $lastDraw = [TimeSpan]::FromSeconds( -10 )

        $showProgress = {
            param( [string] $What )
            if ( $script:CPSProgress -and ( $clock.Elapsed - $lastDraw ).TotalSeconds -ge 1 ) {
                $p = $script:CPSProgress
                Write-Progress -Id $p.Id -Activity $p.Activity -Status $p.Status -PercentComplete $p.Percent `
                               -CurrentOperation ( '{0} - {1}' -f $What, ( Format-CPSDuration $clock.Elapsed ) )
                $lastDraw = $clock.Elapsed
            }
        }

        # --- 1. The process we started ---------------------------------------
        while ( -not $proc.HasExited ) {
            if ( $clock.Elapsed -ge $limit ) {
                # Still running after the timeout. Almost always a dialog
                # waiting for input. Kill it and report clearly, not hang.
                Update-CPSProcessTree @treeArgs
                Stop-CPSProcessTree -Ids @( $family.Keys )
                Start-Sleep -Seconds 2
                Add-CPSInstallerLog -Path $LogPath -Lines @( "[CPS] Stopped after $TimeoutMinutes minutes - it was most likely waiting on a dialog." )
                return @{
                    Success      = $false
                    ExitCode     = -2
                    TimedOut     = $true
                    RebootNeeded = $false
                    Error        = "Gave up after $TimeoutMinutes minutes - the installer was most likely waiting on a dialog."
                }
            }
            # Look often at first, when a bootstrapper is most likely to hand
            # over to something else, then every few seconds.
            $every = $( if ( $clock.Elapsed.TotalSeconds -lt 20 ) { 0.5 } else { 3 } )
            if ( ( $clock.Elapsed - $lastScan ).TotalSeconds -ge $every ) {
                Update-CPSProcessTree @treeArgs
                $lastScan = $clock.Elapsed
            }
            . $showProgress "Running $leaf"
            Start-Sleep -Milliseconds 500
        }
        $proc.WaitForExit()
        $code = $proc.ExitCode

        # --- 2. Anything it left running ---------------------------------------
        # Only installer-looking processes are waited for: plenty of installers
        # start the app itself at the end (Zoom, Dropbox), and that is meant to
        # keep running.
        Update-CPSProcessTree @treeArgs
        $leftDeadline = $clock.Elapsed.Add( [TimeSpan]::FromMinutes( [math]::Max( 5, $TimeoutMinutes ) ) )
        $mainName     = [System.IO.Path]::GetFileNameWithoutExtension( $leaf )
        while ( $true ) {
            $waitingOn = @()
            foreach ( $id in @( $family.Keys ) ) {
                if ( $id -eq $proc.Id ) { continue }
                $n = [System.IO.Path]::GetFileNameWithoutExtension( [string] $family[ $id ] )
                if ( $n -eq 'cmd' -or $n -eq 'conhost' ) { continue }
                if ( $n -notmatch '(?i)msiexec|setup|install|bootstrap|unins|^is-|\.tmp$' -and $n -ne $mainName ) { continue }
                if ( Get-Process -Id $id -ErrorAction SilentlyContinue ) { $waitingOn += "$n.exe" }
            }
            if ( $waitingOn.Count -eq 0 ) { break }
            if ( $clock.Elapsed -ge $leftDeadline ) {
                Add-CPSInstallerLog -Path $LogPath -Lines @( "[CPS] Moved on while still running: $( $waitingOn -join ', ' )" )
                break
            }
            . $showProgress "Waiting for $( $waitingOn[0] ) to finish"
            Start-Sleep -Seconds 1
            if ( ( $clock.Elapsed - $lastScan ).TotalSeconds -ge 3 ) {
                Update-CPSProcessTree @treeArgs
                $lastScan = $clock.Elapsed
            }
        }

        # --- 3. Windows Installer itself ---------------------------------------
        # Covers the msiexec a bootstrapper hands over to even when it slipped
        # out of the family above (if its parent exited between two looks).
        $msiDeadline = $clock.Elapsed.Add( [TimeSpan]::FromMinutes( 10 ) )
        while ( ( Test-CPSMsiBusy ) -and $clock.Elapsed -lt $msiDeadline ) {
            . $showProgress 'Waiting for Windows Installer to finish'
            Start-Sleep -Seconds 1
        }

        Add-CPSInstallerLog -Path $LogPath -Lines @( "[CPS] Exit code $code after $( Format-CPSDuration $clock.Elapsed )" )

        if ( $code -in @( 0, 3010, 1641 ) ) {
            return @{ Success = $true; ExitCode = $code; TimedOut = $false; RebootNeeded = ( $code -in @( 3010, 1641 ) ) }
        }
        return @{ Success = $false; ExitCode = $code; TimedOut = $false; RebootNeeded = $false }

    } catch {
        Add-CPSInstallerLog -Path $LogPath -Lines @( "[CPS] Could not run it: $( $_.Exception.Message )" )
        return @{ Success = $false; ExitCode = -1; TimedOut = $false; RebootNeeded = $false; Error = $_.Exception.Message }
    }
}


# ---------------------------------------------------------------------------
# DRIVER PACKAGES
# ---------------------------------------------------------------------------
# Some apps bring a hardware driver with them (Focusrite Control 2 carries the
# Focusrite USB audio driver). The app's own uninstaller may or may not take
# the driver out of Windows' driver store, so the build checks the driver
# went on, and handback takes off whatever is left.

function Get-CPSDriverPackages {
    <#
        Third-party driver packages in Windows' driver store whose provider
        matches -Provider (a wildcard, e.g. 'Focusrite*'). Returns objects with
        Driver (the oemNN.inf name Windows gave it), OriginalFileName (just
        the file name), ProviderName and Version. Empty if there are none or
        the store cannot be read.
    #>
    param( [Parameter(Mandatory)] [string] $Provider )

    $found = @()
    try {
        # DISM's view, not pnputil's text: pnputil's output is translated,
        # so its "Provider Name:" lines are not there on every Windows.
        $found = @( Get-WindowsDriver -Online -ErrorAction 'Stop' |
                    Where-Object { $_.ProviderName -like $Provider } |
                    ForEach-Object {
                        [pscustomobject] @{
                            Driver           = [string] $_.Driver
                            OriginalFileName = $( if ( $_.OriginalFileName ) { Split-Path -Leaf ( [string] $_.OriginalFileName ) } else { '' } )
                            ProviderName     = [string] $_.ProviderName
                            Version          = [string] $_.Version
                        }
                    } )
    } catch {
        Write-CPSLog "Could not read the driver store - $( $_.Exception.Message )" -Level 'WARN'
    }
    return ,$found
}


function Remove-CPSDriverPackages {
    <#
        Takes every driver package from -Provider out of the driver store (and
        off any device using it, which then falls back to Windows' own driver).
        Logs each one. Returns how many were removed.
    #>
    param(
        [Parameter(Mandatory)] [string] $Provider,
        [switch] $WhatIf
    )

    $removed = 0
    $packages = Get-CPSDriverPackages -Provider $Provider
    if ( $packages.Count -eq 0 ) {
        Write-CPSLog "No $Provider drivers in the driver store" -Level 'SKIP'
        return 0
    }
    $pnputil = Join-Path $env:SystemRoot 'System32\pnputil.exe'
    foreach ( $pkg in $packages ) {
        $what = '{0} driver {1} {2} ({3})' -f $pkg.ProviderName, $pkg.OriginalFileName, $pkg.Version, $pkg.Driver
        if ( $pkg.Driver -notmatch '^oem\d+\.inf$' ) {
            # Only packages Windows filed as third-party. Never one of its own.
            Write-CPSLog "Left $what alone - not a third-party driver package" -Level 'SKIP'
            continue
        }
        if ( $WhatIf ) {
            Write-CPSLog "WOULD REMOVE $what" -Level 'INFO'
            continue
        }
        $out  = & $pnputil /delete-driver $pkg.Driver /uninstall /force 2>&1
        $code = $LASTEXITCODE
        if ( $code -in @( 0, 3010 ) ) {
            Write-CPSLog "Removed $what" -Level 'OK'
            $removed++
        } else {
            Write-CPSLog "Could not remove $what - pnputil returned $code" -Level 'WARN'
            foreach ( $line in @( $out ) ) { if ( "$line".Trim() ) { Write-CPSLog "  $( "$line".Trim() )" -Level 'INFO' } }
        }
    }
    return $removed
}


# ---------------------------------------------------------------------------
# PORTABLE APPS
# ---------------------------------------------------------------------------
# Some tools come as a single program with no installer at all - "PDF to
# PowerPoint" is one (a self-contained .exe that unpacks itself to %TEMP%
# each time it runs). There is nothing to run silently, so "installing" one
# means copying the program into Program Files, where both the CPS and
# Client accounts can run it but a standard user cannot change it, and
# giving it a Start menu entry. Handback takes both away again.

function Install-CPSPortableApp {
    <#
        Copies a portable program from the stick into its folder under
        Program Files and returns @{ Success; Path; Error }.

        -Source can be the program itself or a .zip holding it (a zip inside
        a zip is fine too: a download that was zipped twice still works).
        -LogPath gets a record of what was copied where, like an installer's
        output log.
    #>
    param(
        [Parameter(Mandatory)] [string] $Source,
        [Parameter(Mandatory)] [string] $ExeName,
        [Parameter(Mandatory)] [string] $Folder,
        [string] $LogPath = ''
    )

    if ( $LogPath ) {
        try {
            $logParent = Split-Path -Parent $LogPath
            if ( $logParent -and -not ( Test-Path -LiteralPath $logParent ) ) {
                New-Item -Path $logParent -ItemType 'Directory' -Force | Out-Null
            }
        } catch { $LogPath = '' }
    }
    Add-CPSInstallerLog -Path $LogPath -Lines @( '', "===== $( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' )", "Portable app: $Source", "Copy to:      $Folder\$ExeName" )

    $tmp     = $null
    $partial = $null
    try {
        $exe = $Source

        if ( [System.IO.Path]::GetExtension( $Source ) -ieq '.zip' ) {
            $tmp = Join-Path $env:TEMP ( 'CPSPortable_' + [guid]::NewGuid().ToString( 'N' ) )
            New-Item -Path $tmp -ItemType 'Directory' -Force | Out-Null
            Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
            [System.IO.Compression.ZipFile]::ExtractToDirectory( $Source, ( Join-Path $tmp '0' ) )

            # Open zips found inside the zip, two levels at most.
            $found = $null
            for ( $level = 0; $level -lt 3 -and -not $found; $level++ ) {
                $here  = Join-Path $tmp $level
                $found = Get-ChildItem -LiteralPath $here -Filter $ExeName -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                if ( $found ) { break }
                $inner = @( Get-ChildItem -LiteralPath $here -Filter '*.zip' -File -Recurse -ErrorAction SilentlyContinue )
                if ( $inner.Count -eq 0 ) { break }
                $next = Join-Path $tmp ( $level + 1 )
                $n = 0
                foreach ( $z in $inner ) {
                    $n++
                    [System.IO.Compression.ZipFile]::ExtractToDirectory( $z.FullName, ( Join-Path $next $n ) )
                }
            }
            if ( -not $found ) { throw "there is no '$ExeName' inside $( Split-Path -Leaf $Source )" }
            $exe = $found.FullName
            Add-CPSInstallerLog -Path $LogPath -Lines @( "Unzipped:     $exe" )
        }

        if ( -not ( Test-Path -LiteralPath $Folder ) ) {
            New-Item -Path $Folder -ItemType 'Directory' -Force -ErrorAction 'Stop' | Out-Null
        }

        # Copy under a temporary name and swap it in, so a copy that fails
        # half way (stick pulled out) never leaves a broken program that the
        # next build would take as installed.
        $target  = Join-Path $Folder $ExeName
        $partial = "$target.partial"
        Copy-Item -LiteralPath $exe -Destination $partial -Force -ErrorAction 'Stop'
        if ( ( Get-Item -LiteralPath $partial ).Length -ne ( Get-Item -LiteralPath $exe ).Length ) {
            throw 'the copied file is not the same size as the one on the stick'
        }
        Move-Item -LiteralPath $partial -Destination $target -Force -ErrorAction 'Stop'

        # A program that came from a browser download carries a "from the
        # internet" mark, and the copy keeps it, so Windows would warn
        # whoever opens it. Clear it on the copy (the stick is left alone).
        Unblock-File -LiteralPath $target -ErrorAction SilentlyContinue

        $size = '{0:N0} MB' -f ( ( Get-Item -LiteralPath $target ).Length / 1MB )
        Add-CPSInstallerLog -Path $LogPath -Lines @( "[CPS] Copied $size" )
        return @{ Success = $true; Path = $target; Error = '' }

    } catch {
        $msg = $_.Exception.Message
        Add-CPSInstallerLog -Path $LogPath -Lines @( "[CPS] Could not copy it: $msg" )
        if ( $partial ) { Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue }
        return @{ Success = $false; Path = ''; Error = $msg }
    } finally {
        if ( $tmp ) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}


function Remove-CPSPortableApp {
    <#
        Takes a portable app off again: its Program Files folder and its
        Start menu and desktop shortcuts. Returns $true if anything was there.
    #>
    param(
        [Parameter(Mandatory)] [string] $Folder,
        [string] $ShortcutName = ''
    )

    $removed = $false
    $places = @()
    if ( $ShortcutName ) {
        $places += Join-Path $env:AllUsersProfile "Microsoft\Windows\Start Menu\Programs\$ShortcutName.lnk"
        $places += Join-Path $env:Public "Desktop\$ShortcutName.lnk"
    }
    foreach ( $lnk in $places ) {
        if ( Test-Path -LiteralPath $lnk ) {
            Remove-Item -LiteralPath $lnk -Force -ErrorAction 'Stop'
            $removed = $true
        }
    }

    # Never anything but a folder of its own under Program Files.
    $pf = $env:ProgramFiles.TrimEnd( '\' ) + '\'
    if ( $Folder.TrimEnd( '\' ).Length -le $pf.Length -or -not $Folder.StartsWith( $pf, [System.StringComparison]::OrdinalIgnoreCase ) ) {
        throw "refusing to delete '$Folder' - it is not a folder inside $pf"
    }
    if ( Test-Path -LiteralPath $Folder ) {
        Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction 'Stop'
        $removed = $true
    }
    return $removed
}


# ---------------------------------------------------------------------------
# FOLDERS
# ---------------------------------------------------------------------------

function New-CPSFolders {
    <#
        Creates C:\CPS\Recordings and C:\CPS\Logs and makes them writable by
        every user, so the Client account can record without being an admin.
    #>
    $folders = @( 'C:\CPS', 'C:\CPS\Recordings', 'C:\CPS\Logs' )

    foreach ( $folder in $folders ) {
        if ( Test-Path -LiteralPath $folder ) {
            Write-CPSLog "Folder already exists: $folder" -Level 'SKIP'
        } else {
            New-Item -Path $folder -ItemType 'Directory' -Force | Out-Null
            Write-CPSLog "Created $folder" -Level 'OK'
        }
    }

    # Give the Users group modify rights on C:\CPS so non-admin accounts can
    # write recordings there.
    try {
        $acl  = Get-Acl -LiteralPath 'C:\CPS'
        $sid  = New-Object System.Security.Principal.SecurityIdentifier( 'S-1-5-32-545' )  # BUILTIN\Users
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $sid,
            'Modify',
            'ContainerInherit, ObjectInherit',
            'None',
            'Allow'
        )
        $acl.AddAccessRule( $rule )
        Set-Acl -LiteralPath 'C:\CPS' -AclObject $acl
        Write-CPSLog 'Granted all users modify rights on C:\CPS' -Level 'OK'
    } catch {
        Write-CPSLog "Could not set permissions on C:\CPS - $( $_.Exception.Message )" -Level 'WARN'
    }
}


# ---------------------------------------------------------------------------
# POWER
# ---------------------------------------------------------------------------

function Set-CPSPowerSettings {
    <#
        Stops the laptop going to sleep, blanking the screen, spinning down
        disks or suspending USB devices - on battery as well as mains.

        The USB selective suspend setting matters more than it looks: it is a
        common cause of USB audio interfaces and capture devices dropping out
        during a long show.

        ORDER MATTERS. Everything below is written to whichever power scheme is
        active at the time - powercfg /change and SCHEME_CURRENT both mean "the
        scheme in use right now". So the scheme has to be selected FIRST. If it
        is switched afterwards, every timeout and the USB suspend setting are
        written to the old scheme and then thrown away when the new one becomes
        active - and the log still cheerfully reports them all as applied.
    #>

    # --- Pick the scheme FIRST, so everything below lands on it ---
    if ( $script:CPSConfigCache -and $script:CPSConfigCache.UseHighPerformanceScheme ) {
        try {
            $highPerf = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'   # High performance GUID
            $schemes  = & powercfg.exe /list 2>&1 | Out-String
            if ( $schemes -match $highPerf ) {
                # powercfg is a native command - a non-zero exit does NOT throw,
                # so the catch below would never see a failed switch. Check the
                # exit code, or a blocked /setactive silently sends every
                # setting below to the wrong scheme while the log says OK.
                $null = & powercfg.exe /setactive $highPerf 2>&1
                if ( $LASTEXITCODE -eq 0 ) {
                    Write-CPSLog 'Switched to the High performance power scheme' -Level 'OK'
                } else {
                    Write-CPSLog "Could not switch to High performance (powercfg exit $LASTEXITCODE) - never-sleep settings will be applied to the current scheme instead" -Level 'WARN'
                }
            } else {
                Write-CPSLog 'No High performance scheme on this machine (modern standby laptop) - staying on the current scheme and applying never-sleep timeouts to it' -Level 'SKIP'
            }
        } catch {
            Write-CPSLog 'Could not switch power scheme - applying timeouts to the current one instead' -Level 'WARN'
        }
    }

    # --- Timeouts. 0 means never. ---
    $timeouts = @(
        @{ Setting = 'monitor-timeout-ac';   Label = 'Display off (mains)' }
        @{ Setting = 'monitor-timeout-dc';   Label = 'Display off (battery)' }
        @{ Setting = 'standby-timeout-ac';   Label = 'Sleep (mains)' }
        @{ Setting = 'standby-timeout-dc';   Label = 'Sleep (battery)' }
        @{ Setting = 'hibernate-timeout-ac'; Label = 'Hibernate (mains)' }
        @{ Setting = 'hibernate-timeout-dc'; Label = 'Hibernate (battery)' }
        @{ Setting = 'disk-timeout-ac';      Label = 'Disk off (mains)' }
        @{ Setting = 'disk-timeout-dc';      Label = 'Disk off (battery)' }
    )

    foreach ( $t in $timeouts ) {
        $null = & powercfg.exe /change $t.Setting 0 2>&1
        if ( $LASTEXITCODE -eq 0 ) {
            Write-CPSLog "$( $t.Label ): never" -Level 'OK'
        } else {
            Write-CPSLog "Could not set $( $t.Label )" -Level 'WARN'
        }
    }

    # --- Lid close does nothing (0 = No action) ---
    $subButtons = '4f971e89-eebd-4455-a8de-9e59040e7347'
    $lidAction  = '5ca83367-6e45-459f-a27b-476b1d01c936'
    try {
        $null = & powercfg.exe /setacvalueindex SCHEME_CURRENT $subButtons $lidAction 0 2>&1
        $null = & powercfg.exe /setdcvalueindex SCHEME_CURRENT $subButtons $lidAction 0 2>&1
        Write-CPSLog 'Closing the lid now does nothing' -Level 'OK'
    } catch {
        Write-CPSLog "Could not set lid close action - $( $_.Exception.Message )" -Level 'WARN'
    }

    # --- USB selective suspend off ---
    $subUsb  = '2a737441-1930-4402-8d77-b2bebba308a3'
    $usbSusp = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
    try {
        $null = & powercfg.exe /setacvalueindex SCHEME_CURRENT $subUsb $usbSusp 0 2>&1
        $null = & powercfg.exe /setdcvalueindex SCHEME_CURRENT $subUsb $usbSusp 0 2>&1
        Write-CPSLog 'USB selective suspend disabled (stops USB audio dropouts)' -Level 'OK'
    } catch {
        Write-CPSLog "Could not disable USB selective suspend - $( $_.Exception.Message )" -Level 'WARN'
    }

    # Commit the scheme changes.
    $null = & powercfg.exe /setactive SCHEME_CURRENT 2>&1

    # --- Hibernation off entirely (also removes hiberfil.sys, frees disk) ---
    try {
        $null = & powercfg.exe /hibernate off 2>&1
        Write-CPSLog 'Hibernation disabled' -Level 'OK'
    } catch {
        Write-CPSLog 'Could not disable hibernation' -Level 'WARN'
    }

    # --- Fast startup off ---
    # Fast startup makes "shut down" a partial hibernate, which causes odd
    # driver state on AV interfaces after a restart.
    try {
        $path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
        Set-ItemProperty -LiteralPath $path -Name 'HiberbootEnabled' -Type 'DWord' -Value 0 -Force
        Write-CPSLog 'Fast startup disabled' -Level 'OK'
    } catch {
        Write-CPSLog "Could not disable fast startup - $( $_.Exception.Message )" -Level 'WARN'
    }

    # NOTE: the High performance scheme is selected at the TOP of this function,
    # not here. Switching schemes after the settings above would discard them.
}


function Disable-CPSScreenSaver {
    <#
        Turns off the screen saver and the lock screen timeout for every user,
        including accounts that do not exist yet.

        These are per-user (HKCU) settings, so we write them into the Default
        User hive as well - that is the template Windows copies when it makes
        a new profile.
    #>

    # Values to write. Same set applied to the current user and the default hive.
    $desktopValues = @(
        @{ Name = 'ScreenSaveActive';  Value = '0' }
        @{ Name = 'ScreenSaveTimeOut'; Value = '0' }
        @{ Name = 'ScreenSaverIsSecure'; Value = '0' }
    )

    # --- Current user ---
    try {
        foreach ( $v in $desktopValues ) {
            Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name $v.Name -Value $v.Value -Force
        }
        Remove-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'SCRNSAVE.EXE' -Force -ErrorAction 'SilentlyContinue'
        Write-CPSLog 'Screen saver disabled for the current user' -Level 'OK'
    } catch {
        Write-CPSLog "Could not disable screen saver for current user - $( $_.Exception.Message )" -Level 'WARN'
    }

    # --- Default user hive, so future accounts inherit it ---
    $defaultHive = 'C:\Users\Default\NTUSER.DAT'
    if ( Test-Path -LiteralPath $defaultHive ) {
        try {
            $null = & reg.exe load 'HKU\CPSDefault' $defaultHive 2>&1
            foreach ( $v in $desktopValues ) {
                $null = & reg.exe add 'HKU\CPSDefault\Control Panel\Desktop' /v $v.Name /t REG_SZ /d $v.Value /f 2>&1
            }
            [gc]::Collect()
            Start-Sleep -Milliseconds 500
            $null = & reg.exe unload 'HKU\CPSDefault' 2>&1
            Write-CPSLog 'Screen saver disabled for all future users' -Level 'OK'
        } catch {
            Write-CPSLog "Could not update the default user hive - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    # --- Lock screen timeout (machine-wide) ---
    # Makes the "console lock display off timeout" visible and sets it to never.
    try {
        $lockPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\7516b95f-f776-4464-8c53-06167f40cc99\8EC4B3A5-6868-48c2-BE75-4F3044BE88A7'
        if ( Test-Path -LiteralPath $lockPath ) {
            Set-ItemProperty -LiteralPath $lockPath -Name 'Attributes' -Type 'DWord' -Value 2 -Force
        }
        $null = & powercfg.exe /setacvalueindex SCHEME_CURRENT 7516b95f-f776-4464-8c53-06167f40cc99 8EC4B3A5-6868-48c2-BE75-4F3044BE88A7 0 2>&1
        $null = & powercfg.exe /setdcvalueindex SCHEME_CURRENT 7516b95f-f776-4464-8c53-06167f40cc99 8EC4B3A5-6868-48c2-BE75-4F3044BE88A7 0 2>&1
        $null = & powercfg.exe /setactive SCHEME_CURRENT 2>&1
        Write-CPSLog 'Lock screen display timeout set to never' -Level 'OK'
    } catch {
        Write-CPSLog 'Could not set the lock screen timeout' -Level 'WARN'
    }
}


# ---------------------------------------------------------------------------
# WINDOWS UPDATE
# ---------------------------------------------------------------------------

function Block-CPSUpdateReboots {
    <#
        Updates still download and install, but Windows will never restart the
        machine on its own. This is the single most useful setting on a show
        laptop that gets left running.
    #>

    $auPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    $wuPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'

    $settings = @(
        @{ Path = $auPath; Name = 'NoAutoRebootWithLoggedOnUsers'; Value = 1;
           Why  = 'Never restart while someone is logged on' }
        @{ Path = $auPath; Name = 'AUOptions'; Value = 3;
           Why  = 'Download updates but let a human choose when to install' }
        @{ Path = $auPath; Name = 'AutomaticMaintenanceEnabled'; Value = 0;
           Why  = 'No automatic maintenance window' }
        @{ Path = $wuPath; Name = 'SetAutoRestartNotificationDisable'; Value = 1;
           Why  = 'No restart nag notifications' }
        @{ Path = $wuPath; Name = 'SetAutoRestartDeadline'; Value = 0;
           Why  = 'No forced restart deadline' }
    )

    foreach ( $s in $settings ) {
        try {
            if ( -not ( Test-Path -LiteralPath $s.Path ) ) {
                New-Item -Path $s.Path -Force | Out-Null
            }
            Set-ItemProperty -LiteralPath $s.Path -Name $s.Name -Type 'DWord' -Value $s.Value -Force
            Write-CPSLog $s.Why -Level 'OK'
        } catch {
            Write-CPSLog "Could not set $( $s.Name ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    # Push active hours out to the full 18-hour maximum so the machine treats
    # almost the whole day as "do not disturb".
    try {
        $uxPath = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
        if ( -not ( Test-Path -LiteralPath $uxPath ) ) { New-Item -Path $uxPath -Force | Out-Null }
        Set-ItemProperty -LiteralPath $uxPath -Name 'ActiveHoursStart' -Type 'DWord' -Value 5  -Force
        Set-ItemProperty -LiteralPath $uxPath -Name 'ActiveHoursEnd'   -Type 'DWord' -Value 23 -Force
        Set-ItemProperty -LiteralPath $uxPath -Name 'SmartActiveHoursState' -Type 'DWord' -Value 0 -Force
        Write-CPSLog 'Active hours set to 05:00-23:00' -Level 'OK'
    } catch {
        Write-CPSLog 'Could not set active hours' -Level 'WARN'
    }
}


# ---------------------------------------------------------------------------
# OBS
# ---------------------------------------------------------------------------

function Install-CPSObsSettings {
    <#
        Installs the CPS OBS profile and scene collection.

        OBS keeps its config in %APPDATA%\obs-studio. We write into:
          - C:\Users\Default\AppData\Roaming\obs-studio  (future accounts)
          - every existing user profile on the machine   (CPS, Client, etc.)

        The recording path in the supplied basic.ini points at a specific
        person's user folder, so it is rewritten to C:\CPS\Recordings, which
        exists and is writable on every machine.
    #>

    $obsSource = Join-Path $script:SoftwareDir 'OBS'
    if ( -not ( Test-Path -LiteralPath $obsSource ) ) {
        Write-CPSLog 'No OBS settings on the USB - OBS will start with its own empty "Untitled" profile' -Level 'WARN'
        Write-CPSLog "  to fix: put the CPS profile and scenes in $obsSource on the USB stick" -Level 'INFO'
        Write-CPSLog '  in OBS: Profile > Export puts basic.ini in a folder; Scene Collection > Export gives a .json' -Level 'INFO'
        return
    }

    # --- Locate the profile ini and the scene collection json ---
    #
    # Accept EITHER a zip OR a plain folder. OBS's own Profile > Export writes a
    # FOLDER containing basic.ini - it does not produce a zip - so insisting on
    # a zip meant an extra manual step that was easy to forget, and forgetting
    # it looks exactly like the feature being broken.
    # The scene collection has to be picked out carefully. An exported OBS
    # PROFILE folder also contains service.json, recordEncoder.json and
    # streamEncoder.json - so a plain recursive "*.json" search can easily grab
    # an encoder config and treat it as the scenes, which then silently
    # installs nonsense.
    #
    # Exclude the known profile files by name, and confirm what is left
    # actually looks like a scene collection before using it.
    # The files that make up an OBS profile besides basic.ini. Used both to
    # exclude them from the scene-collection search and to decide what to copy.
    $script:CPSObsProfileFiles = @( 'service.json', 'recordEncoder.json', 'streamEncoder.json' )
    $profileJsonNames = $script:CPSObsProfileFiles

    function Find-CPSObsSceneFile {
        param( [string] $Where )
        foreach ( $candidate in @( Get-ChildItem -LiteralPath $Where -Filter '*.json' -File -Recurse -ErrorAction SilentlyContinue ) ) {
            if ( $profileJsonNames -contains $candidate.Name ) { continue }
            try {
                $raw = Get-Content -LiteralPath $candidate.FullName -Raw -Encoding 'UTF8' -ErrorAction 'Stop'
                try {
                    $probe = $raw | ConvertFrom-Json
                    if ( $probe.name -and ( $probe.PSObject.Properties.Name -contains 'sources' ) ) { return $candidate }
                } catch {
                    # PS 5.1's JSON parser has nesting and length limits that a
                    # big scene collection can trip. Rather than discard a
                    # perfectly good file, fall back to a textual check.
                    if ( $raw -match '"sources"\s*:\s*\[' -and $raw -match '"name"\s*:' ) { return $candidate }
                }
            } catch { }
        }
        return $null
    }

    $sceneJson = Find-CPSObsSceneFile -Where $obsSource

    # Loose basic.ini first - the common case if someone exported straight onto
    # the stick.
    # $profileSourceDir is the folder basic.ini lives in. Everything in it gets
    # copied, because an OBS profile is basic.ini PLUS its encoder json files.
    $basicIni         = $null
    $profileSourceDir = $null

    $found = Get-ChildItem -LiteralPath $obsSource -Filter 'basic.ini' -File -Recurse -ErrorAction SilentlyContinue |
             Select-Object -First 1
    if ( $found ) {
        $basicIni         = $found.FullName
        $profileSourceDir = $found.Directory.FullName
        $extras = @( Get-ChildItem -LiteralPath $profileSourceDir -File -ErrorAction SilentlyContinue |
                     Where-Object { $_.Name -ne 'basic.ini' } | ForEach-Object { $_.Name } )
        Write-CPSLog "Using the OBS profile in $( $found.Directory.Name )" -Level 'INFO'
        if ( $extras.Count -gt 0 ) {
            Write-CPSLog "  bringing its encoder settings too: $( $extras -join ', ' )" -Level 'INFO'
        } else {
            Write-CPSLog '  note: only basic.ini is there, so encoder settings will be OBS defaults. Export the whole profile folder to keep them.' -Level 'WARN'
        }
    }

    # Otherwise fall back to extracting it from a zip.
    if ( -not $basicIni ) {
        $iniZip = Get-ChildItem -LiteralPath $obsSource -Filter '*.zip' -File -ErrorAction SilentlyContinue |
                  Select-Object -First 1
        if ( $iniZip ) {
            $tmp = Join-Path $env:TEMP ( 'CPSObs_' + [guid]::NewGuid().ToString( 'N' ) )
            New-Item -Path $tmp -ItemType 'Directory' -Force | Out-Null
            try {
                Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
                [System.IO.Compression.ZipFile]::ExtractToDirectory( $iniZip.FullName, $tmp )
                $found = Get-ChildItem -LiteralPath $tmp -Filter 'basic.ini' -File -Recurse -ErrorAction SilentlyContinue |
                         Select-Object -First 1
                if ( $found ) {
                    $basicIni         = $found.FullName
                    $profileSourceDir = $found.Directory.FullName
                    Write-CPSLog "Using the OBS profile from $( $iniZip.Name )" -Level 'INFO'

                    # The scene search above only looked at Software\OBS itself.
                    # If the zip carries the scenes too, they would otherwise be
                    # missed and the build would log "profile but no scenes".
                    if ( -not $sceneJson ) {
                        $sceneJson = Find-CPSObsSceneFile -Where $tmp
                        if ( $sceneJson ) { Write-CPSLog "  and the scene collection from the same zip" -Level 'INFO' }
                    }
                } else {
                    Write-CPSLog "$( $iniZip.Name ) does not contain a basic.ini" -Level 'WARN'
                }
            } catch {
                Write-CPSLog "Could not open the OBS settings zip - $( $_.Exception.Message )" -Level 'WARN'
            }
        }
    }

    if ( -not $basicIni -and -not $sceneJson ) {
        # Say what IS in there. "Found nothing" with no detail is the least
        # useful thing a log can tell you when the folder plainly is not empty.
        $listing = @( Get-ChildItem -LiteralPath $obsSource -Recurse -ErrorAction SilentlyContinue |
                      Select-Object -First 15 |
                      ForEach-Object { $_.Name } )
        Write-CPSLog 'The Software\OBS folder has no basic.ini and no .json, so OBS keeps its own empty profile' -Level 'WARN'
        if ( $listing.Count -gt 0 ) {
            Write-CPSLog "  that folder contains: $( $listing -join ', ' )" -Level 'INFO'
        } else {
            Write-CPSLog '  that folder is empty' -Level 'INFO'
        }
        Write-CPSLog '  expected: a basic.ini (from OBS > Profile > Export) and a .json (from Scene Collection > Export)' -Level 'INFO'
        return
    }

    if ( -not $basicIni ) {
        Write-CPSLog 'Found the scenes but no profile (basic.ini) - installing the scenes only' -Level 'WARN'
    }
    if ( -not $sceneJson ) {
        Write-CPSLog 'Found the profile but no scene collection (.json) - installing the profile only' -Level 'WARN'
    }

    # --- Rewrite the recording path to somewhere that exists on every machine ---
    $iniText = $null
    if ( $basicIni ) {
        # -Encoding UTF8 on the READ as well as the write. Without it, PS 5.1
        # decodes a BOM-less file as the system ANSI code page, so any accented
        # character in the source ini is turned to mojibake before it is written
        # back out as UTF-8.
        $iniText = Get-Content -LiteralPath $basicIni -Raw -Encoding 'UTF8'

        # OBS escapes backslashes in its ini files, so C:\CPS\Recordings has to
        # be written as C:\\CPS\\Recordings.
        #
        # Use the .NET Replace method rather than PowerShell's -replace here.
        # -replace treats the pattern as a regex, and getting the backslash
        # count right through two layers of escaping is a classic way to end up
        # with C:\\\\CPS\\\\Recordings - which OBS silently fails to write to.
        $recPath = 'C:\CPS\Recordings'
        if ( $script:CPSConfigCache -and $script:CPSConfigCache.ObsRecordingPath ) {
            $recPath = $script:CPSConfigCache.ObsRecordingPath
        }
        $escaped = $recPath.Replace( '\', '\\' )

        # There are three separate output paths in an OBS profile - simple mode,
        # advanced mode, and the custom FFmpeg output. All three are set, so the
        # recording lands in the same place whichever mode someone switches to.
        $pathKeys = @( 'FilePath', 'RecFilePath', 'FFFilePath' )
        $setAny = $false

        foreach ( $key in $pathKeys ) {
            if ( $iniText -match ( '(?m)^' + $key + '=' ) ) {
                $iniText = $iniText -replace ( '(?m)^' + $key + '=.*$' ), "$key=$escaped"
                $setAny = $true
            }
        }

        if ( $setAny ) {
            Write-CPSLog "OBS recording path set to $recPath" -Level 'OK'
        } else {
            # No output path in the profile at all - add one.
            $iniText = $iniText -replace '(?m)^\[SimpleOutput\]', "[SimpleOutput]`r`nFilePath=$escaped"
            Write-CPSLog "OBS had no recording path set - added $recPath" -Level 'OK'
        }
    }

    # --- Work out which profiles to write into ---
    $targets = @()
    $targets += 'C:\Users\Default\AppData\Roaming\obs-studio'

    Get-ChildItem -LiteralPath 'C:\Users' -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin @( 'Default', 'Default User', 'Public', 'All Users' ) } |
        ForEach-Object { $targets += ( Join-Path $_.FullName 'AppData\Roaming\obs-studio' ) }

    # --- Work out what the profile and scene collection are ACTUALLY called ---
    #
    # This is the bit that matters. OBS matches a profile by the Name stored
    # inside its basic.ini, and a scene collection by the name stored inside its
    # .json - NOT by the folder or file name. If global.ini points at a name
    # that does not exist, OBS silently falls back to defaults and it looks like
    # nothing was installed at all.
    #
    # So rather than assuming a name, read it out of the files themselves.

    $profileName = 'CPS'
    if ( $iniText -and $iniText -match '(?m)^Name=(.+)$' ) {
        $profileName = $Matches[1].Trim()
    } elseif ( $script:CPSConfigCache -and $script:CPSConfigCache.ObsProfileName ) {
        $profileName = $script:CPSConfigCache.ObsProfileName
    }

    $sceneName = 'CPS'
    if ( $sceneJson ) {
        try {
            $sceneObj = Get-Content -LiteralPath $sceneJson.FullName -Raw -Encoding 'UTF8' | ConvertFrom-Json
            if ( $sceneObj.name ) { $sceneName = $sceneObj.name }
        } catch {
            Write-CPSLog "Could not read the scene collection name - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    # OBS names the folder and file after the collection, with characters that
    # are illegal in filenames stripped out.
    $invalid     = [System.IO.Path]::GetInvalidFileNameChars()
    $profileDirName = ( $profileName.ToCharArray() | ForEach-Object { if ( $invalid -contains $_ ) { '_' } else { $_ } } ) -join ''
    $sceneFileName  = ( $sceneName.ToCharArray()   | ForEach-Object { if ( $invalid -contains $_ ) { '_' } else { $_ } } ) -join ''

    Write-CPSLog "OBS profile is called '$profileName' (folder: $profileDirName)" -Level 'INFO'
    Write-CPSLog "OBS scene collection is called '$sceneName' (file: $sceneFileName.json)" -Level 'INFO'

    foreach ( $obsRoot in $targets ) {
        try {
            $profileDir = Join-Path $obsRoot "basic\profiles\$profileDirName"
            $sceneDir   = Join-Path $obsRoot 'basic\scenes'

            # Only create the profile folder if there is actually a basic.ini
            # to put in it. An empty profile folder that global.ini points at is
            # exactly the "profile exists but is blank" symptom being fixed.
            if ( $iniText ) { New-Item -Path $profileDir -ItemType 'Directory' -Force | Out-Null }
            New-Item -Path $sceneDir -ItemType 'Directory' -Force | Out-Null

            # Copy the WHOLE profile folder, not just basic.ini.
            #
            # An OBS profile is more than one file. Alongside basic.ini sit
            # recordEncoder.json, streamEncoder.json and service.json, and those
            # hold the encoder, bitrate and quality settings. Copying only
            # basic.ini gave a profile that appeared in the list but recorded
            # with OBS's stock encoder settings rather than the ones CPS chose -
            # which is the sort of thing you discover after the show.
            # WHITELIST, not "everything except basic.ini".
            #
            # If someone exports straight into Software\OBS then basic.ini sits
            # in that folder itself, and a blanket copy would push the scene
            # json, any zip and any stray installer into every user's OBS
            # profile folder - once per account on the machine.
            if ( $profileSourceDir -and ( Test-Path -LiteralPath $profileSourceDir ) ) {
                foreach ( $extra in $script:CPSObsProfileFiles ) {
                    $src = Join-Path $profileSourceDir $extra
                    if ( Test-Path -LiteralPath $src ) {
                        Copy-Item -LiteralPath $src -Destination ( Join-Path $profileDir $extra ) -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            # basic.ini last, because it is the one we rewrote in memory.
            #
            # WriteAllText with UTF8Encoding($false), NOT Set-Content -Encoding
            # UTF8. In Windows PowerShell 5.1 that switch always writes a BOM,
            # and OBS's ini parser does not tolerate one - the first line comes
            # through as "<BOM>[General]", which is not recognised as a section
            # header, so the whole file is ignored.
            if ( $iniText ) {
                [System.IO.File]::WriteAllText(
                    ( Join-Path $profileDir 'basic.ini' ),
                    $iniText,
                    ( New-Object System.Text.UTF8Encoding( $false ) ) )
            }
            if ( $sceneJson ) {
                Copy-Item -LiteralPath $sceneJson.FullName -Destination ( Join-Path $sceneDir "$sceneFileName.json" ) -Force
            }

            # global.ini tells OBS which profile and scene collection to open.
            #
            #   Profile / SceneCollection          = the NAME inside the file
            #   ProfileDir / SceneCollectionFile   = the folder / filename
            #
            # These are not interchangeable. Getting them crossed over is why
            # the profile appeared to be missing.
            #
            # FirstRun=true stops the auto-configuration wizard appearing.
            # Only name what was actually installed. Pointing global.ini at a
            # profile or collection that is not there makes OBS fall back to
            # defaults, which looks exactly like nothing was installed at all -
            # so on the profile-only or scenes-only paths, say nothing about
            # the half that is missing rather than naming a phantom.
            $basicLines = @( '[Basic]' )
            if ( $iniText ) {
                $basicLines += "Profile=$profileName"
                $basicLines += "ProfileDir=$profileDirName"
            }
            if ( $sceneJson ) {
                $basicLines += "SceneCollection=$sceneName"
                $basicLines += "SceneCollectionFile=$sceneFileName"
            }

            # Parentheses are load-bearing. -join binds TIGHTER than + in
            # PowerShell, so without them this reads as
            #     @(...) + ($basicLines -join "`r`n")
            # which produces a four-element ARRAY, and WriteAllText below needs
            # a string.
            $globalIni = ( @( '[General]', 'FirstRun=true', '' ) + $basicLines ) -join "`r`n"
            # Same BOM trap as basic.ini above - a BOM here hides [General],
            # which loses FirstRun=true and pops the OBS setup wizard on site.
            [System.IO.File]::WriteAllText(
                ( Join-Path $obsRoot 'global.ini' ),
                ( $globalIni + "`r`n" ),
                ( New-Object System.Text.UTF8Encoding( $false ) ) )

            # --- Clear out OBS's own empty "Untitled" profile and scenes -----
            #
            # OBS creates these the first time it runs. Left in place they sit
            # in the Profile and Scene Collection menus looking like real
            # options, and picking one gives a blank screen with no sources -
            # which at a venue reads as "the CPS setup is broken".
            #
            # Only ever removed once ours has been written, and never if CPS's
            # own profile happens to be called Untitled.
            # IMPORTANT: "Untitled" is not always empty.
            #
            # It is the name OBS gives its default profile - but it is also the
            # name a real operator's settings end up under if they never renamed
            # anything. On a sub-hire, that is the HIRE COMPANY'S OWN OBS setup,
            # on their laptop, which is not ours to delete.
            #
            # So: delete it only when it is genuinely untouched. If it has
            # anything in it, rename it out of the way instead, so it stops
            # cluttering the menu but is still there if anyone wants it back.
            if ( $iniText -and $profileDirName -ne 'Untitled' ) {
                $untitledProfile = Join-Path $obsRoot 'basic\profiles\Untitled'
                if ( Test-Path -LiteralPath $untitledProfile ) {
                    # A default profile is basic.ini and nothing else. Encoder
                    # json files mean somebody configured it.
                    $hasRealSettings = @( Get-ChildItem -LiteralPath $untitledProfile -File -ErrorAction SilentlyContinue |
                                          Where-Object { $script:CPSObsProfileFiles -contains $_.Name } ).Count -gt 0

                    if ( $hasRealSettings ) {
                        $parked = "$untitledProfile.before-CPS"
                        if ( Test-Path -LiteralPath $parked ) { Remove-Item -LiteralPath $parked -Recurse -Force -ErrorAction SilentlyContinue }
                        Move-Item -LiteralPath $untitledProfile -Destination $parked -Force -ErrorAction SilentlyContinue
                        Write-CPSLog '  the existing Untitled profile had real settings in it - renamed to Untitled.before-CPS rather than deleted' -Level 'WARN'
                    } else {
                        Remove-Item -LiteralPath $untitledProfile -Recurse -Force -ErrorAction SilentlyContinue
                        if ( -not ( Test-Path -LiteralPath $untitledProfile ) ) {
                            Write-CPSLog '  removed the empty Untitled profile' -Level 'OK'
                        }
                    }
                }
            }

            if ( $sceneJson -and $sceneFileName -ne 'Untitled' ) {
                $untitledScene = Join-Path $sceneDir 'Untitled.json'
                if ( Test-Path -LiteralPath $untitledScene ) {
                    # An untouched default collection has no sources in it.
                    $sceneIsEmpty = $false
                    try {
                        $u = Get-Content -LiteralPath $untitledScene -Raw -Encoding 'UTF8' -ErrorAction 'Stop' | ConvertFrom-Json
                        $sceneIsEmpty = ( @( $u.sources ).Count -eq 0 )
                    } catch { }

                    if ( $sceneIsEmpty ) {
                        Remove-Item -LiteralPath $untitledScene -Force -ErrorAction SilentlyContinue
                        Write-CPSLog '  removed the empty Untitled scene collection' -Level 'OK'
                    } else {
                        Move-Item -LiteralPath $untitledScene -Destination "$untitledScene.before-CPS" -Force -ErrorAction SilentlyContinue
                        Write-CPSLog '  the existing Untitled scenes had sources in them - renamed to Untitled.json.before-CPS rather than deleted' -Level 'WARN'
                    }
                }
            }

            # Four levels up, not three. $obsRoot is
            #   C:\Users\<who>\AppData\Roaming\obs-studio
            # so three Split-Paths land on "AppData" and every line of this log
            # said "installed for AppData", which made it impossible to confirm
            # which accounts actually got the profile.
            $who = Split-Path ( Split-Path ( Split-Path ( Split-Path $obsRoot -Parent ) -Parent ) -Parent ) -Leaf
            Write-CPSLog "OBS profile and scenes installed for $who" -Level 'OK'
        } catch {
            Write-CPSLog "Could not write OBS settings to $obsRoot - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    Write-CPSLog 'NOTE: the CPS scene collection expects Blackmagic Web Presenter hardware. Sources will show as missing until that kit is plugged in.' -Level 'INFO'
}


# ---------------------------------------------------------------------------
# BRANDING
# ---------------------------------------------------------------------------

function Set-CPSWallpaper {
    <#
        Sets the CPS wallpaper and lock screen.

        NOTE ON OVERLAP WITH THE ANSWER FILE
        ------------------------------------
        The Schneegans answer file also sets the wallpaper. This is not
        redundant, for two reasons:

          1. The answer file DOWNLOADS the image during Windows setup. On an
             offline build that fails silently and you get no branding. This
             function prefers a copy cached on the USB at
             Software\Branding\Wallpaper.jpg, so it works with no network.

          2. Sub-hire laptops never go through the answer file at all, so this
             is the only thing that brands them.

        On a fresh build with internet, both run and the result is the same -
        it just gets set twice, which costs nothing.
    #>

    $target = 'C:\CPS\Wallpaper.jpg'
    if ( -not ( Test-Path -LiteralPath 'C:\CPS' ) ) {
        New-Item -Path 'C:\CPS' -ItemType 'Directory' -Force | Out-Null
    }

    # --- Get the image ---
    $localName = 'Wallpaper.jpg'
    if ( $script:CPSConfigCache -and $script:CPSConfigCache.WallpaperLocalName ) {
        $localName = $script:CPSConfigCache.WallpaperLocalName
    }
    $localCopy = Join-Path $script:SoftwareDir "Branding\$localName"

    $gotImage = $false
    if ( Test-Path -LiteralPath $localCopy ) {
        Copy-Item -LiteralPath $localCopy -Destination $target -Force
        Write-CPSLog 'Wallpaper taken from the USB (no internet needed)' -Level 'OK'
        $gotImage = $true
    } else {
        Write-CPSLog "No cached wallpaper at $localCopy - falling back to downloading it. Run CPS MENU.cmd option 3 to cache it, which is faster and works offline." -Level 'WARN'
        $url = 'https://i.postimg.cc/ZKn5vZnH/CPS-Wallpaper-2023-copy.jpg'
        if ( $script:CPSConfigCache -and $script:CPSConfigCache.WallpaperUrl ) {
            $url = $script:CPSConfigCache.WallpaperUrl
        }

        # Retry, and give it longer than 30 seconds.
        #
        # A real build failed here with "the operation has timed out" on a
        # machine that definitely had internet. The host is an image-sharing
        # site, which is a weak thing for a build tool to depend on - slow, rate
        # limited, and filtered on plenty of corporate and venue networks. Two
        # attempts at 60 seconds costs at most two minutes in the worst case and
        # gets the branding right far more often.
        #
        # This whole branch is the FALLBACK. The fix for a slow network is to
        # cache the image on the USB, not to wait longer.
        # Download to a temporary file and only move it into place once it looks
        # like a real image. Writing straight to $target would mean that on a
        # re-deploy, a failed download overwrites a perfectly good wallpaper that
        # the registry already points at - so the desktop and lock screen end up
        # showing a truncated file or an HTML error page.
        $ProgressPreference = 'SilentlyContinue'
        $tempTarget = "$target.download"

        foreach ( $attempt in 1..2 ) {
            try {
                Invoke-WebRequest -Uri $url -OutFile $tempTarget -UseBasicParsing -TimeoutSec 60 -ErrorAction 'Stop'

                # A truncated or error-page response would otherwise be set as
                # the wallpaper and look like a corrupt image on the desktop.
                $size = ( Get-Item -LiteralPath $tempTarget -ErrorAction SilentlyContinue ).Length
                if ( -not $size -or $size -lt 10KB ) {
                    throw "downloaded file is only $size bytes - that is not the wallpaper"
                }

                Move-Item -LiteralPath $tempTarget -Destination $target -Force -ErrorAction 'Stop'
                Write-CPSLog "Wallpaper downloaded ($( [math]::Round( $size / 1KB ) ) KB)" -Level 'OK'
                $gotImage = $true
                break
            } catch {
                Remove-Item -LiteralPath $tempTarget -Force -ErrorAction SilentlyContinue
                if ( $attempt -lt 2 ) {
                    Write-CPSLog "Wallpaper download attempt $attempt failed - $( $_.Exception.Message ). Retrying once." -Level 'WARN'
                    Start-Sleep -Seconds 3
                } else {
                    Write-CPSLog "Could not get the wallpaper - $( $_.Exception.Message )" -Level 'WARN'
                    Write-CPSLog "FIX THIS PROPERLY: put a copy at Software\Branding\$localName on the USB, or run CPS MENU.cmd option 3 which does it for you. Then builds never need the internet for branding." -Level 'INFO'
                }
            }
        }
    }

    if ( -not $gotImage ) { return }

    # --- Lock screen, machine-wide ---
    try {
        $csp = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'
        if ( -not ( Test-Path -LiteralPath $csp ) ) { New-Item -Path $csp -Force | Out-Null }
        Set-ItemProperty -LiteralPath $csp -Name 'LockScreenImagePath'   -Type 'String' -Value $target -Force
        Set-ItemProperty -LiteralPath $csp -Name 'LockScreenImageUrl'    -Type 'String' -Value $target -Force
        Set-ItemProperty -LiteralPath $csp -Name 'LockScreenImageStatus' -Type 'DWord'  -Value 1 -Force
        Write-CPSLog 'Lock screen image set' -Level 'OK'
    } catch {
        Write-CPSLog "Could not set the lock screen - $( $_.Exception.Message )" -Level 'WARN'
    }

    # --- Desktop wallpaper for the current user, applied immediately ---
    try {
        Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'WallPaper'  -Value $target -Force
        Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'WallpaperStyle' -Value '10' -Force
        Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'TileWallpaper'  -Value '0'  -Force

        if ( -not ( 'CPSWallpaperSetter' -as [type] ) ) {
            Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class CPSWallpaperSetter {
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
    public static void Apply(string path) {
        SystemParametersInfo(20, 0, path, 3);
    }
}
'@
        }
        [CPSWallpaperSetter]::Apply( $target )
        Write-CPSLog 'Desktop wallpaper applied' -Level 'OK'
    } catch {
        Write-CPSLog "Could not apply the desktop wallpaper - $( $_.Exception.Message )" -Level 'WARN'
    }

    # --- Default user hive, so new accounts get it too ---
    $defaultHive = 'C:\Users\Default\NTUSER.DAT'
    if ( Test-Path -LiteralPath $defaultHive ) {
        try {
            $null = & reg.exe load 'HKU\CPSWall' $defaultHive 2>&1
            $null = & reg.exe add 'HKU\CPSWall\Control Panel\Desktop' /v 'WallPaper'      /t REG_SZ /d $target /f 2>&1
            $null = & reg.exe add 'HKU\CPSWall\Control Panel\Desktop' /v 'WallpaperStyle' /t REG_SZ /d '10'    /f 2>&1
            [gc]::Collect()
            Start-Sleep -Milliseconds 500
            $null = & reg.exe unload 'HKU\CPSWall' 2>&1
            Write-CPSLog 'Wallpaper set for all future users' -Level 'OK'
        } catch {
            Write-CPSLog 'Could not set the wallpaper for future users' -Level 'WARN'
        }
    }
}


# ---------------------------------------------------------------------------
# ACCOUNTS
# ---------------------------------------------------------------------------

function New-CPSAccounts {
    <#
        Creates the CPS admin account and the restricted Client account.
        Used on sub-hire laptops - a fresh CPS build already has these from
        the answer file, so this quietly does nothing there.
    #>

    $adminName  = 'CPS'
    $adminPass  = ''
    $clientName = 'Client'
    $clientPass = ''

    if ( $script:CPSConfigCache ) {
        if ( $script:CPSConfigCache.AdminAccountName )     { $adminName  = $script:CPSConfigCache.AdminAccountName }
        if ( $script:CPSConfigCache.AdminAccountPassword ) { $adminPass  = $script:CPSConfigCache.AdminAccountPassword }
        if ( $script:CPSConfigCache.ClientAccountName )    { $clientName = $script:CPSConfigCache.ClientAccountName }
        if ( $null -ne $script:CPSConfigCache.ClientAccountPassword ) { $clientPass = $script:CPSConfigCache.ClientAccountPassword }
    }

    # --- CPS administrator ---
    if ( Get-LocalUser -Name $adminName -ErrorAction SilentlyContinue ) {
        Write-CPSLog "Account '$adminName' already exists" -Level 'SKIP'
    } elseif ( [string]::IsNullOrEmpty( $adminPass ) ) {
        # The password is no longer written into the scripts (they are kept on
        # GitHub). It is set per stick in CPS-Local.ps1. Refuse rather than
        # create an administrator account with no password.
        Write-CPSLog "Could not create '$adminName' - no admin password is set on this stick" -Level 'FAIL'
        Write-CPSLog '  to fix: CPS MENU.cmd -> option 6 -> set the admin password, then run this again' -Level 'INFO'
    } else {
        try {
            $secure = ConvertTo-SecureString $adminPass -AsPlainText -Force
            New-LocalUser -Name $adminName -Password $secure -FullName $adminName `
                          -PasswordNeverExpires -AccountNeverExpires -ErrorAction 'Stop' | Out-Null
            Add-LocalGroupMember -Group 'Administrators' -Member $adminName -ErrorAction 'Stop'
            Write-CPSLog "Created administrator account '$adminName'" -Level 'OK'
        } catch {
            Write-CPSLog "Could not create '$adminName' - $( $_.Exception.Message )" -Level 'FAIL'
        }
    }

    # --- Client, standard user ---
    if ( Get-LocalUser -Name $clientName -ErrorAction SilentlyContinue ) {
        Write-CPSLog "Account '$clientName' already exists" -Level 'SKIP'
    } else {
        try {
            if ( [string]::IsNullOrEmpty( $clientPass ) ) {
                # NO -PasswordNeverExpires HERE. New-LocalUser puts -NoPassword and
                # -PasswordNeverExpires in different parameter sets, so combining
                # them fails every time with "Parameter set cannot be resolved
                # using the specified named parameters" and the Client account is
                # never created. An account with no password has no password to
                # expire, so nothing is lost by leaving it off.
                New-LocalUser -Name $clientName -NoPassword -FullName $clientName `
                              -AccountNeverExpires -ErrorAction 'Stop' | Out-Null

                # Belt and braces. /passwordreq:no allows the blank password
                # (New-LocalUser -NoPassword already does this, but it is cheap
                # insurance if a machine has a policy nudging it back).
                # /logonpasswordchg:no is the one that stops Windows demanding a
                # password change at first sign-in, on a machine where nobody is
                # standing there to do it.
                $null = & net.exe user $clientName /passwordreq:no /logonpasswordchg:no 2>&1
                if ( $LASTEXITCODE -ne 0 ) {
                    Write-CPSLog "  net.exe user returned $LASTEXITCODE setting the password flags on '$clientName' - check it can sign in without being asked to change a password" -Level 'WARN'
                }
            } else {
                $secure = ConvertTo-SecureString $clientPass -AsPlainText -Force
                New-LocalUser -Name $clientName -Password $secure -FullName $clientName `
                              -PasswordNeverExpires -AccountNeverExpires -ErrorAction 'Stop' | Out-Null
            }
            Add-LocalGroupMember -Group 'Users' -Member $clientName -ErrorAction 'SilentlyContinue'
            Write-CPSLog "Created standard account '$clientName'" -Level 'OK'
        } catch {
            Write-CPSLog "Could not create '$clientName' - $( $_.Exception.Message )" -Level 'FAIL'
        }
    }

    # Passwords never expire, machine-wide.
    try {
        $null = & net.exe accounts /maxpwage:UNLIMITED 2>&1
        Write-CPSLog 'Passwords set never to expire' -Level 'OK'
    } catch { }
}


# ---------------------------------------------------------------------------
# FIREWALL
# ---------------------------------------------------------------------------

function Set-CPSFirewallRules {
    <#
        d&b R1 and Dante Controller both find devices using mDNS (Bonjour).
        If the firewall blocks it, the software opens fine but finds nothing on
        the network - which looks like a broken switch and wastes an hour on site.
    #>

    # --- mDNS, both directions ---
    $mdnsRules = @(
        @{ Name = 'CPS - mDNS in (UDP 5353)';  Direction = 'Inbound';  Protocol = 'UDP'; Port = 5353 }
        @{ Name = 'CPS - mDNS out (UDP 5353)'; Direction = 'Outbound'; Protocol = 'UDP'; Port = 5353 }
    )

    foreach ( $r in $mdnsRules ) {
        try {
            if ( Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue ) {
                Write-CPSLog "Firewall rule already present: $( $r.Name )" -Level 'SKIP'
                continue
            }
            New-NetFirewallRule -DisplayName $r.Name -Direction $r.Direction -Action 'Allow' `
                                -Protocol $r.Protocol -LocalPort $r.Port -Profile 'Any' `
                                -ErrorAction 'Stop' | Out-Null
            Write-CPSLog "Added firewall rule: $( $r.Name )" -Level 'OK'
        } catch {
            Write-CPSLog "Could not add $( $r.Name ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    # --- Specific executables that need to talk on the show network ---
    #
    # These are SEARCHED FOR, not hardcoded. The previous version pinned them to
    # "Program Files (x86)" and every one of them was skipped on a real build,
    # with the log cheerfully reporting "not installed yet" for software that had
    # just been installed a minute earlier. The consequences only show up at a
    # venue, as Dante or R1 seeing no devices.
    #
    # Two reasons hardcoding fails here:
    #   - Dante Controller 4.x is 64-bit, so it lives in Program Files, not (x86).
    #     Exactly the same trap that was already fixed once for app DETECTION.
    #   - d&b put mDNSResponder.exe under a version-numbered folder, so the path
    #     changes with every release.
    #
    # Searching a couple of vendor folders costs a fraction of a second and
    # survives both.
    $vendorRoots = @( $env:ProgramFiles, ${env:ProgramFiles(x86)} ) | Where-Object { $_ }

    function Find-CPSFirewallTarget {
        param(
            [string]   $Vendor,      # e.g. 'Audinate'
            [string[]] $FileNames    # e.g. @('DanteController.exe')
        )
        $found = @()
        foreach ( $root in $vendorRoots ) {
            $base = Join-Path $root $Vendor
            if ( -not ( Test-Path -LiteralPath $base ) ) { continue }
            foreach ( $fn in $FileNames ) {
                $found += @(
                    Get-ChildItem -LiteralPath $base -Filter $fn -File -Recurse -ErrorAction SilentlyContinue |
                        Select-Object -ExpandProperty 'FullName'
                )
            }
        }
        return @( $found | Sort-Object -Unique )
    }

    $exeTargets = @(
        @{ Label = 'd&b mDNSResponder'; Vendor = 'd&b audiotechnik'; Files = @( 'mDNSResponder.exe' ) }
        @{ Label = 'Dante Controller';  Vendor = 'Audinate';         Files = @( 'DanteController.exe', 'Dante Controller.exe' ) }
        @{ Label = 'Dante Discovery';   Vendor = 'Audinate';         Files = @( 'mDNSResponder.exe' ) }
        @{ Label = 'Dante Via';         Vendor = 'Audinate';         Files = @( 'DanteVia.exe' ) }
    )

    foreach ( $t in $exeTargets ) {
        # @() at the call site, not just inside the helper - PowerShell unrolls
        # an array on return, so a single hit would come back as a bare string.
        $paths = @( Find-CPSFirewallTarget -Vendor $t.Vendor -FileNames $t.Files )
        if ( $paths.Count -eq 0 ) {
            Write-CPSLog "Not installed, no firewall rule needed: $( $t.Label )" -Level 'SKIP'
            continue
        }

        foreach ( $p in $paths ) {
            # Name the rule after the FOLDER the executable is in, not after its
            # position in the list. d&b put mDNSResponder.exe under a version
            # numbered folder, so a numbered suffix would reshuffle on upgrade:
            # the old rule would survive pointing at a path that no longer
            # exists, the new binary would stay blocked, and the duplicate check
            # would match the stale rule and skip creating the one that matters.
            $folder   = Split-Path -Leaf ( Split-Path -Parent $p )
            $ruleName = $( if ( $paths.Count -gt 1 ) { "CPS - $( $t.Label ) [$folder]" } else { "CPS - $( $t.Label )" } )
            try {
                if ( Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue ) {
                    Write-CPSLog "Firewall rule already present: $ruleName" -Level 'SKIP'
                    continue
                }
                New-NetFirewallRule -DisplayName $ruleName -Direction 'Inbound' -Action 'Allow' `
                                    -Program $p -Profile 'Any' -ErrorAction 'Stop' | Out-Null
                Write-CPSLog "Added firewall rule: $ruleName  ->  $p" -Level 'OK'
            } catch {
                Write-CPSLog "Could not add $ruleName - $( $_.Exception.Message )" -Level 'WARN'
            }
        }
    }

    # Make sure the machine treats unknown networks as Private, otherwise the
    # Public firewall profile blocks discovery on show networks.
    try {
        Get-NetConnectionProfile -ErrorAction SilentlyContinue |
            Where-Object { $_.NetworkCategory -eq 'Public' } |
            ForEach-Object {
                Set-NetConnectionProfile -InterfaceIndex $_.InterfaceIndex -NetworkCategory 'Private' -ErrorAction SilentlyContinue
                Write-CPSLog "Network '$( $_.Name )' set to Private" -Level 'OK'
            }
    } catch {
        Write-CPSLog 'Could not change network profiles to Private' -Level 'WARN'
    }
}


# ---------------------------------------------------------------------------
# DEBLOAT
# ---------------------------------------------------------------------------

function Remove-CPSBloat {
    <#
        .SYNOPSIS
        Removes consumer apps, for every existing user and for future accounts.

        .DESCRIPTION
        Two passes are needed and the order matters:

          1. Remove-AppxPackage -AllUsers      strips it from existing profiles
          2. Remove-AppxProvisionedPackage     stops NEW accounts getting it

        Doing them the other way round can leave orphaned per-user registrations
        that break Store repair later.

        The list is explicit rather than a wildcard sweep. Piping everything
        into Remove-AppxPackage is the single most common way to break a
        Windows build - it catches winget, the Store, Defender's UI and the
        framework packages everything else depends on.
    #>

    # -----------------------------------------------------------------------
    # Things a live-events laptop has no use for.
    # -----------------------------------------------------------------------
    $targets = @(
        # Games
        'Microsoft.MicrosoftSolitaireCollection'

        # Xbox. Note that XboxIdentityProvider and Xbox.TCUI are deliberately
        # NOT here - other Store apps depend on them for sign-in and UI.
        'Microsoft.GamingApp'
        'Microsoft.XboxApp'
        'Microsoft.XboxGamingOverlay'
        'Microsoft.XboxGameOverlay'
        'Microsoft.XboxSpeechToTextOverlay'

        # Copilot and the AI surfaces
        'Microsoft.Copilot'
        'Microsoft.Windows.AIHub'
        'Microsoft.M365Companions'
        'Microsoft.Windows.Ai.Copilot.Provider'

        # The "Microsoft 365 Copilot" app - formerly the Office Hub tile.
        # This is only a launcher. It has nothing to do with the real
        # Microsoft 365 Apps install, which is a separate Click-to-Run product.
        'Microsoft.MicrosoftOfficeHub'

        # Consumer clutter
        'Clipchamp.Clipchamp'
        'Microsoft.BingNews'
        'Microsoft.News'
        'Microsoft.BingWeather'
        'Microsoft.BingSearch'
        'MSTeams'
        'MicrosoftTeams'
        'LinkedInforWindows'
        'MicrosoftCorporationII.MicrosoftFamily'
        'Microsoft.WindowsFeedbackHub'
        'Microsoft.Getstarted'
        'Microsoft.MicrosoftOfficeHub'
    )

    # -----------------------------------------------------------------------
    # Never remove these, whatever a debloat guide says.
    # -----------------------------------------------------------------------
    $protected = @(
        'Microsoft.DesktopAppInstaller'      # winget
        'Microsoft.WindowsStore'
        'Microsoft.ScreenSketch'             # Snipping Tool
        'Microsoft.WindowsCamera'            # used to test webcams and capture cards
        'Microsoft.WindowsCalculator'
        'Microsoft.WindowsNotepad'
        'Microsoft.WindowsTerminal'
        'Microsoft.SecHealthUI'              # Windows Security UI
        'Microsoft.GetHelp'                  # see note below
        'MicrosoftCorporationII.QuickAssist' # see note below
        'Microsoft.XboxIdentityProvider'
        'Microsoft.Xbox.TCUI'
        'Microsoft.Windows.Photos'
    )

    Write-CPSLog 'Keeping Get Help - on Windows 11 24H2 and later the network, audio and printer troubleshooters live inside it, and removing it breaks them.' -Level 'INFO'
    Write-CPSLog 'Keeping Quick Assist - it is the built-in way to remote onto a machine with no software to install.' -Level 'INFO'

    $removed = 0
    $failed  = 0

    foreach ( $target in ( $targets | Select-Object -Unique ) ) {

        if ( $protected -contains $target ) {
            Write-CPSLog "REFUSING to remove protected package $target" -Level 'WARN'
            continue
        }

        $pattern = "*$target*"
        $didSomething = $false

        # --- Pass 1: existing user profiles ---
        #
        # A real build logged "could not remove <app> for all users" for nearly
        # every package, so the apps stayed on the profile that ran the deploy.
        #
        # -AllUsers is the unreliable part. It fails with 0x80073D19 ("an error
        # occurred because a user was logged off") whenever a package is STAGED
        # for a profile that is not currently loaded - which on a sub-hire
        # laptop is the normal state of affairs, because the hire company's own
        # accounts are sitting there logged off. It also fails with 0x80073CFA
        # for genuine inbox apps that cannot be removed at all.
        #
        # Those two need telling apart, and the old code did neither: it
        # discarded the error and logged SKIP, which reads as "nothing to do".
        #
        # So: try -AllUsers, and if it fails, remove per user SID instead, which
        # is a supported parameter set and does not care whether the profile is
        # loaded. Only give up once both have failed.
        $stillPresent = $false
        try {
            $installed = Get-AppxPackage -Name $pattern -AllUsers -ErrorAction SilentlyContinue |
                         Where-Object { -not $_.IsFramework -and $protected -notcontains $_.Name }

            foreach ( $pkg in $installed ) {
                $gone = $false

                try {
                    Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction 'Stop'
                    $gone = $true
                } catch {
                    $allUsersError = $_.Exception.Message

                    # Fall back to removing it for each user that actually has
                    # it installed. Staged-only entries are skipped - there is
                    # nothing registered for those, and pass 2 handles them.
                    $sids = @()
                    try {
                        $sids = @(
                            $pkg.PackageUserInformation |
                                Where-Object { $_.InstallState -eq 'Installed' } |
                                ForEach-Object {
                                    if ( $_.UserSecurityId -and $_.UserSecurityId.Sid ) { $_.UserSecurityId.Sid }
                                    elseif ( "$( $_.UserSecurityId )" -match '(S-1-[0-9-]+)' ) { $Matches[1] }
                                }
                        )
                    } catch { }

                    $perUser = 0
                    foreach ( $sid in ( $sids | Where-Object { $_ } | Select-Object -Unique ) ) {
                        try {
                            Remove-AppxPackage -Package $pkg.PackageFullName -User $sid -ErrorAction 'Stop'
                            $perUser++
                        } catch { }
                    }

                    if ( $perUser -gt 0 ) {
                        $gone = $true
                        Write-CPSLog "  $( $pkg.Name ): -AllUsers refused it, removed per user instead ($perUser profile(s))" -Level 'OK'
                    } else {
                        $stillPresent = $true
                        # Log the real error. Without it there is no way to tell
                        # a genuinely unremovable inbox app from a fixable one.
                        Write-CPSLog "  could not remove $( $pkg.Name ) from existing profiles - $allUsersError" -Level 'WARN'
                    }
                }

                if ( $gone ) { $didSomething = $true }
            }
        } catch { }

        # --- Pass 2: stop future accounts getting it ---
        try {
            $provisioned = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                           Where-Object { $_.DisplayName -like $pattern -or $_.PackageName -like $pattern }
            foreach ( $prov in $provisioned ) {
                try {
                    Remove-AppxProvisionedPackage -Online -AllUsers -PackageName $prov.PackageName -ErrorAction 'Stop' | Out-Null
                    $didSomething = $true
                } catch {
                    Write-CPSLog "  could not deprovision $( $prov.DisplayName )" -Level 'SKIP'
                }
            }
        } catch { }

        # Be honest about which half worked. "Removed X" was previously logged
        # whenever EITHER pass did something - so a package that was only
        # deprovisioned (blocked for new accounts, but still sitting on the
        # profile you are looking at) reported as removed.
        if ( $didSomething -and -not $stillPresent ) {
            Write-CPSLog "Removed $target" -Level 'OK'
            $removed++
        } elseif ( $didSomething -and $stillPresent ) {
            Write-CPSLog "$target blocked for new accounts, but it is still installed on at least one existing profile" -Level 'WARN'
            $removed++
        } elseif ( $stillPresent ) {
            Write-CPSLog "$target could not be removed" -Level 'WARN'
        } else {
            Write-CPSLog "$target was not present" -Level 'SKIP'
        }
    }

    # -----------------------------------------------------------------------
    # Copilot is Store-delivered and often survives Remove-AppxPackage.
    # winget is more reliable for this one specifically.
    # -----------------------------------------------------------------------
    if ( Get-Command 'winget.exe' -ErrorAction SilentlyContinue ) {
        try {
            $null = & winget.exe uninstall --id 'Microsoft.Copilot_8wekyb3d8bbwe' `
                        --accept-source-agreements --disable-interactivity 2>&1
            Write-CPSLog 'Asked winget to remove the Copilot app as well' -Level 'OK'
        } catch { }
    }

    Write-CPSLog "Debloat finished - removed $removed package(s)" -Level 'OK'

    # -----------------------------------------------------------------------
    # Stop Windows quietly putting it all back.
    # -----------------------------------------------------------------------
    Block-CPSBloatReturning
}


function Block-CPSBloatReturning {
    <#
        Stops Windows re-installing consumer apps after a feature update or a
        new user logging on.

        IMPORTANT: DisableWindowsConsumerFeatures - the setting every guide
        recommends - is documented by Microsoft as Enterprise/Education only.
        On Windows 11 Pro it is not guaranteed to do anything. It is set here
        anyway because it costs nothing, but the settings that actually do the
        work on Pro are the per-user ContentDeliveryManager values, which are
        honoured on every edition.
    #>

    # --- Machine-wide policies. Mostly Enterprise-only, set defensively. ---
    $cloud = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
    $policies = @(
        @{ Path = $cloud; Name = 'DisableThirdPartySuggestions';      Value = 1; Why = 'Blocks third-party app suggestions (works on Pro)' }
        @{ Path = $cloud; Name = 'DisableWindowsConsumerFeatures';    Value = 1; Why = 'Blocks consumer app auto-install (Enterprise only, set anyway)' }
        @{ Path = $cloud; Name = 'DisableSoftLanding';                Value = 1; Why = 'No tips and tricks popups' }
        @{ Path = $cloud; Name = 'DisableCloudOptimizedContent';      Value = 1; Why = 'No cloud-delivered suggestions' }
        @{ Path = $cloud; Name = 'DisableConsumerAccountStateContent';Value = 1; Why = 'No Microsoft 365 adverts in Settings' }
        @{ Path = $cloud; Name = 'DisableWindowsSpotlightFeatures';   Value = 1; Why = 'No Spotlight adverts' }

        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'; Name = 'HideRecommendedSection'; Value = 1; Why = 'Hides the Recommended section in Start' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'; Name = 'HideRecentlyAddedApps';  Value = 1; Why = 'Hides recently added apps in Start' }

        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; Name = 'AllowNewsAndInterests'; Value = 0; Why = 'Widgets off (works on Pro)' }

        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortana'; Value = 0; Why = 'Cortana off' }
    )

    foreach ( $p in $policies ) {
        try {
            if ( -not ( Test-Path -LiteralPath $p.Path ) ) { New-Item -Path $p.Path -Force | Out-Null }
            Set-ItemProperty -LiteralPath $p.Path -Name $p.Name -Type 'DWord' -Value $p.Value -Force
            Write-CPSLog $p.Why -Level 'OK'
        } catch {
            Write-CPSLog "Could not set $( $p.Name )" -Level 'WARN'
        }
    }

    # --- The per-user settings that actually work on Pro ---
    Set-CPSUserBloatSettings -HiveRoot 'HKCU:'

    # --- And the same for every future account ---
    Set-CPSDefaultHiveSettings
}


function Set-CPSUserBloatSettings {
    <#
        Writes the ContentDeliveryManager values that stop the Store silently
        installing suggested apps. These are per-user and are honoured on every
        edition of Windows, which is why they matter more than the policies
        above on a Pro machine.
    #>
    param( [string] $HiveRoot = 'HKCU:' )

    $cdm = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
    $cdmValues = @(
        'SilentInstalledAppsEnabled'          # the important one - silent app installs
        'PreInstalledAppsEnabled'
        'OemPreInstalledAppsEnabled'
        'PreInstalledAppsEverEnabled'
        'ContentDeliveryAllowed'
        'FeatureManagementEnabled'
        'SoftLandingEnabled'
        'SystemPaneSuggestionsEnabled'
        'RotatingLockScreenOverlayEnabled'
        'SubscribedContent-310093Enabled'
        'SubscribedContent-314559Enabled'
        'SubscribedContent-338388Enabled'
        'SubscribedContent-338389Enabled'
        'SubscribedContent-338393Enabled'
        'SubscribedContent-353694Enabled'
        'SubscribedContent-353696Enabled'
        'SubscribedContent-353698Enabled'
    )

    try {
        if ( -not ( Test-Path -LiteralPath $cdm ) ) { New-Item -Path $cdm -Force | Out-Null }
        foreach ( $v in $cdmValues ) {
            Set-ItemProperty -LiteralPath $cdm -Name $v -Type 'DWord' -Value 0 -Force -ErrorAction SilentlyContinue
        }
        Write-CPSLog 'Store will no longer silently install suggested apps' -Level 'OK'
    } catch {
        Write-CPSLog "Could not write ContentDeliveryManager settings - $( $_.Exception.Message )" -Level 'WARN'
    }

    $advanced = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    try {
        if ( -not ( Test-Path -LiteralPath $advanced ) ) { New-Item -Path $advanced -Force | Out-Null }
        Set-ItemProperty -LiteralPath $advanced -Name 'Start_IrisRecommendations' -Type 'DWord' -Value 0 -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath $advanced -Name 'ShowCopilotButton'         -Type 'DWord' -Value 0 -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath $advanced -Name 'TaskbarDa'                 -Type 'DWord' -Value 0 -Force -ErrorAction SilentlyContinue
        Write-CPSLog 'Start recommendations, Copilot button and Widgets button hidden' -Level 'OK'
    } catch { }

    $polExplorer = "$HiveRoot\Software\Policies\Microsoft\Windows\Explorer"
    try {
        if ( -not ( Test-Path -LiteralPath $polExplorer ) ) { New-Item -Path $polExplorer -Force | Out-Null }
        Set-ItemProperty -LiteralPath $polExplorer -Name 'DisableSearchBoxSuggestions' -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath $polExplorer -Name 'HideRecommendedSection'      -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue
        Write-CPSLog 'Web search removed from the Start menu' -Level 'OK'
    } catch { }

    $engagement = "$HiveRoot\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement"
    try {
        if ( -not ( Test-Path -LiteralPath $engagement ) ) { New-Item -Path $engagement -Force | Out-Null }
        Set-ItemProperty -LiteralPath $engagement -Name 'ScoobeSystemSettingEnabled' -Type 'DWord' -Value 0 -Force -ErrorAction SilentlyContinue
        Write-CPSLog 'The "finish setting up your device" nag is disabled' -Level 'OK'
    } catch { }
}


function Set-CPSDefaultHiveSettings {
    <#
        Applies the same per-user settings to the Default profile, so every
        account created afterwards inherits them.

        The Default profile is a registry hive file on disk. It has to be
        loaded, written to, and unloaded again - and the unload fails if
        PowerShell still holds a handle, which is why the garbage collect and
        the pause are not optional.
    #>

    $hiveFile = 'C:\Users\Default\NTUSER.DAT'
    if ( -not ( Test-Path -LiteralPath $hiveFile ) ) {
        Write-CPSLog 'No Default user hive found - future accounts will not inherit these settings' -Level 'WARN'
        return
    }

    $mountPoint = 'HKLM\CPSDefault'

    try {
        $null = & reg.exe load $mountPoint $hiveFile 2>&1
        if ( $LASTEXITCODE -ne 0 ) {
            Write-CPSLog 'Could not load the Default user hive - skipping settings for future accounts' -Level 'WARN'
            return
        }

        Set-CPSUserBloatSettings -HiveRoot 'Registry::HKLM\CPSDefault'

        # AI settings for future users too.
        $ai = 'Registry::HKLM\CPSDefault\Software\Policies\Microsoft\Windows\WindowsAI'
        if ( -not ( Test-Path -LiteralPath $ai ) ) { New-Item -Path $ai -Force | Out-Null }
        Set-ItemProperty -LiteralPath $ai -Name 'DisableAIDataAnalysis' -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath $ai -Name 'DisableClickToDo'      -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue

        $copilot = 'Registry::HKLM\CPSDefault\Software\Policies\Microsoft\Windows\WindowsCopilot'
        if ( -not ( Test-Path -LiteralPath $copilot ) ) { New-Item -Path $copilot -Force | Out-Null }
        Set-ItemProperty -LiteralPath $copilot -Name 'TurnOffWindowsCopilot' -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue

        Write-CPSLog 'Settings applied to the Default profile - new accounts will inherit them' -Level 'OK'

    } catch {
        Write-CPSLog "Problem writing the Default user hive - $( $_.Exception.Message )" -Level 'WARN'
    } finally {
        # Release the handle before unloading, or the hive is left mounted and
        # the Default profile can end up corrupted.
        [gc]::Collect()
        [gc]::WaitForPendingFinalizers()
        Start-Sleep -Seconds 2
        $null = & reg.exe unload $mountPoint 2>&1
        if ( $LASTEXITCODE -ne 0 ) {
            Start-Sleep -Seconds 3
            $null = & reg.exe unload $mountPoint 2>&1
        }
    }
}


# ---------------------------------------------------------------------------
# VLC
# ---------------------------------------------------------------------------

function Set-CPSVlcFirstRun {
    <#
        Stops VLC's first-run questions for every account.

        The first time VLC opens it asks a "Privacy and Network Access Policy"
        question (may it look up album art and check for updates?), and later
        it offers updates. On a client's screen that is noise, and the Client
        account is a standard user who could not install an update anyway.

        VLC keeps its settings per account in %APPDATA%\vlc\vlcrc and fills in
        anything missing with its defaults, so a vlcrc with just these lines is
        complete:

            qt-privacy-ask=0           do not ask the privacy question
            qt-updates-notif=0         do not offer updates
            metadata-network-access=0  the answer to the question: no lookups

        Written into the Default profile, so every account created from now on
        starts with it (on a fresh build that is CPS and Client, because this
        runs during Windows Setup), and into any existing profile that has
        never run VLC. A vlcrc that already exists is left alone: that account
        has chosen its own settings.
    #>
    $lines = @(
        '# Written by the CPS build: no first-run privacy question, no update pop-ups.'
        '[qt]'
        'qt-privacy-ask=0'
        'qt-updates-notif=0'
        '[core]'
        'metadata-network-access=0'
    )

    $profiles = @()
    $usersDir = Join-Path $env:SystemDrive 'Users'
    $default  = Join-Path $usersDir 'Default'
    if ( Test-Path -LiteralPath $default ) { $profiles += $default }
    try {
        $profiles += @( Get-CimInstance -ClassName 'Win32_UserProfile' -ErrorAction 'Stop' |
                        Where-Object { -not $_.Special -and $_.LocalPath -and ( Test-Path -LiteralPath $_.LocalPath ) } |
                        ForEach-Object { $_.LocalPath } )
    } catch { }

    $written = 0
    foreach ( $p in ( $profiles | Select-Object -Unique ) ) {
        $dir  = Join-Path $p 'AppData\Roaming\vlc'
        $file = Join-Path $dir 'vlcrc'
        if ( Test-Path -LiteralPath $file ) { continue }
        try {
            if ( -not ( Test-Path -LiteralPath $dir ) ) { New-Item -Path $dir -ItemType 'Directory' -Force -ErrorAction 'Stop' | Out-Null }
            # VLC reads vlcrc as UTF-8; no byte order mark, to be safe.
            [System.IO.File]::WriteAllLines( $file, [string[]] $lines, ( New-Object System.Text.UTF8Encoding( $false ) ) )
            $written++
        } catch {
            Write-CPSLog "  could not write VLC's settings for $p - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
    Write-CPSLog "VLC will not ask its first-run privacy question or offer updates ($written profile(s), including new accounts)" -Level 'OK'
}


# ---------------------------------------------------------------------------
# SHORTCUTS
# ---------------------------------------------------------------------------

function New-CPSAllUsersShortcut {
    <#
        Creates a Start menu shortcut visible to every account on the machine.

        Needed for applications installed by unpacking rather than by a real
        installer - those put the files in place and nothing else, so without
        this the program exists but nobody can find it.

        Writes to the ALL USERS start menu (C:\ProgramData\...), not the
        current user's, so the Client account gets it too.
    #>
    param(
        [Parameter(Mandatory)] [string] $Target,
        [Parameter(Mandatory)] [string] $Name,
        [string] $Arguments = '',
        [switch] $AlsoDesktop
    )

    if ( -not ( Test-Path -LiteralPath $Target ) ) {
        Write-CPSLog "  cannot make a shortcut for $Name - $Target is not there" -Level 'WARN'
        return
    }

    # $env:AllUsersProfile, not $envAllUsersProfile. The latter is a
    # PSAppDeployToolkit variable that appears in a lot of published scripts
    # and silently evaluates to an empty string in plain PowerShell - which
    # would put the shortcut at the root of the current drive.
    $startMenu = Join-Path $env:AllUsersProfile 'Microsoft\Windows\Start Menu\Programs'
    $places    = @( $startMenu )
    if ( $AlsoDesktop ) { $places += Join-Path $env:Public 'Desktop' }

    foreach ( $place in $places ) {
        try {
            if ( -not ( Test-Path -LiteralPath $place ) ) {
                New-Item -Path $place -ItemType 'Directory' -Force -ErrorAction 'Stop' | Out-Null
            }

            $lnk      = Join-Path $place "$Name.lnk"
            $shell    = New-Object -ComObject 'WScript.Shell'
            $shortcut = $shell.CreateShortcut( $lnk )
            $shortcut.TargetPath       = $Target
            $shortcut.WorkingDirectory = Split-Path -Parent $Target
            if ( $Arguments ) { $shortcut.Arguments = $Arguments }
            $shortcut.Description = $Name
            $shortcut.Save()

            Write-CPSLog "  shortcut created: $lnk" -Level 'OK'
        } catch {
            Write-CPSLog "  could not create the $Name shortcut in $place - $( $_.Exception.Message )" -Level 'WARN'
        } finally {
            # Release the COM object, or the script can hang on to it and the
            # PowerShell process refuses to exit cleanly.
            if ( $shell ) {
                try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject( $shell ) } catch { }
                $shell = $null
            }
        }
    }
}


# ---------------------------------------------------------------------------
# DEFAULT BROWSER
# ---------------------------------------------------------------------------

function Set-CPSDefaultBrowser {
    <#
        Makes Google Chrome the default browser - for accounts that have not
        logged on yet.

        READ THIS BEFORE CHANGING IT, because the obvious approaches do not
        work and it looks like this function is doing too little.

        Windows does not permit setting the default browser by script. Since
        February 2024 a kernel driver, UCPD.sys, blocks writes to the UserChoice
        keys for http, https and .pdf, and the value is guarded by a hash that
        includes machine-specific entropy. It cannot be precomputed, and
        writing the key directly is rejected or silently reverted. Third-party
        tools that compute the hash exist; they are unsigned, they break every
        time Microsoft changes the algorithm, and they have no place in a kit
        that has to work at a venue.

        The supported route is an OEM associations XML imported with DISM.
        Windows applies it to each user at THAT USER'S FIRST LOGON. So:

          - Accounts that have never logged on  -> get Chrome.
          - The account running this right now  -> keeps whatever it has.

        On a fresh CPS build this function is not the one that matters - the
        system script in the answer file does the same import during setup,
        before any profile exists, so both CPS and Client get Chrome.

        On a SUB-HIRE there is no answer file, so this runs instead. It is
        ordered BEFORE the Accounts task deliberately: the CPS and Client
        accounts it creates are new, so they pick this up at first logon. The
        hire company's own account, already logged in, will not - and nothing
        can change that without user interaction.
    #>

    # $PSScriptRoot, not $PSCommandPath. Inside a function, $PSCommandPath
    # resolves to the CALLING script (Deploy-CPS.ps1 or Handback-CPS.ps1), which
    # happens to be the right folder today only because they all sit in System\.
    # $PSScriptRoot is always this file's own folder.
    $xml = Join-Path $PSScriptRoot 'CPS-DefaultApps.xml'
    if ( -not ( Test-Path -LiteralPath $xml ) ) {
        Write-CPSLog "CPS-DefaultApps.xml not found at $xml - default browser not changed" -Level 'WARN'
        return
    }

    # If Chrome is not installed, the ProgId in the XML resolves to nothing and
    # Windows discards the entry without saying so. Worth flagging rather than
    # reporting a success that will not happen.
    $chromeThere = @(
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ }

    if ( -not $chromeThere ) {
        Write-CPSLog 'Chrome is not installed yet - importing the associations anyway, but they will only take effect for accounts created after Chrome is present' -Level 'WARN'
    }

    # The import REPLACES Windows' own list of defaults (Photos for pictures
    # and so on), it does not add to it. Keep Windows' list the first time,
    # so handback can put it back for the hire company's new accounts. Only
    # when it is not ours already (a re-run, or a laptop CPS built).
    Save-CPSWindowsDefaultApps

    try {
        $proc = Start-Process -FilePath 'dism.exe' `
                              -ArgumentList @( '/online', "/import-defaultappassociations:`"$xml`"" ) `
                              -PassThru -WindowStyle 'Hidden' -ErrorAction 'Stop'
        $null = $proc.Handle   # without this, .ExitCode is empty once DISM has exited

        if ( -not $proc.WaitForExit( 5 * 60 * 1000 ) ) {
            try { $proc.Kill() } catch { }
            Write-CPSLog 'DISM took longer than 5 minutes and was stopped - default browser not changed' -Level 'WARN'
            return
        }

        if ( $proc.ExitCode -eq 0 ) {
            Write-CPSLog 'Default apps set for accounts that have not logged on yet: Chrome for the web and PDFs, Photos for pictures, VLC for video and audio' -Level 'OK'
        } else {
            Write-CPSLog "DISM returned $( $proc.ExitCode ) - default browser not changed" -Level 'WARN'
        }
    } catch {
        Write-CPSLog "Could not import default app associations - $( $_.Exception.Message )" -Level 'WARN'
    }

    Set-CPSChromeDefaultCheckOff
    Test-CPSDefaultBrowser
    Test-CPSDefaultViewers
}


$script:CPSWindowsDefaultAppsBackup = Join-Path $env:SystemRoot 'System32\OEMDefaultAssociations.before-CPS.xml'

function Save-CPSWindowsDefaultApps {
    <#
        Keeps a copy of Windows' own default-apps list
        (C:\Windows\System32\OEMDefaultAssociations.xml) before CPS replaces
        it, so handback can put it back. Does nothing if a copy is already
        kept, or if the list there is already CPS's (it names ChromeHTML).
    #>
    $oem = Join-Path $env:SystemRoot 'System32\OEMDefaultAssociations.xml'
    try {
        if ( Test-Path -LiteralPath $script:CPSWindowsDefaultAppsBackup ) { return }
        if ( -not ( Test-Path -LiteralPath $oem ) ) { return }
        $text = [System.IO.File]::ReadAllText( $oem )
        if ( $text -match 'ChromeHTML' ) { return }
        Copy-Item -LiteralPath $oem -Destination $script:CPSWindowsDefaultAppsBackup -Force -ErrorAction 'Stop'
        Write-CPSLog "Kept Windows' own default apps list for handback ($script:CPSWindowsDefaultAppsBackup)" -Level 'INFO'
    } catch {
        Write-CPSLog "Could not keep a copy of Windows' own default apps list - $( $_.Exception.Message )" -Level 'WARN'
    }
}


function Test-CPSDefaultViewers {
    <#
        Checks, for the account running the build, that pictures open in
        Photos and video and audio in VLC (CPS-DefaultApps.xml), and says why
        not if they do not. Same timing rules as Test-CPSDefaultBrowser: the
        account's profile must be created after VLC was installed.

        JPEGs once had NO app at all on a CPS laptop (RJC, Dec 2026) because
        the defaults file replaced Windows' own list and only named Chrome.
        This catches that kind of gap on the build screen.
    #>
    $photos = 'AppX43hnxtbyyps62jhe9sqpdzxn1790zetc'
    $checks = @(
        @{ Id = '.jpg'; Want = $photos;              Label = 'pictures (.jpg)'; App = 'Photos' }
        @{ Id = '.png'; Want = $photos;              Label = 'pictures (.png)'; App = 'Photos' }
        @{ Id = '.mp4'; Want = 'VLC.mp4.Document';   Label = 'video (.mp4)';    App = 'VLC' }
        @{ Id = '.mp3'; Want = 'VLC.mp3.Document';   Label = 'audio (.mp3)';    App = 'VLC' }
    )
    $wrong = @()
    foreach ( $c in $checks ) {
        $have = Get-CPSDefaultProgId -Identifier $c.Id
        if ( $have -ne $c.Want ) { $wrong += ( '{0} open in {1}' -f $c.Label, $( if ( $have ) { $have } else { 'nothing' } ) ) }
    }
    if ( $wrong.Count -eq 0 ) {
        Write-CPSLog "Pictures open in Photos and video and audio in VLC for $env:USERNAME" -Level 'OK'
        return
    }

    if ( ( Get-Variable -Name 'Mode' -ValueOnly -ErrorAction 'SilentlyContinue' ) -eq 'SubHire' ) {
        Write-CPSLog "This account ($env:USERNAME) keeps its own default apps ($( $wrong -join '; ' )). New accounts get Photos and VLC." -Level 'INFO'
        return
    }

    $why = ''
    $vlcExe = Join-Path $env:ProgramFiles 'VideoLAN\VLC\vlc.exe'
    $profileMade = $null
    try { $profileMade = ( Get-Item -LiteralPath $env:USERPROFILE -Force -ErrorAction 'Stop' ).CreationTime } catch { }
    if ( -not ( Test-Path -LiteralPath $vlcExe ) ) {
        $why = ' VLC is not installed.'
    } else {
        $vlcMade = $null
        try { $vlcMade = ( Get-Item -LiteralPath ( Split-Path $vlcExe ) -ErrorAction 'Stop' ).CreationTime } catch { }
        if ( $profileMade -and $vlcMade -and $profileMade -lt $vlcMade ) {
            $why = " VLC was installed at $( $vlcMade.ToString( 'HH:mm' ) ), after this account first signed in at $( $profileMade.ToString( 'HH:mm' ) ); Windows only applies the defaults at an account's first sign-in. Windows Setup should have installed it: see C:\CPS\Logs\CPS-SetupApps.log."
        }
    }
    Write-CPSLog "Default apps are not all as CPS-DefaultApps.xml sets them for $env:USERNAME ($( $wrong -join '; ' )).$why" -Level 'WARN'
}


function Set-CPSChromeDefaultCheckOff {
    <#
        Stops Chrome asking to be made the default browser.

        Chrome's own "make me the default" prompt is separate from what Windows
        actually uses. On the 8 Dec 2026 build Windows had Chrome for http,
        https and .html (links opened in Chrome), yet Chrome still asked. The
        CPS default is decided by CPS-DefaultApps.xml and checked by
        Test-CPSDefaultBrowser, so Chrome has no reason to ask staff or clients.

        Google's documented machine policy for this: DefaultBrowserSettingEnabled
        = 0 means Chrome never checks whether it is the default and greys out
        its "Make default" button. Handback removes it again.
    #>
    $key = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    try {
        if ( -not ( Test-Path -LiteralPath $key ) ) { New-Item -Path $key -Force -ErrorAction 'Stop' | Out-Null }
        New-ItemProperty -LiteralPath $key -Name 'DefaultBrowserSettingEnabled' -PropertyType 'DWord' -Value 0 -Force -ErrorAction 'Stop' | Out-Null
        Write-CPSLog 'Chrome will not ask to be made the default browser (Chrome policy DefaultBrowserSettingEnabled = 0)' -Level 'OK'
    } catch {
        Write-CPSLog "Could not set Chrome's default browser policy - $( $_.Exception.Message )" -Level 'WARN'
    }
}


function Get-CPSDefaultProgId {
    <#
        The ProgId Windows actually uses for one protocol (http, https) or file
        type (.pdf) for the CURRENT user. Read-only.

        Newer Windows 11 builds keep the choice in a UserChoiceLatest key next
        to the older UserChoice one; when both exist, UserChoiceLatest is the
        one in force.
    #>
    param( [Parameter(Mandatory)] [string] $Identifier )

    $base = if ( $Identifier.StartsWith( '.' ) ) {
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Identifier"
    } else {
        "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$Identifier"
    }

    foreach ( $key in @( 'UserChoiceLatest', 'UserChoice' ) ) {
        try {
            $id = ( Get-ItemProperty -LiteralPath ( Join-Path $base $key ) -Name 'ProgId' -ErrorAction 'Stop' ).ProgId
            if ( $id ) { return $id }
        } catch { }
    }
    return $null
}


function Test-CPSDefaultBrowser {
    <#
        Checks, for the account running the build, whether Windows really made
        Chrome the default, and if not, says WHY - so a build never quietly
        leaves Edge in charge again (Chrome's own "make me the default" prompt
        was the only sign of it before).

        Windows applies the associations file once, as the account's profile
        is created, and only for apps already installed at that moment. So for
        this account the answer is decided by three times:

          - when this account's profile was created (its first sign-in)
          - when Chrome was installed
          - when the associations file was imported

        A profile that existed before either of the other two can never pick
        it up (that is a sub-hire's own account, which is expected and only
        logged). One created after both should show ChromeHTML; if it does not,
        something else changed it and that is worth a warning.

        On a fresh build the CPS account signs in after Windows Setup, so
        Setup's system script (C:\Windows\Setup\Scripts\CPS-System.log) must
        have installed Chrome and imported the file. Its Chrome and DISM lines
        are copied into the log when the check fails.
    #>

    $want = @{ 'http' = 'ChromeHTML'; 'https' = 'ChromeHTML'; '.pdf' = 'ChromePDF' }
    $have = @{}
    foreach ( $id in $want.Keys ) { $have[$id] = Get-CPSDefaultProgId -Identifier $id }

    $summary = ( @( 'http', 'https', '.pdf' ) | ForEach-Object {
        '{0} = {1}' -f $_, $( if ( $have[$_] ) { $have[$_] } else { '(Windows default)' } )
    } ) -join ', '

    $wrong = @( $want.Keys | Where-Object { $have[$_] -ne $want[$_] } )
    if ( $wrong.Count -eq 0 ) {
        Write-CPSLog "Chrome is the default browser and PDF viewer for $env:USERNAME ($summary)" -Level 'OK'
        return
    }

    # When did this account, Chrome and the associations file arrive?
    $profileMade = $null
    try { $profileMade = ( Get-Item -LiteralPath $env:USERPROFILE -Force -ErrorAction 'Stop' ).CreationTime } catch { }

    $chromeMade = $null
    foreach ( $exe in @( "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
                         "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe" ) ) {
        if ( Test-Path -LiteralPath $exe ) {
            try { $chromeMade = ( Get-Item -LiteralPath ( Split-Path $exe ) -ErrorAction 'Stop' ).CreationTime } catch { }
            break
        }
    }

    $setupLog = Join-Path $env:SystemRoot 'Setup\Scripts\CPS-System.log'

    $why = if ( -not $chromeMade ) {
        'Chrome is not installed.'
    } elseif ( $profileMade -and $profileMade -lt $chromeMade ) {
        "this account first signed in at $( $profileMade.ToString( 'HH:mm' ) ), before Chrome was installed at $( $chromeMade.ToString( 'HH:mm' ) ). Windows only applies the defaults at an account's first sign-in, and only for apps already there."
    } else {
        'Chrome was there before this account first signed in, so Windows should have applied it. Something changed the default afterwards, or the associations file was not imported in time.'
    }

    # $Mode is Deploy-CPS.ps1's own parameter (Build or SubHire).
    if ( ( Get-Variable -Name 'Mode' -ValueOnly -ErrorAction 'SilentlyContinue' ) -eq 'SubHire' ) {
        # Expected: the hire company's own account was signed in long before.
        Write-CPSLog "This account ($env:USERNAME) keeps its own defaults ($summary) - Windows does not allow that to be changed by script. New accounts get Chrome." -Level 'INFO'
        return
    }

    Write-CPSLog "Chrome is NOT the default for $env:USERNAME ($summary): $why" -Level 'WARN'

    if ( Test-Path -LiteralPath $setupLog ) {
        $lines = @( Get-Content -LiteralPath $setupLog -ErrorAction 'SilentlyContinue' |
                    Where-Object { $_ -match 'Chrome|DISM|DefaultApps|associations' } )
        if ( $lines.Count -gt 0 ) {
            Write-CPSLog "What Windows Setup's system script reported ($setupLog):" -Level 'INFO'
            foreach ( $l in $lines ) { Write-CPSLog "    $( $l.Trim() )" -Level 'INFO' }
        } else {
            Write-CPSLog "$setupLog has no Chrome or DISM lines - the answer file's System script is probably an old one without the Chrome step" -Level 'WARN'
        }
    } else {
        Write-CPSLog "$setupLog does not exist - the answer file did not run the CPS System script during Windows Setup" -Level 'WARN'
    }
}


# ---------------------------------------------------------------------------
# AI FEATURES
# ---------------------------------------------------------------------------

function Disable-CPSAIFeatures {
    <#
        Turns off Recall, Copilot and Click-to-Do.

        Recall matters more than the rest on a machine like this: it
        periodically screenshots everything on screen and stores it locally. On
        a laptop handling a client's unreleased product presentation, that is a
        genuine confidentiality problem rather than a preference.
    #>

    $settings = @(
        # --- Recall. All Pro-supported. ---
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableAIDataAnalysis';  Value = 1; Why = 'Recall disabled (no screenshotting)' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'AllowRecallEnablement'; Value = 0; Why = 'Recall cannot be switched back on' }
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'TurnOffSavingSnapshots'; Value = 1; Why = 'Recall snapshots off' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableAIDataAnalysis';  Value = 1; Why = 'Recall disabled for this user' }

        # --- Click-to-Do ---
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableClickToDo'; Value = 1; Why = 'Click-to-Do disabled' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableClickToDo'; Value = 1; Why = 'Click-to-Do disabled for this user' }

        # --- Copilot. The policy is deprecated, so removing the app in the
        #     debloat step is what really does it - but set this too. ---
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'; Name = 'TurnOffWindowsCopilot'; Value = 1; Why = 'Copilot off (machine)' }
        @{ Path = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; Name = 'TurnOffWindowsCopilot'; Value = 1; Why = 'Copilot off (user)' }

        # --- Paint AI ---
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Paint'; Name = 'DisableCocreator';     Value = 1; Why = 'Paint Cocreator off' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Paint'; Name = 'DisableGenerativeFill';Value = 1; Why = 'Paint generative fill off' }
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Paint'; Name = 'DisableImageCreator';  Value = 1; Why = 'Paint image creator off' }

        # --- Edge Copilot sidebar ---
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name = 'HubsSidebarEnabled'; Value = 0; Why = 'Edge Copilot sidebar off' }
    )

    foreach ( $s in $settings ) {
        try {
            if ( -not ( Test-Path -LiteralPath $s.Path ) ) { New-Item -Path $s.Path -Force | Out-Null }
            Set-ItemProperty -LiteralPath $s.Path -Name $s.Name -Type 'DWord' -Value $s.Value -Force
            Write-CPSLog $s.Why -Level 'OK'
        } catch {
            Write-CPSLog "Could not set $( $s.Name ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    # --- Remove the Recall component entirely, where the hardware has it ---
    try {
        $recall = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction SilentlyContinue
        if ( $recall -and $recall.State -eq 'Enabled' ) {
            Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart -ErrorAction SilentlyContinue | Out-Null
            Write-CPSLog 'Recall removed as a Windows feature' -Level 'OK'
        } else {
            Write-CPSLog 'Recall is not installed on this machine (not Copilot+ hardware)' -Level 'SKIP'
        }
    } catch {
        Write-CPSLog 'Could not check the Recall feature - not present on this build' -Level 'SKIP'
    }

    # --- Stop the AI Fabric service starting on its own ---
    # Set to Manual, not Disabled - Disabled has been reported to hang Settings.
    try {
        $svc = 'HKLM:\SYSTEM\CurrentControlSet\Services\WSAIFabricSvc'
        if ( Test-Path -LiteralPath $svc ) {
            Set-ItemProperty -LiteralPath $svc -Name 'Start' -Type 'DWord' -Value 3 -Force
            Write-CPSLog 'AI Fabric service set to manual start' -Level 'OK'
        }
    } catch { }
}


# ---------------------------------------------------------------------------
# TASKBAR
# ---------------------------------------------------------------------------

function Set-CPSTaskbarPins {
    <#
        .SYNOPSIS
        Pins File Explorer, Chrome and PowerPoint to the taskbar.

        .DESCRIPTION
        Windows 11 deliberately has no supported "pin this exe" command - the
        shell verb was removed, and dropping shortcuts into the Quick Launch
        folder no longer works either. The only supported route without Intune
        is an XML layout file pointed at by a registry value.

        This uses the OEM route: HKLM\...\Explorer\LayoutXMLPath. That SEEDS the
        taskbar for each new profile rather than locking it, so a technician can
        still pin and unpin things afterwards - which matters on a machine
        someone has to actually work on.

        MUST run after Chrome and Office are installed. A pin whose target does
        not exist is silently dropped, so this checks first and says so.
    #>

    # -----------------------------------------------------------------------
    # Find the shortcuts. A missing one is dropped silently by Windows, so it
    # is worth being loud about it here.
    # -----------------------------------------------------------------------
    $startMenu = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs"
    $chromeLnk = Join-Path $startMenu 'Google Chrome.lnk'
    $pptLnk    = Join-Path $startMenu 'PowerPoint.lnk'

    $pins = @()

    # File Explorer is a special shell ID rather than a shortcut.
    $pins += '        <taskbar:DesktopApp DesktopApplicationID="Microsoft.Windows.Explorer" PinGeneration="1" />'
    Write-CPSLog 'Pinning File Explorer' -Level 'OK'

    if ( Test-Path -LiteralPath $chromeLnk ) {
        # "Chrome" is Google's own documented application ID for this.
        $pins += '        <taskbar:DesktopApp DesktopApplicationID="Chrome" PinGeneration="1" />'
        Write-CPSLog 'Pinning Google Chrome' -Level 'OK'
    } else {
        Write-CPSLog "Chrome shortcut not found at $chromeLnk - skipping that pin. Is Chrome installed?" -Level 'WARN'
    }

    if ( Test-Path -LiteralPath $pptLnk ) {
        $pins += '        <taskbar:DesktopApp DesktopApplicationLinkPath="%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\PowerPoint.lnk" PinGeneration="1" />'
        Write-CPSLog 'Pinning Microsoft PowerPoint' -Level 'OK'
    } else {
        Write-CPSLog "PowerPoint shortcut not found at $pptLnk - skipping that pin. Was Microsoft 365 installed?" -Level 'WARN'
    }

    if ( $pins.Count -le 1 ) {
        Write-CPSLog 'Only File Explorer could be pinned - not worth applying a taskbar layout. Install the apps first, then re-run.' -Level 'WARN'
        return
    }

    # -----------------------------------------------------------------------
    # Build the layout file.
    #
    # PinListPlacement="Replace" clears the default Edge/Store pins.
    # PinGeneration="1" means a user can unpin something and Windows will not
    # silently put it back.
    # -----------------------------------------------------------------------
    $pinBlock = $pins -join "`r`n"
    $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate
    xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification"
    xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout"
    xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout"
    xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout"
    Version="1">
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
$pinBlock
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
"@

    # The file must be UTF-8 WITHOUT a byte order mark. Set-Content -Encoding
    # UTF8 in Windows PowerShell adds one, and Explorer then ignores the file.
    $oemDir  = 'C:\Windows\OEM'
    $xmlPath = Join-Path $oemDir 'TaskbarLayoutModification.xml'

    try {
        New-Item -Path $oemDir -ItemType 'Directory' -Force | Out-Null
        [System.IO.File]::WriteAllText( $xmlPath, $xml, ( New-Object System.Text.UTF8Encoding( $false ) ) )
        Write-CPSLog "Taskbar layout written to $xmlPath" -Level 'OK'
    } catch {
        Write-CPSLog "Could not write the taskbar layout - $( $_.Exception.Message )" -Level 'FAIL'
        return
    }

    # --- Point Explorer at it, for this and every future profile ---
    try {
        $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer'
        Set-ItemProperty -LiteralPath $key -Name 'LayoutXMLPath' -Type 'String' -Value $xmlPath -Force
        Write-CPSLog 'Explorer will use this layout for all new accounts' -Level 'OK'
    } catch {
        Write-CPSLog "Could not set LayoutXMLPath - $( $_.Exception.Message )" -Level 'FAIL'
        return
    }

    # --- Belt and braces: a copy in the Default profile ---
    try {
        $defaultShell = 'C:\Users\Default\AppData\Local\Microsoft\Windows\Shell'
        New-Item -Path $defaultShell -ItemType 'Directory' -Force | Out-Null
        [System.IO.File]::WriteAllText(
            ( Join-Path $defaultShell 'LayoutModification.xml' ),
            $xml,
            ( New-Object System.Text.UTF8Encoding( $false ) )
        )
    } catch { }

    # -----------------------------------------------------------------------
    # Apply it to the account running this, without a reboot.
    #
    # Windows normally only reads the layout when it builds a profile, so the
    # current user's existing taskbar state has to be cleared for the shell to
    # pick it up. This wipes any pins already made by this account.
    # -----------------------------------------------------------------------
    try {
        Remove-Item -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' `
                    -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath "$env:LOCALAPPDATA\Microsoft\Windows\Shell\DefaultLayouts.xml" `
                    -Force -ErrorAction SilentlyContinue

        Stop-Process -Name 'explorer' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 4
        if ( -not ( Get-Process -Name 'explorer' -ErrorAction SilentlyContinue ) ) {
            Start-Process 'explorer.exe'
            Start-Sleep -Seconds 3
        }
        Write-CPSLog 'Taskbar refreshed' -Level 'OK'
    } catch {
        Write-CPSLog 'Could not refresh the taskbar - it will be correct after the next sign-in' -Level 'WARN'
    }
}


function Invoke-CPSOnHiveFile {
    <#
        Loads a user registry hive file (an NTUSER.DAT) under HKEY_USERS, runs
        -Action with the hive's PowerShell root ('Registry::HKEY_USERS\<mount>'),
        and always unloads it again.

        The unload fails while PowerShell still holds a handle into the hive,
        which is why the garbage collect and the retry are not optional: a hive
        left mounted locks the file and can stop that account signing in.

        Returns $true if the hive loaded and -Action ran without throwing.
    #>
    param(
        [Parameter( Mandatory = $true )] [string] $HiveFile,
        [Parameter( Mandatory = $true )] [string] $Mount,
        [Parameter( Mandatory = $true )] [scriptblock] $Action
    )

    if ( -not ( Test-Path -LiteralPath $HiveFile ) ) { return $false }

    $null = & reg.exe load "HKU\$Mount" $HiveFile 2>&1
    if ( $LASTEXITCODE -ne 0 ) {
        Write-CPSLog "Could not load the registry hive $HiveFile" -Level 'WARN'
        return $false
    }

    $ok = $false
    try {
        & $Action "Registry::HKEY_USERS\$Mount"
        $ok = $true
    } catch {
        Write-CPSLog "Problem writing the registry hive $HiveFile - $( $_.Exception.Message )" -Level 'WARN'
    } finally {
        [gc]::Collect()
        [gc]::WaitForPendingFinalizers()
        Start-Sleep -Milliseconds 500
        $null = & reg.exe unload "HKU\$Mount" 2>&1
        if ( $LASTEXITCODE -ne 0 ) {
            Start-Sleep -Seconds 2
            [gc]::Collect()
            $null = & reg.exe unload "HKU\$Mount" 2>&1
        }
        if ( $LASTEXITCODE -ne 0 ) {
            Write-CPSLog "Could not unload HKU\$Mount - restart before signing in to that account" -Level 'WARN'
        }
    }
    return $ok
}


function Set-CPSTaskbarMainDisplayOnly {
    <#
        .SYNOPSIS
        Turns off "Show my taskbar on all displays", so the taskbar is only on
        the main display.

        .DESCRIPTION
        On a show the second display is the presentation output - a projector,
        LED wall or confidence monitor - and Windows 11's default puts a
        taskbar on it, across the bottom of the client's slides.

        The setting is per user (MMTaskbarEnabled under Explorer\Advanced), not
        a policy, so staff can still turn it back on in Settings. It is written
        to three places so that every account starts with it off:

          - the account running this
          - the other kit accounts (CPS and Client) that already have a
            profile, loaded from their NTUSER.DAT if they are not signed in.
            On a fresh build they have no profile yet; on a reset they do, and
            the last job may have turned it back on.
          - the Default profile, which every account signing in for the first
            time is copied from

        Explorer reads it when it starts, so it shows at the next sign-in (the
        taskbar pins task, which runs after this, restarts Explorer for the
        account running the build).

        -Accounts and -DefaultHive exist for the tests; the build uses the
        defaults.
    #>
    param(
        [string[]] $Accounts,
        [string]   $DefaultHive = 'C:\Users\Default\NTUSER.DAT'
    )

    # Literal path inside the block: it also runs from Invoke-CPSOnHiveFile.
    $write = {
        param( [string] $Root )
        $key = "$Root\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
        if ( -not ( Test-Path -LiteralPath $key ) ) { New-Item -Path $key -Force | Out-Null }
        Set-ItemProperty -LiteralPath $key -Name 'MMTaskbarEnabled' -Type 'DWord' -Value 0 -Force -ErrorAction 'Stop'
    }

    if ( -not $PSBoundParameters.ContainsKey( 'Accounts' ) ) {
        $Accounts = @( 'CPS', 'Client' )
        if ( $script:CPSConfigCache ) {
            $fromConfig = @( $script:CPSConfigCache.AdminAccountName, $script:CPSConfigCache.ClientAccountName ) | Where-Object { $_ }
            if ( $fromConfig ) { $Accounts = @( $fromConfig ) }
        }
    }

    $done   = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]

    # --- The account running this ---
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $myName = ( $me.Name -split '\\' )[-1]
    try {
        & $write 'HKCU:'
        $done.Add( $myName )
    } catch {
        Write-CPSLog "Could not set it for $myName - $( $_.Exception.Message )" -Level 'WARN'
        $failed.Add( $myName )
    }

    # --- The other kit accounts that already have a profile ---
    foreach ( $p in @( Get-CimInstance -ClassName 'Win32_UserProfile' -ErrorAction SilentlyContinue ) ) {
        if ( $p.Special -or $p.SID -eq $me.User.Value ) { continue }
        # Match on the account the SID belongs to, not the folder name, which
        # can carry a suffix (Client.LAPTOP-12) if the profile was recreated.
        $account = $null
        try {
            $account = ( New-Object System.Security.Principal.SecurityIdentifier( $p.SID ) ).Translate( [System.Security.Principal.NTAccount] ).Value
            $account = ( $account -split '\\' )[-1]
        } catch { $account = Split-Path -Leaf $p.LocalPath }
        if ( $Accounts -notcontains $account ) { continue }

        if ( Test-Path -LiteralPath "Registry::HKEY_USERS\$( $p.SID )" ) {
            # Signed in (or otherwise loaded): write to the live hive.
            try {
                & $write "Registry::HKEY_USERS\$( $p.SID )"
                $done.Add( $account )
            } catch {
                Write-CPSLog "Could not set it for $account - $( $_.Exception.Message )" -Level 'WARN'
                $failed.Add( $account )
            }
        } else {
            $mount = 'CPSTaskbar_' + ( $account -replace '[^A-Za-z0-9]', '' )
            if ( Invoke-CPSOnHiveFile -HiveFile ( Join-Path $p.LocalPath 'NTUSER.DAT' ) -Mount $mount -Action $write ) {
                $done.Add( $account )
            } else {
                $failed.Add( $account )
            }
        }
    }

    # --- New accounts, via the Default profile ---
    if ( Test-Path -LiteralPath $DefaultHive ) {
        if ( Invoke-CPSOnHiveFile -HiveFile $DefaultHive -Mount 'CPSTaskbarDefault' -Action $write ) {
            $done.Add( 'new accounts' )
        } else {
            $failed.Add( 'new accounts' )
        }
    } else {
        Write-CPSLog "No Default profile hive at $DefaultHive - accounts created later keep Windows' default" -Level 'WARN'
    }

    if ( $done.Count -gt 0 ) {
        Write-CPSLog ( 'Taskbar on the main display only for {0}' -f ( $done -join ', ' ) ) -Level 'OK'
    }
    if ( $failed.Count -gt 0 ) {
        Write-CPSLog ( 'Could not set the taskbar to the main display only for {0}' -f ( $failed -join ', ' ) ) -Level 'WARN'
    }
}


# ---------------------------------------------------------------------------
# WI-FI NETWORKS
# ---------------------------------------------------------------------------
#
# The networks come from WifiNetworks in this stick's CPS-Local.ps1 (set with
# CPS MENU.cmd option 6), so the passwords never go near GitHub. Each one is
# added for all users and set to connect automatically, in list order.
#
# The answer file still adds "CPS Wi-Fi Network" during Windows Setup on a
# fresh build. Adding it again here with the same name just replaces it.

# Where the names of the networks this kit added are written down, so the
# clean-up (menu option 2) can remove exactly those even if the stick it is
# run from has a different list.
$script:CPSWifiRecordFile = 'C:\CPS\wifi-networks.txt'

# The network that older builds got from the answer file. Always removed by
# the clean-up.
$script:CPSLegacyWifiName = 'CPS Wi-Fi Network'

function Get-CPSWifiNetworks {
    <#
        Returns the Wi-Fi networks in the settings, tidied up: each one has
        Name, Password, Security (WPA2, WPA3 or Open), Hidden and Enabled.
        Entries with no name are dropped. -IncludeDisabled keeps the ones
        switched off in the settings window.
    #>
    param(
        $Config = $script:CPSConfigCache,
        [switch] $IncludeDisabled
    )

    $list = @()
    if ( -not $Config ) { return $list }
    foreach ( $n in @( $Config.WifiNetworks ) ) {
        if ( -not ( $n -is [System.Collections.IDictionary] ) ) { continue }
        $name = [string] $n['Name']
        if ( [string]::IsNullOrWhiteSpace( $name ) ) { continue }
        $password = [string] $n['Password']

        $security = [string] $n['Security']
        if ( $security -match 'open|none' )   { $security = 'Open' }
        elseif ( $security -match 'wpa3|sae' ) { $security = 'WPA3' }
        elseif ( $security -match 'wpa2|wpa' ) { $security = 'WPA2' }
        elseif ( $password )                   { $security = 'WPA2' }
        else                                   { $security = 'Open' }

        $enabled = $true
        if ( $n.Contains( 'Enabled' ) ) { $enabled = [bool] $n['Enabled'] }

        $entry = [pscustomobject] @{
            Name     = $name.Trim()
            Password = $password
            Security = $security
            Hidden   = [bool] $n['Hidden']
            Enabled  = $enabled
        }
        if ( $enabled -or $IncludeDisabled ) { $list += $entry }
    }
    return $list
}

function New-CPSWifiProfileXml {
    <#
        Builds the WLAN profile XML that netsh imports for one network.
        Written with XmlWriter so a password containing & < > or quotes is
        escaped properly.
    #>
    param( [Parameter( Mandatory )] $Network )

    $ns = 'http://www.microsoft.com/networking/WLAN/profile/v1'
    $settings = New-Object System.Xml.XmlWriterSettings
    $settings.Indent   = $true
    $settings.Encoding = New-Object System.Text.UTF8Encoding( $false )
    $stream = New-Object System.IO.MemoryStream
    $w = [System.Xml.XmlWriter]::Create( $stream, $settings )

    $hex = ( [System.Text.Encoding]::UTF8.GetBytes( $Network.Name ) | ForEach-Object { $_.ToString( 'X2' ) } ) -join ''

    $w.WriteStartDocument()
    $w.WriteStartElement( 'WLANProfile', $ns )
    $w.WriteElementString( 'name', $ns, $Network.Name )
    $w.WriteStartElement( 'SSIDConfig', $ns )
    $w.WriteStartElement( 'SSID', $ns )
    $w.WriteElementString( 'hex', $ns, $hex )
    $w.WriteElementString( 'name', $ns, $Network.Name )
    $w.WriteEndElement()   # SSID
    if ( $Network.Hidden ) { $w.WriteElementString( 'nonBroadcast', $ns, 'true' ) }
    $w.WriteEndElement()   # SSIDConfig
    $w.WriteElementString( 'connectionType', $ns, 'ESS' )
    $w.WriteElementString( 'connectionMode', $ns, 'auto' )
    $w.WriteStartElement( 'MSM', $ns )
    $w.WriteStartElement( 'security', $ns )
    $w.WriteStartElement( 'authEncryption', $ns )
    switch ( $Network.Security ) {
        'Open' { $auth = 'open';    $enc = 'none' }
        'WPA3' { $auth = 'WPA3SAE'; $enc = 'AES' }
        default { $auth = 'WPA2PSK'; $enc = 'AES' }
    }
    $w.WriteElementString( 'authentication', $ns, $auth )
    $w.WriteElementString( 'encryption', $ns, $enc )
    $w.WriteElementString( 'useOneX', $ns, 'false' )
    $w.WriteEndElement()   # authEncryption
    if ( $Network.Security -ne 'Open' ) {
        $w.WriteStartElement( 'sharedKey', $ns )
        $w.WriteElementString( 'keyType', $ns, 'passPhrase' )
        $w.WriteElementString( 'protected', $ns, 'false' )
        $w.WriteElementString( ( 'key' + 'Material' ), $ns, $Network.Password )
        $w.WriteEndElement()   # sharedKey
    }
    $w.WriteEndElement()   # security
    $w.WriteEndElement()   # MSM
    $w.WriteEndElement()   # WLANProfile
    $w.WriteEndDocument()
    $w.Flush()
    $w.Close()

    return [System.Text.Encoding]::UTF8.GetString( $stream.ToArray() )
}

function Test-CPSWifiAvailable {
    # $true if this machine has the Wi-Fi service running and a Wi-Fi adapter.
    $svc = Get-Service -Name 'WlanSvc' -ErrorAction SilentlyContinue
    if ( -not $svc ) { return $false }
    if ( $svc.Status -ne 'Running' ) {
        try { Start-Service -Name 'WlanSvc' -ErrorAction Stop } catch { return $false }
    }
    # NdisPhysicalMedium 9 is native 802.11, whatever language Windows is in.
    $adapters = @( Get-NetAdapter -ErrorAction SilentlyContinue |
                   Where-Object { $_.NdisPhysicalMedium -eq 9 -or $_.PhysicalMediaType -match '802\.11' } )
    if ( $adapters.Count -gt 0 ) { return $true }
    $out = & netsh.exe wlan show interfaces 2>&1 | Out-String
    return ( $out -match '(?m)^\s*Name\s*:' )
}

function Test-CPSConnectedToInternet {
    <#
        $true if this machine can reach the internet. Must never hang: it is
        also used during Windows Setup, where Get-NetConnectionProfile (the
        Network List Service) can block indefinitely - that froze a build in
        the specialize pass. So: a plain TCP connect to two well-known
        addresses on 443, at most 3 seconds each.
    #>
    foreach ( $ip in @( '1.1.1.1', '8.8.8.8' ) ) {
        $client = New-Object System.Net.Sockets.TcpClient
        try {
            $task = $client.ConnectAsync( $ip, 443 )
            if ( $task.Wait( 3000 ) -and $client.Connected ) { return $true }
        } catch {
        } finally {
            $client.Close()
        }
    }
    return $false
}

function Install-CPSWifiNetworks {
    <#
        Adds every enabled network from the settings to this laptop, then, if
        the laptop is not already online, tries to connect to them in order
        so the steps after this one (HP and Lenovo drivers) have internet.

        -NoWait (used during Windows Setup): add the networks, ask Windows to
        connect to the first one, and return at once - like the answer file's
        own Wi-Fi step. Windows then joins a network by itself.
    #>
    param( [switch] $NoWait )
    $networks = @( Get-CPSWifiNetworks )
    if ( $networks.Count -eq 0 ) {
        Write-CPSLog 'No Wi-Fi networks are set on this stick (CPS MENU option 6 adds them)' -Level 'SKIP'
        return
    }
    if ( -not ( Test-CPSWifiAvailable ) ) {
        Write-CPSLog 'This machine has no Wi-Fi adapter (or its driver is not installed yet) - Wi-Fi networks skipped' -Level 'SKIP'
        return
    }

    $added  = @()
    $failed = @()
    foreach ( $net in $networks ) {
        if ( $net.Security -ne 'Open' -and ( $net.Password.Length -lt 8 -or $net.Password.Length -gt 63 ) ) {
            Write-CPSLog "Wi-Fi '$( $net.Name )': the password must be 8 to 63 characters - not added. Fix it with CPS MENU option 6." -Level 'WARN'
            $failed += $net.Name
            continue
        }
        # Windows\Temp rather than the user's temp folder: no spaces in the
        # path for netsh to trip over, and only administrators can read it.
        $file = Join-Path ( Join-Path $env:SystemRoot 'Temp' ) ( 'cps-wifi-' + [guid]::NewGuid().ToString( 'N' ) + '.xml' )
        try {
            [System.IO.File]::WriteAllText( $file, ( New-CPSWifiProfileXml -Network $net ), ( New-Object System.Text.UTF8Encoding( $false ) ) )
            $out = & netsh.exe wlan add profile filename="$file" user=all 2>&1 | Out-String
            if ( $LASTEXITCODE -eq 0 ) {
                Write-CPSLog "Wi-Fi '$( $net.Name )' added ($( $net.Security ))" -Level 'OK'
                $added += $net.Name
            } else {
                Write-CPSLog "Wi-Fi '$( $net.Name )' could not be added: $( $out.Trim() )" -Level 'WARN'
                $failed += $net.Name
            }
        } finally {
            # The file holds the password in plain text.
            Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        }
    }

    # Remember what was added, for the clean-up.
    if ( $added.Count -gt 0 ) {
        try {
            $dir = Split-Path -Parent $script:CPSWifiRecordFile
            if ( -not ( Test-Path -LiteralPath $dir ) ) { New-Item -Path $dir -ItemType 'Directory' -Force | Out-Null }
            $known = @()
            if ( Test-Path -LiteralPath $script:CPSWifiRecordFile ) {
                $known = @( Get-Content -LiteralPath $script:CPSWifiRecordFile -ErrorAction SilentlyContinue )
            }
            @( $known + $added | Where-Object { $_ } | Sort-Object -Unique ) |
                Set-Content -LiteralPath $script:CPSWifiRecordFile -Encoding 'UTF8'
        } catch { }
    }

    if ( $added.Count -eq 0 ) {
        throw ( 'none of the Wi-Fi networks could be added ({0})' -f ( $failed -join ', ' ) )
    }

    if ( $NoWait ) {
        $null = & netsh.exe wlan connect name="$( $added[0] )" 2>&1
        Write-CPSLog "Asked Windows to connect to '$( $added[0] )' - it joins whichever saved network is in range" -Level 'OK'
        return
    }

    # Already online (cable, or Windows connected by itself)? Done.
    if ( Test-CPSConnectedToInternet ) {
        Write-CPSLog 'Connected to the internet' -Level 'OK'
        return
    }

    # Windows usually connects to an auto network within a few seconds.
    for ( $i = 0; $i -lt 10; $i++ ) {
        Start-Sleep -Seconds 2
        if ( Test-CPSConnectedToInternet ) { Write-CPSLog 'Connected to the internet' -Level 'OK'; return }
    }

    foreach ( $name in $added ) {
        Write-CPSLog "Trying to connect to '$name'..." -Level 'INFO'
        $null = & netsh.exe wlan connect name="$name" 2>&1
        for ( $i = 0; $i -lt 5; $i++ ) {
            Start-Sleep -Seconds 2
            if ( Test-CPSConnectedToInternet ) { Write-CPSLog "Connected to '$name'" -Level 'OK'; return }
        }
    }
    Write-CPSLog 'Wi-Fi networks are saved, but none of them is in range right now - the laptop will join one when it is' -Level 'WARN'
}

function Remove-CPSWifiNetworks {
    <#
        Removes the Wi-Fi networks this kit added: the ones written down when
        they were added, the ones on this stick, and the old answer-file
        network. Other saved networks are left alone.
    #>
    param( [switch] $WhatIf )

    $names = @( $script:CPSLegacyWifiName )
    if ( Test-Path -LiteralPath $script:CPSWifiRecordFile ) {
        $names += @( Get-Content -LiteralPath $script:CPSWifiRecordFile -ErrorAction SilentlyContinue )
    }
    $names += @( Get-CPSWifiNetworks -IncludeDisabled | ForEach-Object { $_.Name } )
    $names = @( $names | Where-Object { $_ } | ForEach-Object { $_.Trim() } | Sort-Object -Unique )

    if ( -not ( Get-Service -Name 'WlanSvc' -ErrorAction SilentlyContinue ) ) {
        Write-CPSLog 'No Wi-Fi on this machine' -Level 'SKIP'
        return
    }

    $removed = 0
    foreach ( $name in $names ) {
        $null = & netsh.exe wlan show profiles name="$name" 2>&1
        if ( $LASTEXITCODE -ne 0 ) { continue }
        if ( $WhatIf ) {
            Write-CPSLog "WOULD REMOVE saved Wi-Fi '$name'" -Level 'INFO'
            continue
        }
        $null = & netsh.exe wlan delete profile name="$name" 2>&1
        if ( $LASTEXITCODE -eq 0 ) {
            Write-CPSLog "Removed saved Wi-Fi '$name' (and its password)" -Level 'OK'
            $removed++
        } else {
            Write-CPSLog "Could not remove saved Wi-Fi '$name'" -Level 'WARN'
        }
    }
    if ( $removed -eq 0 -and -not $WhatIf ) { Write-CPSLog 'No CPS Wi-Fi networks saved' -Level 'SKIP' }
}
