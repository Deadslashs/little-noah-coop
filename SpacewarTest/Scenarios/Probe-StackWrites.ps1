# Looks for whatever overwrites the pointer behind the server crash at UnityPlayer.dll+0x879834 (see StackWatch.cs).
# Runs only on the isolated server copy, in town and while a run starts. No pass or fail: it records what it saw.
param([string]$BuildDirectory, [int]$Seconds = 45, [int]$HoldMs = 15, [switch]$ControlOnly)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
$ctx = New-ServerTestContext -Step '06' -Scenario 'StackWrites' -EvidenceCategory 'v0.5.1-b-crash' -Decisions @('S09') -WorkPrefix 'failure' -BuildDirectory $BuildDirectory
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
$run = $null; $outcome = 'FAIL'
try {
    Add-Type -Path "$PSScriptRoot\StackWatch.cs"
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $seed = Join-Path (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'seed') -Force) 'SaveData00.sav'
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav') -Destination $seed
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'watch' -ProfileDir $prof -SeedFile $seed -NormalHosting
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'ready in town' -Seconds 150 -Condition { @(Read-ServerLogLines -Path $ctx.Paths.Server) -match "waiting in town for P1's start command" })
    # Control: the watch must catch a thread of the server that writes to the same four bytes.
    $where = Join-Path $ctx.WorkDir 'watched.txt'
    [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command "stackwatch $where" -Pattern 'stackwatch: control')
    Step 'control: another thread writes the bytes back unchanged'
    $seen = @([StackWatch]::Run($run.Pid, 8, $HoldMs, $where)); $seen | ForEach-Object { Step "watch: $_" }
    if (!($seen -match 'hits=[1-9]')) { throw 'the watch did not catch the control thread; its zeros mean nothing' }
    if (!$ControlOnly) {
    Step 'in town: main thread held after each store'
    [StackWatch]::Run($run.Pid, $Seconds, $HoldMs, 'hold') | ForEach-Object { Step "watch: $_" }
    if (!$run.Process.HasExited) {
        [IO.File]::WriteAllText((Join-Path $prof 'NoahServer.start'), 'start')
        Step 'a run starts: main thread held after each store'
        [StackWatch]::Run($run.Pid, $Seconds, $HoldMs, 'hold') | ForEach-Object { Step "watch: $_" }
    }
    }
    Step "the server is still running: $(!$run.Process.HasExited)"
    $outcome = 'PASS'   # the probe ran; what it saw is in steps.log
} catch { Step "FAILED: $($_.Exception.Message)" }
finally {
    if ($run) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run } catch { Step "stop: $($_.Exception.Message)" } }
    Complete-ServerTestContext -Context $ctx -Outcome $outcome -Expectations @('Records every write by another thread to the pointer on the main thread''s stack.') -SourceSave 'early'
}
