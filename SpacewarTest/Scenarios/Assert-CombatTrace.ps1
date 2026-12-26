# v0.5.2-b step 01: reads combat.log (GameDriver\CombatAudit.cs) offline and checks it.
#   Assert-CombatTrace.ps1 -Path <combat.log> [...]             failures and a summary of natural and forced kills and clears
#   Assert-CombatTrace.ps1 -Path <combat.log> [...] -SelfTest   also alters the real records and proves each altered one is refused
# A record fails on a gap or a repeat in its numbers, no header or room address, a repeated spawn or death, a death or hit
# of an enemy that never appeared, an event in another room than the current address, an incomplete end, and on any
# "origin" that differs from what the "forced" lines alone give. It also fails when Noah is off camera longer than the camera
# takes to catch up (2 s), or when an enemy takes a target while he is off camera: the native enemy AI acts on what the
# camera shows, so such a fight is not a valid sample.
param([string[]]$Path, [switch]$SelfTest)

function Test-CombatLines {
    param([AllowEmptyString()][string]$Text)
    $failures = New-Object System.Collections.ArrayList
    function Fail([string]$m) { if ($failures.Count -lt 20) { [void]$failures.Add($m) } }
    $count = @{ events = 0; spawns = 0; hitsOnEnemies = 0; hitsOnPlayers = 0; heals = 0; hurt = 0; targets = 0; enemyAttacks = 0; enemyOtherActions = 0; reusedLives = 0; reactions = 0; naturalKills = 0; forcedKills = 0; naturalClears = 0; forcedClears = 0; naturalDrops = 0; forcedDrops = 0; naturalExits = 0; forcedExits = 0; removed = 0 }
    if (!$Text) { Fail 'the record is empty'; return [pscustomobject]@{ Failures = @($failures); Count = $count } }
    if (!$Text.EndsWith("`n")) { Fail 'incomplete tail: the last line has no end' }
    $lines = @($Text.TrimEnd("`r", "`n") -split "`r?`n")
    $taint = @{}; $numbers = @{}; $trip = New-Object System.Collections.ArrayList
    $spawned = @{}; $dead = @{}; $died = @{}; $waveSpawned = @{}; $waveOpen = @{}; $room = $null; $role = $null; $i = 0; $script:offSince = $null
    # The dedicated server has no player watching it: its camera is recorded and judges nothing.
    function InView([string]$until) { if ($role -ne 'server' -and $script:offSince -and [long]$until - $script:offSince -gt 2000) { Fail "line ${i}: Noah was off camera for $([long]$until - $script:offSince) ms" }; $script:offSince = $null }
    function Origin([string[]]$keys, $extra) {
        $all = @(foreach ($k in $keys) { if ($taint.ContainsKey($k)) { $taint[$k] } }) + @($extra) | Where-Object { $_ } | Sort-Object { [int]$_ } -Unique
        if (@($all).Count) { 'forced:' + (@($all) -join ',') } else { 'natural' }
    }
    function Judge($f, [string]$expected, [string]$kind) {
        if ($f.origin -ne $expected) { Fail "line $i ($($f.event)): origin=$($f.origin), but the forced lines give $expected" }
        $count[$(if ($expected -eq 'natural') { "natural$kind" } else { "forced$kind" })]++
    }
    foreach ($line in $lines) {
        $i++; $f = @{}; $bad = $false
        foreach ($t in $line -split ' ') { $at = $t.IndexOf('='); if ($at -lt 1) { $bad = $true } else { $f[$t.Substring(0, $at)] = $t.Substring($at + 1) } }
        if ($bad -or !$f.utc -or !$f.frame -or !$f.seq -or !$f.role -or !$f.event) { Fail "line $i is not a whole record"; continue }
        if ([int]$f.seq -ne $i) { Fail "line $i has number $($f.seq): a gap or a repeat"; }
        $count.events++
        if ($f.event -in 'header', 'room', 'end') { InView $f.utc }
        if ($i -eq 1) {
            if ($f.event -ne 'header' -or !$f.room -or !$f.dungeon -or $null -eq $f.god -or !$f.options) { Fail 'no header with god mode, options and room address' }
            $role = $f.role
        } elseif ($f.role -ne $role) { Fail "line $i changes role to $($f.role)" }
        if ($f.event -in 'header', 'room') {
            # A room entered again makes its enemies again.
            $room = $f.room; $spawned.Clear(); $dead.Clear(); $died.Clear()
            if ($room -and $room -ne 'town' -and @('seed', 'list', 'index', 'stage', 'map', 'key' | Where-Object { !$f[$_] }).Count) { Fail "line $i has no full room address" }
            continue
        }
        if ($f.event -eq 'forced') {
            if (!$f.n -or !$f.scope -and !$f.ContainsKey('scope')) { Fail "line $i is a forced line without number or scope"; continue }
            $numbers[[int]$f.n] = $true
            foreach ($s in @($f.scope -split ',' | Where-Object { $_ })) {
                if ($s -eq 'travel') { if ($f.used -ne '1') { [void]$trip.Add($f.n) } }
                else { foreach ($k in @($s) + @(if ($s -like 'remote:*') { 'room:' + $s.Substring(7) })) { if (!$taint.ContainsKey($k)) { $taint[$k] = @() }; $taint[$k] = @($taint[$k]) + $f.n } }
            }
            continue
        }
        if ($f.event -eq 'end') { if ($i -ne $lines.Count) { Fail "line ${i}: records after the end" }; continue }
        if ($f.at -ne $room) { Fail "line $i ($($f.event)) is in room $($f.at), the current address is $room" }
        $here = "room:$($f.at)"
        switch ($f.event) {
            'view' { if ($f.inview -eq '0') { if (!$script:offSince) { $script:offSince = [long]$f.utc } } else { InView $f.utc } }
            'spawn' { if ($spawned["$($f.at)|$($f.h)"] -eq 'here') { Fail "line ${i}: enemy $($f.h) appears twice" }; $spawned["$($f.at)|$($f.h)"] = 'here'; if ($f.wave -and $f.wave -ne '-') { $waveSpawned[$f.wave] = $true }; $count.spawns++; if ($f.side -eq 'enemy' -and $f.h -match '#') { $count.reusedLives++ } }
            # A wave that popped has enemies on record, unless it ended without any (the game has such waves). The id is looked
            # for in the whole record: just after a room change the game still reports the last room's waves.
            'wave' { if ($f.popped -eq '1') { if ($f.end -eq '1') { $waveOpen.Remove($f.id) } elseif (!$waveOpen[$f.id]) { $waveOpen[$f.id] = $i } } }
            'sample' {
                if ($f.enemies -ne '-') { foreach ($e in $f.enemies -split ';') { $part = $e.Split(':'); $h = $part[0]
                    if (!$spawned["$($f.at)|$h"]) { Fail "line ${i}: enemy $h is seen and never appeared" }
                    if ($dead["$($f.at)|$h"] -and $part[-1] -ne 'hp0') { Fail "line ${i}: enemy $h is seen alive after its death" } } }
            }
            'hit' { if (!$spawned["$($f.at)|$($f.h)"]) { Fail "line ${i}: a hit on $($f.h), which never appeared" }; if ($f.damage -eq 'Heal') { $count.heals++ }
                if ($f.side -eq 'enemy') { if ($f.damage -eq 'Damage') { $count.hitsOnEnemies++ }
                    # Later than the blow that killed it, and with health again: a second life the record missed.
                    if ($died["$($f.at)|$($f.h)"] -and [long]$f.utc - $died["$($f.at)|$($f.h)"] -gt 1000 -and [double]$f.hpBefore -gt 0) { Fail "line ${i}: $($f.h) is hit with health again after its death" } } elseif ($f.side -eq 'player' -and $f.damage -eq 'Damage') { $count.hitsOnPlayers++ } }
            'hurt' { $count.hurt++ }
            'target' { $count.targets++; if ($role -ne 'server' -and $script:offSince -and [long]$f.utc - $script:offSince -gt 2000) { Fail "line ${i}: an enemy takes a target while Noah is off camera" } }
            # An attack is a skill; the other actions on record are movement (landing).
            'action' { if ($f.side -eq 'enemy') { $count[$(if ($f.type -eq 'Skill') { 'enemyAttacks' } else { 'enemyOtherActions' })]++ } }
            'reaction' { if ($f.state -eq 'start') { $count.reactions++ } }
            'removed' { $count.removed++ }
            'death' {
                if (!$spawned["$($f.at)|$($f.h)"]) { Fail "line ${i}: the death of $($f.h), which never appeared" }
                if ($dead["$($f.at)|$($f.h)"]) { Fail "line ${i}: $($f.h) dies twice" }
                $dead["$($f.at)|$($f.h)"] = $true; $died["$($f.at)|$($f.h)"] = [long]$f.utc
                Judge $f (Origin @("enemy:$($f.h)", "remote:$($f.at)")) 'Kills'
            }
            'clear' { if ($f.origin -ne 'before_tracking') { Judge $f (Origin @($here)) 'Clears' } }
            'drop' { Judge $f (Origin @($here, 'inv')) 'Drops' }
            'gold' { $expected = Origin @($here, 'inv'); if ($f.origin -ne $expected) { Fail "line $i (gold): origin=$($f.origin), but the forced lines give $expected" } }
            'exit' {
                Judge $f (Origin @($here, "player:$($f.at)") @($trip)) 'Exits'
                if ($f.refused -eq '0') { $trip.Clear() }
            }
        }
    }
    foreach ($w in $waveOpen.Keys) { if (!$waveSpawned[$w]) { Fail "line $($waveOpen[$w]): wave $w popped and none of its enemies appeared" } }
    if ($lines.Count -and $lines[-1] -notmatch ' event=end$') { Fail 'incomplete tail: no end record' }
    if ($numbers.Count) { $top = ($numbers.Keys | Measure-Object -Maximum).Maximum; if ($top -ne $numbers.Count) { Fail "forced numbers are missing: $($numbers.Count) of $top are here" } }
    return [pscustomobject]@{ Failures = @($failures); Count = $count }
}

# Every alteration of a real record must be refused. A record that cannot take one is left to the others; each control
# must apply to at least one of them.
function Test-CombatControls {
    param([Parameter(Mandatory)][string[]]$Path)
    function Renumber($lines) { $n = 0; @(foreach ($l in $lines) { $n++; $l -replace ' seq=\d+ ', " seq=$n " }) }
    function Without($lines, [int]$at) { @(for ($i = 0; $i -lt $lines.Count; $i++) { if ($i -ne $at) { $lines[$i] } }) }
    function First($lines, [string]$pattern) { for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match $pattern) { return $i } }; return -1 }
    $controls = [ordered]@{
        'a forced line stripped'      = { param($l) $d = @($l | Where-Object { $_ -match ' event=(death|clear|exit) .*origin=forced:(\d+)' })[0]; if (!$d) { return $null }
            $n = [regex]::Match($d, 'origin=forced:(\d+)').Groups[1].Value; Renumber @($l | Where-Object { $_ -notmatch " event=forced n=$n " }) }
        'a forced kill called natural' = { param($l) $i = First $l ' event=death .*origin=forced:'; if ($i -lt 0) { return $null }; $c = @($l); $c[$i] = $c[$i] -replace 'origin=forced:\S+', 'origin=natural'; $c }
        'a spawn dropped'             = { param($l) $i = First $l ' event=death '; if ($i -lt 0) { return $null }; $h = [regex]::Match($l[$i], ' h=(\S+)').Groups[1].Value
            $s = First $l " event=spawn .* h=$([regex]::Escape($h)) "; if ($s -lt 0) { return $null }; Renumber (Without $l $s) }
        'a popped wave without its spawns' = { param($l) $i = First $l ' event=wave .* popped=1 end=0'; if ($i -lt 0) { return $null }; $w = [regex]::Match($l[$i], ' id=(\S+)').Groups[1].Value
            if ((First $l " event=spawn .* wave=$([regex]::Escape($w)) ") -lt 0) { return $null }; Renumber @($l | Where-Object { $_ -notmatch " event=spawn .* wave=$([regex]::Escape($w)) " }) }
        'an enemy seen alive after its death' = { param($l) $i = First $l ' event=death '; if ($i -lt 0) { return $null }; $m = [regex]::Match($l[$i], '^utc=(\d+) frame=(\d+) .* role=(\S+) event=death at=(\S+) h=(\S+)')
            $again = "utc=$($m.Groups[1].Value) frame=$($m.Groups[2].Value) seq=0 role=$($m.Groups[3].Value) event=sample at=$($m.Groups[4].Value) noah=0,0 view=-5..5,-1..4 inview=1 follows=noah enemies=$($m.Groups[5].Value):0,0:cam1:Search:Walk:-:hp20"
            Renumber @(@($l[0..$i]) + $again + @($l[($i + 1)..($l.Count - 1)])) }
        'an enemy hit after its death' = { param($l) $i = First $l ' event=death '; if ($i -lt 0) { return $null }; $m = [regex]::Match($l[$i], '^utc=(\d+) frame=(\d+) .* role=(\S+) event=death at=(\S+) h=(\S+)')
            $hit = "utc=$([long]$m.Groups[1].Value + 3000) frame=$($m.Groups[2].Value) seq=0 role=$($m.Groups[3].Value) event=hit at=$($m.Groups[4].Value) h=$($m.Groups[5].Value) side=enemy hpBefore=20 hpAfter=10"
            Renumber @(@($l[0..$i]) + $hit + @($l[($i + 1)..($l.Count - 1)])) }
        'a death written twice'       = { param($l) $i = First $l ' event=death '; if ($i -lt 0) { return $null }; Renumber @(@($l[0..$i]) + $l[$i] + @($l[($i + 1)..($l.Count - 1)])) }
        'the record cut short'        = { param($l) @($l[0..($l.Count - 3)]) }
        'a line lost'                 = { param($l) Without $l ([int]($l.Count / 2)) }
        'Noah off camera for 3 s'     = { param($l) $i = First $l ' event=target '; if ($i -lt 0) { return $null }; $m = [regex]::Match($l[$i], '^utc=(\d+) frame=(\d+) .* role=(\S+) event=target at=(\S+)')
            $off = "utc=$([long]$m.Groups[1].Value - 3000) frame=$($m.Groups[2].Value) seq=0 role=$($m.Groups[3].Value) event=view at=$($m.Groups[4].Value) noah=-99,0 view=-5..5,-1..4 inview=0 follows=noah"
            Renumber @(@($l[0..($i - 1)]) + $off + @($l[$i..($l.Count - 1)])) }
        'a kill moved to another room' = { param($l) $i = First $l ' event=death '; if ($i -lt 0) { return $null }; $c = @($l); $c[$i] = $c[$i] -replace ' at=\S+', ' at=stg_other/ma_other/room_other'; $c }
    }
    $results = [ordered]@{}
    foreach ($name in $controls.Keys) { $results[$name] = [ordered]@{ applied = 0; refused = 0; why = $null } }
    foreach ($file in $Path) {
        $lines = @([IO.File]::ReadAllLines($file))
        foreach ($name in $controls.Keys) {
            $altered = & $controls[$name] $lines
            if ($null -eq $altered) { continue }
            $r = Test-CombatLines -Text ((@($altered) -join "`n") + "`n")
            $results[$name].applied++
            if ($r.Failures.Count) { $results[$name].refused++; if (!$results[$name].why) { $results[$name].why = $r.Failures[0] } }
        }
        # A cut inside the last line.
        $text = [IO.File]::ReadAllText($file)
        $r = Test-CombatLines -Text $text.Substring(0, $text.Length - 9)
        if (!$r.Failures.Count) { $results['the record cut short'].applied++ }
    }
    return $results
}

function Assert-CombatTrace {
    param([Parameter(Mandatory)][string[]]$Path, [switch]$SelfTest)
    $report = [ordered]@{ files = @(); controls = $null; passed = $true }
    foreach ($file in $Path) {
        if (!(Test-Path -LiteralPath $file -PathType Leaf)) { $report.files += [ordered]@{ file = (Split-Path $file -Leaf); failures = @('missing') }; $report.passed = $false; continue }
        $r = Test-CombatLines -Text ([IO.File]::ReadAllText($file))
        $report.files += [ordered]@{ file = (Split-Path $file -Leaf); failures = @($r.Failures); count = $r.Count }
        if ($r.Failures.Count) { $report.passed = $false }
    }
    if ($SelfTest) {
        $report.controls = Test-CombatControls -Path $Path
        foreach ($c in $report.controls.Values) { if ($c.applied -lt 1 -or $c.refused -ne $c.applied) { $report.passed = $false } }
    }
    return $report
}

if ($Path) {
    $r = Assert-CombatTrace -Path $Path -SelfTest:$SelfTest
    $r | ConvertTo-Json -Depth 6
    if (!$r.passed) { exit 1 }
}
