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
            if ($subcases.Count -lt 3) {
                throw 'SeedFailure evidence must cover missing, corrupt and locked seed subcases'
            }
            $expectedKinds = @('missing', 'corrupt', 'locked')
            foreach ($kind in $expectedKinds) {
                $sub = $subcases | Where-Object { [string]$_.kind -ceq $kind } | Select-Object -First 1
                if ($null -eq $sub) { throw "SeedFailure missing subcase '$kind'" }
                $srv = Read-CaseFile "$kind-server.log"
                $mod = Read-CaseFile "$kind-mod.log"
                [void](Require-Match $srv 'Save path verified=True' "Subcase '$kind' missing profile isolation check")
                if (!($mod -cmatch 'Seeding from P1.*failed') -and !($srv -cmatch 'Seed.*(failed|invalid|unreadable|missing|corrupt)')) {
                    throw "Subcase '$kind' did not record a seed read or validation failure"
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

            [void](Require-Match $srv2 'Load menu: |No usable save slot|fallback|rotating|restored backup' 'InterruptedWrite run2 recorded no load or recovery decision')
            # A save that is not yet on disk when SaveGame returns is a defect only if nothing protects the previous pair.
            if (![bool]$obs.rotatingCheckpointsPresent -or [bool]$obs.silentlyStartedNewSlot) {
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
            $autoClickedDialog = [bool]$obs.unverifiedDialogAutoClicked -or ($srv1 -cmatch 'Closing a prompt nobody is there to answer: DialogMenu')
            if (!$identifiesClass -or $autoClickedDialog) {
                $verdict = 'KNOWN_DEFECT'
            } else {
                $verdict = 'VERIFIED'
            }
        }

        'SteamDrop' {
            $trace1 = Read-CaseFile 'run1-trace.log'
            $srv1 = Read-CaseFile 'run1-server.log'
            $beforeProbe = Read-CaseFile 'probe-before.log'
            $afterProbe = Read-CaseFile 'probe-after.log'
            [void](Require-Match $srv1 'Save path verified=True' 'SteamDrop missing isolation check')
            [void](Require-Match $beforeProbe 'PROBE status=ANSWERED ' 'SteamDrop initial Steam probe did not succeed')
            [void](Require-Match $trace1 'failsteam: LogOff requested \(wasLoggedOn=True' 'SteamDrop did not drop an active anonymous Steam login')
            [void](Require-Match $srv1 'Steam: game server lost its login' 'SteamDrop server did not detect loss of Steam login')

            $reconnected = [bool]$obs.reconnectedAutomatically -and [bool]$obs.newSteamIdReported -and ($afterProbe -cmatch 'PROBE status=ANSWERED ')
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
