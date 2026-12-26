# v0.5.2-b step 01: whether the co-op fight on record is complete, read offline from the two players' records.
#   Assert-CombatFight.ps1 -Evidence <sandbox evidence folder> [...]      the failures of each run
#   Assert-CombatFight.ps1 -Evidence <a passing run> -SelfTest            also alters its records and proves each is refused
# Per player: the record is whole (numbered 1, 2, 3 ... with no gap or repeat, and ended). In the fight room, read in order:
# every enemy life appears once and then dies once, naturally, and nothing names it before it appears or after it dies (a
# corpse sampled with no health excepted); a reused object's next life (h#n) appears only after the last one died, under a
# higher number; the game's own ClearContent clears the room naturally exactly once, after the last death; nothing is forced
# from the first enemy on, and the player never dies. Across the players: at least one enemy attack or damaging hit on a
# player is recorded. -ToExit (a solo record that goes on after its fight) reads the room up to the first exit after the clear.
param([string[]]$Evidence, [switch]$SelfTest)

# $Records: the text of each player's fight record, by player name.
function Test-CombatFight {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Records, [string]$Room, [switch]$ToExit)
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
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -notmatch ' seq=(\d+) ' -or [int]$Matches[1] -ne $i + 1) { [void]$failures.Add("$who`: line $($i + 1) is not number $($i + 1): a line is missing, repeated or out of order"); break }
        }
        $spawned = [ordered]@{}; $died = @{}; $lives = @{}; $clears = 0; $forced = 0; $unnatural = 0; $first = $false; $over = $false
        $here = " at=$Room "
        function Bad([string]$m) { [void]$failures.Add("$who`: $m") }
        # Anything said about an enemy life has to lie between its appearance and its death.
        function Named([string]$h, [string]$what, [bool]$corpse) {
            if (!$spawned.Contains($h)) { Bad "$what names $h before it appeared" }
            elseif ($died.ContainsKey($h) -and !$corpse) { Bad "$what names $h after its death" }
        }
        foreach ($l in $lines) {
            if ($l -match ' event=playerdeath ' -or $l -match ' event=hurt .* to=0( |$)') { [void]$failures.Add("$who died") }
            if ($l -match ' event=forced ' -and $first -and !$over) { $forced++ }
            if ($over -or !"$l ".Contains($here)) { continue }
            if ($l -match ' event=spawn .* h=(\S+) side=enemy ') {
                $h = $Matches[1]; $first = $true
                $object, $life = $h -split '#'; $life = if ($life) { [int]$life } else { 1 }
                if ($spawned.Contains($h)) { Bad "$h appears twice" }
                elseif ($lives.ContainsKey($object)) {
                    $last = $lives[$object]
                    if ($life -le $last.n) { Bad "$h appears after $($last.h): lives are out of order" }
                    if (!$died.ContainsKey($last.h)) { Bad "$h appears while $($last.h) still lives" }
                }
                $spawned[$h] = $true; $lives[$object] = @{ n = $life; h = $h }
            }
            elseif ($l -match ' event=death .* h=(\S+) ') {
                $h = $Matches[1]
                if (!$spawned.Contains($h)) { Bad "the death of $h comes before it appeared" }
                if ($died.ContainsKey($h)) { Bad "$h dies twice" }
                if ($l -match ' origin=natural( |$)') { $died[$h] = $true } else { $unnatural++ }
            }
            elseif ($l -match ' event=clear .* by=ClearContent origin=(\S+)') {
                if ($Matches[1] -eq 'natural') { $clears++ } else { $unnatural++ }
                $living = @($spawned.Keys | Where-Object { !$died.ContainsKey($_) })
                if ($living.Count) { Bad "the clear comes while $($living -join ', ') still live(s)" }
            }
            elseif ($l -match ' event=sample .* enemies=(\S+)') {
                if ($Matches[1] -ne '-') { foreach ($e in $Matches[1] -split ';') { $part = $e -split ':'; Named $part[0] 'a sample' ($part[-1] -eq 'hp0') } }
            }
            elseif ($l -match ' event=exit ' -and $ToExit -and $clears) { $over = $true }
            elseif ($l -match ' event=(\S+) .* h=(\S+) ') {
                $what = $Matches[1]; $h = $Matches[2]
                # Noah and the Lilliputs carry the same kinds of line; only an enemy's name a life.
                if ($l -match ' side=(player|ally) ') { if ($what -eq 'hit' -and $l -match ' side=player ' -and $l -match ' damage=Damage ') { $attacks++ } }
                elseif ($what -in 'hit', 'action', 'reaction', 'target', 'removed') {
                    if ($what -eq 'action' -and $l -match ' type=Skill ') { $attacks++ }
                    Named $h "$(if ($what -eq 'action') { 'an' } else { 'a' }) $what line" $false
                }
            }
        }
        $alive = @($spawned.Keys | Where-Object { !$died.ContainsKey($_) })
        if (!$spawned.Count) { [void]$failures.Add("$who`: no enemy appeared in $Room") }
        if ($alive.Count) { [void]$failures.Add("$who`: $($alive.Count) of $($spawned.Count) enemies have no natural death: $($alive -join ', ')") }
        if ($clears -ne 1) { [void]$failures.Add("$who`: $clears natural ClearContent clears of $Room, one is needed") }
        if ($ToExit -and !$over) { [void]$failures.Add("$who`: no clear and exit of the fight room") }
        if ($unnatural) { [void]$failures.Add("$who`: $unnatural forced deaths or clears in $Room") }
        if ($forced) { [void]$failures.Add("$who`: $forced forced lines after the fight began") }
        $count[$who] = [ordered]@{ spawns = $spawned.Count; naturalDeaths = @($spawned.Keys | Where-Object { $died.ContainsKey($_) }).Count; naturalClears = $clears; forcedAfterStart = $forced }
    }
    if (!$attacks) { [void]$failures.Add('no enemy attack and no damaging hit on a player is recorded') }
    return [pscustomobject]@{ Room = $Room; Failures = @($failures | Select-Object -Unique); Count = $count; EnemyAttacksAndHits = $attacks }
}

function Read-FightRecords([string]$folder) {
    $r = [ordered]@{}
    foreach ($w in 'P1', 'P2') { $f = Join-Path $folder "combat-fight-$w.log"; $r[$w] = if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f) } else { '' } }
    return $r
}

# Alterations of a passing run's records, each of which must be refused for its own reason. Where the numbers are put right
# again after an alteration, the order and pairing rules have to refuse it; where not, the gap in the numbers does too.
function Test-CombatFightControls([string]$folder) {
    $good = Read-FightRecords $folder
    $room = (Test-CombatFight -Records $good).Room
    $at = [regex]::Escape($room)
    function Lines([string]$t) { @($t.TrimEnd("`r", "`n") -split "`r?`n") }
    function Text($l) { (@($l) -join "`n") + "`n" }
    function Numbered($l) { $n = 0; Text @(foreach ($x in $l) { $n++; $x -replace ' seq=\d+ ', " seq=$n " }) }
    function IndexOf($l, [string]$p) { for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match $p) { return $i } }; throw "The record has nothing matching $p" }
    function Without($l, [int[]]$n) { @(for ($i = 0; $i -lt $l.Count; $i++) { if ($i -notin $n) { $l[$i] } }) }
    function After($l, [int]$n, [string]$new) { @(@($l[0..$n]) + $new + @($l[($n + 1)..($l.Count - 1)])) }
    function Moved($l, [int]$from, [int]$before) { $x = $l[$from]; $rest = @(Without $l $from); $to = if ($from -lt $before) { $before - 1 } else { $before }; @(After $rest ($to - 1) $x) }
    function Id([string]$line) { [regex]::Match($line, ' h=(\S+)').Groups[1].Value }
    $spawn = " event=spawn at=$at .*side=enemy "; $death = " event=death at=$at "; $clear = " event=clear at=$at by=ClearContent "
    function Pair($l) { $s = IndexOf $l $spawn; @($s, (IndexOf $l "$death.*h=$([regex]::Escape((Id $l[$s]))) ")) }
    $controls = [ordered]@{
        'a death removed'                    = @('have no natural death', { $l = Lines $good.P1; Numbered (Without $l (IndexOf $l $death)) })
        'a spawn and its death removed'      = @('a line is missing', { $l = Lines $good.P1; Text (Without $l (Pair $l)) })
        'a spawn and its death removed, renumbered' = @('before it appeared', { $l = Lines $good.P1; Numbered (Without $l (Pair $l)) })
        'a death moved before its spawn'     = @('comes before it appeared', { $l = Lines $good.P1; $p = Pair $l; Numbered (Moved $l $p[1] $p[0]) })
        'a duplicated spawn'                 = @('appears twice', { $l = Lines $good.P1; $n = IndexOf $l $spawn; Numbered (After $l $n $l[$n]) })
        'a duplicated death'                 = @('dies twice', { $l = Lines $good.P1; $n = IndexOf $l $death; Numbered (After $l $n $l[$n]) })
        'a missing line'                     = @('a line is missing', { $l = Lines $good.P1; Text (Without $l (IndexOf $l " event=gold at=$at ")) })
        'two lines swapped'                  = @('out of order', { $l = Lines $good.P1; $n = IndexOf $l $death; Text (Moved $l ($n + 1) $n) })
        'the clear removed'                  = @('0 natural ClearContent', { $l = Lines $good.P1; Numbered (Without $l (IndexOf $l $clear)) })
        'the clear forced'                   = @('forced deaths or clears', { $l = Lines $good.P1; $n = IndexOf $l $clear; $l[$n] = $l[$n] -replace 'origin=\S+', 'origin=forced:9'; Text $l })
        'the clear moved before the last death' = @('the clear comes while', { $l = Lines $good.P1; $last = @(0..($l.Count - 1) | Where-Object { $l[$_] -match $death })[-1]; Numbered (Moved $l (IndexOf $l $clear) $last) })
        'a second life''s death given to the first' = @('dies twice', { $l = Lines $good.P1; $n = IndexOf $l "$death.*h=\S+#\d+ "; $l[$n] = $l[$n] -replace '( h=[^\s#]+)#\d+ ', '$1 '; Text $l })
        'an enemy left alive'                = @('have no natural death', { $l = Lines $good.P1; $n = IndexOf $l $spawn; Numbered (After $l $n ($l[$n] -replace ' h=\S+', ' h=99.1')) })
        'a forced line inside the fight'     = @('forced lines after the fight began', { $l = Lines $good.P1; $n = IndexOf $l $spawn; Numbered (After $l $n 'utc=0 frame=0 seq=0 role=P1 event=forced n=9 cmd=dev_clear scope=room:x') })
        'the player dies'                    = @('P1 died', { $l = Lines $good.P1; $n = IndexOf $l $spawn; Numbered (After $l $n "utc=0 frame=0 seq=0 role=P1 event=playerdeath at=$room h=3.1") })
    }
    $results = [ordered]@{}
    function Judge([string]$name, [string]$reason, $records) {
        $r = Test-CombatFight -Records $records -Room $room
        $why = @($r.Failures | Where-Object { $_ -match $reason })[0]
        $results[$name] = [ordered]@{ refused = [bool]$why; why = if ($why) { $why } else { "not refused for '$reason': $(@($r.Failures)[0])" } }
    }
    foreach ($name in $controls.Keys) { Judge $name $controls[$name][0] ([ordered]@{ P1 = & $controls[$name][1]; P2 = $good.P2 }) }
    Judge 'P2''s record cut short' 'the record is cut short' ([ordered]@{ P1 = $good.P1; P2 = $good.P2.Substring(0, [int]($good.P2.Length / 2)) })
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
