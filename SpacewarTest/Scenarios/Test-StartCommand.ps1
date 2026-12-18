# Step 08 (S02, S04, S10): runs start on command.
# One server launched as normal hosting (no -noah-dev-autostart), with the test driver loaded. It must wait in
# town until P1's start command (NoahServer.start in its profile), refuse a start from test automation, discard a
# command left from before it started or given during a run, and after the run returns to town in the same world
# wait again for another command. Developer auto-entry is covered by the startup, slot and failure regressions.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '08' -Scenario 'StartCommand' -EvidenceCategory 'v0.5.0-b-start' `
    -Decisions @('S02', 'S04', 'S10') -WorkPrefix 'start' -BuildDirectory $BuildDirectory

$serverFilter = 'Server mode|start command|Start command|Refused a dungeon|Starting dungeon|Status |Server ready|In town|Room checkpoint: |Seeded|Validated|Initialization|Discarded|Dungeon chosen'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ checks = @() }
$outcome = 'FAIL'
$run = $null
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what"; $observed.checks += @($what) } else { throw "FAILED: $what" } }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Phase { @(Read-ServerLogLines -Path $ctx.Paths.Phase) }
function Since($lines, $mark) { @($lines | Select-Object -Skip $mark) }
function WaitLine($what, $pattern, $seconds, $mark = 0) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description $what -Seconds $seconds -Condition {
        $l = Since (Server) $mark
        if ($l -match 'Initialization blocked:') { throw ($l | Select-Object -Last 4 | Out-String) }
        $l | Where-Object { $_ -match $pattern } | Select-Object -First 1 }
}
function Entries { @(Phase | Where-Object { $_ -match 'state:Main->EnterDungeon' }).Count }
function StatusText { if (Test-Path -LiteralPath $status) { Get-Content -LiteralPath $status -Raw } else { '' } }

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $seedDir = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'host') -Force).FullName
    $seed = Join-Path $seedDir 'SaveData00.sav'
    Copy-Item -LiteralPath (Join-Path $ctx.Root 'SpacewarTest\FreshSave\SaveData00.sav') -Destination $seed
    $status = Join-Path $prof 'NoahServer-status.txt'
    $startFile = Join-Path $prof 'NoahServer.start'

    # 1. A command left in the profile before the server starts is discarded.
    Set-Content -LiteralPath $startFile 'left over'
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'host' -ProfileDir $prof -SeedFile $seed -NormalHosting
    [void](WaitLine 'normal hosting mode' 'Server mode\.' 60)
    $mode = Server | Where-Object { $_ -match 'Server mode\.' } | Select-Object -First 1
    Check ($mode -match "runs start only on P1's start command \(S02\)") 'the server runs as normal hosting: runs start only on P1''s start command'
    Check ((Server) -match 'Discarded a start command left in the profile' -and !(Test-Path -LiteralPath $startFile)) 'a start command left from before the server started is discarded'

    # 2. Ready in town, it waits.
    [void](WaitLine 'readiness' 'Server ready' 240)
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the waiting status' -Seconds 30 -Condition { (StatusText) -match "step=Ready: waiting in town for P1's start command" })
    Check ((StatusText) -match 'state=ready') 'once ready, the status says it waits in town for P1''s start command'
    Start-Sleep -Seconds 25
    Check ((Entries) -eq 0 -and !((Server) -match 'Starting dungeon')) 'normal hosting stays in town without a command (25 s past readiness)'

    # 3. Test automation cannot start a hosted run.
    $mark = (Server).Count
    $try = Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command 'tryentry' -Pattern 'tryentry: '
    Step "driver: $try"
    $refused = WaitLine 'the refused start' 'Refused a dungeon start that P1 did not command' 20 $mark
    Start-Sleep -Seconds 6
    Check ($refused -and (Entries) -eq 0 -and (StatusText) -match "waiting in town for P1's start command") 'a dungeon start from the test driver is refused and the server stays in town'
    $observed.refused = $refused

    # 4. P1's start command starts one run.
    $mark = (Server).Count
    Set-Content -LiteralPath $startFile ''
    $started = WaitLine 'the commanded start' 'Starting dungeon' 30 $mark
    Check ($started -match "on P1's start command \(run 1 of this server\)" -and !(Test-Path -LiteralPath $startFile)) 'P1''s start command starts a run and is used up'
    [void](WaitLine 'the first room checkpoint' 'Room checkpoint: ' 90 $mark)
    Check ((Entries) -eq 1) 'exactly one dungeon entry'
    $observed.firstStart = $started

    # 5. A command given during the run is discarded, not kept for the next one.
    $mark = (Server).Count
    Set-Content -LiteralPath $startFile ''
    $ignored = WaitLine 'the command during the run' 'Start command ignored' 15 $mark
    Check ($ignored -match 'a run is in progress' -and !(Test-Path -LiteralPath $startFile)) 'a start command during a run is discarded with the reason'

    # 6. The run ends the game's own way and the server is back in town in the same world.
    $mark = (Server).Count; $phaseMark = (Phase).Count
    $end = Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command 'endrun giveup' -Pattern 'endrun: '
    Step "driver: $end"
    # The game opens its results screen; the server pauses on it as a menu it does not handle yet (S17; ending a run is
    # step 10). The driver presses it the way P1 would, until the server is back in town.
    $pressed = @()
    $back = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the return to town' -Seconds 180 -PollMilliseconds 2500 -Condition {
        $hit = Since (Server) $mark | Where-Object { $_ -match 'In town' } | Select-Object -First 1
        if ($hit) { return $hit }
        $script:pressed += @(Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command 'resultclick' -Pattern 'resultclick: ')
        $null }
    $observed.resultPresses = @($pressed | Select-Object -Unique)
    $observed.pauseOnResults = @(Since (Server) $mark | Where-Object { $_ -match 'Status paused' } | Select-Object -First 1)
    Step ("run end, phase: " + ((Since (Phase) $phaseMark | Where-Object { $_ -match '\| phase |request' } | Select-Object -First 12) -join ' / '))
    Check ($back) 'after the run ends, the server is back in town'
    Check (!((Since (Server) $mark) -match 'Seeded from|Initialization verified|Server mode\.') -and !$run.Process.HasExited) 'the same server process and world continue (no reseed, no restart)'
    $observed.returned = $back

    # 7. Back in town it waits for another command, well past the old 30 s automatic re-entry.
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'waiting again' -Seconds 60 -Condition { (StatusText) -match "step=Ready: waiting in town for P1's start command" })
    Start-Sleep -Seconds 40
    Check ((Entries) -eq 1 -and @((Since (Server) $mark) -match 'Starting dungeon').Count -eq 0) 'back in town, no run starts without another command (40 s)'

    # 8. A second command starts the next run.
    $mark = (Server).Count
    Set-Content -LiteralPath $startFile ''
    $second = WaitLine 'the second commanded start' 'Starting dungeon' 30 $mark
    Check ($second -match "on P1's start command \(run 2 of this server\)") 'a second command starts the next run'
    [void](WaitLine 'the second run''s first room' 'Room checkpoint: ' 90 $mark)
    Check ((Entries) -eq 2) 'two runs, two commands'
    $seed2 = [regex]::Match($second, '\(seed (\d+)\)').Groups[1].Value
    $room = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-room.txt') -Raw).Split(' ')
    Check ($seed2 -and $room[2] -eq $seed2) "the second run's first room is checkpointed with its own seed ($seed2)"
    $observed.secondStart = $second
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early+fresh seed' `
        -AuditModes @() `
        -Expectations @('Normal hosting waits in town until P1''s start command; one command starts one run; commands left over or given during a run are discarded; test automation cannot start a run; after the run returns to town in the same world, another command is required.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
