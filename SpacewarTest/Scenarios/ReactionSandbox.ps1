# Case n of the Sandbox part (the body of its Invoke-CaseN): v0.5.2-b step 11 (D9), match flinches and knockback.
# Parts, by NOAH_REACT_PARTS (all when empty):
#   interrupt  P1 and P2 interrupt an attacking enemy and knock it back; all 3 processes match reaction, interruption and knockback with 0 unauthorized reactions
#   noflinch   Armored enemy takes front hits with 0 reactions anywhere; equipping Treacherous Gloves (ForceReaction) and back-attacking forces a reaction in all 3
#   invul      Brief enemy invincibility (SetNoHitInterval) refuses damage and plays 0 reactions anywhere; resumes cleanly after expiry
#   stun       Native Stun from a player's attack applies and clears in lockstep on server, P1 and P2 with 0 attacks while stunned
#   hurt       Enemy strikes P1 (P2 sees P1's hurt animation, damage once in P1) then P2 (P1 sees P2's hurt animation, damage once in P2)
. "$PSScriptRoot\Assert-Reaction.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'interrupt', 'noflinch', 'invul', 'stun', 'hurt' })
Step "==== case n: hit reactions, knockback, stun and hurt ($($parts -join ', ')) ===="
Clear-Drivers
$observed.reactions = [ordered]@{}
$inv = [Globalization.CultureInfo]::InvariantCulture
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }

function Lines-Of([string]$who, [string]$pattern) { @(Read-Combat $drivers[$who] $pattern) }
function Settle([int]$ms = 1200) { Start-Sleep -Milliseconds $ms; & $global:NoahGuard }
function Now-Utc { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
function Enemies-Of([string]$who) {
    $had = @(Traced-Of $who '^dev: ai enemy').Count
    [void](Dev $who 'ai list')
    @(@(Traced-Of $who '^dev: ai enemy') | Select-Object -Skip $had)
}
function Move-Room([string]$map) {
    Mark 'P1', 'P2' 'travel'
    $from = Room 'server'
    $r = Dev 'server' "room $map"; Check "n: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "n: $w follows into $room" $came "$room; it is in $(Room $w)" }
    Start-Sleep 4
}
function Put([string]$gen, [double]$x) { foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w ("hit move $gen {0} 0.02" -f $x.ToString('F2', $inv))) } }
function Beside([string]$who, [string]$gen, [double]$dx) {
    $line = @(Enemies-Of $who | Where-Object { $_ -match " gen=$gen " })[-1]
    if (!$line) { Check "n: $who has $gen" $false 'not in its list'; return $false }
    $r = Dev $who ("ai near {0} {1}" -f (Value $line 'h'), $dx.ToString('F2', $inv))
    Step "n: $who beside $gen`: $r"
    return ($r -match '^dev: done')
}
function Handle-Of([string]$who, [string]$gen) {
    $line = @(Enemies-Of $who | Where-Object { $_ -match " gen=$gen " })[-1]
    if ($line) { Value $line 'h' } else { $null }
}
function Swing([string]$who, [int]$way) { Send-Driver $who "seq $way 0 60; 0 0 60; 0 0 80 X; 0 0 180" }
function New-Records {
    foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); [void](Dev $w 'ai on'); [void](Dev $w 'hit on'); [void](Dev $w 'dmg on') }
}
function Spawn-One([string]$charaId, [int]$hp = 30000) {
    [void](Dev 'server' 'freeze off')
    $next = [int]([regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value)
    foreach ($w in 'P1', 'P2') { [void](Dev $w "register $charaId $next") }
    $r = Dev 'server' "spawn $charaId 1" 30
    Check "n: server spawns $charaId" ($r -match '^dev: (done|started)') $r
    Settle 4500
    foreach ($w in $all) { [void](Dev $w "hit tough $hp") }
    Settle 1500
    return ('dev_{0:D4}' -f $next)
}
function Judge-Part([string]$tag, [object]$res, [hashtable]$recs, [hashtable]$ctrlParams) {
    Keep-Records "n-$tag"
    Step "n: $tag counted $($res.Counts | ConvertTo-Json -Compress)"
    foreach ($n in $res.Notes) { Step "n: $tag MEASURE $n" }
    $observed.reactions[$tag] = [ordered]@{ passed = $res.Passed; counts = $res.Counts; notes = @($res.Notes); failures = @($res.Failures) }
    Check "n: $tag`: all reaction acceptance rules hold" $res.Passed "$($res.Failures.Count) failures: $(@($res.Failures | Select-Object -First 4) -join '; ')"
    foreach ($c in Test-ReactionControls -Part $tag -Records $recs -Params $ctrlParams) {
        Check "n: $tag`: negative control refused ($($c.Name))" $c.Refused $c.Why
    }
}

# Equip both players with starting Lilliputs on foot; keep alive during enemy reaction tests.
foreach ($w in 'P1', 'P2') {
    $hadEquip = @(Traced-Of $w '^Native local equipment \[ ').Count
    foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) {
        if (@(Traced-Of $w '^Native local equipment \[ ').Count -gt $hadEquip) { break }
        Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w
    }
    Check "n: $w takes starting Lilliputs on foot" (@(Traced-Of $w '^Native local equipment \[ ').Count -gt $hadEquip) "$(@(Traced-Of $w '^Native local equipment')[-1])"
    [void](Dev $w 'hit keep on')
}

# Move into platformless Stage 1 fight room with one high-HP flinchable rat.
if ((Room 'server') -notmatch 'ma_0101_C_02_01') { Move-Room 'ma_0101_C_02_01' }
[void](Dev 'server' 'freeze off')
$r = Dev 'server' 'thin 1'
$kept = @([regex]::Match($r, 'kept=(\S*)').Groups[1].Value -split ',' | Where-Object { $_ })
if ([regex]::Match($r, 'rats=(\d+)').Groups[1].Value -ne '1') { $ratGen = Spawn-One 'ChrRat0_E' 30000 } else { $ratGen = $kept[0]; foreach ($w in $all) { [void](Dev $w 'hit tough 30000') }; Settle 1500 }
Check 'n: room has one rat and is not cleared' ([bool]$ratGen) "rat=$ratGen $r"

# ---- Part 1: interrupt (P1 and P2 flinch, knockback, and attack interruption) ----
if ($parts -ccontains 'interrupt') {
    Step '== n: interrupt =='
    [void](Dev 'server' 'freeze off')
    Put $ratGen 0.0
    Beside 'P1' $ratGen -2.0; Beside 'P2' $ratGen 2.0
    Settle 1500
    New-Records
    $winStart = Now-Utc

    # Alternate P1 and P2 interrupting an attacking rat AND knocking back a standing rat in both directions.
    foreach ($trial in @(
        @{ Who = 'P1'; Mode = 'interrupt'; Side = 'left';  Slot = '1' },
        @{ Who = 'P2'; Mode = 'interrupt'; Side = 'right'; Slot = '2' },
        @{ Who = 'P1'; Mode = 'standing';  Side = 'left';  Slot = '1' },
        @{ Who = 'P2'; Mode = 'standing';  Side = 'right'; Slot = '2' }
    )) {
        $who = $trial.Who; $other = if ($who -eq 'P1') { 'P2' } else { 'P1' }
        $wantPat = if ($trial.Mode -eq 'interrupt') { " event=srv-react .* player=$($trial.Slot) .* interrupted=1 " } else { " event=srv-react .* player=$($trial.Slot) .* pt=Blow " }
        for ($try = 1; $try -le 3; $try++) {
            Put $ratGen 0.0
            $bDx = if ($trial.Side -eq 'left') { 6.0 } else { -6.0 }
            $aDx = if ($trial.Side -eq 'left') { -1.2 } else { 1.2 }
            Beside $other $ratGen $bDx
            Beside $who $ratGen $aDx
            Settle 800
            $h = Handle-Of $who $ratGen
            if ($h) {
                $beforeWant = @(Lines-Of 'server' $wantPat).Count
                $sr = Dev $who "ai swing $h $($trial.Mode) $($trial.Side)" 20
                Step "n: interrupt $who $($trial.Mode) $($trial.Side) (try $try) -> $sr"
                $endWait = (Get-Date).AddSeconds(18)
                $beforeSwing = @(Lines-Of $who ' event=ai-swing ').Count
                while ((Get-Date) -lt $endWait) {
                    $cur = @(Lines-Of $who ' event=ai-swing ')
                    if ($cur.Count -gt $beforeSwing) { break }
                    Start-Sleep -Milliseconds 300
                }
                Settle 2500
                if (@(Lines-Of 'server' $wantPat).Count -gt $beforeWant) { break }
            }
        }
    }

    $recs = @{}; foreach ($w in $all) { $recs[$w] = Lines-Of $w ' event=(srv-react|cli-react|ai-reaction|ai-action|verdict|impact|ai-swing|ai-react-drop) ' }
    $res = Test-ReactionInterrupt -Records $recs -WindowStart $winStart
    Judge-Part 'interrupt' $res $recs @{ WindowStart = $winStart }
    $Result.Add('n:interrupt')
}

# ---- Part 2: invul (brief enemy invincibility blocks local damage/popups + server refuses forged hits; resumes cleanly) ----
if ($parts -ccontains 'invul') {
    Step '== n: invul =='
    [void](Dev 'server' 'freeze off')
    [void](Dev 'server' 'ai hold on')
    Put $ratGen 0.0
    Beside 'P2' $ratGen 3.5
    Beside 'P1' $ratGen -1.1
    Settle 1000
    New-Records

    # Land one normal hit first so we have a real current-room combat hit packet k to forge against invul on the server.
    Swing 'P1' 1; Settle 900
    $forgeHit = @(Lines-Of 'P1' " event=sent .* forged=0 type=hit .* gen=$ratGen " | Where-Object { $_ -match ' attack=[1-9]' -and $_ -notmatch ' hit=0\.0 ' })[-1]
    $forgeK = if ($forgeHit) { Value $forgeHit 'k' } else { $null }

    $invulStart = Now-Utc
    $nhr = Dev 'server' "hit nohit $ratGen 4.0"
    Check "n: server sets native brief invincibility on $ratGen" ($nhr -match '^dev: done hit nohit .* nohit=1') $nhr
    # Allow Packet 26 bit 128 (Invulnerable) to reach P1 & P2 before natural swings.
    Settle 350
    $invulSynced = Now-Utc
    # P1 strikes twice during the 4.0 s invulnerability window: local client must show 0 damage and 0 damage popups.
    Swing 'P1' 1; Settle 800
    Swing 'P1' 1; Settle 800
    # Also send a forged combat hit packet directly to the server while invincible to prove server-side refusal too.
    if ($forgeK) {
        $fr1 = Dev 'P1' "hit forge $forgeK new impact=991"
        Step "n: invul forged hit during invul -> $fr1"
        Settle 400
    }
    $invulEnd = Now-Utc
    # Wait for native mNoHitInterval to expire naturally (total > 5.0 s since SetNoHitInterval 4.0), then strike again.
    Settle 3200
    Beside 'P1' $ratGen -1.1; Settle 400
    Swing 'P1' 1; Settle 1000
    Swing 'P1' 1; Settle 1200
    [void](Dev 'server' 'ai hold off')

    $recs = @{}; foreach ($w in $all) { $recs[$w] = Lines-Of $w ' event=(verdict|srv-react|cli-react|ai-reaction|impact|hit|popup) ' }
    $res = Test-ReactionInvul -Records $recs -InvulStartUtc $invulStart -InvulSyncedUtc $invulSynced -InvulEndUtc $invulEnd -TargetGen $ratGen
    Judge-Part 'invul' $res $recs @{ InvulStartUtc = $invulStart; InvulSyncedUtc = $invulSynced; InvulEndUtc = $invulEnd; TargetGen = $ratGen }
    $Result.Add('n:invul')
}

# ---- Part 4: stun (native Stun synced across server, P1 and P2) ----
if ($parts -ccontains 'stun') {
    Step '== n: stun =='
    $hadStun = @(Traced-Of 'server' '^dev: hit stun').Count
    [void](Dev 'server' 'hit stuns')
    $stunRows = @(@(Traced-Of 'server' '^dev: hit stun') | Select-Object -Skip $hadStun)
    Step "n: stun tables: $(@($stunRows | Select-Object -First 12) -join ' | ')"

    # Give P1 a lightning/stun-capable Lilliput (and/or electroshock accessory) to trigger native Stun.
    $hadAllies = @(Traced-Of 'P1' '^dev: hit ally ').Count
    [void](Dev 'P1' 'hit allies')
    $allyRows = @(@(Traced-Of 'P1' '^dev: hit ally ') | Select-Object -Skip $hadAllies)
    # Also check Thunder status-rate accessory.
    $hadTh = @(Traced-Of 'P1' '^dev: hit accessory ').Count
    [void](Dev 'P1' 'hit accessories StatusEffectRateThunder')
    $thIds = @(@(Traced-Of 'P1' '^dev: hit accessory ') | Select-Object -Skip $hadTh | ForEach-Object { Value $_ 'item' })
    if ($thIds.Count) {
        $tid = $thIds[-1]
        [void](Dev 'P1' "give accessory $tid"); Settle 1500; Wait-Play 'P1'
    }
    # Give a lightning Lilliput (e.g. sm_ChrPik0 / Thunder / Bma0 / whatever matches stun/thunder skill or default electro).
    $stunAlly = $null
    foreach ($ar in $allyRows) {
        if ($ar -match 'Thunder|Spark|Volt|Shock|Lightning|Pik|Rai|Elec') { $stunAlly = Value $ar 'id'; break }
    }
    if (!$stunAlly) { $stunAlly = 'sm_ChrBma0' }
    Step "n: giving P1 stun-capable ally $stunAlly (thunderAcc=$($thIds[-1]))"
    [void](Dev 'P1' "hit give $stunAlly" 30); Settle 2000; Wait-Play 'P1'

    [void](Dev 'server' 'freeze off')
    Put $ratGen 0.0
    Beside 'P2' $ratGen 3.0
    Beside 'P1' $ratGen -1.2
    Settle 1000
    New-Records

    # Attack continuously with fast combos until native Break/Stun (se_break, 100 accum) triggers and expires cleanly.
    $stunBegun = $false; $stunEnded = $false
    [void](Dev 'server' 'freeze on')
    Put $ratGen 0.0
    Beside 'P2' $ratGen 4.0
    Beside 'P1' $ratGen -1.0
    Settle 600
    for ($round = 0; $round -lt 18 -and !$stunBegun; $round++) {
        Beside 'P1' $ratGen -1.0; Settle 150
        Send-Driver 'P1' 'seq 1 0 40; 0 0 70 X; 0 0 140; 0 0 70 X; 0 0 140; 0 0 70 X; 0 0 200; 0 0 70 Y; 0 0 200'
        Settle 1000
        if (@(Lines-Of 'server' " event=ai-stun .* gen=$ratGen part=begin ").Count -gt 0) { $stunBegun = $true; break }
    }
    if ($stunBegun) {
        [void](Dev 'server' 'freeze off')
        # Stop attacking and wait for Stun to expire natively on all three processes (4 s native duration).
        $endWait = (Get-Date).AddSeconds(12)
        while ((Get-Date) -lt $endWait) {
            if (@(Lines-Of 'server' " event=ai-stun .* gen=$ratGen part=end ").Count -gt 0) { $stunEnded = $true; break }
            Start-Sleep -Milliseconds 300
        }
        Settle 1500
    }
    [void](Dev 'server' 'freeze off')
    Step "n: stun probe result begun=$stunBegun ended=$stunEnded"
    $recs = @{}; foreach ($w in $all) { $recs[$w] = Lines-Of $w ' event=(ai-stun|ai-action|srv-react|cli-react|impact|verdict) ' }
    $res = Test-ReactionStun -Records $recs -TargetGen $ratGen
    Judge-Part 'stun' $res $recs @{ TargetGen = $ratGen }
    $Result.Add('n:stun')
}

# ---- Part 5: hurt (both P1 hurt seen on P2 AND P2 hurt seen on P1) ----
if ($parts -ccontains 'hurt') {
    Step '== n: hurt =='
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit keep off'); [void](Dev $w 'ai heal') }
    [void](Dev 'server' 'freeze off')
    Put $ratGen 0.0
    Settle 1000
    New-Records

    # Sub-window 1: P1 stands beside enemy while P2 stands clear at dx=7.0 (avoiding door_3 at x=11.0); wait for enemy to strike P1.
    Beside 'P2' $ratGen 7.0
    Beside 'P1' $ratGen -0.8
    $end1 = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $end1) {
        if (@(Lines-Of 'P1' ' event=nhit .* who=own .* calls=damage:').Count -gt 0 -and @(Lines-Of 'P2' ' event=nh .* who=partner .* anim=reaction').Count -gt 0) { break }
        Start-Sleep -Milliseconds 300
    }
    Settle 1500
    $p1EndUtc = Now-Utc

    # Sub-window 2: P1 moves clear at dx=-7.0 (avoiding door_0 at x=-12.0) and P2 stands beside enemy; wait for enemy to strike P2.
    Beside 'P1' $ratGen -7.0
    Beside 'P2' $ratGen 0.8
    Settle 600
    $p2StartUtc = Now-Utc
    $end2 = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $end2) {
        $p2Hits = @(Lines-Of 'P2' ' event=nhit .* who=own .* calls=damage:' | Where-Object { [long](Value $_ 'utc') -ge $p2StartUtc })
        $p1Saw  = @(Lines-Of 'P1' ' event=nh .* who=partner .* anim=reaction' | Where-Object { [long](Value $_ 'utc') -ge $p2StartUtc })
        if ($p2Hits.Count -gt 0 -and $p1Saw.Count -gt 0) { break }
        Start-Sleep -Milliseconds 300
    }
    Settle 1500

    $recs = @{}; foreach ($w in $all) { $recs[$w] = Lines-Of $w ' event=(nh|nhit|hshown|hsent|hjudged) ' }
    $res = Test-ReactionHurt -Records $recs -P1WindowEndUtc $p1EndUtc -P2WindowStartUtc $p2StartUtc
    Judge-Part 'hurt' $res $recs @{ P1WindowEndUtc = $p1EndUtc; P2WindowStartUtc = $p2StartUtc }
    $Result.Add('n:hurt')
}

# ---- Part 5: noflinch (armored Lv4 enemy in ma_0101_C_02_01: front hits -> 0 reactions; Treacherous Gloves back attack -> forced reaction) ----
if ($parts -ccontains 'noflinch') {
    Step '== n: noflinch =='
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'hit keep on') }
    $hadAcc = @(Traced-Of 'P1' '^dev: hit accessory ').Count
    [void](Dev 'P1' 'hit accessories ForceReaction')
    $glovesIds = @(@(Traced-Of 'P1' '^dev: hit accessory ') | Select-Object -Skip $hadAcc | ForEach-Object { Value $_ 'item' })
    Check 'n: Treacherous Gloves found in ItemData' ($glovesIds.Count -gt 0) "$($glovesIds -join ',')"
    $glovesId = $glovesIds[0]

    $hadArm = @(Traced-Of 'server' '^dev: hit armor ').Count
    [void](Dev 'server' 'hit armors')
    $armRows = @(@(Traced-Of 'server' '^dev: hit armor ') | Select-Object -Skip $hadArm)
    $armorMap = @{}
    foreach ($ar in $armRows) {
        $cid = Value $ar 'chara'; $ap = Value $ar 'armor'
        if ($ap -and $ap -notin 'None', 'Lv1') { $armorMap[$cid] = $ap }
    }
    $armoredChara = if ($armorMap.ContainsKey('ChrBrw0_E')) { 'ChrBrw0_E' } else { @($armorMap.Keys | Select-Object -First 1)[0] }
    Step "n: selected armored enemy $armoredChara (armor=$($armorMap[$armoredChara])) from $($armorMap.Count) Lv2+ candidates"
    Check 'n: found a spawnable armored enemy (Lv2+) in shipped tables' ([bool]$armoredChara) "candidates=$($armorMap.Count)"

    if ($armoredChara -and $glovesId) {
        [void](Dev 'server' 'freeze off')
        [void](Dev 'server' 'ai hold off')
        Put $ratGen -18.0
        $armGen = Spawn-One $armoredChara 30000
        [void](Dev 'server' 'ai hold on')
        Put $armGen 0.0
        Settle 1500
        $srvEnemies = @(Enemies-Of 'server')
        $armLine = @($srvEnemies | Where-Object { $_ -match " gen=$armGen " } | Select-Object -First 1)
        Check "n: server spawned armored enemy $armoredChara ($armGen)" ([bool]$armLine) "enemies=$($srvEnemies.Count) gen=$armGen"
        if ($armLine) {
            New-Records
            # Phase A: Front hits WITHOUT Treacherous Gloves (P1 stands in front of where enemy faces, then P2).
            $armWay = Value $armLine[0] 'way'
            $frontDx = if ($armWay -eq 'Left') { -1.1 } else { 1.1 }
            $frontSwing = if ($armWay -eq 'Left') { 1 } else { -1 }
            Step "n: armored $armGen faces $armWay -> front dx=$frontDx swing=$frontSwing"
            [void](Beside 'P2' $armGen ($frontDx * 2.5))
            if (!(Beside 'P1' $armGen $frontDx)) { [void](Beside 'P1' $armGen ($frontDx * 0.8)) }
            Settle 600
            for ($i = 0; $i -lt 3; $i++) { Swing 'P1' $frontSwing; Settle 900 }
            [void](Beside 'P1' $armGen ($frontDx * 2.5))
            if (!(Beside 'P2' $armGen $frontDx)) { [void](Beside 'P2' $armGen ($frontDx * 0.8)) }
            Settle 600
            for ($i = 0; $i -lt 2; $i++) { Swing 'P2' $frontSwing; Settle 900 }
            Settle 1000
            $frontEndUtc = Now-Utc

            # Phase B: Give P1 Treacherous Gloves and attack the SAME armored enemy from BEHIND.
            $gr = Dev 'P1' "give accessory $glovesId"
            Check "n: P1 equips Treacherous Gloves ($glovesId)" ($gr -match '^dev: (done|started)') $gr
            Settle 2000; Wait-Play 'P1'
            $backStartUtc = Now-Utc
            $armLine = @(Enemies-Of 'server' | Where-Object { $_ -match " gen=$armGen " })[-1]
            $armWay = Value $armLine 'way'
            $backDx = if ($armWay -eq 'Left') { 1.1 } else { -1.1 }
            $backSwing = if ($armWay -eq 'Left') { -1 } else { 1 }
            Step "n: armored $armGen faces $armWay -> back attack dx=$backDx swing=$backSwing"
            if (!(Beside 'P1' $armGen $backDx)) { [void](Beside 'P1' $armGen ($backDx * 0.8)) }
            Settle 600
            for ($i = 0; $i -lt 4; $i++) {
                Swing 'P1' $backSwing
                Settle 1000
                $gotBack = @(Lines-Of 'server' " event=srv-react .* gen=$armGen kind=1 " | Where-Object { [long](Value $_ 'utc') -ge $backStartUtc }).Count
                if ($gotBack -ge 1) { break }
            }
            Settle 1500
            [void](Dev 'server' 'ai hold off')

            $recs = @{}; foreach ($w in $all) { $recs[$w] = Lines-Of $w ' event=(srv-react|cli-react|ai-reaction|verdict|impact) ' }
            $res = Test-ReactionNoFlinch -Records $recs -FrontEndUtc $frontEndUtc -BackStartUtc $backStartUtc -ArmoredGen $armGen
            Judge-Part 'noflinch' $res $recs @{ FrontEndUtc = $frontEndUtc; BackStartUtc = $backStartUtc; ArmoredGen = $armGen }
        }
    }
    $Result.Add('n:noflinch')
}

foreach ($w in $all) { [void](Dev $w 'ai off'); [void](Dev $w 'hit off'); [void](Dev $w 'dmg off'); [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
# The game refuses Save & Quit in an uncleared fight (S26); move back to the cleared start room so Stop-Hosting succeeds cleanly.
[void](Dev 'server' 'freeze off')
$hadRooms = @(Traced-Of 'server' '^dev: room key=').Count
[void](Dev 'server' 'rooms')
$clearedRoom = @(@(Traced-Of 'server' '^dev: room key=') | Select-Object -Skip $hadRooms | Where-Object { $_ -match 'cleared=True' } | Select-Object -First 1)
if ($clearedRoom) {
    $ck = Value $clearedRoom[0] 'key'
    Move-Room $ck
    Check 'n: moved to a cleared room so hosting stops cleanly' $true "key=$ck"
} else {
    $clr = Dev 'server' 'clear' 120
    Check 'n: room is left cleared so hosting stops cleanly' ($clr -match '^dev: (done clear|refused: this room is already clear)') $clr
}
