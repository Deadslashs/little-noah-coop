# Step 06 (S09, S23, S37). Uses only the isolated server and disposable profiles.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '06' -Scenario 'StartupGuards' -EvidenceCategory 'v0.5.0-b-startup-guards' `
    -Decisions @('S09', 'S23', 'S37') -WorkPrefix 'startupguards' -BuildDirectory $BuildDirectory
$outcome = 'FAIL'
$observed = [ordered]@{}
$failures = New-Object System.Collections.Generic.List[string]
$lockFile = Join-Path $ctx.ServerDir 'BepInEx\NoahCoop-server.lock'
$lockPaths = @($lockFile, ($lockFile + '.tmp'))
$lockBackups = @{}
$junction = Join-Path $ctx.WorkDir 'redirected'

function Require([bool]$Condition, [string]$Description) {
    if (!$Condition) { throw $Description }
    Write-ServerStep -Context $ctx -Message "ok: $Description"
}

function Copy-EarlyProfile([string]$Destination) {
    [void](New-Item -ItemType Directory -Path $Destination)
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $Destination
}

function Snapshot([string]$Directory) {
    @(Get-ChildItem -LiteralPath $Directory -Recurse -Force | Sort-Object FullName | ForEach-Object {
        $name = [IO.Path]::GetRelativePath($Directory, $_.FullName)
        if ($_.PSIsContainer) { "directory $name" }
        else { "$name $((Get-FileHash -LiteralPath $_.FullName).Hash)" }
    }) -join "`n"
}

function Get-ServerLines { Read-ServerLogLines -Path $ctx.Paths.Server }

function Clear-RunLogs {
    foreach ($entry in $ctx.Paths.PSObject.Properties) {
        if (Test-Path -LiteralPath $entry.Value -PathType Leaf) {
            Remove-Item -LiteralPath $entry.Value -Force
        }
    }
}

# Shared helper clears logs per launch and hardcodes -noah-server. These runs need
# a slot-session entry point or shared logs while the two contenders overlap.
function Start-GuardServer([string]$Tag, [string]$Arguments) {
    $unityLog = Join-Path $ctx.WorkDir "$Tag-unity.log"
    $argsText = "-batchmode -nographics -logFile `"$unityLog`" $Arguments -noah-dev-autostart"   # unattended entry (S10)
    $proc = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') `
        -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -ArgumentList $argsText -PassThru
    [void]$ctx.ActiveProcesses.Add($proc)
    $record = [pscustomobject]@{
        Tag = $Tag; Role = 'server'; Pid = $proc.Id; Process = $proc
        Arguments = (Format-ServerEvidenceText -Context $ctx -Text $argsText)
        UnityLogPath = $unityLog; StartedUtc = $proc.StartTime.ToUniversalTime().ToString('O'); StoppedUtc = $null
        ExitCode = $null; PeakWorkingSetMB = 0.0; CpuSeconds = 0.0
        RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false
    }
    [void]$ctx.Processes.Add($record)
    [void]$ctx.StartupOrder.Add("${Tag}:server")
    Write-ServerStep -Context $ctx -Message "$Tag server started, pid $($proc.Id)" -RecordAction
    return $record
}

function Stop-GuardServer($Run, [string]$ExpectedException = '') {
    $errorsBefore = $ctx.ModErrorCount
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $Run
    if ($ExpectedException -and $ctx.ModErrorCount -gt $errorsBefore) {
        $errors = @(Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$($Run.Tag)-errors.log"))
        if ($errors.Count -eq 1 -and $errors[0] -match "Server mode failed to start: System\.InvalidOperationException: $ExpectedException") {
            $ctx.ModErrorCount = $errorsBefore
            Write-ServerStep -Context $ctx -Message "$($Run.Tag) recorded only the expected startup refusal"
        }
    }
}

function Get-Status([string]$Profile) {
    (Read-ServerLogLines -Path (Join-Path $Profile 'NoahServer-status.txt')) -join "`n"
}

try {
    foreach ($path in $lockPaths) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $backup = Join-Path $ctx.WorkDir (Split-Path $path -Leaf)
            Copy-Item -LiteralPath $path -Destination $backup
            $lockBackups[$path] = $backup
        } else {
            $lockBackups[$path] = $null
        }
    }

    $target = Join-Path $ctx.WorkDir 'junction-target'
    Copy-EarlyProfile $target
    $targetBefore = Snapshot $target
    [void](New-Item -ItemType Junction -Path $junction -Target $target)
    $rejected = Start-GuardServer 'junction' "-noah-server `"$junction`" -noah-test-reference"
    Wait-ServerCondition -Context $ctx -ProcessRecord $rejected -Description 'junction startup refusal' -Seconds 45 -AllowProcessExit -Condition { $false } | Out-Null
    Stop-GuardServer $rejected 'The server profile must not be redirected through a link\.'
    $junctionErrors = @(Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'junction-errors.log'))
    $unchanged = $targetBefore -ceq (Snapshot $target)
    $observed.junction = [ordered]@{ exitCode = $rejected.ExitCode; targetUnchanged = $unchanged; errors = $junctionErrors }
    Require ($rejected.ExitCode -eq 3 -and !((Get-ServerLines) -match 'Server mode\. Profile|Status ready:|Starting dungeon')) 'junction startup refuses the linked profile with exit code 3'
    Require $unchanged 'junction target received no files or changes'
    Require (!(Test-Path -LiteralPath $lockFile)) 'junction refusal released the host lock record'

    Clear-RunLogs
    $profiles = @((Join-Path $ctx.WorkDir 'race-a'), (Join-Path $ctx.WorkDir 'race-b'))
    $before = @()
    foreach ($profile in $profiles) {
        Copy-EarlyProfile $profile
        $before += ,(Snapshot $profile)
    }
    $both = @(
        (Start-GuardServer 'race-a' "-noah-server `"$($profiles[0])`" -noah-test-reference")
        (Start-GuardServer 'race-b' "-noah-server `"$($profiles[1])`" -noah-test-reference")
    )
    Wait-ServerCondition -Context $ctx -Description 'one racing process exits and the other reaches ready' -Seconds 150 -Condition {
        if ($both[0].Process.HasExited -and $both[1].Process.HasExited) { throw 'Both racing processes exited' }
        $exitCount = @($both | Where-Object { $_.Process.HasExited }).Count
        $ready = @(Get-ServerLines | Where-Object { $_ -match 'Server ready:' }).Count
        $exitCount -eq 1 -and $ready -ge 1
    } | Out-Null
    $winnerIndex = if ($both[0].Process.HasExited) { 1 } else { 0 }
    $winner = $both[$winnerIndex]
    $loser = $both[1 - $winnerIndex]
    $lock = (Read-ServerLogLines -Path $lockFile) -join "`n"
    $raceLines = @(Get-ServerLines)
    $refusal = @($raceLines -match 'Another co-op server is already running on this PC')
    $loserUnchanged = $before[1 - $winnerIndex] -ceq (Snapshot $profiles[1 - $winnerIndex])
    $readyStatus = Get-Status $profiles[$winnerIndex]
    $observed.race = [ordered]@{
        winner = $winner.Tag; loser = $loser.Tag; loserExitCode = $loser.Process.ExitCode
        launchGapMs = [Math]::Abs(([DateTimeOffset]::Parse($both[1].StartedUtc) - [DateTimeOffset]::Parse($both[0].StartedUtc)).TotalMilliseconds)
        hostLock = $lock; refusal = $refusal; winnerStatus = $readyStatus; loserUnchanged = $loserUnchanged
    }
    Require ($observed.race.launchGapMs -lt 2000) 'both contenders were launched simultaneously within two seconds'
    Require ($loser.Process.ExitCode -eq 3 -and $refusal.Count -eq 1) 'one contender exits 3 and logs exactly one lock refusal'
    Require ($loserUnchanged -and !$winner.Process.HasExited -and $lock -match "pid=$($winner.Pid)\b" -and
        $readyStatus -match '(?m)^state=ready$' -and @($raceLines -match 'Server ready:').Count -eq 1) 'only the owning process reaches ready and the losing profile is unchanged'
    Stop-GuardServer $winner 'A co-op server is already running on this PC\.'
    # Both contenders share the installation logs. Record the refused exit without
    # counting the combined logs again.
    $loser.ExitCode = $loser.Process.ExitCode
    $loser.StoppedUtc = $loser.Process.ExitTime.ToUniversalTime().ToString('O')
    $loser.Stopped = $true

    Clear-RunLogs
    $template = Join-Path $ctx.WorkDir 'template'
    Copy-EarlyProfile $template
    $seedDir = Join-Path $ctx.WorkDir 'seed'
    Copy-EarlyProfile $seedDir
    $seed = Join-Path $seedDir 'SaveData00.sav'
    (Get-Item -LiteralPath $seed).IsReadOnly = $true
    $slotHash = (Get-FileHash -LiteralPath (Join-Path $template 'SaveData00.sav')).Hash
    $systemHash = (Get-FileHash -LiteralPath (Join-Path $template 'SystemSave.sav')).Hash
    $sessionRoot = Join-Path $ctx.WorkDir 'sessions'
    $sessionArgs = "-noah-sessions `"$sessionRoot`" -noah-slot 1 -noah-playthrough aaaa1111 -noah-seed `"$seed`"" +
        " -noah-session-template `"$template`" -noah-template $slotHash -noah-system-template $systemHash"
    $session = Start-GuardServer 'session-create' $sessionArgs
    Wait-ServerCondition -Context $ctx -ProcessRecord $session -Description 'fresh slot-session room checkpoint' -Seconds 150 -Condition {
        Get-ServerLines | Where-Object { $_ -match 'Room checkpoint: stg_\S+ saved to slot 1: True' } | Select-Object -First 1
    } | Out-Null
    Start-Sleep -Seconds 2
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $checkpoint = Wait-ServerCondition -Context $ctx -ProcessRecord $session -Description 'checkpoint beyond the entrance' -Seconds 60 -Condition {
        Get-ServerLines | Where-Object { $_ -match 'Room checkpoint: stg_\S+ saved to slot 1: True' } | Select-Object -Skip 1 -First 1
    }
    $map = [regex]::Match($checkpoint,'Room checkpoint: stg_[^/]+/(\S+) ').Groups[1].Value
    Require ($map -and $map -notmatch '_A_sta$') "native room change recorded a non-entrance checkpoint in $map"
    Start-Sleep -Seconds 2
    Stop-GuardServer $session

    # The Step 04 certificate is tied to this profile path, slot and ordered
    # native flag schema. The early template is also the seed, so reuse the real
    # issued certificate while replacing just the checkpoint with its town copy.
    $current = Join-Path $sessionRoot 'slot-1\current'
    $marker = Join-Path $current 'NoahServer.txt'
    $room = Join-Path $current 'NoahServer-room.txt'
    $save = Join-Path $current 'SaveData00.sav'
    $markerHash = (Get-FileHash -LiteralPath $marker).Hash
    $roomHash = (Get-FileHash -LiteralPath $room).Hash
    Require ((Get-FileHash -LiteralPath $save).Hash -ne $slotHash) 'the fixture has a real dungeon checkpoint before substitution'
    $original = Join-Path $ctx.WorkDir 'original-checkpoint.sav'
    Copy-Item -LiteralPath $save -Destination $original
    Copy-Item -LiteralPath (Join-Path $template 'SaveData00.sav') -Destination $save -Force
    Clear-RunLogs
    $resume = Start-GuardServer 'session-resume' $sessionArgs
    Wait-ServerCondition -Context $ctx -ProcessRecord $resume -Description 'unexpected town resume blocked' -Seconds 100 -Condition {
        @((Get-ServerLines) -match 'Initialization blocked: Slot returned to town').Count -gt 0 -and
            (Get-Status $current) -match '(?m)^state=blocked$'
    } | Out-Null
    Start-Sleep -Seconds 6
    $resumeLines = @(Get-ServerLines)
    $status = Get-Status $current
    $observed.resume = [ordered]@{
        status = $status
        validated = [bool]($resumeLines -match 'Validated existing world:')
        blocked = @($resumeLines -match 'Initialization blocked: Slot returned to town')
        premature = @($resumeLines -match 'Status ready:|Server ready:|Starting dungeon|Room checkpoint:')
    }
    Require ($observed.resume.validated -and $observed.resume.blocked.Count -eq 1) 'valid certificate and native town load reach the specific resume guard'
    Require ($observed.resume.premature.Count -eq 0 -and $status -match '(?m)^state=blocked$') 'unexpected town never reports ready or starts a dungeon'
    Stop-GuardServer $resume
    Require (((Get-FileHash -LiteralPath $marker).Hash -ceq $markerHash) -and
        ((Get-FileHash -LiteralPath $room).Hash -ceq $roomHash) -and
        ((Get-FileHash -LiteralPath $save).Hash -ceq $slotHash)) 'blocked resume preserves the marker, room record and substituted save'

    # Positive control using the exact same room record. The native save loads at the
    # entrance first. The server must not advertise that intermediate location.
    Copy-Item -LiteralPath $original -Destination $save -Force
    Clear-RunLogs
    $valid = Start-GuardServer 'session-valid' $sessionArgs
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $valid -Description 'readiness in the recorded room' -Seconds 90 -Condition {
        (Get-Status $current) -match '(?m)^state=ready$'
    })
    $log = @(Get-ServerLines)
    $pin = $log | Where-Object { $_ -match "Server Noah pinned in the middle of $([regex]::Escape($map)) at " } | Select-Object -First 1
    $ready = $log | Where-Object { $_ -match 'Status ready:|Server ready:' } | Select-Object -First 1
    $observed.validResume = @{ map = $map; pin = $pin; ready = $ready }
    Require ($pin -and $ready -and $pin.Substring(0,28) -lt $ready.Substring(0,28) -and
        ($log -match 'Resuming in the checkpoint room') -and !($log -match 'Starting dungeon|Initialization blocked:')) 'valid resume reports ready only after Noah reaches the recorded room'
    Stop-GuardServer $valid
    if ($ctx.ModErrorCount -eq 0) { $outcome = 'VERIFIED' }
    else { $failures.Add('Unexpected mod errors were recorded.') }
} catch {
    $failures.Add($_.Exception.Message)
    Write-ServerStep -Context $ctx -Message "FAILED: $($_.Exception.Message)"
} finally {
    foreach ($run in $ctx.Processes) {
        if (!$run.Stopped) {
            try { Stop-GuardServer $run }
            catch { $ctx.CleanupErrors++; Write-Warning $_ }
        }
    }
    if (@($ctx.ActiveProcesses | Where-Object { ! $_.HasExited }).Count -eq 0) {
        foreach ($path in $lockBackups.Keys) {
            try {
                if ($lockBackups[$path]) { Copy-Item -LiteralPath $lockBackups[$path] -Destination $path -Force }
                elseif (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
            } catch { $ctx.CleanupErrors++; Write-Warning $_ }
        }
    }
    # Unlink only this test's junction and never recurse through the target.
    try {
        if ((Get-Item -LiteralPath $junction -Force -ErrorAction SilentlyContinue).LinkType -eq 'Junction') {
            [IO.Directory]::Delete($junction, $false)
        }
    } catch { $ctx.CleanupErrors++; Write-Warning $_ }
    $record = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'startup-guards' -SourceSave 'early' `
        -Expectations @('Refuse linked profiles, pick exactly one concurrent starter, and block instead of accepting a town load for an existing dungeon checkpoint.') `
        -Observed $observed -Failures $failures.ToArray()
    if ($record.outcome -ne 'VERIFIED') { exit 1 }
}
