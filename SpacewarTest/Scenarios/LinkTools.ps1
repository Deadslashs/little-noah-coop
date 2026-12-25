# Shared by LoseLinks.ps1 (step 12) and LoseSteam.ps1 (step 13): how both games and the server see the links.
function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }
function Links { [void](Driver 'link status' 'link: server'); $r = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'link: server' })[-1] -replace '^\S+ ', ''; Step $r; return $r }
function Wait-Links([string]$pattern, [string]$what, [int]$seconds = 15) {
    [void](Wait-ServerCondition -Context $ctx -Description "the server: $what" -Seconds $seconds -Condition { $script:ls = Links; if ($ls -match $pattern) { return $true }; return $null })
}
function Wait-Link([string]$who, [string]$pattern, [string]$what, [int]$seconds = 20) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $what" -Seconds $seconds -Condition { $script:gl = Link $who; if ($gl -match $pattern) { return $true }; return $null })
}
function Since([int]$from, [string]$pattern) { , @(ServerLog | Select-Object -Skip $from | Where-Object { $_ -match $pattern } | ForEach-Object { $_ -replace '^\S+ ', '' }) }
function When([string]$line) { [DateTimeOffset]::Parse(($line -split ' ')[0], [cultureinfo]::InvariantCulture) }
function Said-After([string]$who, [int]$from, [string]$text, [string]$what) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who is told: $what" -Seconds 15 -Condition { $script:line = @(Said $who | Select-Object -Skip $from) -match $text; if (@($line).Count) { return $true }; return $null })
    return ([string]@($line)[0]) -replace '^.*\[online\] ', ''
}
function Tell-Long([string]$who, [int]$from, [string]$text, [int]$seconds) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who is told: $text" -Seconds $seconds -Condition { $script:line = @(Said $who | Select-Object -Skip $from) -match $text; if (@($line).Count) { return $true }; return $null })
    return ([string]@($line)[0]) -replace '^.*\[online\] ', ''
}
# Its player pushes the stick: nothing may happen in a game that stands still.
function Pushed([string]$who) {
    $a = Spot ((Field (Link $who) 'own') + ',x'); Send-Driver $who 'seq -1 0 700; 0 0 200; 1 0 300; 0 0 100'; Start-Sleep 2
    $b = Spot ((Field (Link $who) 'own') + ',x'); [Math]::Round([Math]::Abs($a.X - $b.X) + [Math]::Abs($a.Y - $b.Y), 3)
}
function Start-Run([string]$what) {
    [void](Wait-Status $main 'Ready: waiting in town' 90 "ready for $what"); $n = @(ServerLog).Count
    Press (Wait-Id $main 'StartRun') 'Start run'
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 "the first room checkpoint of $what" $n)
    $there = Field (Moves 'server') 'place'
    foreach ($w in 'P1', 'P2') { [void](Wait-ServerCondition -Context $ctx -Description "$w is in the run's room and sees the other" -Seconds 120 -Condition { $m = Moves $w; if ((Field $m 'place') -eq $there -and (Field $m 'free') -eq 'True' -and (Field $m 'other') -ne 'none') { return $true }; Start-Sleep 1; return $null }) }
}
# What the launcher tells P1 about the players (step 14 correction). Only a P1 whose game is closed is told to open it.
function Launcher-Says([string]$name, [string]$pattern, [string]$picture = '') {
    $s = ''; for ($i = 0; $i -lt 16; $i++) { $s = Status $main; if ($s -match $pattern) { break }; Start-Sleep -Milliseconds 500 }
    if ($picture) { Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) $picture }
    Check $name ($s -match $pattern -and ($s -notmatch 'open Little Noah from Steam' -or $pattern -match 'open Little Noah')) "P2: $(($s -split 'P2: ')[1] -replace "`r?`n.*", '')"
}
# A player's game really closes, and P1's opens again (steps 14 and 15).
$checkOpening = $false
function Exit-Game([string]$who, [string]$tag) {
    $script:n = @(ServerLog).Count
    if ($who -eq 'P1') { $p = Get-Process -Id @(Games)[0].ProcessId; $logs = $gameLogs } else { $p = Get-Process -Id $p2.Id; $logs = $guestLogs }
    $null = $p.Handle; [void]$p.CloseMainWindow(); $script:closedAt = [DateTimeOffset]::UtcNow
    if (!$p.WaitForExit(20000)) { throw "$who's game did not close" }
    Step "$who closed its game"
    foreach ($x in $logs.Keys) { if (Test-Path -LiteralPath $logs[$x]) { Copy-Item -LiteralPath $logs[$x] -Destination (Join-Path $ctx.EvidenceDir "$tag-$x"); Remove-Item -LiteralPath $logs[$x] -Force } }
}
# P1 opens its game again. The launcher offers that only when hosting starts, so P1 does it from Steam; here it is opened as the launcher opened it.
function Open-P1([string]$tag) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo($hostExe, '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $testRoot
    $v = @{ NOAH_DUAL = 'Host'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = '640'; NOAH_HEIGHT = '360'; NOAH_QA_INPUT = '1'; NOAH_BRIDGE = '0'
        NOAH_NATIVE_LOBBY = '1'; NOAH_ROUTE_PORT = "$routePort"; NOAH_GOD = '1'; NOAH_LOAD = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
    foreach ($k in $v.Keys) { $psi.EnvironmentVariables[$k] = $v[$k] }
    [void]$ctx.ActiveProcesses.Add([Diagnostics.Process]::Start($psi))
    if ($checkOpening) { Launcher-Says "while P1's game opens ($tag) nobody is told to open it" 'Your game is open but not in the co-op world yet' }
    Wait-Game $tag
}
