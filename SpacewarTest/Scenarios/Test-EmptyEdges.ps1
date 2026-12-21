# Step 13 second review (S11): the empty-session timeout at its edges, on one isolated slot session (slot 1 of a
# disposable sessions root, from the early save) with the save and failure audits and a 0.5-minute timeout. Player
# connections come from the test driver (players N); real connections are v0.5.1-b.
#  1. A player returns a few seconds before the timeout: play resumes and nothing stops.
#  2. The last player leaves while a room loads: play freezes only once the room is loaded and its checkpoint saved,
#     and resumes when a player returns.
#  3. The last player leaves while a room checkpoint is being written (its first save request lands 5 s late) in an
#     uncleared fight room: the retry is verified, the earlier write lands after it and the server puts the checkpoint
#     back (S36), the freeze follows, the timeout stops at that checkpoint (the game refuses Save & Quit there, S26)
#     with the slot paired, and the restart verifies and resumes from that room and generation (step 14 review).
#  3b. The same in a cleared room, where the timeout's Save & Quit runs.
#  5. Step 14 review: a late-write repair whose room record is cut off halfway is finished by the watch; a server
#     stopped as it starts the repair leaves the late write and its marker, and startup restores; an unrelated valid
#     save in the slot at startup is left, with the markers kept and nothing replaced; a watch that expires while the
#     room record does not match keeps its marker; the watched checkpoint itself, put back after a newer one, is not
#     replaced; a checkpoint after a refused request opens no watch; a distinct same-room save outside every request
#     window is not replaced, live or at startup.
#  4. Step 14: the last player leaves during the uncleared boss fight, whose checkpoint is deferred until the clear:
#     play freezes without waiting for it, the timeout stops at the previous stage's goal room, and the restart
#     resumes there. The route to the boss is test commands (nextroom Goal, nextstage 0).
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
$ctx = New-ServerTestContext -Step '13' -Scenario 'EmptyEdges' -EvidenceCategory 'v0.5.0-b-empty-edges' `
    -Decisions @('S11') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_SAVE_AUDIT = '1'; NOAH_FAILURE_AUDIT = '1' }
$serverFilter = 'Restored |not replaced|does not explain|Late write|Late-write watch|waits until the room is cleared|Story scene|S11|frozen|timed out|player|Save & Quit|Give Up|Cancel|Discarded|run has ended|run-end|Results screen|system menu|run.s end|Hosting stops|Room checkpoint|Checkpoint|Restored|slot holds|not used|In town|Server ready|Status |blocked|Starting dungeon|Play is waiting|unknown menu|P1 '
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
function TraceLines { @(Read-ServerLogLines -Path $ctx.Paths.Trace) }
function ExitKind { $e = @{}; foreach ($l in Get-Content -LiteralPath $exitPath -ErrorAction SilentlyContinue) { if ($l -match '^([a-z]+)=(.*)$') { $e[$Matches[1]] = $Matches[2] } }; $e.kind }
# A late checkpoint write in the room the driver command picks, then leaving and the timeout. Returns what was seen.
function LateWrite([string]$command, [string]$kind) {
    # A player is connected first: after a restart none has connected yet, and S11 exempts that initial wait.
    [void](Ask 'players 1' 'players: connected = 1')
    Start-Sleep -Seconds 4
    $genBefore = (Newest).generation
    [void](Ask 'failsave delay-write 5' 'failsave: armed a late write')
    $m = (Server).Count; $t = (TraceLines).Count
    Send-ServerDriverCommand -Context $ctx -Command $command
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description 'the delayed checkpoint write' -Seconds 90 -Condition {
        @(TraceLines | Select-Object -Skip $t | Where-Object { $_ -match 'FAILAUDIT delay-write: held back' }) | Select-Object -First 1 })
    [void](Ask 'players 0' 'players: connected = 0')
    $cpLine = WaitLine 'the delayed checkpoint' 'Room checkpoint: stg_.* saved to slot 1: True' 120 $m
    $fix = WaitLine 'the late write put right' 'Late write: the slot and room record are' 60 $m
    [void](WaitLine 'the freeze after the write' 'play is frozen' 60 $m)
    [void](WaitLine 'the timeout' 'timed out' 90 $m)
    WaitExit 'the server to stop after the timeout' 90
    StopRun
    # The freeze must follow both the departure and the verified checkpoint (indices in the server log since $m).
    $iLeft = Index 'the last player left' $m; $iCp = Index 'Room checkpoint: stg_.* saved to slot 1: True' $m; $iFrz = Index 'play is frozen' $m
    $tr = @(TraceLines | Select-Object -Skip $t)
    $landed = $tr | Where-Object { $_ -match 'FAILAUDIT delay-write: the held-back save is now in the slot' } | Select-Object -First 1
    $picked = $tr | Where-Object { $_ -match '^\S+ nextroom: ' } | Select-Object -First 1
    $late = (Since $m) -match 'Late write: an earlier save request' | Select-Object -First 1
    $g = Newest
    $r = [ordered]@{
        kind = $kind; room = $(if ($picked -match '-> (\S+)') { $Matches[1] } else { '?' }); generationBefore = $genBefore; generation = $g.generation
        verifiedAt = $cpLine.Substring(0, 28); heldWriteLandedAt = $(if ($landed) { $landed.Substring(0, 28) }); repairedAt = $(if ($late) { $late.Substring(0, 28) })
        repair = $(if ($late) { $late.Substring(29) }); result = $fix.Substring(29)
        checkpointSave = $g.save; slot = (Hash $slotPath); roomRecord = (Room); checkpointRoom = $g.room
        refused = [bool]((Since $m) -match 'could not run.*uncleared fight'); saveQuit = [bool]((Since $m) -match 'Status stopped: .*\(Save & Quit\)')
        exit = (ExitKind); paired = [bool](Paired); logOrder = "left $iLeft, checkpoint $iCp, freeze $iFrz" }
    $r.order = [bool]($iLeft -ge 0 -and $iCp -ge 0 -and $iFrz -gt $iCp -and $iFrz -gt $iLeft -and $landed -and $late -and [long]$g.generation -gt [long]$genBefore -and (Seconds $cpLine) -lt (Seconds $landed) -and (Seconds $landed) -le (Seconds $late) -and $fix -match 'paired again')
    $r.summary = "$($r.logOrder); generation $genBefore -> $($g.generation); verified $($r.verifiedAt.Substring(11, 12)), earlier write landed $(if ($landed) { $r.heldWriteLandedAt.Substring(11, 12) } else { 'never' }), put right $(if ($late) { $r.repairedAt.Substring(11, 12) } else { 'never' }); exit $($r.exit)"
    $observed["lateWrite_$kind"] = $r
    $r
}
function Markers { @(Get-ChildItem -LiteralPath $cp -File -Filter 'late-write-*' -ErrorAction SilentlyContinue) }
# The native save time (UTC ticks) in a save's header: the first 8-byte value in its first 256 bytes that is a time
# within a day of now. SameRoomCopy writes a copy of a save with only that time changed: the same stage, room and
# save type, another hash.
function SaveTimeAt([byte[]]$b) {
    $lo = [DateTime]::UtcNow.AddDays(-1).Ticks; $hi = [DateTime]::UtcNow.AddDays(1).Ticks
    for ($i = 4; $i -le 248; $i++) { $v = [BitConverter]::ToInt64($b, $i); if ($v -gt $lo -and $v -lt $hi) { return $i } }
    throw 'no native save time found in the header'
}
function SaveTime($path) { $b = [IO.File]::ReadAllBytes($path); [BitConverter]::ToInt64($b, (SaveTimeAt $b)) }
function SameRoomCopy($from, $to, [long]$ticks) {
    $b = [IO.File]::ReadAllBytes($from); $i = SaveTimeAt $b
    [Array]::Copy([BitConverter]::GetBytes($ticks), 0, $b, $i, 8); [IO.File]::WriteAllBytes($to, $b)
}
# A time for a same-room save that no earlier request of a marker's checkpoint wrote: 0.2 s before the checkpoint's
# first attempt's late write would be (its earlier requests come within seconds before the checkpoint; this is 2.2 s
# before the checkpoint), still newer than the save before the first attempt. The copy keeps the checkpoint's own
# save ID, so it is not the save of any earlier request.
function OutsideWindow($markerTxt) {
    $base = Join-Path $cp ([IO.Path]::GetFileNameWithoutExtension($markerTxt))
    $first = SaveTime ($base + '-checkpoint.sav')
    $floor = if (Test-Path -LiteralPath ($base + '-before.sav')) { SaveTime ($base + '-before.sav') } else { 0 }
    $at = $first - 22000000
    if ($at -le $floor) { $at = $floor + [long](($first - $floor) / 2) }
    @{ at = $at; first = $first; floor = $floor; ok = ($at -gt $floor -and $at -lt $first) }
}
# A checkpoint retried after its first save request is held back 5 s, in an uncleared fight room (or a cleared one
# if none is left); returns once the retry is verified.
function HeldWrite {
    Start-Sleep -Seconds 4
    [void](Ask 'failsave delay-write 5' 'failsave: armed a late write')
    $m = (Server).Count
    $pick = Ask 'nextroom fight' 'nextroom: '
    if ($pick -match 'no fight room left') { $pick = Ask 'nextroom cleared' 'nextroom: ' }
    [void](WaitLine 'the retried checkpoint' 'Room checkpoint: stg_.* saved to slot 1: True; .*after \d+ attempts' 120 $m)
    @{ mark = $m; room = $(if ($pick -match '-> (\S+)') { $Matches[1] } else { '?' }) }
}
# Restarts the session and checks that startup verifies the checkpoint the stop kept, then resumes in its room.
function Restart($want) {
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |blocked' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    $gen = if ($v -match 'generation (\d+)') { $Matches[1] } else { '?' }
    $res = [ordered]@{ startup = $v.Substring(29); generation = $gen; room = (Room) }
    $res.ok = [bool](!((Server) -cmatch 'blocked') -and $v -match 'Checkpoint verified at startup' -and "$gen" -eq "$($want.generation)" -and (Part (Room)) -eq (Part $want.room) -and (Paired))
    $res.summary = "verified at startup, generation $gen, $((($want.room) -split ' ')[11])"
    $observed["restart_$($script:runNo)"] = $res
    $res
}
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

    # 3. The last player leaves while a room checkpoint is written late, in an uncleared fight room (S26: the game
    # refuses Save & Quit there). The first save request is held back 5 s, so the server's retry is verified first
    # and the held write lands after it (S36). The server must put the verified checkpoint back, freeze, time out at
    # the last valid checkpoint with the slot paired, and the restart must resume from that room and generation.
    $c3 = LateWrite 'nextroom fight' 'uncleared'
    Check ($c3.order -and $c3.refused -and $c3.paired -and $c3.exit -eq 'timeout') "leaving during a late checkpoint write in an uncleared fight room ($($c3.room)): the retry is verified, the earlier write lands after it and is replaced by the checkpoint, play freezes, and the timeout stops at that checkpoint with the slot paired ($($c3.summary))"
    $r3 = Restart @{ room = $c3.checkpointRoom; generation = $c3.generation }
    Check $r3.ok "the restart resumes from that checkpoint ($($r3.summary))"

    # 3b. The same in an already cleared room: the timeout's Save & Quit runs there (S11).
    $c3b = LateWrite 'nextroom cleared' 'cleared'
    Check ($c3b.order -and $c3b.saveQuit -and $c3b.paired -and $c3b.exit -eq 'timeout') "leaving during a late checkpoint write in a cleared room ($($c3b.room)): the earlier write is replaced by the checkpoint, and the timeout's Save & Quit stops with the slot paired ($($c3b.summary))"
    $r3b = Restart @{ room = $c3b.checkpointRoom; generation = $c3b.generation }
    Check $r3b.ok "the restart resumes from that checkpoint ($($r3b.summary))"

    StopRun   # the restarted server of 3b; case 5 starts its own runs
    # 5. Step 14 review (in stg_0101_n: a stg_0102_n save made after a restart there loads to town on the next start,
    # a pre-existing resume finding recorded separately): a late write whose repair is cut off, or whose server stops before repairing, and an
    # unrelated valid save at startup. Fault injection: failsave late-room-fail, failsave late-crash.
    StartRun -Extra '-noah-empty-timeout 0.5'
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    [void](Ask 'players 1' 'players: connected = 1')
    # 5a. The repair puts the slot back but its room record is cut off halfway: the watch finishes the repair.
    [void](Ask 'failsave late-room-fail 1' 'failsave: armed room record refusals')
    $h = HeldWrite
    $done = WaitLine 'the finished repair' 'Late write: the slot and room record are paired again' 60 $h.mark
    $since = Since $h.mark
    $observed.unfinishedRepair = [ordered]@{ room = $h.room; generation = (Newest).generation
        cutOff = [bool]((TraceLines) -match 'FAILAUDIT cutting off the room record write'); failed = [bool]($since -match 'Late write: putting the checkpoint back failed')
        finished = [bool]($since -match 'the room record does not \(an unfinished repair\)'); paired = [bool](Paired); markers = @(Markers).Count }
    Check ($observed.unfinishedRepair.cutOff -and $observed.unfinishedRepair.failed -and $observed.unfinishedRepair.finished -and (Paired)) "a late-write repair whose room record is cut off halfway is finished by the watch, and the slot and room record are paired with generation $((Newest).generation) ($($h.room))"
    # 5d. That watch then expires while the room record no longer matches the checkpoint (cut in half on disk after
    # the repair): the watch ends, and its marker stays for the next startup. The record is then put back.
    $goodRoom = Room
    $mm = (Server).Count
    Set-Content -LiteralPath $roomPath ($goodRoom.Substring(0, [int]($goodRoom.Length / 2))) -NoNewline
    $closed = WaitLine 'the watch expiry' 'Late-write watch closed: no late write of generation' 90 $mm
    $markersLeft = @(Markers).Count
    Set-Content -LiteralPath $roomPath $goodRoom -NoNewline
    $observed.expiryUnpaired = [ordered]@{ closed = $closed.Substring(29); markers = $markersLeft; pairedAfter = [bool](Paired) }
    Check ($closed -match 'not verified as paired, the marker is kept' -and $markersLeft -ge 1 -and (Paired)) "a watch that expires while the room record does not match the checkpoint keeps its marker ($markersLeft marker files)"
    # 5e. A save of the watched checkpoint's stage, room and kind that no earlier request of it wrote: the watched
    # checkpoint itself, put back in the slot after a newer checkpoint. It is left to the existing checks, not replaced.
    $h = HeldWrite
    [void](WaitLine 'the repair' 'Late write: the slot and room record are paired again' 60 $h.mark)
    $watched = Newest
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](WaitLine 'the next checkpoint' "Room checkpoint: stg_.* saved to slot 1: True; verified \d+ bytes, checkpoint [AB] generation $([long]$watched.generation + 1)" 120 $m)
    Start-Sleep -Seconds 2
    $mm = (Server).Count
    Copy-Item -LiteralPath $watched.file -Destination $slotPath -Force
    Start-Sleep -Seconds 4
    $since = @(Since $mm)
    $observed.notALateWrite = [ordered]@{ watched = $watched.generation; newest = (Newest).generation; slotKept = ((Hash $slotPath) -eq $watched.save)
        replaced = [bool]($since -match 'Late write: an earlier save request|Restored '); closed = (@($since -match 'Late-write watch closed') -join ' | '); markers = @(Markers).Count }
    Check ($observed.notALateWrite.slotKept -and !$observed.notALateWrite.replaced -and $observed.notALateWrite.closed -match 'another save' -and $observed.notALateWrite.markers -ge 1) "the watched checkpoint itself (generation $($watched.generation)), put in the slot after generation $($observed.notALateWrite.newest), matches its stage, room and kind but no earlier request: it is not replaced, and the watch closes with its markers kept"
    Copy-Item -LiteralPath (Newest).file -Destination $slotPath -Force   # the newest checkpoint back, for what follows
    Start-Sleep -Seconds 1
    Check (Paired) 'the slot is paired with the newest checkpoint again before case 5b'
    # The markers' recorded native save IDs are exactly the late writes' own (from the repairs' log lines), and the
    # checkpoints' own IDs are not among them.
    $lateIds = @((Since 0) | ForEach-Object { if ($_ -match 'Late write: an earlier save request .*native save ID (\d+) ') { $Matches[1] } })
    $markerLines = @(Get-ChildItem -LiteralPath $cp -File -Filter 'late-write-*.txt' | ForEach-Object { Get-Content -LiteralPath $_.FullName })
    $recorded = @($markerLines | Where-Object { $_ -like 'saveids=*' } | ForEach-Object { $_.Substring(8) -split ',' } | Where-Object { $_ })
    $own = @($markerLines | Where-Object { $_ -like 'checkpointid=*' } | ForEach-Object { $_.Substring(13) })
    $observed.provenance = [ordered]@{ lateWrites = $lateIds; recorded = $recorded; checkpoints = $own; matched = @($lateIds | Where-Object { $recorded -contains $_ }).Count; overlap = @($own | Where-Object { $recorded -contains $_ }).Count }
    Check ($lateIds.Count -ge 1 -and $observed.provenance.matched -eq $lateIds.Count -and $observed.provenance.overlap -eq 0) "each repaired late write in this run carries exactly a native save ID the server recorded for an earlier accepted request ($($observed.provenance.matched) of $($lateIds.Count)), and no checkpoint's own ID is recorded"
    # 5f. A save request the game refuses wrote nothing: a checkpoint verified on the attempt after a refused one
    # opens no watch and leaves no marker.
    Start-Sleep -Seconds 4
    $mk = @(Markers).Count
    [void](Ask 'failsave refuse 1' 'failsave: armed refuse count=1')
    $m = (Server).Count
    $pick = Ask 'nextroom fight' 'nextroom: '
    if ($pick -match 'no fight room left') { $pick = Ask 'nextroom cleared' 'nextroom: ' }
    [void](WaitLine 'the checkpoint after the refusal' 'Room checkpoint: stg_.* saved to slot 1: True; .*after \d+ attempts' 120 $m)
    Start-Sleep -Seconds 2
    $since = @(Since $m)
    $observed.refusedRequest = [ordered]@{ refused = [bool]((TraceLines) -match 'FAILAUDIT SaveGame\(slot 1\) refused'); notOpened = (@($since -match 'Late-write watch not opened') -join ' | ')
        opened = [bool]($since -match 'Late-write watch: .*verified after'); markersBefore = $mk; markersAfter = @(Markers).Count; paired = [bool](Paired) }
    Check ($observed.refusedRequest.refused -and $observed.refusedRequest.notOpened -match 'attempts 2, accepted 1\): none of its earlier attempts was an accepted save request' -and !$observed.refusedRequest.opened -and $observed.refusedRequest.markersAfter -eq $mk -and (Paired)) "a checkpoint verified after a refused save request opens no late-write watch and leaves no marker (markers $mk before and after)"
    # 5g. A distinct valid save of the watched checkpoint's stage, room and kind, inside the old time window but outside
    # every earlier request's window, put in the slot during the watch: it is not replaced.
    $h = HeldWrite
    [void](WaitLine 'the repair' 'Late write: the slot and room record are paired again' 60 $h.mark)
    $watched = Newest
    $txt = Join-Path $cp "late-write-$($watched.generation).txt"
    $win = OutsideWindow $txt
    $repair = @((Since $h.mark) -match "Late write: an earlier save request of generation $($watched.generation) ") | Select-Object -Last 1
    $lateAt = if ($repair -match 'native save time (\d+),') { [long]$Matches[1] } else { $null }
    if ($null -ne $lateAt) { $win.at = $lateAt }
    $win.ok = $null -ne $lateAt -and $win.at -gt $win.floor -and $win.at -lt $win.first
    $craft = Join-Path $ctx.WorkDir 'same-room-live.sav'
    SameRoomCopy $watched.file $craft $win.at
    $mm = (Server).Count
    Copy-Item -LiteralPath $craft -Destination $slotPath -Force
    Start-Sleep -Seconds 4
    $since = @(Since $mm)
    $craftAt = SaveTime $craft
    $observed.sameRoomLive = [ordered]@{ generation = $watched.generation; lateWriteAt = $lateAt; lateWriteLine = "$repair".Substring([Math]::Min(29, "$repair".Length)); craftedAt = $craftAt
        at = $win.at; firstRequest = $win.first; floor = $win.floor; windowOk = $win.ok
        crafted = (Hash $craft); slotKept = ((Hash $slotPath) -eq (Hash $craft)); replaced = [bool]($since -match 'Late write: an earlier save request|Restored ')
        closed = (@($since -match 'Late-write watch closed') -join ' | '); markers = @(Markers).Count }
    Check ($win.ok -and $null -ne $lateAt -and $craftAt -eq $lateAt -and $observed.sameRoomLive.slotKept -and !$observed.sameRoomLive.replaced -and $observed.sameRoomLive.closed -match 'another save' -and $observed.sameRoomLive.markers -ge 1) "a distinct same-room save of generation $($watched.generation)'s stage, room and kind, with the late write's exact native save time ($($win.at)) but the checkpoint's own save ID, is not replaced during the watch, which closes with its markers kept"
    Copy-Item -LiteralPath (Newest).file -Destination $slotPath -Force
    Start-Sleep -Seconds 1
    Check (Paired) 'the slot is paired with the newest checkpoint again before case 5b'
    # 5b. The server stops as it starts the repair: the late write and its marker stay, and startup restores.
    [void](Ask 'failsave late-crash' 'failsave: armed termination at the next late-write repair')
    $h = HeldWrite
    WaitExit 'the server to stop at the repair' 90
    StopRun
    $g = Newest; $markers = @(Markers); $lateSlot = Hash $slotPath
    $observed.crashBeforeRepair = [ordered]@{ room = $h.room; generation = $g.generation; markers = $markers.Count; slot = $lateSlot; checkpoint = $g.save; roomMatches = ((Room) -eq $g.room) }
    Check ($markers.Count -ge 1 -and $lateSlot -ne $g.save) "a server stopped as it starts the repair leaves the late write in the slot (slot $($lateSlot.Substring(0, 12)), checkpoint $($g.save.Substring(0, 12))) and $($markers.Count) marker(s)"
    $kept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |It is not replaced|blocked' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 4
    $observed.startupFromMarker = [ordered]@{ startup = $v.Substring(29); paired = [bool](Paired); markersAfter = @(Markers).Count; replacedKept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count - $kept }
    Check ($v -match "Restored \S+ generation $($g.generation), .*the slot is the checkpoint's own room saved by an earlier request" -and (Paired) -and @(Markers).Count -eq 0 -and $observed.startupFromMarker.replacedKept -eq 1) "startup recognizes the late write from its marker, restores generation $($g.generation) (the late write kept aside), and removes the marker once paired"
    # 5c. The same stop again, then an unrelated valid save in the slot (the save from before that checkpoint's first
    # attempt, another room): startup leaves it, keeps the markers and replaces nothing.
    [void](Ask 'players 1' 'players: connected = 1')
    [void](Ask 'failsave late-crash' 'failsave: armed termination at the next late-write repair')
    $h = HeldWrite
    WaitExit 'the server to stop at the repair' 90
    StopRun
    $marker = @(Markers | Where-Object { $_.Name -like '*.txt' }) | Sort-Object LastWriteTime | Select-Object -Last 1
    # 5g at startup: a distinct same-room save of that marker's checkpoint with the late write's exact native time.
    $win = OutsideWindow $marker.FullName
    $gen = $marker.BaseName.Substring(11)
    $lateLine = @((Since 0) -match "Late write: an earlier save request of generation $gen ") | Select-Object -Last 1
    $lateAt = if ($lateLine -match 'native save time (\d+),') { [long]$Matches[1] } else { $null }
    $slotAt = SaveTime $slotPath   # the late write the stop left in the slot
    $slotIsLate = $null -ne $lateAt -and $slotAt -eq $lateAt -and (Hash $slotPath) -ne (Get-Content -LiteralPath $marker.FullName | Where-Object { $_ -like 'save=*' } | ForEach-Object { $_.Substring(5) })
    $win.at = $slotAt
    $win.ok = $slotIsLate -and $win.at -gt $win.floor -and $win.at -lt $win.first
    SameRoomCopy (Join-Path $cp ($marker.BaseName + '-checkpoint.sav')) $slotPath $win.at
    $craftAt = SaveTime $slotPath
    $crafted = Hash $slotPath; $markersBefore = @(Markers).Count
    $kept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |It is not replaced|blocked' 200
    $slotAtCheck = Hash $slotPath; $markersAfter = @(Markers).Count
    Start-Sleep -Seconds 5
    StopRun
    $observed.sameRoomStartup = [ordered]@{ startup = $v.Substring(29); marker = $marker.Name; lateWriteAt = $lateAt; lateWriteLine = "$lateLine".Substring([Math]::Min(29, "$lateLine".Length)); slotWasLateWrite = $slotIsLate; craftedAt = $craftAt
        at = $win.at; firstRequest = $win.first; floor = $win.floor; windowOk = $win.ok
        crafted = $crafted; slotAtCheck = $slotAtCheck; markersBefore = $markersBefore; markersAfter = $markersAfter
        replacedKept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count - $kept }
    Check ($win.ok -and $craftAt -eq $lateAt -and $v -match 'It is not replaced' -and $slotAtCheck -eq $crafted -and $markersAfter -eq $markersBefore -and $markersAfter -ge 1 -and $observed.sameRoomStartup.replacedKept -eq 0) "at startup, a distinct same-room save of the marker's checkpoint with the late write's exact native save time ($($win.at)) but the checkpoint's own save ID is not replaced, with the markers kept and nothing replaced"
    $before = Join-Path $cp ($marker.BaseName + '-before.sav')
    Copy-Item -LiteralPath $before -Destination $slotPath -Force
    $unrelated = Hash $slotPath; $markersBefore = @(Markers).Count
    $kept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |It is not replaced|blocked' 200
    $slotAtCheck = Hash $slotPath; $markersAfter = @(Markers).Count
    Start-Sleep -Seconds 5
    StopRun
    $observed.unrelatedSave = [ordered]@{ startup = $v.Substring(29); unrelated = $unrelated; slotAtCheck = $slotAtCheck; markersBefore = $markersBefore; markersAfter = $markersAfter
        replacedKept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count - $kept; restored = [bool]((Since 0) -match 'Restored ') }
    Check ($v -match 'It is not replaced' -and $slotAtCheck -eq $unrelated -and $markersAfter -eq $markersBefore -and $markersAfter -ge 1 -and $observed.unrelatedSave.replacedKept -eq 0) "an unrelated valid save (another room, from before the checkpoint's first attempt) is left in the slot at startup with the markers kept and nothing replaced"

    # 5h. Repeated recovery: a late write left by a stop, then startup itself is stopped twice while it repairs it, as
    # it starts (slot, markers and folders unchanged) and after the slot is put back, before the room record is written
    # (the late write is the checkpoint's own room, so its record already matches: the next startup verifies the pair
    # and only then removes the markers). It runs last in case 5, from the state case 4 starts from, which is kept and
    # put back afterwards. The resumed play after the last startup is not used (a checkpoint saved after a restart can
    # load into town, the separate pre-existing finding).
    $keepSlot = Join-Path $ctx.WorkDir 'case4-slot.sav'; $keepRoom = Join-Path $ctx.WorkDir 'case4-room.txt'
    Copy-Item -LiteralPath $slotPath -Destination $keepSlot -Force; Copy-Item -LiteralPath $roomPath -Destination $keepRoom -Force
    StartRun -Extra '-noah-empty-timeout 0.5'
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    [void](Ask 'players 1' 'players: connected = 1')
    [void](Ask 'failsave late-crash' 'failsave: armed termination at the next late-write repair')
    $h = HeldWrite
    WaitExit 'the server to stop at the repair' 90
    StopRun
    $g = Newest; $lateSlot = Hash $slotPath; $mk = @(Markers).Count
    $kept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count
    StartRun -Extra '-noah-empty-timeout 0.5 -noah-fail-late-startup-crash'
    WaitExit 'the server to stop as startup starts the repair' 200
    $s1 = [ordered]@{ crashed = [bool]((TraceLines) -match 'FAILAUDIT terminating as startup starts repairing a late checkpoint write')
        recognized = [bool]((Since 0) -match 'that landed after it was verified'); slotUnchanged = ((Hash $slotPath) -eq $lateSlot); markers = @(Markers).Count
        replaced = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count - $kept }
    StopRun
    StartRun -Extra '-noah-empty-timeout 0.5 -noah-fail-late-startup-room-crash'
    WaitExit 'the server to stop between the slot and the room record' 200
    $newDirs = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*' | Sort-Object Name | Select-Object -Last 1)
    $keptLate = if ($newDirs.Count) { Join-Path $newDirs[0].FullName (Split-Path $slotPath -Leaf) } else { $null }
    $s2 = [ordered]@{ crashed = [bool]((TraceLines) -match 'FAILAUDIT terminating during the startup repair of a late write')
        slotIsCheckpoint = ((Hash $slotPath) -eq $g.save); roomIsCheckpoint = ((Room) -eq $g.room); markers = @(Markers).Count
        replaced = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*').Count - $kept
        lateWriteKept = [bool]($keptLate -and (Test-Path -LiteralPath $keptLate) -and (Hash $keptLate) -eq $lateSlot) }
    StopRun
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |It is not replaced|blocked' 200
    Start-Sleep -Seconds 2
    $s3 = [ordered]@{ startup = $v.Substring(29); paired = [bool](Paired); markers = @(Markers).Count }
    StopRun
    $observed.repeatedRecovery = [ordered]@{ room = $h.room; generation = $g.generation; lateSlot = $lateSlot; checkpoint = $g.save; markersBefore = $mk; stoppedAtStart = $s1; stoppedBeforeRoomRecord = $s2; finished = $s3 }
    Check ($lateSlot -ne $g.save -and $mk -ge 1 -and $s1.crashed -and $s1.recognized -and $s1.slotUnchanged -and $s1.markers -eq $mk -and $s1.replaced -eq 0) "a startup stopped as it starts repairing the late write (generation $($g.generation)) leaves the slot, the $mk marker files and the folders unchanged"
    Check ($s2.crashed -and $s2.slotIsCheckpoint -and $s2.roomIsCheckpoint -and $s2.markers -eq $mk -and $s2.replaced -eq 1 -and $s2.lateWriteKept) "a startup stopped after putting the slot back, before writing the room record, keeps the markers and the replaced late write (kept in its folder)"
    Check ($v -match "Checkpoint verified at startup: the slot and room record match \S+ generation $($g.generation)," -and $s3.paired -and $s3.markers -eq 0) "the next startup verifies the repaired pair (generation $($g.generation)) and only then removes the markers"
    Copy-Item -LiteralPath $keepSlot -Destination $slotPath -Force; Copy-Item -LiteralPath $keepRoom -Destination $roomPath -Force
    # 5i and 5j, from case 4's kept starting state again. 5i: an earlier attempt's write lands while the retry is
    # verified (the driver puts the first attempt's save in the slot as the retry's request is done, before the server
    # reads it): it is not committed as the retry; the next attempt is verified, and the retry's own write, landing
    # later, is put right. 5j: an earlier attempt's write lands after the next room's checkpoint is committed: the
    # newer checkpoint is put back. Then a restart verifies the slot and room record at startup.
    StartRun -Extra '-noah-empty-timeout 0.5'
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6
    [void](Ask 'players 1' 'players: connected = 1')
    Start-Sleep -Seconds 4
    [void](Ask 'failsave swap-write 6' 'failsave: armed an earlier write landing')
    $m = (Server).Count
    $pick = Ask 'nextroom fight' 'nextroom: '
    if ($pick -match 'no fight room left') { $pick = Ask 'nextroom cleared' 'nextroom: ' }
    $cpI = WaitLine 'the checkpoint after the swapped write' 'Room checkpoint: stg_.* saved to slot 1: True; .*after \d+ attempts' 120 $m
    $fixI = WaitLine 'the retry''s own write put right' 'Late write: the slot and room record are paired again' 60 $m
    $sinceI = @(Since $m)
    $rejected = $sinceI -match "holds save ID \d+, not this attempt's \d+ \(an earlier attempt's write" | Select-Object -First 1
    $watchI = $sinceI -match 'Late-write watch: .*native save ID (\d+)' | Select-Object -First 1
    $lateI = $sinceI -match 'Late write: an earlier save request' | Select-Object -First 1
    $wrongId = if ($rejected -match 'holds save ID (\d+), not this attempt''s (\d+)') { @{ held = $Matches[1]; expected = $Matches[2] } } else { @{} }
    $verifiedId = if ($watchI -match 'native save ID (\d+)') { $Matches[1] } else { $null }
    $lateId = if ($lateI -match 'native save ID (\d+) ') { $Matches[1] } else { $null }
    $gI = Newest
    $observed.writeDuringVerification = [ordered]@{ room = $(if ($pick -match '-> (\S+)') { $Matches[1] } else { '?' })
        swapped = [bool]((TraceLines) -match 'FAILAUDIT swap-write: the first save landed as the next save'); rejected = "$rejected".Substring([Math]::Min(29, "$rejected".Length))
        firstAttemptId = $wrongId.held; retryId = $wrongId.expected; verifiedId = $verifiedId; lateId = $lateId
        attempts = $(if ($cpI -match 'after (\d+) attempts') { [int]$Matches[1] } else { 0 }); generation = $gI.generation; paired = [bool](Paired) }
    $o = $observed.writeDuringVerification
    Check ($o.swapped -and $rejected -and $o.attempts -ge 3 -and $verifiedId -and $verifiedId -ne $o.firstAttemptId -and $lateId -eq $o.retryId -and $fixI -match 'paired again' -and $o.paired) "an earlier attempt's write (save ID $($o.firstAttemptId)) landing as the retry is verified is not committed as the retry ($($o.retryId)); attempt $($o.attempts) is verified (ID $verifiedId), and the retry's own later write is put right with the slot paired (generation $($o.generation))"
    # 5j.
    Start-Sleep -Seconds 4
    [void](Ask 'failsave delay-write 25' 'failsave: armed a late write')
    $m = (Server).Count; $tj = (TraceLines).Count
    $pick = Ask 'nextroom fight' 'nextroom: '
    if ($pick -match 'no fight room left') { $pick = Ask 'nextroom cleared' 'nextroom: ' }
    $cpJ = WaitLine 'the retried checkpoint' 'Room checkpoint: stg_.* saved to slot 1: True; .*after \d+ attempts' 120 $m
    $gN = Newest
    Start-Sleep -Seconds 2
    $m2 = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $cpJ1 = WaitLine 'the next room''s checkpoint' "Room checkpoint: stg_.* saved to slot 1: True; verified \d+ bytes, checkpoint [AB] generation $([long]$gN.generation + 1)" 120 $m2
    $landedJ = Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description 'the earlier write landing' -Seconds 60 -Condition {
        @(TraceLines | Select-Object -Skip $tj | Where-Object { $_ -match 'FAILAUDIT delay-write: the held-back save is now in the slot' }) | Select-Object -First 1 }
    $fixJ = WaitLine 'the late write after a newer checkpoint put right' 'Late write: the slot and room record are paired again' 60 $m2
    $lateJ = @(Since $m2) -match "Late write: an earlier save request of generation $($gN.generation) " | Select-Object -First 1
    $gN1 = Newest
    $observed.writeAfterNewer = [ordered]@{ generation = $gN.generation; newer = $gN1.generation; newerAt = $cpJ1.Substring(0, 28); landedAt = "$landedJ".Substring(0, [Math]::Min(28, "$landedJ".Length))
        repair = "$lateJ".Substring([Math]::Min(29, "$lateJ".Length)); slotIsNewer = ((Hash $slotPath) -eq $gN1.save); roomIsNewer = ((Room) -eq $gN1.room) }
    $o = $observed.writeAfterNewer
    Check ([long]$gN1.generation -eq [long]$gN.generation + 1 -and $landedJ -and (Seconds $cpJ1) -lt (Seconds $landedJ) -and $lateJ -and $fixJ -match "paired again with \S+ generation $($gN1.generation)," -and $o.slotIsNewer -and $o.roomIsNewer) "an earlier write of generation $($gN.generation) landing after generation $($gN1.generation) is committed is replaced by generation $($gN1.generation): slot and room record are the newer checkpoint's"
    StopRun
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |It is not replaced|blocked' 200
    Start-Sleep -Seconds 2
    $observed.afterBothRestart = [ordered]@{ startup = $v.Substring(29); paired = [bool](Paired); generation = (Newest).generation }
    StopRun
    Check ($v -match "Checkpoint verified at startup: the slot and room record match \S+ generation $($gN1.generation)," -and $observed.afterBothRestart.paired) "a restart after both verifies generation $($gN1.generation)'s slot and room record at startup"
    Copy-Item -LiteralPath $keepSlot -Destination $slotPath -Force; Copy-Item -LiteralPath $keepRoom -Destination $roomPath -Force
    # Back to play for case 4.
    StartRun -Extra '-noah-empty-timeout 0.5'
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 6

    # 4. Step 14: a boss stage's only room defers its checkpoint until the boss is cleared. Leaving during the
    # uncleared boss fight must freeze play without waiting for that checkpoint; the timeout then stops at the last
    # valid checkpoint (the previous stage's goal room), and the restart resumes there. The route there is test
    # commands (nextroom Goal, nextstage 0): this checks the server's freeze and recovery, not a victory.
    [void](Ask 'players 1' 'players: connected = 1')   # after the restart, so that leaving starts the S11 timeout
    foreach ($stg in 'stg_0101_n', 'stg_0102_n') {
        $m = (Server).Count
        $jump = Ask 'nextroom Goal' 'nextroom: '
        if ($jump -notmatch 'no Goal room left') { [void](WaitLine "the goal room of $stg" "Room checkpoint: $stg/\S+ saved to slot 1: True" 120 $m) }
        Start-Sleep -Seconds 3
        $m = (Server).Count
        Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
        if ($stg -eq 'stg_0101_n') { [void](WaitLine 'the next stage' 'Room checkpoint: stg_0102_n/\S+ saved to slot 1: True' 180 $m); Start-Sleep -Seconds 3 }
    }
    $defer = WaitLine 'the deferred boss room checkpoint' 'Room checkpoint in stg_0103_nb_01/\S+ waits until the room is cleared' 180 $m
    [void](WaitLine 'the boss intro scene' 'Story scene in stg_0103_nb_01/\S+ passed' 120 $m)
    Start-Sleep -Seconds 4
    $goal = Room; $goalGen = (Newest).generation
    $m4 = (Server).Count
    [void](Ask 'players 0' 'players: connected = 0')
    $frz = WaitLine 'the freeze in the boss fight' 'play is frozen' 30 $m4
    $to = WaitLine 'the timeout in the boss fight' 'timed out' 90 $m4
    WaitExit 'the server to stop after the timeout' 90
    StopRun
    $exit = ExitKind
    $left = (Since $m4) -match 'the last player left' | Select-Object -First 1
    $freezeWait = ((Seconds $frz) - (Seconds $left)).TotalSeconds
    $bossSaved = [bool]((Since $m) -match 'Room checkpoint: stg_0103_nb_01')
    $observed.bossFreeze = [ordered]@{ deferred = $defer.Substring(28); freezeAfterSeconds = [Math]::Round($freezeWait, 1); bossCheckpointSaved = $bossSaved
        refused = [bool]((Since $m4) -match 'could not run.*uncleared fight'); exit = $exit; lastRoom = $goal; generation = $goalGen; paired = [bool](Paired) }
    Check ($freezeWait -ge 0 -and $freezeWait -lt 10 -and !$bossSaved -and $observed.bossFreeze.refused -and $exit -eq 'timeout' -and (Room) -eq $goal -and (Newest).generation -eq $goalGen -and (Paired)) "leaving during the uncleared boss fight freezes play after $([Math]::Round($freezeWait, 1)) s without waiting for the deferred checkpoint; the timeout stops at the last valid checkpoint (generation $goalGen, $(($goal -split ' ')[11])) with the slot paired"
    $r4 = Restart @{ room = $goal; generation = $goalGen }
    Check $r4.ok "the restart resumes from the previous stage's goal room ($($r4.summary))"

    # 6. Step 14 review: delayed town-save retries at the run's end. The run is given up and pressed through its
    # results to town. The game's own arrival save in town (the first save of this process, save ID 1) is held back,
    # so the verification of the arrival save (attempt 1) finds the slot unchanged. The server's first own town
    # request (attempt 2, save ID 2) is met by that held arrival save and rejected by its save ID; attempt 3 (save ID 3)
    # is verified; attempt 2's own write (ID 2) lands later and is put right. The run end's lower bound is the slot
    # before the server's first own request (here the run's last checkpoint, as the arrival save had not landed),
    # never older than it as the previous checkpoint's own lower bound would be. The developer test's next run is
    # held in town (driver `hold-start`, test only) so the slot and room record are read as the server left them.
    [void](Ask 'players 1' 'players: connected = 1')
    Start-Sleep -Seconds 3
    $lastRun = Newest; $lastRunAt = SaveTime $lastRun.file
    $m = (Server).Count; $t6 = (TraceLines).Count
    [void](Ask 'failsave hold-start on' 'failsave hold-start: the next run is held')
    [void](Ask 'endrun giveup' 'endrun: ')
    [void](WaitLine 'the results pressed' 'Results screen: pressed' 120 $m -poll 100)
    [void](Ask 'failsave swap-write 3' 'failsave: armed an earlier write landing')
    $townLine = WaitLine 'the run end recorded in town' 'The run.s end is recorded' 180 $m
    $fix6 = WaitLine 'the late town write put right' 'Late write: the slot and room record are paired again' 60 $m
    Start-Sleep -Seconds 3
    $since6 = @(Since $m); $trace6 = @(TraceLines | Select-Object -Skip $t6)
    $watch6 = $since6 -match 'Late-write watch: .*verified after \d+ attempts' | Select-Object -Last 1
    $gen6 = if ($watch6 -match 'generation (\d+)') { $Matches[1] } else { $null }
    $marker6 = if ($gen6) { Join-Path $cp "late-write-$gen6" } else { $null }
    $floorAt = if ($marker6 -and (Test-Path -LiteralPath "$marker6-before.sav")) { SaveTime "$marker6-before.sav" } else { $null }
    $townAt = if ($marker6 -and (Test-Path -LiteralPath "$marker6-checkpoint.sav")) { SaveTime "$marker6-checkpoint.sav" } else { $null }
    $g6 = Newest; $slot6 = Hash $slotPath; $room6 = Room
    $saveCalls = @($trace6 -match 'SAVE call SaveGame\(slot \d+\) counter=')
    $observed.townRetries = [ordered]@{ lastRunGeneration = $lastRun.generation; lastRunAt = $lastRunAt
        saveCalls = @($saveCalls | ForEach-Object { if ($_ -match 'counter=(\d+)') { [int]$Matches[1] } })
        arrivalHeld = [bool]($trace6 -match 'FAILAUDIT swap-write: held back the first save'); heldLanded = [bool]($trace6 -match 'FAILAUDIT swap-write: the first save landed as the next save')
        townFailures = @($since6 -match 'Room checkpoint failed in town ')
        watch = "$watch6"; generation = $gen6; floorAt = $floorAt; townAt = $townAt
        repair = (@($since6 -match 'Late write: an earlier save request') | Select-Object -First 1)
        heldInTown = !(($since6 -match 'Starting dungeon')); slot = $slot6; generationSave = $g6.save; room = $room6; generationRoom = $g6.room
        paired = [bool](Paired); town = (IsTown $room6); newest = $g6.generation }
    $o = $observed.townRetries
    $f = @($o.townFailures)
    Check ($o.saveCalls.Count -ge 3 -and $o.saveCalls[0] -eq 0 -and $o.saveCalls[1] -eq 1 -and $o.saveCalls[2] -eq 2 -and $o.arrivalHeld -and $o.heldLanded -and
        $f.Count -eq 2 -and $f[0] -match '\(attempt 1 of 4\): the slot on disk did not change' -and $f[1] -match "\(attempt 2 of 4\): the slot on disk holds save ID 1, not this attempt's 2 " -and
        $watch6 -match 'native save ID 3, .*verified after 3 attempts; save counters 0->1, 1->2, 2->3, earlier save IDs 1,2,' -and
        $o.repair -match "of generation $gen6 \(map \S+\) .*native save ID 2 of its earlier requests' 1,2," -and $fix6 -match "paired again with \S+ generation $gen6,") "delayed town-save retries: the game's held arrival save (ID 1) leaves attempt 1 unchanged and is rejected as attempt 2's (ID 2); attempt 3 (ID 3) is verified as generation $gen6, and attempt 2's late write (ID 2) is put right"
    Check ($floorAt -and $floorAt -ge $lastRunAt -and $townAt -and $floorAt -lt $townAt) "the run end's lower bound is the slot before the server's first own town request ($floorAt), not older than the run's last checkpoint (generation $($lastRun.generation), $lastRunAt)"
    Check ($o.heldInTown -and $o.town -and $slot6 -eq $g6.save -and $room6 -eq $g6.room -and $g6.save -eq (Hash $g6.file) -and $o.paired) "after the repair, held in town before any next run, the slot is generation $gen6's save ($slot6) and the room record is its town record"
    [void](Ask 'failsave hold-start off' 'failsave hold-start: released')
    $next6 = WaitLine 'the next run''s first checkpoint' 'Room checkpoint: stg_' 120 $m
    Start-Sleep -Seconds 3

    # 6b. Step 14 review: the game's own arrival save in town lands after a server retry is verified. The arrival save
    # is held 8 s: its verification (attempt 1) finds the slot unchanged, the server's own request (attempt 2) is
    # verified, then the arrival save lands. The server recorded the game's own requests since the run's end as earlier
    # requests, so the watch opens for the arrival save's ID and puts the verified town checkpoint back.
    $before6b = Newest
    $m = (Server).Count; $t6 = (TraceLines).Count
    [void](Ask 'failsave hold-start on' 'failsave hold-start: the next run is held')
    [void](Ask 'endrun giveup' 'endrun: ')
    [void](WaitLine 'the results pressed' 'Results screen: pressed' 120 $m -poll 100)
    [void](Ask 'failsave delay-write 8' 'failsave: armed a late write')
    [void](WaitLine 'the run end recorded in town' 'The run.s end is recorded' 180 $m)
    $fix6b = WaitLine 'the late arrival save put right' 'Late write: the slot and room record are paired again' 60 $m
    Start-Sleep -Seconds 3
    $since6b = @(Since $m); $trace6b = @(TraceLines | Select-Object -Skip $t6)
    $calls6b = @($trace6b -match 'SAVE call SaveGame\(slot \d+\) counter=' | ForEach-Object { if ($_ -match 'counter=(\d+)') { [long]$Matches[1] } })
    $watch6b = $since6b -match 'Late-write watch: .*verified after \d+ attempts' | Select-Object -Last 1
    $gen6b = if ($watch6b -match 'generation (\d+)') { $Matches[1] } else { $null }
    $g6b = Newest; $slot6b = Hash $slotPath; $room6b = Room
    $arrivalId = if ($calls6b.Count -ge 1) { $calls6b[0] + 1 } else { -1 }
    $observed.townArrivalLate = [ordered]@{ previousGeneration = $before6b.generation; saveCalls = $calls6b; arrivalId = $arrivalId
        held = [bool]($trace6b -match 'FAILAUDIT delay-write: held back'); landed = (@($trace6b -match 'FAILAUDIT delay-write: the held-back save is now in the slot') | Select-Object -First 1)
        townFailures = @($since6b -match 'Room checkpoint failed in town '); verified = (@($since6b -match 'Room checkpoint: town ') | Select-Object -First 1)
        watch = "$watch6b"; generation = $gen6b; repair = (@($since6b -match 'Late write: an earlier save request') | Select-Object -First 1)
        heldInTown = !(($since6b -match 'Starting dungeon')); slot = $slot6b; generationSave = $g6b.save; room = $room6b; generationRoom = $g6b.room; paired = [bool](Paired) }
    $o = $observed.townArrivalLate; $f = @($o.townFailures)
    $serverId = $arrivalId + 1
    Check ($o.held -and $o.landed -and $calls6b.Count -ge 2 -and $calls6b[1] -eq $calls6b[0] + 1 -and $f.Count -eq 1 -and $f[0] -match '\(attempt 1 of 4\): the slot on disk did not change' -and
        $o.verified -match "checkpoint \S+ generation $gen6b, .*after 2 attempts" -and $watch6b -match "native save ID $serverId, .*verified after 2 attempts; save counters $($arrivalId - 1)->$arrivalId, $arrivalId->$serverId, earlier save IDs $arrivalId," -and
        $o.repair -match "of generation $gen6b \(map \S+\) .*native save ID $arrivalId of its earlier requests' $arrivalId," -and $fix6b -match "paired again with \S+ generation $gen6b,") "the game's own arrival save (ID $arrivalId) landing after the server's retry (ID $serverId) is verified as generation ${gen6b}: the watch knows it as an earlier request and puts generation $gen6b back"
    Check ($o.heldInTown -and (IsTown $room6b) -and $slot6b -eq $g6b.save -and $room6b -eq $g6b.room -and $g6b.save -eq (Hash $g6b.file) -and $g6b.generation -eq $gen6b -and $o.paired) "after that repair, held in town, the slot is generation $gen6b's save and the room record its town record"
    [void](Ask 'failsave hold-start off' 'failsave hold-start: released')
    [void](WaitLine 'the next run''s first checkpoint' 'Room checkpoint: stg_' 120 $m)
    Start-Sleep -Seconds 2
    $g6 = Newest
    StopRun
    StartRun -Extra '-noah-empty-timeout 0.5'
    $v6 = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored |It is not replaced|blocked' 200
    Start-Sleep -Seconds 2
    $observed.townRestart = [ordered]@{ startup = $v6.Substring(29); paired = [bool](Paired); generation = (Newest).generation }
    Check ($v6 -match "Checkpoint verified at startup: the slot and room record match \S+ generation $($g6.generation)," -and $observed.townRestart.paired) "after both run ends and the next run's first checkpoint, the restart verifies the newest checkpoint (generation $($g6.generation)) at startup"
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
        -Expectations @('S11 edges: a return just before the timeout resumes play; leaving during a load freezes only once the room is loaded and saved; leaving during a late checkpoint write (an uncleared fight room and a cleared room) waits for it, puts the verified checkpoint back when the earlier request lands after it, then the timeout stops cleanly with a consistent checkpoint and the restart resumes from it; leaving during the uncleared boss fight (deferred checkpoint, step 14) freezes without waiting for it and stops at the previous stage''s goal room.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
