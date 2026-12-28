# Offline checker of v0.5.2-b step 08 (D9: the nearer player, a hit's pull, no flipping), on the lines of AiAudit.cs
# (ai-aim, ai-action) and HitAudit.cs (verdict).
#   pwsh -File Assert-Aim.ps1 -ServerLog <combat.log> -P1Log <combat.log> -P2Log <combat.log> [-Controls]
# It recomputes by itself whom each enemy has to go for, from the recorded distances, who took part (heard here within
# 2 s and with HP), the server's accepted hits and status ticks with the HP each took, and the times. It reads nothing the mod says about
# why. The numbers, fixed here: a hit counts for 3 s; the player who has the enemy keeps it until the other took more
# than 25 % more HP off it in them, or the holder's own hits have all run out; a pull takes it from the other player at
# most once a second; margin 0.5. Allowances: 0.05 in distance, 100 ms around the end of a hit's 3 s, 50 ms around the
# second, and 200 ms for a change that is due (a think and a record are a frame apart, and a player's place can arrive
# between them). A change that is not due gets no allowance.
# Failure kinds (each can fail alone):
#   data      no ai-aim line, or no enemy with both players to choose from
#   nearest   no hit counted, the other player was nearer by more than the margin and the enemy did not turn to them in time
#   hold      no hit counted, and the enemy changed target although nothing called for it (inside the margin)
#   pull      hits counted and the enemy did not go, in time, for the player they give it to, or left them
#   return    the last hit ran out, the other was nearer by more than the margin, and the enemy did not return in time
#   takeover  a pull took the enemy from the other player less than a second after the last one that did
#   gone      a player who could no longer be targeted was still the target
#   attack    an attack the server started did not start at the same player in both games, or with the server's facing
#   require   something the case has to show did not happen (-Require name=count)
param(
    [string]$ServerLog, [string]$P1Log, [string]$P2Log, [switch]$Controls, [string[]]$Require = @()
)
$ErrorActionPreference = 'Stop'
# That file has parameters of the same names: ours are kept across loading it.
$aimArgs = $ServerLog, $P1Log, $P2Log
. "$PSScriptRoot\Assert-EnemyAi.ps1"
$ServerLog, $P1Log, $P2Log = $aimArgs

function Get-AimNumber([string]$text) { [double]::Parse($text, [Globalization.CultureInfo]::InvariantCulture) }

# The server's lines as events, by enemy. An enemy is its record in one room.
function Get-AimEvents([string[]]$lines) {
    $byEnemy = [ordered]@{}
    foreach ($l in $lines) {
        $kind = if ($l.Contains(' event=ai-aim ')) { 'aim' } elseif ($l.Contains(' event=verdict ') -and $l.Contains(' type=hit ') -and $l.Contains(' refused=- ')) { 'hit' } else { continue }
        $e = @{ T = [long](Get-AiField $l 'utc'); Kind = $kind; Gen = (Get-AiField $l 'gen') }
        if ($kind -eq 'aim') {
            $e.To = [int]("$(Get-AiField $l 'to')" -replace '^P', '' -replace '\D', '0')
            $e.D = @(0.0, [double]::NaN, [double]::NaN); $e.Ok = @($false, $false, $false); $e.Dead = @($false, $false, $false)
            foreach ($n in 1, 2) {
                $p = Get-AiField $l "p$n"
                if (!$p) { continue }
                $conn, $age, $hp, $max = $p -split ','
                $e.D[$n] = Get-AimNumber (Get-AiField $l "d$n")
                $e.Dead[$n] = [int]$max -gt 0 -and [int]$hp -le 0
                $e.Ok[$n] = $conn -eq '1' -and (Get-AimNumber $age) -lt 2 -and !$e.Dead[$n]
            }
        } else {
            # A status tick carries no attack and no impact. It counts like a hit, with what it took.
            $e.Tick = (Get-AiField $l 'attack') -eq '0' -and (Get-AiField $l 'hit') -eq '0.0'
            $e.By = [int](Get-AiField $l 'player')
            $e.Amount = [int](Get-AiField $l 'before') - [int](Get-AiField $l 'after')
            if ($e.Amount -le 0) { continue }
        }
        $at = [regex]::Match($l, ' event=\S+ at=(\S+)').Groups[1].Value
        $key = "$(if ($kind -eq 'aim') { $at })|$(Get-AiField $l 'gen')"
        # A verdict names no room in the same words: it goes to the enemy of that record seen last.
        if ($kind -eq 'hit') { $key = @($byEnemy.Keys | Where-Object { $_.EndsWith("|$(Get-AiField $l 'gen')") -and $byEnemy[$_].Count })[-1]; if (!$key) { continue } }
        if (!$byEnemy.Contains($key)) { $byEnemy[$key] = [Collections.Generic.List[object]]::new() }
        $byEnemy[$key].Add($e)
    }
    $byEnemy
}

function Test-Aim {
    param([System.Collections.IDictionary]$Records, [string[]]$Require = @(), [switch]$NoAttacks)
    $margin = .5; $slack = .05; $pull = 3000; $second = 1000; $due = 200
    $failed = [System.Collections.Generic.List[object]]::new(); $notes = [System.Collections.Generic.List[string]]::new()
    function Fail([string]$kind, [string]$what) { $failed.Add([pscustomobject]@{ Kind = $kind; What = $what }) }
    # burnOnlyP: samples in which P, farther off than the margin, had the enemy by status ticks alone. burnHeldP: the
    # same at any distance, with nothing of the other's counting. outburnP: the enemy went over to P, who had just hit for
    # real, while all that still counted of the holder's was ticks.
    # weakP: a hit of the other's that left the enemy with P. overP: the enemy went over to P, who had just hit, while the
    # other's hits still counted. agedP: it went over to P with no new hit, as the other's ran out.
    $count = [ordered]@{ enemies = 0; samples = 0; toP1 = 0; toP2 = 0; held = 0; pullsP1 = 0; pullsP2 = 0; returnsP1 = 0; returnsP2 = 0; weakP1 = 0; weakP2 = 0; overP1 = 0; overP2 = 0; agedP1 = 0; agedP2 = 0; takeovers = 0; withheld = 0; goneDead = 0; goneAway = 0; gonePulled = 0; farPullsP1 = 0; farPullsP2 = 0; burnOnlyP1 = 0; burnOnlyP2 = 0; burnHeldP1 = 0; burnHeldP2 = 0; outburnP1 = 0; outburnP2 = 0 }
    $starts = [Collections.Generic.List[int]]::new(); $returns = [Collections.Generic.List[int]]::new(); $gones = [Collections.Generic.List[int]]::new(); $apart = [Collections.Generic.List[int]]::new(); $between = [Collections.Generic.List[int]]::new()
    $byEnemy = Get-AimEvents @($Records.server)
    # The first place of each kind, for the altered copies.
    $marks = @{}
    function Mark-Aim([string]$kind, $e, [int]$from, [int]$to) { if (!$marks[$kind]) { $marks[$kind] = @{ Gen = $e.Gen; T = $e.T; From = $from; To = $to } } }
    # Staying with the old target is only wrong while the other stays nearer by more than the margin: an altered copy of a
    # switch is made where that holds for the whole altered stretch.
    function Stays($events, $e, [int]$from, [int]$to) { !@($events | Where-Object { $_.Kind -eq 'aim' -and $_.T -ge $e.T -and $_.T -lt $e.T + 800 -and !($_.D[$from] - $_.D[$to] -gt $margin + $slack) }).Count }
    # Whom the hits no older than $age ms give the enemy to: the holder unless the other took more than 25 % more, and
    # without a holder the one who took more. 0 when none counts, 3 when either is right.
    function Winner($hits, [long]$t, [int]$age, [int]$holder, $ok) {
        $sum = @(0, 0, 0); foreach ($h in $hits) { if ($t - $h.T -lt $age) { $sum[$h.By] += $h.Amount } }
        if (!$sum[1] -and !$sum[2]) { return 0 }
        if ($holder -and $ok[$holder]) { if ($sum[3 - $holder] -gt $sum[$holder] * 1.25) { return 3 - $holder }; return $holder }
        if ($sum[1] -gt $sum[2]) { return 1 }; if ($sum[2] -gt $sum[1]) { return 2 }
        return 3
    }
    foreach ($key in $byEnemy.Keys) {
        $hits = [Collections.Generic.List[object]]::new(); $holder = 0; $takenAt = [long]::MinValue / 2; $last = $null; $shown = 0
        $late = $null; $counting = 0; $endedPlayer = 0; $ranOut = 0L; $lastHit = 0L; $goneAt = $null; $both = $false
        $farAll = $true; $farSamples = 0; $held = $false
        foreach ($e in $byEnemy[$key]) {
            $t = $e.T
            if ($e.Kind -eq 'hit') {
                $by = $e.By
                if (!$last -or !$last.Ok[$by]) { continue }
                $hits.Add($e); $lastHit = $t
                if ($shown -and $shown -ne $by -and (Winner $hits $t 3000 $shown $last.Ok) -eq $shown) { $count["weakP$shown"]++ }
                continue
            }
            $count.samples++
            $to = $e.To; $ok = $e.Ok
            if ($ok[1] -and $ok[2]) { if (!$both) { $both = $true; $count.enemies++ } }
            # One who may no longer be targeted loses what they dealt.
            foreach ($n in 1, 2) { if (!$ok[$n] -and $hits.RemoveAll({ param($h) $h.By -eq $n }) -and $shown -eq $n) { $count.gonePulled++ } }
            if (!$ok[1] -and !$ok[2]) { $holder = 0; $last = $e; $shown = $to; $late = $null; continue }
            [void]$hits.RemoveAll({ param($h) $t - $h.T -ge 3100 })
            # Where a hit ends inside the 100 ms allowance, who has more need not go one way from 2900 to 3100 ms: two hits
            # that run out a few ms apart give a winner only between them. So every length is tried at which what counts changes.
            $ages = [Collections.Generic.SortedSet[int]]::new(); [void]$ages.Add(2900); [void]$ages.Add(3100)
            foreach ($h in $hits) { $d = [int]($t - $h.T); if ($d -ge 2900 -and $d -lt 3100) { [void]$ages.Add($d); [void]$ages.Add($d + 1) } }
            $may = @(@(foreach ($a in $ages) { Winner $hits $t $a $holder $ok }) | Select-Object -Unique)
            $now = Winner $hits $t 3000 $holder $ok
            $from = if ($holder -and $ok[$holder]) { $holder } else { 0 }
            # The one the places alone give.
            $byPlace = @(); $placeWhy = 'hold'
            if ($from) {
                $other = 3 - $from
                if ($ok[$other] -and $e.D[$from] - $e.D[$other] -gt $margin + $slack) { $byPlace = @($other); $placeWhy = 'nearest' }
                elseif ($ok[$other] -and $e.D[$from] - $e.D[$other] -ge $margin - $slack) { $byPlace = @($from, $other) }
                else { $byPlace = @($from) }
            } else {
                $near = @(1, 2 | Where-Object { $ok[$_] } | Sort-Object { $e.D[$_] })
                $byPlace = @($near | Where-Object { $e.D[$_] -le $e.D[$near[0]] + $(if ($last) { $slack } else { $margin + $slack }) })
                $placeWhy = if ($holder) { 'gone' } else { 'nearest' }
            }
            $allowed = @(); $blocked = $false
            foreach ($w in $may) {
                if ($w -eq 0) { $allowed += $byPlace }
                elseif ($w -eq 3) { $allowed += @(1, 2 | Where-Object { $ok[$_] }) }
                elseif ($from -and $w -ne $from) {
                    $since = $t - $takenAt
                    if ($since -lt $second + 50) { $allowed += $from; if ($since -lt $second - 50) { $blocked = $true } }
                    if ($since -ge $second - 50) { $allowed += $w }
                }
                else { $allowed += $w }
            }
            $allowed = @($allowed | Select-Object -Unique)
            $why = if (@($may -ne 0).Count) { 'pull' } elseif ($ranOut -and $placeWhy -eq 'nearest' -and $t -lt $ranOut + 1000) { 'return' } else { $placeWhy }
            if ($blocked -and !$held) { $count.withheld++ }
            $held = $blocked

            if ($now -and $to -in 1, 2 -and $ok[3 - $to] -and $e.D[$to] - $e.D[3 - $to] -gt $margin + $slack -and !@($hits | Where-Object { !$_.Tick -and $t - $_.T -lt 3000 }).Count -and @($hits | Where-Object { $_.By -eq $to -and $t - $_.T -lt 3000 }).Count) { $count["burnOnlyP$to"]++ }
            if ($now -and $to -in 1, 2) {
                $counted = @($hits | Where-Object { $t - $_.T -lt 3000 })
                if ($counted.Count -and !@($counted | Where-Object { !$_.Tick -or $_.By -ne $to }).Count) { $count["burnHeldP$to"]++ }
            }
            # A spell of counted hits: from the first until none counts.
            if ($now -and !$counting) { $counting = 1; $farAll = $true; $farSamples = 0 }
            if ($now -and $to -in 1, 2 -and $ok[3 - $to]) { if ($e.D[$to] - $e.D[3 - $to] -gt $margin + $slack) { $farSamples++ } else { $farAll = $false } }
            if (!$now -and $counting) {
                if ($farAll -and $farSamples -ge 10 -and $shown) { $count["farPullsP$shown"]++ }
                $counting = 0; $ranOut = $t; $endedPlayer = $shown
            }

            $changed = $last -and $to -ne $shown
            if ($last -and $shown -and !$ok[$shown] -and $null -eq $goneAt) {
                $goneAt = @{ T = $t; Of = $shown }
                if ($ok[3 - $shown]) { Mark-Aim 'gone' $e $shown (3 - $shown) }
                if ($e.Dead[$shown]) { $count.goneDead++ } else { $count.goneAway++ }
            }
            if ($to -notin $allowed) {
                if ($changed) {
                    $kind = if ($why -eq 'pull') { if ($t - $takenAt -lt $second) { 'takeover' } else { 'pull' } } else { 'hold' }
                    Fail $kind "$key turned to P$to at $t, allowed: $($allowed -join '/') (d1 $($e.D[1]), d2 $($e.D[2]))"
                    $late = $null
                } else {
                    if (!$late) { $late = @{ T = $t; Why = $why; Said = $false } }
                    if (!$late.Said -and $t - $late.T -gt $due) {
                        $kind = if ($goneAt) { 'gone' } else { $late.Why }
                        Fail $kind "$key still went for P$to $($t - $late.T) ms after it was due to turn, at $t (d1 $($e.D[1]), d2 $($e.D[2]))"
                        $late.Said = $true
                    }
                }
            } else {
                $late = $null
                if ($changed -and $to -in 1, 2) {
                    $recent = @($hits | Where-Object { $_.By -eq $to -and $t - $_.T -le $due })
                    if ($goneAt) { $gones.Add([int]($t - $goneAt.T)) }
                    elseif ($now) {
                        $count["pullsP$to"]++
                        if ($recent.Count) {
                            $starts.Add([int]($t - $recent[-1].T))
                            if (@($hits | Where-Object { $_.By -ne $to -and $t - $_.T -lt 3000 }).Count) { $count["overP$to"]++ }
                            $had = @($hits | Where-Object { $_.By -eq $shown -and $t - $_.T -lt 3000 })
                            if ($had.Count -and !@($had | Where-Object { !$_.Tick }).Count -and @($recent | Where-Object { !$_.Tick }).Count) { $count["outburnP$to"]++ }
                            if ($shown) { Mark-Aim 'pull' $e $shown $to }
                        } elseif ($shown) { $count["agedP$to"]++ }
                    } else {
                        $count["toP$to"]++
                        if ($ranOut -and $to -ne $endedPlayer -and $t -lt $ranOut + 1000) {
                            $count["returnsP$endedPlayer"]++; $returns.Add([int]($t - $lastHit)); $ranOut = 0
                            if (Stays $byEnemy[$key] $e $shown $to) { Mark-Aim 'return' $e $shown $to }
                        } elseif ($shown -and (Stays $byEnemy[$key] $e $shown $to)) { Mark-Aim 'nearest' $e $shown $to }
                    }
                } elseif (!$now -and $to -and $ok[1] -and $ok[2] -and $e.D[$to] - $e.D[3 - $to] -gt .1 -and $e.D[$to] - $e.D[3 - $to] -lt $margin - $slack) { $count.held++; Mark-Aim 'hold' $e $to (3 - $to) }
            }
            # A pull that changed players, as the record shows it, starts the second.
            if ($changed -and $now -and $from -and $to -in 1, 2 -and $to -ne $from) { if ($takenAt -gt 0) { $between.Add([int]($t - $takenAt)) }; $takenAt = $t; $count.takeovers++; Mark-Aim 'takeover' $e $from $to }
            if ($goneAt -and $to -ne $goneAt.Of) { $goneAt = $null }
            if ($to) { $holder = $to }
            $shown = $to; $last = $e
        }
    }
    if (!$count.samples) { Fail 'data' 'no ai-aim line' }
    elseif (!$count.enemies) { Fail 'data' 'no enemy with both players to choose from' }

    # Attacks: rule 7 of step 05 (same enemy, same skill, same player, in time), then the facing of each matched pair.
    $attacks = @{ P1 = 0; P2 = 0 }; $turnless = @{}
    $served = @(if (!$NoAttacks) { Starts $Records.server | Where-Object { (Get-AiAim $_) -in 'P1', 'P2' } })
    if ($served.Count) {
        $follow = Get-EnemyFollow ([ordered]@{ server = @($Records.server); P1 = @($Records.P1); P2 = @($Records.P2) })
        foreach ($f in $follow.Failed) { Fail 'attack' "$f" }
    }
    foreach ($who in 'P1', 'P2') {
        $mine = @(Starts $Records[$who])
        foreach ($s in $served) {
            $gen = Get-AiField $s 'gen'; $skill = Get-AiField $s 'skill'; $at = [long](Get-AiField $s 'utc')
            $copy = @($mine | Where-Object { (Get-AiField $_ 'gen') -ceq $gen -and (Get-AiField $_ 'skill') -ceq $skill -and [long](Get-AiField $_ 'utc') -ge $at - 20 -and [long](Get-AiField $_ 'utc') -le $at + 300 })[0]
            if (!$copy) { continue }   # rule 7 has judged that
            $attacks[$who]++
            $way = Get-AiField $s 'way'; $seen = Get-AiField $copy 'way'
            if (!$way -or !$seen) { Fail 'attack' "$gen $skill at $($at): no facing recorded" }
            elseif ($way -cne $seen) { Fail 'attack' "$gen $skill at $($at): the server's enemy faced $way, $who's copy $seen" }
        }
        foreach ($l in $mine) {
            $side = Get-AiField $l 'side'; $way = Get-AiField $l 'way'
            if ($side -in 'Left', 'Right' -and $side -cne $way) { $turnless["$who $(Get-AiField $l 'skill')"]++ }
        }
    }
    foreach ($l in $served) { $side = Get-AiField $l 'side'; if ($side -in 'Left', 'Right' -and $side -cne (Get-AiField $l 'way')) { $turnless["server $(Get-AiField $l 'skill')"]++ } }
    $count.attacksP1 = $attacks.P1; $count.attacksP2 = $attacks.P2
    $count.attacksAtP1 = @($served | Where-Object { (Get-AiAim $_) -eq 'P1' }).Count; $count.attacksAtP2 = @($served | Where-Object { (Get-AiAim $_) -eq 'P2' }).Count
    function Span($a) { if ($a.Count) { $s = @($a | Sort-Object); "min $($s[0]), middle $($s[[int][Math]::Floor($s.Count / 2)]), max $($s[-1]) over $($s.Count)" } else { 'none' } }
    $notes.Add("from a hit to the enemy turning to the attacker (ms): $(Span $starts)")
    $notes.Add("from the last hit to the enemy turning back to the nearer player (ms): $(Span $returns)")
    $notes.Add("from a target being gone to the other taken (ms): $(Span $gones)")
    $notes.Add("between two changes of one enemy by a pull (ms): $(Span $between)")
    $notes.Add("attacks not facing the side their target stood on, by process and skill: $(if ($turnless.Count) { @($turnless.Keys | Sort-Object | ForEach-Object { "$_ x$($turnless[$_])" }) -join '; ' } else { 'none' })")
    foreach ($r in $Require | ForEach-Object { $_ -split ',' } | Where-Object { $_ }) {
        $name, $least = $r -split '='
        if (!$count.Contains($name)) { Fail 'require' "no count called $name" } elseif ($count[$name] -lt [int]$least) { Fail 'require' "$name is $($count[$name]), at least $least is needed" }
    }
    [pscustomobject]@{ Failed = $failed; Notes = $notes; Counts = $count; Marks = $marks; Passed = !$failed.Count }
}

# For each kind of failure one altered copy of the real records that has to be refused for it.
function Test-AimControls {
    param([System.Collections.IDictionary]$Records, [switch]$NoAttacks)
    $real = Test-Aim -Records $Records -NoAttacks:$NoAttacks
    # The enemy's target is rewritten over a stretch.
    function Say-To($lines, $mark, [int]$to, [long]$from, [long]$until) {
        @($lines | ForEach-Object {
            if ($_.Contains(' event=ai-aim ') -and $_.Contains(" gen=$($mark.Gen) ") -and ($t = [long](Get-AiField $_ 'utc')) -ge $from -and $t -lt $until) { $_ -replace ' to=\S+', " to=P$to" } else { $_ } })
    }
    $cases = [ordered]@{ data = @{ server = @($Records.server | Where-Object { !$_.Contains(' event=ai-aim ') }) } }
    if ($m = $real.Marks.nearest) { $cases.nearest = @{ server = (Say-To $Records.server $m $m.From $m.T ($m.T + 800)) } }
    if ($m = $real.Marks.hold) { $cases.hold = @{ server = (Say-To $Records.server $m $m.To $m.T ($m.T + 1)) } }
    if ($m = $real.Marks.pull) { $cases.pull = @{ server = (Say-To $Records.server $m $m.From $m.T ($m.T + 700)) } }
    if ($m = $real.Marks.return) { $cases.return = @{ server = (Say-To $Records.server $m $m.From $m.T ($m.T + 700)) } }
    if ($m = $real.Marks.gone) { $cases.gone = @{ server = (Say-To $Records.server $m $m.From $m.T ($m.T + 700)) } }
    if ($m = $real.Marks.takeover) {
        # The other player takes far more 300 ms after a takeover and the enemy turns back at once: that is too soon.
        $hit = @($Records.server | Where-Object { $_.Contains(' event=verdict ') -and $_.Contains(" gen=$($m.Gen) ") -and $_.Contains(' type=hit ') -and $_.Contains(' refused=- ') })[0]
        $again = $hit -replace '^utc=\d+', "utc=$($m.T + 300)" -replace ' player=\d', " player=$($m.From)" -replace ' before=\d+', ' before=100000' -replace ' after=\d+', ' after=1'
        $lines = Say-To $Records.server $m $m.From ($m.T + 300) ($m.T + 900)
        $cases.takeover = @{ server = @(@($lines) + $again | Sort-Object { [long](Get-AiField $_ 'utc') } -Stable) }
    }
    if (@($Records.server | Where-Object { $_.Contains(' event=verdict ') -and $_.Contains(' type=hit ') }).Count) {
        # Who dealt what, turned round: each player's hits and amounts are given to the other.
        $cases.'pull, amounts swapped' = @{ server = @($Records.server | ForEach-Object { if ($_.Contains(' event=verdict ') -and $_.Contains(' type=hit ')) { if ($_ -match ' player=1 ') { $_ -replace ' player=1 ', ' player=2 ' } else { $_ -replace ' player=2 ', ' player=1 ' } } else { $_ } }) }
        # Status ticks left out: refused where they decided who had the enemy.
        $ticks = @($Records.server | Where-Object { $_.Contains(' event=verdict ') -and $_.Contains(' attack=0 hit=0.0 ') -and $_.Contains(' refused=- ') })
        if ($ticks.Count -and $real.Counts.burnOnlyP1 + $real.Counts.burnOnlyP2) { $cases.'pull, without ticks' = @{ server = @($Records.server | Where-Object { !($_.Contains(' event=verdict ') -and $_.Contains(' attack=0 hit=0.0 ')) }) } }
        # The enemy given to whoever hit it last, as long as that hit counts. Only a record in which the last one to hit
        # was ever not the one to have the enemy can be altered this way.
        if ($real.Counts.weakP1 + $real.Counts.weakP2) {
            $newest = @{}
            $cases.'pull, newest attacker' = @{ server = @($Records.server | ForEach-Object {
                if ($_.Contains(' event=verdict ') -and $_.Contains(' type=hit ') -and $_.Contains(' refused=- ')) { $newest[(Get-AiField $_ 'gen')] = @{ T = [long](Get-AiField $_ 'utc'); By = (Get-AiField $_ 'player') }; $_ }
                elseif ($_.Contains(' event=ai-aim ') -and ($n = $newest[(Get-AiField $_ 'gen')]) -and [long](Get-AiField $_ 'utc') - $n.T -lt 3000) { $_ -replace ' to=\S+', " to=P$($n.By)" }
                else { $_ }
            }) }
        }
    }
    $start = @(@(if (!$NoAttacks) { Starts $Records.P1 }) | Where-Object { (Get-AiField $_ 'way') -in 'Left', 'Right' })[0]
    if ($start) {
        $turned = $start -replace ' way=(Left|Right)', $(if ($start -match ' way=Left') { ' way=Right' } else { ' way=Left' })
        $cases.'attack, facing' = @{ P1 = @($Records.P1 | ForEach-Object { if ($_ -ceq $start) { $turned } else { $_ } }) }
    }
    $start = @(@(if (!$NoAttacks) { Starts $Records.P2 }) | Where-Object { (Get-AiAim $_) -in 'self', 'partner' })[0]
    if ($start) {
        $turned = if ((Get-AiAim $start) -eq 'self') { $start -replace ' at=self ', ' at=partner ' } else { $start -replace ' at=partner ', ' at=self ' }
        $cases.'attack, player' = @{ P2 = @($Records.P2 | ForEach-Object { if ($_ -ceq $start) { $turned } else { $_ } }) }
    }
    $cases.require = @{}
    foreach ($name in 'data', 'nearest', 'hold', 'pull', 'pull, amounts swapped', 'pull, newest attacker', 'pull, without ticks', 'return', 'takeover', 'gone', 'attack, facing', 'attack, player', 'require') {
        if (!$cases.Contains($name)) { [pscustomobject]@{ Name = $name; Judged = $false; Refused = $false; Why = 'the record has no place to alter' }; continue }
        $altered = @{}; foreach ($k in $Records.Keys) { $altered[$k] = if ($cases[$name].ContainsKey($k)) { $cases[$name][$k] } else { $Records[$k] } }
        $need = if ($name -eq 'require') { 'takeovers=1000000' } else { @() }
        $kind = $name -replace ',.*'
        $got = @((Test-Aim -Records $altered -Require $need -NoAttacks:$NoAttacks).Failed | Where-Object Kind -EQ $kind)
        $had = @($real.Failed | Where-Object Kind -EQ $kind)
        [pscustomobject]@{ Name = $name; Judged = $true; Refused = $got.Count -gt $had.Count; Why = "$(@($got)[0].What)" }
    }
}

if ($ServerLog) {
    $records = @{}
    foreach ($pair in @(@('server', $ServerLog), @('P1', $P1Log), @('P2', $P2Log))) { $records[$pair[0]] = @(@(Get-Content -LiteralPath $pair[1]) -cmatch ' event=(ai-\S+|verdict|spawn|death|left|removed|forced)( |$)') }
    $r = Test-Aim -Records $records -Require $Require
    "counts: $($r.Counts | ConvertTo-Json -Compress)"
    $r.Notes | ForEach-Object { "note: $_" }
    $r.Failed | Select-Object -First 30 | ForEach-Object { "FAIL $($_.Kind): $($_.What)" }
    if ($Controls) { Test-AimControls -Records $records | ForEach-Object { "control $($_.Name): $(if (!$_.Judged) { 'not judged' } elseif ($_.Refused) { 'refused' } else { 'NOT REFUSED' }) - $($_.Why)" } }
    if (!$r.Passed) { "$($r.Failed.Count) failures"; exit 1 }
    'passed'
}
