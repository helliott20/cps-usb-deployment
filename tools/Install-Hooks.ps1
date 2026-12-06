<#
    Turns on the pre-commit check that stops secrets being committed.
    Run once after cloning:

        powershell -ExecutionPolicy Bypass -File tools\Install-Hooks.ps1
#>
$repoRoot = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
& git -C $repoRoot config core.hooksPath tools/hooks
if ( $LASTEXITCODE -eq 0 ) { Write-Host 'Pre-commit secret check is on.' -ForegroundColor 'Green' }
