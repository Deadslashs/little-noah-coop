# The Slots part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 06 (S09, S16, S18, S33, D7): two real games come into one hosted world, each in its own slot with its own
# character. Both use one Steam account, so P2 stands in as player A; a third player (B) is spoken for by P2's game over its
# own attachment and ticket (RouteAudit.cs). Readiness is broken on the server itself, one condition at a time.
. "$PSScriptRoot\TwoGames.ps1"
$playerA = '76561201960265729'; $playerB = '76561201960265730'   # stand-ins; not accounts of ours
$serverTrace = "$serverCopy\SpacewarTest\GameDriver\trace.log"
function Send-Invitation([string]$text) {
    $n = @(ServerLog).Count
    [IO.File]::WriteAllText((Join-Path $current 'NoahServer.invite'), $text)
    [void](Wait-Log 'Access: P1 (invited|took back)' 20 'the invitation file' $n)
}
function Slots { [void](Driver 'slots status' 'slots: '); @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'slots: ' })[-1] -replace '^\S+ ', '' }
function Said([string]$who) { @((Read-Shared $(if ($who -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -split "`r?`n" | Where-Object { $_ -match '\[online\]' }) }
# What the server tells a game about coming in.
function Wait-World([string]$who, [string]$code, [string]$why, [int]$seconds = 30) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $code ($why)" -Seconds $seconds -Condition { $script:st = Ask $who 'route status'; if ((Field $st 'world') -eq $code) { return $true }; return $null })
}
function Wait-Slots([string]$pattern, [string]$why, [int]$seconds = 30) {
    [void](Wait-ServerCondition -Context $ctx -Description "the server's slots: $why" -Seconds $seconds -Condition { $script:sl = Slots; if ($sl -match $pattern) { return $true }; return $null })
    Step $sl
}
$bothIn = 'slot1=P1 in1=True character1=(?!none)\S+ slot2=A in2=True character2=(?!none)\S+ separate=2'
# A third player, for as long as it takes to be answered.
function Extra([string]$name, [string]$expect, [int]$seconds = 12) {
    $trace = "$guestRoot\SpacewarTest\GameDriver\trace.log"
    $n = @(Read-ServerLogLines -Path $trace).Count
    [void](Ask 'P2' "route extra $name $seconds")
    [void](Wait-ServerCondition -Context $ctx -Description "stand-in $name`: finished asking" -Seconds ($seconds + 15) -Condition { if (@(Read-ServerLogLines -Path $trace | Select-Object -Skip $n) -match "route-extra: $name ended") { return $true }; return $null })
    $all = @(Read-ServerLogLines -Path $trace | Select-Object -Skip $n | Where-Object { $_ -match 'route-extra: ' } | ForEach-Object { $_ -replace '^\S+ route-extra: ', '' })
    Step ($all -join '; ')
    $script:extra = $all -join '; '
    return ($all -match "world=$expect ") -and !(($all -match 'world=Admitted') -and $expect -ne 'Admitted')
}

# ---- P1 alone ----
Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
Wait-Slots 'slot1=P1 in1=True character1=(?!none)' 'P1 with a character'
Check 'P1 comes into slot 1 with a character' ((Field $st 'slot') -eq '1' -and (Field $st 'party') -eq '[1]' -and $sl -match 'slot2=nobody in2=False character2=none' -and (Field $sl 'connected') -eq '1') 'slot 2 is free'

# ---- P2, each condition of a ready server broken alone (S09, step 03) ----
[void](Driver 'access friend A yes' 'access: stand-in'); [void](Driver 'access friend B yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players with characters'
$p1s = Ask 'P1' 'route status'; $st = Ask 'P2' 'route status'
Check 'both games are in one ready world, each in its own slot' ((Field $p1s 'slot') -eq '1' -and (Field $st 'slot') -eq '2' -and (Field $p1s 'target') -eq (Field $st 'target') -and (Field $sl 'ready') -eq 'True' -and (Field $sl 'connected') -eq '2' -and @(Servers).Count -eq 1) 'P1 in slot 1, P2 in slot 2, one server'
$ids = @('character1', 'character2', 'server' | ForEach-Object { Field $sl $_ })
Check 'each player has a character of their own' (@($ids | Select-Object -Unique).Count -eq 3 -and (Field $sl 'noahs') -eq '3' -and (Field $sl 'colliders') -eq '0') 'two characters, neither is the server''s Noah; they take part in nothing yet'
[void](Wait-ServerCondition -Context $ctx -Description 'both players are told' -Seconds 15 -Condition { if ((Said 'P1') -match 'Your friend is in the co-op world as P2' -and (Said 'P2') -match 'You are in the co-op world as P2') { return $true }; return $null })
Save-Picture (Get-Process -Id @(Games)[0].ProcessId).MainWindowHandle 'p1-two-players'; Save-Picture (Get-Process -Id $p2.Id).MainWindowHandle 'p2-two-players'

if ($RunOnly) { Step 'RunOnly: readiness, duplicate, third player, tutorial and empty-session checks and the first run are left out'; Send-Invitation $playerB } else {
[void](Driver 'failgate status' 'failgate: ')   # the controls are ready before the first condition breaks
foreach ($c in @(
    @('world', 'failgate unready on', 'failgate unready off'), @('noah', 'failgate noah on', 'failgate noah off'),
    @('menu', 'failtutorial open unknown', 'failtutorial close'), @('saves', 'failgate saves on', 'failgate saves off'),
    @('network', 'failsteam network-off', 'failsteam network-on'))) {
    [void](Ask 'P2' 'route hold on')
    Wait-Slots 'slot2=nobody in2=False character2=none' 'P2 left'
    [void](Driver $c[1] '(failgate|failtutorial|failsteam): ')
    [void](Wait-ServerCondition -Context $ctx -Description "only '$($c[0])' fails" -Seconds 20 -Condition { [void](Driver 'failgate status' 'failgate: '); $script:gate = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'failgate: ' })[-1]; if ($gate -match "failing=\[$($c[0])\] ready=False") { return $true }; return $null })
    $n = @(ServerLog).Count
    [void](Ask 'P2' 'route hold off')
    Start-Sleep 6   # it asks every second
    $sl = Slots; $st = Ask 'P2' 'route status'
    # Without networking no request arrives and no answer leaves.
    $told = if ($c[0] -eq 'network') { (Field $st 'world') -eq 'None' } else { (Field $st 'world') -eq 'NotReady' -and [bool](@(ServerLog | Select-Object -Skip $n) -match 'stays out: NotReady') }
    Check "nobody comes in while only '$($c[0])' is not ready" ($sl -match 'slot2=nobody in2=False character2=none' -and (Field $st 'slot') -eq '0' -and $told) "asked for 6 s: $(Field $st 'world')"
    [void](Driver $c[2] '(failgate|failtutorial|failsteam): ')
    Wait-World 'P2' 'Admitted' "once '$($c[0])' is ready" 40
    Wait-Slots $bothIn 'P2 back in'
}
# The Steam login is the last one: losing it also ends every confirmed account.
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=nobody' 'P2 left'
[void](Driver 'failsteam refuse 50' 'failsteam: '); [void](Driver 'failsteam logoff' 'failsteam: ')
[void](Wait-ServerCondition -Context $ctx -Description 'the Steam login is lost' -Seconds 30 -Condition { if ((Slots) -match 'ready=False') { return $true }; return $null })
[void](Ask 'P2' 'route hold off'); Start-Sleep 6
$sl = Slots
Check 'nobody comes in while only ''steam'' is not ready' ($sl -match 'slot2=nobody in2=False') 'no answer without the server''s Steam login'
Check 'P1''s slot outlasts the server''s Steam login' ($sl -match 'slot1=P1 in1=True') 'losing Steam alone puts nobody out (S32)'
[void](Driver 'failsteam refuse 0' 'failsteam: ')
$n = @(ServerLog).Count; $one = Field $sl 'character1'
Wait-World 'P2' 'Admitted' 'once Steam is back' 150; Wait-World 'P1' 'Admitted' 'P1 again' 60
Wait-Slots $bothIn 'both in after the Steam login came back'
$new = @(ServerLog | Select-Object -Skip $n)
Check 'P1 comes back into the same slot and character after a Steam outage' ((Field $sl 'character1') -eq $one -and [bool]($new -match 'P1 is connected again') -and !($new -match 'P1 has been silent|Steam refused the ticket')) 'the server ended its old Steam sessions, so the new tickets counted at once'

# ---- Duplicate, occupied, third ----
$before = $sl
$n = @(ServerLog).Count
[void](Ask 'P2' 'route again')
[void](Wait-Log 'Slots: P2 is connected again' 40 'P2''s newer connection takes over its slot' $n)
$sl = Slots; $new = @(ServerLog | Select-Object -Skip $n)
Check 'a player who connects anew gets the same slot and character, not a second one' ($sl -match $bothIn -and (Field $sl 'character2') -eq (Field $before 'character2') -and !($new -match 'the slot is free')) 'the slot was never free in between'
Wait-World 'P2' 'Admitted' 'over the newer connection'
Check 'an account that is in gets no second slot' ((Extra 'P' 'AlreadyIn') -and (Slots) -match $bothIn) $extra
Check 'an uninvited third player is refused' ((Extra 'B' 'NotInvited') -and (Slots) -match $bothIn) $extra
Send-Invitation $playerB
Check 'an invited third player finds the world full' ((Extra 'B' 'Full') -and (Slots) -match $bothIn) $extra
$sl = Slots
Check 'the refused attempts changed neither player''s character' ((Field $sl 'character1') -eq (Field $before 'character1') -and (Field $sl 'character2') -eq (Field $before 'character2') -and (Field $sl 'noahs') -eq '3') 'same two characters'
$p1s = Ask 'P1' 'route status'; $st = Ask 'P2' 'route status'
Check 'every answer reached the game it was for' ((Field $p1s 'slotsSeen') -eq '[1]' -and (Field $st 'slotsSeen') -eq '[2]' -and (Field $p1s 'world') -eq 'Admitted' -and (Field $st 'world') -eq 'Admitted') 'P1''s game only ever heard of slot 1, P2''s only of slot 2'
Check 'the server''s own copy is no player' ((Field $p1s 'members') -match '^[12]/2$' -and (Field $p1s 'party') -eq '[1,2]' -and (Field $sl 'connected') -eq '2' -and (Field $sl 'server') -notin (Field $sl 'character1'), (Field $sl 'character2') -and (Field $p1s 'playingOnline') -eq 'False') 'two players in both games'' lists and on the server; its Noah holds no slot'

# ---- S18 at the moment of coming in: P1's tutorial counts for P2 as well ----
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=nobody' 'P2 left'
Check 'a free slot goes to another invited friend' ((Extra 'B' 'Admitted') -and [bool](@(ServerLog) -match 'Slots: P2 came in')) $extra
[void](Ask 'P2' 'route hold off')
Wait-World 'P2' 'Full' 'B still holds the slot' 20
Check 'an occupied slot is not given away' ((Slots) -match 'slot2=B in2=True') 'A waits while B holds it'
Wait-World 'P2' 'Admitted' 'B fell silent' 40
Wait-Slots $bothIn 'A in B''s former slot'
Check 'a silent player''s slot in town becomes free' ([bool](@(ServerLog) -match 'P2 has been silent for \d+ s; the slot is free')) 'after 15 s'
[void](Ask 'P2' 'route hold on'); Wait-Slots 'slot2=nobody' 'P2 left'
[void](Ask 'P1' 'route say tutorial=no')
Wait-Slots 'slot1=nobody' 'P1 without a finished tutorial'
[void](Ask 'P2' 'route hold off')
Wait-World 'P2' 'HostTutorial' 'P1''s tutorial'
Check 'P2 waits until P1''s tutorial is finished too' ((Slots) -match 'slot1=nobody in1=False character1=none slot2=nobody in2=False') 'S18, checked at the moment of coming in'
[void](Ask 'P1' 'route say')
Wait-World 'P1' 'Admitted' 'P1 again'; Wait-World 'P2' 'Admitted' 'P2 again'
Wait-Slots $bothIn 'both in again'

# ---- Both leave and come back: the empty session (S11) follows the real players now ----
$n = @(ServerLog).Count
[void](Ask 'P1' 'route hold on'); [void](Ask 'P2' 'route hold on')
[void](Wait-Log 'S11: play is frozen' 30 'the empty session freezes' $n)
[void](Ask 'P1' 'route hold off'); [void](Ask 'P2' 'route hold off')
Wait-World 'P1' 'Admitted' 'P1 back'; Wait-World 'P2' 'Admitted' 'P2 back'
[void](Wait-Log 'S11: play resumes' 30 'play goes on' $n)
Wait-Slots $bothIn 'both in after the empty session'
Check 'players can come back into an empty session' ($true) 'frozen without players, going on with them'

}

# ---- A run: slots stay with their players, nobody comes in ----
[void](Wait-Status $main 'Ready: waiting in town' 60 'ready for a run')
if (!$RunOnly) {
$n = @(ServerLog).Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
$sl = Slots; $p1s = Ask 'P1' 'route status'; $st = Ask 'P2' 'route status'
Check 'both players keep their slots into a run' ($sl -match 'slot1=P1 in1=True character1=none slot2=A in2=True character2=none' -and (Field $p1s 'slot') -eq '1' -and (Field $st 'slot') -eq '2') 'their characters stay in town until input reaches them (step 09)'
Check 'nobody comes in during a run' (Extra 'B' 'InRun') $extra
[void](Ask 'P2' 'route hold on')
Wait-Slots 'slot2=A in2=False' 'P2 left during the run'
[void](Ask 'P2' 'route hold off')
Wait-World 'P2' 'InRun' 'live entry is v0.5.5-b'
Check 'a slot stays with its player during a run' ((Extra 'B' 'InRun') -and (Slots) -match 'slot2=A in2=False') 'neither given away nor re-entered'
}

# ---- Leaving while a run starts: the slot is kept from the start command on (S16) ----
function End-Run([string]$what) {
    $n = @(ServerLog).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    [void](Wait-Log 'Slots: P2''s slot is free again: the world is back in town' 120 "back in town after $what" $n)
    [void](Wait-Status $main 'Ready: waiting in town' 90 'ready for another run')
    Wait-World 'P2' 'Admitted' 'in town again'; Wait-Slots $bothIn 'both in after the run'
    Check "a slot kept through $what is free again in town" ($true) 'and its player comes back in'
}
if (!$RunOnly) { End-Run 'the first run' }
# First as the game is, then with its dungeon ID hidden from the slots for 5 s, so that the world still looks like town.
foreach ($how in 'as the game is', 'with no dungeon ID yet') {
    [void](Driver 'slots drop' 'slot-watch: watching')
    if ($how -ne 'as the game is') { [void](Driver 'slots blind' 'slot-watch: watching') }
    $n = @(ServerLog).Count; $w = @(Read-ServerLogLines -Path $serverTrace).Count
    Press (Wait-Id $main 'StartRun') 'Start run'
    [void](Wait-Log 'Starting dungeon' 30 'the run starts' $n)
    $b = Extra 'B' 'InRun' 12
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
    $seen = @(Read-ServerLogLines -Path $serverTrace | Select-Object -Skip $w | Where-Object { $_ -match 'slot-watch: ' } | ForEach-Object { $_ -replace '^\S+ slot-watch: ', '' })
    $seen | ForEach-Object { Step "watch: $_" }
    $new = @(ServerLog | Select-Object -Skip $n)
    Check "leaving on the first check after the start command keeps the slot, $how" ([bool]($seen -match 'P2 left \(True\)') -and (Slots) -match 'slot2=A in2=False' -and !($seen -match 'slot2=(nobody|B|other)') -and !($new -match 'slot is free')) 'on every check up to the first room'
    Check "a third player gets nothing meanwhile, $how" $b $extra
    Wait-World 'P2' 'InRun' 'its slot waits for it'
    if ($how -eq 'as the game is') { End-Run 'the second run' }
}
Stop-Hosting 'slots'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, $playerB, '7656119\d{10}').Count)) 'server and game logs name attachments and slots only'
