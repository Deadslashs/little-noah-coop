# Offline checker of v0.5.2-b step 05 (only the server decides what enemies do), on the lines of AiAudit.cs.
#   pwsh -File Assert-EnemyAi.ps1 -ServerLog <combat.log> -P1Log <combat.log> -P2Log <combat.log> -SoloLog <combat.log>
# Allowances, all fixed here: a game's copy starts the server's skill within 0.6 s (0.2 s before, by the clocks' grain),
# from 1 s after a withheld or blind period; the server's last attacks may begin 0.6 s into a blind period (a report
# stays good for 0.5 s).
#   1 recorder  every record has an "ai-second" line about once a second from "ai-setup on" to its end (no gap over 2.5 s),
#               and at least one second with an enemy in the room: no lines from a silent recorder is a failure
#   2 server    the server's record shows, for every enemy it lists, that enemy's own think and own act running
#   3 games     neither player's record shows a single think or act: no "ai-first", no count above 0 in "ai-second" or
#               "ai-enemy", and the controller did run (updates above 0, think and act skipped)
#   4 solo      the solo record of the same build shows both running for the enemies it lists (the positive control), an
#               attack started by an enemy there, and a hit of its own on Noah
#   5 withheld  (when the server's record has an "ai-withhold" window) inside it the server starts at least one action and
#               changes at least one target, messages were dropped, and neither game changes a target or starts a skill.
#               A skill that follows one already running is named and printed, not silently allowed
#   6 speed     no record was sped up ("speed" lines of CombatAudit) at any time between "ai-setup on" and its last line
#   7 follow    over the whole record, but for the withheld and drop periods: each attack the server starts is started by
#               both games' copies, from 20 ms before to 300 ms after, at the same player ("P1" there is "self" in P1 and
#               "partner" in P2), one copy's start counting for one of the server's only; at least 3 are compared. A missing
#               one is excused only by what the copy's events say of that moment: a flinch (not a death) that had begun
#               and not ended 120 ms after the server's start, a stun (the status effect) likewise, or the copy dead or
#               gone by then. A game refusing a skill
#               ("could not run") always fails. A skill the mod left out fails unless a period explains it, or a flinch that
#               began before the skill became too old and ended at most 100 ms before the line; "another still running"
#               explains nothing. How long each skill ran is printed, and every copy's that outlasts the server's by 0.5 s
#   8 both      the server's enemies go for P1 at some time and for P2 at some time
#   9 unseen    of the enemies whose AI data lets them attack only on screen (camera=1, read in the game at run time):
#               while the server hears from no screen it starts none of their attacks, though its camera has not moved;
#               one started within 10 s before, and one does within 10 s after
#  10 hits      in a player's game only its own Noah loses HP: the partner's stand-in never does
#  11 physics   on the server no physics step sees a stand-in's collider on, except in the second after the forced one,
#               where at least one does (so the count is known to count)
#  12 hp        from 1 s after the withheld period the same enemy has the same HP on the server and in both games, at
#               samples within 0.6 s of each other; a difference may last 1.5 s (damage on its way). Some enemy loses HP in
#               that stretch. How far apart the places are is printed, not judged
#  13 left      when P2's game ends (its last line), no enemy goes for P2 later than 3 s after: the 2 s a silent player
#               stays in the room, and 1 s because that last line may be up to a second early
#  14 nearest   every choice of a target on the server, by the distances written with it: never the server's own Noah.
#               A first choice goes to the nearer player (0.02). A change from one player who is still listed to the other
#               wants the other more than 0.48 nearer (step 08: a target is kept until the other is 0.5 closer). Either may
#               go farther only after an accepted hit or status tick of that player's own on that enemy in the 3 s before (the pull, step
#               08; case k judges who of two hitters has it, how long and how often). Each player is chosen at least once
#               while 2 units nearer or farther than the other
# Printed, not judged: how long from one attack's start to the same enemy's next, on the server and in solo (condition A).
# -Skip leaves rules out of a run of part of the case; a run without "solo" among its records is one.
param([string]$ServerLog, [string]$P1Log, [string]$P2Log, [string]$SoloLog, [string]$Noah1, [string]$Noah2, [string]$ControlDir, [string]$Only)

function Get-AiField([string]$line, [string]$name) { [regex]::Match($line, "(^| )$name=(\S*)").Groups[2].Value }
# An ai-action line holds "at=" twice: the room first, then whom the skill is aimed at.
function Get-AiAim([string]$line) { [regex]::Match($line, '^.* at=(\S*)').Groups[1].Value }
function Get-AiLines([string[]]$lines, [string]$event) { @($lines | Where-Object { (Get-AiField $_ 'event') -ceq $event }) }
# An attack starts where the running skill changes to one.
# first=1 is the recorder's word that the skill was already running when it first looked at that enemy: no start was seen.
function Starts($lines) { @(Get-AiLines $lines 'ai-action' | Where-Object { (Get-AiField $_ 'skill') -ne '-' -and (Get-AiField $_ 'skill') -cne (Get-AiField $_ 'wasskill') -and (Get-AiField $_ 'first') -ne '1' }) }

# A game's flinches (death's own left out), and the stretches in which each copy was dead or gone, by the game's events only.
# A copy is made again where it has a spawn, or HP, after that.
function Get-CopyEvents([string[]]$lines) {
    $flinch = @{}; $stun = @{}; $dead = @{}; $genOf = @{}; $born = @{}; $seen = @{}
    function Back($gen, [long]$t) { $open = @($dead[$gen] | Where-Object { $_ -and $_.To -eq [long]::MaxValue })[0]; if ($open -and $t -gt $open.From) { $open.To = $t } }
    foreach ($l in $lines) {
        $event = Get-AiField $l 'event'
        if ($event -cnotin 'ai-enemy', 'ai-action', 'ai-reaction', 'ai-stun', 'ai-gone', 'death', 'spawn') { continue }
        $t = [long](Get-AiField $l 'utc'); $gen = Get-AiField $l 'gen'; $h = Get-AiField $l 'h'
        if ($gen) { $genOf[$h] = $gen }
        if ($event -eq 'death') { $gen = $genOf[$h] }
        if (!$gen) { continue }
        # A copy whose first line is its spawn was made then; it can owe no attack the server started before.
        if (!$seen.ContainsKey($gen)) { $seen[$gen] = $true; if ($event -eq 'spawn') { $born[$gen] = $t } }
        if ($event -eq 'spawn' -or ($event -eq 'ai-enemy' -and [int](Get-AiField $l 'hp') -gt 0)) { Back $gen $t; continue }
        if ($event -eq 'ai-stun') {
            if (!$stun.ContainsKey($gen)) { $stun[$gen] = [Collections.Generic.List[object]]::new() }
            if ((Get-AiField $l 'part') -eq 'begin') { $stun[$gen].Add([pscustomobject]@{ From = $t; To = [long]::MaxValue }) }
            else { $open = @($stun[$gen] | Where-Object { $_.To -eq [long]::MaxValue })[-1]; if ($open) { $open.To = $t } }
            continue
        }
        if ($event -eq 'ai-reaction') {
            if (!$flinch.ContainsKey($gen)) { $flinch[$gen] = [Collections.Generic.List[object]]::new() }
            $is = (Get-AiField $l 'dead') -eq '1'
            if ((Get-AiField $l 'part') -eq 'begin') { if (!$is) { $flinch[$gen].Add([pscustomobject]@{ From = $t; To = [long]::MaxValue }) } }
            else { $open = @($flinch[$gen] | Where-Object { $_.To -eq [long]::MaxValue })[-1]; if ($open) { $open.To = $t } }
            if (!$is) { continue }
        }
        if ($event -cin 'death', 'ai-gone', 'ai-reaction') {
            if (!$dead.ContainsKey($gen)) { $dead[$gen] = [Collections.Generic.List[object]]::new() }
            if (!@($dead[$gen] | Where-Object { $_.To -eq [long]::MaxValue }).Count) { $dead[$gen].Add([pscustomobject]@{ From = $t; To = [long]::MaxValue }) }
        }
    }
    @{ Flinch = $flinch; Stun = $stun; Dead = $dead; Born = $born }
}

# Rule 7 by itself, for a run that records its enemies without being step 05's case.
function Get-EnemyFollow([System.Collections.IDictionary]$Records) {
    $failed = [System.Collections.Generic.List[object]]::new(); $notes = [System.Collections.Generic.List[string]]::new()
    function Fail([int]$rule, [string]$what) { $failed.Add($what) }
    function At($l) { [long](Get-AiField $l 'utc') }
    Test-EnemyFollow $Records
    [pscustomobject]@{ Failed = $failed; Notes = $notes; Passed = !$failed.Count }
}

function Get-SkillRuns([string[]]$lines) {
    $open = @{}
    foreach ($l in $lines) {
        $event = Get-AiField $l 'event'
        if ($event -cnotin 'ai-action', 'ai-gone') { continue }
        $gen = Get-AiField $l 'gen'; $t = [long](Get-AiField $l 'utc'); $skill = if ($event -eq 'ai-gone') { '-' } else { Get-AiField $l 'skill' }
        $run = $open[$gen]
        if ($run -and $skill -cne $run.Skill) { [pscustomobject]@{ Gen = $gen; Skill = $run.Skill; At = $run.At; Ms = $t - $run.At; Ended = $event -ne 'ai-gone' }; $open.Remove($gen); $run = $null }
        if (!$run -and $skill -ne '-') { $open[$gen] = @{ Skill = $skill; At = $t } }
    }
    $last = [long](Get-AiField $lines[-1] 'utc')
    foreach ($gen in $open.Keys) { [pscustomobject]@{ Gen = $gen; Skill = $open[$gen].Skill; At = $open[$gen].At; Ms = $last - $open[$gen].At; Ended = $false } }
}

function Add-SkillLengths([System.Collections.IDictionary]$Records) {
    function Middle($values) { $sorted = @($values | Sort-Object); if ($sorted.Count) { $sorted[[int][Math]::Floor($sorted.Count / 2)] } else { '-' } }
    $runs = @{}
    foreach ($who in @('server', 'P1', 'P2', 'solo') | Where-Object { $Records.Contains($_) }) { $runs[$who] = @(Get-SkillRuns @($Records[$who])) }
    foreach ($skill in $runs.server.Skill | Sort-Object -Unique) {
        $notes.Add("length: $skill " + (@(foreach ($who in $runs.Keys | Sort-Object) { $of = @($runs[$who] | Where-Object { $_.Skill -ceq $skill }); "$who $(Middle @($of | Where-Object Ended | ForEach-Object Ms)) ms of $($of.Count), $(@($of | Where-Object { !$_.Ended }).Count) not ended" }) -join '; '))
    }
    foreach ($who in 'P1', 'P2') {
        foreach ($s in $runs.server) {
            $c = @($runs[$who] | Where-Object { $_.Gen -ceq $s.Gen -and $_.Skill -ceq $s.Skill -and $_.At -ge $s.At - 20 -and $_.At -le $s.At + 300 })[0]
            if ($c -and $s.Ended -and $c.Ms - $s.Ms -gt 500) { $notes.Add("length: $who's $($s.Gen) ran $($s.Skill) from $($s.At) for $($c.Ms) ms, the server $($s.Ms) ms$(if (!$c.Ended) { ', and it had not ended' })") }
        }
    }
}

function Test-EnemyFollow {
    param([System.Collections.IDictionary]$Records)
    function At($l) { [long](Get-AiField $l 'utc') }
    $server = @($Records.server)
    # The periods in which the games cannot be expected to follow: withheld messages, and the stand-in's removal.
    $periods = [Collections.Generic.List[object]]::new(); $open = $null
    foreach ($l in Get-AiLines $server 'ai-withhold') { if ((Get-AiField $l 'part') -eq 'begin') { $open = At $l } elseif ($open) { $periods.Add([pscustomobject]@{ Name = 'withheld'; From = $open - 300; To = At $l }); $open = $null } }
    foreach ($l in Get-AiLines $server 'ai-drop') { if ((Get-AiField $l 'part') -eq 'done') { $periods.Add([pscustomobject]@{ Name = 'drop'; From = (At $l) - 300; To = (At $l) + 3000 }) } }
    function Period([long]$t) { @($periods | Where-Object { $t -ge $_.From -and $t -le $_.To })[0] }
    $served = @(Starts $server); $compared = 0; $late = 0; $early = 0
    foreach ($who in 'P1', 'P2') {
        $lines = @($Records[$who])
        $setup = @($lines | Where-Object { $_ -match ' event=ai-setup .* on$' })[0]
        $first = if ($setup) { At $setup } else { At $lines[0] }; $last = At $lines[-1]
        $events = Get-CopyEvents $lines
        $mine = @{}
        foreach ($l in Starts $lines) { $key = "$(Get-AiField $l 'gen') $(Get-AiField $l 'skill')"; if (!$mine.ContainsKey($key)) { $mine[$key] = [Collections.Generic.List[object]]::new() }; $mine[$key].Add([pscustomobject]@{ At = At $l; Line = $l; Used = $false }) }
        $expected = 0; $started = 0; $excused = [Collections.Generic.List[string]]::new(); $skipped = @{ withheld = 0; drop = 0; outside = 0 }
        foreach ($l in $served) {
            $t = At $l; $gen = Get-AiField $l 'gen'; $skill = Get-AiField $l 'skill'
            if ($t -lt $first -or $t + 300 -gt $last) { $skipped.outside++; continue }
            if ($p = Period $t) { $skipped[$p.Name]++; continue }
            $expected++
            $same = $null
            foreach ($c in @($mine["$gen $skill"])) { if ($c -and !$c.Used -and $c.At -ge $t - 20 -and $c.At -le $t + 300) { $same = $c; break } }
            if ($same) {
                $same.Used = $true; $started++
                $late = [Math]::Max($late, $same.At - $t); $early = [Math]::Max($early, $t - $same.At)
                $aim = Get-AiAim $l
                if ($aim -in 'P1', 'P2') { $want = if ($aim -ceq $who) { 'self' } else { 'partner' }; if ((Get-AiAim $same.Line) -cne $want) { Fail 7 "$who aimed $gen at $(Get-AiAim $same.Line), the server at $aim" } }
                continue
            }
            $flinch = @($events.Flinch[$gen] | Where-Object { $_ -and $_.From -le $t + 120 -and $_.To -gt $t + 120 })[0]
            $stun = @($events.Stun[$gen] | Where-Object { $_ -and $_.From -le $t + 120 -and $_.To -gt $t + 120 })[0]
            $dead = @($events.Dead[$gen] | Where-Object { $_ -and $_.From -le $t + 120 -and $_.To -gt $t + 120 })[0].From
            $later = @($events.Dead[$gen] | Where-Object { $_ -and $_.From -gt $t + 120 })[0].From
            if ($flinch) { $excused.Add("flinch of $gen from $($flinch.From - $t) ms to $(if ($flinch.To -eq [long]::MaxValue) { 'no end' } else { "$($flinch.To - $t) ms" }), server's start at $t") }
            elseif ($stun) { $excused.Add("stun of $gen from $($stun.From - $t) ms to $(if ($stun.To -eq [long]::MaxValue) { 'no end' } else { "$($stun.To - $t) ms" }), server's start at $t") }
            elseif ($null -ne $dead) { $excused.Add("dead or gone: $gen at $($dead - $t) ms, server's start at $t") }
            elseif ($events.Born[$gen] -gt $t) { $excused.Add("made later: $gen at $($events.Born[$gen] - $t) ms, server's start at $t") }
            else { Fail 7 "$who did not start $skill of $gen at $t$(if ($null -ne $later) { " (dead or gone only $($later - $t) ms later)" })" }
        }
        foreach ($l in Get-AiLines $lines 'ai-say') {
            $t = At $l; $gen = Get-AiField $l 'gen'
            if ((Get-AiField $l 'part') -eq 'refused') { Fail 7 "$who could not run $(Get-AiField $l 'skill') of $gen at $t"; continue }
            $another = (Get-AiField $l 'another') -eq '1'
            $p = Period $t; if (!$p) { $p = Period ($t - 1000) }
            # The server's start of the skill, as the line's own age gives it: too old is 0.5 s after that.
            $old = $t - [long](1000 * [double]::Parse("0$(Get-AiField $l 'age')", [Globalization.CultureInfo]::InvariantCulture)) + 500
            $flinch = @($events.Flinch[$gen] | Where-Object { $_ -and $_.From -le $old -and $_.To -ge $t - 100 -and $_.From -le $t })[0]
            $stun = @($events.Stun[$gen] | Where-Object { $_ -and $_.From -le $t -and $_.To -ge $t - 100 })[0]
            if ((Get-AiField $l 'stunned') -eq '1') {
                if ($stun) { $notes.Add("follow: $who left out $(Get-AiField $l 'skill') of $gen at $t, stunned since $($stun.From - $t) ms") }
                else { Fail 7 "$who left out $(Get-AiField $l 'skill') of $gen at $t as stunned, with no stun then" }
            }
            elseif (!$another -and $events.Born[$gen] -gt $old - 500) { $notes.Add("follow: $who left out $(Get-AiField $l 'skill') of $gen at $t, its copy made after the server's start") }
            elseif (!$another -and $p) { $notes.Add("follow: $who left out $(Get-AiField $l 'skill') of $gen at $t, in the $($p.Name) period") }
            elseif (!$another -and $flinch) { $notes.Add("follow: $who left out $(Get-AiField $l 'skill') of $gen at $t, after a flinch from $($flinch.From - $t) ms") }
            else { Fail 7 "$who left out $(Get-AiField $l 'skill') of $gen at $t$(if ($another) { ', another still running' } else { ' with no period or flinch to explain it' })" }
        }
        $compared = [Math]::Max($compared, $expected)
        $notes.Add("follow: $who expected $expected, started $started, excused $($excused.Count) ($(@($excused | Where-Object { $_ -like 'flinch*' }).Count) flinching, $(@($excused | Where-Object { $_ -like 'stun*' }).Count) stunned, $(@($excused | Where-Object { $_ -like 'dead*' }).Count) dead or gone), missing $($expected - $started - $excused.Count); left aside: $($skipped.withheld) in the withheld period, $($skipped.drop) at the drop, $($skipped.outside) outside its record")
        foreach ($e in $excused) { $notes.Add("follow: $who excused by $e") }
    }
    if ($compared -lt 3) { Fail 7 "only $compared attacks could be compared" }
    $notes.Add("follow: the latest copy started $late ms after the server's, the earliest $early ms before")
    Add-SkillLengths $Records
}

# Altered copies of the real records which rule 7 has to refuse, each by one more failure than the real ones give.
function Test-EnemyFollowControls {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Own, [string]$ServerNoah, [int[]]$Skip = @(), [string]$Only, [switch]$List)
    function Count($r) { @((Test-EnemyAi -Records $r -Own $Own -ServerNoah $ServerNoah -Off $Skip).Failed | Where-Object { $_.Rule -eq 7 }).Count }
    function At($l) { [long](Get-AiField $l 'utc') }
    function Stamp($l, [long]$t) { $l -replace '^utc=\d+', "utc=$t" }
    $server = @($Records.server); $lines = @($Records.P1); $mine = @(Starts $lines)
    $held = @(Get-AiLines $server 'ai-withhold')
    # A server's start that P1 matched, clear of the periods and of the record's ends.
    $s = $null; $c = $null
    foreach ($l in @(Starts $server)) {
        $t = At $l
        if ($t -lt (At $lines[0]) + 2000 -or $t -gt (At $lines[-1]) - 2000 -or ($held.Count -and $t -ge (At $held[0]) - 2000 -and $t -le (At $held[-1]) + 2000)) { continue }
        $c = @($mine | Where-Object { (Get-AiField $_ 'gen') -ceq (Get-AiField $l 'gen') -and (Get-AiField $_ 'skill') -ceq (Get-AiField $l 'skill') -and (At $_) -ge $t - 20 -and (At $_) -le $t + 300 })[0]
        if ($c) { $s = $l; break }
    }
    if (!$s) { [pscustomobject]@{ Rule = 7; Refused = $false; Why = 'no matched start to alter' }; return }
    $t = At $s; $gen = Get-AiField $s 'gen'; $without = @($lines | Where-Object { $_ -cne $c })
    function Sorted($l) { @($l | Sort-Object { At $_ }) }
    $cases = [ordered]@{
        'a death 498 ms later does not excuse' = @{ P1 = (Sorted ($without + "utc=$($t + 498) event=ai-gone gen=$gen")) }
        'a flinch that ended before the attack does not excuse' = @{ P1 = (Sorted ($without + "utc=$($t - 1000) event=ai-reaction gen=$gen part=begin dead=0" + "utc=$($t - 200) event=ai-reaction gen=$gen part=end dead=0")) }
        'a start 150 ms before the server''s' = @{ P1 = (Sorted ($without + (Stamp $c ($t - 150)))) }
        'one start used twice' = @{ server = (Sorted ($server + ((Stamp $s ($t + 50))))) }
        'a flinch that ended 1,000 ms before the left-out line' = @{ P1 = (Sorted ($lines + "utc=$($t - 1800) event=ai-reaction gen=$gen part=begin dead=0" + "utc=$($t - 1000) event=ai-reaction gen=$gen part=end dead=0" + "utc=$t event=ai-say part=left gen=$gen skill=altered age=2.00 another=0")) }
        'a stun that ended before the attack does not excuse' = @{ P1 = (Sorted ($without + "utc=$($t - 4000) event=ai-stun gen=$gen part=begin" + "utc=$($t - 200) event=ai-stun gen=$gen part=end")) }
        'gone and made again before the attack' = @{ P1 = (Sorted ($without + "utc=$($t - 5000) event=ai-gone gen=$gen" + "utc=$($t - 4000) event=ai-enemy gen=$gen h=altered hp=5")) }
        'a copy made 1 ms before the attack owes it' = @{ P1 = (Sorted (@($without | Where-Object { (Get-AiField $_ 'gen') -cne $gen -or (At $_) -ge $t }) + "utc=$($t - 1) event=spawn gen=$gen h=altered")) }
        'a start without the first mark that no game plays' = @{ server = (Sorted ($server + ((Stamp $s ($t + 1)) -replace ' skill=\S+', ' skill=altered' -replace ' first=1', ''))) }
        'a could not run line' = @{ P1 = (Sorted ($lines + "utc=$t event=ai-say part=refused gen=$gen skill=altered")) }
    }
    if ($List) { return @($cases.Keys | ForEach-Object { "follow $_" }) }
    $real = Count $Records
    foreach ($name in $cases.Keys) {
        if ($Only -and $Only -cne "follow $name") { continue }
        $altered = @{}; foreach ($k in $Records.Keys) { $altered[$k] = $Records[$k] }
        foreach ($k in $cases[$name].Keys) { $altered[$k] = $cases[$name][$k] }
        $got = Count $altered
        [pscustomobject]@{ Rule = 7; Refused = $got -gt $real; Why = "$name ($gen at $t): $real failures on the real records, $got on the altered" }
    }
}

function Test-EnemyAi {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Own = @{}, [int[]]$Off = @(), [string]$ServerNoah)
    $failed = [System.Collections.Generic.List[object]]::new(); $notes = [System.Collections.Generic.List[string]]::new()
    function At($l) { [long](Get-AiField $l 'utc') }
    function Fail([int]$rule, [string]$what) { if ($Off -notcontains $rule) { $failed.Add([pscustomobject]@{ Rule = $rule; What = $what }) } }
    foreach ($who in @('server', 'P1', 'P2', 'solo') | Where-Object { $Records.Contains($_) }) {
        $lines = @($Records[$who])
        $from = @($lines | Where-Object { (Get-AiField $_ 'event') -ceq 'ai-setup' -and $_ -match ' on$' })[0]
        $seconds = @(Get-AiLines $lines 'ai-second')
        if (!$from -or !$seconds.Count) { Fail 1 "$who recorded no second"; continue }
        $last = [long](Get-AiField $from 'utc')
        foreach ($s in $seconds) { $t = [long](Get-AiField $s 'utc'); if ($t - $last -gt 2500) { Fail 1 "$who has a gap of $($t - $last) ms" }; $last = $t }
        $end = [Math]::Max($last, [long](Get-AiField $lines[-1] 'utc')); if ($end - $last -gt 2500) { Fail 1 "$who stops recording $($end - $last) ms before its end" }
        if (!@($seconds | Where-Object { [int](Get-AiField $_ 'enemies') -gt 0 }).Count) { Fail 1 "$who never had an enemy" }
        $start = [long](Get-AiField $from 'utc'); $fastSince = $null
        foreach ($s in Get-AiLines $lines 'speed') {
            $t = [long](Get-AiField $s 'utc')
            if ((Get-AiField $s 'part') -eq 'begin') { $fastSince = $t }
            elseif ($null -ne $fastSince) { if ($t -gt $start -and $fastSince -lt $end) { Fail 6 "$who was sped up from $fastSince to $t inside the judged stretch" }; $fastSince = $null }
        }
        if ($null -ne $fastSince -and $fastSince -lt $end) { Fail 6 "$who was still sped up from $fastSince in the judged stretch" }
    }
    foreach ($pair in @(@('server', 2), @('solo', 4)) | Where-Object { $Records.Contains($_[0]) }) {
        $who = $pair[0]; $rule = $pair[1]; $lines = @($Records[$who])
        $listed = @(Get-AiLines $lines 'ai-enemy' | ForEach-Object { Get-AiField $_ 'h' } | Sort-Object -Unique)
        if (!$listed.Count) { Fail $rule "$who lists no enemy" }
        $first = @(Get-AiLines $lines 'ai-first')
        foreach ($h in $listed) { foreach ($part in 'think', 'act') {
            if (!@($first | Where-Object { (Get-AiField $_ 'h') -ceq $h -and (Get-AiField $_ 'part') -ceq $part }).Count) { Fail $rule "$who never ran $part for enemy $h" }
        } }
    }
    foreach ($who in 'P1', 'P2') {
        $lines = @($Records[$who])
        foreach ($l in Get-AiLines $lines 'ai-first') { Fail 3 "$who ran $(Get-AiField $l 'part') for $(Get-AiField $l 'gen')" }
        $seconds = @(Get-AiLines $lines 'ai-second')
        foreach ($l in @($seconds) + @(Get-AiLines $lines 'ai-enemy')) {
            foreach ($n in 'think', 'act') { if ([int](Get-AiField $l $n) -gt 0) { Fail 3 "$who ran $n (seq $(Get-AiField $l 'seq'))" } }
        }
        foreach ($n in 'updates', 'thinkskipped', 'actskipped') {
            if (!@($seconds | Where-Object { [int](Get-AiField $_ $n) -gt 0 }).Count) { Fail 3 "$who never counted $n" }
        }
    }
    if ($Records.Contains('solo')) {
        if (!@(Get-AiLines $Records.solo 'ai-action' | Where-Object { (Get-AiField $_ 'skill') -ne '-' -and (Get-AiField $_ 'skill') -cne (Get-AiField $_ 'wasskill') }).Count) { Fail 4 'no enemy started an attack in solo' }
        if (!@(Get-AiLines $Records.solo 'hit' | Where-Object { (Get-AiField $_ 'side') -ceq 'player' -and (Get-AiField $_ 'attacker') -ne '-' }).Count) { Fail 4 'no enemy hit Noah in solo' }
    }
    $held = @(Get-AiLines $Records.server 'ai-withhold')
    if ($held.Count) {
        $begin = @($held | Where-Object { (Get-AiField $_ 'part') -eq 'begin' })[0]; $stop = @($held | Where-Object { (Get-AiField $_ 'part') -eq 'end' })[0]
        if (!$begin -or !$stop) { Fail 5 'the withheld period has no begin and end' }
        else {
            $a = [long](Get-AiField $begin 'utc'); $b = [long](Get-AiField $stop 'utc')
            function Inside($l) { $t = [long](Get-AiField $l 'utc'); $t -ge $a -and $t -le $b }
            if ($b - $a -lt 3000) { Fail 5 "withheld for only $($b - $a) ms" }
            foreach ($type in 24, 26) { if ((Get-AiField $stop 'dropped') -notmatch "(^|,)$($type):[1-9]") { Fail 5 "no message of type $type was dropped" } }
            if (!@(Get-AiLines $Records.server 'ai-action' | Where-Object { (Inside $_) -and (Get-AiField $_ 'skill') -ne '-' }).Count) { Fail 5 'the server started no attack in the period' }
            if (!@(Get-AiLines $Records.server 'ai-target' | Where-Object { (Inside $_) -and (Get-AiField $_ 'from') -ne '-' }).Count) { Fail 5 'the server changed no target in the period' }
            foreach ($who in 'P1', 'P2') {
                if (!@(Get-AiLines $Records[$who] 'ai-second' | Where-Object { Inside $_ }).Count) { Fail 5 "$who recorded nothing in the period" }
                foreach ($l in Get-AiLines $Records[$who] 'ai-target' | Where-Object { Inside $_ }) { Fail 5 "$who changed a target: $(Get-AiField $l 'gen') to $(Get-AiField $l 'to')" }
                foreach ($l in Get-AiLines $Records[$who] 'ai-action' | Where-Object { (Inside $_) -and (Get-AiField $_ 'skill') -ne '-' }) {
                    # A follow-up starts while the skill it follows is still the running one.
                    if ((Get-AiField $l 'wasskill') -ne '-') { $notes.Add("$who $(Get-AiField $l 'gen'): $(Get-AiField $l 'skill') followed $(Get-AiField $l 'wasskill') inside the period") }
                    else { Fail 5 "$who started $(Get-AiField $l 'skill') for $(Get-AiField $l 'gen')" }
                }
            }
        }
    }
    $server = @($Records.server)
    Test-EnemyFollow $Records
    foreach ($p in 'P1', 'P2') { if (!@(Get-AiLines $server 'ai-target' | Where-Object { (Get-AiField $_ 'to') -ceq $p }).Count) { Fail 8 "no enemy ever went for $p" } }
    $blind = @(Get-AiLines $server 'ai-blind')
    if ($blind.Count -ne 2) { Fail 9 'the blind period has no begin and end' }
    else {
        $a = At $blind[0]; $b = At $blind[1]; $all = @(Starts $server | Where-Object { (Get-AiField $_ 'camera') -eq '1' })
        if (!$all.Count) { Fail 9 'the server started no attack of an enemy that attacks only on screen' }
        if ([int](Get-AiField $blind[1] 'dropped') -lt 1) { Fail 9 'no report was dropped' }
        foreach ($l in $all | Where-Object { (At $_) -gt $a + 600 -and (At $_) -le $b }) { Fail 9 "the server started $(Get-AiField $l 'skill') for $(Get-AiField $l 'gen') with no screen showing it" }
        if (!@($all | Where-Object { (At $_) -lt $a -and (At $_) -ge $a - 10000 }).Count) { Fail 9 'the server started nothing in the 10 s before' }
        if (!@($all | Where-Object { (At $_) -gt $b -and (At $_) -le $b + 10000 }).Count) { Fail 9 'the server started nothing in the 10 s after' }
    }
    foreach ($who in 'P1', 'P2') {
        $mine = $Own[$who]; $hurt = @(Get-AiLines $Records[$who] 'hit' | Where-Object { (Get-AiField $_ 'side') -ceq 'player' -and [int](Get-AiField $_ 'hpAfter') -lt [int](Get-AiField $_ 'hpBefore') })
        if (!$mine -or !$hurt.Count) { Fail 10 "$who's Noah never lost HP to a hit" }
        foreach ($l in $hurt | Where-Object { (Get-AiField $_ 'h') -cne $mine }) { Fail 10 "$who's record shows HP lost by $(Get-AiField $l 'h'), not its own Noah $mine" }
        $notes.Add("hits: $who's Noah lost HP to $($hurt.Count) hits")
    }
    $force = @(Get-AiLines $server 'ai-sight')
    if ($force.Count -ne 1) { Fail 11 'the collider was not forced on once' }
    else {
        $a = At $force[0]; $steps = 0; $seen = 0
        foreach ($l in Get-AiLines $server 'ai-second') {
            $t = At $l; $n = [int](Get-AiField $l 'standin'); $steps += [int](Get-AiField $l 'physics')
            if ($t -ge $a -and $t -le $a + 2500) { $seen += $n }
            elseif ($n -gt 0) { Fail 11 "$n physics steps saw a stand-in in the second to $t" }
        }
        if (!$steps) { Fail 11 'no physics step was counted' }
        if (!$seen) { Fail 11 'the forced collider was not counted' }
        $notes.Add("physics: $steps steps counted, $seen of them saw the forced collider")
    }
    if ($held.Count -and $stop) {
        $from = (At $stop) + 1000; $lost = 0; $apart = [Collections.Generic.List[double]]::new(); $longest = 0; $pairs = 0
        $theirs = @(Get-AiLines $server 'ai-enemy' | Where-Object { (At $_) -ge $from })
        foreach ($group in $theirs | Group-Object { Get-AiField $_ 'gen' }) {
            if ([int](Get-AiField $group.Group[-1] 'hp') -lt [int](Get-AiField $group.Group[0] 'hp')) { $lost++ }
            foreach ($who in 'P1', 'P2') {
                $mine = @(Get-AiLines $Records[$who] 'ai-enemy' | Where-Object { (Get-AiField $_ 'gen') -ceq $group.Name })
                $since = $null
                foreach ($l in $group.Group) {
                    $t = At $l
                    $near = @($mine | Where-Object { [Math]::Abs((At $_) - $t) -le 600 } | Sort-Object { [Math]::Abs((At $_) - $t) })[0]
                    if (!$near) { continue }
                    $pairs++
                    $dx = [double](Get-AiField $near 'x') - [double](Get-AiField $l 'x'); $dy = [double](Get-AiField $near 'y') - [double](Get-AiField $l 'y')
                    $apart.Add([Math]::Sqrt($dx * $dx + $dy * $dy))
                    if ((Get-AiField $near 'hp') -ceq (Get-AiField $l 'hp')) { $since = $null; continue }
                    if ($null -eq $since) { $since = $t }
                    $longest = [Math]::Max($longest, $t - $since)
                    if ($t - $since -gt 1500) { Fail 12 "$who has $($group.Name) at $(Get-AiField $near 'hp') HP, the server at $(Get-AiField $l 'hp'), for $($t - $since) ms" }
                }
            }
        }
        if (!$pairs) { Fail 12 'no samples to compare' }
        if (!$lost) { Fail 12 'no enemy lost HP in the stretch' }
        $sorted = @($apart | Sort-Object)
        if ($sorted.Count) { $notes.Add(("hp: $pairs samples compared, $lost enemies lost HP, longest difference seen $longest ms; places apart: middle {0:F2}, most {1:F2} units" -f $sorted[[int][Math]::Floor($sorted.Count / 2)], $sorted[-1])) }
    } else { Fail 12 'no withheld period to restore from' }

    $gone = At @($Records.P2)[-1]
    if (!@(Get-AiLines $server 'ai-enemy' | Where-Object { (At $_) -le $gone -and (At $_) -gt $gone - 1500 -and (Get-AiField $_ 'target') -ceq 'P2' }).Count) { Fail 13 'no enemy was after P2 when its game ended' }
    foreach ($l in @(Get-AiLines $server 'ai-enemy' | Where-Object { (At $_) -gt $gone + 3000 -and (Get-AiField $_ 'target') -ceq 'P2' }) | Select-Object -First 3) { Fail 13 "$(Get-AiField $l 'gen') still goes for P2 $((At $l) - $gone) ms after its game ended" }
    $turned = @(Get-AiLines $server 'ai-target' | Where-Object { (At $_) -ge $gone -and (Get-AiField $_ 'from') -ceq 'P2' })
    if ($turned.Count) { $notes.Add("left: the last enemy turned from P2 $((At $turned[-1]) - $gone) ms after P2's last line") }

    # Which player a stand-in's handle is: the enemy's choice, and the recorder's own word for it just after.
    # Which player a stand-in's handle is: the choice line gives both. Older records have only the player's name there,
    # and the game's target line follows it a frame later.
    $said = @{}; $last = @{}
    foreach ($l in @($server -cmatch ' event=(target|ai-target)( |$)')) {
        $h = Get-AiField $l 'h'
        if ($l -cmatch ' event=ai-target ') {
            $last[$h] = $l
            if ($l -cmatch ' toh=' -and (Get-AiField $l 'to') -in 'P1', 'P2') { $said[(Get-AiField $l 'toh')] = Get-AiField $l 'to' }
            continue
        }
        $to = if ($last[$h]) { Get-AiField $last[$h] 'to' }
        if ($to -in 'P1', 'P2' -and (At $l) - (At $last[$h]) -le 20) { $said[(Get-AiField $l 'to')] = $to }
    }
    $judged = 0; $unlisted = 0; $far = @{ P1 = 0; P2 = 0 }
    function Distances($line) { $of = @{}; foreach ($c in (Get-AiField $line 'candidates') -split ';') { $h, $d = $c -split ':'; if ($h -and $h -cne $ServerNoah) { $of[$h] = [double]::Parse($d, [Globalization.CultureInfo]::InvariantCulture) } }; $of }
    # The choice is judged with the distances of its own frame (ai-target). Records made before those were written have
    # them on the target line only, a frame later.
    $choices = @(Get-AiLines $server 'ai-target' | Where-Object { $_ -cmatch ' candidates=' })
    $framed = [bool]@($choices | Where-Object { $_ -cmatch ' toh=' }).Count
    if ($choices.Count -and !$framed) { Fail 14 "none of $($choices.Count) recorded choices has its distances" }
    if (!$framed) { $choices = @(Get-AiLines $server 'target'); $notes.Add('nearest: this record has the distances on the target line only') }
    # The accepted hits and status ticks: both pull.
    $pulls = @($server -cmatch ' event=verdict .* refused=- type=hit ')
    $had = @{}
    foreach ($l in $choices) {
        $to = Get-AiField $l $(if ($framed) { 'toh' } else { 'to' })
        $players = Distances $l
        if ($to -ceq $ServerNoah -or $to -ceq 'noah') { Fail 14 "$(Get-AiField $l 'h') chose the server's own Noah at $(Get-AiField $l 'utc')"; continue }
        if (!$players.Count) { $unlisted++; continue }
        $h = Get-AiField $l 'h'; $before = $had[$h]
        if ($to -in '-', '') { $had[$h] = $null; continue }
        $had[$h] = $to
        $judged++
        $near = ($players.Values | Measure-Object -Minimum -Maximum)
        $who = $said[$to]
        $byDistance = $players.Contains($to) -and $players[$to] -le $near.Minimum + 0.02 -and (!$before -or $before -ceq $to -or !$players.Contains($before) -or $players[$before] - $players[$to] -gt 0.48)
        if (!$byDistance) {
            $t = At $l; $gen = Get-AiField $l 'gen'
            $hit = $who -in 'P1', 'P2' -and @($pulls | Where-Object { (Get-AiField $_ 'gen') -ceq $gen -and "P$(Get-AiField $_ 'player')" -eq $who -and (At $_) -le $t -and (At $_) -ge $t - 3100 }).Count
            if (!$hit) { Fail 14 "$h chose $to at $t, with $(Get-AiField $l 'candidates'), from $(if ($before) { $before } else { 'nobody' })"; continue }
        }
        if ($who -in 'P1', 'P2' -and $near.Maximum - $near.Minimum -ge 2) { $far[$who]++ }
    }
    # No change of target that the game's own record shows may be missing from the judged lines.
    if ($framed) {
        $byEnemy = @{}; foreach ($l in $choices) { $h = Get-AiField $l 'h'; if (!$byEnemy[$h]) { $byEnemy[$h] = [Collections.Generic.List[object]]::new() }; $byEnemy[$h].Add(@((At $l), (Get-AiField $l 'toh'))) }
        $seen = 0
        foreach ($l in Get-AiLines $server 'target') {
            $to = Get-AiField $l 'to'
            if ($to -in '-', '') { continue }
            $seen++; $t = At $l
            if (!@($byEnemy[(Get-AiField $l 'h')] | Where-Object { $_ -and $_[1] -ceq $to -and $_[0] -ge $t - 20 -and $_[0] -le $t }).Count) { Fail 14 "$(Get-AiField $l 'h') went for $to at $t with no choice recorded for it" }
        }
        $notes.Add("nearest: $seen changes of target in the game's record, each looked for among the choices")
    }
    if (!$judged) { Fail 14 'no choice with its distances' }
    foreach ($p in 'P1', 'P2') { if (!$far[$p]) { Fail 14 "$p was never chosen while the players were 2 units apart" } }
    $notes.Add("nearest: $judged choices judged, $unlisted with no player listed; chosen 2 units apart: P1 $($far.P1), P2 $($far.P2) times")

    foreach ($who in @('server', 'solo') | Where-Object { $Records.Contains($_) }) {
        foreach ($type in @(Starts $Records[$who]) | Group-Object { [regex]::Match((Get-AiField $_ 'skill'), '^en_([A-Za-z]+)').Groups[1].Value }) {
            $gaps = @(foreach ($one in $type.Group | Group-Object { Get-AiField $_ 'gen' }) { $last = $null; foreach ($l in $one.Group) { if ($null -ne $last) { (At $l) - $last }; $last = At $l } }) | Sort-Object
            $gaps = @($gaps)
            if ($gaps.Count) { $notes.Add("rhythm: $who $($type.Name): from start to start, middle $($gaps[[int][Math]::Floor($gaps.Count / 2)]) ms, shortest $($gaps[0]) ms, $($gaps.Count) gaps") }
        }
    }
    [pscustomobject]@{ Failed = $failed; Notes = $notes; Passed = !$failed.Count }
}

# For each rule one altered copy of the real records, which that rule has to refuse and, switched off, lets through.
function Test-EnemyAiControls {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Own, [string]$ServerNoah, [int[]]$Skip = @(), [string]$Only, [switch]$List)
    $server = @($Records.server)
    $held = @(Get-AiLines $server 'ai-withhold'); $blind = @(Get-AiLines $server 'ai-blind')
    # A run of part of the case has no withheld or blind period: the altered lines then go to the middle of the record.
    $mid = [long](Get-AiField $(if ($held.Count) { $held[0] } else { $server[[int]($server.Count / 2)] }) 'utc') + 1500
    $dark = if ($blind.Count) { [long](Get-AiField $blind[0] 'utc') + 1500 } else { $mid }
    $after = if ($held.Count) { [long](Get-AiField $held[-1] 'utc') + 1000 } else { $mid }
    function Without($who, [string]$pattern) { @($Records[$who] | Where-Object { $_ -notmatch $pattern }) }
    function With($who, [string]$line) { @($Records[$who]) + $line }
    $cases = [ordered]@{
        1 = @{ Who = 'P1'; Lines = (Without 'P1' 'event=ai-second') }
        2 = @{ Who = 'server'; Lines = (Without 'server' 'event=ai-first .* part=think') }
        3 = @{ Who = 'P1'; Lines = @($Records.P1 | ForEach-Object { $_ -replace '(event=ai-second .*) think=0', '$1 think=1' }) }
        4 = @{ Who = 'solo'; Lines = (Without 'solo' 'event=ai-first') }
        5 = @{ Who = 'P2'; Lines = (With 'P2' "utc=$mid event=ai-target gen=altered from=- to=self") }
        6 = @{ Who = 'P1'; Lines = (With 'P1' "utc=$mid event=speed part=begin scale=2") }
        8 = @{ Who = 'server'; Lines = @($server | Where-Object { $_ -notmatch 'event=ai-target .* to=P2' }) }
        9 = @{ Who = 'server'; Lines = (With 'server' "utc=$dark event=ai-action gen=altered skill=altered wasskill=- camera=1") }
        10 = @{ Who = 'P1'; Lines = (With 'P1' "utc=$mid event=hit h=altered side=player hpBefore=10 hpAfter=9") }
        11 = @{ Who = 'server'; Lines = (With 'server' "utc=$mid event=ai-second updates=1 physics=1 standin=1") }
        12 = @{ Who = 'P1'; Lines = @($Records.P1 | ForEach-Object { if ($_ -match 'event=ai-enemy ' -and [long](Get-AiField $_ 'utc') -ge $after - 1000) { $_ -replace ' hp=(\d+)', ' hp=9$1' } else { $_ } }) }
        13 = @{ Who = 'server'; Lines = (With 'server' "utc=$([long](Get-AiField @($Records.P2)[-1] 'utc') + 5000) event=ai-enemy gen=altered target=P2 hp=1 x=0 y=0") }
        # The player who is 0.05 farther at that moment.
        14 = @{ Who = 'server'; Lines = (With 'server' $(if (@($server -cmatch ' event=ai-target .* toh=').Count) { "utc=$mid event=ai-target h=altered gen=altered from=- to=P2 toh=far candidates=near:1.00;far:1.05" } else { "utc=$mid event=target h=altered to=far candidates=far:1.05;near:1.00" })) }
    }
    if ($List) {
        @($cases.Keys) | Where-Object { $Skip -notcontains $_ } | ForEach-Object { "rule $_" }
        if ($Skip -notcontains 7) { Test-EnemyFollowControls -Records $Records -Own $Own -ServerNoah $ServerNoah -Skip $Skip -List }
        return
    }
    foreach ($rule in @($cases.Keys) | Where-Object { $Skip -notcontains $_ -and (!$Only -or $Only -ceq "rule $_") }) {
        $altered = @{}; foreach ($k in $Records.Keys) { $altered[$k] = $Records[$k] }
        $altered[$cases[[object]$rule].Who] = $cases[[object]$rule].Lines
        $on = @((Test-EnemyAi -Records $altered -Own $Own -ServerNoah $ServerNoah -Off $Skip).Failed | Where-Object { $_.Rule -eq $rule })
        $off = @((Test-EnemyAi -Records $altered -Own $Own -ServerNoah $ServerNoah -Off (@($Skip) + $rule)).Failed | Where-Object { $_.Rule -eq $rule })
        [pscustomobject]@{ Rule = $rule; Refused = $on.Count -gt 0 -and !$off.Count; Why = "$(@($on)[0].What)" }
    }
    if ($Skip -notcontains 7 -and (!$Only -or $Only -clike 'follow *')) { Test-EnemyFollowControls -Records $Records -Own $Own -ServerNoah $ServerNoah -Skip $Skip -Only $Only }
}

# Each control judges the whole record again, so each has a process of its own. One that returns nothing is a failure.
function Test-EnemyAiControlsApart {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Own, [string]$ServerNoah, [int[]]$Skip = @())
    $dir = Join-Path ([IO.Path]::GetTempPath()) "noah-controls-$PID"
    [void][IO.Directory]::CreateDirectory($dir)
    foreach ($who in @($Records.Keys)) { [IO.File]::WriteAllLines("$dir\$who.log", [string[]]@($Records[$who])) }
    [IO.File]::WriteAllText("$dir\controls.json", (@{ own = $Own; noah = $ServerNoah; skip = @($Skip) } | ConvertTo-Json))
    $names = @(Test-EnemyAiControls -Records $Records -Own $Own -ServerNoah $ServerNoah -Skip $Skip -List)
    $script = "$PSScriptRoot\Assert-EnemyAi.ps1"
    $names | ForEach-Object -ThrottleLimit 12 -Parallel {
        $name = $_
        $out = @(& pwsh -NoProfile -File $using:script -ControlDir $using:dir -Only $name 2>&1)
        $got = try { "$($out[-1])" | ConvertFrom-Json } catch { $null }
        if ($got -and $got.PSObject.Properties['Refused']) { $got }
        else { [pscustomobject]@{ Rule = $name; Refused = $false; Why = "NOT JUDGED: $(@($out | Select-Object -Last 3) -join ' | ')" } }
    }
    Remove-Item -LiteralPath $dir -Recurse -Force
}

if ($ControlDir) {
    $meta = Get-Content -LiteralPath "$ControlDir\controls.json" -Raw | ConvertFrom-Json -AsHashtable
    $records = @{}; foreach ($who in 'server', 'P1', 'P2', 'solo') { if (Test-Path -LiteralPath "$ControlDir\$who.log") { $records[$who] = [string[]][IO.File]::ReadAllLines("$ControlDir\$who.log") } }
    Test-EnemyAiControls -Records $records -Own $meta.own -ServerNoah $meta.noah -Skip ([int[]]@($meta.skip)) -Only $Only | ConvertTo-Json -Compress
}
elseif ($ServerLog) {
    $records = @{}
    foreach ($pair in @(@('server', $ServerLog), @('P1', $P1Log), @('P2', $P2Log), @('solo', $SoloLog))) { if ($pair[1]) { $records[$pair[0]] = @(@(Get-Content -LiteralPath $pair[1]) -cmatch ' event=(ai-\S+|speed|hit|target|spawn|death)( |$)') } }
    $skip = @(); if (!$SoloLog) { $skip = 4 }
    $native = [regex]::Match("$(@(@($records.server) -cmatch ' event=spawn .* side=player type=Player ')[0])", ' h=(\S+)').Groups[1].Value
    $r = Test-EnemyAi -Records $records -Own @{ P1 = $Noah1; P2 = $Noah2 } -ServerNoah $native -Off $skip
    $r.Notes | ForEach-Object { "note: $_" }
    $r.Failed | ForEach-Object { "FAIL rule $($_.Rule): $($_.What)" }
    if (!$r.Passed) { exit 1 }
    'passed'
}
