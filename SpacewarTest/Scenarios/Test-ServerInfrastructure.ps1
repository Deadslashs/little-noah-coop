# Offline verification suite for Step 03 shared server testing infrastructure:
# - path and Steam64 masking (user type 1, game server type 3, anonymous server type 4, lobby type 8)
# - dual-folder original save snapshot and diff detection
# - Assert-ServerEvidence schema, hygiene and outcome-honesty checks (valid fixtures + 16 negative mutations)
# - Assert-ServerFailures verdicts across all 8 server failure cases (KNOWN_DEFECT, VERIFIED and rejections)
# - offline replay of any committed live bundles under SpacewarTest/Evidence/v0.5.0-b-failures/
# Runs without launching LittleNoah.exe or Steam. Compatible with PowerShell 5.1 and 7+.

param([switch]$RequireBaseline)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
. "$PSScriptRoot\Assert-ServerFailures.ps1"

function Assert-Rejected {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$ExpectedPattern,
        [Parameter(Mandatory)][scriptblock]$Action
    )
    $err = $null
    try {
        & $Action | Out-Null
    } catch {
        $err = $_.Exception.Message
    }
    if ([string]::IsNullOrEmpty($err)) {
        throw "False pass on '$Name' (expected error matching '$ExpectedPattern')"
    }
    if ($err -cnotmatch $ExpectedPattern) {
        throw "Unexpected error on '$Name': expected '$ExpectedPattern', got '$err'"
    }
}

$tempRoot = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "noah-step03-$([guid]::NewGuid().ToString('N'))") -Force).FullName
try {
    # 1. Masking checks
    $fakeCtx = [pscustomobject]@{
        Root    = 'D:\Games\Steam\steamapps\common\LITTLE NOAH'
        WorkDir = 'D:\Games\Steam\steamapps\common\LITTLE NOAH\SpacewarTest\Dual\Server\Profiles\failure-20261216'
    }
    $sampleRaw = "user=76561198012345678 anon=90184316654321987 lobby=109775241234567890 profile=$($fakeCtx.WorkDir)\p1 home=$env:USERPROFILE\AppData repo=$($fakeCtx.Root)\NoahCoop"
    $masked = Format-ServerEvidenceText -Context $fakeCtx -Text $sampleRaw
    if ($masked -cmatch '76561198|90184316|10977524' -or $masked -notmatch '\.\.\.5678' -or $masked -notmatch '\.\.\.1987' -or $masked -notmatch '\.\.\.7890') {
        throw "Steam64 masking failed: $masked"
    }
    if ($masked -notmatch '<work>\\p1' -or $masked -notmatch '%USERPROFILE%\\AppData' -or $masked -notmatch '<repo>\\NoahCoop') {
        throw "Path masking failed: $masked"
    }

    # 2. Save snapshot comparison checks
    $realSim = (New-Item -ItemType Directory -Path (Join-Path $tempRoot 'sim-real') -Force).FullName
    $earlySim = (New-Item -ItemType Directory -Path (Join-Path $tempRoot 'sim-early') -Force).FullName
    [IO.File]::WriteAllBytes((Join-Path $realSim 'SaveData00.sav'), @(1, 2, 3, 4))
    [IO.File]::WriteAllBytes((Join-Path $earlySim 'SaveData00.sav'), @(5, 6, 7, 8))

    $snap1 = Get-SourceSaveSnapshot -RealDir $realSim -EarlyDir $earlySim
    $snap2 = Get-SourceSaveSnapshot -RealDir $realSim -EarlyDir $earlySim
    $cmpClean = Compare-SourceSaveSnapshot -Before $snap1 -After $snap2
    if (!$cmpClean.unchanged -or $cmpClean.realSaveCount -ne 1 -or $cmpClean.earlySaveCount -ne 1) {
        throw 'Identical save snapshots reported a difference'
    }

    # 2b. End-to-end New-ServerTestContext -> Complete-ServerTestContext lifecycle check (covers PS 5.1 dynamic ArrayList binding)
    $e2eEvidenceRoot = Join-Path $tempRoot 'e2e-evidence'
    $ctxUnit = New-ServerTestContext -Step '03' -Scenario 'LifecycleUnit' -EvidenceCategory 'v0.5.0-b-unit' `
        -Decisions @('S10') -EvidenceRootDir $e2eEvidenceRoot -RealSavesDir $realSim -EarlySavesDir $earlySim `
        -SkipServerCopy -SkipSteamCheck -SkipGameRunningCheck
    $ctxUnit.Build.steamProbeSha256 = 'AA0CE467402A5112DE6B606D8BC70732D5377AD8AA0CE467402A5112DE6B606D'
    $ctxUnit.Build.steamProbeShort = 'AA0CE467402A'
    [void]$ctxUnit.StartupOrder.Add('probe1:steam-probe')
    [void]$ctxUnit.Processes.Add([pscustomobject]@{ Tag = 'probe1'; Role = 'steam-probe'; Pid = 999; Arguments = 'probe'; StartedUtc = '2026-12-16T19:00:00Z'; StoppedUtc = '2026-12-16T19:00:01Z'; ExitCode = 0 })
    $emptyList = New-Object 'System.Collections.Generic.List[string]'
    $recUnit = Complete-ServerTestContext -Context $ctxUnit -Outcome 'VERIFIED' `
        -Expectations @('Verify PS 5.1 and 7+ Complete-ServerTestContext execution.') `
        -Observed ([ordered]@{ ok = $true }) -Failures @($emptyList) -CoverageGaps @($emptyList)
    if ($recUnit.outcome -cne 'VERIFIED') { throw 'LifecycleUnit outcome mismatch' }
    # Do not overwrite a previous run or leave a green summary after a validation failure.
    Assert-Rejected 'duplicate evidence directory' 'already exists|exists already' {
        New-ServerTestContext -Step '03' -Scenario 'LifecycleUnit' -EvidenceCategory 'v0.5.0-b-unit' `
            -Decisions @('S10') -Stamp $ctxUnit.Stamp -EvidenceRootDir $e2eEvidenceRoot -RealSavesDir $realSim -EarlySavesDir $earlySim `
            -SkipServerCopy -SkipSteamCheck -SkipGameRunningCheck
    }
    $rejectCtx = New-ServerTestContext -Step '03' -Scenario 'RejectedRecord' -EvidenceCategory 'rejected' `
        -WorkPrefix 'reject' -EvidenceRootDir $e2eEvidenceRoot -RealSavesDir $realSim -EarlySavesDir $earlySim `
        -Decisions @('S10') -SkipServerCopy -SkipSteamCheck -SkipGameRunningCheck
    $rejectCtx.Build.steamProbeSha256 = $ctxUnit.Build.steamProbeSha256
    $rejectCtx.Build.steamProbeShort = $ctxUnit.Build.steamProbeShort
    $rejectCtx.HangCount = 1
    [void]$rejectCtx.StartupOrder.Add('probe1:steam-probe')
    [void]$rejectCtx.Processes.Add($ctxUnit.Processes[0])
    Assert-Rejected 'unexpected hang in live lifecycle' 'unexpected watchdog' {
        Complete-ServerTestContext -Context $rejectCtx -Outcome VERIFIED -Observed @{ok=$true}
    }
    $rejected = Get-Content -LiteralPath (Join-Path $rejectCtx.EvidenceDir 'evidence.json') -Raw | ConvertFrom-Json
    if ($rejected.outcome -ne 'FAIL' -or (Get-Content -LiteralPath (Join-Path $rejectCtx.EvidenceDir 'summary.txt')) -ne 'RESULT: FAIL') {
        throw 'Rejected evidence retained a success verdict'
    }

    [IO.File]::WriteAllBytes((Join-Path $earlySim 'SaveData00.sav'), @(5, 6, 7, 9))
    $snapDirty = Get-SourceSaveSnapshot -RealDir $realSim -EarlyDir $earlySim
    $cmpDirty = Compare-SourceSaveSnapshot -Before $snap1 -After $snapDirty
    if ($cmpDirty.unchanged -or $cmpDirty.differences[0] -cne 'modified: early/SaveData00.sav') {
        throw 'Modified early save was not detected'
    }

    # 3. Assert-ServerEvidence contract & 16 negative mutation checks
    $shaA = 'AA0CE467402A5112DE6B606D8BC70732D5377AD8AA0CE467402A5112DE6B606D'
    $shaB = 'BB1DF578513B6223EF7C717E9CD81843E6488BE9BB1DF578513B6223EF7C717E'

    function Write-FixtureEvidence([string]$Dir, [hashtable]$Overrides = @{}, [hashtable]$ExtraFiles = @{}) {
        if (Test-Path -LiteralPath $Dir) { Remove-Item -LiteralPath $Dir -Recurse -Force }
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null

        [IO.File]::WriteAllText((Join-Path $Dir 'steps.log'), "2026-12-16T19:00:00.0000000Z step ok`n")
        [IO.File]::WriteAllText((Join-Path $Dir 'run1-server.log'), "2026-12-16T19:00:01.0000000Z Save path verified=True: <work>\p1`n")
        foreach ($fName in $ExtraFiles.Keys) {
            [IO.File]::WriteAllText((Join-Path $Dir $fName), [string]$ExtraFiles[$fName])
        }

        $outcomeVal = if ($Overrides.ContainsKey('outcome')) { $Overrides['outcome'] } else { 'PASS' }
        [IO.File]::WriteAllText((Join-Path $Dir 'summary.txt'), "RESULT: $outcomeVal`n")

        $allFiles = @(
            @(Get-ChildItem -LiteralPath $Dir -File | Select-Object -ExpandProperty Name) + @('evidence.json') |
            Sort-Object -Unique
        )

        $base = [ordered]@{
            schemaVersion     = 1
            step              = '03'
            scenario          = 'FixtureCheck'
            decisions         = @('S10')
            timestampUtc      = '2026-12-16T19:00:02.0000000Z'
            verificationLevel = 'sandbox'
            outcome           = $outcomeVal
            build             = [ordered]@{
                noahCoopSha256   = $shaA
                noahCoopShort    = $shaA.Substring(0, 12)
                testDriverSha256 = $shaB
                testDriverShort  = $shaB.Substring(0, 12)
                steamProbeSha256 = 'not-used'
                steamProbeShort  = 'not-used'
            }
            setup             = [ordered]@{
                serverCopy       = '<repo>\SpacewarTest\Dual\Server'
                profileMode      = 'isolated'
                sourceSave       = 'early'
                testDriverLoaded = $true
                auditModes       = @()
                startupOrder     = @('run1:server')
                processes        = @([ordered]@{ tag = 'run1'; role = 'server'; pid = 1234; exitCode = 0 })
            }
            actions           = @('Started isolated server')
            expectations      = @('Preserve original saves')
            observed          = [ordered]@{ settled = $true }
            failures          = @()
            coverageGaps      = @()
            saveComparison    = [ordered]@{
                unchanged      = $true
                realSaveCount  = 2
                earlySaveCount = 2
                differences    = @()
            }
            logs              = [ordered]@{
                modErrors = 0
                hangs     = 0
                files     = $allFiles
            }
        }

        foreach ($k in $Overrides.Keys) {
            $base[$k] = $Overrides[$k]
        }
        $json = ([pscustomobject]$base) | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText((Join-Path $Dir 'evidence.json'), $json)
    }

    $fxDir = Join-Path $tempRoot 'fx'
    Write-FixtureEvidence -Dir $fxDir
    [void](Assert-ServerEvidence -Evidence $fxDir)

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ outcome = 'KNOWN_DEFECT'; failures = @('Known defect documented') }
    [void](Assert-ServerEvidence -Evidence $fxDir)

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ outcome = 'SEED_RESET'; coverageGaps = @('Live dungeon seed resets to 0 without room file') }
    [void](Assert-ServerEvidence -Evidence $fxDir)

    # 16 negative evidence mutations
    Write-FixtureEvidence -Dir $fxDir -ExtraFiles @{ 'leaked.sav' = 'binary' }
    Assert-Rejected 'leaked .sav file' 'Save file leaked' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -ExtraFiles @{ 'trace.log' = 'player 76561198012345678 connected' }
    Assert-Rejected 'unmasked user Steam ID' 'Unmasked Steam ID' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -ExtraFiles @{ 'trace.log' = 'anon server 90184316654321987 ready' }
    Assert-Rejected 'unmasked anonymous server Steam ID' 'Unmasked Steam ID' { Assert-ServerEvidence -Evidence $fxDir }

    if ($env:USERPROFILE) {
        Write-FixtureEvidence -Dir $fxDir -ExtraFiles @{ 'trace.log' = "path $env:USERPROFILE\saves" }
        Assert-Rejected 'unmasked USERPROFILE' 'Unmasked USERPROFILE' { Assert-ServerEvidence -Evidence $fxDir }
    }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ decisions = @() }
    Assert-Rejected 'empty decisions' 'at least one roadmap decision' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ build = [ordered]@{ noahCoopSha256 = 'bad'; noahCoopShort = 'bad' } }
    Assert-Rejected 'invalid noahCoopSha256' 'Invalid build\.noahCoopSha256' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ build = [ordered]@{ noahCoopSha256 = $shaA; noahCoopShort = '000000000000'; testDriverSha256 = $shaB; testDriverShort = $shaB.Substring(0, 12) } }
    Assert-Rejected 'mismatched short hash' 'does not match noahCoopSha256' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ build = [ordered]@{ noahCoopSha256 = $shaA; noahCoopShort = $shaA.Substring(0, 12); testDriverSha256 = 'not-loaded'; testDriverShort = 'not-loaded' } }
    Assert-Rejected 'driver loaded without hash' 'testDriverSha256 is missing' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ setup = [ordered]@{ serverCopy = '<repo>'; profileMode = 'isolated'; sourceSave = 'early'; testDriverLoaded = $false; startupOrder = @(); processes = @() } }
    Assert-Rejected 'missing startupOrder' 'startupOrder and participating processes' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ saveComparison = [ordered]@{ unchanged = $false; realSaveCount = 2; earlySaveCount = 2; differences = @('modified: real/SaveData00.sav') } }
    Assert-Rejected 'PASS with modified save' 'not allowed when original saves changed' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ saveComparison = [ordered]@{ unchanged = $true; realSaveCount = 2; earlySaveCount = 0; differences = @() } }
    Assert-Rejected 'missing early save baseline' 'cover both real .* and early' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ logs = [ordered]@{ modErrors = 1; hangs = 0; files = @('steps.log', 'summary.txt', 'run1-server.log', 'evidence.json') } }
    Assert-Rejected 'PASS with modErrors' 'cannot have modErrors=1' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ logs = [ordered]@{ modErrors = 0; hangs = 1; files = @('steps.log', 'summary.txt', 'run1-server.log', 'evidence.json') } }
    Assert-Rejected 'PASS with unexpected hang' 'unexpected watchdog hangs=1' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ failures = @('Hidden defect') }
    Assert-Rejected 'PASS hiding failure' 'cannot hide recorded failures' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ outcome = 'KNOWN_DEFECT'; failures = @() }
    Assert-Rejected 'KNOWN_DEFECT without failure explanation' 'must list at least one explicit failure' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir -Overrides @{ logs = [ordered]@{ modErrors = 0; hangs = 0; files = @('steps.log', 'nonexistent.log') } }
    Assert-Rejected 'missing listed log file' 'Listed log file does not exist' { Assert-ServerEvidence -Evidence $fxDir }

    Write-FixtureEvidence -Dir $fxDir
    [IO.File]::WriteAllText((Join-Path $fxDir 'summary.txt'), "RESULT: FAIL`n")
    Assert-Rejected 'mismatched summary.txt' 'summary\.txt does not report RESULT: PASS' { Assert-ServerEvidence -Evidence $fxDir }

    # 4. Assert-ServerFailures checks across all 8 failure cases (both KNOWN_DEFECT and VERIFIED)
    $caseDir = Join-Path $tempRoot 'case'

    # 4a. SeedFailure
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('Seed failed yet dungeon started')
        observed = [ordered]@{
            expectedModErrors = $true
            subcases          = @(
                [ordered]@{ kind = 'missing'; enteredDungeon = $true; markerWritten = $true },
                [ordered]@{ kind = 'corrupt'; enteredDungeon = $true; markerWritten = $true },
                [ordered]@{ kind = 'locked';  enteredDungeon = $true; markerWritten = $true }
            )
        }
    } -ExtraFiles @{
        'missing-server.log' = 'Save path verified=True'
        'missing-mod.log'    = "Seeding from P1's world data failed"
        'corrupt-server.log' = 'Save path verified=True'
        'corrupt-mod.log'    = "Seeding from P1's world data failed"
        'locked-server.log'  = 'Save path verified=True'
        'locked-mod.log'     = "Seeding from P1's world data failed"
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'SeedFailure') -cne 'KNOWN_DEFECT') { throw 'SeedFailure KNOWN_DEFECT check failed' }

    $seedKinds = @('missing', 'corrupt', 'locked', 'marker-blocked', 'destination-locked', 'invalid-phase')
    $seedSnapshot = @("SaveData00.sav $shaA", "SystemSave.sav $shaB")
    $unmarkedSnapshot = $seedSnapshot + @("NoahServer-room.txt $shaB")
    $seedLogs = @{}
    foreach ($kind in $seedKinds) {
        $failureLog = "Save path verified=True`nIsolation verified: all non-world fields and tutorial flags match the template`nInitialization blocked: Could not load $kind data. Retry by creating NoahServer.retry"
        $seedLogs["$kind-before-retry-server.log"] = $failureLog
        $seedLogs["$kind-before-retry-phase.log"] = ''
        $seedLogs["$kind-server.log"] = "$failureLog`nRetry requested for world initialization`nInitialization verified: slot 1`nStarting dungeon d0001`nRoom checkpoint: stage/room saved to slot 1: True"
        $seedLogs["$kind-mod.log"] = 'clean'
        $seedLogs["$kind-restart-server.log"] = "Save path verified=True`nValidated existing world: slot 1`nResuming in the checkpoint room stage/room (restart began at the stage entrance)"
    }
    $seedLogs['unmarked-world-server.log'] = "Save path verified=True`nInitialization blocked: Unmarked existing world or recovery data. Preserve the profile. Retry by creating NoahServer.retry in the server profile."
    $seedLogs['unmarked-world-before-retry-phase.log'] = ''
    $seedRetestRecord = @{
        outcome  = 'VERIFIED'
        observed = [ordered]@{
            initializationRetest = $true
            unmarkedWorld = [ordered]@{ before = $unmarkedSnapshot; after = $unmarkedSnapshot }
            subcases = @($seedKinds | ForEach-Object {
                [ordered]@{
                    kind = $_
                    enteredDungeon = $false
                    markerWritten = $false
                    profileBeforeFailure = $seedSnapshot
                    profileAfterFailure = $seedSnapshot
                    retrySucceeded = $true
                    retryMarker = $shaA
                    restartMarker = $shaA
                    retryRoom = 'stage/room'
                }
            })
        }
    }
    Write-FixtureEvidence -Dir $caseDir -Overrides $seedRetestRecord -ExtraFiles $seedLogs
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'SeedFailure') -cne 'VERIFIED') { throw 'SeedFailure VERIFIED check failed' }
    Add-Content -LiteralPath (Join-Path $caseDir 'missing-before-retry-phase.log') -Value 'state:Main->EnterDungeon'
    Assert-Rejected 'SeedFailure phase evidence of premature entry' 'proceeded before Retry' {
        Assert-ServerFailures -Evidence $caseDir -Case 'SeedFailure'
    }
    Write-FixtureEvidence -Dir $caseDir -Overrides $seedRetestRecord -ExtraFiles $seedLogs
    Add-Content -LiteralPath (Join-Path $caseDir 'locked-restart-server.log') -Value 'Seeded from P1'
    Assert-Rejected 'SeedFailure reseeded on restart' 'attempted initialization again during restart' {
        Assert-ServerFailures -Evidence $caseDir -Case 'SeedFailure'
    }
    $seedRetestRecord.observed.subcases[0].profileAfterFailure = @("SaveData00.sav $shaB", "SystemSave.sav $shaB")
    Write-FixtureEvidence -Dir $caseDir -Overrides $seedRetestRecord -ExtraFiles $seedLogs
    Assert-Rejected 'SeedFailure modified isolated save' 'failed to preserve the isolated profile while blocked' {
        Assert-ServerFailures -Evidence $caseDir -Case 'SeedFailure'
    }

    # 4b. RefusedSave
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('Room metadata advanced on refused save')
        observed = [ordered]@{ roomMetadataAdvancedOnRefusal = $true; retriedInSameRoom = $false }
    } -ExtraFiles @{
        'run1-trace.log'  = "FAILAUDIT enabled`nFAILAUDIT SaveGame(slot 1) refused"
        'run2-server.log' = 'Save path verified=True'
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'RefusedSave') -cne 'KNOWN_DEFECT') { throw 'RefusedSave KNOWN_DEFECT check failed' }

    # 4c. InterruptedWrite
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('No rotating checkpoints and fell back to empty slot 2')
        observed = [ordered]@{ saveFlushedSynchronouslyOnReturn = $false; roomMetadataStayedPrevious = $true; rotatingCheckpointsPresent = $false; silentlyStartedNewSlot = $true }
    } -ExtraFiles @{
        'run1-trace.log'  = "FAILAUDIT enabled`nFAILAUDIT terminating after SaveGame(slot 1)"
        'run2-server.log' = "Save path verified=True`nLoad menu: new file in slot 2"
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'InterruptedWrite') -cne 'KNOWN_DEFECT') { throw 'InterruptedWrite KNOWN_DEFECT check failed' }

    # 4d. UnreadyProbe
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('Answered probe at title before readiness')
        observed = [ordered]@{ answeredBeforeReady = $true }
    } -ExtraFiles @{
        'probe-early.log' = 'PROBE status=ANSWERED server=type 4, ...1234 elapsedMs=400 hellos=2 where=title'
        'probe-ready.log' = 'PROBE status=ANSWERED server=type 4, ...1234 elapsedMs=350 hellos=1 where=Town0001'
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'UnreadyProbe') -cne 'KNOWN_DEFECT') { throw 'UnreadyProbe KNOWN_DEFECT check failed' }

    # 4e. UnknownPrompt
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('Unknown menu omitted class and DialogMenu auto-clicked')
        observed = [ordered]@{ unknownMenuIdentifiesClass = $false; unverifiedDialogAutoClicked = $true }
    } -ExtraFiles @{
        'run1-trace.log'  = "failmenu: SystemMenu view=Opened state=Menu`nfaildialog: opened DialogMenu id=test -> True state=Open state=Menu"
        'run1-server.log' = "Save path verified=True`nPlay is waiting in a menu the server does not know (ma_0101_A_sta)`nClosing a prompt nobody is there to answer: DialogMenu"
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'UnknownPrompt') -cne 'KNOWN_DEFECT') { throw 'UnknownPrompt KNOWN_DEFECT check failed' }

    # 4f. SteamDrop
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('No automatic Steam game-server reconnection')
        observed = [ordered]@{ reconnectedAutomatically = $false; newSteamIdReported = $false }
    } -ExtraFiles @{
        'run1-trace.log'   = 'failsteam: LogOff requested (wasLoggedOn=True, beforeId=(type 4, ...1111))'
        'run1-server.log'  = "Save path verified=True`nSteam: game server lost its login"
        'probe-before.log' = 'PROBE status=ANSWERED server=type 4, ...1111 elapsedMs=300 hellos=1 where=Town0001'
        'probe-after.log'  = 'PROBE status=NO_ANSWER server=type 4, ...1111 elapsedMs=7000 hellos=20'
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'SteamDrop') -cne 'KNOWN_DEFECT') { throw 'SteamDrop KNOWN_DEFECT check failed' }

    # 4g. StallWatchdog
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'VERIFIED'
        observed = [ordered]@{ expectedWatchdogHangs = $true; hangsBeforeInjection = 0; hangsAfterInjection = 1 }
        logs     = [ordered]@{ modErrors = 0; hangs = 1; files = @('steps.log', 'summary.txt', 'run1-server.log', 'run1-trace.log', 'run1-hang.log', 'evidence.json') }
    } -ExtraFiles @{
        'run1-trace.log' = "failstall: blocking main thread for 6500ms`nfailstall: resumed after 6500ms"
        'run1-hang.log'  = '19:00:08 HANG: no frame for 5s after frame 412. Main thread is in: game (entered after: ServerMode)'
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'StallWatchdog') -cne 'VERIFIED') { throw 'StallWatchdog VERIFIED check failed' }

    # 4h. DriverDisabled
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'KNOWN_DEFECT'
        failures = @('Auto-entered dungeon without command')
        build    = [ordered]@{ noahCoopSha256 = $shaA; noahCoopShort = $shaA.Substring(0, 12); testDriverSha256 = 'not-loaded'; testDriverShort = 'not-loaded'; steamProbeSha256 = 'not-used'; steamProbeShort = 'not-used' }
        setup    = [ordered]@{ serverCopy = '<repo>\SpacewarTest\Dual\Server'; profileMode = 'isolated'; sourceSave = 'early'; testDriverLoaded = $false; auditModes = @(); startupOrder = @('run1:server'); processes = @([ordered]@{ tag = 'run1'; role = 'server'; pid = 1 }) }
        observed = [ordered]@{ commandIgnored = $true; enteredDungeonWithoutCommand = $true }
    }
    if ((Assert-ServerFailures -Evidence $caseDir -Case 'DriverDisabled') -cne 'KNOWN_DEFECT') { throw 'DriverDisabled KNOWN_DEFECT check failed' }

    # Dishonest verdict rejection: claiming VERIFIED when RefusedSave defect occurred
    Write-FixtureEvidence -Dir $caseDir -Overrides @{
        outcome  = 'VERIFIED'
        observed = [ordered]@{ roomMetadataAdvancedOnRefusal = $true; retriedInSameRoom = $false }
    } -ExtraFiles @{
        'run1-trace.log'  = "FAILAUDIT enabled`nFAILAUDIT SaveGame(slot 1) refused"
        'run2-server.log' = 'Save path verified=True'
    }
    Assert-Rejected 'dishonest RefusedSave VERIFIED' 'does not match evaluated verdict' { Assert-ServerFailures -Evidence $caseDir -Case 'RefusedSave' }

    # 5. Replay any committed live failure evidence under SpacewarTest/Evidence/v0.5.0-b-failures/
    $liveFailuresRoot = Join-Path $PSScriptRoot '..\Evidence\v0.5.0-b-failures'
    $replayedLive = 0; $failedLive = 0
    $liveCases = @{}; $newest = @{}
    if (Test-Path -LiteralPath $liveFailuresRoot -PathType Container) {
        foreach ($caseFolder in @(Get-ChildItem -LiteralPath $liveFailuresRoot -Directory)) {
            foreach ($runFolder in @(Get-ChildItem -LiteralPath $caseFolder.FullName -Directory | Sort-Object Name)) {
                $runEvidence = Join-Path $runFolder.FullName 'evidence.json'
                if (Test-Path -LiteralPath $runEvidence -PathType Leaf) {
                    $run = Get-Content -LiteralPath $runEvidence -Raw | ConvertFrom-Json
                    $newest[$caseFolder.Name] = [pscustomobject]@{ Run = $runFolder.Name; Outcome = $run.outcome }
                    if ($caseFolder.Name -eq 'UnknownPrompt' -and $runFolder.Name -eq '20261216-171613') {
                        # Original diagnostic opened the view during gameplay and missed the menu handler.
                        Assert-Rejected 'view opened in Main' 'did not reach the native Menu state' {
                            Assert-ServerFailures -Evidence $runFolder.FullName -Case UnknownPrompt
                        }
                        continue
                    }
                    if ($run.outcome -eq 'FAIL') {
                        # A failed attempt is a record of that run, never a baseline: its record must still be sound.
                        [void](Assert-ServerEvidence -Evidence $runFolder.FullName)
                        $failedLive++
                        continue
                    }
                    [void](Assert-ServerFailures -Evidence $runFolder.FullName -Case $caseFolder.Name)
                    $liveCases[$caseFolder.Name] = $true
                    $replayedLive++
                }
            }
        }
    }

    if ($RequireBaseline) {
        foreach ($name in 'SeedFailure','RefusedSave','InterruptedWrite','UnreadyProbe','UnknownPrompt','SteamDrop','StallWatchdog','DriverDisabled') {
            if (!$liveCases.ContainsKey($name)) { throw "Missing live baseline for $name" }
            # An older pass does not make up for a newer failure.
            if ($newest[$name].Outcome -eq 'FAIL') { throw "The newest run of $name failed: $($newest[$name].Run)" }
        }
    }
    Write-Output "Step 03 infrastructure checks passed: masking, dual-save diffing, 16 negative evidence mutations, 8 failure case evaluators, $replayedLive live records across $($liveCases.Count) cases, $failedLive records of failed attempts."
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
