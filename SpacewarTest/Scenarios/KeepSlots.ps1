# The Reserve part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 08 (S16, S33, S34, D8): a run belongs to the two accounts that began it. P2 leaves by closing its game, P1 takes
# the invitation back, the server crashes: P2 is still recognized and nobody else gets the slot. In town P1 may change guests.
# P2 stands in as player A, later as B (one Steam account); identity only, live entry is v0.5.5-b.
. "$PSScriptRoot\TwoGames.ps1"
$record = Join-Path $current 'NoahServer-slots.txt'
# The runs on record, by whose they are, newest first. No Steam ID leaves this function.
function Recorded {
    if (!(Test-Path -LiteralPath $record)) { return 'none' }
    $l = @(@(Get-Content -LiteralPath $record) | Where-Object { $_ -match '^\d+ \d+ \d+ \d+ \d+$' } | ForEach-Object { $p = $_ -split ' '; $g = switch ($p[4]) { $playerA { 'A' } $playerB { 'B' } '0' { 'alone' } default { 'other' } }; "P1+$g" })
    return $l -join ','
}
function Start-Run([string]$what) {
    [void](Wait-Status $main 'Ready: waiting in town' 90 "ready for $what")
    $n = @(ServerLog).Count
    Press (Wait-Id $main 'StartRun') 'Start run'
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 "the first room checkpoint of $what" $n)
}
function New-Log { @(ServerLog | Select-Object -Skip $script:newServer) }   # since the last crash
# The driver's friends list is gone with the server it ran in: after a crash only the server's own record knows the players.
function Crash-Server([string]$tag) {
    Keep-ServerLog $tag
    $dead = @(Servers)[0].ProcessId; $script:newServer = @(ServerLog).Count   # the log goes on across restarts
    Stop-Process -Id $dead -Force
    Step "server pid $dead killed, as in a crash ($tag)"
    [void](Wait-ServerCondition -Context $ctx -Description 'the watchdog''s new server' -Seconds 60 -Condition { $s = @(Servers); if ($s.Count -eq 1 -and $s[0].ProcessId -ne $dead) { return $true }; return $null })
    [void](Wait-ServerCondition -Context $ctx -Description 'the restarted server is ready' -Seconds 300 -Condition { $r = @(New-Log | Where-Object { $_ -match 'Status ready: ' }); if ($r.Count) { Step $r[-1]; return $true }; return $null })
}
function Wait-Access([string]$who, [string]$code, [string]$why, [int]$seconds = 40) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $code ($why)" -Seconds $seconds -Condition { $script:st = Ask $who 'route status'; if ((Field $st 'access') -eq $code) { return $true }; return $null })
}
function End-Run([string]$what, [switch]$KeepResults) {
    $script:endLog = @(ServerLog).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    [void](Wait-Log 'Status ready: Ready: waiting in town' 150 "back in town after $what" $script:endLog)
    if (!$KeepResults) { Return-Home }
}

# RunOnly: just the two parts from the review of step 08, with A as the guest.
$g = if ($RunOnly) { 'A' } else { 'B' }
# ---- A run of P1 and A ----
Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); [void](Driver 'access friend B yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'A comes in' 60
Wait-Slots $bothIn 'P1 and A'
if (!$RunOnly) {
Check 'nothing is reserved before a run' ((Recorded) -eq 'none') 'the record begins with the start command'
Start-Run 'the first run'
Check 'the run is recorded as P1''s and A''s' ((Recorded) -eq 'P1+A') (Recorded)

# ---- P1 changes its mind about guests during the run (S16, S34) ----
Send-Invitation "-$playerA"; Send-Invitation $playerB
Start-Sleep 8
$st = Ask 'P2' 'route status'
Check 'taking an invitation back does not put a player out of the run' ((Field $st 'world') -eq 'Admitted' -and (Field $st 'slot') -eq '2' -and (Slots) -match 'slot2=A in2=True') 'A is still in its slot after 8 s'
Check 'another invited friend is no substitute' ((Extra 'B' 'InRun') -and (Slots) -match 'slot2=A in2=True') $extra

# ---- A leaves by closing its game, and comes back without an invitation ----
$n = @(ServerLog).Count
[void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { throw 'P2''s game did not close' }
Step 'P2 closed its game'
foreach ($x in $guestLogs.Keys) { if (Test-Path -LiteralPath $guestLogs[$x]) { Copy-Item -LiteralPath $guestLogs[$x] -Destination (Join-Path $ctx.EvidenceDir "p2-first-$x"); Remove-Item -LiteralPath $guestLogs[$x] -Force } }
[void](Wait-Log 'Slots: P2 .*the slot stays with that account during the run' 40 'the server notices' $n)
Check 'P2''s slot stays reserved after a voluntary exit' ((Slots) -match 'slot1=P1 in1=True .*slot2=A in2=False') ($hit -replace '^\S+ ', '')
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Reserved' 'A is recognized' 60
Check 'the guest is recognized without a repeat invitation' ((Slots) -match 'slot2=A in2=False') 'its invitation was taken back; it waits for town (live entry is v0.5.5-b)'
[void](Wait-ServerCondition -Context $ctx -Description 'P2 is told' -Seconds 15 -Condition { if ((Said 'P2') -match 'Your place is kept') { return $true }; return $null })
$play = ''; $until = (Get-Date).AddSeconds(40)
while ($play -notlike '*,Main,free' -and (Get-Date) -lt $until) { Start-Sleep 1; $play = Field (Ask 'P2' 'route status') 'play' }
Check 'a reopened game is in its own town, not alone in the run' ($play -eq 'town,Main,free') "$play; the run was never written to its save"
Save-Picture (Get-Process -Id $p2.Id).MainWindowHandle 'p2-place-kept'

# ---- The server crashes during the run ----
Crash-Server 'crash-in-run'
Check 'the restarted server is back in the run of P1 and A' ([bool](@(New-Log) -match 'belongs to P1 and P2; their slots are reserved') -and (Slots) -match 'slot1=P1 in1=False .*slot2=A in2=False .*where=ma_') (Recorded)
Wait-World 'P2' 'Reserved' 'A is recognized by the new server' 120
Wait-World 'P1' 'Reserved' 'P1 is recognized by the new server' 60
Check 'the guest is recognized after a restart' ((Slots) -match 'slot2=A in2=False') 'no invitation, and the new server''s test friends list is empty'
[void](Driver 'access friend A yes' 'access: stand-in'); [void](Driver 'access friend B yes' 'access: stand-in')
Check 'no substitute after a restart either' ((Extra 'B' 'InRun') -and (Slots) -match 'slot2=A in2=False') $extra

# ---- Town: P1's invitations decide again ----
End-Run 'the first run'
Wait-Access 'P2' 'NotInvited' 'A is a guest like any other again'
Wait-World 'P1' 'Admitted' 'P1 is in again' 60
Check 'in town the reservation ends' ((Slots) -match 'slot1=P1 in1=True .*slot2=nobody') 'A''s invitation was taken back during the run and counts now'
[void](Ask 'P2' 'route say sandbox=B'); [void](Ask 'P2' 'route again')
Wait-World 'P2' 'Admitted' 'B comes in' 60
Wait-Slots 'slot1=P1 in1=True .*slot2=B in2=True' 'P1 and B'
Send-Invitation $playerA
Check 'P1 changes guests between runs' ((Extra 'A' 'Full') -and (Slots) -match 'slot2=B in2=True') 'B has the slot; A, invited again, finds it taken'

# ---- The next run is B's ----
Start-Run 'the second run'
Check 'the next run is recorded as P1''s and B''s' ((Recorded) -match '^P1\+B') (Recorded)
Check 'the former guest is no substitute now' ((Extra 'A' 'InRun') -and (Slots) -match 'slot2=B in2=True') $extra
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=B in2=False' 'B left'
[void](Ask 'P2' 'route hold off'); Wait-World 'P2' 'Reserved' 'B is recognized'
# Both want the slot at the moment the world is back in town.
[void](Ask 'P2' 'route extra A 90')
End-Run 'the second run'
Wait-World 'P2' 'Admitted' 'B is back in' 40
$new = @(ServerLog | Select-Object -Skip $endLog)
Check 'back in town the run''s own guest goes first' ((Slots) -match 'slot2=B in2=True' -and [bool]($new -match 'P2 is connected again') -and !($new -match 'P2''s slot is free|P2 came in')) 'A asked every second as well'

}
# ---- A guest who has not come back in is not in the next run (review of step 08) ----
Start-Run 'a run P2 leaves'
$n = @(ServerLog).Count
[void](Ask 'P2' 'route hold on'); Wait-Slots "slot2=$g in2=False" 'P2 left during the run'
[void](Driver 'slots claim' 'slot-claim: ')   # as when P2's game asks for its place and is not in yet
End-Run 'the run P2 left' -KeepResults
Wait-Slots "slot2=$g in2=False" 'P2''s place waits for it, P2 does not come in' 15
Start-Run 'P1 alone'
$sl = Slots
Check 'a guest who is not back in does not belong to the next run' ((Recorded) -match '^P1\+alone' -and $sl -match 'slot1=P1 in1=True .*slot2=nobody') "$(Recorded); slot 2: $(Field $sl 'slot2')"
[void](Ask 'P2' 'route hold off'); [void](Wait-ServerCondition -Context $ctx -Description 'P2 asks again' -Seconds 40 -Condition { $script:st = Ask 'P2' 'route status'; if ((Field $st 'world') -in 'InRun', 'Reserved') { return $true }; return $null })
Check 'that guest has no place kept in it' ((Field $st 'world') -eq 'InRun') (Field $st 'world')
End-Run 'P1''s run alone' -KeepResults
Wait-World 'P2' 'Admitted' 'P2 comes in again in town' 60; Return-Home
Wait-Slots "slot2=$g in2=True" 'both in again'

# ---- No run without its record (review of step 08) ----
# A folder in the place of the file the record is written to first: every write fails until it is gone.
$block = "$record.tmp"; $kept = Recorded
New-Item -ItemType Directory $block | Out-Null
[void](Wait-Status $main 'Ready: waiting in town' 60 'ready for a run')
$n = @(ServerLog).Count; $said = @(Said 'P1').Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'could not be recorded' 20 'the write fails' $n)
[void](Wait-ServerCondition -Context $ctx -Description 'the start is given up, or the run is on' -Seconds 30 -Condition { if (@(ServerLog | Select-Object -Skip $n) -match 'The run did not start: |Starting dungeon') { return $true }; return $null })
Start-Sleep 3
$new = @(ServerLog | Select-Object -Skip $n)
Check 'no run starts while it cannot be recorded' (!($new -match 'Starting dungeon') -and [bool]($new -match 'The run did not start: who plays it could not be saved') -and (Recorded) -eq $kept) (@($new -match 'did not start|Starting dungeon')[0] -replace '^\S+ ', '')
[void](Wait-Status $main 'Ready: waiting in town' 20 'the server waits in town again')
[void](Wait-ServerCondition -Context $ctx -Description 'P1''s game and the launcher say so' -Seconds 15 -Condition { if (@(Said 'P1' | Select-Object -Skip $said) -match 'could not save who plays' -and (Find-Name $main 'The run did not start: who plays it could not be saved. Try again.')) { return $true }; return $null })
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-start-failed'; Save-Picture (Get-Process -Id @(Games)[0].ProcessId).MainWindowHandle 'p1-start-failed'
Check 'P1 is told in the game and in the launcher' ($true) (@(Said 'P1')[-1])
# The same again, but the disk recovers while the server is still trying.
$n = @(ServerLog).Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'could not be recorded' 20 'the write fails again' $n)
Start-Sleep 3
$early = [bool](@(ServerLog | Select-Object -Skip $n) -match 'Starting dungeon')
Remove-Item -LiteralPath $block
[void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
$new = @(ServerLog | Select-Object -Skip $n); $at = { param($p) for ($i = 0; $i -lt $new.Count; $i++) { if ($new[$i] -match $p) { return $i } }; -1 }
Check 'the run starts once its record is saved, and not before' (!$early -and (& $at 'belongs to P1 and P2; recorded') -ge 0 -and (& $at 'belongs to P1 and P2; recorded') -lt (& $at 'Starting dungeon') -and (Recorded) -match "^P1\+$g") (Recorded)
End-Run 'the late run'; Wait-World 'P2' 'Admitted' 'P2 is in' 40; Wait-Slots "slot2=$g in2=True" 'both in'
if (!$RunOnly) {

# ---- A crash in town: nobody is reserved there ----
Crash-Server 'crash-in-town'
[void](Driver 'access friend B yes' 'access: stand-in')
Wait-World 'P2' 'Admitted' 'B comes in as an invited guest' 120; Wait-World 'P1' 'Admitted' 'P1 comes in' 60
Check 'a world that comes back in town reserves nothing' (!(@(New-Log) -match 'their slots are reserved') -and [bool](@(New-Log) -match 'Slots: P2 came in') -and (Slots) -match 'slot2=B in2=True') 'the slots are given anew'

# ---- A crash after a run has ended but before town is saved: that run comes back, and with it its players ----
Start-Run 'the third run'
$n = @(ServerLog).Count
[void](Driver 'endrun giveup' 'endrun: ')
[void](Wait-Log 'Status ready: Ending the run' 60 'the run has ended' $n)
Step $hit
Check 'town is not saved yet' (!(@(ServerLog | Select-Object -Skip $n) -match 'Room checkpoint: town')) 'the last checkpoint is still in the run'
Crash-Server 'crash-before-town-is-saved'
Check 'a run that comes back is still its own players''' ([bool](@(New-Log) -match 'belongs to P1 and P2; their slots are reserved') -and ($sl = Slots) -match 'slot1=P1 in1=False .*slot2=B in2=False .*where=ma_') "it came back in $(Field $sl 'where')"
Wait-World 'P2' 'Reserved' 'B is recognized' 120

# ---- A record that cannot be read gives the slot to nobody ----
# The watchdog gives up after three restarts in a row that were not followed by steady running (S21; 20 s in this test).
[void](Wait-ServerCondition -Context $ctx -Description 'the watchdog counts from zero again' -Seconds 90 -Condition { if ((Fields (Join-Path $watch 'watchdog-status.txt'))['failed'] -eq '0') { return $true }; return $null })
[IO.File]::AppendAllText($record, 'x')
Crash-Server 'damaged-record'
[void](Driver 'access friend A yes' 'access: stand-in'); [void](Driver 'access friend B yes' 'access: stand-in')
Wait-World 'P1' 'InRun' 'nobody is recognized' 120
Check 'a damaged record is kept and gives nobody a slot' ((Extra 'A' 'InRun') -and (Slots) -match 'slot1=nobody .*slot2=nobody' -and @(Get-ChildItem -LiteralPath $current -Filter 'NoahServer-slots.damaged-*').Count -eq 1 -and [bool](@(New-Log) -match 'no record names the players')) $extra
End-Run 'the run without a record'
Wait-World 'P1' 'Admitted' 'P1 is in again' 60; Wait-World 'P2' 'Admitted' 'B is in again' 60
Check 'both players come in again in town' ((Slots) -match 'slot1=P1 in1=True .*slot2=B in2=True') 'nothing has to be repaired by hand'
}
Stop-Hosting 'reserve'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, $playerB, '7656119\d{10}').Count)) 'server and game logs name attachments and slots only'