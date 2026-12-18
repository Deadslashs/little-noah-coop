# Step 10 review (S08, S25-27): recovery around suspending or ending a run.
# One isolated slot session (slot 1 of a disposable sessions root, from the early save: the way P1 hosts, so the
# startup checks for an existing session apply) with the save and failure audits, restarted several times.
#  1. A Give Up request made in a run that then ends by itself is void: its token cannot end the next run.
#  2. A stop after the game's town save but before the server records it: the restart keeps that town save (the run's
#     end was recorded when the results showed) instead of blocking it, and records town.
#  3. Save & Quit whose save the game does not write: nothing is recorded from it, the server holds for P1 with the last
#     valid checkpoint, a retry does not take the old save, and P1's end stops hosting. The restart resumes from that
#     checkpoint, and the session summary matches it.
#  4. A stop while the suspension's checkpoint is being published: the restart picks a consistent checkpoint, and the
#     session summary matches it.
#  5. Save & Quit deeper in a run: the restart restores the room, seed, position and facing.
#  6. Save & Quit in town, then a restart in normal hosting: verified in town, nothing starts by itself, and P1's start
#     command starts the run.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '10' -Scenario 'StopRecovery' -EvidenceCategory 'v0.5.0-b-stop-recovery' `
    -Decisions @('S08', 'S25', 'S26', 'S27') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_SAVE_AUDIT = '1'; NOAH_FAILURE_AUDIT = '1' }
$serverFilter = 'Save & Quit|Give Up|Cancel|Discarded|run has ended|run-end|Results screen|system menu|run.s end|Hosting stops|Room checkpoint|Checkpoint|Restored|slot holds|not used|In town|Server ready|Status |blocked|Starting dungeon|Play is waiting|unknown menu|P1 '
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ checks = @() }
$outcome = 'FAIL'
$run = $null
$runNo = 0
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what"; $observed.checks += @($what) } else { throw "FAILED: $what" } }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Since($mark) { @(Server | Select-Object -Skip $mark) }
function WaitLine($what, $pattern, $seconds, $mark = 0, [switch]$AllowExit, $poll = 1000) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -PollMilliseconds $poll -AllowProcessExit:$AllowExit -Condition {
        Since $mark | Where-Object { $_ -match $pattern } | Select-Object -First 1 }
}
function Ask([string]$text, [string]$pattern) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $script:run -Command $text -Pattern $pattern }
function StatusText { Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue }
function Hash($path) { (Get-FileHash -LiteralPath $path).Hash }
function Room { (Get-Content -LiteralPath $roomPath -Raw).Trim() }
function Part($line) { (($line -split ' ')[0..6]) -join ' ' }
function Manifest($name) {
    $p = Join-Path $cp "$name.txt"
    if (!(Test-Path -LiteralPath $p)) { return $null }
    $m = @{}; foreach ($l in Get-Content -LiteralPath $p) { if ($l -match '^([a-z]+)=(.*)$') { $m[$Matches[1]] = $Matches[2] } }
    $m.file = Join-Path $cp "$name.sav"; $m.name = $name; return $m
}
function Newest { @('A', 'B') | ForEach-Object { Manifest $_ } | Where-Object { $_ } | Sort-Object { [long]$_.generation } | Select-Object -Last 1 }
function Paired { $n = Newest; $n -and $n.save -eq (Hash $slotPath) -and $n.room -eq (Room) -and $n.save -eq (Hash $n.file) }
function IsTown($line) { ($line -split ' ')[0..1] -join ' ' -eq '0 0' }
function Session { $s = @{}; foreach ($l in Get-Content -LiteralPath (Join-Path $prof 'NoahServer-session.txt') -ErrorAction SilentlyContinue) { if ($l -match '^([a-z]+)=(.*)$') { $s[$Matches[1]] = $Matches[2] } }; $s }
function Put($name, $text = '') { Set-Content -LiteralPath (Join-Path $prof $name) $text -NoNewline }
function StartRun([switch]$Normal) {
    $script:runNo++
    $tag = "run$script:runNo"
    foreach ($prop in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $prop.Value -PathType Leaf) { Remove-Item -LiteralPath $prop.Value -Force } }
    $log = Join-Path $ctx.WorkDir "$tag-unity.log"
    $argString = "-batchmode -nographics -logFile `"$log`" -noah-sessions `"$root`" -noah-slot 1 -noah-playthrough eeee5555 -noah-seed `"$seed`" " +
        "-noah-session-template `"$template`" -noah-template $slotHash -noah-system-template $systemHash -noah-save-audit -noah-failure-audit"
    if (!$Normal) { $argString += ' -noah-dev-autostart' }   # unattended entry (S10)
    $proc = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $argString
    $null = $proc.Handle
    $script:run = [pscustomobject]@{ Tag = $tag; Role = 'server'; Pid = $proc.Id; Process = $proc
        Arguments = (Format-ServerEvidenceText -Context $ctx -Text $argString); UnityLogPath = $log
        StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null; PeakWorkingSetMB = 0.0
        CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
    [void]$ctx.StartupOrder.Add("$tag`:server"); [void]$ctx.Processes.Add($script:run); [void]$ctx.ActiveProcesses.Add($proc)
    Step "$tag server started (slot session$(if ($Normal) { ', normal hosting' })), pid $($proc.Id)"
}
function StopRun { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $script:run -ServerFilter $serverFilter }
function WaitExit($what, $seconds = 90) { [void](Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -AllowProcessExit -Condition { if ($script:run.Process.HasExited) { $true } }) }
function NextRoom { $m = (Server).Count; Send-ServerDriverCommand -Context $ctx -Command 'nextroom'; WaitLine 'the next room' 'Room checkpoint: stg_' 90 $m }
function Cleared { (Ask 'savestate' 'savestate: id') -match ' clear=True ' }
function Where3 {
    $w = Ask 'savewhere' 'savewhere: '
    if ($w -notmatch 'pos=\(([-\d.]+), ([-\d.]+), ([-\d.]+)\).* way=(\S+)') { throw "savewhere unreadable: $w" }
    @{ x = [double]$Matches[1]; y = [double]$Matches[2]; z = [double]$Matches[3]; way = $Matches[4]; line = $w }
}

$store = Join-Path $ctx.ServerDir 'BepInEx\config\NoahCoop-playthroughs.txt'
$storeBackup = Join-Path $ctx.WorkDir 'playthroughs-before.txt'
$storeExisted = Test-Path -LiteralPath $store -PathType Leaf
if ($storeExisted) { Copy-Item -LiteralPath $store -Destination $storeBackup }
$root = Join-Path $ctx.WorkDir 'sessions'
$template = (New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'template')).FullName
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') $template
$seedDir = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'seed-early')
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav') $seedDir
$seed = Join-Path $seedDir 'SaveData00.sav'
(Get-Item $seed).IsReadOnly = $true
$slotHash = (Get-FileHash (Join-Path $template 'SaveData00.sav')).Hash
$systemHash = (Get-FileHash (Join-Path $template 'SystemSave.sav')).Hash

try {
    $prof = Join-Path $root 'slot-1\current'
    $slotPath = Join-Path $prof 'SaveData00.sav'
    $roomPath = Join-Path $prof 'NoahServer-room.txt'
    $runEnd = Join-Path $prof 'NoahServer-runend.txt'
    $cp = Join-Path $prof 'NoahServer-checkpoints'

    # 1. A Give Up request from a run that ended by itself cannot end the next run.
    StartRun
    [void](WaitLine 'the first room checkpoint' 'Room checkpoint: stg_' 200)
    Start-Sleep -Seconds 2
    $m = (Server).Count
    Put 'NoahServer.giveup'
    [void](WaitLine 'the Give Up request' 'P1 asked to Give Up' 20 $m)
    Start-Sleep -Seconds 1
    $oldToken = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-giveup.txt'))[0]
    [void](Ask 'endrun giveup' 'endrun: ')
    [void](WaitLine 'the run end recorded in town' 'The run.s end is recorded' 180 $m)
    Check ((Since $m) -match 'The Give Up request is void: its run has ended' -and !(Test-Path (Join-Path $prof 'NoahServer-giveup.txt')) -and (StatusText) -notmatch 'confirm Give Up') 'a Give Up request is void once its run ends by itself, and its request file is removed'
    [void](WaitLine 'the next run' 'Room checkpoint: stg_' 120 $m)
    Start-Sleep -Seconds 2
    $nextRoom = Room
    $m = (Server).Count
    Put 'NoahServer.giveup' $oldToken
    [void](WaitLine 'the ignored old confirmation' 'Ignored a Give Up confirmation' 20 $m)
    Start-Sleep -Seconds 4
    Check (!((Since $m) -match 'P1 confirmed Give Up|Give Up: pressed|run has ended') -and (Room) -eq $nextRoom -and !(IsTown (Room))) 'the old token is ignored in the next run, which goes on unaffected'
    [void](NextRoom)
    Check ((Paired)) 'the next run keeps saving its rooms'

    # 2. A stop after the game's town save, before the server records it.
    $runRoom = Room
    $m = (Server).Count
    [void](Ask 'endrun giveup' 'endrun: ')
    [void](WaitLine 'the run end' 'The run has ended' 60 $m -poll 100)
    Send-ServerDriverCommand -Context $ctx -Command 'failcheckpoint crash-commit'
    WaitExit 'the stop before town is recorded' 180
    StopRun
    $marker = Get-Content -LiteralPath $runEnd -Raw -ErrorAction SilentlyContinue
    $observed.runEndRecord = $marker
    Check ((Room) -eq $runRoom -and $marker -match "room=$([regex]::Escape($runRoom))" -and (Hash $slotPath) -ne (Newest).save -and !((Since $m) -match 'Room checkpoint: town')) 'the stop came after the game''s town save and before the server recorded it (room record still the run''s)'
    StartRun
    $kept = WaitLine 'the startup check' 'slot holds the game.s town save|blocked|Restored ' 200
    [void](WaitLine 'town recorded' 'The run.s end is recorded' 120 -poll 100)
    $s = Session
    Check ($kept -match 'slot holds the game.s town save after the run ended' -and !((Server) -cmatch 'Restored |blocked|returned to town instead') -and (IsTown (Room)) -and (Paired) -and
        !(Test-Path -LiteralPath $runEnd) -and $s.state -eq 'town') 'the restart keeps the game''s town save after the recorded run end, records town and removes the run-end record'
    [void](WaitLine 'the next run' 'Room checkpoint: stg_' 120)
    Check $true 'hosting goes on from town after that recovery'

    # 3. Save & Quit whose save the game does not write.
    Start-Sleep -Seconds 3
    if (!(Cleared)) { throw 'the new run''s first room is not cleared' }
    $pair = @((Hash $slotPath), (Room)) -join '|'
    $lastRoom = Room
    [void](Ask 'failsave refuse 1' 'failsave: armed')
    $m = (Server).Count
    Put 'NoahServer.suspend'
    $held = WaitLine 'the unverified Save & Quit' 'Save & Quit.s save could not be verified' 60 $m
    Start-Sleep -Seconds 2
    Check ($held -and !$run.Process.HasExited -and (StatusText) -match 'state=blocked' -and (StatusText) -match 'not verified' -and (@((Hash $slotPath), (Room)) -join '|') -eq $pair -and
        !((Since $m) -match 'Save & Quit: the game.s save is verified')) 'an unverified Save & Quit records nothing, keeps the last valid checkpoint and holds for P1 instead of quitting'
    $m = (Server).Count
    Put 'NoahServer.retry'
    [void](WaitLine 'the second check' 'P1 asked to check Save & Quit' 20 $m)
    $again = WaitLine 'the second check result' 'could not be verified' 20 $m
    Check ($again -match 'still holds the save from before Save & Quit' -and (@((Hash $slotPath), (Room)) -join '|') -eq $pair) 'a retry does not take the save from before Save & Quit as the suspension'
    Put 'NoahServer.end'
    WaitExit 'the stop at the last valid checkpoint' 30
    StopRun
    Check ((StatusText) -match 'step=Stopped by P1 at the last valid checkpoint' -and (@((Hash $slotPath), (Room)) -join '|') -eq $pair) 'P1''s end stops hosting with the last valid checkpoint unchanged'
    StartRun
    $verified = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |blocked' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    $s = Session
    Check ($verified -match 'Checkpoint verified at startup' -and (Part (Room)) -eq (Part $lastRoom) -and (Paired) -and $s.room -eq (Room) -and $s.state -eq 'run') 'the restart resumes from the last valid checkpoint, and the session summary names it'

    # 4. A stop while the suspension's checkpoint is being published.
    Start-Sleep -Seconds 2
    $before = Room
    [void](Ask 'failcheckpoint crash-publish' 'failcheckpoint: armed')
    $m = (Server).Count
    Put 'NoahServer.suspend'
    WaitExit 'the stop during publication' 60
    StopRun
    $observed.publishStop = @(Since $m | Where-Object { $_ -match 'Save & Quit' }) -join ' / '
    StartRun
    $pick = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |blocked' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    $s = Session
    $observed.publishRestart = $pick
    $n = Newest
    $observed.publishSession = $s
    Check (!((Server) -match 'blocked') -and (Paired) -and (Part (Room)) -eq (Part $before) -and $s.room -eq (Room) -and $pick -match 'Restored |Checkpoint verified' -and
        $s.checkpoint -match "\b$($n.name) generation $($n.generation)\b") 'after a stop during the suspension''s publication, the restart picks a consistent checkpoint of that room, and the summary names the checkpoint in use'

    # 5. Save & Quit deeper in the run.
    $depth = 0
    for ($i = 0; $i -lt 12; $i++) {
        [void](NextRoom); $depth++
        Start-Sleep -Seconds 2
        if ($depth -ge 2 -and (Cleared)) { break }
    }
    if (!(Cleared)) { throw 'no cleared room deeper in the run' }
    Start-Sleep -Seconds 2
    $at = Where3
    $m = (Server).Count
    Put 'NoahServer.suspend'
    WaitExit 'the server to stop after Save & Quit'
    StopRun
    $suspendedRoom = Room
    $f = $suspendedRoom -split ' '
    Check ((Since $m) -match 'Save & Quit: the game.s save is verified and kept' -and (Paired) -and (Session).state -eq 'suspended') "Save & Quit $depth rooms into the run keeps the verified save"
    StartRun
    [void](WaitLine 'the startup check' 'Checkpoint verified at startup' 200)
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    $back = Where3
    $observed.deeper = [ordered]@{ before = $at.line; record = $suspendedRoom; after = $back.line }
    $near = [math]::Abs($back.x - [double]$f[7]) -lt 1 -and [math]::Abs($back.y - [double]$f[8]) -lt 1 -and [math]::Abs($back.z - [double]$f[9]) -lt 1
    Check ((Part (Room)) -eq (Part $suspendedRoom) -and ($suspendedRoom -split ' ')[2] -eq ((Room) -split ' ')[2] -and $near -and $back.way -eq $at.way -and
        !((Server) -cmatch 'Restored |Starting dungeon')) 'the restart restores that room, its seed, the position and the facing'

    # 6. Save & Quit in town, then normal hosting.
    $m = (Server).Count
    [void](Ask 'endrun giveup' 'endrun: ')
    [void](WaitLine 'the run end recorded in town' 'The run.s end is recorded' 180 $m -poll 250)
    Put 'NoahServer.suspend'
    WaitExit 'the server to stop after Save & Quit in town'
    StopRun
    $s = Session
    Check ((Since $m) -match 'Save & Quit: the game.s save is verified and kept' -and !((Since $m) -match 'Starting dungeon') -and (IsTown (Room)) -and (Paired) -and
        $s.state -eq 'suspended' -and $s.where -eq 'town' -and (StatusText) -match 'step=Suspended by P1') 'Save & Quit in town keeps the verified town save and stops hosting'
    StartRun -Normal
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'waiting for the start command' -Seconds 200 -Condition { if ((StatusText) -match 'waiting in town for P1.s start command') { $true } })
    Start-Sleep -Seconds 15
    $s = Session
    Check ((Server) -match 'Checkpoint verified at startup' -and !((Server) -cmatch 'Starting dungeon|Restored |blocked') -and (IsTown (Room)) -and $s.state -eq 'suspended' -and $s.where -eq 'town') 'the restart in normal hosting is verified in town and starts nothing by itself'
    $m = (Server).Count
    Put 'NoahServer.start'
    [void](WaitLine 'the run from the start command' 'Room checkpoint: stg_' 120 $m)
    Check ((Since $m) -match 'Starting dungeon .* on P1.s start command' -and (Paired) -and (Session).state -eq 'run') 'P1''s start command starts the run, and the summary follows it'
    StopRun

    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { StopRun } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    if ($storeExisted) { Copy-Item -LiteralPath $storeBackup -Destination $store -Force } elseif (Test-Path $store) { Remove-Item -LiteralPath $store -Force }
    Step "playthrough store restored: $(if ($storeExisted) { 'previous copy' } else { 'removed' })"
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'slot-session' -SourceSave 'early' `
        -AuditModes @('-noah-save-audit', '-noah-failure-audit') `
        -Expectations @('A Give Up request dies with its run; a stop between the game''s town save and its record recovers to town; an unverified Save & Quit holds for P1 with the last valid checkpoint; a stop during the suspension''s publication restarts consistently; deeper suspension restores room, seed, position and facing; Save & Quit in town restarts in normal hosting without starting a run; the session summary follows the checkpoint in use.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
