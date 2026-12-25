# The Pause part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 16 (S38, S39): players pause the co-op world together and go on together.
#   town      a player's own menus hold nobody else; both have to ask for the pause and both have to end it; the countdown can
#             be stopped; a player who leaves or comes in changes whose word is needed; both links fail during the pause
#   safety    a failed save and a menu the server does not know come before the players' pause and before going on
#   steam     the server loses only its Steam login (S32): votes, the pause and the countdown go on as long as the links work
#   run       a lost voter and a player who waits have no vote and block nothing; one player alone decides alone;
#             P1's Stop Hosting still works while everything is paused
# -RunOnly leaves out town and safety.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PanelTools.ps1"
. "$PSScriptRoot\SteamTools.ps1"
function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }
function Vote([string]$who) { [void](Link $who 'link vote') }
function Server([string]$command) { [void](Driver $command 'link: ') }
function Mark { $script:n = @(ServerLog).Count }
# In a pause only the clocks of the screen (HUD, menus) go on.
$still = 'state=Menu dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))\S* ready=True'
$runs = 'state=Main dt=(?!0\.0000)\S+ .*ready=True'
function Paused([string]$what, [string]$yes = '0', [int]$seconds = 8) { Wait-Links "$still .*shared=Paused yes=$yes" $what $seconds }
function Playing([string]$what, [int]$seconds = 12) { Wait-Links "$runs .*shared=Play yes=0" $what $seconds }
function Held([string]$who) { Wait-Link $who 'state=Menu .*menus=\S*SystemMenu\S* pause=(paused|going)' 'this game stands still for the shared pause' 8 }
function Free([string]$who) { Wait-Link $who 'state=Main free=True .*pause=play' 'this game is free again' 8 }
function Both-Free { Free 'P1'; Free 'P2'; Start-Sleep 1 }
# How long the server kept its countdown, from its own log.
function Counted { $a = (Since $n 'play goes on in 3 s'); $b = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'Shared pause: (all .* play goes on in 3 s|play goes on [\d.]+ s after)' }); if ($a.Count -and $b.Count -ge 2) { ((When $b[-1]) - (When $b[-2])).TotalSeconds } else { 99 } }
function Tell([string]$who, [int]$from, [string]$text) { Said-After $who $from $text $text }
function Far([string]$a, [string]$b) { $x = Spot "$a,x"; $y = Spot "$b,x"; [Math]::Max([Math]::Abs($x.X - $y.X), [Math]::Abs($x.Y - $y.Y)) }
# One walks while the other's own menu is open: how far each came on the server.
function Walk([string]$who, [int]$way) {
    $a = Moves 'server'; Send-Driver $who "seq $way 0 700; 0 0 200"; Start-Sleep 3; $b = Moves 'server'
    foreach ($w in 'p1', 'p2') { [Math]::Round([Math]::Abs((Spot (Field $a $w)).X - (Spot (Field $b $w)).X), 2) }
}

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 3
Playing 'the world runs'

# ---- A player's own menus: status and equipment (Plus), the map (Minus, in a run only) and the settings menu ----
$way = 1
function Own-Menu([string]$w, [string]$button, [string]$where) {
    $o = "P$(3 - [int]$w.Substring(1))"; $script:way = -$way
    if ($button -eq 'SystemMenu') { [void](Link $w 'link own SystemMenu') } else { Send-Driver $w "seq 0 0 120 $button; 0 0 100" }
    Wait-Link $w 'state=Menu .*menus=\S+' "its own menu is open ($button)" 10; Start-Sleep 1
    $own = Field $gl 'own'; $menu = Field $gl 'menus'; $went = Walk $o $way; $mine = $went[[int]$w.Substring(1) - 1]; $theirs = $went[[int]$o.Substring(1) - 1]
    Send-Driver $w 'seq 1 0 300; 0 0 100'; Start-Sleep 1; $l = Links; $g = Link $w; $seen = Moves $o
    Check "$w's own menu ($button, $where) holds only $w" ($mine -lt .05 -and $theirs -gt .6 -and $l -match "$runs .*shared=Play yes=0" -and (Far (Field $g 'own') $own) -lt .06 -and (Far (Field $seen 'other') $own) -lt .1) "$menu; $w stood at $own, in $o's game at $(Field $seen 'other'); $o walked $theirs; the server's world ran"
    Save-Picture (Window $w) "own-$where-$button-$w"; Save-Picture (Window $o) "own-$where-$button-seen-by-$o"
    if ($button -eq 'SystemMenu') { [void](Link $w 'link shut SystemMenu') }
    # The first map of all shows the game's own help above it: A turns its page, B closes it, then the map.
    else { for ($i = 0; $i -lt 8 -and (Link $w) -notmatch 'state=Main free=True'; $i++) { Send-Driver $w "seq $(if ($i % 2 -and (Field (Link $w) 'menus') -match 'Tutorial') { '0 0 120 A' } else { '0 0 120 B' }); 0 0 100"; Start-Sleep 2 } }
    Wait-Link $w 'state=Main free=True' 'its menu is closed' 10
}
if (!$RunOnly) {
foreach ($b in 'Plus', 'SystemMenu') { foreach ($w in 'P1', 'P2') { Own-Menu $w $b 'town' } }

# ---- Both ask ----
Mark; $t1 = @(Said 'P1').Count; $t2 = @(Said 'P2').Count
Vote 'P1'; Wait-Links "$runs .*shared=Asked yes=1" 'P1 asks' 6
$said = "P1 read '$(Tell 'P1' $t1 'You asked to pause')'; P2 read '$(Tell 'P2' $t2 'The host asks to pause')'"
Save-Picture (Window 'P2') 'asked-P2'
Start-Sleep 4; $went = Walk 'P2' -1
Check 'one player alone does not pause the other' ((Links) -match "$runs .*shared=Asked yes=1" -and $went[1] -gt .6 -and !(Since $n 'stands still')) "P2 walked $($went[1]) after P1 asked; $said"
Vote 'P1'; Playing 'P1 takes it back'; Check 'the request can be taken back' ((Since $n 'nobody asks for it any more').Count -eq 1) (Tell 'P2' $t2 'taken back')
Mark; Vote 'P2'; Wait-Links 'shared=Asked yes=1' 'P2 asks' 6
[void](Link 'P1' 'link key f2'); Paused 'both agree (P1 with the F2 key)'
$took = ((When (@(ServerLog | Select-Object -Skip $n) -match 'stands still')[0]) - (When (@(ServerLog | Select-Object -Skip $n) -match 'who take part want it')[0])).TotalSeconds
Held 'P1'; Held 'P2'; $own = (Pushed 'P1') + (Pushed 'P2')
Check 'both ask: the world and both games stand still' ($ls -match "$still .*shared=Paused" -and $took -lt 2 -and $own -eq 0) "after $($took.ToString('F1')) s; pushing the sticks moved nobody"
Save-Picture (Window 'P1') 'paused-P1'; Save-Picture (Window 'P2') 'paused-P2'
$s = Wait-Status $main 'Shared pause: waiting for the players to go on' 10 'the shared pause'; Check 'the launcher says so' ($s -match 'server: ready - Shared pause: waiting for the players to go on \(ready: nobody\)') (($s -split "`r?`n")[0])
Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher-paused'
[void](Link 'P1' 'link shut SystemMenu'); Start-Sleep 4; Held 'P1'
Check 'closing the menu does not end the pause' ((Links) -match "$still .*shared=Paused yes=0" -and !(Since $n 'play goes on')) 'P1''s game stands still again'

# ---- Both end it ----
Mark; $t1 = @(Said 'P1').Count; $t2 = @(Said 'P2').Count
Vote 'P1'; Paused 'P1 is ready' '1'; Start-Sleep 5
Check 'one player alone does not end the pause' ((Links) -match "$still .*shared=Paused yes=1" -and !(Since $n 'play goes on')) "P1 read '$(Tell 'P1' $t1 'You are ready\.')'; P2 read '$(Tell 'P2' $t2 'The host is ready\.')'"
Vote 'P2'; Wait-Links "$still .*shared=Going" 'the countdown' 4; Save-Picture (Window 'P1') 'countdown-P1'
Vote 'P1'; Paused 'P1 stops the countdown' '1'; Start-Sleep 5
Check 'a player stops the countdown' ((Links) -match "$still .*shared=Paused yes=1" -and (Since $n 'the countdown stops; ready: P2').Count -eq 1 -and !(Since $n 'play goes on \d')) (Since $n 'the countdown stops')[0]
Mark; Vote 'P1'; Playing 'both are ready again' 10; $took = Counted
Both-Free; $went = Walk 'P1' 1
Check 'both ready: play goes on after three seconds' ($took -ge 2.95 -and $took -lt 3.4 -and $went[0] -gt .6) "$($took.ToString('F2')) s on the server; P1 walked $($went[0]) afterwards; P1 read '$(Tell 'P1' $t1 'Play goes on in 3')'"

# ---- The co-op panel and the controller ----
Mark; [void](Ask 'P1' 'panel join' '^panel: '); Start-Sleep 1; Save-Picture (Window 'P1') 'panel-P1'
Click-Panel 'P1' 301 471; Wait-Links 'shared=Asked yes=1' 'P1 asks with the panel''s button' 6; Start-Sleep 1; Save-Picture (Window 'P1') 'panel-asked-P1'
Click-Panel 'P1' 301 471; Playing 'and takes it back there'; [void](Ask 'P1' 'panel close' '^panel: ')
Check 'the co-op panel has the button too' ((Since $n 'P1 wants to pause').Count -eq 1 -and (Since $n 'P1 no longer wants to pause').Count -eq 1) 'asked and taken back'

# ---- Late and repeated votes ----
Mark; $turn = Field (Links) 'turn'
Vote 'P1'; Wait-Links 'shared=Asked yes=1' 'P1 asks' 6; [void](Link 'P2' "link ballot $turn 1 1"); Paused 'P2 agrees'
[void](Link 'P1' "link ballot $turn 1 1"); [void](Link 'P2' "link ballot $turn 1 1"); Start-Sleep 2; $l = Links; $turn2 = Field $l 'turn'
Check 'votes of the last question do not answer the next' ($l -match "$still .*shared=Paused yes=0" -and (Since $n 'does not count: it is late').Count -ge 1) "asked with number $turn, now $turn2"
[void](Link 'P2' "link ballot $turn2 1 0"); [void](Link 'P2' "link ballot $turn2 -1 1"); Start-Sleep 2
Check 'an older vote does not replace a newer one' ((Links) -match "$still .*shared=Paused yes=0" -and (Since $n 'P2 is ready').Count -eq 0) 'P2''s earlier yes arrived after its no'

# ---- A voter leaves; a player comes in ----
Mark; Vote 'P1'; Paused 'P1 is ready' '1'
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=nobody' 'P2 left'; Playing 'P1 alone is ready, so play goes on' 10; $took = Counted
Check 'when the voter who was missing leaves, the other''s word is enough' ($took -ge 2.95 -and $took -lt 3.4) (Since $n 'all 1 who take part are ready')[0]
Free 'P1'; Mark; Vote 'P1'; Paused 'P1 alone pauses'
Check 'a player alone pauses at once' ((Since $n 'asked for by').Count -eq 0) (Since $n 'all 1 who take part want it')[0]
[void](Ask 'P2' 'route hold off'); Wait-World 'P2' 'Admitted' 'P2 comes in during the pause' 60; Held 'P2'
Vote 'P1'; Paused 'P1 is ready' '1'; Start-Sleep 5
Check 'a player who comes in during the pause has a say in ending it' ((Links) -match "$still .*shared=Paused yes=1" -and !(Since $n 'play goes on')) 'P2 came into the paused town and has not said yes'
Vote 'P2'; Wait-Links 'shared=Going' 'the countdown' 4; [void](Ask 'P2' 'route hold on'); Playing 'P2 leaves during the countdown' 8
Check 'a voter who leaves during the countdown does not stop it' (!(Since $n 'the countdown stops')) (Since $n 'play goes on [\d.]+ s after')[-1]
Mark; Free 'P1'; Vote 'P1'; Paused 'P1 pauses'; Vote 'P1'; Wait-Links 'shared=Going' 'the countdown' 4
[void](Ask 'P2' 'route hold off'); Wait-World 'P2' 'Admitted' 'P2 comes in' 60; Start-Sleep 5; $l = Links
if ($l -match 'shared=Paused') { Vote 'P2' } ; Playing 'play goes on' 12; Both-Free; Wait-Slots $bothIn 'both players'

# ---- Both links fail during the pause ----
Mark; Vote 'P1'; Vote 'P2'; Paused 'both pause'; Vote 'P1'; Paused 'P1 is ready' '1'
foreach ($w in 'P1', 'P2') { Send-Driver $w 'link cut 7' }
Wait-Links "connected=0 empty=True frozen=True $still .*shared=Paused yes=0" 'the session is empty' 12
Wait-Links "part1=True .*part2=True .*connected=2 .*$still .*shared=Paused yes=0" 'both are back' 20; Start-Sleep 4
Check 'players who come back to their pause end it themselves' ((Links) -match "empty=False frozen=False $still .*shared=Paused yes=0" -and !(Since $n 'S11: play resumes|play goes on \d')) (Since $n 'S11: a player is back')[0]
Held 'P1'; Held 'P2'; Vote 'P2'; Vote 'P1'; Playing 'both go on' 12; Both-Free

# ---- Safety pauses come first ----
Mark; $t1 = @(Said 'P1').Count; Server 'link failsave on'; Vote 'P1'; Vote 'P2'; Start-Sleep 4; $l = Links; $s = Status $main
Check 'a failed save comes before the players'' pause' ($l -match 'state=Main .*shared=Agreed yes=2 .*hold=the_server_could_not_save' -and $s -match 'saving failed') "P1 read '$(Tell 'P1' $t1 'Play pauses as soon as it can\. First: ')'"
Server 'link failsave off'; Paused 'once it is resolved, the pause begins'
Vote 'P1'; Paused 'P1 is ready' '1'; Vote 'P2'; Wait-Links 'shared=Going' 'the countdown' 4; Server 'link failsave on'; Wait-Links 'shared=Paused yes=0' 'the countdown stops' 4
Vote 'P1'; Vote 'P2'; $turn = Field (Links) 'turn'; [void](Link 'P2' "link ballot $turn 1 1"); Start-Sleep 4
Check 'nobody goes on while a failed save waits for the host' ((Links) -match 'state=Menu .*shared=Paused yes=0' -and (Since $n 'the countdown stops: the server could not save').Count -eq 1 -and (Since $n 'does not count: first the server could not save').Count -eq 1) "P1 read '$(Tell 'P1' $t1 'Play cannot go on yet')'"
Server 'link failsave off'; Start-Sleep 1; Vote 'P1'; Vote 'P2'; Playing 'afterwards both go on' 12; Both-Free
Mark; Server 'link menu'; [void](Wait-Log 'Play is waiting in a menu the server does not know' 15 'the unknown menu' $n)
Vote 'P1'; Vote 'P2'; Start-Sleep 5; $l = Links
Check 'a menu the server does not know is left to the host' ($l -match 'state=Menu .*shared=Agreed yes=2 .*hold=a_menu_on_the_server') 'both players agreed, and nothing was pressed'
Server 'link shut SystemMenu'; Paused 'once it is closed, the pause begins' '0' 12
Check 'then the players'' pause begins' ((Since $n 'The unknown menu closed').Count -eq 1) (Since $n 'Shared pause: play stands still')[0]
Vote 'P1'; Vote 'P2'; Playing 'both go on' 12; Both-Free
}

# ---- Steam goes away while the links work (S32): the pause is still the players' own ----
$withSteam = $still, $runs
function Steam-Is([bool]$there) { $script:still, $script:runs = $withSteam | ForEach-Object { if ($there) { $_ } else { $_ -replace 'ready=True', 'ready=False' } } }
Mark; Vote 'P1'; Vote 'P2'; Paused 'both pause'; Vote 'P1'; Paused 'P1 is ready' '1'; $turn = Field $ls 'turn'
Lose-Steam 'during the pause'; Steam-Is $false; Start-Sleep 3; $l = Links
Check 'losing Steam changes neither the pause nor who is ready' ($l -match "part1=True .*part2=True .*$still .*shared=Paused yes=1 turn=$turn hold= ") "yes=$(Field $l 'yes') hold=$(Field $l 'hold')"
$s = Wait-Status $main 'Steam login lost' 15 'the launcher names the outage'
Vote 'P2'; if ($l -match 'yes=0') { Vote 'P1' }
$went = try { Playing 'both go on without Steam' 10; $true } catch { $false }
if (!$went) {
    Check 'without Steam both go on from their pause' $false "still paused 10 s after both pressed; hold=$(Field (Links) 'hold')"
    Return-Steam; Steam-Is $true; Start-Sleep 2; Vote 'P1'; Vote 'P2'; Playing 'both go on' 12
    throw 'The players could go on only after Steam was back.'
}
$took = Counted
Check 'without Steam both go on from their pause' ($took -ge 2.95 -and $took -lt 3.4 -and !(Since $from 'Steam: reconnected')) "$($took.ToString('F2')) s after both were ready; the launcher: $(($s -split "`r?`n")[0])"
Both-Free; Mark
Vote 'P1'; Wait-Links "$runs .*shared=Asked yes=1" 'P1 asks' 6; Vote 'P2'; Paused 'both agree without Steam'; Held 'P1'; Held 'P2'
Vote 'P1'; Paused 'P1 is ready' '1'; Vote 'P2'; Wait-Links 'shared=Going' 'the countdown' 4; Vote 'P1'; Paused 'P1 stops the countdown' '1'
Check 'without Steam players pause, and stop the countdown' ((Since $n 'stands still in').Count -eq 1 -and (Since $n 'the countdown stops; ready: P2').Count -eq 1 -and !(Since $from 'Steam: reconnected')) (Since $n 'stands still in')[0]
$turn = Field $ls 'turn'; Return-Steam; Steam-Is $true; Paused 'Steam is back' '1' 15; Start-Sleep 2; $l = Links
Check 'Steam coming back changes neither the pause nor who is ready' ($l -match "$still .*shared=Paused yes=1 turn=$turn hold= " -and !(Since $n 'play goes on \d')) $how
# The login ends within the countdown.
Mark; [void](Driver 'failsteam refuse 50' 'failsteam: '); Vote 'P1'; Wait-Links 'shared=Going' 'the countdown' 4; $script:from = @(ServerLog).Count
[void](Driver 'failsteam logoff' 'failsteam: '); [void](Wait-Log 'play goes on [\d.]+ s after' 8 'play goes on' $n); $took = Counted
$new = @(ServerLog | Select-Object -Skip $n); $lost = @($new -match 'Steam: game server lost its login'); $end = @($new -match 'play goes on [\d.]+ s after')
Check 'losing Steam during the countdown does not stop it' ($lost.Count -eq 1 -and (When $lost[0]) -lt (When $end[0]) -and $took -ge 2.95 -and $took -lt 3.4 -and !(Since $n 'the countdown stops')) "Steam was lost $(((When $end[0]) - (When $lost[0])).TotalSeconds.ToString('F1')) s before play went on, $($took.ToString('F2')) s after both were ready"
Return-Steam; Steam-Is $true; Playing 'the world runs, Steam is back' 15; Both-Free
Check 'nobody lost a place to the outages' ((Links) -match 'part1=True .*part2=True .*connected=2' -and !(Since $n 'the link to P\d is lost')) (Links)

# ---- A run ----
Start-Run 'the run'; Start-Sleep 2
foreach ($b in 'Plus', 'Minus') { Own-Menu 'P1' $b 'run' }
Mark
Vote 'P1'; Wait-Links 'shared=Asked yes=1' 'P1 asks' 6; Send-Driver 'P2' 'link cut 7'
Wait-Links "part2=False .*$still .*shared=Paused" 'P2''s link is lost, so P1''s word is enough' 12
Check 'losing the voter who had not answered leaves the decision to the other' ((Since $n 'all 1 who take part want it').Count -eq 1) (Since $n 'the link to P2 is lost')[0]
Wait-Links 'waiting2=True .*shared=Paused' 'P2 is back and waits' 20; $turn = Field $ls 'turn'
[void](Link 'P2' 'link vote'); [void](Link 'P2' "link ballot $turn 1 1"); Start-Sleep 2
Check 'a player who waits has no vote' ((Links) -match 'waiting2=True .*shared=Paused yes=0' -and (Since $n 'a game that takes no part has no vote').Count -eq 1) (Said 'P2')[-1]
Held 'P1'; Vote 'P1'; Playing 'P1 alone goes on' 10; $took = Counted; Free 'P1'
Check 'a player who waits does not hold up going on' ($took -ge 2.95 -and $took -lt 3.4 -and (Links) -match 'waiting2=True') "$($took.ToString('F2')) s after P1 alone was ready"
Mark; Vote 'P1'; Paused 'P1 pauses again' '0' 4
Check 'nor the pause' ((Links) -match "waiting2=True .*$still" -and (Since $n 'asked for by').Count -eq 0) (Since $n 'stands still in')[0]
Save-Picture (Window 'P1') 'paused-run-P1'

# ---- P1 stops hosting during the pause ----
$before = @(ServerLog).Count
Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
Press (Find-Id (Wait-Window $launcher.Id 'Stop Hosting' 10) 'SaveQuit') 'Save & Quit'
Wait-Ended 'the server to stop' 120
$l = @(ServerLog | Select-Object -Skip $before | ForEach-Object { $_ -replace '^\S+ ', '' })
Check 'P1 can stop hosting during the pause' ($l -match 'Shared pause: lifted for P1' -and $l -match 'verified and kept|last valid checkpoint') (@($l -match 'verified and kept|last valid checkpoint')[0])
Keep-ServerLog 'pause'; [void](Wait-Status $main 'Hosting has ended' 30 'the end'); Back-ToLobby
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
