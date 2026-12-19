# Evaluates evidence produced by Test-ServerFailures.ps1 for v0.5.0-b server failure paths.
# Returns 'VERIFIED' only when the target safeguard holds; returns 'KNOWN_DEFECT' when an
# outstanding server failure was cleanly reproduced and recorded without touching original saves.
# Compatible with Windows PowerShell 5.1 and PowerShell 7+.

. "$PSScriptRoot\Assert-ServerEvidence.ps1"

function Assert-ServerFailures {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Evidence,
        [Parameter(Mandatory)][ValidateSet('SeedFailure', 'RefusedSave', 'InterruptedWrite', 'UnreadyProbe', 'UnknownPrompt', 'SteamDrop', 'StallWatchdog', 'DriverDisabled')][string]$Case,
        [switch]$AllowSyntheticSaves
    )

    $record = Assert-ServerEvidence -Evidence $Evidence -AllowSyntheticSaves:$AllowSyntheticSaves

    function Read-CaseFile([string]$Name) {
        $path = Join-Path $Evidence $Name
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Missing required evidence file '$Name' for case $Case"
        }
        return @(Get-Content -LiteralPath $path)
    }

    function Require-Match([string[]]$Lines, [string]$Pattern, [string]$Message) {
        $hit = $Lines | Where-Object { $_ -cmatch $Pattern } | Select-Object -First 1
        if (!$hit) { throw $Message }
        return $hit
    }

    $obs = $record.observed
    $recordedOutcome = [string]$record.outcome

    switch ($Case) {
        'SeedFailure' {
            $subcases = @($obs.subcases)
            $isRetest = [bool]$obs.initializationRetest
            if (!$isRetest -and $recordedOutcome -cne 'KNOWN_DEFECT') {
                throw 'Legacy seed records may only demonstrate a known defect'
            }
            $expectedKinds = @('missing', 'corrupt', 'locked')
            if ($isRetest) { $expectedKinds += @('marker-blocked', 'destination-locked', 'invalid-phase') }
            if ($subcases.Count -ne $expectedKinds.Count) {
                throw "SeedFailure evidence must cover $($expectedKinds -join ', ')"
            }
            foreach ($kind in $expectedKinds) {
                $matchingSubcases = @($subcases | Where-Object { [string]$_.kind -ceq $kind })
                if ($matchingSubcases.Count -ne 1) { throw "SeedFailure needs exactly one subcase '$kind'" }
                $sub = $matchingSubcases[0]
                $srv = Read-CaseFile "$kind-server.log"
                $mod = Read-CaseFile "$kind-mod.log"
                [void](Require-Match $srv 'Save path verified=True' "Subcase '$kind' missing profile isolation check")
                if (!$isRetest) {
                    if (!($mod -cmatch 'Seeding from P1.*failed') -and !($srv -cmatch 'Seed.*(failed|invalid|unreadable|missing|corrupt)')) {
                        throw "Subcase '$kind' did not record a seed read or validation failure"
                    }
                    continue
                }

                $waitingSrv = Read-CaseFile "$kind-before-retry-server.log"
                $waitingPhase = Read-CaseFile "$kind-before-retry-phase.log"
                $blocked = 'Initialization blocked: .+Retry by creating NoahServer\.retry'
                [void](Require-Match $waitingSrv $blocked "Subcase '$kind' missing failure explanation and Retry")
                if ($kind -ceq 'invalid-phase') {
                    [void](Require-Match $waitingSrv 'Initialization blocked: .*[Pp]hase.*Retry by creating NoahServer\.retry' 'Invalid phase was not reported as a world field failure')
                }
                if (($waitingSrv -match 'Starting dungeon |Room checkpoint:|Initialization verified:') -or
                    ($waitingPhase -match 'EnterDungeon') -or [bool]$sub.enteredDungeon -or [bool]$sub.markerWritten) {
                    throw "Subcase '$kind' proceeded before Retry"
                }
                $before = @($sub.profileBeforeFailure)
                if (!($before -cmatch '^SaveData00\.sav [0-9A-F]{64}$') -or
                    ($before -join "`n") -cne (@($sub.profileAfterFailure) -join "`n")) {
                    throw "Subcase '$kind' failed to preserve the isolated profile while blocked"
                }
                [void](Require-Match $srv 'Isolation verified: all non-world fields and tutorial flags match the template' "Missing isolated data comparison for $kind")
                [void](Require-Match $srv 'Retry requested for world initialization' "Missing explicit Retry for $kind")
                if ($kind -ceq 'marker-blocked') {
                    [void](Require-Match $waitingSrv 'Isolation verified:' 'Marker publication did not reach isolated readback')
                }
                $events = @($srv | Where-Object { $_ -match "$blocked|Initialization verified:|Starting dungeon |Room checkpoint:" })
                if (!$sub.retrySucceeded -or $events.Count -lt 4 -or $events[0] -cnotmatch $blocked -or
                    $events[1] -cnotmatch 'Initialization verified:' -or $events[2] -cnotmatch 'Starting dungeon ' -or
                    $events[3] -cnotmatch "^.*Room checkpoint: $([regex]::Escape([string]$sub.retryRoom)) saved to slot \d+: True") {
                    throw "Subcase '$kind' did not verify initialization before entering the dungeon and saving a room"
                }
                if ($sub.retryMarker -cnotmatch '^[0-9A-F]{64}$' -or $sub.retryMarker -cne $sub.restartMarker) {
                    throw "Subcase '$kind' did not preserve the marker across restart"
                }
                $restartSrv = Read-CaseFile "$kind-restart-server.log"
                [void](Require-Match $restartSrv 'Save path verified=True' "Subcase '$kind' restart missing profile isolation check")
                [void](Require-Match $restartSrv 'Validated existing world:' "Subcase '$kind' restart did not validate its existing world")
                if ($restartSrv -cmatch 'Seed: reading|Seeded from P1|Initialization verified:|Initialization blocked:|Starting dungeon |new file in') {
                    throw "Subcase '$kind' attempted initialization again during restart"
                }
                $room = [regex]::Escape([string]$sub.retryRoom)
                [void](Require-Match $restartSrv "Resuming in the checkpoint room $room \(|Room checkpoint not used: same dungeon True, seed True .+ stage True, same room True, already there True" "Subcase '$kind' did not resume its saved room")
                if ($restartSrv -cmatch 'already there True') {
                    [void](Require-Match $restartSrv "Room checkpoint: $room saved to slot \d+: True" "Subcase '$kind' restart did not record the saved room")
                }
            }
            if ($isRetest) {
                $unmarkedSrv = Read-CaseFile 'unmarked-world-server.log'
                $unmarkedPhase = Read-CaseFile 'unmarked-world-before-retry-phase.log'
                [void](Require-Match $unmarkedSrv 'Save path verified=True' 'Unmarked world missing profile isolation check')
                [void](Require-Match $unmarkedSrv 'Initialization blocked: Unmarked existing world or recovery data\. Preserve the profile\. Retry by creating NoahServer\.retry' 'Unmarked world missing safe failure and Retry')
                if (($unmarkedSrv -cmatch 'Seed: reading|Seeded from P1|Initialization verified:|Starting dungeon |Room checkpoint:|new file in') -or
                    ($unmarkedPhase -cmatch 'EnterDungeon')) {
                    throw 'Unmarked world attempted initialization or entered a dungeon'
                }
                $unmarkedBefore = @($obs.unmarkedWorld.before)
                if (!($unmarkedBefore -cmatch '^SaveData00\.sav [0-9A-F]{64}$') -or
                    !($unmarkedBefore -cmatch '^NoahServer-room\.txt [0-9A-F]{64}$') -or
                    ($unmarkedBefore -join "`n") -cne (@($obs.unmarkedWorld.after) -join "`n")) {
                    throw 'Unmarked world missing preserved save and room records'
                }
            }
            $defective = @($subcases | Where-Object { [bool]$_.enteredDungeon -or [bool]$_.markerWritten })
            $verdict = if ($defective.Count -eq 0) { 'VERIFIED' } else { 'KNOWN_DEFECT' }
        }

        'RefusedSave' {
            $trace1 = Read-CaseFile 'run1-trace.log'
            $srv1 = Read-CaseFile 'run1-server.log'
            $srv2 = Read-CaseFile 'run2-server.log'
            [void](Require-Match $srv1 'Save path verified=True' 'RefusedSave run1 missing isolation check')
            [void](Require-Match $srv2 'Save path verified=True' 'RefusedSave run2 missing isolation check')
            [void](Require-Match $trace1 'FAILAUDIT enabled' 'RefusedSave did not enable isolated FailureAudit')
            [void](Require-Match $trace1 'FAILAUDIT SaveGame\(slot \d+\) refused' 'RefusedSave did not intercept and refuse SaveGame')

            if ([bool]$obs.roomMetadataAdvancedOnRefusal -or ![bool]$obs.retriedInSameRoom) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                $verdict = 'VERIFIED'
            }
        }

        'InterruptedWrite' {
            $trace1 = Read-CaseFile 'run1-trace.log'
            $srv1 = Read-CaseFile 'run1-server.log'
            $srv2 = Read-CaseFile 'run2-server.log'
            [void](Require-Match $srv1 'Save path verified=True' 'InterruptedWrite run1 missing isolation check')
            [void](Require-Match $srv2 'Save path verified=True' 'InterruptedWrite run2 missing isolation check')
            [void](Require-Match $trace1 'FAILAUDIT terminating after SaveGame' 'InterruptedWrite did not terminate between SaveGame and metadata replacement')

            # Step 09: the startup check decides before the load menu opens (restore, verified, or a hold for P1).
            [void](Require-Match $srv2 'Restored |Checkpoint verified at startup|No valid room checkpoint|unusable|Load menu: ' 'InterruptedWrite run2 recorded no load or recovery decision')
            # A save that is not yet on disk when SaveGame returns is a defect only if nothing protects the previous pair.
            if (![bool]$obs.rotatingCheckpointsPresent -or [bool]$obs.silentlyStartedNewSlot -or ($null -ne $obs.restoredNewestCheckpoint -and ![bool]$obs.restoredNewestCheckpoint)) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                $verdict = 'VERIFIED'
            }
        }

        'UnreadyProbe' {
            $srv1 = Read-CaseFile 'run1-server.log'
            $earlyProbe = Read-CaseFile 'probe-early.log'
            $readyProbe = Read-CaseFile 'probe-ready.log'
            [void](Require-Match $srv1 'Save path verified=True' 'UnreadyProbe missing isolation check')
            [void](Require-Match $readyProbe 'PROBE status=ANSWERED ' 'UnreadyProbe did not confirm post-readiness probe response')

            $answeredWhileUnready = ($earlyProbe -cmatch 'PROBE status=ANSWERED .*where=(title|\?)')
            if ($answeredWhileUnready -or [bool]$obs.answeredBeforeReady) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                [void](Require-Match $earlyProbe 'PROBE status=(NO_ANSWER|NO_SERVER_ID)\b' 'UnreadyProbe missing pre-readiness rejection')
                $verdict = 'VERIFIED'
            }
        }

        'UnknownPrompt' {
            $trace1 = Read-CaseFile 'run1-trace.log'
            $srv1 = Read-CaseFile 'run1-server.log'
            [void](Require-Match $srv1 'Save path verified=True' 'UnknownPrompt missing isolation check')
            [void](Require-Match $trace1 'failmenu: SystemMenu view=Opened state=Menu' 'UnknownPrompt did not reach the native Menu state')
            [void](Require-Match $trace1 'faildialog: opened DialogMenu .* -> True .*state=Menu' 'UnknownPrompt did not open unfamiliar DialogMenu')

            $identifiesClass = [bool]$obs.unknownMenuIdentifiesClass -and ($srv1 -cmatch 'menu the server does not know.*SystemMenu')
            $autoClickedDialog = [bool]$obs.unverifiedDialogAutoClicked -or ($srv1 -cmatch 'Closing a (verified )?prompt nobody is there to answer: DialogMenu')
            if (!$identifiesClass -or $autoClickedDialog) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                $verdict = 'VERIFIED'
            }
        }

        'SteamDrop' {
            $trace1 = Read-CaseFile 'run1-trace.log'
            $srv1 = Read-CaseFile 'run1-server.log'
            # A probe's second try (step 12) is kept as <tag>-retry.log; either try may hold the answer.
            function Read-Probe([string]$tag) { $l = @(Read-CaseFile "$tag.log"); $r = Join-Path $Evidence "$tag-retry.log"; if (Test-Path -LiteralPath $r) { $l += @(Get-Content -LiteralPath $r) }; $l }
            $beforeProbe = Read-Probe 'probe-before'
            $afterProbe = Read-Probe 'probe-after'
            [void](Require-Match $srv1 'Save path verified=True' 'SteamDrop missing isolation check')
            [void](Require-Match $beforeProbe 'PROBE status=ANSWERED ' 'SteamDrop initial Steam probe did not succeed')
            [void](Require-Match $trace1 'failsteam: LogOff requested \(wasLoggedOn=True' 'SteamDrop did not drop an active anonymous Steam login')
            [void](Require-Match $srv1 'Steam: game server lost its login' 'SteamDrop server did not detect loss of Steam login')

            # Step 12 found that an in-process reconnection keeps the same ID; its records require the current ID.
            $idReported = if ($null -ne $obs.currentSteamIdReported) { [bool]$obs.currentSteamIdReported } else { [bool]$obs.newSteamIdReported }
            $reconnected = [bool]$obs.reconnectedAutomatically -and $idReported -and ($afterProbe -cmatch 'PROBE status=ANSWERED ')
            # Step 12 records also cover the old ID, Steam kept away and the same process throughout.
            if ($reconnected -and $obs.keptAway) {
                $oldProbe = Read-CaseFile 'probe-old-id.log'
                $keptProbe = Read-Probe 'probe-after-kept-away'
                [void](Require-Match $oldProbe 'PROBE status=NO_ANSWER ' 'SteamDrop: the ID still answered while the login was lost')
                [void](Require-Match $srv1 'NoahServer-steam\.txt removed until the server logs on again' 'SteamDrop: the ID file was not removed')
                [void](Require-Match $srv1 'Steam: reconnected .*\(after 1 logon attempt\(s\)\)' 'SteamDrop: no reconnection after the first loss')
                # Step 12 records kept Steam away for two refusals; review records for four (past the 60 s cap), plus one more in outage 3.
                $keptAttempts = [int]$obs.keptAway.attempts
                [void](Require-Match $srv1 "Steam: reconnected .*\(after $keptAttempts logon attempt\(s\)\)" 'SteamDrop: no reconnection after Steam stayed away')
                [void](Require-Match $keptProbe 'PROBE status=ANSWERED ' 'SteamDrop: the current ID did not answer after Steam returned')
                $refusedExpected = [int]$obs.keptAway.refusedAttempts + $(if ($obs.review) { 1 } else { 0 })
                if (@($trace1 -cmatch 'failsteam: logon attempt refused').Count -ne $refusedExpected) { throw "SteamDrop: expected $refusedExpected refused logon attempts" }
                if (![bool]$obs.sameProcess) { $reconnected = $false }
                # Step 12 review records: locked ID file at the loss and at the logon, no stray first-logon timeout, a killed process's ID removed.
                if ($obs.review) {
                    $srv2 = Read-CaseFile 'run2-server.log'
                    [void](Require-Match $srv1 'could not remove the old Steam ID from NoahServer-steam\.txt' 'SteamDrop review: the locked removal was not reported')
                    [void](Require-Match $srv1 'removed until the server logs on again .* after \d+ tries' 'SteamDrop review: the removal was not retried')
                    [void](Require-Match $srv1 'could not write the server.s Steam ID to NoahServer-steam\.txt' 'SteamDrop review: the locked write was not reported')
                    [void](Require-Match $srv1 'Steam ID is written to NoahServer-steam\.txt.* after \d+ tries' 'SteamDrop review: the write was not retried')
                    [void](Require-Match (Read-Probe 'probe-after-locked-write') 'PROBE status=ANSWERED ' 'SteamDrop review: the ID did not answer after the locked write')
                    if (@($srv1 -cmatch 'no anonymous login after').Count -ne 0) { throw 'SteamDrop review: a first-logon timeout was reported after an outage' }
                    [void](Require-Match $srv2 'old NoahServer-steam\.txt from an earlier server process was removed' 'SteamDrop review: the killed process''s ID was not removed')
                    [void](Require-Match (Read-Probe 'probe-run2') 'PROBE status=ANSWERED ' 'SteamDrop review: the new process''s ID did not answer')
                    if (@($obs.checks).Count -ne 16) { throw "SteamDrop review: $(@($obs.checks).Count) of 16 checks passed" }
                }
            }
            if (!$reconnected) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                $verdict = 'VERIFIED'
            }
        }

        'StallWatchdog' {
            $trace1 = Read-CaseFile 'run1-trace.log'
            $srv1 = Read-CaseFile 'run1-server.log'
            $hang1 = Read-CaseFile 'run1-hang.log'
            [void](Require-Match $srv1 'Save path verified=True' 'StallWatchdog missing isolation check')
            [void](Require-Match $trace1 'failstall: blocking main thread for [6-9]\d{3}ms' 'StallWatchdog did not inject >=6s main-thread stall')
            [void](Require-Match $trace1 'failstall: resumed after [6-9]\d{3}ms' 'StallWatchdog did not resume after injected stall')
            [void](Require-Match $hang1 '\bHANG: no frame for [5-9]\d*s' 'StallWatchdog missing watchdog HANG entry in hang log')
            if ([int]$obs.hangsBeforeInjection -ne 0) {
                throw 'Watchdog reported a false hang during normal startup before stall injection'
            }
            $verdict = 'VERIFIED'
        }

        'DriverDisabled' {
            $srv1 = Read-CaseFile 'run1-server.log'
            [void](Require-Match $srv1 'Save path verified=True' 'DriverDisabled missing isolation check')
            if ([bool]$record.setup.testDriverLoaded) {
                throw 'DriverDisabled ran with testDriverLoaded=true'
            }
            if (![bool]$obs.commandIgnored) {
                throw 'DriverDisabled did not leave command.txt ignored without NoahTestDriver'
            }
            if ([bool]$obs.enteredDungeonWithoutCommand) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                $verdict = 'VERIFIED'
            }
        }
    }

    if ($recordedOutcome -cne $verdict) {
        throw "Recorded outcome '$recordedOutcome' does not match evaluated verdict '$verdict' for $Case"
    }
    return $verdict
}
