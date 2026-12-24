# The Exit part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 14 (S12, S13, S34, D5): one player's game really closes while the server runs, and the other goes on.
#   run 1   P1 closes. P2 leads: moves, sets off an encounter, changes rooms with the world. The run ends in defeat with P1 away;
#           P2 is back in town, gets ready and waits, and cannot start a run. P1 opens its game and starts the next one
#   run 2   P1 closes and comes back during the run: it waits while P2 leads on. When the run ends, P1 leads again
#   run 3   P2 closes. P1 goes on, the run ends, and P1 starts run 4 alone
# The driver ends the runs through the game's own end of a dungeon: nobody can fight in the shared world yet (v0.5.2-b).
# Defeat and Give Up lead back to town. A cleared dungeon leads the game to its title screen, which is for v0.5.3-b.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\EncounterTools.ps1"
$lead = 'Links: P\d leads'
function Runs { @(ServerLog | Where-Object { $_ -match 'Starting dungeon' }).Count }
function Exit-Game([string]$who, [string]$tag) {
    $script:n = @(ServerLog).Count
    if ($who -eq 'P1') { $p = Get-Process -Id @(Games)[0].ProcessId; $logs = $gameLogs } else { $p = Get-Process -Id $p2.Id; $logs = $guestLogs }
    $null = $p.Handle; [void]$p.CloseMainWindow(); $script:closedAt = [DateTimeOffset]::UtcNow
    if (!$p.WaitForExit(20000)) { throw "$who's game did not close" }
    Step "$who closed its game"
    foreach ($x in $logs.Keys) { if (Test-Path -LiteralPath $logs[$x]) { Copy-Item -LiteralPath $logs[$x] -Destination (Join-Path $ctx.EvidenceDir "$tag-$x"); Remove-Item -LiteralPath $logs[$x] -Force } }
}
# P1 opens its game again. The launcher offers that only when hosting starts, so P1 does it from Steam; here it is opened as the launcher opened it.
function Open-P1([string]$tag) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo($hostExe, '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $testRoot
    $v = @{ NOAH_DUAL = 'Host'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = '640'; NOAH_HEIGHT = '360'; NOAH_QA_INPUT = '1'; NOAH_BRIDGE = '0'
        NOAH_NATIVE_LOBBY = '1'; NOAH_ROUTE_PORT = "$routePort"; NOAH_GOD = '1'; NOAH_LOAD = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
    foreach ($k in $v.Keys) { $psi.EnvironmentVariables[$k] = $v[$k] }
    [void]$ctx.ActiveProcesses.Add([Diagnostics.Process]::Start($psi))
    Launcher-Says "while P1's game opens ($tag) nobody is told to open it" 'Your game is open but not in the co-op world yet'
    Wait-Game $tag
}
function Step-Alone([string]$who) {
    $i = $who.Substring(1); $a = Moves 'server'; $from = Spot (Field (Moves $who) 'own')
    Send-Driver $who 'seq -1 0 600; 0 0 300'; Start-Sleep 2
    $script:own = Field (Moves $who) 'own'; $b = Moves 'server'; $at = Spot $own
    $script:way = [Math]::Abs($at.X - $from.X)
    return $way -gt .6 -and (Near $own (Field $b "p$i")) -and [int](Field $b "accepted$i") -gt [int](Field $a "accepted$i")
}
function End-As([string]$how) {
    $script:e = @(ServerLog).Count
    [void](Driver "endrun $how" 'endrun: ')
    [void](Wait-Log 'Status ready: Ready: waiting in town' 180 "back in town after the run ($how)" $e)
}
$p2Alone = 'part1=False waiting1=False lost1=False kept1={0} attached1=False part2=True waiting2=False lost2=False kept2=True attached2=True leader=2 connected=1 empty=False frozen=False'
$p1Alone = 'part1=True waiting1=False lost1=False kept1=True attached1=True part2=False waiting2=False lost2=False kept2={0} attached2=False leader=1 connected=1 empty=False frozen=False'

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); [void](Driver 'access friend B yes' 'access: stand-in'); Send-Invitation $playerA; Send-Invitation $playerB
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'; Start-Sleep 4

# ---- Run 1: P1's game closes ----
Start-Run 'run 1'; Start-Sleep 2
$server = @(Servers)[0].ProcessId; $id = Server-Id; $t = @(Said 'P2').Count
Exit-Game 'P1' 'p1-first'
[void](Wait-Log 'Slots: P1 left.*; the slot stays' 10 'P1 closed its game' $n); $took = ((When $hit) - $closedAt).TotalSeconds
Wait-Links ($p2Alone -f 'True') 'P2 is alone and leads' 8
Check 'P1''s exit leaves the server and P2 in the run' (@(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $server -and (Server-Id) -eq $id -and !(Since $n 'the link to P\d is lost')) ('noticed {0:F1} s after the window closed; same server; P1''s place is kept' -f $took)
Check 'P2 leads at once' ((Since $n $lead).Count -eq 1) "$((Since $n $lead)[0]); P2 read '$(Said-After 'P2' $t 'The host left the co-op world\. You lead for now' 'P1 is gone and P2 leads')'"
Save-Picture (Window 'P2') 'p1-gone-P2'
$s = Wait-Status $main 'You are away' 15 'that P1''s game is away'; Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-p1-away'
Check 'the launcher tells P1 that hosting goes on' ($s -match 'P2: .*You are away: open Little Noah') ($s -replace "`r?`n", ' | ')
Check 'P2 moves on in the run' (Step-Alone 'P2') "moved $($way.ToString('F2')) to $own, on the server too"

# P2 is the one left in the lobby, so Steam makes it the owner. The lobby still only leads to the server.
$st = Ask 'P2' 'route status'
Check 'the lobby''s next owner is no host' ((Field $st 'hosting') -eq 'False' -and (Field $st 'playingOnline') -eq 'False' -and (Field $st 'target') -eq $id -and (Field $st 'slot') -eq '2') "P2's game: members $(Field $st 'members'), hosting False, still P2 on the same server"
$n = @(ServerLog).Count
[void](Ask 'P2' 'route break old'); Start-Sleep 12; $s2 = Ask 'P2' 'route status'
Check 'a changed lobby moves neither P2 nor the server' ((Field $s2 'world') -eq 'Admitted' -and (Field $s2 'target') -eq $id -and (Links) -match ($p2Alone -f 'True') -and !(Since $n 'Slots: |the link to')) "the lobby says $(Field $s2 'says'); P2 stays on its link and does not write to the lobby"
$n = @(ServerLog).Count; $k = Runs
[void](Ask 'P2' 'route start'); [void](Wait-Log "Start command from P2's game: NotHost" 20 'P2''s command' $n)
Check 'leading in the run gives P2 no right to start one' ((Runs) -eq $k) 'refused: NotHost'
Check 'nobody takes P1''s place in the run' ((Extra 'B' 'InRun') -and (Slots) -match 'slot1=P1 in1=False .*slot2=A in2=True') 'an invited friend asked'

# An encounter and a change of rooms with P2 alone.
$followers = @('P2')
$room = Enc-Rooms | Where-Object { $_ -match 'mh=True mhs=False' } | Select-Object -First 1
if ($room) { Jump-And-Follow (Field $room 'key') } else { MapJump-And-Follow (Field (@(Enc-MhMaps | Where-Object { $_ -match '_mns_' })[0]) 'id') }
Check 'P2 changes rooms with the server''s world' ((Field (Moves 'P2') 'place') -eq (Field (Moves 'server') 'place')) (Field (Moves 'server') 'place')
Verify-Switch -Who 'P2' -SlotNum 2 -Kind 1 -Distant $false -ElemPick '' -FullAudit $false

# The run ends while P1 is away.
$t = @(Said 'P2').Count
End-As 'dead'; Return-Home 'P2'
Wait-Links ($p2Alone -f 'False') 'P2 is in town and leads' 30
$sl = Slots
Check 'after the run P2 is back in town, still in the world' ($sl -match 'slot1=nobody .*slot2=A in2=True character2=(?!none)' -and !(Since $e 'P2 (left|is (away|gone|connected)|has been silent|may no longer|came in)')) "P2 never left; P1's place is free for P1 to come back to: $((Since $e 'P1''s slot')[0])"
$m = Said-After 'P2' $t 'The host is away\. Press F6 when ready' 'the host is away'
Check 'P2 moves in town' (Step-Alone 'P2') "P2 read '$m'; moved $($way.ToString('F2'))"
Check 'P1''s place in town goes to nobody else' ((Extra 'B' 'Full') -and (Slots) -match 'slot1=nobody .*slot2=A in2=True') 'an invited friend asked: Full'
[void](Ask 'P2' 'panel join' '^panel: '); Start-Sleep 1; Save-Picture (Window 'P2') 'p2-panel-host-away'
[void](Ask 'P2' 'panel close' '^panel: ')
$t = @(Said 'P2').Count
[void](Ask 'P2' 'route ready on')
Wait-Links ($p2Alone -f 'False') 'P2 goes on waiting'
[void](Wait-Status $main 'P2: ready\. You are away' 20 'that P2 is ready')
Check 'P2 gets ready and waits' $true "P2 read '$(Said-After 'P2' $t 'You are ready\. Only the host can start the run, and the host is away' 'it is ready')'"
$n = @(ServerLog).Count; $k = Runs; $t = @(Said 'P2').Count
[void](Ask 'P2' 'route start'); [void](Wait-Log "Start command from P2's game: NotHost" 20 'P2''s command in town' $n)
[void](Ask 'P2' 'tryentry' '^tryentry: '); $m = Said-After 'P2' $t 'Only the host can start a run\. The host is away' 'only P1 starts a run'
$from = Get-Date; while (((Get-Date) - $from).TotalSeconds -lt 40 -and (Runs) -eq $k) { Start-Sleep 1 }
Check 'no run starts without P1' ((Runs) -eq $k -and (Links) -match ($p2Alone -f 'False')) "P2's command, P2's own departure and 40 s of waiting; P2 read '$m'"

# P1 comes back.
$n = @(ServerLog).Count; $t = @(Said 'P2').Count; $r = @(Route 'P2').Count
Open-P1 'p1-back'
Wait-World 'P1' 'Admitted' 'P1 is in again' 60; Wait-Slots $bothIn 'both players' 40
Check 'P1 comes back as P1 and leads' ((Links) -match 'part1=True .*part2=True .*leader=1 connected=2' -and (Field (Ask 'P1' 'route status') 'slot') -eq '1') "$((Since $n $lead)[0]); P2 read '$(Said-After 'P2' $t 'The host is back and leads again' 'P1 is back')'"
$new = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'a new lobby'), 'lobby (\d+)').Groups[1].Value
[void](Wait-Route 'P2' "entered lobby $new" 40 'follows to it' $r)
$st = Ask 'P1' 'route status'
Check 'P1''s new lobby leads to the same server and P2 is in it' ((Field $st 'says') -eq $id -and $new -ne $lobbyId) "P1 read '$(@(Said 'P1' | Where-Object { $_ -match 'as P2' })[-1] -replace '^.*\[online\] ', '')'"
Check 'P1 knows that P2 is ready' ((Field $st 'ready') -eq 'True' -and (Wait-Status $main 'P2: ready(?!\. You)' 15 'P2 ready, P1 here')) 'kept while P1 was away'
Return-Home; Start-Sleep 3

# ---- Run 2: P1 closes and is back before the run ends ----
$k = Runs; $n = @(ServerLog).Count
[void](Ask 'P1' 'route start'); [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint of run 2' $n)
$followers = @('P1', 'P2'); Wait-Clients-Follow
Check 'P1 starts the next run and both are in it' ((Runs) -eq $k + 1 -and (Since $n 'this run belongs to P1 and P2').Count -eq 1 -and (Links) -match 'part1=True .*part2=True .*leader=1') (Since $n 'Start command from')[0]
Exit-Game 'P1' 'p1-second'; Wait-Links ($p2Alone -f 'True') 'P2 leads' 10
Open-P1 'p1-third'
Wait-World 'P1' 'Reserved' 'P1 is recognized' 60
Wait-Links 'part1=False waiting1=True .*part2=True .*leader=2 connected=2' 'P1 waits, P2 leads on'
Check 'P1 back during the run waits and P2 leads on' ((Step-Alone 'P2') -and (Field (Ask 'P1' 'route status') 'play') -match '^town' -and (Since $n $lead).Count -eq 1) "P1 is in its own town and read '$(@(Said 'P1')[-1] -replace '^.*\[online\] ', '')'"
Launcher-Says 'the launcher tells a waiting P1 to wait, not to open the game' 'You are waiting: you come in when the world is back in town' 'launcher-p1-waits'
End-As 'giveup'
Wait-Links 'part1=True .*part2=True .*leader=1 connected=2' 'both take part in town' 60
Return-Home
Check 'when the run is over P1 comes in and leads again' ((Since $n $lead).Count -eq 2 -and (Runs) -eq $k + 1) ((Since $n $lead) -join '; ')

# ---- Run 3: the other way round, P2's game closes ----
[void](Ask 'P2' 'route again'); Start-Sleep 2; Wait-World 'P2' 'Admitted' 'P2 is in' 60; Wait-Slots $bothIn 'both players'   # its ticket is the newest of the shared account again
Start-Run 'run 3'; Start-Sleep 2
$t = @(Said 'P1').Count; $k = Runs
Exit-Game 'P2' 'p2-first'
[void](Wait-Log 'Slots: P2 left.*; the slot stays' 10 'P2 closed its game' $n)
Wait-Links ($p1Alone -f 'True') 'P1 is alone and leads' 8
Launcher-Says 'the launcher says that P2 is not here, and nothing about P1' 'P2: not here(?!\. You)'
Check 'P2''s exit leaves P1 leading' (!(Since $n $lead) -and !(Since $n 'the link to P\d is lost') -and @(Servers)[0].ProcessId -eq $server) "P1 read '$(Said-After 'P1' $t 'Your friend left the co-op world' 'P2 is gone')'"
Check 'P1 moves on in the run' (Step-Alone 'P1') "moved $($way.ToString('F2')), on the server too"
$followers = @('P1')
$room = Enc-Rooms | Where-Object { $_ -match 'content=None .*clear=False' } | Select-Object -First 1
if ($room) { Jump-And-Follow (Field $room 'key') }
Check 'P1 changes rooms with the server''s world' ($room -and (Field (Moves 'P1') 'place') -eq (Field (Moves 'server') 'place')) (Field (Moves 'server') 'place')
End-As 'giveup'; Return-Home 'P1'
Wait-Links ($p1Alone -f 'False') 'P1 is in town' 30
Check 'after the run P1 is in town and P2''s place is free' ((Slots) -match 'slot1=P1 in1=True .*slot2=nobody') (Since $e 'P2''s slot')[0]
$n = @(ServerLog).Count
[void](Wait-Status $main 'Ready: waiting in town' 60 'ready for run 4')
[void](Ask 'P1' 'route start'); [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint of run 4' $n)
Check 'P1 starts the next run alone' ((Runs) -eq $k + 1 -and (Since $n 'this run belongs to P1 alone').Count -eq 1) (Since $n 'this run belongs')[0]
Check 'one server ran all the time' (@(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $server -and (Server-Id) -eq $id -and !(Since 0 'S11: the last player left')) 'the session was never empty'
# S11: only now, with P1 gone too, is nobody left.
Exit-Game 'P1' 'p1-last'
[void](Wait-Log 'S11: the last player left; the session is empty' 15 'the last player left' $n)
Wait-Links 'part1=False .*part2=False .*connected=0 empty=True' 'nobody is left'
Check 'the empty-session timer starts only when both players are gone' (@(Since 0 'S11: the last player left').Count -eq 1) (Since $n 'S11: the last player left')[0]
Stop-Hosting 'exit'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, $playerB, '7656119\d{10}').Count)) 'server and game logs name slots only'
