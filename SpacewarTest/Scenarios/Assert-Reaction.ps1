# v0.5.2-b step 11 (D9): offline checker and altered-copy negative controls for hit reactions,
# attack interruption, knockback, no-flinch / armor, Treacherous Gloves back attacks, brief invincibility,
# stun synchronization, and partner Noah hurt animations.
# Dot-sourced; reads combat log lines only.

function ConvertFrom-ReactLine([string]$line) {
    $h = @{}
    foreach ($m in [regex]::Matches($line, '(?<=^| )([A-Za-z0-9_]+)=(\S*)')) { $h[$m.Groups[1].Value] = $m.Groups[2].Value }
    $h
}

function Get-ReactEvents([string[]]$lines, [string]$pattern) {
    @($lines | Where-Object { $_ -match $pattern } | ForEach-Object { ConvertFrom-ReactLine $_ })
}

# Match each ai-reaction begin with its subsequent end for the same enemy handle/gen.
function Get-ReactionSpans([object[]]$events) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $open = @{}
    $spans = [Collections.Generic.List[object]]::new()
    foreach ($e in $events) {
        if ($e.event -ne 'ai-reaction') { continue }
        $k = "$($e.gen)|$($e.h)"
        if ($e.part -eq 'begin') {
            $open[$k] = $e
        } elseif ($e.part -eq 'end' -and $open.ContainsKey($k)) {
            $b = $open[$k]; $open.Remove($k)
            $bx = [double]::Parse($b.x, $inv); $ex = [double]::Parse($e.x, $inv)
            $by = if ($b.ContainsKey('y')) { [double]::Parse($b.y, $inv) } else { 0.0 }
            $ey = if ($e.ContainsKey('y')) { [double]::Parse($e.y, $inv) } else { 0.0 }
            $spans.Add([pscustomobject]@{
                Gen = $b.gen; H = $b.h; Dead = ($b.dead -eq '1' -or $e.dead -eq '1')
                StartUtc = [long]$b.utc; EndUtc = [long]$e.utc
                StartX = $bx; EndX = $ex; Dx = ($ex - $bx)
                StartY = $by; EndY = $ey; Dy = ($ey - $by)
                EndGround = ($e.ground -eq '1')
            })
        }
    }
    foreach ($b in $open.Values) {
        $bx = [double]::Parse($b.x, $inv)
        $by = if ($b.ContainsKey('y')) { [double]::Parse($b.y, $inv) } else { 0.0 }
        $spans.Add([pscustomobject]@{
            Gen = $b.gen; H = $b.h; Dead = ($b.dead -eq '1')
            StartUtc = [long]$b.utc; EndUtc = [long]$b.utc
            StartX = $bx; EndX = $bx; Dx = 0.0
            StartY = $by; EndY = $by; Dy = 0.0
            EndGround = ($b.ground -eq '1'); Unclosed = $true
        })
    }
    @($spans | Sort-Object StartUtc)
}

# ---- Part 1: interrupt (P1 and P2 flinches, knockback, attack interruption, zero unauthorized reactions) ----
function Test-ReactionInterrupt {
    param([hashtable]$Records, [long]$WindowStart = 0)
    $fail = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $srv = @(Get-ReactEvents $Records.server ' event=(srv-react|ai-reaction|ai-action|verdict) ' | Where-Object { [long]$_.utc -ge $WindowStart })
    $p1  = @(Get-ReactEvents $Records.P1     ' event=(cli-react|ai-reaction|ai-action) '         | Where-Object { [long]$_.utc -ge $WindowStart })
    $p2  = @(Get-ReactEvents $Records.P2     ' event=(cli-react|ai-reaction|ai-action) '         | Where-Object { [long]$_.utc -ge $WindowStart })

    $srvReacts = @($srv | Where-Object { $_.event -eq 'srv-react' -and $_.kind -eq '1' })
    $srvSpans  = @(Get-ReactionSpans $srv | Where-Object { !$_.Dead })
    $p1Spans   = @(Get-ReactionSpans $p1  | Where-Object { !$_.Dead })
    $p2Spans   = @(Get-ReactionSpans $p2  | Where-Object { !$_.Dead })
    $p1Cli     = @($p1 | Where-Object { $_.event -eq 'cli-react' -and $_.kind -eq '1' })
    $p2Cli     = @($p2 | Where-Object { $_.event -eq 'cli-react' -and $_.kind -eq '1' })

    $p1Srv = @($srvReacts | Where-Object { $_.player -eq '1' })
    $p2Srv = @($srvReacts | Where-Object { $_.player -eq '2' })
    $p1Int = @($p1Srv | Where-Object { $_.interrupted -eq '1' })
    $p2Int = @($p2Srv | Where-Object { $_.interrupted -eq '1' })

    if ($p1Srv.Count -lt 1) { $fail.Add('p1-react: server had no P1-triggered hit reaction') }
    if ($p2Srv.Count -lt 1) { $fail.Add('p2-react: server had no P2-triggered hit reaction') }
    if ($p1Int.Count -lt 1) { $fail.Add('p1-interrupt: server had no P1 attack interruption') }
    if ($p2Int.Count -lt 1) { $fail.Add('p2-interrupt: server had no P2 attack interruption') }

    $kbP1 = 0; $kbP2 = 0; $blowP1 = 0; $blowP2 = 0; $maxDrift = 0.0; $maxYDrift = 0.0; $max2DDrift = 0.0; $maxDurDiff = 0; $matchedAll = 0
    foreach ($sr in $srvReacts) {
        $t = [long]$sr.utc; $gen = $sr.gen; $isBlow = ($sr.pt -eq 'Blow')
        # Both clients must apply the reaction via cli-react played=1 within 500 ms.
        foreach ($pair in @(@('P1', $p1Cli, $p1Spans, $p1), @('P2', $p2Cli, $p2Spans, $p2))) {
            $who = $pair[0]; $clis = $pair[1]; $cspans = $pair[2]; $cevs = $pair[3]
            $cm = @($clis | Where-Object { $_.gen -eq $gen -and $_.played -eq '1' -and ([long]$_.utc - $t) -ge -100 -and ([long]$_.utc - $t) -le 600 })
            if (!$cm.Count) { $fail.Add("cli-missing: $who did not apply server reaction $($sr.react) on $gen at $t (player=$($sr.player))") }
            $sm = @($cspans | Where-Object { $_.Gen -eq $gen -and [Math]::Abs($_.StartUtc - $t) -le 600 })
            if (!$sm.Count) { $fail.Add("anim-missing: $who had no ai-reaction begin on $gen near $t (player=$($sr.player))") }
            # If the server interrupted a running attack, check the client was not left running a skill right after.
            if ($sr.interrupted -eq '1') {
                $ended = @($cevs | Where-Object { $_.event -eq 'ai-action' -and $_.gen -eq $gen -and $_.skill -eq '-' -and $_.wasskill -ne '-' -and ([long]$_.utc - $t) -ge -200 -and ([long]$_.utc - $t) -le 600 })
                if (!$ended.Count) { $fail.Add("interrupt-client: $who did not interrupt enemy skill on $gen near $t (player=$($sr.player))") }
            }
        }
        # Compare reaction duration, knockback direction & post-reaction landing X against server span.
        $ss = @($srvSpans | Where-Object { $_.Gen -eq $gen -and [Math]::Abs($_.StartUtc - $t) -le 200 } | Select-Object -First 1)
        if ($ss.Count) {
            $s = $ss[0]
            $sDur = $s.EndUtc - $s.StartUtc
            $m1 = @($p1Spans | Where-Object { $_.Gen -eq $gen -and [Math]::Abs($_.StartUtc - $t) -le 600 } | Select-Object -First 1)
            $m2 = @($p2Spans | Where-Object { $_.Gen -eq $gen -and [Math]::Abs($_.StartUtc - $t) -le 600 } | Select-Object -First 1)
            if ($m1.Count -and $m2.Count) {
                $matchedAll++
                foreach ($pair in @(@('P1', $m1[0]), @('P2', $m2[0]))) {
                    $cDur = $pair[1].EndUtc - $pair[1].StartUtc
                    $durDiff = [Math]::Abs($cDur - $sDur)
                    if ($durDiff -gt $maxDurDiff) { $maxDurDiff = $durDiff }
                    if ($durDiff -gt 300 -or ($sDur -lt 100 -and $cDur -ge 250)) {
                        $fail.Add("react-dur: $($pair[0]) duration ${cDur}ms vs server ${sDur}ms on $gen ($($sr.react)) at $t")
                    }
                }
                if ($isBlow) {
                    if ($sDur -lt 300) { $fail.Add("blow-dur: server Blow $($sr.react) lasted only ${sDur}ms on $gen at $t") }
                    if ([Math]::Abs($s.Dx) -lt 1.0) { $fail.Add("blow-kb: server Blow $($sr.react) moved only $($s.Dx.ToString('F2')) units on $gen at $t") }
                    if ([Math]::Abs($m1[0].Dx) -lt 1.0) { $fail.Add("blow-kb: P1 Blow $($sr.react) moved only $($m1[0].Dx.ToString('F2')) units on $gen at $t") }
                    if ([Math]::Abs($m2[0].Dx) -lt 1.0) { $fail.Add("blow-kb: P2 Blow $($sr.react) moved only $($m2[0].Dx.ToString('F2')) units on $gen at $t") }
                    if ([Math]::Abs($s.Dx) -ge 1.0 -and [Math]::Abs($m1[0].Dx) -ge 1.0 -and [Math]::Abs($m2[0].Dx) -ge 1.0) {
                        if ($sr.player -eq '1') { $blowP1++ } elseif ($sr.player -eq '2') { $blowP2++ }
                    }
                }
                if ([Math]::Abs($s.Dx) -ge 0.25) {
                    $sSign = [Math]::Sign($s.Dx)
                    if ([Math]::Sign($m1[0].Dx) -ne $sSign) { $fail.Add("kb-dir: P1 knockback direction ($($m1[0].Dx.ToString('F2'))) disagreed with server ($($s.Dx.ToString('F2'))) on $gen at $t") }
                    if ([Math]::Sign($m2[0].Dx) -ne $sSign) { $fail.Add("kb-dir: P2 knockback direction ($($m2[0].Dx.ToString('F2'))) disagreed with server ($($s.Dx.ToString('F2'))) on $gen at $t") }
                    if ([Math]::Abs($s.Dx) -ge 0.30 -and [Math]::Abs($m1[0].Dx) -ge 0.25 -and [Math]::Abs($m2[0].Dx) -ge 0.25) {
                        if ($sr.player -eq '1') { $kbP1++ } elseif ($sr.player -eq '2') { $kbP2++ }
                    }
                }
                foreach ($pair in @(@('P1', $m1[0]), @('P2', $m2[0]))) {
                    $dxDrift = [Math]::Abs($pair[1].EndX - $s.EndX)
                    $dyDrift = [Math]::Abs($pair[1].EndY - $s.EndY)
                    $d2 = [Math]::Sqrt($dxDrift * $dxDrift + $dyDrift * $dyDrift)
                    if ($dxDrift -gt $maxDrift) { $maxDrift = $dxDrift }
                    if ($dyDrift -gt $maxYDrift) { $maxYDrift = $dyDrift }
                    if ($d2 -gt $max2DDrift) { $max2DDrift = $d2 }
                    if ($dxDrift -gt 0.5) { $fail.Add("kb-drift: $($pair[0]) landed X=$($pair[1].EndX.ToString('F2')) vs server $($s.EndX.ToString('F2')) (dx $($dxDrift.ToString('F2'))) on $gen at $t") }
                    if ($dyDrift -gt 0.15) { $fail.Add("kb-ydrift: $($pair[0]) landed Y=$($pair[1].EndY.ToString('F2')) vs server $($s.EndY.ToString('F2')) (dy $($dyDrift.ToString('F2'))) on $gen at $t") }
                    if ($s.EndGround -and !$pair[1].EndGround) { $fail.Add("kb-ground: $($pair[0]) ended airborne (ground=0, Y=$($pair[1].EndY.ToString('F2'))) while server landed (ground=1, Y=$($s.EndY.ToString('F2'))) on $gen at $t") }
                }
            }
        }
    }

    if ($kbP1 -lt 1) { $fail.Add("kb-p1: no matched knockback >= 0.30 units from P1 (count=$kbP1)") }
    if ($kbP2 -lt 1) { $fail.Add("kb-p2: no matched knockback >= 0.30 units from P2 (count=$kbP2)") }
    if ($blowP1 -lt 1) { $fail.Add("blow-p1: no matched Blow launch >= 1.0 unit from P1 (count=$blowP1)") }
    if ($blowP2 -lt 1) { $fail.Add("blow-p2: no matched Blow launch >= 1.0 unit from P2 (count=$blowP2)") }

    # Zero unauthorized reactions: every living enemy ai-reaction on P1 or P2 must match a server srv-react kind=1 or server span.
    foreach ($pair in @(@('P1', $p1Spans), @('P2', $p2Spans))) {
        $who = $pair[0]; $cspans = $pair[1]
        foreach ($sp in $cspans) {
            $ok = @($srvReacts | Where-Object { $_.gen -eq $sp.Gen -and [Math]::Abs($sp.StartUtc - [long]$_.utc) -le 600 }).Count -gt 0
            if (!$ok) { $ok = @($srvSpans | Where-Object { $_.Gen -eq $sp.Gen -and [Math]::Abs($sp.StartUtc - $_.StartUtc) -le 600 }).Count -gt 0 }
            if (!$ok) { $fail.Add("unauthorized: $who played enemy reaction on $($sp.Gen) at $($sp.StartUtc) with no server reaction") }
        }
    }

    $notes.Add("srvReacts=$($srvReacts.Count) (P1=$($p1Srv.Count), P2=$($p2Srv.Count)), interrupts=(P1=$($p1Int.Count), P2=$($p2Int.Count)), matchedKB=(P1=$kbP1, P2=$kbP2), matchedBlow=(P1=$blowP1, P2=$blowP2), maxEndXDrift=$($maxDrift.ToString('F2')), maxEndYDrift=$($maxYDrift.ToString('F2')), maxEnd2DDrift=$($max2DDrift.ToString('F2')), maxDurDiff=${maxDurDiff}ms")
    [pscustomobject]@{
        Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes)
        Counts = [ordered]@{ srvReacts = $srvReacts.Count; p1Reacts = $p1Srv.Count; p2Reacts = $p2Srv.Count; p1Int = $p1Int.Count; p2Int = $p2Int.Count; kbP1 = $kbP1; kbP2 = $kbP2; blowP1 = $blowP1; blowP2 = $blowP2; maxDrift = [Math]::Round($maxDrift, 2); maxYDrift = [Math]::Round($maxYDrift, 2); max2DDrift = [Math]::Round($max2DDrift, 2); maxDurDiff = $maxDurDiff }
    }
}

# ---- Part 2: noflinch (armored front hits -> 0 reactions anywhere; Treacherous Gloves back attack -> forced reaction in all 3) ----
function Test-ReactionNoFlinch {
    param([hashtable]$Records, [long]$FrontEndUtc, [long]$BackStartUtc, [string]$ArmoredGen)
    $fail = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $srv = @(Get-ReactEvents $Records.server ' event=(srv-react|ai-reaction|verdict) ')
    $p1  = @(Get-ReactEvents $Records.P1     ' event=(cli-react|ai-reaction|impact) ')
    $p2  = @(Get-ReactEvents $Records.P2     ' event=(cli-react|ai-reaction|impact) ')

    # Window 1: front hits on armored enemy before $FrontEndUtc
    $frontSrvVerdicts = @($srv | Where-Object { $_.event -eq 'verdict' -and $_.type -eq 'hit' -and $_.refused -eq '-' -and $_.gen -eq $ArmoredGen -and [long]$_.utc -le $FrontEndUtc })
    $frontSrvNoReact  = @($srv | Where-Object { $_.event -eq 'srv-react' -and $_.kind -eq '0' -and $_.gen -eq $ArmoredGen -and [long]$_.utc -le $FrontEndUtc })
    $frontSrvReact    = @($srv | Where-Object { $_.event -eq 'srv-react' -and $_.kind -ne '0' -and $_.gen -eq $ArmoredGen -and [long]$_.utc -le $FrontEndUtc })
    if ($frontSrvVerdicts.Count -lt 1) { $fail.Add("noflinch-hits: no accepted front hit on armored enemy $ArmoredGen before $FrontEndUtc") }
    if ($frontSrvNoReact.Count -lt 1)  { $fail.Add("noflinch-srv: server had no kind=0 (no-reaction) hit on $ArmoredGen") }
    if ($frontSrvReact.Count -gt 0)    { $fail.Add("noflinch-srv-reacted: server reacted $($frontSrvReact.Count) time(s) to front hit on armored enemy $ArmoredGen") }

    foreach ($pair in @(@('server', $srv), @('P1', $p1), @('P2', $p2))) {
        $who = $pair[0]; $evs = $pair[1]
        $bad = @($evs | Where-Object { $_.event -eq 'ai-reaction' -and $_.part -eq 'begin' -and $_.dead -ne '1' -and $_.gen -eq $ArmoredGen -and [long]$_.utc -le $FrontEndUtc })
        if ($bad.Count -gt 0) { $fail.Add("noflinch-unauthorized: $who played $($bad.Count) reaction(s) on armored $ArmoredGen during front hits") }
    }

    # Window 2: back attack with Treacherous Gloves after $BackStartUtc
    $backImpacts = @($p1 | Where-Object { $_.event -eq 'impact' -and $_.gen -eq $ArmoredGen -and $_.back -eq '1' -and [long]$_.utc -ge $BackStartUtc })
    $backSrvReact = @($srv | Where-Object { $_.event -eq 'srv-react' -and $_.kind -eq '1' -and $_.gen -eq $ArmoredGen -and [long]$_.utc -ge $BackStartUtc })
    if ($backImpacts.Count -lt 1)  { $fail.Add("gloves-back: P1 had no back=1 impact on $ArmoredGen after Treacherous Gloves equip") }
    if ($backSrvReact.Count -lt 1) { $fail.Add("gloves-srv: server did not force a reaction on $ArmoredGen after Treacherous Gloves back attack") }
    foreach ($sr in $backSrvReact) {
        $t = [long]$sr.utc
        foreach ($pair in @(@('P1', $p1), @('P2', $p2))) {
            $who = $pair[0]; $evs = $pair[1]
            $cm = @($evs | Where-Object { $_.event -eq 'cli-react' -and $_.kind -eq '1' -and $_.played -eq '1' -and $_.gen -eq $ArmoredGen -and [Math]::Abs([long]$_.utc - $t) -le 600 })
            $am = @($evs | Where-Object { $_.event -eq 'ai-reaction' -and $_.part -eq 'begin' -and $_.gen -eq $ArmoredGen -and [Math]::Abs([long]$_.utc - $t) -le 600 })
            if (!$cm.Count -or !$am.Count) { $fail.Add("gloves-client: $who did not replay forced back-attack reaction on $ArmoredGen at $t (cli=$($cm.Count) anim=$($am.Count))") }
        }
    }

    $notes.Add("armored=$ArmoredGen frontHits=$($frontSrvVerdicts.Count) frontNoReact=$($frontSrvNoReact.Count) backImpacts=$($backImpacts.Count) backForcedReacts=$($backSrvReact.Count)")
    [pscustomobject]@{
        Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes)
        Counts = [ordered]@{ frontHits = $frontSrvVerdicts.Count; frontNoReact = $frontSrvNoReact.Count; backImpacts = $backImpacts.Count; backForcedReacts = $backSrvReact.Count }
    }
}

# ---- Part 3: invul (enemy brief invincibility blocks local damage/popups + refuses server hits + 0 reaction; resumes cleanly) ----
function Test-ReactionInvul {
    param([hashtable]$Records, [long]$InvulStartUtc, [long]$InvulSyncedUtc = 0, [long]$InvulEndUtc, [string]$TargetGen)
    if ($InvulSyncedUtc -le 0) { $InvulSyncedUtc = $InvulStartUtc }
    $fail = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $srv = @(Get-ReactEvents $Records.server ' event=(verdict|srv-react|ai-reaction) ')
    $p1  = @(Get-ReactEvents $Records.P1     ' event=(cli-react|ai-reaction|impact|hit|popup) ')
    $p2  = @(Get-ReactEvents $Records.P2     ' event=(cli-react|ai-reaction|impact|hit|popup) ')

    $refusedInvul = @($srv | Where-Object { $_.event -eq 'verdict' -and $_.type -eq 'hit' -and $_.gen -eq $TargetGen -and $_.refused -eq 'enemy_is_invulnerable' -and [long]$_.utc -ge $InvulStartUtc -and [long]$_.utc -le $InvulEndUtc })
    $acceptedDuring = @($srv | Where-Object { $_.event -eq 'verdict' -and $_.type -eq 'hit' -and $_.gen -eq $TargetGen -and $_.refused -eq '-' -and [long]$_.utc -ge $InvulStartUtc -and [long]$_.utc -le $InvulEndUtc })
    $acceptedAfter = @($srv | Where-Object { $_.event -eq 'verdict' -and $_.type -eq 'hit' -and $_.gen -eq $TargetGen -and $_.refused -eq '-' -and [long]$_.utc -gt $InvulEndUtc })
    $reactAfter = @($srv | Where-Object { $_.event -eq 'srv-react' -and $_.kind -eq '1' -and $_.gen -eq $TargetGen -and [long]$_.utc -gt $InvulEndUtc })

    if ($refusedInvul.Count -lt 1)   { $fail.Add("invul-refuse: server did not refuse any hit with enemy_is_invulnerable on $TargetGen during [$InvulStartUtc..$InvulEndUtc]") }
    if ($acceptedDuring.Count -gt 0) { $fail.Add("invul-leaked: server accepted $($acceptedDuring.Count) hit(s) on $TargetGen during invulnerability window") }
    foreach ($pair in @(@('server', $srv), @('P1', $p1), @('P2', $p2))) {
        $who = $pair[0]; $evs = $pair[1]
        $bad = @($evs | Where-Object { $_.event -eq 'ai-reaction' -and $_.part -eq 'begin' -and $_.dead -ne '1' -and $_.gen -eq $TargetGen -and [long]$_.utc -ge $InvulStartUtc -and [long]$_.utc -le $InvulEndUtc })
        if ($bad.Count -gt 0) { $fail.Add("invul-react: $who played $($bad.Count) reaction(s) on $TargetGen during invulnerability window") }
    }
    $localDmgDuring = 0; $popupsDuring = 0
    foreach ($pair in @(@('P1', $p1), @('P2', $p2))) {
        $who = $pair[0]; $evs = $pair[1]
        $badDmg = @($evs | Where-Object {
            [long]$_.utc -ge $InvulSyncedUtc -and [long]$_.utc -le $InvulEndUtc -and (
                ($_.event -eq 'impact' -and $_.gen -eq $TargetGen -and ([int]$_.hpAfter -lt [int]$_.hpBefore -or [int]$_.dmgcalls -gt 0)) -or
                ($_.event -eq 'hit' -and $_.side -eq 'enemy' -and [int]$_.hpAfter -lt [int]$_.hpBefore)
            )
        })
        $badPop = @($evs | Where-Object { $_.event -eq 'popup' -and $_.view -eq 'Damage' -and [long]$_.utc -ge $InvulSyncedUtc -and [long]$_.utc -le $InvulEndUtc })
        $localDmgDuring += $badDmg.Count
        $popupsDuring += $badPop.Count
        if ($badDmg.Count -gt 0) { $fail.Add("invul-local-dmg: $who reduced enemy HP locally $($badDmg.Count) time(s) on $TargetGen during invulnerability window") }
        if ($badPop.Count -gt 0) { $fail.Add("invul-popup: $who displayed $($badPop.Count) damage popup(s) during invulnerability window") }
    }
    if ($acceptedAfter.Count -lt 1 -or $reactAfter.Count -lt 1) {
        $fail.Add("invul-resume: hits/reactions did not resume on $TargetGen after invulnerability expired (accepted=$($acceptedAfter.Count) react=$($reactAfter.Count))")
    }

    $notes.Add("gen=$TargetGen refusedInvul=$($refusedInvul.Count) acceptedDuring=$($acceptedDuring.Count) localDmgDuring=$localDmgDuring popupsDuring=$popupsDuring acceptedAfter=$($acceptedAfter.Count) reactAfter=$($reactAfter.Count)")
    [pscustomobject]@{
        Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes)
        Counts = [ordered]@{ refusedInvul = $refusedInvul.Count; acceptedDuring = $acceptedDuring.Count; localDmgDuring = $localDmgDuring; popupsDuring = $popupsDuring; acceptedAfter = $acceptedAfter.Count; reactAfter = $reactAfter.Count }
    }
}

# ---- Part 4: stun (native stun starts & ends in all 3 processes, 0 attacks while stunned) ----
function Test-ReactionStun {
    param([hashtable]$Records, [string]$TargetGen)
    $fail = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $srv = @(Get-ReactEvents $Records.server ' event=(ai-stun|ai-action) ')
    $p1  = @(Get-ReactEvents $Records.P1     ' event=(ai-stun) ')
    $p2  = @(Get-ReactEvents $Records.P2     ' event=(ai-stun) ')

    $srvBegins = @($srv | Where-Object { $_.event -eq 'ai-stun' -and $_.part -eq 'begin' -and (!$TargetGen -or $_.gen -eq $TargetGen) })
    $srvEnds   = @($srv | Where-Object { $_.event -eq 'ai-stun' -and $_.part -eq 'end'   -and (!$TargetGen -or $_.gen -eq $TargetGen) })

    if ($srvBegins.Count -lt 1) { $fail.Add('stun-srv-begin: server enemy never entered native Stun') }
    if ($srvEnds.Count -lt 1)   { $fail.Add('stun-srv-end: server enemy never exited Stun') }

    $matchedSpans = 0
    foreach ($sb in $srvBegins) {
        $gen = $sb.gen; $t0 = [long]$sb.utc
        $se = @($srvEnds | Where-Object { $_.gen -eq $gen -and [long]$_.utc -gt $t0 } | Select-Object -First 1)
        if (!$se.Count) { continue }
        $t1 = [long]$se[0].utc
        $okBoth = $true
        foreach ($pair in @(@('P1', $p1), @('P2', $p2))) {
            $who = $pair[0]; $evs = $pair[1]
            $cb = @($evs | Where-Object { $_.gen -eq $gen -and $_.part -eq 'begin' -and [Math]::Abs([long]$_.utc - $t0) -le 600 })
            $ce = @($evs | Where-Object { $_.gen -eq $gen -and $_.part -eq 'end'   -and [Math]::Abs([long]$_.utc - $t1) -le 600 })
            if (!$cb.Count) { $okBoth = $false; $fail.Add("stun-client-begin: $who did not enter Stun on $gen near $t0") }
            if (!$ce.Count) { $okBoth = $false; $fail.Add("stun-client-end: $who did not exit Stun on $gen near $t1") }
        }
        # Zero server attacks started while stunned (allow 100 ms margin at onset/recovery).
        $badAtk = @($srv | Where-Object { $_.event -eq 'ai-action' -and $_.gen -eq $gen -and $_.skill -ne '-' -and [long]$_.utc -gt ($t0 + 100) -and [long]$_.utc -lt ($t1 - 100) })
        if ($badAtk.Count -gt 0) { $fail.Add("stun-attack: server started $($badAtk.Count) attack(s) on $gen while stunned [$t0..$t1]") }
        if ($okBoth) { $matchedSpans++ }
    }
    if ($srvBegins.Count -ge 1 -and $matchedSpans -lt 1) { $fail.Add('stun-span: no complete server+P1+P2 stun span matched') }

    $notes.Add("srvStunBegins=$($srvBegins.Count) srvStunEnds=$($srvEnds.Count) matchedSpans=$matchedSpans")
    [pscustomobject]@{
        Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes)
        Counts = [ordered]@{ srvBegins = $srvBegins.Count; srvEnds = $srvEnds.Count; matchedSpans = $matchedSpans }
    }
}

# ---- Part 5: hurt (both P1 hurt seen on P2 AND P2 hurt seen on P1; damage once in hit player's own game; brief Noah invul) ----
function Test-ReactionHurt {
    param([hashtable]$Records, [long]$P1WindowEndUtc, [long]$P2WindowStartUtc)
    $fail = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $p1 = @(Get-ReactEvents $Records.P1 ' event=(nh|nhit|hshown) ')
    $p2 = @(Get-ReactEvents $Records.P2 ' event=(nh|nhit|hshown) ')

    $counts = [ordered]@{}
    foreach ($dir in @(
        @{ Victim = 'P1'; Watcher = 'P2'; VEvs = $p1; WEvs = $p2; From = 0L; To = $P1WindowEndUtc },
        @{ Victim = 'P2'; Watcher = 'P1'; VEvs = $p2; WEvs = $p1; From = $P2WindowStartUtc; To = [long]::MaxValue }
    )) {
        $v = $dir.Victim; $w = $dir.Watcher
        $vHits = @($dir.VEvs | Where-Object { $_.event -eq 'nhit' -and $_.who -eq 'own' -and $_.calls -match 'damage:' -and [long]$_.utc -ge $dir.From -and [long]$_.utc -le $dir.To })
        $vAnim = @($dir.VEvs | Where-Object { $_.event -eq 'nh' -and $_.who -eq 'own' -and $_.anim -match '^reaction' -and $_.react -eq '1' -and [long]$_.utc -ge $dir.From -and [long]$_.utc -le $dir.To })
        $vProt = @($dir.VEvs | Where-Object { $_.event -eq 'nh' -and $_.who -eq 'own' -and $_.protected -eq '1' -and [long]$_.utc -ge $dir.From -and [long]$_.utc -le $dir.To })
        $wAnim = @($dir.WEvs | Where-Object { $_.event -eq 'nh' -and $_.who -eq 'partner' -and $_.anim -match '^reaction' -and [long]$_.utc -ge $dir.From -and [long]$_.utc -le $dir.To })
        $wShown = @($dir.WEvs | Where-Object { $_.event -eq 'hshown' -and $_.dropped -eq '-' -and [long]$_.utc -ge $dir.From -and [long]$_.utc -le $dir.To })
        $wOwnHits = @($dir.WEvs | Where-Object { $_.event -eq 'nhit' -and $_.who -eq 'own' -and $_.calls -match 'damage:' -and [long]$_.utc -ge $dir.From -and [long]$_.utc -le $dir.To })

        if ($vHits.Count -lt 1) { $fail.Add("hurt-$v-hit: $v took no enemy damage in its hurt window") }
        if ($vAnim.Count -lt 1) { $fail.Add("hurt-$v-own-anim: $v did not play its own hurt animation") }
        if ($vProt.Count -lt 1) { $fail.Add("hurt-$v-prot: $v did not enter brief post-hit invulnerability (protected=1)") }
        if ($wAnim.Count -lt 1) { $fail.Add("hurt-$v-partner-anim: $w did not show $v's hurt animation (partner anim=reaction*)") }
        if ($wShown.Count -lt 1) { $fail.Add("hurt-$v-shown: $w did not show $v's hurt flash/popup (hshown dropped=-)") }
        if ($wOwnHits.Count -gt 0) { $fail.Add("hurt-$v-watcher-hit: bystander $w took $($wOwnHits.Count) damage while testing $v's hurt") }
        $counts["${v}Hits"] = $vHits.Count; $counts["${v}SeenBy${w}"] = $wAnim.Count
    }

    $notes.Add("P1Hits=$($counts.P1Hits) P1AnimOnP2=$($counts.P1SeenByP2) P2Hits=$($counts.P2Hits) P2AnimOnP1=$($counts.P2SeenByP1)")
    [pscustomobject]@{ Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes); Counts = $counts }
}

# ---- Altered-copy negative controls (every rule must refuse an altered copy) ----
function Test-ReactionControls {
    param([string]$Part, [hashtable]$Records, [hashtable]$Params)
    $out = [Collections.Generic.List[object]]::new()
    function Clone-Recs($r) { @{ server = @($r.server); P1 = @($r.P1); P2 = @($r.P2) } }
    function Run-Check($recs) {
        switch ($Part) {
            'interrupt' { Test-ReactionInterrupt -Records $recs -WindowStart ($Params.WindowStart ?? 0) }
            'noflinch'  { Test-ReactionNoFlinch  -Records $recs -FrontEndUtc $Params.FrontEndUtc -BackStartUtc $Params.BackStartUtc -ArmoredGen $Params.ArmoredGen }
            'invul'     { Test-ReactionInvul     -Records $recs -InvulStartUtc $Params.InvulStartUtc -InvulSyncedUtc ($Params.InvulSyncedUtc ?? $Params.InvulStartUtc) -InvulEndUtc $Params.InvulEndUtc -TargetGen $Params.TargetGen }
            'stun'      { Test-ReactionStun      -Records $recs -TargetGen $Params.TargetGen }
            'hurt'      { Test-ReactionHurt      -Records $recs -P1WindowEndUtc $Params.P1WindowEndUtc -P2WindowStartUtc $Params.P2WindowStartUtc }
        }
    }
    function Try-Ctrl([string]$name, [string]$wantPattern, [scriptblock]$mutate) {
        $c = Clone-Recs $Records
        & $mutate $c
        $res = Run-Check $c
        $hit = @($res.Failures | Where-Object { $_ -match $wantPattern })
        $out.Add([pscustomobject]@{ Name = "$Part`: $name"; Refused = (!$res.Passed -and $hit.Count -gt 0); Why = ($res.Failures -join '; ') })
    }

    if ($Part -eq 'interrupt') {
        Try-Ctrl 'P2 missing cli-react' 'cli-missing:' { param($c) $c.P2 = @($c.P2 | Where-Object { $_ -notmatch ' event=cli-react ' }) }
        Try-Ctrl 'P1 missing ai-reaction' 'anim-missing:' { param($c) $c.P1 = @($c.P1 | Where-Object { $_ -notmatch ' event=ai-reaction ' }) }
        Try-Ctrl 'unauthorized P2 reaction' 'unauthorized:' { param($c) $c.P2 = @($c.P2) + @("utc=9999999999999 frame=99999 seq=99999 role=P2 event=ai-reaction at=x h=99.1 gen=FAKE_99 part=begin dead=0 ground=1 x=1.00 y=0.00") }
        Try-Ctrl 'flipped P2 knockback direction' 'kb-dir:' { param($c)
            $c.P2 = @($c.P2 | ForEach-Object {
                if ($_ -match ' event=ai-reaction .* part=end .* x=([-\d.]+)') {
                    $nx = (-[double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) - 10.0).ToString('F2', [Globalization.CultureInfo]::InvariantCulture)
                    $_ -replace ' x=[-\d.]+', " x=$nx"
                } else { $_ }
            })
        }
        Try-Ctrl 'no P2 interruption' 'p2-interrupt:' { param($c) $c.server = @($c.server | ForEach-Object { if ($_ -match ' event=srv-react .* player=2 ') { $_ -replace ' interrupted=1', ' interrupted=0' } else { $_ } }) }
        Try-Ctrl 'P2 skill not cancelled on interrupt' 'interrupt-client:' { param($c) $c.P2 = @($c.P2 | Where-Object { $_ -notmatch ' event=ai-action .* skill=- ' }) }
        Try-Ctrl 'server Blow exited early' 'react-dur:|blow-dur:' { param($c)
            $bt = 0L
            $c.server = @($c.server | ForEach-Object {
                if ($_ -match ' event=srv-react .* pt=Blow ' -and $_ -match 'utc=(\d+)') { $bt = [long]$Matches[1]; $_ }
                elseif ($bt -gt 0 -and $_ -match ' event=ai-reaction .* part=end ' -and $_ -match 'utc=(\d+)' -and ([long]$Matches[1] - $bt) -lt 1500) {
                    $newT = $bt + 4; $bt = 0L
                    $_ -replace 'utc=\d+', "utc=$newT"
                } else { $_ }
            })
        }
        Try-Ctrl 'P2 Blow knockback missing' 'blow-kb:' { param($c)
            $bx = $null
            $c.P2 = @($c.P2 | ForEach-Object {
                if ($_ -match ' event=ai-reaction .* part=begin .* x=([-\d.]+)') { $bx = $Matches[1]; $_ }
                elseif ($bx -ne $null -and $_ -match ' event=ai-reaction .* part=end ') {
                    $outLine = $_ -replace ' x=[-\d.]+', " x=$bx"
                    $bx = $null; $outLine
                } else { $_ }
            })
        }
        Try-Ctrl 'P1 Blow ended airborne' 'kb-ydrift:|kb-ground:' { param($c)
            $c.P1 = @($c.P1 | ForEach-Object {
                if ($_ -match ' event=ai-reaction .* part=end ') {
                    ($_ -replace ' ground=1', ' ground=0') -replace ' y=[-\d.]+', ' y=0.47'
                } else { $_ }
            })
        }
    } elseif ($Part -eq 'noflinch') {
        Try-Ctrl 'client reacted on front hit' 'noflinch-unauthorized:' { param($c)
            $t = [long]$Params.FrontEndUtc - 500
            $c.P1 = @($c.P1) + @("utc=$t frame=100 seq=99999 role=P1 event=ai-reaction at=x h=1.1 gen=$($Params.ArmoredGen) part=begin dead=0 ground=1 x=0.00 y=0.00")
        }
        Try-Ctrl 'server reacted on front hit' 'noflinch-srv-reacted:' { param($c)
            $t = [long]$Params.FrontEndUtc - 500
            $c.server = @($c.server) + @("utc=$t frame=100 seq=99999 role=server event=srv-react at=x player=1 gen=$($Params.ArmoredGen) kind=1 react=r1 interrupted=0 x=0.00 y=0.00")
        }
        Try-Ctrl 'Treacherous Gloves back attack did not force reaction' 'gloves-srv:' { param($c)
            $c.server = @($c.server | Where-Object { !($_ -match ' event=srv-react .* kind=1 ' -and [long]([regex]::Match($_, 'utc=(\d+)').Groups[1].Value) -ge $Params.BackStartUtc) })
        }
        Try-Ctrl 'P2 missed Treacherous Gloves forced reaction' 'gloves-client:' { param($c)
            $c.P2 = @($c.P2 | Where-Object { !($_ -match ' event=cli-react ' -and [long]([regex]::Match($_, 'utc=(\d+)').Groups[1].Value) -ge $Params.BackStartUtc) })
        }
    } elseif ($Part -eq 'invul') {
        Try-Ctrl 'damage accepted during invul' 'invul-leaked:' { param($c)
            $t = [long](($Params.InvulStartUtc + $Params.InvulEndUtc) / 2)
            $c.server = @($c.server) + @("utc=$t frame=100 seq=99999 role=server event=verdict at=x player=1 refused=- type=hit counter=999 gen=$($Params.TargetGen) amount=10")
        }
        Try-Ctrl 'client reacted during invul' 'invul-react:' { param($c)
            $t = [long](($Params.InvulStartUtc + $Params.InvulEndUtc) / 2)
            $c.P1 = @($c.P1) + @("utc=$t frame=100 seq=99999 role=P1 event=ai-reaction at=x h=1.1 gen=$($Params.TargetGen) part=begin dead=0 ground=1 x=0.00 y=0.00")
        }
        Try-Ctrl 'no refusal recorded during invul' 'invul-refuse:' { param($c)
            $c.server = @($c.server | Where-Object { $_ -notmatch 'refused=enemy_is_invulnerable' })
        }
        Try-Ctrl 'P1 showed damage popup during invul' 'invul-popup:' { param($c)
            $t = [long]((([long]($Params.InvulSyncedUtc ?? $Params.InvulStartUtc)) + $Params.InvulEndUtc) / 2)
            $c.P1 = @($c.P1) + @("utc=$t frame=100 seq=99999 role=P1 event=popup at=x value=9 view=Damage")
        }
        Try-Ctrl 'P1 lowered enemy HP locally during invul' 'invul-local-dmg:' { param($c)
            $t = [long]((([long]($Params.InvulSyncedUtc ?? $Params.InvulStartUtc)) + $Params.InvulEndUtc) / 2)
            $c.P1 = @($c.P1) + @("utc=$t frame=100 seq=99999 role=P1 event=impact at=x h=25.1 gen=$($Params.TargetGen) dmgcalls=1 hpBefore=29948 hpAfter=29939")
        }
    } elseif ($Part -eq 'stun') {
        Try-Ctrl 'P2 missed stun begin' 'stun-client-begin:' { param($c) $c.P2 = @($c.P2 | Where-Object { $_ -notmatch ' event=ai-stun .* part=begin ' }) }
        Try-Ctrl 'P1 missed stun end' 'stun-client-end:' { param($c) $c.P1 = @($c.P1 | Where-Object { $_ -notmatch ' event=ai-stun .* part=end ' }) }
        Try-Ctrl 'server attacked while stunned' 'stun-attack:' { param($c)
            $sb = @($c.server | Where-Object { $_ -match ' event=ai-stun .* part=begin ' } | Select-Object -First 1)
            if ($sb.Count) {
                $t = [long]([regex]::Match($sb[0], 'utc=(\d+)').Groups[1].Value) + 250
                $g = [regex]::Match($sb[0], 'gen=(\S+)').Groups[1].Value
                $c.server = @($c.server) + @("utc=$t frame=100 seq=99999 role=server event=ai-action at=x h=1.1 gen=$g action=Skill:atk skill=sk_fake was=- wasskill=-")
            }
        }
    } elseif ($Part -eq 'hurt') {
        Try-Ctrl 'P2 missed P1 hurt animation' 'hurt-P1-partner-anim:' { param($c) $c.P2 = @($c.P2 | Where-Object { !($_ -match ' event=nh .* who=partner .* anim=reaction') }) }
        Try-Ctrl 'P1 missed P2 hurt animation' 'hurt-P2-partner-anim:' { param($c) $c.P1 = @($c.P1 | Where-Object { !($_ -match ' event=nh .* who=partner .* anim=reaction') }) }
        Try-Ctrl 'bystander also took damage' 'hurt-P1-watcher-hit:' { param($c)
            $t = [long]$Params.P1WindowEndUtc - 200
            $c.P2 = @($c.P2) + @("utc=$t frame=100 seq=99999 role=P2 event=nhit at=x who=own calls=damage:10@100")
        }
    }
    @($out)
}
