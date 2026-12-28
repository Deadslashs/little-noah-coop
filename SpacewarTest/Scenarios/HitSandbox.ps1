# Case i of the Sandbox part (the body of its Invoke-CaseI): v0.5.2-b step 06, attacks from both players and the server's
# verdict on each hit. Parts, by NOAH_HIT_PARTS (all when empty); each makes its own fight and can be run alone:
#   fight   both players fight one room's enemies, made long-lived on the server; then the enemies are weakened and killed.
#           Judged by Assert-Hits.ps1 over the three records, with its altered copies; and, since v0.5.2-b step 08, whom
#           each enemy went for by Assert-Aim.ps1 over the same fight. Only a target against the rule fails that; the
#           situations two attackers and fire can make are counted, and one that did not happen is named, not failed
#   forge   packets the player's game really sent are sent again, altered, or too late
# Traps against enemies are not here: two ways of bringing one to an enemy reached nothing (docs/TESTING.md, step 06).
. "$PSScriptRoot\Assert-Hits.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'fight', 'forge' })
Step "==== case i: attacks and hits ($($parts -join ', ')) ===="
Clear-Drivers
# How often a game made a record anew because its character object had gone to a later enemy.
function Reused-Count([string]$log) { [regex]::Matches([string](Read-Shared $log), 'reused record made again:').Count }
$reusedBefore = @{ P1 = Reused-Count $gameLogs['mod.log']; P2 = Reused-Count $guestLogs['mod.log'] }
$observed.hits = [ordered]@{}
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
foreach ($w in $all) { $r = Dev $w 'hit on'; Check "i: $w records its hits" ($r -match '^dev: done') $r }
foreach ($w in 'P1', 'P2') { $r = Dev $w 'hit keep on'; Check "i: $w's Noah is kept alive" ($r -match '^dev: done') $r }
function Lines-Of([string]$who, [string]$pattern) { @(Read-Combat $drivers[$who] $pattern) }
function Hit-Records { $r = @{}; foreach ($w in $all) { $r[$w] = Lines-Of $w ' event=(impact|sent|cast|verdict|hp|spawn|death|left|removed) ' }; $r }
# The server's living enemies (or a game's copies of them): record -> HP. $script:cleared is the room's flag beside it.
function Hps([string]$who) {
    $had = @(Traced-Of $who '^dev: hit hp gen=').Count
    $r = Dev $who 'hit hps'
    $script:cleared = [regex]::Match($r, 'cleared=(-?\d+)').Groups[1].Value
    $map = @{}
    foreach ($l in @(Traced-Of $who '^dev: hit hp gen=') | Select-Object -Skip $had) { $map[(Value $l 'gen')] = [int](Value $l 'hp') }
    $map
}
function Show-Hps($map) { @($map.Keys | Sort-Object | ForEach-Object { "$_=$($map[$_])" }) -join ' ' }
function Settle([int]$ms = 1500) { Start-Sleep -Milliseconds $ms; & $global:NoahGuard }
# The server goes to a fight room and holds it still; the players follow; the enemies get much more HP, on the server first.
# -Unjudged: a room that is only somewhere else to be; no hit in it counts, so it may be a cleared one.
# More enemies, each then put on the floor in all three worlds, where both bots reach them: the room's own placements
# can be out of reach. The server holds them still from then on.
function Add-Enemies([int]$count) {
    [void](Dev 'server' 'freeze off')
    $next = [int]([regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value)
    foreach ($w in 'P1', 'P2') { foreach ($i in 0..($count - 1)) { [void](Dev $w "register ChrRat0_E $($next + $i)") } }
    $r = Dev 'server' "spawn ChrRat0_E $count" 30; Check "i: the server spawns $count more enemies" ($r -match '^dev: (done|started)') $r
    Settle 6000
    [void](Dev 'server' 'freeze on')
    foreach ($i in 0..($count - 1)) {
        $gen = 'dev_{0:D4}' -f ($next + $i); $x = (-3 + 1.2 * $i).ToString('F1', [Globalization.CultureInfo]::InvariantCulture)
        foreach ($w in 'server', 'P1', 'P2') { $r = Dev $w "hit move $gen $x 0.02"; if ($w -ne 'server') { Check "i: $w has $gen on the floor" ($r -match '^dev: done') $r } }
    }
    Settle
}
function Enter-Fight([string]$map, [int]$tough = 30000, [switch]$Unjudged) {
    foreach ($w in $all) { [void](Dev $w 'hit tough 0') }
    [void](Dev 'server' 'freeze off')
    $from = Room 'server'
    Mark 'P1', 'P2' 'travel'
    $r = Dev 'server' "room $map"; Check "i: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "i: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Start-Sleep 3
    $r = Dev 'server' 'freeze on'; Check "i: the server holds $map still" ($r -match '^dev: done') $r
    if ($tough) { foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w "hit tough $tough") } }
    Settle
    $h = Hps 'server'
    if (!$Unjudged) { Check "i: $map has living enemies and is not cleared" ($h.Count -gt 0 -and $script:cleared -eq '0') "cleared=$($script:cleared) $(Show-Hps $h)" }
}
# Both bots fight at once for a while; the skill buttons are pressed in turn.
function Fight([int]$seconds, [string[]]$who = @('P1', 'P2')) {
    foreach ($w in $who) { [void](Dev $w 'hit press on'); Send-Driver $w "clear $seconds stay" }
    $end = (Get-Date).AddSeconds($seconds + 2)
    while ((Get-Date) -lt $end) { & $global:NoahGuard; Start-Sleep 1 }
}
function Stop-Fight { foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit press off'); Send-Driver $w 'clear 0' }; Settle 2500 }

# Lilliputs: the starting ones on foot, then three of each player's own.
foreach ($w in 'P1', 'P2') {
    foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
    Check "i: $w takes the starting Lilliputs on foot" ([bool]@(Traced-Of $w '^Native local equipment \[ ').Count) "$(@(Traced-Of $w '^Native local equipment')[-1])"
}
foreach ($pair in @(@('P1', 'Arc0'), @('P1', 'Bma0'), @('P1', 'Png0'), @('P2', 'Arc0'), @('P2', 'Bma0'), @('P2', 'Png0'))) {
    $r = Dev $pair[0] "hit give sm_Chr$($pair[1])" 30; Check "i: $($pair[0]) is given $($pair[1])" ($r -match '^dev: done') $r
    Start-Sleep 2; Wait-Play $pair[0]
}
# Accessory attacks and fire: the game's own passives, found by their effect.
foreach ($effect in 'Explode01', 'StatusEffectRateFire') {
    $had = @(Traced-Of 'P1' '^dev: hit accessory ').Count
    [void](Dev 'P1' "hit accessories $effect")
    $ids = @(@(Traced-Of 'P1' '^dev: hit accessory ') | Select-Object -Skip $had | ForEach-Object { Value $_ 'item' })
    Check "i: the game has an accessory for $effect" ($ids.Count -gt 0) "$($ids -join ' ')"
    # The last row is the strongest of the three.
    foreach ($w in 'P1', 'P2') { foreach ($id in @($ids | Select-Object -Last 1)) { $r = Dev $w "give accessory $id"; Check "i: $w gets $effect ($id)" ($r -match '^dev: (done|started)') $r; Start-Sleep 2; Wait-Play $w } }
}
[void](Dev 'server' 'hit statuses')
foreach ($l in @(Traced-Of 'server' '^dev: hit statusrow ')) { Step "i: $($l -replace '^dev: hit ')" }

if ($parts -ccontains 'fight') {
    Step '== i: fight =='
    foreach ($w in $all) { $r = Dev $w 'ai on'; Check "i: $w records its enemies' targets" ($r -match '^dev: done') $r }
    Enter-Fight 'ma_0101_C_02_01'
    $late = 'overkill|together|inflight'
    foreach ($round in 1..5) {
        Fight 50
        Stop-Fight
        $now = Get-NoahHits (Hit-Records)
        $short = @($now.Failures -like 'minimum*' | Where-Object { $_ -notmatch $late })
        Step "i: fight round $round, P1 $(($now.Counts.P1 | ConvertTo-Json -Compress)) P2 $(($now.Counts.P2 | ConvertTo-Json -Compress))"
        if (!$short.Count) { break }
    }
    # The end: enemies weakened on the server again and again while both attack. One player's link is 300 ms slow (the
    # driver's "move slow": its real packets, both ways, held and sent on in order; nothing forged), P2's and P1's in
    # turn, so that the other's hit kills while the slow player's hits on that enemy are on their way.
    # A refused late hit is wanted from each player: its link is the slow one while the other's hit kills.
    $late1 = @{ P1 = 0; P2 = 0 }
    foreach ($round in 1..6) {
        Add-Enemies 6
        $slow = if ($late1.P2 -and !$late1.P1) { 'P1' } elseif ($late1.P1 -and !$late1.P2) { 'P2' } elseif ($round % 2) { 'P2' } else { 'P1' }
        [void](Tell $slow 'move slow 300 0 0' '^move: ')
        foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit press on'); Send-Driver $w 'clear 14 stay' }
        foreach ($again in 1..4) { Start-Sleep 3; [void](Dev 'server' 'hit weaken 5') }
        Stop-Fight
        [void](Tell $slow 'move slow off' '^move: '); Settle
        $st = Tell $slow 'move status' '^move: '
        Check "i: $slow`'s packets were held and sent on" ([int](Value $st 'delivered') -gt 0) $st
        $now = Get-NoahHits (Hit-Records)
        Step "i: kill round $round ($slow slow), together $($now.Counts.together), inflight $($now.Counts.inflight) of $($now.Counts.notAlive) not alive, kills P1 $($now.Counts.P1.kills) P2 $($now.Counts.P2.kills), overkill P1 $($now.Counts.P1.overkill) P2 $($now.Counts.P2.overkill)"
        $late1 = $now.Counts.inflightBy
        if ($late1.P1 -and $late1.P2 -and !@($now.Failures -match $late).Count) { break }
    }
    Keep-Records 'i-fight'
    $records = Hit-Records
    $judged = Get-NoahHits $records
    $observed.hits.fight = [ordered]@{ counts = $judged.Counts; failures = $judged.Failures }
    Step "i: fight counted $($judged.Counts | ConvertTo-Json -Compress -Depth 4)"
    Step "i: kills P1 $($judged.Counts.P1.kills) (killing impacts $($judged.Counts.P1.killingImpacts)), P2 $($judged.Counts.P2.kills) (killing impacts $($judged.Counts.P2.killingImpacts))"
    foreach ($w in 'P1', 'P2') { Check "i: a hit of $w's on its way past the other's kill is refused" ($judged.Counts.inflightBy[$w] -gt 0) "$($judged.Counts.inflightBy[$w])" }
    Check 'i: every hit of both players counted once on the server, and nothing else took HP' (!$judged.Failures.Count) "$($judged.Failures.Count) failures; $(@($judged.Failures | Select-Object -First 6) -join '; ')"
    foreach ($c in (Test-NoahHitControls $records).GetEnumerator()) { Check "i: the checker refuses $($c.Key)" $c.Value '' }
    & {
        . "$PSScriptRoot\Assert-Aim.ps1"
        $aim = @{}; foreach ($w in $all) { $aim[$w] = Lines-Of $w ' event=(ai-\S+|verdict|spawn|death|left|removed|forced) ' }
        $x = Test-Aim -Records $aim -NoAttacks
        $n = $x.Counts
        $observed.hits.targets = [ordered]@{ counts = $n; notes = @($x.Notes); failures = @($x.Failed | Select-Object -First 40) }
        Step "i: targets counted $($n | ConvertTo-Json -Compress)"
        foreach ($note in $x.Notes) { Step "i: targets MEASURE $note" }
        Check 'i: every enemy went for the player the rule gives' $x.Passed "$($x.Failed.Count) failures; $(@($x.Failed | Select-Object -First 5 | ForEach-Object { "$($_.Kind): $($_.What)" }) -join '; ')"
        $live = [ordered]@{
            'P1 stronger while both hit' = $n.weakP1 + $n.overP1; 'P2 stronger while both hit' = $n.weakP2 + $n.overP2
            'P1 took it as P2''s hits ran out' = $n.agedP1; 'P2 took it as P1''s hits ran out' = $n.agedP2
            'fire alone held an enemy (samples)' = $n.burnHeldP1 + $n.burnHeldP2; 'real hits outdid a fire' = $n.outburnP1 + $n.outburnP2
            'changes of target by a pull' = $n.takeovers
        }
        foreach ($k in $live.Keys) { Step "i: $(if ($live[$k]) { "SHOWN $($live[$k])" } else { 'NOT SHOWN in this run' }): $k" }
        $copies = @(Test-AimControls -Records $aim -NoAttacks)
        foreach ($c in $copies) {
            if (!$c.Judged) { if ($c.Name -notlike 'attack*') { Step "i: nothing to alter for the checker's copy ($($c.Name))" }; continue }
            Check "i: the target checker refuses an altered copy ($($c.Name))" $c.Refused "$($c.Why)"
        }
    }
    $Result.Add('i:fight')
}

if ($parts -ccontains 'forge') {
    Step '== i: forged and late =='
    Enter-Fight 'ma_0101_C_03_01'
    $first = @(Lines-Of 'server' ' event=verdict ').Count
    Fight 12
    Stop-Fight
    $early = @(@(Lines-Of 'server' ' event=verdict ') | Select-Object -Skip $first)
    Check 'i: hits sent in the first moments after arriving are taken' (@($early -match ' refused=- type=hit ').Count -gt 0 -and !@($early -match ' refused=(player_not_in_room|from_another_room|unknown_attack) ').Count) "$($early.Count) verdicts, $(@($early -match ' refused=- type=hit ').Count) taken"
    # ma_0101_C_03_01 has upper platforms: if a bot slid off to y=0 before hitting an enemy, place it beside one and fight briefly.
    $alive0 = Hps 'server'
    $needHelp = @('P1', 'P2' | Where-Object {
        $mine0 = Lines-Of $_ ' event=sent .* forged=0 type=hit '
        !@($mine0 | Where-Object { $_ -notmatch ' hit=0\.0 ' -and $_ -match ' attack=[1-9]' -and $alive0.ContainsKey((Value $_ 'gen')) }).Count -or
        !@($mine0 | Where-Object { $_ -match ' attack=0 ' -and $_ -notmatch ' hit=0\.0 ' -and $alive0.ContainsKey((Value $_ 'gen')) }).Count
    })
    if ($needHelp.Count -gt 0 -and $alive0.Count -gt 0) {
        $g0 = @($alive0.Keys)[0]
        foreach ($w in $needHelp) {
            $ch = @(Lines-Of $w " event=census .* gen=$([regex]::Escape($g0)) ")
            if ($ch.Count) { [void](Dev $w "ai near $(Value $ch[-1] 'h') -1.2") }
        }
        Fight 8
        Stop-Fight
    }
    function Refusals([string]$who, [string]$why) {
        $slot = $who.Substring(1)
        $had = @(Traced-Of 'server' '^dev: hit refusedcount ').Count
        [void](Dev 'server' 'hit refused')
        $l = @(@(Traced-Of 'server' '^dev: hit refusedcount ') | Select-Object -Skip $had | Where-Object { $_ -match "p=$slot why=$([regex]::Escape($why)) " })
        if ($l.Count) { [int](Value $l[-1] 'n') } else { 0 }
    }
    # One packet of a player's, altered or not: the server's enemies keep their HP, its counter for that reason rises by
    # one, and that player's own copies still stand as the server's.
    function Forge([string]$who, [string]$what, [string]$send, [string]$why) {
        # A burn lasts ten seconds after the last hit: nothing may still be ticking.
        $was = $null
        foreach ($i in 1..15) { $now = Show-Hps (Hps 'server'); if ($now -eq $was) { break }; $was = $now; Settle 1500 }
        $n = Refusals $who $why; $before = Show-Hps (Hps 'server')
        $r = Dev $who "hit forge $send"; Settle
        $after = Show-Hps (Hps 'server'); $rose = (Refusals $who $why) - $n; $own = Show-Hps (Hps $who)
        Check "i: $who, $what takes no HP and is refused as $why" ($r -match '^dev: done' -and $before -eq $after -and $rose -eq 1) "$send; rose $rose; before [$before] after [$after]"
        Check "i: $who's copies stay right after $what" ($own -eq $after) "$who [$own] server [$after]"
    }
    $from = @{}
    $alive = Hps 'server'
    foreach ($w in 'P1', 'P2') {
        $mine = Lines-Of $w ' event=sent .* forged=0 '
        $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
        $from[$w] = @{
            Hit = @($mine | Where-Object { $_ -match ' type=hit ' -and $_ -notmatch ' hit=0\.0 ' -and $_ -match ' attack=[1-9]' -and $alive.ContainsKey((Value $_ 'gen')) })[-1]
            # A tick has no impact number; an accessory's hit has one and no attack.
            Tick = @($mine | Where-Object { $_ -match ' type=hit ' -and $_ -match ' attack=0 hit=0\.0 ' })[-1]
            Accessory = @($mine | Where-Object { $_ -match ' type=hit .* attack=0 ' -and $_ -notmatch ' hit=0\.0 ' -and $alive.ContainsKey((Value $_ 'gen')) })[-1]
            Cast = @($mine | Where-Object { $_ -match ' type=attack ' })[-1]
            Theirs = @(Lines-Of $other ' event=sent .* forged=0 type=attack ')[-1]
            Other = $other; Slot = $w.Substring(1)
        }
    }
    foreach ($w in 'P1', 'P2') {
        $f = $from[$w]; $other = $f.Other
        Check "i: there is a hit of $w's on a living enemy, and an attack of each player, to forge from" ($f.Hit -and $f.Cast -and $f.Theirs) "$($f.Hit)"
        Check "i: there is a tick and an accessory hit of $w's to send again" ($f.Tick -and $f.Accessory) "tick: $($f.Tick); accessory: $($f.Accessory)"
        if ($f.Hit -and $f.Cast -and $f.Theirs) {
            $k = Value $f.Hit 'k'
            Forge $w 'the same hit packet again' "$k same" 'late'
            if ($f.Tick) { Forge $w 'the same tick packet again' "$(Value $f.Tick 'k') same" 'late' }
            Forge $w 'the same attack packet again' "$(Value $f.Cast 'k') same" 'late'
            Forge $w 'the same impact under a new counter' "$k new" 'repeat'
            if ($f.Accessory) { Forge $w 'the same accessory hit under a new counter' "$(Value $f.Accessory 'k') new" 'repeat' }
            Forge $w 'a hit of an attack nobody told' "$k new attack=987654321 impact=901" 'unknown_attack'
            Forge $w "a hit naming $other's attack" "$k new attack=$(Value $f.Theirs 'attack') impact=902" 'unknown_attack'
            Forge $w "a hit for $other's character" "$k new slot=$($other.Substring(1)) impact=903" "for_$($other)'s_character"
        }
    }
    Enter-Fight 'ma_0101_C_04_01' -Unjudged
    foreach ($w in 'P1', 'P2') { if ($from[$w].Hit) { Forge $w 'a hit from the previous room' "$(Value $from[$w].Hit 'k') new impact=905" 'from_another_room' } }
    Enter-Fight 'ma_0101_C_03_01'
    foreach ($w in 'P1', 'P2') { if ($from[$w].Hit) { Forge $w 'a hit of the same room before it was left and entered again' "$(Value $from[$w].Hit 'k') new impact=906" 'from_another_room' } }
    Keep-Records 'i-forge'

    # A new impact of an attack of each player's, after its enemy died of that player's own hits. The enemies are added
    # ones, on the floor: the room's own can be out of reach, or all dead after the first player's turn.
    foreach ($w in 'P1', 'P2') {
        $since = @(Lines-Of $w ' event=sent .* forged=0 type=hit ').Count
        $dead = $null
        foreach ($round in 1..3) {
            Add-Enemies 4
            [void](Dev $w 'hit press on'); Send-Driver $w 'clear 8 stay'
            foreach ($again in 1..2) { Start-Sleep 3; [void](Dev 'server' 'hit weaken 1') }
            Stop-Fight
            $alive = Hps 'server'
            $dead = @(@(Lines-Of $w ' event=sent .* forged=0 type=hit ') | Select-Object -Skip $since | Where-Object { $_ -notmatch ' hit=0\.0 ' -and $_ -match ' attack=[1-9]' -and !$alive.ContainsKey((Value $_ 'gen')) })[-1]
            if ($dead) { break }
        }
        Check "i: an enemy $w hit is dead before its late hit" ([bool]$dead) "$dead"
        if ($dead) { Forge $w 'a hit delayed past the kill' "$(Value $dead 'k') new impact=904" 'enemy_not_alive' }
    }
    $Result.Add('i:forge')
}

$reused = [ordered]@{ P1 = (Reused-Count $gameLogs['mod.log']) - $reusedBefore.P1; P2 = (Reused-Count $guestLogs['mod.log']) - $reusedBefore.P2 }
$observed.hits.reusedRecords = $reused
if ($reused.P1 + $reused.P2) { Step "i: a reused record was made again, P1 $($reused.P1) times and P2 $($reused.P2) times" }
else { Step 'i: NOT REACHED in this run: no reused record was made again in either game' }
foreach ($w in $all) { [void](Dev $w 'hit tough 0') }
[void](Dev 'server' 'freeze off')
$r = Dev 'server' 'clear' 120; Check 'i: the server''s room is cleared, so that the session can be stopped' ($r -match '^dev: (done clear|refused: this room is already clear)') $r
