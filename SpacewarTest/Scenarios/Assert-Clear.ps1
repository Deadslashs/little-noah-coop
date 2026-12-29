# v0.5.2-b step 12 (D5, D9): offline checker and altered-copy negative controls for
# server-authoritative waves, kills, one-death/one-drop integrity, out-of-bounds enemy cleanup,
# room clears, door locks/unlocks, ClearHeal, distant Monster House switches, and unauthorized
# server room-change refusal.
# Dot-sourced; reads saved combat records and part state only.
if (!(Get-Command Compare-EnemyThree -ErrorAction SilentlyContinue)) { . "$PSScriptRoot\EnemyReplication.ps1" }

function ConvertFrom-ClearLine([string]$line) {
    $h = @{}
    foreach ($m in [regex]::Matches($line, '(?<=^| )([A-Za-z0-9_]+)=(\S*)')) { $h[$m.Groups[1].Value] = $m.Groups[2].Value }
    $h
}

function Get-ClearRoomEvents([string[]]$lines, [string]$room, [string]$event) {
    @($lines | Where-Object { (Get-Field $_ 'event') -ceq $event -and (Get-Field $_ 'at') -ceq $room })
}

function Test-ClearRoomPart {
    param(
        [hashtable]$Records,
        [hashtable]$Meta
    )
    $fail  = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()
    $room  = [string]$Meta.Room
    if (!$room) { $fail.Add('whole: no room named') }

    foreach ($w in 'server', 'P1', 'P2') {
        if (!@($Records[$w]).Count) { $fail.Add("whole: $w record is empty") }
    }

    # Map handle -> gen and gen -> spawn line per process in $room
    $spawns = @{}; $hToGen = @{}
    foreach ($w in 'server', 'P1', 'P2') {
        $spawns[$w] = @{}; $hToGen[$w] = @{}
        foreach ($l in Get-ClearRoomEvents $Records[$w] $room 'spawn') {
            if ((Get-Field $l 'side') -ne 'enemy') { continue }
            $g = Get-Field $l 'gen'; $h = Get-Field $l 'h'
            if (!$spawns[$w].ContainsKey($g)) { $spawns[$w][$g] = $l }
            if ($h -and $g -and $g -ne '-') { $hToGen[$w][$h] = $g }
        }
    }
    if (!$spawns.server.Count) { $fail.Add("whole: server spawned no enemy in $room") }

    # 1. Zero early spawn (0 ms strict)
    foreach ($w in 'P1', 'P2') {
        foreach ($g in $spawns[$w].Keys) {
            if (!$spawns.server.ContainsKey($g)) { $fail.Add("spawn-extra: $w spawned $g not on server"); continue }
            $dt = [long](Get-Field $spawns[$w][$g] 'utc') - [long](Get-Field $spawns.server[$g] 'utc')
            if ($dt -lt 0) { $fail.Add("spawn-lead: $w spawned $g $(-$dt) ms before server") }
        }
    }

    # 2. Zero wave lead (0 ms strict on run, popped, end — NO own-switch exception!)
    # If a wave ID transitions back to 0 right after room arrival (stale previous-room EnemyGenerator data),
    # clear the stale timestamp so only the current room's real activation is judged.
    $srvWaveAt = @{ run = @{}; popped = @{}; end = @{} }
    foreach ($l in Get-ClearRoomEvents $Records.server $room 'wave') {
        $id = Get-Field $l 'id'; $u = [long](Get-Field $l 'utc')
        foreach ($flag in 'run', 'popped', 'end') {
            $v = Get-Field $l $flag
            if ($v -eq '0') { $srvWaveAt[$flag].Remove($id) }
            elseif ($v -eq '1' -and !$srvWaveAt[$flag].ContainsKey($id)) { $srvWaveAt[$flag][$id] = $u }
        }
    }
    $minWaveDelay = [long]::MaxValue
    foreach ($w in 'P1', 'P2') {
        $seen = @{ run = @{}; popped = @{}; end = @{} }
        foreach ($l in Get-ClearRoomEvents $Records[$w] $room 'wave') {
            $id = Get-Field $l 'id'; $u = [long](Get-Field $l 'utc')
            foreach ($flag in 'run', 'popped', 'end') {
                $v = Get-Field $l $flag
                if ($v -eq '0') { $seen[$flag].Remove($id); continue }
                if ($v -ne '1' -or $seen[$flag].ContainsKey($id)) { continue }
                $seen[$flag][$id] = $u
                if (!$srvWaveAt[$flag].ContainsKey($id)) {
                    $fail.Add("wave-lead: $w set $id $flag=1 without server ever setting it")
                } else {
                    $dt = $u - $srvWaveAt[$flag][$id]
                    if ($dt -lt $minWaveDelay) { $minWaveDelay = $dt }
                    if ($dt -lt 0) { $fail.Add("wave-lead: $w set $id $flag=1 $(-$dt) ms before server") }
                }
            }
        }
    }

    if ($Meta.RequireMultiWave -and $srvWaveAt.run.Count -lt 2) {
        $fail.Add("multi-wave: expected >= 2 waves on server in $room, saw $($srvWaveAt.run.Count)")
    }

    # 3. Zero early clear event (0 ms strict) when regular fight room
    $clearDelay = @{}
    if ($Meta.CheckClearEvent) {
        $srvFirst = @(Get-ClearRoomEvents $Records.server $room 'spawn' | Where-Object { (Get-Field $_ 'side') -eq 'enemy' })[0]
        $srvFirstSeq = if ($srvFirst) { [long](Get-Field $srvFirst 'seq') } else { 0L }
        $srvClears = @(Get-ClearRoomEvents $Records.server $room 'clear' | Where-Object { [long](Get-Field $_ 'seq') -gt $srvFirstSeq })
        if (!$srvClears.Count) {
            $fail.Add("clear-missing: server recorded no clear event after spawn in $room")
        } else {
            $srvClearUtc = [long](Get-Field $srvClears[0] 'utc')
            foreach ($w in 'P1', 'P2') {
                $cFirst = @(Get-ClearRoomEvents $Records[$w] $room 'spawn' | Where-Object { (Get-Field $_ 'side') -eq 'enemy' })[0]
                $cFirstSeq = if ($cFirst) { [long](Get-Field $cFirst 'seq') } else { 0L }
                $cClears = @(Get-ClearRoomEvents $Records[$w] $room 'clear' | Where-Object { [long](Get-Field $_ 'seq') -gt $cFirstSeq })
                if (!$cClears.Count) {
                    $fail.Add("clear-missing: $w recorded no clear event after spawn in $room")
                } else {
                    $dt = [long](Get-Field $cClears[0] 'utc') - $srvClearUtc
                    $clearDelay[$w] = $dt
                    if ($dt -lt 0) { $fail.Add("clear-lead: $w cleared $room $(-$dt) ms before server") }
                }
            }
            # Every process's clear must also come at or after its own last death and deadeffect in the room.
            foreach ($w in 'server', 'P1', 'P2') {
                $wFirst = @(Get-ClearRoomEvents $Records[$w] $room 'spawn' | Where-Object { (Get-Field $_ 'side') -eq 'enemy' })[0]
                $wFirstSeq = if ($wFirst) { [long](Get-Field $wFirst 'seq') } else { 0L }
                $wClr = @(Get-ClearRoomEvents $Records[$w] $room 'clear' | Where-Object { [long](Get-Field $_ 'seq') -gt $wFirstSeq })[0]
                if (!$wClr) { continue }
                $wClrUtc = [long](Get-Field $wClr 'utc')
                foreach ($evKind in 'death', 'deadeffect') {
                    $evList = @(Get-ClearRoomEvents $Records[$w] $room $evKind)
                    foreach ($ev in $evList) {
                        $eu = [long](Get-Field $ev 'utc')
                        if ($wClrUtc -lt $eu) {
                            $fail.Add("clear-before-$evKind`: $w cleared $room $($eu - $wClrUtc) ms before $evKind (seq=$(Get-Field $ev 'seq'))")
                            break
                        }
                    }
                }
            }
        }
    }

    # 4. Death, deadeffect, and out-of-bounds removed counts per enemy
    $oobSet = @{}
    foreach ($g in @($Meta.OobGens | Where-Object { $_ })) { $oobSet[$g] = $true }
    $deathCount = @{}; $deadEffCount = @{}; $removedCount = @{}
    foreach ($w in 'server', 'P1', 'P2') {
        $deathCount[$w] = @{}; $deadEffCount[$w] = @{}; $removedCount[$w] = @{}
        foreach ($l in Get-ClearRoomEvents $Records[$w] $room 'death') {
            $h = Get-Field $l 'h'
            $g = if ($hToGen[$w].ContainsKey($h)) { $hToGen[$w][$h] } else { $h }
            $deathCount[$w][$g] = [int]($deathCount[$w][$g]) + 1
        }
        foreach ($l in Get-ClearRoomEvents $Records[$w] $room 'deadeffect') {
            $g = Get-Field $l 'gen'
            if (!$g -or $g -eq '-') { $h = Get-Field $l 'h'; $g = if ($hToGen[$w].ContainsKey($h)) { $hToGen[$w][$h] } else { $h } }
            $deadEffCount[$w][$g] = [int]($deadEffCount[$w][$g]) + 1
        }
        foreach ($l in Get-ClearRoomEvents $Records[$w] $room 'removed') {
            $h = Get-Field $l 'h'
            $g = if ($hToGen[$w].ContainsKey($h)) { $hToGen[$w][$h] } else { $h }
            $removedCount[$w][$g] = [int]($removedCount[$w][$g]) + 1
        }
    }

    $killedGens = @($spawns.server.Keys | Where-Object { !$oobSet.ContainsKey($_) })
    foreach ($g in $killedGens) {
        foreach ($w in 'server', 'P1', 'P2') {
            $dc = [int]($deathCount[$w][$g])
            $ec = [int]($deadEffCount[$w][$g])
            if ($dc -ne 1) { $fail.Add("death-count: $w recorded $dc death(s) for $g (expected 1)") }
            if ($ec -ne 1) { $fail.Add("deadeffect-count: $w recorded $ec deadeffect(s) for $g (expected 1)") }
        }
    }
    foreach ($g in $oobSet.Keys) {
        foreach ($w in 'server', 'P1', 'P2') {
            $dc = [int]($deathCount[$w][$g])
            $ec = [int]($deadEffCount[$w][$g])
            $rc = [int]($removedCount[$w][$g])
            if ($dc -gt 0) { $fail.Add("oob-death: $w recorded $dc death(s) for out-of-bounds enemy $g (expected 0)") }
            if ($ec -gt 0) { $fail.Add("oob-deadeffect: $w recorded $ec deadeffect(s) for out-of-bounds enemy $g (expected 0)") }
            if ($rc -lt 1) { $fail.Add("oob-removed: $w did not record removed for out-of-bounds enemy $g") }
        }
    }

    # 5. Zero living enemies in all 3 census reports at clear
    if ($Meta.ClearSample) {
        $cRes = Compare-EnemyThree -Records $Records -Sample ([string]$Meta.ClearSample) -Expect 'Clear'
        if ($cRes.Verdict -ne 'Match') {
            $fail.Add("clear-census: sample $($Meta.ClearSample) $($cRes.Verdict): $(@($cRes.Rejections + $cRes.Differences | Select-Object -First 3) -join '; ')")
        }
    } else {
        $fail.Add('clear-census: no clear census sample recorded')
    }

    # 6. Door locks during fight and unlocked matching doors after clear
    if ($Meta.DoorsDuring) {
        foreach ($w in 'server', 'P1', 'P2') {
            $d = $Meta.DoorsDuring[$w]
            if (!$d) { $fail.Add("doors-during: missing $w door state during fight"); continue }
            if ([int]$d.open -ne 0) { $fail.Add("doors-during: $w had $($d.open) open door(s) during active fight (expected 0)") }
        }
    }
    if ($Meta.DoorsAfter) {
        $ref = $Meta.DoorsAfter.server
        if (!$ref) {
            $fail.Add('doors-after: missing server door state after clear')
        } else {
            if ([int]$ref.cleared -ne 1) { $fail.Add("doors-after: server cleared=$($ref.cleared) (expected 1)") }
            if ([int]$ref.total -gt 0 -and [int]$ref.open -le 0) { $fail.Add("doors-after: server has $($ref.total) door(s) but open=$($ref.open) after clear") }
            foreach ($w in 'P1', 'P2') {
                $d = $Meta.DoorsAfter[$w]
                if (!$d) { $fail.Add("doors-after: missing $w door state after clear"); continue }
                if ([int]$d.cleared -ne 1) { $fail.Add("doors-after: $w cleared=$($d.cleared) (expected 1)") }
                if ([int]$d.open -ne [int]$ref.open -or [int]$d.closed -ne [int]$ref.closed -or [int]$d.total -ne [int]$ref.total -or [string]$d.active -cne [string]$ref.active) {
                    $fail.Add("doors-after: $w doors (open=$($d.open) closed=$($d.closed) total=$($d.total) active=$($d.active)) disagreed with server (open=$($ref.open) closed=$($ref.closed) total=$($ref.total) active=$($ref.active))")
                }
            }
        }
    }

    # 7. Last killer check
    $srvKills = @(Get-ClearRoomEvents $Records.server $room 'verdict' | Where-Object { (Get-Field $_ 'type') -eq 'hit' -and (Get-Field $_ 'refused') -eq '-' -and (Get-Field $_ 'after') -eq '0' })
    if ($Meta.LastKillerSlot) {
        if (!$srvKills.Count) {
            $fail.Add("last-killer: server recorded no accepted killing hit in $room")
        } else {
            $last = $srvKills[-1]
            $whoSlot = Get-Field $last 'player'
            if ($whoSlot -ne [string]$Meta.LastKillerSlot) {
                $fail.Add("last-killer: expected player=$($Meta.LastKillerSlot) for final kill in $room, saw player=$whoSlot on $(Get-Field $last 'gen')")
            }
        }
    }

    # 8. Simultaneous final blow & late hit check
    $refusedDead = @(Get-ClearRoomEvents $Records.server $room 'verdict' | Where-Object { (Get-Field $_ 'type') -eq 'hit' -and (Get-Field $_ 'refused') -eq 'enemy_not_alive' })
    if ($Meta.RequireSimulAndLate) {
        if ($refusedDead.Count -lt 1) {
            $fail.Add("simul-late: server refused 0 late/simultaneous hits with enemy_not_alive in $room")
        }
        $byGen = @($srvKills | Group-Object { Get-Field $_ 'gen' } | Where-Object Count -gt 1)
        if ($byGen.Count) {
            $fail.Add("simul-late: server accepted >1 killing hit on same enemy ($($byGen[0].Name): $($byGen[0].Count) hits)")
        }
    }

    # 9. ClearHeal (Serenity Bandage) check
    if ($Meta.CheckClearHeal) {
        foreach ($w in 'P1', 'P2') {
            $b = [int]$Meta.ClearHeal[$w].Before; $a = [int]$Meta.ClearHeal[$w].After
            if ($a -le $b) { $fail.Add("clear-heal: $w HP did not increase on room clear (before=$b after=$a)") }
        }
    }

    # 10. Monster House switch & idle server Noah check
    if ($Meta.CheckSwitch) {
        if (!$srvWaveAt.run.ContainsKey('wav_mns')) { $fail.Add("mh-wave: server never ran wav_mns in $room") }
        if ($Meta.IdleBlockedDelta -lt 1) { $fail.Add("idle-noah: idle server Noah switch attempt was not blocked (delta=$($Meta.IdleBlockedDelta))") }
        if ($Meta.DoorsAfter) {
            foreach ($w in 'server', 'P1', 'P2') {
                $sw = [string]$Meta.DoorsAfter[$w].switches
                if ($sw -notmatch ':1') { $fail.Add("mh-switch: $w did not show activated switch after MH ($sw)") }
            }
        }
    }

    $minWaveStr = if ($minWaveDelay -eq [long]::MaxValue) { '-' } else { "${minWaveDelay}ms" }
    $notes.Add("room=$room spawned=$($spawns.server.Count) killed=$($killedGens.Count) oob=$($oobSet.Count) waves=$($srvWaveAt.run.Count) minWaveDelay=$minWaveStr clearDelay=(P1=$($clearDelay.P1)ms,P2=$($clearDelay.P2)ms) refusedDead=$($refusedDead.Count)")
    [pscustomobject]@{
        Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes)
        Counts = [ordered]@{ spawned = $spawns.server.Count; killed = $killedGens.Count; oob = $oobSet.Count; waves = $srvWaveAt.run.Count; refusedDead = $refusedDead.Count }
    }
}

function Test-ClearDoorGuard {
    param([hashtable]$Records, [hashtable]$Meta)
    $fail  = [Collections.Generic.List[string]]::new()
    $notes = [Collections.Generic.List[string]]::new()

    $refusedExits = @($Records.server | Where-Object { (Get-Field $_ 'event') -eq 'exit' -and (Get-Field $_ 'type') -eq 'MapJump' -and (Get-Field $_ 'refused') -eq '1' -and [long](Get-Field $_ 'utc') -ge [long]$Meta.WindowStart })
    if ($refusedExits.Count -lt 1) { $fail.Add('door-exit-refused: server combat log had no refused MapJump exit during faildoor') }
    if ([int]$Meta.RefusedAfter -le [int]$Meta.RefusedBefore) {
        $fail.Add("door-counter: ServerNoah.RoomMovesRefused did not increment ($($Meta.RefusedBefore) -> $($Meta.RefusedAfter))")
    }
    if (!$Meta.ServerLogMatched) { $fail.Add('door-log: server log did not record refused unauthorized room change') }
    foreach ($w in 'server', 'P1', 'P2') {
        if ([string]$Meta.RoomBefore[$w] -cne [string]$Meta.RoomAfter[$w]) {
            $fail.Add("door-stayed: $w changed room during faildoor ($($Meta.RoomBefore[$w]) -> $($Meta.RoomAfter[$w]))")
        }
    }
    if (!$Meta.AuthorizedMoved) { $fail.Add('door-authorized: subsequent authorized room move did not move all three processes cleanly') }

    $notes.Add("refusedExits=$($refusedExits.Count) roomMovesRefused=$($Meta.RefusedBefore)->$($Meta.RefusedAfter) stayedRoom=$($Meta.RoomAfter.server) authorizedMoved=$($Meta.AuthorizedMoved)")
    [pscustomobject]@{
        Passed = ($fail.Count -eq 0); Failures = @($fail); Notes = @($notes)
        Counts = [ordered]@{ refusedExits = $refusedExits.Count; refusedDelta = ([int]$Meta.RefusedAfter - [int]$Meta.RefusedBefore) }
    }
}

function Test-ClearControls {
    param([string]$Part, [hashtable]$Records, [hashtable]$Meta)
    $out = [Collections.Generic.List[object]]::new()
    function Clone-Recs($r) { @{ server = @($r.server); P1 = @($r.P1); P2 = @($r.P2) } }
    function Clone-Meta($m) { ($m | ConvertTo-Json -Depth 8) | ConvertFrom-Json -AsHashtable }
    function Try-Ctrl([string]$name, [string]$want, [scriptblock]$mutate) {
        $c = Clone-Recs $Records
        $m = Clone-Meta $Meta
        & $mutate $c $m
        $res = if ($Part -eq 'doorguard') { Test-ClearDoorGuard -Records $c -Meta $m } else { Test-ClearRoomPart -Records $c -Meta $m }
        $hit = @($res.Failures | Where-Object { $_ -match $want })
        $out.Add([pscustomobject]@{ Name = "$Part`: $name"; Refused = (!$res.Passed -and $hit.Count -gt 0); Why = ($res.Failures -join '; ') })
    }

    if ($Part -eq 'waves-p1') {
        Try-Ctrl 'P1 wave run 1 ms before server' 'wave-lead:' { param($c, $m)
            $srvW = @(Get-ClearRoomEvents $c.server $m.Room 'wave' | Where-Object { (Get-Field $_ 'run') -eq '1' })[0]
            $id = Get-Field $srvW 'id'; $u = [long](Get-Field $srvW 'utc') - 1
            $c.P1 = @($c.P1 | ForEach-Object { if ((Get-Field $_ 'event') -eq 'wave' -and (Get-Field $_ 'at') -ceq $m.Room -and (Get-Field $_ 'id') -ceq $id -and (Get-Field $_ 'run') -eq '1') { $_ -replace 'utc=\d+', "utc=$u" } else { $_ } })
        }
        Try-Ctrl 'P2 wave popped 1 ms before server' 'wave-lead:' { param($c, $m)
            $srvW = @(Get-ClearRoomEvents $c.server $m.Room 'wave' | Where-Object { (Get-Field $_ 'popped') -eq '1' })[0]
            $id = Get-Field $srvW 'id'; $u = [long](Get-Field $srvW 'utc') - 1
            $c.P2 = @($c.P2 | ForEach-Object { if ((Get-Field $_ 'event') -eq 'wave' -and (Get-Field $_ 'at') -ceq $m.Room -and (Get-Field $_ 'id') -ceq $id -and (Get-Field $_ 'popped') -eq '1') { $_ -replace 'utc=\d+', "utc=$u" } else { $_ } })
        }
        Try-Ctrl 'P1 cleared room 1 ms before server' 'clear-lead:' { param($c, $m)
            $srvC = @(Get-ClearRoomEvents $c.server $m.Room 'clear')[-1]
            $u = [long](Get-Field $srvC 'utc') - 1
            $c.P1 = @($c.P1 | ForEach-Object { if ((Get-Field $_ 'event') -eq 'clear' -and (Get-Field $_ 'at') -ceq $m.Room) { $_ -replace 'utc=\d+', "utc=$u" } else { $_ } })
        }
        Try-Ctrl 'P1 cleared room before last local death' 'clear-before-death:' { param($c, $m)
            $lastD = @(Get-ClearRoomEvents $c.P1 $m.Room 'death')[-1]
            $u = [long](Get-Field $lastD 'utc') + 500
            $c.P1 = @($c.P1 | ForEach-Object { if ($_ -ceq $lastD) { $_ -replace 'utc=\d+', "utc=$u" } else { $_ } })
        }
        Try-Ctrl 'P2 fired double deadeffect (double drops)' 'deadeffect-count:' { param($c, $m)
            $de = @(Get-ClearRoomEvents $c.P2 $m.Room 'deadeffect')[0]
            $c.P2 = @($c.P2) + @($de)
        }
        Try-Ctrl 'P1 missing deadeffect' 'deadeffect-count:' { param($c, $m)
            $de = @(Get-ClearRoomEvents $c.P1 $m.Room 'deadeffect')[0]
            $c.P1 = @($c.P1 | Where-Object { $_ -cne $de })
        }
        Try-Ctrl 'P2 clear census still has living enemy' 'clear-census:' { param($c, $m)
            $outLines = [Collections.Generic.List[string]]::new()
            foreach ($l in $c.P2) {
                if ((Get-Field $l 'event') -eq 'census' -and (Get-Field $l 'sample') -ceq $m.ClearSample -and (Get-Field $l 'part') -eq 'end') {
                    $outLines.Add("utc=9999999999999 frame=99999 seq=99998 role=P2 event=census at=$($m.Room) sample=$($m.ClearSample) part=row gen=ge_fake wave=wv_fake position=pos_0001 chara=ChrRat0_E h=99.1 life=1 name=Pfb_ChrRat0_E hp=10 max=20 alive=1")
                    $outLines.Add(($l -replace 'rows=0', 'rows=1'))
                } else { $outLines.Add($l) }
            }
            $c.P2 = @($outLines)
        }
        Try-Ctrl 'P1 door unlocked during fight' 'doors-during:' { param($c, $m) $m.DoorsDuring.P1.open = 1 }
        Try-Ctrl 'P2 doors mismatch after clear' 'doors-after:' { param($c, $m) $m.DoorsAfter.P2.open = ([int]$m.DoorsAfter.server.open + 1) }
        Try-Ctrl 'late/simultaneous hit not refused' 'simul-late:' { param($c, $m)
            $c.server = @($c.server | Where-Object { $_ -notmatch ' refused=enemy_not_alive ' })
        }
        Try-Ctrl 'P2 ClearHeal did not heal' 'clear-heal:' { param($c, $m) $m.ClearHeal.P2.After = $m.ClearHeal.P2.Before }
    } elseif ($Part -eq 'oob-p2') {
        Try-Ctrl 'OOB enemy fired deadeffect on P1' 'oob-deadeffect:' { param($c, $m)
            $g = @($m.OobGens)[0]
            $c.P1 = @($c.P1) + @("utc=9999999999999 frame=999 seq=99999 role=P1 event=deadeffect at=$($m.Room) h=99.1 gen=$g name=OobEnemy")
        }
        Try-Ctrl 'OOB enemy recorded death on server' 'oob-death:' { param($c, $m)
            $g = @($m.OobGens)[0]
            $sp = @(Get-ClearRoomEvents $c.server $m.Room 'spawn' | Where-Object { (Get-Field $_ 'gen') -ceq $g })[0]
            $h = Get-Field $sp 'h'
            $c.server = @($c.server) + @("utc=9999999999999 frame=999 seq=99999 role=server event=death at=$($m.Room) h=$h name=OobEnemy killer=- killerName=- killerType=- hp=0 origin=natural")
        }
        Try-Ctrl 'OOB enemy missing removed on P2' 'oob-removed:' { param($c, $m)
            $c.P2 = @($c.P2 | Where-Object { (Get-Field $_ 'event') -ne 'removed' })
        }
        Try-Ctrl 'final kill attributed to P1 instead of P2' 'last-killer:' { param($c, $m)
            $c.server = @($c.server | ForEach-Object { if ((Get-Field $_ 'event') -eq 'verdict' -and (Get-Field $_ 'after') -eq '0') { $_ -replace ' player=2 ', ' player=1 ' } else { $_ } })
        }
    } elseif ($Part -like 'mh*') {
        Try-Ctrl 'P1 wav_mns started 1 ms before server' 'wave-lead:' { param($c, $m)
            $srvW = @(Get-ClearRoomEvents $c.server $m.Room 'wave' | Where-Object { (Get-Field $_ 'id') -eq 'wav_mns' -and (Get-Field $_ 'run') -eq '1' })[0]
            $u = [long](Get-Field $srvW 'utc') - 1
            $c.P1 = @($c.P1 | ForEach-Object { if ((Get-Field $_ 'event') -eq 'wave' -and (Get-Field $_ 'at') -ceq $m.Room -and (Get-Field $_ 'id') -eq 'wav_mns' -and (Get-Field $_ 'run') -eq '1') { $_ -replace 'utc=\d+', "utc=$u" } else { $_ } })
        }
        Try-Ctrl 'P2 wav_mns popped 1 ms before server' 'wave-lead:' { param($c, $m)
            $srvW = @(Get-ClearRoomEvents $c.server $m.Room 'wave' | Where-Object { (Get-Field $_ 'id') -eq 'wav_mns' -and (Get-Field $_ 'popped') -eq '1' })[0]
            $u = [long](Get-Field $srvW 'utc') - 1
            $c.P2 = @($c.P2 | ForEach-Object { if ((Get-Field $_ 'event') -eq 'wave' -and (Get-Field $_ 'at') -ceq $m.Room -and (Get-Field $_ 'id') -eq 'wav_mns' -and (Get-Field $_ 'popped') -eq '1') { $_ -replace 'utc=\d+', "utc=$u" } else { $_ } })
        }
        Try-Ctrl 'P2 door unlocked during MH fight' 'doors-during:' { param($c, $m) $m.DoorsDuring.P2.open = 1 }
        Try-Ctrl 'idle server Noah not blocked' 'idle-noah:' { param($c, $m) $m.IdleBlockedDelta = 0 }
    } elseif ($Part -eq 'doorguard') {
        Try-Ctrl 'unauthorized MapJump not refused' 'door-exit-refused:' { param($c, $m)
            $c.server = @($c.server | ForEach-Object { if ((Get-Field $_ 'event') -eq 'exit') { $_ -replace ' refused=1 ', ' refused=0 ' } else { $_ } })
        }
        Try-Ctrl 'roomMovesRefused did not increment' 'door-counter:' { param($c, $m) $m.RefusedAfter = $m.RefusedBefore }
        Try-Ctrl 'server changed room during faildoor' 'door-stayed:' { param($c, $m) $m.RoomAfter.server = 'stg_0101_n/other/99' }
        Try-Ctrl 'authorized room move failed' 'door-authorized:' { param($c, $m) $m.AuthorizedMoved = $false }
    }
    return $out
}
