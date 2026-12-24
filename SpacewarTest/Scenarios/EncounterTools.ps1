# Shared by TriggerEncounters.ps1 (step 11) and ContinueAlone.ps1 (step 14): what the games and the server know of a room and its
# Monster House switch, and moving the world on to another room.
$followers = @('P1', 'P2')   # the games that go along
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
    foreach ($w in $followers) {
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

