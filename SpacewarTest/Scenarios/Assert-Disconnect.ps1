# Offline checker for v0.5.2-b step 09 (S12, S32, S51, S52, D5): removing a disconnected fighter and comparing a Steam
# service outage with working links against a lost gameplay link. No game is needed; dot-sourced by DisconnectSandbox.ps1
# and runnable offline on saved evidence.

function Get-DiscVal([string]$line, [string]$name) {
    $m = [regex]::Match(" $line ", " $([regex]::Escape($name))=(\S+)")
    if ($m.Success) { $m.Groups[1].Value } else { '' }
}

function Test-Disconnect {
    param(
        [ValidateSet('steam', 'drop')][string]$Mode,
        [int]$DroppedSlot = 0,
        [string[]]$ServerLines = @(),
        [long]$CutoffUtc = 0,
        [hashtable]$Snap = @{}
    )
    $failed = [Collections.Generic.List[object]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    function Fail([string]$kind, [string]$what) { $failed.Add([pscustomobject]@{ Kind = $kind; What = $what }) }

    if ($Mode -eq 'steam') {
        $aim = @($ServerLines | Where-Object { " $_ " -match ' event=ai-aim ' })
        $verdicts = @($ServerLines | Where-Object { " $_ " -match ' event=verdict ' })
        $hits1 = @($verdicts | Where-Object { " $_ " -match ' player=1 ' -and " $_ " -match ' refused=- ' -and " $_ " -match ' type=hit ' -and [int](Get-DiscVal $_ 'before') -gt [int](Get-DiscVal $_ 'after') })
        $hits2 = @($verdicts | Where-Object { " $_ " -match ' player=2 ' -and " $_ " -match ' refused=- ' -and " $_ " -match ' type=hit ' -and [int](Get-DiscVal $_ 'before') -gt [int](Get-DiscVal $_ 'after') })
        $aim1 = @($aim | Where-Object { " $_ " -match ' to=P1 ' })
        $aim2 = @($aim | Where-Object { " $_ " -match ' to=P2 ' })
        if (!$aim.Count -or !$verdicts.Count) { Fail 'data' "steam outage record is empty (aim=$($aim.Count), verdicts=$($verdicts.Count))" }
        if (!$hits1.Count -or !$hits2.Count) { Fail 'both-hits' "expected real accepted hits from both players during Steam outage (P1=$($hits1.Count), P2=$($hits2.Count))" }
        if (!$aim1.Count -or !$aim2.Count) { Fail 'both-targets' "expected enemies to target both players during Steam outage (P1=$($aim1.Count), P2=$($aim2.Count))" }
        $sl = " $($Snap.ServerLink) "; $p1p = " $($Snap.P1Party) "; $p2p = " $($Snap.P2Party) "
        $stayOk = ($sl -match 'part1=True waiting1=False lost1=False .*part2=True waiting2=False lost2=False .*leader=1') -and
                  ($p1p -match 'othermodel=(?!none)\S+') -and ($p2p -match 'othermodel=(?!none)\S+') -and
                  ($Snap.DropsDuringOutage -eq 0)
        if (!$stayOk) { Fail 'stay-in' "players did not stay active and visible through Steam outage (server='$sl', P1='$p1p', P2='$p2p', drops=$($Snap.DropsDuringOutage))" }
        $counts = [ordered]@{ aim = $aim.Count; aimP1 = $aim1.Count; aimP2 = $aim2.Count; hitsP1 = $hits1.Count; hitsP2 = $hits2.Count; drops = [int]$Snap.DropsDuringOutage }
        return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
    }

    # Mode = 'drop'
    $d = $DroppedSlot
    $r = 3 - $d
    if ($d -notin 1, 2) { Fail 'data' "invalid DroppedSlot $d"; return [pscustomobject]@{ Passed = $false; Failed = @($failed); Counts = @{}; Notes = @() } }
    if ($CutoffUtc -le 0) { Fail 'data' 'missing CutoffUtc' }

    $after = @($ServerLines | Where-Object {
        $u = Get-DiscVal $_ 'utc'
        $u -ne '' -and [long]$u -ge $CutoffUtc
    })
    $aimAfter = @($after | Where-Object { $_ -match ' event=ai-aim ' })
    $actAfter = @($after | Where-Object { $_ -match ' event=ai-action ' -and $_ -match ' skill=[^-]' })
    $verdAfter = @($after | Where-Object { $_ -match ' event=verdict ' })
    $hurtAfter = @($after | Where-Object { $_ -match ' event=hjudged ' })

    if (!$aimAfter.Count) { Fail 'data' "no ai-aim lines after cutoff $CutoffUtc" }

    # 1. Targeting: zero targets on dropped player, positive control on remaining player
    $badAim = @($aimAfter | Where-Object { " $_ " -match " to=P$d " })
    $goodAim = @($aimAfter | Where-Object { " $_ " -match " to=P$r " })
    if ($badAim.Count) { Fail 'no-target' "$($badAim.Count) ai-aim sample(s) targeted disconnected P$d after cutoff (first: $($badAim[0]))" }
    elseif (!$goodAim.Count) { Fail 'no-target' "no ai-aim sample targeted remaining P$r after cutoff (no positive control)" }

    # 2. Enemy attacks started after cutoff must never aim at dropped player
    $badAct = @($actAfter | Where-Object { " $_ " -match " at=P$d " })
    if ($badAct.Count) { Fail 'no-attack-at-dropped' "$($badAct.Count) enemy attack(s) started at disconnected P$d after cutoff (first: $($badAct[0]))" }

    # 3. Zero accepted attacks/hits from dropped player after cutoff
    $badHits = @($verdAfter | Where-Object { " $_ " -match " player=$d " -and " $_ " -match ' refused=- ' })
    if ($badHits.Count) { Fail 'no-accepted-hit' "$($badHits.Count) accepted attack/hit verdict(s) from disconnected/waiting P$d after cutoff (first: $($badHits[0]))" }

    # 4. Positive control: late/waiting hits from dropped player explicitly rejected
    $rejHits = @($verdAfter | Where-Object { " $_ " -match " player=$d " -and " $_ " -match ' refused=(link_lost|waiting|link_closed|player_not_in_room|not_taking_part) ' -and " $_ " -match ' type=hit ' })
    if (!$rejHits.Count) { Fail 'late-hit-rejected' "no rejected late/waiting hit verdict recorded for P$d after cutoff" }

    # 5. Positive control: late/waiting hurt message from dropped player explicitly rejected
    $rejHurts = @($hurtAfter | Where-Object { " $_ " -match " player=$d " -and " $_ " -match ' refused=(link_lost|waiting|link_closed|not_taking_part) ' })
    if (!$rejHurts.Count) { Fail 'waiting-hurt-rejected' "no rejected late/waiting hurt verdict recorded for P$d after cutoff" }

    # 6. Positive control: remaining player kept fighting and landed real damaging hits
    $remHits = @($verdAfter | Where-Object { " $_ " -match " player=$r " -and " $_ " -match ' refused=- ' -and " $_ " -match ' type=hit ' -and [int](Get-DiscVal $_ 'before') -gt [int](Get-DiscVal $_ 'after') })
    if (!$remHits.Count) { Fail 'remaining-hits' "remaining P$r landed no accepted damaging hit after cutoff" }

    # 7. Disappearance & no collisions in both Lost and Waiting states
    foreach ($phase in 'Lost', 'Waiting') {
        $p = $Snap[$phase]
        if (!$p) { Fail 'disappeared' "missing $phase snapshot"; continue }
        $sm = " $($p.ServerMove) "; $rp = " $($p.RemainParty) "; $sl = " $($p.ServerLink) "; $dl = " $($p.DropLink) "
        $serverGone = ($sm -match " p$d=none ") -and ($sl -match "part$d=False .*kept$d=True")
        $clientGone = ($rp -match ' othermodel=none ') -and ($rp -match ' gauge=none ') -and ($rp -match ' made=0 ') -and ($rp -match ' colliders=0 ') -and ($rp -match ' noahs=1 ') -and ($rp -match ' looping=0 ')
        $dropHeld = ($dl -match 'holding=True paused=True .*dt=0\.0000')
        if (!$serverGone -or !$clientGone -or !$dropHeld) {
            Fail 'disappeared' "$phase exclusion incomplete (serverGone=$serverGone clientGone=$clientGone dropHeld=$dropHeld; sm='$sm'; rp='$rp'; dl='$dl')"
        }
    }

    # 8. Preserved identity, HP and gear (no free healing/revival, exact content match)
    $gb = "$($Snap.GearBefore)"; $gl = if ($Snap.GearAtLost) { "$($Snap.GearAtLost)" } else { $gb }; $ga = "$($Snap.GearAfter)"
    $stripHp = { param($s) ($s -replace ' role=\S+', '') -replace ' hp=\S+', '' }
    $glNorm = $gl -replace ' role=\S+', ''; $gaNorm = $ga -replace ' role=\S+', ''
    $hpLost = Get-DiscVal $gl 'hp'
    $hpParts = $hpLost -split '/'
    $belowMax = ($hpParts.Count -eq 2 -and [int]$hpParts[0] -gt 0 -and [int]$hpParts[0] -lt [int]$hpParts[1])
    $spLost = if ($Snap.ServerPartyAtLost) { "$($Snap.ServerPartyAtLost)" } else { "$($Snap.ServerPartyBefore)" }
    $spAfter = "$($Snap.ServerPartyAfter)"
    $srvHpL = Get-DiscVal $spLost "hp$d"; $srvHpA = Get-DiscVal $spAfter "hp$d"
    if (!$gb -or !$gl -or !$ga -or (& $stripHp $gb) -ne (& $stripHp $gl) -or $glNorm -ne $gaNorm -or !$belowMax -or !$srvHpL -or $srvHpL -ne $srvHpA) {
        Fail 'gear-preserved' "HP/gear changed or not below max (before='$gb', lost='$gl', after='$ga', srvHp $srvHpL->$srvHpA)"
    }

    # 9. Leadership: remaining player leads throughout (P2 leads when P1 drops; P1 leads when P2 drops)
    $slLost = "$($Snap.Lost.ServerLink)"; $slWait = "$($Snap.Waiting.ServerLink)"
    if ($slLost -notmatch "leader=$r " -or $slWait -notmatch "leader=$r ") {
        Fail 'leader' "expected leader=$r in Lost ('$slLost') and Waiting ('$slWait')"
    }

    $counts = [ordered]@{
        aimAfter = $aimAfter.Count; aimDropped = $badAim.Count; aimRemaining = $goodAim.Count
        attacksAtDropped = $badAct.Count; acceptedDropped = $badHits.Count
        rejectedHits = $rejHits.Count; rejectedHurts = $rejHurts.Count; remainingHits = $remHits.Count
    }
    return [pscustomobject]@{ Passed = !$failed.Count; Failed = @($failed); Counts = $counts; Notes = @($notes) }
}

function Copy-DiscSnap([hashtable]$s) {
    $c = @{}
    foreach ($k in $s.Keys) {
        if ($s[$k] -is [hashtable]) { $c[$k] = Copy-DiscSnap $s[$k] }
        else { $c[$k] = $s[$k] }
    }
    return $c
}

# Altered-copy negative controls: each mutation breaks one rule and must be refused for that exact rule.
function Test-DisconnectControls {
    param(
        [ValidateSet('steam', 'drop')][string]$Mode,
        [int]$DroppedSlot = 0,
        [string[]]$ServerLines = @(),
        [long]$CutoffUtc = 0,
        [hashtable]$Snap = @{}
    )
    $out = [Collections.Generic.List[object]]::new()
    function Try-Mut([string]$name, [string]$expectKind, [string[]]$lines, [hashtable]$snap, [long]$cut = $CutoffUtc) {
        $res = Test-Disconnect -Mode $Mode -DroppedSlot $DroppedSlot -ServerLines $lines -CutoffUtc $cut -Snap $snap
        $hit = @($res.Failed | Where-Object { $_.Kind -eq $expectKind })
        $out.Add([pscustomobject]@{
            Name = $name; Judged = $true; Refused = (!$res.Passed -and $hit.Count -gt 0)
            Why = if ($hit.Count) { $hit[0].What } elseif ($res.Failed.Count) { "wrong kind: $($res.Failed[0].Kind): $($res.Failed[0].What)" } else { 'PASSED UNEXPECTEDLY' }
        })
    }

    if ($Mode -eq 'steam') {
        Try-Mut 'data' 'data' @() (Copy-DiscSnap $Snap)
        Try-Mut 'both-hits' 'both-hits' @($ServerLines | Where-Object { !(" $_ " -match ' event=verdict ' -and " $_ " -match ' player=2 ' -and " $_ " -match ' refused=- ' -and " $_ " -match ' type=hit ') }) (Copy-DiscSnap $Snap)
        Try-Mut 'both-targets' 'both-targets' @($ServerLines | Where-Object { !(" $_ " -match ' event=ai-aim ' -and " $_ " -match ' to=P2 ') }) (Copy-DiscSnap $Snap)
        $s = Copy-DiscSnap $Snap; $s.ServerLink = $s.ServerLink -replace 'part2=True', 'part2=False'
        Try-Mut 'stay-in' 'stay-in' $ServerLines $s
        return @($out)
    }

    $d = $DroppedSlot; $r = 3 - $d
    Try-Mut 'data' 'data' @() (Copy-DiscSnap $Snap)

    # Mutate one post-cutoff ai-aim to target P$d
    $m = @($ServerLines); $done = $false
    for ($i = 0; $i -lt $m.Count; $i++) {
        if (!$done -and " $($m[$i]) " -match ' event=ai-aim ' -and " $($m[$i]) " -match " to=P$r " -and [long](Get-DiscVal $m[$i] 'utc') -ge $CutoffUtc) {
            $m[$i] = (" $($m[$i]) " -replace " to=P$r ", " to=P$d ").Trim(); $done = $true
        }
    }
    Try-Mut 'no-target' 'no-target' $m (Copy-DiscSnap $Snap)

    # Inject one enemy attack starting at P$d after cutoff
    $m = @($ServerLines) + @("utc=$($CutoffUtc + 500) frame=999 seq=999 role=server event=ai-action at=stg_0101_n/ma_0101_C_02_01/0 h=22.1 gen=ge_0101_C_10 action=- skill=en_Rat0_atk01 at=P$d way=Left side=Left")
    Try-Mut 'no-attack-at-dropped' 'no-attack-at-dropped' $m (Copy-DiscSnap $Snap)

    # Flip one rejected hit of P$d to accepted
    $m = @($ServerLines); $done = $false
    for ($i = 0; $i -lt $m.Count; $i++) {
        if (!$done -and " $($m[$i]) " -match ' event=verdict ' -and " $($m[$i]) " -match " player=$d " -and " $($m[$i]) " -match ' type=hit ' -and " $($m[$i]) " -notmatch ' refused=- ' -and [long](Get-DiscVal $m[$i] 'utc') -ge $CutoffUtc) {
            $m[$i] = (" $($m[$i]) " -replace ' refused=\S+ ', ' refused=- ').Trim(); $done = $true
        }
    }
    Try-Mut 'no-accepted-hit' 'no-accepted-hit' $m (Copy-DiscSnap $Snap)

    # Remove all rejected hits of P$d after cutoff
    $m = @($ServerLines | Where-Object { !(" $_ " -match ' event=verdict ' -and " $_ " -match " player=$d " -and " $_ " -match ' refused=(link_lost|waiting|link_closed|player_not_in_room|not_taking_part) ' -and " $_ " -match ' type=hit ' -and [long](Get-DiscVal $_ 'utc') -ge $CutoffUtc) })
    Try-Mut 'late-hit-rejected' 'late-hit-rejected' $m (Copy-DiscSnap $Snap)

    # Remove all rejected hurts of P$d after cutoff
    $m = @($ServerLines | Where-Object { !(" $_ " -match ' event=hjudged ' -and " $_ " -match " player=$d " -and " $_ " -match ' refused=(link_lost|waiting|link_closed|not_taking_part) ' -and [long](Get-DiscVal $_ 'utc') -ge $CutoffUtc) })
    Try-Mut 'waiting-hurt-rejected' 'waiting-hurt-rejected' $m (Copy-DiscSnap $Snap)

    # Remove all remaining player hits after cutoff
    $m = @($ServerLines | Where-Object { !(" $_ " -match ' event=verdict ' -and " $_ " -match " player=$r " -and " $_ " -match ' refused=- ' -and " $_ " -match ' type=hit ' -and [long](Get-DiscVal $_ 'utc') -ge $CutoffUtc) })
    Try-Mut 'remaining-hits' 'remaining-hits' $m (Copy-DiscSnap $Snap)

    # Mutate remaining client snapshot so dropped partner still appears visible
    $s = Copy-DiscSnap $Snap; $s.Lost.RemainParty = $s.Lost.RemainParty -replace 'othermodel=none', 'othermodel=Pfb_ChrNoa0(Clone)'
    Try-Mut 'disappeared' 'disappeared' $ServerLines $s

    # Mutate preserved gear/HP so dropped player got a free heal
    $s = Copy-DiscSnap $Snap; $s.GearAfter = $s.GearAfter -replace 'hp=\d+/(\d+)', 'hp=$1/$1'
    Try-Mut 'gear-preserved' 'gear-preserved' $ServerLines $s

    # Mutate leader so dropped player still leads
    $s = Copy-DiscSnap $Snap; $s.Lost.ServerLink = $s.Lost.ServerLink -replace "leader=$r ", "leader=$d "
    Try-Mut 'leader' 'leader' $ServerLines $s

    return @($out)
}
