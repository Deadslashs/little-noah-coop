# Case h of the Sandbox part (the body of its Invoke-CaseH): v0.5.2-b step 05, only the server decides what enemies do.
# The records of all three, and of P1 alone afterwards, are judged by Assert-EnemyAi.ps1; the rules are written there.
# NOAH_AI_HANDS=<minutes, at most 20> instead holds the three games open in the fight room for commands sent by hand
# (Step-Hands.ps1 -Who P1|P2|server); such a run can never pass.
Step '==== case h: only the server decides what enemies do ===='
Clear-Drivers
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
foreach ($w in $all) { $r = Dev $w 'ai on'; Check "h: $w records who decides" ($r -match '^dev: done') $r }
# The server's verdicts on hits: rule 14 lets an enemy go for a farther player who has just hit it.
$r = Dev 'server' 'hit on'; Check 'h: the server records its verdicts on hits' ($r -match '^dev: done') $r
. "$PSScriptRoot\Assert-EnemyAi.ps1"
$logFiles = @{ P1 = $gameLogs['mod.log']; P2 = $guestLogs['mod.log']; server = (Join-Path $serverCopy 'BepInEx\LogOutput.log') }
$observed.ai = [ordered]@{}
function Mod-Lines([string]$who, [string]$pattern) { @(Read-ServerLogLines -Path $logFiles[$who] | Where-Object { $_ -match $pattern }) }
# A tutorial window over a player's game stops its Noah from being hurt: answered as a player would.
function Answer-Windows {
    Start-Sleep 3
    foreach ($w in 'P1', 'P2') { if ((Value (Tell $w 'status' '^diag ') 'state') -ne 'Main') { Wait-Play $w } }
}
# -Held: the server holds the new room still from the moment it is there (the caller releases it), so that nothing in it
# acts while a player is still on its way in.
function Enter-Room([string]$map, [switch]$Held) {
    $was = Room 'server'
    Mark 'P1', 'P2' 'travel'
    $r = Dev 'server' "room $map"; Check "h: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $was) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    if ($Held) { $r = Dev 'server' 'freeze on'; Check "h: the server holds $map still" ($r -match '^dev: done') $r }
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "h: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Answer-Windows
    return $room
}
function Foes([string]$who) {
    $r = Dev $who 'ai list'
    if ($r -notmatch 'done ai list (\d+)') { return @() }
    $n = [int]$Matches[1]
    if (!$n) { return @() }
    @(Traced-Of $who '^dev: ai enemy ' | Select-Object -Last $n | ForEach-Object { [pscustomobject]@{ H = (Get-AiField $_ 'h'); Gen = (Get-AiField $_ 'gen'); Chara = (Get-AiField $_ 'chara'); Hp = (Get-AiField $_ 'hp'); Target = (Get-AiField $_ 'target'); Camera = (Get-AiField $_ 'camera'); D1 = (Get-AiField $_ 'd1'); D2 = (Get-AiField $_ 'd2') } })
}
function Heal { foreach ($w in 'P1', 'P2') { if ($w -eq 'P2' -and $p2.HasExited) { continue }; [void](Dev $w 'ai heal') } }
function Beside([string]$who, [string]$gen) {
    $foe = @(Foes $who | Where-Object Gen -CEQ $gen)[0]
    if (!$foe) { Step "h: $who has no $gen"; return }
    foreach ($dx in '1', '-1', '1.6', '-1.6', '0.6', '-0.6') { if ((Dev $who "ai near $($foe.H) $dx") -match '^dev: done') { return } }
}
function Server-Cpu { $s = @(Servers)[0]; if ($s) { [pscustomobject]@{ At = [DateTime]::UtcNow; Cpu = (Get-Process -Id $s.ProcessId).TotalProcessorTime.TotalSeconds } } }
function Targets([string]$gen) { "$(@(Foes 'server' | Where-Object Gen -CEQ $gen)[0].Target)" }
function Noah-Handle([string]$who) { [regex]::Match("$(@(Record $who ' event=spawn .* side=player type=Player ')[-1])", ' h=(\S+)').Groups[1].Value }

# The host's game stops the server only from a cleared room (Save & Quit is refused in a fight, S26): the fight left there is
# ended by the server itself, after its last record is copied and while P1 is still in the run.
# How long each stun of a record lasted, from its own begin and end.
function Stun-Lengths([string[]]$lines) {
    $open = @{}
    foreach ($l in $lines -match ' event=ai-stun ') {
        $gen = Get-AiField $l 'gen'
        if ((Get-AiField $l 'part') -eq 'begin') { $open[$gen] = [long](Get-AiField $l 'utc') }
        elseif ($open.ContainsKey($gen)) { [long](Get-AiField $l 'utc') - $open[$gen]; $open.Remove($gen) }
    }
}
function Throws {
    Step 'h: thrown back: each player throws a surviving enemy, then both games must play its next two attacks'
    # Fight rooms of this seed; a room cleared of its enemies stays clear, so a trial without one goes to the next.
    $rooms = [Collections.Generic.Queue[string]]::new(); foreach ($m in 'ma_0101_C_02_01', 'ma_0101_A_02_01') { $rooms.Enqueue($m) }
    if ((Room 'server') -notmatch 'ma_0101_C_03_01') { [void](Enter-Room 'ma_0101_C_03_01') }
    $used = @{}; $trials = @()
    # The attacking trials are the harder to land, so they have the first, untouched enemies.
    foreach ($mode in 'attacking', 'standing') {
        # The room's enemies are used up as the trials go: each player goes first in one mode.
        foreach ($who in $(if ($mode -eq 'attacking') { 'P1', 'P2' } else { 'P2', 'P1' })) {
            $done = $false; $tries = 0
            while (!$done -and $tries -lt 4) {
                Heal
                # The rat first: it is the one the knock stuns every time. One that took a swing without a stun and still has
                # the HP to live through another is tried once more.
                $foe = @(Foes 'server' | Where-Object { $used["$(Room 'server') $($_.Gen)"] -lt 2 -and $_.Chara -match '^Chr(Rat0|Gag0|Vgl0)' -and [int]$_.Hp -ge 14 } | Sort-Object { $_.Chara -notmatch 'Rat0' })[0]
                if (!$foe) {
                    if (!$rooms.Count) { break }
                    Clear-Server; [void](Enter-Room $rooms.Dequeue()); Start-Sleep 3; continue
                }
                $tries++
                $used["$(Room 'server') $($foe.Gen)"] += 1
                Beside $who $foe.Gen
                $mine = @(Foes $who | Where-Object Gen -CEQ $foe.Gen)[0]
                # The combo's third hit must leave it alive, so it starts whole there.
                if (!$mine -or [int]$mine.Hp -lt 14) { $tries--; $used["$(Room 'server') $($foe.Gen)"] = 2; Step "h: $who's $($foe.Gen) is already hurt ($($mine.Hp) HP)"; continue }
                $swings = @(Record $who ' event=ai-swing ').Count
                $r = Dev $who "ai swing $($mine.H) $mode left"; if ($r -notmatch '^dev: done') { Step "h: $r"; continue }
                $until = (Get-Date).AddSeconds(35)
                do { Start-Sleep 1; Heal; $lines = @(Record $who ' event=ai-swing ') } while ($lines.Count -le $swings -and (Get-Date) -lt $until)
                if ($lines.Count -le $swings -or $lines[-1] -notmatch 'part=press') { Step "h: $who did not get to swing at $($foe.Gen) ($mode)"; continue }
                $at = [long](Get-AiField $lines[-1] 'utc'); $press = $lines[-1]
                Start-Sleep 3
                # The throw was really there only where that game's copy was left stunned by it.
                $stuns = @(Record $who " event=ai-stun .* gen=$($foe.Gen) part=begin " | Where-Object { [long](Get-AiField $_ 'utc') -ge $at })
                if (!$stuns.Count) { Step "h: not counted: $who's $mode swing at $($foe.Gen) left no stun"; continue }
                # Its recovery, and then its next two attacks on the server.
                $until = (Get-Date).AddSeconds(40)
                do {
                    Start-Sleep 2; Heal; Beside $who $foe.Gen
                    $ends = @(Record $who " event=ai-(stun|reaction) .* gen=$($foe.Gen) part=end" | Where-Object { [long](Get-AiField $_ 'utc') -ge [long](Get-AiField $stuns[0] 'utc') })
                    $stunEnd = @($ends -match ' event=ai-stun ')[0]
                    $back = if ($stunEnd) { [long](@($ends | ForEach-Object { [long](Get-AiField $_ 'utc') } | Measure-Object -Maximum).Maximum) } else { [long]::MaxValue }
                    $starts = @(Record 'server' " event=ai-action .* gen=$($foe.Gen) .* wasskill=- " | Where-Object { (Get-AiField $_ 'skill') -ne '-' -and [long](Get-AiField $_ 'utc') -gt $at })
                    $next = @($starts | Where-Object { [long](Get-AiField $_ 'utc') -gt $back + 200 })
                } while ($next.Count -lt 2 -and (Get-Date) -lt $until)
                if ($next.Count -lt 2) { Step "h: $($foe.Gen) did not live to attack twice after $who's $mode swing ($($next.Count) after its recovery)"; continue }
                Start-Sleep 1
                $lost = @()
                foreach ($start in $next[0..1] + @($starts | Where-Object { [long](Get-AiField $_ 'utc') -le $back + 200 })) {
                    $skill = Get-AiField $start 'skill'; $sent = [long](Get-AiField $start 'utc')
                    foreach ($w in 'P1', 'P2') {
                        # The thrown copy may miss what the server started while it was down; the partner's misses nothing.
                        if ($w -eq $who -and $sent -le $back + 200) { continue }
                        $played = @(Record $w " event=ai-action .* gen=$($foe.Gen) .*skill=$skill " | Where-Object { $d = [long](Get-AiField $_ 'utc') - $sent; (Get-AiField $_ 'wasskill') -ne $skill -and $d -ge -20 -and $d -le 300 })
                        if (!$played.Count) { $lost += "$w $skill +$($sent - $at) ms" }
                    }
                }
                $done = $true
                $used["$(Room 'server') $($foe.Gen)"] = 2
                $stunMs = @(Stun-Lengths @(Record $who " event=ai-stun .* gen=$($foe.Gen) "))[-1]
                # What shows on screen: the stunned copy lies where it is, while the server's enemy goes on.
                # The stun begins with the hit, so the knock's flight lies inside it: still is meant from the landing (the flinch's
                # end) to just before the stun's end, when the copy is put at the server's place again.
                $from = [long](Get-AiField @($ends -match ' event=ai-reaction ')[0] 'utc'); $to = [long](Get-AiField @($ends -match ' event=ai-stun ')[0] 'utc') - 100
                $drift = Stun-Drift $who $foe.Gen $from $to; $server = Stun-Drift 'server' $foe.Gen $from $to
                Check "h: $who's stunned copy of $($foe.Gen) stays where it lies from its landing to the stun's end" ($drift -le .2) "the copy got $drift units from where the stun found it, the server's enemy $server units, in the $($to - $from) ms after landing"
                $said = @(Mod-Lines $who "\[enemies\] left out \S+ of $($foe.Gen): this game's copy is stunned").Count
                $trials += [ordered]@{ player = $who; mode = $mode; enemy = $foe.Gen; press = $press; stunMs = $stunMs; copyMoved = $drift; serverMoved = $server; recoveredAfterMs = $back - $at; arrivedMeanwhile = $starts.Count - $next.Count; leftOut = $said; lost = $lost -join '; ' }
                Check "h: after $who throws $($foe.Gen) while it is $mode, both games play its next two attacks" (!$lost.Count) "stunned $stunMs ms, recovered $($back - $at) ms after the press; $($starts.Count - $next.Count) attacks while down, $said left out as stunned; not played: $(if ($lost.Count) { $lost -join '; ' } else { 'none' })"
            }
            if (!$done) { Check "h: $who threw an enemy while it was $mode and saw two attacks after" $false 'no trial counted' }
        }
    }
    $observed.ai.throws = $trials
    $refused = @('P1', 'P2' | ForEach-Object { $w = $_; Mod-Lines $w '\[enemies\] could not run ' | ForEach-Object { "$w $_" } })
    Check 'h: neither game refused a skill the server started' (!$refused.Count) "$($refused.Count) refusals $(@($refused | Select-Object -First 3) -join ' | ')"
    foreach ($w in 'P1', 'P2') { $runs = @(Record $w ' event=ai-run '); Step "h: $w started $($runs.Count) skills on copies: refused $(@($runs -match ' ran=0( |$)').Count), off the ground mark at the call $(@($runs -match ' ground=0 ').Count)" }
}
# How far an enemy got from where a stun found it, in one process's record.
function Stun-Drift([string]$who, [string]$gen, [long]$from, [long]$to) {
    $points = @(Record $who " event=ai-(reaction|enemy) .* gen=$gen " | Where-Object { $u = [long](Get-AiField $_ 'utc'); $u -ge $from - 50 -and $u -le $to } | ForEach-Object {
        [pscustomobject]@{ X = [double]::Parse((Get-AiField $_ 'x'), [Globalization.CultureInfo]::InvariantCulture); Y = [double]::Parse((Get-AiField $_ 'y'), [Globalization.CultureInfo]::InvariantCulture) } })
    if (!$points.Count) { return [double]::NaN }
    [Math]::Round((@($points | ForEach-Object { [Math]::Sqrt([Math]::Pow($_.X - $points[0].X, 2) + [Math]::Pow($_.Y - $points[0].Y, 2)) }) | Measure-Object -Maximum).Maximum, 2)
}
# The same stun in a game alone, to see that it ends there after the same time: P1 throws enemies of its own.
function Solo-Stuns {
    Go-Solo
    # A new run of its own has no Lilliputs, and Noah's attack is theirs: taken on foot, as case c does.
    $had = @(Traced-Of 'P1' '^Native local equipment \[ ').Count
    foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of 'P1' '^Native local equipment \[ ').Count -gt $had) { break }; Send-Driver 'P1' "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play 'P1' }
    Check 'h: solo, P1 takes the starting Lilliputs on foot' (@(Traced-Of 'P1' '^Native local equipment \[ ').Count -gt $had) "$(@(Traced-Of 'P1' '^Native local equipment')[-1])"
    $r = Dev 'P1' 'room ma_0101_C_03_01'; Check 'h: solo, P1 goes to the fight room' ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'P1 has enemies of its own' -Seconds 60 -Condition { if ((Room 'P1') -match 'ma_0101_C_03_01' -and @(Foes 'P1').Count) { $true } else { Start-Sleep 1; $null } })
    if ((Value (Tell 'P1' 'status' '^diag ') 'state') -ne 'Main') { Wait-Play 'P1' }
    $tried = @{}
    foreach ($n in 1..6) {
        if (@(Stun-Lengths @(Record 'P1' ' event=ai-stun ' | Where-Object { [long](Get-AiField $_ 'utc') -ge $script:soloFrom })).Count -ge 3) { break }
        [void](Dev 'P1' 'ai heal')
        $foe = @(Foes 'P1' | Where-Object { !$tried[$_.Gen] -and $_.Chara -match '^Chr(Rat0|Gag0|Vgl0)' })[0]
        if (!$foe) { break }
        $tried[$foe.Gen] = $true
        [void](Dev 'P1' "ai swing $($foe.H) standing left"); Start-Sleep 12; [void](Dev 'P1' 'ai heal'); Start-Sleep 6
    }
    $lengths = @(Stun-Lengths @(Record 'P1' ' event=ai-stun ' | Where-Object { [long](Get-AiField $_ 'utc') -ge $script:soloFrom }))
    $observed.ai.soloStuns = $lengths
    Check 'h: a stun ends by itself in a game alone' ($lengths.Count -gt 0) "solo: $($lengths -join ', ') ms"
    Keep-Records 'h-solo-stuns'
}
function Go-Solo {
    Step 'h: solo, the same build'
    $seed = Value " $(Address 'server')" 'seed'
    [void](Tell 'P1' 'route hold on' '^route: ')
    Start-Sleep 3
    $from = @(Read-ServerLogLines -Path $logFiles.P1).Count
    [void](Tell 'P1' 'endrun giveup' '^endrun: ')
    [void](Wait-ServerCondition -Context $ctx -Description 'P1 is back in its own town' -Seconds 120 -Condition {
        if (@(Read-ServerLogLines -Path $logFiles.P1 | Select-Object -Skip $from | Where-Object { $_ -match '\[players\] back in this player''s own town' }).Count) { return $true }
        $state = Value (Tell 'P1' 'status' '^diag ') 'state'
        if ($state -ne 'Main') { Send-Driver 'P1' 'resultclick'; Start-Sleep 1; Send-Driver 'P1' 'seq 0 0 200 A; 0 0 400; 0 0 200 B; 0 0 200' }
        Start-Sleep 2; $null })
    Wait-Play 'P1'
    [void](Tell 'P1' "tryentry $seed" '^tryentry: ')
    [void](Wait-ServerCondition -Context $ctx -Description 'P1''s own run' -Seconds 120 -Condition { if ((Room 'P1') -ne 'town') { $true } else { Start-Sleep 1; $null } })
    Wait-Play 'P1' 90
    [void](Tell 'P1' 'combat track on' '^dev: combat: tracking on')
    [void](Dev 'P1' 'ai off'); [void](Dev 'P1' 'ai on')
    $script:soloFrom = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
}
function Clear-Server { $r = Dev 'server' 'clear' 120; Check 'h: the server''s room is cleared, so that the session can be stopped' ($r -match '^dev: (done clear|refused: this room is already clear)') $r }

# NOAH_AI_PARTS=fight (nearest player, blind, withheld, P1's attacks) repeats only that; the rules of the other steps are
# then not judged, and say so. =rest repeats the others: the thief, a player leaving and solo.
# =rhythm judges nothing: it measures the pause between an enemy's attacks with the server's frame rate as it is and held
# at 60, in turns, in one room with one schedule. =throw repeats only the step where each player throws enemies back with
# one of its own attacks and both games must still play their next two.
$part = "$($env:NOAH_AI_PARTS)"
if ($part -and $part -notin 'fight', 'rest', 'rhythm', 'throw') { throw "h: unknown part '$part'" }
$first = Enter-Room 'ma_0101_C_03_01'
$minutes = [Math]::Min(20, [int]"0$($env:NOAH_AI_HANDS)")
if ($minutes) {
    $stop = Join-Path $root 'SpacewarTest\runs\hands-stop'
    if (Test-Path -LiteralPath $stop) { Remove-Item -LiteralPath $stop -Force }
    Step "h: open for hands for $minutes min"
    $end = (Get-Date).AddMinutes($minutes)
    while (!(Test-Path -LiteralPath $stop) -and (Get-Date) -lt $end) { & $global:NoahGuard; Start-Sleep 1 }
    if (Test-Path -LiteralPath $stop) { Remove-Item -LiteralPath $stop -Force }
    Step 'h: hands closing'
    Keep-Records 'h'
    Check 'h: the judged steps of this case ran' $false 'exploration only'
    return
}
$foes = @(Foes 'server')
$rats = @($foes | Where-Object Chara -Like 'ChrRat0*' | ForEach-Object Gen)
$shooter = @($foes | Where-Object Chara -Like 'ChrGag0*' | ForEach-Object Gen)[0]
Check 'h: the fight room holds rats and a shooter' ($rats.Count -ge 2 -and $shooter) "$($foes.Count) enemies"
$rat = $rats[0]

# Rule 14 judges the distances in the server's ai-target lines: seen to be there now, not at the end of the run.
if ($part -ne 'rhythm') {
    $until = (Get-Date).AddSeconds(30)
    do { Start-Sleep 2; $chosen = @(Record 'server' ' event=ai-target ' | Where-Object { $_ -cmatch ' to=P[12]( |$)' }) } while (!$chosen.Count -and (Get-Date) -lt $until)
    $empty = @($chosen | Where-Object { $_ -cnotmatch " candidates=(\S*;)?$([regex]::Escape((Get-AiField $_ 'toh'))):[0-9]" })
    Check 'h: the server records each player''s distance with a choice of target' ($chosen.Count -and !$empty.Count) "$($chosen.Count) choices, $($empty.Count) without distances"
    if (!$chosen.Count -or $empty.Count) { throw 'h: stopped, the choices have no distances to judge' }
}

if ($part -eq 'rhythm') {
    Step 'h: the enemies'' attack rhythm, the server''s frame rate as it is and at 60 in turns'
    function Stretch([string]$asked) {
        $r = Dev 'server' "ai fps $asked"; Check "h: the server's frame rate is set ($asked)" ($r -match '^dev: done') $r
        $start = Get-Date
        foreach ($i in 1..10) {
            Heal; Beside 'P1' $shooter; Beside 'P2' $rat
            $left = ($start.AddSeconds(6 * $i) - (Get-Date)).TotalMilliseconds; if ($left -gt 0) { Start-Sleep -Milliseconds $left }
        }
    }
    foreach ($asked in 'back', '60', 'back', '60') { Stretch $asked }
    $r = Dev 'server' 'ai fps back'; Check 'h: the server has its frame rate back' ($r -match '^dev: done') $r
    Keep-Records 'h'
    $lines = @(@(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'combat-h-server.log')) -cmatch ' event=(ai-fps|ai-action|ai-enemy|ai-second) ')
    $marks = @($lines -cmatch ' event=ai-fps ')
    $observed.ai.rhythm = @()
    $rates = @()
    foreach ($n in 0..3) {
        $from = [long](Get-AiField $marks[$n] 'utc'); $to = [long](Get-AiField $marks[$n + 1] 'utc')
        $in = @($lines | Where-Object { $u = [long](Get-AiField $_ 'utc'); $u -ge $from -and $u -lt $to })
        $seconds = ($to - $from) / 1000
        $fps = [Math]::Round(([long](Get-AiField $marks[$n + 1] 'frame') - [long](Get-AiField $marks[$n] 'frame')) / $seconds)
        $rates += $fps
        $now = @{}; $ended = @{}; $pauses = @{ Rat0 = @(); Gag0 = @() }; $starts = @{ Rat0 = 0; Gag0 = 0 }
        foreach ($line in $in) {
            $gen = Get-AiField $line 'gen'; $event = Get-AiField $line 'event'
            # A knock in between makes the pause another thing: it is dropped.
            if ($event -ceq 'ai-enemy') { if ((Get-AiField $line 'reaction') -eq '1') { $ended.Remove($gen) }; continue }
            if ($event -cne 'ai-action') { continue }
            $skill = Get-AiField $line 'skill'; $was = "$($now[$gen])"; $now[$gen] = $skill
            $type = [regex]::Match("$skill $(Get-AiField $line 'wasskill')", 'en_(Rat0|Gag0)').Groups[1].Value
            if (!$type) { continue }
            if ($skill -eq '-') { $ended[$gen] = [long](Get-AiField $line 'utc') }
            elseif ($skill -cne $was) {
                $starts[$type]++
                if ($ended.ContainsKey($gen)) { $pauses[$type] += [long](Get-AiField $line 'utc') - $ended[$gen]; $ended.Remove($gen) }
            }
        }
        foreach ($type in 'Gag0', 'Rat0') {
            $sorted = @($pauses[$type] | Sort-Object)
            $row = [ordered]@{ stretch = $n + 1; asked = @('as is', '60', 'as is', '60')[$n]; fps = $fps; type = $type; pauses = $sorted.Count
                middle = if ($sorted.Count) { $sorted[[int][Math]::Floor($sorted.Count / 2)] }; shortest = if ($sorted.Count) { $sorted[0] }
                perMinute = [Math]::Round($starts[$type] * 60 / $seconds, 1); all = $sorted -join ' ' }
            $observed.ai.rhythm += $row
            Step "h: stretch $($row.stretch) ($($row.asked), $fps fps) $type`: $($row.pauses) pauses, middle $($row.middle) ms, shortest $($row.shortest) ms, $($row.perMinute) attacks a minute; all $($row.all)"
        }
    }
    Check 'h: the server ran near 60 frames a second in two stretches and above 300 in two' ($rates[1] -ge 50 -and $rates[1] -le 70 -and $rates[3] -ge 50 -and $rates[3] -le 70 -and $rates[0] -gt 300 -and $rates[2] -gt 300) ($rates -join ', ')
    Finding 'h: only the rhythm was measured; no rule of this case was judged in this run'
    Clear-Server
    return
}

if ($part -eq 'throw') {
    Throws
} elseif ($part -ne 'rest') {
Step 'h: nearest player, both ways (rule 14 judges every choice by its own distances)'
# Well to one side of an enemy, so that the two distances differ by more than the 2 units the rule asks to have seen.
function Far([string]$who, [string]$gen) {
    $foe = @(Foes $who | Where-Object Gen -CEQ $gen)[0]
    if (!$foe) { return }
    foreach ($dx in '6', '-6', '5', '-5', '4', '-4') { if ((Dev $who "ai near $($foe.H) $dx") -match '^dev: done') { return } }
}
Heal
Far 'P2' $rat; Beside 'P1' $rat
$cpu = Server-Cpu; Start-Sleep 3; Heal
Far 'P1' $rat; Beside 'P2' $rat
Start-Sleep 3; Heal
Far 'P2' $rat; Beside 'P1' $rat
Start-Sleep 3
$now = Server-Cpu
if ($cpu -and $now) { $observed.ai.serverCores = [Math]::Round(($now.Cpu - $cpu.Cpu) / ($now.At - $cpu.At).TotalSeconds, 2); Step "h: the server used $($observed.ai.serverCores) cores" }

Step 'h: no screen reported'
function Stay([int]$times) { foreach ($i in 1..$times) { Heal; Beside 'P1' $rat; Start-Sleep 3 } }
Beside 'P2' $shooter; Stay 3
$r = Dev 'server' 'ai blind 15'; Check 'h: the server stops hearing what the games show' ($r -match '^dev: done') $r
Stay 5
Stay 4

Step 'h: the server''s messages withheld, the players changing places'
Heal; Beside 'P2' $shooter; Beside 'P1' $rat; Start-Sleep 3
$r = Dev 'server' 'ai withhold 8'; Check 'h: the server withholds its enemy messages' ($r -match '^dev: done') $r
Beside 'P1' $shooter; Beside 'P2' $rat
Start-Sleep 7; Heal
$held = "$(@(Record 'server' ' event=ai-withhold .*part=end ')[-1])"
Check 'h: both kinds of enemy message were held back' ($held -match 'dropped=24:[1-9]\d*,26:[1-9]') $held
Start-Sleep 5; Heal; Beside 'P2' $rat; Start-Sleep 6

Step 'h: the physics count, forced once'
$r = Dev 'server' 'ai sight force'; Check 'h: a stand-in''s collider is forced on' ($r -match '^dev: done') $r
Start-Sleep 4

Step 'h: P1 fights with its own attacks'
Heal; Beside 'P1' $rat
[void](Tell 'P1' 'clear 6' '^clear: for')
Start-Sleep 7
[void](Tell 'P1' 'clear 0' '^clear: for')
foreach ($w in 'P1', 'P2') {
    $back = @(Mod-Lines $w '\[enemies\] rejoined ' | ForEach-Object { [double][regex]::Match($_, 'reaction: ([\d.]+)').Groups[1].Value })
    $most = ($back | Measure-Object -Maximum).Maximum
    $observed.ai["$w rejoined"] = [ordered]@{ times = $back.Count; most = $most }
    Step "h: $w rejoined the server's place $($back.Count) times after a reaction, at most $most units"
}
foreach ($w in $all) { $perf = "$(@(Traced-Of $w '^perf: ')[-1])"; $observed.ai["$w frames"] = $perf; Step "h: $w $perf" }
Throws
} else {
    Step 'h: both players beside the rats for a while'
    Heal; if ($rat) { Beside 'P1' $rat; Beside 'P2' $rat }
    foreach ($i in 1..4) { Start-Sleep 4; Heal }
}

if ($part -notin 'fight', 'throw') {
if (!$part) {
Step 'h: a stand-in taken away while a skill is aimed at it'
$rats = @(Foes 'server' | Where-Object Chara -Like 'ChrRat0*' | ForEach-Object Gen)
if ($rats.Count) {
    Heal; Beside 'P1' $shooter; Beside 'P2' $rats[0]
    $r = Dev 'server' 'ai drop 2'; Check 'h: the server is told to drop P2''s stand-in under a running skill' ($r -match '^dev: done') $r
    Start-Sleep 22
    $done = @(Record 'server' ' event=ai-drop .*part=done ')
    $aimed = @(Mod-Lines 'server' 'was aimed at a character that is gone')
    if ($done.Count) { Check 'h: the running skill aimed at the removed stand-in is given another target' ([bool]$aimed.Count) "$($done[-1]) ; $($aimed.Count) log lines" }
    else { Finding 'h: no skill was aimed at P2 in the 20 s, so the re-aim of a running skill is NOT shown' }
    Start-Sleep 3
}
}

Step 'h: a room change, then the thief'
Heal
$r = Dev 'server' 'clear' 120; Step "h: $r"
# Held: the thief runs off 13 s after it appears, and a player can be that long in following (run 200912).
$second = Enter-Room 'ma_0101_A_02_01' -Held
$thief = @(Foes 'server' | Where-Object Chara -Like 'ChrThi0*')[0]
Check 'h: the second room holds the thief' ([bool]$thief) "$second"
if ($thief) {
    foreach ($w in 'P1', 'P2') {
        $until = (Get-Date).AddSeconds(30)
        do { $has = [bool]@(Foes $w | Where-Object Gen -CEQ $thief.Gen).Count; if (!$has) { Start-Sleep 1 } } while (!$has -and (Get-Date) -lt $until)
        Check "h: $w has the thief before it is let go" $has "$($thief.Gen)"
    }
    Heal; Beside 'P1' $thief.Gen
    $r = Dev 'server' 'freeze off'; Check 'h: the server lets the room go' ($r -match '^dev: done') $r
    $fled = $false; $until = (Get-Date).AddSeconds(60)
    do { Start-Sleep 3; Heal; $fled = [bool]@(Mod-Lines 'server' 'Enemies: \S.* fled').Count } while (!$fled -and (Get-Date) -lt $until)
    Check 'h: the thief flees on the server' $fled "$($thief.Gen)"
    Start-Sleep 4
    foreach ($w in 'P1', 'P2') {
        $ended = @(Mod-Lines $w "\[enemies\] ended $($thief.Gen) .*fled on the server")
        $made = @(Mod-Lines $w "\[enemies\] made $($thief.Gen) ")
        Check "h: the thief leaves $w when the server says so, and not by itself" ($ended.Count -eq 1 -and $made.Count -eq 1) "ended $($ended.Count), made $($made.Count) times"
    }
} else { [void](Dev 'server' 'freeze off') }

Step 'h: a player''s game ends while an enemy is after it'
$foes = @(Foes 'server' | Where-Object Chara -Like 'ChrRat0*')
$noah2 = Noah-Handle 'P2'
if ($foes.Count) {
    Heal; Beside 'P1' $foes[-1].Gen; Beside 'P2' $foes[0].Gen; Start-Sleep 4
    $t = Targets $foes[0].Gen; Check 'h: the rat is after P2 before P2 leaves' ($t -eq 'P2') "$($foes[0].Gen) -> $t"
    $errors = @(Mod-Lines 'server' 'Exception|\[Error').Count
    Keep-Records 'h'
    # Closed here and not by Close-P2, which would take its logs away from the checks after the case.
    $global:NoahGuardAlive = @()
    [void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { Stop-Process -Id $p2.Id -Force; [void]$p2.WaitForExit(10000) }
    $until = (Get-Date).AddSeconds(60)
    do { Start-Sleep 3; [void](Dev 'P1' 'ai heal'); $after = @(Foes 'server'); $bad = @($after | Where-Object Target -NE 'P1') } while ($bad.Count -and (Get-Date) -lt $until)
    Check 'h: after P2 is gone every living enemy goes for P1' ($after.Count -gt 0 -and !$bad.Count) "$($after.Count) enemies; $(@($bad | ForEach-Object { "$($_.Gen) -> $($_.Target)" }) -join ', ')"
    $more = @(Mod-Lines 'server' 'Exception|\[Error').Count - $errors
    Check 'h: the server logs no exception when a target leaves' ($more -eq 0) "$more new lines"
    $beat = "$(@(Record 'server' ' event=ai-second ')[-1])"
    Check 'h: the server''s enemies still act and think' ([int](Get-AiField $beat 'think') -gt 0) $beat
} else { Keep-Records 'h'; Check 'h: the second room holds a rat' $false 'none' }
foreach ($w in 'server', 'P1') { Copy-Item -LiteralPath (Join-Path $drivers[$w] 'combat.log') -Destination (Join-Path $ctx.EvidenceDir "combat-h-$w.log") -Force }
$noah1 = Noah-Handle 'P1'
Clear-Server

Go-Solo
$r = Dev 'P1' 'room ma_0101_C_03_01'; Check 'h: solo, P1 goes to the fight room' ($r -match '^dev: (done|started)') $r
[void](Wait-ServerCondition -Context $ctx -Description 'P1 has enemies of its own' -Seconds 60 -Condition { if ((Room 'P1') -match 'ma_0101_C_03_01' -and @(Foes 'P1').Count) { $true } else { Start-Sleep 1; $null } })
if ((Value (Tell 'P1' 'status' '^diag ') 'state') -ne 'Main') { Wait-Play 'P1' }
$own = @(Foes 'P1' | Where-Object Chara -Like 'ChrRat0*')[0]
if ($own) { Beside 'P1' $own.Gen }
foreach ($i in 1..4) { Start-Sleep 4; [void](Dev 'P1' 'ai heal') }
$solo = @(Get-Content -LiteralPath (Join-Path $drivers.P1 'combat.log'))
$at = @(0..($solo.Count - 1) | Where-Object { $solo[$_] -match 'event=ai-setup .* on$' })[-1]
Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'combat-h-solo-P1.log') -Value $solo[$at..($solo.Count - 1)]
} else {
    Keep-Records 'h'
    foreach ($w in $all) { Copy-Item -LiteralPath (Join-Path $drivers[$w] 'combat.log') -Destination (Join-Path $ctx.EvidenceDir "combat-h-$w.log") -Force }
    $noah1 = Noah-Handle 'P1'; $noah2 = Noah-Handle 'P2'
    Clear-Server
    if ($part -eq 'throw') { Solo-Stuns }
}

Step 'h: judging the records'
$records = @{}
foreach ($pair in @(@('server', 'combat-h-server.log'), @('P1', 'combat-h-P1.log'), @('P2', 'combat-h-P2.log'), @('solo', 'combat-h-solo-P1.log'))) {
    if ($part -and $pair[0] -eq 'solo') { continue }
    $records[$pair[0]] = @(@(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir $pair[1])) -cmatch ' event=(ai-\S+|speed|hit|target|spawn|death)( |$)')
}
$hands = @{ P1 = $noah1; P2 = $noah2 }
$native = [regex]::Match("$(@($records.server -cmatch ' event=spawn .* side=player type=Player ')[0])", ' h=(\S+)').Groups[1].Value
[IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'h-noah.json'), (($hands + @{ server = $native }) | ConvertTo-Json))
$skip = @()
if ($part -eq 'fight') { $skip = 4, 13 } elseif ($part -eq 'throw') { $skip = 4, 5, 8, 9, 10, 11, 12, 13, 14 } elseif ($part) { $skip = 5, 7, 9, 11, 12, 14 }
if ($part) { Finding "h: only the part '$part' was repeated; rules $($skip -join ', ') belong to the other steps and were not judged in this run" }
$rules = @(1..14 | Where-Object { $skip -notcontains $_ })
try {
    $judged = Test-EnemyAi -Records $records -Own $hands -ServerNoah $native -Off $skip
    foreach ($n in $judged.Notes) { Step "h: $n" }
    foreach ($rule in $rules) {
        $why = @($judged.Failed | Where-Object Rule -EQ $rule | ForEach-Object What)
        Check "h: rule $rule of Assert-EnemyAi holds" (!$why.Count) "$($why.Count) failures $(@($why | Select-Object -First 3) -join '; ')"
    }
} catch {
    $judged = $null
    Check "h: rules $($rules -join ', ') of Assert-EnemyAi are judged" $false "NOT JUDGED: $($_.Exception.Message) at $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)"
}
if ($judged.Passed) {
    try { foreach ($c in @(Test-EnemyAiControlsApart -Records $records -Own $hands -ServerNoah $native -Skip $skip)) { Check "h: an altered record is refused by rule $($c.Rule) and passes with it off" $c.Refused $c.Why } }
    catch { Check 'h: the altered records are judged' $false "NOT JUDGED: $($_.Exception.Message)" }
}
