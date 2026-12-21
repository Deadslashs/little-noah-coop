# Step 14 (S03, S48): one continuous stage on the headless server, played with controlled inputs.
# An isolated copy of the early save starts its run natively (developer unattended entry, S10). The driver plays the
# server's own Noah through the game's controller 0: it fights with the game's own attacks and goes through the door
# on the shortest path to each stage's goal room. Only the route choice at a stage's end is a test command
# (nextstage 0, the first option a route gate offers), sent once the Noah stands in the cleared goal room. The test
# requires every room checkpoint of stg_0101_n and stg_0102_n in order, the King in stg_0103_nb_01 killed by damage
# (its HP falling through several values to 0; no boss hit command and no death handler), the native order after it
# (scene sev0060, phase 10050 -> 10060, Clear_Kng0 0 -> 1, room cleared), then a checkpoint in stg_0104_n.
param(
    [ValidateRange(300, 7200)][int]$PlaySeconds = 2400,
    [string]$BuildDirectory
)
. "$PSScriptRoot\ServerCommon.ps1"
$ErrorActionPreference = 'Stop'

$ctx = New-ServerTestContext -Step '14' -Scenario 'StageRun-early' `
    -EvidenceCategory 'v0.5.0-b-stage' `
    -Decisions @('S03', 'S10', 'S48') `
    -WorkPrefix 'stage' `
    -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_STORY_AUDIT = '1'; NOAH_STAGE_AUDIT = '1'; NOAH_QA_INPUT = '1' }

$outcome = 'FAIL'
$observed = [ordered]@{}
$failures = New-Object System.Collections.ArrayList
$run1 = $null
$Stages = @('stg_0101_n', 'stg_0102_n', 'stg_0103_nb_01')
$BossRoom = 'stg_0103_nb_01/ma_01_bos_m_01'
$Boss = 'Pfb_ChrKng0_E(Clone)'

function Trace { @(Read-ServerLogLines -Path $ctx.Paths.Trace) }
function ServerLines { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Entry([string]$line) { $line -creplace '^\d{4}-\d\d-\d\dT\S+\s+', '' }

try {
    Write-ServerStep -Context $ctx -Message 'Stage audit requested (early save, controlled inputs).'
    $profile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $profile -Force

    $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $profile -ExtraArguments '-noah-stage-audit'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'isolated stage audit and save redirection' -Seconds 60 -Condition {
        $srv = ServerLines; $tr = Trace
        if ($srv -match 'Save path verified=False') { throw 'Profile isolation failed' }
        if (($srv -match 'Save path verified=True') -and ($tr -match 'AUDIT isolated stage controls enabled')) { return $true }
        return $null
    })
    $first = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the run start in stg_0101_n' -Seconds 240 -Condition {
        ServerLines | Where-Object { $_ -match 'Room checkpoint: stg_0101_n/\S+ saved to slot \d+: True;' } | Select-Object -First 1
    }
    Write-ServerStep -Context $ctx -Message "run started: $([regex]::Match($first, 'checkpoint: (\S+) saved').Groups[1].Value)"
    Start-Sleep -Seconds 3
    Send-ServerDriverCommand -Context $ctx -Command "stage $PlaySeconds"

    # Each stage: wait until the Noah holds in the cleared goal room (or, in the boss stage, the boss is dead and the
    # room cleared), then make the route choice. The bot moves on its own; this loop only watches and chooses routes.
    $routeChoices = 0
    foreach ($stage in $Stages) {
        $isBoss = $stage -eq 'stg_0103_nb_01'
        $offset = @(Trace).Count
        $why = if ($isBoss) { 'the King killed and the boss room cleared' } else { "the cleared goal room of $stage" }
        $hold = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description $why -Seconds ([Math]::Min($PlaySeconds, 1500)) -Condition {
            $lines = Trace
            if ($lines -match 'stage: error|stage: time is up') { throw "The stage bot stopped: $(($lines -match 'stage: error|stage: time is up') | Select-Object -Last 1)" }
            $since = @($lines | Select-Object -Skip $offset)
            if ($isBoss) {
                # Killed, the room cleared, and its checkpoint saved after the clear (deferred while the fight lasted).
                $dead = $since -match ('kill: ' + [regex]::Escape($Boss) + ' \(Boss\)')
                $held = $since | Where-Object { $_ -match "stage: holding in $stage/\S+: no goal room in this stage; cleared=True" } | Select-Object -Last 1
                $saved = ServerLines | Where-Object { $_ -match ('Room checkpoint: ' + [regex]::Escape($BossRoom) + ' saved to slot \d+: True;') }
                if (ServerLines | Where-Object { $_ -match 'Status paused' }) { throw 'The server paused (a room checkpoint failed) in the boss stage.' }
                if ($dead -and $held -and $saved) { return $held }
            } else {
                $held = $since | Where-Object { $_ -match "stage: holding in $stage/\S+: this is the goal room; cleared=True" } | Select-Object -Last 1
                if ($held) { return $held }
            }
            return $null
        }
        Write-ServerStep -Context $ctx -Message "holding: $((Entry $hold).Substring(0, [Math]::Min(160, (Entry $hold).Length)))"
        Start-Sleep -Seconds 3
        $enterOffset = @(Trace).Count   # before the command, so a fast stage entry is not missed
        Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
        $routeChoices++
        $nextName = if ($stage -eq 'stg_0101_n') { 'stg_0102_n' } elseif ($stage -eq 'stg_0102_n') { 'stg_0103_nb_01' } else { 'stg_0104_n' }
        $next = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description "the Noah in $nextName" -Seconds 180 -Condition {
            Trace | Select-Object -Skip $enterOffset | Where-Object { $_ -match "stage: entered $nextName/" } | Select-Object -First 1
        }
        Write-ServerStep -Context $ctx -Message "next stage: $([regex]::Match($next, 'entered (\S+) ').Groups[1].Value)"
    }
    # The following stage: its first room's checkpoint is saved and verified.
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'a checkpoint in stg_0104_n' -Seconds 120 -Condition {
        ServerLines | Where-Object { $_ -match 'Room checkpoint: stg_0104_n/\S+ saved to slot \d+: True;' } | Select-Object -First 1
    })
    Start-Sleep -Seconds 5
    Send-ServerDriverCommand -Context $ctx -Command 'stage report'
    Start-Sleep -Seconds 2
    Send-ServerDriverCommand -Context $ctx -Command 'stage off'
    Start-Sleep -Seconds 2

    # ---- Checks on the recorded trace and server log ----
    $rawTrace = @(Trace); $rawServer = @(ServerLines)
    $tr = @($rawTrace | ForEach-Object { Entry $_ }); $srv = @($rawServer | ForEach-Object { Entry $_ })
    # The boss room's checkpoint: exactly one successful save, written after the room was cleared (both logs carry
    # UTC timestamps from the same clock).
    function Stamp([string]$line) { [DateTime]::Parse(($line -split ' ', 2)[0], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) }
    $bossSaves = @($rawServer | Where-Object { $_ -match ('Room checkpoint: ' + [regex]::Escape($BossRoom) + ' saved to slot \d+: True;') })
    $firstClear = $rawTrace | Where-Object { $_ -match ('AUDIT boss room=' + [regex]::Escape($BossRoom) + ' .* clear=True ') } | Select-Object -First 1
    $observed.bossCheckpoint = if ($bossSaves.Count) { (Entry $bossSaves[0]).Substring(0, [Math]::Min(120, (Entry $bossSaves[0]).Length)) } else { $null }
    $observed.bossClearedAt = if ($firstClear) { ($firstClear -split ' ', 2)[0] } else { $null }
    if ($bossSaves.Count -ne 1 -or !$firstClear -or (Stamp $bossSaves[0]) -le (Stamp $firstClear)) {
        [void]$failures.Add("The boss room needs exactly one successful checkpoint after its clearance (saves $($bossSaves.Count), cleared at $($observed.bossClearedAt)).")
    }
    $checkpoints = @($srv | Where-Object { $_ -match '^Room checkpoint: (\S+) saved to slot \d+: (True|False);' } | ForEach-Object { [regex]::Match($_, 'checkpoint: (\S+) saved to slot \d+: (\w+)') } | ForEach-Object { "$($_.Groups[1].Value)=$($_.Groups[2].Value)" })
    $observed.checkpoints = $checkpoints
    if ($checkpoints -match '=False') { [void]$failures.Add('A room checkpoint failed.') }
    # Stage order with every change kept (a stage left and re-entered shows twice): exactly the four, in order.
    $order = New-Object System.Collections.Generic.List[string]
    foreach ($c in $checkpoints) { $st = ($c -split '/')[0]; if ($order.Count -eq 0 -or $order[$order.Count - 1] -ne $st) { $order.Add($st) } }
    if (($order -join ',') -ne 'stg_0101_n,stg_0102_n,stg_0103_nb_01,stg_0104_n') { [void]$failures.Add("Stage order was $($order -join ', ').") }
    $commands = @($tr | Where-Object { $_ -match '^Command ' })
    $observed.commands = $commands
    $forbidden = @($commands | Where-Object { $_ -match '^Command (bosshit|nextroom|pull|clear |deathtest)' })
    if ($forbidden.Count) { [void]$failures.Add("Forbidden test commands: $($forbidden -join '; ')") }
    if (@($commands | Where-Object { $_ -match '^Command nextstage' }).Count -ne 3) { [void]$failures.Add('Expected exactly three route choices.') }
    $entered = @($tr | Where-Object { $_ -match '^stage: entered ' })
    $observed.roomsEntered = $entered
    # Every room the Noah entered has its own successful checkpoint, in the same order (the run's first room was
    # checkpointed before the bot started; the bot's first entry is that room). The last stage, stg_0104_n, is only
    # entered, so it is compared up to its first room.
    $enteredRooms = New-Object System.Collections.Generic.List[string]
    foreach ($e in $entered) { $r = [regex]::Match($e, '^stage: entered (\S+) ').Groups[1].Value; if ($enteredRooms.Count -eq 0 -or $enteredRooms[$enteredRooms.Count - 1] -ne $r) { $enteredRooms.Add($r) } }
    $savedRooms = @($checkpoints | Where-Object { $_ -match '=True$' } | ForEach-Object { $_ -replace '=True$', '' })
    $observed.enteredRooms = @($enteredRooms); $observed.savedRooms = $savedRooms
    if (($enteredRooms -join ',') -ne ($savedRooms -join ',')) { [void]$failures.Add("Entered rooms and successful checkpoints differ: entered $($enteredRooms -join ' > '); saved $($savedRooms -join ' > ').") }
    $kills = @($tr | Where-Object { $_ -match '^kill: ' }); $observed.kills = $kills
    $doors = @($tr | Where-Object { $_ -match '^door: ' }); $observed.doors = $doors
    $observed.report = @($tr | Where-Object { $_ -match '^stage report: ' }) | Select-Object -Last 1
    foreach ($stage in 'stg_0101_n', 'stg_0102_n') {
        $rooms = @($entered | Where-Object { $_ -match "^stage: entered $stage/" })
        if ($rooms.Count -lt 2 -or $rooms[0] -notmatch 'content=Start' -or !($rooms -match 'content=Goal')) { [void]$failures.Add("$stage was not crossed from its start room to its goal room.") }
    }

    # The King: HP samples in the boss audit must fall through several values to 0 while it is alive, by damage.
    $bossLine = '^AUDIT boss room=' + [regex]::Escape($BossRoom) + ' state=(?<state>\S+) event=(?<event>\S+) free=\S+ phase=(?<phase>\d+)/\d+ clear=(?<clear>True|False) mission=\S* bosses=\[(?<bosses>[^\]]*)\] loot=\[[^\]]*\] clears=\[(?<counters>[^\]]*)\]$'
    $hpValues = New-Object System.Collections.Generic.List[double]
    $phases = @(); $events = @(); $clearSeen = $false; $kngBefore = $null; $kngAfter = $null; $deathAt = -1; $i = 0
    $sceneAt = -1; $phaseAt = -1; $counterAt = -1; $clearAt = -1; $beforeDeathOk = $true
    foreach ($e in $tr) {
        $i++
        if ($e -cnotmatch $bossLine) { continue }
        $m = $Matches
        $k = [regex]::Match($m.bosses, [regex]::Escape($Boss) + ':(?<hp>[\d.]+)/(?<max>[\d.]+):dead=(?<dead>\w+)')
        if ($k.Success) {
            $hp = [double]$k.Groups['hp'].Value
            if ($hpValues.Count -eq 0 -or $hpValues[$hpValues.Count - 1] -ne $hp) { $hpValues.Add($hp) }
            # The King's native dead flag stays False (run 20261220-164728): its death is the first sample at HP 0
            # (its animation turns to dead there, and the next samples no longer list it).
            if (($hp -le 0 -or $k.Groups['dead'].Value -eq 'True') -and $deathAt -lt 0) { $deathAt = $i }
        }
        $c = [regex]::Match($m.counters, 'Clear_Kng0:(\d+)')
        if ($c.Success) { if ($null -eq $kngBefore) { $kngBefore = [int]$c.Groups[1].Value }; $kngAfter = [int]$c.Groups[1].Value }
        if ($phases.Count -eq 0 -or $phases[-1] -ne $m.phase) { $phases += $m.phase }
        if ($m.event -ne '-' -and $events -notcontains $m.event) { $events += $m.event }
        if ($m.clear -eq 'True') { $clearSeen = $true }
        # First position of each native change. Before the death none of the defeat's changes may appear (the room
        # opens at phase 10040 and its intro scene moves it to 10050 before the fight; neither is a defeat change).
        if ($deathAt -lt 0 -and ($m.event -eq 'sev0060' -or $m.phase -eq '10060' -or $m.clear -eq 'True' -or ($c.Success -and $c.Groups[1].Value -ne '0'))) { $beforeDeathOk = $false }
        if ($sceneAt -lt 0 -and $m.event -eq 'sev0060') { $sceneAt = $i }
        if ($phaseAt -lt 0 -and $m.phase -eq '10060') { $phaseAt = $i }
        if ($counterAt -lt 0 -and $c.Success -and $c.Groups[1].Value -eq '1') { $counterAt = $i }
        if ($clearAt -lt 0 -and $m.clear -eq 'True') { $clearAt = $i }
    }
    $observed.bossHp = @($hpValues)
    $observed.bossPhases = $phases; $observed.bossEvents = $events; $observed.clearKng0 = "$kngBefore -> $kngAfter"; $observed.roomCleared = $clearSeen
    $positive = @($hpValues | Where-Object { $_ -gt 0 })
    $falling = $true; for ($j = 1; $j -lt $hpValues.Count; $j++) { if ($hpValues[$j] -gt $hpValues[$j - 1]) { $falling = $false } }
    if ($positive.Count -lt 3 -or $hpValues[-1] -ne 0 -or !$falling) { [void]$failures.Add("The King's HP did not fall through several values to 0: $($hpValues -join ' > ').") }
    if (!($kills -match ('^kill: ' + [regex]::Escape($Boss) + ' \(Boss\)'))) { [void]$failures.Add('No kill record for the King.') }
    if ($events -notcontains 'sev0060') { [void]$failures.Add("Scene sev0060 was not seen after the defeat (events: $($events -join ', ')).") }
    if (($phases -join ',') -notmatch '10050,10060') { [void]$failures.Add("Phase did not go 10050 -> 10060 ($($phases -join ', ')).") }
    if ($kngBefore -ne 0 -or $kngAfter -ne 1) { [void]$failures.Add("Clear_Kng0 went $kngBefore -> $kngAfter, not 0 -> 1.") }
    if (!$clearSeen) { [void]$failures.Add('The boss room was not seen cleared.') }
    # The native order (Step 01): death, then the scene, then the phase change, then room clearance and the counter.
    $observed.bossOrder = "death $deathAt, scene $sceneAt, phase $phaseAt, counter $counterAt, clear $clearAt"
    if (!$beforeDeathOk) { [void]$failures.Add('Scene, phase, counter or clearance changed before the King died.') }
    # The counter and the room clearance can appear in the same boss sample (the audit samples about twice a second):
    # the counter must not come after the clearance.
    if (!($deathAt -gt 0 -and $sceneAt -gt $deathAt -and $phaseAt -gt $sceneAt -and $counterAt -ge $phaseAt -and $clearAt -ge $counterAt)) {
        [void]$failures.Add("The native order after the defeat was not death < scene < phase <= counter <= clearance ($($observed.bossOrder)).")
    }
    $observed.counterClearSameSample = ($counterAt -ge 0 -and $counterAt -eq $clearAt)
    # Every door is crossed by walking or stepping onto it; the room-change reservation fallback is not play.
    $reserved = @($tr | Where-Object { $_ -match '^door: through \S+ \(reserved\)' })
    $observed.reservedDoors = $reserved.Count
    if ($reserved.Count -or ($tr -match '^stage report: .* reserved [1-9]')) { [void]$failures.Add("Doors crossed by the room-change reservation fallback: $($reserved.Count).") }
    if ($srv -match 'using its own skip') { [void]$failures.Add('A story scene used the forced skip.') }
    if ($srv -match 'Room checkpoint failed|Status paused') { [void]$failures.Add('A room checkpoint failed or the server paused.') }
    if (!($srv -match ('Room checkpoint in ' + [regex]::Escape($BossRoom) + ' waits until the room is cleared'))) { [void]$failures.Add('The boss room checkpoint was not deferred until the clear.') }
    if (!($tr -match '^stage: confirmed the get dialog with A')) { [void]$failures.Add('The run start supply was not confirmed by the controlled input.') }
    if ($run1.Process.HasExited -or ($tr -match 'AUDIT ERROR')) { [void]$failures.Add('The server exited or an audit error was logged.') }

    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 `
        -TraceFilter 'AUDIT |Command |stage|kill: |vanished: |door: |clear: |nextstage: |bot: ' -TraceLogName 'trace.log' `
        -ServerFilter 'Story scene|Room checkpoint|Status paused|using its own skip|Play not free|Closing a prompt|Next routes|Starting dungeon|World report: story phase|Save path verified=|Server Noah|Stage audit' `
        -ServerLogName 'server.log' `
        -KeepUnityLogTailOnUnexpectedExit
    if ($ctx.ModErrorCount -ne 0) { [void]$failures.Add("Mod log contained $($ctx.ModErrorCount) error(s).") }
    $outcome = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
} catch {
    Write-ServerStep -Context $ctx -Message "Failure: $($_.Exception.Message)"
    [void]$failures.Add($_.Exception.Message)
    $outcome = 'FAIL'
} finally {
    if ($run1 -and !$run1.Stopped) {
        try {
            Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 `
                -TraceFilter 'AUDIT |Command |stage|kill: |vanished: |door: |clear: |nextstage: |bot: ' -TraceLogName 'trace.log' `
                -ServerFilter 'Story scene|Room checkpoint|Status paused|using its own skip|Play not free|Closing a prompt|Next routes|Starting dungeon|World report: story phase|Save path verified=|Server Noah|Stage audit' `
                -ServerLogName 'server.log' `
                -KeepUnityLogTailOnUnexpectedExit
        } catch {
            $ctx.CleanupErrors++
            $outcome = 'FAIL'
            [void]$failures.Add("Collecting final run evidence failed: $($_.Exception.Message)")
        }
    }
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'whole-isolated' `
        -SourceSave 'early' `
        -AuditModes @('NOAH_STORY_AUDIT', 'NOAH_STAGE_AUDIT', 'NOAH_QA_INPUT', '-noah-stage-audit') `
        -Expectations @(
            'Cross stg_0101_n and stg_0102_n room by room with controlled inputs, from each start room to its goal room.',
            'Kill the King in stg_0103_nb_01 by damage (HP falling through several values to 0), with no boss hit command or death handler.',
            'Native order after the defeat: scene sev0060, phase 10050 -> 10060, Clear_Kng0 0 -> 1, room cleared; then a checkpoint in stg_0104_n.'
        ) `
        -Observed $observed `
        -Failures ($failures.ToArray()) `
        -CoverageGaps @(
            'The server Noah ignores hits in the audit (it cannot be downed); downed players are v0.5.4-b.',
            'The route choice at each stage end is the test command nextstage 0, the first option a route gate offers.',
            'The server Noah collects no gold or pickups; rewards and payouts are v0.5.3-b.'
        )
    if ($rec.outcome -cne 'PASS') { exit 1 }
}
