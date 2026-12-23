# Shared by MovePlayers.ps1 (step 09) and PartyViews.ps1 (step 10): driver commands to all three processes and the comparison of movement.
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

