# Step 07 (S18-19): wait for P1's valid save.
# A server starts for a slot whose save does not exist yet, as when P1 has just started a new file. It must wait,
# stay unready and change nothing. Meanwhile a real second game copy (SpacewarTest\Dual\Host, its own disposable
# save folder and ID store) plays a new file: the game's opening scenes are advanced with the confirm button, and
# the tutorial is ended the game's own way (EndDungeonTarget(Tutorial), the action its last tutorial trigger
# runs) because the QA bot cannot play the tutorial rooms. When the game writes P1's first save, the same server
# process must select the slot session and initialize from it. Then two negative cases: a save put back into the
# introduction phase keeps a waiting server waiting, and seeds no world when given directly.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '07' -Scenario 'HostIntroduction' -EvidenceCategory 'v0.5.0-b-introduction' `
    -Decisions @('S18', 'S19') -WorkPrefix 'intro' -BuildDirectory $BuildDirectory

$serverFilter = 'Slot \d session|session|Session|New slot|waiting|Waiting|introduction|playthrough ID|moved|Save path|Seeded|Initialization|Server ready|Status|Startup:|declined|Steam:|blocked|Tutorials marked'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ checks = @() }
$outcome = 'FAIL'
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what"; $observed.checks += @($what) } else { throw "FAILED: $what" } }
function Text($path) { if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path -Raw } else { '' } }
function Tree($dir) {
    if (!(Test-Path -LiteralPath $dir)) { return '(none)' }
    (Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($dir.Length)) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join '; '
}

# Disposable sessions root and the isolated template (the early save), as in Test-SlotSessions.
$root = Join-Path $ctx.WorkDir 'sessions'
$template = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'template')
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') $template
$slotHash = (Get-FileHash (Join-Path $template 'SaveData00.sav')).Hash
$systemHash = (Get-FileHash (Join-Path $template 'SystemSave.sav')).Hash

# P1's game: the Dual Host copy with this build, a new empty save folder and its own playthrough ID store.
$hostDir = Join-Path $ctx.Root 'SpacewarTest\Dual\Host'
$session = [guid]::NewGuid().ToString('N')
$p1Saves = Join-Path $hostDir "TestSaves\$session"
$seed = Join-Path $p1Saves 'SaveData00.sav'
$store = Join-Path $hostDir 'BepInEx\config\NoahCoop-playthroughs.txt'
$storeBackup = Join-Path $ctx.WorkDir 'host-playthroughs-before.txt'
$storeExisted = Test-Path -LiteralPath $store -PathType Leaf
if ($storeExisted) { Copy-Item -LiteralPath $store -Destination $storeBackup }
$plugins = @((Join-Path $hostDir 'BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll'), (Join-Path $hostDir 'BepInEx\plugins\NoahCoop\NoahCoop.dll'))
$hostPhase = Join-Path $hostDir 'BepInEx\NoahCoop-phase.log'
$hostTrace = Join-Path $hostDir 'SpacewarTest\GameDriver\trace.log'
$hostCommand = Join-Path $hostDir 'SpacewarTest\GameDriver\command.txt'
$p1 = $null
function P1Cmd($a) { Set-Content -LiteralPath $hostCommand $a -NoNewline }
function P1Phase { Get-Content -LiteralPath $hostPhase -ErrorAction SilentlyContinue }
function P1Trace { Get-Content -LiteralPath $hostTrace -ErrorAction SilentlyContinue }
function WaitFor($what, $seconds, [scriptblock]$condition, [scriptblock]$each) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { if ($each) { & $each }; $r = & $condition; if ($r) { return $r }; Start-Sleep -Milliseconds 800 }
    throw "FAILED: timed out waiting for $what"
}

function Start-Run($tag, [string]$arguments) {
    foreach ($prop in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $prop.Value -PathType Leaf) { Remove-Item -LiteralPath $prop.Value -Force } }
    $log = Join-Path $ctx.WorkDir "$tag-unity.log"
    $argString = "-batchmode -nographics -logFile `"$log`" $arguments"
    $proc = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $argString
    $null = $proc.Handle
    $record = [pscustomobject]@{ Tag = $tag; Role = 'server'; Pid = $proc.Id; Process = $proc
        Arguments = (Format-ServerEvidenceText -Context $ctx -Text $argString); UnityLogPath = $log
        StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null; PeakWorkingSetMB = 0.0
        CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
    [void]$ctx.StartupOrder.Add("$tag`:server"); [void]$ctx.Processes.Add($record); [void]$ctx.ActiveProcesses.Add($proc)
    Step "$tag server started, pid $($proc.Id)"
    return $record
}
function SessionArgs($slot, $seedPath, [string]$extra) {
    "-noah-sessions `"$root`" -noah-slot $slot -noah-seed `"$seedPath`" -noah-session-template `"$template`" " +
    "-noah-template $slotHash -noah-system-template $systemHash $extra"
}
function ServerLog { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function WaitServer($run, $what, $seconds, [scriptblock]$condition) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description $what -Seconds $seconds -Condition $condition
}

$collected = $false
try {
    [void](Build-ServerSteamProbe -Context $ctx)

    # ---- 1. The server starts while P1's slot has no save ----
    $slot1 = Join-Path $root 'slot-1'
    $waiting = Join-Path $slot1 'waiting'
    $run = Start-Run 'wait1' (SessionArgs 1 $seed "-noah-playthrough-store `"$store`"")
    [void](WaitServer $run 'the server to wait for P1' 120 {
        $l = ServerLog; if ($l -match 'Initialization blocked:|Slot selection stopped:') { throw ($l | Select-Object -Last 4 | Out-String) }
        (Text (Join-Path $waiting 'NoahServer-status.txt')) -match 'state=waiting' -and $l -match 'Steam: logged on' })
    Start-Sleep -Seconds 6
    $l = ServerLog
    Check ($l -match "P1's slot 1 has no save yet: waiting for P1 to finish the introduction") 'the server explains that P1''s slot has no save yet'
    Check ((Text (Join-Path $waiting 'NoahServer-status.txt')) -match 'step=Waiting for P1 to finish the introduction') 'its status says it is waiting for P1 to finish the introduction'
    Check (!(Test-Path (Join-Path $slot1 'current')) -and !(Test-Path (Join-Path $slot1 'session.txt')) -and !(Test-Path (Join-Path $slot1 'archive'))) 'no slot session, record or archive is created while waiting'
    Check (!($l -match 'Title: start|Load menu|Seeded from|Server ready')) 'the server does not load a world while waiting'
    $idFile = Join-Path $waiting 'NoahServer-steam.txt'
    $early = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-waiting' -Arguments @('probe', "`"$idFile`"", '6000', 'expect-no-answer') -TimeoutSeconds 30
    $declined = WaitServer $run 'the waiting server to decline the hello' 20 { ServerLog | Where-Object { $_ -match 'declined: the server is not ready' } | Select-Object -First 1 }
    Check (!($early.Lines -match 'PROBE status=ANSWERED') -and $declined) 'a hello while waiting is declined'
    $observed.waitingDecline = $declined

    # ---- 2. P1 starts a new file and plays the introduction in a separate game ----
    foreach ($p in $plugins) { Copy-Item -LiteralPath $p -Destination "$p.step07bak" -Force }
    Copy-Item -LiteralPath $(if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahTestDriver.dll' } else { Join-Path $ctx.Root 'SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll' }) -Destination $plugins[0] -Force
    Copy-Item -LiteralPath $(if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahCoop.dll' } else { Join-Path $ctx.Root 'NoahCoop\bin\Release\net6.0\NoahCoop.dll' }) -Destination $plugins[1] -Force
    foreach ($f in $hostPhase, $hostTrace, $hostCommand) { Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue }
    $envs = @{ NOAH_SESSION = $session; NOAH_PORT = [string](Get-Random -Minimum 31000 -Maximum 46000); NOAH_QA_INPUT = '1'
        NOAH_NATIVE_INTRO = '1'; NOAH_BRIDGE = '0'; NOAH_GOD = '0'; NOAH_DUAL = 'Host'; SteamAppId = '1883260'; SteamGameId = '1883260' }
    # Set only for P1's game; the servers keep the values the test context gave them (SteamAppId among them).
    $saved = @{}; foreach ($k in $envs.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); Set-Item "Env:$k" $envs[$k] }
    try { $p1 = Start-Process (Join-Path $hostDir 'LittleNoah.exe') -WorkingDirectory $hostDir -PassThru -ArgumentList "-batchmode -nographics -logFile `"$(Join-Path $ctx.WorkDir 'p1-unity.log')`"" }
    finally { foreach ($k in $envs.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
    Step "P1's game started on a new file, pid $($p1.Id), save folder TestSaves\$($session.Substring(0,8))"
    [void](WaitFor 'P1 to enter the introduction' 150 { (P1Phase) -match 'map:\S*->ma_tutorial_01' })
    # The opening scenes advance with the confirm button until play is free.
    [void](WaitFor 'P1''s opening scenes to finish' 150 {
        $last = @(P1Phase | Where-Object { $_ -match '\| phase ' } | Select-Object -Last 1)
        $last -match 'Event->Main.*freeplay:False->True' -and ((Get-Date) - (Get-Item $hostPhase).LastWriteTime).TotalSeconds -gt 5 } { P1Cmd 'pad 0 0 150 A' })
    Step 'P1 is playing the introduction (free play in ma_tutorial_01)'
    Start-Sleep -Seconds 8
    $l = ServerLog
    Check (!(Test-Path -LiteralPath $seed) -and (Text (Join-Path $waiting 'NoahServer-status.txt')) -match 'state=waiting' -and
        !(Test-Path (Join-Path $slot1 'current')) -and !($l -match 'Seeded from|Server ready')) 'while P1 plays the introduction there is no save and the server keeps waiting'
    Check (!$run.Process.HasExited) 'the waiting server is still running'
    $waitPid = $run.Pid

    # The game's own end of the tutorial, then the town arrival scene, then its first save.
    P1Cmd 'town'
    [void](WaitFor 'P1 to reach town' 120 { (P1Phase) -match 'map:\S*->Town0001' })
    [void](WaitFor 'P1''s first save' 240 { Test-Path -LiteralPath $seed } { P1Cmd 'pad 0 0 150 A' })
    Start-Sleep -Seconds 4
    $p1Hash = (Get-FileHash -LiteralPath $seed).Hash
    $saves = @(P1Trace | Where-Object { $_ -match 'introsave: (SaveGame|UpdateSaveParam)' })
    $observed.p1Saves = $saves
    Check ($saves -match 'SaveGame\(slot 0, id \d+\) -> True at phase 10020 state Main stage\s+map Town0001') 'P1''s game wrote its first save in town at phase 10020, after the introduction'
    Check (!(P1Trace | Where-Object { $_ -match 'introsave: SaveGame' -and $_ -match 'phase 10010' })) 'P1''s game wrote no save during the introduction phase'
    $idLine = Get-Content -LiteralPath $store | Where-Object { $_ -like "*$session*|1`t*" } | Select-Object -First 1
    $p1Id = if ($idLine) { $idLine.Split("`t")[1] } else { $null }
    Check ([bool]$p1Id) 'P1''s game recorded a playthrough ID for its new save'
    $observed.p1PlaythroughId = $p1Id

    # ---- 3. The same server process picks up P1's save ----
    $current = Join-Path $slot1 'current'
    [void](WaitServer $run 'the server to initialize from P1''s save' 150 {
        $l = ServerLog; if ($l -match 'Initialization blocked:') { throw ($l | Select-Object -Last 4 | Out-String) }
        $l -match 'Server ready' })
    $l = ServerLog
    Check ($l -match 'P1 finished the introduction: their save is at story phase 10020 with the introduction end seen') 'the server recognized the finished introduction from P1''s save'
    Check ($l -match "New slot 1 session" -and $l -match "P1 playthrough $p1Id") 'the slot session takes P1''s new playthrough ID'
    Check ($l -match 'Save path moved to the slot session, verified=True' -and $l -match 'Continuing in .*slot-1\\current without restarting') 'the save path moved to the session profile without a restart'
    Check ($l -match 'Seeded from P1''s world data: story phase 10020' -and $l -match 'Initialization verified') 'the world was initialized from P1''s updated save'
    Check (!$run.Process.HasExited -and $run.Pid -eq $waitPid -and ($ctx.StartupOrder | Where-Object { $_ -like '*:server' }).Count -eq 1) 'one server process from waiting to ready'
    Check ((Text (Join-Path $current 'NoahServer-status.txt')) -match 'state=ready' -and (Text (Join-Path $waiting 'NoahServer-status.txt')) -match 'state=moved') 'status moved from the waiting profile to the ready session'
    Check ((Text (Join-Path $slot1 'session.txt')) -match "playthrough=$p1Id") 'the session record names P1''s playthrough'
    $ready = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-ready' -Arguments @('probe', "`"$(Join-Path $current 'NoahServer-steam.txt')`"", '12000') -TimeoutSeconds 40
    Check ($ready.Lines -match 'PROBE status=ANSWERED') 'a hello is answered once ready, through the Steam ID file in the session profile'
    Check ((Get-FileHash -LiteralPath $seed).Hash -eq $p1Hash) 'P1''s new save was only read'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    # ---- 4. A save still in the introduction phase never counts ----
    $fixtures = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'unfinished')
    $unfinished = Join-Path $fixtures 'unfinished.sav'
    P1Cmd "introunfinished $seed|$unfinished"
    [void](WaitFor 'the unfinished copy' 30 { Test-Path -LiteralPath $unfinished })
    Step (@(P1Trace | Where-Object { $_ -match 'introunfinished' }) -join ' ')
    # A second game copy keeps the server's own game from logging in to Steam, so P1's game closes first.
    P1Cmd 'introquit'
    if (!$p1.WaitForExit(60000)) { Stop-Process -Id $p1.Id -Force; throw 'FAILED: P1''s game did not quit' }
    Start-Sleep -Seconds 5
    Step 'P1''s game closed before the remaining servers start'
    $other = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'p1-other')
    $otherSeed = Join-Path $other 'SaveData00.sav'
    $run = Start-Run 'wait2' (SessionArgs 2 $otherSeed "-noah-playthrough-store `"$store`"")
    $slot2 = Join-Path $root 'slot-2'
    [void](WaitServer $run 'the second server to wait' 120 { (Text (Join-Path $slot2 'waiting\NoahServer-status.txt')) -match 'state=waiting' })
    Copy-Item -LiteralPath $unfinished -Destination $otherSeed
    $why = WaitServer $run 'the unfinished save to be read' 60 { ServerLog | Where-Object { $_ -match 'not past the introduction' } | Select-Object -First 1 }
    Check ($why -match 'story phase 10010 \(introduction phase 10010\), introduction end sev0030 not seen') 'a save in the introduction phase keeps the server waiting, with the reason'
    $observed.unfinishedReason = $why
    Check ((Text (Join-Path $slot2 'waiting\NoahServer-status.txt')) -match 'state=waiting' -and !(Test-Path (Join-Path $slot2 'current'))) 'no session is created from it'
    # A finished save with no ID recorded for that folder also waits: the ID must come from P1's game.
    Copy-Item -LiteralPath $seed -Destination $otherSeed -Force
    $noId = WaitServer $run 'the missing ID to be reported' 60 { ServerLog | Where-Object { $_ -match "Waiting for P1's game to record a playthrough ID" } | Select-Object -First 1 }
    Check ($noId -and !(Test-Path (Join-Path $slot2 'current'))) 'a finished save without P1''s recorded ID still waits'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter

    $direct = Join-Path (New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'p1-direct')) 'SaveData00.sav'
    Copy-Item -LiteralPath $unfinished -Destination $direct
    $run = Start-Run 'direct3' (SessionArgs 3 $direct '-noah-playthrough eeee5555')
    $blockedLine = WaitServer $run 'the unfinished seed to be refused' 120 { ServerLog | Where-Object { $_ -match 'Initialization blocked:' } | Select-Object -First 1 }
    Check ($blockedLine -match "P1's save is not past the introduction: story phase 10010") 'given directly, a save in the introduction phase seeds no world'
    Check (!((ServerLog) -match 'Seeded from|Slot session committed|Server ready')) 'nothing is seeded or committed from it'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $observed.blocked = $blockedLine

    $collected = $true
    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    if ($p1 -and !$p1.HasExited) { Stop-Process -Id $p1.Id -Force -ErrorAction SilentlyContinue; $p1.WaitForExit(20000) | Out-Null }
    Start-Sleep -Seconds 2
    foreach ($pair in @(@($hostPhase, 'p1-phase.log'), @($hostTrace, 'p1-trace.log'), @((Join-Path $hostDir 'BepInEx\LogOutput.log'), 'p1-mod.log'))) {
        if (Test-Path -LiteralPath $pair[0]) { Copy-Item -LiteralPath $pair[0] -Destination (Join-Path $ctx.EvidenceDir $pair[1]) -Force }
    }
    foreach ($p in $plugins) { if (Test-Path -LiteralPath "$p.step07bak") { Move-Item -LiteralPath "$p.step07bak" -Destination $p -Force } }
    if ($storeExisted) { Copy-Item -LiteralPath $storeBackup -Destination $store -Force } elseif (Test-Path $store) { Remove-Item -LiteralPath $store -Force }
    if (Test-Path -LiteralPath $p1Saves) { Remove-Item -LiteralPath $p1Saves -Recurse -Force }
    Step "P1's test game stopped; its plugins, ID store and save folder restored"
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'slot-sessions-waiting' -SourceSave 'early+new file' `
        -AuditModes @('-noah-sessions', '-noah-playthrough-store') `
        -Expectations @('Wait without a session while P1''s slot has no save, decline hellos, then initialize from P1''s first save in the same process once the game''s own introduction phase is over; a save in the introduction phase never counts.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
