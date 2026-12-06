<#
    New-AnswerTemplate.ps1
    ----------------------
    Makes the kit's password-free answer-file template from a real
    autounattend.xml, so new sticks can be made without one to hand:

        powershell -ExecutionPolicy Bypass -File tools\New-AnswerTemplate.ps1 -Path E:\autounattend.xml

    Writes usb\CPS Unattended\System\autounattend.template.xml with the admin
    password and the Wi-Fi key replaced by placeholders (see
    CPS-AnswerFile.ps1), checks nothing secret is left, then you commit it.

    Run it again whenever you regenerate the answer file.
#>

[CmdletBinding()]
param(
    [Parameter( Mandatory )] [string] $Path
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
$system   = Join-Path $repoRoot 'usb\CPS Unattended\System'
. ( Join-Path $system 'CPS-AnswerFile.ps1' )

$template = ConvertTo-CPSAnswerTemplate ( [System.IO.File]::ReadAllText( ( Resolve-Path -LiteralPath $Path ).Path ) )
$out = Join-Path $system 'autounattend.template.xml'
[System.IO.File]::WriteAllText( $out, $template, ( New-Object System.Text.UTF8Encoding( $false ) ) )

Write-Host "Wrote $out" -ForegroundColor 'Green'
Write-Host ( 'Placeholders for: {0}' -f ( ( Get-CPSTemplateNeeds $template ) -join ', ' ) )
$wifi = Get-CPSTemplateWifiName $template
if ( $wifi ) { Write-Host "Wi-Fi network: $wifi  (a stick needs this network, with its password, in its option 6 settings)" }
Write-Host 'Now run tools\Test-Kit.ps1, then commit it.'
