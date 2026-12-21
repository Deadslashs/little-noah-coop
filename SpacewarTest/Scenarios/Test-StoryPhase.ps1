# Step 01 story-phase comparison connected to Step 03 shared server testing infrastructure.
# Run from a fresh PowerShell process after building both projects with SkipDeploy=true.
# Only uses the isolated test installation. Route skips are for observation, never boss-clear evidence.
param([ValidateSet('both', 'early', 'p1')][string]$Save = 'both', [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '01' -Scenario "StoryPhase-$Save" `
    -EvidenceCategory 'v0.5.0-b-story' `
    -Decisions @('S04', 'S10', 'S17', 'S48') `
    -WorkPrefix 'story' `
    -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_STORY_AUDIT = '1' }

function Get-StorySequence([string]$tag) {
    # Ignore render timing and intermediate loading frames. Compare the settled town
    # after seeding, room entry/exit, active event IDs and each open dialogue in order.
    $lines = Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$tag.log")
    if (!($lines -match 'AUDIT dungeonSeed=874996794$')) { throw "$tag missing controlled seed" }
    $snapshots = @($lines -match 'AUDIT room=' | ForEach-Object { $_ -replace '^.*AUDIT ', '' })
    $town = $snapshots -match '^room=/Town0001 .* state=Main ' | Select-Object -Last 1
    if (!$town) { throw "$tag missing town snapshot" }
    $town
    $arrivals = @(Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$tag-server.log") | ForEach-Object {
        if ($_ -match 'Room checkpoint: (\S+) saved') { $Matches[1] }
        elseif ($_ -match 'Room checkpoint in (\S+) waits until the room is cleared') { $Matches[1] }
    })
    if ($arrivals.Count -ne 8 -or $arrivals[1] -notlike 'stg_0102_n/*' -or $arrivals[-1] -notlike 'stg_0203_nb_*') {
        throw "$tag incomplete route"
    }
    foreach ($room in $arrivals) {
        $visits = @($snapshots | Where-Object { $_.StartsWith("room=$room ") })
        $main = @($visits -match ' state=Main ')
        if (!$main.Count) { throw "$tag missing settled state at $room" }
        $main[0]
        $lastEvent = ''
        foreach ($snapshot in ($visits -match ' state=Event ')) {
            if ($snapshot -notmatch ' event=(\S+) dialog=(\S+) ') { throw "$tag missing event ID" }
            $pair = "$($Matches[1]) $($Matches[2])"
            if ($Matches[2] -ne '-' -and $Matches[1] -in @('?', '-')) { throw "$tag missing dialogue event ID" }
            if ($pair -ne $lastEvent) { $snapshot }
            $lastEvent = $pair
        }
        $main[-1]
    }
}

function Compare-StoryArms([string]$name) {
    $whole = @(Get-StorySequence "$name-whole")
    $seed = @(Get-StorySequence "$name-seeded")
    if (!($whole -match 'dialog=\d+pages')) { throw "$name no dialogue observed" }
    for ($i = 0; $i -lt [Math]::Max($whole.Count, $seed.Count); $i++) {
        if ($whole[$i] -cne $seed[$i]) {
            Write-ServerStep -Context $ctx -Message "$name divergence at sample $i. Whole $($whole[$i]) / Seeded $($seed[$i])"
            throw "$name mismatched story sequences"
        }
    }
    Write-ServerStep -Context $ctx -Message "$name matched $($whole.Count) samples across town, eight stages and events"
    return $whole.Count
}

function Invoke-StoryArm([string]$tag, [string]$src, [bool]$seeded) {
    $profile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir $tag) -Force).FullName
    $seedCopy = $null
    if ($seeded) {
        Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $profile -Force
        $seedCopy = Join-Path $ctx.WorkDir "$tag-seed.sav"
        Copy-Item -LiteralPath (Join-Path $src 'SaveData00.sav') -Destination $seedCopy -Force
        Set-ItemProperty -LiteralPath $seedCopy -Name IsReadOnly -Value $true
    } else {
        Copy-Item -LiteralPath (Join-Path $src 'SaveData00.sav'), (Join-Path $src 'SystemSave.sav') -Destination $profile -Force
    }

    $rec = Start-IsolatedServerProcess -Context $ctx -Tag $tag -ProfileDir $profile -SeedFile $seedCopy
    $rawServerIssues = $false
    try {
        $previous = ''
        for ($i = 1; $i -le 8; $i++) {
            $last = Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description "$tag stage $i checkpoint" -Seconds 130 -PollMilliseconds 600 -Condition {
                $lines = Read-ServerLogLines -Path $ctx.Paths.Server
                if ($lines -match 'verified=False|Seeding .* failed|World report failed') {
                    throw "$tag invalid profile"
                }
                $cp = $lines | Where-Object { $_ -match 'Room checkpoint: stg_|Room checkpoint in stg_\w+/\S+ waits until the room is cleared' } | Select-Object -Last 1
                if ($cp -and $cp -ne $previous) { return $cp }
                return $null
            }
            $allLines = Read-ServerLogLines -Path $ctx.Paths.Server
            $reached = if ($last -match 'checkpoint: (stg_\w+/\w+) saved .*: True;') { $Matches[1] }
                elseif ($last -match 'Room checkpoint in (stg_\w+/\w+) waits until the room is cleared') { $Matches[1] }
                else { $null }
            if (!($allLines -match 'Save path verified=True') -or !$reached) {
                throw "$tag checkpoint or isolation failed"
            }
            Write-ServerStep -Context $ctx -Message "$tag $i $reached"
            $previous = $last
            Start-Sleep -Milliseconds 500
            $traceNow = Read-ServerLogLines -Path $ctx.Paths.Trace
            if (!($traceNow -match 'AUDIT room=') -or ($traceNow -match 'AUDIT ERROR')) { throw 'Observer unavailable' }
            if (!($traceNow -match 'AUDIT dungeonSeed=874996794')) { throw 'Missing fixed seed' }
            if ($i -lt 8) { Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0' }
        }
        $srvCheck = Read-ServerLogLines -Path $ctx.Paths.Server
        if ($srvCheck -match 'using its own skip|World report failed|[Ss]eeding .*failed') {
            $rawServerIssues = $true
        }
    } finally {
        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $rec `
            -TraceFilter 'AUDIT |nextstage: ' -TraceLogName "$tag.log" `
            -ServerFilter 'Story scene in |Room checkpoint[: ]|World report: story phase|Seeded from|Starting dungeon|Save path verified=' `
            -ServerLogName "$tag-server.log"
    }
    if ($rawServerIssues) { throw "$tag invalid story trace" }
    if ($ctx.ModErrorCount -gt 0) { throw "$tag check mod log" }
}

$outcome = 'FAIL'
$matchedCounts = [ordered]@{}
$failures = New-Object System.Collections.ArrayList

try {
    Write-ServerStep -Context $ctx -Message 'Compare whole and seeded native rows, triggers, event IDs and counters on the same route (fixed seed 874996794).'
    foreach ($name in @('p1', 'early')) {
        if ($Save -ne 'both' -and $Save -ne $name) { continue }
        $src = if ($name -eq 'early') { $ctx.EarlySaves } else { $ctx.RealSaves }
        Invoke-StoryArm "$name-seeded" $src $true
        Invoke-StoryArm "$name-whole" $src $false
        $matchedCounts[$name] = Compare-StoryArms $name
    }
    Write-ServerStep -Context $ctx -Message 'PASS: story comparison only. No boss victory tested.'
    $outcome = 'PASS'
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add("Story comparison failed: $($_.Exception.Message)")
    throw
} finally {
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'whole-vs-seeded' `
        -SourceSave $Save `
        -AuditModes @('NOAH_STORY_AUDIT') `
        -Expectations @(
            'Match resolved phase row, registered phase triggers, active event IDs, dialogue page counts and boss counters between whole-save and seeded runs across town and 8 stages.'
        ) `
        -Observed ([ordered]@{ fixedDungeonSeed = 874996794; matchedSampleCounts = $matchedCounts }) `
        -Failures ($failures.ToArray()) `
        -CoverageGaps @('Uses nextstage 0 route crossings for paired story comparison; boss combat victory through damage belongs to Step 14.')

    if ($rec.outcome -cne 'PASS') { exit 1 }
}
