<#
    Get-CPSSoundDiag.ps1
    --------------------
    Collects evidence for the HP ProBook first-boot sound bug: after a
    fresh build there is no sound until someone opens the Windows Sound
    panel ("More volume settings"), and from then on it works for good.

    Something the Sound panel does fixes it permanently, so it must change
    some stored state. This takes a snapshot of every place that state could
    live, read only, and compares snapshots, so the difference between
    "silent" and "working" shows what the panel changed. It changes nothing
    about the sound itself.

    Each snapshot is a folder in C:\CPS\Logs\SoundDiag\<time>_<stage>\:
      mmdevices.reg      the audio endpoint registry (default device, effects,
                         formats), HKLM\...\MMDevices\Audio
      endpoints.txt      every playback/recording endpoint and its state, and
                         whether Windows has a default playback device
      devices.txt        audio devices, endpoints, sound processing (APO) and
                         software components: status, problem code, driver,
                         version, date, INF
      services.txt       audio services and their state
      reboot.txt         whether Windows was still waiting for a restart
      events.txt         audio and device-install events since this boot
    and, for the "after" stage, diff-<before>-vs-after.txt.

    Stages
    ------
      hp-before / hp-after / hp-audio
               either side of HP Image Assistant, and after HP's audio
               SoftPaq, in the build (automatic)
      logon    each logon, from the "CPS - sound diagnostics" task (automatic,
               first five only)
      check    C:\CPS\Sound-Check.cmd: takes "before", asks you to open the
               Sound panel, takes "after", compares them and zips the lot to
               C:\CPS\Logs\SoundDiag_<date>.zip

    USAGE
    -----
        C:\CPS\Sound-Check.cmd                   the normal way, while silent
        .\Get-CPSSoundDiag.ps1 -Stage logon      one snapshot
#>

[CmdletBinding()]
param(
    [ValidateSet( 'hp-before', 'hp-after', 'hp-audio', 'logon', 'check' )]
    [string] $Stage = 'check'
)

$ErrorActionPreference = 'Continue'
$root = 'C:\CPS\Logs\SoundDiag'
try { [void] [System.IO.Directory]::CreateDirectory( $root ) } catch { }

if ( $Stage -eq 'logon' ) {
    $done = @( Get-ChildItem -LiteralPath $root -Directory -Filter '*_logon' -ErrorAction SilentlyContinue )
    if ( $done.Count -ge 5 ) { exit 0 }
}

$source = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace CPSSoundDiag {
    [StructLayout(LayoutKind.Sequential)]
    public struct PropKey { public Guid fmtid; public int pid; }

    [StructLayout(LayoutKind.Sequential)]
    public struct PropVar { public ushort vt; public ushort r1; public ushort r2; public ushort r3; public IntPtr p; public IntPtr p2; }

    [Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        [PreserveSig] int GetCount(out int c);
        [PreserveSig] int GetAt(int i, out PropKey k);
        [PreserveSig] int GetValue(ref PropKey k, out PropVar v);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice {
        [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o);
        [PreserveSig] int OpenPropertyStore(int access, out IPropertyStore s);
        [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        [PreserveSig] int GetState(out int state);
    }

    [Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection {
        [PreserveSig] int GetCount(out int c);
        [PreserveSig] int Item(int i, out IMMDevice d);
    }

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator {
        [PreserveSig] int EnumAudioEndpoints(int flow, int mask, out IMMDeviceCollection c);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice d);
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumerator { }

    public static class Audio {
        static string NameOf(IMMDevice d) {
            IPropertyStore s;
            if (d.OpenPropertyStore(0, out s) != 0 || s == null) return "";
            PropKey k = new PropKey();
            k.fmtid = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"); k.pid = 14;
            PropVar v;
            if (s.GetValue(ref k, out v) != 0) return "";
            return v.vt == 31 ? Marshal.PtrToStringUni(v.p) : "";
        }

        // Read only: lists endpoints and defaults, activates nothing.
        public static List<string> Report() {
            var r = new List<string>();
            var e = (IMMDeviceEnumerator) new MMDeviceEnumerator();
            string[] flows = { "Playback", "Recording" };
            string[] roles = { "console", "multimedia", "communications" };
            for (int f = 0; f < 2; f++) {
                for (int role = 0; role < 3; role++) {
                    IMMDevice d; string id = null;
                    int hr = e.GetDefaultAudioEndpoint(f, role, out d);
                    if (hr == 0 && d != null) { d.GetId(out id); r.Add(flows[f] + " default (" + roles[role] + "): " + NameOf(d) + "  " + id); }
                    else r.Add(flows[f] + " default (" + roles[role] + "): NONE (0x" + hr.ToString("X8") + ")");
                }
                IMMDeviceCollection c;
                if (e.EnumAudioEndpoints(f, 0xF, out c) != 0) continue;
                int n; c.GetCount(out n);
                for (int i = 0; i < n; i++) {
                    IMMDevice d;
                    if (c.Item(i, out d) != 0) continue;
                    string id; d.GetId(out id);
                    int st; d.GetState(out st);
                    string state = st == 1 ? "active" : st == 2 ? "disabled" : st == 4 ? "not present" : st == 8 ? "unplugged" : st.ToString();
                    r.Add("  " + flows[f] + ": " + NameOf(d) + " [" + state + "]  " + id);
                }
            }
            return r;
        }
    }
}
'@

function Save-Text {
    param( [string] $Path, $Lines )
    try { $Lines | Out-File -LiteralPath $Path -Encoding UTF8 -Width 400 } catch { }
}

function Save-Snapshot {
    param( [string] $Name )
    $dir = Join-Path $root ( '{0:yyyy-MM-dd_HH-mm-ss}_{1}' -f ( Get-Date ), $Name )
    [void] [System.IO.Directory]::CreateDirectory( $dir )

    # Context
    $boot = $null
    try { $boot = ( Get-CimInstance -ClassName 'Win32_OperatingSystem' ).LastBootUpTime } catch { }
    $who = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $users = ''
    try { $users = ( Get-CimInstance -ClassName 'Win32_ComputerSystem' ).UserName } catch { }
    Save-Text ( Join-Path $dir 'about.txt' ) @(
        "Stage:        $Name"
        "Taken:        $( Get-Date -Format 's' )"
        "Last boot:    $boot"
        "Running as:   $who"
        "Logged on:    $users"
        "Computer:     $env:COMPUTERNAME"
    )

    # 1. Endpoint registry
    & reg.exe export 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio' ( Join-Path $dir 'mmdevices.reg' ) /y 2>&1 | Out-Null
    & reg.exe export 'HKCU\Software\Microsoft\Multimedia\Audio' ( Join-Path $dir 'hkcu-multimedia-audio.reg' ) /y 2>&1 | Out-Null
    & reg.exe export 'HKLM\SOFTWARE\Realtek' ( Join-Path $dir 'realtek.reg' ) /y 2>&1 | Out-Null
    & reg.exe export 'HKLM\SOFTWARE\Fortemedia' ( Join-Path $dir 'fortemedia.reg' ) /y 2>&1 | Out-Null

    # 2. Endpoints and defaults
    try {
        if ( -not ( 'CPSSoundDiag.Audio' -as [type] ) ) { Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop }
        Save-Text ( Join-Path $dir 'endpoints.txt' ) @( [CPSSoundDiag.Audio]::Report() )
    } catch {
        Save-Text ( Join-Path $dir 'endpoints.txt' ) "Could not read endpoints: $( $_.Exception.Message )"
    }

    # 3. Devices and drivers
    $lines = @()
    try {
        $classes = @( 'MEDIA', 'AudioEndpoint', 'AudioProcessingObject', 'SoftwareComponent', 'System' )
        $devs = @( Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {
            $classes -contains $_.Class -and ( $_.Class -ne 'System' -or $_.FriendlyName -match 'audio|sound|ACP|AMD.*(Audio|Co-?processor)' ) -and
            ( $_.Class -ne 'SoftwareComponent' -or $_.FriendlyName -match 'audio|sound|APO|Realtek|Fortemedia|AMD|Dolby|DTS|Bang|HP' ) } )
        $drv = @{}
        foreach ( $d in @( Get-CimInstance -ClassName 'Win32_PnPSignedDriver' -ErrorAction SilentlyContinue ) ) { if ( $d.DeviceID ) { $drv[$d.DeviceID] = $d } }
        foreach ( $d in ( $devs | Sort-Object Class, FriendlyName ) ) {
            $s = $drv[$d.InstanceId]
            $problem = ''
            try { $problem = ( Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction Stop ).Data } catch { }
            $lines += '{0,-22} {1,-8} problem={2,-3} {3}' -f $d.Class, $d.Status, $problem, $d.FriendlyName
            if ( $s ) { $lines += '      driver {0}  {1:yyyy-MM-dd}  {2}  {3}' -f $s.DriverVersion, $s.DriverDate, $s.InfName, $s.DriverProviderName }
            $lines += "      $( $d.InstanceId )"
        }
    } catch { $lines += "Could not list devices: $( $_.Exception.Message )" }
    try {
        $lines += ''
        $lines += '--- pnputil /enum-drivers (sound related)'
        $block = @()
        foreach ( $l in @( & pnputil.exe /enum-drivers 2>&1 ) ) {
            if ( "$l".Trim() -eq '' ) {
                if ( ( $block -join ' ' ) -match 'MEDIA|AudioProcessingObject|SoftwareComponent|Audio|Realtek|Fortemedia' ) { $lines += $block; $lines += '' }
                $block = @()
            } else { $block += "$l" }
        }
    } catch { }
    Save-Text ( Join-Path $dir 'devices.txt' ) $lines

    # 4. Services
    try {
        Save-Text ( Join-Path $dir 'services.txt' ) @( Get-CimInstance -ClassName 'Win32_Service' -ErrorAction Stop |
            Where-Object { "$( $_.Name ) $( $_.DisplayName ) $( $_.PathName )" -match 'audio|Audiosrv|APO|Realtek|RtkAudio|Fortemedia|\bFM|AMD|Dolby|DTS|HP Audio|AudioEndpoint' } |
            Sort-Object Name | ForEach-Object { '{0,-36} {1,-8} {2,-9} pid={3,-6} {4}' -f $_.Name, $_.State, $_.StartMode, $_.ProcessId, $_.PathName } )
    } catch { }

    # 5. Pending restart
    $r = @()
    $r += "CBS RebootPending:            $( Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending' )"
    $r += "Windows Update RebootRequired: $( Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' )"
    try {
        $pfr = ( Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction Stop ).PendingFileRenameOperations
        $r += "PendingFileRenameOperations:  $( @( $pfr | Where-Object { $_ } ).Count ) entries"
        $r += @( $pfr | Where-Object { $_ } | ForEach-Object { "    $_" } )
    } catch { $r += 'PendingFileRenameOperations:  none' }
    Save-Text ( Join-Path $dir 'reboot.txt' ) $r

    # 6. Events since this boot
    try {
        $since = if ( $boot ) { $boot } else { ( Get-Date ).AddHours( -2 ) }
        $ev = @()
        $ev += @( Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since } -ErrorAction SilentlyContinue |
            Where-Object { $_.ProviderName -match 'Audio|Kernel-PnP|UserPnp|DeviceSetupManager|Service Control Manager' -and
                ( $_.ProviderName -notmatch 'Service Control Manager' -or $_.Message -match 'audio|APO|Realtek|Fortemedia|AMD' ) } )
        foreach ( $log in @( 'Microsoft-Windows-Audio/Operational', 'Microsoft-Windows-Kernel-PnP/Configuration' ) ) {
            $ev += @( Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $since } -ErrorAction SilentlyContinue )
        }
        Save-Text ( Join-Path $dir 'events.txt' ) @( $ev | Sort-Object TimeCreated | ForEach-Object {
            '{0:HH:mm:ss} {1} {2} {3}: {4}' -f $_.TimeCreated, $_.LevelDisplayName, $_.ProviderName, $_.Id, ( "$( $_.Message )" -replace '\s+', ' ' ) } )
    } catch { }

    return $dir
}

function Compare-Snapshots {
    param( [string] $Before, [string] $After )
    $out = @( "What changed between $( Split-Path -Leaf $Before ) and $( Split-Path -Leaf $After )", '' )
    foreach ( $f in @( 'mmdevices.reg', 'hkcu-multimedia-audio.reg', 'realtek.reg', 'fortemedia.reg', 'endpoints.txt', 'devices.txt', 'services.txt', 'reboot.txt' ) ) {
        $a = Join-Path $Before $f; $b = Join-Path $After $f
        if ( -not ( ( Test-Path $a ) -and ( Test-Path $b ) ) ) { continue }
        $diff = @( Compare-Object ( Get-Content -LiteralPath $a ) ( Get-Content -LiteralPath $b ) )
        $out += "=== $f : $( $diff.Count ) line(s) differ"
        foreach ( $d in $diff ) { $out += $( if ( $d.SideIndicator -eq '=>' ) { '+ ' } else { '- ' } ) + $d.InputObject }
        $out += ''
    }
    $file = Join-Path $After ( 'diff-{0}-vs-after.txt' -f ( ( Split-Path -Leaf $Before ) -replace '_before$', '' ) )
    Save-Text $file $out
    return $file
}


if ( $Stage -ne 'check' ) {
    $null = Save-Snapshot -Name $Stage
    exit 0
}

# --- Interactive check -------------------------------------------------------
$id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
if ( -not ( New-Object System.Security.Principal.WindowsPrincipal( $id ) ).IsInRole( [System.Security.Principal.WindowsBuiltInRole]::Administrator ) ) {
    Write-Host 'This needs administrator rights to read the event logs. Asking...' -ForegroundColor 'Yellow'
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"" ) -Verb 'RunAs'
    } catch { Write-Host 'Permission was refused.' -ForegroundColor 'Red'; Start-Sleep -Seconds 10 }
    exit 0
}

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS - SOUND CHECK' -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''
Write-Host '   Use this while the laptop is SILENT, before anyone has opened' -ForegroundColor 'White'
Write-Host '   the Sound settings. Changes nothing.' -ForegroundColor 'White'
Write-Host ''
Write-Host '   Taking the "before" snapshot...' -ForegroundColor 'Gray'
$before = Save-Snapshot -Name 'before'
Write-Host ''
Write-Host '   NOW: play a YouTube video, click the speaker icon, then' -ForegroundColor 'Yellow'
Write-Host '   "More volume settings", and wait until you hear sound.' -ForegroundColor 'Yellow'
Write-Host ''
$heard = Read-Host '   Did the sound start? (Y/N)'
Write-Host ''
Write-Host '   Taking the "after" snapshot...' -ForegroundColor 'Gray'
$after = Save-Snapshot -Name 'after'
Save-Text ( Join-Path $after 'heard.txt' ) "Sound started after opening the panel: $heard"
$diff = Compare-Snapshots -Before $before -After $after

$zip = 'C:\CPS\Logs\SoundDiag_{0:yyyy-MM-dd_HH-mm}.zip' -f ( Get-Date )
try {
    $setupapi = Join-Path $env:SystemRoot 'INF\setupapi.dev.log'
    if ( Test-Path -LiteralPath $setupapi ) { Copy-Item -LiteralPath $setupapi -Destination $root -Force -ErrorAction SilentlyContinue }
    Get-ChildItem -LiteralPath 'C:\CPS\Logs' -Filter 'HPIA_*' -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination ( Join-Path $root $_.Name ) -Recurse -Force -ErrorAction SilentlyContinue }
    Get-ChildItem -LiteralPath 'C:\CPS\Logs' -Filter 'Deploy_*.log' -File -ErrorAction SilentlyContinue |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $root -Force -ErrorAction SilentlyContinue }
    Compress-Archive -Path ( Join-Path $root '*' ) -DestinationPath $zip -Force -ErrorAction Stop
    Write-Host ''
    Write-Host "   Done. Send this file to Harry:" -ForegroundColor 'Green'
    Write-Host "   $zip" -ForegroundColor 'Green'
} catch {
    Write-Host ''
    Write-Host "   Could not make the zip ($( $_.Exception.Message )). Send the folder instead:" -ForegroundColor 'Yellow'
    Write-Host "   $root" -ForegroundColor 'Yellow'
}
Write-Host ''
Write-Host "   Quick look at what changed: $diff" -ForegroundColor 'Gray'
Write-Host ''
Read-Host '   Press Enter to close'
