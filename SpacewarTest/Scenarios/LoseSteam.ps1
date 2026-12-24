# The Steam part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 13 (S32, S51): the server really loses its Steam login while both players are in, in town and in a run. Links that
# work go on working and nobody new comes in; links that fail meanwhile follow step 12. When Steam is back the lobby leads
# to the server again, whether its ID stayed the same or changed. -RunOnly leaves out the part in town.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
$gone = 'the link to P\d is lost|P\d (is away|has been silent|is gone|may no longer join|left)'
function Lose-Steam([string]$what) {
    $script:idWas = Server-Id; $script:from = @(ServerLog).Count; $script:r1 = @(Route 'P1').Count; $script:said1 = @(Said 'P1').Count
    [void](Driver 'failsteam refuse 50' 'failsteam: '); [void](Driver 'failsteam logoff' 'failsteam: ')
    [void](Wait-Log 'Steam: game server lost its login' 20 "Steam goes away ($what)" $from); $script:lostAt = Get-Date
    [void](Wait-ServerCondition -Context $ctx -Description 'the ID file is gone' -Seconds 10 -Condition { if (!(Test-Path -LiteralPath $idFile)) { return $true }; return $null })
}
function Return-Steam {
    $script:back = @(ServerLog).Count
    [void](Driver 'failsteam refuse 0' 'failsteam: ')
    [void](Wait-Log 'Steam: reconnected .* new server ID' 90 'Steam is back' $back); $script:how = $hit -replace '^\S+ ', ''
    [void](Wait-ServerCondition -Context $ctx -Description 'the lobby names the current server' -Seconds 60 -Condition { $script:st = Ask 'P1' 'route status'; if ((Test-Path -LiteralPath $idFile) -and (Field $st 'says') -eq (Server-Id) -and (Field $st 'target') -eq (Server-Id)) { return $true }; return $null })
}
# Within one process the server keeps its ID. Another ID comes with another process: this one is ended and the watchdog starts the next.
function New-Server {
    $script:n = @(ServerLog).Count; $script:idWas = Server-Id; $dead = @(Servers)[0].ProcessId
    Stop-Process -Id $dead -Force; Step "server pid $dead ended"
    [void](Wait-Log 'Status ready: ' 300 'the next server is ready' $n)
    [void](Driver 'access friend A yes' 'access: stand-in')
}
function Until-Away([int]$seconds) { while (((Get-Date) - $lostAt).TotalSeconds -lt $seconds) { Start-Sleep -Milliseconds 200 } }
$both = 'part1=True waiting1=False lost1=False .*part2=True waiting2=False lost2=False .*leader=1 connected=2 empty=False'

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); [void](Driver 'access friend B yes' 'access: stand-in'); Send-Invitation $playerA; Send-Invitation $playerB
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'; Start-Sleep 4

if (!$RunOnly) {
# ---- In town, both links work ----
Lose-Steam 'in town'
Start-Sleep 5; $s1 = Ask 'P1' 'route status'; $s2 = Ask 'P2' 'route status'
Check 'neither game lets go of its working link' ((Field $s1 'world') -eq 'Admitted' -and (Field $s1 'target') -eq $idWas -and (Field $s2 'world') -eq 'Admitted' -and (Field $s2 'target') -eq $idWas) "P1: $(Field $s1 'world'), P2: $(Field $s2 'world')"
Play 'town-away' '-1 0 400; 0 0 200; 1 0 300' '-1 0 500; 0 0 100; 1 0 400' 4
Check 'without Steam both players move and see each other' ((On-Track 'P1') -and (On-Track 'P2') -and $track['P1-moved'] -gt .8 -and $track['P2-moved'] -gt 1) "$(Text 'P1'); $(Text 'P2')"
Check 'the lobby names no server while Steam is away' ((Field (Ask 'P1' 'route status') 'says') -eq 'missing') 'nobody new is led to it'
Check 'P1 is told' ($true) (Said-After 'P1' $said1 'lost Steam\. You can play on' 'Steam is away')
Until-Away 24
Check 'a player who is not in does not come in' ((Extra 'B' 'none' 8) -eq $false -and $extra -notmatch 'access=|Admitted' -and (Slots) -match $bothIn) "a third player with a real ticket, friendship and an invitation was not even answered: $extra"
Until-Away 45
Check 'after 45 s without Steam both still take part' ((Links) -match $both -and !(Since $from $gone)) (Links)
# A link that fails and is back in time.
$n = @(ServerLog).Count
[void](Link 'P2' 'link cut 7'); Wait-Links 'part2=False .*lost2=True kept2=True' 'P2''s link is lost' 8
Wait-Links $both 'P2 takes part again' 12
Check 'in town a link that is back in time brings its player back without Steam' ((Since $n 'the link to P2 is back after .*takes part again').Count -eq 1) (Since $n 'the link to P2 is back after')[0]
# One that does not come back: the player connects anew only once Steam is back.
$n = @(ServerLog).Count
[void](Link 'P2' 'link cut on'); Wait-Links 'lost2=True' 'P2''s link is lost' 8
Wait-Links 'part1=True .*lost2=False kept2=False attached2=False' 'P2''s link is given up' 16
[void](Link 'P2' 'link join'); Start-Sleep 12
Check 'a player whose link is over does not come in again without Steam' ((Links) -match 'part1=True .*part2=False waiting2=False .*attached2=False' -and !(Since $n 'P2 (came in|is connected again)')) 'its link works again, its account cannot be confirmed'
Return-Steam
Wait-World 'P2' 'Admitted' 'P2 connects anew' 60; Wait-Links $both 'both take part'
Check 'when Steam is back P2 comes in by itself' ((Since $back 'Slots: P2 came in').Count -eq 1 -and (Since $back 'Steam confirmed the account').Count -ge 1) (Since $back 'Slots: P2 came in')[0]
Check 'P1 never left' (!(Since $from 'the link to P1 is lost|P1 (came in|is connected again|left|is away|is gone)')) $how
Check 'the lobby leads to the server again' ((Server-Id) -eq $idWas -eq ($how -match 'ID: False') -and (Field (Ask 'P2' 'route status') 'target') -eq (Server-Id)) (@(Route 'P1' | Select-Object -Skip $r1) -match 'lobby names' -join '; ')
Start-Sleep 4

# ---- In town, the server comes back with another ID ----
New-Server
[void](Wait-ServerCondition -Context $ctx -Description 'both games connect to the current ID' -Seconds 90 -Condition { $now = if (Test-Path -LiteralPath $idFile) { Server-Id }; $script:s1 = Ask 'P1' 'route status'; $script:s2 = Ask 'P2' 'route status'; if ($now -and (Field $s1 'target') -eq $now -and (Field $s2 'target') -eq $now -and (Field $s1 'says') -eq $now -and (Field $s1 'world') -eq 'Admitted' -and (Field $s2 'world') -eq 'Admitted') { return $true }; return $null })
Wait-Links $both 'both take part'
Check 'with another server ID both games reconnect to that one' ((Server-Id) -ne $idWas -and @(Servers).Count -eq 1) ((Since $n 'Slots: P\d (came in|is connected again)') -join '; ')
Start-Sleep 4
}

# ---- In a run ----
Start-Run 'the run'; Start-Sleep 3
Lose-Steam 'in a run'
$a = Moves 'server'
Play 'run-away' '-1 0 400; 0 0 200; 1 0 300' '-1 0 500; 0 0 100; 1 0 400' 4
$b = Moves 'server'
Check 'without Steam both play on in the run' ((On-Track 'P1') -and (On-Track 'P2') -and [int](Field $b 'accepted1') -gt [int](Field $a 'accepted1') -and [int](Field $b 'accepted2') -gt [int](Field $a 'accepted2')) "$(Text 'P1'); $(Text 'P2')"
[void](Driver 'failsteam playeraway' 'failsteam: told')
Until-Away 35
Check 'nobody lost the place, control or the lead' ((Links) -match $both -and !(Since $from $gone) -and (Link 'P1') -match 'cut=False .*holding=False' -and (Link 'P2') -match 'cut=False .*holding=False') "35 s without Steam, also after Steam's word that a player's account is offline: $((Since $from 'not connected to Steam now')[0])"
# Steam drops the lobby in an outage too.
$r2 = @(Route 'P2').Count; [void](Ask 'P1' 'route drop')
[void](Wait-Route 'P1' 'no longer exists; a new one follows' 20 'sees that its lobby is gone' $r1)
Start-Sleep 3
Check 'losing the lobby costs nobody the link' ((Links) -match $both) (Links)
Return-Steam
$new = Field $st 'lobby'
[void](Wait-Route 'P2' "leads a new lobby, $new" 30 'follows to the new lobby' $r2); [void](Wait-Route 'P2' "entered lobby $new" 30 'is in it' $r2)
Start-Sleep 3
Check 'P1''s game makes a new lobby and P2 follows' ($new -and $new -ne $lobbyId -and (Links) -match $both -and !(Since $from $gone)) "$how; lobby $new names $(if ((Field $st 'says') -eq (Server-Id)) { 'the current server' })"
Check 'the run went on all the time' (!(Since $from 'Slots: |Links: P\d leads')) 'no slot, character or leader changed'

# Without Steam in a run a link that fails follows step 12: back in time it waits, and the place is kept.
Start-Sleep 3; Lose-Steam 'in a run, then a link fails'
$n = @(ServerLog).Count
[void](Link 'P2' 'link cut 7'); Wait-Links 'part1=True .*part2=False .*lost2=True kept2=True' 'P2''s link is lost' 8
Wait-Links 'part1=True .*part2=False waiting2=True lost2=False' 'P2''s link is back' 12
Check 'in a run a link that is back in time leaves its player waiting' ((Since $n 'the link to P2 is back after .*It waits').Count -eq 1) (Since $n 'the link to P2 is back after')[0]
[void](Link 'P2' 'link cut on'); Wait-Links 'lost2=True' 'the waiting link fails' 8
Wait-Links 'part1=True .*lost2=False kept2=True attached2=False' 'it is given up, the place stays' 16
[void](Link 'P2' 'link join'); Start-Sleep 8
Check 'without Steam P2 does not connect anew' ((Links) -match 'part1=True .*waiting2=False .*kept2=True attached2=False') $ls
$p2Kept = @(Route 'P2').Count
Return-Steam
Wait-Links 'part1=True .*part2=False waiting2=True .*kept2=True' 'P2 is connected again and waits' 60
Check 'when Steam is back P2 is recognized and waits' ((Field (Ask 'P2' 'route status') 'world') -eq 'Reserved' -and !(Since $from 'the link to P1 is lost')) "$how; P1 played on"

# Another ID in the middle of a run: both links are over, so both wait (S51).
New-Server
Wait-Links 'part1=False waiting1=True .*kept1=True .*part2=False waiting2=True .*kept2=True' 'both are connected to the current ID and wait' 90
$s1 = Ask 'P1' 'route status'; $s2 = Ask 'P2' 'route status'
Check 'another ID during a run keeps both places' ((Server-Id) -ne $idWas -and (Field $s1 'target') -eq (Server-Id) -and (Field $s2 'target') -eq (Server-Id) -and (Field $s1 'world') -eq 'Reserved' -and (Field $s2 'world') -eq 'Reserved') 'P1 and P2 are recognized by the next server and wait'
Stop-Hosting 'steam'
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, $playerB, '7656119\d{10}').Count)) 'server and game logs name slots only'
