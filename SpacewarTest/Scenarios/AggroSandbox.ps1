# Case e of the Sandbox part (the body of its Invoke-CaseE): v0.5.2-b step 03, whom a native server enemy targets.
# One enemy at a time, spawned in the server only, in a room cleared in all three. The record is judged afterwards by
# Assert-Aggro.ps1; here only the setup is checked. Test-only help (the driver's "dev aggro") is named in every step.
. "$PSScriptRoot\Assert-Aggro.ps1"
Step '==== case e: whom a native server enemy targets ===='
Clear-Drivers
foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
$start = Room 'server'
[void](Dev 'server' 'rooms')
$offered = @(Traced-Of 'server' '^dev: room key=' | Where-Object { $_ -match 'content=None monsterhouse=0 cleared=False' } | ForEach-Object { Value $_ 'map' })
$wanted = @($AskedRoom, 'ma_0101_C_02_01', 'ma_0101_A_02_01', 'ma_0101_A_03_01') + $offered | Where-Object { $_ -and $offered -contains $_ } | Select-Object -First 1
if (!$wanted) { throw "no uncleared fight room: $($offered -join ', ')" }
Mark 'P1', 'P2' 'travel'
$r = Dev 'server' "room $wanted"; Check 'e: the server moves to a fight room' ($r -match '^dev: (done|started)') $r
[void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $start) { $true } else { Start-Sleep 1; $null } })
$room = Room 'server'
foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "e: $w follows into the room" $came "$room; it is in $(Room $w)" }
# Since step 04 a game's enemies are the server's. This case spawns in one process alone and clears each by itself, so
# both games are taken out of following the server for it (test-only).
foreach ($w in 'P1', 'P2') { $r = Dev $w 'native on'; Check "e: $w spawns and clears by itself" ($r -match '^dev: done') $r }
# Each game's own enemies would fight its player: held and cleared there. The server's are cleared too.
foreach ($w in 'P1', 'P2') { try { Wait-Play $w 30 } catch { }; [void](Dev $w 'freeze on') }
foreach ($w in 'P2', 'P1', 'server') { $r = Dev $w 'clear' 120; Check "e: dev clear in $w" ($r -match '^dev: done clear') $r }
foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze off'); try { Wait-Play $w 30 } catch { } }
$observed.aggro = [ordered]@{ room = $room }
$first = @(Record 'server' " event=spawn at=$([regex]::Escape($room)) .*side=enemy ")[0]
$kind = if ($AskedEnemy) { $AskedEnemy } else { "$(Value $first 'chara'):$(Value $first 'ai')" }

function Position([string]$who) { [double[]]((Value (Tell $who 'combat address' '^combat: address') 'noah') -split ',') }
# The newest "aggro" line of the server's record, and what it says about one actor.
function Aggro-Last { @(Record 'server' " event=aggro .* h=$([regex]::Escape("$($one.enemy)")) ")[-1] }
function Actor-Of([string]$line, [string]$who) {
    $m = [regex]::Match("$line", "(?:actors=|;)$who`:(?<d>[-\d.]+):col(?<c>\d):noticed(?<n>\d):(?<x>[-\d.]+),(?<y>[-\d.]+):hp(?<hp>\d*)")
    if ($m.Success) { [pscustomobject]@{ Distance = [double]$m.Groups['d'].Value; Noticed = $m.Groups['n'].Value -eq '1'; X = [double]$m.Groups['x'].Value } }
}
function Walk-To([string]$who, [double]$x, [scriptblock]$until) {
    foreach ($i in 1..30) {
        if ($until -and (& $until)) { return }
        $dx = $x - (Position $who)[0]
        if ([Math]::Abs($dx) -lt .5) { return }
        Send-Driver $who "seq $([Math]::Sign($dx)) 0 $([int][Math]::Max(80, [Math]::Min(250, 120 * [Math]::Abs($dx)))); 0 0 100"
        Start-Sleep -Milliseconds 700
    }
}
function Aggro([string]$command) { $r = Dev 'server' "aggro $command"; if ($r -notmatch '^dev: done aggro') { throw "aggro $command`: $r" } }
function Num($v) { ([double]$v).ToString('F2', [Globalization.CultureInfo]::InvariantCulture) }
function Clear-Enemy { $r = Dev 'server' 'clear' 120; if ($r -notmatch '^dev: (done clear|refused)') { throw "clear: $r" } }
# One fresh enemy at x. The step's label carries its handle: only that enemy's lines count for the step, so an enemy
# left over from the step before cannot stand in for it.
function New-Enemy([string]$step, [double]$x, [double]$y) {
    $r = Dev 'server' "spawn $kind 1 $(Num $x) $(Num $y)" 30
    if ($r -notmatch '^dev: done spawn h=(\S+)') { throw "spawn: $r" }
    $one.enemy = $Matches[1]
    Aggro "label $step@$($one.enemy)"
}
$one = @{ enemy = '' }   # the enemy of the current step
$pin = Position 'server'
$p = @{ P1 = Position 'P1'; P2 = Position 'P2' }
$ground = $p.P1[1]
# Far: the side of the room away from where the enemies are put.
$side = if ($p.P1[0] -le $pin[0]) { -1 } else { 1 }
$far = $pin[0] + $side * 9; $at = $pin[0] - $side * 1.5
$observed.aggro.setup = [ordered]@{ spot = 4.0; wait = -5.0; back = -9.0;  enemy = $kind; noah = "$($pin -join ',')"; enemyAt = "$at,$ground"; far = $far; P1 = "$($p.P1 -join ',')"; P2 = "$($p.P2 -join ',')" }
Step "e: enemy $kind at x $at; server Noah x $($pin[0]); players wait at x $far"
foreach ($w in 'P1', 'P2') { Walk-To $w $far }
Aggro 'on'; Aggro 'think on'

# The server's Noah stands at x, on the floor, unpinned (its colliders stay off unless a step gives them); $null restores the pin.
function Server-Noah($x) {
    if ($null -eq $x) { $r = Dev 'server' 'noah pin on' } else {
        $r = Dev 'server' 'noah pin off'; if ($r -notmatch '^dev: done noah') { throw $r }
        $r = Dev 'server' "noah move $(([double]$x).ToString([Globalization.CultureInfo]::InvariantCulture)) $($ground.ToString([Globalization.CultureInfo]::InvariantCulture))" }
    if ($r -notmatch '^dev: done noah') { throw $r }
    Start-Sleep 2
}
# NOAH_AGGRO_PARTS repeats only some parts (own, native, assign, attract, noah); all of them by default.
$aggroParts = if ($AskedParts) { @($AskedParts -split ',') } else { @('own', 'native', 'assign', 'attract', 'noah') }
$observed.aggro.parts = $aggroParts -join ','
$spot = 4.0; $wait = -5.0; $back = -9.0
if ($aggroParts -contains 'own') {
    # 0. In P1's own game, nothing changed but the log: the native enemy, the player's own Noah. The control for every
    #    "not noticed" below, and the live look at what the game gives an enemy as its target.
    foreach ($w in 'P1') {
        $r = Dev $w 'aggro on'; Check "e: aggro log on in $w" ($r -match '^dev: done aggro') $r
        $r = Dev $w 'aggro label own-game'
        $here = Position $w
        $r = Dev $w "spawn $kind 1 $(($here[0] - 2 * $side * -1).ToString('F2', [Globalization.CultureInfo]::InvariantCulture)) $($here[1].ToString('F2', [Globalization.CultureInfo]::InvariantCulture))" 30
        Check "e: dev spawn in $w" ($r -match '^dev: done spawn') $r
        Start-Sleep 8; [void](Capture-Sandbox "aggro-own-$w")
        $r = Dev $w 'clear' 120; Check "e: dev clear in $w" ($r -match '^dev: done clear') $r
        $r = Dev $w 'aggro off'; try { Wait-Play $w 30 } catch { }
    }
}
if ($aggroParts -contains 'native') {
    # 1. Native: nothing helps anyone. P1 comes close and leaves, then P2.
    Clear-Enemy; Aggro 'native'; Aggro 'collide none'
    New-Enemy 'native' $at $ground; Start-Sleep 3
    foreach ($w in 'P1', 'P2') { Walk-To $w ($at + $side * 1.0); Start-Sleep 3; [void](Capture-Sandbox "aggro-native-$w"); Walk-To $w $far }
    # 2. Native, the server's Noah given colliders (test-only): what the native target does once it can be noticed.
    Clear-Enemy; Aggro 'collide noah'
    Server-Noah ($at + $side * 2)
    New-Enemy 'native-noah-collides' $at $ground; Start-Sleep 12; [void](Capture-Sandbox 'aggro-native-noah'); Server-Noah $null
}
if ($aggroParts -contains 'assign') {
    # 3. Assigned by hand (test-only): does the native enemy walk up to a stand-in and attack it, once with the server's
    #    Noah where NoahCoop pins it (the camera stays there), then with it beside the enemy, colliders off.
    foreach ($c in @(@('P1', ''), @('P1', '-camera'), @('P2', '-camera'))) {
        $w = $c[0]
        Clear-Enemy; Aggro "assign $w"; Aggro "collide $w"
        Server-Noah $(if ($c[1]) { $at - $side * 1.5 } else { $null })
        Walk-To $w ($at + $side * 2)
        New-Enemy "assign-$w$($c[1])" $at $ground; Start-Sleep 12; [void](Capture-Sandbox "aggro-assign-$w$($c[1])")
        Walk-To $w $far
    }
}
if ($aggroParts -contains 'attract') {
    # 4. Candidates (test-only), attraction: the enemy stands on the far left of the players and looks their way. Both wait
    #    outside its search box (5 units ahead) and its patrol; then one walks up and the other stays further back.
    foreach ($w in 'P1', 'P2') {
        $o = if ($w -eq 'P1') { 'P2' } else { 'P1' }
        Clear-Enemy; Server-Noah $null
        Walk-To $o $back; Walk-To $w $wait
        # The placeholder the enemy holds until something is chosen is the player who does not walk up.
        Aggro 'candidates P1,P2'; Aggro "placeholder $o"; Aggro 'collide P1,P2'
        New-Enemy "attract-$w" $spot $ground
        Start-Sleep 12   # both outside: nothing may be noticed
        Aggro "label approach-$w@$($one.enemy)"
        Walk-To $w ($spot - 1.0) { $a = Actor-Of (Aggro-Last) $w; $a -and $a.Noticed }
        Start-Sleep 6; [void](Capture-Sandbox "aggro-attract-$w")
    }
}
if ($aggroParts -contains 'noah') {
    # 5. The server's Noah nearest, solid and on the searched layer: not a candidate, then (control) let in as one, the
    #    same places and walk both times.
    foreach ($c in @(@('noah-excluded', 'P1,P2'), @('noah-let-in', 'noah,P1,P2'))) {
        Clear-Enemy
        Walk-To 'P2' $back; Walk-To 'P1' $wait
        Aggro "candidates $($c[1])"; Aggro 'placeholder P2'; Aggro 'collide noah,P1,P2'
        # Left of the enemy's patrol, so in front of it whenever it looks left; the same place both times.
        Server-Noah ($spot - 1.5)
        New-Enemy $c[0] $spot $ground
        Start-Sleep 12
        Aggro "label approach-$($c[0])@$($one.enemy)"
        Walk-To 'P1' ($spot - 3.0) { $a = Actor-Of (Aggro-Last) 'P1'; $a -and $a.Noticed }
        Start-Sleep 8; [void](Capture-Sandbox "aggro-$($c[0])")
        Server-Noah $null
    }
}
Clear-Enemy
Aggro 'label end'; Aggro 'off'
[void](Dev 'server' 'clear' 120)
foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
Keep-Records 'aggro'
# The games stay taken out of following the server: back in this room they would find its added enemies and have no
# record of them. So this case runs on its own (Get-NoahRunRequest refuses it beside c, d, f or g).
# The run judges its own record: a part that did not run, or a record that says nothing, fails here.
$kept = @{}; foreach ($w in 'P1', 'P2', 'server') { $kept[$w] = [IO.File]::ReadAllLines((Join-Path $ctx.EvidenceDir "combat-aggro-$w.log")) }
$judged = Test-Aggro -Lines $kept.server -Players @{ P1 = $kept.P1; P2 = $kept.P2 } -Parts $aggroParts
$observed.aggro.facts = $judged.Facts
# Completed: the parts whose own result is in the record.
$own = @{ native = 'native', 'control'; assign = 'assign-P1-camera', 'assign-P2-camera'; attract = 'attract-P1', 'attract-P2'; noah = 'excluded', 'letIn' }
foreach ($part in $aggroParts) {
    $left = if ($part -eq 'own') { [bool]@($kept.P1 | Where-Object { $_ -match ' event=aggro ' }).Count } elseif ($own[$part]) { !@($own[$part] | Where-Object { !$judged.Facts.Contains($_) }).Count }
    $void = @($judged.Invalid | Where-Object { $_ -like $(if ($part -eq 'noah') { 'noah-*' } else { "$part-*" }) }).Count
    if ($left -and !$void) { $Result.Add("e:$part") }
}
Check 'e: the record passes Assert-Aggro' (!$judged.Failures.Count) "$($judged.Failures -join '; ')"
foreach ($m in $judged.Invalid) { Step "INVALID (neither a pass nor a fail): $m" }
foreach ($w in $all) { Remove-Item -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') -Force }
