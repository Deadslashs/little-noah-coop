# Step 15 (S06, S20): repeated-restart regression in stg_0102_n (the defect found in Step 14
# probe 20261221-041214 / 20261221-041515, where a second restart after moving rooms in stg_0102_n
# loaded back into town instead of the recorded dungeon).
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '15' -Scenario 'Stage2Restart' `
    -EvidenceCategory 'v0.5.0-b-stage2-restart' `
    -Decisions @('S06', 'S20') `
    -WorkPrefix 'stage2restart' `
    -BuildDirectory $BuildDirectory

$outcome = 'FAIL'
$observed = [ordered]@{}
$failures = New-Object System.Collections.ArrayList
$run = $null

function SrvLines { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Wait-Checkpoint($rec, [string]$desc, [string]$afterLine) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description $desc -Seconds 130 -PollMilliseconds 600 -Condition {
        $lines = SrvLines
        if ($lines -match 'Initialization blocked:|Save path verified=False|Status paused:') {
            throw "Blocked or paused while waiting for $desc"
        }
        $cp = $lines | Where-Object { $_ -match 'Room checkpoint: stg_\w+/\S+ saved to slot \d+: True;' } | Select-Object -Last 1
        if ($cp -and $cp -ne $afterLine) { return $cp }
        return $null
    }
}

try {
    $profile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'profile') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $profile -Force

    # Run 1: start in stg_0101_n, cross to stg_0102_n, move to an uncleared fight room, checkpoint, stop.
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $profile
    $cp1 = Wait-Checkpoint $run 'stg_0101_n entrance checkpoint' ''
    Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
    $cp2 = Wait-Checkpoint $run 'stg_0102_n entrance checkpoint' $cp1
    if ($cp2 -notmatch 'Room checkpoint: (stg_0102_n/\S+) saved') { throw "Expected stg_0102_n entrance, got: $cp2" }
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom fight'
    $cp3 = Wait-Checkpoint $run 'stg_0102_n first fight room checkpoint' $cp2
    if ($cp3 -notmatch 'Room checkpoint: (stg_0102_n/\S+) saved') { throw "Expected stg_0102_n fight room, got: $cp3" }
    $room1 = $Matches[1]
    $observed.room1 = $room1
    Write-ServerStep -Context $ctx -Message "ok: run1 checkpointed $room1"
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -TraceLogName 'run1-trace.log'
    $run = $null

    # Run 2 (first restart): resume in room1, refresh native save params, move to a second fight room, checkpoint, stop.
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $profile
    $resumed1 = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "resume in $room1" -Seconds 130 -PollMilliseconds 600 -Condition {
        $lines = SrvLines
        if ($lines -match 'Initialization blocked:') { throw 'run2 blocked at startup' }
        if (($lines -match [regex]::Escape("Resuming in the checkpoint room $room1")) -and ($lines -match 'Status ready:')) { return $true }
        return $null
    }
    $refreshed = [bool]((SrvLines) -match 'Refreshed native save parameters on reload before resuming the checkpoint room')
    if (!$refreshed) { throw 'run2 did not refresh native save parameters on reload' }
    Write-ServerStep -Context $ctx -Message "ok: run2 resumed in $room1 and refreshed native save parameters"
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom fight'
    $cp4 = Wait-Checkpoint $run 'stg_0102_n second fight room checkpoint after restart' ''
    if ($cp4 -notmatch 'Room checkpoint: (stg_0102_n/\S+) saved') { throw "Expected second stg_0102_n room, got: $cp4" }
    $room2 = $Matches[1]
    $observed.room2 = $room2
    Write-ServerStep -Context $ctx -Message "ok: run2 checkpointed $room2 after reload"
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -TraceLogName 'run2-trace.log'
    $run = $null

    # Run 3 (second restart): must resume in room2, never return to town.
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run3' -ProfileDir $profile
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "second restart resume in $room2" -Seconds 130 -PollMilliseconds 600 -Condition {
        $lines = SrvLines
        if ($lines -match 'Initialization blocked:|In town \(/\)') { throw 'run3 returned to town or blocked instead of resuming stg_0102_n' }
        if (($lines -match [regex]::Escape("Resuming in the checkpoint room $room2")) -and ($lines -match 'Status ready:')) { return $true }
        return $null
    })
    Write-ServerStep -Context $ctx -Message "ok: run3 (second restart) resumed in $room2 without returning to town"
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -TraceLogName 'run3-trace.log'
    $run = $null

    if ($ctx.ModErrorCount -eq 0) {
        $outcome = 'VERIFIED'
    } else {
        [void]$failures.Add("Mod log contained $($ctx.ModErrorCount) error(s).")
    }
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add($_.Exception.Message)
    Write-ServerStep -Context $ctx -Message "Failure: $($_.Exception.Message)"
    throw
} finally {
    if ($run -and !$run.Stopped) {
        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -TraceLogName 'interrupted-trace.log'
    }
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'isolated-repeated-restart' `
        -SourceSave 'early' `
        -Expectations @(
            'Refresh native save parameters on reload in stg_0102_n before resuming a non-entrance checkpoint room.',
            'A second restart after saving another fight room in stg_0102_n resumes in that room and never returns to town.'
        ) `
        -Observed $observed `
        -Failures ($failures.ToArray())
    if ($rec.outcome -cne 'VERIFIED') { exit 1 }
}
