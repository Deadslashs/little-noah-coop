# S48 checks use exact save/room pairs. Add an expectation only after reviewing that route's native trace.
function Assert-BossTrace {
    param(
        [Parameter(Mandatory)][string[]]$Trace,
        [Parameter(Mandatory)][string]$Room,
        [Parameter(Mandatory)][string]$Save
    )

    $scenario = switch -CaseSensitive ("$Save/$Room") {
        'early/stg_0103_nb_01/ma_01_bos_m_01' {
            @{ Boss='Pfb_ChrKng0_E(Clone)'; Counter='Clear_Kng0'; Before=10050; After=10060; Scene='sev0060' }
        }
        'p1/stg_0203_nb_01/ma_02_bos_m_01' {
            @{ Boss='Pfb_ChrKng0_E(Clone)'; Counter='Clear_Kng0'; Before=10110; After=10120; Scene='sev0130' }
        }
        'p1/stg_0205_nb_01/ma_02_bos_01' {
            @{ Boss='Pfb_ChrBos1(Clone)'; Counter='Clear_Bos2_5'; Before=10110; After=10110; Scene=$null }
        }
        default { throw "Unknown S48 save and room: $Save / $Room" }
    }
    $target = [regex]::Escape($scenario.Boss)
    $counter = [regex]::Escape($scenario.Counter)
    $map = [regex]::Escape(($Room -split '/', 2)[1])
    $hp = '\d+(?:\.\d+)?'
    $positiveHp = '(?:[1-9]\d*(?:\.\d+)?|0\.\d*[1-9]\d*)'
    $living = "^$target`:$positiveHp/$positiveHp`:dead=False:active=True:anim="
    $death = "^$target`:0(?:\.0+)?/$hp`:dead=True:active=True:anim="
    $number = '\d+(?:\.\d+)?(?:[Ee][+-]?\d+)?'
    $bossAudit = '^AUDIT boss room=(?<room>\S+) state=(?<state>\S+) event=(?<event>\S+) free=(?<free>True|False) phase=(?<phase>\d+)/\d+ clear=(?<clear>True|False) mission=\S* bosses=\[(?<bosses>[^\]]*)\] loot=\[[^\]]*\] clears=\[(?<counters>[^\]]*)\]$'
    $storyAudit = '^AUDIT room=(?<room>\S+) phase=(?<phase>\d+)/\d+ row=\S+:(?<row>\d+) flag=(?<flag>\S+) triggers=\[[^\]]*\] event=(?<event>\S+) dialog=\S+ state=(?<state>\S+) clears=\[(?<counters>[^\]]*)\]$'
    $baseline = $null
    $latestLiving = $false
    $attempts = 0
    $pendingHit = $null
    $previousHitUnchanged = $false
    $previousHitLethal = $false
    $defeated = $false
    $sceneStarted = $false
    $sceneEnded = $false
    $phaseAdvanced = $false
    $cleared = $false
    $clearedCommand = $false

    foreach ($line in $Trace) {
        $entry = $line -creplace '^\d{4}-\d\d-\d\dT\S+\s+', ''
        if ($entry -cmatch '^AUDIT ERROR\b') { throw "S48 audit failed: $entry" }
        if ($entry -cmatch $bossAudit) {
            $sample = $Matches
            if ($sample.room -cne $Room) {
                if ($null -ne $baseline -and !$clearedCommand) { throw "Left $Room before confirmed clearance" }
                if ($clearedCommand) { break }
                continue
            }
            $isLiving = $sample.bosses -cmatch $living -and !$sample.bosses.Contains(',') -and
                $sample.state -ceq 'Main' -and $sample.free -ceq 'True' -and $sample.clear -ceq 'False' -and $sample.event -ceq '-'
            if ($null -eq $baseline -and (!$isLiving -or $sample.phase -cne [string]$scenario.Before)) { continue }
        } elseif ($entry -cmatch $storyAudit) {
            $sample = $Matches
            if ($null -eq $baseline) { continue }
            if ($sample.room -cne $Room) {
                if ($clearedCommand) { break }
                throw "Left $Room before confirmed clearance"
            }
        } else {
            if ($entry -cmatch "^Command bosshit $number(?<fallback> dead)?$") {
                $fallback = [bool]$Matches.fallback
                if (!$latestLiving -or $defeated -or $pendingHit -or
                    (!$fallback -and $attempts -ne 0) -or
                    ($fallback -and ($attempts -ne 1 -or !$previousHitUnchanged))) {
                    throw "Unexpected boss hit command in $Room"
                }
                $pendingHit = @{ Fallback=$fallback; Reported=$false; Unchanged=$false; Lethal=$false }
            } elseif ($entry -cmatch '^bosshit: ') {
                if (!$pendingHit) { throw 'Boss hit report has no command in the expected room' }
                if ($entry -ceq 'bosshit: 1 bosses' -and $pendingHit.Reported) {
                    $attempts++
                    $previousHitUnchanged = $pendingHit.Unchanged
                    $previousHitLethal = $pendingHit.Lethal
                    $pendingHit = $null
                } elseif (!$pendingHit.Reported -and $pendingHit.Fallback -and
                    $entry -cmatch "^bosshit: $target OnDead\(player\) at hp 0 -> dead=(?:True|False) \(was hp $positiveHp ") {
                    $pendingHit.Reported = $true
                    $pendingHit.Lethal = $true
                } elseif (!$pendingHit.Reported -and !$pendingHit.Fallback -and
                    $entry -cmatch "^bosshit: $target hp (?<before>$positiveHp) -> (?<after>$hp)/$positiveHp dead=(?<dead>True|False) ") {
                    $pendingHit.Reported = $true
                    $pendingHit.Unchanged = [double]$Matches.after -eq [double]$Matches.before -and $Matches.dead -ceq 'False'
                    $pendingHit.Lethal = [double]$Matches.after -eq 0 -or $Matches.dead -ceq 'True'
                } else { throw "Unexpected boss hit report: $entry" }
            } elseif ($null -ne $baseline -and $entry -cmatch '^cleared: ') {
                if (!$cleared -or $entry -cnotmatch "^cleared: map=$map clear=True mission=\S* missionClear=\S+ exited=False$") {
                    throw "Missing free-clear evidence before the room check: $entry"
                }
                $clearedCommand = $true
            } elseif ($null -ne $baseline -and $entry -cmatch '^(?:Command nextstage\b|nextstage: )') {
                if (!$clearedCommand) { throw 'Stage transition preceded the cleared command result' }
                break
            }
            continue
        }

        if ($sample.ContainsKey('bosses')) {
            if ($sample.counters -cnotmatch "(?:^|,)$counter`:(?<count>\d+)(?:,|$)") { throw "Missing $($scenario.Counter) in $Room" }
            $count = [int]$Matches.count
            if ($null -eq $baseline) { $baseline = $count }
            $latestLiving = $isLiving
            $isDefeat = ($sample.bosses -cmatch $death -and !$sample.bosses.Contains(',')) -or
                ($scenario.Scene -and $sample.bosses -ceq '')
            if ($attempts -gt 0 -and $previousHitLethal -and !$pendingHit -and $isDefeat) { $defeated = $true }
            if ($defeated -and $sample.bosses -cne '' -and $sample.bosses -cnotmatch $death) {
                throw "Unexpected boss state after the defeat in $Room"
            }
            if ($sample.clear -ceq 'True') {
                if (!$defeated -or ($scenario.Scene -and !$phaseAdvanced)) {
                    throw "Premature room clear in $Room"
                }
                if ($sample.free -ceq 'True' -and $sample.state -ceq 'Main' -and $sample.event -ceq '-' -and $sample.bosses -ceq '') {
                    $cleared = $true
                }
            }
            $expectedCount = if ($cleared) { $baseline + 1 } else { $baseline }
            if ($count -ne $expectedCount) {
                throw "$($scenario.Counter) in $Room was $count, expected $expectedCount"
            }
        } elseif ($scenario.Scene) {
            if ($sample.phase -ceq [string]$scenario.After -and $sample.row -ceq [string]$scenario.After -and
                $sample.state -ceq 'Main' -and $sample.event -ceq '-') {
                if (!$sceneEnded) { throw "Story phase advanced before the scene completed in $Room" }
                $phaseAdvanced = $true
            }
            if ($sample.event -ceq $scenario.Scene -and $sample.state -ceq 'Event' -and
                $sample.phase -ceq [string]$scenario.Before -and $sample.row -ceq [string]$scenario.Before -and
                $sample.flag -ceq "$($scenario.Scene):False") {
                if (!$defeated -or $sceneEnded) { throw "Unexpected story scene order in $Room" }
                $sceneStarted = $true
            }
            if ($sample.flag -ceq "$($scenario.Scene):True" -and $sample.event -ceq '-' -and
                $sample.state -ceq 'Main' -and $sample.phase -ceq [string]$scenario.Before -and
                $sample.row -ceq [string]$scenario.Before) {
                if (!$sceneStarted) { throw "Story scene completed before it started in $Room" }
                $sceneEnded = $true
            }
        }
        $expectedPhase = if ($phaseAdvanced) { $scenario.After } else { $scenario.Before }
        if ($sample.phase -cne [string]$expectedPhase -or
            ($defeated -and $sample.event -cne '-' -and $sample.event -cne $scenario.Scene)) {
            throw "Unexpected story phase or event in ${Room}: $entry"
        }
    }
    if ($pendingHit -or !$clearedCommand) { throw "Incomplete S48 evidence in $Room through the cleared command" }
}
