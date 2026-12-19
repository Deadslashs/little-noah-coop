# Step 11 (S17, S21-23, S44): the server watchdog (NoahCoopLauncher.exe --watchdog) on one isolated slot session
# (slot 1 of a disposable sessions root, from the early save, with the failure audit).
#  1. The watchdog starts the server, which writes a heartbeat from its main thread.
#  2. A frozen main thread: no heartbeat for the freeze limit, so the watchdog stops it, verifies it has ended and
#     restarts it. The restart resumes from the last checkpoint.
#  3. A crash: restarted again. That restart failed soon after the last one, so it counts; once the server stays
#     stable for the stable limit, the count is reset.
#  4. Intended holds are not stalls: an unknown blocking menu pauses the server longer than the freeze limit, and
#     nothing restarts. Room loads during the runs never restart either.
#  5. A story scene that stands still: the server uses the scene's own skip only where the scene allows it. With the
#     scene's own skipping disabled, the server reports itself stuck and the watchdog restarts it.
#  6. A deliberate exit (Save & Quit) is never restarted.
#  7. Three restarts in a row that fail (another server holds the host lock) stop the watchdog, which waits for P1.
#     A first start that fails is not restarted at all.
param([string]$BuildDirectory, [string]$Launcher)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '11' -Scenario 'Watchdog' -EvidenceCategory 'v0.5.0-b-watchdog' `
    -Decisions @('S17', 'S21', 'S22', 'S23', 'S44') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_FAILURE_AUDIT = '1' }
if (!$Launcher) { $Launcher = Join-Path $BuildDirectory 'NoahCoopLauncher.exe' }
if (!(Test-Path -LiteralPath $Launcher -PathType Leaf)) { throw "Launcher not found: $Launcher" }
$serverFilter = 'Watchdog|Stuck|Story scene|Deliberate|Room checkpoint|Checkpoint|Restored|In town|Server ready|Status |blocked|Starting dungeon|unknown menu|Save & Quit|Another co-op server|stale'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ checks = @() }
$outcome = 'FAIL'
$run = $null
$dogNo = 0
$freeze = 10; $stable = 60
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what"; $observed.checks += @($what) } else { throw "FAILED: $what" } }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Since($mark) { @(Server | Select-Object -Skip $mark) }
function Dog { @(Read-ServerLogLines -Path $dogLog) }
function DogSince($mark) { @(Dog | Select-Object -Skip $mark) }
function Fields($path) { $s = @{}; foreach ($l in Get-Content -LiteralPath $path -ErrorAction SilentlyContinue) { if ($l -match '^([a-z]+)=(.*)$') { $s[$Matches[1]] = $Matches[2] } }; $s }
function DogStatus { Fields $dogStatus }
function Beat { Fields (Join-Path $prof 'NoahServer-heartbeat.txt') }
function ServerPid { [int](DogStatus).pid }
function WaitDog($what, $pattern, $seconds, $mark = 0, [switch]$AllowExit) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -PollMilliseconds 250 -AllowProcessExit:$AllowExit -Condition {
        DogSince $mark | Where-Object { $_ -match $pattern } | Select-Object -First 1 }
}
function WaitLine($what, $pattern, $seconds, $mark = 0) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -Condition {
        Since $mark | Where-Object { $_ -match $pattern } | Select-Object -First 1 }
}
function Ask([string]$text, [string]$pattern) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $script:run -Command $text -Pattern $pattern }
function Put($name, $text = '') { Set-Content -LiteralPath (Join-Path $prof $name) $text -NoNewline }
function Room { (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-room.txt') -Raw).Trim() }
function Track {
    # Every server the watchdog starts is stopped by the test's cleanup too.
    $id = ServerPid
    if ($id -and !($ctx.ActiveProcesses | Where-Object { $_.Id -eq $id })) { $p = Get-Process -Id $id -ErrorAction SilentlyContinue; if ($p) { $null = $p.Handle; [void]$ctx.ActiveProcesses.Add($p) } }
}
function StartDog([string]$Extra = '') {
    $script:dogNo++
    $tag = "dog$script:dogNo"
    foreach ($prop in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $prop.Value -PathType Leaf) { Remove-Item -LiteralPath $prop.Value -Force } }
    $dir = (New-Item -ItemType Directory -Force (Join-Path $ctx.WorkDir $tag)).FullName
    $script:dogLog = Join-Path $dir 'watchdog.log'; $script:dogStatus = Join-Path $dir 'watchdog-status.txt'
    $log = Join-Path $ctx.WorkDir "$tag-unity.log"
    $argString = "-batchmode -nographics -logFile `"$log`" -noah-sessions `"$root`" -noah-slot 1 -noah-playthrough eeee5555 -noah-seed `"$seed`" " +
        "-noah-session-template `"$template`" -noah-template $slotHash -noah-system-template $systemHash -noah-failure-audit -noah-dev-autostart -noah-scene-timeout 15 $Extra"
    $settings = Join-Path $dir 'watchdog.txt'
    @("exe=$(Join-Path $ctx.ServerDir 'LittleNoah.exe')", "dir=$($ctx.ServerDir)", "args=$argString", "profile=$prof",
      "log=$script:dogLog", "status=$script:dogStatus", "keep=$(Join-Path $dir 'kept')", "logs=$($ctx.Paths.Server);$($ctx.Paths.Mod);$($ctx.Paths.Hang)",
      "freeze=$freeze", "startup=300", "stable=$stable") | Set-Content -LiteralPath $settings -Encoding UTF8
    $proc = Start-Process -FilePath $Launcher -ArgumentList '--watchdog', "`"$settings`"" -WindowStyle Hidden -PassThru
    $null = $proc.Handle
    $script:run = [pscustomobject]@{ Tag = $tag; Role = 'watchdog'; Pid = $proc.Id; Process = $proc
        Arguments = (Format-ServerEvidenceText -Context $ctx -Text $argString); UnityLogPath = $log
        StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null; PeakWorkingSetMB = 0.0
        CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
    [void]$ctx.StartupOrder.Add("$tag`:watchdog"); [void]$ctx.Processes.Add($script:run); [void]$ctx.ActiveProcesses.Add($proc)
    Step "$tag watchdog started, pid $($proc.Id)"
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description 'the watchdog''s first server' -Seconds 30 -AllowProcessExit -Condition { if ((DogStatus).pid) { $true } })
    Track
}
# Keeps the watchdog's log, its status and the failed runs' logs it kept, then the current server's logs.
function Collect {
    $tag = $script:run.Tag
    $dir = Split-Path $dogLog
    if (!$script:run.Process.HasExited) { Set-Content -LiteralPath (Join-Path $dir 'NoahWatchdog.stop') '' ; [void]$script:run.Process.WaitForExit(10000) }
    foreach ($f in @($dogLog, $dogStatus) + @(Get-ChildItem -LiteralPath (Join-Path $dir 'kept') -File -ErrorAction SilentlyContinue | ForEach-Object FullName)) {
        if (Test-Path -LiteralPath $f) {
            $name = if ($f -like '*\kept\*') { "$tag-kept-$(Split-Path $f -Leaf)" } else { "$tag-$(Split-Path $f -Leaf)" }
            $clean = @(Get-Content -LiteralPath $f | ForEach-Object { Format-ServerEvidenceText -Context $ctx -Text $_ })
            Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir $name) -Value $clean -Encoding UTF8
            if ($name -like '*-kept-*LogOutput.log') {
                $errs = @($clean | Where-Object { $_ -match 'Exception:|\[Error\s*:' -and $_ -notmatch 'co-op server is already running' })
                Step "$name mod log errors: $($errs.Count)"
                $ctx.ModErrorCount += $errs.Count
            }
        }
    }
    $id = ServerPid
    $p = if ($id) { Get-Process -Id $id -ErrorAction SilentlyContinue }
    $rec = [pscustomobject]@{ Tag = "$tag-last"; Role = 'server'; Pid = $id; Process = $(if ($p) { $p } else { $script:run.Process })
        Arguments = $script:run.Arguments; UnityLogPath = $script:run.UnityLogPath; StartedUtc = $null; StoppedUtc = $null; ExitCode = $null
        PeakWorkingSetMB = 0.0; CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $rec -ServerFilter $serverFilter
    $script:run.Stopped = $true
}
function Starts { @(Dog | Where-Object { $_ -match 'server started, pid' }).Count }

$root = Join-Path $ctx.WorkDir 'sessions'
$template = (New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'template')).FullName
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') $template
$seedDir = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'seed-early')
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav') $seedDir
$seed = Join-Path $seedDir 'SaveData00.sav'
(Get-Item $seed).IsReadOnly = $true
$slotHash = (Get-FileHash (Join-Path $template 'SaveData00.sav')).Hash
$systemHash = (Get-FileHash (Join-Path $template 'SystemSave.sav')).Hash
$store = Join-Path $ctx.ServerDir 'BepInEx\config\NoahCoop-playthroughs.txt'
$storeBackup = Join-Path $ctx.WorkDir 'playthroughs-before.txt'
$storeExisted = Test-Path -LiteralPath $store -PathType Leaf
if ($storeExisted) { Copy-Item -LiteralPath $store -Destination $storeBackup }
$prof = Join-Path $root 'slot-1\current'
$lock = $null

try {
    # 1. The watchdog starts the server, which writes a heartbeat from its main thread.
    StartDog
    [void](WaitLine 'the first room checkpoint' 'Room checkpoint: stg_' 240)
    $b1 = Beat; Start-Sleep -Seconds 3; $b2 = Beat
    Check ([int]$b2.pid -eq (ServerPid) -and [long]$b2.frame -gt [long]$b1.frame -and $b2.stuck -eq 'none' -and (DogStatus).state -eq 'watching') 'the watchdog starts the server, and its heartbeat advances from the main thread'

    # 2. A frozen main thread.
    $first = ServerPid; $room = Room; $d = (Dog).Count
    Send-ServerDriverCommand -Context $ctx -Command 'failstall 15000'
    $froze = WaitDog 'the freeze to be noticed' 'froze: no heartbeat for' 60 $d
    [void](WaitDog 'the restart' 'Restart 1 ' 30 $d)
    Track
    [void](WaitLine 'the restarted server''s checkpoint check' 'Checkpoint verified at startup|Restored ' 240)
    [void](WaitDog 'the restarted server ready' 'Server reached ' 240 $d)
    $kept = Join-Path (Split-Path $dogLog) 'kept\run1-NoahCoop-hang.log'
    $secs = if ($froze -match 'no heartbeat for (\d+) s') { [int]$Matches[1] } else { -1 }
    Check ($secs -ge $freeze -and $secs -le $freeze + 3 -and (DogSince $d) -match 'Stopped the server process' -and (DogSince $d) -match 'The old server has ended' -and
        (ServerPid) -ne $first -and !(Get-Process -Id $first -ErrorAction SilentlyContinue) -and (Since 0) -match 'Checkpoint verified at startup' -and
        (Test-Path -LiteralPath $kept) -and (Get-Content -LiteralPath $kept -Raw) -match 'HANG') "a frozen main thread is stopped after $secs s without a heartbeat, verified ended and restarted from its last checkpoint (the frozen run's logs kept)"
    $observed.freeze = [ordered]@{ noticed = $froze; roomBefore = $room }

    # 3. A crash, soon after that restart: it counts as a failed restart, and stability resets the count.
    [void](WaitLine 'a room checkpoint after the restart' 'Room checkpoint: stg_' 240)
    $second = ServerPid; $d = (Dog).Count
    Stop-Process -Id $second -Force
    [void](WaitDog 'the crash to be noticed' 'exited unexpectedly' 30 $d)
    [void](WaitDog 'the second restart' 'Restart 2 \(failed restarts in a row: 1\)' 30 $d)
    Track
    [void](WaitDog 'the server ready again' 'Server reached ' 240 $d)
    Check ((ServerPid) -ne $second -and (DogStatus).failed -eq '1') 'a crash is restarted, and as it came soon after the last restart, that restart counts as failed'
    $d2 = (Dog).Count
    [void](WaitDog 'the count reset' 'Stable for .* failed-restart count \(1\) is reset' ($stable + 60) $d2)
    Check ((DogStatus).failed -eq '0') "after $stable s stable, the failed-restart count is reset"

    # 4. An unknown blocking menu is an intended hold: no restart however long it lasts.
    [void](WaitLine 'a room checkpoint' 'Room checkpoint: stg_' 240)
    $d = (Dog).Count; $p = ServerPid
    [void](Ask 'failmenu unknown' 'failmenu: reserved SystemMenu')
    Start-Sleep -Seconds 2
    [void](Ask 'faildialog open UNVERIFIED_TEST_PROMPT' 'faildialog: opened DialogMenu')
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the pause' -Seconds 30 -Condition { if ((Beat).state -eq 'paused') { $true } })
    Start-Sleep -Seconds ($freeze * 2)
    $pausedBeat = Beat
    [void](Ask 'faildialog close' 'faildialog close: ')
    [void](Ask 'failmenu close' 'failmenu close: ')
    Check ((ServerPid) -eq $p -and !((DogSince $d) -match 'Restart |froze|stuck') -and $pausedBeat.state -eq 'paused' -and (DogSince $d) -match 'Server state: paused') "an unknown blocking menu held the server paused for $($freeze * 2) s with its heartbeat going: no restart"

    # 5. A story scene that stands still. First as the game's scene is: its own skip is used only if the scene allows it.
    $m = (Server).Count; $d = (Dog).Count; $p = ServerPid
    [void](Ask 'failstory hold' 'failstory: hold=True noskip=False')
    [void](Ask 'endrun giveup' 'endrun: ')
    $look = WaitLine 'the scene check' 'Story scene in .* stood still' 120 $m
    $allowed = $look -match 'using its own skip'
    $observed.sceneSkipFlags = $look
    if ($allowed) {
        [void](WaitLine 'the scene to end' 'Story scene in .* passed in .*then the scene.s own skip' 45 $m)
        Check ((ServerPid) -eq $p -and !((DogSince $d) -match 'Restart ') -and $look -match 'disabled False, enabled True, temporarily disabled False') 'a story scene that stood still and allows skipping ends with its own skip, with no restart'
    } else {
        [void](WaitDog 'the restart' 'reported itself stuck: story scene' 60 $d)
        Check ($look -match 'does not allow skipping') 'a story scene that stood still and does not allow skipping is not skipped'
        [void](WaitDog 'the server ready again' 'Server reached ' 240 $d); Track
    }
    [void](Ask 'failstory off' 'failstory: hold=False')
    # Then with the scene's own skipping disabled.
    [void](WaitLine 'the next run' 'Room checkpoint: stg_' 240 $m)
    $m = (Server).Count; $d = (Dog).Count; $p = ServerPid
    [void](Ask 'failstory hold noskip' 'failstory: hold=True noskip=True')
    [void](Ask 'endrun giveup' 'endrun: ')
    $look = WaitLine 'the scene check' 'Story scene in .* stood still' 120 $m
    [void](WaitDog 'the stuck restart' 'reported itself stuck: story scene .* does not allow skipping' 30 $d)
    [void](WaitDog 'the restart' 'Restart \d+ ' 30 $d)
    Track
    [void](WaitDog 'the server ready again' 'Server reached ' 240 $d)
    Check ($look -match 'temporarily disabled True' -and $look -match 'the scene does not allow skipping' -and !((Since $m) -match 'Story scene: showed its own skip button') -and (ServerPid) -ne $p) 'a scene whose own skipping is disabled is never skipped: the server reports itself stuck and the watchdog restarts it'
    $observed.noSkip = $look

    # 6. Save & Quit is a deliberate exit: never restarted.
    [void](WaitLine 'a room checkpoint' 'Room checkpoint: stg_' 240)
    Start-Sleep -Seconds 3
    $d = (Dog).Count; $p = ServerPid; $n = Starts
    Put 'NoahServer.suspend'
    [void](WaitDog 'the deliberate exit' 'ended deliberately' 120 $d -AllowExit)
    [void]$run.Process.WaitForExit(10000)
    Check ($run.Process.HasExited -and $run.Process.ExitCode -eq 0 -and (DogStatus).state -eq 'finished' -and (DogSince $d) -match 'ended deliberately \(suspended: Save & Quit by P1\): no restart' -and
        (Starts) -eq $n -and !(Get-Process -Id $p -ErrorAction SilentlyContinue)) 'Save & Quit is a deliberate exit: the watchdog ends without a restart'
    $all = Dog
    $expected = if ($allowed) { 3 } else { 4 }
    Check (@($all -match 'Restart \d+ ').Count -eq $expected -and @($all -match ' froze: ').Count -eq 1 -and @($all -match 'exited unexpectedly').Count -eq 1 -and
        @($all -match 'reported itself stuck').Count -eq $expected - 2) "over these runs, their room loads and town arrivals, only the $expected injected failures restarted the server"
    Collect

    # 7. Three restarts in a row that fail: another server holds the host lock.
    StartDog
    [void](WaitDog 'the server ready' 'Server reached ' 240)
    [void](WaitLine 'a room checkpoint' 'Room checkpoint: stg_' 240)
    $d = (Dog).Count; $p = ServerPid
    $lock = New-Object System.Threading.Mutex($false, 'Global\NoahCoopServer')
    Stop-Process -Id $p -Force
    $got = $false; $until = (Get-Date).AddSeconds(15)
    while (!$got -and (Get-Date) -lt $until) { try { $got = $lock.WaitOne(10) } catch [System.Threading.AbandonedMutexException] { $got = $true } }
    if (!$got) { throw 'the test could not take the host lock after the crash' }
    Step 'the test holds the host lock, as another server would'
    [void](WaitDog 'the watchdog to give up' 'restarts in a row failed' 180 $d -AllowExit)
    [void]$run.Process.WaitForExit(10000)
    $since = DogSince $d
    Check ($run.Process.HasExited -and $run.Process.ExitCode -eq 3 -and (DogStatus).state -eq 'gave-up' -and @($since | Where-Object { $_ -match 'server started, pid' }).Count -eq 3 -and
        ($since -match 'Restart 3 \(failed restarts in a row: 2\)') -and ($since -match 'exited unexpectedly \(code 3\)')) 'three restarts in a row that fail (the host lock is taken) stop the watchdog, which waits for P1, after exactly three'
    Collect
    StartDog
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the first start to fail' -Seconds 60 -AllowProcessExit -Condition { if ($run.Process.HasExited) { $true } })
    Check ($run.Process.ExitCode -eq 1 -and (DogStatus).state -eq 'startup-failed' -and (Starts) -eq 1 -and (Dog) -match 'first start failed before hosting began: no automatic restart') 'a first start that fails is not restarted'
    Collect
    $lock.ReleaseMutex(); $lock.Dispose(); $lock = $null
    Step 'the test released the host lock'

    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { Collect } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    if ($lock) { try { $lock.ReleaseMutex() } catch { }; $lock.Dispose() }
    if ($storeExisted) { Copy-Item -LiteralPath $storeBackup -Destination $store -Force } elseif (Test-Path $store) { Remove-Item -LiteralPath $store -Force }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'slot-session' -SourceSave 'early' `
        -AuditModes @('-noah-failure-audit') `
        -Expectations @('The watchdog restarts a frozen or crashed server and one that reports itself stuck, from its last checkpoint, after verifying the old process ended; intended holds are not restarted; a story scene is skipped only where the scene allows it; deliberate exits are never restarted; three failed restarts in a row stop it; a failed first start is not restarted.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
