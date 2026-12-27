# Case g of the Sandbox part (the body of its Invoke-CaseG): v0.5.2-b step 04, only the server spawns enemies.
# One run of P1, P2 and the server. Each part keeps its own records of all three, which Assert-Spawn.ps1 judges; the rules
# are written there. NOAH_SPAWN_PARTS repeats only some parts (waves1, waves2, fliers, switch1, switch2, solo); all of them
# by default. Who kills is said per part: the driver's bot (its own game's real attacks) or a developer clear.
#   waves1, waves2  a room with a first and a follow-up wave; P1's, then P2's, bot fights alone, so the follow-up starts
#                   from that player's own damage report
#   fliers          a room whose first wave holds enemies placed in the air (position fly_*); P2 clears its own game
#   switch1/2       a Monster House switch pressed by P1, then P2, out of the server's camera (step 11's checks), each
#                   in a Monster House whose wave holds enemies placed in the air; the server clears
#   solo            P1 leaves co-op, goes home and starts a run with the same seed: its enemies are there, made by itself
#                   (also the positive control of the checker). Last, since P1 has left.
. "$PSScriptRoot\Assert-Spawn.ps1"
. "$PSScriptRoot\EncounterTools.ps1"
Step '==== case g: only the server spawns enemies ===='
Clear-Drivers
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
$parts = if ($AskedParts) { @($AskedParts -split ',' | Where-Object { $_ }) } else { @('waves1', 'waves2', 'fliers', 'mhprobe', 'switch1', 'switch2', 'solo') }
$observed.spawn = [ordered]@{ parts = $parts -join ',' }
$logFiles = @{ P1 = $gameLogs['mod.log']; P2 = $guestLogs['mod.log']; server = (Join-Path $serverCopy 'BepInEx\LogOutput.log') }
# The run's first room, entered while following the server: each game has to say it makes none of its own there, which
# shows the mod's condition already held when the game set the room up.
$first = Room 'server'
foreach ($w in 'P1', 'P2') {
    $said = @(Read-ServerLogLines -Path $logFiles[$w] | Where-Object { $_ -match "\[enemies\] this game makes none of its own here: room=$([regex]::Escape($first)) " })
    Check "g: $w sets up the run's first room without enemies of its own" ([bool]$said.Count) "$(if ($said.Count) { $said[-1] -replace '^.*?\[enemies\] ' } else { "no line for $first" })"
}

# The shipped waves that hold enemies in the air, for choosing rooms (reads only).
[void](Tell 'server' 'dev flyers' '^dev: (done flyers|refused|error)' 60)
foreach ($l in @(Traced-Of 'server' '^dev: flyer ')) { Step "g: $l" }
# The server's own use of the processor over a part, in cores, and nothing where there is no server process (dry run).
function Server-Cpu { $s = @(Servers)[0]; if ($s) { [pscustomobject]@{ At = [DateTime]::UtcNow; Cpu = (Get-Process -Id $s.ProcessId).TotalProcessorTime.TotalSeconds } } }
function Begin-Part([string]$part) {
    Step "---- g: $part ----"
    $script:from = @{}; foreach ($w in $all) { $script:from[$w] = @(Read-ServerLogLines -Path $logFiles[$w]).Count }
    foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
    $script:cpu = Server-Cpu
}
function Part-Log([string]$who) { @(Read-ServerLogLines -Path $logFiles[$who] | Select-Object -Skip $script:from[$who]) }
# A room can open a window of its own in a player's game a moment after arrival (a tutorial window on a save that has not
# seen it): the game is then not in play and its Noah does nothing. Pictured, then answered as a player would (Wait-Play).
function Answer-Windows {
    Start-Sleep 3
    foreach ($w in 'P1', 'P2') {
        $state = Value (Tell $w 'status' '^diag ') 'state'
        if ($state -eq 'Main') { continue }
        Step "g: $w is in state $state after arriving"
        try { [void](Save-CombatPicture (Window $w) (Join-Path $pictures "window-$w-$((Get-Date).ToString('HHmmss')).png")) } catch { Step "window picture: $($_.Exception.Message)" }
        Wait-Play $w
    }
}
# A room a part has fought in arrives used up, so a second part of the same launch cannot be judged there.
$usedRooms = @{}
function Use-Room([string]$part, [string]$map) {
    if (!$usedRooms[$map]) { $usedRooms[$map] = $part; return $true }
    Check "g: $part, $map is unused in this launch" $false "part $($usedRooms[$map]) already used it: run $part in a launch of its own"
    return $false
}
function Enter-Room([string]$map) {
    $was = Room 'server'
    Mark 'P1', 'P2' 'travel'
    $r = Dev 'server' "room $map"; Check "g: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $was) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    Start-Sleep 1
    if (Test-ArrivedCleared @(Record 'server') $room) {
        Check "g: $map does not arrive already cleared" $false "$room was clear before its first enemy: a room not of this stage"
        throw "$map arrived already cleared on the server"
    }
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "g: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Answer-Windows
    return $room
}
function Gens([string]$who, [string]$room) { @(Get-SpawnEnemies @(Record $who) $room | ForEach-Object { Get-Field $_ 'gen' } | Sort-Object -Unique) }
# Waits until both games have every enemy the server has made. What is still missing after that, the checker says.
function Wait-Same([string]$room, [int]$seconds = 30) {
    try {
        [void](Wait-ServerCondition -Context $ctx -Description 'both games have the server''s enemies' -Seconds $seconds -Condition {
            $there = Gens 'server' $room
            if ($there.Count -and !@(foreach ($w in 'P1', 'P2') { $here = Gens $w $room; $there | Where-Object { $here -cnotcontains $_ } }).Count) { $true } else { Start-Sleep 1; $null } })
    } catch { Step "g: $($_.Exception.Message)" }
}
function Hold([string[]]$who) { foreach ($w in $who) { $r = Dev $w 'freeze on'; if ($r -notmatch '^dev: (done|refused: already)') { Check "g: $w holds its enemies" $false $r } } }
function Release([string[]]$who) { foreach ($w in $who) { $r = Dev $w 'freeze off'; if ($r -notmatch '^dev: (done|refused: not frozen)') { Check "g: $w lets its enemies go" $false $r } } }
# A settled three-way comparison (step 02); the id of its last sample goes to the checker.
function Sample([string]$label, [string]$expect) {
    $seen = [ordered]@{}
    $result = Resolve-EnemyComparison -Take {
        param($n)
        $id = "$label-$n"; $asked = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        foreach ($w in $all) { [void](Tell $w "combat census $id" "^combat: census $([regex]::Escape($id)) written") }
        $r = Compare-EnemyThree -Records ([ordered]@{ server = @(Record 'server'); P1 = @(Record 'P1'); P2 = @(Record 'P2') }) -Sample $id -Expect $expect -After $seen -NotBefore $asked
        foreach ($k in @($r.Frames.Keys)) { $seen[$k] = $r.Frames[$k] }
        Step "g: $id -> $($r.Verdict) living $(($r.Living.Keys | ForEach-Object { "$_=$($r.Living[$_])" }) -join ' ') $(@($r.Rejections + $r.Differences | Select-Object -First 3) -join '; ')"
        Start-Sleep 1
        return $r
    }
    Check "g: $label, the three lists $(if ($expect -eq 'Clear') { 'are clear' } else { 'match' })" ($result.Verdict -eq 'Match') "$($result.Verdict) after $($result.Tries): $(@($result.Last.Rejections + $result.Last.Differences | Select-Object -First 4) -join '; ')"
    return $result.Last.Sample
}
function Cleared([string]$who, [string]$room, [switch]$ByWaves) { Test-RoomCleared @(Record $who) $room $ByWaves }
function Wait-Cleared([string]$room, [int]$seconds = 45, [switch]$ByWaves) {
    try { [void](Wait-ServerCondition -Context $ctx -Description 'the room is clear in all three' -Seconds $seconds -Condition { if (!@($all | Where-Object { !(Cleared $_ $room -ByWaves:$ByWaves) }).Count) { $true } else { Start-Sleep 1; $null } }) }
    catch { Step "g: $($_.Exception.Message)" }
}
# Whether the server's own list, asked now, holds a living enemy below its maximum HP.
function Test-Damaged {
    $id = "peek-$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())"
    [void](Tell 'server' "combat census $id" "^combat: census $id written")
    [bool]@(Get-SpawnDamaged @(Record 'server' " sample=$id ") $id).Count
}
function End-Part([string]$part, [hashtable]$spec) {
    $cpu = Server-Cpu
    if ($cpu -and $script:cpu) { $observed.spawn["$part server"] = [ordered]@{ cores = [Math]::Round(($cpu.Cpu - $script:cpu.Cpu) / ($cpu.At - $script:cpu.At).TotalSeconds, 2) }; Step "g: $part, the server used $($observed.spawn["$part server"].cores) cores" }
    foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
    Keep-Records "spawn-$part"
    foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir "spawn-$part-$w-mod.log") -Value (Part-Log $w) }
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir "spawn-$part.json"), ($spec | ConvertTo-Json))
    $kept = Read-SpawnPart $ctx.EvidenceDir $part
    if ($spec.Solo) {
        $r = Test-SpawnSolo $kept.Records.P1 $kept.Logs.P1 $spec.Room
        Check "g: $part, the game out of co-op makes its enemies itself and the checker sees them as local" $r.Ok "$($r.Local) local of $($r.Enemies) enemies"
    } else {
        $judged = Test-Spawn -Records $kept.Records -Logs $kept.Logs -Spec $kept.Spec
        $observed.spawn[$part] = [ordered]@{ room = $spec.Room; enemies = $judged.Server; failures = $judged.Failures }
        Check "g: $part passes Assert-Spawn" (!$judged.Failures.Count) "$($judged.Server) enemies $(@($judged.Failures | Select-Object -First 5) -join '; ')"
        foreach ($t in @(Get-SpawnTimings $kept.Records $spec.Room)) { Step "g: $part death $($t.Who) $($t.Gen) ended-by=$($t.By) stayed=$($t.Stayed)ms after-server=$($t.Late)ms acts=$($t.Acts)" }
        if (!$judged.Failures.Count) {
            $controls = Test-SpawnControls -Records $kept.Records -Logs $kept.Logs -Spec $kept.Spec
            foreach ($c in $controls.Keys) { Check "g: $part, an altered record is refused: $c" $controls[$c].refused "$($controls[$c].why)" }
        }
    }
    $Result.Add("g:$part")
}

# P1's, then P2's, bot alone: only the fighter's game reports damage. The other game holds its enemies only while lists
# are compared, so that how long a dead enemy stays can be read from both games.
# One enemy of P1's game leaves the way an escaping one does, five times over (developer command): it is made again at
# once three times and after that 10 s after it left. Assert-Spawn (rule 14) judges the times in P1's own record.
function Invoke-Leaving([string]$room) {
    $gen = ''
    foreach ($i in 1..5) {
        $r = Dev 'P1' "$(if ($gen) { "leave $gen" } else { 'leave' })"
        if ($r -notmatch '^dev: done left gen=(\S+)') { Check "g: waves1, P1's enemy leaves, departure $i" $false $r; break }
        $gen = $Matches[1]
        $until = (Get-Date).AddSeconds(25)
        do { Start-Sleep -Milliseconds 300; $made = @(Get-SpawnEnemies @(Record 'P1') $room | Where-Object { (Get-Field $_ 'gen') -ceq $gen }).Count } while ($made -lt $i + 1 -and (Get-Date) -lt $until)
        Check "g: waves1, the enemy is made again in P1 after departure $i" ($made -ge $i + 1) "$gen made $made times"
        Start-Sleep 1
    }
    @{ Gen = $gen; Times = 5 }
}
function Invoke-Waves([string]$part, [string]$fighter, [string]$map) {
    if (!(Use-Room $part $map)) { return }
    Begin-Part $part
    $room = Enter-Room $map
    Hold 'P1', 'P2'
    Wait-Same $room
    $samples = @(Sample "$part-first" 'Living')
    # A follow-up wave: one that starts on the server after the first death there.
    $followed = {
        $lines = @(Record 'server'); $death = @(Get-SpawnLines $lines $room 'death')[0]
        if (!$death) { return $false }
        [bool]@(Get-SpawnLines $lines $room 'wave' | Where-Object { (Get-Field $_ 'run') -eq '1' -and [long](Get-Field $_ 'seq') -gt [long](Get-Field $death 'seq') -and (Get-Field $_ 'end') -eq '0' }).Count
    }
    # The server's enemies lose some HP and live, while both games are still held: the sample that shows the HP is shared.
    # A developer command does it, not a hit, and on the server: what a player's copy loses without a damage call is not
    # told (step 06). The bot's hits, which follow, are the fighter's own damage.
    $damaged = ''
    $r = Dev 'server' 'hit weaken 15'; Check "g: $part, the server takes HP off its enemies" ($r -match '^dev: done hit weaken [1-9]') $r
    $until = (Get-Date).AddSeconds(15); $hit = $false
    do { Start-Sleep -Milliseconds 300; $hit = Test-Damaged } while (!$hit -and (Get-Date) -lt $until)
    if ($hit) { Start-Sleep 1; $damaged = Sample "$part-damaged" 'Living' }
    Release 'P1', 'P2'
    $left = $null
    if ($part -eq 'waves1') {
        $left = Invoke-Leaving $room
        Hold 'P1', 'P2'
        Wait-Same $room
        $left.Sample = Sample "$part-left" 'Living'
        $samples += $left.Sample
        # A departure is no damage: nothing may be reported to the server for it.
        $hp = foreach ($s in $damaged, $left.Sample) {
            $row = @(Get-SpawnLines @(Record 'server') $room 'census' | Where-Object { (Get-Field $_ 'sample') -ceq $s -and (Get-Field $_ 'part') -eq 'row' -and (Get-Field $_ 'gen') -ceq $left.Gen })[0]
            if ($row) { Get-Field $row 'hp' } else { "not listed in $s" }
        }
        Check "g: $part, the server's $($left.Gen) keeps its HP while P1's copy leaves" ($hp[0] -ceq $hp[1]) "$($hp[0]) before, $($hp[1]) after"
        Release 'P1', 'P2'
    }
    [void](Tell $fighter 'clear 90' '^clear: for')
    $until = (Get-Date).AddSeconds(100); $next = $false
    do { Start-Sleep -Milliseconds 300; $next = & $followed } while (!$next -and (Get-Date) -lt $until)
    [void](Tell $fighter 'clear 0' '^clear: for')
    Check "g: $part, a follow-up wave starts after $fighter's bot killed the first" $next 'server record'
    # The bot has stopped. A copy it killed takes under a second to die in its game, and a freeze would hold it half dead
    # (no death line yet); the follow-up wave's enemies also appear a moment apart. Both are over before the games are held.
    Start-Sleep 3
    $lines = @(Record 'server'); $death = @(Get-SpawnLines $lines $room 'death')[0]
    $air = @(Get-SpawnEnemies $lines $room | Where-Object { $death -and [long](Get-Field $_ 'seq') -gt [long](Get-Field $death 'seq') -and (Get-Field $_ 'position') -like 'fly_*' })
    Check "g: $part, the follow-up wave $fighter's kills start holds enemies placed in the air" ([bool]$air.Count) "$(@($air | ForEach-Object { "$(Get-Field $_ 'chara') at $(Get-Field $_ 'position')" }) -join '; ')"
    Hold 'P1', 'P2'
    Wait-Same $room
    if (!(Cleared 'server' $room)) { $samples += Sample "$part-follow" 'Living' }
    Release 'P1', 'P2'
    # The follow-up wave must die by the fighter's own hits on the server. Its enemies (and any still to come) are put on
    # the floor in all three worlds, where the bot reaches them without climbing, and the server holds them there. No
    # developer clear: a wave the fighter cannot kill fails the part.
    $slot = [int]$fighter.Substring(1)
    $wave = @(Get-SpawnEnemies @(Record 'server') $room | Where-Object { $death -and [long](Get-Field $_ 'seq') -gt [long](Get-Field $death 'seq') } | ForEach-Object { Get-Field $_ 'gen' })
    foreach ($w in 'server', $fighter) { $r = Dev $w 'hit on'; Check "g: $part, $w records its hits" ($r -match '^dev: done') $r }
    [void](Dev $fighter 'hit keep on')
    [void](Dev 'server' 'freeze on')
    $until = (Get-Date).AddSeconds(120)
    do {
        $had = @(Traced-Of 'server' '^dev: hit hp gen=').Count
        [void](Dev 'server' 'hit hps')
        $x = -3.0
        foreach ($g in @(@(Traced-Of 'server' '^dev: hit hp gen=') | Select-Object -Skip $had | ForEach-Object { Value $_ 'gen' })) {
            foreach ($w in $all) { [void](Dev $w "hit move $g $($x.ToString('F1', [Globalization.CultureInfo]::InvariantCulture)) 0.02") }
            $x += 1.2
        }
        [void](Tell $fighter 'clear 12 stay' '^clear: for')
        Start-Sleep 8
    } while (!(Cleared 'server' $room) -and (Get-Date) -lt $until)
    [void](Tell $fighter 'clear 0' '^clear: for')
    [void](Dev 'server' 'freeze off')
    $killed = @(@(Record 'server') | Where-Object { $_ -match " event=verdict .* player=$slot refused=- type=hit .* after=0 " } | ForEach-Object { Get-Field $_ 'gen' })
    $not = @($wave | Where-Object { $killed -cnotcontains $_ })
    Check "g: $part, every enemy of the follow-up wave dies by $fighter's own hits on the server" ($wave.Count -gt 0 -and !$not.Count) "wave $($wave -join ' '); not killed by its hits: $($not -join ' ')"
    foreach ($w in 'server', $fighter) { [void](Dev $w 'hit off') }
    Finding "g: $part, $map was fought by $fighter's bot, the follow-up wave on the floor"
    Wait-Cleared $room
    Start-Sleep 3
    $clear = Sample "$part-clear" 'Clear'
    End-Part $part @{ Room = $room; Samples = $samples; Clear = $clear; Follow = $fighter; NeedDamaged = $true; Damaged = $damaged; Left = $left }
}
# Rooms whose follow-up wave holds fliers by the shipped wave tables (dev flyers, run 183513), one for each player.
if ($parts -contains 'waves1') { Invoke-Waves 'waves1' 'P1' 'ma_0101_C_03_01' }
# The same room for P2: it is a room of this stage. In a room reached by the game's map jump the players' hits take no HP
# (ma_0101_C_05_01, run 195332; also run 111705, before this step), so a bot cannot fight there.
if ($parts -contains 'waves2') { Invoke-Waves 'waves2' 'P2' 'ma_0101_C_03_01' }

if ($parts -contains 'fliers') {
    Begin-Part 'fliers'
    $room = Enter-Room 'ma_0101_C_01_01'
    Hold 'P1', 'P2'
    Wait-Same $room
    $samples = @(Sample 'fliers-first' 'Living')
    $air = @(Get-SpawnEnemies @(Record 'server') $room | Where-Object { (Get-Field $_ 'position') -like 'fly_*' })
    Check 'g: fliers, the room holds enemies placed in the air' ([bool]$air.Count) "$(@($air | ForEach-Object { "$(Get-Field $_ 'chara') at $(Get-Field $_ 'position') $(Get-Field $_ 'pos')" }) -join '; ')"
    Release 'P2'
    $r = Dev 'P2' 'clear' 120; Check 'g: fliers, P2 clears its own game' ($r -match '^dev: done clear') $r
    Release 'P1'
    Wait-Cleared $room
    Start-Sleep 3
    $clear = Sample 'fliers-clear' 'Clear'
    End-Part 'fliers' @{ Room = $room; Samples = $samples; Clear = $clear; Follow = 'P2' }
}

# A Monster House, gone to by the game's own map jump (test-only), then the step 11 checks of its switch.
# The server's developer clear sets HP to 0 and calls the death itself, so it needs no hit to count. In a room that
# arrived cleared it reports done as soon as no enemy stands, so it is asked again until every wave has ended.
function Clear-Monster([string]$part, [string]$room) {
    $until = (Get-Date).AddSeconds(90); $said = ''
    do { $said = Dev 'server' 'clear' 120; Start-Sleep 3 } while (!(Cleared 'server' $room -ByWaves) -and (Get-Date) -lt $until)
    $lines = @(Record 'server'); $made = @(Get-SpawnEnemies $lines $room)
    $dead = @(Get-SpawnLines $lines $room 'death' | ForEach-Object { Get-Field $_ 'h' })
    $left = @($made | Where-Object { $dead -cnotcontains (Get-Field $_ 'h') })
    Check "g: $part, the server's developer clear kills the Monster House's wave" ($made.Count -gt 0 -and !$left.Count -and (Cleared 'server' $room -ByWaves)) "$($made.Count - $left.Count) of $($made.Count) enemies died; $said"
}
# Three jump attacks in a row of one enemy of this Monster House start and end in both games.
function Check-Jumps([string]$case, [string]$tag) {
    . "$PSScriptRoot\Assert-EnemyAi.ps1"
    $runs = @{}
    foreach ($w in 'server', 'P1', 'P2') {
        $lines = @(@(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir "combat-$tag-$w.log")) -cmatch ' event=ai-(setup|action|gone|enemy) ')
        $on = -1; for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match ' event=ai-setup .* on$') { $on = $i } }
        $runs[$w] = @(Get-SkillRuns @($lines[([Math]::Max($on, 0))..($lines.Count - 1)]) | Where-Object Skill -CEQ 'en_Blc0_atk01' | Sort-Object At)
    }
    $best = 0; $seen = @()
    foreach ($gen in $runs.server.Gen | Sort-Object -Unique) {
        $row = 0; $said = @()
        foreach ($s in @($runs.server | Where-Object Gen -CEQ $gen)) {
            $copies = @(foreach ($w in 'P1', 'P2') { @($runs[$w] | Where-Object { $_.Gen -ceq $gen -and $_.At -ge $s.At - 20 -and $_.At -le $s.At + 300 })[0] })
            $row = if ($s.Ended -and $copies[0].Ended -and $copies[1].Ended) { $row + 1 } else { 0 }
            $best = [Math]::Max($best, $row)
            $said += "server $($s.Ms) ms, " + (@(0, 1 | ForEach-Object { "P$($_ + 1) $(if (!$copies[$_]) { 'not started' } elseif (!$copies[$_].Ended) { "$($copies[$_].Ms) ms, not ended" } else { "$($copies[$_].Ms) ms" })" }) -join ', ')
        }
        $seen += "$gen`: $($said -join ' | ')"
    }
    foreach ($l in $seen) { Step "$case`: jump $l" }
    Check "$case`: three jump attacks in a row of one enemy start and end in both games" ($best -ge 3) "longest row $best; $($seen.Count) enemies used it"
}

function Invoke-Switch([string]$part, [string]$who, [int]$slot, [string]$map) {
    if (!(Use-Room $part $map)) { return }
    Begin-Part $part
    Mark 'P1', 'P2' 'travel'
    MapJump-And-Follow $map
    Answer-Windows
    $room = Room 'server'
    # Recording starts before the switch makes the enemies: one already in an attack when a recorder starts would be
    # listed as starting it then.
    Start-Follow "g: $part"
    Verify-Switch -Who $who -SlotNum $slot -Kind 1 -Distant $true -ElemPick '' -FullAudit $false
    # The server is held too: an attack it starts while the games stand still cannot be played by their copies.
    Hold 'server', 'P1', 'P2'
    Start-Sleep 2; Wait-Same $room
    $samples = @(Sample "$part-first" 'Living')
    $air = @(Get-SpawnEnemies @(Record 'server') $room | Where-Object { (Get-Field $_ 'position') -like 'fly_*' })
    Check "g: $part, the wave $who's switch starts holds enemies placed in the air" ([bool]$air.Count) "$(@($air | ForEach-Object { "$(Get-Field $_ 'chara') at $(Get-Field $_ 'position') $(Get-Field $_ 'pos')" }) -join '; ')"
    Release 'P1', 'P2', 'server'
    # Half a minute of the fight before the clear, so that an enemy with a long skill starts it several times.
    foreach ($n in 1..10) { Start-Sleep 3; foreach ($w in 'P1', 'P2') { [void](Dev $w 'ai heal') } }
    Judge-Follow "g: $part" "spawn-$part-follow"
    if ($part -eq 'switch1') { Check-Jumps "g: $part" "spawn-$part-follow" }
    Clear-Monster $part $room
    Finding "g: $part, $map was cleared by a developer clear on the server"
    Wait-Cleared $room -ByWaves
    Start-Sleep 3
    $clear = Sample "$part-clear" 'Clear'
    End-Part $part @{ Room = $room; Samples = $samples; Clear = $clear; Follow = '' }
}
# The Monster Houses of the first stage hold no fliers; this shipped one does (run 183019's table). The same for both
# players: passed Encounter runs entered it, none is on record that entered ma_0103_A_mns_01.
# Before the switch parts: does the developer clear kill there at all?
if ($parts -contains 'mhprobe') {
    Begin-Part 'mhprobe'
    Mark 'P1', 'P2' 'travel'
    MapJump-And-Follow 'ma_0102_A_mns_01'
    Answer-Windows
    $room = Room 'server'
    Verify-Switch -Who 'P1' -SlotNum 1 -Kind 1 -Distant $true -ElemPick '' -FullAudit $false
    Start-Sleep 2
    Clear-Monster 'mhprobe' $room
    Keep-Records 'spawn-mhprobe'
    $Result.Add('g:mhprobe')
}
if ($parts -contains 'switch1') { Invoke-Switch 'switch1' 'P1' 1 'ma_0102_A_mns_01' }
if ($parts -contains 'switch2') { Invoke-Switch 'switch2' 'P2' 2 'ma_0102_A_mns_01' }

if ($parts -contains 'solo') {
    Step '---- g: solo ----'
    $seed = Value " $(Address 'server')" 'seed'
    # P1 has to be in its copy of the run when it leaves: the case the mod frees itself from.
    Check 'g: solo, P1 is in the co-op run before it leaves' ((Room 'P1') -ne 'town') (Room 'P1')
    [void](Tell 'P1' 'route hold on' '^route: ')
    Start-Sleep 3
    Release 'P1'
    [void](Tell 'P1' 'endrun giveup' '^endrun: ')
    $script:from = @{}; foreach ($w in $all) { $script:from[$w] = @(Read-ServerLogLines -Path $logFiles[$w]).Count }
    [void](Wait-ServerCondition -Context $ctx -Description 'P1 is back in its own town' -Seconds 120 -Condition {
        if (@(Part-Log 'P1' | Where-Object { $_ -match '\[players\] back in this player''s own town' }).Count) { return $true }
        $state = Value (Tell 'P1' 'status' '^diag ') 'state'
        if ($state -ne 'Main') { Send-Driver 'P1' 'resultclick'; Start-Sleep 1; Send-Driver 'P1' 'seq 0 0 200 A; 0 0 400; 0 0 200 B; 0 0 200' }
        Start-Sleep 2; $null })
    Wait-Play 'P1'
    $script:from['P1'] = @(Read-ServerLogLines -Path $logFiles['P1']).Count
    [void](Tell 'P1' 'combat track on' '^dev: combat: tracking on')
    [void](Tell 'P1' "tryentry $seed" '^tryentry: ')
    [void](Wait-ServerCondition -Context $ctx -Description 'P1''s own run' -Seconds 120 -Condition { if ((Room 'P1') -ne 'town') { $true } else { Start-Sleep 1; $null } })
    Wait-Play 'P1' 90
    $r = Dev 'P1' 'room ma_0101_C_02_01'; Check 'g: solo, P1 goes to the fight room' ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'P1 has enemies of its own' -Seconds 60 -Condition { if ((Room 'P1') -match 'ma_0101_C_02_01' -and @(Get-SpawnEnemies @(Record 'P1') (Room 'P1')).Count) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'P1'
    Hold 'P1'
    Check 'g: solo, the run has the co-op run''s seed' ((Value " $(Address 'P1')" 'seed') -eq $seed) "seed $seed"
    [void](Tell 'P1' 'combat track off' '^dev: combat: tracking off')
    Copy-Item -LiteralPath (Join-Path $drivers.P1 'combat.log') (Join-Path $ctx.EvidenceDir 'combat-spawn-solo-P1.log') -Force
    Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'spawn-solo-P1-mod.log') -Value (Part-Log 'P1')
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'spawn-solo.json'), (@{ Room = $room; Solo = $true } | ConvertTo-Json))
    $kept = Read-SpawnPart $ctx.EvidenceDir 'solo'
    $r = Test-SpawnSolo $kept.Records.P1 $kept.Logs.P1 $room
    Check 'g: solo, the game out of co-op makes its enemies itself and the checker sees them as local' $r.Ok "$($r.Local) local of $($r.Enemies) enemies"
    Release 'P1'
    $Result.Add('g:solo')
}
foreach ($w in $all) { Remove-Item -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') -Force }
