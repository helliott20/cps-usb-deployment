<#
    Invoke-CPSLenovoUpdate.ps1
    --------------------------
    Runs Lenovo's driver tool (the Lenovo.Client.Update module) for
    CPS-Lenovo.ps1, in a process of its own so the build can stop it if it
    hangs. Not meant to be run by hand; use CPS MENU, option D.

    Finds the drivers this laptop needs, installs them, then looks once more,
    because one driver can bring another device to life that needs its own.
    -ListOnly stops after the first look.

    Writes what it did to -Result as JSON after every package:
      { Error, RestartNeeded, Updates: [ { ID, Name, Title, Version, Files, Status } ], Skipped: [ text ] }
#>

param(
    [Parameter(Mandatory)] [string] $Module,
    [Parameter(Mandatory)] [string] $Packages,
    [Parameter(Mandatory)] [string] $Result,
    [Parameter(Mandatory)] [string] $LogPath,
    [string] $StickPackages,
    [switch] $ListOnly,
    # Machine type. Worked out from the laptop if left out.
    [string] $Model
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
$state = [ordered] @{ Error = $null; RestartNeeded = $false; Updates = @(); Skipped = @() }

function Save-State {
    $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$Result.tmp" -Encoding 'UTF8'
    Move-Item -LiteralPath "$Result.tmp" -Destination $Result -Force
}
function Write-Line { param( [string] $Text ) "$( Get-Date -Format 'HH:mm:ss' )  $Text" | Out-File -LiteralPath $LogPath -Append -Encoding 'UTF8' }

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    [void] [System.IO.Directory]::CreateDirectory( $Packages )
    Import-Module -Name $Module -Force -ErrorAction Stop
    # One driver that hangs must not use up the whole time limit.
    Set-LnvUpdateConfiguration -MaxInstallerRuntime ( New-TimeSpan -Minutes 15 )

    $tried = @{}
    $passes = $( if ( $ListOnly ) { 1 } else { 2 } )
    for ( $pass = 1; $pass -le $passes; $pass++ ) {
        Write-Line "Pass ${pass}: asking Lenovo which updates this laptop needs"
        $ask = @{}
        if ( $Model ) { $ask.Model = $Model }
        $detail = [System.IO.Path]::ChangeExtension( $LogPath, ".check$pass.log" )
        $found = @( Get-LnvUpdate @ask -DetailedLog -LogPath $detail -WarningAction SilentlyContinue -ErrorVariable problems -ErrorAction SilentlyContinue 6>$null )
        # Not a problem: how PowerShell reports a "Select-Object -First 1".
        $problems = @( $problems | Where-Object { $_ -and "$_" -notmatch 'StopUpstreamCommandsException' } )
        foreach ( $e in $problems ) { Write-Line "  note: $e" }
        # "Nothing needed" must not hide "could not look". A dead link or two
        # is normal; not getting through most of the list is not.
        if ( $pass -eq 1 -and $found.Count -eq 0 ) {
            $done = 0; $of = 0
            if ( "$( Get-Content -LiteralPath $detail -Raw -ErrorAction SilentlyContinue )" -match 'Evaluated (\d+) of (\d+) package' ) { $done = [int] $Matches[1]; $of = [int] $Matches[2] }
            Write-Line "  checked $done of $of packages"
            if ( $of -eq 0 -or $done * 2 -lt $of ) { throw "only $done of Lenovo's $of packages could be checked$( if ( $problems.Count ) { " - $( $problems[0] )" } )" }
        }

        # Drivers only, silent only, and none that restart the laptop.
        $want = @()
        foreach ( $u in $found ) {
            if ( $tried.ContainsKey( "$( $u.ID )" ) ) { continue }
            $tried[ "$( $u.ID )" ] = $true
            $why = ''
            if     ( "$( $u.Type )" -ne 'Driver' )     { $why = "$( $u.Type )".ToLowerInvariant() }
            elseif ( -not $u.Installer.Unattended )    { $why = 'cannot be installed silently' }
            elseif ( $u.RebootType -notin @( 0, 3 ) )  { $why = 'would restart the laptop by itself' }
            if ( $why ) { $state.Skipped += "$( $u.Title ) $( $u.Version ) ($why)"; continue }
            $want += $u
        }
        Write-Line "  $( $found.Count ) offered, $( $want.Count ) driver(s) to install"
        if ( $want.Count -eq 0 ) { Save-State; break }

        foreach ( $u in $want ) {
            $row = [ordered] @{ ID = "$( $u.ID )"; Name = "$( $u.Name )"; Title = "$( $u.Title )"; Version = "$( $u.Version )"; Files = @( $u.Files | ForEach-Object { [System.IO.Path]::GetFileName( "$( $_.Name )" ) } ); Status = 'needed' }
            $state.Updates += $row
            # The copy an earlier build saved on the stick. Lenovo's tool checks
            # its hash and signature and downloads it again if either is wrong.
            if ( $StickPackages -and -not $ListOnly ) {
                $kept = Join-Path $StickPackages "$( $u.ID )"
                if ( Test-Path -LiteralPath $kept ) {
                    $local = Join-Path $Packages "$( $u.ID )"
                    [void] [System.IO.Directory]::CreateDirectory( $local )
                    Copy-Item -Path ( Join-Path $kept '*' ) -Destination $local -Exclude 'cps-package.txt' -Force -ErrorAction SilentlyContinue
                }
            }
        }
        Save-State
        if ( $ListOnly ) { break }

        Write-Line '  downloading'
        $want | Save-LnvUpdate -Path $Packages -ErrorVariable problems -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
        foreach ( $e in @( $problems ) ) { Write-Line "  note: $e" }

        foreach ( $u in $want ) {
            $row = @( $state.Updates | Where-Object { $_.ID -eq "$( $u.ID )" } )[0]
            Write-Line "  installing $( $u.ID ) $( $u.Title )"
            $problems = $null
            $r = @( $u | Install-LnvUpdate -Path $Packages -ErrorVariable problems -ErrorAction SilentlyContinue -WarningAction SilentlyContinue 6>$null ) | Select-Object -Last 1
            if ( $r -and $r.Success ) {
                $row.Status = "installed ($( [int] $r.Runtime.TotalSeconds ) s)"
                if ( "$( $r.PendingAction )" -like 'REBOOT*' ) { $state.RestartNeeded = $true; $row.Status += ', restart needed' }
            } elseif ( $r ) {
                $row.Status = "FAILED: $( $r.FailureReason ) (code $( $r.ExitCode ))"
            } else {
                $row.Status = "FAILED: $( ( @( $problems ) | Select-Object -First 1 ) )"
            }
            Write-Line "    $( $row.Status )"
            Save-State
        }
    }
    Save-State
    Write-Line 'Done'
    exit 0
} catch {
    $state.Error = "$( $_.Exception.Message )"
    try { Write-Line "ERROR: $( $_.Exception.Message )" } catch { }
    try { Save-State } catch { }
    exit 1
}
