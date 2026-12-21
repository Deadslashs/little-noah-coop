# Step 16 (S28): lightweight CPU, memory, and responsiveness measurement on the completed
# headless, audio-disabled server build across three steady-state phases:
#   1. Idle in town (normal hosting, waiting for P1's start command, 30 s)
#   2. Active dungeon & room transitions (30 s, moving through rooms)
#   3. Frozen empty session (S11, players 1 -> players 0, 20 s)
# Records per-phase CPU (cores and % of host logical cores), working set & private memory MB,
# thread count, main-thread heartbeat intervals, OS responding samples, and Steam hello latency.
param([int]$IdleSeconds = 30, [int]$ActiveSeconds = 30, [int]$FrozenSeconds = 20, [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
if (-not ('AudioSessions' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'AudioSessions.cs')
}

$ctx = New-ServerTestContext -Step '16' -Scenario 'ResourceUsage' `
    -EvidenceCategory 'v0.5.0-b-resources' `
    -Decisions @('S28') `
    -WorkPrefix 'res' `
    -BuildDirectory $BuildDirectory

$outcome = 'FAIL'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{}
$run = $null
$audioSessions = New-Object System.Collections.ArrayList
$audioModules = New-Object 'System.Collections.Generic.HashSet[string]'

function SrvLines { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Watch-Audio($proc) {
    if ($null -eq $proc -or $proc.HasExited) { return }
    foreach ($s in [AudioSessions]::List()) {
        if ($s -match "pid=$($proc.Id) ") { [void]$audioSessions.Add($s) }
    }
    try {
        foreach ($m in (Get-Process -Id $proc.Id -ErrorAction SilentlyContinue).Modules) {
            if ($m.ModuleName -match '^(MMDevApi|AUDIOSES|dsound|XAudio|AudioEng)') { [void]$audioModules.Add($m.ModuleName) }
        }
    } catch { }
}

function Measure-Phase([string]$name, $rec, [string]$heartbeatFile, [int]$seconds, [scriptblock]$midAction = $null) {
    $proc = $rec.Process
    $proc.Refresh()
    $startCpu = $proc.TotalProcessorTime.TotalSeconds
    $startWall = Get-Date
    $wsSamples = New-Object System.Collections.ArrayList
    $privSamples = New-Object System.Collections.ArrayList
    $threadSamples = New-Object System.Collections.ArrayList
    $resp = 0; $unresp = 0
    $lastBeatWrite = if (Test-Path -LiteralPath $heartbeatFile) { (Get-Item -LiteralPath $heartbeatFile).LastWriteTimeUtc } else { $null }
    $lastBeatSeenAt = $startWall
    $maxBeatGapMs = 0
    $beatCount = 0
    $didMid = $false

    for ($i = 1; $i -le $seconds; $i++) {
        Start-Sleep -Seconds 1
        $now = Get-Date
        $proc.Refresh()
        if ($proc.HasExited) { throw "Server exited unexpectedly during phase $name (exit $($proc.ExitCode))" }
        $wsMb = [math]::Round($proc.WorkingSet64 / 1MB, 1)
        if ($wsMb -gt $rec.PeakWorkingSetMB) { $rec.PeakWorkingSetMB = $wsMb }
        $rec.CpuSeconds = [math]::Round($proc.TotalProcessorTime.TotalSeconds, 2)
        if ($proc.Responding) { $rec.RespondingSamples++ } else { $rec.UnresponsiveSamples++ }
        [void]$wsSamples.Add($wsMb)
        [void]$privSamples.Add([math]::Round($proc.PrivateMemorySize64 / 1MB, 1))
        [void]$threadSamples.Add($proc.Threads.Count)
        if ($proc.Responding) { $resp++ } else { $unresp++ }
        if ($i % 10 -eq 0) { Watch-Audio $proc }
        if (Test-Path -LiteralPath $heartbeatFile) {
            $w = (Get-Item -LiteralPath $heartbeatFile).LastWriteTimeUtc
            if ($null -eq $lastBeatWrite -or $w -gt $lastBeatWrite) {
                $gapMs = [int][math]::Round(($now - $lastBeatSeenAt).TotalMilliseconds)
                if ($beatCount -gt 0 -and $gapMs -gt $maxBeatGapMs) { $maxBeatGapMs = $gapMs }
                $lastBeatWrite = $w
                $lastBeatSeenAt = $now
                $beatCount++
            }
        }
        if ($midAction -and !$didMid -and ($i -eq 8 -or $i -eq 16 -or $i -eq 22)) {
            & $midAction $i
            if ($i -eq 22) { $didMid = $true }
        }
    }

    $proc.Refresh()
    $endWall = Get-Date
    $wallSec = [math]::Round(($endWall - $startWall).TotalSeconds, 2)
    $cpuSec = [math]::Round($proc.TotalProcessorTime.TotalSeconds - $startCpu, 2)
    $avgCores = if ($wallSec -gt 0) { [math]::Round($cpuSec / $wallSec, 2) } else { 0 }
    $logical = [Environment]::ProcessorCount
    $hostCpuPct = if ($logical -gt 0) { [math]::Round(($avgCores / $logical) * 100.0, 2) } else { 0 }

    $wsAvg = [math]::Round(($wsSamples | Measure-Object -Average).Average, 1)
    $wsPeak = [math]::Round(($wsSamples | Measure-Object -Maximum).Maximum, 1)
    $privAvg = [math]::Round(($privSamples | Measure-Object -Average).Average, 1)
    $privPeak = [math]::Round(($privSamples | Measure-Object -Maximum).Maximum, 1)
    $threadsMax = ($threadSamples | Measure-Object -Maximum).Maximum

    $result = [ordered]@{
        phase          = $name
        wallSeconds    = $wallSec
        cpuSeconds     = $cpuSec
        avgCores       = $avgCores
        hostCpuPercent = $hostCpuPct
        wsAvgMB        = $wsAvg
        wsPeakMB       = $wsPeak
        privateAvgMB   = $privAvg
        privatePeakMB  = $privPeak
        maxThreads     = $threadsMax
        responding     = $resp
        unresponsive   = $unresp
        heartbeats     = $beatCount
        maxBeatGapMs   = $maxBeatGapMs
    }
    Write-ServerStep -Context $ctx -Message ("phase {0}: wall={1}s cpu={2}s ({3} cores / {4}% host) WS={5}/{6}MB Priv={7}/{8}MB threads={9} resp={10}/{11} beats={12} maxGap={13}ms" -f `
        $name, $wallSec, $cpuSec, $avgCores, $hostCpuPct, $wsAvg, $wsPeak, $privAvg, $privPeak, $threadsMax, $resp, ($resp + $unresp), $beatCount, $maxBeatGapMs)
    return $result
}

try {
    [void](Build-ServerSteamProbe -Context $ctx)
    $cpuName = ((Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction SilentlyContinue).ProcessorNameString)
    if ($cpuName) { $cpuName = $cpuName.Trim() }
    $logical = [Environment]::ProcessorCount
    $ramGb = [math]::Round(([GC]::GetGCMemoryInfo().TotalAvailableMemoryBytes) / 1GB, 1)
    $observed.host = [ordered]@{ cpu = $cpuName; logicalProcessors = $logical; totalRamGB = $ramGb }
    Write-ServerStep -Context $ctx -Message "host: $cpuName ($logical logical cores, $ramGb GB RAM)"

    $profile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'profile') -Force).FullName
    $watchDir = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'watch') -Force).FullName
    $heartbeatFile = Join-Path $watchDir 'NoahServer-heartbeat.txt'
    $seedFile = Join-Path $ctx.WorkDir 'p1-seed.sav'
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $profile -Force
    Copy-Item -LiteralPath (Join-Path $ctx.RealSaves 'SaveData00.sav') -Destination $seedFile -Force
    Set-ItemProperty -LiteralPath $seedFile -Name IsReadOnly -Value $true

    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'res1' -ProfileDir $profile -SeedFile $seedFile `
        -NormalHosting -ExtraArguments "-noah-watch `"$watchDir`" -noah-empty-timeout 2"

    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'ready in town for normal hosting' -Seconds 120 -PollMilliseconds 500 -Condition {
        $lines = SrvLines
        if ($lines -match 'Initialization blocked:|Save path verified=False') { throw 'Startup blocked or unisolated' }
        if (($lines -match 'Status ready:') -and ($lines -match 'Steam ID is written')) { return $true }
        return $null
    })
    Watch-Audio $run.Process

    $steamIdFile = Join-Path $profile 'NoahServer-steam.txt'
    $phases = @()

    # Phase 1: Idle in town (normal hosting)
    $p1 = Measure-Phase 'idle-town' $run $heartbeatFile $IdleSeconds
    $probe1 = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-town' -Arguments @('probe', "`"$steamIdFile`"", '8000') -TimeoutSeconds 30
    if ($probe1.ExitCode -ne 0) { throw "Town probe failed (exit $($probe1.ExitCode))" }
    $p1.helloMs = if (($probe1.Lines -join ' ') -match 'elapsedMs=(\d+)') { [int]$Matches[1] } else { -1 }
    Write-ServerStep -Context $ctx -Message "probe-town: helloMs=$($p1.helloMs)"
    $phases += $p1

    # Phase 2: Active dungeon & room transitions
    [IO.File]::WriteAllText((Join-Path $profile 'NoahServer.start'), "start`n")
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'first dungeon checkpoint' -Seconds 60 -PollMilliseconds 500 -Condition {
        if ((SrvLines) -match 'Room checkpoint: stg_0101_n/') { return $true }
        return $null
    })
    $p2 = Measure-Phase 'active-dungeon' $run $heartbeatFile $ActiveSeconds { param($sec) Send-ServerDriverCommand -Context $ctx -Command 'nextroom' }
    $probe2 = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-dungeon' -Arguments @('probe', "`"$steamIdFile`"", '8000') -TimeoutSeconds 30
    if ($probe2.ExitCode -ne 0) { throw "Dungeon probe failed (exit $($probe2.ExitCode))" }
    $p2.helloMs = if (($probe2.Lines -join ' ') -match 'elapsedMs=(\d+)') { [int]$Matches[1] } else { -1 }
    Write-ServerStep -Context $ctx -Message "probe-dungeon: helloMs=$($p2.helloMs)"
    $phases += $p2

    # Phase 3: Frozen empty session (S11)
    Send-ServerDriverCommand -Context $ctx -Command 'players 1'
    Start-Sleep -Milliseconds 600
    Send-ServerDriverCommand -Context $ctx -Command 'players 0'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'S11 play frozen' -Seconds 30 -PollMilliseconds 500 -Condition {
        if ((SrvLines) -match 'S11: play is frozen') { return $true }
        return $null
    })
    $p3 = Measure-Phase 'frozen-empty' $run $heartbeatFile $FrozenSeconds
    $phases += $p3

    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -TraceLogName 'res1-trace.log'
    $run = $null

    $observed.phases = $phases
    $observed.unityAudioDisabled = [bool]((Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'res1-server.log')) -match 'Unity audio disabled: True')
    $observed.audioSessions = @($audioSessions)
    $observed.audioLibrariesLoaded = @($audioModules)

    $anyUnresp = @($phases | Where-Object { $_.unresponsive -gt 0 }).Count
    $anyBadBeat = @($phases | Where-Object { $_.heartbeats -lt 5 -or $_.maxBeatGapMs -ge 5000 }).Count
    if ($ctx.ModErrorCount -eq 0 -and $observed.unityAudioDisabled -and $audioSessions.Count -eq 0 -and $audioModules.Count -eq 0 -and $anyUnresp -eq 0 -and $anyBadBeat -eq 0) {
        $outcome = 'VERIFIED'
    } else {
        [void]$failures.Add("Checks failed: modErrors=$($ctx.ModErrorCount), audioDisabled=$($observed.unityAudioDisabled), audioSessions=$($audioSessions.Count), audioLibs=$($audioModules.Count), unrespPhases=$anyUnresp, badBeatPhases=$anyBadBeat")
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
        -ProfileMode 'seeded-normal-hosting' `
        -SourceSave 'p1' `
        -Expectations @(
            'Measure CPU, memory, thread count, heartbeat intervals and Steam hello latency across idle town, active dungeon and S11 frozen empty states.',
            'Confirm headless audio-disabled configuration (0 audio sessions, 0 Windows audio libraries) and unchanged original saves.'
        ) `
        -Observed $observed `
        -Failures ($failures.ToArray()) `
        -SummaryObject $observed
    if ($rec.outcome -cne 'VERIFIED') { exit 1 }
}
