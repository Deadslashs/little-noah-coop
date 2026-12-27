# Case h of the Sandbox part (the body of its Invoke-CaseH): v0.5.2-b step 05, only the server decides what enemies do.
# The records of all three, and of P1 alone afterwards, are judged by Assert-EnemyAi.ps1; the rules are written there.
# NOAH_AI_HANDS=<minutes, at most 20> instead holds the three games open in the fight room for commands sent by hand
# (Step-Hands.ps1 -Who P1|P2|server); such a run can never pass.
Step '==== case h: only the server decides what enemies do ===='
Clear-Drivers
foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') ''; [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
foreach ($w in $all) { $r = Dev $w 'ai on'; Check "h: $w records who decides" ($r -match '^dev: done') $r }
. "$PSScriptRoot\Assert-EnemyAi.ps1"
$logFiles = @{ P1 = $gameLogs['mod.log']; P2 = $guestLogs['mod.log']; server = (Join-Path $serverCopy 'BepInEx\LogOutput.log') }
$observed.ai = [ordered]@{}
function Mod-Lines([string]$who, [string]$pattern) { @(Read-ServerLogLines -Path $logFiles[$who] | Where-Object { $_ -match $pattern }) }
# A tutorial window over a player's game stops its Noah from being hurt: answered as a player would.
function Answer-Windows {
    Start-Sleep 3
    foreach ($w in 'P1', 'P2') { if ((Value (Tell $w 'status' '^diag ') 'state') -ne 'Main') { Wait-Play $w } }
}
function Enter-Room([string]$map) {
    $was = Room 'server'
    Mark 'P1', 'P2' 'travel'
    $r = Dev 'server' "room $map"; Check "h: the server moves to $map" ($r -match '^dev: (done|started)') $r
    [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $was) { $true } else { Start-Sleep 1; $null } })
    $room = Room 'server'
    foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "h: $w follows into $map" $came "$room; it is in $(Room $w)" }
    Answer-Windows
    return $room
}
function Foes([string]$who) {
    $r = Dev $who 'ai list'
    if ($r -notmatch 'done ai list (\d+)') { return @() }
    $n = [int]$Matches[1]
    if (!$n) { return @() }
    @(Traced-Of $who '^dev: ai enemy ' | Select-Object -Last $n | ForEach-Object { [pscustomobject]@{ H = (Get-AiField $_ 'h'); Gen = (Get-AiField $_ 'gen'); Chara = (Get-AiField $_ 'chara'); Target = (Get-AiField $_ 'target'); Camera = (Get-AiField $_ 'camera'); D1 = (Get-AiField $_ 'd1'); D2 = (Get-AiField $_ 'd2') } })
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
function Clear-Server { $r = Dev 'server' 'clear' 120; Check 'h: the server''s room is cleared, so that the session can be stopped' ($r -match '^dev: done clear') $r }

# NOAH_AI_PARTS=fight (nearest player, blind, withheld, P1's attacks) repeats only that; the rules of the other steps are
# then not judged, and say so. =rest repeats the others: the thief, a player leaving and solo.
# =rhythm judges nothing: it measures the pause between an enemy's attacks with the server's frame rate as it is and held
# at 60, in turns, in one room with one schedule.
$part = "$($env:NOAH_AI_PARTS)"
if ($part -and $part -notin 'fight', 'rest', 'rhythm') { throw "h: unknown part '$part'" }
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

if ($part -ne 'rest') {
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
} else {
    Step 'h: both players beside the rats for a while'
    Heal; if ($rat) { Beside 'P1' $rat; Beside 'P2' $rat }
    foreach ($i in 1..4) { Start-Sleep 4; Heal }
}

if ($part -ne 'fight') {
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
$second = Enter-Room 'ma_0101_A_02_01'
$thief = @(Foes 'server' | Where-Object Chara -Like 'ChrThi0*')[0]
Check 'h: the second room holds the thief' ([bool]$thief) "$second"
if ($thief) {
    Heal; Beside 'P1' $thief.Gen
    $fled = $false; $until = (Get-Date).AddSeconds(60)
    do { Start-Sleep 3; Heal; $fled = [bool]@(Mod-Lines 'server' 'Enemies: \S.* fled').Count } while (!$fled -and (Get-Date) -lt $until)
    Check 'h: the thief flees on the server' $fled "$($thief.Gen)"
    Start-Sleep 4
    foreach ($w in 'P1', 'P2') {
        $ended = @(Mod-Lines $w "\[enemies\] ended $($thief.Gen) .*fled on the server")
        $made = @(Mod-Lines $w "\[enemies\] made $($thief.Gen) ")
        Check "h: the thief leaves $w when the server says so, and not by itself" ($ended.Count -eq 1 -and $made.Count -eq 1) "ended $($ended.Count), made $($made.Count) times"
    }
}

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
}

Step 'h: judging the records'
$records = @{}
foreach ($pair in @(@('server', 'combat-h-server.log'), @('P1', 'combat-h-P1.log'), @('P2', 'combat-h-P2.log'), @('solo', 'combat-h-solo-P1.log'))) {
    if ($part -and $pair[0] -eq 'solo') { continue }
    $records[$pair[0]] = @(@(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir $pair[1])) -cmatch ' event=(ai-\S+|speed|hit|target|spawn)( |$)')
}
$hands = @{ P1 = $noah1; P2 = $noah2 }
$native = [regex]::Match("$(@($records.server -cmatch ' event=spawn .* side=player type=Player ')[0])", ' h=(\S+)').Groups[1].Value
[IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'h-noah.json'), (($hands + @{ server = $native }) | ConvertTo-Json))
$skip = @()
if ($part -eq 'fight') { $skip = 4, 13 } elseif ($part) { $skip = 5, 7, 9, 11, 12, 14 }
if ($part) { Finding "h: only the part '$part' was repeated; rules $($skip -join ', ') belong to the other steps and were not judged in this run" }
$judged = Test-EnemyAi -Records $records -Own $hands -ServerNoah $native -Off $skip
foreach ($n in $judged.Notes) { Step "h: $n" }
foreach ($rule in @(1..14 | Where-Object { $skip -notcontains $_ })) {
    $why = @($judged.Failed | Where-Object Rule -EQ $rule | ForEach-Object What)
    Check "h: rule $rule of Assert-EnemyAi holds" (!$why.Count) "$($why.Count) failures $(@($why | Select-Object -First 3) -join '; ')"
}
if ($judged.Passed) { foreach ($c in @(Test-EnemyAiControls -Records $records -Own $hands -ServerNoah $native -Skip $skip)) { Check "h: an altered record is refused by rule $($c.Rule) and passes with it off" $c.Refused $c.Why } }
