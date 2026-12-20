# Step 13 second review (S11): the empty-session timeout at its edges, on one isolated slot session (slot 1 of a
# disposable sessions root, from the early save) with the save and failure audits and a 0.5-minute timeout. Player
# connections come from the test driver (players N); real connections are v0.5.1-b.
#  1. A player returns a few seconds before the timeout: play resumes and nothing stops.
#  2. The last player leaves while a room loads: play freezes only once the room is loaded and its checkpoint saved,
#     and resumes when a player returns.
#  3. The last player leaves while a room checkpoint is being written (its save lands 5 s late): the write is waited
#     for, the freeze follows, the timeout then stops cleanly with the timeout's exit, and the restart resumes from a
#     consistent checkpoint.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
$ctx = New-ServerTestContext -Step '13' -Scenario 'EmptyEdges' -EvidenceCategory 'v0.5.0-b-empty-edges' `
    -Decisions @('S11') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_SAVE_AUDIT = '1'; NOAH_FAILURE_AUDIT = '1' }
$serverFilter = 'S11|frozen|timed out|player|Save & Quit|Give Up|Cancel|Discarded|run has ended|run-end|Results screen|system menu|run.s end|Hosting stops|Room checkpoint|Checkpoint|Restored|slot holds|not used|In town|Server ready|Status |blocked|Starting dungeon|Play is waiting|unknown menu|P1 '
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
function StartRun([switch]$Normal, [int]$Slot = 1, [string]$Id = 'eeee5555', [string]$Extra = '') {
    $script:runNo++
    $tag = "run$script:runNo"
    foreach ($prop in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $prop.Value -PathType Leaf) { Remove-Item -LiteralPath $prop.Value -Force } }
    $log = Join-Path $ctx.WorkDir "$tag-unity.log"
    $argString = "-batchmode -nographics -logFile `"$log`" -noah-sessions `"$root`" -noah-slot $Slot -noah-playthrough $Id -noah-seed `"$seed`" " +
        "-noah-session-template `"$template`" -noah-template $slotHash -noah-system-template $systemHash -noah-save-audit -noah-failure-audit"
    if (!$Normal) { $argString += ' -noah-dev-autostart' }   # unattended entry (S10)
    if ($Extra) { $argString += " $Extra" }
    $proc = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $argString
    $null = $proc.Handle
    $script:run = [pscustomobject]@{ Tag = $tag; Role = 'server'; Pid = $proc.Id; Process = $proc
        Arguments = (Format-ServerEvidenceText -Context $ctx -Text $argString); UnityLogPath = $log
        StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null; PeakWorkingSetMB = 0.0
        CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
    [void]$ctx.StartupOrder.Add("$tag`:server"); [void]$ctx.Processes.Add($script:run); [void]$ctx.ActiveProcesses.Add($proc)
    Step "$tag server started (slot $Slot session$(if ($Normal) { ', normal hosting' })), pid $($proc.Id)"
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
function Index($pattern, $mark) { $l = @(Since $mark); for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match $pattern) { return $i } }; return -1 }
function Seconds($line) { [DateTime]::Parse($line.Substring(0, 28), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) }

try {
    $prof = Join-Path $root 'slot-1\current'
    $slotPath = Join-Path $prof 'SaveData00.sav'
    $roomPath = Join-Path $prof 'NoahServer-room.txt'
    $cp = Join-Path $prof 'NoahServer-checkpoints'
    $exitPath = Join-Path $prof 'NoahServer-exit.txt'

    StartRun -Extra '-noah-empty-timeout 0.5'
    [void](WaitLine 'the first room checkpoint' 'Room checkpoint: stg_' 200)
    Start-Sleep -Seconds 4

    # 1. A player returns a few seconds before the timeout.
    $m = (Server).Count
    [void](Ask 'players 1' 'players: connected = 1')
    [void](Ask 'players 0' 'players: connected = 0')
    $left = WaitLine 'the empty session' 'the last player left' 20 $m
    [void](WaitLine 'the freeze' 'play is frozen' 30 $m)
    $wait = 25 - ([DateTime]::UtcNow - (Seconds $left).ToUniversalTime()).TotalSeconds
    if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]($wait * 1000)) }
    [void](Ask 'players 1' 'players: connected = 1')
    $back = WaitLine 'the return' 'a player is back after' 15 $m
    [void](WaitLine 'play resumes' 'play resumes' 20 $m)
    Start-Sleep -Seconds 20
    $observed.lateReturn = ($back.Substring(28))
    Check ($back -match 'back after (2[2-9]|30) s' -and !((Since $m) -match 'timed out|Stopping at the last valid') -and !$run.Process.HasExited) "a player returning $(if ($back -match 'back after (\d+) s') { $Matches[1] } else { '?' }) s into a 30 s timeout resumes play, and nothing stops"

    # 2. The last player leaves while a room loads.
    Start-Sleep -Seconds 3
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    Start-Sleep -Milliseconds 300
    [void](Ask 'players 0' 'players: connected = 0')
    $cpLine = WaitLine 'the room checkpoint after loading' 'Room checkpoint: stg_.* saved to slot 1: True' 120 $m
    $frz = WaitLine 'the freeze after loading' 'play is frozen' 60 $m
    $iLeft = Index 'the last player left' $m; $iCp = Index 'Room checkpoint: stg_.* saved to slot 1: True' $m; $iFrz = Index 'play is frozen' $m
    $observed.loadingOrder = "left $iLeft, checkpoint $iCp, freeze $iFrz"
    [void](Ask 'players 1' 'players: connected = 1')
    [void](WaitLine 'play resumes' 'play resumes' 20 $m)
    Check ($iLeft -ge 0 -and $iCp -gt $iLeft -and $iFrz -gt $iCp -and (Paired) -and !((Since $m) -match 'timed out')) "leaving during a room load freezes play only after the room is loaded and its checkpoint saved ($($observed.loadingOrder)), then resumes"

    # 3. The last player leaves while a room checkpoint is being written; the timeout then stops cleanly.
    Start-Sleep -Seconds 4
    $genBefore = (Newest).generation
    [void](Ask 'failsave delay-write 5' 'failsave: armed a late write')
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the delayed checkpoint write' -Seconds 90 -Condition {
        @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'FAILAUDIT .*(late|delay)' }) | Select-Object -Last 1 })
    [void](Ask 'players 0' 'players: connected = 0')
    $cpLine = WaitLine 'the delayed checkpoint' 'Room checkpoint: stg_.* saved to slot 1: True' 120 $m
    $frz = WaitLine 'the freeze after the write' 'play is frozen' 60 $m
    $to = WaitLine 'the timeout' 'timed out' 90 $m
    WaitExit 'the server to stop after the timeout' 90
    StopRun
    $exit = @{}; foreach ($l in Get-Content -LiteralPath $exitPath -ErrorAction SilentlyContinue) { if ($l -match '^([a-z]+)=(.*)$') { $exit[$Matches[1]] = $Matches[2] } }
    $iLeft = Index 'the last player left' $m; $iCp = Index 'Room checkpoint: stg_.* saved to slot 1: True' $m; $iFrz = Index 'play is frozen' $m
    $observed.writeOrder = "left $iLeft, checkpoint $iCp, freeze $iFrz; exit $($exit.kind)"
    Check ($iCp -ge 0 -and $iFrz -gt $iCp -and $iFrz -gt $iLeft -and [long](Newest).generation -gt [long]$genBefore -and (Paired) -and $exit.kind -eq 'timeout') "leaving during a late checkpoint write: the write completes ($($observed.writeOrder)), play freezes after it, and the timeout stops cleanly with the checkpoint paired"
    $lastRoom = Room
    StartRun
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |blocked' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    Check (!((Server) -cmatch 'blocked') -and (Part (Room)) -eq (Part $lastRoom) -and (Paired)) "the restart resumes from that checkpoint ($(if ($v -match 'Restored ') { 'repaired' } else { 'verified' }))"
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
        -Expectations @('S11 edges: a return just before the timeout resumes play; leaving during a load freezes only once the room is loaded and saved; leaving during a late checkpoint write waits for it, then the timeout stops cleanly with a consistent checkpoint.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
