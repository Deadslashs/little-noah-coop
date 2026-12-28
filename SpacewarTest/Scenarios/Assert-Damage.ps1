# v0.5.2-b step 07: judges the three combat records of one stretch of play (HurtAudit.cs). Offline: it reads lines only.
#   Get-NoahDamage $records            $records = @{ P1 = lines; P2 = lines; server = lines }
#       -> @{ Failures = 'rule: text' ...; Counts; Delays (ms); Windows (ms of protection after a hit) }
#   Test-NoahDamageControls $records   every rule refused on an altered copy, for that very reason
#   Test-NoahOneSwing $p1 $p2 $server  whether one attack of one enemy took HP from both Noahs (two nhit lines, the server's lines)
#   Test-NoahSwingControls             the same, refused on altered copies
# A loss is one DamageHp call inside UpdateHit on a game's own Noah. A status effect's ticks ignore the protection.
function ConvertFrom-HurtLine([string]$line) {
    $h = @{}
    foreach ($m in [regex]::Matches($line, '(?<=^| )([A-Za-z]+)=(\S*)')) { $h[$m.Groups[1].Value] = $m.Groups[2].Value }
    $h
}
function Get-NoahCalls([string]$calls) { @([regex]::Matches($calls, '(damage|heal):(\d+)@(\d+)') | ForEach-Object { [pscustomobject]@{ Kind = $_.Groups[1].Value; Amount = [int]$_.Groups[2].Value; From = [int]$_.Groups[3].Value } }) }

# The game's number display has one place for each digit, so a number is the digits that appear in one frame.
function Test-NoahNumber($lines, [int]$amount, [long]$from, [long]$until) {
    foreach ($frame in @($lines | Where-Object { $_.event -eq 'popup' -and [long]$_.utc -ge $from -and [long]$_.utc -le $until } | Group-Object { $_.frame })) {
        $left = [Collections.Generic.List[string]]@($frame.Group | ForEach-Object { $_.value })
        if (!@("$amount".ToCharArray() | Where-Object { !$left.Remove("$_") }).Count) { return $true }
    }
    $false
}

# From when to when a character effect was on a Noah, from its "nh" records, which are written when something changes.
# One that had not ended when the records did is left out.
function Get-NoahSpans($looks, [string]$id) {
    $from = $null; $room = $null
    foreach ($l in $looks) {
        $on = @("$($l.flash)" -split ',') -contains $id
        if ($on -and $null -eq $from) { $from = [long]$l.utc; $room = $l.at }
        elseif (!$on -and $null -ne $from) { if ([long]$l.utc - $from -ge 200) { [pscustomobject]@{ From = $from; Until = [long]$l.utc; At = $room } }; $from = $null }
    }
}

# The attack of this enemy that ran on the server at that moment: the time its last skill started, unless that skill had
# ended before. A game's copy plays an attack a little later than the server, so an end may lie up to 200 ms back.
function Get-NoahSwing($server, [string]$enemy, [long]$at) {
    $start = $null
    foreach ($line in $server) {
        if ($line -notmatch ' event=ai-action ') { continue }
        $l = ConvertFrom-HurtLine $line
        if ($l.gen -ne $enemy) { continue }
        if ([long]$l.utc -gt $at) { break }
        if ($l.skill -ne '-') { $start = [long]$l.utc } elseif ($null -ne $start -and $at - [long]$l.utc -gt 200) { $start = $null }
    }
    $start
}
# Two losses close together are not enough: both must name the same enemy and fall in the same attack of it on the server.
function Test-NoahOneSwing([string]$p1, [string]$p2, $server) {
    $a = ConvertFrom-HurtLine $p1; $b = ConvertFrom-HurtLine $p2
    $why = if (!$p1 -or !$p2) { 'not both were hit' }
        elseif ($a.attacker -ne $b.attacker) { "two enemies, $($a.attacker) and $($b.attacker)" }
        else {
            $x = Get-NoahSwing $server $a.attacker ([long]$a.utc); $y = Get-NoahSwing $server $b.attacker ([long]$b.utc)
            if ($null -eq $x -or $null -eq $y) { "no attack of $($a.attacker) ran on the server then" }
            elseif ($x -ne $y) { "two attacks of $($a.attacker), started at $x and $y" }
        }
    [pscustomobject]@{ One = !$why; Text = $(if ($why) { $why } else { "$($a.attacker), one attack started at $x on the server; the losses $($a.utc) and $($b.utc), $([Math]::Abs([long]$a.utc - [long]$b.utc)) ms apart" }) }
}
function Test-NoahSwingControls([string]$p1, [string]$p2, $server) {
    $x = [long](ConvertFrom-HurtLine $p1).utc; $y = [long](ConvertFrom-HurtLine $p2).utc; $enemy = (ConvertFrom-HurtLine $p1).attacker
    $start = Get-NoahSwing $server $enemy $x
    $begin = @($server | Where-Object { $_ -match "^utc=$start .* event=ai-action .* gen=$enemy " })[0]
    # The second loss is put 900 ms later, and a second attack starts between the two and is still running then.
    $second = if ($y -ge $x) { @($p1, ($p2 -replace "^utc=\d+", "utc=$($x + 900)")) } else { @(($p1 -replace "^utc=\d+", "utc=$($y + 900)"), $p2) }
    $first = [Math]::Min($x, $y)
    $between = @($server | Where-Object { [long](ConvertFrom-HurtLine $_).utc -le $first }) + ($begin -replace '^utc=\d+', "utc=$($first + 400)")
    [ordered]@{
        'an untouched copy (passes)' = (Test-NoahOneSwing $p1 $p2 $server).One
        'another enemy hit the second player' = (Test-NoahOneSwing $p1 ($p2 -replace ' attacker=\S+', ' attacker=ge_other') $server).Text -match '^two enemies'
        'a second attack started between the two losses' = (Test-NoahOneSwing $second[0] $second[1] $between).Text -match '^two attacks'
        'the server recorded no attack of that enemy' = (Test-NoahOneSwing $p1 $p2 @($server | Where-Object { $_ -notmatch " event=ai-action .* gen=$enemy " })).Text -match '^no attack'
        'only one player was hit' = (Test-NoahOneSwing $p1 '' $server).Text -match '^not both'
    }
}

# Whether a game was in that room then: the room of the last look it recorded before. A game that has gone elsewhere (to
# town after its Noah fell, say) rightly shows nothing of the other player.
function Test-NoahThere($lines, [string]$room, [long]$at) {
    $last = @($lines | Where-Object { $_.event -eq 'nh' -and [long]$_.utc -le $at } | Select-Object -Last 1)
    !$last.Count -or $last[0].at -eq $room
}

function Get-NoahDamage($records) {
    $fail = [Collections.Generic.List[string]]::new()
    $delays = @{ partner = [Collections.Generic.List[int]]::new(); server = [Collections.Generic.List[int]]::new(); blinkFrom = [Collections.Generic.List[int]]::new(); blinkUntil = [Collections.Generic.List[int]]::new() }
    $windows = [Collections.Generic.List[int]]::new()
    $counts = [ordered]@{ developer = 0; filled = 0; losses = 0; heals = 0; refusedByProtection = 0; lethal = 0; revived = 0; P1 = 0; P2 = 0 }
    $parsed = @{}
    foreach ($w in 'P1', 'P2', 'server') { $parsed[$w] = @($records[$w] | Where-Object { $_ -match ' event=(nh|nhit|popup|hsent|hshown|hjudged|nset) ' } | ForEach-Object { ConvertFrom-HurtLine $_ }) }

    # No Noah but a game's own is ever hit: not the copy of the partner, not one of the server's.
    foreach ($w in 'P1', 'P2', 'server') {
        foreach ($l in @($parsed[$w] | Where-Object { $_.event -eq 'nhit' -and $_.calls -ne '-' -and ($w -eq 'server' -or $_.who -ne 'own') })) { $fail.Add("elsewhere: $w's $($l.who) Noah took $($l.calls)") }
    }
    foreach ($p in 1, 2) {
        $w = "P$p"; $other = "P$(3 - $p)"
        $mine = $parsed[$w]; $theirs = $parsed[$other]; $server = $parsed.server
        $own = @($mine | Where-Object { $_.event -eq 'nh' -and $_.who -eq 'own' })
        $copy = @($theirs | Where-Object { $_.event -eq 'nh' -and $_.who -eq 'partner' })
        $told = @($server | Where-Object { $_.event -eq 'nh' -and $_.who -eq $w })
        # A batch of hits writes one line per hit with the same calls: taken once.
        $batches = @($mine | Where-Object { $_.event -eq 'nhit' -and $_.who -eq 'own' -and $_.calls -ne '-' -and $_.of -like '1/*' })
        $sent = @($mine | Where-Object { $_.event -eq 'hsent' -and $_.forged -eq '0' })
        $calls = @(foreach ($b in $batches) { foreach ($c in Get-NoahCalls $b.calls) { if ($c.Amount -gt 0) { [pscustomobject]@{ Line = $b; Call = $c } } } })
        $told29 = @($sent | Where-Object { !([int]$_.what -band 8) })
        if ($calls.Count -ne $told29.Count) { $fail.Add("told: $w's game took or gave HP $($calls.Count) times and told $($told29.Count)") }
        for ($i = 0; $i -lt [Math]::Min($calls.Count, $told29.Count); $i++) {
            $c = $calls[$i]; $s = $told29[$i]; $heal = $c.Call.Kind -eq 'heal'
            if ($heal) { $counts.heals++ } else { $counts.losses++; $counts["P$p"]++ }
            if ([int]$s.amount -ne $c.Call.Amount -or ([int]$s.what -band 1) -ne [int]$heal -or $s.hp -ne $c.Line.hpAfter) { $fail.Add("told: $w's $($c.Call.Kind) of $($c.Call.Amount) to $($c.Line.hpAfter) was told as what=$($s.what) amount=$($s.amount) hp=$($s.hp)") }
            $lethal = !$heal -and [int]$c.Line.hpAfter -eq 0 -and [int]$c.Line.hpBefore -gt 0
            if ($lethal -ne [bool]([int]$s.what -band 4)) { $fail.Add("lethal: $w's hit from $($c.Line.hpBefore) to $($c.Line.hpAfter) was told with what=$($s.what)") }
            $v = @($server | Where-Object { $_.event -eq 'hjudged' -and $_.player -eq "$p" -and $_.counter -eq $s.counter })
            if (!$v.Count -or $v[0].refused -ne '-') { $fail.Add("judged: the server did not take $w's counter $($s.counter): $(if ($v.Count) { $v[0].refused } else { 'no verdict' })") }
            # The server numbers what it passes on itself: the other game's message is known by what it carries.
            $same = { param($l) $l.sentms -eq $s.sentms -and $l.what -eq $s.what -and $l.hp -eq $s.hp -and $l.amount -eq $s.amount }
            $shown = @($theirs | Where-Object { $_.event -eq 'hshown' -and $_.slot -eq "$p" -and (& $same $_) })
            $elsewhere = !(Test-NoahThere $theirs $c.Line.at ([long]$c.Line.utc + 100))
            if ($elsewhere) { if (@($shown | Where-Object { $_.dropped -ne 'another_room' }).Count) { $fail.Add("shown: $other showed $w's counter $($s.counter) from a room it had left") }; continue }
            if ($shown.Count -ne @($told29 | Where-Object { & $same $_ }).Count -or @($shown | Where-Object { $_.dropped -ne '-' }).Count) { $fail.Add("shown: $other showed $w's counter $($s.counter) $($shown.Count) times$(if ($shown.Count) { ", $($shown[0].dropped)" })"); continue }
            $at = [long]$c.Line.utc
            if (!([int]$s.what -band 16)) {
                if (!(Test-NoahNumber $theirs $c.Call.Amount ($at - 100) ($at + 1500))) { $fail.Add("popup: $other has no number $($c.Call.Amount) for $w's $($c.Call.Kind) at $at") }
                if (!(Test-NoahNumber $mine $c.Call.Amount ($at - 500) ($at + 500))) { $fail.Add("popup: $w's own game showed no number $($c.Call.Amount) at $at") }
            }
            if (!$heal) {
                $near = { param($l) [long]$l.utc - $at -ge -100 -and [long]$l.utc - $at -le 1500 }
                # The flash is what the struck game's own Noah got with this hit.
                $before = @($own | Where-Object { [long]$_.utc -lt $at } | Select-Object -Last 1)
                $had = @("$($before.flash)" -split ',')
                $new = @($own | Where-Object { & $near $_ } | ForEach-Object { $_.flash -split ',' } | Where-Object { $_ -ne '-' -and $had -notcontains $_ } | Sort-Object -Unique)
                $got = @($copy | Where-Object { & $near $_ } | ForEach-Object { $_.flash -split ',' })
                foreach ($id in $new) { if ($got -notcontains $id) { $fail.Add("flash: $other's copy of $w had no effect $id at $at") } }
                $pose = @($own | Where-Object { & $near $_ } | ForEach-Object { $_.anim } | Where-Object { $_ -match 'amage|ead' } | Sort-Object -Unique)
                if ($pose.Count -and !@($copy | Where-Object { (& $near $_) -and $pose -contains $_.anim }).Count) { $fail.Add("pose: $other's copy of $w never took $($pose -join '/') at $at") }
            }
        }
        # The pictures that stay as long as something holds (the blinking, a status) are on the partner's copy for as long
        # as on the struck game's own Noah, and never without it.
        foreach ($id in 'nohit', 'burn') {
            $mineAt = @(Get-NoahSpans $own $id); $theirsAt = @(Get-NoahSpans $copy $id)
            foreach ($a in $mineAt) {
                $m = @($theirsAt | Where-Object { $_.From - $a.From -ge -100 -and $_.From - $a.From -le 800 } | Select-Object -First 1)
                if (!$m.Count -and $a.Until -gt [long]$theirs[-1].utc - 800) { continue }   # the records ended while the copy's was still on
                if (!$m.Count -and $a.From -le [long]$theirs[0].utc) { continue }   # they had not begun recording
                if (!$m.Count -and !(Test-NoahThere $parsed[$other] $a.At $a.From)) { continue }   # the other game was elsewhere
                if (!$m.Count) { $fail.Add("blink: $other's copy of $w never showed $id from $($a.From)") }
                elseif ($m[0].Until - $a.Until -lt -300 -or $m[0].Until - $a.Until -gt 400) { $fail.Add("blink: $id lasted $($a.Until - $a.From) ms on $w's Noah and $($m[0].Until - $m[0].From) ms on $other's copy, from $($a.From)") }
                else { $delays.blinkFrom.Add($m[0].From - $a.From); $delays.blinkUntil.Add($m[0].Until - $a.Until) }
            }
            foreach ($b in $theirsAt) {
                if ($b.From -le [long]$own[0].utc) { continue }   # the struck game had not begun recording
                if (!@($mineAt | Where-Object { $b.From - $_.From -ge -100 -and $b.From -le $_.Until + 800 }).Count) { $fail.Add("blink: $other's copy of $w showed $id from $($b.From) and $w's own Noah did not") }
            }
        }
        # Protection: nothing but a status effect's tick takes HP while it runs.
        foreach ($b in @($mine | Where-Object { $_.event -eq 'nhit' -and $_.who -eq 'own' -and $_.heal -eq '0' -and $_.attackerType -ne 'StatusEffect' -and [double]$_.protectedBefore -gt 0 })) {
            if (@(Get-NoahCalls $b.calls | Where-Object { $_.Kind -eq 'damage' -and $_.Amount -gt 0 }).Count) { $fail.Add("protected: $w's Noah lost HP with $($b.protectedBefore) s of protection left ($($b.calls))") }
            else { $counts.refusedByProtection++ }
        }
        # How long the protection after a hit lasted: from the hit to the first look without it.
        foreach ($c in @($calls | Where-Object { $_.Call.Kind -eq 'damage' -and $_.Line.attackerType -ne 'StatusEffect' -and [int]$_.Line.hpAfter -gt 0 })) {
            $at = [long]$c.Line.utc; $on = $false
            foreach ($l in @($own | Where-Object { [long]$_.utc -ge $at -and [long]$_.utc -le $at + 6000 })) {
                if ($l.protected -eq '1') { $on = $true } elseif ($on) { $windows.Add([long]$l.utc - $at); break }
            }
        }
        # Every change of the own Noah's HP between two looks has a message with that HP. Named exceptions: a developer's
        # setting, a change of the most HP (the game then works the HP out anew) and the game filling Noah up outside play
        # or on arriving in another room.
        for ($i = 1; $i -lt $own.Count; $i++) {
            $was = $own[$i - 1]; $now = $own[$i]
            if ($was.hp -eq $now.hp -or $was.max -ne $now.max) { continue }
            $at = [long]$now.utc
            if (@($sent | Where-Object { $_.hp -eq $now.hp -and [Math]::Abs([long]$_.utc - $at) -le 500 }).Count) { continue }
            if (@($mine | Where-Object { $_.event -eq 'nset' -and $_.hp -eq $now.hp -and $at - [long]$_.utc -ge -100 -and $at - [long]$_.utc -le 1000 }).Count) { $counts.developer++; continue }
            if ($now.hp -eq $now.max -and ($now.state -ne 'Main' -or $was.at -ne $now.at)) { $counts.filled++; continue }
            $fail.Add("silent: $w's HP went from $($was.hp) to $($now.hp) at $at with no message (state $($now.state))")
        }
        # The partner's copy and the server come to the struck game's HP, unless it changed again first.
        for ($i = 0; $i -lt $own.Count; $i++) {
            if ($i -gt 0 -and $own[$i].hp -eq $own[$i - 1].hp) { continue }
            if ($i -eq 0) { continue }
            $at = [long]$own[$i].utc; $hp = [int]$own[$i].hp
            $next = @($own[($i + 1)..($own.Count)] | Where-Object { $_ -and [int]$_.hp -ne $hp } | Select-Object -First 1)
            $until = if ($next.Count) { [long]$next[0].utc } else { [long]::MaxValue }
            if ($until - $at -lt 1500) { continue }
            # The game filling Noah up outside play or on arriving in another room is nothing that happened to him.
            if ($hp -eq [int]$own[$i].max -and ($own[$i].state -ne 'Main' -or $own[$i].at -ne $own[$i - 1].at)) { continue }
            if (Test-NoahThere $theirs $own[$i].at ($at + 100)) {
                $seen = @($copy | Where-Object { [long]$_.utc -ge $at - 100 -and [long]$_.utc -le $at + 1500 -and [int]$_.hp -eq [Math]::Round($hp / [double]$own[$i].max * [int]$_.max) } | Select-Object -First 1)
                if (!$seen.Count) {
                    # Nothing changed on the copy because it already had this HP.
                    $last = @($copy | Where-Object { [long]$_.utc -le $at } | Select-Object -Last 1)
                    if (!$last.Count -or [int]$last[0].hp -ne [Math]::Round($hp / [double]$own[$i].max * [int]$last[0].max)) { $fail.Add("partner: $other's copy of $w did not reach $hp within 1.5 s of $at") }
                } else { $delays.partner.Add([Math]::Max(0, [long]$seen[0].utc - $at)) }
            }
            $got = @($told | Where-Object { [long]$_.utc -ge $at - 100 -and [long]$_.utc -le $at + 1500 -and [int]$_.told -eq $hp } | Select-Object -First 1)
            if (!$got.Count) {
                $last = @($told | Where-Object { [long]$_.utc -le $at } | Select-Object -Last 1)
                if (!$last.Count -or [int]$last[0].told -ne $hp) { $fail.Add("server: the server did not have $hp for $w within 1.5 s of $at") }
            } else { $delays.server.Add([Math]::Max(0, [long]$got[0].utc - $at)) }
        }
        $counts.lethal += @($sent | Where-Object { [int]$_.what -band 4 }).Count
        $counts.revived += @($sent | Where-Object { [int]$_.what -band 8 }).Count
    }
    @{ Failures = @($fail); Counts = $counts; Delays = $delays; Windows = @($windows) }
}

# Each altered copy of records that pass must be refused by the rule named; a rule with nothing to alter fails.
function Test-NoahDamageControls($records) {
    $copy = { @{ P1 = @($records.P1); P2 = @($records.P2); server = @($records.server) } }
    $refused = { param($r, $rule) @((Get-NoahDamage $r).Failures -match "^$rule`: ").Count -gt 0 }
    $out = [ordered]@{ 'an untouched copy (passes)' = !(Get-NoahDamage (& $copy)).Failures.Count }
    # The player with a loss that the altered copies are made from.
    $w = @('P1', 'P2' | Where-Object { @($records[$_] -match ' event=nhit at=\S+ who=own .*calls=damage:[1-9]').Count })[0]
    if (!$w) { $out['a loss to alter'] = $false; return $out }
    $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
    $hit = @($records[$w] -match ' event=nhit at=\S+ who=own of=1/.*calls=damage:[1-9]')[0]
    $c = & $copy; $c[$other] = @($c[$other]) + ($hit -replace ' who=own ', ' who=partner '); $out['the same hit also taken by the partner''s copy'] = & $refused $c 'elsewhere'
    $c = & $copy; $c[$w] = @($c[$w]) + $hit; $out['the same hit taken twice'] = & $refused $c 'told'
    $c = & $copy; $c[$w] = @($c[$w] | Where-Object { $_ -notmatch ' event=hsent ' }); $out['a change of HP that was not told'] = & $refused $c 'silent'
    $c = & $copy; $c[$other] = @($c[$other] | Where-Object { $_ -notmatch ' event=popup ' }); $out['no number on the partner''s screen'] = & $refused $c 'popup'
    $c = & $copy; $c[$other] = @($c[$other] -replace '( event=nh at=\S+ who=partner .*) flash=\S+', '$1 flash=-'); $out['no flash on the partner''s copy'] = & $refused $c 'flash'
    $c = & $copy; $c[$other] = @($c[$other] -replace '( event=nh at=\S+ who=partner .*flash=\S*?),?nohit', '$1'); $out['no blinking on the partner''s copy'] = & $refused $c 'blink'
    $c = & $copy; $c[$other] = @($c[$other] -replace '( event=nh at=\S+ who=partner hp=)\d+', '${1}100'); $out['the partner''s copy keeps its HP'] = & $refused $c 'partner'
    $c = & $copy; $c.server = @($c.server -replace ' told=\d+', ' told=100'); $out['the server keeps its HP'] = & $refused $c 'server'
    $c = & $copy; $c.server = @($c.server | Where-Object { $_ -notmatch ' event=hjudged ' }); $out['the server never judged it'] = & $refused $c 'judged'
    $c = & $copy; $c[$other] = @($c[$other] -replace '( event=hshown .*) dropped=-', '$1 dropped=late'); $out['the number dropped'] = & $refused $c 'shown'
    $c = & $copy; $c[$w] = @($c[$w] -replace '( event=nhit at=\S+ who=own .*) protectedBefore=\S+', '$1 protectedBefore=0.50'); $out['a loss inside the protection'] = & $refused $c 'protected'
    $c = & $copy; $c[$w] = @($c[$w] -replace '( event=hsent .* what=)(0|32) ', '${1}4 '); $out['a hit called lethal that was not'] = & $refused $c 'lethal'
    $out
}
