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

function Get-InitializationProfileSnapshot([string]$Profile, $LockedSlot = $null) {
    @(Get-ChildItem -LiteralPath $Profile -File | Where-Object {
        $_.Extension -ieq '.sav' -or $_.Name -in @('NoahServer.txt', 'NoahServer-room.txt')
    } | Sort-Object Name | ForEach-Object {
        if ($LockedSlot -and $_.FullName -ieq $LockedSlot.Name) {
            $LockedSlot.Position = 0
            $hash = Get-FileHash -InputStream $LockedSlot -Algorithm SHA256
        } else {
            $hash = Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256
        }
        "$($_.Name) $($hash.Hash)"
    })
}

function Save-InitializationPreRetryLogs($Context, [string]$Kind) {
    foreach ($logKind in @('Server', 'Phase')) {
        $name = "$Kind-before-retry-$($logKind.ToLowerInvariant()).log"
        $lines = @(Read-ServerLogLines -Path $Context.Paths.$logKind | ForEach-Object {
            Format-ServerEvidenceText -Context $Context -Text $_
        })
        # A profile may be blocked before the game produces any phase events.
        Set-Content -LiteralPath (Join-Path $Context.EvidenceDir $name) -Value ($lines -join [Environment]::NewLine) -Encoding UTF8
    }
}

function New-InvalidPhaseSeed([string]$Source, [string]$Destination) {
    $bytes = [IO.File]::ReadAllBytes($Source)
    $phaseOffsets = @(for ($offset = 0; $offset -le $bytes.Length - 4; $offset++) {
        if ([BitConverter]::ToInt32($bytes, $offset) -eq 10030) { $offset }
    })
    if ($phaseOffsets.Count -ne 1 -or $phaseOffsets[0] -ne 153) {
        throw 'The early save fixture no longer has the expected phase layout'
    }
    # The early and advanced native fixtures store phase at byte 153.
    [Array]::Copy([BitConverter]::GetBytes([int]-1), 0, $bytes, $phaseOffsets[0], 4)
    [IO.File]::WriteAllBytes($Destination, $bytes)
}

function Test-InitializationUnmarkedWorld($Context, [string]$Profile, [string]$ValidSeed) {
    $markerPath = Join-Path $Profile 'NoahServer.txt'
    $markerBackup = Join-Path $Context.WorkDir 'unmarked-world-marker.txt'
    Move-Item -LiteralPath $markerPath -Destination $markerBackup
    $process = $null
    try {
        $before = @(Get-InitializationProfileSnapshot $Profile)
        $process = Start-IsolatedServerProcess -Context $Context -Tag 'unmarked-world' -ProfileDir $Profile -SeedFile $ValidSeed
        [void](Wait-ServerCondition -Context $Context -ProcessRecord $process -Description 'unmarked existing world protection' -Seconds 150 -Condition {
            (Read-ServerLogLines -Path $Context.Paths.Server) -match 'Initialization blocked: Unmarked existing world or recovery data\. Preserve the profile\. Retry by creating NoahServer\.retry'
        })
        Start-Sleep -Seconds 12
        if ($process.Process.HasExited) { throw 'Server exited while preserving the unmarked existing world' }
        Save-InitializationPreRetryLogs $Context 'unmarked-world'
        Stop-IsolatedServerProcess -Context $Context -ProcessRecord $process
        $after = @(Get-InitializationProfileSnapshot $Profile)
        if (($before -join "`n") -cne ($after -join "`n")) {
            throw 'Server modified the isolated unmarked world or its recovery data'
        }
        return [ordered]@{ before = $before; after = $after }
    } finally {
        if ($process) { Stop-IsolatedServerProcess -Context $Context -ProcessRecord $process }
        if (!(Test-Path -LiteralPath $markerPath)) {
            Move-Item -LiteralPath $markerBackup -Destination $markerPath
        }
    }
}

function Invoke-SingleFailureCase([string]$SelectedCase) {
    $decisionsMap = @{
        SeedFailure      = @('S04', 'S05', 'S10', 'S18')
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

    $evidenceStep = if ($SelectedCase -ceq 'SeedFailure' -and !$RecordBaseline) { '04' } else { '03' }
    $ctx = New-ServerTestContext -Step $evidenceStep -Scenario "ServerFailure-$SelectedCase" `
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
                    'Reject an unreadable isolated slot without writing the success marker or changing recovery data.',
                    'Reject a readable native save with an invalid phase and preserve a valid existing world if its marker is missing.',
                    'Keep the same server alive for explicit Retry. Create the marker only after validating the isolated save.',
                    'Restart from that world with the seed path unavailable without reseeding. Preserve all original saves.'
                )
                $subResults = New-Object System.Collections.ArrayList
                $legacyBaseline = $false
                $kinds = if ($RecordBaseline) { @('missing', 'corrupt', 'locked', 'marker-blocked', 'destination-locked', 'invalid-phase') }
                         else { @('destination-locked', 'invalid-phase', 'missing', 'marker-blocked', 'corrupt', 'locked') }
                $unmarkedWorld = $null

                foreach ($kind in $kinds) {
                    if ($kind -in @('marker-blocked', 'destination-locked', 'invalid-phase') -and $legacyBaseline) { continue }
                    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir "prof-$kind") -Force).FullName
                    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
                    $seedPath = Join-Path $ctx.WorkDir "seed-$kind.sav"
                    $lockStream = $null
                    $destinationLock = $null
                    $markerPath = Join-Path $prof 'NoahServer.txt'
                    $before = @(Get-InitializationProfileSnapshot $prof)

                    if ($kind -ceq 'corrupt') {
                        [IO.File]::WriteAllBytes($seedPath, [Text.Encoding]::ASCII.GetBytes('CORRUPT_SEED_HEADER_000000000000'))
                    } elseif ($kind -ceq 'invalid-phase') {
                        New-InvalidPhaseSeed (Join-Path $ctx.EarlySaves 'SaveData00.sav') $seedPath
                    } elseif ($kind -ceq 'marker-blocked') {
                        # A directory at the marker path forces the final rename to fail after slot replacement.
                        [void](New-Item -ItemType Directory -Path $markerPath)
                        Copy-Item -LiteralPath (Join-Path $ctx.RealSaves 'SaveData00.sav') -Destination $seedPath
                    } elseif ($kind -in @('locked', 'destination-locked')) {
                        Copy-Item -LiteralPath (Join-Path $ctx.RealSaves 'SaveData00.sav') -Destination $seedPath -Force
                        if ($kind -ceq 'locked') {
                            $lockStream = [IO.File]::Open($seedPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                        } else {
                            $destinationLock = [IO.File]::Open((Join-Path $prof 'SaveData00.sav'), [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                        }
                    }

                    $rec = $null
                    $restart = $null
                    try {
                        $rec = Start-IsolatedServerProcess -Context $ctx -Tag $kind -ProfileDir $prof -SeedFile $seedPath
                        $failure = Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description "$kind initialization failure" -Seconds 150 -Condition {
                            $line = Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object {
                                $_ -match 'Initialization blocked: .+Retry by creating NoahServer\.retry'
                            } | Select-Object -First 1
                            if ($line) { return $line }
                            if ($RecordBaseline) {
                                return Read-ServerLogLines -Path $ctx.Paths.Mod | Where-Object { $_ -match 'Seeding from P1.*failed' } | Select-Object -First 1
                            }
                        }

                        # Allow the old unattended entry and marker paths time to run before enabling Retry.
                        Start-Sleep -Seconds 12
                        if ($rec.Process.HasExited) { throw "Seed subcase '$kind' exited before Retry" }
                        $srvLines = Read-ServerLogLines -Path $ctx.Paths.Server
                        $phaseLines = Read-ServerLogLines -Path $ctx.Paths.Phase
                        $enteredDungeon = [bool](($srvLines -match 'Starting dungeon |Room checkpoint:') -or ($phaseLines -match 'EnterDungeon'))
                        $markerWritten = Test-Path -LiteralPath $markerPath -PathType Leaf
                        $after = @(Get-InitializationProfileSnapshot $prof $destinationLock)
                        $observation = [ordered]@{
                            kind = $kind
                            failureLogged = [bool]$failure
                            enteredDungeon = $enteredDungeon
                            markerWritten = $markerWritten
                            profileBeforeFailure = $before
                            profileAfterFailure = $after
                        }
                        Save-InitializationPreRetryLogs $ctx $kind
                        if ($enteredDungeon -or $markerWritten) {
                            [void]$failures.Add("Seed subcase '$kind' enteredDungeon=$enteredDungeon or markerWritten=$markerWritten after failed initialization.")
                            if (!$RecordBaseline -or $failure -match 'Initialization blocked:') {
                                throw "Seed subcase '$kind' proceeded before Retry"
                            }
                            $legacyBaseline = $true
                            [void]$subResults.Add([pscustomobject]$observation)
                            continue
                        }
                        if (($before -join "`n") -cne ($after -join "`n")) {
                            throw "Seed subcase '$kind' changed isolated save or recovery files while blocked"
                        }
                        if ($failure -notmatch 'Initialization blocked:') { throw "Seed subcase '$kind' did not offer Retry" }

                        if ($lockStream) { $lockStream.Dispose(); $lockStream = $null }
                        if ($destinationLock) { $destinationLock.Dispose(); $destinationLock = $null }
                        Copy-Item -LiteralPath (Join-Path $ctx.RealSaves 'SaveData00.sav') -Destination $seedPath -Force
                        if ($kind -ceq 'marker-blocked') {
                            Move-Item -LiteralPath $markerPath -Destination (Join-Path $ctx.WorkDir 'marker-obstruction')
                        }
                        $retryPath = Join-Path $prof 'NoahServer.retry'
                        [IO.File]::WriteAllText($retryPath, '')
                        Write-ServerStep -Context $ctx -Message "$kind requested Retry after restoring access to valid data" -RecordAction
                        $checkpoint = Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description "$kind successful Retry and room save" -Seconds 150 -Condition {
                            $lines = @(Read-ServerLogLines -Path $ctx.Paths.Server)
                            $blocked = @($lines | Where-Object { $_ -match 'Initialization blocked:' })
                            if ($blocked.Count -gt 1) { throw "Seed subcase '$kind' failed again after Retry: $($blocked[-1])" }
                            $lines | Where-Object { $_ -match 'Room checkpoint: \S+ saved to slot \d+: True' } | Select-Object -First 1
                        }
                        if (!(Test-Path -LiteralPath $markerPath -PathType Leaf) -or (Test-Path -LiteralPath $retryPath)) {
                            throw "Seed subcase '$kind' did not consume Retry and commit the initialization marker"
                        }
                        $observation.retrySucceeded = $true
                        $observation.retryMarker = (Get-FileHash -LiteralPath $markerPath -Algorithm SHA256).Hash
                        $observation.retryRoom = [regex]::Match($checkpoint, 'Room checkpoint: (\S+)').Groups[1].Value
                        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $rec

                        $absentSeed = "$seedPath-unavailable"
                        $restart = Start-IsolatedServerProcess -Context $ctx -Tag "$kind-restart" -ProfileDir $prof -SeedFile $absentSeed
                        $room = [regex]::Escape($observation.retryRoom)
                        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $restart -Description "$kind restart in its saved room" -Seconds 150 -Condition {
                            $lines = @(Read-ServerLogLines -Path $ctx.Paths.Server)
                            $blocked = @($lines | Where-Object { $_ -match 'Initialization blocked:' })
                            if ($blocked.Count) { throw "Seed subcase '$kind' restart was blocked: $($blocked[-1])" }
                            ($lines -match "Resuming in the checkpoint room $room \(") -or
                            (($lines -match 'Room checkpoint not used: same dungeon True, seed True .+ stage True, same room True, already there True') -and
                             ($lines -match "Room checkpoint: $room saved to slot \d+: True"))
                        })
                        $observation.restartMarker = (Get-FileHash -LiteralPath $markerPath -Algorithm SHA256).Hash
                        [void]$subResults.Add([pscustomobject]$observation)
                        if ($kind -ceq 'missing') {
                            Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $restart
                            $unmarkedWorld = Test-InitializationUnmarkedWorld $ctx $prof $seedPath
                        }
                    } finally {
                        if ($lockStream) { $lockStream.Dispose() }
                        if ($destinationLock) { $destinationLock.Dispose() }
                        if ($rec) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $rec }
                        if ($restart) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $restart }
                    }
                }

                $observed = [ordered]@{
                    expectedModErrors = $legacyBaseline
                    initializationRetest = !$legacyBaseline
                    subcases          = $subResults.ToArray()
                    unmarkedWorld      = $unmarkedWorld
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
                    'Detect a crash between SaveGame and room metadata update and restore a verified consistent pair.',
                    'Step 09: a slot left short by an interrupted write is replaced by the newest valid checkpoint; no other slot is used.'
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
                # Step 09: the rotating checkpoints and the stage backup live in NoahServer-checkpoints.
                $cpDir = Join-Path $prof 'NoahServer-checkpoints'
                $rotatingFiles = @(Get-ChildItem -LiteralPath $cpDir -File -Filter '*.txt' -ErrorAction SilentlyContinue)
                $rotatingPresent = ((Test-Path -LiteralPath (Join-Path $cpDir 'A.txt')) -and (Test-Path -LiteralPath (Join-Path $cpDir 'stage.txt')))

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
                        if ($srv2 -match 'Restored |Checkpoint verified at startup|No valid room checkpoint|unusable|Load menu: new file in slot \d+') {
                            return ($srv2 | Select-Object -Last 1)
                        }
                        return $null
                    })
                    Start-Sleep -Seconds 3
                    $srv2Lines = Read-ServerLogLines -Path $ctx.Paths.Server
                    $loadDecision = ($srv2Lines | Where-Object { $_ -match 'Restored |Checkpoint verified at startup|No valid room checkpoint|unusable|Load menu: new file in slot' } | Select-Object -Last 1)
                    $restoredCheckpoint = [bool]($srv2Lines -match 'Restored (A|B) generation \d+.*slot is not a complete save')
                    $slotCount = @(Get-ChildItem -LiteralPath $prof -Filter 'SaveData*.sav').Count
                    $silentlyStartedNewSlot = [bool]($srv2Lines -match 'Load menu: new file in slot \d+')
                } finally {
                    if ($run2) { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run2 }
                }

                # Native: SaveGame returns before the write (Probe-NativeSave). Step 09 waits for and verifies the write,
                # so an unflushed slot at return is recorded, not a failure; the room record must not have moved.
                if (!$metaStayedPrevious) {
                    [void]$failures.Add('The room record moved although the server stopped before verifying the save (S06/S36).')
                }
                if (!$rotatingPresent) {
                    [void]$failures.Add('No rotating checkpoints or stage backup exist yet in the server profile (S06/S20/S36).')
                }
                if (!$restoredCheckpoint -or $slotCount -ne 1) {
                    [void]$failures.Add("After the slot was left short, the restart did not restore the newest checkpoint into slot 1 ('$($loadDecision -replace '^\S+\s+', '')', $slotCount slot files) (S36).")
                }
                if ($silentlyStartedNewSlot) {
                    [void]$failures.Add("When interrupted SaveData00.sav was truncated (IsErrorData on slot 1), ServerMode fell back to empty slot 2 ('$($loadDecision -replace '^\S+\s+', '')') instead of recovering a prior checkpoint or stopping safely (S05/S36).")
                }

                $observed = [ordered]@{
                    room1                            = $room1Id
                    saveFlushedSynchronouslyOnReturn = $saveFlushedAtReturn
                    roomMetadataStayedPrevious       = $metaStayedPrevious
                    rotatingCheckpointsPresent       = $rotatingPresent
                    checkpointManifests              = @($rotatingFiles | ForEach-Object { $_.Name })
                    restoredNewestCheckpoint         = $restoredCheckpoint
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
                # Step 06: the Steam ID is published at logon, but hellos are declined until every readiness check holds.
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'initial Steam logon or readiness' -Seconds 120 -PollMilliseconds 200 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    if ((Test-Path -LiteralPath $idFile -PathType Leaf) -or ($srv -match 'Server ready')) { return $true }
                    return $null
                })

                $inTownAtEarlyProbe = [bool]((Read-ServerLogLines -Path $ctx.Paths.Server) -match 'Server ready')
                $earlyRes = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-early' -Arguments @('probe', "`"$idFile`"", '6000', 'expect-no-answer') -TimeoutSeconds 30

                $earlyStatus = Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'server readiness' -Seconds 150 -Condition {
                    if ((Read-ServerLogLines -Path $ctx.Paths.Server) -match 'Server ready') { return $true }
                    return $null
                })
                $readyStatus = Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue
                $readyRes = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-ready' -Arguments @('probe', "`"$idFile`"", '12000') -TimeoutSeconds 40
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1

                $earlyAnsweredLine = $earlyRes.Lines | Where-Object { $_ -match 'PROBE status=ANSWERED ' } | Select-Object -First 1
                $answeredBeforeReady = (!$inTownAtEarlyProbe -and [bool]$earlyAnsweredLine)
                if ($answeredBeforeReady) {
                    [void]$failures.Add("Server exposed NoahServer-steam.txt and answered a channel-90 probe before readiness ($earlyAnsweredLine) (S09).")
                } elseif ($inTownAtEarlyProbe) {
                    [void]$gaps.Add('Server reached town before early probe finished initializing; pre-town window was shorter than probe startup.')
                }

                $declinedLine = Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'run1-server.log') | Where-Object { $_ -match 'declined: the server is not ready' } | Select-Object -First 1
                if (!$inTownAtEarlyProbe -and !$declinedLine) { [void]$failures.Add('The server did not log declining the early hello (S09).') }
                if ($readyStatus -notmatch 'state=ready') { [void]$failures.Add("Status file did not report ready: $readyStatus") }
                $observed = [ordered]@{
                    earlyStatusFile     = $earlyStatus
                    readyStatusFile     = $readyStatus
                    declinedLogLine     = $declinedLine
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
                    'Verify prompt identity and handler before clicking DialogMenu; never auto-click an unverified prompt (S17).',
                    'Step 13 review: while an unknown menu holds play, P1''s End stops hosting without saving; the next start resumes from the last valid checkpoint.'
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
                $dialogClickedLine = $srvLines | Where-Object { $_ -match 'Closing a (verified )?prompt nobody is there to answer: DialogMenu' } | Select-Object -Last 1
                $autoClicked = [bool]$dialogClickedLine
                # Step 06: while paused the status file says so; once P1 (the driver here) closes both menus, play resumes.
                $pausedStatus = Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'faildialog close' -Pattern 'faildialog close: ')
                Start-Sleep -Seconds 2
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failmenu close' -Pattern 'failmenu close: ')
                $resumed = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'resume after P1 closes the menus' -Seconds 30 -Condition {
                    Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'unknown menu closed; resuming' } | Select-Object -Last 1 }
                Start-Sleep -Seconds 2
                $resumedStatus = Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue

                # Step 13 review: the launcher's Stop Hosting sends End while an unknown menu holds play (S17).
                $slotBeforeEnd = (Get-FileHash -LiteralPath (Join-Path $prof 'SaveData00.sav')).Hash
                $markEnd = @(Read-ServerLogLines -Path $ctx.Paths.Server).Count
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failmenu unknown' -Pattern 'failmenu: reserved SystemMenu')
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the pause again' -Seconds 30 -Condition {
                    if ((Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue) -match 'state=paused') { $true } })
                Set-Content -LiteralPath (Join-Path $prof 'NoahServer.end') '' -NoNewline
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the end during the pause' -Seconds 60 -AllowProcessExit -Condition { if ($run1.Process.HasExited) { $true } })
                $endLine = @(Read-ServerLogLines -Path $ctx.Paths.Server | Select-Object -Skip $markEnd | Where-Object { $_ -match 'P1 ended hosting while an unknown menu held play' }) | Select-Object -Last 1
                $endExit = Get-Content -LiteralPath (Join-Path $prof 'NoahServer-exit.txt') -Raw -ErrorAction SilentlyContinue
                $endStatus = Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue
                $slotAfterEnd = (Get-FileHash -LiteralPath (Join-Path $prof 'SaveData00.sav')).Hash
                if (!$endLine -or $endExit -notmatch 'kind=stopped' -or $endStatus -notmatch 'state=stopped' -or $slotAfterEnd -ne $slotBeforeEnd) {
                    [void]$failures.Add("End during an unknown menu did not stop cleanly without saving: line '$endLine', exit '$endExit', status '$endStatus', slot unchanged $($slotAfterEnd -eq $slotBeforeEnd).")
                }

                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1
                if ($pausedStatus -notmatch 'state=paused') { [void]$failures.Add("Status file did not report the pause: $pausedStatus (S17).") }
                if ($resumedStatus -match 'state=paused') { [void]$failures.Add("Status file still paused after the menus closed: $resumedStatus") }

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
                    pausedStatusFile           = $pausedStatus
                    resumedLogLine             = $resumed
                    resumedStatusFile          = $resumedStatus
                    endDuringPauseLogLine      = $endLine
                    endDuringPauseExit         = $endExit
                    endDuringPauseSlotUnchanged = ($slotAfterEnd -eq $slotBeforeEnd)
                }
                $verdict = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
            }

            'SteamDrop' {
                $profileMode = 'whole-isolated'
                $sourceSave = 'early'
                $expectations = @(
                    'Detect loss of anonymous Steam game-server login while the process stays running (S32).',
                    'Automatically reconnect to Steam and publish the current server Steam ID without a manual process restart (S32).',
                    'Step 12: while the login is lost, remove the ID file and report the server unavailable; the ID does not answer.',
                    'Step 12: when Steam stays away, keep logging on again at growing intervals until it returns, with no restart.'
                )
                [void](Build-ServerSteamProbe -Context $ctx)
                $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
                Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
                $idFile = Join-Path $prof 'NoahServer-steam.txt'
                $statusFile = Join-Path $prof 'NoahServer-status.txt'
                $oldIdFile = Join-Path $ctx.WorkDir 'old-steam-id.txt'
                function Srv { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
                function StatusOf { $s = @{}; foreach ($l in Get-Content -LiteralPath $statusFile -ErrorAction SilentlyContinue) { if ($l -match '^([a-z]+)=(.*)$') { $s[$Matches[1]] = $Matches[2] } }; $s }
                function Last-LoggedId { $l = @(Srv | Where-Object { $_ -match 'Steam: logged on anonymously.* id \.\.\.(\d{4});' }) | Select-Object -Last 1; if ($l -match ' id \.\.\.(\d{4});') { $f = [IO.File]::ReadAllText($idFile).Trim(); if ($f.EndsWith($Matches[1])) { return $f } }; return '<not the logged ID>' }
                # A probe that should be answered gets a second try: a Steam peer-to-peer session to the server
                # sometimes never forms (no connection request reaches the server). Every try is kept as evidence.
                $probeRetries = New-Object System.Collections.Generic.List[string]
                function Probe-Answer([string]$tag) {
                    $r = Invoke-ServerSteamProbe -Context $ctx -Tag $tag -Arguments @('probe', "`"$idFile`"", '12000') -TimeoutSeconds 40
                    if ($r.ExitCode -ne 0) {
                        $probeRetries.Add($tag)
                        Write-ServerStep -Context $ctx -Message "probe $tag was not answered; trying once more"
                        $r = Invoke-ServerSteamProbe -Context $ctx -Tag "$tag-retry" -Arguments @('probe', "`"$idFile`"", '12000') -TimeoutSeconds 40
                    }
                    return $r
                }
                function Reconnects { @(Srv | Where-Object { $_ -match 'Steam: reconnected .* without a restart' }) }

                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments $extraArgs
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'Steam login and town readiness' -Seconds 150 -Condition {
                    $srv = Srv
                    $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
                    if (($srv -match 'Steam ID is written') -and ($srv -match 'In town') -and ($tr -match 'FAILAUDIT enabled') -and (StatusOf).state -eq 'ready') { return $true }
                    return $null
                })
                $serverPid = $run1.Process.Id
                # Step 12 review: the outages start more than 90 s after the server's Steam start, past the first-logon limit.
                $sinceStart = ([DateTime]::UtcNow - [DateTime]::Parse($run1.StartedUtc).ToUniversalTime()).TotalSeconds
                if ($sinceStart -lt 115) { Write-ServerStep -Context $ctx -Message "waiting $([int](115 - $sinceStart)) s so the outages begin past the 90 s first-logon limit"; Start-Sleep -Seconds ([int](115 - $sinceStart)) }
                $idBeforeRaw = [IO.File]::ReadAllText($idFile).Trim()
                $idBeforeMasked = Format-ServerEvidenceText -Context $ctx -Text $idBeforeRaw
                $probeBefore = Probe-Answer 'probe-before'

                # Outage 1: the login is dropped; Steam is not kept away.
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam logoff' -Pattern 'failsteam: LogOff requested')
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'server detection of lost Steam login' -Seconds 30 -Condition {
                    if ((Srv) -match 'Steam: game server lost its login') { return $true }
                    return $null
                })
                $duringStatus = StatusOf
                $idFileGone = !(Test-Path -LiteralPath $idFile)
                [IO.File]::WriteAllText($oldIdFile, $idBeforeRaw + "`n")
                $probeOld = Invoke-ServerSteamProbe -Context $ctx -Tag 'probe-old-id' -Arguments @('probe', "`"$oldIdFile`"", '7000') -TimeoutSeconds 30
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the automatic reconnection' -Seconds 60 -Condition {
                    if ((Reconnects).Count -ge 1 -and (Test-Path -LiteralPath $idFile) -and (StatusOf).state -eq 'ready') { return $true }
                    return $null
                })
                $reconnect1 = @(Reconnects)[0]
                $idAfterRaw = [IO.File]::ReadAllText($idFile).Trim()
                $idAfterMasked = Format-ServerEvidenceText -Context $ctx -Text $idAfterRaw
                $newIdReported = (![string]::IsNullOrWhiteSpace($idAfterRaw) -and ($idAfterRaw -cne $idBeforeRaw))
                # The file holds the ID the server reported at its new logon (the log shows its last four digits).
                $currentIdReported = (![string]::IsNullOrWhiteSpace($idAfterRaw) -and $idAfterRaw -eq (Last-LoggedId))
                $probeAfter = Probe-Answer 'probe-after'

                $outage1Logon = @(Srv | Where-Object { $_ -match 'Steam: logged on anonymously after' }) | Select-Object -Last 1

                # Outage 2: Steam kept away for four logon attempts, past the 60 s cap.
                $mark = (Srv).Count
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam refuse 4' -Pattern 'failsteam: refusing the next 4')
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam logoff' -Pattern 'failsteam: LogOff requested')
                $steps = New-Object System.Collections.Generic.List[string]
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'reconnection after Steam stayed away' -Seconds 260 -Condition {
                    $st = StatusOf
                    if ($st.step -and !$steps.Contains($st.step)) { $steps.Add($st.step) }
                    if ((Reconnects).Count -ge 2 -and (Test-Path -LiteralPath $idFile) -and (StatusOf).state -eq 'ready') { return $true }
                    return $null
                })
                $second = @(Srv | Select-Object -Skip $mark)
                $attemptLines = @($second | Where-Object { $_ -match 'Steam: logging on again .*attempt (\d+)' })
                $waits = @($attemptLines | ForEach-Object { if ($_ -match 'next attempt in (\d+) s') { [int]$Matches[1] } })
                $reconnect2 = @(Reconnects)[1]
                $idKeptAwayRaw = [IO.File]::ReadAllText($idFile).Trim()
                $probeKeptAway = Probe-Answer 'probe-after-kept-away'
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam status' -Pattern 'failsteam: gs=')
                $refused = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'failsteam: logon attempt refused' }).Count

                # Outage 3 (step 12 review): the ID file is locked when the login is lost; the removal is retried.
                $mark3 = (Srv).Count
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam lockid 15' -Pattern 'failsteam: NoahServer-steam.txt locked for 15 s')
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam refuse 1' -Pattern 'failsteam: refusing the next 1')
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam logoff' -Pattern 'failsteam: LogOff requested')
                $script:removedWhileLost = $null
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the removal once the ID file is unlocked' -Seconds 45 -Condition {
                    $s3 = @(Srv | Select-Object -Skip $mark3)
                    if ($s3 -match 'NoahServer-steam\.txt removed until the server logs on again.* after \d+ tries') {
                        $script:removedWhileLost = !(Test-Path -LiteralPath $idFile) -and !($s3 -match 'Steam: reconnected') -and (StatusOf).state -eq 'unavailable'
                        return $true
                    }
                    return $null
                })
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the reconnection after the locked removal' -Seconds 60 -Condition {
                    if ((Reconnects).Count -ge 3 -and (Test-Path -LiteralPath $idFile) -and (StatusOf).state -eq 'ready') { return $true }
                    return $null
                })
                $third = @(Srv | Select-Object -Skip $mark3)
                $lockedRemoval = [ordered]@{
                    failed    = (Format-ServerEvidenceText -Context $ctx -Text (@($third | Where-Object { $_ -match 'could not remove the old Steam ID from' }) | Select-Object -First 1))
                    removed   = (Format-ServerEvidenceText -Context $ctx -Text (@($third | Where-Object { $_ -match 'removed until the server logs on again' }) | Select-Object -First 1))
                    removedWhileLoginLost = [bool]$script:removedWhileLost
                    reconnect = (Format-ServerEvidenceText -Context $ctx -Text (@(Reconnects)[2]))
                    currentId = ([IO.File]::ReadAllText($idFile).Trim() -eq (Last-LoggedId))
                }

                # Outage 4 (step 12 review): the ID file is locked when the server logs on again; publication is retried.
                $mark4 = (Srv).Count
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam logoff' -Pattern 'failsteam: LogOff requested')
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the ID file removed' -Seconds 30 -Condition {
                    if (@(Srv | Select-Object -Skip $mark4) -match 'removed until the server logs on again') { return $true }
                    return $null
                })
                [void](Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run1 -Command 'failsteam lockid 25' -Pattern 'failsteam: NoahServer-steam.txt locked for 25 s')
                $script:heldStatus = $null; $script:heldContent = $null
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the logon with the ID file locked' -Seconds 40 -Condition {
                    $s4 = @(Srv | Select-Object -Skip $mark4)
                    if (($s4 -match 'Steam: reconnected') -and ($s4 -match 'could not write the server.s Steam ID to')) {
                        Start-Sleep -Seconds 1
                        $script:heldStatus = StatusOf
                        try { $script:heldContent = [IO.File]::ReadAllText($idFile).Trim() } catch { $script:heldContent = '<locked>' }
                        return $true
                    }
                    return $null
                })
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the ID published once the file is unlocked' -Seconds 45 -Condition {
                    if ((@(Srv | Select-Object -Skip $mark4) -match 'Steam ID is written to NoahServer-steam\.txt.* after \d+ tries') -and (StatusOf).state -eq 'ready') { return $true }
                    return $null
                })
                $fourth = @(Srv | Select-Object -Skip $mark4)
                $idPublishedRaw = [IO.File]::ReadAllText($idFile).Trim()
                $probePublished = Probe-Answer 'probe-after-locked-write'
                $lockedWrite = [ordered]@{
                    failed       = (Format-ServerEvidenceText -Context $ctx -Text (@($fourth | Where-Object { $_ -match 'could not write the server.s Steam ID to' }) | Select-Object -First 1))
                    statusWhileHeld = "$($script:heldStatus.state): $($script:heldStatus.step)"
                    fileWhileHeld = $script:heldContent
                    written      = (Format-ServerEvidenceText -Context $ctx -Text (@($fourth | Where-Object { $_ -match 'Steam ID is written to NoahServer-steam\.txt' }) | Select-Object -Last 1))
                    currentId    = ($idPublishedRaw -eq (Last-LoggedId))
                    probeStatus  = ($probePublished.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                }
                $timeoutLines = @(Srv | Where-Object { $_ -match 'no anonymous login after' }).Count
                $sameProcess = !$run1.Process.HasExited -and $run1.Process.Id -eq $serverPid
                $run1LastId = $idPublishedRaw
                # The test stops servers by killing them, as a crash would: the ID file stays behind.
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1
                $staleLeft = (Test-Path -LiteralPath $idFile) -and ([IO.File]::ReadAllText($idFile).Trim() -eq $run1LastId)

                # A new process after that crash, with Steam refusing its first logon: the old ID is removed first.
                $run2 = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $prof -ExtraArguments "$extraArgs -noah-fail-steam-refuse 1"
                $script:staleGone = $null
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run2 -Description 'the old ID removed by the new process' -Seconds 90 -Condition {
                    if ((Srv) -match 'old NoahServer-steam\.txt from an earlier server process was removed') {
                        $script:staleGone = !(Test-Path -LiteralPath $idFile) -and !((Srv) -match 'Steam: logged on anonymously')
                        return $true
                    }
                    return $null
                })
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run2 -Description 'the new process logged on and ready' -Seconds 240 -Condition {
                    if (((Srv) -match 'Steam ID is written') -and (StatusOf).state -eq 'ready') { return $true }
                    return $null
                })
                $run2IdRaw = [IO.File]::ReadAllText($idFile).Trim()
                $probeRun2 = Probe-Answer 'probe-run2'
                $restart = [ordered]@{
                    staleIdLeftByKill = $staleLeft
                    removedBeforeLogon = [bool]$script:staleGone
                    refusedAtStart = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'failsteam: logon attempt refused' }).Count
                    firstLogonTimeout = @(Srv | Where-Object { $_ -match 'no anonymous login after 90 s' }).Count
                    newId = ($run2IdRaw -ne $run1LastId -and $run2IdRaw -eq (Last-LoggedId))
                    steamId = (Format-ServerEvidenceText -Context $ctx -Text $run2IdRaw)
                    probeStatus = ($probeRun2.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                }
                Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run2

                $checks = [ordered]@{
                    'the first probe answered through the server ID' = ($probeBefore.ExitCode -eq 0)
                    'while the login is lost the old ID file is removed' = $idFileGone
                    'while the login is lost the server reports itself unavailable' = ($duringStatus.state -eq 'unavailable' -and $duringStatus.step -like 'Steam login lost*')
                    'while the login is lost the server''s ID does not answer' = ($probeOld.ExitCode -ne 0 -and ($probeOld.Lines -match 'PROBE status=NO_ANSWER'))
                    'the server logged on again by itself after one attempt' = ($reconnect1 -match 'after 1 logon attempt')
                    'the current server ID is written again and answers' = ($currentIdReported -and $probeAfter.ExitCode -eq 0)
                    'with Steam kept away, four attempts were refused and the fifth logged on' = ($refused -eq 4 -and $attemptLines.Count -eq 5 -and $reconnect2 -match 'after 5 logon attempt')
                    'the attempts waited 10, 20, 40, then 60 s at the cap' = (($waits -join ',') -eq '10,20,40,60,60')
                    'the status named each attempt' = ((1..4 | Where-Object { $steps -contains "Steam login lost: logging on again (attempt $_)" }).Count -eq 4)
                    'after Steam returned, the current ID is written again and answers' = (![string]::IsNullOrWhiteSpace($idKeptAwayRaw) -and $idKeptAwayRaw -eq $idAfterRaw -and $probeKeptAway.ExitCode -eq 0)
                    'with the ID file locked at the loss, the removal failed, was retried and succeeded while the login was still lost' = ($lockedRemoval.failed -and $lockedRemoval.removed -and $lockedRemoval.removedWhileLoginLost -and $lockedRemoval.reconnect -match 'after 2 logon attempt' -and $lockedRemoval.currentId)
                    'with the ID file locked at the logon, the server stayed unavailable until the current ID was written, then it answered' = ($lockedWrite.failed -and $lockedWrite.statusWhileHeld -eq "unavailable: Publishing the server's Steam ID for the lobby" -and $lockedWrite.written -match 'after \d+ tries' -and $lockedWrite.currentId -and $probePublished.ExitCode -eq 0)
                    'an outage after the first 90 s does not report a first-logon timeout, and the logon names the outage time' = ($timeoutLines -eq 0 -and $outage1Logon -match 'after \d+\.\d+s of the outage')
                    'the same server process ran throughout (no restart)' = $sameProcess
                    'a killed server leaves its ID file; the next process removes it before its own logon' = ($restart.staleIdLeftByKill -and $restart.removedBeforeLogon -and $restart.refusedAtStart -eq 1)
                    'the next process logs on after its first-logon limit and writes its own new ID, which answers' = ($restart.firstLogonTimeout -eq 1 -and $restart.newId -and $probeRun2.ExitCode -eq 0)
                }
                foreach ($k in $checks.Keys) {
                    if ($checks[$k]) { Write-ServerStep -Context $ctx -Message "ok: $k" }
                    else { [void]$failures.Add("SteamDrop: $k (S32, step 12).") }
                }
                $reconnected = $checks['the server logged on again by itself after one attempt'] -and $checks['with Steam kept away, four attempts were refused and the fifth logged on']

                $observed = [ordered]@{
                    steamIdBefore            = $idBeforeMasked
                    steamIdAfter             = $idAfterMasked
                    probeBeforeStatus        = ($probeBefore.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                    reconnectedAutomatically = $reconnected
                    newSteamIdReported       = $newIdReported
                    currentSteamIdReported   = $currentIdReported
                    probeAfterStatus         = ($probeAfter.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                    statusWhileLost          = "$($duringStatus.state): $($duringStatus.step)"
                    oldIdProbeStatus         = ($probeOld.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                    firstReconnect           = (Format-ServerEvidenceText -Context $ctx -Text $reconnect1)
                    keptAway                 = [ordered]@{
                        refusedAttempts = $refused
                        attempts        = $attemptLines.Count
                        waitsSeconds    = $waits
                        statusSteps     = @($steps)
                        reconnect       = (Format-ServerEvidenceText -Context $ctx -Text $reconnect2)
                        steamIdAfter    = (Format-ServerEvidenceText -Context $ctx -Text $idKeptAwayRaw)
                        probeStatus     = ($probeKeptAway.Lines | Where-Object { $_ -match 'PROBE status=' } | Select-Object -Last 1)
                    }
                    sameProcess              = $sameProcess
                    review                   = [ordered]@{
                        outage1Logon  = (Format-ServerEvidenceText -Context $ctx -Text $outage1Logon)
                        timeoutLinesInRun1 = $timeoutLines
                        lockedRemoval = $lockedRemoval
                        lockedWrite   = $lockedWrite
                        restart       = $restart
                    }
                    probeRetries             = @($probeRetries)
                    checks                   = @($checks.Keys | Where-Object { $checks[$_] })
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

                # Step 08: launched as normal hosting (no -noah-dev-autostart), as P1's Host Co-op would.
                $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -NormalHosting
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'town arrival without test driver' -Seconds 150 -Condition {
                    $srv = Read-ServerLogLines -Path $ctx.Paths.Server
                    if (($srv -match 'Save path verified=True') -and ($srv -match 'In town')) { return $true }
                    return $null
                })

                Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
                # Wait well past the 4s unattended auto-start window in town.
                Start-Sleep -Seconds 20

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
                    [void]$failures.Add('Developer command.txt was ignored (S10 verified), but normal hosting still entered a dungeon in town without P1''s start command (S02).')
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
        # The server's own logs, before cleanup puts the copy back: a server that died is only explained by them.
        foreach ($kind in 'Server', 'Phase', 'Hang', 'Mod', 'Trace') {
            $log = $ctx.Paths.$kind
            if (!$log -or !(Test-Path -LiteralPath $log)) { continue }
            $lines = @(Read-ServerLogLines -Path $log | ForEach-Object { Format-ServerEvidenceText -Context $ctx -Text $_ })
            Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir "error-$($kind.ToLowerInvariant()).log") -Value ($lines -join [Environment]::NewLine) -Encoding UTF8
        }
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
