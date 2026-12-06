<#
    ===========================================================================
     CPS DEPLOYMENT - FORWARDER
    ===========================================================================

     THIS IS NOT THE REAL SCRIPT. The real one is System\Deploy-CPS.ps1.

     WHY THIS FILE EXISTS
     --------------------
     The FirstLogon script embedded in autounattend.xml hunts for the
     deployment script at exactly three paths on every attached drive:

         <drive>\CPS Unattended\Deploy-CPS.ps1     <- this file
         <drive>\CPS\Deploy-CPS.ps1
         <drive>\Deploy-CPS.ps1

     When the machinery moved into System\, that hook would have stopped
     finding it - Windows would have installed and configured itself perfectly
     and then installed no software at all, which is the worst possible
     failure because it looks like a success until someone opens the laptop.

     Rather than regenerate the answer file and risk that hook, this forwarder
     sits where the hook expects and passes everything through. It is marked
     hidden so it does not clutter the folder.

     DO NOT DELETE IT, and do not rename System\Deploy-CPS.ps1.

     If you ever do regenerate the answer file, you can point the FirstLogon
     script straight at System\Deploy-CPS.ps1 and delete this - but there is no
     need, and leaving it costs nothing.
    ===========================================================================
#>

[CmdletBinding()]
param(
    [ValidateSet( 'Build', 'SubHire' )]
    [string] $Mode = 'SubHire',

    [switch] $Unattended,

    [string[]] $Apps,

    [switch] $SkipTweaks,

    [switch] $WhatIf
)

$ErrorActionPreference = 'Continue'

$real = Join-Path ( Split-Path -Parent $PSCommandPath ) 'System\Deploy-CPS.ps1'

if ( -not ( Test-Path -LiteralPath $real ) ) {
    Write-Host ''
    Write-Host '   CPS DEPLOYMENT IS BROKEN' -ForegroundColor 'Red'
    Write-Host ''
    Write-Host "   Expected to find the deployment script at:" -ForegroundColor 'Yellow'
    Write-Host "     $real" -ForegroundColor 'White'
    Write-Host ''
    Write-Host '   It is not there. The System folder has been deleted, renamed,' -ForegroundColor 'Yellow'
    Write-Host '   or did not copy across to this drive.' -ForegroundColor 'Yellow'
    Write-Host ''
    Write-Host '   The System folder is HIDDEN - if you copied this folder with' -ForegroundColor 'Yellow'
    Write-Host '   hidden items turned off in Explorer, that is almost certainly' -ForegroundColor 'Yellow'
    Write-Host '   what happened. Turn on View > Hidden items and copy again.' -ForegroundColor 'Yellow'
    Write-Host ''
    Start-Sleep -Seconds 30
    exit 1
}

# Pass every bound parameter straight through.
#
# NOTE: if the real script ever gains a NEW parameter, add it to the param
# block above too. [CmdletBinding()] rejects anything it does not declare, so
# this forwarder is not automatically future-proof.
& $real @PSBoundParameters

# $LASTEXITCODE is the exit code of the last NATIVE command, not of the script.
# The real script ends by running reg.exe, powercfg.exe and dism.exe, some of
# which return non-zero perfectly normally, and if no native command ran at all
# it is $null. Passing it straight to exit would report failures that did not
# happen. Only propagate a real integer.
$code = 0
if ( $LASTEXITCODE -is [int] ) { $code = $LASTEXITCODE }
exit $code
