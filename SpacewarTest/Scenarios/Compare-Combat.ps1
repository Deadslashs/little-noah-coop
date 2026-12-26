# v0.5.2-b step 01: the co-op fight of a sandbox run beside a solo fight, written to comparison.json in the run's folder.
#   Compare-Combat.ps1 -Sandbox <sandbox evidence folder> [-Baseline <baseline evidence folder>]
# Without -Baseline: the newest solo baseline whose fight passes. A -Baseline that is empty, or no folder with a record,
# stops with an error; the message returned names the run used and how it was chosen. The solo fight has its own verdict (fight-verdict.json):
# the co-op fight's rules applied to the record up to the first exit after the clear. It is not the run's outcome: the run's
# developer commands are reported beside it, and are "not verified" while any check of theirs has failed. Each side's room, dungeon seed, builds and
# entry are written with the counts. Unless seed, room and builds all match it is labelled descriptive: then no difference
# may be put down to co-op.
# The script-level names are prefixed: a file that dot-sources this one keeps its own -Sandbox and -Baseline.
param([Alias('Sandbox')][string]$CompareSandbox, [Alias('Baseline')][string]$CompareBaseline)

. (Join-Path $PSScriptRoot 'Assert-CombatFight.ps1')

# Writes fight-verdict.json into a baseline folder and returns it; $null without a record. Evidence and summary stay as they are.
function Get-SoloFightVerdict([string]$folder) {
    $log = Join-Path $folder 'combat.log'; $check = Join-Path $folder 'combat-check.json'; $summary = Join-Path $folder 'summary.txt'
    if (!(Test-Path $log) -or !(Test-Path $check) -or !(Test-Path $summary)) { return $null }
    $lines = @(Get-Content -LiteralPath $log)
    $room = @($lines | Where-Object { $_ -match ' event=spawn .*side=enemy ' } | ForEach-Object { [regex]::Match($_, ' at=(\S+)').Groups[1].Value })[0]
    if (!$room) { return $null }
    $r = Test-CombatFight -Records ([ordered]@{ solo = [IO.File]::ReadAllText($log) }) -Room $room -ToExit
    $failures = @($r.Failures)
    $failed = @(Get-Content -LiteralPath $summary | Where-Object { $_ -match '^\s*(FAIL|CHECK FAIL)' })
    $steps = Join-Path $folder 'steps.log'
    if (Test-Path $steps) { $failed = @(Get-Content -LiteralPath $steps | Where-Object { $_ -match ' CHECK FAIL: ' } | ForEach-Object { $_ -replace '^.* CHECK FAIL: ', '' }) }
    $v = [ordered]@{
        fight = if ($failures.Count) { 'FAIL' } else { 'PASS' }; room = $room; fightFailures = @($failures); count = $r.Count; enemyAttacksAndHits = $r.EnemyAttacksAndHits
        runOutcome = if ((Get-Content -LiteralPath $summary) -match 'VERIFIED') { 'VERIFIED' } else { 'FAIL' }
        developerCommands = if ($failed.Count) { 'not verified' } else { 'verified' }; runFailedChecks = @($failed)
    }
    [IO.File]::WriteAllText((Join-Path $folder 'fight-verdict.json'), ($v | ConvertTo-Json -Depth 6))
    return [pscustomobject]$v
}

function Find-Baseline([string]$root) {
    $found = Get-ChildItem -LiteralPath (Join-Path $root 'SpacewarTest\Evidence\v0.5.2-b-baseline') -Directory | Sort-Object Name -Descending |
        Where-Object { (Get-SoloFightVerdict $_.FullName).fight -eq 'PASS' } | Select-Object -First 1
    if (!$found) { throw 'No solo baseline whose fight passes' }
    return $found.FullName
}

function Get-FightStats([string[]]$lines, [string]$room) {
    $l = @($lines | Where-Object { $_.Contains(" at=$room ") })
    function Pick([string]$p) { @($l | Where-Object { $_ -match $p }) }
    $s = [ordered]@{}
    foreach ($row in @(@('enemySpawns', ' event=spawn .*side=enemy '), @('reusedLives', ' event=spawn .* h=\S+#\S+ side=enemy '), @('targets', ' event=target '), @('enemyAttacks', ' event=action .*side=enemy type=Skill '),
            @('damagingHitsOnEnemies', ' event=hit .*side=enemy .* damage=Damage '), @('damagingHitsOnPlayers', ' event=hit .*side=player .* damage=Damage '), @('reactions', ' event=reaction .*state=start'),
            @('naturalDeaths', ' event=death .*origin=natural'), @('removed', ' event=removed '), @('drops', ' event=drop '), @('goldChanges', ' event=gold '), @('clear', ' event=clear '), @('exit', ' event=exit '))) {
        $hit = @(Pick $row[1])
        $s[$row[0]] = [ordered]@{ n = $hit.Count; seq = @($hit | Select-Object -First 4 | ForEach-Object { [regex]::Match($_, ' seq=(\S+)').Groups[1].Value }) -join ',' }
    }
    $states = @(Pick ' event=sample ' | ForEach-Object { ($_ -replace '^.* enemies=', '') -split ';' } | Where-Object { $_ -match ':' } | ForEach-Object { $p = $_ -split ':'; "$($p[3])/$($p[4])" })
    $s.enemyAiStates = @($states | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', '
    return $s
}

function Compare-Combat([Parameter(Mandatory)][string]$Sandbox, [string]$Baseline) {
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $requested = $PSBoundParameters.ContainsKey('Baseline')
    if ($requested) {
        if (!$Baseline -or !(Test-Path -LiteralPath (Join-Path $Baseline 'combat.log'))) { throw "The requested solo baseline '$Baseline' is empty or holds no combat.log" }
        $Baseline = (Resolve-Path -LiteralPath $Baseline).Path
    } else { $Baseline = Find-Baseline $root }
    function Side([string[]]$lines, [string]$room, $build, [string]$entry) {
        $first = @($lines | Where-Object { $_.Contains(" at=$room ") })
        $seed = @($lines | ForEach-Object { if ($_ -match " event=(header|room) .* seed=(\S+) .* room=$([regex]::Escape($room))( |$)") { $Matches[2] } })[-1]
        [ordered]@{ room = $room; seed = $seed; builds = $build; entry = $entry; counts = Get-FightStats $lines $room }
    }
    function FightRoom([string[]]$lines) { @($lines | Where-Object { $_ -match ' event=spawn .*side=enemy ' } | ForEach-Object { [regex]::Match($_, ' at=(\S+)').Groups[1].Value })[0] }
    $soloLines = @(Get-Content -LiteralPath (Join-Path $Baseline 'combat.log'))
    $soloRun = Get-Content -LiteralPath (Join-Path $Baseline 'evidence.json') -Raw | ConvertFrom-Json
    $coopRun = if (Test-Path (Join-Path $Sandbox 'evidence.json')) { Get-Content -LiteralPath (Join-Path $Sandbox 'evidence.json') -Raw | ConvertFrom-Json }
    $soloBuild = [ordered]@{ noahCoop = $soloRun.build.noahCoopShort; driver = $soloRun.build.testDriverShort }
    $run = Join-Path $Sandbox 'fight.json'
    $fight = Get-Content -LiteralPath $run -Raw | ConvertFrom-Json
    $out = [ordered]@{ label = $null; baselineRun = Split-Path $Baseline -Leaf; sandboxRun = Split-Path $Sandbox -Leaf }
    $out.soloVerdict = Get-SoloFightVerdict $Baseline
    $out.solo = Side $soloLines (FightRoom $soloLines) $soloBuild 'one copy alone; tryentry and dev room, both marked forced'
    foreach ($w in 'P1', 'P2', 'server') { $out[$w] = Side @(Get-Content -LiteralPath (Join-Path $Sandbox "combat-fight-$w.log")) $fight.room $fight.builds $fight.entry }
    $differ = @(foreach ($w in 'P1', 'P2') {
        if ($out[$w].seed -ne $out.solo.seed) { "$w seed $($out[$w].seed), solo $($out.solo.seed)" }
        if ($out[$w].room -ne $out.solo.room) { "$w room $($out[$w].room), solo $($out.solo.room)" }
        if ($out[$w].builds.noahCoop -ne $out.solo.builds.noahCoop -or $out[$w].builds.driver -ne $out.solo.builds.driver) { "$w builds differ from solo" } })
    $out.label = if ($differ.Count) { "descriptive only, differences are not to be put down to co-op: $(@($differ | Select-Object -Unique) -join '; ')" } else { 'same seed, room and builds; the way in differs (see entry) and both players are played by the bot' }
    [IO.File]::WriteAllText((Join-Path $Sandbox 'comparison.json'), ($out | ConvertTo-Json -Depth 6))
    return "baseline $($out.baselineRun) ($(if ($requested) { 'requested' } else { 'newest passing, none requested' })): $($out.label)"
}

if ($CompareSandbox) {
    $asked = @{}; if ($PSBoundParameters.ContainsKey('CompareBaseline')) { $asked.Baseline = $CompareBaseline }
    Compare-Combat -Sandbox $CompareSandbox @asked
}
