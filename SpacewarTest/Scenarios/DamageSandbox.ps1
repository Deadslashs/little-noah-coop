# Case j of the Sandbox part (the body of its Invoke-CaseJ): v0.5.2-b step 07, damage and healing of a player, once.
# Parts, by NOAH_DMG_PARTS (all when empty); each makes its own room and can be run alone:
#   strike  an enemy strikes P1, then P2, then both, then one from all sides; repeats and forged messages; a late number.
#           Judged by Assert-Damage.ps1 over the three records, with its altered copies
#   status  an enemy that sets a status on a player: its ticks, its end, what the partner sees
#   heal    a herb, the potion button, healing raised by a passive, healing on a kill and on a clear
#   lethal  an enemy's hit kills P2, who has an extra life, and then P1, who has none
#   solo    P1 alone out of co-op: an enemy strikes, a herb heals, nothing is told
# Enemies and players are placed with developer commands; every hit on a Noah is an enemy's own attack. Developer HP
# settings ("dmg hp") prepare a state and are recorded as such.
. "$PSScriptRoot\Assert-Damage.ps1"
$parts = @(if ($AskedParts) { $AskedParts -split ',' | Where-Object { $_ } } else { 'strike', 'status', 'heal', 'lethal', 'solo' })
Step "==== case j: damage and healing of a player ($($parts -join ', ')) ===="
Clear-Drivers
$observed.damage = [ordered]@{}
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
foreach ($w in $all) { $r = Dev $w 'dmg on'; Check "j: $w records its Noahs" ($r -match '^dev: done') $r; [void](Dev $w 'ai on') }
function Lines-Of([string]$who, [string]$pattern) { @(Read-Combat $drivers[$who] $pattern) }
function Damage-Records { $r = @{}; foreach ($w in $all) { $r[$w] = Lines-Of $w ' event=(nh|nhit|popup|hsent|hrelay|harrived|hshown|hjudged|nset) ' }; $r }
function Settle([int]$ms = 1500) { Start-Sleep -Milliseconds $ms; & $global:NoahGuard }
# Noahs in one process: who -> @{hp; x; y}.
function Noahs([string]$who) {
    $had = @(Traced-Of $who '^dev: dmg noah who=').Count
    [void](Dev $who 'dmg noahs')
    $map = @{}
    foreach ($l in @(Traced-Of $who '^dev: dmg noah who=') | Select-Object -Skip $had) { $map[(Value $l 'who')] = @{ hp = [int](Value $l 'hp'); x = [double](Value $l 'x'); y = [double](Value $l 'y') } }
    $map
}
function Own-Hp([string]$who) { (Noahs $who).own.hp }
function Set-Hp([string]$who, [int]$hp) { $r = Dev $who "dmg hp $hp"; Check "j: $who's HP is set to $hp (developer)" ($r -match '^dev: done') $r; Settle 800 }
# This game's enemies: its own handle, record and place.
function Enemies-Of([string]$who) {
    $had = @(Traced-Of $who '^dev: ai enemy').Count
    [void](Dev $who 'ai list')
    @(@(Traced-Of $who '^dev: ai enemy') | Select-Object -Skip $had)
}
# A fight room that is not cleared: in a cleared one the game takes no HP from a Noah. Of the room's own enemies only
# <count> are left, held still until a strike; another kind is spawned beside them.
function Move-Room([string]$map) {
    Mark 'P1', 'P2' 'travel'
    $from = Room 'server'
    $r = Dev 'server' "room $map"; Check "j: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "j: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Start-Sleep 4
}
function Thin([string]$who, [int]$keep) {
    $r = Dev $who "thin $keep"
    [pscustomobject]@{ Rats = [int][regex]::Match($r, 'rats=(\d+)').Groups[1].Value; Cleared = [regex]::Match($r, 'cleared=(\d)').Groups[1].Value; Kept = @([regex]::Match($r, 'kept=(\S*)').Groups[1].Value -split ',' | Where-Object { $_ }) }
}
function Arena([string]$chara = 'ChrRat0_E', [int]$count = 1, [string]$map = '') {
    [void](Dev 'server' 'freeze off')
    if ($map) { if ((Room 'server') -notmatch [regex]::Escape($map)) { Move-Room $map } }
    $left = Thin 'server' $(if ($chara -eq 'ChrRat0_E') { $count } else { 1 })
    if (!$map -and ($left.Cleared -ne '0' -or !$left.Kept.Count)) {
        $had = @(Traced-Of 'server' '^dev: room key=').Count
        [void](Dev 'server' 'rooms')
        $offered = @(@(Traced-Of 'server' '^dev: room key=') | Select-Object -Skip $had | Where-Object { $_ -match 'content=None monsterhouse=0 cleared=False' } | ForEach-Object { Value $_ 'map' })
        $next = @(@('ma_0101_C_02_01', 'ma_0101_A_02_01', 'ma_0101_A_03_01') + $offered | Where-Object { $offered -contains $_ -and $_ -ne 'ma_0101_C_03_01' })[0]
        Check 'j: the stage has another fight room that is not cleared' ([bool]$next) "$($offered -join ' ')"
        Move-Room $next
        $left = Thin 'server' $(if ($chara -eq 'ChrRat0_E') { $count } else { 1 })
    }
    Step "j: room $(Room 'server'), cleared=$($left.Cleared), left: $($left.Kept -join ' ')"
    Settle 4000
    [void](Dev 'server' 'freeze on')
    $gens = @($left.Kept)
    $add = if ($chara -eq 'ChrRat0_E') { $count - $left.Rats } else { $count }
    if ($add -gt 0) {
        [void](Dev 'server' 'freeze off')
        $next = [int]([regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value)
        foreach ($w in 'P1', 'P2') { foreach ($i in 0..($add - 1)) { [void](Dev $w "register $chara $($next + $i)") } }
        $r = Dev 'server' "spawn $chara $add" 30; Check "j: the server spawns $add $chara" ($r -match '^dev: (done|started)') $r
        Settle 6000
        [void](Dev 'server' 'freeze on')
        $new = @(foreach ($i in 0..($add - 1)) { 'dev_{0:D4}' -f ($next + $i) })
        $gens = if ($chara -eq 'ChrRat0_E') { $gens + $new } else { $new }
        # A stronger enemy kept only so that the room stayed uncleared goes, now that there are rats.
        if ($chara -eq 'ChrRat0_E' -and $left.Rats -lt $left.Kept.Count) {
            [void](Dev 'server' 'freeze off'); $gens = @((Thin 'server' $count).Kept); Settle 3000; [void](Dev 'server' 'freeze on')
        }
    }
    @($gens)
}
function Put([string]$gen, [double]$x) {
    if ((Room 'server') -notmatch 'ma_0101_C_02_01') { return }
    foreach ($w in 'server', 'P1', 'P2') { [void](Dev $w ("hit move $gen {0} 0.02" -f $x.ToString('F2', [Globalization.CultureInfo]::InvariantCulture))) }
}
# A player's Noah is put beside an enemy (the game's own warp).
function Beside([string]$who, [string]$gen, [double]$dx) {
    $line = @(Enemies-Of $who | Where-Object { $_ -match " gen=$gen " })[-1]
    if (!$line) { Check "j: $who has $gen" $false 'not in its list'; return }
    $r = Dev $who ("ai near {0} {1}" -f (Value $line 'h'), $dx.ToString('F2', [Globalization.CultureInfo]::InvariantCulture))
    Step "j: $who beside $gen`: $r"
}
function Losses([string]$who) { @(Lines-Of $who ' event=nhit at=\S+ who=own of=1/.*calls=damage:[1-9]') }
# The enemies act until $until says enough or the time is up, then they are held again. Returns the new losses.
# $again puts the Noah at another distance every 8 s: an enemy that stands too close can chase for minutes and never swing.
function Unleash([int]$seconds, [scriptblock]$until, [scriptblock]$again = $null) {
    $before = @{ P1 = @(Losses 'P1').Count; P2 = @(Losses 'P2').Count }
    [void](Dev 'server' 'freeze off')
    $end = (Get-Date).AddSeconds($seconds)
    $next = (Get-Date).AddSeconds(8); $try = 0
    do {
        Start-Sleep -Milliseconds 700; & $global:NoahGuard
        if ($again -and (Get-Date) -ge $next) { [void](& $again ([double[]](1.6, 2.4, 0.8, -1.6))[$try++ % 4]); $next = (Get-Date).AddSeconds(8) }
        $new = @{ P1 = @(@(Losses 'P1') | Select-Object -Skip $before.P1); P2 = @(@(Losses 'P2') | Select-Object -Skip $before.P2) }
    } while (!(& $until $new) -and (Get-Date) -lt $end)
    [void](Dev 'server' 'freeze on')
    Settle 2500
    @{ P1 = @(@(Losses 'P1') | Select-Object -Skip $before.P1); P2 = @(@(Losses 'P2') | Select-Object -Skip $before.P2) }
}
function Judge([string]$tag) {
    Keep-Records $tag
    $records = Damage-Records
    $judged = Get-NoahDamage $records
    function Span($a) { if ($a.Count) { $s = @($a | Sort-Object); "$($s[0])..$($s[-1]), median $($s[[int]($s.Count / 2)]) over $($s.Count)" } else { 'none' } }
    $observed.damage[$tag] = [ordered]@{ counts = $judged.Counts; failures = $judged.Failures; partnerMs = @($judged.Delays.partner); serverMs = @($judged.Delays.server); protectionMs = @($judged.Windows); blinkStartMs = @($judged.Delays.blinkFrom); blinkEndMs = @($judged.Delays.blinkUntil) }
    Step "j: $tag counted $($judged.Counts | ConvertTo-Json -Compress)"
    Step "j: $tag blinking and status on the partner's copy starts (ms) $(Span $judged.Delays.blinkFrom) and ends $(Span $judged.Delays.blinkUntil) after the struck game's"
    Step "j: $tag delay to the partner's copy (ms) $(Span $judged.Delays.partner); to the server (ms) $(Span $judged.Delays.server); protection after a hit (ms) $(Span $judged.Windows)"
    Check "j: $tag`: every loss and heal once, in the struck game only, and shown to the partner" (!$judged.Failures.Count) "$($judged.Failures.Count) failures; $(@($judged.Failures | Select-Object -First 6) -join '; ')"
    @{ Records = $records; Judged = $judged }
}
# Records are per part: the recorder starts anew so that a part judges its own.
function New-Records {
    foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); [void](Dev $w 'dmg on'); [void](Dev $w 'ai on') }
}

if ($parts -ccontains 'strike') {
    Step '== j: strike =='
    $gen = @(Arena 'ChrRat0_E' 1 'ma_0101_C_02_01')[0]
    New-Records
    foreach ($w in 'P1', 'P2') {
        $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
        foreach ($n in 1, 2) {
            Set-Hp 'P1' 100; Set-Hp 'P2' 100
            Put $gen -2
            Beside $other $gen 6; Beside $w $gen 0.8
            $got = Unleash 40 { param($new) $new[$w].Count -ge 1 } { param($dx) Beside $w $gen $dx }
            Check "j: an enemy's own attack takes HP from $w, and none from $other (strike $n)" ($got[$w].Count -ge 1 -and !$got[$other].Count) "$($got[$w].Count) losses for $w, $($got[$other].Count) for $other; $($got[$w][0])"
            if ($got[$w].Count) { Check "j: the attack is $gen's own" ((Value $got[$w][0] 'attacker') -eq $gen) "$($got[$w][0])" }
        }
    }
    Step 'j: both beside one enemy'
    $both = $false; $one = $null
    foreach ($n in 1..4) {
        Set-Hp 'P1' 100; Set-Hp 'P2' 100
        Put $gen -2; Beside 'P1' $gen 0.8; Beside 'P2' $gen 0.8
        $got = Unleash 20 { param($new) $new.P1.Count -ge 1 -and $new.P2.Count -ge 1 } { param($dx) Beside 'P1' $gen $dx; Beside 'P2' $gen $dx }
        if ($got.P1.Count -and $got.P2.Count) {
            $swings = Lines-Of 'server' ' event=ai-action '
            $one = Test-NoahOneSwing $got.P1[0] $got.P2[0] $swings
            Step "j: try $n`: P1 $($got.P1.Count) and P2 $($got.P2.Count) losses; $($one.Text)"
            if ($one.One) { $both = $true; break }
        }
    }
    Check 'j: one swing takes HP from both Noahs, each in its own game' $both "$($one.Text)"
    if ($both) { foreach ($c in (Test-NoahSwingControls $got.P1[0] $got.P2[0] $swings).GetEnumerator()) { Check "j: the one-swing rule, $($c.Key)" $c.Value '' } }
    Step 'j: one Noah among several enemies'
    $gens = @(Arena 'ChrRat0_E' 6)
    foreach ($w in 'P1', 'P2') {
        Set-Hp 'P1' 100; Set-Hp 'P2' 100
        $i = 0; foreach ($g in $gens) { Put $g (-1.5 + 0.5 * $i); $i++ }
        Beside $(if ($w -eq 'P1') { 'P2' } else { 'P1' }) $gens[0] 8; Beside $w $gens[2] 0.2
        $had = @(Lines-Of $w ' event=nhit at=\S+ who=own .*calls=- .*protectedBefore=(?!0\.00|-)').Count
        $lastLoss = 0
        $got = Unleash 60 { param($new)
            if ($new[$w].Count -gt $lastLoss) { $lastLoss = $new[$w].Count; Beside $w $gens[$lastLoss % $gens.Count] 0.1 }
            $new[$w].Count -ge 3 -and @(Lines-Of $w ' event=nhit at=\S+ who=own .*calls=- .*protectedBefore=(?!0\.00|-)').Count -gt $had
        } { param($dx) if ((Own-Hp $w) -lt 45) { Set-Hp $w 100 }; Beside $w $gens[2] ($dx * 0.25) }
        $held = @(Lines-Of $w ' event=nhit at=\S+ who=own .*calls=- .*protectedBefore=(?!0\.00|-)').Count - $had
        Check "j: $w takes a hit after the protection ends" ($got[$w].Count -ge 2) "$($got[$w].Count) losses"
        Check "j: a hit on $w inside the protection takes nothing" ($held -gt 0) "$held hits refused by the protection"
    }

    Step 'j: repeats and forgeries'
    foreach ($w in 'P1', 'P2') {
        $slot = [int]$w.Substring(1); $other = 3 - $slot
        $k = @(Lines-Of $w ' event=hsent .* forged=0 .* what=(0|32) .* cause=2 ')[-1]
        Check "j: there is a message of $w's to send again" ([bool]$k) "$k"
        if (!$k) { continue }
        $shownBefore = @(Lines-Of "P$other" ' event=hshown ').Count
        foreach ($f in @(@('same', 'late', 'the same message again'), @("new slot=$other", "for_P$($other)'s_character", "a message for the other player's Noah"))) {
            $had = @(Lines-Of 'server' " event=hjudged at=\S+ player=$slot ").Count
            $r = Dev $w "dmg forge $(Value $k 'k') $($f[0])"; Settle
            $v = @(@(Lines-Of 'server' " event=hjudged at=\S+ player=$slot ") | Select-Object -Skip $had)
            Check "j: $w, $($f[2]) is refused" ($r -match '^dev: done' -and $v.Count -eq 1 -and (Value $v[0] 'refused') -eq $f[1]) "$($f[0]): $(if ($v.Count) { Value $v[0] 'refused' } else { 'no verdict' })"
        }
        Check "j: P$other shows nothing for $w's forgeries" (@(Lines-Of "P$other" ' event=hshown ').Count -eq $shownBefore) ''
    }
    $judged = Judge 'j-strike'
    foreach ($c in (Test-NoahDamageControls $judged.Records).GetEnumerator()) { Check "j: the checker refuses $($c.Key)" $c.Value '' }
    $observed.damage.protection = @($judged.Judged.Windows)

    # After the judged records: what follows is meant to be dropped.
    Step 'j: a message of the previous room, and a number that comes late'
    # Taken before the room is left: these are the messages of this room.
    $old = @{}; foreach ($w in 'P1', 'P2') { $old[$w] = @(Lines-Of $w ' event=hsent .* forged=0 .* what=(0|32) .* cause=2 ')[-1] }
    Arena 'ChrRat0_E' 1 'ma_0101_C_03_01' | Out-Null
    foreach ($w in 'P1', 'P2') {
        $slot = [int]$w.Substring(1)
        $k = $old[$w]
        $had = @(Lines-Of 'server' " event=hjudged at=\S+ player=$slot ").Count
        if ($k) { $r = Dev $w "dmg forge $(Value $k 'k') new"; Settle }
        $v = @(@(Lines-Of 'server' " event=hjudged at=\S+ player=$slot ") | Select-Object -Skip $had)
        Check "j: $w, a message of the previous room is refused" ($v.Count -eq 1 -and (Value $v[0] 'refused') -eq 'from_another_room') "$($v[0])"
    }
    $gen = @(Arena 'ChrRat0_E' 1 'ma_0101_C_02_01')[0]
    foreach ($w in 'P1', 'P2') {
        $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
        Set-Hp 'P1' 100; Set-Hp 'P2' 100; Put $gen -2; Beside $other $gen 6; Beside $w $gen 0.8
        [void](Tell $w 'move slow 1500 0 0' '^move: ')
        Settle 3000
        $had = @(Lines-Of $other ' event=hshown ').Count
        $got = Unleash 50 { param($new) $new[$w].Count -ge 1 } { param($dx) Beside $w $gen $dx }
        [void](Tell $w 'move slow off' '^move: '); Settle 3000
        $late = @(@(Lines-Of $other ' event=hshown ') | Select-Object -Skip $had)
        Check "j: $w's number is dropped by $other when it arrives more than a second late" ($got[$w].Count -ge 1 -and $late.Count -ge 1 -and !@($late | Where-Object { (Value $_ 'dropped') -ne 'late' }).Count) "$($got[$w].Count) losses; $(@($late | ForEach-Object { Value $_ 'dropped' }) -join ' ')"
    }
    $Result.Add('j:strike')
}

if ($parts -ccontains 'status') {
    Step '== j: status =='
    $gens = @(Arena 'ChrGag0_E' 2)
    $gen = $gens[0]
    New-Records
    foreach ($w in 'P1', 'P2') {
        $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
        Set-Hp 'P1' 100; Set-Hp 'P2' 100
        Put $gens[0] -2; if ($gens.Count -gt 1) { Put $gens[1] 1 }; Beside $other $gens[-1] 7; Beside $w $gen 1.5
        $had = @(Lines-Of $w ' event=nhit at=\S+ who=own .*attackerType=StatusEffect ').Count
        $got = Unleash 90 { param($new) $new[$w].Count -ge 1 -and @(Lines-Of $w ' event=nhit at=\S+ who=own .*attackerType=StatusEffect ').Count -gt $had } { param($dx) foreach ($p in 'P1', 'P2') { if ((Own-Hp $p) -lt 50) { Set-Hp $p 100 } }; Beside $w $gen (1.5 * $dx) }
        Settle 12000
        $ticks = @(@(Lines-Of $w ' event=nhit at=\S+ who=own .*attackerType=StatusEffect ') | Select-Object -Skip $had)
        Check "j: a status from an enemy ticks on $w" ($ticks.Count -ge 2) "$($ticks.Count) ticks; $($ticks[0])"
        Settle 3000
        $after = @(@(Lines-Of $w ' event=nhit at=\S+ who=own .*attackerType=StatusEffect ') | Select-Object -Skip ($had + $ticks.Count))
        Check "j: $w's status ends" (!$after.Count) "$($after.Count) ticks after"
        $flash = { param($who, $noah) @(Lines-Of $who " event=nh at=\S+ who=$noah " | ForEach-Object { (Value $_ 'flash') -split ',' } | Where-Object { $_ -and $_ -ne '-' } | Sort-Object -Unique) }
        $mine = & $flash $w 'own'; $theirs = & $flash $other 'partner'
        Step "j: character effects seen on $w's Noah: $($mine -join ' '); on $other's copy of it: $($theirs -join ' ')"
        $missing = @($mine | Where-Object { $theirs -notcontains $_ })
        if ($missing.Count) { Finding "$other's copy of $w never showed the character effect(s) $($missing -join ' ') that $w's Noah had" }
    }
    [void](Judge 'j-status')
    $Result.Add('j:status')
}

if ($parts -ccontains 'heal') {
    Step '== j: heal =='
    $gen = @(Arena 'ChrRat0_E' 1)[0]
    New-Records
    $had = @(Traced-Of 'P1' '^dev: item id=').Count
    [void](Dev 'P1' 'items type=Drop')
    $drops = @(@(Traced-Of 'P1' '^dev: item id=') | Select-Object -Skip $had | ForEach-Object { Value $_ 'id' })
    Step "j: the game's Drop items: $($drops -join ' ')"
    $herb = $null
    Set-Hp 'P1' 30
    foreach ($id in $drops) {
        [void](Dev 'P1' "give item $id"); Settle 2000; Wait-Play 'P1'
        if ((Own-Hp 'P1') -gt 30) { $herb = $id; break }
    }
    Check 'j: one of them is a herb that heals' ([bool]$herb) "$herb"
    foreach ($w in 'P1', 'P2') {
        Set-Hp $w 30
        [void](Dev $w "give item $herb"); Settle 2000; Wait-Play $w
        $now = Own-Hp $w
        Check "j: a herb heals $w" ($now -gt 30 -and $now -le 100) "30 -> $now"
        Set-Hp $w 90
        [void](Dev $w "give item $herb"); Settle 2000; Wait-Play $w
        $now = Own-Hp $w
        Check "j: a herb never takes $w above the most HP" ($now -eq 100) "90 -> $now"
    }
    # An accessory of the game's own that does this, if it has one.
    function Accessory([string]$who, [string]$type) {
        $had = @(Traced-Of $who '^dev: hit accessory ').Count
        [void](Dev $who "hit accessories $type")
        @(@(Traced-Of $who '^dev: hit accessory ') | Select-Object -Skip $had | ForEach-Object { Value $_ 'item' })[-1]
    }
    # A passive of the game's own that does this, where no accessory does.
    function Passive([string]$who, [string]$type) {
        $had = @(Traced-Of $who '^dev: passive id=').Count
        [void](Dev $who "passives $type")
        @(@(Traced-Of $who '^dev: passive id=') | Select-Object -Skip $had | ForEach-Object { Value $_ 'id' })[-1]
    }
    function Grant([string]$type, [string]$who) {
        $item = Accessory $who $type
        if ($item) { return "accessory $item" }
        $id = Passive $who $type
        if ($id) { return "passive $id" }
    }
    $up = Grant 'HealUp' 'P2'
    if ($up) {
        Set-Hp 'P2' 10; [void](Dev 'P2' "give item $herb"); Settle 2000; Wait-Play 'P2'; $plain = (Own-Hp 'P2') - 10
        [void](Dev 'P2' "give $up"); Settle 2000; Wait-Play 'P2'; Set-Hp 'P2' 10; [void](Dev 'P2' "give item $herb"); Settle 2000; Wait-Play 'P2'; $raised = (Own-Hp 'P2') - 10
        Check "j: P2's healing raised by $up reaches the others as healed" ($raised -gt $plain) "plain $plain, raised $raised"
    } else { Finding 'nothing the game has gives HealUp' }

    # Heal on kill: who is healed when the partner kills. Both carry it; each kill is one player's alone, both directions.
    $onKill = Grant 'DefeatHeal' 'P1'
    if ($onKill) {
        foreach ($w in 'P1', 'P2') { $r = Dev $w "give $onKill"; Check "j: $w has $onKill (heal on kill)" ($r -match '^dev: (done|started)') $r; Settle 2000; Wait-Play $w }
        foreach ($w in 'P2', 'P1', 'P2', 'P1') {
            $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
            $g = @(Arena 'ChrRat0_E' 1)[0]
            Set-Hp 'P1' 40; Set-Hp 'P2' 40
            Put $g -2; Beside $other $g 7; Beside $w $g 0.8
            [void](Dev 'server' "hit weaken 1 $g")
            Settle
            Send-Driver $w 'clear 8 stay'; Settle 9000; Send-Driver $w 'clear 0'; Settle 3000
            $p1 = Own-Hp 'P1'; $p2 = Own-Hp 'P2'
            $alive = @(Enemies-Of 'server' | Where-Object { $_ -match " gen=$g " }).Count
            Step "j: MEASURE heal on kill: $w killed $g (still on the server: $alive); HP from 40: P1 $p1, P2 $p2"
            $observed.damage["kill by $w $g"] = "P1 $p1 P2 $p2 alive $alive"
        }
    } else { Finding 'nothing the game has gives DefeatHeal' }
    # Heal on clear.
    $had = @(Traced-Of 'P1' '^dev: hit accessory ').Count
    [void](Dev 'P1' 'hit accessories ClearHeal')
    $bandage = @(@(Traced-Of 'P1' '^dev: hit accessory ') | Select-Object -Skip $had | ForEach-Object { Value $_ 'item' })[-1]
    if ($bandage) {
        foreach ($w in 'P1', 'P2') { [void](Dev $w "give accessory $bandage"); Settle 2000; Wait-Play $w }
        [void](Arena 'ChrRat0_E' 2)
        Set-Hp 'P1' 40; Set-Hp 'P2' 40
        [void](Dev 'server' 'freeze off'); $r = Dev 'server' 'clear' 120; Settle 15000
        Step "j: the server's clear: $r"
        $p1 = Own-Hp 'P1'; $p2 = Own-Hp 'P2'
        Step "j: MEASURE heal on clear ($bandage): the server cleared the room; HP from 40: P1 $p1, P2 $p2"
        $observed.damage.clearHeal = "P1 $p1 P2 $p2"
    } else { Finding 'no ClearHeal accessory was found' }
    [void](Judge 'j-heal')
    $Result.Add('j:heal')
}

function Server-Log { @(Read-ServerLogLines -Path (Join-Path $serverCopy 'BepInEx\NoahCoop-server.log')) }
if ($parts -ccontains 'lethal') {
    Step '== j: lethal =='
    $gen = @(Arena 'ChrRat0_E' 1)[0]
    New-Records
    $had = @(Traced-Of 'P2' '^dev: hit accessory ').Count
    [void](Dev 'P2' 'hit accessories Continue')
    $doll = @(@(Traced-Of 'P2' '^dev: hit accessory ') | Select-Object -Skip $had | ForEach-Object { Value $_ 'item' })[-1]
    Check 'j: the game has an accessory for an extra life' ([bool]$doll) "$doll"
    [void](Dev 'P2' "give accessory $doll"); Settle 2000; Wait-Play 'P2'
    $logged = @(Server-Log).Count
    Set-Hp 'P1' 100; Set-Hp 'P2' 1; Put $gen -2; Beside 'P1' $gen 6; Beside 'P2' $gen 0.8
    $room = Room 'server'
    $got = Unleash 40 { param($new) $new.P2.Count -ge 1 } { param($dx) Beside 'P2' $gen $dx }
    Settle 12000; Wait-Play 'P2' 90
    $said = @(Server-Log | Select-Object -Skip $logged | Where-Object { $_ -match 'lethal hit on|revived by' })
    Check 'j: the server records P2''s lethal hit and then its revival, each once' ($said.Count -eq 2 -and $said[0] -match "lethal hit on P2 by enemy $gen" -and $said[1] -match 'P2 revived') "$($said -join ' | ')"
    Check 'j: P2 is alive again in the same room, and the server''s run goes on' ((Own-Hp 'P2') -gt 0 -and (Room 'server') -eq $room -and (Room 'P2') -eq $room) "HP $(Own-Hp 'P2'); server $(Room 'server'), P2 $(Room 'P2')"

    $logged = @(Server-Log).Count
    Set-Hp 'P1' 1; Set-Hp 'P2' 100; Put $gen -2; Beside 'P2' $gen 6; Beside 'P1' $gen 0.8
    $got = Unleash 60 { param($new) $new.P1.Count -ge 1 } { param($dx) Beside 'P1' $gen $dx }
    $said = @(Server-Log | Select-Object -Skip $logged | Where-Object { $_ -match 'lethal hit on|revived by' })
    Check 'j: the server records P1''s lethal hit once, with the enemy, the amount and the room' ($said.Count -eq 1 -and $said[0] -match "lethal hit on P1 by enemy $gen .*amount=\d+ .*room=") "$($said -join ' | ')"
    Check 'j: P2 shows its copy of P1 with no HP' ((Noahs 'P2').partner.hp -eq 0) "$((Noahs 'P2').partner.hp)"
    # P2 plays on while P1's game goes through its own death: what P1's game does with it is measured, not judged.
    $p2Had = @(Losses 'P2').Count
    $logged = @(Server-Log).Count
    Set-Hp 'P2' 100; Put $gen -2; Beside 'P2' $gen 0.8
    [void](Dev 'server' 'ai off'); [void](Dev 'server' 'ai on'); $from = @(Lines-Of 'server' ' event=ai-target ').Count
    [void](Dev 'server' 'freeze off')
    $seen = [Collections.Generic.List[string]]::new()
    foreach ($i in 1..30) {
        $s = Tell 'P1' 'status' '^diag '
        $now = "state=$(Value $s 'state') room=$(Room 'P1') hp=$(Own-Hp 'P1')"
        if (!$seen.Count -or ($seen[-1] -replace '^\S+ ') -ne $now) { $seen.Add("+$($i * 3)s $now") }
        if ((Value $s 'state') -ne 'Main') { Send-Driver 'P1' 'resultclick'; Start-Sleep 1; Send-Driver 'P1' 'seq 0 0 200 A; 0 0 400' }
        Start-Sleep 2; & $global:NoahGuard
    }
    [void](Dev 'server' 'freeze on')
    foreach ($l in $seen) { Step "j: MEASURE P1's game after the lethal hit: $l" }
    $observed.damage.afterDeath = @($seen)
    Check 'j: P2 plays on: the enemy attacks it' (@(Losses 'P2').Count -gt $p2Had) "$(@(Losses 'P2').Count - $p2Had) more losses"
    Check 'j: the server''s run is still in its room' ((Room 'server') -eq $room -and (Room 'P2') -eq $room) "server $(Room 'server'), P2 $(Room 'P2')"
    $chosen = @(@(Lines-Of 'server' ' event=ai-target ') | Select-Object -Skip $from)
    Step "j: MEASURE the server's targets after P1 fell: $($chosen.Count) lines; last $($chosen[-1])"
    foreach ($l in @(Server-Log | Select-Object -Skip $logged | Where-Object { $_ -match '\[?(Players|Slots|Run)\b' } | Select-Object -First 12)) { Step "j: server: $($l -replace '^\S+ ')" }
    [void](Judge 'j-lethal')
    $Result.Add('j:lethal')
}

if ($parts -ccontains 'solo') {
    Step '== j: solo, the same build =='
    $seed = Value " $(Address 'server')" 'seed'
    if ((Room 'P1') -ne 'town' -and (Value (Tell 'P1' 'status' '^diag ') 'state') -eq 'Main') {
        [void](Tell 'P1' 'route hold on' '^route: ')
        Start-Sleep 3
        [void](Tell 'P1' 'endrun giveup' '^endrun: ')
    } else { [void](Tell 'P1' 'route hold on' '^route: ') }
    [void](Wait-ServerCondition -Context $ctx -Description 'P1 is back in its own town' -Seconds 150 -Condition {
        $state = Value (Tell 'P1' 'status' '^diag ') 'state'
        if ($state -eq 'Main' -and (Room 'P1') -eq 'town') { return $true }
        if ($state -ne 'Main') { Send-Driver 'P1' 'resultclick'; Start-Sleep 1; Send-Driver 'P1' 'seq 0 0 200 A; 0 0 400; 0 0 200 B; 0 0 200' }
        Start-Sleep 2; $null })
    Wait-Play 'P1'
    [void](Tell 'P1' "tryentry $seed" '^tryentry: ')
    [void](Wait-ServerCondition -Context $ctx -Description 'P1''s own run' -Seconds 120 -Condition { if ((Room 'P1') -ne 'town') { $true } else { Start-Sleep 1; $null } })
    Wait-Play 'P1' 90
    [void](Tell 'P1' 'combat track on' '^dev: combat: tracking on'); [void](Dev 'P1' 'dmg on'); [void](Dev 'P1' 'ai on')
    $windows = [Collections.Generic.List[long]]::new()
    $r = Dev 'P1' 'room ma_0101_C_02_01'; Check 'j: solo, P1 goes to a fight room' ($r -match '^dev: (done|started)') $r
    Settle 6000; Wait-Play 'P1' 90
    $left = Thin 'P1' 3
    Check 'j: solo, the room has enemies and is not cleared' ($left.Cleared -eq '0' -and $left.Kept.Count) "$($left.Cleared) $($left.Kept -join ' ')"
    Set-Hp 'P1' 100
    $rat = @(Enemies-Of 'P1' | Where-Object { $_ -match ' chara=ChrRat0' })[-1]
    if ($rat) { $r = Dev 'P1' "ai near $(Value $rat 'h') 0.6"; Step "j: solo, beside an enemy: $r" }
    $end = (Get-Date).AddSeconds(30)
    while (@(Losses 'P1').Count -lt 3 -and (Get-Date) -lt $end) { Start-Sleep 1; & $global:NoahGuard }
    $lost = @(Losses 'P1')
    Check 'j: solo, an enemy takes HP from P1' ($lost.Count -ge 1) "$($lost.Count) losses; $($lost[0])"
    $own = @(Lines-Of 'P1' ' event=nh at=\S+ who=own ')
    foreach ($l in $lost) {
        $at = [long](Value " $l" 'utc'); $on = $false
        foreach ($n in $own) {
            $t = [long](Value " $n" 'utc'); if ($t -lt $at) { continue }; if ($t -gt $at + 6000) { break }
            if ((Value $n 'protected') -eq '1') { $on = $true } elseif ($on) { $windows.Add($t - $at); break }
        }
    }
    [void](Dev 'P1' 'freeze on')
    $herb = $null
    $had = @(Traced-Of 'P1' '^dev: item id=').Count
    [void](Dev 'P1' 'items type=Drop')
    foreach ($id in @(@(Traced-Of 'P1' '^dev: item id=') | Select-Object -Skip $had | ForEach-Object { Value $_ 'id' })) {
        Set-Hp 'P1' 30; [void](Dev 'P1' "give item $id"); Settle 2000; Wait-Play 'P1'
        if ((Own-Hp 'P1') -gt 30) { $herb = $id; break }
    }
    Check 'j: solo, a herb heals P1' ([bool]$herb) "$herb, 30 -> $(Own-Hp 'P1')"
    Check 'j: solo, nothing is told about a hit or a heal' (!@(Lines-Of 'P1' ' event=(hsent|hshown) ').Count) "$(@(Lines-Of 'P1' ' event=(hsent|hshown) ').Count) messages"
    $co = @($observed.damage.protection | Sort-Object)
    Step "j: MEASURE protection after a hit, solo (ms): $(@($windows | Sort-Object) -join ' '); co-op (ms): $($co -join ' ')"
    $observed.damage.soloProtectionMs = @($windows)
    # Heal on clear, out of co-op: what the two-player measure is compared with.
    $had = @(Traced-Of 'P1' '^dev: hit accessory ').Count
    [void](Dev 'P1' 'hit accessories ClearHeal')
    $bandage = @(@(Traced-Of 'P1' '^dev: hit accessory ') | Select-Object -Skip $had | ForEach-Object { Value $_ 'item' })[-1]
    if ($bandage) {
        [void](Dev 'P1' "give accessory $bandage"); Settle 2000; Wait-Play 'P1'; [void](Dev 'P1' 'freeze off'); Set-Hp 'P1' 40
        $r = Dev 'P1' 'clear' 120; Settle 15000
        Step "j: MEASURE heal on clear, solo ($bandage): $r; HP from 40: $(Own-Hp 'P1')"
        $observed.damage.clearHealSolo = Own-Hp 'P1'
    }
    Keep-Records 'j-solo'
    [void](Dev 'P1' 'freeze off')
    $Result.Add('j:solo')
}

foreach ($w in $all) { [void](Dev $w 'dmg off') }
[void](Dev 'server' 'freeze off')
$r = Dev 'server' 'clear' 120; Check 'j: the server''s room is cleared, so that the session can be stopped' ($r -match '^dev: (done clear|refused: this room is already clear)') $r
