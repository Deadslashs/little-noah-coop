# Offline checker for v0.5.2-b step 10 (S07, S17, S38, S39): safety pauses, personal menus, shared pause, solo pause,
# failed saves (with load and retries), unknown windows that leave time running, departure, and empty-session handoff
# under timed combat attacks. No game is needed; dot-sourced by PauseSandbox.ps1 and runnable offline on saved evidence.

function Get-PauseVal([string]$line, [string]$name) {
    $m = [regex]::Match(" $line ", " $([regex]::Escape($name))=(\S+)")
    if ($m.Success) { $m.Groups[1].Value } else { '' }
}

function Get-PauseWindow([string[]]$Lines, [long]$StartUtc, [long]$EndUtc) {
    @($Lines | Where-Object {
        $u = Get-PauseVal $_ 'utc'
        if ($u -eq '') { return $false }
        $t = [long]$u
        ($StartUtc -le 0 -or $t -ge $StartUtc) -and ($EndUtc -le 0 -or $t -le $EndUtc)
    })
}

# Check that no named impact (player, attack, hit, gen) was ever accepted twice in the server's verdict log.
function Find-DuplicateHits([string[]]$ServerLines) {
    $seen = @{}
    $dups = [Collections.Generic.List[string]]::new()
    foreach ($l in $ServerLines) {
        if (" $l " -notmatch ' event=verdict ' -or " $l " -notmatch ' type=hit ' -or " $l " -notmatch ' refused=- ') { continue }
        $hit = Get-PauseVal $l 'hit'
        if (!$hit -or $hit -eq '0.0' -or $hit -eq '-') { continue }
        $k = "$(Get-PauseVal $l 'player')|$(Get-PauseVal $l 'visit')|$(Get-PauseVal $l 'attack')|$hit|$(Get-PauseVal $l 'gen')"
        if ($seen.ContainsKey($k)) { $dups.Add($k) } else { $seen[$k] = $true }
    }
    @($dups)
}

function Test-Pause {
    param(
        [ValidateSet('personal', 'shared', 'unknown', 'failsave', 'solo-depart')][string]$Mode,
        [string[]]$ServerLines = @(),
        [string[]]$P1Lines = @(),
        [string[]]$P2Lines = @(),
        [hashtable]$Snap = @{}
    )
    $failed = [Collections.Generic.List[object]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    function Fail([string]$kind, [string]$what) { $failed.Add([pscustomobject]@{ Kind = $kind; What = $what }) }

    $stillClock = 'dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))\S*'
    $runClock = 'state=Main dt=(?!0\.0000)\S+'

    # Duplicate hit check applies to every mode.
    $dups = Find-DuplicateHits $ServerLines
    if ($dups.Count) { Fail 'no-dup-hits' "$($dups.Count) duplicate accepted hit(s) on server (first: $($dups[0]))" }

    if ($Mode -eq 'personal') {
        $openUtc = [long]$Snap.OpenUtc; $closeUtc = [long]$Snap.CloseUtc
        if ($openUtc -le 0 -or $closeUtc -le $openUtc) { Fail 'data' "invalid personal menu window ($openUtc..$closeUtc)"; return [pscustomobject]@{ Passed = $false; Failed = @($failed); Counts = @{}; Notes = @() } }
        $srvDuring = Get-PauseWindow $ServerLines $openUtc $closeUtc
        $p1During = Get-PauseWindow $P1Lines $openUtc $closeUtc
        $srvAfter = Get-PauseWindow $ServerLines $closeUtc 0

        # 1. P1 frozen locally in personal menu, while server and P2 keep running.
        $p1Open = " $($Snap.P1During) "; $p2Open = " $($Snap.P2During) "; $srvOpen = " $($Snap.ServerDuring) "
        $p1Held = ($p1Open -match ' state=Menu ') -and ($p1Open -match ' dt=0\.0000 ')
        $worldRuns = ($srvOpen -match $runClock) -and ($srvOpen -match ' shared=Play ') -and ($p2Open -match ' state=Main ') -and ($p2Open -match ' dt=(?!0\.0000)\S+ ')
        if (!$p1Held -or !$worldRuns) { Fail 'personal-isolation' "personal menu did not isolate P1 (p1Held=$p1Held worldRuns=$worldRuns; p1='$p1Open'; p2='$p2Open'; srv='$srvOpen')" }

        # 2. P1 took zero damage while its personal menu was open.
        $p1DmgDuring = @($p1During | Where-Object { " $_ " -match ' event=nhit ' -and " $_ " -match ' who=own ' -and " $_ " -match ' calls=.*damage:' })
        if ($p1DmgDuring.Count) { Fail 'no-dmg-while-menu' "$($p1DmgDuring.Count) damage event(s) on P1 while personal menu was open" }

        # 3. World really kept running: server AI ran and P2 landed real accepted damaging hits during P1's personal menu.
        $aimDuring = @($srvDuring | Where-Object { " $_ " -match ' event=ai-aim ' })
        $p2HitsDuring = @($srvDuring | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' player=2 ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and [int](Get-PauseVal $_ 'before') -gt [int](Get-PauseVal $_ 'after') })
        if (!$aimDuring.Count -or !$p2HitsDuring.Count) { Fail 'world-kept-running' "world did not run during personal menu (aim=$($aimDuring.Count), p2Hits=$($p2HitsDuring.Count))" }

        # 4. After menu closes: P1 is free (not stranded), no refused skills, P1 lands an accepted hit.
        $p1After = " $($Snap.P1After) "
        $p1Free = ($p1After -match ' state=Main ') -and ($p1After -match ' free=True ') -and ($p1After -match ' dt=(?!0\.0000)\S+ ')
        $p1HitsAfter = @($srvAfter | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' player=1 ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and [int](Get-PauseVal $_ 'before') -gt [int](Get-PauseVal $_ 'after') })
        $refusedSkills = @($P1Lines | Where-Object { " $_ " -match ' event=ai-say ' -and " $_ " -match ' part=refused ' })
        if (!$p1Free -or !$p1HitsAfter.Count -or $refusedSkills.Count) { Fail 'resume-clean' "clean resume failed after personal menu (free=$p1Free p1HitsAfter=$($p1HitsAfter.Count) refusedSkills=$($refusedSkills.Count))" }

        # Build server enemy attack windows (start..end per gen) across the entire recording.
        $srvWindows = [Collections.Generic.List[object]]::new()
        $openAtk = @{}
        foreach ($l in $ServerLines) {
            if (" $l " -notmatch ' event=ai-action ') { continue }
            $u = Get-PauseVal $l 'utc'; $g = Get-PauseVal $l 'gen'; $sk = Get-PauseVal $l 'skill'; $ws = Get-PauseVal $l 'wasskill'
            if (!$u -or !$g) { continue }
            $t = [long]$u
            if ($ws -and $ws -ne '-' -and $openAtk.ContainsKey($g)) {
                $openAtk[$g].EndUtc = $t
                $openAtk.Remove($g)
            }
            if ($sk -and $sk -ne '-') {
                $w = [pscustomobject]@{ Gen = $g; Skill = $sk; StartUtc = $t; EndUtc = [long]::MaxValue }
                $srvWindows.Add($w)
                $openAtk[$g] = $w
            }
        }

        # 5. No stale pre-menu attack lingering past menu closure on P1, and every post-menu P1 attack matches a server attack.
        $p1AfterLines = Get-PauseWindow $P1Lines $closeUtc 0
        $p1PostStarted = @{}
        $staleEnds = 0; $unmatchedStarts = 0
        foreach ($l in $p1AfterLines) {
            if (" $l " -notmatch ' event=ai-action ') { continue }
            $u = Get-PauseVal $l 'utc'; $g = Get-PauseVal $l 'gen'; $sk = Get-PauseVal $l 'skill'; $ws = Get-PauseVal $l 'wasskill'
            if (!$u -or !$g) { continue }
            $t = [long]$u
            if ($ws -and $ws -ne '-' -and !$p1PostStarted.ContainsKey($g)) {
                $staleEnds++
            }
            if ($sk -and $sk -ne '-') {
                $p1PostStarted[$g] = $true
                $matchSrv = @($srvWindows | Where-Object { $_.Gen -eq $g -and $_.Skill -eq $sk -and [Math]::Abs($t - $_.StartUtc) -le 600 })
                if (!$matchSrv.Count) { $unmatchedStarts++ }
            }
        }
        if ($staleEnds -or $unmatchedStarts) { Fail 'stale-attack-cleared' "stale or unmatched enemy attack on P1 after personal menu closed (staleEnds=$staleEnds unmatchedStarts=$unmatchedStarts)" }

        # 6. Zero phantom enemy damage on P1 after menu closure: any post-menu enemy damage must fall inside a current server attack that had NOT already ended before menu close.
        $p1DmgAfter = @($p1AfterLines | Where-Object { " $_ " -match ' event=nhit ' -and " $_ " -match ' who=own ' -and " $_ " -match ' attackerType=Enemy ' -and " $_ " -match ' calls=.*damage:' })
        $phantomDmg = 0
        foreach ($l in $p1DmgAfter) {
            $t = [long](Get-PauseVal $l 'utc'); $g = Get-PauseVal $l 'attacker'
            $liveSrv = @($srvWindows | Where-Object { $_.Gen -eq $g -and $_.EndUtc -gt $closeUtc -and $t -ge ($_.StartUtc - 150) -and $t -le ($_.EndUtc + 500) })
            if (!$liveSrv.Count) { $phantomDmg++ }
        }
        if ($phantomDmg) { Fail 'no-phantom-dmg' "$phantomDmg post-menu enemy damage event(s) on P1 occurred without a current server attack" }

        # 7. Post-menu attack sync: at least one fresh server attack started after menu closure (+500 ms settle), and P1 reproduced every such attack within 600 ms.
        $srvPostStarts = @($srvWindows | Where-Object { $_.StartUtc -ge ($closeUtc + 500) })
        $p1PostActionLines = @($p1AfterLines | Where-Object { " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]' })
        $missedPost = 0
        foreach ($sw in $srvPostStarts) {
            $hitP1 = @($p1PostActionLines | Where-Object { (Get-PauseVal $_ 'gen') -eq $sw.Gen -and (Get-PauseVal $_ 'skill') -eq $sw.Skill -and [Math]::Abs([long](Get-PauseVal $_ 'utc') - $sw.StartUtc) -le 600 })
            if (!$hitP1.Count) { $missedPost++ }
        }
        if (!$srvPostStarts.Count -or $missedPost) { Fail 'post-menu-sync' "post-menu server attacks did not stay in sync on P1 (srvPost=$($srvPostStarts.Count) missedOnP1=$missedPost)" }

        $counts = [ordered]@{ aimDuring = $aimDuring.Count; p2HitsDuring = $p2HitsDuring.Count; p1DmgDuring = $p1DmgDuring.Count; p1HitsAfter = $p1HitsAfter.Count; staleEnds = $staleEnds; phantomDmg = $phantomDmg; srvPostAtk = $srvPostStarts.Count; missedPost = $missedPost; refusedSkills = $refusedSkills.Count; dups = $dups.Count }
        return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
    }

    if ($Mode -eq 'shared') {
        $holdStart = [long]$Snap.HoldStartUtc; $holdEnd = [long]$Snap.HoldEndUtc
        if ($holdStart -le 0 -or $holdEnd -le $holdStart) { Fail 'data' "invalid shared hold window ($holdStart..$holdEnd)"; return [pscustomobject]@{ Passed = $false; Failed = @($failed); Counts = @{}; Notes = @() } }
        $srvHold = Get-PauseWindow $ServerLines $holdStart $holdEnd
        $p1Hold = Get-PauseWindow $P1Lines $holdStart $holdEnd
        $p2Hold = Get-PauseWindow $P2Lines $holdStart $holdEnd
        $srvAfter = Get-PauseWindow $ServerLines $holdEnd 0

        # 1. Single-player ask left world running.
        $askS = " $($Snap.AskedServer) "
        if ($askS -notmatch $runClock -or $askS -notmatch ' shared=Asked ' -or $askS -notmatch ' yes=1 ') { Fail 'single-ask-runs' "single-player pause ask did not leave world running ('$($Snap.AskedServer)')" }

        # 2. Once both agreed, server and both clients froze (dt=0.0000) and stayed frozen through countdown/cancel.
        $psS = " $($Snap.PausedServer) "; $gsS = " $($Snap.GoingServer) "; $pp1 = " $($Snap.PausedP1) "; $pp2 = " $($Snap.PausedP2) "
        $srvStill = ($psS -match ' state=Menu ' -and $psS -match $stillClock -and $psS -match ' shared=Paused ') -and ($gsS -match ' state=Menu ' -and $gsS -match $stillClock -and $gsS -match ' shared=Going ')
        $cliStill = ($pp1 -match ' state=Menu ' -and $pp1 -match ' dt=0\.0000 ') -and ($pp2 -match ' state=Menu ' -and $pp2 -match ' dt=0\.0000 ')
        if (!$srvStill -or !$cliStill) { Fail 'hold-frozen' "shared pause did not freeze all three (srvStill=$srvStill cliStill=$cliStill)" }

        # 3. Zero unintended combat progress during hold: 0 enemy skill starts, 0 accepted hits, 0 enemy HP drops, 0 player damage.
        $actHold = @($srvHold | Where-Object { " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]' })
        $accHold = @($srvHold | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' })
        $hpHold = @($srvHold | Where-Object { " $_ " -match ' event=hp ' -and " $_ " -notmatch ' why=first ' })
        $dmgHold = @(@($p1Hold + $p2Hold) | Where-Object { " $_ " -match ' event=nhit ' -and " $_ " -match ' who=own ' -and " $_ " -match ' calls=.*damage:' })
        if ($actHold.Count -or $accHold.Count -or $hpHold.Count -or $dmgHold.Count) {
            Fail 'no-combat-during-hold' "combat progressed during shared pause (acts=$($actHold.Count) accHits=$($accHold.Count) hpChanges=$($hpHold.Count) playerDmg=$($dmgHold.Count))"
        }

        # 4. Positive control: forged hit during pause explicitly refused with world_is_paused.
        $rejPaused = @($srvHold | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=world_is_paused ' })
        if (!$rejPaused.Count) { Fail 'forged-refused' 'no forged hit refused with world_is_paused during shared pause' }

        # 5. Damage pull survived the >= 4.5 s pause (puller=P2 still targeted immediately after resume despite P1 being >0.5 units nearer, then returns to nearest P1).
        $pullTarget = [int]$Snap.PullPlayer
        $nearTarget = 3 - $pullTarget
        $aimAfter = @($srvAfter | Where-Object { " $_ " -match ' event=ai-aim ' })
        $firstAfter = @($aimAfter | Select-Object -First 3)
        $pullKey = "d$pullTarget"; $nearKey = "d$nearTarget"
        $invC = [Globalization.CultureInfo]::InvariantCulture
        $pullAgainstNearer = @($firstAfter | Where-Object {
            if (" $_ " -notmatch " to=P$pullTarget ") { return $false }
            $dp = Get-PauseVal $_ $pullKey; $dn = Get-PauseVal $_ $nearKey
            if ($dp -eq '' -or $dn -eq '') { return $false }
            ([double]::Parse($dn, $invC) + 0.5) -lt [double]::Parse($dp, $invC)
        })
        $pullKept = ($pullTarget -in 1, 2) -and $pullAgainstNearer.Count -gt 0
        $returnedToNearest = @($aimAfter | Where-Object { " $_ " -match " to=P$nearTarget " }).Count -gt 0
        if (!$pullKept -or !$returnedToNearest) { Fail 'pull-preserved' "damage pull did not survive shared pause against a >0.5 closer partner and return to nearest (pullKept=$pullKept returned=$returnedToNearest first='$($firstAfter[0])')" }

        # 6. Resume clean: all three running, both landed accepted hits after resume.
        $rsS = " $($Snap.ResumedServer) "; $rp1 = " $($Snap.ResumedP1) "; $rp2 = " $($Snap.ResumedP2) "
        $resumed = ($rsS -match $runClock -and $rsS -match ' shared=Play ') -and ($rp1 -match ' state=Main ' -and $rp1 -match ' free=True ' -and $rp1 -match ' dt=(?!0\.0000)\S+ ') -and ($rp2 -match ' state=Main ' -and $rp2 -match ' free=True ' -and $rp2 -match ' dt=(?!0\.0000)\S+ ')
        $hitsAfter = @($srvAfter | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and [int](Get-PauseVal $_ 'before') -gt [int](Get-PauseVal $_ 'after') })
        if (!$resumed -or !$hitsAfter.Count) { Fail 'resume-clean' "shared pause did not resume cleanly (resumed=$resumed hitsAfter=$($hitsAfter.Count))" }

        $counts = [ordered]@{ holdMs = ($holdEnd - $holdStart); actsHold = $actHold.Count; accHold = $accHold.Count; hpHold = $hpHold.Count; dmgHold = $dmgHold.Count; rejPaused = $rejPaused.Count; hitsAfter = $hitsAfter.Count; dups = $dups.Count }
        return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
    }

    if ($Mode -eq 'unknown') {
        $trigUtc = [long]$Snap.TriggerUtc; $holdStart = [long]$Snap.HoldStartUtc; $holdEnd = [long]$Snap.HoldEndUtc
        if ($trigUtc -le 0 -or $holdStart -lt $trigUtc -or $holdEnd -le $holdStart) { Fail 'data' "invalid unknown window ($trigUtc..$holdStart..$holdEnd)"; return [pscustomobject]@{ Passed = $false; Failed = @($failed); Counts = @{}; Notes = @() } }
        $srvHold = Get-PauseWindow $ServerLines $holdStart $holdEnd
        $p1Hold = Get-PauseWindow $P1Lines $holdStart $holdEnd
        $p2Hold = Get-PauseWindow $P2Lines $holdStart $holdEnd
        $srvAfter = Get-PauseWindow $ServerLines $holdEnd 0

        # 1. Fast detection of window that leaves time running (<= 1000 ms to clock stop).
        $detectMs = $holdStart - $trigUtc
        if ($detectMs -gt 1000) { Fail 'fast-detection' "unknown window detection took $detectMs ms (> 1000 ms)" }

        # 2. Server clocks stopped (dt=0.0000) despite native TutorialMenu leaving time running, and both clients held with waits=menu.
        $hsS = " $($Snap.HeldServer) "; $hp1 = " $($Snap.HeldP1) "; $hp2 = " $($Snap.HeldP2) "
        $srvStill = ($hsS -match ' state=Menu ' -and $hsS -match $stillClock)
        $cliStill = ($hp1 -match ' waits=menu ' -and $hp1 -match ' state=Menu ' -and $hp1 -match ' dt=0\.0000 ') -and ($hp2 -match ' waits=menu ' -and $hp2 -match ' state=Menu ' -and $hp2 -match ' dt=0\.0000 ')
        $nothingPressed = [int]$Snap.AutoPressed -eq 0
        if (!$srvStill -or !$cliStill -or !$nothingPressed) { Fail 'hold-frozen' "unknown window safety hold incomplete (srvStill=$srvStill cliStill=$cliStill nothingPressed=$nothingPressed)" }

        # 3. Zero unintended combat progress during hold.
        $actHold = @($srvHold | Where-Object { " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]' })
        $accHold = @($srvHold | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' })
        $hpHold = @($srvHold | Where-Object { " $_ " -match ' event=hp ' -and " $_ " -notmatch ' why=first ' })
        $dmgHold = @(@($p1Hold + $p2Hold) | Where-Object { " $_ " -match ' event=nhit ' -and " $_ " -match ' who=own ' -and " $_ " -match ' calls=.*damage:' })
        if ($actHold.Count -or $accHold.Count -or $hpHold.Count -or $dmgHold.Count) {
            Fail 'no-combat-during-hold' "combat progressed during unknown window hold (acts=$($actHold.Count) accHits=$($accHold.Count) hpChanges=$($hpHold.Count) playerDmg=$($dmgHold.Count))"
        }

        # 4. Positive control: forged hit during unknown menu refused with world_is_paused.
        $rejPaused = @($srvHold | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=world_is_paused ' })
        if (!$rejPaused.Count) { Fail 'forged-refused' 'no forged hit refused with world_is_paused during unknown menu hold' }

        # 5. Clean resume after menu closes.
        $rsS = " $($Snap.ResumedServer) "; $rp1 = " $($Snap.ResumedP1) "; $rp2 = " $($Snap.ResumedP2) "
        $resumed = ($rsS -match $runClock) -and ($rp1 -match ' waits=nothing ' -and $rp1 -match ' state=Main ' -and $rp1 -match ' free=True ' -and $rp1 -match ' dt=(?!0\.0000)\S+ ') -and ($rp2 -match ' waits=nothing ' -and $rp2 -match ' state=Main ' -and $rp2 -match ' free=True ' -and $rp2 -match ' dt=(?!0\.0000)\S+ ')
        $hitsAfter = @($srvAfter | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and [int](Get-PauseVal $_ 'before') -gt [int](Get-PauseVal $_ 'after') })
        if (!$resumed -or !$hitsAfter.Count) { Fail 'resume-clean' "unknown window did not resume cleanly (resumed=$resumed hitsAfter=$($hitsAfter.Count))" }

        $counts = [ordered]@{ detectMs = $detectMs; actsHold = $actHold.Count; accHold = $accHold.Count; hpHold = $hpHold.Count; dmgHold = $dmgHold.Count; rejPaused = $rejPaused.Count; hitsAfter = $hitsAfter.Count; dups = $dups.Count }
        return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
    }

    if ($Mode -eq 'failsave') {
        $holdStart = [long]$Snap.HoldStartUtc; $holdEnd = [long]$Snap.HoldEndUtc
        if ($holdStart -le 0 -or $holdEnd -le $holdStart) { Fail 'data' "invalid failsave hold window ($holdStart..$holdEnd)"; return [pscustomobject]@{ Passed = $false; Failed = @($failed); Counts = @{}; Notes = @() } }
        $srvHold = Get-PauseWindow $ServerLines $holdStart $holdEnd
        $p1Hold = Get-PauseWindow $P1Lines $holdStart $holdEnd
        $p2Hold = Get-PauseWindow $P2Lines $holdStart $holdEnd
        $srvAfter = Get-PauseWindow $ServerLines $holdEnd 0

        # 1. Server and both clients frozen during save hold AND throughout manual retry (waits=saving).
        $hsS = " $($Snap.HeldServer) "; $hp1 = " $($Snap.HeldP1) "; $lp2 = " $($Snap.LoadedP2) "
        $srvHeld = ($hsS -match ' state=Menu ' -and $hsS -match $stillClock)
        $srvRetryStill = @($Snap.RetryServerSamples).Count -gt 0 -and !@($Snap.RetryServerSamples | Where-Object { " $_ " -notmatch $stillClock }).Count
        $p1Held = ($hp1 -match ' waits=save ' -and $hp1 -match ' state=Menu ' -and $hp1 -match ' dt=0\.0000 ')
        $p2LoadedHeld = ($lp2 -match ' waits=save ' -and $lp2 -match ' state=Menu ' -and $lp2 -match ' dt=0\.0000 ')
        $cliRetryStill = @($Snap.RetryClientSamples).Count -gt 0 -and !@($Snap.RetryClientSamples | Where-Object { $x = " $_ "; !($x -match ' waits=(save|saving) ' -and $x -match ' state=Menu ' -and $x -match ' dt=0\.0000 ') }).Count
        if (!$srvHeld -or !$srvRetryStill -or !$p1Held -or !$p2LoadedHeld -or !$cliRetryStill) {
            Fail 'hold-and-retry-frozen' "failed save hold or retry not frozen (srvHeld=$srvHeld srvRetryStill=$srvRetryStill p1Held=$p1Held p2LoadedHeld=$p2LoadedHeld cliRetryStill=$cliRetryStill)"
        }

        # 2. Zero unintended combat progress across the entire hold + P2 load + failing retry + succeeding retry.
        $actHold = @($srvHold | Where-Object { " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]' })
        $accHold = @($srvHold | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' })
        $hpHold = @($srvHold | Where-Object { " $_ " -match ' event=hp ' -and " $_ " -notmatch ' why=first ' })
        $dmgHold = @(@($p1Hold + $p2Hold) | Where-Object { " $_ " -match ' event=nhit ' -and " $_ " -match ' who=own ' -and " $_ " -match ' calls=.*damage:' })
        if ($actHold.Count -or $accHold.Count -or $hpHold.Count -or $dmgHold.Count) {
            Fail 'no-combat-during-hold' "combat progressed during failed-save hold/load/retry (acts=$($actHold.Count) accHits=$($accHold.Count) hpChanges=$($hpHold.Count) playerDmg=$($dmgHold.Count))"
        }

        # 3. Positive control: forged hit refused with world_is_paused during failed-save hold.
        $rejPaused = @($srvHold | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=world_is_paused ' })
        if (!$rejPaused.Count) { Fail 'forged-refused' 'no forged hit refused with world_is_paused during failed-save hold' }

        # 4. Clean resume after retry succeeds: checkpoint verified, clocks on, both players free and land accepted hits.
        $saved = [bool]$Snap.CheckpointSaved
        $rsS = " $($Snap.ResumedServer) "; $rp1 = " $($Snap.ResumedP1) "; $rp2 = " $($Snap.ResumedP2) "
        $resumed = ($rsS -match $runClock) -and ($rp1 -match ' waits=nothing ' -and $rp1 -match ' state=Main ' -and $rp1 -match ' free=True ' -and $rp1 -match ' dt=(?!0\.0000)\S+ ') -and ($rp2 -match ' waits=nothing ' -and $rp2 -match ' state=Main ' -and $rp2 -match ' free=True ' -and $rp2 -match ' dt=(?!0\.0000)\S+ ')
        $hitsAfter = @($srvAfter | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and [int](Get-PauseVal $_ 'before') -gt [int](Get-PauseVal $_ 'after') })
        if (!$saved -or !$resumed -or !$hitsAfter.Count) { Fail 'resume-clean' "failed save did not resume cleanly (saved=$saved resumed=$resumed hitsAfter=$($hitsAfter.Count))" }

        $counts = [ordered]@{ retrySrv = @($Snap.RetryServerSamples).Count; retryCli = @($Snap.RetryClientSamples).Count; actsHold = $actHold.Count; accHold = $accHold.Count; hpHold = $hpHold.Count; dmgHold = $dmgHold.Count; rejPaused = $rejPaused.Count; hitsAfter = $hitsAfter.Count; dups = $dups.Count }
        return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
    }

    # Mode = 'solo-depart'
    $soloStart = [long]$Snap.SoloStartUtc; $soloEnd = [long]$Snap.SoloEndUtc
    $handoffStart = [long]$Snap.HandoffStartUtc; $handoffEnd = [long]$Snap.HandoffEndUtc
    if ($soloStart -le 0 -or $soloEnd -le $soloStart -or $handoffStart -le 0 -or $handoffEnd -le $handoffStart) {
        Fail 'data' "invalid solo-depart windows ($soloStart..$soloEnd / $handoffStart..$handoffEnd)"
        return [pscustomobject]@{ Passed = $false; Failed = @($failed); Counts = @{}; Notes = @() }
    }
    $srvSolo = Get-PauseWindow $ServerLines $soloStart $soloEnd
    $p1Solo = Get-PauseWindow $P1Lines $soloStart $soloEnd
    $srvAfterSolo = Get-PauseWindow $ServerLines $soloEnd $handoffStart
    $srvHandoff = Get-PauseWindow $ServerLines $handoffStart $handoffEnd

    # 1. Departure during shared pause: departing P2 is unstranded (not stuck in SystemMenu) and ready P1 resumes automatically.
    $dp2 = " $($Snap.DepartedP2) "; $ads = " $($Snap.AfterDepartServer) "; $adp1 = " $($Snap.AfterDepartP1) "
    $p2Free = ($dp2 -match ' state=Main ' -and $dp2 -match ' holding=False ' -and $dp2 -match ' paused=False ')
    $p1ResumedAfterDepart = ($ads -match $runClock -and $ads -match ' part1=True ' -and $ads -match ' part2=False ' -and $ads -match ' shared=Play ') -and ($adp1 -match ' state=Main ' -and $adp1 -match ' free=True ' -and $adp1 -match ' dt=(?!0\.0000)\S+ ')
    if (!$p2Free -or !$p1ResumedAfterDepart) { Fail 'departure-unstranded' "departure during pause stranded a player (p2Free=$p2Free p1Resumed=$p1ResumedAfterDepart)" }

    # 2. Solo pause under attack: pauses directly without Asked, holds at dt=0.0000, 0 combat during hold, forged hit refused, resumes cleanly.
    $sps = " $($Snap.SoloPausedServer) "; $spp1 = " $($Snap.SoloPausedP1) "; $srs = " $($Snap.SoloResumedServer) "; $srp1 = " $($Snap.SoloResumedP1) "
    $soloFrozen = ($sps -match ' state=Menu ' -and $sps -match $stillClock -and $sps -match ' shared=Paused ') -and ($spp1 -match ' state=Menu ' -and $spp1 -match ' dt=0\.0000 ') -and ([int]$Snap.SoloAskedLines -eq 0)
    $actSolo = @($srvSolo | Where-Object { " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]' })
    $accSolo = @($srvSolo | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' })
    $dmgSolo = @($p1Solo | Where-Object { " $_ " -match ' event=nhit ' -and " $_ " -match ' who=own ' -and " $_ " -match ' calls=.*damage:' })
    $rejSolo = @($srvSolo | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=world_is_paused ' })
    $soloResumed = ($srs -match $runClock -and $srs -match ' shared=Play ') -and ($srp1 -match ' state=Main ' -and $srp1 -match ' free=True ' -and $srp1 -match ' dt=(?!0\.0000)\S+ ')
    $soloHitsAfter = @($srvAfterSolo | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and [int](Get-PauseVal $_ 'before') -gt [int](Get-PauseVal $_ 'after') })
    if (!$soloFrozen -or $actSolo.Count -or $accSolo.Count -or $dmgSolo.Count -or !$rejSolo.Count -or !$soloResumed -or !$soloHitsAfter.Count) {
        Fail 'solo-pause' "solo pause check failed (frozen=$soloFrozen acts=$($actSolo.Count) acc=$($accSolo.Count) dmg=$($dmgSolo.Count) rej=$($rejSolo.Count) resumed=$soloResumed hitsAfter=$($soloHitsAfter.Count))"
    }

    # 3. Empty-session handoff from safety hold (unknown window -> P1 departs -> window closes -> empty frozen ready): 0 combat across handoff.
    $efs = " $($Snap.EmptyFrozenServer) "
    $emptyFrozen = ($efs -match ' connected=0 ' -and $efs -match ' empty=True ' -and $efs -match ' frozen=True ' -and $efs -match ' state=Menu ' -and $efs -match $stillClock -and $efs -match ' ready=True ')
    $actHandoff = @($srvHandoff | Where-Object { " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]' })
    $accHandoff = @($srvHandoff | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' })
    $hpHandoff = @($srvHandoff | Where-Object { " $_ " -match ' event=hp ' -and " $_ " -notmatch ' why=first ' })
    if (!$emptyFrozen -or $actHandoff.Count -or $accHandoff.Count -or $hpHandoff.Count) {
        Fail 'empty-handoff' "empty-session handoff failed (emptyFrozen=$emptyFrozen acts=$($actHandoff.Count) acc=$($accHandoff.Count) hp=$($hpHandoff.Count))"
    }

    $counts = [ordered]@{ actsSolo = $actSolo.Count; rejSolo = $rejSolo.Count; soloHitsAfter = $soloHitsAfter.Count; actsHandoff = $actHandoff.Count; hpHandoff = $hpHandoff.Count; dups = $dups.Count }
    return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
}

# Altered-copy negative controls: every rule must catch a single injected violation for its exact own rule kind.
function Test-PauseControls {
    param(
        [ValidateSet('personal', 'shared', 'unknown', 'failsave', 'solo-depart')][string]$Mode,
        [string[]]$ServerLines = @(),
        [string[]]$P1Lines = @(),
        [string[]]$P2Lines = @(),
        [hashtable]$Snap = @{}
    )
    $out = [ordered]@{}
    function Clone([hashtable]$h) { $c = @{}; foreach ($k in $h.Keys) { $c[$k] = $h[$k] }; $c }
    function Alter([string]$label, [string]$wantKind, [scriptblock]$mutate) {
        $s = @($ServerLines); $a = @($P1Lines); $b = @($P2Lines); $sn = Clone $Snap
        & $mutate ([ref]$s) ([ref]$a) ([ref]$b) $sn
        $r = Test-Pause -Mode $Mode -ServerLines $s -P1Lines $a -P2Lines $b -Snap $sn
        $kinds = @($r.Failed | ForEach-Object { $_.Kind })
        $out[$label] = (!$r.Passed -and $kinds -contains $wantKind)
    }

    $firstHit = @($ServerLines | Where-Object { " $_ " -match ' event=verdict ' -and " $_ " -match ' type=hit ' -and " $_ " -match ' refused=- ' -and (Get-PauseVal $_ 'hit') -notin '', '-', '0.0' })[0]
    if ($firstHit) { Alter 'duplicate accepted hit' 'no-dup-hits' { param($s,$a,$b,$sn) $s.Value = @($s.Value) + @($firstHit) } }

    if ($Mode -eq 'personal') {
        $mid = [long](($Snap.OpenUtc + $Snap.CloseUtc) / 2)
        $afterSoon = [long]$Snap.CloseUtc + 50
        $maxUtc = [long]$Snap.CloseUtc + 5000
        foreach ($l in @($ServerLines + $P1Lines)) { $u = Get-PauseVal $l 'utc'; if ($u -ne '' -and [long]$u -gt $maxUtc) { $maxUtc = [long]$u } }
        Alter 'P1 not frozen in personal menu' 'personal-isolation' { param($s,$a,$b,$sn) $sn.P1During = 'state=Main dt=0.0167 free=True' }
        Alter 'P1 damaged while personal menu open' 'no-dmg-while-menu' { param($s,$a,$b,$sn) $a.Value = @($a.Value) + @("utc=$mid role=P1 event=nhit who=own calls=damage:10@70 hpBefore=70 hpAfter=60") }
        Alter 'no P2 hits during personal menu' 'world-kept-running' { param($s,$a,$b,$sn) $s.Value = @($s.Value | Where-Object { !(" $_ " -match ' event=verdict ' -and " $_ " -match ' player=2 ') }) }
        Alter 'P1 stranded after personal menu' 'resume-clean' { param($s,$a,$b,$sn) $sn.P1After = 'state=Menu free=False dt=0.0000' }
        Alter 'stale pre-menu attack ended late after personal menu' 'stale-attack-cleared' { param($s,$a,$b,$sn) $a.Value = @("utc=$afterSoon role=P1 event=ai-action gen=ge_0101_C_10 skill=- wasskill=en_Rat0_atk01") + @($a.Value) }
        Alter 'phantom enemy damage after personal menu while server idle' 'no-phantom-dmg' { param($s,$a,$b,$sn) $a.Value = @($a.Value) + @("utc=$($maxUtc + 6000) role=P1 event=nhit who=own attackerType=Enemy attacker=ge_0101_C_10 calls=damage:10@100 hpBefore=100 hpAfter=90") }
        Alter 'post-menu server attack missed on P1' 'post-menu-sync' { param($s,$a,$b,$sn) $a.Value = @($a.Value | Where-Object { $u = Get-PauseVal $_ 'utc'; !($u -ne '' -and [long]$u -ge [long]$sn.CloseUtc -and " $_ " -match ' event=ai-action ' -and " $_ " -match ' skill=[^-]') }) }
        return $out
    }
    if ($Mode -eq 'shared') {
        $mid = [long](($Snap.HoldStartUtc + $Snap.HoldEndUtc) / 2)
        Alter 'single ask paused world' 'single-ask-runs' { param($s,$a,$b,$sn) $sn.AskedServer = 'state=Menu dt=0.0000 runs=Window shared=Paused yes=1' }
        Alter 'client stayed running during shared pause' 'hold-frozen' { param($s,$a,$b,$sn) $sn.PausedP1 = 'state=Main dt=0.0167' }
        Alter 'enemy attacked during shared pause' 'no-combat-during-hold' { param($s,$a,$b,$sn) $s.Value = @($s.Value) + @("utc=$mid role=server event=ai-action skill=sk_atk01 at=P1") }
        Alter 'forged hit not refused during shared pause' 'forged-refused' { param($s,$a,$b,$sn) $s.Value = @($s.Value | Where-Object { " $_ " -notmatch ' refused=world_is_paused ' }) }
        Alter 'damage pull expired during shared pause' 'pull-preserved' { param($s,$a,$b,$sn) $near = 3 - [int]$sn.PullPlayer; $s.Value = @($s.Value | ForEach-Object { $u = Get-PauseVal $_ 'utc'; if ($u -ne '' -and [long]$u -ge [long]$sn.HoldEndUtc -and " $_ " -match ' event=ai-aim ') { $_ -replace ' to=P[12]', " to=P$near" } else { $_ } }) }
        Alter 'puller was already closer after resume' 'pull-preserved' { param($s,$a,$b,$sn) $s.Value = @($s.Value | ForEach-Object { $u = Get-PauseVal $_ 'utc'; if ($u -ne '' -and [long]$u -ge [long]$sn.HoldEndUtc -and " $_ " -match ' event=ai-aim ') { ($_ -replace ' d1=[\d.]+', ' d1=2.500') -replace ' d2=[\d.]+', ' d2=0.500' } else { $_ } }) }
        Alter 'no hits after shared pause resume' 'resume-clean' { param($s,$a,$b,$sn) $s.Value = @($s.Value | Where-Object { $u = Get-PauseVal $_ 'utc'; !($u -ne '' -and [long]$u -ge [long]$sn.HoldEndUtc -and " $_ " -match ' event=verdict ') }) }
        return $out
    }
    if ($Mode -eq 'unknown') {
        $mid = [long](($Snap.HoldStartUtc + $Snap.HoldEndUtc) / 2)
        Alter 'unknown detection slower than 1000 ms' 'fast-detection' { param($s,$a,$b,$sn) $sn.HoldStartUtc = [long]$sn.TriggerUtc + 1500 }
        Alter 'server clocks ran under unknown window' 'hold-frozen' { param($s,$a,$b,$sn) $sn.HeldServer = 'state=Menu dt=0.0167 runs=Battle+Window' }
        Alter 'enemy HP changed during unknown window' 'no-combat-during-hold' { param($s,$a,$b,$sn) $s.Value = @($s.Value) + @("utc=$mid role=server event=hp gen=C_01 from=30000 to=29900 why=damage:100") }
        Alter 'forged hit not refused during unknown window' 'forged-refused' { param($s,$a,$b,$sn) $s.Value = @($s.Value | Where-Object { " $_ " -notmatch ' refused=world_is_paused ' }) }
        Alter 'client stayed stuck after unknown window closed' 'resume-clean' { param($s,$a,$b,$sn) $sn.ResumedP2 = 'waits=menu state=Menu free=False dt=0.0000' }
        return $out
    }
    if ($Mode -eq 'failsave') {
        $mid = [long](($Snap.HoldStartUtc + $Snap.HoldEndUtc) / 2)
        Alter 'server unfroze during failed-save retry' 'hold-and-retry-frozen' { param($s,$a,$b,$sn) $sn.RetryServerSamples = @('state=Main dt=0.0167 runs=Battle+Player') }
        Alter 'loaded P2 did not pause in failsave hold' 'hold-and-retry-frozen' { param($s,$a,$b,$sn) $sn.LoadedP2 = 'waits=save state=Main dt=0.0167' }
        Alter 'player damaged during failsave hold or load' 'no-combat-during-hold' { param($s,$a,$b,$sn) $b.Value = @($b.Value) + @("utc=$mid role=P2 event=nhit who=own calls=damage:12@80 hpBefore=80 hpAfter=68") }
        Alter 'forged hit not refused during failsave hold' 'forged-refused' { param($s,$a,$b,$sn) $s.Value = @($s.Value | Where-Object { " $_ " -notmatch ' refused=world_is_paused ' }) }
        Alter 'checkpoint not saved on resume' 'resume-clean' { param($s,$a,$b,$sn) $sn.CheckpointSaved = $false }
        return $out
    }
    # solo-depart
    $midSolo = [long](($Snap.SoloStartUtc + $Snap.SoloEndUtc) / 2)
    $midHand = [long](($Snap.HandoffStartUtc + $Snap.HandoffEndUtc) / 2)
    Alter 'departing P2 stranded in SystemMenu' 'departure-unstranded' { param($s,$a,$b,$sn) $sn.DepartedP2 = 'state=Menu holding=True paused=True' }
    Alter 'solo pause went through Asked' 'solo-pause' { param($s,$a,$b,$sn) $sn.SoloAskedLines = 1 }
    Alter 'enemy attacked during solo pause' 'solo-pause' { param($s,$a,$b,$sn) $s.Value = @($s.Value) + @("utc=$midSolo role=server event=ai-action skill=sk_atk01 at=P1") }
    Alter 'empty-session handoff not frozen' 'empty-handoff' { param($s,$a,$b,$sn) $sn.EmptyFrozenServer = 'connected=0 empty=True frozen=False state=Main dt=0.0167 runs=Battle ready=True' }
    Alter 'enemy attacked during empty handoff' 'empty-handoff' { param($s,$a,$b,$sn) $s.Value = @($s.Value) + @("utc=$midHand role=server event=ai-action skill=sk_atk01 at=P1") }
    return $out
}
