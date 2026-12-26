# v0.5.2-b step 02: runs a test on a second Windows desktop that is never shown, so no test window can take focus or cover
# the screen. Everything the test starts (launcher, dialogs, games, consoles) inherits that desktop; pictures come from the
# windows themselves (PrintWindow). Sound still plays. Tests that need real keys or a person cannot run this way.
#   Run-Hidden.ps1 -Log <file> <script.ps1> [arguments of the script]
param([Parameter(Mandatory)][string]$Log, [Parameter(Mandatory)][string]$Script, [Parameter(ValueFromRemainingArguments)][string[]]$Rest)
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class NoahDesktop {
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct STARTUPINFO { public int cb; public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags; public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError; }
    [StructLayout(LayoutKind.Sequential)] public struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int pid, tid; }
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr mode, int flags, uint access, IntPtr attributes);
    [DllImport("user32.dll")] public static extern bool CloseDesktop(IntPtr h);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern bool CreateProcess(string app, System.Text.StringBuilder command, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] public static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] public static extern bool GetExitCodeProcess(IntPtr h, out int code);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
}
'@
function Quote([string]$s) { "'" + $s.Replace("'", "''") + "'" }
$path = (Resolve-Path -LiteralPath $Script).Path
# A -name stays a parameter name; everything else is quoted.
$arguments = @(foreach ($a in $Rest) { if ($a -match '^-[A-Za-z]+$') { $a } else { Quote $a } }) -join ' '
$inner = "`$env:NOAH_HIDDEN_DESKTOP='1'; & $(Quote $path) $arguments *> $(Quote $Log); exit `$LASTEXITCODE"
$command = "`"$((Get-Process -Id $PID).Path)`" -NoProfile -ExecutionPolicy Bypass -EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner)))"
$name = "NoahTest$PID"
$desktop = [NoahDesktop]::CreateDesktop($name, [IntPtr]::Zero, [IntPtr]::Zero, 0, 0x10000000, [IntPtr]::Zero)
if ($desktop -eq [IntPtr]::Zero) { throw "No hidden desktop: error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
try {
    $si = New-Object NoahDesktop+STARTUPINFO; $si.cb = [Runtime.InteropServices.Marshal]::SizeOf($si); $si.lpDesktop = "winsta0\$name"
    $pi = New-Object NoahDesktop+PROCESS_INFORMATION
    if (![NoahDesktop]::CreateProcess([NullString]::Value, (New-Object Text.StringBuilder $command), [IntPtr]::Zero, [IntPtr]::Zero, $false, 0x08000000, [IntPtr]::Zero, (Get-Location).Path, [ref]$si, [ref]$pi)) {
        throw "The test did not start: error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    Write-Output "hidden desktop $name, test pid $($pi.pid)"
    [void][NoahDesktop]::WaitForSingleObject($pi.hProcess, [uint32]::MaxValue)
    $code = 0; [void][NoahDesktop]::GetExitCodeProcess($pi.hProcess, [ref]$code)
    [void][NoahDesktop]::CloseHandle($pi.hProcess); [void][NoahDesktop]::CloseHandle($pi.hThread)
    exit $code
} finally { [void][NoahDesktop]::CloseDesktop($desktop) }
