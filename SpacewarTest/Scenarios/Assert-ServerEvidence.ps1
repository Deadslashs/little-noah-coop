# Validates a v0.5.0-b server evidence folder against the shared acceptance contract:
# build hashes, setup and startup order, actions, expectations, observed results, explicit
# failures/coverage gaps, original save hash integrity, zero leaked .sav files, and zero
# unmasked Steam64 IDs or %USERPROFILE% paths. Compatible with PowerShell 5.1 and 7+.

function Assert-ServerEvidence {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Evidence,
        [switch]$AllowSyntheticSaves
    )

    if (!(Test-Path -LiteralPath $Evidence -PathType Container)) {
        throw "Evidence directory does not exist: $Evidence"
    }

    $evidenceFile = Join-Path $Evidence 'evidence.json'
    if (!(Test-Path -LiteralPath $evidenceFile -PathType Leaf)) {
        throw "Missing evidence.json in $Evidence"
    }
    $stepsFile = Join-Path $Evidence 'steps.log'
    if (!(Test-Path -LiteralPath $stepsFile -PathType Leaf)) {
        throw "Missing steps.log in $Evidence"
    }
    $summaryFile = Join-Path $Evidence 'summary.txt'
    if (!(Test-Path -LiteralPath $summaryFile -PathType Leaf)) {
        throw "Missing summary.txt in $Evidence"
    }

    $savFiles = @(Get-ChildItem -LiteralPath $Evidence -Recurse -File -Filter '*.sav' -ErrorAction SilentlyContinue)
    if ($savFiles.Count -gt 0) {
        throw "Save file leaked into evidence directory: $($savFiles[0].Name)"
    }

    $steamIdPattern = '\b(?:7656\d{9}|8556\d{9}|90\d{11}|10[89]\d{11}|11[0-2]\d{11})\d{4}\b'
    $userProfilePlain = $env:USERPROFILE
    $userProfileJson = if ($userProfilePlain) { $userProfilePlain.Replace('\', '\\') } else { $null }
    $userProfileSlash = if ($userProfilePlain) { $userProfilePlain.Replace('\', '/') } else { $null }

    foreach ($file in @(Get-ChildItem -LiteralPath $Evidence -Recurse -File)) {
        $raw = [IO.File]::ReadAllText($file.FullName)
        if ($raw -cmatch $steamIdPattern) {
            throw "Unmasked Steam ID found in evidence file $($file.Name)"
        }
        if ($userProfilePlain) {
            if ($raw.IndexOf($userProfilePlain, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                $raw.IndexOf($userProfileJson, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                $raw.IndexOf($userProfileSlash, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                throw "Unmasked USERPROFILE path found in evidence file $($file.Name)"
            }
        }
    }

    $record = [IO.File]::ReadAllText($evidenceFile) | ConvertFrom-Json
    if ($null -eq $record) { throw 'Empty evidence.json' }

    foreach ($required in @(
        'schemaVersion', 'step', 'scenario', 'decisions', 'timestampUtc', 'verificationLevel',
        'outcome', 'build', 'setup', 'actions', 'expectations', 'observed', 'failures',
        'coverageGaps', 'saveComparison', 'logs'
    )) {
        if ($null -eq $record.PSObject.Properties[$required]) {
            throw "Missing required field '$required' in evidence.json"
        }
    }

    if ([int]$record.schemaVersion -ne 1) {
        throw "Unsupported evidence schemaVersion: $($record.schemaVersion)"
    }
    if ([string]::IsNullOrWhiteSpace([string]$record.step)) {
        throw 'Missing step identifier in evidence.json'
    }
    if ([string]::IsNullOrWhiteSpace([string]$record.scenario)) {
        throw 'Missing scenario name in evidence.json'
    }
    if (@($record.decisions).Count -lt 1 -or (@($record.decisions) | Where-Object { [string]::IsNullOrWhiteSpace([string]$_) })) {
        throw 'Evidence must reference at least one roadmap decision'
    }

    $parsedTime = [DateTimeOffset]::MinValue
    if (![DateTimeOffset]::TryParse([string]$record.timestampUtc, [ref]$parsedTime)) {
        throw "Invalid timestampUtc: $($record.timestampUtc)"
    }

    $validLevels = @('sandbox', 'offline', 'two-pc')
    if ($validLevels -notcontains [string]$record.verificationLevel) {
        throw "Invalid verificationLevel: $($record.verificationLevel)"
    }

    $validOutcomes = @('PASS', 'VERIFIED', 'SEED_RESET', 'RECOVERY_DEFECT', 'KNOWN_DEFECT', 'FAIL', 'EXPLORATION')
    $outcome = [string]$record.outcome
    if ($validOutcomes -notcontains $outcome) {
        throw "Invalid outcome: $outcome"
    }

    $shaPattern = '^[0-9A-Fa-f]{64}$'
    $build = $record.build
    if ($null -eq $build) { throw 'Missing build metadata' }
    if ([string]$build.noahCoopSha256 -ceq 'not-applicable') {
        if ([string]$build.steamProbeSha256 -cnotmatch $shaPattern) {
            throw 'Standalone probe evidence requires a valid 64-hex steamProbeSha256'
        }
    } else {
        if ([string]$build.noahCoopSha256 -cnotmatch $shaPattern) {
            throw "Invalid build.noahCoopSha256: $($build.noahCoopSha256)"
        }
        $expectedShort = ([string]$build.noahCoopSha256).Substring(0, 12).ToUpperInvariant()
        if ([string]$build.noahCoopShort -cne $expectedShort) {
            throw "build.noahCoopShort ($($build.noahCoopShort)) does not match noahCoopSha256"
        }
    }

    $setup = $record.setup
    if ($null -eq $setup) { throw 'Missing setup metadata' }
    foreach ($setupField in @('serverCopy', 'profileMode', 'sourceSave', 'testDriverLoaded', 'startupOrder', 'processes')) {
        if ($null -eq $setup.PSObject.Properties[$setupField]) {
            throw "Missing setup.$setupField in evidence.json"
        }
    }
    if ([bool]$setup.testDriverLoaded) {
        if ([string]$build.testDriverSha256 -cnotmatch $shaPattern) {
            throw 'setup.testDriverLoaded is true but build.testDriverSha256 is missing or invalid'
        }
        $expectedDriverShort = ([string]$build.testDriverSha256).Substring(0, 12).ToUpperInvariant()
        if ([string]$build.testDriverShort -cne $expectedDriverShort) {
            throw 'build.testDriverShort does not match testDriverSha256'
        }
    }
    if ([string]$record.verificationLevel -ceq 'sandbox') {
        if (@($setup.startupOrder).Count -lt 1 -or @($setup.processes).Count -lt 1) {
            throw 'Sandbox evidence must record startupOrder and participating processes'
        }
    }

    if (@($record.actions).Count -lt 1) {
        throw 'Evidence must record at least one action'
    }
    if (@($record.expectations).Count -lt 1) {
        throw 'Evidence must record at least one expectation'
    }
    if ($null -eq $record.observed) {
        throw 'Evidence must record observed results'
    }

    $saves = $record.saveComparison
    if ($null -eq $saves) { throw 'Missing saveComparison' }
    if (!$AllowSyntheticSaves -and ([int]$saves.realSaveCount -lt 1 -or [int]$saves.earlySaveCount -lt 1)) {
        throw "saveComparison must cover both real ($($saves.realSaveCount)) and early ($($saves.earlySaveCount)) saves"
    }
    if ([bool]$saves.unchanged -and @($saves.differences).Count -ne 0) {
        throw 'saveComparison.unchanged is true while differences are non-empty'
    }
    if (![bool]$saves.unchanged -and $outcome -cne 'FAIL') {
        throw "Non-FAIL outcome '$outcome' not allowed when original saves changed"
    }

    $logs = $record.logs
    if ($null -eq $logs) { throw 'Missing logs metadata' }
    $logFiles = @($logs.files)
    if ($logFiles.Count -lt 1) {
        throw 'logs.files must list retained evidence files'
    }
    foreach ($listed in $logFiles) {
        $listedPath = Join-Path $Evidence ([string]$listed)
        if (!(Test-Path -LiteralPath $listedPath -PathType Leaf)) {
            throw "Listed log file does not exist in evidence folder: $listed"
        }
    }

    $modErrors = [int]$logs.modErrors
    $hangs = [int]$logs.hangs
    $allowExpectedErrors = ($null -ne $record.observed.PSObject.Properties['expectedModErrors']) -and [bool]$record.observed.expectedModErrors
    $allowExpectedHangs = ($null -ne $record.observed.PSObject.Properties['expectedWatchdogHangs']) -and [bool]$record.observed.expectedWatchdogHangs

    if ($outcome -in @('PASS', 'VERIFIED')) {
        if ($modErrors -ne 0) {
            throw "Outcome '$outcome' cannot have modErrors=$modErrors"
        }
        if ($hangs -ne 0 -and !$allowExpectedHangs) {
            throw "Outcome '$outcome' cannot have unexpected watchdog hangs=$hangs"
        }
        if (@($record.failures).Count -gt 0) {
            throw "Outcome '$outcome' cannot hide recorded failures"
        }
    } elseif ($outcome -in @('KNOWN_DEFECT', 'RECOVERY_DEFECT')) {
        if (@($record.failures).Count -lt 1) {
            throw "Outcome '$outcome' must list at least one explicit failure"
        }
        if ($modErrors -ne 0 -and !$allowExpectedErrors) {
            throw "Outcome '$outcome' recorded unexpected modErrors=$modErrors"
        }
        if ($hangs -ne 0 -and !$allowExpectedHangs) {
            throw "Outcome '$outcome' recorded unexpected hangs=$hangs"
        }
    } elseif ($outcome -ceq 'SEED_RESET') {
        if ($modErrors -ne 0 -or $hangs -ne 0) {
            throw "Outcome 'SEED_RESET' cannot have modErrors=$modErrors or hangs=$hangs"
        }
        if ((@($record.coverageGaps).Count + @($record.failures).Count) -lt 1) {
            throw "Outcome 'SEED_RESET' must explain the seed reset in coverageGaps or failures"
        }
    }

    $summaryLines = @(Get-Content -LiteralPath $summaryFile)
    if (!($summaryLines -cmatch ("^RESULT:\s+" + [regex]::Escape($outcome) + "(\s|$)"))) {
        throw "summary.txt does not report RESULT: $outcome"
    }

    return $record
}
