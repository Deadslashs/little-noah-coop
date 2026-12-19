# Step 10 (S08, S25-27): suspend or end a run through the game's own menu.
# One isolated developer-test profile (early save) with the save audit, restarted several times.
#  1. Choices left in the profile before startup are discarded; a cancel with nothing waiting is ignored.
#  2. Give Up asks for P1's confirmation: a wrong token is ignored, a cancel leaves everything as it was.
#  3. Save & Quit in an uncleared fight is refused where the game disables it (S26); nothing changes.
#  4. A run that ends without P1's choice (the game's own end of a run) shows the results; the server presses
#     through to town, records the town save, and keeps hosting.
#  5. Save & Quit in a cleared room: the game's save is verified and kept, the server stops by itself, and the
#     restart resumes in that room.
#  6. Give Up confirmed: the game's Give Up, results and town; the town save is recorded and hosting stops. The
#     restart starts in town without blocking.
#  7. A stop right after the game saved the Give Up: the restart keeps that save (no run revived), shows the results
#     and records town.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '10' -Scenario 'StopHosting' -EvidenceCategory 'v0.5.0-b-stop' `
    -Decisions @('S08', 'S25', 'S26', 'S27') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_SAVE_AUDIT = '1' }
$serverFilter = 'Save & Quit|Give Up|Cancel|Discarded|run has ended|Results screen|system menu|run.s end|Hosting stops|Room checkpoint|Checkpoint|Restored|slot holds|Resuming|not used|In town|Server ready|Status |blocked|Starting dungeon|Play is waiting|unknown menu'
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
function Manifest($name) {
    $p = Join-Path $cp "$name.txt"
    if (!(Test-Path -LiteralPath $p)) { return $null }
    $m = @{}; foreach ($l in Get-Content -LiteralPath $p) { if ($l -match '^([a-z]+)=(.*)$') { $m[$Matches[1]] = $Matches[2] } }
    $m.file = Join-Path $cp "$name.sav"; return $m
}
function Newest { @('A', 'B') | ForEach-Object { Manifest $_ } | Where-Object { $_ } | Sort-Object { [long]$_.generation } | Select-Object -Last 1 }
function Paired { $n = Newest; $n -and $n.save -eq (Hash $slotPath) -and $n.room -eq (Room) -and $n.save -eq (Hash $n.file) }
function IsTown($line) { ($line -split ' ')[0..1] -join ' ' -eq '0 0' }
function Session { $s = @{}; foreach ($l in Get-Content -LiteralPath (Join-Path $prof 'NoahServer-session.txt') -ErrorAction SilentlyContinue) { if ($l -match '^([a-z]+)=(.*)$') { $s[$Matches[1]] = $Matches[2] } }; $s }
function Put($name, $text = '') { Set-Content -LiteralPath (Join-Path $prof $name) $text -NoNewline }
function StartRun { $script:runNo++; $script:run = Start-IsolatedServerProcess -Context $ctx -Tag "run$script:runNo" -ProfileDir $prof -ExtraArguments '-noah-save-audit' }
function StopRun { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $script:run -ServerFilter $serverFilter }
function WaitExit($what, $seconds = 90) { [void](Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -AllowProcessExit -Condition { if ($script:run.Process.HasExited) { $true } }) }
function NextRoom { $m = (Server).Count; Send-ServerDriverCommand -Context $ctx -Command 'nextroom'; WaitLine 'the next room' 'Room checkpoint: stg_' 90 $m }
function ToTown($m) {
    WaitLine 'the run end recorded in town' 'The run.s end is recorded' 180 $m -AllowExit -poll 100
}

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $slotPath = Join-Path $prof 'SaveData00.sav'
    $roomPath = Join-Path $prof 'NoahServer-room.txt'
    $cp = Join-Path $prof 'NoahServer-checkpoints'

    # 1. Stale choices.
    Put 'NoahServer.suspend'; Put 'NoahServer.giveup' 'from-before'; Put 'NoahServer.cancel'
    StartRun
    [void](WaitLine 'the first room checkpoint' 'Room checkpoint: stg_' 200)
    Start-Sleep -Seconds 2
    $discarded = @(Server | Where-Object { $_ -match 'Discarded NoahServer\.(suspend|giveup|cancel) left in the profile' })
    Check ($discarded.Count -eq 3 -and !((Server) -match 'Save & Quit:|P1 asked to Give Up|P1 cancelled') -and !(Test-Path (Join-Path $prof 'NoahServer.suspend'))) 'choices left in the profile before startup are discarded and do nothing'
    $m = (Server).Count
    Put 'NoahServer.cancel'
    [void](WaitLine 'the ignored cancel' 'Cancel ignored' 20 $m)
    Check $true 'a cancel with nothing waiting is ignored'

    # 2. Give Up needs P1's confirmation; a wrong token is ignored and a cancel changes nothing.
    $pair = @((Hash $slotPath), (Room)) -join '|'
    $m = (Server).Count
    Put 'NoahServer.giveup'
    [void](WaitLine 'the Give Up request' 'P1 asked to Give Up' 20 $m)
    Start-Sleep -Seconds 2
    $token = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-giveup.txt'))[0]
    Check ($token -match '^[0-9a-f]{32}$' -and (StatusText) -match 'Waiting for P1 to confirm Give Up') 'Give Up asks P1 to confirm a new request, and the status says so'
    Put 'NoahServer.giveup' 'not-this-request'
    [void](WaitLine 'the ignored confirmation' 'Ignored a Give Up confirmation' 20 $m)
    Put 'NoahServer.cancel'
    [void](WaitLine 'the cancel' 'P1 cancelled Give Up' 20 $m)
    Start-Sleep -Seconds 2
    Check (!(Test-Path (Join-Path $prof 'NoahServer-giveup.txt')) -and (@((Hash $slotPath), (Room)) -join '|') -eq $pair -and !((Since $m) -match 'pressed') -and (StatusText) -notmatch 'confirm Give Up') 'a wrong token is ignored, and a cancel leaves the save and room record unchanged'
    $observed.afterCancel = NextRoom
    Check ((Paired)) 'the run continues after the cancel'

    # 3. Save & Quit refused in an uncleared fight.
    $fight = $false
    for ($i = 0; $i -lt 10 -and !$fight; $i++) {
        if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') { $fight = $true; break }
        [void](NextRoom)
    }
    if (!$fight) { throw 'no uncleared fight room' }
    Start-Sleep -Seconds 2
    $pair = @((Hash $slotPath), (Room)) -join '|'
    $m = (Server).Count
    Put 'NoahServer.suspend'
    $refused = WaitLine 'the refusal' 'Save & Quit refused' 30 $m
    Start-Sleep -Seconds 3
    $state = Ask 'savestate' 'savestate: id'
    Check ($refused -match 'the game has disabled it here .*S26' -and (@((Hash $slotPath), (Room)) -join '|') -eq $pair -and $state -match 'id=SystemMenu state=Close' -and
        (StatusText) -notmatch 'paused' -and !((Since $m) -match 'Play is waiting')) 'Save & Quit in an uncleared fight is refused where the game disables it; the menu is closed and nothing changes'

    # 4. A run that ends without P1's choice: results, town, recorded; hosting goes on.
    $m = (Server).Count
    [void](Ask 'endrun giveup' 'endrun: ')
    $ended = ToTown $m
    Start-Sleep -Seconds 2
    $s = Session
    Check ((Since $m) -match 'The run has ended: the game shows its results' -and (Since $m) -match 'Results screen: pressed' -and (Since $m) -match 'Room checkpoint: town ' -and
        (IsTown (Room)) -and (Paired) -and $s.state -eq 'town' -and !((Since $m) -match 'Play is waiting|Hosting stops')) 'a run that ends by itself is pressed through its results to town, and the town save is recorded with the room record'
    $next = WaitLine 'the next run' 'Room checkpoint: stg_' 120 $m
    Check ($next -and (Since $m) -match 'Starting dungeon') 'hosting goes on after the run end (the developer test starts the next run)'

    # 5. Save & Quit in a cleared room (the new run's start room).
    Start-Sleep -Seconds 3
    $m = (Server).Count
    Put 'NoahServer.suspend'
    WaitExit 'the server to stop after Save & Quit'
    StopRun
    $suspended = Since $m
    $s = Session
    $observed.suspendedRoom = Room
    Check ($suspended -match 'Save & Quit: pressed Yes on the game.s confirmation' -and $suspended -match 'Save & Quit: the game.s save is verified and kept' -and
        (StatusText) -match 'state=stopped\s+step=Suspended by P1' -and (Paired) -and $s.state -eq 'suspended' -and !(IsTown (Room))) 'Save & Quit presses the game''s own menu, keeps the verified save with the room record, and the server stops by itself'
    StartRun
    $verified = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored ' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Start-Sleep -Seconds 8
    Check ($verified -match 'Checkpoint verified at startup' -and !((Server) -cmatch 'Restored |Initialization blocked|Starting dungeon') -and (((Room) -split " ")[0..6] -join " ") -eq (($observed.suspendedRoom -split " ")[0..6] -join " ")) 'the restart verifies the suspended save and resumes the run where it stopped'

    # 6. Give Up confirmed: results, town, recorded, hosting stops.
    $m = (Server).Count
    Put 'NoahServer.giveup'
    [void](WaitLine 'the Give Up request' 'P1 asked to Give Up' 20 $m)
    Start-Sleep -Seconds 1
    Put 'NoahServer.giveup' ((Get-Content -LiteralPath (Join-Path $prof 'NoahServer-giveup.txt'))[0])
    WaitExit 'the server to stop after Give Up' 180
    StopRun
    $gave = Since $m
    Check ($gave -match 'P1 confirmed Give Up' -and $gave -match 'Give Up: pressed Yes on the game.s confirmation' -and $gave -match 'Results screen: pressed' -and
        $gave -match 'The run.s end is recorded' -and $gave -match 'Hosting stops after P1.s Give Up' -and (StatusText) -match 'state=stopped\s+step=Ended by P1 \(Give Up\)' -and
        (IsTown (Room)) -and (Paired)) 'a confirmed Give Up runs the game''s own Give Up and results, records the town save, and stops hosting'
    StartRun
    [void](WaitLine 'the restart in town' 'Server ready' 200)
    Start-Sleep -Seconds 6
    Check (!((Server) -cmatch 'Restored |blocked|returned to town instead') -and (Server) -match 'Checkpoint verified at startup' -and (Server) -match 'In town') 'the restart after Give Up starts in town, verified, without blocking'

    # 7. A stop right after the game saved the Give Up: the restart keeps it.
    [void](WaitLine 'a run' 'Room checkpoint: stg_' 120)
    Start-Sleep -Seconds 3
    $runRoom = Room
    $m = (Server).Count
    Put 'NoahServer.giveup'
    [void](WaitLine 'the Give Up request' 'P1 asked to Give Up' 20 $m)
    Start-Sleep -Seconds 1
    Put 'NoahServer.giveup' ((Get-Content -LiteralPath (Join-Path $prof 'NoahServer-giveup.txt'))[0])
    $runSave = Hash $slotPath
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the Give Up confirmation' -Seconds 30 -PollMilliseconds 100 -Condition {
        Since $m | Where-Object { $_ -match 'Give Up: pressed Yes' } | Select-Object -First 1 })
    # The game writes its Give Up save after Yes; stop once it is on disk (a stop before it lands leaves the run as saved).
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the Give Up save on disk' -Seconds 15 -PollMilliseconds 20 -Condition {
        $h = try { Hash $slotPath } catch { $null }; if ($h -and $h -ne $runSave) { $true } })
    Stop-Process -Id $run.Process.Id -Force
    StopRun
    $observed.stoppedAt = if ((Since $m) -match 'Results screen: pressed') { 'after the results were pressed' } else { 'before the results were pressed' }
    Check ((Room) -eq $runRoom) "the stop came before town was recorded ($($observed.stoppedAt))"
    StartRun
    $kept = WaitLine 'the startup check' 'slot holds the end of the run|Restored |Checkpoint verified' 200
    $m = 0
    [void](ToTown $m)
    Check ($kept -match 'The slot holds the end of the run .*ResultDead.*It is kept' -and !((Server) -cmatch 'Restored |blocked') -and (Server) -match 'Results screen: pressed' -and (IsTown (Room)) -and (Paired)) 'after a stop right after the Give Up save, the restart keeps it (no run revived), shows the results and records town'
    StopRun

    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { StopRun } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early' `
        -AuditModes @('-noah-save-audit') `
        -Expectations @('Save & Quit and Give Up go through the game''s own menu and confirmation; Save & Quit is refused where the game disables it; Give Up needs P1''s confirmation of that request and can be cancelled; any run end is pressed through its results to town and the town save is recorded; Save & Quit and Give Up stop the server; a restart resumes the suspended room or starts in town, and keeps a Give Up saved before a stop.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
