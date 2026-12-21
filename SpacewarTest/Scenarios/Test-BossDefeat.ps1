# Step 01 / S48 boss death-to-scene trace connected to Step 03 shared server testing infrastructure.
# Runs on an isolated whole save in server mode; crosses to the target boss stage, attempts a native
# hit (falling back to the native death handler unless -RequireDirectDamage is passed),
# asserts the native event/phase/counter/clearance sequence, and verifies the following stage checkpoint.
param(
    [ValidateSet('p1', 'early')][string]$Save = 'p1',
    [string]$Boss = 'stg_0205_nb_',
    [ValidateRange(1, 600)][int]$WatchSeconds = 90,
    [float]$Damage = 99999999,
    [string]$BuildDirectory,
    [switch]$RequireDirectDamage
)
. "$PSScriptRoot\ServerCommon.ps1"
. "$PSScriptRoot\Assert-BossTrace.ps1"
$ErrorActionPreference = 'Stop'

$ctx = New-ServerTestContext -Step '01' -Scenario "BossDefeat-$Save-$Boss" `
    -EvidenceCategory 'v0.5.0-b-boss' `
    -Decisions @('S10', 'S48') `
    -WorkPrefix 'boss' `
    -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_STORY_AUDIT = '1'; NOAH_BOSS_AUDIT = '1' }

$outcome = 'FAIL'
$observed = [ordered]@{}
$failures = New-Object System.Collections.ArrayList
$run1 = $null

try {
    Write-ServerStep -Context $ctx -Message "Dedicated boss audit requested ($Save save -> $Boss*)."
    $src = if ($Save -eq 'early') { $ctx.EarlySaves } else { $ctx.RealSaves }
    $profile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $src 'SaveData00.sav'), (Join-Path $src 'SystemSave.sav') -Destination $profile -Force

    $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $profile -ExtraArguments '-noah-boss-audit'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'isolated boss audit and save redirection' -Seconds 60 -Condition {
        $srv = Read-ServerLogLines -Path $ctx.Paths.Server
        $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
        if ($srv -match 'Save path verified=False') { throw 'Profile isolation failed' }
        if (($srv -match 'Save path verified=True') -and ($tr -match 'AUDIT isolated boss controls enabled')) { return $true }
        return $null
    })

    $previous = ''
    $room = ''
    for ($i = 0; $i -lt 16; $i++) {
        $last = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'a room checkpoint or deferred boss room' -Seconds 130 -Condition {
            $c = Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: stg_|Room checkpoint in stg_\w+/\S+ waits until the room is cleared' } | Select-Object -Last 1
            if ($c -and $c -ne $previous) { return $c }
            return $null
        }
        if ($last -match 'Room checkpoint: (\S+) saved to slot [0-9]+: True;') {
            $room = $Matches[1]
        } elseif ($last -match 'Room checkpoint in (\S+) waits until the room is cleared') {
            $room = $Matches[1]
        } else {
            throw 'Invalid checkpoint'
        }
        $previous = $last
        Write-ServerStep -Context $ctx -Message "arrived $room"
        if ($room -like "$Boss*") { break }
        Start-Sleep -Seconds 3
        Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
    }
    if ($room -notlike "$Boss*") { throw 'boss stage not reached' }

    $roomPattern = 'AUDIT boss room=' + [regex]::Escape($room) + ' '
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'a living boss in the target room' -Seconds 60 -Condition {
        $current = Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'AUDIT boss room=' } | Select-Object -Last 1
        if ($current -match $roomPattern -and $current -match 'bosses=\[[^\]]*:dead=False:active=True') { return $current }
        return $null
    })
    Write-ServerStep -Context $ctx -Message "Living boss in $room"
    Start-Sleep -Seconds 10
    Send-ServerDriverCommand -Context $ctx -Command 'enemies'
    Start-Sleep -Seconds 1

    $offset = @(Read-ServerLogLines -Path $ctx.Paths.Trace).Count
    $amount = $Damage.ToString([Globalization.CultureInfo]::InvariantCulture)
    Send-ServerDriverCommand -Context $ctx -Command "bosshit $amount"
    $hit = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the target hit report' -Seconds 10 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Trace | Select-Object -Skip $offset | Where-Object { $_ -match 'bosshit: \d+ bosses' } | Select-Object -Last 1
    }
    if ($hit -notmatch 'bosshit: 1 bosses$') { throw 'Expected exactly one boss' }
    Start-Sleep -Seconds 2

    $deathPattern = $roomPattern + '.*bosses=\[(?:\]|[^\]]*:dead=True)'
    $usedDeathFallback = $false
    if (!((Read-ServerLogLines -Path $ctx.Paths.Trace | Select-Object -Skip $offset) -match $deathPattern)) {
        if ($RequireDirectDamage) {
            throw 'Direct hit left boss alive while -RequireDirectDamage was requested'
        }
        $usedDeathFallback = $true
        Send-ServerDriverCommand -Context $ctx -Command "bosshit $amount dead"
    }
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'target boss death after the hit' -Seconds 20 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Trace | Select-Object -Skip $offset | Where-Object { $_ -match $deathPattern } | Select-Object -First 1
    })
    Start-Sleep -Seconds $WatchSeconds

    Send-ServerDriverCommand -Context $ctx -Command 'cleared'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'room clearance report' -Seconds 10 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Trace | Select-Object -Skip $offset | Where-Object { $_ -match 'cleared: map=' } | Select-Object -Last 1
    })

    Assert-BossTrace -Trace (Read-ServerLogLines -Path $ctx.Paths.Trace) -Room $room -Save $Save
    if ((Read-ServerLogLines -Path $ctx.Paths.Server) -match 'using its own skip') { throw 'Forced story skip' }
    Write-ServerStep -Context $ctx -Message "Verified ordered boss trace for $room before leaving"

    $checkpointOffset = @(Read-ServerLogLines -Path $ctx.Paths.Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
    $next = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'a successful checkpoint in the following stage' -Seconds 130 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Select-Object -Skip $checkpointOffset | Where-Object {
            $_ -match 'Room checkpoint: (stg_\w+)/\S+ saved to slot \d+: True;' -and $Matches[1] -ne $room.Split('/')[0]
        } | Select-Object -First 1
    }
    $nextRoom = [regex]::Match($next, 'checkpoint: (\S+) saved').Groups[1].Value
    Write-ServerStep -Context $ctx -Message "next stage: $nextRoom"
    Start-Sleep -Seconds 10

    if ($run1.Process.HasExited -or !(Test-Path -LiteralPath $ctx.Paths.Mod -PathType Leaf) -or ((Read-ServerLogLines -Path $ctx.Paths.Trace) -match 'AUDIT ERROR')) {
        throw 'Missing evidence or observer error'
    }

    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 `
        -TraceFilter 'AUDIT |bosshit|nextstage: |enemies: |cleared: |Loot ' -TraceLogName 'trace.log' `
        -ServerFilter 'Story scene|Room checkpoint[: ]|Play not free|Closing a prompt|Next routes|Starting dungeon|World report: story phase|Save path verified=|Server Noah:' `
        -ServerLogName 'server.log' `
        -KeepUnityLogTailOnUnexpectedExit

    $observed = [ordered]@{
        targetRoom        = $room
        nextStageRoom     = $nextRoom
        usedDeathFallback = $usedDeathFallback
    }
    if ($ctx.ModErrorCount -eq 0) {
        $outcome = 'PASS'
    } else {
        $outcome = 'FAIL'
        [void]$failures.Add("Mod log contained $($ctx.ModErrorCount) error(s).")
    }
} catch {
    Write-ServerStep -Context $ctx -Message "Failure: $($_.Exception.Message)"
    [void]$failures.Add($_.Exception.Message)
    $outcome = 'FAIL'
    throw
} finally {
    if ($run1 -and !$run1.Stopped) {
        try {
            Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 `
                -TraceFilter 'AUDIT |bosshit|nextstage: |enemies: |cleared: |Loot ' -TraceLogName 'trace.log' `
                -ServerFilter 'Story scene|Room checkpoint[: ]|Play not free|Closing a prompt|Next routes|Starting dungeon|World report: story phase|Save path verified=|Server Noah:' `
                -ServerLogName 'server.log' `
                -KeepUnityLogTailOnUnexpectedExit
        } catch {
            $ctx.CleanupErrors++
            $outcome = 'FAIL'
            [void]$failures.Add("Collecting final run evidence failed: $($_.Exception.Message)")
        }
    }
    $gaps = @(
        'Uses nextstage route crossings. A continuous stage and victory through gameplay damage belong to Step 14.',
        'Player reward pickup and multiplayer credit delivery belong to v0.5.3-b.'
    )
    if (!$RequireDirectDamage) {
        $gaps += 'Uses the native OnDead fallback when the controlled OnHit leaves HP unchanged.'
    }
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'whole-isolated' `
        -SourceSave $Save `
        -AuditModes @('NOAH_STORY_AUDIT', 'NOAH_BOSS_AUDIT', '-noah-boss-audit') `
        -Expectations @(
            'Verify native sequence from boss death through mandatory scene, phase update, room clearance, Clear_* increment and next-stage checkpoint.'
        ) `
        -Observed $observed `
        -Failures ($failures.ToArray()) `
        -CoverageGaps $gaps

    if ($rec.outcome -cne 'PASS') { exit 1 }
}
