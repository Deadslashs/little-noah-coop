# Pure comparison of two complete "enemies" reports from the same room.
function Compare-EnemyReplication([string[]]$HostRows, [string[]]$GuestRows) {
    $live = @{Host=@{}; Guest=@{}}
    $counts = @{Host=0; Guest=0}
    $issues = [Collections.Generic.List[string]]::new()
    $complete = $true
    $room = $null
    foreach ($role in 'Host','Guest') {
        $rows = if ($role -eq 'Host') { $HostRows } else { $GuestRows }
        $rows = @($rows | Where-Object { $_ })
        if (!$rows.Count -or $rows[-1] -notmatch '^(\d+) total room=([0-9A-F]{16})$' -or [int]$Matches[1] -ne ($rows.Count-1)) {
            $issues.Add("$role incomplete report")
            $complete = $false
            continue
        }
        if ($Matches[2] -eq '0000000000000000' -or ($room -and $room -ne $Matches[2])) {
            $issues.Add("$role unknown or mismatched WorldSync room")
            $complete = $false
        }
        $room = $Matches[2]
        for ($i=0; $i -lt $rows.Count-1; $i++) {
            if ($rows[$i] -notmatch '^(.+?) id=(\S+) at .*? hp=(\S+) paramDead=\S* death=(True|False) active=(True|False)\b') {
                $issues.Add("$role unreadable row $i")
                $complete = $false
                continue
            }
            if ($Matches[4] -eq 'True' -or $Matches[5] -eq 'False') { continue }
            $counts[$role]++
            $name,$id,$hp = $Matches[1],$Matches[2],$Matches[3]
            if ($id -notmatch '^[0-9A-F]{32}$') { $issues.Add("$role missing ID for $name"); continue }
            if ($live[$role].ContainsKey($id)) { $issues.Add("$role duplicate ID $id"); continue }
            $live[$role][$id] = "$name hp=$hp"
            if ($hp -eq '-') { $issues.Add("$role missing HP for $id") }
        }
    }
    if ($complete) {
        foreach ($id in $live.Host.Keys) {
            if (!$live.Guest.ContainsKey($id)) { $issues.Add("missing on guest $id") }
            elseif ($live.Host[$id] -cne $live.Guest[$id]) {
                $issues.Add("$id host=$($live.Host[$id]) guest=$($live.Guest[$id])")
            }
        }
        foreach ($id in $live.Guest.Keys) {
            if (!$live.Host.ContainsKey($id)) { $issues.Add("extra on guest $id") }
        }
    }
    [pscustomobject]@{ Room=$room; Counts=$counts; Complete=$complete; Issues=$issues.ToArray(); Live=$live }
}

# ---- v0.5.2-b step 02: the server's list beside both players' (S01) ----
# A process's list is a census in its combat record (GameDriver\CombatAudit.cs, "combat census <id>"): a begin line with the
# full room address, one row per enemy and an end line with the row count. An enemy is the same one in two processes when it
# came from the same generator record (gen=) of the same room; wave, position and kind must then agree too. The handle and
# life number (h=20.1#2) name an enemy inside one process only: each process reuses its own objects.

function Get-Field([string]$line, [string]$name) { [regex]::Match($line, "(?:^| )$name=(\S*)").Groups[1].Value }

# The enemies a record's own spawn, death and removal lines leave in a room, by handle and life, up to a line number.
function Get-RecordEnemies([string[]]$Lines, [string]$Room, [long]$Until = [long]::MaxValue) {
    $known = [ordered]@{}
    foreach ($l in $Lines) {
        if ([long](Get-Field $l 'seq') -ge $Until) { break }
        $event = Get-Field $l 'event'
        if ($event -in 'header', 'room') { if ((Get-Field $l 'room') -ne $Room) { $known.Clear() }; continue }
        if ((Get-Field $l 'at') -ne $Room) { continue }
        $h = Get-Field $l 'h'
        if ($event -eq 'spawn' -and (Get-Field $l 'side') -eq 'enemy') {
            $hp = (Get-Field $l 'hp') -split '/'
            $known[$h] = [pscustomobject]@{ H = $h; Gen = Get-Field $l 'gen'; Wave = Get-Field $l 'wave'; Position = Get-Field $l 'position'; Chara = Get-Field $l 'chara'; Name = Get-Field $l 'name'; Hp = [int]$hp[0]; Max = [int]$hp[1]; Alive = $true }
        }
        elseif ($known.Contains($h)) {
            if ($event -eq 'death') { $known[$h].Alive = $false; $known[$h].Hp = 0 }
            elseif ($event -eq 'removed') { $known.Remove($h) }
            elseif ($event -eq 'hit' -and $known[$h].Alive -and (Get-Field $l 'hpAfter')) { $known[$h].Hp = [int](Get-Field $l 'hpAfter') }
        }
    }
    return $known
}

# What is wrong with a begin line's room address: every field has to be there and the room has to be the one its parts name.
function Test-RoomAddress([string]$begin) {
    $f = @{}; $bad = @()
    foreach ($n in 'dungeon', 'seed', 'list', 'index', 'select', 'stage', 'map', 'key', 'room') { $f[$n] = Get-Field $begin $n; if ($f[$n] -in '', '-') { $bad += $n } }
    foreach ($n in 'seed', 'index', 'select') { if ($n -notin $bad -and $f[$n] -notmatch '^\d+$') { $bad += $n } }
    if ('seed' -notin $bad -and [long]$f.seed -le 0) { $bad += 'seed' }
    if ($bad) { return "no full room address: $($bad -join ', ')" }
    if ($f.room -cne "$($f.stage)/$($f.map)/$($f.key)" -or $f.room -cne (Get-Field $begin 'at')) { return "no full room address: $($f.room) is not $($f.stage)/$($f.map)/$($f.key) at $(Get-Field $begin 'at')" }
}

# One census of one record. Problems say why it cannot be used.
function Read-EnemyCensus([string[]]$Lines, [string]$Sample) {
    $c = [ordered]@{ Role = $null; Room = $null; Address = $null; Frame = 0; Utc = 0; Cleared = $null; Rows = @(); Problems = @() }
    $mine = @($Lines | Where-Object { (Get-Field $_ 'event') -eq 'census' -and (Get-Field $_ 'sample') -ceq $Sample })
    $begin = @($mine | Where-Object { (Get-Field $_ 'part') -eq 'begin' }); $end = @($mine | Where-Object { (Get-Field $_ 'part') -eq 'end' })
    if (!$begin.Count) { $c.Problems = @('no report'); return [pscustomobject]$c }
    if ($begin.Count -gt 1 -or $end.Count -gt 1) { $c.Problems = @('the report is there twice'); return [pscustomobject]$c }
    $b = $begin[0]
    $c.Role = Get-Field $b 'role'; $c.Room = Get-Field $b 'at'; $c.Frame = [long](Get-Field $b 'frame'); $c.Utc = [long](Get-Field $b 'utc'); $c.Cleared = Get-Field $b 'cleared'
    $c.Address = @('dungeon', 'seed', 'list', 'index', 'select', 'stage', 'map', 'key', 'room' | ForEach-Object { "$_=$(Get-Field $b $_)" }) -join ' '
    if ($c.Role -notin 'server', 'P1', 'P2') { $c.Problems += 'the report does not say whose it is' }
    $c.Problems += @(Test-RoomAddress $b)
    if (!$end.Count) { $c.Problems += 'the report is cut: no end line'; return [pscustomobject]$c }
    $count = [int](Get-Field $end[0] 'rows'); $first = [long](Get-Field $b 'seq'); $last = [long](Get-Field $end[0] 'seq')
    $rows = @($mine | Where-Object { (Get-Field $_ 'part') -eq 'row' })
    $whole = $rows.Count -eq $count -and $last - $first -eq $count + 1
    for ($i = 0; $whole -and $i -lt $count; $i++) { $whole = [long](Get-Field $rows[$i] 'seq') -eq $first + 1 + $i -and (Get-Field $rows[$i] 'at') -eq $c.Room -and (Get-Field $rows[$i] 'frame') -eq (Get-Field $b 'frame') }
    if (!$whole) { $c.Problems += "the report is cut: $($rows.Count) rows where it says $count" }
    $c.Rows = @(foreach ($r in $rows) {
        [pscustomobject]@{ H = Get-Field $r 'h'; Gen = Get-Field $r 'gen'; Wave = Get-Field $r 'wave'; Position = Get-Field $r 'position'; Chara = Get-Field $r 'chara'; Name = Get-Field $r 'name'
            Hp = Get-Field $r 'hp'; Max = Get-Field $r 'max'; Life = Get-Field $r 'life'; Alive = (Get-Field $r 'alive') -eq '1' } })
    foreach ($r in $c.Rows) { if (!$r.Gen -or $r.Gen -eq '-') { if ($r.Alive) { $c.Problems += "enemy $($r.H) has no identity that compares across processes" } } }
    foreach ($r in $rows) {
        $bad = @('gen', 'wave', 'position', 'chara', 'h', 'life', 'name', 'hp', 'max', 'alive', 'role' | Where-Object { (Get-Field $r $_) -in '', '-' }) +
            @('hp', 'max', 'life' | Where-Object { (Get-Field $r $_) -notmatch '^(\d+|-?)$' }) + @(if ((Get-Field $r 'alive') -notin '0', '1', '', '-') { 'alive' }) + @(if ((Get-Field $r 'role') -notin '', '-', $c.Role) { 'role' })
        if ($bad) { $c.Problems += "enemy $(Get-Field $r 'h') $(Get-Field $r 'gen') is described incompletely: $($bad -join ', ')" }
    }
    foreach ($g in @($c.Rows | Where-Object { $_.Gen -ne '-' } | Group-Object Gen | Where-Object Count -gt 1)) { $c.Problems += "$($g.Name) is listed $($g.Count) times" }
    # Its living enemies have to be the ones its own spawn and removal lines leave.
    $events = Get-RecordEnemies -Lines $Lines -Room $c.Room -Until $first
    $said = @($c.Rows | Where-Object Alive | ForEach-Object { "$($_.H)=$($_.Gen)" } | Sort-Object); $left = @($events.Values | Where-Object Alive | ForEach-Object { "$($_.H)=$($_.Gen)" } | Sort-Object)
    if (($said -join ',') -cne ($left -join ',')) { $c.Problems += "the list disagrees with the record's own spawn and removal lines (listed $($said -join ' '); the lines leave $($left -join ' '))" }
    return [pscustomobject]$c
}

# One comparison. Match; Differ (usable lists that do not agree); Rejected (not usable as evidence).
# $Records: each process's record lines. -After: each process's frame in the comparison before. -NotBefore: when it was asked for.
function Compare-EnemyThree {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Records, [Parameter(Mandatory)][string]$Sample,
        [Parameter(Mandatory)][ValidateSet('Living', 'Clear')][string]$Expect, [System.Collections.IDictionary]$After, [long]$NotBefore = 0)
    $rejections = @(); $differences = @(); $census = [ordered]@{}
    foreach ($who in 'server', 'P1', 'P2') {
        if (!$Records.Contains($who)) { $rejections += "$who`: no record"; continue }
        $c = Read-EnemyCensus -Lines $Records[$who] -Sample $Sample; $census[$who] = $c
        $rejections += @($c.Problems | ForEach-Object { "$who`: $_" })
        if (!$c.Room) { continue }   # no report at all, which is refused above
        if ($c.Role -and $c.Role -ne $who) { $rejections += "$who`: the report is $($c.Role)'s" }
        if ($c.Utc -lt $NotBefore) { $rejections += "$who`: an old report, made before it was asked for" }
        if ($After -and $After.Contains($who) -and $c.Frame -le $After[$who]) { $rejections += "$who`: a repeated report, not newer than the one before" }
        $living = @($c.Rows | Where-Object Alive).Count
        if ($Expect -eq 'Living' -and !$living) { $rejections += "$who`: an empty list where living enemies are required" }
        if ($Expect -eq 'Clear') {
            # No living enemy is not a clear: between two waves, or before the fight starts, the list is empty too. The game says it.
            if ($c.Cleared -notin '0', '1') { $rejections += "$who`: the report does not say whether the game has cleared the room" }
            elseif ($living) { $differences += "$who`: $living alive where the room should be clear" }
            elseif ($c.Cleared -ne '1') { $differences += "$who`: no living enemy, but the game has not cleared the room" }
        }
    }
    $addresses = @($census.Values | Where-Object Address | ForEach-Object Address | Sort-Object -Unique)
    if ($addresses.Count -gt 1) { $rejections += "different rooms: $(@($census.Keys | ForEach-Object { "$_ $($census[$_].Room) seed=$([regex]::Match([string]$census[$_].Address, 'seed=(\S*)').Groups[1].Value)" }) -join '; ')" }
    if (!$rejections.Count) {
        foreach ($gen in @($census.Values | ForEach-Object { $_.Rows } | Where-Object Alive | ForEach-Object Gen | Sort-Object -Unique)) {
            $at = [ordered]@{}; foreach ($who in $census.Keys) { $at[$who] = @($census[$who].Rows | Where-Object Gen -ceq $gen)[0] }
            $alive = @($at.Keys | Where-Object { $at[$_] -and $at[$_].Alive })
            if ($alive.Count -lt 3) {
                $dead = @($at.Keys | Where-Object { $at[$_] -and !$at[$_].Alive }); $none = @($at.Keys | Where-Object { !$at[$_] })
                $differences += "$gen`: alive in $($alive -join ', ')" + $(if ($dead) { "; dead in $($dead -join ', ')" }) + $(if ($none) { "; not listed in $($none -join ', ')" })
                continue
            }
            foreach ($f in 'Name', 'Chara', 'Wave', 'Position', 'Hp', 'Max') {
                if (@($at.Values | ForEach-Object { $_.$f } | Sort-Object -Unique -CaseSensitive).Count -gt 1) { $differences += "$gen`: $f differs, $(@($at.Keys | ForEach-Object { "$_=$($at[$_].$f)" }) -join ' ')" }
            }
        }
    }
    $verdict = if ($rejections.Count) { 'Rejected' } elseif ($differences.Count) { 'Differ' } else { 'Match' }
    $frames = [ordered]@{}; foreach ($who in $census.Keys) { $frames[$who] = $census[$who].Frame }
    $living = [ordered]@{}; foreach ($who in $census.Keys) { $living[$who] = @($census[$who].Rows | Where-Object Alive).Count }
    # What the lists said, for telling whether they still change: room, clear and every living enemy with its HP.
    $state = @(foreach ($who in $census.Keys) {
        $c = $census[$who]
        "$who $($c.Address) cleared=$($c.Cleared) " + (@($c.Rows | Where-Object Alive | ForEach-Object { "$($_.Gen):$($_.H):$($_.Name):$($_.Chara):$($_.Wave):$($_.Position):$($_.Hp)/$($_.Max)" } | Sort-Object -CaseSensitive) -join ',')
    }) -join ' | '
    $freshness = if ($NotBefore -gt 0 -and $After -and $After.Count) { 'request time and frame checked' } elseif ($NotBefore -gt 0) { 'request time checked' } elseif ($After -and $After.Count) { 'frame checked, request time not known' } else { 'not established' }
    return [pscustomobject]@{ Verdict = $verdict; Sample = $Sample; Expect = $Expect; Living = $living; Frames = $frames; Rejections = @($rejections); Differences = @($differences); State = $state; Freshness = $freshness; Asked = $NotBefore }
}

# Sample until two comparisons in a row say the same about the same lists: the verdict, its reasons and the lists themselves
# (room, clear, living enemies and their HP). Lists that agree with each other but change between samples are not settled.
# $Take gets the try's number and returns what Compare-EnemyThree gives.
# Two the same settle it, so a difference that lasts is reported; if nothing repeats within the tries it is Unsettled, which
# never passes. A Match has to be seen twice as well.
function Resolve-EnemyComparison([scriptblock]$Take, [int]$Tries = 5) {
    $history = @(); $before = $null
    for ($n = 1; $n -le $Tries; $n++) {
        $r = & $Take $n; $history += $r
        if (!$r.State) { throw 'A comparison without its lists cannot be settled.' }
        $said = "$($r.Verdict)|$(@($r.Differences + $r.Rejections) -join '|')|$($r.State)"
        if ($said -ceq $before) { return [pscustomobject]@{ Verdict = $r.Verdict; Settled = $true; Tries = $n; Last = $r; History = $history } }
        $before = $said
    }
    return [pscustomobject]@{ Verdict = 'Unsettled'; Settled = $false; Tries = $Tries; Last = $history[-1]; History = $history }
}

# A census rebuilt from a record's spawn, hit, death and removal lines at a time, for records made before there were censuses.
function Add-RebuiltCensus([string[]]$Lines, [long]$AtUtc, [string]$Sample) {
    $part = @($Lines | Where-Object { [long](Get-Field $_ 'utc') -le $AtUtc -and (Get-Field $_ 'event') -ne 'end' })
    $room = $null; $address = $null
    foreach ($l in $part) { if ((Get-Field $l 'event') -in 'header', 'room') { $room = Get-Field $l 'room'; $address = @('dungeon', 'seed', 'list', 'index', 'select', 'stage', 'map', 'key', 'room' | ForEach-Object { "$_=$(Get-Field $l $_)" }) -join ' ' } }
    $seq = [long](Get-Field $part[-1] 'seq'); $head = "utc=$AtUtc frame=$(Get-Field $part[-1] 'frame')"; $role = Get-Field $part[0] 'role'
    $rows = @((Get-RecordEnemies -Lines $part -Room $room).Values)
    $out = @("$head seq=$($seq + 1) role=$role event=census at=$room sample=$Sample part=begin $address cleared=-")
    $n = 1; foreach ($e in $rows) { $n++; $out += "$head seq=$($seq + $n) role=$role event=census at=$room sample=$Sample part=row gen=$($e.Gen) wave=$($e.Wave) position=$($e.Position) chara=$($e.Chara) h=$($e.H) life=1 name=$($e.Name) hp=$($e.Hp) max=$($e.Max) alive=$([int]$e.Alive)" }
    $out += "$head seq=$($seq + $n + 1) role=$role event=census at=$room sample=$Sample part=end rows=$($rows.Count)"
    return @($part) + $out
}

# Every fault class, put into each process's part of a matching sample in turn; each must be refused or reported for its own
# reason, and the unaltered sample must match.
function Test-EnemyThreeControls([System.Collections.IDictionary]$Records, [string]$Sample, [string]$Expect = 'Living') {
    $results = [ordered]@{}
    $good = Compare-EnemyThree -Records $Records -Sample $Sample -Expect $Expect
    $results['the unaltered sample matches'] = [ordered]@{ passed = $good.Verdict -eq 'Match'; why = "$($good.Verdict) $(@($good.Rejections + $good.Differences) -join '; ')" }
    function Is([string]$l, [string]$part) { (Get-Field $l 'event') -eq 'census' -and (Get-Field $l 'sample') -ceq $Sample -and (Get-Field $l 'part') -eq $part }
    # The census lines again, numbered and counted as a whole report would be.
    function Again($lines, $rows) {
        $b = @($lines | Where-Object { Is $_ 'begin' })[0]; $e = @($lines | Where-Object { Is $_ 'end' })[0]; $first = [long](Get-Field $b 'seq'); $n = 0
        @($lines | Where-Object { [long](Get-Field $_ 'seq') -lt $first }) + $b + @(foreach ($r in $rows) { $n++; $r -replace ' seq=\d+ ', " seq=$($first + $n) " }) + (($e -replace ' seq=\d+ ', " seq=$($first + $n + 1) ") -replace ' rows=\d+', " rows=$n")
    }
    function Rows($lines) { @($lines | Where-Object { Is $_ 'row' }) }
    $faults = [ordered]@{
        'a missing entry'    = @('not listed in|disagrees with', { param($l) Again $l @(Rows $l | Select-Object -Skip 1) })
        'a duplicate entry'  = @('is listed 2 times', { param($l) $r = @(Rows $l); Again $l ($r + $r[0]) })
        'an extra entry'     = @('ge_extra', { param($l) $r = @(Rows $l); Again $l ($r + ($r[0] -replace ' gen=\S+', ' gen=ge_extra' -replace ' h=\S+', ' h=99.1')) })
        'a different HP'     = @('Hp differs|disagrees', { param($l) $r = @(Rows $l); $r[0] = $r[0] -replace ' hp=\S+', ' hp=1'; Again $l $r })
        'an old report'      = @('an old report', { param($l) @($l | ForEach-Object { if ((Get-Field $_ 'event') -eq 'census') { $_ -replace '^utc=\d+', 'utc=1' } else { $_ } }) })
        'a repeated report'  = @('a repeated report', $null)
        'a report with no end'      = @('no end line', { param($l) @($l | Where-Object { !(Is $_ 'end') }) })
        'a report short of a row'   = @('is cut', { param($l) $skip = @(Rows $l)[-1]; @($l | Where-Object { $_ -cne $skip }) })
        'another room'       = @('different rooms', { param($l) @($l | ForEach-Object { if ((Get-Field $_ 'event') -eq 'census') { $_ -replace ' seed=\d+', ' seed=1' } else { $_ } }) })
        'an empty list'      = @('an empty list|not listed in|disagrees', { param($l) Again $l @() })
    }
    $asked = [long](Get-Field @($Records['P1'] | Where-Object { Is $_ 'begin' })[0] 'utc') - 60000
    foreach ($who in 'server', 'P1', 'P2') {
        foreach ($name in $faults.Keys) {
            $altered = [ordered]@{ server = $Records.server; P1 = $Records.P1; P2 = $Records.P2 }
            $arguments = @{ Sample = $Sample; Expect = $Expect; NotBefore = $asked }
            if ($faults[$name][1]) { $altered[$who] = @(& $faults[$name][1] $Records[$who]) } else { $arguments.After = @{ $who = (Read-EnemyCensus $Records[$who] $Sample).Frame } }
            $r = Compare-EnemyThree -Records $altered @arguments
            $why = @(@($r.Rejections + $r.Differences) | Where-Object { $_ -match $faults[$name][0] })[0]
            $results["$who`: $name"] = [ordered]@{ passed = $r.Verdict -ne 'Match' -and [bool]$why; why = if ($why) { $why } else { "$($r.Verdict): $(@($r.Rejections + $r.Differences)[0])" } }
        }
    }
    # An address that lacks the same field in all three reports still compares equal: it has to be refused as incomplete.
    foreach ($field in 'dungeon', 'seed', 'list', 'index', 'select', 'stage', 'map', 'key', 'room') {
        foreach ($how in 'missing', 'empty', 'a dash') {
            $altered = [ordered]@{}
            foreach ($who in 'server', 'P1', 'P2') { $altered[$who] = @($Records[$who] | ForEach-Object { if (Is $_ 'begin') { $_ -replace " $field=\S+", $(switch ($how) { 'missing' { '' } 'empty' { " $field=" } default { " $field=-" } }) } else { $_ } }) }
            $r = Compare-EnemyThree -Records $altered -Sample $Sample -Expect $Expect
            $why = @($r.Rejections | Where-Object { $_ -match "no full room address: .*\b$field\b" })
            $results["all three: $field $how"] = [ordered]@{ passed = $r.Verdict -eq 'Rejected' -and $why.Count -eq 3; why = "$($r.Verdict): $($why[0])" }
        }
    }
    # The same for what describes an enemy, and for whose report it is.
    foreach ($field in 'wave', 'position', 'chara', 'life', 'name', 'hp', 'max', 'alive', 'gen', 'h') {
        foreach ($how in 'missing', 'empty', 'a dash') {
            $altered = [ordered]@{}
            foreach ($who in 'server', 'P1', 'P2') { $altered[$who] = @($Records[$who] | ForEach-Object { if (Is $_ 'row') { $_ -replace " $field=\S+", $(switch ($how) { 'missing' { '' } 'empty' { " $field=" } default { " $field=-" } }) } else { $_ } }) }
            $r = Compare-EnemyThree -Records $altered -Sample $Sample -Expect $Expect
            $why = @($r.Rejections | Where-Object { $_ -match "described incompletely: .*\b$field\b" })
            $results["all three: enemy $field $how"] = [ordered]@{ passed = $r.Verdict -eq 'Rejected' -and @('server', 'P1', 'P2' | Where-Object { $w = $_; @($why -match "^$w`:").Count }).Count -eq 3; why = "$($r.Verdict): $($why[0])" }
        }
    }
    foreach ($who in 'server', 'P1', 'P2') {
        foreach ($how in 'missing', 'empty', 'another process''s') {
            $other = if ($who -eq 'P1') { 'P2' } else { 'P1' }
            $altered = [ordered]@{ server = $Records.server; P1 = $Records.P1; P2 = $Records.P2 }
            $altered[$who] = @($Records[$who] | ForEach-Object { if (Is $_ 'begin') { $_ -replace ' role=\S+', $(switch ($how) { 'missing' { '' } 'empty' { ' role=' } default { " role=$other" } }) } else { $_ } })
            # Old as well: without its role a report used to skip the check of its age.
            $r = Compare-EnemyThree -Records $altered -Sample $Sample -Expect $Expect -NotBefore ([long]::MaxValue)
            $why = @($r.Rejections | Where-Object { $_ -match "^$who`: (the report does not say whose|the report is )" }); $old = @($r.Rejections -match "^$who`: an old report")
            $results["$who`: role $how"] = [ordered]@{ passed = $r.Verdict -eq 'Rejected' -and $why.Count -and $old.Count; why = "$($why[0]); $($old[0])" }
        }
    }
    # Lists that agree in every sample but change from one to the next.
    $begin = @($Records['P1'] | Where-Object { Is $_ 'begin' })[0]; $gen = Get-Field @($Records['P1'] | Where-Object { (Is $_ 'row') -and (Get-Field $_ 'alive') -eq '1' })[0] 'gen'
    $room = Get-Field $begin 'room'; $map = Get-Field $begin 'map'
    $changes = [ordered]@{
        'HP'              = { param($l, $n) @($l | ForEach-Object { if ((Is $_ 'row') -and (Get-Field $_ 'gen') -ceq $gen) { $_ -replace ' hp=\S+', " hp=$(20 - $n)" } else { $_ } }) }
        'an enemy'        = { param($l, $n) @($l | ForEach-Object { $_ -replace " gen=$([regex]::Escape($gen)) ", " gen=ge_new_$n " }) }
        'the seed'        = { param($l, $n) @($l | ForEach-Object { if (Is $_ 'begin') { $_ -replace ' seed=\d+', " seed=$(1000 + $n)" } else { $_ } }) }
        'the room'        = { param($l, $n) @($l | ForEach-Object { $_.Replace($room, $room.Replace($map, "ma_new_$n")).Replace(" map=$map ", " map=ma_new_$n ") }) }
    }
    foreach ($what in $changes.Keys) {
        $r = Resolve-EnemyComparison -Tries 5 -Take { param($n) $a = [ordered]@{}; foreach ($who in 'server', 'P1', 'P2') { $a[$who] = @(& $changes[$what] $Records[$who] $n) }; Compare-EnemyThree -Records $a -Sample $Sample -Expect $Expect }
        $matched = @($r.History | Where-Object Verdict -eq 'Match').Count
        $results["matching lists where $what keeps changing"] = [ordered]@{ passed = $r.Verdict -eq 'Unsettled' -and $matched -eq 5; why = "$($r.Verdict) after $($r.Tries), $matched of them Match" }
    }
    $r = Resolve-EnemyComparison -Tries 5 -Take { param($n) $a = [ordered]@{}; foreach ($who in 'server', 'P1', 'P2') { $a[$who] = @(& $changes['HP'] $Records[$who] ([Math]::Min($n, 3))) }; Compare-EnemyThree -Records $a -Sample $Sample -Expect $Expect }
    $results['matching lists that stop changing settle'] = [ordered]@{ passed = $r.Verdict -eq 'Match' -and $r.Tries -eq 4; why = "$($r.Verdict) after $($r.Tries)" }
    # Resampling.
    $say = { param($v, $d) [pscustomobject]@{ Verdict = $v; Differences = @($d); Rejections = @(); State = 'the same lists' } }
    foreach ($case in @(@('a lasting difference is not resampled away', @('Differ x', 'Differ x', 'Match', 'Match'), 'Differ'), @('a passing difference settles on the match', @('Differ x', 'Match', 'Match'), 'Match'),
            @('one match alone is not enough', @('Differ x', 'Match', 'Differ y', 'Match', 'Differ z'), 'Unsettled'), @('a changing difference never passes', @('Differ a', 'Differ b', 'Differ c', 'Differ d', 'Differ e'), 'Unsettled'))) {
        $seen = $case[1]
        $r = Resolve-EnemyComparison -Take { param($n) $p = $seen[$n - 1] -split ' '; & $say $p[0] $p[1] } -Tries 5
        $results[$case[0]] = [ordered]@{ passed = $r.Verdict -eq $case[2]; why = "$($r.Verdict) after $($r.Tries)" }
    }
    return $results
}

# The same for a cleared room: an empty list counts as a clear only when the game itself says so.
function Test-EnemyClearControls([System.Collections.IDictionary]$Records, [string]$Sample) {
    $results = [ordered]@{}
    $good = Compare-EnemyThree -Records $Records -Sample $Sample -Expect 'Clear'
    $results['the unaltered clear matches'] = [ordered]@{ passed = $good.Verdict -eq 'Match'; why = "$($good.Verdict) $(@($good.Rejections + $good.Differences) -join '; ')" }
    foreach ($case in @(@('not cleared', ' cleared=0', 'Differ', 'has not cleared the room'), @('not saying', '', 'Rejected', 'does not say'))) {
        foreach ($of in @('server'), @('P1'), @('P2'), @('server', 'P1', 'P2')) {
            $altered = [ordered]@{}
            foreach ($who in 'server', 'P1', 'P2') { $altered[$who] = @($Records[$who] | ForEach-Object { if ($who -in $of -and (Get-Field $_ 'event') -eq 'census' -and (Get-Field $_ 'sample') -ceq $Sample) { $_ -replace ' cleared=\S+', $case[1] } else { $_ } }) }
            $r = Compare-EnemyThree -Records $altered -Sample $Sample -Expect 'Clear'
            $why = @(@($r.Differences + $r.Rejections) | Where-Object { $_ -match $case[3] })
            $results["$($of -join ', '): empty list, game $($case[0])"] = [ordered]@{ passed = $r.Verdict -eq $case[2] -and $why.Count -eq @($of).Count; why = "$($r.Verdict): $($why[0])" }
        }
    }
    return $results
}

# Samples <label>-1, -2, ... of a kept run, judged again as the run judged them. $Asked: when each was asked for, if kept.
function Resolve-RecordedComparison([System.Collections.IDictionary]$Records, [string]$Label, [string]$Expect, $Asked) {
    $ids = @($Records['server'] | Where-Object { (Get-Field $_ 'part') -eq 'begin' -and (Get-Field $_ 'sample') -cmatch "^$([regex]::Escape($Label))-\d+$" } | ForEach-Object { Get-Field $_ 'sample' })
    if ($ids.Count -lt 2) { throw "The run has $($ids.Count) samples of '$Label'; settling needs two." }
    $script:replayed = [ordered]@{}
    Resolve-EnemyComparison -Tries $ids.Count -Take {
        param($n)
        $when = if ($Asked -and $Asked.($ids[$n - 1])) { [long]$Asked.($ids[$n - 1]) } else { 0 }
        $r = Compare-EnemyThree -Records $Records -Sample $ids[$n - 1] -Expect $Expect -After $script:replayed -NotBefore $when
        $script:replayed = $r.Frames; $r
    }
}

# Reused objects (h#n): distinct generator IDs for the two lives, and the first one's death, repeated after the second has
# appeared (which is also a death that comes late), leaves the second alive.
function Test-ReusedEnemies([string[]]$Lines) {
    $spawns = @($Lines | Where-Object { (Get-Field $_ 'event') -eq 'spawn' -and (Get-Field $_ 'side') -eq 'enemy' })
    $results = @()
    foreach ($second in @($spawns | Where-Object { (Get-Field $_ 'h') -match '#' })) {
        $h = Get-Field $second 'h'; $room = Get-Field $second 'at'; $base = ($h -split '#')[0]; $life = [int]($h -split '#')[1]
        $before = if ($life -eq 2) { $base } else { "$base#$($life - 1)" }
        $first = @($spawns | Where-Object { (Get-Field $_ 'h') -ceq $before -and (Get-Field $_ 'at') -eq $room })[0]
        if (!$first) { continue }
        $death = @($Lines | Where-Object { (Get-Field $_ 'event') -eq 'death' -and (Get-Field $_ 'h') -ceq $before -and (Get-Field $_ 'at') -eq $room })[0]
        if (!$death) { continue }
        $at = [long](Get-Field $second 'seq')
        $late = $death -replace ' seq=\d+ ', " seq=$at "
        $with = @($Lines | Where-Object { [long](Get-Field $_ 'seq') -le $at }) + $late
        $left = Get-RecordEnemies -Lines $with -Room $room
        $results += [pscustomobject]@{ Object = $base; First = "$before $(Get-Field $first 'gen')"; Second = "$h $(Get-Field $second 'gen')"
            Distinct = (Get-Field $first 'gen') -cne (Get-Field $second 'gen'); SecondSurvives = $left.Contains($h) -and $left[$h].Alive }
    }
    return $results
}
