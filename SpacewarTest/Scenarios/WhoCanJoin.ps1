# The Access part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 05 (S18, S33, S35, D8): what the hosted server asks of a game that reached it. P1's and P2's games are
# real and Steam confirms their real ticket. Both use one Steam account, so P2 stands in as player A (RouteAudit.cs),
# whose friendship the test sets. The invitation is the real file, written as a developer control.
. "$PSScriptRoot\TwoGames.ps1"
$playerA = '76561201960265729'   # stand-in A; not an account of ours
function Send-Invitation([string]$text) {
    $n = @(ServerLog).Count
    [IO.File]::WriteAllText((Join-Path $current 'NoahServer.invite'), $text)
    [void](Wait-Log 'Access: (P1 (invited|took back)|an invitation without)' 20 'the invitation file' $n)
}
function Friend([string]$yes) { Driver "access friend A $yes" 'access: stand-in' }
# The server's present answer to a game, settled.
function Wait-Answer([string]$who, [string]$code, [string]$why, [int]$seconds = 30) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: the answer $code ($why)" -Seconds $seconds -Condition { $script:st = Ask $who 'route status'; if ((Field $st 'access') -eq $code) { return $true }; return $null })
    Start-Sleep 2; $script:st = Ask $who 'route status'
}
function Refused([string]$name, [string]$code, [string]$seen) {
    Wait-Answer 'P2' $code $name
    $p1s = Ask 'P1' 'route status'
    Check $name ((Field $st 'access') -eq $code -and (Field $st 'attached') -eq 'False' -and (Field $st 'lobby') -eq '0' -and (Field $p1s 'members') -eq '1/2' -and [bool](@(Said) -match $seen)) "refused: $code; not in the lobby; P2 was told why"
}
function Said { @((Read-Shared $guestLogs['mod.log']) -split "`r?`n" | Where-Object { $_ -match '\[online\]' }) }
function Allowed([string]$name) {
    Wait-Answer 'P2' 'Allowed' $name
    [void](Wait-ServerCondition -Context $ctx -Description "P2 attached ($name)" -Seconds 30 -Condition { $script:st = Ask 'P2' 'route status'; if ((Field $st 'attached') -eq 'True') { return $true }; return $null })
    Check $name ((Field $st 'lobby') -eq $lobbyId) 'allowed, in the lobby and attached'
}
function SaveHash([string]$dir) { (Get-FileHash -LiteralPath (Join-Path $dir 'SaveData00.sav')).Hash }

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-Answer 'P1' 'Allowed' 'P1 needs no invitation'
$log = @(ServerLog)
Check 'P1 may join with a Steam account that Steam confirmed' ([bool]($log -match 'Access: Steam confirmed the account of attachment 1') -and [bool]($log -match 'attachment 1\) may join; identity confirmed by Steam: True')) 'P1 needs neither friendship nor an invitation'
[void](Ask 'P1' 'panel host' '^panel: '); Start-Sleep 1
Save-Picture (Get-Process -Id @(Games)[0].ProcessId).MainWindowHandle 'p1-lobby-panel'
[void](Ask 'P1' 'panel close' '^panel: ')
$real = Driver 'access check' 'access: real'
$mods = @(Read-ServerLogLines -Path "$serverCopy\SpacewarTest\GameDriver\trace.log" | Where-Object { $_ -match 'access: mods' })[-1]
Step ($mods -replace '^\S+ ', '')
$real = @(Read-ServerLogLines -Path "$serverCopy\SpacewarTest\GameDriver\trace.log" | Where-Object { $_ -match 'access: real' })[-1]
Check 'the server reads P1''s real friends list' ($real -match 'readable=True a friend=True a stranger=False') 'a real friend is recognized, a stranger is not (no name or ID logged)'
Check 'mod versions play together only when listed' ($mods -match 'same=Allowed unlisted=ModVersion host-lists-guest=Allowed guest-lists-host=Allowed') ($mods -replace '^\S+ access: ', '')
$unnamed = @(Read-ServerLogLines -Path "$serverCopy\SpacewarTest\GameDriver\trace.log" | Where-Object { $_ -match 'access: unnamed mods' })[-1]
Check 'a game without a mod version is never compatible' ($unnamed -match 'guest=ModVersion host=ModVersion both=ModVersion blank-entries=ModVersion listed-anyway=ModVersion') ($unnamed -replace '^\S+ access: ', '')

# ---- P2's own tutorial, with every other condition met: a native save put back into the introduction ----
[void](Friend 'yes'); Send-Invitation $playerA
$unfinished = Join-Path $guestSaves 'SaveData00.sav'
Remove-Item -LiteralPath $unfinished
[void](Ask 'P1' "introunfinished $(Join-Path $ctx.EarlySaves 'SaveData00.sav')|$unfinished" '^introunfinished')
$before = SaveHash $guestSaves
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Refused 'a guest whose own tutorial is unfinished is refused' 'Tutorial' 'Finish the tutorial in your own save first'
Check 'P2''s game reads its own save as unfinished' ((Field $st 'tutorial') -eq 'no') 'read natively in P2''s game'
Save-Picture (Get-Process -Id $p2.Id).MainWindowHandle 'p2-tutorial'
[void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { Stop-Process -Id $p2.Id -Force; [void]$p2.WaitForExit(10000) }
Check 'nothing finished the tutorial for P2' ((SaveHash $guestSaves) -eq $before) 'P2''s save is byte for byte the same'
foreach ($n in @($guestLogs.Keys)) { if (Test-Path -LiteralPath $guestLogs[$n]) { Copy-Item -LiteralPath $guestLogs[$n] -Destination (Join-Path $ctx.EvidenceDir "p2-tutorial-$n"); Remove-Item -LiteralPath $guestLogs[$n] -Force } }

# ---- The lobby ID alone, and each permission alone ----
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav') $guestSaves -Force
$before = SaveHash $guestSaves
[void](Friend 'no'); Send-Invitation "-$playerA"
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Refused 'a lobby ID alone lets nobody in' 'NotFriend' 'Only the host''s Steam friends can join'
Save-Picture (Get-Process -Id $p2.Id).MainWindowHandle 'p2-refused'
Send-Invitation $playerA
Start-Sleep 3
Refused 'an invitation without friendship is not enough' 'NotFriend' 'Only the host''s Steam friends can join'
Send-Invitation "-$playerA"; [void](Friend 'yes')
Refused 'friendship without an invitation is not enough' 'NotInvited' 'The host has not invited you yet'
Send-Invitation 'not a Steam ID'
Send-Invitation $playerA
Allowed 'an invited friend may join while already waiting'

# ---- Each player's tutorial counts for that player only ----
[void](Ask 'P1' 'route say tutorial=no')
Wait-Answer 'P1' 'Tutorial' 'P1''s own tutorial'
$p1s = $st; $st = Ask 'P2' 'route status'
Check 'P1''s unfinished tutorial is P1''s own refusal' ((Field $p1s 'access') -eq 'Tutorial' -and (Field $st 'access') -eq 'Allowed') 'P1 refused, P2 still allowed'
[void](Ask 'P1' 'route say'); Wait-Answer 'P1' 'Allowed' 'P1 again'

# ---- The Steam account must be confirmed ----
foreach ($t in 'bad', 'none') {
    $n = @(Route 'P2').Count
    [void](Ask 'P2' "route ticket $t")
    [void](Wait-Route 'P2' 'the server says: Identity' 15 'an unconfirmed account' $n)
    $st = Ask 'P2' 'route status'
    Check "an account Steam does not confirm is refused ($t ticket)" ((Field $st 'access') -eq 'Identity' -and (Field $st 'attached') -eq 'False') 'friend, invited and tutorial finished, still refused'
    Allowed "a real ticket lets the same game back in ($t)"
}

# ---- Versions ----
$game = [regex]::Match((@(ServerLog) -match 'attachment 1\) may join')[0], 'game (\S+), mod (\S+?),')
$mod = [version]$game.Groups[2].Value
$older = "$($mod.Major).$($mod.Minor).$($mod.Build - 1)"; $newer = "$($mod.Major).$($mod.Minor).$($mod.Build + 1)"
function Rejoin([string]$say) {
    [void](Ask 'P2' 'route forget'); [void](Ask 'P2' "route say sandbox=A$(if ($say) { ";$say" })")
    $script:said = @(Said).Count
    Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
}
foreach ($v in @(
    @('an older protocol', 'protocol=0', 'Protocol', 'Your co-op mod is too old for this host. Update it'),
    @('a newer protocol', 'protocol=99', 'Protocol', 'The host''s co-op mod is too old for yours. Ask the host to update it'),
    @('an older game', 'game=0.0.1', 'GameBuild', 'Your Little Noah is older than the host''s. Update the game in Steam'),
    @('a newer game', 'game=99.0', 'GameBuild', 'The host''s Little Noah is older than yours. Ask the host to update the game'),
    @('another build of the same game version', 'code=0000000000000000', 'GameBuild', 'Both players should update Little Noah in Steam'),
    @('an older mod that is not listed', "mod=$older", 'ModVersion', 'Your co-op mod is too old for this host. Update it'),
    @('a newer mod that is not listed', "mod=$newer", 'ModVersion', 'The host''s co-op mod is too old for yours. Ask the host to update it'),
    @('an empty mod version', 'mod=', 'ModVersion', 'Both players need the same version. (yours unknown, host'),
    @('no mod version at all', 'mod', 'ModVersion', 'Both players need the same version. (yours unknown, host'))) {
    $n = @(Route 'P2').Count
    Rejoin $v[1]
    [void](Wait-Route 'P2' "the server says: $($v[2])" 30 $v[0] $n)
    [void](Wait-ServerCondition -Context $ctx -Description "P2 is told what to do ($($v[0]))" -Seconds 15 -Condition { if (@(Said | Select-Object -Skip $said) -match [regex]::Escape($v[3])) { return $true }; return $null })
    $st = Ask 'P2' 'route status'; $p1s = Ask 'P1' 'route status'
    Check "$($v[0]) is refused with what to do" ((Field $st 'joining') -eq '0' -and (Field $st 'lobby') -eq '0' -and (Field $p1s 'members') -eq '1/2') "$($v[2]): $($v[3])"
}
Rejoin "mod=$newer;accepts=$mod"
Allowed 'a newer mod that lists the host''s version may join'
Rejoin ''
Allowed 'the same versions may join again'

# ---- Taking the invitation back, and an invitation after a crash ----
Send-Invitation "-$playerA"
Wait-Answer 'P2' 'NotInvited' 'the invitation was taken back'
Check 'an invitation can be taken back' ((Field $st 'attached') -eq 'False') 'P2 is detached'
Send-Invitation $playerA; Allowed 'and given again'
Keep-ServerLog 'before-crash'
$dead = @(Servers)[0].ProcessId; $n1 = @(Route 'P1').Count
Stop-Process -Id $dead -Force; Step "server pid $dead killed, as in a crash"
[void](Wait-Route 'P1' 'the lobby names no server now' 60 'takes the dead server out of the lobby' $n1)
[void](Wait-Route 'P1' 'the lobby names the server .*reads back True' 300 'names the restarted server' $n1)
[void](Friend 'yes')
$mark = @(ServerLog).Count
Allowed 'an invited friend needs no new invitation after a crash'
Send-Invitation "-$playerA"
Wait-Answer 'P2' 'NotInvited' 'the kept invitation was what let P2 in'
Check 'the kept invitation was what let P2 in' ((Field $st 'attached') -eq 'False') 'without it the restarted server refuses P2'

# ---- One connection per Steam account: here P2's game is no stand-in, so Steam really gives it P1's session ----
function Sessions { [void](Driver 'access sessions' 'access: sessions'); @(Read-ServerLogLines -Path "$serverCopy\SpacewarTest\GameDriver\trace.log" | Where-Object { $_ -match 'access: sessions' })[-1] -replace '^\S+ ', '' }
function Join-AsP1 {
    [void](Ask 'P2' 'route forget'); [void](Ask 'P2' 'route say')
    Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
    Wait-Answer 'P2' 'Allowed' 'the newer connection of P1''s account'
}
Join-AsP1
Wait-Answer 'P1' 'Replaced' 'the earlier connection'
$now = Sessions
Check 'a newer connection takes the confirmation from the earlier one' ($now -match 'confirmed=1 accounts=1$' -and [bool](@(ServerLog) -match 'is no longer confirmed: the same Steam account connected again as attachment \d+ and replaces it')) $now
Check 'the replaced player is told why' ([bool]((Read-Shared $gameLogs['mod.log']) -match 'Your Steam account is now connected from another game')) 'P1''s game says so'
Start-Sleep 12   # the replaced game asks about every second, and a game without confirmation takes a new ticket after 5 s
$p1s = Ask 'P1' 'route status'; $st = Ask 'P2' 'route status'
Check 'the replaced connection cannot take it back by asking' ((Field $p1s 'access') -eq 'Replaced' -and (Field $st 'access') -eq 'Allowed' -and (Sessions) -match 'confirmed=1 accounts=1$') 'still replaced after 12 s'
[void](Ask 'P2' 'route forget')   # the newer game falls silent
Wait-Answer 'P1' 'Allowed' 'the newer connection is gone' 100
Check 'it counts again once the newer one is gone' ((Sessions) -match 'confirmed=1 accounts=1$') 'after the server forgot the silent one, with Steam confirming it anew'
Join-AsP1
Wait-Answer 'P1' 'Replaced' 'the earlier connection again'
$n = @(Said).Count
[void](Ask 'P1' "route name $(Server-Id)")   # the lobby keeps naming the server while P1's game reconnects, so P2 has no reason to
[void](Ask 'P1' 'route again')
Wait-Answer 'P1' 'Allowed' 'P1 connected anew'
[void](Wait-ServerCondition -Context $ctx -Description 'P2''s replaced game stops joining' -Seconds 20 -Condition { $script:st = Ask 'P2' 'route status'; if ((Field $st 'joining') -eq '0') { return $true }; return $null })
Check 'a replaced guest leaves and is told why' ((Field $st 'lobby') -eq '0' -and (Field $st 'attached') -eq 'False' -and [bool](@(Said | Select-Object -Skip $n) -match 'Your Steam account is now connected from another game') -and (Sessions) -match 'confirmed=1 accounts=1$') 'P2 out, P1''s newer connection in'

Stop-Hosting 'access'
Check 'the checks changed no personal save' ((SaveHash $guestSaves) -eq $before -and (SaveHash $saves) -eq (Get-FileHash (Join-Path $ctx.EarlySaves 'SaveData00.sav')).Hash) 'P1''s and P2''s saves are byte for byte the same'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name attachments only'
