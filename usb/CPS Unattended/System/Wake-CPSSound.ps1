<#
    Wake-CPSSound.ps1
    -----------------
    Works around the HP ProBook sound bug: after a fresh build there is no
    sound until someone opens the Windows Sound panel ("More volume
    settings"), and from then on it works for good.

    Opening that panel does three things. This script does the same three,
    so nobody has to:

      1. Makes sure Windows has a default playback device, and sets it
         again (the panel does this when it first lists the devices).
      2. Opens each speaker's volume level meter, as the panel's green bars
         do, which wakes the sound processing for it.
      3. The first time only, opens the Sound panel itself for a few
         seconds and closes it again, in case 1 and 2 are not enough.

    The build runs it, copies it to C:\CPS\Wake-CPSSound.ps1 and sets it to
    run at every logon (the "CPS - wake sound" scheduled task). Harmless on
    a laptop whose sound already works. Writes what it found and did to
    C:\CPS\Logs\Sound.log, so a log shows which step mattered.

    USAGE
    -----
        .\Wake-CPSSound.ps1            the normal way
        .\Wake-CPSSound.ps1 -Panel     also open and close the Sound panel
        .\Wake-CPSSound.ps1 -NoPanel   never open the Sound panel
#>

[CmdletBinding()]
param(
    [switch] $Panel,
    [switch] $NoPanel
)

$ErrorActionPreference = 'Continue'

$logDir  = 'C:\CPS\Logs'
$logFile = Join-Path $logDir 'Sound.log'
$marker  = 'C:\CPS\Logs\sound-panel-opened.txt'
try { [void] [System.IO.Directory]::CreateDirectory( $logDir ) } catch { }

function Write-SoundLog {
    param( [string] $Text )
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}  {2}' -f ( Get-Date ), $env:USERNAME, $Text
    Write-Host "   $Text"
    try { Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
}

$source = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace CPSSound {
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

    [Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioMeterInformation {
        [PreserveSig] int GetPeakValue(out float v);
    }

    // Undocumented but stable since Windows 7; what the Sound panel uses.
    [Guid("f8679f50-850a-41cf-9c72-430f290290c8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPolicyConfig {
        [PreserveSig] int GetMixFormat(string a, IntPtr b);
        [PreserveSig] int GetDeviceFormat(string a, int b, IntPtr c);
        [PreserveSig] int ResetDeviceFormat(string a);
        [PreserveSig] int SetDeviceFormat(string a, IntPtr b, IntPtr c);
        [PreserveSig] int GetProcessingPeriod(string a, int b, IntPtr c, IntPtr d);
        [PreserveSig] int SetProcessingPeriod(string a, IntPtr b);
        [PreserveSig] int GetShareMode(string a, IntPtr b);
        [PreserveSig] int SetShareMode(string a, IntPtr b);
        [PreserveSig] int GetPropertyValue(string a, IntPtr b, IntPtr c);
        [PreserveSig] int SetPropertyValue(string a, IntPtr b, IntPtr c);
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
    }

    [ComImport, Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9")]
    class PolicyConfigClient { }

    public class Endpoint { public string Id; public string Name; public bool IsDefault; public string Meter; }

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

        // eRender = 0, DEVICE_STATE_ACTIVE = 1
        public static List<Endpoint> Speakers(bool openMeters) {
            var list = new List<Endpoint>();
            var e = (IMMDeviceEnumerator) new MMDeviceEnumerator();
            string defId = null;
            IMMDevice def;
            if (e.GetDefaultAudioEndpoint(0, 1, out def) == 0 && def != null) def.GetId(out defId);
            IMMDeviceCollection c;
            if (e.EnumAudioEndpoints(0, 1, out c) != 0) return list;
            int n; c.GetCount(out n);
            for (int i = 0; i < n; i++) {
                IMMDevice d;
                if (c.Item(i, out d) != 0) continue;
                var ep = new Endpoint();
                d.GetId(out ep.Id);
                ep.Name = NameOf(d);
                ep.IsDefault = (ep.Id == defId);
                if (openMeters) {
                    Guid iid = typeof(IAudioMeterInformation).GUID;
                    object o;
                    int hr = d.Activate(ref iid, 23, IntPtr.Zero, out o);   // CLSCTX_ALL
                    if (hr == 0 && o != null) {
                        float peak; ((IAudioMeterInformation) o).GetPeakValue(out peak);
                        ep.Meter = "meter opened";
                    } else {
                        ep.Meter = "meter failed 0x" + hr.ToString("X8");
                    }
                }
                list.Add(ep);
            }
            return list;
        }

        public static bool HasDefault() {
            var e = (IMMDeviceEnumerator) new MMDeviceEnumerator();
            IMMDevice d;
            return e.GetDefaultAudioEndpoint(0, 1, out d) == 0 && d != null;
        }

        // Roles: console, multimedia, communications.
        public static string SetDefault(string id) {
            var p = (IPolicyConfig) new PolicyConfigClient();
            string r = "";
            for (int role = 0; role < 3; role++) {
                int hr = p.SetDefaultEndpoint(id, role);
                if (hr != 0) r += " role " + role + " failed 0x" + hr.ToString("X8");
            }
            return r;
        }
    }
}
'@

Write-SoundLog '--- Wake-CPSSound'
try {
    if ( -not ( 'CPSSound.Audio' -as [type] ) ) { Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop }
} catch {
    Write-SoundLog "Could not load the sound helper - $( $_.Exception.Message )"
    exit 1
}

# 1 + 2. Default device, and the level meters.
try {
    $hadDefault = [CPSSound.Audio]::HasDefault()
    $speakers = @( [CPSSound.Audio]::Speakers( $true ) )
    Write-SoundLog "Default playback device set before: $hadDefault. Playback devices: $( $speakers.Count )"
    foreach ( $s in $speakers ) {
        Write-SoundLog ( '  {0}{1} - {2}' -f $s.Name, $( if ( $s.IsDefault ) { ' (default)' } else { '' } ), $s.Meter )
    }

    $target = $speakers | Where-Object { $_.IsDefault } | Select-Object -First 1
    if ( -not $target ) { $target = $speakers | Where-Object { $_.Name -match 'Speaker' } | Select-Object -First 1 }
    if ( -not $target ) { $target = $speakers | Select-Object -First 1 }
    if ( $target ) {
        $err = [CPSSound.Audio]::SetDefault( $target.Id )
        if ( $err ) { Write-SoundLog "Setting $( $target.Name ) as the default:$err" }
        else        { Write-SoundLog "Set $( $target.Name ) as the default playback device" }
    } else {
        Write-SoundLog 'No working playback device found - is the sound driver installed?'
    }
} catch {
    Write-SoundLog "Default device / meters - $( $_.Exception.Message )"
}

# 3. The Sound panel itself, once per laptop (or when asked).
$openPanel = $Panel -or ( -not $NoPanel -and -not ( Test-Path -LiteralPath $marker ) )
if ( $openPanel ) {
    try {
        $before = @( Get-Process -Name 'rundll32' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id } )
        Start-Process -FilePath ( Join-Path $env:SystemRoot 'System32\control.exe' ) -ArgumentList 'mmsys.cpl'
        Start-Sleep -Seconds 5
        $new = @( Get-Process -Name 'rundll32' -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id } )
        foreach ( $p in $new ) {
            if ( -not $p.CloseMainWindow() ) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        }
        Write-SoundLog "Opened and closed the Sound panel ($( $new.Count ) window(s))"
        try { Set-Content -LiteralPath $marker -Value ( Get-Date -Format 's' ) -ErrorAction Stop } catch { }
    } catch {
        Write-SoundLog "Sound panel - $( $_.Exception.Message )"
    }
}
exit 0
