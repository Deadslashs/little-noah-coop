# The Empty part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 15 (S11, S51): an empty session is one without a connected player. It stands still and its time runs.
#   town      both links fail together, then one after the other; players come back within the ten seconds and later
#   run       a connected player who waits keeps the session going though nobody takes part; without it the time runs,
#             a player's return stops it, and at the real 15-minute limit the server saves and stops
#   resumed   unlimited waiting never stops; and the limit also counts while a menu nobody can answer is open
# Waiting out 15 minutes is spared: the driver makes the empty session older. The limit itself is the server's own.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }
function Now { $script:ls = Links; return $ls }
function Age([int]$seconds) { [void](Driver "link age $seconds" 'link: the empty session is'); [void](Now) }
function Left { $v = Field $ls 'left'; if ($v -match '^-?\d+$') { [int]$v } else { $v } }
# Of the game's clocks only those of the screen (HUD, menus) may go on in a pause, as in a player's own.
$stands = 'empty=True frozen=True state=Menu dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))\S* ready=True'
$runs = 'empty=False frozen=False state=Main dt=(?!0\.0000)\S+ .*ready=True left=none'
function Drop([string[]]$who, [string]$how) { $script:n = @(ServerLog).Count; foreach ($w in $who) { Send-Driver $w "link cut $how" } }
# The moment the last link was found lost, and the moment the empty session began.
function Began {
    $new = @(ServerLog | Select-Object -Skip $n)
    $lost = @($new | Where-Object { $_ -match 'Links: the link to P\d is lost|Slots: P\d left' })[-1]; $empty = @($new | Where-Object { $_ -match 'S11: the last player left' })
    $script:gap = if ($empty.Count -eq 1) { [Math]::Abs(((When $empty[0]) - (When $lost)).TotalSeconds) } else { 99 }
    $still = @($new | Where-Object { $_ -match 'S11: play is frozen' }); $script:stood = if ($still.Count) { ((When $still[0]) - (When $lost)).TotalSeconds } else { 99 }
    return "the time began $($gap.ToString('F2')) s after the last link was lost, the world stood still after $($stood.ToString('F1')) s"
}

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
$first = @(ServerLog | Where-Object { $_ -match 'S11:|Z Session: ' } | ForEach-Object { $_ -replace '^\S+ ', '' })
Check 'waiting for the first player is no empty session' ($first[0] -match 'a player connected; the empty-session timeout \(15 min\) applies from now on' -and !($first -match 'the session is empty')) $first[0]
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 3
Check 'with both players the world runs and no time does' ((Now) -match "connected=2 $runs") $ls
$server = @(Servers)[0].ProcessId

# ---- Town: both links fail at once and come back within the ten seconds ----
Drop 'P1', 'P2' '10'
Wait-Links "connected=0 $stands" 'nobody is connected and the world stands still' 12
$how = Began; $lost = $ls -match 'lost1=True|lost2=True'
Check 'the time starts with the loss of the last link, while the links are still being tried' ($gap -lt .3 -and $lost -and !(Since $n 'did not come back within')) $how
Check 'the world really stands still, and the server can still be reached' ($stood -lt 2.5 -and $ls -match $stands -and (Left) -gt 885) $ls
Launcher-Says 'the launcher shows the empty session' 'P2: connection lost' 'launcher-empty'
$text = Wait-Status $main 'play frozen' 10 'the frozen session'; Check 'and when it ends' ($text -match 'Session empty: play frozen, waiting for players \(stops cleanly in 1[45]\.\d min\)') (($text -split "`r?`n")[0])
Wait-Links "part1=True .*part2=True .*connected=2 $runs" 'both are back and the world runs' 20
Check 'both players back in time: the time is stopped and play goes on' ((Since $n 'S11: a player is back after').Count -eq 1 -and (Since $n 'S11: play resumes').Count -eq 1) (Since $n 'S11: a player is back')[0]
Start-Sleep 2; $a = Moves 'server'; Send-Driver 'P1' 'seq -1 0 600; 0 0 300'; Send-Driver 'P2' 'seq 1 0 600; 0 0 300'; Start-Sleep 3; $b = Moves 'server'
Check 'both move in the world again' ([Math]::Abs((Spot (Field $a 'p1')).X - (Spot (Field $b 'p1')).X) -gt .6 -and [Math]::Abs((Spot (Field $a 'p2')).X - (Spot (Field $b 'p2')).X) -gt .6) "P1 $(Field $a 'p1') -> $(Field $b 'p1'); P2 $(Field $a 'p2') -> $(Field $b 'p2')"

# ---- Town: one link after the other ----
Drop 'P1' 'on'
Wait-Links "lost1=True .*connected=1 $runs" 'P1''s link is lost, P2 is still there' 10
Wait-Links "attached1=False .*connected=1 $runs" 'P1''s link is given up' 16
Check 'one lost player starts nothing' (!(Since $n 'S11:')) (Since $n 'Session: ')[-1]
Drop 'P2' '10'
Wait-Links "connected=0 $stands" 'P2''s link is lost too' 12
$how = Began; Check 'the time starts with the second loss, not the first' ($gap -lt .3 -and (Left) -gt 885) $how
Wait-Links "part2=True .*connected=1 $runs" 'P2 is back' 16
Check 'one player back is enough' ((Since $n 'S11: a player is back after').Count -eq 1) (Since $n 'Session: ')[-1]
[void](Link 'P1' 'link join'); Wait-World 'P1' 'Admitted' 'P1 connects anew' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 3
[void](Ask 'P2' 'route again'); Start-Sleep 2; Wait-World 'P2' 'Admitted' 'P2 is in' 60; Wait-Slots $bothIn 'both players'   # its ticket is the newest of the shared account again

# ---- A run: nobody takes part, but one player is connected ----
Start-Run 'the run'
Drop 'P2' '8'
Wait-Links 'waiting2=True .*connected=2' 'P2 is back and waits' 20
Drop 'P1' 'on'
Wait-Links 'part1=False .*lost1=True .*part2=False waiting2=True .*connected=1' 'P1''s link is lost, P2 waits' 10
$from = Get-Date; $all = while (((Get-Date) - $from).TotalSeconds -lt 20) { Now; Start-Sleep 2 }
Check 'a connected player who waits keeps the session from being empty' (!(@($all) -notmatch "part1=False .*part2=False waiting2=True .*connected=1 $runs").Count -and !(Since $n 'S11:')) (Since $n 'Session: ')[-1]
Check 'connected, taking part and reserved are told apart' ((Since $n 'Session: inactive; connected 1 \(P2\), taking part 0, places reserved 2 \(P1 P2\)').Count -eq 1) 'nobody plays, one waits, both places are kept'

# ---- The waiting player goes too ----
Drop 'P2' 'on'
Wait-Links "kept1=True .*kept2=True .*connected=0 $stands" 'nobody is connected in the run' 12
$how = Began; Check 'without the waiting player the time starts in the run too' ($gap -lt .3 -and $stood -lt 2.5) "$how; $((Since $n 'Session: ')[-1])"
Wait-Links "attached1=False .*attached2=False .*connected=0 $stands" 'both links are given up' 16
Check 'giving the links up changes nothing' ((Since $n 'S11: the last player left').Count -eq 1) "$(Left) s are left"
Age 840; $l = Left
[void](Link 'P1' 'link join')
Wait-Links "part1=False waiting1=True .*connected=1 $runs" 'P1 connected anew and waits' 60
Check 'a player who comes back with a minute left stops the time' ($l -gt 20 -and $l -lt 60 -and @(Servers)[0].ProcessId -eq $server) "$l s were left; $((Since $n 'S11: a player is back')[0])"

# ---- The limit ----
Exit-Game 'P1' 'p1-first'
Wait-Links "connected=0 $stands" 'P1 closed its game' 10
Check 'the time starts anew' ((Left) -gt 885) "$(Left) s are left"
$n2 = @(ServerLog).Count; [void](Driver 'link age 893' 'link: the empty session is')
Wait-Ended 'the server to stop at the limit' 90
$l = @(ServerLog | Select-Object -Skip $n2 | ForEach-Object { $_ -replace '^\S+ ', '' })
Check 'at the limit the server saves and stops by itself' ($l -match 'S11: the empty session timed out after 15 min' -and $l -match 'Save & Quit: the game''s save is verified and kept' -and !($l -match 'asked to stop')) (@($l -match 'verified and kept')[0])
$s = Wait-Status $main 'Hosting has ended' 30 'the end'; Check 'the launcher tells P1 why, and nothing restarts' ($s -match 'timed out' -and @(Servers).Count -eq 0 -and @(Watchdogs).Count -eq 0) ($s -replace "`r?`n", ' | ')
Keep-ServerLog 'limit'; Back-ToLobby
if (!$p2.HasExited) { [void]$p2.CloseMainWindow(); [void]$p2.WaitForExit(20000) }

# ---- Resumed, with unlimited waiting ----
[IO.File]::WriteAllText($configFile, ((Get-Content -LiteralPath $configFile -Raw) -replace 'emptyTimeout=15', 'emptyTimeout=unlimited'))
$n = @(ServerLog).Count; Host-Slot 'resume'
Check 'the saved session is there to resume' ($recovery -match 'Breezy|stg_|run|Run') ($recovery -replace "`r?`n", ' | ')
Wait-Game 'p1-resumed'
if (@(ServerLog).Count -lt $n) { $n = 0 }   # a new hosting may begin a new log
Wait-Links "waiting1=True .*connected=1 empty=False frozen=False state=Main" 'P1 waits in the resumed run' 90
Exit-Game 'P1' 'p1-second'
Wait-Links "connected=0 $stands" 'P1 closed its game' 10
Age 360000; Start-Sleep 15
Check 'unlimited waiting does not end after 100 hours' ((Now) -match "$stands left=unlimited" -and @(Servers).Count -eq 1 -and !(Since $n 'timed out')) (Since $n 'S11: the last player left')[0]
Open-P1 'p1-third'
Wait-Links "waiting1=True .*connected=1 empty=False frozen=False state=Main" 'P1 is back' 60
# A menu the server does not know stands open: play is never free, so it cannot be frozen, and nobody is there to answer.
[void](Driver 'link menu' 'link: opened'); [void](Wait-Log 'Play is waiting in a menu the server does not know' 15 'the unknown menu' $n)
Exit-Game 'P1' 'p1-third'
[void](Wait-Log 'S11: the last player left' 10 'P1 closed its game' $n); [void](Driver 'link limit 900' 'link: the limit')
Start-Sleep 5; Check 'an unknown menu is left alone until the limit' ((Now) -match 'empty=True frozen=False state=Menu' -and (Left) -gt 800) $ls
$n2 = @(ServerLog).Count; [void](Driver 'link age 899' 'link: the empty session is')
Wait-Ended 'the server to stop at the limit' 90
$l = @(ServerLog | Select-Object -Skip $n2 | ForEach-Object { $_ -replace '^\S+ ', '' })
Check 'the limit also counts while that menu is open' ($l -match 'did not become free' -and $l -match 'Stopping at the last valid checkpoint') (@($l -match 'last valid checkpoint')[0])
Keep-ServerLog 'menu'; [void](Wait-Status $main 'Hosting has ended' 30 'the end'); Back-ToLobby
# The status says "play frozen" only between the confirmed pause and its end (step 15 review).
function Early-Frozen([string[]]$lines) {
    $still = $false
    foreach ($l in $lines) {
        if ($l -match 'S11: play is frozen') { $still = $true } elseif ($l -match 'S11: (a player is back|play resumes|the pause is gone|the empty session timed out|P1 asked to stop)') { $still = $false }
        elseif (!$still -and $l -match 'Status \w+: .*play frozen') { $l -replace '^\S+ ', '' }
    }
}
$all = @(Get-ChildItem -LiteralPath $ctx.EvidenceDir -Filter 'server-*-menu.log' | Select-Object -First 1 | ForEach-Object { Get-Content -LiteralPath $_.FullName })
$early = @(Early-Frozen $all); $freezing = @($all -match 'Status \w+: Session empty: freezing play').Count; $frozenSaid = @($all -match 'Status \w+: Session empty: play frozen').Count
Check 'the status says that play is frozen only once it is' (!$early.Count -and $freezing -ge 1 -and $frozenSaid -ge 4) $(if ($early.Count) { "said $($early.Count) times too early: $($early[0])" } else { "freezing said $freezing times, frozen $frozenSaid times, never too early" })
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
