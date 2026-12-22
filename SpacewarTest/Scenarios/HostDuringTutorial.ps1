# The Tutorial part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
$phaseLog = Join-Path $testRoot 'BepInEx\NoahCoop-phase.log'
$command = Join-Path $testRoot 'SpacewarTest\GameDriver\command.txt'
$gameLogs['phase.log'] = $phaseLog
$gameLogs['hang.log'] = Join-Path $testRoot 'BepInEx\NoahCoop-hang.log'   # where the game stopped, if it froze
$p1Save = Join-Path $saves 'SaveData00.sav'
function Phase { Read-Shared $phaseLog }
# Scenes end with the game's own Skip, held as a player would (Y); A turns a page where a scene does not allow it.
$script:skipNext = Get-Date
function Skip-Scene {
    if ((Get-Date) -lt $script:skipNext) { return }
    Set-Content -LiteralPath $command 'seq 0 0 2400 Y; 0 0 200; 0 0 150 A; 0 0 150' -NoNewline
    $script:skipNext = (Get-Date).AddSeconds(3.2)
}
function Until([string]$what, [int]$seconds, [scriptblock]$condition, [switch]$Skip) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { if ($p1.HasExited) { throw "P1's game closed while waiting for $what" }; if ($Skip) { Skip-Scene }; if (& $condition) { return }; Start-Sleep -Milliseconds 700 }
    throw "timed out after $seconds s waiting for $what"
}
function Hello([string]$tag, [string]$folder, [string]$expect) {
    Invoke-ServerSteamProbe -Context $ctx -Tag $tag -Arguments @(@('probe', "`"$(Join-Path $folder 'NoahServer-steam.txt')`"", '8000') + @($expect | Where-Object { $_ })) -TimeoutSeconds 40
}

# ---- P1 opens their own game and starts a new file ----
[void](Build-ServerSteamProbe -Context $ctx)
Clear-GameLogs; if (Test-Path -LiteralPath $command) { Remove-Item -LiteralPath $command -Force }
$psi = New-Object System.Diagnostics.ProcessStartInfo($hostExe, '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
$psi.UseShellExecute = $false; $psi.WorkingDirectory = $testRoot
$variables = @{ NOAH_DUAL = 'Host'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = '640'; NOAH_HEIGHT = '360'; NOAH_QA_INPUT = '1'
    NOAH_BRIDGE = '0'; NOAH_NATIVE_LOBBY = '1'; NOAH_GOD = '0'; NOAH_LOAD = '0'; NOAH_NATIVE_INTRO = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
foreach ($n in $variables.Keys) { $psi.EnvironmentVariables[$n] = $variables[$n] }
$p1 = [Diagnostics.Process]::Start($psi); [void]$ctx.ActiveProcesses.Add($p1); [void](Games)
Step "P1's game opened on a new file, pid $($p1.Id)"
Until 'P1''s game on its isolated saves' 120 { $t = Read-Shared $gameLogs['trace.log']; if ($t -match 'Save path verified=False') { Stop-Process -Id $p1.Id -Force; throw 'P1''s game is not on its isolated saves' }; $t -match "Save path verified=True .*$session" }
Until 'P1 to enter the introduction' 150 { (Phase) -match 'map:\S*->ma_tutorial_01' }
Until 'P1''s opening scenes to end' 200 -Skip {
    $last = @((Phase) -split "`n" | Where-Object { $_ -match '\| phase ' }) | Select-Object -Last 1
    $last -match 'Event->Main.*freeplay:False->True' -and ((Get-Date) - (Get-Item -LiteralPath $phaseLog).LastWriteTime).TotalSeconds -gt 5 }
Save-Picture (Get-Process -Id $p1.Id).MainWindowHandle 'tutorial-playing'
Check 'P1 is playing the introduction, with no save yet and nothing hosted' (!(Test-Path -LiteralPath $p1Save) -and @(Servers).Count -eq 0 -and @(Watchdogs).Count -eq 0) 'free play in ma_tutorial_01'

# ---- Hosting starts now ----
Open-Launcher
Press (Wait-Id $main 'HostCoop') 'Host Co-op during the introduction'
$picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 300
New-Item -ItemType Directory -Force "$serverCopy\BepInEx\plugins\NoahTestDriver", "$serverCopy\SpacewarTest\GameDriver" | Out-Null
Copy-Item (Join-Path $BuildDirectory 'NoahTestDriver.dll') "$serverCopy\BepInEx\plugins\NoahTestDriver\" -Force
$slot = Find-Id $picker 'Slot1'; $slotText = $slot.Current.Name
Press $slot 'slot 1'
$st = Wait-Status $main 'server: waiting' 240 'waiting for the introduction'
Check 'a slot without a save can be hosted and waits for the introduction' ($slotText -match 'no save yet' -and $st -match 'Waiting for P1 to finish the introduction') "$slotText; $($st -replace "`r?`n", ' | ')"
$hosted = Get-Date
$st = Wait-Status $main 'Steam: server online' 180 'the server on Steam while P1''s game is open'
Check 'the server reaches Steam although P1''s game was already open' $true "$([int]((Get-Date) - $hosted).TotalSeconds) s after it began waiting"
Start-Sleep 5
$sv = @(Servers); $gm = @(Games)
Check 'P1''s open game is kept: one server, one watchdog, no second game' ($sv.Count -eq 1 -and @(Watchdogs).Count -eq 1 -and $gm.Count -eq 1 -and $gm[0].ProcessId -eq $p1.Id) "servers $($sv.Count), games $($gm.Count)"
$waiting = Join-Path $sessionDir 'waiting'; $current = Join-Path $sessionDir 'current'
$early = Hello 'hello-waiting' $waiting 'expect-no-answer'
Check 'a hello during the introduction is declined' (($early.Lines -match 'PROBE status=NO_ANSWER') -and ((ServerLog) -match 'declined: the server is not ready \(waiting')) 'no answer; the server logged the refusal'
Check 'no world exists while P1 plays' (!(Test-Path -LiteralPath $current) -and !(Test-Path -LiteralPath $p1Save) -and !((ServerLog) -match 'Seeded from|Server ready')) 'no session, save or seed'
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-waiting'

# ---- P1 finishes; the game's own tutorial end, because the test cannot play its rooms ----
Set-Content -LiteralPath $command 'town' -NoNewline
Until 'P1 to reach town' 150 { (Phase) -match 'map:\S*->Town0001' }
Until 'P1''s first save' 240 -Skip { Test-Path -LiteralPath $p1Save }
$saved = Get-Date
$st = Wait-Status $main 'Ready: waiting in town' 240 'ready from P1''s first save'
$readyAfter = [int]((Get-Date) - $saved).TotalSeconds
$own = (Get-FileHash -LiteralPath $p1Save).Hash
$log = ServerLog
Check 'the server initializes from P1''s first save by itself' (($log -match 'P1 finished the introduction: their save is at story phase 10020') -and ($log -match 'New slot 1 session') -and ($log -match "Seeded from P1's world data") -and ($log -match 'Initialization verified')) "ready $readyAfter s after the save"
Check 'nothing was restarted' (@(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $sv[0].ProcessId -and @(Games).Count -eq 1 -and @(Games)[0].ProcessId -eq $p1.Id -and $st -notmatch 'restarts') "server $($sv[0].ProcessId), game $($p1.Id)"
$order = @($log | Where-Object { $_ -match 'Save path moved to the slot session, verified=True|Initialization verified|Server ready' } | ForEach-Object { [regex]::Match($_, 'Save path moved|Initialization verified|Server ready').Value })
Check 'ready came last, after the save folder and the world were verified' (($order -join ',') -eq 'Save path moved,Initialization verified,Server ready') ($order -join ' > ')
$late = Hello 'hello-ready' $current ''
Check 'the ready server answers' ([bool]($late.Lines -match 'PROBE status=ANSWERED')) 'hello answered through the session''s Steam ID'
Save-Picture (Get-Process -Id $p1.Id).MainWindowHandle 'p1-town'
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-ready'
Start-Sleep 5
Check 'the server only read P1''s save' ((Get-FileHash -LiteralPath $p1Save).Hash -eq $own) 'unchanged'
Stop-Hosting 'tutorial'
Check 'P1''s game keeps running after hosting stops' (!$p1.HasExited) "pid $($p1.Id)"
