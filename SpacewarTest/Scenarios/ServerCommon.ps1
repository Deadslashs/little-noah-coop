# Shared automation, isolation, resource sampling and evidence recording for v0.5.0-b server tests.
# Dot-source in test scenarios: . "$PSScriptRoot\ServerCommon.ps1"
# Compatible with Windows PowerShell 5.1 and PowerShell 7+. Testing only; see docs/TESTING.md.

. "$PSScriptRoot\Assert-ServerEvidence.ps1"

function Get-SourceSaveSnapshot {
    [CmdletBinding()]
    param(
        [string]$RealDir,
        [string]$EarlyDir
    )

    $entries = New-Object System.Collections.ArrayList
    $realCount = 0
    $earlyCount = 0

    if ($RealDir -and (Test-Path -LiteralPath $RealDir -PathType Container)) {
        foreach ($file in @(Get-ChildItem -LiteralPath $RealDir -File -Filter '*.sav' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
            [void]$entries.Add("real/$($file.Name) $hash")
            $realCount++
        }
    }
    if ($EarlyDir -and (Test-Path -LiteralPath $EarlyDir -PathType Container)) {
        foreach ($file in @(Get-ChildItem -LiteralPath $EarlyDir -File -Filter '*.sav' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
            [void]$entries.Add("early/$($file.Name) $hash")
            $earlyCount++
        }
    }

    [pscustomobject][ordered]@{
        entries        = @($entries.ToArray())
        realSaveCount  = $realCount
        earlySaveCount = $earlyCount
    }
}

function Compare-SourceSaveSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Before,
        [Parameter(Mandatory)]$After
    )

    $diffs = New-Object System.Collections.ArrayList
    $beforeMap = @{}
    $afterMap = @{}
    foreach ($line in @($Before.entries)) {
        $parts = $line -split ' ', 2
        $beforeMap[$parts[0]] = $parts[1]
    }
    foreach ($line in @($After.entries)) {
        $parts = $line -split ' ', 2
        $afterMap[$parts[0]] = $parts[1]
    }
    foreach ($key in @($beforeMap.Keys + $afterMap.Keys | Sort-Object -Unique)) {
        if (!$beforeMap.ContainsKey($key)) {
            [void]$diffs.Add("added: $key")
        } elseif (!$afterMap.ContainsKey($key)) {
            [void]$diffs.Add("removed: $key")
        } elseif ($beforeMap[$key] -cne $afterMap[$key]) {
            [void]$diffs.Add("modified: $key")
        }
    }

    [pscustomobject][ordered]@{
        unchanged      = ($diffs.Count -eq 0)
        realSaveCount  = [int]$After.realSaveCount
        earlySaveCount = [int]$After.earlySaveCount
        differences    = @($diffs.ToArray())
    }
}

function Format-ServerEvidenceText {
    [CmdletBinding()]
    param(
        $Context,
        [AllowNull()][string]$Text
    )

    if ($null -eq $Text) { return $null }
    $result = $Text

    $replacements = New-Object System.Collections.ArrayList
    if ($Context -and $Context.WorkDir) {
        [void]$replacements.Add(@{ From = [string]$Context.WorkDir; To = '<work>' })
    }
    if ($Context -and $Context.Root) {
        [void]$replacements.Add(@{ From = [string]$Context.Root; To = '<repo>' })
    }
    if ($env:USERPROFILE) {
        [void]$replacements.Add(@{ From = [string]$env:USERPROFILE; To = '%USERPROFILE%' })
    }

    foreach ($pair in $replacements) {
        $raw = $pair.From.TrimEnd('\', '/')
        if ([string]::IsNullOrEmpty($raw)) { continue }
        foreach ($variant in @($raw, $raw.Replace('\', '\\'), $raw.Replace('\', '/'))) {
            $result = [regex]::Replace($result, [regex]::Escape($variant), $pair.To, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
    }

    # Mask universe-1 Steam64 IDs: individual (7656..., 17d), game server (8556..., 17d), anonymous game server (90..., 17d), lobby/chat (108-112..., 18d).
    $result = [regex]::Replace($result, '\b(?:7656\d{9}|8556\d{9}|90\d{11}|10[89]\d{11}|11[0-2]\d{11})(\d{4})\b', '...$1')
    return $result
}

function ConvertTo-SanitizedEvidenceValue {
    [CmdletBinding()]
    param(
        $Context,
        $Value
    )

    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) {
        return (Format-ServerEvidenceText -Context $Context -Text $Value)
    }
    if ($Value -is [bool] -or $Value -is [ValueType]) {
        return $Value
    }
    if ($Value -is [Collections.IDictionary]) {
        $copy = [ordered]@{}
        foreach ($k in $Value.Keys) {
            $cleanKey = Format-ServerEvidenceText -Context $Context -Text ([string]$k)
            $copy[$cleanKey] = ConvertTo-SanitizedEvidenceValue -Context $Context -Value $Value[$k]
        }
        return [pscustomobject]$copy
    }
    if ($Value -is [Collections.IEnumerable]) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) {
            [void]$items.Add((ConvertTo-SanitizedEvidenceValue -Context $Context -Value $item))
        }
        return ,$items.ToArray()
    }
    if ($Value -is [psobject]) {
        $copy = [ordered]@{}
        foreach ($prop in $Value.PSObject.Properties) {
            $copy[$prop.Name] = ConvertTo-SanitizedEvidenceValue -Context $Context -Value $prop.Value
        }
        return [pscustomobject]$copy
    }
    return (Format-ServerEvidenceText -Context $Context -Text ([string]$Value))
}

function Write-ServerStep {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$Message,
        [switch]$RecordAction
    )

    $clean = Format-ServerEvidenceText -Context $Context -Text $Message
    $line = "$([DateTime]::UtcNow.ToString('O')) $clean"
    Add-Content -LiteralPath (Join-Path $Context.EvidenceDir 'steps.log') -Value $line -Encoding UTF8
    Write-Host $line
    if ($RecordAction) {
        [void]$Context.Actions.Add($clean)
    }
}

function Restore-ServerSandbox($Context) {
    foreach ($entry in @($Context.PluginBackups)) {
        try {
            if ($entry.Existed) {
                # A crashed game, and Windows' error report on it, hold its files for a while.
                for ($try = 1; ; $try++) {
                    try { Copy-Item -LiteralPath $entry.Backup -Destination $entry.Target -Force -ErrorAction Stop; break }
                    catch { if ($try -ge 60) { throw }; Start-Sleep 1 }
                }
                $restoredHash = (Get-FileHash -LiteralPath $entry.Target -Algorithm SHA256).Hash
                $expectedHash = (Get-FileHash -LiteralPath $entry.Backup -Algorithm SHA256).Hash
                if ($restoredHash -cne $expectedHash) {
                    throw "Hash mismatch restoring $($entry.Target)"
                }
            } else {
                if (Test-Path -LiteralPath $entry.Target -PathType Leaf) {
                    Remove-Item -LiteralPath $entry.Target -Force
                }
            }
        } catch {
            $Context.CleanupErrors++
            $Context | Add-Member -NotePropertyName RestoreFailed -NotePropertyValue $true -Force
            Write-Warning "Plugin backup restore failed: $_"
        }
    }

    foreach ($origPath in @($Context.PriorFiles.Keys)) {
        try {
            $savedPath = $Context.PriorFiles[$origPath]
            if (Test-Path -LiteralPath $savedPath -PathType Leaf) {
                Move-Item -LiteralPath $savedPath -Destination $origPath -Force
            }
        } catch {
            $Context.CleanupErrors++
            Write-Warning "Prior sandbox log restore failed for ${origPath}: $_"
        }
    }

}

function New-ServerTestContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Step,
        [Parameter(Mandatory)][string]$Scenario,
        [Parameter(Mandatory)][string]$EvidenceCategory,
        [Parameter(Mandatory)][string[]]$Decisions,
        [string]$WorkPrefix = 'run',
        [string]$BuildDirectory,
        [string]$Stamp,
        [string]$EvidenceRootDir,
        [string]$RealSavesDir,
        [string]$EarlySavesDir,
        [hashtable]$Environment,
        [switch]$SkipDriver,
        [switch]$SkipModDeploy,
        [switch]$SkipServerCopy,
        [switch]$SkipSteamCheck,
        [switch]$SkipGameRunningCheck
    )

    $root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    if (!$SkipGameRunningCheck -and (Get-Process -Name LittleNoah -ErrorAction SilentlyContinue)) {
        throw 'Close every copy of Little Noah before running server acceptance checks.'
    }
    if (!$SkipSteamCheck -and !(Get-Process -Name steam -ErrorAction SilentlyContinue)) {
        throw 'Desktop Steam is required before running live server acceptance checks.'
    }

    $serverDir = Join-Path $root 'SpacewarTest\Dual\Server'
    if (!$SkipServerCopy) {
        if (!(Test-Path -LiteralPath (Join-Path $serverDir 'LittleNoah.exe') -PathType Leaf)) {
            & (Join-Path $root 'SpacewarTest\New-ServerCopy.ps1') | Out-Host
        }
        $serverDir = (Resolve-Path -LiteralPath $serverDir).Path
    }

    if ([string]::IsNullOrWhiteSpace($Stamp)) {
        $Stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
    }
    $evidenceBase = if ($EvidenceRootDir) { $EvidenceRootDir } else { Join-Path $root 'SpacewarTest\Evidence' }
    if ($Stamp -notmatch '^[a-zA-Z0-9_-]+$' -or $WorkPrefix -notmatch '^[a-zA-Z0-9_-]+$' -or
        $EvidenceCategory -notmatch '^[a-zA-Z0-9_.-]+([\\/][a-zA-Z0-9_.-]+)*$' -or $EvidenceCategory -match '(^|[\\/])\.\.?([\\/]|$)') {
        throw 'Invalid server test directory name'
    }
    $category = (New-Item -ItemType Directory -Path (Join-Path $evidenceBase $EvidenceCategory) -Force).FullName
    $evidenceDir = (New-Item -ItemType Directory -Path (Join-Path $category $Stamp) -ErrorAction Stop).FullName
    $workBase = if ($SkipServerCopy) {
        Join-Path ([IO.Path]::GetTempPath()) "noah-$WorkPrefix-$Stamp"
    } else {
        Join-Path $serverDir "Profiles\$WorkPrefix-$Stamp"
    }
    New-Item -ItemType Directory -Path (Split-Path $workBase -Parent) -Force | Out-Null
    $workDir = (New-Item -ItemType Directory -Path $workBase -ErrorAction Stop).FullName
    $priorDir = (New-Item -ItemType Directory -Path (Join-Path $workDir 'prior') -Force).FullName
    $backupDir = (New-Item -ItemType Directory -Path (Join-Path $workDir 'backups') -Force).FullName

    $realSaves = if ($RealSavesDir) { $RealSavesDir } else { Join-Path $env:USERPROFILE 'AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise' }
    $earlySaves = if ($EarlySavesDir) { $EarlySavesDir } else { Join-Path $root 'SpacewarTest\FreshSave' }
    $beforeSaves = Get-SourceSaveSnapshot -RealDir $realSaves -EarlyDir $earlySaves

    $driverDir = Join-Path $serverDir 'SpacewarTest\GameDriver'
    $paths = [pscustomobject][ordered]@{
        Trace   = Join-Path $driverDir 'trace.log'
        Command = Join-Path $driverDir 'command.txt'
        Server  = Join-Path $serverDir 'BepInEx\NoahCoop-server.log'
        Phase   = Join-Path $serverDir 'BepInEx\NoahCoop-phase.log'
        Mod     = Join-Path $serverDir 'BepInEx\LogOutput.log'
        Hang    = Join-Path $serverDir 'BepInEx\NoahCoop-hang.log'
    }

    $priorFiles = @{}
    $pluginBackups = @()
    $noahSha = 'not-applicable'
    $noahShort = 'not-applicable'
    $driverSha = 'not-loaded'
    $driverShort = 'not-loaded'

    try {
        if (!$SkipServerCopy) {
            New-Item -ItemType Directory -Path $driverDir -Force | Out-Null
            $modDest = Join-Path $serverDir 'BepInEx\plugins\NoahCoop\NoahCoop.dll'
            $drvDest = Join-Path $serverDir 'BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll'
            New-Item -ItemType Directory -Path (Split-Path $modDest -Parent), (Split-Path $drvDest -Parent) -Force | Out-Null

            $modSrc = if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahCoop.dll' } else { Join-Path $root 'NoahCoop\bin\Release\net6.0\NoahCoop.dll' }
            $drvSrc = if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahTestDriver.dll' } else { Join-Path $root 'SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll' }

            $plugins = @(
                @{ Target = $modDest; Source = $modSrc; Deploy = (!$SkipModDeploy); Remove = $false; Name = 'NoahCoop.dll' },
                @{ Target = $drvDest; Source = $drvSrc; Deploy = (!$SkipDriver -and !$SkipModDeploy); Remove = [bool]$SkipDriver; Name = 'NoahTestDriver.dll' }
            )
            foreach ($entry in $plugins) {
                if ($entry.Deploy -and !(Test-Path -LiteralPath $entry.Source -PathType Leaf)) {
                    throw "Missing $($entry.Source). Build with -c Release -p:SkipDeploy=true first."
                }
            }
            foreach ($prop in $paths.PSObject.Properties) {
                $p = [string]$prop.Value
                if (Test-Path -LiteralPath $p -PathType Leaf) {
                    $dest = Join-Path $priorDir (Split-Path $p -Leaf)
                    Move-Item -LiteralPath $p -Destination $dest -Force
                    $priorFiles[$p] = $dest
                }
            }

            foreach ($entry in $plugins) {
                $existed = Test-Path -LiteralPath $entry.Target -PathType Leaf
                $backupFile = Join-Path $backupDir $entry.Name
                if ($existed) {
                    Copy-Item -LiteralPath $entry.Target -Destination $backupFile -Force
                }
                $pluginBackups += [pscustomobject]@{
                    Target  = $entry.Target
                    Backup  = $backupFile
                    Existed = $existed
                }
                if ($entry.Remove) {
                    if (Test-Path -LiteralPath $entry.Target -PathType Leaf) {
                        Remove-Item -LiteralPath $entry.Target -Force
                    }
                } elseif ($entry.Deploy) {
                    if (!(Test-Path -LiteralPath $entry.Source -PathType Leaf)) {
                        throw "Built plugin not found: $($entry.Source). Build with -c Release -p:SkipDeploy=true first."
                    }
                    Copy-Item -LiteralPath $entry.Source -Destination $entry.Target -Force
                }
            }

            if (Test-Path -LiteralPath $modDest -PathType Leaf) {
                $noahSha = (Get-FileHash -LiteralPath $modDest -Algorithm SHA256).Hash.ToUpperInvariant()
                $noahShort = $noahSha.Substring(0, 12)
            }
            if (!$SkipDriver -and (Test-Path -LiteralPath $drvDest -PathType Leaf)) {
                $driverSha = (Get-FileHash -LiteralPath $drvDest -Algorithm SHA256).Hash.ToUpperInvariant()
                $driverShort = $driverSha.Substring(0, 12)
            }
        }

        $env:SteamAppId = '1883260'
        $env:SteamGameId = '1883260'
        foreach ($varName in @(
            'NOAH_DUAL', 'NOAH_QA_INPUT', 'NOAH_GOD', 'NOAH_LOAD', 'NOAH_SESSION', 'NOAH_BRIDGE',
            'NOAH_STORY_AUDIT', 'NOAH_BOSS_AUDIT', 'NOAH_SAVE_AUDIT', 'NOAH_FAILURE_AUDIT', 'NOAH_TEST_ENEMIES_ACT'
        )) {
            Remove-Item -Path "env:$varName" -ErrorAction SilentlyContinue
        }
        if ($Environment) {
            foreach ($key in $Environment.Keys) {
                if ($null -eq $Environment[$key]) {
                    Remove-Item -Path "env:$key" -ErrorAction SilentlyContinue
                } else {
                    Set-Item -Path "env:$key" -Value ([string]$Environment[$key])
                }
            }
        }

        $ctx = [pscustomobject][ordered]@{
            Step             = $Step
            Scenario         = $Scenario
            Decisions        = @($Decisions)
            Stamp            = $Stamp
            Root             = $root
            ServerDir        = $serverDir
            DriverDir        = $driverDir
            EvidenceDir      = $evidenceDir
            WorkDir          = $workDir
            RealSaves        = $realSaves
            EarlySaves       = $earlySaves
            BeforeSaves      = $beforeSaves
            Paths            = $paths
            PriorFiles       = $priorFiles
            PluginBackups    = $pluginBackups
            TestDriverLoaded = (!$SkipServerCopy -and !$SkipDriver)
            Build            = [ordered]@{
                noahCoopSha256   = $noahSha
                noahCoopShort    = $noahShort
                testDriverSha256 = $driverSha
                testDriverShort  = $driverShort
                steamProbeSha256 = 'not-used'
                steamProbeShort  = 'not-used'
            }
            ProbeExe         = $null
            ProbeBinDir      = $null
            Actions          = (New-Object System.Collections.ArrayList)
            StartupOrder     = (New-Object System.Collections.ArrayList)
            Processes        = (New-Object System.Collections.ArrayList)
            ActiveProcesses  = (New-Object System.Collections.ArrayList)
            ModErrorCount    = 0
            HangCount        = 0
            CleanupErrors    = 0
            Completed        = $false
        }

        Write-ServerStep -Context $ctx -Message "Evidence $Stamp ($Scenario, step $Step). NoahCoop=$noahShort TestDriver=$driverShort" -RecordAction
        return $ctx
    } catch {
        Restore-ServerSandbox ([pscustomobject]@{ PluginBackups=$pluginBackups; PriorFiles=$priorFiles; CleanupErrors=0 })
        throw
    }
}

function Read-ServerLogLines {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return @(Get-Content -LiteralPath $Path -ErrorAction SilentlyContinue)
}

function Send-ServerDriverCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$Command
    )

    $target = $Context.Paths.Command
    $dir = Split-Path -Path $target -Parent
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $tmp = Join-Path $dir ("cmd-" + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($tmp, $Command, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $tmp -Destination $target -Force
    } finally {
        if (Test-Path -LiteralPath $tmp -PathType Leaf) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
    Write-ServerStep -Context $Context -Message "command: $Command" -RecordAction
}

function Update-ServerProcessMetrics {
    [CmdletBinding()]
    param($ProcessRecord)

    if ($null -eq $ProcessRecord -or $null -eq $ProcessRecord.Process) { return }
    $p = $ProcessRecord.Process
    try {
        $p.Refresh()
        if (!$p.HasExited) {
            $wsMb = [Math]::Round($p.WorkingSet64 / 1MB, 1)
            if ($wsMb -gt $ProcessRecord.PeakWorkingSetMB) { $ProcessRecord.PeakWorkingSetMB = $wsMb }
            $ProcessRecord.CpuSeconds = [Math]::Round($p.TotalProcessorTime.TotalSeconds, 2)
            if ($p.Responding) { $ProcessRecord.RespondingSamples++ } else { $ProcessRecord.UnresponsiveSamples++ }
        }
    } catch { }
}

function Wait-ServerCondition {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        $ProcessRecord,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][int]$Seconds,
        [Parameter(Mandatory)][scriptblock]$Condition,
        [int]$PollMilliseconds = 500,
        [switch]$AllowProcessExit,
        [scriptblock]$OnPoll
    )

    $proc = if ($ProcessRecord -and $ProcessRecord.PSObject.Properties['Process']) { $ProcessRecord.Process } else { $ProcessRecord }
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        if ($ProcessRecord -and $ProcessRecord.PSObject.Properties['Process']) {
            Update-ServerProcessMetrics -ProcessRecord $ProcessRecord
        }
        if ($OnPoll) { & $OnPoll }
        if ($global:NoahGuard) { & $global:NoahGuard }
        $value = & $Condition
        if ($value) { return $value }
        if ($proc -and $proc.HasExited) {
            if ($AllowProcessExit) { return $null }
            throw "Server process $($proc.Id) exited (code $($proc.ExitCode)) while waiting for $Description"
        }
        Start-Sleep -Milliseconds $PollMilliseconds
    }
    throw "Timed out after ${Seconds}s waiting for $Description"
}

function Invoke-ServerDriverQuery {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        $ProcessRecord,
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$Pattern,
        [int]$Seconds = 15
    )

    $tracePath = $Context.Paths.Trace
    $seen = @(Read-ServerLogLines -Path $tracePath | Where-Object { $_ -match $Pattern }).Count
    Send-ServerDriverCommand -Context $Context -Command $Command
    Wait-ServerCondition -Context $Context -ProcessRecord $ProcessRecord -Description "driver reply to '$Command'" -Seconds $Seconds -Condition {
        $matchesNow = @(Read-ServerLogLines -Path $tracePath | Where-Object { $_ -match $Pattern })
        if ($matchesNow.Count -gt $seen) { return $matchesNow[-1] }
        return $null
    }
}

function Start-IsolatedServerProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$ProfileDir,
        [string]$SeedFile,
        [string]$ExtraArguments,
        [string]$UnityLogPath,
        # Step 08 (S02, S10): unattended tests enter a dungeon automatically (-noah-dev-autostart).
        # -NormalHosting launches as P1's Host Co-op would: runs start only on P1's start command.
        [switch]$NormalHosting
    )

    foreach ($prop in $Context.Paths.PSObject.Properties) {
        $p = [string]$prop.Value
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            Remove-Item -LiteralPath $p -Force -ErrorAction Stop
        }
    }

    if ([string]::IsNullOrWhiteSpace($UnityLogPath)) {
        $UnityLogPath = Join-Path $Context.WorkDir "$Tag-unity.log"
    }
    $argString = "-batchmode -nographics -logFile `"$UnityLogPath`" -noah-server `"$ProfileDir`""
    if (![string]::IsNullOrWhiteSpace($SeedFile)) {
        $argString += " -noah-seed `"$SeedFile`""
    }
    # Only these disposable native-reference runs may omit the host seed.
    if ([string]::IsNullOrWhiteSpace($SeedFile)) {
        $argString += " -noah-test-reference"
    } else {
        $slotHash = (Get-FileHash -LiteralPath (Join-Path $Context.EarlySaves 'SaveData00.sav')).Hash
        $systemHash = (Get-FileHash -LiteralPath (Join-Path $Context.EarlySaves 'SystemSave.sav')).Hash
        $argString += " -noah-template $slotHash -noah-system-template $systemHash"
    }
    if (![string]::IsNullOrWhiteSpace($ExtraArguments)) {
        $argString += " $($ExtraArguments.Trim())"
    }
    if (!$NormalHosting) { $argString += ' -noah-dev-autostart' }

    $exe = Join-Path $Context.ServerDir 'LittleNoah.exe'
    $proc = Start-Process -FilePath $exe -WorkingDirectory $Context.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $argString
    $null = $proc.Handle

    $record = [pscustomobject]@{
        Tag                 = $Tag
        Role                = 'server'
        Pid                 = $proc.Id
        Process             = $proc
        Arguments           = (Format-ServerEvidenceText -Context $Context -Text $argString)
        UnityLogPath        = $UnityLogPath
        StartedUtc          = [DateTime]::UtcNow.ToString('O')
        StoppedUtc          = $null
        ExitCode            = $null
        PeakWorkingSetMB    = 0.0
        CpuSeconds          = 0.0
        RespondingSamples   = 0
        UnresponsiveSamples = 0
        Stopped             = $false
    }

    [void]$Context.StartupOrder.Add("$Tag`:server")
    [void]$Context.Processes.Add($record)
    [void]$Context.ActiveProcesses.Add($proc)
    Write-ServerStep -Context $Context -Message "$Tag server started without graphics, pid $($proc.Id)" -RecordAction
    return $record
}

function Stop-IsolatedServerProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)]$ProcessRecord,
        [string]$ServerFilter,
        [string]$TraceFilter,
        [string]$TraceExcludeFilter,
        [string]$ServerLogName,
        [string]$ModLogName,
        [string]$PhaseLogName,
        [string]$TraceLogName,
        [string]$HangLogName,
        [switch]$KeepUnityLogTailOnUnexpectedExit
    )

    if ($ProcessRecord.Stopped) { return }
    Update-ServerProcessMetrics -ProcessRecord $ProcessRecord
    $proc = $ProcessRecord.Process
    $tag = $ProcessRecord.Tag
    $exitedBeforeStop = $proc.HasExited

    if (!$proc.HasExited) {
        try {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
            [void]$proc.WaitForExit(20000)
        } catch { }
    }
    if (!$proc.HasExited) { throw "Server process $($proc.Id) did not stop" }
    Start-Sleep -Milliseconds 900

    $ProcessRecord.Stopped = $true
    $ProcessRecord.StoppedUtc = [DateTime]::UtcNow.ToString('O')
    try { $ProcessRecord.ExitCode = $proc.ExitCode } catch { $ProcessRecord.ExitCode = $null }

    if ($exitedBeforeStop -and $KeepUnityLogTailOnUnexpectedExit -and (Test-Path -LiteralPath $ProcessRecord.UnityLogPath -PathType Leaf)) {
        $tailLines = @(Get-Content -LiteralPath $ProcessRecord.UnityLogPath -Tail 80 | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text $_ })
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir "$tag-unity-exit.log") -Value $tailLines -Encoding UTF8
        Write-ServerStep -Context $Context -Message "$tag exited on its own (code $($ProcessRecord.ExitCode)); unity log tail saved"
    }

    if (!$ServerLogName) { $ServerLogName = "$tag-server.log" }
    if (!$ModLogName)    { $ModLogName    = "$tag-mod.log" }
    if (!$PhaseLogName)  { $PhaseLogName  = "$tag-phase.log" }
    if (!$TraceLogName)  { $TraceLogName  = "$tag-trace.log" }
    if (!$HangLogName)   { $HangLogName   = "$tag-hang.log" }

    if (Test-Path -LiteralPath $Context.Paths.Server -PathType Leaf) {
        $srvLines = Read-ServerLogLines -Path $Context.Paths.Server
        if ($ServerFilter) { $srvLines = @($srvLines | Where-Object { $_ -match $ServerFilter }) }
        $srvLines = @($srvLines | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text ($_.TrimEnd()) })
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir $ServerLogName) -Value $srvLines -Encoding UTF8
    }

    if (Test-Path -LiteralPath $Context.Paths.Phase -PathType Leaf) {
        $phaseLines = @(Read-ServerLogLines -Path $Context.Paths.Phase | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text ($_.TrimEnd()) })
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir $PhaseLogName) -Value $phaseLines -Encoding UTF8
    }

    if (Test-Path -LiteralPath $Context.Paths.Trace -PathType Leaf) {
        $trLines = Read-ServerLogLines -Path $Context.Paths.Trace
        if ($TraceFilter) { $trLines = @($trLines | Where-Object { $_ -match $TraceFilter }) }
        if ($TraceExcludeFilter) { $trLines = @($trLines | Where-Object { $_ -notmatch $TraceExcludeFilter }) }
        $trLines = @($trLines | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text ($_.TrimEnd()) })
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir $TraceLogName) -Value $trLines -Encoding UTF8
    }

    if (Test-Path -LiteralPath $Context.Paths.Mod -PathType Leaf) {
        $modRaw = Read-ServerLogLines -Path $Context.Paths.Mod
        $modClean = @($modRaw | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text ($_.TrimEnd()) })
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir $ModLogName) -Value $modClean -Encoding UTF8
        $errs = @($modClean | Where-Object { $_ -match 'Exception:|\[Error\s*:' })
        Write-ServerStep -Context $Context -Message "$tag mod log errors: $($errs.Count)"
        if ($errs.Count -gt 0) {
            $Context.ModErrorCount += $errs.Count
            Set-Content -LiteralPath (Join-Path $Context.EvidenceDir "$tag-errors.log") -Value @($errs | Select-Object -First 30) -Encoding UTF8
        }
    } else {
        $Context.ModErrorCount++
        Write-ServerStep -Context $Context -Message "$tag missing mod log"
    }

    if (Test-Path -LiteralPath $Context.Paths.Hang -PathType Leaf) {
        $hangRaw = Read-ServerLogLines -Path $Context.Paths.Hang
        $hangEntries = @($hangRaw | Where-Object { $_ -match '\bHANG:\s' })
        if ($hangEntries.Count -gt 0) {
            $Context.HangCount += $hangEntries.Count
            $hangClean = @($hangRaw | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text ($_.TrimEnd()) })
            Set-Content -LiteralPath (Join-Path $Context.EvidenceDir $HangLogName) -Value $hangClean -Encoding UTF8
            Write-ServerStep -Context $Context -Message "$tag watchdog hangs recorded: $($hangEntries.Count)"
        }
    }
}

function Build-ServerSteamProbe {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Context)

    if ($Context.ProbeExe -and (Test-Path -LiteralPath $Context.ProbeExe -PathType Leaf)) {
        return $Context.ProbeExe
    }

    $binDir = (New-Item -ItemType Directory -Path (Join-Path $Context.WorkDir 'probe-bin') -Force).FullName
    $proj = Join-Path $Context.Root 'SpacewarTest\SteamServerTest\SteamServerTest.csproj'
    $buildArgs = @('build', $proj, '-c', 'Release', '-o', $binDir, '-v', 'q', '-nologo')
    if (Test-Path -LiteralPath (Join-Path $Context.Root 'SpacewarTest\SteamServerTest\obj\project.assets.json') -PathType Leaf) {
        $buildArgs += '--no-restore'
    }
    & dotnet @buildArgs | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Building SteamServerTest failed (exit $LASTEXITCODE)."
    }

    Copy-Item -LiteralPath (Join-Path $Context.Root 'LittleNoah_Data\Plugins\x86_64\steam_api64.dll') -Destination $binDir -Force
    [IO.File]::WriteAllText((Join-Path $binDir 'steam_appid.txt'), '1883260', (New-Object System.Text.UTF8Encoding($false)))

    $exe = Join-Path $binDir 'SteamServerTest.exe'
    $sha = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToUpperInvariant()
    $Context.ProbeBinDir = $binDir
    $Context.ProbeExe = $exe
    $Context.Build.steamProbeSha256 = $sha
    $Context.Build.steamProbeShort = $sha.Substring(0, 12)
    Write-ServerStep -Context $Context -Message "SteamServerTest.exe $($Context.Build.steamProbeShort)" -RecordAction
    return $exe
}

function Invoke-ServerSteamProbe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string[]]$Arguments,
        [int]$TimeoutSeconds = 90,
        [switch]$PassThru
    )

    $exe = Build-ServerSteamProbe -Context $Context
    $outPath = Join-Path $Context.WorkDir "$Tag.raw.log"
    $errPath = Join-Path $Context.WorkDir "$Tag.raw.err"

    $proc = Start-Process -FilePath $exe -ArgumentList $Arguments -WorkingDirectory $Context.ProbeBinDir -NoNewWindow -PassThru `
        -RedirectStandardOutput $outPath -RedirectStandardError $errPath
    $null = $proc.Handle

    $record = [pscustomobject]@{
        Tag        = $Tag
        Role       = 'steam-probe'
        Pid        = $proc.Id
        Process    = $proc
        Arguments  = (Format-ServerEvidenceText -Context $Context -Text ($Arguments -join ' '))
        RawOutPath = $outPath
        RawErrPath = $errPath
        StartedUtc = [DateTime]::UtcNow.ToString('O')
        StoppedUtc = $null
        ExitCode   = $null
        Stopped    = $false
    }

    [void]$Context.StartupOrder.Add("$Tag`:steam-probe")
    [void]$Context.Processes.Add($record)
    [void]$Context.ActiveProcesses.Add($proc)

    if ($PassThru) {
        Write-ServerStep -Context $Context -Message "probe ${Tag}: started in background, pid $($proc.Id)" -RecordAction
        return $record
    }

    return (Complete-ServerSteamProbe -Context $Context -ProbeRecord $record -TimeoutSeconds $TimeoutSeconds)
}

function Complete-ServerSteamProbe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)]$ProbeRecord,
        [int]$TimeoutSeconds = 90
    )

    $proc = $ProbeRecord.Process
    if (!$proc.WaitForExit($TimeoutSeconds * 1000)) {
        try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; [void]$proc.WaitForExit(10000) } catch { }
        throw "Steam probe $($ProbeRecord.Tag) timed out after $TimeoutSeconds seconds"
    }
    $ProbeRecord.Stopped = $true
    $ProbeRecord.StoppedUtc = [DateTime]::UtcNow.ToString('O')
    try { $ProbeRecord.ExitCode = $proc.ExitCode } catch { $ProbeRecord.ExitCode = -1 }

    $lines = @()
    if (Test-Path -LiteralPath $ProbeRecord.RawOutPath -PathType Leaf) {
        $lines = @(Get-Content -LiteralPath $ProbeRecord.RawOutPath | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text $_ })
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir "$($ProbeRecord.Tag).log") -Value $lines -Encoding UTF8
    }
    if (Test-Path -LiteralPath $ProbeRecord.RawErrPath -PathType Leaf) {
        $errLines = @(Get-Content -LiteralPath $ProbeRecord.RawErrPath | Where-Object { ![string]::IsNullOrWhiteSpace($_) } | ForEach-Object { Format-ServerEvidenceText -Context $Context -Text $_ })
        if ($errLines.Count -gt 0) {
            Set-Content -LiteralPath (Join-Path $Context.EvidenceDir "$($ProbeRecord.Tag).err") -Value $errLines -Encoding UTF8
        }
    }

    $tail = ($lines | Select-Object -Last 2) -join ' / '
    Write-ServerStep -Context $Context -Message "probe $($ProbeRecord.Tag): exit $($ProbeRecord.ExitCode); $tail" -RecordAction
    return [pscustomobject]@{
        Tag      = $ProbeRecord.Tag
        ExitCode = $ProbeRecord.ExitCode
        Lines    = $lines
    }
}

function Complete-ServerTestContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][ValidateSet('PASS', 'VERIFIED', 'SEED_RESET', 'RECOVERY_DEFECT', 'KNOWN_DEFECT', 'FAIL', 'EXPLORATION')][string]$Outcome,
        [string]$ProfileMode = 'isolated',
        [string]$SourceSave = 'none',
        [AllowEmptyCollection()][string[]]$AuditModes = @(),
        [AllowEmptyCollection()][string[]]$Expectations = @('Preserve original saves and complete with zero unexpected mod errors.'),
        $Observed = @{},
        [AllowEmptyCollection()][string[]]$Failures = @(),
        [AllowEmptyCollection()][string[]]$CoverageGaps = @(),
        $SummaryObject = $null,
        [string]$VerificationLevel = 'sandbox',
        [switch]$KeepWorkDirectory,
        [switch]$AllowSyntheticSaves
    )

    if ($Context.Completed) { return }
    $Context.Completed = $true

    foreach ($proc in $Context.ActiveProcesses.ToArray()) {
        try {
            if ($proc -and !$proc.HasExited) {
                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                [void]$proc.WaitForExit(15000)
            }
        } catch {
            $Context.CleanupErrors++
        }
    }

    foreach ($proc in $Context.ActiveProcesses.ToArray()) {
        if ($proc -and !$proc.HasExited) { throw "Process $($proc.Id) still running. Backups retained in $($Context.WorkDir)" }
    }
    Restore-ServerSandbox $Context
    if (Test-Path -LiteralPath $Context.WorkDir -PathType Container) {
        foreach ($sav in @(Get-ChildItem -LiteralPath $Context.WorkDir -Recurse -File -Filter '*.sav' -ErrorAction SilentlyContinue)) {
            try {
                if ($sav.IsReadOnly) { $sav.IsReadOnly = $false }
                Remove-Item -LiteralPath $sav.FullName -Force
            } catch {
                $Context.CleanupErrors++
            }
        }
        if (!$KeepWorkDirectory -and $Context.CleanupErrors -eq 0) {
            Remove-Item -LiteralPath $Context.WorkDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    $afterSaves = Get-SourceSaveSnapshot -RealDir $Context.RealSaves -EarlyDir $Context.EarlySaves
    $saveComparison = Compare-SourceSaveSnapshot -Before $Context.BeforeSaves -After $afterSaves
    $finalFailures = New-Object System.Collections.ArrayList
    foreach ($f in @($Failures)) {
        if (![string]::IsNullOrWhiteSpace($f)) {
            [void]$finalFailures.Add((Format-ServerEvidenceText -Context $Context -Text $f))
        }
    }

    $finalOutcome = $Outcome
    if (!$saveComparison.unchanged) {
        $finalOutcome = 'FAIL'
        [void]$finalFailures.Add("Original save hashes changed: $($saveComparison.differences -join ', ')")
    }
    if ($Context.CleanupErrors -gt 0) {
        $finalOutcome = 'FAIL'
        [void]$finalFailures.Add("Sandbox cleanup encountered $($Context.CleanupErrors) error(s).")
    }

    Write-ServerStep -Context $Context -Message "original saves unchanged: $($saveComparison.unchanged); test plugin backups $(if ($Context.RestoreFailed) { "NOT restored (kept in $($Context.WorkDir))" } else { 'restored' }); cleanup errors: $($Context.CleanupErrors)"

    # Ensure every pre-written file in EvidenceDir is sanitized before validation.
    foreach ($existing in @(Get-ChildItem -LiteralPath $Context.EvidenceDir -Recurse -File -ErrorAction SilentlyContinue)) {
        if ($existing.Extension -ieq '.sav') {
            Remove-Item -LiteralPath $existing.FullName -Force
            $finalOutcome = 'FAIL'
            [void]$finalFailures.Add("Removed unexpected .sav file from evidence: $($existing.Name)")
            continue
        }
        $rawText = [IO.File]::ReadAllText($existing.FullName)
        $cleanText = Format-ServerEvidenceText -Context $Context -Text $rawText
        if ($rawText -cne $cleanText) {
            [IO.File]::WriteAllText($existing.FullName, $cleanText, (New-Object System.Text.UTF8Encoding($false)))
        }
    }

    if ($null -ne $SummaryObject) {
        $cleanSummary = ConvertTo-SanitizedEvidenceValue -Context $Context -Value $SummaryObject
        $summaryJson = $cleanSummary | ConvertTo-Json -Depth 6
        [IO.File]::WriteAllText((Join-Path $Context.EvidenceDir 'summary.json'), $summaryJson, (New-Object System.Text.UTF8Encoding($false)))
    }

    $summaryLine = "RESULT: $finalOutcome"
    [IO.File]::WriteAllText((Join-Path $Context.EvidenceDir 'summary.txt'), ($summaryLine + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false)))

    $procSummaries = @($Context.Processes.ToArray() | ForEach-Object {
        $entry = [ordered]@{
            tag        = $_.Tag
            role       = $_.Role
            pid        = $_.Pid
            arguments  = $_.Arguments
            startedUtc = $_.StartedUtc
            stoppedUtc = $_.StoppedUtc
            exitCode   = $_.ExitCode
        }
        if ($null -ne $_.PSObject.Properties['PeakWorkingSetMB']) {
            $entry['peakWorkingSetMB'] = $_.PeakWorkingSetMB
            $entry['cpuSeconds'] = $_.CpuSeconds
            $entry['respondingSamples'] = $_.RespondingSamples
            $entry['unresponsiveSamples'] = $_.UnresponsiveSamples
        }
        [pscustomobject]$entry
    })

    $evidencePath = Join-Path $Context.EvidenceDir 'evidence.json'
    $retainedFiles = @(
        @(Get-ChildItem -LiteralPath $Context.EvidenceDir -File | Select-Object -ExpandProperty Name) + @('evidence.json') |
        Sort-Object -Unique
    )

    $evidenceRecord = [pscustomobject][ordered]@{
        schemaVersion     = 1
        step              = [string]$Context.Step
        scenario          = [string]$Context.Scenario
        decisions         = @($Context.Decisions)
        timestampUtc      = [DateTime]::UtcNow.ToString('O')
        verificationLevel = $VerificationLevel
        outcome           = $finalOutcome
        build             = [pscustomobject]$Context.Build
        setup             = [pscustomobject][ordered]@{
            serverCopy       = (Format-ServerEvidenceText -Context $Context -Text $Context.ServerDir)
            profileMode      = $ProfileMode
            sourceSave       = $SourceSave
            testDriverLoaded = [bool]$Context.TestDriverLoaded
            auditModes       = @($AuditModes)
            startupOrder     = @($Context.StartupOrder.ToArray())
            processes        = $procSummaries
        }
        actions           = @($Context.Actions.ToArray())
        expectations      = @(foreach ($e in @($Expectations)) { Format-ServerEvidenceText -Context $Context -Text ([string]$e) })
        observed          = (ConvertTo-SanitizedEvidenceValue -Context $Context -Value $Observed)
        failures          = @($finalFailures.ToArray())
        coverageGaps      = @(foreach ($g in @($CoverageGaps)) { Format-ServerEvidenceText -Context $Context -Text ([string]$g) })
        saveComparison    = $saveComparison
        logs              = [pscustomobject][ordered]@{
            modErrors = [int]$Context.ModErrorCount
            hangs     = [int]$Context.HangCount
            files     = $retainedFiles
        }
    }

    $evidenceJson = $evidenceRecord | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText($evidencePath, $evidenceJson, (New-Object System.Text.UTF8Encoding($false)))

    if ($finalOutcome -cne 'FAIL') {
        try {
            [void](Assert-ServerEvidence -Evidence $Context.EvidenceDir -AllowSyntheticSaves:$AllowSyntheticSaves)
            if ($Context.Scenario -like 'ServerFailure-*') {
                [void](Assert-ServerFailures -Evidence $Context.EvidenceDir -Case $Context.Scenario.Substring(14))
            }
        } catch {
            $evidenceRecord.outcome = 'FAIL'
            $evidenceRecord.failures += (Format-ServerEvidenceText -Context $Context -Text $_.Exception.Message)
            [IO.File]::WriteAllText($evidencePath, ($evidenceRecord | ConvertTo-Json -Depth 8))
            [IO.File]::WriteAllText((Join-Path $Context.EvidenceDir 'summary.txt'), "RESULT: FAIL" + [Environment]::NewLine)
            Write-ServerStep -Context $Context -Message 'RESULT: FAIL (evidence rejected)'
            throw
        }
    }

    Write-ServerStep -Context $Context -Message $summaryLine
    return $evidenceRecord
}
