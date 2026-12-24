# The Encounter part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 11 (D7): native encounter activation and Monster House switches (MH_Switch and MH_Switch_S).
# 1. Inspects native Init wave enemies in a wide fight room (out-of-camera vs in-camera AI state).
# 2. Verifies normal Monster House switch (MH_Switch: OnAction -> ct0009/evs_mh01 -> ct0009_1/wav_mns)
#    for P1 near (in-camera) and P2 distant (beyond server camera).
# 3. Verifies Super Monster House switch (MH_Switch_S: OnAction -> ct0011/MonsterHouseMenu -> element -> ct0012/ActivateMHSwitch -> evs_mh01 -> wav_mns)
#    for P1 distant (beyond server camera) and P2 near (in-camera).
# 4. Verifies idle server Noah blocking, invalid/forged rejection, duplicate rejection, stage room-following, and save integrity.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"

function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }

function Enc-Scan([string]$who) {
    if ($who -eq 'server') {
        $n = @(Read-ServerLogLines -Path $serverTrace).Count
        [void](Driver 'encounter scan' 'encounter: scan done')
        $lines = @(Read-ServerLogLines -Path $serverTrace | Select-Object -Skip $n | Where-Object { $_ -match 'encounter: ' } | ForEach-Object { $_ -replace '^\S+ encounter: ', '' })
    } else {
        $trace = Join-Path $drivers[$who] 'trace.log'
        $n = @(Read-ServerLogLines -Path $trace).Count
        [void](Ask $who 'encounter scan' '^encounter: scan done')
        $lines = @(Read-ServerLogLines -Path $trace | Select-Object -Skip $n | Where-Object { $_ -match 'encounter: ' } | ForEach-Object { $_ -replace '^\S+ encounter: ', '' })
    }
    foreach ($l in $lines) { if ($l -ne 'scan done') { Step "[$who] $l" } }
    return [pscustomobject]@{
        Header   = ($lines | Where-Object { $_ -match '^scan role=' } | Select-Object -Last 1)
        Waves    = @($lines | Where-Object { $_ -match '^wave ' })
        Enemies  = @($lines | Where-Object { $_ -match '^enemy ' })
        Switches = @($lines | Where-Object { $_ -match '^mhswitch ' })
    }
}

function Enc-Rooms {
    $n = @(Read-ServerLogLines -Path $serverTrace).Count
    [void](Driver 'encounter rooms' 'encounter: rooms done')
    $lines = @(Read-ServerLogLines -Path $serverTrace | Select-Object -Skip $n | Where-Object { $_ -match 'encounter: room ' } | ForEach-Object { $_ -replace '^\S+ encounter: ', '' })
    foreach ($l in $lines) { Step "[server] $l" }
    return $lines
}

function Enc-MhMaps {
    $n = @(Read-ServerLogLines -Path $serverTrace).Count
    [void](Driver 'encounter mhmaps' 'encounter: mhmaps done')
    $lines = @(Read-ServerLogLines -Path $serverTrace | Select-Object -Skip $n | Where-Object { $_ -match 'encounter: mhmap ' } | ForEach-Object { $_ -replace '^\S+ encounter: ', '' })
    return $lines
}

function Wait-Clients-Follow {
    $srvScan = Enc-Scan 'server'
    $srvMap  = Field ([string]$srvScan.Header) 'map'
    $srvKey  = Field ([string]$srvScan.Header) 'key'
    $there   = Field (Moves 'server') 'place'
    foreach ($w in 'P1', 'P2') {
        $until = (Get-Date).AddSeconds(90)
        $followed = $false
        do {
            $m = Moves $w
            $st = Field $m 'state'
            # Scenes: Y held skips them. The game's first-time messages: A turns the page, B closes it.
            if ($st -eq 'Event') { Send-Driver $w 'seq 0 0 2400 Y; 0 0 200'; Start-Sleep 2 }
            elseif ($st -eq 'Get' -or $st -eq 'Menu') { Send-Driver $w 'seq 0 0 200 A; 0 0 400; 0 0 200 B; 0 0 200' }
            if ((Field $m 'place') -eq $there -and (Field $m 'free') -eq 'True') {
                $cScan = Enc-Scan $w
                if ((Field ([string]$cScan.Header) 'map') -eq $srvMap -and (Field ([string]$cScan.Header) 'key') -eq $srvKey) {
                    $followed = $true; break
                }
            }
            Start-Sleep 1
        } while ((Get-Date) -lt $until)
        if (!$followed) { Send-Driver $w 'status'; Start-Sleep 1; Save-Picture (Window $w) "stuck-$w"; throw "Timed out waiting for $w to follow into $there (key=$srvKey)" }
    }
    Start-Sleep 2
}

function Jump-And-Follow([string]$key) {
    [void](Driver "encounter jump $key" 'encounter: jump ')
    $until = (Get-Date).AddSeconds(40)
    $arrived = $false
    do {
        Start-Sleep 1
        $s = Enc-Scan 'server'
        if ((Field ([string]$s.Header) 'key') -eq $key -and (Field ([string]$s.Header) 'state') -eq 'Main') { $arrived = $true; break }
    } while ((Get-Date) -lt $until)
    if (!$arrived) { throw "Timed out waiting for server to enter room key=$key" }
    Wait-Clients-Follow
}

function MapJump-And-Follow([string]$mapId) {
    [void](Driver "encounter mapjump $mapId" 'encounter: mapjump ')
    $until = (Get-Date).AddSeconds(40)
    $arrived = $false
    do {
        Start-Sleep 1
        $s = Enc-Scan 'server'
        if ((Field ([string]$s.Header) 'map') -eq $mapId -and (Field ([string]$s.Header) 'state') -eq 'Main') { $arrived = $true; break }
    } while ((Get-Date) -lt $until)
    if (!$arrived) { throw "Timed out waiting for server to enter map=$mapId" }
    Wait-Clients-Follow
}

function Advance-Stage {
    $before = Field ([string](Enc-Scan 'server').Header) 'stage'
    [void](Driver 'encounter nextstage' 'encounter: nextstage')
    $until = (Get-Date).AddSeconds(60)
    $changed = $false
    do {
        Start-Sleep 2
        $s = Enc-Scan 'server'
        $now = Field ([string]$s.Header) 'stage'
        if ($now -and $now -ne $before -and (Field ([string]$s.Header) 'state') -eq 'Main') { $changed = $true; break }
    } while ((Get-Date) -lt $until)
    if (!$changed) { throw "Timed out waiting for server to advance past stage $before" }
}

function Verify-Switch {
    param(
        [string]$Who,         # 'P1' or 'P2'
        [int]$SlotNum,        # 1 or 2
        [byte]$Kind,          # 1=MH_Switch, 2=MH_Switch_S
        [bool]$Distant,       # $true = pin server Noah far (inCam=False), $false = near (inCam=True)
        [string]$ElemPick,    # 'fire', 'ice', 'wind' (Kind=2 only)
        [bool]$FullAudit,     # $true = also run idle-Noah + forge checks
        [string]$Trouble = '' # 'refused': the server's game turns the first reports down; 'lost N': the link is cut for N s around the report
    )
    $cat = if ($Kind -eq 2) { 'MH_Switch_S' } else { 'MH_Switch' }
    $distLabel = if ($Distant) { 'distant (beyond server camera)' } else { 'near (in server camera)' }
    $srv0 = Enc-Scan 'server'
    $sw = $srv0.Switches | Where-Object { $_ -match "cat=$cat\b" } | Select-Object -First 1
    if (!$sw) { throw "No $cat switch found in room $(Field ([string]$srv0.Header) 'map')" }
    $swId = Field $sw 'id'

    if ($Distant) {
        [void](Driver "encounter pinfar $swId" 'encounter: pinfar ')
        Start-Sleep 1
        $srv0 = Enc-Scan 'server'
        $sw = $srv0.Switches | Where-Object { $_ -match "id=$swId\b" } | Select-Object -First 1
    }
    $inCam0 = Field $sw 'inCam'
    $dist0  = Field $sw 'dist'
    $mns0   = $srv0.Waves | Where-Object { $_ -match 'id=wav_mns' } | Select-Object -First 1
    $camOk  = if ($Distant) { $inCam0 -eq 'False' } else { $inCam0 -eq 'True' }
    Check "$Who $cat ($distLabel) starts inactive" ($camOk -and $mns0 -match 'run=False' -and $sw -match 'act=False') "switch=$swId dist=$dist0 inCam=$inCam0 wave=$mns0"

    $accField = "accepted$SlotNum"
    $refField = "refused$SlotNum"
    $acc0 = [int](Field ([string]$srv0.Header) $accField)

    if ($FullAudit) {
        # Idle server Noah blocked
        $blk0 = [int](Field ([string]$srv0.Header) 'idleBlocked')
        [void](Driver "encounter idle $swId" 'encounter: idle ')
        $srvIdle = Enc-Scan 'server'
        $mnsIdle = $srvIdle.Waves | Where-Object { $_ -match 'id=wav_mns' } | Select-Object -First 1
        Check "idle server Noah cannot activate $cat" ($mnsIdle -match 'run=False' -and [int](Field ([string]$srvIdle.Header) 'idleBlocked') -gt $blk0) "idleBlocked $blk0->$(Field ([string]$srvIdle.Header) 'idleBlocked'), wav_mns=$mnsIdle"

        # Forged & invalid requests rejected
        [void](Ask $Who "encounter near $swId -9" '^encounter: moved')
        Start-Sleep 1
        [void](Ask $Who "encounter forge $Kind $swId" '^encounter: forged ')
        Start-Sleep 2
        $srvF = Enc-Scan 'server'
        $ref = Field ([string]$srvF.Header) $refField
        $otherSlot = 3 - $SlotNum
        $okF = $ref -match "encounter-for-P${otherSlot}'s-character:" -and $ref -match 'encounter-for-no-player' -and $ref -match 'encounter-from-another-room:' -and $ref -match 'encounter-no-real-position:' -and $ref -match 'encounter-unknown-encounter-trigger:' -and $ref -match 'encounter-outside-trigger-boundary:' -and $ref -match 'encounter-player-position-outside-trigger:'
        if ($Kind -eq 2) { $okF = $okF -and ($ref -match 'encounter-invalid-element:') }
        Check "invalid $cat requests from $Who are rejected" ($okF -and [int](Field ([string]$srvF.Header) $accField) -eq $acc0) "$refField=$ref"
    }

    # Valid native activation
    [void](Ask $Who "encounter near $swId 0" '^encounter: moved')
    Start-Sleep 1
    if ($Trouble -eq 'refused') { [void](Driver 'encounter refuse on' 'encounter: refuse ') }
    if ($Trouble -match 'lost (\d+)' -and $Kind -eq 1) { [void](Link $Who "link cut $($Matches[1])") }
    [void](Ask $Who "encounter interact $swId" '^encounter: interact ')
    if ($Kind -eq 2) {
        Start-Sleep 2
        if ($Trouble -match 'lost (\d+)') { [void](Link $Who "link cut $($Matches[1])") }
        [void](Ask $Who "encounter pick $ElemPick" '^encounter: pick ')
    }
    if ($Trouble -eq 'refused') {
        Start-Sleep 2
        $srvR = Enc-Scan 'server'; $mnsR = $srvR.Waves | Where-Object { $_ -match 'id=wav_mns' } | Select-Object -First 1
        $blkR = [int](Field ([string]$srvR.Header) 'idleBlocked')
        [void](Driver "encounter idle $swId" 'encounter: idle ')
        $idle = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'encounter: idle ' })[-1]
        Check "after a report the server's game turned down, its idle Noah still cannot activate $cat" ((Field ([string]$srvR.Header) $refField) -match 'encounter-native-action-refused:' -and $mnsR -match 'run=False' -and $idle -match 'bActivate=False' -and [int]([regex]::Match($idle, 'blocked=(\d+)').Groups[1].Value) -gt $blkR) ($idle -replace '^\S+ ')
        [void](Driver 'encounter refuse off' 'encounter: refuse ')
    }
    $until = (Get-Date).AddSeconds(25)
    $started = $false
    do {
        Start-Sleep 1
        $srvAfter = Enc-Scan 'server'
        $mnsAfter = $srvAfter.Waves | Where-Object { $_ -match 'id=wav_mns' } | Select-Object -First 1
        if ($mnsAfter -match 'run=True') { $started = $true; break }
    } while ((Get-Date) -lt $until)
    $cliAfter = Enc-Scan $Who
    $cliMns = $cliAfter.Waves | Where-Object { $_ -match 'id=wav_mns' } | Select-Object -First 1
    $srvTotal = (Field $mnsAfter 'enemies') -replace '^\d+/', ''
    $cliTotal = (Field $cliMns 'enemies') -replace '^\d+/', ''
    $accAfter = [int](Field ([string]$srvAfter.Header) $accField)
    $okAct = $started -and $accAfter -eq ($acc0 + 1) -and $srvTotal -eq $cliTotal -and [int]$srvTotal -gt 0
    if ($Kind -eq 2) {
        $srvElem = Field ([string]$srvAfter.Header) 'elem'
        $cliElem = Field ([string]$cliAfter.Header) 'elem'
        $okAct = $okAct -and ($srvElem -eq $cliElem) -and ($srvElem -ne 'none')
        Check "$Who activates $cat ($distLabel, $swId) via MonsterHouseMenu: matches native activation" $okAct "server elem=$srvElem $mnsAfter; $Who elem=$cliElem $cliMns"
    } else {
        Check "$Who activates $cat ($distLabel, $swId): matches native activation" $okAct "server=$mnsAfter; $Who=$cliMns"
    }

    if ($Trouble) {
        $until = (Get-Date).AddSeconds(8)   # the game writes its log every few seconds
        do {
        Start-Sleep 1
        $said = @((Read-Shared $(if ($Who -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -split "`r?`n" | Where-Object { $_ -match '\[encounters\]' })[-1]
        $tries = [int]([regex]::Match([string]$said, 'on, after (\d+) report').Groups[1].Value)
        } while ($tries -eq 0 -and (Get-Date) -lt $until)
        Check "$Who's report is repeated until the server has $cat on (first $Trouble)" ($started -and $tries -gt 1) $said
    }

    # Duplicate rejected
    [void](Ask $Who "encounter dup $Kind $swId" '^encounter: dup ')
    Start-Sleep 1
    $srvDup = Enc-Scan 'server'
    Check "duplicate $cat activation from $Who is rejected" ([int](Field ([string]$srvDup.Header) $accField) -eq ($acc0 + 1) -and (Field ([string]$srvDup.Header) $refField) -match 'encounter-duplicate:') "$refField=$(Field ([string]$srvDup.Header) $refField)"
}

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'
Start-Sleep 5

function Own-Saves { foreach ($d in $saves, $guestSaves) { (Get-FileHash -LiteralPath (Join-Path $d 'SaveData00.sav')).Hash.Substring(0, 12) } }
$townSaves = Own-Saves

# Start the run
$n = @(ServerLog).Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
Wait-Clients-Follow

$mhCatalog = @(Enc-MhMaps)
$mnsMaps = @($mhCatalog | Where-Object { $_ -match '_mns_' } | ForEach-Object { Field $_ 'id' })
$emhMaps = @($mhCatalog | Where-Object { $_ -match '_emh_' } | ForEach-Object { Field $_ 'id' })
Step "Shipped Monster House maps: normal=$($mnsMaps.Count) ($($mnsMaps[0..2] -join ', ')), super=$($emhMaps.Count) ($($emhMaps[0..2] -join ', '))"

# ---- Part 1: Native Init wave enemies in a wide fight room (out-of-camera vs in-camera AI state) ----
$rooms1 = @(Enc-Rooms)
$fight = $rooms1 | Where-Object { $_ -match 'map=ma_0101_C_.*content=None .*clear=False' } | Select-Object -First 1
if (!$fight) { $fight = $rooms1 | Where-Object { $_ -match 'content=None .*clear=False' } | Select-Object -First 1 }
if ($fight) {
    Jump-And-Follow (Field $fight 'key')
    [void](Ask 'P1' 'encounter edge left' '^encounter: moved edge')
    Start-Sleep 3
    $srvFight = Enc-Scan 'server'
    $p1Far    = Enc-Scan 'P1'
    $initWaves = @($srvFight.Waves | Where-Object { $_ -match 'cond=Init' -and $_ -match 'run=True' })
    $farOut = @($p1Far.Enemies | Where-Object { $_ -match 'inCam=False' })
    Check 'regular fight room spawns Init wave natively on entry' ($initWaves.Count -ge 1 -and $srvFight.Enemies.Count -ge 1) "waves=$($initWaves.Count), server enemies=$($srvFight.Enemies.Count), P1 enemies=$($p1Far.Enemies.Count), P1 outOfCam=$($farOut.Count)"
    if ($farOut.Count -gt 0) {
        $ePos = Field $farOut[0] 'at'
        $ex = [double]($ePos.Split(',')[0])
        $ey = [double]($ePos.Split(',')[1])
        [void](Ask 'P1' "encounter move $($ex - 2) $ey" '^encounter: moved')
        Start-Sleep 2
        $p1Near = Enc-Scan 'P1'
        Step "Out-of-camera AI comparison: far=$($farOut[0]); near=$($p1Near.Enemies -join ' | ')"
    }
} else {
    Check 'regular fight room found in stage 1' $false 'no fight room in stage 1'
}

# ---- Part 2: MH_Switch (normal) - P1 near (in-camera) in stg_0101_n ----
$natMns1 = $rooms1 | Where-Object { $_ -match 'mh=True mhs=False' } | Select-Object -First 1
if ($natMns1) {
    Jump-And-Follow (Field $natMns1 'key')
} else {
    MapJump-And-Follow $mnsMaps[0]
}
Verify-Switch -Who 'P1' -SlotNum 1 -Kind 1 -Distant $false -ElemPick '' -FullAudit $true -Trouble 'refused'

# ---- Part 3: Advance to stg_0102_n (verifies stage-transition room-following with matching mapKeys) ----
Advance-Stage
$rooms2 = @(Enc-Rooms)
$followRoom2 = $rooms2 | Where-Object { $_ -match 'mh=True mhs=True' } | Select-Object -First 1
if (!$followRoom2) { $followRoom2 = $rooms2 | Where-Object { $_ -match 'mh=True mhs=False' } | Select-Object -First 1 }
if (!$followRoom2) { $followRoom2 = $rooms2 | Where-Object { $_ -match 'content=None .*clear=False' } | Select-Object -First 1 }
if ($followRoom2) {
    Jump-And-Follow (Field $followRoom2 'key')
    Check 'clients follow across stage transition with matching mapKey' $true "stage=stg_0102_n room=$($followRoom2)"
}

# ---- Part 4: MH_Switch_S (super) - P1 distant (beyond server camera) ----
# In a room of its own: the stage's own Monster House has real doors, and the far side lies past one.
$emh1 = @($emhMaps | Where-Object { $_ -ne (Field ([string]$followRoom2) 'map') })[0]
MapJump-And-Follow $emh1
Verify-Switch -Who 'P1' -SlotNum 1 -Kind 2 -Distant $true -ElemPick 'ice' -FullAudit $true -Trouble 'lost 2'

# ---- Part 5: MH_Switch (normal) - P2 distant (beyond server camera) ----
# Part 4 left the stage's own Monster House room, if part 3 went there, so this is always a room of its own.
$used2 = Field ([string]$followRoom2) 'map'
$mns2 = @($mnsMaps | Select-Object -Skip 1 | Where-Object { $_ -ne $used2 }) + @($mnsMaps[0]) | Select-Object -First 1
MapJump-And-Follow $mns2
Verify-Switch -Who 'P2' -SlotNum 2 -Kind 1 -Distant $true -ElemPick '' -FullAudit $false

# ---- Part 6: MH_Switch_S (super) - P2 near (in-camera) ----
$emh2 = @($emhMaps | Where-Object { $_ -ne $emh1 })[0]
MapJump-And-Follow $emh2
Verify-Switch -Who 'P2' -SlotNum 2 -Kind 2 -Distant $false -ElemPick 'fire' -FullAudit $false

# Ensure MonsterHouseMenu never triggered an unknown-menu pause on the server
$paused = @(ServerLog | Where-Object { $_ -match 'menu the server does not know' })
Check 'MonsterHouseMenu handled without unknown-menu server pause' ($paused.Count -eq 0) "unknown menu pauses=$($paused.Count)"

# Save integrity check before returning to town
$nowSaves = Own-Saves
Check 'the run stays out of both players'' own saves' (($nowSaves -join ',') -eq ($townSaves -join ',')) "unchanged since town: $($nowSaves -join ', ')"

# Return to town and stop cleanly
$n = @(ServerLog).Count
[void](Driver 'endrun giveup' 'endrun: ')
[void](Wait-Log 'Status ready: Ready: waiting in town' 150 'back in town' $n)
Return-Home
Stop-Hosting 'encounter'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
