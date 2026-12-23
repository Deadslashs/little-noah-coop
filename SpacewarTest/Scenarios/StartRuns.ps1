# The Start part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 07 (S02, S10, S12): each run needs one command of P1's. P1 alone, with P2 unready and with P2 ready; from the
# launcher and by leaving town in P1's own game. P2's ready is advice, and P2 cannot start a run. Unattended tests enter 4 s
# after town and again 30 s after a run (EnterDungeon), so every wait here lasts 40 s.
. "$PSScriptRoot\TwoGames.ps1"
$playerA = '76561201960265729'   # a stand-in; no account of ours
$serverTrace = "$serverCopy\SpacewarTest\GameDriver\trace.log"
function Window([string]$who) { (Get-Process -Id $(if ($who -eq 'P1') { @(Games)[0].ProcessId } else { $p2.Id })).MainWindowHandle }
function Said([string]$who) { @((Read-Shared $(if ($who -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -split "`r?`n" | Where-Object { $_ -match '\[online\]' }) }
function Wait-Said([string]$who, [string]$text, [int]$after, [int]$seconds = 20) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who is told '$text'" -Seconds $seconds -Condition { if (@(Said $who | Select-Object -Skip $after) -match $text) { return $true }; return $null })
    Step "$who is told: $text"
}
function Wait-Game-State([string]$who, [string]$pattern, [string]$why, [int]$seconds = 30) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $why" -Seconds $seconds -Condition { $script:st = Ask $who 'route status'; if ($st -match $pattern) { return $true }; return $null })
}
function Runs { @(ServerLog | Where-Object { $_ -match 'Starting dungeon' }).Count }
function Where-World { $r = Fields (Join-Path $current 'NoahServer-status.txt'); "$($r['step']); players=$($r['players']) guest=$($r['guest'])" }
# Past both unattended start windows: nothing starts by itself.
function Wait-Unstarted([string]$name) {
    $n = Runs; $from = Get-Date
    while (((Get-Date) - $from).TotalSeconds -lt 40) { if ((Runs) -ne $n) { break }; Start-Sleep 1 }
    $s = Where-World
    Check "no run starts by itself, $name" ((Runs) -eq $n -and $s -match "Ready: waiting in town for P1's start command") "40 s in town; $s"
}
# Leaves town the game's own way: on this save, running right off the airship's edge. The driver holds a step for 5 s at most;
# what is left of the run after the fall is stopped, so Noah stays at the town start.
function Depart([string]$who) {
    $dir = Join-Path $(if ($who -eq 'P1') { $testRoot } else { $guestRoot }) 'SpacewarTest\GameDriver'
    $n = @(Route $who).Count
    $tmp = Join-Path $dir 'walk.tmp'; [IO.File]::WriteAllText($tmp, 'seq 1 0 5000; 1 0 5000; 1 0 5000'); Move-Item -LiteralPath $tmp -Destination (Join-Path $dir 'command.txt') -Force
    Step "$who runs right, off the airship's edge"
    $until = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $until) {
        if (@(Route $who | Select-Object -Skip $n) -match 'own departure stays in town') {
            Save-Picture (Window $who) "$who-departs-$(Get-Date -Format 'HHmmss')"; Step "$who left town"
            [IO.File]::WriteAllText($tmp, 'seq 0 0 20'); Move-Item -LiteralPath $tmp -Destination (Join-Path $dir 'command.txt') -Force
            Wait-Game-State $who 'play=(town,Main,free|dungeon,)' 'its Noah is back in town, or already on the way into the run' 30
            return $true
        }
        Start-Sleep -Milliseconds 200
    }
    Save-Picture (Window $who) "$who-did-not-depart"
    return $false
}
# A spot of the 960 x 550 lobby panel, clicked with window messages.
function Click-Panel([string]$who, [double]$x, [double]$y) {
    $scale = [Math]::Min([Math]::Min(640 * .9 / 960, 360 * .86 / 550), [Math]::Max(360 / 1080 * 1.15, .6))
    $at = [IntPtr](([int]((360 - 550 * $scale) / 2 + $y * $scale) -shl 16) -bor [int]((640 - 960 * $scale) / 2 + $x * $scale))
    foreach ($m in @(0x200, 0), @(0x201, 1), @(0x202, 0)) { [void][NoahUi.Native]::PostMessage((Window $who), $m[0], [IntPtr]$m[1], $at); Start-Sleep -Milliseconds 150 }
}
function Set-GuestReady([bool]$ready) {
    [void](Ask 'P2' 'panel join' '^panel: '); Start-Sleep 1
    Click-Panel 'P2' 659 245
    Wait-Game-State 'P2' "ready=$ready " "the server knows P2 is $(if ($ready) { 'ready' } else { 'not ready' })"
    Start-Sleep 1; Save-Picture (Window 'P2') "p2-panel-ready-$ready"
    [void](Ask 'P2' 'panel close' '^panel: ')
}
function End-Run([string]$what) {
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $script:runLog)
    $n = @(ServerLog).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    [void](Wait-Log 'Status ready: Ready: waiting in town' 150 "back in town after $what" $n)
    Wait-Game-State 'P1' 'inRun=False ' 'P1''s game knows the world is back in town'
    Return-Home
    Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) "launcher-after-$($what -replace ' ', '-')"
}
# P1's game sends a command it held back. The server waits in town by now, but not in the period the command was given in.
function Deliver-Late([string]$what) {
    $log = @(ServerLog).Count; $n = Runs
    [void](Ask 'P1' 'route start release')
    [void](Wait-Log "Start command from P1's game: " 20 "the late command: $what" $log); Start-Sleep 6
    Check "a late command starts nothing: $what" ((Runs) -eq $n -and $hit -match ': Late$') ($hit -replace '^\S+ ', '')
}
function Start-Seen([string]$what, [int]$before) {
    [void](Wait-Log 'Starting dungeon' 30 "the run starts: $what" $script:runLog)
    Start-Sleep 1
    return (Runs) -eq $before + 1
}

# ---- P1 alone ----
Host-ForTwo
[void](Wait-Route 'P1' 'lobby (\d+) created' 60 'its lobby')
$lobbyId = [regex]::Match($hit, 'lobby (\d+)').Groups[1].Value
Wait-Game-State 'P1' 'world=Admitted slot=1 ' 'P1 comes in'
$arguments = (Fields (Join-Path $watch 'watchdog.txt'))['args']
Check 'the launcher starts the server without unattended entry' ($arguments -and $arguments -notmatch 'dev-autostart') 'S10: only developer tests pass it'
[void](Wait-Status $main 'P2: not here' 20 'that P2 is absent')
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-p2-absent'
Wait-Unstarted 'P1 alone'
$runLog = @(ServerLog).Count; $n = Runs
$left = Depart 'P1'
$ok = $left -and (Start-Seen 'P1 alone, from its own game' $n)
Check 'P1 alone starts a run by leaving town in its own game' ($ok -and [bool](@(ServerLog | Select-Object -Skip $runLog) -match "Start command from P1's game: Accepted")) 'off the airship''s edge, as in the game itself'
Wait-Said 'P1' 'co-op run is starting|co-op run has started' 0
Wait-Game-State 'P1' 'inRun=True runs=1 play=dungeon,Main,free' 'P1''s own game followed into the run and can be played on (step 09)' 60
Save-Picture (Window 'P1') 'p1-after-departure'
$n = Runs; $log = @(ServerLog).Count
[void](Ask 'P1' 'route start'); [void](Wait-Log "Start command from P1's game: Running" 20 'a second command during the run' $log)
Check 'a command during a run starts nothing' ((Runs) -eq $n) 'answered: already started'
[void](Ask 'P1' 'route start hold')
End-Run 'the first run'
Wait-Unstarted 'after the first run'
Deliver-Late 'given during the run, delivered after it'
[void](Ask 'P1' 'route start hold')
[void](Driver 'failtutorial open unknown' 'failtutorial: '); [void](Wait-Log 'Status paused' 30 'the server is held up by a menu')
[void](Driver 'failtutorial close' 'failtutorial: ')
[void](Wait-ServerCondition -Context $ctx -Description 'the server waits in town again' -Seconds 40 -Condition { if ((Where-World) -match 'Ready: waiting in town') { return $true }; return $null })
Deliver-Late 'given before an interruption, delivered after it'
# ---- P2 here, not ready ----
[void](Driver 'access friend A yes' 'access: stand-in')
$log = @(ServerLog).Count
[IO.File]::WriteAllText((Join-Path $current 'NoahServer.invite'), $playerA); [void](Wait-Log 'Access: P1 invited' 20 'the invitation file' $log)
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-Game-State 'P2' 'world=Admitted slot=2 .*ready=False inRun=False' 'P2 comes in' 60
Wait-Said 'P2' 'Press F6 when ready' 0
[void](Wait-Status $main 'P2: not ready' 20 'that P2 is not ready')
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-p2-not-ready'
$n = Runs; $log = @(ServerLog).Count; $said = @(Said 'P2').Count
$left = Depart 'P2'
Check 'P2 leaving town in its own game starts nothing' ($left -and (Runs) -eq $n -and !(@(ServerLog | Select-Object -Skip $log) -match 'Start command')) 'not even sent'
Wait-Said 'P2' 'Only the host can start a run' $said
Wait-Game-State 'P2' 'play=town,Main,free' 'P2''s own game goes on in town' 40
$log = @(ServerLog).Count
[void](Ask 'P2' 'route start'); [void](Wait-Log "Start command from P2's game: NotHost" 20 'the server refuses P2''s command' $log); Start-Sleep 6
Check 'the server refuses a start command from P2' ((Runs) -eq $n) 'P2''s game sent one anyway'
$log = @(ServerLog).Count
[void](Driver 'tryentry' 'tryentry: '); [void](Wait-Log 'Refused a dungeon start that P1 did not command' 20 'automation on the server' $log); Start-Sleep 6
Check 'test automation cannot start a run in normal hosting' ((Runs) -eq $n) 'S10'
[void](Ask 'P1' 'route start hold')
$runLog = @(ServerLog).Count; $n = Runs
Press (Wait-Id $main 'StartRun') 'Start run'
Check 'P1 starts a run with P2 not ready' (Start-Seen 'the launcher, P2 not ready' $n) 'the launcher''s Start run'
Wait-Said 'P2' 'The co-op run has started' 0
End-Run 'the second run'
Deliver-Late 'given before a run, delivered after it'

# ---- P2 ready ----
Wait-Game-State 'P2' 'world=Admitted slot=2 .*ready=False inRun=False runs=2' 'P2 in town again' 60
$said = @(Said 'P1').Count
Set-GuestReady $true
Wait-Said 'P1' 'Your friend is ready' $said
[void](Wait-Status $main 'P2: ready' 20 'that P2 is ready')
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-p2-ready'; Save-Picture (Window 'P1') 'p1-friend-ready'
[void](Ask 'P1' 'panel host' '^panel: '); Start-Sleep 1; Save-Picture (Window 'P1') 'p1-panel-friend-ready'; [void](Ask 'P1' 'panel close' '^panel: ')
Check 'P1 sees that P2 is ready' ($true) 'in the game and in the launcher'
Wait-Unstarted 'with P2 ready'
$said = @(Said 'P1').Count
Set-GuestReady $false; Wait-Said 'P1' 'Your friend is not ready yet' $said; [void](Wait-Status $main 'P2: not ready' 20 'that P2 changed its mind')
Set-GuestReady $true
Check 'P2 can take ready back and give it again' ($true) 'the server, P1''s game and the launcher follow'
$runLog = @(ServerLog).Count; $n = Runs
$left = Depart 'P1'
Check 'P1 starts a run with both ready' ($left -and (Start-Seen 'P1''s game, P2 ready' $n)) 'off the airship''s edge'
Start-Sleep 2
Check 'the launcher follows a run started from the game' ($null -eq (Find-Name $main 'Back in town. Start the next run when you like.') -and (Status $main) -notmatch 'waiting in town') ((Status $main) -replace "`r?`n", ' | ')
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-during-the-third-run'
Wait-Game-State 'P2' 'ready=False inRun=True runs=3' 'ready ends with the start'
End-Run 'the third run'
Wait-Game-State 'P2' 'world=Admitted slot=2 .*ready=False inRun=False' 'P2 in town again' 60
Check 'ready does not carry over to the next run' ((Where-World) -match 'guest=not ready') (Where-World)
Wait-Unstarted 'after the last run'
$runLog = @(ServerLog).Count; $n = Runs
[void](Ask 'P1' 'route start hold'); Start-Sleep 5; [void](Ask 'P1' 'route start release')
Check 'a slow command still counts within its own waiting period' (Start-Seen 'delivered 5 s later' $n) 'lateness alone refuses nothing'
End-Run 'the fourth run'
Check 'every run had its own command' ((Runs) -eq 4) "four commands, $(Runs) runs"
Stop-Hosting 'start'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'