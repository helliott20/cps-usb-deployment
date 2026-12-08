<#
    Repair-CPSAnswerFile.ps1
    ------------------------
    Makes sure the answer file at the root of this stick (autounattend.xml)
    runs this stick's own scripts during Windows Setup, by adding any missing
    call to its specialize pass (see $CPSAnswerHooks in CPS-AnswerFile.ps1):

      System\Add-CPSWifi.ps1           join this stick's Wi-Fi networks
      System\Install-CPSEarlyApps.ps1  install VLC before the first sign-in,
                                       so it is the default for both accounts

    WHY THIS RUNS ON ITS OWN
    ------------------------
    The Wi-Fi call used to be added only when someone pressed Save in option 6. An
    answer file that arrived any other way (copied from another stick or the
    PC, downloaded again from schneegans.de, or a stick saved before the
    update that brought the call) never got it, and Setup asked for the
    Wi-Fi password. So CPS MENU.cmd runs this whenever the answer file lacks
    a call, and option 4 runs it too. A stick updated to a kit with a new
    script gets its call the same way, with no need to regenerate the
    answer file.

    Exit code 0 if the answer file has every call (or there is none), 1 if
    they could not be added.
#>

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath
$root = Split-Path -Parent ( Split-Path -Parent $here )
$path = Join-Path $root 'autounattend.xml'

try {
    . ( Join-Path $here 'CPS-AnswerFile.ps1' )
    switch ( Update-CPSAnswerFileHooks -Path $path ) {
        'added'   { Write-Host '   Answer file updated: Windows Setup will now join this stick''s Wi-Fi networks and install VLC before the first sign-in.' -ForegroundColor 'Green' }
        default   { }
    }
    exit 0
} catch {
    Write-Host "   Could not add this stick's setup scripts to the answer file: $( $_.Exception.Message )" -ForegroundColor 'Yellow'
    Write-Host '   Windows Setup will only join the network built into the answer file, and VLC will not be the default for the CPS account.' -ForegroundColor 'Yellow'
    exit 1
}
