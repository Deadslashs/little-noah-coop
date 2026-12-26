# The Decide part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 20 (S01, S17, D7): what the review of steps 1-19 found untested with two players connected.
#   noah      the server's own Noah is hit, given gold and warped onto items, enemies and players, in the start room, in a fight room and in
#             a room with an item, while both players play: it goes back to its place, takes nothing and changes nothing. Enemies do not act on
#             the server before v0.5.2-b, so whom they would choose is not tested here
#   known     the game's own tutorial window opens on the server: it is closed and nobody has to pause
#   unknown   a window the server does not know opens, in town and in the run: nothing is pressed, the world and both games stand
#             still, both are told, and play goes on once it is closed
#   empty     such a window closes by itself after both players left: the server lets them in again
#   end       P1 ends hosting while such a window is open: the last checkpoint stays as it is
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PauseTools.ps1"
. "$PSScriptRoot\EncounterTools.ps1"
$noahSays = @{ status = 'status '; targets = 'targets \d'; hit = 'hit '; gold = '\d+ gold dropped'; onto = 'onto target'; watch = 'watching'; home = 'moved home'; nudge = 'warped' }
function Noah([string]$what) { $p = "failnoah: $($noahSays[($what -split ' ')[0]])"; [void](Driver "failnoah $what" $p); $r = ([string]@(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match $p })[-1]) -replace '^\S+ failnoah: ', ''; Step "[server Noah] $r"; $r }
function Get-Of([string]$line, [string]$pattern) { [regex]::Match($line, $pattern).Groups[1].Value }
function Tutorial([string]$what) { [void](Driver "failtutorial $what" 'failtutorial: (reserved|closed)') }
function Walks([string]$who, [int]$way) { $k = $who.ToLower(); $a = Spot (Field (Moves 'server') $k); Send-Driver $who "seq $way 0 500; 0 0 200"; Start-Sleep 3; [Math]::Round([Math]::Abs((Spot (Field (Moves 'server') $k)).X - $a.X), 2) }
# Both games stand still where they are, for as long as the server's world does.
function Look-Still([int]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    do { $script:own = (Link 'P1'), (Link 'P2'); if (!@($own -notmatch 'state=Menu .*dt=0\.0000').Count) { return $true }; Start-Sleep 1 } while ((Get-Date) -lt $end)
    return $false
}

# The server's Noah in the room the players are in.
function Try-Noah([string]$where) {
    $targets = Noah 'targets'; $before = Noah 'status'; $count = [int](Get-Of $targets 'targets (\d+)')
    [void](Noah 'hit 50'); Start-Sleep 2; [void](Noah 'gold 50'); Start-Sleep 4
    if ($where -eq 'start room') { [void](Noah 'nudge 1.5'); Start-Sleep 2 }   # over the spot where the game grants the run's first Lilliputs
    $pinned = [int](Get-Of (Noah 'status') 'put back at pin (\d+)')
    $from = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'failreserve: ' }).Count
    # Counted are the moves that really move it: one enemy stood on its place already.
    $onto = 0; for ($i = 0; $i -lt [Math]::Min($count, 10); $i++) { $r = Noah "onto $i"; if ($r -match 'warped to' -and (Get-Of $r 'warped to (\([^)]*\))') -ne (Get-Of $before 'pin=(\([^)]*\))')) { $onto++ }; Start-Sleep 1 }
    $back = { [int](Get-Of (Noah 'status') 'put back at pin (\d+)') }; $returns = & $back
    Start-Sleep 1; $after = Noah 'status'
    $caused = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'failreserve: ' } | Select-Object -Skip $from)
    $same = { param($p) (Get-Of $before $p) -eq (Get-Of $after $p) }
    Check "${where}: it collides with nothing" ($after -match 'colliders on 0/\d+ bodies simulated 0/') "$(Get-Of $after '(colliders on \S+ bodies simulated \S+)')"
    Check "${where}: a hit on it is thrown away and enemies do nothing about it" ((& $same 'hp (\S+)') -and $after -match 'dead=False' -and [int](Get-Of $after 'hits ignored (\d+)') -gt [int](Get-Of $before 'hits ignored (\d+)') -and [int](Get-Of $after 'enemy turns skipped (\d+)') -gt [int](Get-Of $before 'enemy turns skipped (\d+)')) "hp $(Get-Of $after 'hp (\S+)'), hits ignored $(Get-Of $after 'hits ignored (\d+)'), enemy turns skipped $(Get-Of $after 'enemy turns skipped (\d+)')"
    Check "${where}: put onto something, it goes back to its place" ($onto -gt 0 -and $returns - $pinned -ge $onto) "moved onto $onto of $count things, put back $($returns - $pinned) times"
    Check "${where}: it collects nothing" ((& $same 'gold=(\d+)') -and (& $same 'items (\d+)/')) "gold $(Get-Of $after 'gold=(\d+)'), items $(Get-Of $before 'items (\d+)/') before and $(Get-Of $after 'items (\d+)/') after"
    Check "${where}: it triggers nothing" ((& $same 'room=(\S+)') -and (& $same 'clear=(\w+)') -and (& $same 'others alive (\d+)') -and $after -match 'state=Main' -and !$caused.Count) "same room, same enemies, no state asked for$(if ($caused.Count) { ': ' + $caused[0] })"
    return [pscustomobject]@{ After = $after; Targets = $targets }
}

# A window the server does not know. It is closed by the test, as nobody can press anything on the server.
function Try-Unknown([string]$where, [string[]]$who = @('P1', 'P2')) {
    Mark; $t = @{}; foreach ($w in $who) { $t[$w] = @(Said $w).Count }
    Tutorial 'open unknown'; [void](Wait-Log 'Play is waiting in a menu the server does not know .*tut_not_in_game' 20 'the unknown window' $n)
    $told = foreach ($w in $who) { Tell $w $t[$w] $(if ($w -eq 'P1') { 'needs your decision\. Look in the launcher' } else { 'waits for the host' }) }
    Check "unknown window in ${where}: the server waits and says so" ($(try { Wait-Status $main 'a menu the server does not know is open .*tut_not_in_game' 10 'the unknown window' } catch { Status $main }) -match 'a menu the server does not know is open .*tut_not_in_game') "$($told -join ' / ')"
    $held = Look-Still 10
    $moved = foreach ($w in $who) { Pushed $w }; Start-Sleep 6; $l = Links
    foreach ($w in $who) { Save-Picture (Window $w) "unknown-$where-$w" }
    Check "unknown window in ${where}: the world stands still" ($l -match 'state=Menu dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))' -and !(Since $n 'verified prompt|The unknown menu closed')) "$(Get-Of $l '(state=\S+ dt=\S+)'), nothing pressed"
    Check "unknown window in ${where}: the players' games stand still too" ($held -and !($moved -gt 0)) "with the stick pushed they moved $($moved -join ' and '); $(($own | ForEach-Object { Get-Of $_ '(waits=\S+)' }) -join ', '), $(($own | ForEach-Object { Get-Of $_ '(state=\S+)' }) -join ', ')"
}
function Close-Unknown([string]$where) {
    Tutorial 'close'; [void](Wait-Log 'The unknown menu closed; resuming' 20 'the window closed' $n); [void](Wait-Status $main 'server: ready' 30 'ready again')
    Playing 'the world goes on' 12; Both-Free; $w1 = Walks 'P1' -1; $w2 = Walks 'P2' 1
    Check "closed in ${where}: both play on" ($w1 -gt .5 -and $w2 -gt .5) "P1 walked $w1, P2 $w2 on the server"
}

Host-Both
$l = Links; $s = Slots
Check 'two players are connected and the server is neither' ($l -match 'connected=2 ' -and $s -notmatch 'slot3') $s
[void](Noah 'watch'); Try-Unknown 'town'
Check 'the log of what the game asks for works' (@(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'failreserve: MenuTarget' }).Count -ge 1) 'it shows the window that was opened'
Close-Unknown 'town'

# ---- The window closes by itself after both left ----
Mark; Tutorial 'open unknown'; [void](Wait-Log 'Unknown menu: the world.s clocks stand still' 20 'the unknown window' $n)
foreach ($w in 'P1', 'P2') { [void](Ask $w 'route hold on') }; Wait-Links 'part1=False .*part2=False .*empty=True' 'both left' 15; Start-Sleep 2
Tutorial 'close'; [void](Wait-Log 'Unknown menu: the world.s clocks go on' 15 'the window closed in the empty session' $n); Wait-Links 'empty=True frozen=True .*ready=True' 'the empty session stands still and can be joined' 20
foreach ($w in 'P1', 'P2') { [void](Ask $w 'route hold off'); Wait-World $w 'Admitted' "$w comes in again" 60 }; Playing 'the world goes on' 15; Both-Free
Check 'the window closes in an empty session: both can come in again' ((Links) -match "part1=True .*part2=True .*$runs") (Since $n 'S11: a player is back')[0]

Start-Run 'the run'; Start-Sleep 2
$first = Try-Noah 'start room'
Check 'the run''s starting supply is not taken either' ([int](Get-Of $first.After 'gets refused (\d+)') -gt 0) "gets refused $(Get-Of $first.After 'gets refused (\d+)')"
$room = Enc-Rooms | Where-Object { $_ -match 'map=ma_0101_C_.*content=None .*clear=False' } | Select-Object -First 1
if (!$room) { throw 'There is no fight room in the first stage.' }
Jump-And-Follow (Field $room 'key')
$last = Try-Noah 'fight room'
$foes = [regex]::Matches($last.Targets, '_E\(Clone\)').Count; Check 'there were enemies to try it on' ($foes -gt 0) "$foes enemies"
$found = $null
foreach ($r in @(Enc-Rooms | Where-Object { $_ -match 'content=(Treasure|Alchemy|Crystal|Shop)|mh=True' })) { Jump-And-Follow (Field $r 'key'); if ((Noah 'targets') -match '\bitem ') { $found = Try-Noah 'room with an item'; break } }
Check 'there was an item to try it on' ($null -ne $found) $(if ($found) { Get-Of $found.Targets '(item [^\]]+\])' } else { 'none in this stage' })
$w1 = Walks 'P1' 1; $w2 = Walks 'P2' 1
Check 'both players play on meanwhile' ((Links) -match "part1=True .*part2=True .*$runs" -and $w1 -gt .3 -and $w2 -gt .3) "P1 walked $w1, P2 $w2 on the server"

Mark; Tutorial 'open known'; [void](Wait-Log 'Closing a verified prompt nobody is there to answer: TutorialMenu' 30 'the known window' $n); Playing 'the known window is closed' 30
Check 'a window of the game''s own is closed, nobody is asked' (!(Since $n 'Status paused|does not know') -and (Link 'P1') -match 'waits=nothing ' -and (Link 'P2') -match 'waits=nothing ') (Since $n 'Closing a verified prompt')[0]

Try-Unknown 'the run'; Close-Unknown 'the run'
$slotFile = Join-Path $current 'SaveData00.sav'; $kept = (Get-FileHash -LiteralPath $slotFile).Hash
Try-Unknown 'the run again'; $t2 = @(Said 'P2').Count
Press (Wait-Id $main 'StopHosting') 'Stop Hosting'; $text = Answer-Box 'Stop Hosting' 'Yes'; $b = Tell 'P2' $t2 'The host has stopped hosting'
Wait-Ended 'the server to stop' 60
Check 'P1 can end hosting there; the checkpoint stays' ($text -match 'a menu the server does not know' -and (Get-FileHash -LiteralPath $slotFile).Hash -eq $kept) "P2 read '$b'"
Keep-ServerLog 'decide'; Back-ToLobby
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
