# The Party part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 10 (D7): what each player looks like in the other game: skin, size, animations, Lilliputs, HP and effects, in both
# directions, in town and in the run's first room. The recordings of both games are compared actor by actor and effect by effect.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Globalization; using System.Linq;
public static class Looks10 {
    class A { public long T; public string Clip; public double X, Y; public string Way; public bool On; }
    static double N(string s) { return double.Parse(s, CultureInfo.InvariantCulture); }
    static List<A> Read(string[] log, string kind, int actor) {
        var all = new List<A>();
        foreach (var l in log) { if (!l.StartsWith(kind + " ")) continue; var w = l.Split(' '); if (w.Length <= actor + 2) continue;
            var p = w[actor + 2].Split('|'); var a = new A { T = long.Parse(w[1]), On = p.Length == 3 };
            if (a.On) { a.Clip = p[0]; var v = p[1].Split(','); a.X = N(v[0]); a.Y = N(v[1]); a.Way = p[2]; } all.Add(a); }
        return all;
    }
    // One actor: frames shown that match nothing its own game had in the last moments; clips of its own game that were never shown.
    public static string Actor(string[] own, string[] other, int actor, int back, double near, int least, out double bad, out int missed, out int clips) {
        var o = Read(own, "O", actor); var s = Read(other, "S", actor);
        bad = 1; missed = 99; clips = 0;
        if (o.Count < 100 || s.Count < 100) return "too few frames: " + o.Count + ", " + s.Count;
        long from = Math.Max(o[0].T, s[0].T) + back, to = Math.Min(o[o.Count-1].T, s[s.Count-1].T) - 100; int wrong = 0, n = 0, k = 0; string first = "";
        foreach (var f in s) {
            if (f.T < from || f.T > to) continue; n++;
            while (o[k].T < f.T - back) k++;
            bool ok = false;
            for (int i = k; !ok && i < o.Count && o[i].T <= f.T + 50; i++) ok = o[i].On == f.On && (!f.On || o[i].Clip == f.Clip && o[i].Way == f.Way && Math.Abs(o[i].X - f.X) < near && Math.Abs(o[i].Y - f.Y) < near);
            if (!ok) { wrong++; if (first == "") first = " (first: " + (f.On ? f.Clip + " at " + f.X + "," + f.Y + " " + f.Way : "hidden") + ")"; }
        }
        var lost = new List<string>(); missed = 0; var names = new HashSet<string>();
        for (int i = 0; i < o.Count; ) {
            int j = i; while (j + 1 < o.Count && o[j+1].On == o[i].On && o[j+1].Clip == o[i].Clip) j++;
            if (o[i].On && o[i].T > from && o[j].T < to - back && o[j].T - o[i].T >= least) { clips++; names.Add(o[i].Clip); if (!s.Any(f => f.On && f.Clip == o[i].Clip && f.T >= o[i].T - 50 && f.T <= o[j].T + back)) { missed++; lost.Add(o[i].Clip); } }
            i = j + 1;
        }
        bad = n == 0 ? 1 : (double)wrong / n;
        return n + " frames, " + (bad * 100).ToString("F1", CultureInfo.InvariantCulture) + "% unlike its own game" + first + ", " + clips + " clips [" + string.Join(" ", names) + "], not shown: " + (lost.Count == 0 ? "none" : string.Join(" ", lost));
    }
    // Thrown things: each flight of its own game must be flown in the other one, along the same way and as far.
    public static string Flights(string[] own, string[] other, bool everyOne, int back, out int flights, out int faults) {
        Func<string[], string, Dictionary<string, List<double[]>>> read = (log, kind) => log.Where(l => l.StartsWith("B ") && l.Split(' ')[2] == kind).Select(l => l.Split(' ')).GroupBy(w => w[3]).ToDictionary(g => g.Key, g => g.Select(w => new[] { N(w[1]), N(w[4].Split(',')[0]), N(w[4].Split(',')[1]) }).ToList());
        Func<List<double[]>, double> far = p => p.Max(q => Math.Sqrt(Math.Pow(q[1] - p[0][1], 2) + Math.Pow(q[2] - p[0][2], 2)));
        var a = read(own, "own"); var b = read(other, "shown"); double end = other.Where(l => l.StartsWith("S ")).Select(l => N(l.Split(' ')[1])).DefaultIfEmpty(0).Max() - back;
        flights = 0; var wrong = new List<string>(); double worst = 0;
        foreach (var f in a) {
            // A summon's glow is set to its place in one step: that is no flight, and the other game may only see it there.
            var o = f.Value; if (o.Count < 4 || o[o.Count-1][0] > end || far(o) < .3 || o.Select(q => q[1] + "," + q[2]).Distinct().Count() < 4) continue; flights++;
            List<double[]> s; if (!b.TryGetValue(f.Key, out s)) { if (everyOne) wrong.Add("not flown: " + f.Key); continue; }
            double off = 0;
            foreach (var p in s) { double near = 99; for (int i = 1; i < o.Count; i++) { double dx = o[i][1]-o[i-1][1], dy = o[i][2]-o[i-1][2], l = dx*dx+dy*dy, t = l == 0 ? 0 : Math.Max(0, Math.Min(1, ((p[1]-o[i-1][1])*dx+(p[2]-o[i-1][2])*dy)/l)); near = Math.Min(near, Math.Sqrt(Math.Pow(p[1]-o[i-1][1]-t*dx,2)+Math.Pow(p[2]-o[i-1][2]-t*dy,2))); } off = Math.Max(off, near); }
            worst = Math.Max(worst, off);
            if (off > .3 || everyOne && far(s) < .7 * far(o)) wrong.Add(f.Key + " flew " + far(s).ToString("F1", CultureInfo.InvariantCulture) + " of " + far(o).ToString("F1", CultureInfo.InvariantCulture) + ", off by " + off.ToString("F2", CultureInfo.InvariantCulture));
        }
        faults = wrong.Count;
        return flights + " thrown things flew, off their way by at most " + worst.ToString("F2", CultureInfo.InvariantCulture) + (wrong.Count == 0 ? "" : "; WRONG: " + string.Join("; ", wrong.Take(6)));
    }
    // Every beam must run between the same two points in both games. Its first two frames do not count: the game sets it after it began.
    public static string Beams(string[] own, string[] other, int back, out int beams, out int faults) {
        Func<string[], string, Dictionary<string, List<string[]>>> read = (log, kind) => log.Where(l => l.StartsWith("L ") && l.Split(' ')[2] == kind).Select(l => l.Split(' ')).GroupBy(w => w[3]).ToDictionary(g => g.Key, g => g.ToList());
        Func<string, string, double> apart = (p, q) => { var v = p.Split(','); var w = q.Split(','); return Math.Sqrt(Math.Pow(N(v[0]) - N(w[0]), 2) + Math.Pow(N(v[1]) - N(w[1]), 2)); };
        var a = read(own, "own"); var b = read(other, "shown"); double end = other.Where(l => l.StartsWith("S ")).Select(l => N(l.Split(' ')[1])).DefaultIfEmpty(0).Max() - back;
        beams = 0; var wrong = new List<string>(); double worst = 0;
        foreach (var f in a) {
            if (f.Value.Count < 6 || N(f.Value.Last()[1]) > end) continue; beams++;
            List<string[]> s; if (!b.TryGetValue(f.Key, out s) || s.Count < .5 * f.Value.Count) { wrong.Add(f.Value[0][6] + " on for " + f.Value.Count + " frames, shown " + (s == null ? 0 : s.Count)); continue; }
            double off = s.Skip(2).Max(y => f.Value.Min(x => Math.Max(apart(x[4], y[4]), apart(x[5], y[5])))); worst = Math.Max(worst, off);
            if (off > .3) wrong.Add(f.Value[0][6] + " from " + f.Value.Last()[4] + " to " + f.Value.Last()[5] + ", shown from " + s.Last()[4] + " to " + s.Last()[5]);
        }
        faults = wrong.Count;
        return beams + " beams, their ends at most " + worst.ToString("F2", CultureInfo.InvariantCulture) + " off" + (wrong.Count == 0 ? "" : "; WRONG: " + string.Join("; ", wrong.Take(6)));
    }
    static int Hash(string s) { uint c = 0xffffffff; foreach (char ch in s) { c ^= (byte)ch; for (int i = 0; i < 8; i++) c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1; } return (int)~c; }
    // The game uses its effect objects again: what an object is after its next beginning belongs to that next life.
    static List<List<string>> Lives(string[] log, string name, string kind) {
        var all = log.Where(l => l.StartsWith("G ")).Select(l => l.Split(' ')).ToList();
        var starts = all.GroupBy(w => w[3].Split('/')[0]).ToDictionary(g => g.Key, g => g.Select(w => int.Parse(w[3].Split('/')[1])).Distinct().ToList());
        return all.Where(w => { var id = w[3].Split('/'); int from = int.Parse(id[1]), at = from + int.Parse(w[4]); return w[2] == name && w[5] == kind && !starts[id[0]].Any(s => s > from && s <= at); }).GroupBy(w => w[3]).Select(g => g.Select(w => string.Join(" ", w)).ToList()).ToList(); }
    static double[] Turn(string e) { var v = e.Split(',').Select(x => N(x) * Math.PI / 360).ToArray(); double a = Math.Sin(v[0]), b = Math.Cos(v[0]), c = Math.Sin(v[1]), d = Math.Cos(v[1]), f = Math.Sin(v[2]), g = Math.Cos(v[2]);
        return new[] { a*d*g + b*c*f, b*c*g - a*d*f, b*d*f - a*c*g, b*d*g + a*c*f }; }
    static double Angle(string e, string f) { var p = Turn(e); var q = Turn(f); return 360 / Math.PI * Math.Acos(Math.Min(1, Math.Abs(p[0]*q[0] + p[1]*q[1] + p[2]*q[2] + p[3]*q[3]))); }
    static string Value(string line, string name) { foreach (var w in line.Split(' ')) if (w.StartsWith(name + "=")) return w.Substring(name.Length + 1); return ""; }
    // Every effect sent must be shown once, for the same actor and place; three frames on it must stand, turn and mirror as in its own game,
    // and what the shown animations made by themselves must be off.
    // The recordings neither begin nor end together: what was sent in the last $back ms before the other one ended does not count,
    // nor does what was shown until $back ms after the sender's own began: it may have been sent before that.
    public static string Effects(string[] own, string[] other, bool everyOne, bool alone, int back, out int sent, out int faults) {
        long end = other.Where(l => l.StartsWith("S ")).Select(l => long.Parse(l.Split(' ')[1])).DefaultIfEmpty(0).Max() - back;
        var e = own.Where(l => l.StartsWith("E ") && long.Parse(l.Split(' ')[1]) < end).Select(l => l.Split(' ')).ToList(); var late = own.Where(l => l.StartsWith("E ") && long.Parse(l.Split(' ')[1]) >= end).Select(l => l.Split(' ')).ToList(); var r = other.Where(l => l.StartsWith("R ")).Select(l => l.Split(' ')).ToList();
        long begin = own.Where(l => l.StartsWith("O ")).Select(l => long.Parse(l.Split(' ')[1])).DefaultIfEmpty(0).Min() + back;
        sent = e.Count; var wrong = new List<string>(); var left = new List<string[]>(r); int found = 0;
        foreach (var x in e) {
            int i = left.FindIndex(y => long.Parse(y[1]) >= long.Parse(x[1]) && (y[2] == x[2] || y[2] == Hash(x[2]).ToString()) && y[3] == x[3] && y[4] == x[4] && y[5] == x[5]);
            if (i < 0) { if (everyOne) wrong.Add("not shown " + x[2]); } else { left.RemoveAt(i); found++; }
        }
        foreach (var y in left) if (long.Parse(y[1]) >= begin && !late.Any(x => (y[2] == x[2] || y[2] == Hash(x[2]).ToString()) && y[5] == x[5])) wrong.Add("shown but not sent " + y[2]);
        var names = new HashSet<string>(e.Select(x => x[2]).Where(x => x.Contains("_Atk") || x.Contains("AtkWind"))); int compared = 0, off = 0; double far = 0;
        foreach (var name in names) {
            var a = Lives(own, name, "made"); var b = Lives(other, name, "shown");
            while (b.Count > a.Count) { int i = b.FindIndex(l => long.Parse(l[0].Split(' ')[1]) < begin); if (i < 0) break; b.RemoveAt(i); }
            foreach (var l in Lives(other, name, "made")) if (alone) { if (l.Any(x => x.Contains(" on=True") && int.Parse(x.Split(' ')[4]) >= 3)) wrong.Add("twice: " + name); else off++; }
            Func<List<string>, int> on = l => l.Count(x => x.Contains(" on=True"));
            a = a.Where(l => on(l) > 0).ToList(); b = b.Where(l => on(l) > 0).ToList();
            if (!everyOne) continue;
            // One that hit something within its first three frames may not be seen in the other game at all.
            if (b.Count > a.Count || b.Count < a.Count(l => on(l) > 3)) { wrong.Add(name + " stood " + a.Count + " times, shown " + b.Count); continue; }
            // Two recordings never have the same instants, and an animation is shown up to two frames late: from its third frame on
            // the shown effect must come to be what it was in its own game's first frames.
            // Several can begin at the same moment, in either order: each takes the nearest that is left.
            var free = new List<List<string>>(a);
            foreach (var one in b) {
                compared++; string x = one[0]; double best = 99; string like = ""; List<string> mate = null;
                foreach (var z in one.Where(l => l.Contains(" on=True")).Skip(on(one) > 2 ? 2 : 0)) foreach (var life in free) foreach (var y in life.Where(l => l.Contains(" on=True") && Value(l, "scale") == Value(z, "scale"))) {
                    var p = Value(z, "at").Split(','); var q = Value(y, "at").Split(','); double angle = Angle(Value(z, "turn"), Value(y, "turn"));
                    double d = Math.Max(Math.Max(Math.Abs(N(p[0]) - N(q[0])), Math.Abs(N(p[1]) - N(q[1]))), angle / 40); if (d < best) { best = d; like = y; x = z; mate = life; }
                }
                if (mate != null) free.Remove(mate);
                if (best < 99) far = Math.Max(far, best);
                if (best > .35) wrong.Add(name + ": " + x.Substring(x.IndexOf("at=")) + (like == "" ? ", its own size is " + Value(a[0][0], "scale") : ", nearest " + like.Substring(like.IndexOf("at="))));
            }
        }
        faults = wrong.Count;
        return sent + " sent, " + found + " shown at the same place; " + compared + " attack effects had the same place, turn, size and mirroring (at most " + far.ToString("F2", CultureInfo.InvariantCulture) + " apart); " + off + " made a second time by the shown animations, all switched off" + (wrong.Count == 0 ? "" : "; WRONG: " + string.Join("; ", wrong.Take(6)));
    }
}
'@
function Other([string]$who) { "P$(3 - [int]$who.Substring(1))" }
function Party([string]$who) {
    if ($who -ne 'server') { return Ask $who 'party status' '^party: ' }
    [void](Driver 'party status' 'party: server'); $r = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'party: server' })[-1] -replace '^\S+ ', ''; Step $r; return $r
}
# What the other game shows of $who is what $who's own game has. Returns what differs.
function Differences([string]$who, [string]$mine, [string]$others) {
    $count = @((Field $mine 'party').Trim('[', ']') -split ',' | Where-Object { $_ }).Count
    if ((Field $others 'othermodel') -ne "Pfb_$(Field $mine 'skin')(Clone)") { "model $(Field $others 'othermodel') for $(Field $mine 'skin')" }
    if ((Field $others 'otherheight') -ne (Field $mine 'height')) { "height $(Field $others 'otherheight') for $(Field $mine 'height')" }
    if ((Field $others 'otherhp') -ne (Field $mine 'hp')) { "HP $(Field $others 'otherhp') for $(Field $mine 'hp')" }
    if ((Field $others 'otherparty') -ne (Field $mine 'party') -or (Field $others 'made') -ne "$count") { "Lilliputs $(Field $others 'otherparty') ($(Field $others 'made') made) for $(Field $mine 'party')" }
    if ((Field $others 'colliders') -ne '0') { "$(Field $others 'colliders') colliders on" }
    if ((Field $others 'noahs') -ne '2') { "$(Field $others 'noahs') Noahs" }
}
function Share([string]$hp) { $v = $hp -split '/'; [double]$v[0] / [double]$v[1] }
# Both directions at once; waits a while, since a skin has to load.
function Compare-Looks([string]$what, [bool]$gauges = $false, [int]$seconds = 20) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        $a = Party 'P1'; $b = Party 'P2'
        $wrong = @(Differences 'P1' $a $b | ForEach-Object { "P1 in P2's game: $_" }) + @(Differences 'P2' $b $a | ForEach-Object { "P2 in P1's game: $_" })
        if ($gauges) { foreach ($g in @($a, $b), @($b, $a)) { $v = Field $g[1] 'gauge'; $r = 0.0; if (![double]::TryParse($v, 'Float', [cultureinfo]::InvariantCulture, [ref]$r) -or [Math]::Abs($r - (Share (Field $g[0] 'hp'))) -gt .03) { $wrong += "HP bar $v for $(Field $g[0] 'hp')" } } }
        if (!$wrong.Count) { break }; Start-Sleep 1
    } while ((Get-Date) -lt $until)
    $script:p1Now = $a; $script:p2Now = $b
    Check "$what`: each looks the same in both games" (!$wrong.Count) $(if ($wrong.Count) { $wrong -join '; ' } else { "P1 $(Field $a 'skin') HP $(Field $a 'hp') $(Field $a 'party'); P2 $(Field $b 'skin') HP $(Field $b 'hp') $(Field $b 'party')$(if ($gauges) { "; bars $(Field $b 'gauge') and $(Field $a 'gauge')" })" })
}
function Rings([string]$who) { $trace = Join-Path $drivers[$who] 'trace.log'; $n = @(Read-ServerLogLines -Path $trace).Count; [void](Ask $who 'party fx' '^party: fx done'); @(Read-ServerLogLines -Path $trace | Select-Object -Skip $n | Where-Object { $_ -match 'party: ring ' }) }
# $who plays the steps; both games record. Then every actor and effect of $who is compared with the other game.
function Watch([string]$tag, [string]$who, [string]$steps, [int]$seconds, [int]$actors, [int]$back = 350, [bool]$everyOne = $true, [int[]]$moments = @(250, 700, 1200), [string]$also = '', [switch]$short) {
    foreach ($w in 'P1', 'P2') { $f = Join-Path $drivers[$w] 'looks.log'; if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f } }
    foreach ($w in 'P1', 'P2') { [void](Ask $w "party track $seconds" '^party: tracking') }
    Start-Sleep -Milliseconds 800
    Send-Driver $who "seq $steps"; if ($also) { Send-Driver (Other $who) "seq $also" }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    foreach ($p in $moments) { while ($clock.ElapsedMilliseconds -lt $p) { Start-Sleep -Milliseconds 10 }; foreach ($w in 'P1', 'P2') { Save-Picture (Window $w) "$tag-$p-$w" } }
    $log = @{}
    foreach ($w in 'P1', 'P2') {
        $f = Join-Path $drivers[$w] 'looks.log'
        [void](Wait-ServerCondition -Context $ctx -Description "$tag`: the recording of $w" -Seconds ($seconds + 20) -Condition { if (Test-Path -LiteralPath $f) { return $true }; return $null })
        Start-Sleep -Milliseconds 300; Copy-Item -LiteralPath $f -Destination (Join-Path $ctx.EvidenceDir "looks-$tag-$w.log"); $log[$w] = [IO.File]::ReadAllLines($f)
    }
    foreach ($one in @($who) + @(if ($also) { Other $who })) {
        $o = Other $one; $all = 0; $lines = @(); $faulty = $false
        foreach ($i in 0..$actors) {
            $bad = 0.0; $missed = 0; $clips = 0
            $text = [Looks10]::Actor($log[$one], $log[$o], $i, $back, .45, 120, [ref]$bad, [ref]$missed, [ref]$clips); $all += $clips
            if ($short) { Step "$tag`: $one actor $i`: $text"; if ($bad -gt .03 -or $missed) { $faulty = $true; $lines += "actor $i $text" }; continue }
            Check "$tag`: $one's $(if ($i) { "Lilliput $i" } else { 'own character' }) moves in $o's game as in its own" ($bad -le .03 -and $missed -eq 0) $text
        }
        $sent = 0; $faults = 0; $text = [Looks10]::Effects($log[$one], $log[$o], $everyOne, !$also, $back, [ref]$sent, [ref]$faults)
        if ($short) {
            Step "$tag`: effects: $text"; if ($faults -or !$sent) { $faulty = $true; $lines += $text }
            $flights = 0; $faults = 0; $thrown = [Looks10]::Flights($log[$one], $log[$o], $everyOne, $back, [ref]$flights, [ref]$faults)
            if ($flights) { Step "$tag`: $thrown" }; if ($faults) { $faulty = $true; $lines += $thrown }
            $beams = 0; $faults = 0; $beam = [Looks10]::Beams($log[$one], $log[$o], $back, [ref]$beams, [ref]$faults)
            if ($beams) { Step "$tag`: $beam" }; if ($faults -or !$beams -and $beamer) { $faulty = $true; $lines += $beam }
            Check "$tag`: $one looks the same in $o's game" (!$faulty) $(if ($faulty) { $lines -join ' | ' } else { "$($actors + 1) actors, $all animations, $sent effects, $flights thrown things" })
            continue
        }
        Check "$tag`: $one's effects in $o's game" ($sent -gt 0 -and $faults -eq 0) $text
        $flights = 0; $faults = 0; $text = [Looks10]::Flights($log[$one], $log[$o], $everyOne, $back, [ref]$flights, [ref]$faults)
        if ($flights) { Check "$tag`: what $one throws flies the same way in $o's game" ($faults -eq 0) $text }
    }
}

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'
Start-Sleep 5

# ---- In town: skins ----
[void](Ask 'P1' 'party name Mira' '^party: name'); [void](Ask 'P2' 'party name A Friend With a Very Long Steam Name' '^party: name')
Compare-Looks 'on arrival'
Send-Driver 'P1' 'skin skin02'; Send-Driver 'P2' 'skin skinz'; Start-Sleep 5
Compare-Looks 'P1 changed to Noa3, P2 to Zipper'
Check 'the two wear different skins now' ((Field $p1Now 'skin') -eq 'ChrNoa3' -and (Field $p2Now 'skin') -eq 'ChrZip1') "$(Field $p1Now 'skin') and $(Field $p2Now 'skin')"
$r1 = @(Rings 'P1'); $r2 = @(Rings 'P2')
Check 'Zipper has one halo in each game' ($r1.Count -eq 1 -and $r2.Count -eq 1 -and $r1[0] -match 'shown=True active=True' -and $r2[0] -match 'shown=False active=True' -and [regex]::Match($r1[0], ' scale=(\S+)').Value -eq [regex]::Match($r2[0], ' scale=(\S+)').Value) "P1's game: $($r1 -replace '^\S+ party: '); P2's: $($r2 -replace '^\S+ party: ')"
$s = Party 'server'
Check 'the server knows both looks' ((Field $s 'p1') -match '^\[skin02_' -and (Field $s 'p2') -match '^\[skinz_' -and (Field $s 'hp1') -eq (Field $p1Now 'hp') -and (Field $s 'hp2') -eq (Field $p2Now 'hp')) $s
Watch 'town' 'P1' '-1 0 500; 0 0 200; 1 0 400 A; 1 0 300' 5 0 -also '1 0 400; 0 0 200; -1 0 500 A'
foreach ($w in 'P1', 'P2') { Save-Picture (Window $w) "town-$w" }
Send-Driver 'P2' 'skin skin00'; Start-Sleep 5
Compare-Looks 'P2 changed back to Noah'
Check 'Zipper''s halo went with it' (!@(Rings 'P1').Count -and !@(Rings 'P2').Count) 'no halo is left in either game'
Send-Driver 'P2' 'skin skinz'; Start-Sleep 5
Compare-Looks 'P2 changed to Zipper again'

# ---- Looks that are not one's own ----
foreach ($w in 'P1', 'P2') { [void](Ask $w 'party forge' '^party: forged') }
Start-Sleep 2
$t = Party 'server'
$forged = foreach ($i in 1, 2) { (Field $t "refused$i") }
Check 'forged looks are refused' (@($forged | Where-Object { ([regex]::Matches($_, ':(\d+)') | ForEach-Object { [int]$_.Groups[1].Value } | Measure-Object -Sum).Sum -eq 7 }).Count -eq 2 -and (Field $t 'p1') -eq (Field $s 'p1') -and (Field $t 'p2') -eq (Field $s 'p2')) "from P1 $($forged[0]), from P2 $($forged[1])"
Compare-Looks 'after the forged looks'

# ---- In the run: HP, Lilliputs, attacks and effects ----
function Own-Saves { foreach ($d in $saves, $guestSaves) { (Get-FileHash -LiteralPath (Join-Path $d 'SaveData00.sav')).Hash.Substring(0, 12) } }
$townSaves = Own-Saves
$n = @(ServerLog).Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
$there = Field (Moves 'server') 'place'
foreach ($w in 'P1', 'P2') { [void](Wait-ServerCondition -Context $ctx -Description "$w is in the run's room, free to move, and sees the other" -Seconds 120 -Condition { $m = Moves $w; if ((Field $m 'place') -eq $there -and (Field $m 'free') -eq 'True' -and (Field $m 'other') -ne 'none') { return $true }; Start-Sleep 1; return $null }) }
Start-Sleep 2
Compare-Looks 'in the run' $true
[void](Ask 'P1' 'party hp 40' '^party: hp'); [void](Ask 'P2' 'party hp 15' '^party: hp'); Start-Sleep 1
Compare-Looks 'both are hurt' $true 6
Check 'the bars show the loss' ((Field $p2Now 'gauge') -eq '0.40' -and (Field $p1Now 'gauge') -eq '0.20') "P1 40/100 as $(Field $p2Now 'gauge'), P2 15/75 as $(Field $p1Now 'gauge')"
foreach ($w in 'P1', 'P2') { Save-Picture (Window $w) "hurt-$w" }

# Both take the summon stone, each in its own game; meanwhile the other stays on screen.
$seen = @((Read-Shared $gameLogs['mod.log']) -split "`n").Count
foreach ($w in 'P1', 'P2') {
    $until = (Get-Date).AddSeconds(40)
    do { $m = Moves $w; if ((Field $m 'state') -eq 'Get') { Send-Driver $w 'seq 0 0 200 A; 0 0 600' } elseif ((Field $m 'free') -eq 'True') { if ([double]((Field $m 'own') -split ',')[0] -lt .5) { Send-Driver $w 'seq 1 0 400' } }; Start-Sleep -Milliseconds 900; $p = Party $w } while (((Field $p 'party') -eq '[]' -or (Field $p 'free') -ne 'True') -and (Get-Date) -lt $until)
}
Compare-Looks 'with Lilliputs' $true
Check 'both have Lilliputs' ((Field $p1Now 'party') -match ',' -and (Field $p2Now 'party') -match ',') "P1 $(Field $p1Now 'party'), P2 $(Field $p2Now 'party')"
Check 'nobody vanished while a stone was taken' (!@((Read-Shared $gameLogs['mod.log']) -split "`n" | Select-Object -Skip $seen | Where-Object { $_ -match 'is not shown' }).Count) 'P2 stayed on P1''s screen throughout'

$combo = '0 0 150 X; 0 0 300; 0 0 150 X; 0 0 300; 0 0 150 X; 0 0 1800; -1 0 200; 0 0 300; 0 0 150 X; 0 0 300; 0 0 150 X; 0 0 300; 0 0 150 X'
# As if the shown actors had been drawn before their animations were loaded, which now and then happens by itself.
foreach ($w in 'P1', 'P2') { [void](Ask $w 'party unread' '^party: unread') }
# What is on in a game now, by name. Nothing the other player made may still be on once it is off in the other player's own game.
function Effects-On([string]$who) { $n = @{}; ((Ask $who 'party left' '^party: left') -replace '^party: left ?') -split ' ' | Where-Object { $_ } | ForEach-Object { $n[$_] = 1 + [int]$n[$_] }; return $n }
function Check-Left([string]$tag, [string]$who) {
    $until = (Get-Date).AddSeconds(6)
    do {
        $o = Effects-On $(if ($who -eq 'P1') { 'P2' } else { 'P1' }); $m = Effects-On $who; $had = $still[$who]
        $left = @($m.Keys | Where-Object { $m[$_] -gt [Math]::Max([int]$had[$_], [int]$o[$_]) } | Sort-Object)
    } while ($left.Count -and (Get-Date) -lt $until)
    Check "$tag`: nothing is left on in $who's game" (!$left.Count) $(if ($left.Count) { "still on: $($left -join ', ')" } else { "$(@($m.Keys).Count) kinds of effect on, all there before or on in the other game too" })
}
$still = @{ P1 = Effects-On 'P1'; P2 = Effects-On 'P2' }
$some = @("$env:NOAH_PARTY_GROUPS" -split ',' | Where-Object { $_ })   # to try single groups of Lilliputs only, such as 4,5
if (!$some.Count) {
Watch 'attack-p1' 'P1' $combo 10 3
Check-Left 'attack-p1' 'P2'
# The starting Lilliputs are drawn at random. Two more make sure of the odd cases in every run: one throws things, and the
# other's effect names a bone that is not there.
foreach ($l in 'sm_ChrTrp0', 'sm_ChrLio0') { [void](Ask 'P2' "party give $l" '^party: give'); Start-Sleep 3 }
Compare-Looks 'with two more Lilliputs' $true
Check 'the new Lilliputs are in both games' ((Field $p2Now 'party') -match 'sm_ChrTrp0' -and (Field $p2Now 'party') -match 'sm_ChrLio0' -and (Field $p1Now 'otherparty') -eq (Field $p2Now 'party')) "P2 $(Field $p2Now 'party')"
$count = @((Field $p2Now 'party') -split ',').Count
$hit5 = (@('0 0 150 X') * 5) -join '; 0 0 300; '
Watch 'attack-p2' 'P2' "$hit5; 0 0 1800; -1 0 200; 0 0 300; $hit5" 13 $count
Check-Left 'attack-p2' 'P1'
Watch 'attack-both' 'P1' '1 0 200; 0 0 150 X; 0 0 300; 0 0 150 X; 0 0 300; 0 0 150 X; 0 0 300; 1 0 200 A; 0 0 150 X' 8 3 -also '-1 0 300; 0 0 150 X; 0 0 300; 0 0 150 X; 0 0 300; 0 0 150 X' -moments 500, 900, 1400
foreach ($w in 'P1', 'P2') { [void](Ask $w 'move slow 100 40 5' '^move: ') }; Start-Sleep 3
Watch 'attack-slow' 'P1' $combo 11 3 1200 $false
$p = Party 'P2'
Check 'over a slow link no effect goes on for ever' ((Field $p 'looping') -eq '0') "still going in P2's game: $(Field $p 'looping')"
Check-Left 'attack-slow' 'P2'
foreach ($w in 'P1', 'P2') { [void](Ask $w 'move slow off' '^move: ') }; Start-Sleep 2
}

# Every Lilliput character of the game attacks once, five at a time.
$ids = @((((Ask 'P2' 'party list' '^party: list') -replace '^party: list ') -split ',') | Where-Object { $_ })
# Two of the same kind side by side first: the stones can give that too.
[void](Ask 'P2' 'party row sm_ChrLio0 sm_ChrLio0' '^party: row'); Start-Sleep 3
$until = (Get-Date).AddSeconds(10); do { $a = Party 'P1'; $b = Party 'P2'; $same = !@(Differences 'P2' $b $a).Count -and (Field $b 'party') -eq '[sm_ChrLio0,sm_ChrLio0]' } while (!$same -and (Get-Date) -lt $until)
Check 'two of the same Lilliput are in both games' $same "$(Field $b 'party') as $(Field $a 'otherparty')"
for ($i = 0; $i -lt $ids.Count; $i += 5) {
    if ($some.Count -and "$($i / 5 + 1)" -notin $some) { continue }
    $five = @($ids[$i..([Math]::Min($i + 4, $ids.Count - 1))])
    Send-Driver 'P2' 'seq -1 0 1500; 1 0 250'; [void](Ask 'P2' "party row $($five -join ' ')" '^party: row'); Start-Sleep 3
    $until = (Get-Date).AddSeconds(10); do { $a = Party 'P1'; $b = Party 'P2'; $same = !@(Differences 'P2' $b $a).Count -and (Field $b 'party') -eq "[$($five -join ',')]" } while (!$same -and (Get-Date) -lt $until)
    Check "the Lilliputs from $($five[0]) to $($five[-1]) are in both games" $same "$(Field $b 'party') as $(Field $a 'otherparty')"
    $beamer = 'sm_ChrMal0' -in $five
    Watch "all-$($i / 5 + 1)" 'P2' ((@('0 0 150 X') * $five.Count) -join '; 0 0 300; ') 6 $five.Count -moments $(if ($beamer) { 900, 2300, 2800 } else { 900 }) -short   # one of them has a beam, late
    Check-Left "all-$($i / 5 + 1)" 'P1'
}
foreach ($w in 'P1', 'P2') { [void](Ask $w 'party hp full' '^party: hp') }; Start-Sleep 1
Compare-Looks 'healed again' $true
Check 'every effect sent was one the other game knows' ((Field $p1Now 'fxunknown') -eq '0' -and (Field $p2Now 'fxunknown') -eq '0' -and (Field $p1Now 'fxgot') -eq (Field $p1Now 'fxmade') -and (Field $p2Now 'fxgot') -eq (Field $p2Now 'fxmade')) "P1's game made $(Field $p1Now 'fxmade') of $(Field $p1Now 'fxgot'), P2's $(Field $p2Now 'fxmade') of $(Field $p2Now 'fxgot')"
$m = Moves 'server'; $s = Slots
Check 'the server''s own Noah is in neither game' ((Field $m 'noahs') -eq '3' -and (Field $p1Now 'noahs') -eq '2' -and (Field $p2Now 'noahs') -eq '2') "the server has 3 with its own, each game only the two players"
$now = Own-Saves
Check 'the run stays out of both players'' own saves' (($now -join ',') -eq ($townSaves -join ',')) "unchanged since town: $($now -join ', ')"

# ---- P2 leaves and comes back into view in town ----
$n = @(ServerLog).Count
[void](Driver 'endrun giveup' 'endrun: ')
[void](Wait-Log 'Status ready: Ready: waiting in town' 150 'back in town' $n)
Return-Home
Start-Sleep 3
Compare-Looks 'back in town'
Check 'the run''s Lilliputs are gone' ((Field $p1Now 'party') -eq '[]' -and (Field $p2Now 'party') -eq '[]') 'nobody has Lilliputs in town'
# A delayed visual packet from another room is dropped even when sender, connection and freshness match.
$stale = Ask 'P1' 'party stale' '^party: stale '
Start-Sleep 1
$p1AfterStale = Party 'P1'
Check 'a delayed effect from another room is dropped' ($stale -match 'fault=none events=0->0 shown=0->0' -and (Field $p1AfterStale 'looping') -eq '0') "$stale; looping=$(Field $p1AfterStale 'looping')"
# A looping effect on P2 must end in P1's game if P2 disconnects without sending an end packet.
$loopOn = Ask 'P2' 'party loop on' '^party: loop '
$loopName = ($loopOn -replace '^party: loop on ').Trim()
$seenLoop = $false
$until = (Get-Date).AddSeconds(10)
do { $p = Party 'P1'; if ([int](Field $p 'looping') -ge 1 -and (Effects-On 'P1').ContainsKey($loopName)) { $seenLoop = $true; break }; Start-Sleep -Milliseconds 500 } while ((Get-Date) -lt $until)
Check 'P2''s looping effect is shown in P1''s game before disconnect' ($loopOn -match '^party: loop on ' -and $seenLoop) "$loopOn; looping=$(Field $p 'looping')"
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=nobody' 'P2 left'
[void](Wait-ServerCondition -Context $ctx -Description 'P2 is gone from P1''s game' -Seconds 15 -Condition { if ((Field (Party 'P1') 'noahs') -eq '1') { return $true }; return $null })
$p1Gone = Party 'P1'; $leftAfter = Effects-On 'P1'
Check 'P2''s halo left with P2' (!@(Rings 'P1').Count) 'nothing of P2 is left in P1''s game'
Check 'P2''s looping effect ended when P2 disconnected' ($seenLoop -and (Field $p1Gone 'looping') -eq '0' -and !$leftAfter.ContainsKey($loopName)) "looping=$(Field $p1Gone 'looping'), $loopName still on: $($leftAfter.ContainsKey($loopName))"
[void](Ask 'P2' 'party loop off' '^party: loop off')
[void](Ask 'P2' 'route hold off'); Wait-World 'P2' 'Admitted' 'P2 is back'; Start-Sleep 5
Compare-Looks 'after P2 came back'
Check 'the server log names each look' (@(ServerLog | Where-Object { $_ -match 'Players: P[12] wears ' }).Count -ge 6) ((@(ServerLog | Where-Object { $_ -match 'Players: P[12] wears ' })[-1]) -replace '^\S+ ', '')
$bad = @(foreach ($g in $gameLogs, $guestLogs) { (Read-Shared $g['mod.log']) -split "`r?`n" | Where-Object { $_ -match '\[(Warning|Error) *: *NoahCoop\]' -and $_ -match 'p2\]|players|effect|look' } })
Check 'no complaint from the mod about looks or effects' (!$bad.Count) $(if ($bad.Count) { $bad[0] } else { 'both game logs are clean' })
Stop-Hosting 'party'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
