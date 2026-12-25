# The in-game lobby panel, filmed in one real game on an isolated copy (SpacewarTest\Dual\Guest) and isolated saves.
# It asks Steam for nothing. Pictures go to SpacewarTest\runs\panel-<stamp> (git-ignored: they show the game's artwork).
# -Art <regex> also lists the game's own sprites in memory.
param([string]$BuildDirectory, [string]$Art, [int]$Width = 1280, [int]$Height = 720)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
$root = Split-Path (Split-Path $PSScriptRoot)
if (!$BuildDirectory) { $BuildDirectory = Join-Path $root 'NoahCoopLauncher\obj\launcher-tests' }
if (Get-Process LittleNoah -ErrorAction SilentlyContinue) { throw 'Close Little Noah first.' }
$game = Join-Path $root 'SpacewarTest\Dual\Guest'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$pictures = Join-Path $root "SpacewarTest\runs\panel-$stamp"
$session = [guid]::NewGuid().ToString('N'); $saves = Join-Path $game "TestSaves\$session"
$trace = Join-Path $game 'SpacewarTest\GameDriver\trace.log'; $command = Join-Path $game 'SpacewarTest\GameDriver\command.txt'
New-Item -ItemType Directory -Force $pictures, $saves | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type -Namespace NoahUi -Name Shot -MemberDefinition @"
[StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
"@
[void][NoahUi.Shot]::SetProcessDPIAware()   # with display scaling the clicks and pictures would miss their place
function Trace { @(Read-ServerLogLines -Path $trace) }
function Wait-Trace([string]$pattern, [int]$seconds, [int]$after = 0) {
    $until = (Get-Date).AddSeconds($seconds)
    while (!@(Trace | Select-Object -Skip $after | Where-Object { $_ -match $pattern }).Count) { if ($p.HasExited) { throw 'the game closed' }; if ((Get-Date) -gt $until) { throw "timed out waiting for $pattern" }; Start-Sleep -Milliseconds 300 }
}
function Tell([string]$text) {
    $n = @(Trace).Count
    [IO.File]::WriteAllText("$command.tmp", $text); Move-Item -LiteralPath "$command.tmp" -Destination $command -Force
    Wait-Trace '^\S+ panel: (done|failed|\d+ sprites|what)' 30 $n
    if ($bad = @(Trace | Select-Object -Skip $n | Where-Object { $_ -match 'panel: (failed|what)' })) { throw ($bad -join ' ') }
}
function Picture([string]$name) {
    Start-Sleep -Milliseconds 900
    $window = (Get-Process -Id $p.Id).MainWindowHandle
    $r = New-Object NoahUi.Shot+Rect; [void][NoahUi.Shot]::GetWindowRect($window, [ref]$r)
    $bmp = New-Object Drawing.Bitmap ($r.Right - $r.Left), ($r.Bottom - $r.Top)
    $g = [Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc(); [void][NoahUi.Shot]::PrintWindow($window, $dc, 2)
    $g.ReleaseHdc($dc); $g.Dispose(); $bmp.Save((Join-Path $pictures "$name.png")); $bmp.Dispose()
}
# Clicks a spot of the 960 x 550 panel with window messages, so the PC's own mouse is not touched.
function Click([double]$x, [double]$y) {
    $scale = [Math]::Min([Math]::Min($Width * .9 / 960, $Height * .86 / 550), [Math]::Max($Height / 1080 * 1.15, .6))
    $at = [IntPtr](([int](($Height - 550 * $scale) / 2 + $y * $scale) -shl 16) -bor [int](($Width - 960 * $scale) / 2 + $x * $scale))
    $window = (Get-Process -Id $p.Id).MainWindowHandle
    foreach ($m in @(0x200, 0), @(0x201, 1), @(0x202, 0)) { [void][NoahUi.Shot]::PostMessage($window, $m[0], [IntPtr]$m[1], $at); Start-Sleep -Milliseconds 150 }
}
$keep = @{}; $p = $null
try {
    foreach ($n in 'NoahCoop', 'NoahTestDriver') {
        $target = Join-Path $game "BepInEx\plugins\$n\$n.dll"; $copy = Join-Path $pictures "$n.kept"
        Copy-Item -LiteralPath $target -Destination $copy; $keep[$target] = $copy
        Copy-Item -LiteralPath (Join-Path $BuildDirectory "$n.dll") -Destination $target -Force
    }
    foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $root "SpacewarTest\FreshSave\$f") $saves }
    foreach ($f in $trace, $command) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
    $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $game 'LittleNoah.exe'), "-screen-fullscreen 0 -screen-width $Width -screen-height $Height")
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $game
    $variables = @{ NOAH_DUAL = 'Guest'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = "$Width"; NOAH_HEIGHT = "$Height"; NOAH_QA_INPUT = '1'
        NOAH_BRIDGE = '0'; NOAH_NATIVE_LOBBY = '1'; NOAH_ROUTE_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"   # the port makes the test driver leave out real controllers
        NOAH_GOD = '1'; NOAH_LOAD = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
    foreach ($n in $variables.Keys) { $psi.EnvironmentVariables[$n] = $variables[$n] }
    $p = [Diagnostics.Process]::Start($psi)
    Wait-Trace "Save path verified=True .*$session" 120
    Wait-Trace 'Seeded save in play' 150
    Start-Sleep 3
    if ($Art) { Tell "panel art $Art"; Trace | Where-Object { $_ -match 'panel: (sprite|font|\d+ sprites)' } | ForEach-Object { $_ -replace '^\S+ ', '' } }
    Tell 'panel join'; Tell 'panel say Paste or enter a lobby ID, then press Join.'; Picture 'join-empty'
    Click 659 245; $joined = $false   # the game writes its log a little late
    for ($i = 0; !$joined -and $i -lt 20; $i++) { Start-Sleep -Milliseconds 500; $joined = @(Read-ServerLogLines -Path (Join-Path $game 'BepInEx\LogOutput.log') | Where-Object { $_ -match "Enter or paste the host's numeric lobby ID" }).Count -gt 0 }
    "CHECK $(if ($joined) { 'PASS' } else { 'FAIL' }): a click on Join answers (no ID entered)"
    Click 480 471; Picture 'closed-by-click'
    Tell 'panel join'
    Tell 'panel id 109775240917155841'
    Tell "panel say No co-op server found. The lobby is closed or was made by another mod version. Ask for a fresh ID."; Picture 'join-long-message'
    Tell "panel say Only the host's Steam friends can join. Become Steam friends first."; Picture 'join-message'
    Tell 'panel host'; Tell 'panel say The co-op lobby opens as soon as the server is ready.'; Picture 'host'
    Tell 'panel join'; Tell 'panel pad XInputControllerWindows'; Picture 'join-xbox'
    Tell 'panel pad DualShock4GamepadHID'; Picture 'join-playstation'
    Tell 'panel close'; Tell 'panel say Co-op lobby ready. Press F7 for the lobby ID.'; Picture 'status-line'
    "RESULT: pictures in $pictures"
} finally {
    if ($p -and !$p.HasExited) { [void]$p.CloseMainWindow(); if (!$p.WaitForExit(20000)) { Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(10000) } }
    Start-Sleep 1
    $log = Join-Path $game 'BepInEx\LogOutput.log'
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log | Where-Object { $_ -match 'NoahCoop\]' -and $_ -match 'Error|Warning|\[panel\]' } | Select-Object -First 20 }
    foreach ($t in $keep.Keys) { Copy-Item -LiteralPath $keep[$t] -Destination $t -Force; Remove-Item -LiteralPath $keep[$t] }
    if (Test-Path -LiteralPath $saves) { Remove-Item -LiteralPath $saves -Recurse -Force }
}