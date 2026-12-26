# v0.5.2-b step 01: whether the co-op fight on record is complete, read offline from the two players' records.
#   Assert-CombatFight.ps1 -Evidence <sandbox evidence folder> [...]      the failures of each run
#   Assert-CombatFight.ps1 -Evidence <a passing run> -SelfTest            also alters its records and proves each is refused
# Per player, in the fight room: the record is whole, enemies appear, every one of them (reused lives included) dies
# naturally, the game's own ClearContent clears the room naturally exactly once, nothing is forced from the first enemy on,
# and the player never dies. Across the players: at least one enemy attack or damaging hit on a player is recorded.
param([string[]]$Evidence, [switch]$SelfTest)

# $Records: the text of each player's fight record, by player name.
function Test-CombatFight {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Records, [string]$Room)
    $failures = New-Object System.Collections.ArrayList
    if (!$Room) {
        # The fight room is the one with the most enemies across the records.
        $Room = @($Records.Values | ForEach-Object { $_ -split "`r?`n" } | Where-Object { $_ -match ' event=spawn .*side=enemy ' } |
            ForEach-Object { [regex]::Match($_, ' at=(\S+)').Groups[1].Value } | Group-Object | Sort-Object Count -Descending)[0].Name
    }
    $attacks = 0; $count = [ordered]@{}
    foreach ($who in $Records.Keys) {
        $text = [string]$Records[$who]
        if (!$text) { [void]$failures.Add("$who has no fight record"); continue }
        $lines = @($text.TrimEnd("`r", "`n") -split "`r?`n")
        if (!$text.EndsWith("`n") -or $lines[-1] -notmatch ' event=end$') { [void]$failures.Add("$who`: the record is cut short") }
        $spawned = [ordered]@{}; $died = @{}; $clears = 0; $forced = 0; $unnatural = 0; $first = $false
        $here = " at=$Room "
        foreach ($l in $lines) {
            if ($l -match ' event=playerdeath ' -or $l -match ' event=hurt .* to=0( |$)') { [void]$failures.Add("$who died") }
            if ($l -match ' event=forced ' -and $first) { $forced++ }
            if (!"$l ".Contains($here)) { continue }
            if ($l -match ' event=spawn .* h=(\S+) side=enemy ') { $spawned[$Matches[1]] = $true; $first = $true }
            elseif ($l -match ' event=death .* h=(\S+) ') { $h = $Matches[1]; if ($l -match ' origin=natural( |$)') { $died[$h] = $true } else { $unnatural++ } }
            elseif ($l -match ' event=clear .* by=ClearContent origin=(\S+)') { if ($Matches[1] -eq 'natural') { $clears++ } else { $unnatural++ } }
            elseif ($l -match ' event=action .*side=enemy type=Skill ' -or $l -match ' event=hit .*side=player .* damage=Damage ') { $attacks++ }
        }
        $alive = @($spawned.Keys | Where-Object { !$died[$_] })
        if (!$spawned.Count) { [void]$failures.Add("$who`: no enemy appeared in $Room") }
        if ($alive.Count) { [void]$failures.Add("$who`: $($alive.Count) of $($spawned.Count) enemies have no natural death: $($alive -join ', ')") }
        if ($clears -ne 1) { [void]$failures.Add("$who`: $clears natural ClearContent clears of $Room, one is needed") }
        if ($unnatural) { [void]$failures.Add("$who`: $unnatural forced deaths or clears in $Room") }
        if ($forced) { [void]$failures.Add("$who`: $forced forced lines after the fight began") }
        $count[$who] = [ordered]@{ spawns = $spawned.Count; naturalDeaths = @($spawned.Keys | Where-Object { $died[$_] }).Count; naturalClears = $clears; forcedAfterStart = $forced }
    }
    if (!$attacks) { [void]$failures.Add('no enemy attack and no damaging hit on a player is recorded') }
    return [pscustomobject]@{ Room = $Room; Failures = @($failures | Select-Object -Unique); Count = $count; EnemyAttacksAndHits = $attacks }
}

function Read-FightRecords([string]$folder) {
    $r = [ordered]@{}
    foreach ($w in 'P1', 'P2') { $f = Join-Path $folder "combat-fight-$w.log"; $r[$w] = if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f) } else { '' } }
    return $r
}

# Alterations of a passing run's records, each of which must be refused.
function Test-CombatFightControls([string]$folder) {
    $good = Read-FightRecords $folder
    $room = (Test-CombatFight -Records $good).Room
    $at = [regex]::Escape($room)
    function Lines([string]$t) { @($t.TrimEnd("`r", "`n") -split "`r?`n") }
    function Text($l) { (@($l) -join "`n") + "`n" }
    function IndexOf($l, [string]$p) { for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match $p) { return $i } }; throw "The record has nothing matching $p" }
    function Without($l, [int]$n) { @(for ($i = 0; $i -lt $l.Count; $i++) { if ($i -ne $n) { $l[$i] } }) }
    function After($l, [int]$n, [string]$new) { @(@($l[0..$n]) + $new + @($l[($n + 1)..($l.Count - 1)])) }
    $controls = [ordered]@{
        'a death removed'  = { $l = Lines $good.P1; Text (Without $l (IndexOf $l " event=death at=$at ")) }
        'the clear removed' = { $l = Lines $good.P1; Text (Without $l (IndexOf $l " event=clear at=$at by=ClearContent ")) }
        'the clear forced' = { $l = Lines $good.P1; $n = IndexOf $l " event=clear at=$at by=ClearContent "; $l[$n] = $l[$n] -replace 'origin=\S+', 'origin=forced:9'; Text $l }
        'an enemy left alive' = { $l = Lines $good.P1; $n = IndexOf $l " event=spawn at=$at .*side=enemy "; Text (After $l $n ($l[$n] -replace ' h=\S+', ' h=99.1')) }
        'a forced line inside the fight' = { $l = Lines $good.P1; $n = IndexOf $l " event=spawn at=$at .*side=enemy "; Text (After $l $n 'utc=0 frame=0 seq=0 role=P1 event=forced n=9 cmd=dev_clear scope=room:x') }
        'the player dies'  = { $l = Lines $good.P1; $n = IndexOf $l " event=spawn at=$at .*side=enemy "; Text (After $l $n "utc=0 frame=0 seq=0 role=P1 event=playerdeath at=$room h=3.1") }
    }
    $results = [ordered]@{}
    foreach ($name in $controls.Keys) {
        $records = [ordered]@{ P1 = & $controls[$name]; P2 = $good.P2 }
        $r = Test-CombatFight -Records $records -Room $room
        $results[$name] = [ordered]@{ refused = [bool]$r.Failures.Count; why = @($r.Failures)[0] }
    }
    $r = Test-CombatFight -Records ([ordered]@{ P1 = $good.P1; P2 = $good.P2.Substring(0, [int]($good.P2.Length / 2)) }) -Room $room
    $results['P2''s record cut short'] = [ordered]@{ refused = [bool]$r.Failures.Count; why = @($r.Failures)[0] }
    return $results
}

if ($Evidence) {
    $passed = $true; $out = [ordered]@{}
    foreach ($folder in $Evidence) {
        $r = Test-CombatFight -Records (Read-FightRecords $folder)
        $out[(Split-Path $folder -Leaf)] = [ordered]@{ room = $r.Room; failures = @($r.Failures); count = $r.Count; enemyAttacksAndHits = $r.EnemyAttacksAndHits }
        if ($r.Failures.Count) { $passed = $false }
        if ($SelfTest) { $c = Test-CombatFightControls $folder; $out["$(Split-Path $folder -Leaf) controls"] = $c; if (@($c.Values | Where-Object { !$_.refused }).Count) { $passed = $false } }
    }
    $out | ConvertTo-Json -Depth 6
    if (!$passed) { exit 1 }
}
