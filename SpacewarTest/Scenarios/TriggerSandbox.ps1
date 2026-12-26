# Case f of the Sandbox part (the body of its Invoke-CaseF): v0.5.2-b step 03, what the server's inactive Noah sets
# off when it is moved, beside what an active Noah (P1's own) sets off with the same trace. The trace is on before
# anything is moved. Three things per check: the trigger call, the state request and the world change. The record is
# judged afterwards; a step that cannot be set up is a failed check.
Step '==== case f: what an inactive and an active Noah set off ===='
Clear-Drivers
foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
function Position([string]$who) { [double[]]((Value (Tell $who 'combat address' '^combat: address') 'noah') -split ',') }
function Num($v) { ([double]$v).ToString('F2', [Globalization.CultureInfo]::InvariantCulture) }
function Do-Dev([string]$who, [string]$command) { $r = Dev $who $command 30; if ($r -notmatch '^dev: done') { Check "f: $who $command" $false $r }; $r }
function Label([string]$name) { foreach ($w in 'P1', 'server') { [void](Do-Dev $w "trace label $name") } }
# NOAH_TRIGGER_PARTS repeats only some parts (supply, coins, door, switch); all of them by default.
$triggerParts = if ($AskedParts) { @($AskedParts -split ',') } else { @('supply', 'coins', 'door', 'switch') }
$observed.triggerParts = $triggerParts -join ','
# The server's Noah, unpinned, stands at x on the floor height given; pinned again by 'noah pin on'.
function Move-Noah($x, $y) { [void](Do-Dev 'server' "noah move $(Num $x) $(Num $y)"); Start-Sleep 3 }
foreach ($w in 'P1', 'server') { [void](Do-Dev $w 'trace on') }

if ($triggerParts -contains 'supply') {
# 1. The run's starting supply, in the start room. The server's Noah first, so nothing has been taken anywhere.
Label 'supply-server'
$y = (Position 'P1')[1]
[void](Do-Dev 'server' 'noah pin off')
foreach ($x in 1, -1, 2) { Move-Noah $x $y }
[void](Do-Dev 'server' 'noah pin on'); Start-Sleep 3
Label 'supply-P1'
foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of 'P1' '^Native local equipment \[ ').Count) { break }; Send-Driver 'P1' "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play 'P1' }
Check 'f: P1 takes the starting supply on foot (control)' ([bool]@(Traced-Of 'P1' '^Native local equipment \[ ').Count) "$(@(Traced-Of 'P1' '^Native local equipment')[-1])"

}
# 2. A fight room cleared in all three: coins lie where the server's enemies died.
Label 'travel'
$start = Room 'server'
[void](Dev 'server' 'rooms')
$offered = @(Traced-Of 'server' '^dev: room key=' | Where-Object { $_ -match 'content=None monsterhouse=0 cleared=False' } | ForEach-Object { Value $_ 'map' })
$wanted = @('ma_0101_C_02_01', 'ma_0101_A_02_01', 'ma_0101_A_03_01') + $offered | Where-Object { $offered -contains $_ } | Select-Object -First 1
Mark 'P1', 'P2' 'travel'
[void](Do-Dev 'server' "room $wanted")
[void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $start) { $true } else { Start-Sleep 1; $null } })
$room = Room 'server'
foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "f: $w follows into the fight room" $came "$room; it is in $(Room $w)" }
foreach ($w in 'P1', 'P2') { try { Wait-Play $w 30 } catch { }; [void](Dev $w 'freeze on') }
$y = (Position 'P1')[1]
if ($triggerParts -contains 'coins') {
Label 'pickups-server'
foreach ($w in 'server') { [void](Do-Dev $w 'clear') }
[void](Do-Dev 'server' 'noah pin off')
foreach ($x in -6, -3, 0, 3, 6, 0) { Move-Noah $x $y }
[void](Do-Dev 'server' 'noah pin on')
Label 'pickups-P1'
[void](Do-Dev 'P1' 'clear'); foreach ($walk in @('1') * 5 + @('-1') * 10) { Send-Driver 'P1' "seq $walk 0 400; 0 0 100"; Start-Sleep 1 }
[void](Do-Dev 'P2' 'clear')
}
foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze off'); try { Wait-Play $w 30 } catch { } }

# 4. A Monster House switch: the server's Noah stands on it, then its action is called for it (a forced call, to tell a
#    refusal from a call that never came); then P1 does the same as a control. The map is a shipped Monster House, gone
#    to by the game's own map jump (test-only): this stage's rooms hold none. ma_0101_A_mns_01 has the switch
# po_mns_02 (v0.5.1-b-encounter run 20261224-134359).
if ($triggerParts -contains 'switch') {
    Label 'travel'
    [void](Tell 'server' 'encounter mhmaps' '^encounter: mhmaps done')
    $mh = @(Traced-Of 'server' '^encounter: mhmap ' | Where-Object { $_ -match 'id=ma_0101_A_mns_01\b' })[0]
    Check 'f: the game ships a Monster House map' ([bool]$mh) "$mh"
    if ($mh) {
        $from = Room 'server'
        Mark 'P1', 'P2' 'travel'
        [void](Tell 'server' "encounter mapjump $(Value $mh 'id')" '^encounter: mapjump ')
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is in the Monster House' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
        $room = Room 'server'; $observed.monsterHouse = $room
        $came = Follows 'P1' $room 90; Check 'f: P1 follows into the Monster House' $came "$room; it is in $(Room 'P1')"
        try { Wait-Play 'P1' 30 } catch { }
        [void](Tell 'server' 'encounter scan' '^encounter: scan done')
        $switch = @(Traced-Of 'server' '^encounter: mhswitch ')[-1]
        Check 'f: the server sees the switch' ([bool]$switch) "$switch"
        $id = Value $switch 'id'; $at = [double[]]((Value $switch 'at') -split ',')
        Label 'switch-server'
        [void](Do-Dev 'server' 'noah pin off'); Move-Noah $at[0] $at[1]; Start-Sleep 5
        Label 'switch-server-forced'
        [void](Tell 'server' "encounter interact $id" '^encounter: interact ')
        Start-Sleep 5
        [void](Do-Dev 'server' 'noah pin on')
        Label 'switch-P1'
        [void](Tell 'P1' "encounter near $id" '^encounter: (moved|near)'); Start-Sleep 3
        [void](Tell 'P1' "encounter interact $id" '^encounter: interact ')
        Start-Sleep 8
    }
}
# 3. The doorway boundary, last: its control moves the server's room. Three records, told apart (rules in
#    Assert-Trigger.ps1). This shows where the boundary lies, not that anything protects the Noah from a doorway: a warp
#    into the zone fires it in the same frame, pinned or not, and the pin acts only afterwards (run 154021).
#    fired but refused  P1 walks into its own doorway: the call and the request, no room change (RunStart.cs refuses it)
#    never fired        the server's Noah as it normally is, pinned, warped 1 short of door_3's zone (11 +/- 0.5): no
#                       call, no request, no room change, and the pin's correction
#    done (control)     last, the pin lifted (colliders still off), warped into the zone: call, request, room change
if ($triggerParts -contains 'door') {
    if ((Room 'server') -ne $room) {
        Label 'travel'; $from = Room 'server'; Mark 'P1', 'P2' 'travel'
        [void](Do-Dev 'server' "room $wanted")
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is back in the fight room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
        $room = Room 'server'
        $came = Follows 'P1' $room 90; Check 'f: P1 follows back into the fight room' $came "$room; it is in $(Room 'P1')"
        try { Wait-Play 'P1' 30 } catch { }
    }
    # A doorway in an uncleared fight room leads nowhere: the room's enemies are cleared in all three first.
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze on') }
    foreach ($w in 'P2', 'P1', 'server') { $r = Dev $w 'clear' 120; Check "f: door: $w's room has no enemies left" ($r -match '^dev: (done clear|refused)') $r }
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze off'); try { Wait-Play $w 30 } catch { } }
    Label 'door-P1'
    $walks = @(Traced-Of 'P1' '^walk: (through|did not|no |not )').Count
    [void](Tell 'P1' 'walk door 20' '^walk: ')
    [void](Wait-ServerCondition -Context $ctx -Description 'P1''s walk' -Seconds 35 -Condition { if (@(Traced-Of 'P1' '^walk: (through|did not|no |not )').Count -gt $walks) { $true } else { $null } })
    Start-Sleep 5
    $to = [regex]::Match("$(@(Traced-Of 'P1' '^walk: to ')[-1])", 'walk: to (door_\d+) at (-?[\d.]+),(-?[\d.]+)')
    Check 'f: P1''s walk names its doorway, door_3' ($to.Success -and $to.Groups[1].Value -eq 'door_3') "$(@(Traced-Of 'P1' '^walk: ')[-1])"
    $dx = [double]$to.Groups[2].Value; $dy = (Position 'P1')[1]
    $observed.triggers = [ordered]@{ room = $room; door = "$($to.Groups[1].Value) at $dx,$dy"; p1Walk = "$(@(Traced-Of 'P1' '^walk: ')[-1])" }
    Label 'door-server-pinned'
    $corrections = @(ServerLog | Where-Object { $_ -match 'Server Noah put back at its pin' }).Count
    foreach ($i in 1..3) { Move-Noah ($dx - 1.5) $dy }
    $new = @(ServerLog | Where-Object { $_ -match 'Server Noah put back at its pin' } | Select-Object -Skip $corrections)
    $observed.triggers.pinCorrections = @($new | ForEach-Object { $_ -replace '^.*(Server Noah put back)', '$1' })
    Label 'door-server-unpinned'
    [void](Do-Dev 'server' 'noah pin off'); Move-Noah $dx $dy; Start-Sleep 8
    [void](Dev 'server' 'noah pin on'); Start-Sleep 5
    $observed.triggers.serverAfterDoor = Room 'server'
}

Label 'end'
foreach ($w in 'P1', 'server') { [void](Dev $w 'trace off') }
foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
Keep-Records 'trigger'
# The run judges its own record; a part is completed only if all its rules are met there.
. "$PSScriptRoot\Assert-Trigger.ps1"
$p1 = @(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'combat-trigger-P1.log'))
$server = @(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'combat-trigger-server.log'))
$pins = @(if ($triggerParts -contains 'door') { $observed.triggers.pinCorrections })
$judged = Test-Trigger -P1 $p1 -Server $server -Parts $triggerParts -PinLines $pins
$observed.triggerFacts = $judged.Facts
foreach ($part in $judged.Facts.Keys) { $Result.Add("f:$part") }
Check 'f: the record passes Assert-Trigger' (!$judged.Failures.Count) "$($judged.Failures -join '; ')"
foreach ($w in $all) { Remove-Item -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') -Force }
