# Step 10 (S25-27) native investigation: the end of a run, through the game's own menus, on an isolated whole copy
# of the early save with the save audit (every native save call logged). Investigation only: it records what the
# game does and what the current server does with it.
#  1. Start room: what the system menu offers; Give Up declined at its confirmation (nothing saved, play goes on).
#  2. An uncleared fight: what the menu offers there.
#  3. Give Up confirmed there: the saves, the results screen pressed through, the return to town; what the menu
#     offers in town.
#  4. A restart on the profile left in town: what the current server does with it.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '10' -Scenario 'RunEndProbe' -EvidenceCategory 'v0.5.0-b-runend-probe' `
    -Decisions @('S25', 'S26', 'S27') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_SAVE_AUDIT = '1' }
$traceFilter = 'SAVE|save[a-z]*: |resultclick|nextroom: |endrun'
$serverFilter = 'Room checkpoint|Resuming|checkpoint not used|Load menu|Title|Starting dungeon|In town|Play is waiting|unknown menu|blocked|Status |Checkpoint|Restored|Server ready|returned to town'
$observed = [ordered]@{}
$failures = New-Object System.Collections.ArrayList
$outcome = 'FAIL'
$run = $null
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Trace { @(Read-ServerLogLines -Path $ctx.Paths.Trace) }
function Ask([string]$text, [string]$pattern, [int]$seconds = 15) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $script:run -Command $text -Pattern $pattern -Seconds $seconds }
function Saves { @(Trace | Where-Object { $_ -match 'SAVE call (SaveGame|UpdateSaveParam|ReturnTitle|ReserveReturnTitle|SystemMenu)' }) }
function Checkpoints { @(Server | Where-Object { $_ -match 'Room checkpoint: stg_' }) }
function Short($l) { ($l -replace '^\S+\s+', '') -replace '\s+at .*$', '' }
function Menu($label) {
    [void](Ask 'savemenu' 'savemenu: ')
    Start-Sleep -Seconds 2
    $s = Ask 'savestate' 'savestate: id'
    $observed["menu $label"] = Short $s
    Step "menu in ${label}: $(Short $s)"
    return $s
}
function StartRun($tag) {
    $script:run = Start-IsolatedServerProcess -Context $ctx -Tag $tag -ProfileDir $prof -ExtraArguments '-noah-save-audit'
}
function StopRun {
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $script:run -TraceFilter $traceFilter -TraceExcludeFilter 'SAVEDUMP' `
        -TraceLogName "$($script:run.Tag)-trace.log" -ServerFilter $serverFilter -ServerLogName "$($script:run.Tag)-server.log"
}

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $slot = Join-Path $prof 'SaveData00.sav'

    StartRun 'run1'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the first room checkpoint' -Seconds 200 -Condition { Checkpoints | Select-Object -First 1 })
    Start-Sleep -Seconds 3

    # 1. Start room: the menu, then Give Up declined.
    [void](Menu 'start room')
    $n = (Saves).Count
    $observed.giveupPress = Short (Ask 'savegiveup' 'savegiveup: ')
    Start-Sleep -Seconds 2
    $observed.dialogBeforeDecline = Short (Ask 'savestate' 'savestate: id')
    $observed.decline = Short (Ask 'savedialog no' 'savedialog: ')
    Start-Sleep -Seconds 2
    $observed.afterDecline = Short (Ask 'savestate' 'savestate: id')
    $observed.savesDuringDecline = @(Saves | Select-Object -Skip $n | ForEach-Object { Short $_ })
    $observed.close = Short (Ask 'saveclose' 'saveclose: ')
    Start-Sleep -Seconds 3
    $observed.afterClose = Short (Ask 'savestate' 'savestate: id')
    $observed.serverAfterDecline = @(Server | Where-Object { $_ -match 'Play is waiting|unknown menu' } | ForEach-Object { Short $_ } | Select-Object -Last 4)
    Step "declined Give Up: $($observed.savesDuringDecline.Count) save calls"

    # 2. An uncleared fight.
    $fight = $false
    for ($i = 0; $i -lt 10 -and !$fight; $i++) {
        $c = (Checkpoints).Count
        Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the next room' -Seconds 60 -Condition { if ((Checkpoints).Count -gt $c) { $true } })
        Start-Sleep -Seconds 2
        $fight = (Ask 'savestate' 'savestate: id') -match ' clear=False '
    }
    if (!$fight) { throw 'no uncleared fight room' }
    $observed.fightRoom = Short (Checkpoints)[-1]
    [void](Menu 'uncleared fight')

    # 3. Give Up confirmed in the fight, the results screen, the way back to town.
    Copy-Item -LiteralPath $slot -Destination (Join-Path $ctx.WorkDir 'before-giveup.sav')
    $n = (Saves).Count
    $observed.giveupPress2 = Short (Ask 'savegiveup' 'savegiveup: ')
    Start-Sleep -Seconds 2
    $observed.confirm = Short (Ask 'savedialog yes' 'savedialog: ')
    $m = (Server).Count; $script:presses = 0; $script:closes = @()
    $hit = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the return to town' -Seconds 180 -PollMilliseconds 3000 -Condition {
        $t = Server | Select-Object -Skip $m | Where-Object { $_ -cmatch 'In town \(' } | Select-Object -First 1
        if ($t) { return $t }
        $r = Ask 'resultclick' 'resultclick: '
        if ($r -match 'pressed') { $script:presses++ }
        elseif ($script:presses -gt 0 -and (Ask 'savestate' 'savestate: id') -match 'id=SystemMenu state=Opened') {
            $script:closes += @(Short (Ask 'saveclose' 'saveclose: ')) }
        $null }
    $observed.resultPresses = $presses; $observed.systemMenuClosedAfterResults = $closes
    $observed.townArrival = Short $hit
    Start-Sleep -Seconds 3
    $observed.savesFromGiveupToTown = @(Saves | Select-Object -Skip $n | ForEach-Object { Short $_ })
    $observed.serverDuringGiveup = @(Server | Select-Object -Skip $m | Where-Object { $_ -match 'Play is waiting|unknown menu|Room checkpoint|In town' } | ForEach-Object { Short $_ })
    Copy-Item -LiteralPath $slot -Destination (Join-Path $ctx.WorkDir 'town.sav')
    $observed.roomRecordInTown = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-room.txt') -Raw).Trim()
    [void](Menu 'town')
    [void](Ask 'saveclose' 'saveclose: ')
    Start-Sleep -Seconds 2
    StopRun

    # 4. Restart on the profile left in town.
    StartRun 'run2'
    $r = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the restart to settle' -Seconds 200 -AllowProcessExit -Condition {
        Server | Where-Object { $_ -match 'Initialization blocked|blocked|Server ready|Resuming|Room checkpoint: stg_' } | Select-Object -First 1 }
    Start-Sleep -Seconds 10
    $observed.restart = @(Server | Where-Object { $_ -match 'Checkpoint|Restored|In town|returned to town|blocked|Resuming|not used|Server ready|Status ' } | ForEach-Object { Short $_ } | Select-Object -First 12)
    StopRun
    $outcome = 'VERIFIED'
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    if ($run -and !$run.Stopped) { try { StopRun } catch { } }
} finally {
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early' `
        -AuditModes @('-noah-save-audit') -Expectations @('Record what the native menu offers at the start room, in an uncleared fight and in town, a declined and a confirmed Give Up, the results screen and the return to town, and what the current server does on a restart in town (investigation; no pass criteria beyond running).') `
        -Observed $observed -Failures ($failures.ToArray())
}
