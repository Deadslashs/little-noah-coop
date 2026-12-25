# The Cancel part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 17 (S12, S43): P1 leaves while a pause has been asked for and play has not been paused yet. The request ends, whoever
# asked, and P2 leads; votes that were under way do nothing when they arrive.
#   town      P1's link is lost, or P1 leaves, with P2's, with P1's and with both players' yes. A failed save and a menu the server
#             does not know stay what they are. P1 also leaves in the moment in which the game is opening the pause. A pause that stands already stays, and P2 can end it
#   run       P1's game closes; P2 leads, may pause alone and may not start a run
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PauseTools.ps1"
$cancelled = 'the request is cancelled, because P1 left'
$toldP2 = 'The host is away\. Pause request cancelled\. You lead for now'
function P1-Leaves { [void](Ask 'P1' 'route hold on'); Wait-Links 'part1=False .*part2=True .*leader=2' 'P1 left and P2 leads' 8 }
function P1-Returns { [void](Ask 'P1' 'route hold off'); Wait-World 'P1' 'Admitted' 'P1 comes in again' 60; Wait-Links 'part1=True .*part2=True .*leader=1' 'both take part, P1 leads' 15; Start-Sleep 2 }
# P2 walks while P1 is away: how far it came on the server.
function Walk-P2([int]$way) { $a = Spot (Field (Moves 'server') 'p2'); Send-Driver 'P2' "seq $way 0 700; 0 0 200"; Start-Sleep 3; [Math]::Round([Math]::Abs((Spot (Field (Moves 'server') 'p2')).X - $a.X), 2) }

Host-Both
Playing 'the world runs'

# ---- P2 asks, P1 agrees while its link is already gone: that yes arrives late ----
Mark; $t1 = @(Said 'P1').Count; $t2 = @(Said 'P2').Count
Vote 'P2'; Wait-Links "$runs .*shared=Asked yes=1" 'P2 asks' 6; $turn = Field $ls 'turn'; Start-Sleep 1
[void](Link 'P1' 'link cut 9'); Vote 'P1'; Wait-Links 'part1=False .*lost1=True .*leader=2' 'P1''s link is lost' 8; Start-Sleep 2; $l = Links
$ended = $l -match "$runs .*shared=Play yes=0" -and (Since $n $cancelled).Count -eq 1 -and !(Since $n 'stands still')
Check 'P1''s link is lost: P2''s request ends and P2 leads' $ended "$((Since $n 'Links: P2 leads')[0]); shared=$(Field $l 'shared')"
if (!$ended) { throw 'The request outlived P1.' }
$told = Tell 'P2' $t2 $toldP2; Start-Sleep 1; Save-Picture (Window 'P2') 'cancelled-P2'
Check 'P2 is told, and nothing else takes the line''s place' ((Said 'P2')[-1] -match $toldP2) $told
[void](Link 'P2' "link ballot $turn 1 1"); Start-Sleep 2
Check 'P2''s own late yes does not bring it back' ((Links) -match "$runs .*shared=Play yes=0" -and (Since $n 'a vote of P2 does not count: it is late').Count -eq 1) (Since $n 'does not count')[0]
Wait-Links 'part1=True .*part2=True .*leader=1' 'P1 is back in time and leads again' 15
Check 'P1 is told too' $true (Tell 'P1' $t1 'The pause request ended while your connection was lost')
$late = Link 'P1' 'link late'; [void](Link 'P1' "link ballot $turn 1 1"); Start-Sleep 4
Check 'nor does P1''s yes, which arrives after its return' ((Links) -match "$runs .*shared=Play yes=0" -and (Since $n 'a vote of P1 does not count: it is late').Count -ge 1 -and !(Since $n 'stands still|asked for by P1')) "$late; $((Since $n 'a vote of P1')[0])"
Vote 'P1'; Wait-Links "$runs .*shared=Asked yes=1" 'P1 asks anew' 6; Start-Sleep 3
Check 'a new request needs both again' ((Links) -match "$runs .*shared=Asked yes=1") 'P1 asked; nothing P2 said before counts'

# ---- P1 asked itself and leaves on purpose ----
$t2 = @(Said 'P2').Count; Mark; P1-Leaves; Start-Sleep 2
Check 'P1 leaves: its own request ends' ((Links) -match "$runs .*shared=Play yes=0" -and (Since $n $cancelled).Count -eq 1 -and !(Since $n 'stands still')) "$((Since $n $cancelled)[0]); P2 read '$(Tell 'P2' $t2 $toldP2)'"
Mark; Vote 'P2'; Paused 'P2 alone pauses' '0' 6; P1-Returns
Check 'P2 can ask anew and pauses alone' ((Links) -match "$still .*shared=Paused yes=0" -and (Since $n 'asked for by').Count -eq 0) (Since $n 'stands still')[0]

# ---- P1 leaves a pause that stands ----
Mark; P1-Leaves; Start-Sleep 3
Check 'a pause that stands is not cancelled' ((Links) -match "part1=False .*leader=2 .*$still .*shared=Paused yes=0" -and !(Since $n "$cancelled|play goes on") -and (Said 'P2')[-1] -match 'Paused\. Press') "P2 decides alone and reads '$((Said 'P2')[-1] -replace '^.*\[online\] ', '')'"
Vote 'P2'; Playing 'P2 goes on' 10; $took = Counted
Check 'P2 ends it alone' ($took -ge 2.95 -and $took -lt 3.4) "$($took.ToString('F2')) s after P2 was ready"
P1-Returns; Both-Free

# ---- P1 leaves while the game is opening the pause: agreed and asked for, but play does not stand still yet ----
# That moment lasts about a quarter of a second, so P1's game leaves by itself; a try that misses it is repeated.
function Leave-Opening([string[]]$voters) {
    foreach ($ms in 200, 150, 250, 200, 170) {
        Mark; [void](Link 'P1' "link leaves $ms"); foreach ($v in $voters) { Vote $v }
        Wait-Links 'part1=False' 'P1 left' 10; Start-Sleep 3
        $log = @(ServerLog | Select-Object -Skip $n); $script:left = @($log -match 'Slots: P1 left')[0]; $stood = @($log -match 'Shared pause: play stands still')[0]; $began = @($log -match 'Shared pause: pausing play')[0]
        if ($began -and (When $began) -le (When $left) -and !($stood -and (When $stood) -le (When $left))) { return $true }
        Step "P1 left outside the moment (after $ms ms)"
        if ($voters.Count -gt 1 -and (Links) -match 'shared=Paused') { Vote 'P2'; Playing 'P2 goes on' 10 }
        P1-Returns
    }
    throw 'P1 never left in the moment in which the pause opens.'
}
$t2 = @(Said 'P2').Count; [void](Leave-Opening 'P1', 'P2'); $l = Links; $over = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'Shared pause: over' })[0]
$ended = $l -match "leader=2 .*$runs .*shared=Play yes=0" -and (Since $n $cancelled).Count -eq 1 -and !(Since $n 'stands still') -and $over
Check 'P1 leaves while the pause opens: it ends as well' $ended "$((Since $n $cancelled)[0]); shared=$(Field $l 'shared')$(if ($over) { ", play free $(((When $over) - (When $left)).TotalSeconds.ToString('F2')) s after P1 left" })"
if (!$ended) { throw 'The pause opened without P1.' }
Free 'P2'; $went = Walk-P2 1
Check 'P2 plays on and is told' ($went -gt .6) "P2 walked $went; it read '$(Tell 'P2' $t2 $toldP2)'"
Mark; Vote 'P2'; Paused 'P2 alone pauses' '0' 6; Vote 'P2'; Playing 'P2 goes on' 10
Check 'P2 can pause and go on right after' ((Counted) -ge 2.95) (Since $n 'play goes on [\d.]+ s after')[0]
P1-Returns; Both-Free
# The same with P1 alone: nobody is left, so the world freezes as an empty session, and P1 finds it running.
[void](Ask 'P2' 'route hold on'); Wait-Links 'part1=True .*part2=False' 'P2 left' 8; Start-Sleep 1
[void](Leave-Opening 'P1'); $l = Links
Check 'P1 alone leaves while its pause opens: the empty session freezes' ($l -match "connected=0 empty=True frozen=True $still .*shared=Play yes=0") (Since $n 'S11: play is frozen')[0]
Mark; [void](Ask 'P1' 'route hold off'); Wait-World 'P1' 'Admitted' 'P1 comes back' 60; Playing 'the world runs again' 12; Free 'P1'
Check 'P1 comes back to a running world' (!(Since $n 'stands still')) (Since $n 'S11: play resumes')[0]
[void](Ask 'P2' 'route hold off'); Wait-World 'P2' 'Admitted' 'P2 comes in again' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 2; Both-Free

# ---- Both agreed, but a failed save, then an unknown menu, comes first ----
Mark; Server 'link failsave on'; Vote 'P1'; Vote 'P2'; Wait-Links 'state=Menu dt=0\.0000 .*shared=Agreed yes=2 .*hold=the_server_could_not_save' 'both agreed; the failed save comes first' 8
P1-Leaves; $l = Links; $s = Status $main
Check 'P1 leaves: a pause both had agreed to ends too' ($l -match 'shared=Play yes=0' -and (Since $n $cancelled).Count -eq 1) (Since $n $cancelled)[0]
Check 'the failed save still waits for the host' ($l -match 'ready=False .*hold=the_server_could_not_save' -and $s -match 'saving failed') (($s -split "`r?`n")[0])
Server 'link failsave off'; Start-Sleep 5
Check 'once it is resolved play simply goes on' ((Links) -match "$runs .*shared=Play yes=0" -and !(Since $n 'Shared pause: play stands still')) 'no pause began'
P1-Returns
Mark; Server 'link menu'; [void](Wait-Log 'Play is waiting in a menu the server does not know' 15 'the unknown menu' $n)
Vote 'P1'; Vote 'P2'; Wait-Links 'shared=Agreed yes=2 .*hold=a_menu_on_the_server' 'both agreed; the menu comes first' 8
P1-Leaves; Start-Sleep 3; $l = Links
Check 'an unknown menu is still left to the host' ($l -match 'state=Menu .*shared=Play yes=0 .*hold=a_menu_on_the_server' -and !(Since $n 'The unknown menu closed')) 'the request ended, and nothing was pressed'
Server 'link shut SystemMenu'; Playing 'the menu is closed' 15; Start-Sleep 3
Check 'after it no pause begins either' ((Links) -match "$runs .*shared=Play yes=0" -and !(Since $n 'Shared pause: play stands still')) (Since $n 'The unknown menu closed')[0]
P1-Returns; Both-Free

# ---- A run: P1's game closes ----
Start-Run 'the run'; Start-Sleep 2; $server = @(Servers)[0].ProcessId; $t2 = @(Said 'P2').Count
Mark; Vote 'P2'; Wait-Links "$runs .*shared=Asked yes=1" 'P2 asks' 6; $turn = Field $ls 'turn'
Exit-Game 'P1' 'p1'; Wait-Links 'part1=False .*part2=True .*leader=2' 'P2 leads' 8; $took = [DateTimeOffset]::UtcNow - $closedAt
[void](Link 'P2' "link ballot $turn 1 1"); Start-Sleep 3; $went = Walk-P2 -1
Check 'P1''s game closes: the request ends and P2 plays on' ((Links) -match "$runs .*shared=Play yes=0" -and (Since $n $cancelled).Count -eq 1 -and !(Since $n 'stands still') -and $went -gt .6) "P2 walked $went; it read '$(Tell 'P2' $t2 $toldP2)'"
$m = @(ServerLog).Count; [void](Ask 'P2' 'route start'); [void](Wait-Log "Start command from P2's game: NotHost" 20 'P2''s start command' $m)
Check 'leading gives P2 none of P1''s rights' (@(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $server) 'its start command is refused: NotHost'
Mark; Vote 'P2'; Paused 'P2 alone pauses the run' '0' 6; Vote 'P2'; Playing 'and goes on' 10; $took = Counted
Check 'P2 pauses and goes on alone in the run' ($took -ge 2.95 -and $took -lt 3.4) "$($took.ToString('F2')) s"
Stop-Hosting 'cancel'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
