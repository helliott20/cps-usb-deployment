<#
    Repair-CPSAnswerFile.ps1
    ------------------------
    Makes sure the answer file at the root of this stick (autounattend.xml)
    has Windows Setup join this stick's own Wi-Fi networks, by adding the
    call to System\Add-CPSWifi.ps1 to its specialize pass if it is missing
    (see Add-CPSAnswerWifiHook in CPS-AnswerFile.ps1).

    WHY THIS RUNS ON ITS OWN
    ------------------------
    The call used to be added only when someone pressed Save in option 6. An
    answer file that arrived any other way (copied from another stick or the
    PC, downloaded again from schneegans.de, or a stick saved before the
    update that brought the call) never got it, and Setup asked for the
    Wi-Fi password. So CPS MENU.cmd runs this whenever the answer file lacks
    the call, and option 4 runs it too.

    Exit code 0 if the answer file has the call (or there is none), 1 if it
    could not be added.
#>

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath
$root = Split-Path -Parent ( Split-Path -Parent $here )
$path = Join-Path $root 'autounattend.xml'

try {
    . ( Join-Path $here 'CPS-AnswerFile.ps1' )
    switch ( Update-CPSAnswerFileWifi -Path $path ) {
        'added'   { Write-Host '   Answer file updated: Windows Setup will now join this stick''s Wi-Fi networks.' -ForegroundColor 'Green' }
        default   { }
    }
    exit 0
} catch {
    Write-Host "   Could not add this stick's Wi-Fi networks to the answer file: $( $_.Exception.Message )" -ForegroundColor 'Yellow'
    Write-Host '   Windows Setup will only join the network built into the answer file.' -ForegroundColor 'Yellow'
    exit 1
}
