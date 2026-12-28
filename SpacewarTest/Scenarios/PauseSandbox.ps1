# Case m of the Sandbox part (the body of its Invoke-CaseM): v0.5.2-b step 10 (S07, S17, S38, S39).
# Safety pauses under attack: compare a personal menu, shared pause, solo pause, failed save (with load and retries)
# and an unknown window that leaves time running, plus departure and empty-session handoff, without duplicate hits
# or a stranded player.
# Parts, by NOAH_PAUSE_PARTS (all when empty):
#   personal     P1 opens personal menu (Plus) mid-attack: P1 frozen & takes 0 dmg while open, server & P2 keep fighting, clean resume
#   shared       1-player ask leaves world running; 2-player pause freezes all 3, blocks combat & forged hits, preserves 3 s pull across >=5 s pause, countdown cancel & clean resume
#   unknown      unknown TutorialMenu (bDisableTimeStop=true) opens mid-attack: fast detection (<1 s), clocks stop, clients pause, forged hit refused, clean resume
#   failsave     locked SaveData00.sav across fight room jump: auto retries, P2 loads directly into active waits=save hold (0 dmg), failing manual retry stays frozen at dt=0, succeeding retry resumes cleanly
#   solo-depart  P2 leaves during shared pause (neither stranded, ready P1 resumes), solo pause under attack, unknown window -> P1 departs -> menu closes -> empty-session freeze handoff
. "$PSScriptRoot\Assert-Pause.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'personal', 'shared', 'unknown', 'failsave', 'solo-depart' })
Step "==== case m: safety pauses under attack ($($parts -join ', ')) ===="
Clear-Drivers
$observed.pause = [ordered]@{}
$inv = [Globalization.CultureInfo]::InvariantCulture
$slotFile = Join-Path $current 'SaveData00.sav'
$saveLock = $null
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }

function Lines-Of([string]$who, [string]$pattern) { @(Read-Combat $drivers[$who] $pattern) }
function Settle([int]$ms = 1200) { Start-Sleep -Milliseconds $ms; & $global:NoahGuard }
function Now-Utc { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
function Log-Utc([int]$from, [string]$pattern) {
    $hit = @(ServerLog | Select-Object -Skip $from | Where-Object { $_ -match $pattern })[-1]
    if (!$hit) { return (Now-Utc) }
    [DateTimeOffset]::Parse(($hit -split ' ')[0]).ToUnixTimeMilliseconds()
}
function Trace-Utc([string]$who, [string]$pattern) {
    $hit = @(Read-ServerLogLines -Path (Join-Path $drivers[$who] 'trace.log') | Where-Object { $_ -match $pattern })[-1]
    if (!$hit) { return (Now-Utc) }
    [DateTimeOffset]::Parse(($hit -split ' ')[0]).ToUnixTimeMilliseconds()
}
function Enemies-Of([string]$who) {
    $had = @(Traced-Of $who '^dev: ai enemy').Count
    [void](Dev $who 'ai list')
    @(@(Traced-Of $who '^dev: ai enemy') | Select-Object -Skip $had)
}
function Move-Room([string]$mapOrKey) {
    Mark 'P1', 'P2' 'travel'
    $from = Room 'server'
    $r = Dev 'server' "room $mapOrKey"; Check "m: the server moves to $mapOrKey" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "m: $w follows into $room" $came "$room; it is in $(Room $w)" }
    Start-Sleep 4
}
function Put([string]$gen, [double]$x) { foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w ("hit move $gen {0} 0.02" -f $x.ToString('F2', $inv))) } }
function Beside([string]$who, [string]$gen, [double]$dx) {
    $line = @(Enemies-Of $who | Where-Object { $_ -match " gen=$gen " })[-1]
    if (!$line) { Check "m: $who has $gen" $false 'not in its list'; return }
    $r = Dev $who ("ai near {0} {1}" -f (Value $line 'h'), $dx.ToString('F2', $inv))
    Step "m: $who beside $gen`: $r"
}
function Swing([string]$who, [int]$way) { Send-Driver $who "seq $way 0 50; 0 0 60; 0 0 80 X; 0 0 150" }
function New-Records {
    foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); [void](Dev $w 'ai on'); [void](Dev $w 'hit on'); [void](Dev $w 'dmg on') }
}
function Equip-Both {
    foreach ($w in 'P1', 'P2') {
        $hadEquip = @(Traced-Of $w '^Native local equipment \[ ').Count
        foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count -gt $hadEquip) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
        $newEquip = @(Traced-Of $w '^Native local equipment \[ ' | Select-Object -Skip $hadEquip)
        Check "m: $w takes the starting Lilliputs on foot" ($newEquip.Count -gt 0) "$(@($newEquip)[-1])"
        [void](Dev $w 'hit keep on')
    }
}
function Setup-FightRoom([int]$hp = 30000) {
    if ((Room 'server') -notmatch 'ma_0101_C_02_01') { Move-Room 'ma_0101_C_02_01' }
    [void](Dev 'server' 'freeze off')
    $r = Dev 'server' 'thin 1'
    $kept = @([regex]::Match($r, 'kept=(\S*)').Groups[1].Value -split ',' | Where-Object { $_ })
    if ([regex]::Match($r, 'rats=(\d+)').Groups[1].Value -ne '1') {
        $next = [int]([regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value)
        foreach ($w in 'P1', 'P2') { [void](Dev $w "register ChrRat0_E $next") }
        $r = Dev 'server' 'spawn ChrRat0_E 1' 30; Check 'm: the server spawns a rat' ($r -match '^dev: (done|started)') $r
        Settle 6000
        $kept = @('dev_{0:D4}' -f $next)
    }
    $script:gen = $kept[0]
    Check 'm: the room has its one enemy and is not cleared' ([bool]$gen -and $kept.Count -eq 1) "$($kept -join ' ') $r"
    foreach ($w in $all) { [void](Dev $w "hit tough $hp") }
    Settle 1500
    [void](Dev 'server' 'freeze on')
    $script:at = [double]::Parse((Value @(Enemies-Of 'server' | Where-Object { $_ -match " gen=$gen " })[-1] 'x'), $inv)
}
# Ensure $who has at least one recorded type=hit packet for the current room visit; returns its k index.
function Ensure-HitPacket([string]$who, [string]$targetGen, [double]$dx, [int]$way) {
    $hits = @(Lines-Of $who ' event=sent .* type=hit ')
    if ($hits.Count) { return [int](Value $hits[-1] 'k') }
    Beside $who $targetGen $dx; Settle 400
    for ($try = 0; $try -lt 4; $try++) {
        Swing $who $way; Settle 900
        $hits = @(Lines-Of $who ' event=sent .* type=hit ')
        if ($hits.Count) { return [int](Value $hits[-1] 'k') }
    }
    return -1
}
# Wait until an enemy starts a fresh attack on the server (for timed-attack pause tests).
function Wait-AttackStart([int]$beforeCount, [int]$seconds = 20) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        $acts = @(Lines-Of 'server' ' event=ai-action .* skill=[^-]')
        if ($acts.Count -gt $beforeCount) { return $acts[-1] }
        Start-Sleep -Milliseconds 150
    }
    return $null
}
function Close-PersonalMenu([string]$who) {
    for ($i = 0; $i -lt 8 -and (Link $who) -notmatch 'state=Main free=True'; $i++) {
        Send-Driver $who 'seq 0 0 120 B; 0 0 100'; Start-Sleep 1
    }
    Wait-Link $who 'state=Main free=True' "$who personal menu closed" 15
}
function Running-Link([string]$who) {
    for ($i = 0; $i -lt 6; $i++) {
        $l = Link $who
        if ($l -match 'state=Main free=True .*dt=(?!0\.0000)\S+') { return $l }
        Start-Sleep -Milliseconds 150
    }
    return (Link $who)
}
function Land-PostResumeHits([string]$who, [string]$targetGen) {
    $before = @(Lines-Of 'server' ' event=accepted ').Count
    for ($try = 0; $try -lt 4; $try++) {
        if ($try -gt 0 -and @(Lines-Of 'server' ' event=accepted ').Count -gt $before) { break }
        Beside $who $targetGen -0.8
        Swing $who 1; Settle 700
    }
}
function Judge-Part([string]$tag, [string]$mode, [hashtable]$snap) {
    Keep-Records "m-$tag"
    $srv = @(Lines-Of 'server')
    $p1l = @(Lines-Of 'P1')
    $p2l = @(Lines-Of 'P2')
    $r = Test-Pause -Mode $mode -ServerLines $srv -P1Lines $p1l -P2Lines $p2l -Snap $snap
    $c = Test-PauseControls -Mode $mode -ServerLines $srv -P1Lines $p1l -P2Lines $p2l -Snap $snap
    $observed.pause[$tag] = [ordered]@{ passed = $r.Passed; counts = $r.Counts; failed = @($r.Failed | ForEach-Object { "$($_.Kind): $($_.What)" }); controls = $c }
    Check "m:$tag`: checker rules hold" $r.Passed "$(($r.Counts.Keys | ForEach-Object { "$_=$($r.Counts[$_])" }) -join ' ') $(@($r.Failed | ForEach-Object { "$($_.Kind): $($_.What)" }) -join '; ')"
    $badCtrl = @($c.Keys | Where-Object { !$c[$_] })
    Check "m:$tag`: altered-copy controls refused ($($c.Count)/$($c.Count))" (!$badCtrl.Count) "failed controls: $($badCtrl -join '; ')"
    $Result.Add("m:$tag")
}

try {
    Equip-Both
    Setup-FightRoom 30000

    # ---- Part 1: personal (personal menu under timed attack, S38) ----
    if ($parts -contains 'personal') {
        Step '==== m:personal: personal menu under timed attack ===='
        New-Records
        [void](Dev 'P1' 'hit keep off'); [void](Dev 'P1' 'dmg hp 100')
        Put $gen $at; Beside 'P1' $gen -0.8; Beside 'P2' $gen 1.2; Settle 1000
        $actsBefore = @(Lines-Of 'server' ' event=ai-action .* skill=[^-]').Count
        [void](Dev 'server' 'freeze off')
        $atk = Wait-AttackStart $actsBefore 20
        Step "m:personal: timed attack started -> $atk"
        # Wait briefly so P1's local puppet is also actively mid-swing before P1 opens its personal menu.
        $endWait = (Get-Date).AddMilliseconds(800)
        while ((Get-Date) -lt $endWait -and !@(Lines-Of 'P1' ' event=ai-action .* skill=[^-]').Count) { Start-Sleep -Milliseconds 50 }
        # Open P1's personal equipment/status menu (Plus) right during the attack.
        for ($try = 0; $try -lt 3 -and (Link 'P1') -notmatch 'state=Menu'; $try++) {
            Send-Driver 'P1' 'seq 0 0 120 Plus; 0 0 100'; Start-Sleep 1
        }
        Wait-Link 'P1' 'state=Menu .*dt=0\.0000' 'P1 personal menu open' 10
        $openUtc = Now-Utc
        $p1During = Link 'P1'; $p2During = Link 'P2'; $srvDuring = Links
        # While P1's personal menu is open, P2 moves/swings and lands real hits on the rat (meanwhile pre-menu attack finishes on server).
        Beside 'P2' $gen 0.9; Settle 400
        for ($i = 0; $i -lt 3; $i++) { Swing 'P2' -1; Settle 900 }
        $closeUtc = Now-Utc
        Close-PersonalMenu 'P1'
        $p1After = Running-Link 'P1'
        # Wait for at least one fresh post-menu server attack so we verify P1 reproduces current attacks in sync (with no stale pre-menu attack).
        $actsPost = @(Lines-Of 'server' ' event=ai-action .* skill=[^-]').Count
        $postAtk = Wait-AttackStart $actsPost 12
        Step "m:personal: post-menu server attack -> $postAtk"
        Settle 1000
        # Confirm P1 can fight and land real hits after closing personal menu.
        Land-PostResumeHits 'P1' $gen
        [void](Dev 'server' 'freeze on'); [void](Dev 'P1' 'hit keep on')
        Judge-Part 'personal' 'personal' @{
            OpenUtc = $openUtc; CloseUtc = $closeUtc
            P1During = $p1During; P2During = $p2During; ServerDuring = $srvDuring; P1After = $p1After
        }
    }

    # ---- Part 2: shared (shared pause under attack + pull survival across 5 s pause, S38/S39) ----
    if ($parts -contains 'shared') {
        Step '==== m:shared: shared pause under attack + damage pull survival ===='
        New-Records
        Put $gen $at; Beside 'P1' $gen -0.6; Beside 'P2' $gen 1.2; Settle 1000
        $kP1 = Ensure-HitPacket 'P1' $gen -0.6 1
        Check 'm:shared: P1 has a hit packet ready to forge during pause' ($kP1 -ge 0) "k=$kP1"
        [void](Dev 'server' 'freeze off')
        # Wait for P1's pull to expire so rat targets P1 (nearest at 0.6 vs 1.2), then ask single-player pause.
        Settle 3500
        $n = @(ServerLog).Count
        Vote 'P1'; Wait-Links "$runs .*shared=Asked yes=1" 'P1 alone asks to pause' 8
        $askedSrv = Links
        # Place P1 right beside the rat (-0.3) and P2 much farther (+1.2) so P1 is >0.5 units closer,
        # then P2 hits to pull the rat away from closer P1 and pauses immediately!
        Beside 'P1' $gen -0.3; Beside 'P2' $gen 1.2
        for ($try = 0; $try -lt 4; $try++) {
            Swing 'P2' -1; Settle 500
            $recent = @(Lines-Of 'server' ' event=ai-aim ' | Select-Object -Last 3)
            if (@($recent | Where-Object { " $_ " -match ' to=P2 ' }).Count) { break }
            Beside 'P2' $gen 1.1
        }
        # Re-anchor P1 close (-0.3) right before pausing so d1 + 0.5 < d2 is guaranteed across the pause!
        Beside 'P1' $gen -0.3
        $pulledAim = @(Lines-Of 'server' ' event=ai-aim ' | Select-Object -Last 1)[0]
        Step "m:shared: rat pulled to P2 -> $pulledAim"
        # P2 agrees to pause immediately after pulling!
        Vote 'P2'
        Paused 'both agreed to pause' '0' 8
        Held 'P1'; Held 'P2'
        $holdStart = Log-Utc $n 'Shared pause: play stands still'
        $pausedSrv = Links; $pausedP1 = Link 'P1'; $pausedP2 = Link 'P2'
        # Hold > 4.5 s total (longer than 3 s pull) and test forged hit refusal + countdown cancel.
        Settle 1500
        [void](Dev 'P1' "hit forge $kP1 new")
        Settle 1000
        Vote 'P1'; Paused 'P1 ready' '1' 6
        Vote 'P2'; Wait-Links "$still .*shared=Going" 'countdown running' 6
        $goingSrv = $ls
        Vote 'P1'; Paused 'P1 cancelled countdown' '1' 6
        Settle 1200
        Vote 'P1'; Playing 'both ready -> resumed' 12
        $holdEnd = Log-Utc $n 'Shared pause: play goes on [\d.]+ s after'
        Both-Free
        $resumedSrv = Links; $resumedP1 = Running-Link 'P1'; $resumedP2 = Running-Link 'P2'
        # Wait ~4.5 s after resume so we capture both immediate pull preservation (to=P2) and return to nearest (to=P1).
        Settle 4500
        # Confirm P1 can still hit after resume.
        Land-PostResumeHits 'P1' $gen
        [void](Dev 'server' 'freeze on')
        Judge-Part 'shared' 'shared' @{
            HoldStartUtc = $holdStart; HoldEndUtc = $holdEnd; PullPlayer = 2
            AskedServer = $askedSrv; PausedServer = $pausedSrv; GoingServer = $goingSrv
            PausedP1 = $pausedP1; PausedP2 = $pausedP2
            ResumedServer = $resumedSrv; ResumedP1 = $resumedP1; ResumedP2 = $resumedP2
        }
    }

    # ---- Part 3: unknown (unknown window that leaves time running under timed attack, S17) ----
    if ($parts -contains 'unknown') {
        Step '==== m:unknown: unknown blocking window (bDisableTimeStop) under timed attack ===='
        New-Records
        Put $gen $at; Beside 'P1' $gen -0.8; Beside 'P2' $gen 1.2; Settle 1000
        $kP1 = Ensure-HitPacket 'P1' $gen -0.8 1
        Check 'm:unknown: P1 has a hit packet ready to forge during unknown hold' ($kP1 -ge 0) "k=$kP1"
        $actsBefore = @(Lines-Of 'server' ' event=ai-action .* skill=[^-]').Count
        [void](Dev 'server' 'freeze off')
        $atk = Wait-AttackStart $actsBefore 20
        Step "m:unknown: timed attack started -> $atk"
        $n = @(ServerLog).Count
        [void](Driver 'failtutorial open unknown' 'failtutorial: reserved')
        $trigUtc = Trace-Utc 'server' 'failtutorial: reserved'
        [void](Wait-Log 'Unknown menu: the world.s clocks stand still' 15 'unknown menu clocks stopped' $n)
        $holdStart = Log-Utc $n 'Unknown menu: the world.s clocks stand still'
        Wait-Link 'P1' 'waits=menu .*state=Menu .*dt=0\.0000' 'P1 held for unknown menu' 10
        Wait-Link 'P2' 'waits=menu .*state=Menu .*dt=0\.0000' 'P2 held for unknown menu' 10
        $heldSrv = Links; $heldP1 = Link 'P1'; $heldP2 = Link 'P2'
        # Forge a hit during the safety hold and hold the window open to verify zero combat progress.
        Settle 1000
        [void](Dev 'P1' "hit forge $kP1 new")
        Settle 2500
        $autoPressed = (Since $n 'verified prompt').Count
        [void](Driver 'failtutorial close' 'failtutorial: closed')
        [void](Wait-Log 'Unknown menu: the world.s clocks go on' 15 'unknown menu clocks resumed' $n)
        $holdEnd = Log-Utc $n 'Unknown menu: the world.s clocks go on'
        Playing 'world runs after unknown menu closed' 12
        Both-Free
        $resumedSrv = Links; $resumedP1 = Running-Link 'P1'; $resumedP2 = Running-Link 'P2'
        # Confirm combat continues cleanly.
        Land-PostResumeHits 'P1' $gen
        [void](Dev 'server' 'freeze on')
        Judge-Part 'unknown' 'unknown' @{
            TriggerUtc = $trigUtc; HoldStartUtc = $holdStart; HoldEndUtc = $holdEnd
            AutoPressed = $autoPressed
            HeldServer = $heldSrv; HeldP1 = $heldP1; HeldP2 = $heldP2
            ResumedServer = $resumedSrv; ResumedP1 = $resumedP1; ResumedP2 = $resumedP2
        }
    }

    # ---- Part 4: failsave (locked save across fight room jump, P2 load into active hold, failing & succeeding retries, S07) ----
    if ($parts -contains 'failsave') {
        Step '==== m:failsave: failed save with load and retries under attack ===='
        # Find another uncleared fight room in this stage so Checkpoint() writes a fresh room save there.
        $hadRooms = @(Traced-Of 'server' '^dev: room ').Count
        [void](Dev 'server' 'rooms')
        $curRoom = Room 'server'
        $curKey = ($curRoom -split '/')[-1]
        $roomLines = @(@(Traced-Of 'server' '^dev: room ') | Select-Object -Skip $hadRooms)
        $pick = @($roomLines | Where-Object { $_ -match 'map=ma_0101_C_' -and $_ -match 'clear=False' -and (Value $_ 'key') -ne $curKey })[0]
        if (!$pick) { $pick = @($roomLines | Where-Object { $_ -match 'clear=False' -and (Value $_ 'key') -ne $curKey })[0] }
        if (!$pick) { $pick = @($roomLines | Where-Object { (Value $_ 'key') -ne $curKey })[0] }
        $room2Key = Value $pick 'key'; $room2Map = Value $pick 'map'
        Check 'm:failsave: found a second fight room in stage' ([bool]$room2Key) "cur=$curRoom next=$room2Map/$room2Key"

        # Hold P2 in personal menu (Plus) so P2 delays its jump until waits=save is active, proving load-into-hold!
        for ($try = 0; $try -lt 3 -and (Link 'P2') -notmatch 'state=Menu'; $try++) {
            Send-Driver 'P2' 'seq 0 0 120 Plus; 0 0 100'; Start-Sleep 1
        }
        Wait-Link 'P2' 'state=Menu .*dt=0\.0000' 'P2 in personal menu before room jump' 10

        # Lock SaveData00.sav so the server's room checkpoint genuinely fails on disk.
        $saveLock = [IO.File]::Open($slotFile, 'Open', 'Read', 'Read')
        Step 'm:failsave: SaveData00.sav locked (read-only share)'

        $n = @(ServerLog).Count
        New-Records
        [void](Dev 'server' 'freeze off')
        Mark 'P1', 'P2' 'travel'
        $from = Room 'server'
        $r = Dev 'server' "room $room2Key"; Check 'm:failsave: server jumped to room 2' ($r -match '^dev: (done|started)') $r
        [void](Wait-ServerCondition -Context $ctx -Description 'server arrived in room 2' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
        $room2 = Room 'server'
        $cameP1 = Follows 'P1' $room2 60
        Check 'm:failsave: P1 followed into room 2 during auto-retries' $cameP1 "room2=$room2 P1=$(Room 'P1')"
        # Let P1 land a real hit in room 2 during the 3 automatic retries so we have a room-2 hit packet to forge during hold!
        $e2 = @(Enemies-Of 'server' | Where-Object { $_ -match 'chara=ChrRat0_E' })[0]
        if (!$e2) { $e2 = @(Enemies-Of 'server')[0] }
        $kP1 = -1
        if ($e2) {
            $gen2 = Value $e2 'gen'
            foreach ($w in 'server', 'P1') { [void](Dev $w 'hit tough 30000'); [void](Dev $w "hit move $gen2 0.00 0.02") }
            [void](Dev 'server' 'freeze on')
            $kP1 = Ensure-HitPacket 'P1' $gen2 -0.8 1
            [void](Dev 'server' 'freeze off')
        }
        Check 'm:failsave: P1 landed a hit in room 2 during auto-retries' ($kP1 -ge 0) "k=$kP1"
        # Wait for attempt 4 failure and safety hold!
        [void](Wait-Log 'Room checkpoint failed in stg_\S+ 4 times' 90 'room 2 save failed 4 times' $n)
        [void](Wait-Log 'Failed save: the world.s clocks stand still' 15 'server clocks stopped for failed save' $n)
        Wait-Links 'state=Menu dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))' 'server paused for failed save' 15
        Wait-Link 'P1' 'waits=save .*state=Menu .*dt=0\.0000' 'P1 paused for failed save' 15
        $holdStart = Log-Utc $n 'Failed save: the world.s clocks stand still'
        $heldSrv = Links; $heldP1 = Link 'P1'

        # Now P2 closes its personal menu -> P2 LOADS directly into room 2 while waits=save is ALREADY active!
        [void](Dev 'P2' 'hit keep off'); [void](Dev 'P2' 'dmg hp 90')
        Send-Driver 'P2' 'seq 0 0 120 B; 0 0 100'
        [void](Wait-ServerCondition -Context $ctx -Description 'P2 loaded into room 2 and paused immediately for waits=save' -Seconds 90 -Condition {
            if ((Room 'P2') -eq $room2 -and (Link 'P2') -match 'waits=save .*state=Menu .*dt=0\.0000') { return $true }
            $l2 = Link 'P2'
            if ($l2 -notmatch 'SystemMenu' -and $l2 -match 'state=(Menu|Get)') { Send-Driver 'P2' 'seq 0 0 120 B; 0 0 100' }
            Start-Sleep -Milliseconds 500; return $null
        })
        $loadedP2 = Link 'P2'
        Step "m:failsave: P2 loaded into active hold -> $loadedP2"

        # Forge a hit during the failed-save hold.
        if ($kP1 -ge 0) { [void](Dev 'P1' "hit forge $kP1 new") }
        Settle 1200

        # Failing manual Retry (SaveData00.sav STILL locked): verify server AND clients stay dt=0.0000 throughout!
        $nRetry = @(ServerLog).Count
        Press (Wait-Id $main 'RetryServer') 'Retry (still locked)'
        [void](Wait-Log 'P1 asked to retry the room checkpoint' 15 'P1 retry received' $nRetry)
        $retrySrv = [Collections.Generic.List[string]]::new()
        $retryCli = [Collections.Generic.List[string]]::new()
        [void](Wait-ServerCondition -Context $ctx -Description 'failing retry finishes 4 attempts while staying frozen' -Seconds 60 -Condition {
            $retrySrv.Add((Links))
            $retryCli.Add((Link 'P1'))
            $retryCli.Add((Link 'P2'))
            if ((Since $nRetry 'Room checkpoint failed in stg_\S+ 4 times').Count) { return $true }
            Start-Sleep -Milliseconds 700; return $null
        })
        Wait-Links 'state=Menu dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))' 'server back in SystemMenu after failed retry' 15

        # Unlock SaveData00.sav and run succeeding manual Retry!
        $saveLock.Dispose(); $saveLock = $null
        Step 'm:failsave: SaveData00.sav unlocked'
        $nOk = @(ServerLog).Count
        Press (Wait-Id $main 'RetryServer') 'Retry (unlocked)'
        [void](Wait-Log 'Room checkpoint: stg_\S+ saved to slot 1: True' 45 'room checkpoint verified' $nOk)
        [void](Wait-Log 'Failed save: the world.s clocks go on' 15 'server clocks resumed after save' $nOk)
        $holdEnd = Log-Utc $nOk 'Failed save: the world.s clocks go on'
        Playing 'world runs after checkpoint saved' 15
        Both-Free
        $resumedSrv = Links; $resumedP1 = Running-Link 'P1'; $resumedP2 = Running-Link 'P2'
        [void](Dev 'P2' 'hit keep on')
        # Land accepted hits after resume on the ground rat.
        $e2Now = @(Enemies-Of 'server' | Where-Object { $_ -match 'chara=ChrRat0_E' })[0]
        if (!$e2Now) { $e2Now = @(Enemies-Of 'server')[0] }
        if ($e2Now) {
            $g2 = Value $e2Now 'gen'
            foreach ($w in 'server', 'P1') { [void](Dev $w "hit move $g2 0.00 0.02") }
            Land-PostResumeHits 'P1' $g2
        }
        [void](Dev 'server' 'freeze on')
        Judge-Part 'failsave' 'failsave' @{
            HoldStartUtc = $holdStart; HoldEndUtc = $holdEnd
            HeldServer = $heldSrv; HeldP1 = $heldP1; LoadedP2 = $loadedP2
            RetryServerSamples = @($retrySrv); RetryClientSamples = @($retryCli)
            CheckpointSaved = ((Since $nOk 'Room checkpoint: stg_\S+ saved to slot 1: True').Count -ge 1)
            ResumedServer = $resumedSrv; ResumedP1 = $resumedP1; ResumedP2 = $resumedP2
        }
    }

    # ---- Part 5: solo-depart (departure during pause, solo pause under attack, empty-session handoff from hold) ----
    if ($parts -contains 'solo-depart') {
        Step '==== m:solo-depart: departure during pause, solo pause, and empty-session handoff ===='
        # Ensure we have a live tough ground enemy centered well away from doorways.
        $eList = @(Enemies-Of 'server' | Where-Object { $_ -match 'chara=ChrRat0_E' })
        if (!$eList.Count) { $eList = @(Enemies-Of 'server') }
        if (!$eList.Count) { Setup-FightRoom 30000; $eList = @(Enemies-Of 'server') }
        $gCur = Value $eList[0] 'gen'
        foreach ($w in $all) { [void](Dev $w 'hit tough 30000') }
        Put $gCur 0.0
        New-Records
        $kP1 = Ensure-HitPacket 'P1' $gCur -0.8 1
        Check 'm:solo-depart: P1 has a hit packet ready to forge during solo pause' ($kP1 -ge 0) "k=$kP1"
        [void](Dev 'server' 'freeze off')
        Settle 500

        # 5a. Departure during shared pause: both pause, P1 votes ready, P2 leaves -> P2 unstranded & P1 resumes cleanly!
        Vote 'P1'; Vote 'P2'; Paused 'both paused before P2 leaves' '0' 8
        Held 'P1'; Held 'P2'
        Vote 'P1'; Paused 'P1 ready before P2 leaves' '1' 6
        [void](Link 'P2' 'link key f5')
        Wait-Link 'P2' 'holding=False paused=False .*state=Main' 'departing P2 unstranded from SystemMenu' 15
        $departedP2 = Link 'P2'
        Playing 'P1 alone ready -> resumes automatically after P2 departs' 12
        Free 'P1'
        $afterDepartSrv = Links; $afterDepartP1 = Running-Link 'P1'

        # 5b. Solo pause under attack: P1 alone pauses directly (no Asked), blocks combat & forged hit, resumes cleanly!
        foreach ($w in 'server', 'P1') { [void](Dev $w "hit move $gCur 0.00 0.02") }
        Beside 'P1' $gCur -0.8
        $nSolo = @(ServerLog).Count
        $actsBefore = @(Lines-Of 'server' ' event=ai-action .* skill=[^-]').Count
        $atk = Wait-AttackStart $actsBefore 15
        Step "m:solo-depart: solo timed attack -> $atk"
        Vote 'P1'
        Paused 'P1 alone paused immediately' '0' 8
        Held 'P1'
        $soloStart = Log-Utc $nSolo 'Shared pause: play stands still'
        $soloPausedSrv = Links; $soloPausedP1 = Link 'P1'
        $soloAsked = (Since $nSolo 'asked for by').Count
        Settle 1000
        [void](Dev 'P1' "hit forge $kP1 new")
        Settle 1500
        Vote 'P1'
        Playing 'P1 solo resumed after 3 s countdown' 12
        $soloEnd = Log-Utc $nSolo 'Shared pause: play goes on [\d.]+ s after'
        Free 'P1'
        $soloResumedSrv = Links; $soloResumedP1 = Running-Link 'P1'
        # Land accepted hits solo after resume.
        foreach ($w in 'server', 'P1') { [void](Dev $w "hit move $gCur 0.00 0.02") }
        Land-PostResumeHits 'P1' $gCur

        # 5c. Empty-session handoff from safety hold under attack: unknown menu -> P1 departs -> menu closes -> empty frozen!
        $nHand = @(ServerLog).Count
        [void](Driver 'failtutorial open unknown' 'failtutorial: reserved')
        [void](Wait-Log 'Unknown menu: the world.s clocks stand still' 15 'unknown menu hold before empty handoff' $nHand)
        $handoffStart = Log-Utc $nHand 'Unknown menu: the world.s clocks stand still'
        Wait-Link 'P1' 'waits=menu .*state=Menu .*dt=0\.0000' 'P1 held before departing' 10
        [void](Link 'P1' 'link key f5')
        Wait-Links 'connected=0 empty=True' 'session empty while unknown menu open' 15
        Settle 1500
        [void](Driver 'failtutorial close' 'failtutorial: closed')
        [void](Wait-Log 'Unknown menu: the world.s clocks go on' 15 'unknown menu closed in empty session' $nHand)
        Wait-Links 'connected=0 empty=True frozen=True state=Menu dt=0\.0000 .*ready=True' 'empty-session freeze took over seamlessly' 20
        Settle 1500
        $handoffEnd = Now-Utc
        $emptyFrozenSrv = Links
        Judge-Part 'solo-depart' 'solo-depart' @{
            SoloStartUtc = $soloStart; SoloEndUtc = $soloEnd
            HandoffStartUtc = $handoffStart; HandoffEndUtc = $handoffEnd
            DepartedP2 = $departedP2; AfterDepartServer = $afterDepartSrv; AfterDepartP1 = $afterDepartP1
            SoloPausedServer = $soloPausedSrv; SoloPausedP1 = $soloPausedP1; SoloAskedLines = $soloAsked
            SoloResumedServer = $soloResumedSrv; SoloResumedP1 = $soloResumedP1
            EmptyFrozenServer = $emptyFrozenSrv
        }
    }

    # Unfreeze and leave the room cleared so Stop Hosting (Save & Quit) succeeds cleanly (S26).
    if ((Links) -match 'empty=True') {
        [void](Driver 'players 1' 'players: ')
        Playing 'server unpaused for cleanup' 15
    }
    [void](Dev 'server' 'freeze off')
    $r = Dev 'server' 'clear' 120
    Check 'm: the room is left cleared, so that the session can be stopped' ($r -match '^dev: (done clear|refused: this room is already clear)') $r
    Mod-Errors 'm'
} finally {
    if ($saveLock) { try { $saveLock.Dispose() } catch { }; $saveLock = $null }
}
