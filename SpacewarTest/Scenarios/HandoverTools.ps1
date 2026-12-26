# Hands-on check (dot-sourced by CombatSandbox.ps1): both test windows large and side by side, P2 quiet, and everything
# changed for it put back. Unity keeps a window's size in the registry, shared with the installed game.
$gameKey = 'HKCU:\Software\Cygames, Inc.\Little Noah: Scion of Paradise'
$script:handoverScreen = $null; $script:handoverVolume = $null
if (-not ('NoahHandover.Win' -as [type])) { Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace NoahHandover {
public static class Win {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
    // Windows refuses a background process's SetForegroundWindow: share the front window's input, minimise and restore.
    public static bool Front(IntPtr h) {
        uint pid; uint front = GetWindowThreadProcessId(GetForegroundWindow(), out pid), me = GetCurrentThreadId();
        AttachThreadInput(me, front, true);
        ShowWindow(h, 6); ShowWindow(h, 9); BringWindowToTop(h); SetForegroundWindow(h);
        AttachThreadInput(me, front, false);
        System.Threading.Thread.Sleep(700);
        return GetForegroundWindow() == h;
    }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SetWindowText(IntPtr h, string text);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint p, out Rect r, uint ini);
}
public static class Volume {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Enumerator { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEnumerator { int EnumAudioEndpoints(int f, int m, out IntPtr c); int GetDefaultAudioEndpoint(int flow, int role, out IDevice d); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice { int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IManager { int A(IntPtr g, int f, out IntPtr c); int B(IntPtr g, int f, out IntPtr v); int GetSessionEnumerator(out ISessions s); }
    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISessions { int GetCount(out int n); int GetSession(int i, out IControl c); }
    [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IControl { int A(out int s); int B(out IntPtr n); int C(string n, IntPtr c); int D(out IntPtr p); int E(string p, IntPtr c); int F(out Guid g);
        int G(ref Guid g, IntPtr c); int H(IntPtr c); int I(IntPtr c); int J(out IntPtr id); int K(out IntPtr id); int GetProcessId(out uint pid); }
    [ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISimple { int SetMasterVolume(float level, ref Guid ctx); int GetMasterVolume(out float level); }
    // Sets the volume of one process on the default output and returns what it was, or -1 if it has no sound session.
    public static float Set(int process, float level) {
        IDevice device; ((IEnumerator)new Enumerator()).GetDefaultAudioEndpoint(0, 1, out device);
        var iid = typeof(IManager).GUID; object o; device.Activate(ref iid, 23, IntPtr.Zero, out o);
        ISessions list; ((IManager)o).GetSessionEnumerator(out list); int n; list.GetCount(out n); float was = -1;
        for (int i = 0; i < n; i++) {
            IControl c; list.GetSession(i, out c); uint pid; c.GetProcessId(out pid); if (pid != (uint)process) continue;
            var v = (ISimple)c; v.GetMasterVolume(out was); var none = Guid.Empty; v.SetMasterVolume(level, ref none);
        }
        return was;
    }
}}
'@ }
# The largest 16:9 client size at which two windows stand side by side on the main screen's work area.
function Get-HandoverSize {
    [void][NoahHandover.Win]::SetProcessDPIAware()
    $area = New-Object NoahHandover.Win+Rect
    [void][NoahHandover.Win]::SystemParametersInfo(0x30, 0, [ref]$area, 0)
    $half = [math]::Floor(($area.R - $area.L) / 2) - 4
    $w = [int]([math]::Floor([math]::Min($half, ($area.B - $area.T - 60) * 16 / 9) / 16) * 16)
    return @{ W = $w; H = [int]($w * 9 / 16); Area = $area }
}
function Save-HandoverScreen {
    $values = @{}
    foreach ($n in (Get-Item -LiteralPath $gameKey).Property | Where-Object { $_ -like 'Screenmanager*' }) { $values[$n] = (Get-ItemProperty -LiteralPath $gameKey -Name $n).$n }
    $script:handoverScreen = $values
}
# After the games are closed: they write their window size when they quit.
function Restore-Handover {
    if (!$script:handoverScreen) { return }
    foreach ($n in $script:handoverScreen.Keys) { Set-ItemProperty -LiteralPath $gameKey -Name $n -Value $script:handoverScreen[$n] }
    $changed = @($script:handoverScreen.Keys | Where-Object { "$((Get-ItemProperty -LiteralPath $gameKey -Name $_).$_)" -ne "$($script:handoverScreen[$_])" })
    Step "handover: window settings restored ($($script:handoverScreen.Count) values, $($changed.Count) differ)"
    $script:handoverScreen = $null
}
function Set-HandoverWindow([IntPtr]$window, [int]$left, [int]$top, [string]$title) {
    [void][NoahHandover.Win]::SetWindowText($window, $title)
    [void][NoahHandover.Win]::SetWindowPos($window, [IntPtr]::Zero, $left, $top, 0, 0, 0x0005)   # keep size and order
    $c = New-Object NoahHandover.Win+Rect; $r = New-Object NoahHandover.Win+Rect
    [void][NoahHandover.Win]::GetClientRect($window, [ref]$c); [void][NoahHandover.Win]::GetWindowRect($window, [ref]$r)
    Step "handover: '$title' client $($c.R)x$($c.B), window $($r.L),$($r.T) to $($r.R),$($r.B)"
}
