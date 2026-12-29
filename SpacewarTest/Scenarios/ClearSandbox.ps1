# Case o of the Sandbox part (the body of its Invoke-CaseO): v0.5.2-b step 12 (D5, D9),
# resolve waves, kills, one-death/one-drop integrity, out-of-bounds cleanup, room clears,
# door locks/unlocks, ClearHeal, distant Monster House switches, and unauthorized server room-change refusal.
# Parts, by NOAH_CLEAR_PARTS (all when empty):
#   waves-p1   Multi-wave fight room with ClearHeal equipped on both players; P1 kills wave 1 & wave 2;
#              simultaneous final blow + late hit; server-first waves & clear, 1 death + 1 deadeffect per kill,
#              matching locked->unlocked doors, ClearHeal heals both P1 and P2.
#   oob-p2     Second fight room; one enemy moved out of bounds (server removes as Gone, 0 drops);
#              P2 finishes the remaining enemies & last kill; server-first waves & clear, matching doors.
#   doorguard  In the cleared stage room with open doors, dev faildoor warps server Noah onto door_N;
#              ServerNoah.GuardRoomMove refuses MapJump, all 3 stay in room, then authorized room move works.
#   mh         Distant Monster House switches beyond server camera: P1 activates MH_Switch and P2 activates
#              MH_Switch_S (via MonsterHouseMenu); 0 ms early wave lead on either client, doors lock & unlock,
#              idle server Noah blocked and starts 0 waves, 1 death + 1 deadeffect per kill, 0 living enemies.
. "$PSScriptRoot\Assert-Clear.ps1"
. "$PSScriptRoot\EncounterTools.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'waves-p1', 'oob-p2', 'doorguard', 'mh' })
Step "==== case o: waves, kills, room clears and server door guard ($($parts -join ', ')) ===="
Clear-Drivers
$observed.clear = [ordered]@{}
$inv = [Globalization.CultureInfo]::InvariantCulture
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }

function Lines-Of([string]$who, [string]$pattern) { @(Read-Combat $drivers[$who] $pattern) }
function Settle([int]$ms = 1200) { Start-Sleep -Milliseconds $ms; & $global:NoahGuard }
function Now-Utc { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
function New-Track { foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); [void](Dev $w 'hit on') } }
function Parse-Doors([string]$who) {
    $r = Dev $who 'doors'
    $h = [ordered]@{ raw = $r; cleared = 0; open = 0; closed = 0; total = 0; active = '[]'; switches = '[]'; roomMovesRefused = 0 }
    if ($r -match 'cleared=(\d+)') { $h.cleared = [int]$Matches[1] }
    if ($r -match 'open=(\d+)')    { $h.open    = [int]$Matches[1] }
    if ($r -match 'closed=(\d+)')  { $h.closed  = [int]$Matches[1] }
    if ($r -match 'total=(\d+)')   { $h.total   = [int]$Matches[1] }
    if ($r -match 'active=(\[[^\]]*\])')   { $h.active   = $Matches[1] }
    if ($r -match 'switches=(\[[^\]]*\])') { $h.switches = $Matches[1] }
    if ($r -match 'roomMovesRefused=(\d+)') { $h.roomMovesRefused = [int]$Matches[1] }
    $h
}
function All-Doors {
    $d = [ordered]@{}
    foreach ($w in 'server', 'P1', 'P2') { $d[$w] = Parse-Doors $w }
    $d
}
function Own-Hp([string]$who) {
    $r = Dev $who 'gear'
    if ($r -match 'hp=(\d+)/') { return [int]$Matches[1] }
    return -1
}
function Answer-RoomWindows {
    Start-Sleep 2
    foreach ($w in 'P1', 'P2') {
        $st = Value (Tell $w 'status' '^diag ') 'state'
        if ($st -ne 'Main') { Wait-Play $w }
    }
}
function Enter-StageRoom([string]$map) {
    Mark 'P1', 'P2' 'travel'
    $from = Room 'server'
    $r = Dev 'server' "room $map"; Check "o: server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description "server enters $map" -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "o: $w follows into $room" $came "$room; it is in $(Room $w)" }
    Answer-RoomWindows
    return $room
}
function Clear-Sample([string]$label) {
    $seen = [ordered]@{}
    $res = Resolve-EnemyComparison -Take {
        param($n)
        $id = "$label-$n"; $asked = Now-Utc
        foreach ($w in $all) { [void](Tell $w "combat census $id" "^combat: census $([regex]::Escape($id)) written") }
        $r = Compare-EnemyThree -Records ([ordered]@{ server = @(Record 'server'); P1 = @(Record 'P1'); P2 = @(Record 'P2') }) -Sample $id -Expect 'Clear' -After $seen -NotBefore $asked
        foreach ($k in @($r.Frames.Keys)) { $seen[$k] = $r.Frames[$k] }
        Step "o: census $id -> $($r.Verdict) living $(($r.Living.Keys | ForEach-Object { "$_=$($r.Living[$_])" }) -join ' ')"
        Start-Sleep 1
        return $r
    }
    return $res.Last.Sample
}
function Living-ServerGens {
    $had = @(Traced-Of 'server' '^dev: hit hp gen=').Count
    [void](Dev 'server' 'hit hps')
    @(@(Traced-Of 'server' '^dev: hit hp gen=') | Select-Object -Skip $had | ForEach-Object { [pscustomobject]@{ Gen = (Value $_ 'gen'); Hp = [int](Value $_ 'hp') } })
}
function Put-Floor([string]$gen, [double]$x) {
    foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w ("hit move $gen {0} 0.02" -f $x.ToString('F2', $inv))) }
}
function Beside([string]$who, [string]$gen, [double]$dx) {
    $had = @(Traced-Of $who '^dev: ai enemy').Count
    [void](Dev $who 'ai list')
    $line = @(@(Traced-Of $who '^dev: ai enemy') | Select-Object -Skip $had | Where-Object { $_ -match " gen=$gen " })[-1]
    if (!$line) { return $false }
    $r = Dev $who ("ai near {0} {1}" -f (Value $line 'h'), $dx.ToString('F2', $inv))
    return ($r -match '^dev: done')
}
function Fight-ClearBy([string]$fighter, [string]$room, [int]$maxSec = 90) {
    [void](Dev 'server' 'freeze on')
    $until = (Get-Date).AddSeconds($maxSec)
    while ((Get-Date) -lt $until) {
        $alive = @(Living-ServerGens)
        if (!$alive.Count -and (Parse-Doors 'server').cleared -eq 1) { break }
        $x = -2.0
        foreach ($e in $alive) { Put-Floor $e.Gen $x; $x += 1.2 }
        if ($alive.Count) { [void](Beside $fighter $alive[0].Gen -1.0) }
        [void](Tell $fighter 'clear 10 stay' '^clear: for')
        Start-Sleep 6
        [void](Tell $fighter 'clear 0' '^clear: for')
    }
    [void](Tell $fighter 'clear 0' '^clear: for')
    [void](Dev 'server' 'freeze off')
}
function Judge-ClearPart([string]$tag, [object]$res, [hashtable]$recs, [hashtable]$meta) {
    Keep-Records "o-$tag"
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir "clear-$tag.json"), ($meta | ConvertTo-Json -Depth 8))
    Step "o: $tag counted $($res.Counts | ConvertTo-Json -Compress)"
    foreach ($n in $res.Notes) { Step "o: $tag MEASURE $n" }
    $observed.clear[$tag] = [ordered]@{ passed = $res.Passed; counts = $res.Counts; notes = @($res.Notes); failures = @($res.Failures) }
    Check "o: $tag`: all step 12 acceptance rules hold" $res.Passed "$($res.Failures.Count) failures: $(@($res.Failures | Select-Object -First 4) -join '; ')"
    foreach ($c in Test-ClearControls -Part $tag -Records $recs -Meta $meta) {
        Check "o: $tag`: negative control refused ($($c.Name))" $c.Refused $c.Why
    }
}

# Equip both players with starting Lilliputs on foot; keep alive during tests.
foreach ($w in 'P1', 'P2') {
    $hadEquip = @(Traced-Of $w '^Native local equipment \[ ').Count
    foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) {
        if (@(Traced-Of $w '^Native local equipment \[ ').Count -gt $hadEquip) { break }
        Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w
    }
    Check "o: $w takes starting Lilliputs on foot" (@(Traced-Of $w '^Native local equipment \[ ').Count -gt $hadEquip) "$(@(Traced-Of $w '^Native local equipment')[-1])"
    [void](Dev $w 'hit keep on')
}

# Discover the stage's uncleared fight rooms so each part gets its own unused room.
$hadRooms = @(Traced-Of 'server' '^dev: room key=').Count
[void](Dev 'server' 'rooms')
$stageRooms = @(@(Traced-Of 'server' '^dev: room key=') | Select-Object -Skip $hadRooms)
$fightRooms = @($stageRooms | Where-Object { $_ -match 'content=None monsterhouse=0 cleared=False' } | ForEach-Object { Value $_ 'map' } | Select-Object -Unique)
Step "o: stage fight rooms: $($fightRooms -join ', ')"
$room1 = @('ma_0101_C_02_01', 'ma_0101_C_03_01') + $fightRooms | Where-Object { $fightRooms -ccontains $_ } | Select-Object -First 1
$room2 = @($fightRooms | Where-Object { $_ -cne $room1 -and $_ -cne 'ma_0101_C_03_01' }) + @($fightRooms | Where-Object { $_ -cne $room1 }) | Select-Object -First 1

# ---- Part 1: waves-p1 (multi-wave, simultaneous final blow + late hit, ClearHeal, doors, 1 death & 1 deadeffect) ----
if ($parts -ccontains 'waves-p1') {
    Step '== o: waves-p1 =='
    # Equip ClearHeal (Serenity Bandage) on both P1 and P2 so we also close step 07's open item!
    $hadCh = @(Traced-Of 'P1' '^dev: hit accessory ').Count
    [void](Dev 'P1' 'hit accessories ClearHeal')
    $bandage = @(@(Traced-Of 'P1' '^dev: hit accessory ') | Select-Object -Skip $hadCh | ForEach-Object { Value $_ 'item' })[-1]
    Check 'o: found ClearHeal accessory (Serenity Bandage)' ([bool]$bandage) "$bandage"
    if ($bandage) {
        foreach ($w in 'P1', 'P2') { [void](Dev $w "give accessory $bandage"); Settle 1500; Wait-Play $w }
    }

    New-Track
    $room = Enter-StageRoom $room1
    Settle 2500
    $doorsDuring = All-Doors
    Step "o: waves-p1 doors during fight: server=$($doorsDuring.server.open)/$($doorsDuring.server.total) P1=$($doorsDuring.P1.open)/$($doorsDuring.P1.total) P2=$($doorsDuring.P2.open)/$($doorsDuring.P2.total)"

    # Lower both players' HP once to 60 (using dev dmg hp, NOT party hp which pins HP every frame).
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit keep off'); [void](Dev $w 'dmg hp 60') }
    Settle 600
    $hpBefore = @{ P1 = Own-Hp 'P1'; P2 = Own-Hp 'P2' }
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit keep on') }
    Step "o: waves-p1 ClearHeal HP before clear: P1=$($hpBefore.P1) P2=$($hpBefore.P2)"

    # Phase A: P1 kills wave 1 until wave 2 starts on the server.
    [void](Dev 'server' 'freeze on')
    $until = (Get-Date).AddSeconds(60)
    $wave2Started = $false
    while ((Get-Date) -lt $until) {
        $srvWaves = @(Get-ClearRoomEvents @(Record 'server') $room 'wave' | Where-Object { (Get-Field $_ 'run') -eq '1' } | ForEach-Object { Get-Field $_ 'id' } | Sort-Object -Unique)
        if ($srvWaves.Count -ge 2) { $wave2Started = $true; break }
        $alive = @(Living-ServerGens)
        if (!$alive.Count) { break }
        $x = -2.0; foreach ($e in $alive) { Put-Floor $e.Gen $x; $x += 1.2 }
        [void](Tell 'P1' 'clear 8 stay' '^clear: for')
        Start-Sleep 5
        [void](Tell 'P1' 'clear 0' '^clear: for')
    }
    [void](Tell 'P1' 'clear 0' '^clear: for')
    Settle 2000

    # Phase B: Simultaneous final blow + late hit on one wave-2 enemy, then P1 finishes the last enemy!
    $alive2 = @(Living-ServerGens)
    if ($alive2.Count -ge 1) {
        $targetGen = $alive2[0].Gen
        # Put target on floor, have P1 hit once to capture a real combat hit packet k, weaken to 1 HP, then simultaneous P1+P2 swings + late forged hit.
        Put-Floor $targetGen 0.0
        [void](Beside 'P1' $targetGen -1.1)
        [void](Beside 'P2' $targetGen 1.1)
        Settle 500
        # Capture a real hit packet from P1 first (before killing).
        Send-Driver 'P1' 'seq 1 0 60; 0 0 60; 0 0 80 X; 0 0 200'
        Settle 900
        $forgeHit = @(Lines-Of 'P1' " event=sent .* forged=0 type=hit .* gen=$targetGen " | Where-Object { $_ -match ' attack=[1-9]' -and $_ -notmatch ' hit=0\.0 ' })[-1]
        $forgeK = if ($forgeHit) { Value $forgeHit 'k' } else { $null }
        # If target is still alive, weaken all remaining to 1 HP (or if target died, pick next) and strike simultaneously with P1 and P2!
        $aliveNow = @(Living-ServerGens)
        if ($aliveNow | Where-Object Gen -CEQ $targetGen) {
            [void](Dev 'server' "hit tough 1")
            Settle 400
            [void](Beside 'P1' $targetGen -1.0)
            [void](Beside 'P2' $targetGen 1.0)
            Settle 200
            # Simultaneous swings from both P1 and P2 at the exact same 1-HP enemy!
            Send-Driver 'P1' 'seq 1 0 40; 0 0 80 X; 0 0 180'
            Send-Driver 'P2' 'seq -1 0 40; 0 0 80 X; 0 0 180'
            Settle 1500
        }
        # Also send an explicit late hit against the now-dead enemy to guarantee late-hit rejection is recorded.
        if ($forgeK) {
            $fr = Dev 'P1' "hit forge $forgeK new impact=995"
            Step "o: waves-p1 late hit after kill on $targetGen -> $fr"
            Settle 600
        }
    }

    # Disable hit keep and set HP once to 60 right before P1 finishes the last enemy so ClearHeal (60 -> 70) persists cleanly.
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit keep off'); [void](Dev $w 'dmg hp 60') }
    Settle 300
    $hpBefore = @{ P1 = Own-Hp 'P1'; P2 = Own-Hp 'P2' }
    Fight-ClearBy 'P1' $room 90
    Settle 3500
    $hpAfter = @{ P1 = Own-Hp 'P1'; P2 = Own-Hp 'P2' }
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit keep on') }
    Step "o: waves-p1 ClearHeal HP after clear: P1 $($hpBefore.P1)->$($hpAfter.P1), P2 $($hpBefore.P2)->$($hpAfter.P2)"

    $doorsAfter = All-Doors
    $clearSample = Clear-Sample 'o-waves-p1-clear'
    $recs = @{}; foreach ($w in $all) { $recs[$w] = @(Record $w) }
    $meta = @{
        Room = $room; ClearSample = $clearSample; CheckClearEvent = $true; RequireMultiWave = $true
        DoorsDuring = $doorsDuring; DoorsAfter = $doorsAfter
        LastKillerSlot = 1; RequireSimulAndLate = $true
        CheckClearHeal = $true; ClearHeal = @{ P1 = @{ Before = $hpBefore.P1; After = $hpAfter.P1 }; P2 = @{ Before = $hpBefore.P2; After = $hpAfter.P2 } }
        OobGens = @()
    }
    $res = Test-ClearRoomPart -Records $recs -Meta $meta
    Judge-ClearPart 'waves-p1' $res $recs $meta
    $Result.Add('o:waves-p1')
}

# ---- Part 2: oob-p2 (out-of-bounds enemy removed as Gone with 0 drops; P2 finishes remaining & clears room) ----
if ($parts -ccontains 'oob-p2') {
    Step '== o: oob-p2 =='
    New-Track
    $room = Enter-StageRoom $room2
    Settle 2500
    $doorsDuring = All-Doors
    Step "o: oob-p2 doors during fight: server=$($doorsDuring.server.open)/$($doorsDuring.server.total) P1=$($doorsDuring.P1.open)/$($doorsDuring.P1.total) P2=$($doorsDuring.P2.open)/$($doorsDuring.P2.total)"

    $alive = @(Living-ServerGens)
    $oobGen = if ($alive.Count -ge 2) { $alive[0].Gen } else { $null }
    Check 'o: oob-p2 has at least 2 living enemies so one can fall out of bounds and P2 kills the rest' ([bool]$oobGen) "alive=$($alive.Count)"
    if ($oobGen) {
        [void](Dev 'server' 'freeze off')
        $mr = Dev 'server' "hit move $oobGen 0.00 -35.00"
        Step "o: oob-p2 moved $oobGen out of bounds on server -> $mr"
        Settle 2000
    }

    Fight-ClearBy 'P2' $room 90
    Settle 3500
    $doorsAfter = All-Doors
    $clearSample = Clear-Sample 'o-oob-p2-clear'
    $recs = @{}; foreach ($w in $all) { $recs[$w] = @(Record $w) }
    $meta = @{
        Room = $room; ClearSample = $clearSample; CheckClearEvent = $true; RequireMultiWave = $false
        DoorsDuring = $doorsDuring; DoorsAfter = $doorsAfter
        LastKillerSlot = 2; RequireSimulAndLate = $false; CheckClearHeal = $false
        OobGens = @(if ($oobGen) { $oobGen })
    }
    $res = Test-ClearRoomPart -Records $recs -Meta $meta
    Judge-ClearPart 'oob-p2' $res $recs $meta
    $Result.Add('o:oob-p2')
}

# ---- Part 3: doorguard (unauthorized server room change refused; authorized transition still works) ----
if ($parts -ccontains 'doorguard') {
    Step '== o: doorguard =='
    # Ensure we are in a cleared stage room with at least one open door.
    $dNow = Parse-Doors 'server'
    if ($dNow.open -lt 1) {
        # Move to start room or any cleared room of the stage that has open doors.
        $clearedMap = @($stageRooms | Where-Object { $_ -match 'cleared=True' } | ForEach-Object { Value $_ 'map' })[0]
        if ($clearedMap) { [void](Enter-StageRoom $clearedMap); Settle 2000; $dNow = Parse-Doors 'server' }
    }
    New-Track
    $winStart = Now-Utc
    $refBefore = $dNow.roomMovesRefused
    $roomBefore = @{ server = Room 'server'; P1 = Room 'P1'; P2 = Room 'P2' }
    $srvLogBefore = @(Read-ServerLogLines -Path (Join-Path $serverCopy 'BepInEx\NoahCoop-server.log')).Count

    # Warp server Noah straight onto door_N WITHOUT AuthorizedMove (reproducing step 03 doorway bug).
    $fdr = Dev 'server' 'faildoor'
    Step "o: doorguard dev faildoor -> $fdr"
    Settle 3500

    $dAfter = Parse-Doors 'server'
    $refAfter = $dAfter.roomMovesRefused
    $roomAfter = @{ server = Room 'server'; P1 = Room 'P1'; P2 = Room 'P2' }
    $srvLogNew = @(Read-ServerLogLines -Path (Join-Path $serverCopy 'BepInEx\NoahCoop-server.log') | Select-Object -Skip $srvLogBefore)
    $srvLogMatched = [bool]@($srvLogNew | Where-Object { $_ -match 'Server Noah refused an unauthorized room change' }).Count

    # Now verify an authorized room transition still succeeds cleanly across all 3 processes!
    $otherMap = @($stageRooms | Where-Object { (Value $_ 'map') -cne ($roomBefore.server -split '/')[1] } | ForEach-Object { Value $_ 'map' })[0]
    $authMoved = $false
    if ($otherMap) {
        $movedRoom = Enter-StageRoom $otherMap
        Settle 1500
        $authMoved = ($movedRoom -cne $roomBefore.server -and (Room 'P1') -ceq $movedRoom -and (Room 'P2') -ceq $movedRoom)
    }

    $recs = @{}; foreach ($w in $all) { $recs[$w] = @(Record $w) }
    $meta = @{
        WindowStart = $winStart; RefusedBefore = $refBefore; RefusedAfter = $refAfter
        ServerLogMatched = $srvLogMatched; RoomBefore = $roomBefore; RoomAfter = $roomAfter
        AuthorizedMoved = $authMoved
    }
    $res = Test-ClearDoorGuard -Records $recs -Meta $meta
    Judge-ClearPart 'doorguard' $res $recs $meta
    $Result.Add('o:doorguard')
}

# ---- Part 4: mh (distant Monster House switches for P1 and P2: 0 ms wave lead, doors lock & unlock, idle Noah blocked) ----
if ($parts -ccontains 'mh') {
    Step '== o: mh =='
    $mhCatalog = @(Enc-MhMaps)
    $mnsMap = @($mhCatalog | Where-Object { $_ -match 'ma_0102_A_mns_01' } | ForEach-Object { Field $_ 'id' })[0]
    if (!$mnsMap) { $mnsMap = @($mhCatalog | Where-Object { $_ -match '_mns_' } | ForEach-Object { Field $_ 'id' })[0] }
    $emhMap = @($mhCatalog | Where-Object { $_ -match '_emh_' } | ForEach-Object { Field $_ 'id' })[0]
    Step "o: mh maps selected: MH_Switch=$mnsMap, MH_Switch_S=$emhMap"

    foreach ($mhCase in @(
        @{ Tag = 'mh-p1'; Who = 'P1'; Slot = 1; Kind = 1; Map = $mnsMap; Elem = '' },
        @{ Tag = 'mh-p2'; Who = 'P2'; Slot = 2; Kind = 2; Map = $emhMap; Elem = 'ice' }
    )) {
        if (!$mhCase.Map) { continue }
        Step "-- o: $($mhCase.Tag) ($($mhCase.Who) on $($mhCase.Map)) --"
        New-Track
        Mark 'P1', 'P2' 'travel'
        MapJump-And-Follow $mhCase.Map
        Answer-RoomWindows
        $room = Room 'server'

        $srvBefore = Enc-Scan 'server'
        $idleBefore = [int](Field ([string]$srvBefore.Header) 'idleBlocked')
        Verify-Switch -Who $mhCase.Who -SlotNum $mhCase.Slot -Kind $mhCase.Kind -Distant $true -ElemPick $mhCase.Elem -FullAudit $true
        $srvAfterSw = Enc-Scan 'server'
        $idleAfter = [int](Field ([string]$srvAfterSw.Header) 'idleBlocked')

        Settle 2500
        $doorsDuring = All-Doors
        Step "o: $($mhCase.Tag) doors during MH: server=$($doorsDuring.server.open)/$($doorsDuring.server.total) P1=$($doorsDuring.P1.open)/$($doorsDuring.P1.total) P2=$($doorsDuring.P2.open)/$($doorsDuring.P2.total)"

        # Clear Monster House wave on server (MapJump MH maps outside this stage ignore client damage; server clear kills through native DeadEffect + DeadChara).
        $until = (Get-Date).AddSeconds(60)
        do {
            [void](Dev 'server' 'clear' 60)
            Settle 2500
            $alive = @(Living-ServerGens)
            $srvW = @(Get-ClearRoomEvents @(Record 'server') $room 'wave' | Where-Object { (Get-Field $_ 'id') -eq 'wav_mns' })[-1]
        } while (($alive.Count -gt 0 -or ($srvW -and (Get-Field $srvW 'end') -ne '1')) -and (Get-Date) -lt $until)
        Settle 3000

        $doorsAfter = All-Doors
        $clearSample = Clear-Sample "o-$($mhCase.Tag)-clear"
        $recs = @{}; foreach ($w in $all) { $recs[$w] = @(Record $w) }
        $meta = @{
            Room = $room; ClearSample = $clearSample; CheckClearEvent = $false; RequireMultiWave = $false
            DoorsDuring = $doorsDuring; DoorsAfter = $doorsAfter
            LastKillerSlot = 0; RequireSimulAndLate = $false; CheckClearHeal = $false
            CheckSwitch = $true; IdleBlockedDelta = ($idleAfter - $idleBefore)
            OobGens = @()
        }
        $res = Test-ClearRoomPart -Records $recs -Meta $meta
        Judge-ClearPart $mhCase.Tag $res $recs $meta
    }
    $Result.Add('o:mh')
}

foreach ($w in $all) {
    [void](Dev $w 'hit off')
    [void](Tell $w 'combat track off' '^dev: combat: tracking off')
    Remove-Item -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') -Force -ErrorAction SilentlyContinue
}
