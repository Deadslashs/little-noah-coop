# The Link part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 12 (S51, D5): the link between a player's game and the server is cut for a while or for good, for either
# player, in town and in a run. The driver cuts it inside that game (LinkAudit.cs): nothing leaves, nothing arrives, and what
# was under way comes in late, as over a real failing connection. Crashes and exits are real: the game's process ends.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }
function Links { [void](Driver 'link status' 'link: server'); $r = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'link: server' })[-1] -replace '^\S+ ', ''; Step $r; return $r }
function Wait-Links([string]$pattern, [string]$what, [int]$seconds = 15) {
    [void](Wait-ServerCondition -Context $ctx -Description "the server: $what" -Seconds $seconds -Condition { $script:ls = Links; if ($ls -match $pattern) { return $true }; return $null })
}
function Wait-Link([string]$who, [string]$pattern, [string]$what, [int]$seconds = 20) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $what" -Seconds $seconds -Condition { $script:gl = Link $who; if ($gl -match $pattern) { return $true }; return $null })
}
function Since([int]$from, [string]$pattern) { , @(ServerLog | Select-Object -Skip $from | Where-Object { $_ -match $pattern } | ForEach-Object { $_ -replace '^\S+ ', '' }) }
function When([string]$line) { [DateTimeOffset]::Parse(($line -split ' ')[0], [cultureinfo]::InvariantCulture) }
function Said-After([string]$who, [int]$from, [string]$text, [string]$what) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who is told: $what" -Seconds 15 -Condition { $script:line = @(Said $who | Select-Object -Skip $from) -match $text; if (@($line).Count) { return $true }; return $null })
    return ([string]@($line)[0]) -replace '^.*\[online\] ', ''
}
# Its player pushes the stick: nothing may happen in a game that stands still.
function Pushed([string]$who) {
    $a = Spot ((Field (Link $who) 'own') + ',x'); Send-Driver $who 'seq -1 0 700; 0 0 200; 1 0 300; 0 0 100'; Start-Sleep 2
    $b = Spot ((Field (Link $who) 'own') + ',x'); [Math]::Round([Math]::Abs($a.X - $b.X) + [Math]::Abs($a.Y - $b.Y), 3)
}
$lead = 'Links: P\d leads'

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'
Start-Sleep 5
Check 'while nothing is wrong both take part and P1 leads' ((Links) -match 'part1=True .*part2=True .*leader=1 connected=2 empty=False' -and !(Since 0 'the link to P\d is lost')) (Since 0 'Links: ')[-1]

if (!$RunOnly) {
# ---- Review of step 12: three ways around the 3 and the 10 seconds ----
# 1. The link fails before its first pulse.
[void](Ask 'P2' 'route hold on'); Wait-Links 'kept2=False' 'P2 left'; Start-Sleep 1
$n = @(ServerLog).Count; $s = @(Said 'P2').Count
[void](Link 'P2' 'link mute on'); [void](Ask 'P2' 'route hold off')
[void](Wait-Log 'Slots: P2 came in' 40 'P2 is admitted' $n); $in = When $hit
Start-Sleep 5
$c = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'the link to P2 is lost' })[0]; $took = if ($c) { ((When $c) - $in).TotalSeconds } else { 99 }
Check 'a link that never brings a pulse is lost after 3 s as well' ($took -lt 4 -and (Links) -match 'part2=False') ('lost {0:F1} s after P2 came in: {1}' -f $took, ($c -replace '^\S+ ', ''))
Check 'P2''s game notices it too' ([bool](@(Said 'P2' | Select-Object -Skip $s) -match 'Connection to the co-op server lost')) 'it heard no pulse of the server either'
[void](Link 'P2' 'link join'); Wait-World 'P2' 'Admitted' 'P2 is in again' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 4

# 2. An old request to come in arrives while the link is lost.
$n = @(ServerLog).Count
[void](Link 'P2' 'link cut 9'); Wait-Links 'part2=False .*lost2=True' 'P2''s link is lost' 8
[void](Link 'P2' 'link ask'); Start-Sleep 1
Check 'an old request does not bring a lost player back' ((Links) -match 'part2=False .*lost2=True' -and !(Since $n 'P2 (is connected again|came in)')) 'the link was still cut'
Wait-Links 'part2=True' 'its pulses bring P2 back' 15
Check 'its own pulses do' ((Since $n 'the link to P2 is back after').Count -eq 1) (Since $n 'the link to P2 is back after')[0]
Start-Sleep 4

# 3. The link comes back after the deadline, while both the server and the game stand still and see it only later.
$n = @(ServerLog).Count
[void](Link 'P2' 'link cut 15'); $cut = Get-Date
Wait-Links 'lost2=True' 'P2''s link is lost' 8
while (((Get-Date) - $cut).TotalSeconds -lt 11) { Start-Sleep -Milliseconds 100 }
Send-Driver 'P2' 'link stall 6000'; Send-Driver 'server' 'link stall 6000'
Start-Sleep 8
$c = Since $n 'the link to P2 (is back|did not come back)'
Check 'a link that is back after the deadline is over, also when nobody could look in time' ($c.Count -ge 1 -and $c[0] -match 'did not come back within') $c[0]
Wait-World 'P2' 'Admitted' 'P2 connects anew' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 4

# ---- In town ----
foreach ($w in 'P2', 'P1') {
    $i = [int]$w.Substring(1); $o = 3 - $i; $other = "P$o"; $n = @(ServerLog).Count; $s = @(Said $w).Count; $t = @(Said $other).Count
    [void](Link $w 'link cut 7')
    Wait-Links "part$i=False .*lost$i=True kept$i=True" "$w's link is lost" 8
    Wait-Link $w 'cut=True .*holding=True paused=True' 'stands still' 8
    $told = Said-After $w $s 'Connection to the co-op server lost' 'its connection is lost'; $heard = Said-After $other $t 'lost connection' "$w's connection is lost"
    Wait-Links "part$i=True waiting$i=False lost$i=False" "$w takes part again" 12
    Wait-Link $w 'cut=False world=Admitted .*holding=False paused=False' 'goes on'
    $back = (Since $n "the link to $w is back after")[0]
    Check "in town $w comes in again by itself when the link is back in time" ($back -match 'back after [3-7]\.\d s\. The world is in town' -and !(Since $n 'did not come back')) "$back; $w read '$told', $other read '$heard'"
}
Check 'the leader changed only while P1 was away' ((Since 0 $lead).Count -eq 3 -and (Links) -match 'leader=1') ((Since 0 $lead) -join '; ')
Start-Sleep 3
Play 'town-after' '-1 0 400; 0 0 200; 1 0 300' '-1 0 500; 0 0 100; 1 0 400' 4
Check 'both move again after their links came back' ((On-Track 'P1') -and (On-Track 'P2') -and $track['P1-moved'] -gt .8 -and $track['P2-moved'] -gt 1) "$(Text 'P1'); $(Text 'P2')"

$n = @(ServerLog).Count
[void](Link 'P2' 'link cut on')
Wait-Links 'part2=False .*lost2=True' 'P2''s link is lost'
Wait-Links 'lost2=False kept2=False attached2=False' 'the link is given up' 16
$c = Since $n 'did not come back within'
Check 'in town an expired link frees the place' ($c.Count -eq 1 -and $c[0] -match 'within 10\.\d s and is closed') $c[0]
Wait-Link 'P2' 'cut=False .*holding=False paused=False' 'P2 can go on in its own town' 15
[void](Link 'P2' 'link join'); [void](Link 'P2' 'link late')
Wait-World 'P2' 'Admitted' 'P2 connects anew' 60; Wait-Slots $bothIn 'both players'
}

# ---- In a run: P1's link fails for a moment ----
function Start-Run([string]$what) {
    [void](Wait-Status $main 'Ready: waiting in town' 90 "ready for $what"); $n = @(ServerLog).Count
    Press (Wait-Id $main 'StartRun') 'Start run'
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 "the first room checkpoint of $what" $n)
    $there = Field (Moves 'server') 'place'
    foreach ($w in 'P1', 'P2') { [void](Wait-ServerCondition -Context $ctx -Description "$w is in the run's room and sees the other" -Seconds 120 -Condition { $m = Moves $w; if ((Field $m 'place') -eq $there -and (Field $m 'free') -eq 'True' -and (Field $m 'other') -ne 'none') { return $true }; Start-Sleep 1; return $null }) }
}
$n = @(ServerLog).Count
Start-Run 'the first run'; Start-Sleep 3
Check 'loading the run lost nobody''s link' (!(Since $n 'the link to P\d is lost') -and (Links) -match 'part1=True .*part2=True .*leader=1') 'both games drew no frame for a while'
function Menus { @((Read-Shared $guestLogs['mod.log']) -split "`n" -match 'state:(Main->Menu|Menu->Main)') }
$m = @(Menus).Count; [void](Link 'P2' 'link flash'); $seen = 1..6 | ForEach-Object { Link 'P2' }
Check 'a pause released before its menu is open does not stay' (@(Menus).Count -eq $m + 2 -and $seen[-1] -match 'holding=False paused=False .*state=Main free=True') "its menu opened and closed: $((@(Menus) | Select-Object -Skip $m | ForEach-Object { [regex]::Match($_, 'state:\S+').Value }) -join ', ')"
$n = @(ServerLog).Count; $s = @(Said 'P1').Count; $t = @(Said 'P2').Count
[void](Link 'P1' 'link cut 8'); $cut = [DateTimeOffset]::UtcNow
Wait-Links 'part1=False .*lost1=True kept1=True .*part2=True' 'P1''s link is lost'
$c = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'the link to P1 is lost' })[0]
$took = ((When $c) - $cut).TotalSeconds
Check 'a lost link ends participation at once' ($took -lt 4.5 -and $c -match 'earns nothing from now on') ('noticed {0:F1} s after the cut: {1}' -f $took, ($c -replace '^\S+ ', ''))
Check 'an active P2 leads' ((Since $n 'Links: P2 leads instead of P1').Count -eq 1 -and $ls -match 'leader=2 connected=1 empty=False') (Since $n $lead)[0]
Check 'P2 is warned and told that it leads' ($true) (Said-After 'P2' $t 'The host lost connection\. You lead for now' 'the host''s link and its lead')
Save-Picture (Window 'P2') 'p1-lost-P2'
Wait-Link 'P1' 'cut=True .*holding=True paused=True' 'stands still'
$moved = Pushed 'P1'; $still = Link 'P1'; Save-Picture (Window 'P1') 'p1-lost-P1'
Check 'the cut-off game is paused' ($moved -lt .05 -and $still -match 'state=Menu .*dt=0\.0000' -and (Field (Moves 'server') 'p1') -eq 'none') "pushed the stick: moved $moved, game time stands still; P1 read '$(Said-After 'P1' $s 'Connection to the co-op server lost' 'its connection is lost')'; its character is gone from the server"
Wait-Links 'part1=False waiting1=True lost1=False' 'P1''s link is back' 12
$back = (Since $n 'the link to P1 is back after')[0]
Check 'a link that is back within 10 s leaves the player waiting' ($back -match 'back after [3-9]\.\d s\. It waits: no control, leadership or credit' -and $ls -match 'leader=2 connected=2') $back
Wait-Link 'P1' 'cut=False world=Reserved slot=0 holding=True paused=True' 'waits, still paused'
$a = Moves 'server'; $late = Link 'P1' 'link late'; [void](Ask 'P1' 'move forge' '^move: '); [void](Ask 'P1' 'link command' '^link: '); Start-Sleep 2; $b = Moves 'server'; $moved = Pushed 'P1'
Check 'a waiting player has no control' ($moved -lt .05 -and (Field $a 'accepted1') -eq (Field $b 'accepted1') -and (Field $b 'p1') -eq 'none' -and [bool](Since $n 'Start command from a game without a slot: NotHost')) "pushed the stick: moved $moved; $late, and forged and start commands: none accepted"
Start-Sleep 2; Save-Picture (Window 'P1') 'p1-waits-P1'; Save-Picture (Window 'P2') 'p1-waits-P2'
$from = Spot (Field (Moves 'P2') 'own'); Send-Driver 'P2' 'seq -1 0 700'; Start-Sleep 2
$pos = (Field (Moves 'server') 'p2'), (Field (Moves 'P2') 'own')
Check 'P2 plays on' ((Near $pos[0] $pos[1]) -and [Math]::Abs((Spot $pos[1]).X - $from.X) -gt .8 -and (Links) -match 'part2=True .*leader=2') "P2 at $($pos[1]), on the server at $($pos[0])"

# ---- A waiting link fails for good; P1 connects anew later ----
$n2 = @(ServerLog).Count
[void](Link 'P1' 'link cut on')
Wait-Links 'lost1=True kept1=True .*connected=1' 'the waiting P1''s link is lost'
Wait-Links 'lost1=False kept1=True attached1=False' 'the link is given up' 16
$c = Since $n2 'did not come back within'
Check 'after 10 s the link is closed once and the place stays reserved' ($c.Count -eq 1 -and $c[0] -match 'within 10\.\d s' -and (Since $n2 'Slots: P1 is away; the slot stays with that account during the run').Count -eq 1) ($c -join '; ')
Start-Sleep 14
Check 'nothing is repeated after that' ((Since $n2 'did not come back within').Count -eq 1 -and (Since $n $lead).Count -eq 1 -and (Links) -match 'part2=True .*leader=2' -and !(Since $n 'P2 (is gone|is away|left)')) "closed once, handed over once: $((Since $n $lead) -join '; ')"
Check 'the cut-off game keeps trying and stays paused' ((Link 'P1') -match 'holding=True paused=True' -and (Pushed 'P1') -lt .05) (@(Said 'P1')[-1] -replace '^.*\[online\] ', '')
Save-Picture (Window 'P1') 'p1-unreachable'
$n3 = @(ServerLog).Count
[void](Link 'P1' 'link join'); [void](Link 'P1' 'link late')
Wait-Links 'part1=False waiting1=True .*connected=2' 'P1 connected anew and waits' 60
Wait-Link 'P1' 'world=Reserved slot=0 holding=True paused=True' 'waits'
Check 'a later reconnection waits too, over a new link' ($ls -match 'leader=2' -and !(Since $n3 'P1 (is connected again|came in)')) "P1 reads '$(@(Said 'P1')[-1] -replace '^.*\[online\] ', '')'"

# ---- Now P2's link too: one that fails in one direction only ----
$n = @(ServerLog).Count
[void](Link 'P2' 'link deaf 7')
Wait-Links 'part2=False .*lost2=True' 'P2''s link is lost'
Wait-Link 'P2' 'cut=True .*holding=True' 'P2''s game notices as well, though it still hears the server' 8
Check 'nobody leads while nobody takes part' ($ls -match 'part1=False waiting1=True .*leader=0 connected=1 empty=False') "a waiting player keeps the session from being empty; $((Since $n 'leads no more')[0])"
Wait-Links 'part2=False waiting2=True lost2=False' 'P2''s link is back' 12
Check 'a link that works in one direction is lost, and P2 waits too' ((Since $n 'the link to P2 is back after .* It waits').Count -eq 1) (Since $n 'the link to P2 is')[-1]

# ---- Town is a safe place to come in ----
$n = @(ServerLog).Count
[void](Driver 'endrun giveup' 'endrun: ')
[void](Wait-Log 'Status ready: Ready: waiting in town' 150 'back in town' $n)
Wait-Links 'part1=True .*part2=True .*leader=1 connected=2' 'both take part again in town' 40
Return-Home
Check 'back in town both take part again and P1 leads' ((Link 'P1') -match 'world=Admitted slot=1 holding=False paused=False' -and (Link 'P2') -match 'world=Admitted slot=2 holding=False paused=False') ((Since $n $lead) -join '; ')

# ---- A second run: P2's link, then real ends ----
[void](Link 'P2' 'link cut on'); Wait-Links 'attached2=False' 'P2''s link is given up' 20; [void](Link 'P2' 'link join')   # its next ticket is the newest of the shared account
Wait-World 'P2' 'Admitted' 'P2 connects anew' 60
Start-Run 'the second run'
$n = @(ServerLog).Count; $t = @(Said 'P1').Count
[void](Link 'P2' 'link cut on')
Wait-Links 'part1=True .*part2=False .*lost2=True kept2=True' 'P2''s link is lost'
Check 'P1 leads on when P2''s link is lost' ($ls -match 'leader=1' -and !(Since $n $lead)) "P1 read '$(Said-After 'P1' $t 'Your friend lost connection' 'P2''s link')'"
$n2 = @(ServerLog).Count; [void](Link 'P2' 'link ticket')
[void](Wait-Log 'Slots: P2 is gone: Steam cancelled its game''s ticket; the slot stays' 9 'Steam''s word that the silent game is over' $n2)
Check 'Steam''s word that a silent game is over skips the wait' (!(Since $n 'did not come back within')) ($hit -replace '^\S+ ', '')
[void](Link 'P2' 'link join')
Wait-Links 'waiting2=True' 'P2 connected again and waits' 60
$n = @(ServerLog).Count; $closing = [DateTimeOffset]::UtcNow
[void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { throw 'P2''s game did not close' }
[void](Wait-Log 'Slots: P2 left.*; the slot stays' 10 'P2 closed its game' $n)
Check 'closing the game skips the wait' (!(Since $n 'the link to P2 is lost')) ($hit -replace '^\S+ ', '')
foreach ($x in $guestLogs.Keys) { if (Test-Path -LiteralPath $guestLogs[$x]) { Copy-Item -LiteralPath $guestLogs[$x] -Destination (Join-Path $ctx.EvidenceDir "p2-first-$x"); Remove-Item -LiteralPath $guestLogs[$x] -Force } }
$n = @(ServerLog).Count
Stop-Process -Id @(Games)[0].ProcessId -Force; $killed = [DateTimeOffset]::UtcNow
$c = Wait-Log 'Slots: P1 is gone: its game has ended; the slot stays' 10 'P1''s game crashed' $n
$took = ((When $hit) - $killed).TotalSeconds
Check 'a crash of P1''s game skips the wait' ($took -lt 2 -and !(Since $n 'the link to P1 is lost')) ('known {0:F1} s after the crash: {1}' -f $took, ($hit -replace '^\S+ ', ''))
Start-Sleep 3
Check 'both places stay reserved' ((Links) -match 'kept1=True .*kept2=True .*leader=0 connected=0 empty=True') 'nobody is connected: the session is empty now'
Stop-Hosting 'link'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
