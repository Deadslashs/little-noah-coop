# Offline checker of v0.5.2-b step 04 (only the server spawns enemies): case g of the Sandbox part (SpawnSandbox.ps1).
#   pwsh -File Assert-Spawn.ps1 -Evidence <folder>   judges the kept part files again, controls included
# Read for one room: the combat records of all three processes (spawn, death, removed, wave and census lines) and each
# game's BepInEx log from the part's start. The rules, fixed before the first live run:
#   1 whole      all three records and logs are there and not empty, the server made enemies in the room
#   2 local      every enemy a player's game made has a "[enemies] made <record> ... because the server has it alive" line
#   3 server's   every record a player's game made (or names in a "made" line) is one the server made
#   4 once       a player's game makes a record at most once (spawn lines and "made" lines), and says none of
#                "removed", "made again" or "left this game"
#   5 missing    every record the server made is made in each player's game. One exception: the game says it ended it
#                without making it "because it was gone on the server without dying", and the server's record removes
#                that enemy without a death (an escaping enemy that had left before the game could make it)
#   6 early      no player's game makes a record before the server did (no allowance: one machine, one clock)
#   7 waves      no wave runs or pops in a player's game before it runs on the server (no allowance). One exception, which
#                is also reported (Get-WaveLeads): the Monster House wave in the game of the player who pressed its switch,
#                where the game's own switch event starts it. Corrected after an outside review: a 100 ms allowance had let
#                that pass without a word
#   8 character  the same record is the same character in all three
#   9 equal      every settled sample taken while enemies live: the step 02 comparison matches (record, character, wave,
#                position, HP, max HP)
#  10 end        the last sample: no living enemy and the room cleared in all three, and every enemy each record saw
#                appear also dies or is removed
#  11 errors     no error or exception line in any of the three logs
#  12 damaged    (parts that fight) a settled sample taken after a player's damage holds a living enemy with less than its
#                maximum HP, and the step 02 comparison matches on it too: rule 9's samples are taken at full HP, where
#                games that shared no HP would still agree
#  13 follow     (parts that name a player) a wave starts after a death in the room, and the last death before it is one
#                the server's log says that player's report killed
#  14 leaves     (a part whose test made one enemy of P1's game leave, Spec.Left) that record, and only in P1, is made
#                exactly once more than it left, and only after it left: within 2 s after departures 1 to 3, after 10 to
#                13 s after the later ones; it says "left this game" exactly four times (three departures and the one
#                warning); the server's enemy neither dies nor is removed meanwhile (that it keeps its HP is the script's own
#                check). Rule 4 allows exactly these creations and lines, nothing else
param([Alias('Evidence')][string]$AssertSpawnEvidence)
if (!(Get-Command Compare-EnemyThree -ErrorAction SilentlyContinue)) { . "$PSScriptRoot\EnemyReplication.ps1" }
$script:SpawnSlack = 0

# The one wave a player's game starts itself: that of the switch its own player pressed, by its own log.
function Test-OwnSwitch([string[]]$Log, [string]$Room, [string]$Wave) {
    $Wave -ceq 'wav_mns' -and [bool]@($Log | Where-Object { $_ -match '\[encounters\] reported MH_Switch\S* \S+ in (\S+)' -and $Room.Split('/')[1] -ceq $Matches[1] }).Count
}
# Not a rule, a measurement: how far each wave's "running" and "popped" flags in a player's game were ahead of the
# server's. Step 04 gives the server the enemies, not these flags; step 12 settles waves.
function Get-WaveLeads([System.Collections.IDictionary]$Records, [string]$Room) {
    foreach ($flag in 'run', 'popped') {
        $first = @{}
        foreach ($who in 'server', 'P1', 'P2') {
            $first[$who] = @{}
            foreach ($l in Get-SpawnLines $Records[$who] $Room 'wave') { $id = Get-Field $l 'id'; if ((Get-Field $l $flag) -eq '1' -and !$first[$who].ContainsKey($id)) { $first[$who][$id] = [long](Get-Field $l 'utc') } }
        }
        foreach ($who in 'P1', 'P2') { foreach ($id in $first[$who].Keys) {
            if ($first.server.ContainsKey($id) -and $first[$who][$id] -lt $first.server[$id]) { [pscustomobject]@{ Who = $who; Wave = $id; Flag = $flag; Ms = $first.server[$id] - $first[$who][$id] } }
        } }
    }
}

function Get-SpawnLines([string[]]$Lines, [string]$Room, [string]$Event) {
    @($Lines | Where-Object { (Get-Field $_ 'event') -ceq $Event -and (Get-Field $_ 'at') -ceq $Room })
}
function Get-SpawnEnemies([string[]]$Lines, [string]$Room) { @(Get-SpawnLines $Lines $Room 'spawn' | Where-Object { (Get-Field $_ 'side') -eq 'enemy' }) }
# A room reached by the game's map jump can arrive already cleared: a clear line before the first enemy there.
function Test-ArrivedCleared([string[]]$Lines, [string]$Room) {
    $first = @(Get-SpawnEnemies $Lines $Room)[0]
    [bool]@(Get-SpawnLines $Lines $Room 'clear' | Where-Object { !$first -or [long](Get-Field $_ 'seq') -lt [long](Get-Field $first 'seq') }).Count
}
# Whether a process has seen its room cleared of the enemies it made: an arrival clear never counts. A Monster House
# arrives cleared and its game may record no other clear, so there ($ByWaves) every wave seen has to have ended.
function Test-RoomCleared([string[]]$Lines, [string]$Room, [bool]$ByWaves) {
    $first = @(Get-SpawnEnemies $Lines $Room)[0]
    if (!$first) { return $false }
    if ($ByWaves) {
        # An unfinished wave of the room left before stays listed in the next room: only this room's own waves count.
        $before = @{}; foreach ($l in $Lines) { if ((Get-Field $l 'event') -ceq 'wave' -and (Get-Field $l 'at') -cne $Room -and [long](Get-Field $l 'seq') -lt [long](Get-Field $first 'seq')) { $before[(Get-Field $l 'id')] = 1 } }
        $waves = @{}; foreach ($l in Get-SpawnLines $Lines $Room 'wave') { $id = Get-Field $l 'id'; if (!$before[$id]) { $waves[$id] = Get-Field $l 'end' } }
        return $waves.Count -gt 0 -and !@($waves.Values | Where-Object { $_ -ne '1' }).Count
    }
    [bool]@(Get-SpawnLines $Lines $Room 'clear' | Where-Object { [long](Get-Field $_ 'seq') -gt [long](Get-Field $first 'seq') }).Count
}
function Get-SpawnMade([string[]]$Log, [string]$Room) {
    foreach ($l in $Log) { if ($l -match '\[enemies\] made (\S+) chara=(\S+) wave=\S+ room=(\S+) .*because the server has it alive' -and $Matches[3] -ceq $Room) { $Matches[1] } }
}
function Get-SpawnDamaged([string[]]$Lines, [string]$Sample) {
    @($Lines | Where-Object { (Get-Field $_ 'event') -eq 'census' -and (Get-Field $_ 'sample') -ceq $Sample -and (Get-Field $_ 'part') -eq 'row' -and (Get-Field $_ 'alive') -eq '1' -and [int](Get-Field $_ 'hp') -lt [int](Get-Field $_ 'max') })
}
# Not a rule, a measurement: for each enemy that died in a part, how long its object stayed after the death in each game
# ("left" lines), how often it acted in that time, and whether that game's death came first (its own doing) or followed
# the server's (ended by the server's word).
function Get-SpawnTimings([System.Collections.IDictionary]$Records, [string]$Room) {
    $server = @{}
    foreach ($l in Get-SpawnEnemies $Records.server $Room) { $h = Get-Field $l 'h'; $d = @(Get-SpawnLines $Records.server $Room 'death' | Where-Object { (Get-Field $_ 'h') -ceq $h })[0]; if ($d) { $server[(Get-Field $l 'gen')] = [long](Get-Field $d 'utc') } }
    foreach ($who in 'P1', 'P2') {
        foreach ($l in Get-SpawnEnemies $Records[$who] $Room) {
            $h = Get-Field $l 'h'; $gen = Get-Field $l 'gen'; $from = [long](Get-Field $l 'seq')
            $after = @($Records[$who] | Where-Object { (Get-Field $_ 'h') -ceq $h -and [long](Get-Field $_ 'seq') -gt $from })
            $death = @($after | Where-Object { (Get-Field $_ 'event') -eq 'death' })[0]
            if (!$death -or !$server.ContainsKey($gen)) { continue }
            $gone = @($after | Where-Object { (Get-Field $_ 'event') -eq 'left' })[0]
            $until = if ($gone) { [long](Get-Field $gone 'seq') } else { [long]::MaxValue }
            $acts = @($after | Where-Object { (Get-Field $_ 'event') -in 'action', 'target' -and [long](Get-Field $_ 'seq') -gt [long](Get-Field $death 'seq') -and [long](Get-Field $_ 'seq') -lt $until }).Count
            [pscustomobject]@{ Who = $who; Gen = $gen; By = $(if ([long](Get-Field $death 'utc') -lt $server[$gen]) { 'own' } else { 'server' })
                Stayed = $(if ($gone) { [long](Get-Field $gone 'utc') - [long](Get-Field $death 'utc') } else { -1 }); Acts = $acts; Late = [long](Get-Field $death 'utc') - $server[$gen] }
        }
    }
}

# What a game made with no word of the server: by rule 2, and by the positive control, which wants all of them.
function Get-LocalSpawns([string[]]$Lines, [string[]]$Log, [string]$Room) {
    $made = @(Get-SpawnMade $Log $Room)
    @(Get-SpawnEnemies $Lines $Room | Where-Object { $made -cnotcontains (Get-Field $_ 'gen') })
}

# Spec: Room, Samples (census ids taken while enemies live), Clear (the last census id), Follow ('P1', 'P2' or '').
function Test-Spawn {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Logs, [System.Collections.IDictionary]$Spec, [int[]]$Off = @())
    $failed = [Collections.Generic.List[object]]::new()
    function Fail([int]$rule, [string]$what) { if ($Off -notcontains $rule) { $failed.Add([pscustomobject]@{ Rule = $rule; What = $what }) } }
    $room = [string]$Spec.Room
    $rec = @{}; $log = @{}
    foreach ($who in 'server', 'P1', 'P2') {
        $rec[$who] = @($(if ($Records.Contains($who)) { $Records[$who] }) | Where-Object { $_ })
        $log[$who] = @($(if ($Logs.Contains($who)) { $Logs[$who] }) | Where-Object { $_ })
        if (!$rec[$who].Count) { Fail 1 "$who`: no record" }
        if (!$log[$who].Count) { Fail 1 "$who`: no log" }
    }
    if (!$room) { Fail 1 'no room named' }
    $server = @{}
    foreach ($l in Get-SpawnEnemies $rec.server $room) { $g = Get-Field $l 'gen'; if (!$server.ContainsKey($g)) { $server[$g] = $l } }
    if (!$server.Count) { Fail 1 "the server made no enemy in $room" }
    $serverWaves = @{}
    foreach ($l in Get-SpawnLines $rec.server $room 'wave') { $id = Get-Field $l 'id'; if ((Get-Field $l 'run') -eq '1' -and !$serverWaves.ContainsKey($id)) { $serverWaves[$id] = [long](Get-Field $l 'utc') } }

    foreach ($who in 'P1', 'P2') {
        $spawns = @(Get-SpawnEnemies $rec[$who] $room); $made = @(Get-SpawnMade $log[$who] $room)
        foreach ($l in Get-LocalSpawns $rec[$who] $log[$who] $room) { Fail 2 "$who made $(Get-Field $l 'gen') with no word of the server" }
        foreach ($g in @(@($spawns | ForEach-Object { Get-Field $_ 'gen' }) + $made | Sort-Object -Unique)) { if (!$server.ContainsKey($g)) { Fail 3 "$who made $g, which the server never made" } }
        # What the test itself caused (rule 14): one record of P1's game, made once more for every time it left.
        $left = if ($who -eq 'P1' -and $Spec.Left) { $Spec.Left } else { $null }
        function Times([string]$gen) { if ($left -and $gen -ceq $left.Gen) { 1 + [int]$left.Times } else { 1 } }
        foreach ($g in @($spawns | ForEach-Object { Get-Field $_ 'gen' } | Group-Object)) { if ($g.Count -gt (Times $g.Name)) { Fail 4 "$who made $($g.Name) $($g.Count) times" } }
        foreach ($g in @($made | Group-Object)) { if ($g.Count -gt (Times $g.Name)) { Fail 4 "$who`'s log makes $($g.Name) $($g.Count) times" } }
        foreach ($l in @($log[$who] | Where-Object { $_ -match "\[enemies\] (removed|made again|\S+ left this game)" })) {
            if ($left -and $l -match "\[enemies\] $([regex]::Escape($left.Gen)) left this game") { continue }
            Fail 4 "$who`: $($l -replace '^.*\[enemies\] ', '')"
        }
        foreach ($g in $server.Keys) {
            $mine = @($spawns | Where-Object { (Get-Field $_ 'gen') -ceq $g })
            if ($mine.Count) {
                if ([long](Get-Field $mine[0] 'utc') -lt [long](Get-Field $server[$g] 'utc') - $script:SpawnSlack) { Fail 6 "$who made $g $([long](Get-Field $server[$g] 'utc') - [long](Get-Field $mine[0] 'utc')) ms before the server" }
                if ((Get-Field $mine[0] 'chara') -cne (Get-Field $server[$g] 'chara')) { Fail 8 "$g is $(Get-Field $mine[0] 'chara') in $who and $(Get-Field $server[$g] 'chara') on the server" }
                continue
            }
            $said = @($log[$who] | Where-Object { $_ -match "\[enemies\] ended $([regex]::Escape($g)) .*room=$([regex]::Escape($room)) without making it here because it was gone on the server without dying" })
            $h = Get-Field $server[$g] 'h'
            $gone = @(Get-SpawnLines $rec.server $room 'removed' | Where-Object { (Get-Field $_ 'h') -ceq $h }).Count -and !@(Get-SpawnLines $rec.server $room 'death' | Where-Object { (Get-Field $_ 'h') -ceq $h }).Count
            if (!($said.Count -and $gone)) { Fail 5 "$who never made the server's $g" }
        }
        foreach ($l in Get-SpawnLines $rec[$who] $room 'wave') {
            if ((Get-Field $l 'run') -ne '1' -and (Get-Field $l 'popped') -ne '1') { continue }
            $id = Get-Field $l 'id'
            if (!$serverWaves.ContainsKey($id)) { Fail 7 "wave $id runs in $who and never on the server" }
            elseif ([long](Get-Field $l 'utc') -lt $serverWaves[$id] - $script:SpawnSlack -and !(Test-OwnSwitch $log[$who] $room $id)) { Fail 7 "wave $id runs in $who $($serverWaves[$id] - [long](Get-Field $l 'utc')) ms before the server's" }
        }
    }

    if (!@($Spec.Samples).Count) { Fail 9 'no sample was taken while enemies lived' }
    foreach ($s in @($Spec.Samples)) {
        $r = Compare-EnemyThree -Records $Records -Sample $s -Expect 'Living'
        if ($r.Verdict -ne 'Match') { Fail 9 "sample $s $($r.Verdict): $(@($r.Rejections + $r.Differences | Select-Object -First 3) -join '; ')" }
    }
    $r = Compare-EnemyThree -Records $Records -Sample ([string]$Spec.Clear) -Expect 'Clear'
    if ($r.Verdict -ne 'Match') { Fail 10 "sample $($Spec.Clear) $($r.Verdict): $(@($r.Rejections + $r.Differences | Select-Object -First 3) -join '; ')" }
    foreach ($who in 'server', 'P1', 'P2') {
        foreach ($l in Get-SpawnEnemies $rec[$who] $room) {
            $h = Get-Field $l 'h'; $from = [long](Get-Field $l 'seq')
            if (!@($rec[$who] | Where-Object { (Get-Field $_ 'event') -in 'death', 'removed' -and (Get-Field $_ 'h') -ceq $h -and [long](Get-Field $_ 'seq') -gt $from }).Count) { Fail 10 "$who`: $(Get-Field $l 'gen') never dies and is never removed" }
        }
    }
    foreach ($who in 'server', 'P1', 'P2') {
        $bad = @($log[$who] | Where-Object { $_ -match '^\[(Error|Fatal)' -or $_.Contains('Exception') })
        if ($bad.Count) { Fail 11 "$who`: $($bad.Count) error or exception lines, first $($bad[0])" }
    }
    if ($Spec.NeedDamaged) {
        if (!$Spec.Damaged) { Fail 12 'no sample was taken with a living enemy below its maximum HP' }
        else {
            $r = Compare-EnemyThree -Records $Records -Sample ([string]$Spec.Damaged) -Expect 'Living'
            if ($r.Verdict -ne 'Match') { Fail 12 "sample $($Spec.Damaged) $($r.Verdict): $(@($r.Rejections + $r.Differences | Select-Object -First 3) -join '; ')" }
            if (!@(Get-SpawnDamaged $rec.server ([string]$Spec.Damaged)).Count) { Fail 12 "sample $($Spec.Damaged) holds no damaged living enemy" }
        }
    }
    if ($Spec.Follow) {
        $deaths = @(Get-SpawnLines $rec.server $room 'death' | ForEach-Object { [pscustomobject]@{ Utc = [long](Get-Field $_ 'utc'); H = Get-Field $_ 'h' } })
        $followUps = @($serverWaves.Keys | Where-Object { $at = $serverWaves[$_]; @($deaths | Where-Object Utc -le $at).Count })
        if (!$followUps.Count) { Fail 13 'no wave started after a death in the room' }
        $by = $false
        foreach ($w in $followUps) {
            $last = @($deaths | Where-Object Utc -le $serverWaves[$w] | Sort-Object Utc)[-1]
            $gen = @($server.Keys | Where-Object { (Get-Field $server[$_] 'h') -ceq $last.H })[0]
            if ($gen -and @($log.server | Where-Object { $_ -match "Enemies: $($Spec.Follow)'s report killed $([regex]::Escape($gen)) " }).Count) { $by = $true }
        }
        if ($followUps.Count -and !$by) { Fail 13 "no follow-up wave started from $($Spec.Follow)'s last kill" }
    }
    if ($Spec.Left) {
        $gen = [string]$Spec.Left.Gen; $times = [int]$Spec.Left.Times
        $mine = @(Get-SpawnEnemies $rec.P1 $room | Where-Object { (Get-Field $_ 'gen') -ceq $gen })
        if ($mine.Count -ne $times + 1) { Fail 14 "P1 made $gen $($mine.Count) times for $times departures" }
        $first = 0; $last = 0
        for ($i = 0; $i -lt [Math]::Min($times, $mine.Count - 1); $i++) {
            $h = Get-Field $mine[$i] 'h'; $from = [long](Get-Field $mine[$i] 'seq')
            $gone = @($rec.P1 | Where-Object { (Get-Field $_ 'h') -ceq $h -and (Get-Field $_ 'event') -in 'death', 'removed' -and [long](Get-Field $_ 'seq') -gt $from })[0]
            if (!$gone -or (Get-Field $gone 'event') -ne 'removed') { Fail 14 "departure $($i + 1) of $gen is not a removal without a death"; continue }
            # By frame: the record writes what is new before what has gone, so a remake in the removal's own frame stands first.
            if ([long](Get-Field $mine[$i + 1] 'frame') -lt [long](Get-Field $gone 'frame')) { Fail 14 "$gen was made again while it was still there (departure $($i + 1))"; continue }
            $wait = [long](Get-Field $mine[$i + 1] 'utc') - [long](Get-Field $gone 'utc')
            $ok = if ($i -lt 3) { $wait -lt 2000 } else { $wait -ge 9900 -and $wait -lt 13000 }
            if (!$ok) { Fail 14 "$gen was made again $wait ms after departure $($i + 1)" }
            if (!$first) { $first = [long](Get-Field $gone 'utc') }
            $last = [long](Get-Field $mine[$i + 1] 'utc')
        }
        $said = @($log.P1 | Where-Object { $_ -match "\[enemies\] $([regex]::Escape($gen)) left this game" }).Count
        if ($said -ne [Math]::Min($times, 4)) { Fail 14 "P1's log says $said times that $gen left" }
        if ($server.ContainsKey($gen)) {
            $h = Get-Field $server[$gen] 'h'
            if (@($rec.server | Where-Object { (Get-Field $_ 'h') -ceq $h -and (Get-Field $_ 'event') -in 'death', 'removed' -and [long](Get-Field $_ 'utc') -ge $first -and [long](Get-Field $_ 'utc') -le $last }).Count) { Fail 14 "the server's $gen died or was removed while P1's copy was leaving" }
        }
    }
    [pscustomobject]@{ Failures = @($failed | ForEach-Object { "rule $($_.Rule): $($_.What)" }); Rules = @($failed | ForEach-Object Rule | Sort-Object -Unique); Server = $server.Count }
}

# One altered copy of a real part for each rule. Each has to be refused by its rule and, with that rule off, to pass
# (the two that take a whole input away only have to be refused).
function Test-SpawnControls {
    param([System.Collections.IDictionary]$Records, [System.Collections.IDictionary]$Logs, [System.Collections.IDictionary]$Spec)
    $room = [string]$Spec.Room
    function Copy-Of($d) { $c = @{}; foreach ($k in 'server', 'P1', 'P2') { $c[$k] = @($d[$k]) }; $c }
    function Set-Field([string]$line, [string]$name, [string]$value) { $line -replace "(?<=(^| )$name=)\S*", $value }
    # The first enemy P1's game made: its spawn line, record ID and "made" line.
    $spawn = @(Get-SpawnEnemies $Records.P1 $room)[0]; $gen = Get-Field $spawn 'gen'
    $made = @($Logs.P1 | Where-Object { $_ -match "\[enemies\] made $([regex]::Escape($gen)) " })[0]
    function Extra-Enemy($lines, [string]$gen) {
        $at = [long](Get-Field $spawn 'utc') + 1000
        $new = Set-Field (Set-Field (Set-Field (Set-Field $spawn 'gen' $gen) 'h' '999.1') 'seq' '900000') 'utc' "$at"
        @($lines) + $new + "utc=$($at + 1) frame=0 seq=900001 role=x event=death at=$room h=999.1"
    }
    $cases = [ordered]@{}
    function Case([string]$name, [int]$rule, [scriptblock]$change, [bool]$alone = $true) {
        $r = Copy-Of $Records; $l = Copy-Of $Logs; & $change $r $l
        $on = Test-Spawn -Records $r -Logs $l -Spec $Spec
        $ok = $on.Rules -contains $rule
        $off = $null
        if ($alone) { $off = Test-Spawn -Records $r -Logs $l -Spec $Spec -Off $rule; $ok = $ok -and !$off.Failures.Count }
        $cases[$name] = [ordered]@{ refused = $ok; why = "$(@($on.Failures | Select-Object -First 2) -join '; ')$(if ($off -and $off.Failures.Count) { " | with rule $rule off still: $($off.Failures[0])" })" }
    }
    Case 'an empty log' 1 { param($r, $l) $l.server = @() } (!$Spec.Follow)
    Case 'a missing process' 1 { param($r, $l) $r.P2 = @() } $false
    Case 'a local creation' 2 { param($r, $l) $l.P1 = @($l.P1 | Where-Object { $_ -notmatch "\[enemies\] made $([regex]::Escape($gen)) " }) }
    Case 'an enemy the server never made' 3 { param($r, $l) $r.P1 = Extra-Enemy $r.P1 'zz_extra'; $l.P1 = @($l.P1) + ($made -replace [regex]::Escape(" $gen "), ' zz_extra ') }
    Case 'a second creation' 4 { param($r, $l) $l.P1 = @($l.P1) + $made }
    if ($Spec.Left) {
        $of = [regex]::Escape([string]$Spec.Left.Gen)
        Case 'one creation more than the departures' 4 { param($r, $l) $l.P1 = @($l.P1) + @($l.P1 | Where-Object { $_ -match "\[enemies\] made $of " })[0] }
        Case 'a remake too soon after the third departure' 14 { param($r, $l)
            $again = @(Get-SpawnEnemies $r.P1 $room | Where-Object { (Get-Field $_ 'gen') -ceq [string]$Spec.Left.Gen })[4]
            $r.P1 = @($r.P1 | ForEach-Object { if ($_ -ceq $again) { Set-Field $_ 'utc' "$([long](Get-Field $_ 'utc') - 8000)" } else { $_ } }) }
        # The second copy and the line that says the first has gone.
        $copies = @(Get-SpawnEnemies $Records.P1 $room | Where-Object { (Get-Field $_ 'gen') -ceq [string]$Spec.Left.Gen })
        $gone = @($Records.P1 | Where-Object { (Get-Field $_ 'h') -ceq (Get-Field $copies[0] 'h') -and (Get-Field $_ 'event') -eq 'removed' })[0]
        Case 'two living copies in one frame' 14 { param($r, $l)
            $r.P1 = @($r.P1 | ForEach-Object { if ($_ -ceq $copies[1]) { Set-Field $_ 'frame' "$([long](Get-Field $gone 'frame') - 1)" } else { $_ } }) }
        $same = Copy-Of $Records
        $same.P1 = @($same.P1 | ForEach-Object { if ($_ -ceq $copies[1]) { Set-Field (Set-Field $_ 'frame' (Get-Field $gone 'frame')) 'seq' "$([long](Get-Field $gone 'seq') - 1)" } else { $_ } })
        $said = @((Test-Spawn -Records $same -Logs $Logs -Spec $Spec).Failures | Where-Object { $_ -match '^rule 14:' })
        $cases['a remake in the removal''s own frame is no overlap'] = [ordered]@{ refused = !$said.Count; why = "$($said -join '; ')" }
    }
    Case 'a missing creation' 5 { param($r, $l) $r.server = Extra-Enemy $r.server 'zz_missing' }
    Case 'a creation before the server''s' 6 { param($r, $l) $r.P1 = @($r.P1 | ForEach-Object { if ($_ -ceq $spawn) { Set-Field $_ 'utc' "$([long](Get-Field $_ 'utc') - 60000)" } else { $_ } }) }
    # 1 ms ahead of the server's, in a game whose player pressed nothing: also what the exception looks like without its press.
    $serverRun = @(Get-SpawnLines $Records.server $room 'wave' | Where-Object { (Get-Field $_ 'run') -eq '1' })[0]
    Case 'a wave started locally' 7 { param($r, $l) $l.P1 = @($l.P1 | Where-Object { $_ -notmatch '\[encounters\] reported' }); $id = Get-Field $serverRun 'id'
        $w = @(Get-SpawnLines $r.P1 $room 'wave' | Where-Object { (Get-Field $_ 'run') -eq '1' -and (Get-Field $_ 'id') -ceq $id })[0]
        $r.P1 = @($r.P1 | ForEach-Object { if ($_ -ceq $w) { Set-Field $_ 'utc' "$([long](Get-Field $serverRun 'utc') - 1)" } else { $_ } }) }
    Case 'a different character' 8 { param($r, $l) $r.P1 = @($r.P1 | ForEach-Object { if ($_ -ceq $spawn) { Set-Field $_ 'chara' 'ChrZzz0_E' } else { $_ } }) }
    Case 'a different HP' 9 { param($r, $l) $s = @($Spec.Samples)[0]; $row = @($r.P1 | Where-Object { (Get-Field $_ 'event') -eq 'census' -and (Get-Field $_ 'sample') -ceq $s -and (Get-Field $_ 'part') -eq 'row' -and (Get-Field $_ 'alive') -eq '1' })[0]
        $r.P1 = @($r.P1 | ForEach-Object { if ($_ -ceq $row) { Set-Field $_ 'hp' "$([int](Get-Field $_ 'hp') + 1)" } else { $_ } }) }
    Case 'an enemy left over' 10 { param($r, $l) $h = Get-Field @(@(Get-SpawnLines $r.P1 $room 'death') + @(Get-SpawnLines $r.P1 $room 'removed') | Sort-Object { [long](Get-Field $_ 'seq') })[-1] 'h'; $r.P1 = @($r.P1 | Where-Object { !((Get-Field $_ 'event') -in 'death', 'removed' -and (Get-Field $_ 'h') -ceq $h) }) }
    Case 'an error in a log' 11 { param($r, $l) $l.P2 = @($l.P2) + '[Error  :  NoahCoop] added' }
    if ($Spec.NeedDamaged) {
        Case 'every enemy at full HP after the damage' 12 { param($r, $l) foreach ($w in 'server', 'P1', 'P2') { $r[$w] = @($r[$w] | ForEach-Object { if ((Get-Field $_ 'event') -eq 'census' -and (Get-Field $_ 'sample') -ceq $Spec.Damaged -and (Get-Field $_ 'part') -eq 'row') { Set-Field $_ 'hp' (Get-Field $_ 'max') } else { $_ } }) } }
    }
    # The test's own judgment of a clear, on a copy of the server's record that arrives cleared and records no other
    # clear: it must be noticed on arrival and must not count, neither by the flag nor while a wave still runs.
    $first = @(Get-SpawnEnemies $Records.server $room)[0]
    $arrived = @("utc=$(Get-Field $first 'utc') frame=0 seq=$([long](Get-Field $first 'seq') - 1) role=server event=clear at=$room by=state origin=before_tracking") +
        @($Records.server | Where-Object { !((Get-Field $_ 'event') -eq 'clear' -and (Get-Field $_ 'at') -ceq $room) })
    $running = @($arrived | ForEach-Object { if ((Get-Field $_ 'event') -eq 'wave') { Set-Field $_ 'end' '0' } else { $_ } })
    $cases['a room that arrives cleared is noticed'] = [ordered]@{ refused = (Test-ArrivedCleared $arrived $room); why = 'Test-ArrivedCleared' }
    $cases['an arrival clear is no clear'] = [ordered]@{ refused = !(Test-RoomCleared $arrived $room $false); why = 'Test-RoomCleared by the flag' }
    $cases['an arrival clear with a wave running is no clear'] = [ordered]@{ refused = !(Test-RoomCleared $running $room $true); why = 'Test-RoomCleared by waves' }
    if ($Spec.Follow) { Case 'a follow-up from no kill of the player''s' 13 { param($r, $l) $l.server = @($l.server | ForEach-Object { $_ -replace "Enemies: $($Spec.Follow)'s report killed", 'Enemies: nobody''s report killed' }) } }
    return $cases
}

# The positive control and the run after leaving co-op: a solo game in the same build makes its enemies itself, and the
# rules above see every one of them as made locally.
function Test-SpawnSolo([string[]]$Lines, [string[]]$Log, [string]$Room) {
    $all = @(Get-SpawnEnemies $Lines $Room); $local = @(Get-LocalSpawns $Lines $Log $Room)
    [pscustomobject]@{ Enemies = $all.Count; Local = $local.Count
        Ok = $all.Count -gt 0 -and $local.Count -eq $all.Count -and !@($Log | Where-Object { $_ -match '\[enemies\]' }).Count }
}

# The kept files of one part: spawn-<part>.json (the spec), combat-spawn-<part>-<who>.log and spawn-<part>-<who>-mod.log.
function Read-SpawnPart([string]$Folder, [string]$Part) {
    $spec = @{}; (Get-Content -LiteralPath (Join-Path $Folder "spawn-$Part.json") -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $spec[$_.Name] = $_.Value }
    $rec = @{}; $log = @{}
    foreach ($who in 'server', 'P1', 'P2') {
        $f = Join-Path $Folder "combat-spawn-$Part-$who.log"; $rec[$who] = @(if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f })
        $f = Join-Path $Folder "spawn-$Part-$who-mod.log"; $log[$who] = @(if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f })
    }
    @{ Spec = $spec; Records = $rec; Logs = $log }
}

if ($AssertSpawnEvidence) {
    $bad = 0; $parts = @(Get-ChildItem -LiteralPath $AssertSpawnEvidence -Filter 'spawn-*.json' | ForEach-Object { $_.BaseName -replace '^spawn-', '' })
    if (!$parts.Count) { 'BAD: no part was kept'; exit 1 }
    foreach ($p in $parts) {
        $k = Read-SpawnPart $AssertSpawnEvidence $p
        if ($k.Spec.Solo) { $r = Test-SpawnSolo $k.Records.P1 $k.Logs.P1 $k.Spec.Room; "$p`: $(if ($r.Ok) { 'pass' } else { 'FAIL' }), $($r.Local) of $($r.Enemies) enemies made locally"; if (!$r.Ok) { $bad = 1 }; continue }
        $r = Test-Spawn -Records $k.Records -Logs $k.Logs -Spec $k.Spec
        "$p`: $(if ($r.Failures.Count) { 'FAIL ' + ($r.Failures -join '; ') } else { "pass, $($r.Server) enemies" })"; if ($r.Failures.Count) { $bad = 1; continue }
        foreach ($w in Get-WaveLeads $k.Records $k.Spec.Room) { "  note: wave $($w.Wave) is '$($w.Flag)' in $($w.Who) $($w.Ms) ms before the server's" }
        $c = Test-SpawnControls -Records $k.Records -Logs $k.Logs -Spec $k.Spec
        foreach ($n in $c.Keys) { "  control $n`: $(if ($c[$n].refused) { 'refused as it should' } else { 'WRONG' }) ($($c[$n].why))"; if (!$c[$n].refused) { $bad = 1 } }
    }
    exit $bad
}
