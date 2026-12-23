# The Move part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 09 (D5, D7): each player moves their own Noah; the other game and the server show it there. Alone, together, over a
# slow and lossy link, in town and in the run's first room. Commands for the other player's character are refused.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'
Start-Sleep 6
$left = '-1 0 700; 0 0 400; 1 0 500'; $jump = '-1 0 500; 0 0 300; 1 0 350 A; 1 0 200'

if (!$RunOnly) {
# ---- In town, one at a time and together ----
Compare-Rest 'on arrival'
Play 'p1-alone' $left '' 5
Check 'P1 moves only its own Noah' ($track['P1-moved'] -gt 1.5 -and $track['P2-moved'] -lt .05 -and (On-Track 'P1')) (Text 'P1')
Compare-Rest 'after P1 moved'
Play 'p2-alone' '' $jump 5
Check 'P2 moves only its own Noah' ($track['P2-moved'] -gt 1 -and $track['P1-moved'] -lt .05 -and (On-Track 'P2')) (Text 'P2')
Compare-Rest 'after P2 moved and jumped'
Play 'both' '-1 0 600; 0 0 100; 1 0 350 A; 1 0 400' '1 0 250; -1 0 700 A; 0 0 200; 1 0 400' 5
Check 'both move at once, each on its own way' ($track['P1-moved'] -gt 1 -and $track['P2-moved'] -gt 1 -and (On-Track 'P1') -and (On-Track 'P2')) "$(Text 'P1'); $(Text 'P2')"
Compare-Rest 'after both moved'

# ---- Commands for a character that is not one's own ----
$before = Moves 'server'; $n = @(ServerLog).Count
[void](Ask 'P2' 'move forge' '^move: '); [void](Ask 'P2' 'move old' '^move: '); [void](Ask 'P1' 'move forge' '^move: ')
Start-Sleep 2
$after = Moves 'server'
$r1 = Field $after 'refused1'; $r2 = Field $after 'refused2'
$kinds = { param($r, $o) $r -match "for-P$o's-character:1" -and $r -match 'for-no-player' -and $r -match 'late:' -and $r -match 'from-another-room:1' -and $r -match 'no-real-position:1' }
Check 'commands for the other character are refused' ((& $kinds $r2 1) -and (& $kinds $r1 2) -and (Field $before 'p1') -eq (Field $after 'p1') -and (Field $before 'p2') -eq (Field $after 'p2')) "from P1 $r1, from P2 $r2; neither character moved"
Check 'the server log names each refusal' (@(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'Players: refused a movement command from P[12]: ' }).Count -ge 10) ((@(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match "for P[12]'s character" }) | ForEach-Object { $_ -replace '^\S+ ', '' }) -join '; ')
Compare-Rest 'after the forged commands'

# ---- A slow, uneven and lossy link ----
foreach ($link in @('100 40 2', 'slow'), @('250 150 10', 'bad')) {
    foreach ($w in 'P1', 'P2') { [void](Ask $w "move slow $($link[0])" '^move: ') }
    Start-Sleep 3
    Play $link[1] '-1 0 600; 0 0 300; 1 0 350 A; 1 0 400' '1 0 250; -1 0 700 A; 0 0 300; 1 0 400' 7 2500
    Check "over a link of $($link[0]) (ms late, ms uneven, percent lost)" ($track['P1-moved'] -gt 1 -and $track['P2-moved'] -gt 1 -and (On-Track 'P1' .6) -and (On-Track 'P2' .6)) "$(Text 'P1'); $(Text 'P2')"
    Compare-Rest "after the $($link[1]) link's moves"
}
$st = Moves 'server'
Check 'late and lost packets cost no control' ((Field $st 'refused1') -match 'late:\d\d' -and (Field $st 'refused2') -match 'late:\d\d') "refused as late: P1 $(Field $st 'refused1'), P2 $(Field $st 'refused2')"
foreach ($w in 'P1', 'P2') { [void](Ask $w 'move slow off' '^move: ') }; Start-Sleep 2

# ---- P2 leaves and comes back ----
[void](Ask 'P1' 'move keep' '^move: kept'); [void](Driver 'move keep' 'move: server kept')   # what was under way when P2 left
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=nobody' 'P2 left'
[void](Wait-ServerCondition -Context $ctx -Description 'P2''s Noah is gone from P1''s game' -Seconds 15 -Condition { if ((Field (Moves 'P1') 'noahs') -eq '1') { return $true }; return $null })
$a = Moves 'P2'
Check 'a player who left is shown nowhere' ((Field $a 'other') -eq 'none' -and (Field $a 'noahs') -eq '1' -and (Field $a 'free') -eq 'True') 'P1 and P2 each see only themselves and can go on'
Send-Driver 'P2' 'seq 1 0 500'; Start-Sleep 1   # it comes back at another place
[void](Ask 'P2' 'route hold off'); Wait-World 'P2' 'Admitted' 'P2 is back'; Start-Sleep 5
$old = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'move: server old-command' })[-1] -replace '^\S+ ', ''
Check 'the server takes no command from before P2 left' ((Field $old 'taken') -eq 'False' -and (Field $old 'same-attachment') -eq 'True') $old
$st = Ask 'P1' 'move stale' '^move: stale'
Check 'P1''s game takes no movement from before P2 left' ((Field $st 'sent') -eq '5' -and (Field $st 'taken') -eq '0' -and [double]::Parse((Field $st 'moved'), [cultureinfo]::InvariantCulture) -lt .05) $st
Play 'returned' '-1 0 400; 1 0 300' '-1 0 500; 0 0 100; 1 0 400' 4
Check 'after a return each still moves its own' ((On-Track 'P1') -and (On-Track 'P2') -and $track['P2-moved'] -gt 1) "$(Text 'P1'); $(Text 'P2')"
Compare-Rest 'after the return'

}
# ---- Into the run ----
function Own-Saves { foreach ($d in $saves, $guestSaves) { (Get-FileHash -LiteralPath (Join-Path $d 'SaveData00.sav')).Hash.Substring(0, 12) } }
$townSaves = Own-Saves
$n = @(ServerLog).Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
$there = Field (Moves 'server') 'place'
foreach ($w in 'P1', 'P2') { [void](Wait-ServerCondition -Context $ctx -Description "$w is in the run's room, free to move, and sees the other" -Seconds 120 -Condition { $m = Moves $w; if ((Field $m 'place') -eq $there -and (Field $m 'free') -eq 'True' -and (Field $m 'other') -ne 'none') { return $true }; Start-Sleep 1; return $null }) }
Start-Sleep 3
foreach ($w in 'P1', 'P2') { Save-Picture (Window $w) "run-room-$w" }
Check 'both players are in the server''s room of the run' ((Field (Moves 'P1') 'place') -eq (Field (Moves 'P2') 'place')) "$there, room and seed the same in all three"
Compare-Rest 'on arrival in the run'
Play 'run' '1 0 500; 0 0 200; -1 0 300 A; -1 0 200' '-1 0 300; 0 0 200; 1 0 500 A; 1 0 200' 5
Check 'in the run both move, each on its own way' ($track['P1-moved'] -gt 1 -and $track['P2-moved'] -gt 1 -and (On-Track 'P1') -and (On-Track 'P2')) "$(Text 'P1'); $(Text 'P2')"
Compare-Rest 'after both moved in the run'
# P1 walks on: through the summon stone, which hands out its starting set in its own game, and to the room's exit.
$said = @(Said 'P1').Count; $told = $false; $until = (Get-Date).AddSeconds(60)
while (!$told -and (Get-Date) -lt $until) {
    if ((Field (Moves 'P1') 'state') -eq 'Get') { Send-Driver 'P1' 'seq 0 0 200 A; 0 0 600' } else { Send-Driver 'P1' 'seq 1 0 2000' }
    foreach ($i in 1..8) { if (@(Said 'P1' | Select-Object -Skip $said) -match 'The way on is not open yet') { $told = $true; break }; Start-Sleep -Milliseconds 250 }
}
Save-Picture (Window 'P1') 'exit-refused'
Send-Driver 'P1' 'seq 0 0 20'; Start-Sleep 2
$a = Moves 'P1'
Check 'a player cannot go on without the server''s world' ($told -and (Field $a 'place') -eq $there -and (Field $a 'free') -eq 'True') "P1 walked to the exit at $(Field $a 'own'), was told so and can go on playing in $there"
Compare-Rest 'after the refused exit'
$now = Own-Saves
# The same when the mod cannot tell what is being saved: an error, or nothing to read.
$said = @(Said 'P1').Count
foreach ($f in 'throw', 'none', 'off') {
    foreach ($w in 'P1', 'P2') { [void](Ask $w "move savefault $f" '^move: savefault'); [void](Ask $w 'move save' '^move: save fault') }
    Start-Sleep 4; $tried = Own-Saves
    Check "no save of the run when $(@{ throw = 'the check fails'; none = 'there is nothing to check'; off = 'all is well' }[$f])" (($tried -join ',') -eq ($townSaves -join ',')) "P1's and P2's saves $($tried -join ', '), in town $($townSaves -join ', ')"
}
Check 'the player is told that the save was left out' (@(@(Said 'P1' | Select-Object -Skip $said) -match 'could not be saved just now').Count -gt 0) (@(Said 'P1')[-1])
$now = Own-Saves
Check 'the run stays out of both players'' own saves' (($now -join ',') -eq ($townSaves -join ',') -and @((Read-Shared $gameLogs['mod.log']) -split "`n" -match 'run is not written to this player').Count -gt 0) "unchanged since town: $($now -join ', ')"

# ---- And back to town ----
$n = @(ServerLog).Count
[void](Driver 'endrun giveup' 'endrun: ')
[void](Wait-Log 'Status ready: Ready: waiting in town' 150 'back in town' $n)
Return-Home
Start-Sleep 3
Play 'town-again' '-1 0 400; 0 0 200; 1 0 300' '-1 0 600; 0 0 100; 1 0 400' 4
Check 'back in town each still moves its own' ((On-Track 'P1') -and (On-Track 'P2') -and $track['P1-moved'] -gt .8 -and $track['P2-moved'] -gt 1) "$(Text 'P1'); $(Text 'P2')"
Compare-Rest 'after the run'
$now = Own-Saves
Check 'after the run both games save as ever' ($now[0] -ne $townSaves[0] -and $now[1] -ne $townSaves[1]) "in town: $($now -join ', ')"
Check 'the server log says who stands where' (@(ServerLog | Where-Object { $_ -match 'Players: P1 stands at ' }).Count -ge 5 -and @(ServerLog | Where-Object { $_ -match 'Players: P2 stands at ' }).Count -ge 5) ((@(ServerLog | Where-Object { $_ -match 'Players: P[12] stands at ' })[-1]) -replace '^\S+ ', '')
Stop-Hosting 'move'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
