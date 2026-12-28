# Case k of the Sandbox part (the body of its Invoke-CaseK): v0.5.2-b step 08, whom an enemy goes for.
# Parts, by NOAH_TARGET_PARTS (all when empty); each judges its own records and can be run alone:
#   near    a held enemy; the players swap distances, stand on opposite sides and at nearly the same distance
#   moving  both walk side by side past a held enemy
#   pull    each player, standing farther off, hits it; a second attacker and fire are case i's fight
#   chase   the enemy free to move: it goes after a player who hit it and went far off, then turns back
#   attacks the enemy acts: whom each attack starts at and which way it faces, in all three processes
#   gone    the target dies; then the link of a player who has pulled is cut
# Judged by Assert-Aim.ps1. Players and enemies are placed with developer commands; every hit is a player's own attack.
. "$PSScriptRoot\Assert-Aim.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'near', 'moving', 'pull', 'chase', 'attacks', 'gone' })
Step "==== case k: enemy targets ($($parts -join ', ')) ===="
Clear-Drivers
$observed.targets = [ordered]@{}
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
    $r = Dev 'server' "room $map"; Check "k: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "k: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Start-Sleep 4
}
function Put([string]$gen, [double]$x) { foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w ("hit move $gen {0} 0.02" -f $x.ToString('F2', $inv))) } }
# A player's Noah is put beside an enemy (the game's own warp).
function Beside([string]$who, [string]$gen, [double]$dx) {
    $line = @(Enemies-Of $who | Where-Object { $_ -match " gen=$gen " })[-1]
    if (!$line) { Check "k: $who has $gen" $false 'not in its list'; return }
    $r = Dev $who ("ai near {0} {1}" -f (Value $line 'h'), $dx.ToString('F2', $inv))
    Step "k: $who beside $gen`: $r"
}
# One press of the attack button, turned towards the enemy first. $way is where the enemy is: -1 left, 1 right.
function Swing([string]$who, [int]$way) { Send-Driver $who "seq $way 0 50; 0 0 60; 0 0 80 X; 0 0 150" }
function New-Records {
    foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); [void](Dev $w 'ai on') }
    foreach ($w in $all) { [void](Dev $w 'hit on') }
}
function Judge([string]$tag, [string[]]$require, [switch]$NoAttacks) {
    Keep-Records "k-$tag"
    $records = @{}; foreach ($w in $all) { $records[$w] = Lines-Of $w ' event=(ai-\S+|verdict|spawn|death|left|removed|forced) ' }
    $r = Test-Aim -Records $records -Require $require -NoAttacks:$NoAttacks
    Step "k: $tag counted $($r.Counts | ConvertTo-Json -Compress)"
    foreach ($n in $r.Notes) { Step "k: $tag MEASURE $n" }
    $observed.targets[$tag] = [ordered]@{ counts = $r.Counts; notes = @($r.Notes); failures = @($r.Failed | Select-Object -First 40) }
    Check "k: $tag`: every target is the one the rule gives, and what the part has to show happened" $r.Passed "$($r.Failed.Count) failures; $(@($r.Failed | Select-Object -First 5 | ForEach-Object { "$($_.Kind): $($_.What)" }) -join '; ')"
    foreach ($c in Test-AimControls -Records $records -NoAttacks:$NoAttacks) {
        if (!$c.Judged) { continue }
        Check "k: $tag`: the checker refuses an altered copy ($($c.Name))" $c.Refused "$($c.Why)"
        if ($c.Refused) { $refused[$c.Name] = $true }
    }
}
$refused = @{}

# Lilliputs: the starting ones on foot, then an archer for each, whose attack reaches from farther off.
foreach ($w in 'P1', 'P2') {
    foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
    Check "k: $w takes the starting Lilliputs on foot" ([bool]@(Traced-Of $w '^Native local equipment \[ ').Count) "$(@(Traced-Of $w '^Native local equipment')[-1])"
    $r = Dev $w 'hit give sm_ChrArc0' 30; Check "k: $w is given Arc0" ($r -match '^dev: done') $r
    Start-Sleep 2; Wait-Play $w
    $r = Dev $w 'hit keep on'; Check "k: $w's Noah is kept alive" ($r -match '^dev: done') $r
}
$had = @(Traced-Of 'server' '^dev: ai param ').Count
[void](Dev 'server' 'ai params' 30)
$rows = @(@(Traced-Of 'server' '^dev: ai param ') | Select-Object -Skip $had)
$observed.targets.moveFirst = @($rows | Where-Object { $_ -match ' movefirst=1 ' } | ForEach-Object { "$_" -replace '^dev: ai param ' })
Step "k: MEASURE $($rows.Count) rows of enemy settings, $($observed.targets.moveFirst.Count) move first: $($observed.targets.moveFirst -join '; ')"

# One rat in the platformless room, held still, with much HP.
if ((Room 'server') -notmatch 'ma_0101_C_02_01') { Move-Room 'ma_0101_C_02_01' }
[void](Dev 'server' 'freeze off')
$r = Dev 'server' 'thin 1'
$kept = @([regex]::Match($r, 'kept=(\S*)').Groups[1].Value -split ',' | Where-Object { $_ })
if ([regex]::Match($r, 'rats=(\d+)').Groups[1].Value -ne '1') {
    $next = [int]([regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value)
    foreach ($w in 'P1', 'P2') { [void](Dev $w "register ChrRat0_E $next") }
    $r = Dev 'server' 'spawn ChrRat0_E 1' 30; Check 'k: the server spawns a rat' ($r -match '^dev: (done|started)') $r
    Settle 6000
    $kept = @('dev_{0:D4}' -f $next)
}
$gen = $kept[0]
Check 'k: the room has its one enemy and is not cleared' ([bool]$gen -and $kept.Count -eq 1) "$($kept -join ' ') $r"
$r = Dev 'server' 'freeze on'; Check 'k: the server holds the room still' ($r -match '^dev: done') $r
foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w 'hit tough 30000') }
Settle 3000
$at = -0.5
Put $gen $at

$ended = ''
# The dry run answers this itself, so that it walks through every part.
function Failed-Since([int]$from) { [bool]@($checks | Select-Object -Skip $from | Where-Object { !$_.passed }).Count }
if ($parts -ccontains 'pull') {
    $from = $checks.Count
    Step '== k: pull =='
    Put $gen $at; Beside 'P1' $gen -0.5; Beside 'P2' $gen 2; Settle 4000
    New-Records
    # P2 stands farther off than the margin, to the right, and hits; then P1 in the same place.
    foreach ($far in 'P2', 'P1') {
        $near = if ($far -eq 'P2') { 'P1' } else { 'P2' }
        $slot = $far.Substring(1)
        Put $gen $at; Beside $near $gen -0.5; Beside $far $gen 2; Settle 4000
        foreach ($i in 1..3) {
            $before = @(Lines-Of 'server' " event=verdict .* player=$slot refused=- type=hit ").Count
            Beside $far $gen 2; Settle 500
            Swing $far -1
            Settle 5000
            $got = @(Lines-Of 'server' " event=verdict .* player=$slot refused=- type=hit ").Count - $before
            Step "k: $far's swing $i from 2 units: $got accepted hits"
        }
    }
    Judge 'pull' @('enemies=1', 'pullsP1=3', 'pullsP2=3', 'returnsP1=1', 'returnsP2=1', 'takeovers=2', 'farPullsP1=1', 'farPullsP2=1') -NoAttacks
    $Result.Add('k:pull')
    if (Failed-Since $from) { $ended = 'pull' }
}

if (!$ended -and $parts -ccontains 'near') {
    Step '== k: near =='
    Beside 'P1' $gen -1; Beside 'P2' $gen 3; Settle 5000
    New-Records
    # P1's and P2's places beside the enemy, in turn.
    foreach ($p in @(@(-1, 3), @(3, -1), @(-1, 3), @(2.6, 1), @(1, 2.6), @(-1.5, 1.5), @(-1.5, 1.2), @(-1.5, 0.7), @(-1.5, 1.7), @(-1.5, 2.4), @(-2.2, 1.5), @(-1.3, 1.5), @(-1.8, 1.5))) {
        Put $gen $at; Beside 'P1' $gen $p[0]; Beside 'P2' $gen $p[1]; Settle 1500
    }
    Judge 'near' @('enemies=1', 'toP1=2', 'toP2=2', 'held=20') -NoAttacks
    $Result.Add('k:near')
}

if (!$ended -and $parts -ccontains 'moving') {
    Step '== k: moving =='
    Put $gen $at; Beside 'P1' $gen -2.5; Beside 'P2' $gen -2.2; Settle 2000
    New-Records
    foreach ($i in 1..3) {
        foreach ($way in 1, -1) {
            foreach ($w in 'P1', 'P2') { Send-Driver $w "seq $way 0 700; 0 0 100" }
            Settle 1500
        }
    }
    Judge 'moving' @('enemies=1', 'held=5') -NoAttacks
    $Result.Add('k:moving')
}

if (!$ended -and $parts -ccontains 'chase') {
    Step '== k: chase =='
    foreach ($far in 'P2', 'P1') {
        $near = if ($far -eq 'P2') { 'P1' } else { 'P2' }
        $slot = $far.Substring(1)
        [void](Dev 'server' 'freeze on')
        Put $gen -2.5; Beside $near $gen -0.8; Beside $far $gen 1.5; Settle 4000
        New-Records
        $h = Value (@(Enemies-Of $far | Where-Object { $_ -match " gen=$gen " })[-1]) 'h'
        $before = @(Lines-Of 'server' " event=verdict .* player=$slot refused=- type=hit ").Count
        Swing $far -1
        $end = (Get-Date).AddSeconds(2)
        while (@(Lines-Of 'server' " event=verdict .* player=$slot refused=- type=hit ").Count -eq $before -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
        # The enemy is let go and the one who hit it is put far off at once.
        [void](Dev 'server' 'freeze off')
        foreach ($dx in 9, 8, 7, 6) { $r = Dev $far ("ai near {0} {1}" -f $h, $dx); if ($r -match '^dev: done') { break } }
        Step "k: $far hit and went off: $r"
        Settle 6000
        [void](Dev 'server' 'freeze on')
        $lines = Lines-Of 'server' " event=(ai-aim|verdict) .* gen=$gen "
        $hit = @($lines | Where-Object { $_ -match " event=verdict .* player=$slot refused=- type=hit " })[0]
        if (!$hit) { Check "k: $far's hit counts before it goes off" $false ''; continue }
        $t = [long](Value " $hit" 'utc')
        $during = @($lines | Where-Object { $_ -match ' event=ai-aim ' -and [long](Value " $_" 'utc') -ge $t -and [long](Value " $_" 'utc') -lt $t + 3000 })
        $d = @($during | ForEach-Object { [double]::Parse((Value $_ "d$slot"), $inv) })
        $most = ($d | Measure-Object -Maximum).Maximum
        Step "k: chase MEASURE $far stood $($most) units off at most; the enemy was $($d[-1]) from them when the pull ended"
        # Measured, not checked: whether it gets anywhere in 3 s is up to what the game's enemy was doing (an attack under
        # way, its cool-down, its walking pace).
        Judge "chase-$far" @("pullsP$slot=1", "returnsP$slot=1") -NoAttacks
    }
    $Result.Add('k:chase')
}

if (!$ended -and $parts -ccontains 'attacks') {
    Step '== k: attacks =='
    Put $gen $at; Beside 'P1' $gen -0.8; Beside 'P2' $gen 2.5; Settle 2000
    New-Records
    [void](Dev 'server' 'freeze off')
    foreach ($p in @(@(-0.8, 3), @(3, -0.8), @(0.8, -3), @(-3, 0.8), @(-0.8, 3), @(3, -0.8))) {
        Beside 'P1' $gen $p[0]; Beside 'P2' $gen $p[1]; Settle 7000
    }
    [void](Dev 'server' 'freeze on')
    Settle 2500
    Judge 'attacks' @('attacksAtP1=2', 'attacksAtP2=2', 'attacksP1=3', 'attacksP2=3')
    $Result.Add('k:attacks')
}

if (!$ended -and $parts -ccontains 'gone') {
    Step '== k: gone =='
    Step 'k: a target that goes'
    # P2 gets an accessory with which it lives once more, so that it can die as the target and still be there afterwards.
    $had = @(Traced-Of 'P2' '^dev: hit accessory ').Count
    [void](Dev 'P2' 'hit accessories Continue')
    $doll = @(@(Traced-Of 'P2' '^dev: hit accessory ') | Select-Object -Skip $had | ForEach-Object { Value $_ 'item' })[-1]
    Check 'k: the game has an accessory for an extra life' ([bool]$doll) "$doll"
    [void](Dev 'P2' "give accessory $doll"); Settle 2000; Wait-Play 'P2'
    Put $gen $at; Beside 'P1' $gen 4; Beside 'P2' $gen -0.8; Settle 4000
    New-Records
    Step 'k: the target dies'
    $r = Dev 'P2' 'hit keep off'; Check 'k: P2''s Noah can die again' ($r -match '^dev: done') $r
    [void](Dev 'P2' 'dmg on'); $r = Dev 'P2' 'dmg hp 1'; Check 'k: P2''s HP is set to 1 (developer)' ($r -match '^dev: done') $r
    Settle 1500
    [void](Dev 'server' 'freeze off')
    $end = (Get-Date).AddSeconds(40); $dead = $false; $try = 0
    while (!$dead -and (Get-Date) -lt $end) {
        Settle 1000
        $dead = [bool]@(Lines-Of 'server' ' event=ai-aim .* p2=1,\S*,0,[1-9]').Count
        if (!$dead -and ++$try % 8 -eq 0) { Beside 'P2' $gen ([double[]](1.6, -1.6, 0.8, -0.8))[($try / 8) % 4] }
    }
    [void](Dev 'server' 'freeze on')
    Check 'k: an enemy''s own attack takes all of P2''s HP' $dead ''
    Settle 12000; Wait-Play 'P2' 90
    $r = Dev 'P2' 'hit keep on'; Check 'k: P2''s Noah is kept alive again' ($r -match '^dev: done') $r
    # Last: a player whose link was lost stays out of the fight until it can come in safely (S41).
    Step 'k: the link of a player who has pulled is cut'
    Put $gen $at; Beside 'P1' $gen -0.5; Beside 'P2' $gen 2; Settle 4000
    Swing 'P2' -1; Start-Sleep -Milliseconds 600
    Send-Driver 'P2' 'link cut 6'
    Settle 12000
    Judge 'gone' @('goneAway=1', 'gonePulled=1', 'goneDead=1') -NoAttacks
    $Result.Add('k:gone')
}

if ($ended) { Step "k: a check failed in the $ended part; the parts after it are not played" }
# The game refuses Save & Quit in an uncleared fight (S26), so the room is emptied for the part's end.
[void](Dev 'server' 'freeze off')
$r = Dev 'server' 'clear' 120; Check 'k: the room is left cleared, so that the session can be stopped' ($r -match '^dev: (done clear|refused: this room is already clear)') $r

# A rule's altered copy has to have been refused in some part that ran. The copies that need two attackers or a burn are
# asked in case i's fight, which has both.
if ($parts.Count -eq 6 -and !$ended) {
    $missing = @('data', 'nearest', 'hold', 'pull', 'return', 'takeover', 'gone', 'attack, facing', 'attack, player', 'require' | Where-Object { !$refused[$_] })
    Check 'k: each rule of the checker has refused an altered copy' (!$missing.Count) ($missing -join '; ')
}
