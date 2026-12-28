# v0.5.2-b step 06: judges the three combat records of one stretch of fighting (HitAudit.cs). Offline: it reads lines only.
#   Get-NoahHits $records [-OwnChanges] [-NoMinimums]   $records = @{ P1 = lines; P2 = lines; server = lines }
#       -> @{ Failures = 'rule: text' ...; Counts = per player and overall; Notes }
#   Test-NoahHitControls $records   every rule refused on an altered copy, for that very reason
# A tick has hit handle 0.0: only the packet counter stops its repeat. An accessory's explosion has no attack but has a handle.
# -OwnChanges allows the server's world to take HP itself (a trap); -NoMinimums judges the rules only.
$global:NoahHitMinimums = [ordered]@{ normal = 30; projectile = 20; multi = 10; skill = 5; status = 10; lingering = 5; dot = 1; passive = 1; overkill = 1; combo = 1 }

function ConvertFrom-HitLine([string]$line) {
    $h = @{}
    foreach ($m in [regex]::Matches($line, '(?<=^| )([A-Za-z]+)=(\S*)')) { $h[$m.Groups[1].Value] = $m.Groups[2].Value }
    $h
}

function Get-NoahHits($records, [switch]$OwnChanges, [switch]$NoMinimums) {
    $fail = [Collections.Generic.List[string]]::new(); $notes = [Collections.Generic.List[string]]::new(); $counts = [ordered]@{}
    $server = @($records.server | Where-Object { $_ -match ' event=(verdict|hp|spawn|death|left|removed) ' } | ForEach-Object { ConvertFrom-HitLine $_ })
    $verdicts = @($server | Where-Object { $_.event -eq 'verdict' })
    $byPacket = @{}; foreach ($v in $verdicts) { $k = "$($v.player)|$($v.counter)"; if (!$byPacket.ContainsKey($k)) { $byPacket[$k] = [Collections.Generic.List[object]]::new() }; $byPacket[$k].Add($v) }
    $accepted = @($verdicts | Where-Object { $_.type -eq 'hit' -and $_.refused -eq '-' })
    $inflight = 0; $inflightBy = [ordered]@{ P1 = 0; P2 = 0 }; $notAlive = 0; $seen = @{}
    foreach ($v in $verdicts) {
        if ($v.refused -ne '-') {
            if ($v.refused -eq 'enemy_not_alive') { $notAlive++ } else { $fail.Add("refused: P$($v.player)'s $($v.type) counter $($v.counter) was refused: $($v.refused)") }
        }
    }
    foreach ($v in $accepted) {
        # The kill stage adds its own enemies (dev_) to a room the server has already cleared; only those may be hit there.
        if ($v.cleared -ne '0' -and $v.gen -notlike 'dev_*') { $fail.Add("cleared: a hit was judged in a cleared room (P$($v.player) counter $($v.counter))") }
        if ($v.hit -ne '0.0') {
            $k = "$($v.player)|$($v.visit)|$($v.attack)|$($v.hit)|$($v.gen)"
            if ($seen.ContainsKey($k)) { $fail.Add("twice: the impact $k took HP twice") }; $seen[$k] = 1
        }
        $floor = if ([int]$v.flags -band 2) { 1 } else { 0 }
        if ([int]$v.after -ne [Math]::Max($floor, [int]$v.before - [int]$v.amount)) { $fail.Add("amount: P$($v.player) counter $($v.counter) took $($v.before) to $($v.after) with $($v.amount)") }
    }

    # Every change of a server enemy's HP is an accepted hit or the server's own recorded one, and they join up.
    # A hit is refused as enemy_not_alive only if the server's enemy is then at 0 or gone; anything else is a lost hit.
    # It counts as on its way (inflight) if the other player's accepted hit brought that enemy to 0 at most 1 s before.
    $chain = @{}; $own = 0; $heals = 0; $of = @{}; $gone = @{}; $killer = @{}
    foreach ($r in $server) {
        if ($r.event -eq 'spawn') { if ($r.gen -ne '-') { $of[$r.h] = $r.gen; $gone.Remove($r.gen) }; continue }
        if ($r.event -in 'death', 'left', 'removed') { if ($of.ContainsKey($r.h)) { $gone[$of[$r.h]] = 1 }; continue }
        if ($r.event -eq 'verdict') {
            if ($r.type -eq 'hit' -and $r.refused -eq 'enemy_not_alive') {
                if (!(($chain.ContainsKey($r.gen) -and $chain[$r.gen] -le 0) -or $gone.ContainsKey($r.gen))) { $fail.Add("alive: P$($r.player)'s hit counter $($r.counter) on $($r.gen) was refused as not alive while the server's enemy had $($chain[$r.gen]) HP") }
                $k = $killer[$r.gen]
                if ($k -and $k.player -ne $r.player -and [long]$r.utc - [long]$k.utc -ge 0 -and [long]$r.utc - [long]$k.utc -le 1000) { $inflight++; $inflightBy["P$($r.player)"]++ }
            }
            if ($r.type -ne 'hit' -or $r.refused -ne '-') { continue }
            if ([int]$r.after -le 0) { $killer[$r.gen] = $r }
            if ($chain.ContainsKey($r.gen) -and $chain[$r.gen] -ne [int]$r.before) { $fail.Add("ledger: $($r.gen) went from $($chain[$r.gen]) to $($r.before) with nothing to account for it") }
            $chain[$r.gen] = [int]$r.after; continue
        }
        if ($r.from -eq '-') { $gone.Remove($r.gen); $killer.Remove($r.gen) }
        else {
            if ($chain.ContainsKey($r.gen) -and $chain[$r.gen] -ne [int]$r.from) { $fail.Add("ledger: $($r.gen) went from $($chain[$r.gen]) to $($r.from) with nothing to account for it") }
            if ($r.why -eq '?') { $fail.Add("ledger: $($r.gen) went from $($r.from) to $($r.to) by nothing that was recorded") }
            elseif ($r.why -match 'damage:') { $own++; if (!$OwnChanges) { $fail.Add("ledger: the server's own world took HP from $($r.gen): $($r.why)") } }
            elseif ($r.why -match 'heal:') { $heals++ }
        }
        $chain[$r.gen] = [int]$r.to
    }
    $counts.ownChanges = $own; $counts.heals = $heals

    $perPlayer = @{}
    foreach ($p in 1, 2) {
        $who = "P$p"; $c = [ordered]@{}
        $lines = @($records[$who] | Where-Object { $_ -match ' event=(impact|sent|cast) ' } | ForEach-Object { ConvertFrom-HitLine $_ })
        $sent = @($lines | Where-Object { $_.event -eq 'sent' -and $_.forged -eq '0' })
        $impacts = @($lines | Where-Object { $_.event -eq 'impact' })
        $casts = @{}; foreach ($l in $lines) { if ($l.event -eq 'cast' -and $l.from -in 'noah', 'lilliput') { $casts[$l.skill] = $l } }
        foreach ($s in $sent) {
            $v = $byPacket["$p|$($s.counter)"]
            if (!$v) { $fail.Add("lost: $who's $($s.type) counter $($s.counter) reached no verdict") }
            elseif ($v.Count -ne 1) { $fail.Add("lost: $who's counter $($s.counter) has $($v.Count) verdicts") }
        }
        # What this player's game took off its copies, against what it told: once each, the same amount.
        $took = @{}; $odd = @{}; $made = @{}; $skipped = 0; $killing = 0
        # A copy made again just after its killing hit, the kill not yet judged by the server, is touched by the same impact
        # once more and takes nothing: no damage was called. Where the same impact did take damage, only that one counts.
        $damaged = @{}; foreach ($i in $impacts) { if ($i.dmg -ne '-') { $damaged["$($i.gen)|$($i.hit)"] = 1 } }
        foreach ($i in $impacts) {
            if ($i.from -eq 'partner' -or $i.heal -eq '1' -or $i.gimmick -eq '1' -or $i.attackerType -match '^(Enemy|Boss|Gimmick)') { continue }
            if ($i.cleared -ne '0') { $skipped++; continue }
            $k = "$($i.gen)|$($i.hit)"
            if ($i.dmg -eq '-' -and $damaged.ContainsKey($k)) { continue }
            $calls = @(if ($i.dmg -ne '-') { $i.dmg -split ',' | ForEach-Object { [int]($_ -split '@')[0] } })
            $n, $of = $i.of -split '/'
            if ($calls.Count -ne [int]$of) { if (!$odd.ContainsKey($i.frame + '|' + $i.gen)) { $odd[$i.frame + '|' + $i.gen] = @{ Keys = @{}; Sum = ($calls | Measure-Object -Sum).Sum } }; $odd[$i.frame + '|' + $i.gen].Keys[$k] = 1; continue }
            $amount = $calls[[int]$n - 1]
            if ($amount -lt 1) { continue }
            # The impacts in the order they were taken, to say of each accepted hit what made it (a tick's handle is 0.0).
            if (!$made.ContainsKey($k)) { $made[$k] = [Collections.Generic.List[object]]::new() }
            $made[$k].Add(@{ Amount = $amount; Impact = $i })
            if (!$took.ContainsKey($k)) { $took[$k] = [Collections.Generic.List[int]]::new() }
            $took[$k].Add($amount)
            if ($i.hpAfter -eq '0') { $killing++ }
        }
        $told = @{}
        foreach ($s in $sent) { if ($s.type -eq 'hit' -and $s.cleared -eq '0') { $k = "$($s.gen)|$($s.hit)"; if (!$told.ContainsKey($k)) { $told[$k] = [Collections.Generic.List[int]]::new() }; $told[$k].Add([int]$s.amount) } }
        $oddKeys = @{}; foreach ($o in $odd.Values) { foreach ($k in $o.Keys.Keys) { $oddKeys[$k] = 1 } }
        foreach ($o in $odd.Values) {
            $sum = 0; foreach ($k in @($o.Keys.Keys)) { if ($told.ContainsKey($k)) { $sum += ($told[$k] | Measure-Object -Sum).Sum; $told.Remove($k) } }
            if ($sum -ne $o.Sum) { $fail.Add("once: $who's game took $($o.Sum) in a batch and told $sum") }
        }
        foreach ($k in @($took.Keys)) {
            $a = @($took[$k] | Sort-Object) -join ','; $b = if ($told.ContainsKey($k)) { @($told[$k] | Sort-Object) -join ',' } else { '' }
            if ($a -ne $b) { $fail.Add("once: $who's game took [$a] for $k and told [$b]") }
        }
        foreach ($k in @($told.Keys)) { if (!$took.ContainsKey($k)) { $fail.Add("once: $who told a hit its game did not take: $k") } }
        $c.impacts = [int](@($took.Values | ForEach-Object { $_.Count }) | Measure-Object -Sum).Sum
        $c.killingImpacts = $killing; $c.clearedSkipped = $skipped; $c.batchesByOrder = $odd.Count

        $mine = @($accepted | Where-Object { $_.player -eq "$p" })
        $attacks = @{}
        foreach ($v in $verdicts) {
            if ($v.player -ne "$p" -or $v.refused -ne '-') { continue }
            if ($v.type -eq 'attack') { $attacks[$v.attack] = $v; continue }
            if ($v.attack -ne '0' -and !$attacks.ContainsKey($v.attack)) { $fail.Add("attack: $who's accepted hit counter $($v.counter) names an attack that was not told before it") }
        }
        foreach ($name in $global:NoahHitMinimums.Keys) { $c[$name] = 0 }
        $groups = @{}; $window = [Collections.Generic.List[object]]::new(); $c.kills = 0; $c.unjoined = 0; $c.identified = 0
        $skillOf = @{}; $attackOf = @{}
        foreach ($v in $mine) {
            $i = $null; $queue = $made["$($v.gen)|$($v.hit)"]
            if ($queue) { for ($q = 0; $q -lt $queue.Count; $q++) { if ($queue[$q].Amount -eq [int]$v.amount) { $i = $queue[$q].Impact; $queue.RemoveAt($q); break } } }
            if ([int]$v.after -le 0) { $c.kills++ }
            if (!$i) {
                $c.unjoined++
                if (!$oddKeys.ContainsKey("$($v.gen)|$($v.hit)")) { $fail.Add("join: $who's accepted hit counter $($v.counter) has no impact of that amount") }
                continue
            }
            $cast = $casts[$i.skill]
            # No attack: a status tick, or a passive's own effect (an accessory's explosion carries no skill).
            if ($v.attack -eq '0') {
                if ($i.attackerType -eq 'StatusEffect') { $c.dot++ }
                elseif ($i.passive -eq '1') { $c.passive++ }
                else { $fail.Add("other: $who's hit counter $($v.counter) with no attack is neither a status tick nor a passive's: $($i.attackerType) from $($i.from)") }
                continue
            }
            # Identity: within a visit one attack number is one of the game's skill handles and the other way round, the
            # Lilliput told is the one that hit, and the skill is one this player's own Noah or Lilliput cast.
            $a = "$($v.visit)|$($v.attack)"; $s = "$($v.visit)|$($i.skill)"
            if ($skillOf.ContainsKey($a) -and $skillOf[$a] -ne $i.skill) { $fail.Add("identity: $who's attack $($v.attack) is skill $($skillOf[$a]) and skill $($i.skill)") }
            if ($attackOf.ContainsKey($s) -and $attackOf[$s] -ne $v.attack) { $fail.Add("identity: $who's skill $($i.skill) is attack $($attackOf[$s]) and attack $($v.attack)") }
            $skillOf[$a] = $i.skill; $attackOf[$s] = $v.attack; $c.identified++
            if ($attacks[$v.attack] -and $attacks[$v.attack].smn -ne $i.smn) { $fail.Add("identity: $who's attack $($v.attack) was told of $($attacks[$v.attack].smn) and $($i.smn) made its hit") }
            if (!$cast) { $fail.Add("identity: $who's hit counter $($v.counter) is of skill $($i.skill), which no Noah or Lilliput of its own cast") }
            if ($cast -and $cast.type -eq 'Normal') { $c.normal++ } elseif ($cast) { $c.skill++ }
            if ($i.bullet -eq '1') { $c.projectile++ }
            if ($i.status -ne '-') { $c.status++ }
            if ($i.from -eq 'none') { $c.lingering++ }
            if ($i.passive -eq '1') { $c.passive++ }
            $g = "$($v.attack)|$($v.gen)"; $groups[$g] = 1 + [int]$groups[$g]
            if ([int]$v.after -eq 0 -and [int]$v.amount -gt [int]$v.before) { $c.overkill++ }
            if ($i.smn -ne '-') {
                $window.Add(@([long]$v.utc, $i.smn, $v.attack))
                $near = @($window | Where-Object { [long]$v.utc - $_[0] -le 4000 })
                if (@($near | ForEach-Object { $_[1] } | Sort-Object -Unique).Count -ge 3) { $c.combo++; $window.Clear() }
            }
        }
        $c.multi = @($groups.Values | Where-Object { $_ -ge 2 }).Count
        $c.accepted = $mine.Count
        $perPlayer[$p] = $mine; $counts[$who] = $c
        if (!$NoMinimums) {
            if ($skipped -and !$c.impacts) { $fail.Add("minimum: $who has no impact in an uncleared room") }
            foreach ($name in $global:NoahHitMinimums.Keys) { if ($c[$name] -lt $global:NoahHitMinimums[$name]) { $fail.Add("minimum $name`: $who has $($c[$name]), wanted $($global:NoahHitMinimums[$name])") } }
        }
    }
    $both = 0; $byGen = @{}; foreach ($v in $perPlayer[2]) { if (!$byGen.ContainsKey($v.gen)) { $byGen[$v.gen] = [Collections.Generic.List[long]]::new() }; $byGen[$v.gen].Add([long]$v.utc) }
    foreach ($v in $perPlayer[1]) { if ($byGen.ContainsKey($v.gen)) { $t = [long]$v.utc; if (@($byGen[$v.gen] | Where-Object { [Math]::Abs($_ - $t) -le 500 }).Count) { $both++ } } }
    $counts.together = $both; $counts.inflight = $inflight; $counts.inflightBy = $inflightBy; $counts.notAlive = $notAlive
    if (!$accepted.Count) { $fail.Add('nothing: no hit was accepted, so no rule had anything to judge') }
    if (!$NoMinimums) {
        if (!$both) { $fail.Add('minimum together: the two players never hit one enemy within 500 ms') }
        if (!$inflight) { $fail.Add('minimum inflight: no hit was on its way when the other player''s killed') }
    }
    @{ Failures = @($fail); Counts = $counts; Notes = @($notes) }
}

function Test-NoahHitControls($records) {
    $base = Get-NoahHits $records
    function Alter([string]$who, [scriptblock]$change) {
        $copy = @{ P1 = @($records.P1); P2 = @($records.P2); server = @($records.server) }
        $copy[$who] = @(& $change @($records[$who]))
        $copy
    }
    function Refused($copy, [string]$rule) { $r = Get-NoahHits $copy; @($r.Failures -like "$rule*").Count -gt @($base.Failures -like "$rule*").Count }
    # The first line that matches, changed or (with $null) dropped.
    function Edit-First($lines, [string]$match, [scriptblock]$to) {
        $done = $false
        foreach ($l in $lines) { if (!$done -and $l -match $match) { $done = $true; $n = & $to $l; if ($null -ne $n) { $n } } else { $l } }
    }
    $hit = ' event=verdict .* refused=- type=hit '
    $told = ' event=sent .* forged=0 type=hit '
    $out = [ordered]@{}
    $out['an impact that was not told'] = Refused (Alter 'P1' { param($l) Edit-First $l $told { param($x) $null } }) 'once'
    $first = ConvertFrom-HitLine (@($records.P1 -match "$told.* cleared=0" -notmatch ' hit=0\.0 ')[0])
    $again = " event=impact .* gen=$($first.gen) .* hit=$([regex]::Escape($first.hit)) .* dmg=\d"
    $out['a second impact with damage on one hit'] = Refused (Alter 'P1' { param($l) Edit-First $l $again { param($x) $x; $x } }) 'once'
    $out['a hit told that no impact made'] = Refused (Alter 'P2' { param($l) Edit-First $l $told { param($x) $x; $x -replace ' hit=\S+', ' hit=999999.1' } }) 'once'
    $out['a hit that reached no verdict'] = Refused (Alter 'server' { param($l) Edit-First $l $hit { param($x) $null } }) 'lost'
    $out['one impact taken twice'] = Refused (Alter 'server' { param($l) Edit-First $l ' refused=- type=hit .* hit=(?!0\.0 )' { param($x) $x; $x } }) 'twice'
    $out['a wrong amount taken'] = Refused (Alter 'server' { param($l) Edit-First $l $hit { param($x) $x -replace ' after=\d+', ' after=999999' } }) 'amount'
    $out['another refusal'] = Refused (Alter 'server' { param($l) Edit-First $l $hit { param($x) $x -replace ' refused=- ', ' refused=unknown_attack ' } }) 'refused'
    $out['a hit in a cleared room'] = Refused (Alter 'server' { param($l) Edit-First $l "$hit.* gen=(?!dev_)" { param($x) $x -replace ' cleared=0', ' cleared=1' } }) 'cleared'
    $out['HP gone by nothing recorded'] = Refused (Alter 'server' { param($l) Edit-First $l $hit { param($x) $x; "utc=1 frame=1 seq=1 role=server event=hp at=x gen=$((ConvertFrom-HitLine $x).gen) from=$((ConvertFrom-HitLine $x).after) to=1 max=9 why=?" } }) 'ledger'
    $out['a hit of an attack never told'] = Refused (Alter 'server' { param($l) @($l | Where-Object { $_ -notmatch ' refused=- type=attack ' }) }) 'attack'
    $out['no projectile'] = Refused (Alter 'P1' { param($l) @($l -replace ' bullet=1 ', ' bullet=0 ') }) 'minimum projectile'
    # A tick or a passive's effect is what may come with no attack: with no passive said of any, its hits are neither.
    $out['a hit with no attack that is neither tick nor passive'] = Refused (Alter 'P1' { param($l) @($l -replace ' passive=1 ', ' passive=0 ') }) 'other'
    $out['a hit taken with another amount than its impact'] = Refused (Alter 'server' { param($l) Edit-First $l $hit { param($x) $x -replace ' amount=\d+', ' amount=999999' } }) 'join'
    $out['HP before a hit not what was left'] = Refused (Alter 'server' { param($l) Edit-First $l $hit { param($x) $x -replace ' before=\d+', ' before=999999' } }) 'ledger'
    $out['the players never on one enemy at once'] = Refused (Alter 'server' { param($l) @($l | ForEach-Object { if ($_ -match ' event=verdict .* player=2 ') { $_ -replace '^utc=(\d)', 'utc=9$1' } else { $_ } }) }) 'minimum together'
    # Identity, from two accepted hits of P1's of different attacks and skills.
    $with = @($records.server | Where-Object { $_ -match ' player=1 refused=- type=hit .* attack=[1-9]\d* hit=(?!0\.0 )' } | ForEach-Object { ConvertFrom-HitLine $_ })
    $one = $with[0]; $other = @($with | Where-Object { $_.visit -eq $one.visit -and $_.attack -ne $one.attack -and $_.hit -ne $one.hit })[-1]
    $skill = @($records.P1 | Where-Object { $_ -match " event=impact .* gen=$($one.gen) .* hit=$([regex]::Escape($one.hit)) " } | ForEach-Object { (ConvertFrom-HitLine $_).skill })[0]
    $out['a hit naming another attack of the same player'] = Refused (Alter 'server' { param($l) Edit-First $l " counter=$($one.counter) slot=1 " { param($x) $x -replace " attack=$($one.attack) ", " attack=$($other.attack) " } }) 'identity'
    $lilliputs = @{}; foreach ($x in @($records.server -match ' player=1 refused=- type=attack .* smn=sm_')) { $lilliputs[(ConvertFrom-HitLine $x).attack] = 1 }
    $lilliput = @($with | Where-Object { $lilliputs.ContainsKey($_.attack) })[0]
    $out['an attack told with another Lilliput'] = Refused (Alter 'server' { param($l) Edit-First $l " refused=- type=attack .* attack=$($lilliput.attack) " { param($x) $x -replace ' smn=\S+', ' smn=sm_ChrOther0' } }) 'identity'
    $out['a hit of a skill nobody of its own cast'] = Refused (Alter 'P1' { param($l) @($l | Where-Object { $_ -notmatch " event=cast .* skill=$([regex]::Escape($skill)) " }) }) 'identity'
    # A refusal as not alive: of an enemy that still has HP, and after a kill by the sender itself or by the other.
    function Extra([string]$match, [string]$player) {
        Alter 'server' { param($l) $done = $false; foreach ($x in @($l | Where-Object { $_ -notmatch ' refused=enemy_not_alive ' })) { $x; if (!$done -and $x -match $match) { $done = $true; $p = if ($player) { $player } else { (ConvertFrom-HitLine $x).player }; $x -replace ' player=\d ', " player=$p " -replace ' refused=- ', ' refused=enemy_not_alive ' -replace ' counter=\d+', ' counter=999999999' } } }
    }
    $out['a hit refused as not alive while the enemy lives'] = Refused (Extra ' refused=- type=hit .* after=[1-9]') 'alive'
    $kill = @($records.server | Where-Object { $_ -match ' refused=- type=hit .* after=0 ' })[0]
    if ($kill) {
        $killed = ConvertFrom-HitLine $kill; $by = " counter=$($killed.counter) slot=$($killed.slot) "
        $own = Get-NoahHits (Extra $by $killed.player); $theirs = Get-NoahHits (Extra $by "$(3 - [int]$killed.player)")
        $out['only its own kill before a late hit'] = [bool](@($own.Failures -like 'minimum inflight*').Count -and !@($theirs.Failures -like 'minimum inflight*').Count -and !@($own.Failures -like 'alive*').Count)
    } else { $out['only its own kill before a late hit'] = $false }
    $out['nothing accepted'] = Refused (Alter 'server' { param($l) @() }) 'nothing'
    $out
}
