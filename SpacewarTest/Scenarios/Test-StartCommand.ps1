# Step 08 (S02, S04, S10): runs start on command.
# Normal hosting (no -noah-dev-autostart) with the test driver loaded. A command (NoahServer.start in the server's
# profile) counts only while the status says the server waits in town for it; in every other state it is
# discarded, and a command that cannot be removed blocks starts until it is.
#  Part A, a direct isolated profile with the failure audit (network and menu controls): commands during startup,
#  without networking, during a blocking menu, from test automation, repeated, and during the return to town;
#  three runs; then a restart suspended in a dungeon with a locked stale command.
#  Part B, the hosting path (slot session from P1's ID store): a command while waiting for P1's save, one run,
#  and a restart that resumes the suspended dungeon without a new command.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '08' -Scenario 'StartCommand' -EvidenceCategory 'v0.5.0-b-start' `
    -Decisions @('S02', 'S04', 'S10') -WorkPrefix 'failure' -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_FAILURE_AUDIT = '1' }

$serverFilter = 'Server mode|start command|Start command|Refused a dungeon|Starting dungeon|Status |Server ready|In town|Room checkpoint: |Seeded|Validated|Initialization|Dungeon chosen|seed restored|Resuming|session|waiting|Left out|archiv|removed|locked'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ checks = @() }
$outcome = 'FAIL'
$run = $null
$lock = $null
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
function StatusText { if (Test-Path -LiteralPath $script:status) { Get-Content -LiteralPath $script:status -Raw } else { '' } }
function WaitWaiting($seconds = 90) {
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the waiting status' -Seconds $seconds -Condition {
        (StatusText) -match "state=ready\s+step=Ready: waiting in town for P1's start command" })
}
function Command { Set-Content -LiteralPath $script:startFile '' }
function Driver($cmd, $pattern) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command $cmd -Pattern $pattern }
function Ignored($what, $mark, $reason) {
    # The server may meet the file while it is still being written; it then retries the removal a second later.
    $line = WaitLine "the discarded command ($what)" 'Start command ignored' 20 $mark
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "the command removed ($what)" -Seconds 10 -Condition { !(Test-Path -LiteralPath $script:startFile) })
    $why = [regex]::Match($line, 'ignored:? \(?(.*?)(\)? but it cannot|\. Give it)').Groups[1].Value
    Check ($why -match $reason) "a command $what is discarded ($why)"
    return $line
}
function EndRun {
    $m = (Server).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    # The game opens its results screen; the server pauses on it as a menu it does not handle yet (S17; ending a run
    # is step 10). The driver presses it the way P1 would, until the server is back in town.
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the return to town' -Seconds 180 -PollMilliseconds 2500 -Condition {
        $hit = Since (Server) $m | Where-Object { $_ -cmatch 'Z In town \(' } | Select-Object -First 1
        if ($hit) { return $hit }
        [void](Driver 'resultclick' 'resultclick: '); $null })
}
function RunOnce($n) {
    $m = (Server).Count
    Command
    $line = WaitLine "run $n" 'Starting dungeon' 30 $m
    [void](WaitLine "run $n's first room" 'Room checkpoint: ' 90 $m)
    $seedN = [regex]::Match($line, '\(seed (\d+)\)').Groups[1].Value
    $room = (Get-Content -LiteralPath (Join-Path $script:prof 'NoahServer-room.txt') -Raw).Split(' ')
    Check ($line -match "on P1's start command" -and $room[2] -eq $seedN) "run $n starts on a command and its first room is checkpointed with its own seed ($seedN)"
    return $seedN
}

try {
    # ================= Part A: direct isolated profile, failure audit =================
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $seedDir = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'host') -Force).FullName
    $seed = Join-Path $seedDir 'SaveData00.sav'
    Copy-Item -LiteralPath (Join-Path $ctx.Root 'SpacewarTest\FreshSave\SaveData00.sav') -Destination $seed
    $status = Join-Path $prof 'NoahServer-status.txt'
    $startFile = Join-Path $prof 'NoahServer.start'

    # A1. A command during startup, before the world is ready.
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'host' -ProfileDir $prof -SeedFile $seed -ExtraArguments '-noah-failure-audit' -NormalHosting
    [void](WaitLine 'normal hosting mode' 'Server mode\.' 60)
    Check ((Server | Where-Object { $_ -match 'Server mode\.' }) -match "runs start only on P1's start command \(S02\)") 'the server runs as normal hosting'
    [void](WaitLine 'startup to load the world' "Startup: (Opening the server's save slot|Loading the server's world)" 120)
    Command
    [void](Ignored 'during startup' 0 'has not reached town yet|not ready')

    # A2. Ready in town, it waits.
    WaitWaiting 240
    Start-Sleep -Seconds 20
    Check ((Entries) -eq 0 -and !((Server) -match 'Starting dungeon')) 'ready in town, no run starts without a command (20 s)'

    # A3. Networking unavailable.
    $mark = (Server).Count
    [void](Driver 'failsteam network-off' 'failsteam: ')
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'networking unavailable' -Seconds 15 -Condition { (StatusText) -match 'state=unavailable\s+step=Waiting for Steam networking' })
    Command
    $observed.network = Ignored 'without networking' $mark 'not ready \(unavailable: Waiting for Steam networking\)'
    [void](Driver 'failsteam network-on' 'failsteam: ')
    WaitWaiting
    Start-Sleep -Seconds 10
    Check ((Entries) -eq 0) 'after networking returns, no run starts'

    # A4. A blocking menu, while it is identified and while it holds play.
    $mark = (Server).Count
    [void](Driver 'failmenu unknown' 'failmenu: reserved SystemMenu')
    Start-Sleep -Milliseconds 300
    Command
    $observed.menu = Ignored 'while a blocking menu opens' $mark 'not ready|menu the server does not know|not waiting in town'
    [void](WaitLine 'the pause' 'menu the server does not know is open' 20 $mark)
    $mark = (Server).Count
    Command
    [void](Ignored 'while a blocking menu holds play' $mark 'menu the server does not know is open')
    [void](Driver 'failmenu close' 'failmenu close: ')
    WaitWaiting
    Start-Sleep -Seconds 10
    Check ((Entries) -eq 0) 'after the menu closes, no run starts'

    # A5. Test automation.
    $mark = (Server).Count
    $try = Driver 'tryentry' 'tryentry: '
    $refused = WaitLine 'the refused start' 'Refused a dungeon start that P1 did not command' 20 $mark
    Start-Sleep -Seconds 4
    Check ($refused -and (Entries) -eq 0) 'a dungeon start from the test driver is refused'

    # A6. Repeated commands start exactly one run.
    $mark = (Server).Count
    for ($i = 0; $i -lt 6; $i++) { Command; Start-Sleep -Milliseconds 200 }
    $line1 = WaitLine 'run 1' 'Starting dungeon' 30 $mark
    [void](WaitLine 'run 1''s first room' 'Room checkpoint: ' 90 $mark)
    Start-Sleep -Seconds 3
    $seed1 = [regex]::Match($line1, '\(seed (\d+)\)').Groups[1].Value
    $room = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-room.txt') -Raw).Split(' ')
    Check ((Entries) -eq 1 -and @((Since (Server) $mark) -match 'Starting dungeon').Count -eq 1 -and !(Test-Path -LiteralPath $startFile) -and $room[2] -eq $seed1) "six rapid commands start exactly one run, checkpointed with its seed ($seed1)"
    $observed.repeatDiscards = @((Since (Server) $mark) -match 'Start command ignored').Count

    # A7. A command during the run, then during the return to town.
    $mark = (Server).Count
    Command
    [void](Ignored 'during a run' $mark 'a run is in progress')
    $mark = (Server).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    Start-Sleep -Milliseconds 400
    Command
    $observed.returning = Ignored 'while the run ends' $mark '.'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the return to town' -Seconds 180 -PollMilliseconds 2500 -Condition {
        $hit = Since (Server) $mark | Where-Object { $_ -cmatch 'Z In town \(' } | Select-Object -First 1
        if ($hit) { return $hit }
        [void](Driver 'resultclick' 'resultclick: '); $null })
    Check (!((Since (Server) $mark) -match 'Seeded from|Server mode\.') -and !$run.Process.HasExited) 'back in town in the same process and world'
    WaitWaiting
    Start-Sleep -Seconds 35
    Check ((Entries) -eq 1) 'back in town, no run starts without a new command (35 s)'

    # A8. Two more runs: three runs, three commands, three seeds; routes checked before each.
    $seed2 = RunOnce 2
    EndRun
    WaitWaiting
    $seed3 = RunOnce 3
    Check ((Entries) -eq 3 -and @($seed1, $seed2, $seed3 | Select-Object -Unique).Count -eq 3) 'three runs from three commands, each with its own seed'
    Check (@((Server) -match 'Dungeon chosen:').Count -eq 3) 'the open routes were checked again before each run'

    # A9. Stopped during run 3, restarted with a locked command left in the profile: the suspended dungeon resumes
    # without a command and nothing starts a new run.
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    Set-Content -LiteralPath $startFile 'left over'
    $lock = [IO.File]::Open($startFile, 'Open', 'Read', 'None')
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'resume' -ProfileDir $prof -SeedFile $seed -ExtraArguments '-noah-failure-audit' -NormalHosting
    $locked = WaitLine 'the locked command' 'cannot be removed' 60
    $restored = WaitLine 'the dungeon seed from the checkpoint' 'Dungeon seed restored from the room checkpoint' 240
    [void](WaitLine 'readiness' 'Server ready' 120)
    Start-Sleep -Seconds 4
    $l = Server
    Check ($locked -match 'left in the profile before this server started' -and $restored -match " $seed3$") "the suspended run resumed with its seed ($seed3) while the locked command was refused"
    Check (!($l -match 'Refused a dungeon start|Starting dungeon')) 'the native load into the dungeon was not refused and no new run started'
    $lock.Dispose(); $lock = $null
    $gone = WaitLine 'the unlocked command to be discarded' 'could not be removed is now discarded' 20
    Start-Sleep -Seconds 4
    Check ($gone -and !(Test-Path -LiteralPath $startFile) -and !((Server) -match 'Starting dungeon')) 'once unlocked, the old command is discarded and starts nothing'

    # A10. A locked command that someone else removes stops blocking: the next command starts exactly one run.
    $mark = (Server).Count
    $lock = [IO.File]::Open($startFile, 'CreateNew', 'ReadWrite', 'None')
    $held = WaitLine 'the locked command during the run' 'cannot be removed' 20 $mark
    $lock.Dispose(); $lock = $null; [IO.File]::Delete($startFile)
    $cleared = WaitLine 'the removed command to stop blocking' 'could not be removed is gone' 20 $mark
    Check ($held -match 'a run is in progress' -and !((Since (Server) $mark) -match 'now discarded')) 'a locked command that someone else removes stops blocking'
    EndRun
    WaitWaiting
    $before = Entries
    $seed4 = RunOnce 4
    Start-Sleep -Seconds 3
    Check ((Entries) -eq $before + 1) 'after that, one command starts exactly one run'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    # ================= Part B: the hosting path (slot session from P1's ID store) =================
    $root = Join-Path $ctx.WorkDir 'sessions'
    $template = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'template')
    Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') $template
    $p1Dir = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'p1-saves')
    $p1Seed = Join-Path $p1Dir 'SaveData00.sav'
    $store = Join-Path $ctx.WorkDir 'p1-playthroughs.txt'
    $hostArgs = "-noah-sessions `"$root`" -noah-slot 1 -noah-seed `"$p1Seed`" -noah-playthrough-store `"$store`" -noah-session-template `"$template`" " +
        "-noah-template $((Get-FileHash (Join-Path $template 'SaveData00.sav')).Hash) -noah-system-template $((Get-FileHash (Join-Path $template 'SystemSave.sav')).Hash)"
    function StartHosting($tag, [string]$extra = '') {
        foreach ($p in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $p.Value -PathType Leaf) { Remove-Item -LiteralPath $p.Value -Force } }
        $log = Join-Path $ctx.WorkDir "$tag-unity.log"
        $a = "-batchmode -nographics -logFile `"$log`" $hostArgs $extra"
        $proc = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $a
        $null = $proc.Handle
        $rec = [pscustomobject]@{ Tag = $tag; Role = 'server'; Pid = $proc.Id; Process = $proc; Arguments = (Format-ServerEvidenceText -Context $ctx -Text $a)
            UnityLogPath = $log; StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null; PeakWorkingSetMB = 0.0
            CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
        [void]$ctx.StartupOrder.Add("$tag`:server"); [void]$ctx.Processes.Add($rec); [void]$ctx.ActiveProcesses.Add($proc)
        Step "$tag server started (hosting path, normal hosting), pid $($proc.Id)"
        return $rec
    }
    $waiting = Join-Path $root 'slot-1\waiting'
    $current = Join-Path $root 'slot-1\current'

    # B1. A command while the server waits for P1's save, held locked across the move to the session.
    $run = StartHosting 'hosting'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'waiting for P1' -Seconds 120 -Condition { (Get-Content (Join-Path $waiting 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue) -match 'state=waiting' })
    $status = Join-Path $waiting 'NoahServer-status.txt'; $startFile = Join-Path $waiting 'NoahServer.start'
    $lock = [IO.File]::Open($startFile, 'CreateNew', 'ReadWrite', 'None')
    $held = WaitLine 'the locked command while waiting' 'cannot be removed' 20
    Check ($held -match 'waiting for P1''s save') 'a locked command while waiting for P1''s save is refused and blocks starts'

    # B2. P1's save and ID appear; the session is created; it waits for a command.
    Copy-Item -LiteralPath (Join-Path $ctx.Root 'SpacewarTest\FreshSave\SaveData00.sav') -Destination $p1Seed
    $dirKey = ([IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($p1Dir))).ToUpperInvariant()
    Set-Content -LiteralPath $store "$dirKey|1`t$([guid]::NewGuid().ToString('N'))`t$([DateTimeOffset]::UtcNow.ToString('O'))"
    $moved = WaitLine 'the move to the session' 'stays in the waiting profile' 240
    $status = Join-Path $current 'NoahServer-status.txt'; $startFile = Join-Path $current 'NoahServer.start'; $prof = $current
    WaitWaiting 240
    Check ($moved -and (Test-Path -LiteralPath (Join-Path $waiting 'NoahServer.start'))) 'after the move to the session the locked command stays unread in the waiting profile and no longer blocks'
    $lock.Dispose(); $lock = $null
    Start-Sleep -Seconds 15
    Check ((Entries) -eq 0 -and (Server) -match 'New slot 1 session') 'on the hosting path, the new session waits in town without a command'
    $seedB = RunOnce 'B'

    # B3. Stopped in the dungeon and restarted the way Host Co-op starts it: the session resumes its room.
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $run = StartHosting 'hosting-resume'
    [void](WaitLine 'the resumed session to be ready' 'Server ready' 300)
    Start-Sleep -Seconds 4
    $l = Server
    Check ($l -match 'Resuming slot 1 session' -and ($l -match "Dungeon seed restored from the room checkpoint: $seedB") -and !($l -match 'Refused a dungeon start|Starting dungeon')) "on the hosting path, the suspended dungeon resumes with its seed ($seedB) and no new run starts"
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    # B4. A session archived with a start command in it, then restored: the command is left out.
    Set-Content -LiteralPath (Join-Path $current 'NoahServer.start') 'archived'
    $run = StartHosting 'hosting-fresh' '-noah-fresh-session'
    [void](WaitLine 'the fresh session' 'Server ready' 300)
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $arch = Get-ChildItem -LiteralPath (Join-Path $root 'slot-1\archive') -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'current\NoahServer.start') } | Select-Object -First 1
    Check ($arch) 'a fresh session archived the session together with its start command'
    $run = StartHosting 'hosting-restore' "-noah-restore-archive $($arch.Name)"
    [void](WaitLine 'the restored session' 'Server ready' 300)
    Start-Sleep -Seconds 6
    $l = Server
    Check ($l -match 'Left out a start command found in the archive' -and $l -match 'Restoring matching archived playthrough' -and
        $l -match "Dungeon seed restored from the room checkpoint: $seedB" -and !($l -match 'Starting dungeon|Refused a dungeon start|Start command ignored') -and
        !(Test-Path -LiteralPath (Join-Path $current 'NoahServer.start')) -and (Test-Path -LiteralPath (Join-Path $arch.FullName 'current\NoahServer.start'))) 'restoring that archive leaves the command out; the run resumes and nothing starts'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    if ($lock) { $lock.Dispose() }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated+slot-session' -SourceSave 'early+fresh seed' `
        -AuditModes @('-noah-failure-audit', '-noah-playthrough-store') `
        -Expectations @('Normal hosting waits in town until P1''s start command and counts a command only while its status says so; commands during startup, without networking, during a blocking menu, during a run, while a run ends, while waiting for P1''s save, repeated, or left locked are discarded and never start a later run; test automation cannot start a run; three runs need three commands; a suspended dungeon resumes under normal hosting without a command.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
