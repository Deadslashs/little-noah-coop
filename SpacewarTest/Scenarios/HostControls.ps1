# The Controls part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 18 (S15, S24, S44): what only P1 may decide, and what P2 may do while P1 takes no part.
#   stop      Stop Hosting names the connected friend and asks; No changes nothing
#   save      the room save really fails (its file is held against writing). With P1 there P2 can only read about it; with P1 away P2
#             has it tried again, in vain and then with success. In the next room it fails again: P2 leaves and P1 decides.
#             Give Up and End at checkpoint name the friend too, and No changes nothing
#             Play stands still for everyone from the failure until the save is there (S07), also while it is tried again
#   rollback  both room checkpoints are damaged and the server restarts. P2 is told, waits, leaves and comes back; nothing but P1's
#             approval in the launcher changes a file, also after a declined question and another restart
#   end       P1 ends hosting while the server waits; P2 is told and the files stay
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PauseTools.ps1"
. "$PSScriptRoot\EncounterTools.ps1"
$slotFile = Join-Path $current 'SaveData00.sav'
$copies = Join-Path $current 'NoahServer-checkpoints'
$request = Join-Path $current 'NoahServer-rollback.txt'
$friend = 'Your friend is connected as P2'
function Name-Of([string]$file) { if (Test-Path -LiteralPath $file) { (Get-FileHash -LiteralPath $file).Hash.Substring(0, 12) } else { 'none' } }
# The slot's save, every checkpoint and everything kept aside.
function Recovery { (@(Get-Item -LiteralPath $slotFile, (Join-Path $current 'NoahServer-room.txt') -ErrorAction Ignore) + @(Get-ChildItem -LiteralPath $copies -File -Recurse -ErrorAction Ignore | Sort-Object FullName) | ForEach-Object { "$($_.Name)=$(Name-Of $_.FullName)" }) -join ' ' }
# S07: only the clocks of the screen go on, on the server and in the games of those who take part.
$saveStill = $still -replace 'ready=True', 'ready=False'
function Save-Holds([string[]]$who) { foreach ($w in $who) { Wait-Link $w 'waits=save .*state=Menu .*dt=0\.0000 .*menus=\S*SystemMenu' 'this game stands still for the failed save' 10 } }
# Into the next room, where the save fails: the pause may stand before P2 has seen a first-time message of the game, or after it.
function P2-Follows([string]$key) {
    [void](Driver "encounter jump $key" 'encounter: jump ')
    [void](Wait-ServerCondition -Context $ctx -Description 'P2 is in the next room and stands still there' -Seconds 90 -Condition {
        $there = Field (Moves 'server') 'place'; $m = Moves 'P2'; $l = Link 'P2'
        if ((Field ([string](Enc-Scan 'server').Header) 'key') -eq $key -and (Field $m 'place') -eq $there -and $l -match 'waits=save .*menus=\S*SystemMenu') { return $true }
        if ($l -notmatch 'SystemMenu') {
            if ((Field $m 'state') -eq 'Event') { Send-Driver 'P2' 'seq 0 0 2400 Y; 0 0 200'; Start-Sleep 2 }
            elseif ((Field $m 'state') -in 'Get', 'Menu') { Send-Driver 'P2' 'seq 0 0 200 A; 0 0 400; 0 0 200 B; 0 0 200'; Start-Sleep 1 }
        }
        return $null })
}
function P1-Leaves { [void](Ask 'P1' 'route hold on'); Wait-Links 'part1=False .*leader=2' 'P1 takes no part, P2 leads' 10 }
# The watchdog restarts three times in a row at most, unless the server was well in between (10 s in this part).
function Kill-Server([string]$tag) {
    Keep-ServerLog $tag; $script:old = @(Servers)[0].ProcessId; Stop-Process -Id $old -Force; Step "the server (pid $old) was ended as in a crash"
    [void](Wait-ServerCondition -Context $ctx -Description 'the old server to be gone' -Seconds 20 -Condition { if (!@(Servers | Where-Object ProcessId -eq $old).Count) { return $true }; return $null })
}
function Damage {
    foreach ($e in 'sav', 'txt') { if (!(Test-Path -LiteralPath "$copies\B.$e")) { Copy-Item -LiteralPath "$copies\A.$e" -Destination "$copies\B.$e" } }
    foreach ($c in 'A', 'B') { $b = [IO.File]::ReadAllBytes("$copies\$c.sav"); for ($i = 2000; $i -lt 2400; $i++) { $b[$i] = [byte](($b[$i] + 1) % 256) }; [IO.File]::WriteAllBytes("$copies\$c.sav", $b) }
    Step 'both room checkpoints were damaged on disk'
}
function Wait-Request([string]$not) {
    [void](Wait-ServerCondition -Context $ctx -Description 'the server asks for the approval of the stage backup' -Seconds 240 -Condition {
        if (Test-Path -LiteralPath $request) { $script:token = @(Get-Content -LiteralPath $request)[0]; if ($token -ne $not -and (Status $main) -match 'blocked - Waiting for P1.s approval') { return $true } }; return $null })
    Step "status: $((Status $main) -replace "`r?`n", ' | ')"
}
# Both games share one Steam account, so P2's leaving takes P1's game out of the lobby without its notice. Told so, it makes a new one once the server is ready.
function P2-Joins([int]$lobbies) {
    [void](Ask 'P1' 'route drop')
    $script:lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 120 'a new lobby' $lobbies), 'lobby (\d+)').Groups[1].Value
    Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
}
$damagedP2 = 'The last room saves are damaged\. The host decides\. .*leaves\.'

Host-Both
# ---- Stop Hosting while P2 is there ----
$server = @(Servers)[0].ProcessId; $before = Recovery; $t = @(Said 'P2').Count
Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
Press (Find-Id (Wait-Window $launcher.Id 'Stop Hosting' 10) 'SaveQuit') 'Save & Quit'
Start-Sleep 1
$box = Get-Windows $launcher.Id | Where-Object { $_.Current.ClassName -eq '#32770' } | Select-Object -First 1
$asked = $null -ne $box
if ($asked) { Save-Picture ([IntPtr]$box.Current.NativeWindowHandle) 'stop-question'; $text = Answer-Box 'Stop Hosting' 'No' 10 }
Check 'Stop Hosting names the connected friend and asks' ($asked -and $text -match "$friend\. Stopping ends the session for your friend too") $(if ($asked) { $text -replace "`r?`n", ' ' } else { 'no question; the server was asked to stop at once' })
if (!$asked) { throw 'Hosting was stopped without a question.' }
Start-Sleep 6; $l = Links
Check 'No: hosting goes on for both' (@(Servers)[0].ProcessId -eq $server -and $l -match "part1=True .*part2=True .*$runs" -and (Recovery) -eq $before -and !(@(Said 'P2' | Select-Object -Skip $t) -match 'stopped hosting')) 'same server, both still in, every file as it was'

# ---- The room save fails ----
$hold = [IO.File]::Open($slotFile, 'Open', 'Read', 'Read'); $lock = $hold; Step 'the slot file is held: it can be read, not written'
$n = @(ServerLog).Count; $t1 = @(Said 'P1').Count; $t2 = @(Said 'P2').Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'Room checkpoint failed in stg_\S+ 4 times' 240 'the first room save to fail for good' $n)
$there = Field (Moves 'server') 'place'
foreach ($w in 'P1', 'P2') { [void](Wait-ServerCondition -Context $ctx -Description "$w is in the run's room" -Seconds 120 -Condition { $m = Moves $w; if ((Field $m 'place') -eq $there) { return $true }; return $null }) }
$kept = Recovery; $server = @(Servers)[0].ProcessId
$a = Tell 'P1' $t1 'The server could not save'; $b = Tell 'P2' $t2 'The server could not save'
Check 'a failed save: P1 is sent to the launcher, P2 reads that P1 decides' ($a -match 'Choose in the launcher: Retry, or End' -and $b -match 'The host decides') "P1: $a P2: $b"
Save-Picture (Window 'P1') 'save-P1'; Save-Picture (Window 'P2') 'save-P2-with-host'; Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'save-launcher'
Wait-Links $saveStill 'the world stands still' 10; Save-Holds 'P1', 'P2'
$moved = (Pushed 'P1'), (Pushed 'P2'); Start-Sleep 3; $l = Links
Check 'S07: a failed save pauses the game for both' ($l -match $saveStill -and !($moved -gt 0)) "the server's clocks stand; with the stick pushed P1 moved $($moved[0]), P2 $($moved[1])"
$fault = 1; $n = @(ServerLog).Count; [void](Link 'P2' "link retry $fault"); [void](Wait-Log 'Failed save: a request of P2 to try again does nothing: P1 takes part and decides' 10 'P2''s request' $n)
Check 'with P1 there P2 cannot decide' ((Status $main) -match 'saving failed') 'its request past the game''s own rules is refused'

$t2 = @(Said 'P2').Count; P1-Leaves
$b = Tell 'P2' $t2 'The server could not save\. .*tries again.* leaves'; Start-Sleep 1; Save-Picture (Window 'P2') 'save-P2-alone'
Check 'P1 away: P2 is offered to try again or leave' ((Link 'P2') -match 'waits=save ') $b
$n = @(ServerLog).Count; $t2 = @(Said 'P2').Count; [void](Link 'P2' 'link key f2')
[void](Wait-Log 'P2 asked to retry the room checkpoint' 10 'P2''s F2 key' $n); $seen = @()
[void](Wait-ServerCondition -Context $ctx -Description 'the retry to fail as well' -Seconds 60 -Condition { $script:seen += Link 'P2'; if ((Since $n 'Room checkpoint failed in stg_\S+ 4 times').Count) { return $true }; return $null })
$during = @($seen -match 'waits=saving '); $loose = @($during -notmatch 'state=Menu .*dt=0\.0000')
Wait-Links $saveStill 'the world stands still again' 10; Save-Holds 'P2'
Check 'P2''s game stays paused while the save is tried again' ($during.Count -ge 3 -and !$loose.Count -and (Since $n 'Failed save: play is free again for another try').Count -eq 1) "$($during.Count) looks during the retry, $($loose.Count) not paused; then the world stood still again"
$s1 = Tell 'P2' $t2 'trying to save again'; $s2 = Tell 'P2' ($t2 + 1) 'could not save'
Check 'P2 has it tried again; still impossible, it says so' ((Status $main) -match 'saving failed' -and (Recovery) -eq $kept -and @(Servers)[0].ProcessId -eq $server) "P2 read '$s1' then '$s2'; nothing was lost"
$n = @(ServerLog).Count; [void](Link 'P2' "link retry $fault"); [void](Wait-Log 'Failed save: a request of P2 to try again does nothing: it is late' 10 'an old request' $n)
Check 'a request for the failure before does nothing' (!(Since $n 'asked to retry')) (Since $n 'Failed save:')[0]
$hold.Dispose(); $lock = $null; Step 'the slot file is free again'
$n = @(ServerLog).Count; $t2 = @(Said 'P2').Count; [void](Link 'P2' 'link key f2')
[void](Wait-Log 'Room checkpoint: stg_\S+ saved to slot 1: True' 30 'the save P2 asked for' $n); $b = Tell 'P2' $t2 'The server has saved again'; Save-Picture (Window 'P2') 'saved-P2'
[void](Wait-Status $main 'server: ready' 30 'ready again')
Wait-Links $runs 'the world goes on' 10; Free 'P2'; Check 'once it is saved, play goes on' ((Link 'P2') -match 'waits=nothing .*state=Main free=True') 'the world and P2''s game run again'
Check 'P2 has it tried again and it saves, without P1' ((Since $n 'P2 asked to retry').Count -eq 1 -and !(Since $n 'P1 asked') -and (Recovery) -ne $kept -and (Links) -match 'part1=False .*part2=True') "P2 read '$b'; $((Since $n 'Room checkpoint:')[0] -replace ';.*$')"

# ---- Give Up names the friend; No keeps the run ----
$kept = Recovery; Press (Wait-Id $main 'StopHosting') 'Stop Hosting'; Press (Find-Id (Wait-Window $launcher.Id 'Stop Hosting' 10) 'GiveUp') 'Give Up'
$text = Answer-Box 'Confirm Give Up' 'No' 20; Start-Sleep 5
Check 'Give Up names the friend; No keeps the run' ($text -match "(?s)$friend.*Give Up the run in" -and (Status $main) -match 'server: ready' -and (Links) -match 'part2=True' -and (Recovery) -eq $kept) ($text -replace "`r?`n", ' ')

# ---- The next room's save fails too ----
$room = Enc-Rooms | Where-Object { $_ -match 'mh=True mhs=False' } | Select-Object -First 1
if (!$room) { $room = Enc-Rooms | Where-Object { $_ -match 'content=None .*clear=False' } | Select-Object -First 1 }
$hold = [IO.File]::Open($slotFile, 'Open', 'Read', 'Read'); $lock = $hold; Step 'the slot file is held again'
$n = @(ServerLog).Count; $t2 = @(Said 'P2').Count; P2-Follows (Field $room 'key')
[void](Wait-Log 'Room checkpoint failed in stg_\S+ 4 times' 60 'the next room save to fail for good' $n); [void](Tell 'P2' $t2 'The server could not save\. .*tries again')
Wait-Links $saveStill 'the world stands still in the next room' 10; Save-Holds 'P2'
Press (Wait-Id $main 'EndAtCheckpoint') 'End at checkpoint'; $text = Answer-Box 'End at checkpoint' 'No' 10; Start-Sleep 3
Check 'End at checkpoint names the friend; No goes on waiting' ($text -match $friend -and (Status $main) -match 'saving failed' -and (Recovery) -eq $kept -and @(Servers)[0].ProcessId -eq $server) ($text -replace "`r?`n", ' ')
# P2's link fails and comes back: the empty session's freeze becomes the failed save's pause again.
$n = @(ServerLog).Count; Send-Driver 'P2' 'link cut 7'; Wait-Links 'empty=True frozen=True' 'P2''s link is lost' 15
# In a run it waits for its place from then on (step 12), but it may still have the save tried again.
Wait-Links 'waiting2=True .*empty=False' 'P2 is back and waits' 30; Start-Sleep 4; $l = Links
Check 'a lost link that comes back finds play still paused' ($l -match "empty=False frozen=False $saveStill" -and (Status $main) -match 'saving failed' -and !(Since $n 'S11: play resumes|play is free')) (Since $n 'S11: a player is back')[0]
$n = @(ServerLog).Count; [void](Link 'P2' 'link key f2'); [void](Wait-Log 'P2 asked to retry the room checkpoint' 10 'P2''s F2 key' $n)
[void](Wait-Log 'Room checkpoint failed in stg_\S+ 4 times' 60 'that try to fail as well' $n); Wait-Links $saveStill 'the world stands still again' 10
Check 'P2 may still have it tried again after that' ((Status $main) -match 'saving failed' -and (Recovery) -eq $kept) 'it failed again, nothing was lost, and play stands still again'
# P2 may leave: the server goes on waiting for P1, whatever P2 does.
$t2 = @(Said 'P2').Count; $r = @(Route 'P1').Count; [void](Link 'P2' 'link key f5'); Wait-Links 'part2=False waiting2=False' 'P2 left' 10; Start-Sleep 5
Check 'P2 leaves; the save goes on waiting for P1' ((Status $main) -match 'saving failed' -and (Recovery) -eq $kept -and @(Servers)[0].ProcessId -eq $server) "P2 read '$(Tell 'P2' $t2 'Left lobby')'"
Wait-Links 'empty=True frozen=True' 'nobody is left: the world stands still' 20
# P1 decides after all, in the launcher, while the world stands still.
$n = @(ServerLog).Count; $hold.Dispose(); $lock = $null; Step 'the slot file is free again'
Press (Wait-Id $main 'RetryServer') 'Retry'; [void](Wait-Log 'Room checkpoint: stg_\S+ saved to slot 1: True' 60 'the save' $n)
[void](Wait-Status $main 'server: ready' 60 'ready again')
Wait-Links 'empty=True frozen=True .*ready=True' 'the world stands still again' 20
Check 'P1''s Retry in the launcher saves, also in an empty session' ((Since $n 'P1 asked to retry').Count -eq 1) "$((Since $n 'Room checkpoint:')[0]); then frozen again"
P2-Joins $r
Wait-World 'P2' 'Reserved' 'P2''s place was kept' 90

# ---- The same, saved by P2: P2 waits for its place, which is enough ----
Server 'link failsave on'; Wait-Link 'P2' 'waits=save ' 'P2 knows' 15; $n = @(ServerLog).Count; $t2 = @(Said 'P2').Count
[void](Link 'P2' 'link key f2'); [void](Wait-Log 'P2 asked to retry the room checkpoint' 10 'P2''s F2 key' $n); Start-Sleep 3
Check 'P2 may ask while it waits to come in, too' ((Status $main) -match 'server: ready') "$((Since $n 'asked to retry')[0]); $((Link 'P2') -replace '^.*(waits=\S+).*$', '$1')"

# ---- Both room checkpoints fail: a restart needs P1's approval ----
Kill-Server 'save'; Damage; $damaged = Recovery; $t1 = @(Said 'P1').Count; $t2 = @(Said 'P2').Count
Wait-Request 'none'; $first = $token
$b = Tell-Long 'P2' $t2 $damagedP2 90; Start-Sleep 1; Save-Picture (Window 'P2') 'rollback-P2'; Save-Picture (Window 'P1') 'rollback-P1'; Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'rollback-launcher'
Check 'both room checkpoints fail: P2 is told why nothing goes on' ((Link 'P2') -match 'waits=rollback ') $b
Check 'P1 is told too, and the launcher offers the decision' ($null -ne (Find-Id $main 'ApproveRollback')) (Tell 'P1' $t1 'The last room saves are damaged\. Choose in the launcher')
$n = @(ServerLog).Count; foreach ($i in 0, 1, 2) { [void](Link 'P2' "link retry $i") }; [void](Link 'P2' 'link key f2'); [void](Link 'P2' 'link command'); Start-Sleep 5
Check 'nothing P2 sends decides it' ((Status $main) -match 'Waiting for P1.s approval' -and (Recovery) -eq $damaged -and !(Since $n 'approved|asked to retry|Restor')) (((Since $n 'does nothing')[0]) + '')
Press (Wait-Id $main 'ApproveRollback') 'Approve rollback'; $text = Answer-Box 'Approve rollback' 'No'; Start-Sleep 4
Check 'P1 looks and says No: it goes on waiting' ((Status $main) -match 'Waiting for P1.s approval' -and (Recovery) -eq $damaged) ($text -replace "`r?`n", ' | ')
Kill-Server 'rollback'; $t2 = @(Said 'P2').Count; Wait-Request $first
[void](Tell-Long 'P2' $t2 $damagedP2 90)
Check 'another restart asks anew and keeps every file' ($token -ne $first -and (Recovery) -eq $damaged) 'a new request; P2 was told again'
$n = @(ServerLog).Count; $t2 = @(Said 'P2').Count; Press (Wait-Id $main 'ApproveRollback') 'Approve rollback'; [void](Answer-Box 'Approve rollback' 'Yes')
[void](Wait-Log 'P1 approved restoring the stage backup' 30 'P1''s approval' $n); $b = Tell 'P2' $t2 'The host has decided'
[void](Wait-Status $main 'server: ready' 400 'ready after the rollback'); Wait-World 'P2' 'Reserved' 'P2''s place is still kept' 90
$aside = @(Get-ChildItem -LiteralPath $current -Recurse -File | Where-Object { $damaged -match "=$(Name-Of $_.FullName)(\s|$)" -and $_.Extension -eq '.sav' }).Count
Check 'only P1''s Yes goes back; the damaged files are kept' ($aside -ge 2) "P2 read '$b'; damaged saves still there: $aside"

# ---- P2 leaves while the server waits for P1 ----
Start-Sleep 14; Kill-Server 'approved'; Damage; $damaged = Recovery; $t2 = @(Said 'P2').Count; Wait-Request $token
[void](Tell-Long 'P2' $t2 $damagedP2 90); $t2 = @(Said 'P2').Count; $r = @(Route 'P1').Count; [void](Link 'P2' 'link key f5'); $b = Tell 'P2' $t2 'Left lobby'; Start-Sleep 5
Check 'P2 may leave; that approves nothing either' ((Status $main) -match 'Waiting for P1.s approval' -and (Recovery) -eq $damaged) "P2 read '$b'; every file as it was"
Press (Wait-Id $main 'ApproveRollback') 'Approve rollback'; [void](Answer-Box 'Approve rollback' 'Yes'); [void](Wait-Status $main 'server: ready' 400 'ready after the second rollback')
P2-Joins $r; Wait-World 'P2' 'Reserved' 'P2 finds its place again' 90

# ---- P1 ends hosting while the server waits ----
Start-Sleep 14; Kill-Server 'approved2'; Damage; $damaged = Recovery; $t2 = @(Said 'P2').Count; Wait-Request $token
[void](Tell-Long 'P2' $t2 $damagedP2 90); $t2 = @(Said 'P2').Count
Press (Wait-Id $main 'StopHosting') 'Stop Hosting'; $text = Answer-Box 'Stop Hosting' 'Yes'; $b = Tell 'P2' $t2 'The host has stopped hosting'
Wait-Ended 'the server to stop' 60
Check 'P1 ends hosting there: P2 is told and every file stays' ((Recovery) -eq $damaged) "P2 read '$b'"
Keep-ServerLog 'controls'; Back-ToLobby
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
