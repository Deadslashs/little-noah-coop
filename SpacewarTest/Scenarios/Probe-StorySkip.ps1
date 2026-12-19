# Step 11 (S21) native investigation: how a story scene's own skip works, on an isolated whole copy of the early
# save with the failure audit. The town scene after a run's end is held (nothing pressed), then each way a player's
# Skip could reach the dialogue box is tried in turn, logging the box and its hold button. Investigation only.
param([string]$BuildDirectory, [string[]]$Modes = @('update', 'hold', 'max', 'skip', 'nodes'))
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '11' -Scenario 'StorySkipProbe' -EvidenceCategory 'v0.5.0-b-story-skip-probe' `
    -Decisions @('S21') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -Environment @{ NOAH_FAILURE_AUDIT = '1' }
$observed = [ordered]@{ tries = @() }
$failures = New-Object System.Collections.ArrayList
$outcome = 'FAIL'
$run = $null
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Since($mark) { @(Server | Select-Object -Skip $mark) }
function Trace { @(Read-ServerLogLines -Path $ctx.Paths.Trace) }
function Ask([string]$text, [string]$pattern) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $script:run -Command $text -Pattern $pattern }
function WaitLine($what, $pattern, $seconds, $mark = 0) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -Condition { Since $mark | Where-Object { $_ -match $pattern } | Select-Object -First 1 }
}

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments '-noah-failure-audit -noah-scene-timeout 900'
    foreach ($mode in $Modes) {
        [void](WaitLine 'a room checkpoint' 'Room checkpoint: stg_' 240 ((Server).Count))
        Start-Sleep -Seconds 2
        $m = (Server).Count; $t = (Trace).Count
        [void](Ask 'failstory hold' 'failstory: hold=True')
        [void](Ask 'endrun giveup' 'endrun: ')
        [void](WaitLine 'the town scene' 'Story scene in .* waits for next page' 120 $m)
        Start-Sleep -Seconds 3
        [void](Ask "failstory try $mode" "failstory: trying $mode")
        $ended = $null
        try { $ended = WaitLine "the scene to end ($mode)" 'Story scene in .* passed in' 12 $m } catch { }
        $lines = @(Trace | Select-Object -Skip $t | Where-Object { $_ -match 'story probe' } | Select-Object -First 6)
        $observed.tries += [ordered]@{ mode = $mode; ended = [bool]$ended; probe = $lines; passed = $ended }
        Step "try ${mode}: scene ended $([bool]$ended)"
        foreach ($l in $lines) { Step "  $(($l -split 'FAILAUDIT ')[1])" }
        [void](Ask 'failstory try none' 'failstory: trying none')
        [void](Ask 'failstory off' 'failstory: hold=False')
        if (!$ended) { [void](WaitLine 'the scene to end after release' 'Story scene in .* passed in' 60 $m) }
    }
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter 'Story scene|Room checkpoint|In town' -TraceFilter 'story|endrun'
    $outcome = 'PASS'
} catch {
    [void]$failures.Add($_.Exception.Message); Step "FAILED: $($_.Exception.Message)"
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter 'Story scene|Room checkpoint|In town' -TraceFilter 'story|endrun' } catch { } }
} finally {
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'isolated' -SourceSave 'early' -AuditModes @('-noah-failure-audit') `
        -Expectations @('Investigation: which native path makes a held story scene skip.') -Observed $observed -Failures ($failures.ToArray())
}
