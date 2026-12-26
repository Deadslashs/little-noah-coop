# The hands-on part of case c (NOAH_SANDBOX_HANDOVER=<folder>): the user plays P1 and the bot plays P2 in $fight. It is an
# observation, not an acceptance check. The fight stays frozen until <folder>\go exists, and runs until <folder>\done does.
$signals = $env:NOAH_SANDBOX_HANDOVER
foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze on') }
$size = Get-HandoverSize
foreach ($w in 'P1', 'P2') { [void](Tell $w "window $($size.W) $($size.H)" '^window: ') }
Start-Sleep 5
$left = $size.Area.L; $top = $size.Area.T
Set-HandoverWindow (Window 'P2') ($left + $size.W + 4) $top 'P2 - BOT (right)'
Set-HandoverWindow (Window 'P1') $left $top 'P1 - YOU (left)'
$p2Sound = [NoahHandover.Volume]::Set($p2.Id, 0.01); Step "handover: P2's volume set to 1% (was $p2Sound)"
[void](Tell 'P1' 'handover on' '^handover: ')

# Ordinary window input, as the user's: it must move P1 and leave P2 where it is.
function Spot([string]$who) { Value (Tell $who 'combat address' '^combat: address') 'noah' }
foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze off') }
$before = @{ P1 = Spot 'P1'; P2 = Spot 'P2' }
$h = Window 'P1'
Check 'handover: P1 has the keyboard focus' ([NoahHandover.Win]::Front($h)) 'foreground window'
foreach ($key in 68, 65) {   # D, A: the game's keyboard movement
    $scan = [byte][NoahCombat.Keys]::MapVirtualKey($key, 0)
    [NoahCombat.Keys]::keybd_event($key, $scan, 0, 0); Start-Sleep -Milliseconds 500; [NoahCombat.Keys]::keybd_event($key, $scan, 2, 0)
    Start-Sleep 1
    if ((Spot 'P1') -ne $before.P1) { break }
}
$after = @{ P1 = Spot 'P1'; P2 = Spot 'P2' }
foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze on') }
Check 'handover: ordinary key input moves P1' ($after.P1 -ne $before.P1) "$($before.P1) -> $($after.P1)"
Check 'handover: the same input leaves P2 where it was' ($after.P2 -eq $before.P2) "$($before.P2) -> $($after.P2)"
[void](Capture-Sandbox 'handover-ready')
Step "HANDOVER READY in $fight. Waiting for $signals\go (no time limit of less than an hour)"

$until = (Get-Date).AddMinutes(60)
while (!(Test-Path -LiteralPath "$signals\go") -and !(Test-Path -LiteralPath "$signals\done") -and (Get-Date) -lt $until) {
    if ($p2.HasExited -or !@(Games).Count) { throw 'a game closed while waiting for the user' }
    & $global:NoahGuard
    Start-Sleep 1
}
$observed.handover = [ordered]@{ room = $fight; size = "$($size.W)x$($size.H)"; began = $null; ended = $null; clears = $null }
if (Test-Path -LiteralPath "$signals\go") {
    [void][NoahHandover.Win]::Front((Window 'P1'))
    $observed.handover.began = [DateTime]::UtcNow.ToString('O')
    foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze off') }
    Send-Driver 'P2' 'clear 3600 stay'
    Step 'handover: the user has P1; the bot plays P2'
    $until = (Get-Date).AddMinutes(60); $cleared = @()
    while (!(Test-Path -LiteralPath "$signals\done") -and (Get-Date) -lt $until) {
        if ($p2.HasExited -or !@(Games).Count) { Step 'handover: a game was closed'; break }
        $now = @('P1', 'P2' | Where-Object { @(Record $_ " event=clear at=$([regex]::Escape($fight)) by=ClearContent origin=natural").Count })
        if ($now.Count -ne $cleared.Count) { $cleared = $now; Step "handover: the room is clear in $($cleared -join ' and ')" }
        & $global:NoahGuard
        Start-Sleep 2
    }
    Send-Driver 'P2' 'clear 0'
    $observed.handover.ended = [DateTime]::UtcNow.ToString('O'); $observed.handover.clears = $cleared -join ','
    [void](Capture-Sandbox 'handover-end')
}
[void](Tell 'P1' 'handover off' '^handover: ')
foreach ($w in 'P1', 'P2') { [void](Dev $w 'freeze off') }
foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
Keep-Records 'handover'
$r = Dev 'server' 'clear' 120; Check 'handover: dev clear on the server before stopping' ($r -match '^dev: done clear') $r
if ($p2Sound -ge 0 -and !$p2.HasExited) { [void][NoahHandover.Volume]::Set($p2.Id, $p2Sound) }
