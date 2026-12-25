# Two players and the shared pause. For the parts of Test-LauncherHosting.ps1 (dot-sourced, after TwoGames, MoveTracks and LinkTools).
function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }
function Vote([string]$who) { [void](Link $who 'link vote') }
function Server([string]$command) { [void](Driver $command 'link: ') }
function Mark { $script:n = @(ServerLog).Count }
# In a pause only the clocks of the screen (HUD, menus) go on.
$still = 'state=Menu dt=0\.0000 runs=(?!\S*(Battle|Player|Object|Chara|Effect|Map))\S* ready=True'
$runs = 'state=Main dt=(?!0\.0000)\S+ .*ready=True'
function Paused([string]$what, [string]$yes = '0', [int]$seconds = 8) { Wait-Links "$still .*shared=Paused yes=$yes" $what $seconds }
function Playing([string]$what, [int]$seconds = 12) { Wait-Links "$runs .*shared=Play yes=0" $what $seconds }
function Held([string]$who) { Wait-Link $who 'state=Menu .*menus=\S*SystemMenu\S* pause=(paused|going)' 'this game stands still for the shared pause' 8 }
function Free([string]$who) { Wait-Link $who 'state=Main free=True .*pause=play' 'this game is free again' 8 }
function Both-Free { Free 'P1'; Free 'P2'; Start-Sleep 1 }
# How long the server kept its countdown, from its own log.
function Counted { $a = (Since $n 'play goes on in 3 s'); $b = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'Shared pause: (all .* play goes on in 3 s|play goes on [\d.]+ s after)' }); if ($a.Count -and $b.Count -ge 2) { ((When $b[-1]) - (When $b[-2])).TotalSeconds } else { 99 } }
function Tell([string]$who, [int]$from, [string]$text) { Said-After $who $from $text $text }
function Far([string]$a, [string]$b) { $x = Spot "$a,x"; $y = Spot "$b,x"; [Math]::Max([Math]::Abs($x.X - $y.X), [Math]::Abs($x.Y - $y.Y)) }
# One walks while the other's own menu is open: how far each came on the server.
function Walk([string]$who, [int]$way) {
    $a = Moves 'server'; Send-Driver $who "seq $way 0 700; 0 0 200"; Start-Sleep 3; $b = Moves 'server'
    foreach ($w in 'p1', 'p2') { [Math]::Round([Math]::Abs((Spot (Field $a $w)).X - (Spot (Field $b $w)).X), 2) }
}
$withSteam = $still, $runs
function Steam-Is([bool]$there) { $script:still, $script:runs = $withSteam | ForEach-Object { if ($there) { $_ } else { $_ -replace 'ready=True', 'ready=False' } } }
# Hosting with both players in the world.
function Host-Both {
    Host-ForTwo
    $script:lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
    Wait-World 'P1' 'Admitted' 'P1 comes in'
    [void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
    Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
    Start-P2 'sandbox=A'
    Wait-World 'P2' 'Admitted' 'P2 comes in' 60; Wait-Slots $bothIn 'both players'; Start-Sleep 3
}
