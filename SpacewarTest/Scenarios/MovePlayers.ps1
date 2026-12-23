# The Move part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 09 (D5, D7): each player moves their own Noah; the other game and the server show it there. Alone, together, over a
# slow and lossy link, in town and in the run's first room. Commands for the other player's character are refused.
. "$PSScriptRoot\TwoGames.ps1"
$drivers = @{ P1 = "$testRoot\SpacewarTest\GameDriver"; P2 = "$guestRoot\SpacewarTest\GameDriver"; server = "$serverCopy\SpacewarTest\GameDriver" }
function Window([string]$who) { (Get-Process -Id $(if ($who -eq 'P1') { @(Games)[0].ProcessId } else { $p2.Id })).MainWindowHandle }
function Send-Driver([string]$who, [string]$command) {
    $file = Join-Path $drivers[$who] 'command.txt'
    $until = (Get-Date).AddSeconds(5); while ((Test-Path -LiteralPath $file) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 20 }
    [IO.File]::WriteAllText("$file.tmp", $command); Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
}
function Moves([string]$who) {
    if ($who -ne 'server') { return Ask $who 'move status' '^move: ' }
    [void](Driver 'move status' 'move: server'); $r = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'move: server' })[-1] -replace '^\S+ ', ''; Step $r; return $r
}
function Spot([string]$text) { $v = $text -split ','; [pscustomobject]@{ X = [double]::Parse($v[0], [cultureinfo]::InvariantCulture); Y = [double]::Parse($v[1], [cultureinfo]::InvariantCulture); Way = $v[2]; Text = $text } }
function Near([string]$a, [string]$b, [double]$within = .06) { if ($a -eq 'none' -or $b -eq 'none' -or !$a -or !$b) { return $false }; $x = Spot $a; $y = Spot $b; [Math]::Abs($x.X - $y.X) -le $within -and [Math]::Abs($x.Y - $y.Y) -le $within -and $x.Way -eq $y.Way }
# At rest: each Noah stands at the same place, facing the same way, in its own game, in the other game and on the server.
function Compare-Rest([string]$what) {
    $a = Moves 'P1'; $b = Moves 'P2'; $c = Moves 'server'
    $script:p1 = Field $a 'own'; $script:p2At = Field $b 'own'
    $same = (Near $p1 (Field $b 'other')) -and (Near $p1 (Field $c 'p1')) -and (Near $p2At (Field $a 'other')) -and (Near $p2At (Field $c 'p2'))
    $count = (Field $a 'noahs') -eq '2' -and (Field $b 'noahs') -eq '2' -and (Field $c 'noahs') -eq '3'
    Check "$what`: all three agree at rest" ($same -and $count -and (Field $a 'testkeys') -eq '0' -and (Field $b 'testkeys') -eq '0') "P1 at $p1; P2 at $p2At; Noahs in P1's game $(Field $a 'noahs'), P2's $(Field $b 'noahs'), the server $(Field $c 'noahs') with its own"
}
# The ways a Noah faced, one after the other.
function Turns([string]$who, [int]$column) { $last = $null; $all = foreach ($l in [IO.File]::ReadAllLines((Join-Path $drivers[$who] 'moves.log'))) { $w = ($l -split ' ')[$column]; if ($w -ne 'none') { $x = ($w -split ',')[2]; if ($x -ne $last) { $last = $x; $x } } }; $all -join '>' }
function Read-Track([string]$who, [int]$column) {
    foreach ($l in [IO.File]::ReadAllLines((Join-Path $drivers[$who] 'moves.log'))) { $w = $l -split ' '; if ($w[$column] -ne 'none') { $s = $w[$column] -split ','; , @([long]$w[0], [double]::Parse($s[0], [cultureinfo]::InvariantCulture), [double]::Parse($s[1], [cultureinfo]::InvariantCulture)) } }
}
Add-Type -TypeDefinition @'
public static class Path9 {
    // How far each shown position lies from the way really taken in the last seconds, and how late the whole looks.
    public static double[] Compare(double[][] real, double[][] shown, double back) {
        double worst = 0, lag = 0, best = double.MaxValue, step = 0;
        foreach (var s in shown) {
            if (s[0] - back < real[0][0]) continue;
            double near = double.MaxValue;
            for (int i = 1; i < real.Length; i++) {
                if (real[i][0] < s[0] - back || real[i - 1][0] > s[0] + 50) continue;
                double dx = real[i][1] - real[i-1][1], dy = real[i][2] - real[i-1][2], l = dx*dx + dy*dy;
                double t = l == 0 ? 0 : System.Math.Max(0, System.Math.Min(1, ((s[1]-real[i-1][1])*dx + (s[2]-real[i-1][2])*dy) / l));
                double ex = s[1] - real[i-1][1] - t*dx, ey = s[2] - real[i-1][2] - t*dy;
                near = System.Math.Min(near, System.Math.Sqrt(ex*ex + ey*ey));
            }
            if (near < double.MaxValue) worst = System.Math.Max(worst, near);
        }
        for (int i = 1; i < shown.Length; i++) step = System.Math.Max(step, System.Math.Abs(shown[i][1] - shown[i-1][1]) / System.Math.Max(1, (shown[i][0] - shown[i-1][0]) / 16.7));
        for (double d = 0; d <= back; d += 10) {
            double sum = 0; int n = 0, k = 0;
            foreach (var s in shown) { double t = s[0] - d; if (t < real[0][0]) continue; while (k + 1 < real.Length && real[k+1][0] <= t) k++; sum += System.Math.Abs(s[1] - real[k][1]); n++; }
            if (n > 0 && sum / n < best) { best = sum / n; lag = d; }
        }
        return new[] { worst, lag, best, step };
    }
}
'@
# Runs the given steps in both games while all three processes write down where every Noah is, frame by frame.
function Play([string]$tag, [string]$p1Steps, [string]$p2Steps, [int]$seconds, [double]$back = 1000) {
    foreach ($w in 'P1', 'P2', 'server') { Send-Driver $w "move track $seconds" }
    Start-Sleep -Milliseconds 1200
    if ($p1Steps) { Send-Driver 'P1' "seq $p1Steps" }; if ($p2Steps) { Send-Driver 'P2' "seq $p2Steps" }
    Start-Sleep -Milliseconds 900; Save-Picture (Window 'P1') "$tag-p1"; Save-Picture (Window 'P2') "$tag-p2"
    foreach ($w in 'P1', 'P2', 'server') {
        $f = Join-Path $drivers[$w] 'moves.log'
        [void](Wait-ServerCondition -Context $ctx -Description "$tag`: the track of $w" -Seconds ($seconds + 20) -Condition { if (Test-Path -LiteralPath $f) { return $true }; return $null })
        Start-Sleep -Milliseconds 200; Copy-Item -LiteralPath $f -Destination (Join-Path $ctx.EvidenceDir "track-$tag-$w.log")
    }
    $script:track = @{}
    foreach ($n in 1, 2) {
        $own = "P$n"; $o = "P$(3 - $n)"
        $real = [double[][]]@(Read-Track $own 1)
        $far = ($real | ForEach-Object { $_[1] } | Measure-Object -Minimum -Maximum); $moved = $far.Maximum - $far.Minimum
        $line = "$own moved over $($moved.ToString('F2'))"
        foreach ($v in @($o, 2), @('server', $n)) {
            $shown = [double[][]]@(Read-Track $v[0] $v[1])
            $r = [Path9]::Compare($real, $shown, $back)
            $track["$own-$($v[0])"] = $r
            if ((Turns $v[0] $v[1]) -ne (Turns $own 1)) { $track["$own-turns"] = "faced $(Turns $own 1), in $($v[0]) $(Turns $v[0] $v[1])" }
            $line += "; in $($v[0]): off its way by at most $($r[0].ToString('F2')), $($r[1]) ms behind, longest step $($r[3].ToString('F2'))"
        }
        $track["$own-moved"] = $moved; Step "$tag`: $line"
    }
}
function On-Track([string]$who, [double]$within = .35) { $o = "P$(3 - [int]$who.Substring(1))"; $track["$who-$o"][0] -le $within -and $track["$who-server"][0] -le $within -and !$track["$who-turns"] }
function Text([string]$who) { $o = "P$(3 - [int]$who.Substring(1))"; "$who moved over $($track["$who-moved"].ToString('F1')); off its way at most $($track["$who-$o"][0].ToString('F2')) in $o's game and $($track["$who-server"][0].ToString('F2')) on the server; $($track["$who-$o"][1]) ms behind; $(if ($track["$who-turns"]) { $track["$who-turns"] } else { "faced $(Turns $who 1) in all three" })" }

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
