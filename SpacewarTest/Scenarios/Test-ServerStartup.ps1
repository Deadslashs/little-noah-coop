# Step 06 (S09, S17, S23, S37): one server per PC, startup progress and readiness, and a server Noah that
# cannot affect play. Runs only on the isolated server copy with a disposable failure-* profile.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '06' -Scenario 'ServerStartup' -EvidenceCategory 'v0.5.0-b-startup' `
    -Decisions @('S09', 'S17', 'S23', 'S37') -WorkPrefix 'failure' -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_FAILURE_AUDIT = '1' }

$serverFilter = 'Resuming|Validated|Load menu|Startup:|Status |Server ready|co-op server|stale|lock|declined|In town|Room checkpoint: |Server Noah|unknown menu|does not know|verified prompt|Steam: logged on|failed to start'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{}
$outcome = 'FAIL'
$lockFile = Join-Path $ctx.ServerDir 'BepInEx\NoahCoop-server.lock'
$extra = '-noah-failure-audit'
$second = $null

function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what" } else { Step "FAILED: $what"; [void]$failures.Add($what) } }
function Server { Read-ServerLogLines -Path $ctx.Paths.Server }
function Noah($what) {
    Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command "failnoah $what" -Pattern "failnoah: "
}
function Field($line, $pattern) { [regex]::Match($line, $pattern).Groups[1].Value }

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $status = Join-Path $prof 'NoahServer-status.txt'

    # 1. Startup progress and readiness.
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extra
    $seen = New-Object System.Collections.ArrayList
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'server readiness' -Seconds 180 -PollMilliseconds 250 -Condition {
        if (Test-Path -LiteralPath $status) { $s = (Get-Content -LiteralPath $status -Raw) -replace '\s+since=.*', '' -replace '\s+', ' '; if ($seen.Count -eq 0 -or $seen[-1] -ne $s) { [void]$seen.Add($s) } }
        Server | Where-Object { $_ -match 'Server ready' } | Select-Object -First 1 } | Out-Null
    $startup = @(Server | Where-Object { $_ -match 'Startup: ' } | ForEach-Object { ($_ -split 'Startup: ', 2)[1] })
    Step "startup steps logged: $($startup -join ' > ')"
    Step "status file states seen: $($seen -join ' | ')"
    $observed.startupSteps = $startup
    $observed.statusFileStates = @($seen)
    Check ($startup.Count -ge 3 -and $startup[0] -match 'Checking the isolated save folder|Starting the game') 'startup progress is logged step by step from the start'
    Check (($seen | Where-Object { $_ -match 'state=starting' }).Count -ge 1 -and $seen[-1] -match 'state=ready') 'the status file moves from starting to ready'
    $readyAt = Server | Where-Object { $_ -match 'Server ready' } | Select-Object -First 1
    $townAt = Server | Where-Object { $_ -match 'In town' } | Select-Object -First 1
    $steamAt = Server | Where-Object { $_ -match 'Steam: logged on' } | Select-Object -First 1
    $loadAt = Server | Where-Object { $_ -match "Startup: Loading the server's world" } | Select-Object -First 1
    Check ($readyAt -and $loadAt -and $steamAt -and ($readyAt.Substring(0, 28) -gt $loadAt.Substring(0, 28)) -and ($readyAt.Substring(0, 28) -gt $steamAt.Substring(0, 28))) 'ready only after the world loaded and the Steam login'
    $record = Get-Content -LiteralPath $lockFile -Raw -ErrorAction SilentlyContinue
    Check ($record -match "pid=$($run.Pid)\b") "the lock record names the running server (pid $($run.Pid))"

    # 2. A second server is refused and changes nothing; the first keeps running.
    $prof2 = Join-Path $ctx.WorkDir 'p2'
    $log2 = Join-Path $ctx.WorkDir 'second-unity.log'
    $args2 = "-batchmode -nographics -logFile `"$log2`" -noah-server `"$prof2`" -noah-test-reference $extra -noah-dev-autostart"
    $second = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $args2
    $null = $second.Handle
    Step "second server started, pid $($second.Id)"
    $exited = $second.WaitForExit(60000)
    $refusal = Server | Where-Object { $_ -match 'Another co-op server is already running' } | Select-Object -Last 1
    $observed.secondServer = [ordered]@{ pid = $second.Id; exited = $exited; exitCode = $(if ($exited) { $second.ExitCode }); refusal = $refusal }
    Check ($exited -and $second.ExitCode -eq 3) "the second server quits by itself (exit code $(if ($exited) { $second.ExitCode } else { 'none: still running' }))"
    Check ($refusal -match "pid=$($run.Pid)\b") 'the refusal names the running server'
    Check (!(Test-Path -LiteralPath $prof2)) 'the second server created no profile'
    Check (!$run.Process.HasExited -and ((Get-Content -LiteralPath $lockFile -Raw) -match "pid=$($run.Pid)\b")) 'the first server and its lock are unaffected'
    if (!$exited) { Stop-Process -Id $second.Id -Force -ErrorAction SilentlyContinue }

    # 3. The server Noah cannot affect play. Doorways move the player character by position alone, so the server
    # pins its Noah mid-room, clear of every doorway. In each of up to five rooms: it must sit at its pin, at
    # least 1 outside every doorway zone; a nudge must be undone; moving it onto every item, chest and character must
    # change nothing. A hit and dropped gold are aimed at it in the first room.
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a dungeon checkpoint' -Seconds 120 -Condition {
        Server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -First 1 } | Out-Null
    $rooms = New-Object System.Collections.ArrayList
    $touched = 0; $first = $null; $last = $null
    for ($room = 0; $room -lt 5; $room++) {
        $targets = Noah 'targets'
        $before = Noah 'status'
        if (!$first) {
            $first = $before
            Noah 'hit 50' | Out-Null; Start-Sleep -Seconds 2
            Noah 'gold 50' | Out-Null; Start-Sleep -Seconds 4
        }
        $room1 = Field $before 'room=(\S+)'
        $pinAt = Field $before 'pin=\(([^)]*)\)'; $posAt = Field $before 'pos=\(([^)]*)\)'
        $near = Field $before 'nearest door (\S+)'
        Check ($pinAt -and $pinAt -eq $posAt -and ($near -eq 'none' -or [double]$near -ge 1)) "$room1 : Noah sits at its pin ($pinAt), $near from the nearest doorway zone"
        $returnsBefore = [int](Field $before 'put back at pin (\d+)')
        # In the start room 1.5 crosses the starting-supply spot (its exit, x 4.5 to 5.5, stays 3 away). Elsewhere
        # 0.5 keeps it outside every doorway zone: inside one, the game moves it to the next room in the same frame, before the
        # pin can act (2026-12-17).
        $nudge = if ($room1 -match '_A_sta$') { '1.5' } else { '0.5' }
        Noah "nudge $nudge" | Out-Null; Start-Sleep -Seconds 1
        $nudged = Noah 'status'
        Check ((Field $nudged 'pos=\(([^)]*)\)') -eq $pinAt -and [int](Field $nudged 'put back at pin (\d+)') -gt $returnsBefore) "$room1 : a warp away from the pin is undone"
        $count = [int](Field $targets 'targets (\d+)')
        $reserves = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'failreserve: ' }).Count
        for ($i = 0; $i -lt [Math]::Min($count, 12); $i++) {
            Noah "goto $i" | Out-Null; Start-Sleep -Milliseconds 1500; $touched++
            $now = Noah 'status'
            if ((Field $now 'room=(\S+)') -ne (Field $before 'room=(\S+)') -or (Field $now 'state=(\w+)') -ne 'Main') { break }
        }
        Noah 'home' | Out-Null; Start-Sleep -Seconds 2
        $after = Noah 'status'
        $caused = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'failreserve: ' } | Select-Object -Skip $reserves)
        [void]$rooms.Add([ordered]@{ targets = $targets; before = $before; after = $after; reservedWhileTouching = $caused })
        Check ((Field $after 'items (\d+)/') -eq (Field $before 'items (\d+)/')) "$room1 ($count targets): nothing picked up or opened"
        Check ((Field $after 'room=(\S+)') -eq $room1 -and (Field $after 'state=(\w+)') -eq 'Main' -and $caused.Count -eq 0) "$room1 : no room change or other game state reserved$(if ($caused.Count) { ': ' + ($caused -join ' | ') })"
        Check ((Field $after 'others alive (\d+)') -eq (Field $before 'others alive (\d+)') -and (Field $after 'clear=(\w+)') -eq (Field $before 'clear=(\w+)')) "$room1 : no enemy hurt and room clear state unchanged"
        $last = $after
        if ((Field $after 'room=(\S+)') -ne $room1) { break }
        $n = @(Server | Where-Object { $_ -match 'Room checkpoint: stg_' }).Count
        Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
        Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the next room checkpoint' -Seconds 40 -Condition {
            if (@(Server | Where-Object { $_ -match 'Room checkpoint: stg_' }).Count -gt $n) { $true } } | Out-Null
        Start-Sleep -Seconds 2
    }
    $observed.noah = [ordered]@{ rooms = $rooms.ToArray(); touched = $touched }
    Check ((Field $last 'colliders on (\d+)/') -eq '0' -and (Field $last 'bodies simulated (\d+)/') -eq '0') 'every collider and physics body of the server Noah stays off'
    Check ((Field $last 'hp (\S+)/') -eq (Field $first 'hp (\S+)/') -and (Field $last 'dead=(\w+)') -eq 'False') 'the hit leaves the server Noah unhurt'
    Check ([int](Field $last 'hits ignored (\d+)') -gt [int](Field $first 'hits ignored (\d+)')) 'the hit reached the hit entry and was ignored'
    Check ((Field $last 'gold=(\d+)') -eq (Field $first 'gold=(\d+)') -and [int](Field $last 'gathering refused (\d+)') -gt 0) 'gold dropped on it is not gathered or collected'
    Check (@($rooms | Where-Object { (Field $_.after 'state=(\w+)') -ne 'Main' }).Count -eq 0) 'play stays free in every room (no item-get or other state left behind)'
    $supply = Server | Where-Object { $_ -match 'Server Noah refused a get in ma_0101_A_sta: summons \[[^\]]+\]' } | Select-Object -First 1
    $observed.startingSupply = $supply
    Check ($supply -and [int](Field $last 'gets refused (\d+)') -gt 0) "the start room's starting supply is refused, not taken: $supply"
    Check ($touched -ge 5 -and $rooms.Count -ge 4) "it was moved onto $touched items and characters across $($rooms.Count) rooms"
    Check ((Field $last 'ready=(\w+)') -eq 'True') 'the server is still ready afterwards'

    # 3b. Prompts (S17) with the game's own tutorial window: one of the game's tutorials is closed as a
    # verified prompt without pausing; a tutorial ID the game does not have pauses the server by identity.
    function Tutorial($what) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command "failtutorial $what" -Pattern 'failtutorial: ' }
    $opened = Tutorial 'open known'
    Step "known tutorial: $opened"
    $closed = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the known tutorial closed as a verified prompt' -Seconds 30 -Condition {
        Server | Where-Object { $_ -match 'Closing a verified prompt nobody is there to answer: TutorialMenu' } | Select-Object -First 1 }
    Start-Sleep -Seconds 2
    $afterKnown = Get-Content -LiteralPath $status -Raw
    $pausedOnKnown = @(Server | Where-Object { $_ -match 'Status paused' }).Count
    Check ($opened -match 'reserved the tutorial menu with content m_tutorial' -and $closed -and $pausedOnKnown -eq 0 -and $afterKnown -match 'state=ready') "a real tutorial window is closed as a verified prompt without pausing: $closed"
    # Keep an already responding peer sending hellos through the whole menu transition.
    $idFile = Join-Path $prof 'NoahServer-steam.txt'
    $monitor = Invoke-ServerSteamProbe -Context $ctx -Tag 'menu-probe' -Arguments @('probe', "`"$idFile`"", '12000', 'monitor') -PassThru
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'live Steam peer before menu' -Seconds 8 -PollMilliseconds 100 -Condition {
        (Read-ServerLogLines -Path $monitor.RawOutPath) -match 'PROBE status=ANSWERED' })
    $beforeMenu = @(Server).Count
    $opened = Tutorial 'open unknown'
    Step "unknown tutorial: $opened"
    $paused = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a pause on the unknown tutorial' -Seconds 30 -Condition {
        Server | Where-Object { $_ -match 'Status paused: .*TutorialMenu.*tutorial tut_not_in_game' } | Select-Object -First 1 }
    $pausedFile = Get-Content -LiteralPath $status -Raw
    $clicked = @(Server | Where-Object { $_ -match 'verified prompt.*tut_not_in_game' }).Count
    Check ($paused -and $pausedFile -match 'state=paused' -and $clicked -eq 0) "a tutorial the game does not have pauses the server by identity and is not closed: $paused"
    Start-Sleep -Milliseconds 1200
    $closing = [DateTime]::UtcNow
    Tutorial 'close' | Out-Null
    $resumed = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'resuming after the unknown tutorial' -Seconds 30 -Condition {
        Server | Where-Object { $_ -match 'unknown menu closed; resuming' } | Select-Object -Last 1 }
    Start-Sleep -Seconds 2
    Check ($resumed -and (Get-Content -LiteralPath $status -Raw) -match 'state=ready') 'the server resumes and is ready once the tutorial is closed'
    $observed.tutorials = [ordered]@{ knownClosed = $closed; unknownPaused = $paused; pausedStatusFile = $pausedFile; resumed = $resumed }
    $probe = Complete-ServerSteamProbe -Context $ctx -ProbeRecord $monitor -TimeoutSeconds 20
    $menuLines = @(Server | Select-Object -Skip $beforeMenu)
    $gate = $menuLines | Where-Object { $_ -match 'Status unavailable: Checking a blocking menu' } | Select-Object -First 1
    $decline = $menuLines | Where-Object { $_ -match 'declined: .*Checking a blocking menu' } | Select-Object -First 1
    Check ($gate -and $decline -and $decline.Substring(0,28) -lt $paused.Substring(0,28)) 'live hello declined during menu identification before pause'
    $answers = @($probe.Lines | Where-Object { $_ -match 'PROBE status=ANSWERED' } | ForEach-Object { [DateTimeOffset]::Parse($_.Split(' ')[0]).UtcDateTime })
    # Allow an in-flight reply sent before the state transition to reach the client.
    $start = [DateTimeOffset]::Parse($gate.Split(' ')[0]).UtcDateTime
    Check ($probe.ExitCode -eq 0 -and $answers[0] -lt $start -and $answers[-1] -gt $closing -and
        @($answers | Where-Object { $_ -gt $start.AddMilliseconds(150) -and $_ -lt $closing }).Count -eq 0) 'continuous probe answered before and after the menu, never while blocked'
    $observed.menuProbe = @{ unavailable = $gate; declined = $decline; closeRequested = $closing.ToString('O'); replies = $answers.Count }

    function Network($action) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command "failsteam $action" -Pattern 'failsteam: ' }
    $off = Network 'network-off'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'network unavailable with live Steam login' -Seconds 10 -Condition {
        (Get-Content $status -Raw) -match 'state=unavailable\s+step=Waiting for Steam networking' })
    $login = Network 'status'
    $noNet = Invoke-ServerSteamProbe -Context $ctx -Tag 'network-off' -Arguments @('probe', "`"$idFile`"", '2500', 'expect-no-answer')
    Check ($off -match 'suppressed=True' -and $login -match 'loggedOn=True' -and $noNet.ExitCode -eq 0 -and
        ($noNet.Lines -match 'PROBE status=NO_ANSWER')) 'missing networking prevents replies despite a live Steam login'
    $on = Network 'network-on'
    $live = Invoke-ServerSteamProbe -Context $ctx -Tag 'network-on' -Arguments @('probe', "`"$idFile`"", '8000')
    Check ($on -match 'suppressed=False' -and $live.ExitCode -eq 0 -and ($live.Lines -match 'PROBE status=ANSWERED') -and
        (Get-Content $status -Raw) -match 'state=ready') 'readiness and replies recover when networking returns'
    $runPid = $run.Pid
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    # 4. A killed server leaves its lock record; the next start clears it safely and runs.
    Check ((Get-Content -LiteralPath $lockFile -Raw -ErrorAction SilentlyContinue) -match "pid=$runPid\b") 'the killed server left its lock record behind'
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $prof -ExtraArguments $extra
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'readiness after the stale lock' -Seconds 180 -Condition {
        Server | Where-Object { $_ -match 'Server ready' } | Select-Object -First 1 } | Out-Null
    $stale = Server | Where-Object { $_ -match 'Cleared a stale' } | Select-Object -First 1
    $observed.staleLock = $stale
    Check ($stale -match "pid=$runPid\b") 'the next start reports and clears the stale lock of the killed server'
    Check ((Get-Content -LiteralPath $lockFile -Raw) -match "pid=$($run.Pid)\b") 'the new server holds the lock'

    # 5. A server that quits through the game's own quit releases its lock: no record is left, its status
    # says stopped, and the next start finds no stale lock.
    Send-ServerDriverCommand -Context $ctx -Command 'failquit'
    $quit = $run.Process.WaitForExit(60000)
    Start-Sleep -Seconds 1
    $statusAfterQuit = Get-Content -LiteralPath $status -Raw -ErrorAction SilentlyContinue
    $observed.cleanQuit = [ordered]@{ exited = $quit; exitCode = $(if ($quit) { $run.Process.ExitCode }); lockRecordLeft = (Test-Path -LiteralPath $lockFile); status = $statusAfterQuit }
    Check ($quit) 'the server quits through the game''s own quit'
    Check (!(Test-Path -LiteralPath $lockFile) -and $statusAfterQuit -match 'state=stopped') 'a normal quit removes the lock record and reports stopped'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run3' -ProfileDir $prof -ExtraArguments $extra
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'readiness after a normal quit' -Seconds 180 -Condition {
        Server | Where-Object { $_ -match 'Server ready' } | Select-Object -First 1 } | Out-Null
    $staleAgain = @(Server | Where-Object { $_ -match 'Cleared a stale' })
    $observed.afterCleanQuit = $staleAgain
    Check ($staleAgain.Count -eq 0) 'the start after a normal quit finds no stale lock'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
} finally {
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter } catch { Step "stop failed: $($_.Exception.Message)" } }
    if ($second -and !$second.HasExited) { Stop-Process -Id $second.Id -Force -ErrorAction SilentlyContinue }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early' `
        -AuditModes @('-noah-failure-audit') `
        -Expectations @('Log startup progress and report ready only when isolation, world, town, Noah and Steam checks pass; refuse a second server without changes; clear a killed server''s stale lock and leave none after a normal quit; close only verified prompts and pause by identity on others; the server Noah takes no hits, gold, items, supplies, doors or rooms.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
