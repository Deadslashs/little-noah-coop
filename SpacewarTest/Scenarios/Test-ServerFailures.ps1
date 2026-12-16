# Step 03 (S10) repeatable server failure probes for v0.5.0-b acceptance checks.
# Exercises initialization risks (S04-05), refused saves and split writes (S06-07, S36),
# pre-readiness Steam probes (S09), unknown menus and unverified dialogs (S17), watchdog stall
# detection (S21), in-process Steam login loss (S32), and disabled test controls / town wait (S02, S10).
# By default, exits nonzero when a case reproduces an unfixed KNOWN_DEFECT (matching Test-SaveQuit.ps1).
# Pass -RecordBaseline during Step 03 failure-reproduction runs to exit 0 after recording and verifying
# KNOWN_DEFECT or VERIFIED evidence with unchanged original saves.

param(
    [ValidateSet('All', 'SeedFailure', 'RefusedSave', 'InterruptedWrite', 'UnreadyProbe', 'UnknownPrompt', 'SteamDrop', 'StallWatchdog', 'DriverDisabled')]
    [string]$Case = 'SeedFailure',
    [string]$BuildDirectory,
    [switch]$RecordBaseline
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
. "$PSScriptRoot\Assert-ServerFailures.ps1"

if ($Case -ceq 'All') {
    $allCases = @('SeedFailure', 'RefusedSave', 'InterruptedWrite', 'UnreadyProbe', 'UnknownPrompt', 'SteamDrop', 'StallWatchdog', 'DriverDisabled')
    $results = New-Object System.Collections.ArrayList
    $unexpectedFailures = 0
    foreach ($single in $allCases) {
        $childArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Case', $single)
        if ($BuildDirectory) { $childArgs += @('-BuildDirectory', $BuildDirectory) }
        if ($RecordBaseline) { $childArgs += '-RecordBaseline' }
        $shellExe = (Get-Process -Id $PID).Path
        & $shellExe @childArgs
        $code = $LASTEXITCODE
        if ($code -ne 0) { $unexpectedFailures++ }
        [void]$results.Add([pscustomobject]@{ Case = $single; ExitCode = $code })
    }
    $results | Format-Table -AutoSize | Out-Host
    if ($unexpectedFailures -gt 0) { exit 1 }
    exit 0
}

function Invoke-SingleFailureCase([string]$SelectedCase) {
    $decisionsMap = @{
        SeedFailure      = @('S04', 'S05', 'S10')
        RefusedSave      = @('S06', 'S07', 'S10', 'S36')
        InterruptedWrite = @('S06', 'S10', 'S20', 'S36')
        UnreadyProbe     = @('S09', 'S10')
        UnknownPrompt    = @('S10', 'S17')
        SteamDrop        = @('S10', 'S32')
        StallWatchdog    = @('S10', 'S21')
        DriverDisabled   = @('S02', 'S10')
    }

    $skipDriver = ($SelectedCase -ceq 'DriverDisabled')
    $needsFailureAudit = ($SelectedCase -in @('RefusedSave', 'InterruptedWrite', 'UnknownPrompt', 'SteamDrop', 'StallWatchdog'))
    $envVars = @{}
    $auditModes = @()
    $extraArgs = ''
    if ($needsFailureAudit) {
        $envVars['NOAH_FAILURE_AUDIT'] = '1'
        $auditModes = @('NOAH_FAILURE_AUDIT', '-noah-failure-audit')
        $extraArgs = '-noah-failure-audit'
    }

    $ctx = New-ServerTestContext -Step '03' -Scenario "ServerFailure-$SelectedCase" `
        -EvidenceCategory "v0.5.0-b-failures\$SelectedCase" `
        -Decisions $decisionsMap[$SelectedCase] `
        -WorkPrefix 'failure' `
        -BuildDirectory $BuildDirectory `
        -Environment $envVars `
        -SkipDriver:$skipDriver

    $verdict = 'FAIL'
    $profileMode = 'isolated'
    $sourceSave = 'early'
    $expectations = @()
    $observed = [ordered]@{}
    $failures = New-Object System.Collections.ArrayList
    $gaps = New-Object System.Collections.ArrayList

    try {
        switch ($SelectedCase) {
            'SeedFailure' {
                $profileMode = 'seeded-invalid'
                $sourceSave = 'p1+early'
                $expectations = @(
                    'Reject missing, corrupt and unreadable (exclusively locked) -noah-seed files before entering any dungeon.',
                    'Never write NoahServer.txt to certify a failed seed import and never modify original saves.'
                )
                $subResults = New-Object System.Collections.ArrayList

                foreach ($kind in @('missing', 'corrupt', 'locked')) {
                    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir "prof-$kind") -Force).FullName
                    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
                    $seedPath = Join-Path $ctx.WorkDir "seed-$kind.sav"
                    $lockStream = $null

                    if ($kind -ceq 'corrupt') {
                        [IO.File]::WriteAllBytes($seedPath, [Text.Encoding]::ASCII.GetBytes('CORRUPT_SEED_HEADER_000000000000'))
                    } elseif ($kind -ceq 'locked') {
                        Copy-Item -LiteralPath (Join-Path $ctx.RealSaves 'SaveData00.sav') -Destination $seedPath -Force
                        $lockStream = [IO.File]::Open($seedPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                    }

                    $rec = $null
                    try {
                        $rec = Start-IsolatedServerProcess -Context $ctx -Tag $kind -ProfileDir $prof -SeedFile $seedPath
                        $failedSeen = $false
                        try {
                            [void](Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description "$kind seed attempt in town" -Seconds 150 -AllowProcessExit -Condition {
                                $modLines = Read-ServerLogLines -Path $ctx.Paths.Mod
                                $srvLines = Read-ServerLogLines -Path $ctx.Paths.Server
                                if (($modLines -match 'Seeding from P1.*failed') -or ($srvLines -match 'Seed.*(failed|invalid|unreadable|missing|corrupt)')) {
                                    return $true
                                }
                                return $null
                            })
                            $failedSeen = $true
                        } catch { }

                        # Give the server 12s after the failed seed read to see whether it blocks dungeon entry or proceeds anyway.
                        Start-Sleep -Seconds 12
                        $srvLines = Read-ServerLogLines -Path $ctx.Paths.Server
                        $phaseLines = Read-ServerLogLines -Path $ctx.Paths.Phase
                        $enteredDungeon = [bool](($srvLines -match 'Starting dungeon ') -or ($phaseLines -match 'EnterDungeon'))
                        $markerWritten = Test-Path -LiteralPath (Join-Path $prof 'NoahServer.txt') -PathType Leaf

                        if ($enteredDungeon -or $markerWritten) {
                            [void]$failures.Add("Seed subcase '$kind': seed read failed, yet enteredDungeon=$enteredDungeon and NoahServer.txt markerWritten=$markerWritten (S04-05 risk reproduced).")
                        }
                        [void]$subResults.Add([pscustomobject][ordered]@{
                            kind           = $kind
                            failureLogged  = $failedSeen
                            enteredDungeon = $enteredDungeon
                            markerWritten  = $markerWritten
                        })
                    } finally {
                        if ($lockStream) { $lockStream.Dispose() }
                        if ($rec) {
                            Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $rec `
                                -ServerLogName "$kind-server.log" -ModLogName "$kind-mod.log" `
                                -PhaseLogName "$kind-phase.log" -TraceLogName "$kind-trace.log"
                        }
                    }
                }

                # SeedFailure intentionally triggers '[server] Seeding from P1's world data failed' in LogOutput.log.
                $observed = [ordered]@{
                    expectedModErrors = $true
                    subcases          = $subResults.ToArray()
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'RefusedSave' {
                $profileMode = 'whole-isolated'
                $sourceSave = 'early'
                $expectations = @(
                    'When SaveDataManager.SaveGame returns false, keep the previous valid save and room metadata paired.',
                    'Retry failed saves automatically in the same room up to three times before advancing room tracking.'
                )
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force

                $run1 = $null
                $run2 = $null
                try {
                    $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extraArgs
                    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'FailureAudit and first checkpoint' -Seconds 160 -Condition {
                        $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                        $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
                        if (($srv -match 'Save path verified=True') -and ($tr -match 'FAILAUDIT enabled') -and ($srv -match 'Room checkpoint: stg_')) {
                            return ($srv | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -First 1)
                        }
                        return $null
                    })
                    # Allow the asynchronous native SaveGame disk worker from room 1 to finish flushing.
                    Start-Sleep -Seconds 2

                    $savePath = Join-Path $prof 'SaveData00.sav'
                    $roomPath = Join-Path $prof 'NoahServer-room.txt'
                    $hashRoom1 = (Get-FileHash -LiteralPath $savePath -Algorithm SHA256).Hash
                    $roomMeta1 = [IO.File]::ReadAllText($roomPath).Trim()
                    $firstLine = (Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -Last 1)
                    $room1Id = [regex]::Match($firstLine, 'Room checkpoint: (\S+) saved').Groups[1].Value

                    [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsave refuse 1' -Pattern 'failsave: armed refuse count=1')
                    $cpBefore = @(Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: stg_' }).Count
                    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'

                    $cpLine2 = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'room 2 checkpoint attempt' -Seconds 60 -Condition {
                        $all = @(Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: stg_' })
                        if ($all.Count -gt $cpBefore) { return $all[-1] }
                        return $null
                    }
                    $room2Id = [regex]::Match($cpLine2, 'Room checkpoint: (\S+) saved').Groups[1].Value

                    # Wait 6s in room 2 to see whether the server retries SaveGame automatically without leaving the room.
                    Start-Sleep -Seconds 6
                    [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsave status' -Pattern 'failsave: calls=')

                    $hashAfterRefusal = (Get-FileHash -LiteralPath $savePath -Algorithm SHA256).Hash
                    $roomMetaAfterRefusal = [IO.File]::ReadAllText($roomPath).Trim()
                    $traceLines1 = Read-ServerLogLines -Path $ctx.Paths.Trace
                    $refusalIdx = [Array]::FindIndex($traceLines1, [Predicate[object]]{ param($l) $l -match 'FAILAUDIT SaveGame\(slot \d+\) refused' })
                    $retriedInSameRoom = $false
                    if ($refusalIdx -ge 0 -and ($refusalIdx + 1) -lt $traceLines1.Count) {
                        $retriedInSameRoom = [bool]($traceLines1[($refusalIdx + 1)..($traceLines1.Count - 1)] -match 'FAILAUDIT SaveGame\(slot \d+\) allowed')
                    }
                    $saveStayedRoom1 = ($hashRoom1 -ceq $hashAfterRefusal)
                    $metaAdvancedOnRefusal = ($saveStayedRoom1 -and ($roomMetaAfterRefusal -cne $roomMeta1))
                } finally {
                    if ($run1) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 }
                }

                try {
                    $run2 = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $prof -ExtraArguments $extraArgs
                    # Note: when resuming into a non-entrance room via NoahServer-room.txt, ServerMode sets savedRoom=to
                    # before ReserveStageMapJump and logs 'Next routes at this start' + 'Resuming in the checkpoint room'
                    # without writing a new 'Room checkpoint:' line.
                    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run2 -Description 'restart resume evaluation after refused save' -Seconds 160 -Condition {
                        $srv2 = Read-ServerLogLines -Path $ctx.Paths.Server
                        if ($srv2 -match 'Resuming in the checkpoint room|Room checkpoint not used|Next routes at this start') {
                            return ($srv2 | Select-Object -Last 1)
                        }
                        return $null
                    })
                    Start-Sleep -Seconds 5
                    $srv2All = Read-ServerLogLines -Path $ctx.Paths.Server
                    $phase2All = Read-ServerLogLines -Path $ctx.Paths.Phase
                    $resumeDecision = ($srv2All | Where-Object { $_ -match 'Resuming in the checkpoint room|Room checkpoint not used' } | Select-Object -Last 1)
                    $lastMapLine = ($phase2All | Where-Object { $_ -match '\| room\s+\|.*map:\S*->(\S+)' } | Select-Object -Last 1)
                    $restartedMap = if ($lastMapLine) { $lastMapLine -replace '.*map:\S*->(\S+).*', '$1' } else { '?' }
                    $restartedStageMatches = @($phase2All | Where-Object { $_ -match 'stage:\S*->(stg_\w+)' } | ForEach-Object { [regex]::Match($_, 'stage:\S*->(stg_\w+)').Groups[1].Value })
                    $restartedStage = if ($restartedStageMatches.Count -gt 0) { $restartedStageMatches[-1] } else { '?' }
                    $restartedRoom = "$restartedStage/$restartedMap"
                } finally {
                    if ($run2) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run2 }
                }

                if ($metaAdvancedOnRefusal) {
                    [void]$failures.Add("NoahServer-room.txt advanced to $room2Id while SaveGame returned false and SaveData00.sav remained at $room1Id (S06/S36 mismatch reproduced).")
                }
                if (!$retriedInSameRoom) {
                    [void]$failures.Add("Server did not retry SaveGame in $room2Id after refusal because in-memory room tracking advanced before SaveGame completed (S07 reproduced).")
                }

                $observed = [ordered]@{
                    room1                         = $room1Id
                    room2                         = $room2Id
                    saveUnchangedOnRefusal        = $saveStayedRoom1
                    roomMetadataAdvancedOnRefusal = $metaAdvancedOnRefusal
                    retriedInSameRoom             = $retriedInSameRoom
                    restartedRoom                 = $restartedRoom
                    resumeDecision                = ($resumeDecision -replace '^\S+\s+', '')
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'InterruptedWrite' {
                $profileMode = 'whole-isolated'
                $sourceSave = 'early'
                $expectations = @(
                    'Maintain two rotating checkpoints and verify save + metadata atomically before retiring the prior valid pair.',
                    'Detect a crash between SaveGame and room metadata update and restore a verified consistent pair.'
                )
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force

                $run1 = $null
                $run2 = $null
                try {
                    $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extraArgs
                    $cp1 = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'FailureAudit and room 1 checkpoint' -Seconds 160 -Condition {
                        $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                        $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
                        if (($srv -match 'Save path verified=True') -and ($tr -match 'FAILAUDIT enabled') -and ($srv -match 'Room checkpoint: stg_')) {
                            return ($srv | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -Last 1)
                        }
                        return $null
                    }
                    # Let room 1's asynchronous SaveData00.sav write flush completely before taking the baseline hash.
                    Start-Sleep -Seconds 2
                    $room1Id = [regex]::Match($cp1, 'Room checkpoint: (\S+) saved').Groups[1].Value
                    $savePath = Join-Path $prof 'SaveData00.sav'
                    $roomPath = Join-Path $prof 'NoahServer-room.txt'
                    $hashBeforeCrash = (Get-FileHash -LiteralPath $savePath -Algorithm SHA256).Hash
                    $metaBeforeCrash = [IO.File]::ReadAllText($roomPath).Trim()

                    [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsave crash-between' -Pattern 'failsave: armed termination')
                    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
                    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'forced termination right after SaveGame returns' -Seconds 60 -AllowProcessExit -Condition {
                        if ($run1.Process.HasExited) { return $true }
                        return $null
                    })
                } finally {
                    if ($run1) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 }
                }

                $hashAfterCrash = (Get-FileHash -LiteralPath $savePath -Algorithm SHA256).Hash
                $metaAfterCrash = [IO.File]::ReadAllText($roomPath).Trim()
                $saveFlushedAtReturn = ($hashAfterCrash -cne $hashBeforeCrash)
                $metaStayedPrevious = ($metaAfterCrash -ceq $metaBeforeCrash)
                $rotatingFiles = @(Get-ChildItem -LiteralPath $prof -File | Where-Object { $_.Name -match 'checkpoint|backup|slot.*(a|b|0|1)' })
                $rotatingPresent = ($rotatingFiles.Count -ge 2)

                # Now simulate an interrupted background disk flush that left SaveData00.sav truncated (64 bytes)
                # while NoahServer-room.txt still points at room 1, and observe restart recovery behavior.
                $truncatedBytes = New-Object byte[] 64
                $hdr = [Text.Encoding]::ASCII.GetBytes('NOAH_INTERRUPTED_SAVE_WRITE')
                [Array]::Copy($hdr, 0, $truncatedBytes, 0, $hdr.Length)
                [IO.File]::WriteAllBytes($savePath, $truncatedBytes)
                Write-ServerStep -Context $ctx -Message 'wrote 64-byte truncated SaveData00.sav to simulate interrupted async disk flush' -RecordAction

                try {
                    $run2 = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $prof -ExtraArguments $extraArgs
                    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run2 -Description 'LoadMenu or checkpoint recovery decision after truncated save' -Seconds 90 -Condition {
                        $srv2 = Read-ServerLogLines -Path $ctx.Paths.Server
                        if ($srv2 -match 'Load menu: (loading|new file in) slot \d+|No usable save slot|fallback|rotating|restored backup') {
                            return ($srv2 | Select-Object -Last 1)
                        }
                        return $null
                    })
                    Start-Sleep -Seconds 3
                    $srv2Lines = Read-ServerLogLines -Path $ctx.Paths.Server
                    $loadDecision = ($srv2Lines | Where-Object { $_ -match 'Load menu: |No usable save slot|fallback|rotating|restored backup' } | Select-Object -Last 1)
                    $silentlyStartedNewSlot = [bool]($srv2Lines -match 'Load menu: new file in slot \d+')
                } finally {
                    if ($run2) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run2 }
                }

                if (!$saveFlushedAtReturn) {
                    [void]$failures.Add('SaveDataManager.SaveGame returned true asynchronously before SaveData00.sav flushed to disk; ServerMode replaces NoahServer-room.txt before disk completion is verified (S06/S36).')
                }
                if (!$rotatingPresent) {
                    [void]$failures.Add('No rotating checkpoints or stage backup exist yet in the server profile (S06/S20/S36).')
                }
                if ($silentlyStartedNewSlot) {
                    [void]$failures.Add("When interrupted SaveData00.sav was truncated (IsErrorData on slot 1), ServerMode fell back to empty slot 2 ('$($loadDecision -replace '^\S+\s+', '')') instead of recovering a prior checkpoint or stopping safely (S05/S36).")
                }

                $observed = [ordered]@{
                    room1                            = $room1Id
                    saveFlushedSynchronouslyOnReturn = $saveFlushedAtReturn
                    roomMetadataStayedPrevious       = $metaStayedPrevious
                    rotatingCheckpointsPresent       = $rotatingPresent
                    silentlyStartedNewSlot           = $silentlyStartedNewSlot
                    restartLoadDecision              = ($loadDecision -replace '^\S+\s+', '')
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'UnreadyProbe' {
                $profileMode = 'fresh-unseeded'
                $sourceSave = 'early'
                $expectations = @(
                    'Withhold or decline Steam network probes while the server is still on Title/Load menus before readiness (S09).',
                    'Answer network probes once the isolated world is verified and ready in town.'
                )
                [void](Build-ServerSteamProbe -Context $ctx)
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
                $idFile = Join-Path $prof 'NoahServer-steam.txt'

                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'initial Steam logon or town' -Seconds 120 -PollMilliseconds 200 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    if ((Test-Path -LiteralPath $idFile -PathType Leaf) -or ($srv -match 'In town')) { return $true }
                    return $null
                })

                $inTownAtEarlyProbe = [bool]((Read-ServerLogLines -Path $ctx.Paths.Server) -match 'In town')
                $earlyRes = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-early' -Arguments @('probe', "`"$idFile`"", '6000', 'expect-no-answer') -TimeoutSeconds 30

                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'town readiness' -Seconds 150 -Condition {
                    if ((Read-ServerLogLines -Path $ctx.Paths.Server) -match 'In town') { return $true }
                    return $null
                })
                $readyRes = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-ready' -Arguments @('probe', "`"$idFile`"", '12000') -TimeoutSeconds 40
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1

                $earlyAnsweredLine = $earlyRes.Lines | Where-Object { $_ -match 'PROBE status=ANSWERED ' } | Select-Object -First 1
                $answeredBeforeReady = (!$inTownAtEarlyProbe -and [bool]$earlyAnsweredLine)
                if ($answeredBeforeReady) {
                    [void]$failures.Add("Server exposed NoahServer-steam.txt and answered a channel-90 probe before readiness ($earlyAnsweredLine) (S09).")
                } elseif ($inTownAtEarlyProbe) {
                    [void]$gaps.Add('Server reached town before early probe finished initializing; pre-town window was shorter than probe startup.')
                }

                $observed = [ordered]@{
                    inTownAtEarlyProbe  = $inTownAtEarlyProbe
                    earlyProbeExitCode  = $earlyRes.ExitCode
                    earlyProbeStatus    = ($earlyRes.Lines | Where-Object { $_ -match '^.*PROBE status=' } | Select-Object -Last 1)
                    readyProbeExitCode  = $readyRes.ExitCode
                    readyProbeStatus    = ($readyRes.Lines | Where-Object { $_ -match '^.*PROBE status=' } | Select-Object -Last 1)
                    answeredBeforeReady = $answeredBeforeReady
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'UnknownPrompt' {
                $profileMode = 'whole-isolated'
                $sourceSave = 'early'
                $expectations = @(
                    'Pause safely on an unknown blocking menu and log the menu class/ID rather than only the room (S17).',
                    'Verify prompt identity and handler before clicking DialogMenu; never auto-click an unverified prompt (S17).'
                )
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force

                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extraArgs
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'first dungeon checkpoint' -Seconds 160 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
                    if (($srv -match 'Save path verified=True') -and ($tr -match 'FAILAUDIT enabled') -and ($srv -match 'Room checkpoint: stg_')) { return $true }
                    return $null
                })

                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failmenu unknown' -Pattern 'failmenu: reserved SystemMenu')
                Start-Sleep -Seconds 4
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failmenu status' -Pattern 'failmenu: SystemMenu view=Opened state=Menu')

                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'faildialog open UNVERIFIED_TEST_PROMPT' -Pattern 'faildialog: opened DialogMenu .* -> True .*state=Menu')
                Start-Sleep -Seconds 4

                $srvLines = Read-ServerLogLines -Path $ctx.Paths.Server
                $unknownLine = $srvLines | Where-Object { $_ -match 'menu the server does not know' } | Select-Object -Last 1
                $identifiesClass = [bool]($unknownLine -and ($unknownLine -match 'SystemMenu'))
                $dialogClickedLine = $srvLines | Where-Object { $_ -match 'Closing a prompt nobody is there to answer: DialogMenu' } | Select-Object -Last 1
                $autoClicked = [bool]$dialogClickedLine

                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1

                if (!$identifiesClass) {
                    [void]$failures.Add("Unknown menu log omitted menu class/ID: '$unknownLine' (S17).")
                }
                if ($autoClicked) {
                    [void]$failures.Add("Server blindly auto-clicked an unverified DialogMenu prompt without checking prompt identity or handler: '$dialogClickedLine' (S17).")
                }

                $observed = [ordered]@{
                    unknownMenuLogLine         = $unknownLine
                    unknownMenuIdentifiesClass = $identifiesClass
                    dialogAutoClickLogLine     = $dialogClickedLine
                    unverifiedDialogAutoClicked = $autoClicked
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'SteamDrop' {
                $profileMode = 'whole-isolated'
                $sourceSave = 'early'
                $expectations = @(
                    'Detect loss of anonymous Steam game-server login while the process stays running (S32).',
                    'Automatically reconnect to Steam and publish the new server Steam ID without a manual process restart (S32).'
                )
                [void](Build-ServerSteamProbe -Context $ctx)
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
                $idFile = Join-Path $prof 'NoahServer-steam.txt'

                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extraArgs
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'Steam login and town readiness' -Seconds 150 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
                    if (($srv -match 'Steam ID is written') -and ($srv -match 'In town') -and ($tr -match 'FAILAUDIT enabled')) { return $true }
                    return $null
                })

                $idBeforeRaw = [IO.File]::ReadAllText($idFile).Trim()
                $idBeforeMasked = Format-ServerEvidenceText -Context $ctx -Text $idBeforeRaw
                $probeBefore = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-before' -Arguments @('probe', "`"$idFile`"", '12000') -TimeoutSeconds 40

                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam logoff' -Pattern 'failsteam: LogOff requested')
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'server detection of lost Steam login' -Seconds 30 -Condition {
                    if ((Read-ServerLogLines -Path $ctx.Paths.Server) -match 'Steam: game server lost its login') { return $true }
                    return $null
                })

                # Wait up to 15s for automatic in-process reconnection and updated NoahServer-steam.txt.
                $reconnected = $false
                $deadline = (Get-Date).AddSeconds(15)
                while ((Get-Date) -lt $deadline -and !$run1.Process.HasExited) {
                    $logonCount = @((Read-ServerLogLines -Path $ctx.Paths.Server) | Where-Object { $_ -match 'Steam: logged on anonymously' }).Count
                    if ($logonCount -ge 2) { $reconnected = $true; break }
                    Start-Sleep -Seconds 1
                }
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam status' -Pattern 'failsteam: gs=')

                $idAfterRaw = if (Test-Path -LiteralPath $idFile -PathType Leaf) { [IO.File]::ReadAllText($idFile).Trim() } else { '' }
                $idAfterMasked = Format-ServerEvidenceText -Context $ctx -Text $idAfterRaw
                $newIdReported = (![string]::IsNullOrWhiteSpace($idAfterRaw) -and ($idAfterRaw -cne $idBeforeRaw))
                $probeAfter = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-after' -Arguments @('probe', "`"$idFile`"", '7000') -TimeoutSeconds 30
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1

                if (!$reconnected -or !$newIdReported -or $probeAfter.ExitCode -ne 0) {
                    [void]$failures.Add("After in-process Steam game-server LogOff, server logged 'lost its login' but reconnectedAutomatically=$reconnected, newSteamIdReported=$newIdReported, postDropProbeExit=$($probeAfter.ExitCode) (S32 automatic reconnection pending Step 12).")
                }

                $observed = [ordered]@{
                    steamIdBefore            = $idBeforeMasked
                    steamIdAfter             = $idAfterMasked
                    probeBeforeStatus        = ($probeBefore.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                    reconnectedAutomatically = $reconnected
                    newSteamIdReported       = $newIdReported
                    probeAfterStatus         = ($probeAfter.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'StallWatchdog' {
                $profileMode = 'whole-isolated'
                $sourceSave = 'early'
                $expectations = @(
                    'Report zero false HANG entries during normal headless startup and loading.',
                    'Record a watchdog HANG entry in NoahCoop-hang.log when the Unity main thread stalls for >=5 seconds, then resume cleanly (S21).'
                )
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force

                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extraArgs
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'town readiness before stall injection' -Seconds 150 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
                    if (($srv -match 'Save path verified=True') -and ($srv -match 'In town') -and ($tr -match 'FAILAUDIT enabled')) { return $true }
                    return $null
                })

                $hangBefore = @(Read-ServerLogLines -Path $ctx.Paths.Hang | Where-Object { $_ -match '\bHANG:\s' }).Count
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failstall 6500' -Pattern 'failstall: resumed after 6500ms' -Seconds 25)
                Start-Sleep -Seconds 2
                $hangLinesAfter = @(Read-ServerLogLines -Path $ctx.Paths.Hang | Where-Object { $_ -match '\bHANG:\s' })
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1

                if ($hangBefore -ne 0) {
                    [void]$failures.Add("Watchdog recorded $hangBefore false hang(s) before stall injection.")
                }
                if ($hangLinesAfter.Count -lt 1) {
                    [void]$failures.Add('Watchdog did not write a HANG entry during a 6.5s main-thread stall.')
                }

                $observed = [ordered]@{
                    expectedWatchdogHangs = $true
                    hangsBeforeInjection  = $hangBefore
                    hangsAfterInjection   = $hangLinesAfter.Count
                    lastHangEntry         = ($hangLinesAfter | Select-Object -Last 1)
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'DriverDisabled' {
                $profileMode = 'whole-isolated-nodriver'
                $sourceSave = 'early'
                $expectations = @(
                    'Ignore developer command.txt files when NoahTestDriver is absent from normal server hosting (S10).',
                    'Keep normal hosting waiting in town until an explicit start command is issued (S02).'
                )
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force

                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'town arrival without test driver' -Seconds 150 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    if (($srv -match 'Save path verified=True') -and ($srv -match 'In town')) { return $true }
                    return $null
                })

                Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
                # Wait past the 4s unattended auto-start window in town.
                Start-Sleep -Seconds 10

                $commandStillUnread = Test-Path -LiteralPath $ctx.Paths.Command -PathType Leaf
                $traceCreated = Test-Path -LiteralPath $ctx.Paths.Trace -PathType Leaf
                $srvLines = Read-ServerLogLines -Path $ctx.Paths.Server
                $phaseLines = Read-ServerLogLines -Path $ctx.Paths.Phase
                $enteredWithoutCommand = [bool](($srvLines -match 'Starting dungeon ') -or ($phaseLines -match 'EnterDungeon'))

                if ($commandStillUnread) {
                    Remove-Item -LiteralPath $ctx.Paths.Command -Force -ErrorAction SilentlyContinue
                }
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1

                if (!$commandStillUnread -or $traceCreated) {
                    throw 'Developer command.txt was consumed even though NoahTestDriver was disabled'
                }
                if ($enteredWithoutCommand) {
                    [void]$failures.Add('Developer command.txt was ignored (S10 verified), but ServerMode still auto-entered d0001 in town without an explicit host command or developer test flag (S02 separation pending Step 08).')
                }

                $observed = [ordered]@{
                    commandIgnored               = ($commandStillUnread -and !$traceCreated)
                    enteredDungeonWithoutCommand = $enteredWithoutCommand
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }
        }
    } catch {
        Write-ServerStep -Context $ctx -Message "Unexpected error in ${SelectedCase}: $($_.Exception.Message)"
        [void]$failures.Add("Unhandled test exception: $($_.Exception.Message)")
        $verdict = 'FAIL'
        throw
    } finally {
        $evidenceRecord = Complete-ServerTestContext -Context $ctx `
            -Outcome $verdict `
            -ProfileMode $profileMode `
            -SourceSave $sourceSave `
            -AuditModes $auditModes `
            -Expectations $expectations `
            -Observed $observed `
            -Failures ($failures.ToArray()) `
            -CoverageGaps ($gaps.ToArray())

        if ($evidenceRecord.outcome -ceq 'FAIL' -and $verdict -cne 'FAIL') {
            throw "Evidence or cleanup failed for $SelectedCase (see $($ctx.EvidenceDir))."
        }
        if ($evidenceRecord.outcome -ceq 'KNOWN_DEFECT' -and !$RecordBaseline) {
            throw "Known server defect reproduced for $SelectedCase (see $($ctx.EvidenceDir)). Pass -RecordBaseline only when recording baseline failure evidence."
        }
    }
}

Invoke-SingleFailureCase -SelectedCase $Case
