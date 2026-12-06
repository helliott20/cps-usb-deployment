<#
    Build-Package.ps1
    -----------------
    Builds the zip that is attached to a GitHub release and that sticks
    download when they update themselves:

        dist\CPS-Unattended-<version>.zip
            Start CPS.cmd
            CPS Unattended\
                CPS MENU.cmd, README.md, Deploy-CPS.ps1, Software\, System\

    Unzip it onto the root of a USB stick to make a new one (copy INTO an
    existing CPS Unattended folder - never replace it, or the installers in
    Software\ are lost).

    Run by the release workflow. Can be run by hand to test:

        pwsh tools/Build-Package.ps1
#>

[CmdletBinding()]
param(
    [string] $OutDir,
    # Recorded in System\COMMIT so a stick knows exactly what it is running.
    [string] $Commit
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
if ( -not $OutDir ) { $OutDir = Join-Path $repoRoot 'dist' }
if ( -not $Commit ) { $Commit = ( & git -C $repoRoot rev-parse HEAD ).Trim() }

$usb     = Join-Path $repoRoot 'usb'
$version = ( Get-Content -LiteralPath ( Join-Path $usb 'CPS Unattended/System/VERSION' ) -Raw ).Trim()

# Stage a clean copy: only files git tracks, so nothing local (a real
# CPS-Local.ps1, downloaded installers) can end up in a release.
$stage = Join-Path ( [System.IO.Path]::GetTempPath() ) ( 'cps-package-' + [guid]::NewGuid().ToString( 'N' ) )
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    $files = @( & git -C $repoRoot ls-files -- usb )
    foreach ( $rel in $files ) {
        $inside = $rel.Substring( 'usb/'.Length )
        if ( ( Split-Path -Leaf $inside ) -eq '.gitkeep' ) {
            # Keep the empty folder, drop the placeholder.
            New-Item -ItemType Directory -Force -Path ( Join-Path $stage ( Split-Path -Parent $inside ) ) | Out-Null
            continue
        }
        $target = Join-Path $stage $inside
        New-Item -ItemType Directory -Force -Path ( Split-Path -Parent $target ) | Out-Null
        Copy-Item -LiteralPath ( Join-Path $repoRoot $rel ) -Destination $target
    }
    Set-Content -LiteralPath ( Join-Path $stage 'CPS Unattended/System/COMMIT' ) -Value $Commit -NoNewline

    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $zip = Join-Path $OutDir "CPS-Unattended-$version.zip"
    if ( Test-Path -LiteralPath $zip ) { Remove-Item -LiteralPath $zip }

    # ZipFile rather than Compress-Archive: Windows PowerShell 5.1's
    # Compress-Archive writes backslashes into entry names, which other tools
    # unpack as one long filename.
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
    [System.IO.Compression.ZipFile]::CreateFromDirectory( $stage, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false )

    Write-Host "Built $zip"
    if ( $env:GITHUB_OUTPUT ) {
        Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "zip=$zip"
        Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "version=$version"
    }
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction 'SilentlyContinue'
}
