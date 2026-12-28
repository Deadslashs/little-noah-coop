# Case l of the Sandbox part (the body of its Invoke-CaseL): v0.5.2-b step 09 (S12, S32, S51, S52, D5).
# Remove a disconnected fighter immediately during combat, reject late/waiting hits, hurts and interactions, keep reserved
# identity, HP and gear, let the remaining player keep fighting (and P2 lead), and compare a Steam service outage with
# working links against a lost gameplay link.
# Parts, by NOAH_DISC_PARTS (all when empty):
#   steam     Steam service outage during live combat: both links keep working, both hit and are targeted
#   drop-p2   P2's link cut mid-attack (link cut): immediate exclusion, late hits rejected, waiting P2 rejected, P1 fights on
#   drop-p1   P1's link lost mid-attack (pulse loss while traffic flows -> immediate hide on P2 < 250 ms, then Waiting, then
#             link expiry -> link_closed): P1's HP/gear/reservation kept, P2 leads, fights, kills enemy and clears the room
. "$PSScriptRoot\SteamTools.ps1"
. "$PSScriptRoot\Assert-Disconnect.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'steam', 'drop-p2', 'drop-p1' })
Step "==== case l: disconnected fighter ($($parts -join ', ')) ===="
Clear-Drivers
$observed.disconnect = [ordered]@{}
$inv = [Globalization.CultureInfo]::InvariantCulture
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }

function Lines-Of([string]$who, [string]$pattern) { @(Read-Combat $drivers[$who] $pattern) }
function Settle([int]$ms = 1500) { Start-Sleep -Milliseconds $ms; & $global:NoahGuard }
function Enemies-Of([string]$who) {
    $had = @(Traced-Of $who '^dev: ai enemy').Count
    [void](Dev $who 'ai list')
    @(@(Traced-Of $who '^dev: ai enemy') | Select-Object -Skip $had)
}
function Move-Room([string]$map) {
    Mark 'P1', 'P2' 'travel'
    $from = Room 'server'
    $r = Dev 'server' "room $map"; Check "l: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "l: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Start-Sleep 4
}
function Put([string]$gen, [double]$x) { foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w ("hit move $gen {0} 0.02" -f $x.ToString('F2', $inv))) } }
function Beside([string]$who, [string]$gen, [double]$dx) {
    $line = @(Enemies-Of $who | Where-Object { $_ -match " gen=$gen " })[-1]
    if (!$line) { Check "l: $who has $gen" $false 'not in its list'; return }
    $r = Dev $who ("ai near {0} {1}" -f (Value $line 'h'), $dx.ToString('F2', $inv))
    Step "l: $who beside $gen`: $r"
}
function Swing([string]$who, [int]$way) { Send-Driver $who "seq $way 0 50; 0 0 60; 0 0 80 X; 0 0 150" }
function Party([string]$who) { Ask $who 'party status' '^party: ' }
function ServerParty { [void](Driver 'party status' 'party: server'); $r = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'party: server' })[-1] -replace '^\S+ ', ''; Step $r; return $r }
function GearOf([string]$who) { Dev $who 'gear' }
function New-Records {
    foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); [void](Dev $w 'ai on'); [void](Dev $w 'hit on'); [void](Dev $w 'dmg on') }
}

# Equip both players with known gear (starting Lilliputs + Arc0 + one accessory + one crystal) so gear preservation is tested on real content.
function Equip-Both {
    foreach ($w in 'P1', 'P2') {
        $hadEquip = @(Traced-Of $w '^Native local equipment \[ ').Count
        foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count -gt $hadEquip) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
        $newEquip = @(Traced-Of $w '^Native local equipment \[ ' | Select-Object -Skip $hadEquip)
        Check "l: $w takes the starting Lilliputs on foot" ($newEquip.Count -gt 0) "$(@($newEquip)[-1])"
        $r = Dev $w 'hit give sm_ChrArc0' 30; Check "l: $w is given Arc0" ($r -match '^dev: done') $r
        Start-Sleep 2; Wait-Play $w
    }
    $had = @(Traced-Of 'P1' '^dev: item id=').Count
    [void](Dev 'P1' 'items')
    $rows = @(@(Traced-Of 'P1' '^dev: item id=') | Select-Object -Skip $had)
    $acc = @($rows | Where-Object { $_ -match ' type=Accessory ' } | ForEach-Object { Value $_ 'id' })[0]
    $cry = @($rows | Where-Object { $_ -match ' type=Crystal ' } | ForEach-Object { Value $_ 'id' })[0]
    foreach ($w in 'P1', 'P2') {
        if ($acc) { [void](Dev $w "give accessory $acc"); Settle 1000; Wait-Play $w }
        if ($cry) { [void](Dev $w "give crystal $cry"); Settle 1000; Wait-Play $w }
        [void](Dev $w 'hit keep on')
    }
}

# Prepare one tough rat in ma_0101_C_02_01, held frozen until a part unfreezes it.
function Setup-FightRoom([int]$hp = 30000) {
    if ((Room 'server') -notmatch 'ma_0101_C_02_01') { Move-Room 'ma_0101_C_02_01' }
    [void](Dev 'server' 'freeze off')
    $r = Dev 'server' 'thin 1'
    $kept = @([regex]::Match($r, 'kept=(\S*)').Groups[1].Value -split ',' | Where-Object { $_ })
    if ([regex]::Match($r, 'rats=(\d+)').Groups[1].Value -ne '1') {
        $next = [int]([regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value)
        foreach ($w in 'P1', 'P2') { [void](Dev $w "register ChrRat0_E $next") }
        $r = Dev 'server' 'spawn ChrRat0_E 1' 30; Check 'l: the server spawns a rat' ($r -match '^dev: (done|started)') $r
        Settle 6000
        $kept = @('dev_{0:D4}' -f $next)
    }
    $script:gen = $kept[0]
    Check 'l: the room has its one enemy and is not cleared' ([bool]$gen -and $kept.Count -eq 1) "$($kept -join ' ') $r"
    foreach ($w in $all) { [void](Dev $w "hit tough $hp") }
    Settle 1500
    [void](Dev 'server' 'freeze on')
    $script:at = [double]::Parse((Value @(Enemies-Of 'server' | Where-Object { $_ -match " gen=$gen " })[-1] 'x'), $inv)
}

# Ensure a player has a real non-max HP and at least one recorded Hurt packet (for forging later) by taking 1 real hit.
function Take-OneHit([string]$who, [string]$other) {
    [void](Dev $who 'hit keep off')
    $r = Dev $who 'dmg hp 80'; Check "l: $who HP set to 80 before hit" ($r -match '^dev: done') $r
    Put $gen $at; Beside $who $gen -0.8; Beside $other $gen 4.0; Settle 2000
    $before = @(Lines-Of $who ' event=hsent ').Count
    [void](Dev 'server' 'freeze off')
    $end = (Get-Date).AddSeconds(30)
    while (@(Lines-Of $who ' event=hsent ').Count -eq $before -and (Get-Date) -lt $end) {
        Settle 1000
    }
    [void](Dev 'server' 'freeze on')
    Settle 1000
    $got = @(Lines-Of $who ' event=hsent ').Count -gt $before
    Check "l: $who took a real enemy hit (non-max HP and real Hurt packet recorded)" $got "hsent before=$before after=$(@(Lines-Of $who ' event=hsent ').Count)"
}

# Return to town and start a clean run so both players are Admitted again between drop-p2 and drop-p1.
function Restart-Run([string]$label) {
    Step "l: returning to town for $label"
    [void](Dev 'server' 'freeze off')
    $n = @(ServerLog).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    [void](Wait-Log 'Status ready: Ready: waiting in town' 180 "back in town for $label" $n)
    Wait-Links 'part1=True .*part2=True .*leader=1 connected=2' "both back in town ($label)" 60
    Return-Home
    if ($env:NOAH_SANDBOX_SEED) { [void](Tell 'server' "seed $($env:NOAH_SANDBOX_SEED)" '^seed: ') }
    Start-Run $label
    foreach ($w in 'P1', 'P2') { Wait-Play $w 60 }
    Equip-Both
}

Equip-Both
Setup-FightRoom 30000

# ---- Part 1: Steam service outage with working links (S32) ----
if ($parts -ccontains 'steam') {
    Step '== l: steam (Steam service outage with working links during live combat) =='
    Put $gen $at; Beside 'P1' $gen -0.8; Beside 'P2' $gen 2.5; Settle 2000
    New-Records
    $gonePat = 'the link to P\d is lost|P\d (is away|has been silent|is gone|may no longer join|left)'
    Lose-Steam 'during combat'
    Settle 1500
    # Positive control: P1 targeted & lands hits during Steam outage
    Swing 'P1' 1; Settle 2000
    # Swap so P2 is targeted & lands hits during Steam outage
    Beside 'P1' $gen 3.0; Beside 'P2' $gen -0.8; Settle 2000
    Swing 'P2' 1; Settle 2000
    $sl = Links; $p1p = Party 'P1'; $p2p = Party 'P2'
    $drops = (Since $from $gonePat).Count
    Return-Steam
    Keep-Records 'l-steam'
    $sLines = Lines-Of 'server' ' event=(ai-aim|verdict|hp) '
    $snap = @{ ServerLink = $sl; P1Party = $p1p; P2Party = $p2p; DropsDuringOutage = $drops }
    $res = Test-Disconnect -Mode steam -ServerLines $sLines -Snap $snap
    Step "l: steam counted $($res.Counts | ConvertTo-Json -Compress)"
    $observed.disconnect['steam'] = [ordered]@{ counts = $res.Counts; failures = @($res.Failed) }
    Check 'l: steam: both players keep fighting and stay targeted through a Steam outage' $res.Passed "$($res.Failed.Count) failures; $(@($res.Failed | ForEach-Object { "$($_.Kind): $($_.What)" }) -join '; ')"
    foreach ($c in Test-DisconnectControls -Mode steam -ServerLines $sLines -Snap $snap) {
        Check "l: steam: checker refuses altered copy ($($c.Name))" $c.Refused "$($c.Why)"
    }
    $Result.Add('l:steam')
}

# ---- Part 2: Drop P2 mid-attack (link cut -> Lost -> Waiting; P1 keeps fighting) ----
if ($parts -ccontains 'drop-p2') {
    Step '== l: drop-p2 (P2 drops mid-attack via link cut) =='
    New-Records
    Take-OneHit 'P2' 'P1'
    # First land 1 real P2 hit so HitAudit has a real hit packet recorded for forging while Waiting.
    Put $gen $at; Beside 'P2' $gen -0.8; Beside 'P1' $gen 3.0; Settle 1500
    $sentBefore = @(Lines-Of 'P2' ' event=sent .* type=hit ').Count
    Swing 'P2' 1; Settle 1500
    $p2HitLines = @(Lines-Of 'P2' ' event=sent .* type=hit ')
    Check 'l: drop-p2: P2 has a recorded real hit before disconnect' ($p2HitLines.Count -gt $sentBefore) "count=$($p2HitLines.Count)"
    $p2HitK = if ($p2HitLines.Count) { Value $p2HitLines[-1] 'k' } else { '0' }

    # Snapshot P2's exact HP and gear before link loss
    $gearBefore = GearOf 'P2'
    $srvPartyBefore = ServerParty
    Step "l: drop-p2 gearBefore: $gearBefore"

    # Unfreeze enemy (targets P2), P2 swings, and during the attack cut P2's link for 12 s
    [void](Dev 'server' 'freeze off')
    Settle 1000
    Swing 'P2' 1
    Start-Sleep -Milliseconds 150
    $nCut = @(ServerLog).Count
    [void](Link 'P2' 'link cut 12')
    Wait-Links 'part1=True .*part2=False .*lost2=True kept2=True .*leader=1' 'P2 link lost' 12
    # Cutoff timestamp: right after server detected link loss + 200 ms for one tick of Retarget
    Start-Sleep -Milliseconds 250
    $cutoffUtc = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    Wait-Link 'P2' 'cut=True .*holding=True paused=True' 'P2 game paused on link cut' 10

    $lostSnap = @{
        ServerLink = Links
        ServerMove = Moves 'server'
        RemainParty = Party 'P1'
        DropLink = Link 'P2'
    }
    $gearAtLost = GearOf 'P2'
    $srvPartyAtLost = ServerParty
    # Deliver P2's buffered packets from during the attack while P2 is Lost -> server must reject late hits!
    [void](Link 'P2' 'link late')
    Settle 1500

    # Wait for P2's link to come back -> Waiting (Reserved, cannot participate)
    Wait-Links 'part1=True .*part2=False waiting2=True lost2=False kept2=True .*leader=1' 'P2 link back and waiting' 20
    Wait-Link 'P2' 'cut=False world=Reserved slot=0 holding=True paused=True' 'P2 waiting and paused' 15

    # Attempt late/waiting hit, hurt, movement, and encounter from waiting P2 -> ALL must be rejected!
    $hpBeforeForge = @(Dev 'server' 'hit hps')
    [void](Dev 'P2' "hit forge $p2HitK new")
    [void](Dev 'P2' 'dmg forge 0 new')
    [void](Ask 'P2' 'move forge' '^move: ')
    [void](Ask 'P2' 'encounter dup 1 po_test_switch' '^encounter: ')
    Settle 1500
    $hpAfterForge = @(Dev 'server' 'hit hps')
    $refusedSummary = @(Dev 'server' 'hit refused')
    $waitEncRefused = Since $nCut 'Encounters: refused trigger from P2: (waiting|link lost)'
    Check 'l: drop-p2: waiting P2 encounter interaction is refused on the server' ($waitEncRefused.Count -gt 0) "$(@($waitEncRefused | Select-Object -First 2) -join '; ')"

    $waitSnap = @{
        ServerLink = Links
        ServerMove = Moves 'server'
        RemainParty = Party 'P1'
        DropLink = Link 'P2'
    }
    $gearAfter = GearOf 'P2'
    $srvPartyAfter = ServerParty
    Step "l: drop-p2 gearAfter: $gearAfter"

    # P1 keeps fighting while P2 is waiting
    Beside 'P1' $gen -0.8; Settle 1500
    Swing 'P1' 1; Settle 1500
    Swing 'P1' 1; Settle 1500
    [void](Dev 'server' 'freeze on')
    Settle 1000

    Keep-Records 'l-drop-p2'
    $sLines = Lines-Of 'server' ' event=(ai-aim|ai-action|verdict|hjudged|hp) '
    $snap = @{
        Lost = $lostSnap; Waiting = $waitSnap
        GearBefore = $gearBefore; GearAtLost = $gearAtLost; GearAfter = $gearAfter
        ServerPartyBefore = $srvPartyBefore; ServerPartyAtLost = $srvPartyAtLost; ServerPartyAfter = $srvPartyAfter
    }
    $res = Test-Disconnect -Mode drop -DroppedSlot 2 -ServerLines $sLines -CutoffUtc $cutoffUtc -Snap $snap
    Step "l: drop-p2 counted $($res.Counts | ConvertTo-Json -Compress)"
    $observed.disconnect['drop-p2'] = [ordered]@{ counts = $res.Counts; failures = @($res.Failed); gearBefore = $gearBefore; gearAfter = $gearAfter }
    Check 'l: drop-p2: P2 excluded immediately, late/waiting hits & hurts rejected, HP/gear kept, P1 fights on' $res.Passed "$($res.Failed.Count) failures; $(@($res.Failed | ForEach-Object { "$($_.Kind): $($_.What)" }) -join '; ')"
    foreach ($c in Test-DisconnectControls -Mode drop -DroppedSlot 2 -ServerLines $sLines -CutoffUtc $cutoffUtc -Snap $snap) {
        Check "l: drop-p2: checker refuses altered copy ($($c.Name))" $c.Refused "$($c.Why)"
    }
    $Result.Add('l:drop-p2')

    # If drop-p1 also runs, return to town and start a clean run so both players are Admitted again
    if ($parts -ccontains 'drop-p1') {
        Restart-Run 'run 2 for drop-p1'
        Setup-FightRoom 30000
    }
}

# ---- Part 3: Drop P1 mid-attack (pulse loss while traffic flows -> immediate hide on P2; P2 leads & clears room) ----
if ($parts -ccontains 'drop-p1') {
    Step '== l: drop-p1 (P1 drops mid-attack; immediate hide on P2; P2 leads and clears room) =='
    New-Records
    Take-OneHit 'P1' 'P2'
    Put $gen $at; Beside 'P1' $gen -0.8; Beside 'P2' $gen 3.0; Settle 1500
    $sentBefore = @(Lines-Of 'P1' ' event=sent .* type=hit ').Count
    Swing 'P1' 1; Settle 1500
    $p1HitLines = @(Lines-Of 'P1' ' event=sent .* type=hit ')
    Check 'l: drop-p1: P1 has a recorded real hit before disconnect' ($p1HitLines.Count -gt $sentBefore) "count=$($p1HitLines.Count)"
    $p1HitK = if ($p1HitLines.Count) { Value $p1HitLines[-1] 'k' } else { '0' }

    $gearBefore = GearOf 'P1'
    $srvPartyBefore = ServerParty
    Step "l: drop-p1 gearBefore: $gearBefore"

    # Mute pulses on P1 while P1 is actively swinging: movement keeps flowing right up until Lose() fires at 3 s,
    # directly proving immediate exclusion on P2's screen upon TellAll() (not waiting for the 2 s movement timeout)!
    $nCut = @(ServerLog).Count; $p2SaidBefore = @(Said 'P2').Count; $p2LogBefore = @(Read-ServerLogLines -Path $guestLogs['mod.log']).Count
    [void](Dev 'server' 'freeze off')
    Settle 1000
    Swing 'P1' 1
    [void](Link 'P1' 'link mute on')
    # Keep P1 swinging/moving during the 3 s pulse detection window so traffic is active up to the instant of Lose()
    Start-Sleep -Milliseconds 1200; Swing 'P1' 1
    Wait-Links 'part1=False .*lost1=True kept1=True .*part2=True .*leader=2' 'P1 link lost and P2 leads' 12
    Start-Sleep -Milliseconds 250
    $cutoffUtc = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    Wait-Link 'P1' 'cut=True .*holding=True paused=True' 'P1 game paused on link loss' 10

    # Verify immediate exclusion log on P2's game (not 'nothing heard for 2 s')
    $p2Excl = @(Read-ServerLogLines -Path $guestLogs['mod.log'] | Select-Object -Skip $p2LogBefore | Where-Object { $_ -match '\[players\] P1 is excluded: no longer taking part' })
    Check 'l: drop-p1: P2 excluded P1 immediately on TellAll (without waiting 2 s for movement timeout)' ($p2Excl.Count -gt 0) "$(@($p2Excl | Select-Object -First 1) -join '')"
    $p2Warn = Said-After 'P2' $p2SaidBefore 'The host lost connection\. You lead for now' 'P2 warned and leads'
    Check 'l: drop-p1: P2 is told that host lost connection and P2 leads' ([bool]$p2Warn) "$p2Warn"

    $lostSnap = @{
        ServerLink = Links
        ServerMove = Moves 'server'
        RemainParty = Party 'P2'
        DropLink = Link 'P1'
    }
    $gearAtLost = GearOf 'P1'
    $srvPartyAtLost = ServerParty
    # Forge a hit while P1 is in Lost state -> must be rejected as link_lost
    [void](Dev 'P1' "hit forge $p1HitK new")
    Settle 1200

    # Restore pulses within 10 s -> P1 enters Waiting (Reserved, cannot participate; P2 still leads!)
    [void](Link 'P1' 'link join')
    Wait-Links 'part1=False waiting1=True lost1=False kept1=True .*part2=True .*leader=2' 'P1 back and waiting while P2 leads' 15
    Wait-Link 'P1' 'cut=False world=Reserved slot=0 holding=True paused=True' 'P1 waiting and paused' 15

    # Waiting P1 attempts hit, hurt, movement, encounter, and start command -> ALL rejected!
    [void](Dev 'P1' "hit forge $p1HitK new")
    [void](Dev 'P1' 'dmg forge 0 new')
    [void](Ask 'P1' 'move forge' '^move: ')
    [void](Ask 'P1' 'encounter dup 1 po_test_switch' '^encounter: ')
    [void](Ask 'P1' 'link command' '^link: ')
    Settle 1500
    $waitEncRefused = Since $nCut 'Encounters: refused trigger from P1: (waiting|link lost)'
    $waitStartRefused = Since $nCut 'Start command from a game without a slot: NotHost'
    Check 'l: drop-p1: waiting P1 encounter and start command are refused' ($waitEncRefused.Count -gt 0 -and $waitStartRefused.Count -gt 0) "enc=$($waitEncRefused.Count) start=$($waitStartRefused.Count)"

    $waitSnap = @{
        ServerLink = Links
        ServerMove = Moves 'server'
        RemainParty = Party 'P2'
        DropLink = Link 'P1'
    }
    $gearAfter = GearOf 'P1'
    $srvPartyAfter = ServerParty
    Step "l: drop-p1 gearAfter: $gearAfter"

    # Let P1's link expire after 10 s (link cut on), let P1 reconnect anew as Waiting, then send a hit carrying the old closed attachment -> link_closed
    $nExp = @(ServerLog).Count
    [void](Link 'P1' 'link cut on')
    Wait-Links 'lost1=False kept1=True attached1=False .*part2=True .*leader=2' 'P1 link closed after 10 s while P2 leads' 22
    [void](Link 'P1' 'link join')
    Wait-Links 'part1=False waiting1=True lost1=False kept1=True .*part2=True .*leader=2' 'P1 reconnected anew as waiting' 40
    [void](Dev 'P1' "hit forge $p1HitK new")
    Settle 1500
    $closedHit = @(Lines-Of 'server' ' event=verdict .* player=1 refused=link_closed type=hit ')
    Check 'l: drop-p1: hit over closed link is refused as link_closed' ($closedHit.Count -gt 0) "$(@($closedHit | Select-Object -First 1) -join '')"

    # P2 keeps fighting as leader: turn off tough HP so wave 2 spawns normally, finish the wave-1 rat, then let P2 fight and clear wave 2!
    foreach ($w in $all) { [void](Dev $w 'hit tough 0') }
    [void](Dev 'server' 'hit weaken 20')
    Settle 500
    Beside 'P2' $gen -0.8; Settle 1000
    Swing 'P2' 1; Settle 1500
    Send-Driver 'P2' 'clear 90 stay'
    $endClear = (Get-Date).AddSeconds(90)
    $hpsEnd = ''
    while ((Get-Date) -lt $endClear) {
        Settle 2000
        $hpsEnd = Dev 'server' 'hit hps'
        if ($hpsEnd -match 'done hit hps 0 cleared=1') { break }
    }
    Send-Driver 'P2' 'stop'
    Check 'l: drop-p1: P2 leads, advances waves and clears the room while P1 stays out' ($hpsEnd -match 'done hit hps 0 cleared=1' -and (Links) -match 'part1=False .*kept1=True .*part2=True .*leader=2') "$hpsEnd"

    Keep-Records 'l-drop-p1'
    $sLines = Lines-Of 'server' ' event=(ai-aim|ai-action|verdict|hjudged|hp) '
    $snap = @{
        Lost = $lostSnap; Waiting = $waitSnap
        GearBefore = $gearBefore; GearAtLost = $gearAtLost; GearAfter = $gearAfter
        ServerPartyBefore = $srvPartyBefore; ServerPartyAtLost = $srvPartyAtLost; ServerPartyAfter = $srvPartyAfter
    }
    $res = Test-Disconnect -Mode drop -DroppedSlot 1 -ServerLines $sLines -CutoffUtc $cutoffUtc -Snap $snap
    Step "l: drop-p1 counted $($res.Counts | ConvertTo-Json -Compress)"
    $observed.disconnect['drop-p1'] = [ordered]@{ counts = $res.Counts; failures = @($res.Failed); gearBefore = $gearBefore; gearAfter = $gearAfter }
    Check 'l: drop-p1: P1 excluded immediately, late/waiting hits & hurts rejected, HP/gear kept, P2 leads & clears' $res.Passed "$($res.Failed.Count) failures; $(@($res.Failed | ForEach-Object { "$($_.Kind): $($_.What)" }) -join '; ')"
    foreach ($c in Test-DisconnectControls -Mode drop -DroppedSlot 1 -ServerLines $sLines -CutoffUtc $cutoffUtc -Snap $snap) {
        Check "l: drop-p1: checker refuses altered copy ($($c.Name))" $c.Refused "$($c.Why)"
    }
    $Result.Add('l:drop-p1')
}

# Leave the room cleared so Stop Hosting (Save & Quit) succeeds cleanly (S26).
[void](Dev 'server' 'freeze off')
$r = Dev 'server' 'clear' 120; Check 'l: the room is left cleared, so that the session can be stopped' ($r -match '^dev: (done clear|refused: this room is already clear)') $r
