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
#   7 follow    from 1 s after the withheld period, each attack the server starts is started by both games' copies, at the
#               same player ("P1" there is "self" in P1 and "partner" in P2); at least 3 are compared. A game is compared
#               only up to its own last line. A copy that was flinching or gone then is named and printed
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
#  14 nearest   every choice of a target on the server, by the distances written with it: never the server's own Noah,
#               and no other player more than 0.02 nearer. Each player is chosen at least once while 2 units nearer or
#               farther than the other
# Printed, not judged: how long from one attack's start to the same enemy's next, on the server and in solo (condition A).
# -Skip leaves rules out of a run of part of the case; a run without "solo" among its records is one.
param([string]$ServerLog, [string]$P1Log, [string]$P2Log, [string]$SoloLog, [string]$Noah1, [string]$Noah2)

function Get-AiField([string]$line, [string]$name) { [regex]::Match($line, "(^| )$name=(\S*)").Groups[2].Value }
# An ai-action line holds "at=" twice: the room first, then whom the skill is aimed at.
function Get-AiAim([string]$line) { [regex]::Match($line, '^.* at=(\S*)').Groups[1].Value }
function Get-AiLines([string[]]$lines, [string]$event) { @($lines | Where-Object { (Get-AiField $_ 'event') -ceq $event }) }

function Test-EnemyAi {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Own = @{}, [int[]]$Off = @(), [string]$ServerNoah)
    $failed = [System.Collections.Generic.List[object]]::new(); $notes = [System.Collections.Generic.List[string]]::new()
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
    # An attack starts where the running skill changes to one.
    function Starts($lines) { @(Get-AiLines $lines 'ai-action' | Where-Object { (Get-AiField $_ 'skill') -ne '-' -and (Get-AiField $_ 'skill') -cne (Get-AiField $_ 'wasskill') }) }
    function At($l) { [long](Get-AiField $l 'utc') }
    $server = @($Records.server)
    if ($held.Count -and $stop) {
        $from = (At $stop) + 1000; $to = (At $server[-1]) - 1000; $compared = 0; $late = 0
        foreach ($l in Starts $server | Where-Object { (At $_) -ge $from -and (At $_) -le $to -and (Get-AiAim $_) -in 'P1', 'P2' }) {
            $compared++
            foreach ($who in 'P1', 'P2') {
                if ($t0 = At $l) { if ($t0 -gt (At @($Records[$who])[-1]) - 600) { continue } }
                $want = if ((Get-AiAim $l) -ceq $who) { 'self' } else { 'partner' }
                $t = At $l
                $same = @(Get-AiLines $Records[$who] 'ai-action' | Where-Object { (Get-AiField $_ 'gen') -ceq (Get-AiField $l 'gen') -and (Get-AiField $_ 'skill') -ceq (Get-AiField $l 'skill') -and (At $_) -ge $t - 200 -and (At $_) -le $t + 600 })[0]
                $mine = @(Get-AiLines $Records[$who] 'ai-enemy' | Where-Object { (Get-AiField $_ 'gen') -ceq (Get-AiField $l 'gen') })
                if (!$same -and $mine.Count -and !@($mine | Where-Object { (At $_) -ge $t }).Count) { $notes.Add("follow: $who's $(Get-AiField $l 'gen') was gone at $t") }
                elseif (!$same -and @($mine | Where-Object { [Math]::Abs((At $_) - $t) -le 1000 -and (Get-AiField $_ 'reaction') -eq '1' }).Count) { $notes.Add("follow: $who's $(Get-AiField $l 'gen') was flinching at $t") }
                elseif (!$same) { Fail 7 "$who did not start $(Get-AiField $l 'skill') of $(Get-AiField $l 'gen') at $t" }
                else { $late = [Math]::Max($late, (At $same) - $t); if ((Get-AiAim $same) -cne $want) { Fail 7 "$who aimed $(Get-AiField $l 'gen') at $(Get-AiAim $same), the server at $(Get-AiAim $l)" } }
            }
        }
        if ($compared -lt 3) { Fail 7 "only $compared attacks could be compared" }
        $notes.Add("follow: $compared server attacks compared, the latest copy started $late ms after")
    } else { Fail 7 'no withheld period to restore from' }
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
    $said = @{}; $last = @{}
    foreach ($l in @($server -cmatch ' event=(target|ai-target)( |$)')) {
        $h = Get-AiField $l 'h'
        if ($l -cmatch ' event=target ') { $last[$h] = $l; continue }
        $to = Get-AiField $l 'to'
        if ($to -in 'P1', 'P2' -and $last[$h] -and (At $l) - (At $last[$h]) -le 100) { $said[(Get-AiField $last[$h] 'to')] = $to }
    }
    $judged = 0; $unlisted = 0; $far = @{ P1 = 0; P2 = 0 }
    foreach ($l in Get-AiLines $server 'target') {
        $to = Get-AiField $l 'to'
        $players = @{}; foreach ($c in (Get-AiField $l 'candidates') -split ';') { $h, $d = $c -split ':'; if ($h -and $h -cne $ServerNoah) { $players[$h] = [double]::Parse($d, [Globalization.CultureInfo]::InvariantCulture) } }
        if ($to -ceq $ServerNoah) { Fail 14 "$(Get-AiField $l 'h') chose the server's own Noah at $(Get-AiField $l 'utc')"; continue }
        if (!$players.Count) { $unlisted++; continue }
        if ($to -in '-', '') { continue }
        $judged++
        $near = ($players.Values | Measure-Object -Minimum -Maximum)
        if (!$players.Contains($to) -or $players[$to] -gt $near.Minimum + 0.02) { Fail 14 "$(Get-AiField $l 'h') chose $to at $(Get-AiField $l 'utc'), with $(Get-AiField $l 'candidates')"; continue }
        $who = $said[$to]
        if ($who -in 'P1', 'P2' -and $near.Maximum - $near.Minimum -ge 2) { $far[$who]++ }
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
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Own, [string]$ServerNoah, [int[]]$Skip = @())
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
        7 = @{ Who = 'P1'; Lines = @($Records.P1 | Where-Object { !($_ -match 'event=ai-action' -and [long](Get-AiField $_ 'utc') -ge $after) }) }
        8 = @{ Who = 'server'; Lines = @($server | Where-Object { $_ -notmatch 'event=ai-target .* to=P2' }) }
        9 = @{ Who = 'server'; Lines = (With 'server' "utc=$dark event=ai-action gen=altered skill=altered wasskill=- camera=1") }
        10 = @{ Who = 'P1'; Lines = (With 'P1' "utc=$mid event=hit h=altered side=player hpBefore=10 hpAfter=9") }
        11 = @{ Who = 'server'; Lines = (With 'server' "utc=$mid event=ai-second updates=1 physics=1 standin=1") }
        12 = @{ Who = 'P1'; Lines = @($Records.P1 | ForEach-Object { if ($_ -match 'event=ai-enemy ' -and [long](Get-AiField $_ 'utc') -ge $after - 1000) { $_ -replace ' hp=(\d+)', ' hp=9$1' } else { $_ } }) }
        13 = @{ Who = 'server'; Lines = (With 'server' "utc=$([long](Get-AiField @($Records.P2)[-1] 'utc') + 5000) event=ai-enemy gen=altered target=P2 hp=1 x=0 y=0") }
        14 = @{ Who = 'server'; Lines = (With 'server' "utc=$mid event=target h=altered to=far candidates=far:9.00;near:1.00") }
    }
    foreach ($rule in @($cases.Keys) | Where-Object { $Skip -notcontains $_ }) {
        $altered = @{}; foreach ($k in $Records.Keys) { $altered[$k] = $Records[$k] }
        $altered[$cases[[object]$rule].Who] = $cases[[object]$rule].Lines
        $on = @((Test-EnemyAi -Records $altered -Own $Own -ServerNoah $ServerNoah -Off $Skip).Failed | Where-Object { $_.Rule -eq $rule })
        $off = @((Test-EnemyAi -Records $altered -Own $Own -ServerNoah $ServerNoah -Off (@($Skip) + $rule)).Failed | Where-Object { $_.Rule -eq $rule })
        [pscustomobject]@{ Rule = $rule; Refused = $on.Count -gt 0 -and !$off.Count; Why = "$(@($on)[0].What)" }
    }
}

if ($ServerLog) {
    $records = @{}
    foreach ($pair in @(@('server', $ServerLog), @('P1', $P1Log), @('P2', $P2Log), @('solo', $SoloLog))) { if ($pair[1]) { $records[$pair[0]] = @(@(Get-Content -LiteralPath $pair[1]) -cmatch ' event=(ai-\S+|speed|hit|target|spawn)( |$)') } }
    $skip = @(); if (!$SoloLog) { $skip = 4 }
    $native = [regex]::Match("$(@(@($records.server) -cmatch ' event=spawn .* side=player type=Player ')[0])", ' h=(\S+)').Groups[1].Value
    $r = Test-EnemyAi -Records $records -Own @{ P1 = $Noah1; P2 = $Noah2 } -ServerNoah $native -Off $skip
    $r.Notes | ForEach-Object { "note: $_" }
    $r.Failed | ForEach-Object { "FAIL rule $($_.Rule): $($_.What)" }
    if (!$r.Passed) { exit 1 }
    'passed'
}
