# Step 09 (S36) native investigation: how the game writes a save, observed from outside the game (patching the
# native writer classes crashes the game at boot). One isolated developer-test server with the failure audit.
#  1. A normal room save, with the profile sampled continuously: file names and the slot's size while it is written.
#  2. A room save while the test holds the slot open against writing: what the native save reports and leaves.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '09' -Scenario 'NativeSaveProbe' -EvidenceCategory 'v0.5.0-b-save-probe' `
    -Decisions @('S06', 'S36') -WorkPrefix 'failure' -BuildDirectory $BuildDirectory -Environment @{ NOAH_FAILURE_AUDIT = '1' }
$observed = [ordered]@{}
$failures = New-Object System.Collections.ArrayList
$outcome = 'FAIL'
$run = $null
$lock = $null
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Checkpoints { @(Server | Where-Object { $_ -match 'Room checkpoint: stg_' }) }
function Files($dir) { @(Get-ChildItem -LiteralPath $dir -File | Sort-Object Name | ForEach-Object { "$($_.Name) $($_.Length) $((Get-FileHash -LiteralPath $_.FullName).Hash.Substring(0, 12))" }) }

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $save = Join-Path $prof 'SaveData00.sav'

    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments '-noah-failure-audit'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'first room checkpoint' -Seconds 180 -Condition { if ((Checkpoints).Count -gt 0) { $true } })
    Start-Sleep -Seconds 3
    $observed.filesAfterFirst = Files $prof

    # 1. A normal room save, sampled as fast as the test can read the folder.
    $cps = (Checkpoints).Count
    $beforeHash = (Get-FileHash -LiteralPath $save).Hash
    $states = [ordered]@{}
    $n = 0
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $dir = [IO.DirectoryInfo]::new($prof)
    while ($sw.Elapsed.TotalSeconds -lt 45) {
        $n++
        try {
            $entries = $dir.GetFiles() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Length)" }
            $key = $entries -join ' '
            if (!$states.Contains($key)) { $states[$key] = "{0:F3}s" -f $sw.Elapsed.TotalSeconds }
        } catch { $states["error $($_.Exception.Message)"] = "{0:F3}s" -f $sw.Elapsed.TotalSeconds }
        if ($n % 200 -eq 0 -and (Checkpoints).Count -gt $cps) { break }
    }
    Start-Sleep -Seconds 2
    $observed.samples = $n
    $observed.folderStatesDuringSave = @($states.GetEnumerator() | ForEach-Object { "$($_.Value) $($_.Key)" })
    $observed.secondCheckpoint = (Checkpoints)[-1] -replace '^\S+\s+', '' -replace ';.*', ''
    $observed.slotChanged = ((Get-FileHash -LiteralPath $save).Hash -ne $beforeHash)
    $observed.filesAfterSecond = Files $prof
    Step "sampled the folder $n times during the save; $($states.Count) distinct states"

    # 2. The slot held open against writing during the next room save.
    $cps = (Checkpoints).Count
    $beforeHash = (Get-FileHash -LiteralPath $save).Hash
    $lock = [IO.File]::Open($save, 'Open', 'Read', 'Read')
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the save attempt with the slot held' -Seconds 60 -AllowProcessExit -Condition {
        if ($run.Process.HasExited -or (Checkpoints).Count -gt $cps) { $true } })
    Start-Sleep -Seconds 6
    $lock.Dispose(); $lock = $null
    $observed.heldSlotCheckpoint = if ((Checkpoints).Count -gt $cps) { (Checkpoints)[-1] -replace '^\S+\s+', '' -replace ';.*', '' } else { 'none' }
    $observed.heldSlotProcessAlive = !$run.Process.HasExited
    $observed.heldSlotChanged = ((Get-FileHash -LiteralPath $save).Hash -ne $beforeHash)
    $observed.heldSlotModLines = @(Get-Content -LiteralPath $ctx.Paths.Mod -ErrorAction SilentlyContinue | Where-Object { $_ -match 'Exception|IOException|denied|being used|Error' } | Select-Object -Last 6)
    Start-Sleep -Seconds 4
    $observed.afterReleaseChanged = ((Get-FileHash -LiteralPath $save).Hash -ne $beforeHash)
    $observed.filesAfterHeld = Files $prof
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run
    $outcome = 'VERIFIED'
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run } catch { } }
} finally {
    if ($lock) { $lock.Dispose() }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early' `
        -AuditModes @('-noah-failure-audit') -Expectations @('Record how the native writer saves and what a write it cannot complete leaves (investigation; no pass criteria beyond running).') `
        -Observed $observed -Failures ($failures.ToArray())
}
