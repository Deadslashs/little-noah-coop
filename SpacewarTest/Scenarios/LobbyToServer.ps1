# The Lobby part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 04 (S09, S32, D7): P1's real game makes the lobby for the server the launcher hosts, and a second real
# game (Dual\Guest) with only the lobby ID finds that server. Both games use the PC's one Steam account.
$guestRoot = Join-Path $root 'SpacewarTest\Dual\Guest'
$guestExe = Join-Path $guestRoot 'LittleNoah.exe'
$guestSaves = Join-Path $guestRoot "TestSaves\$session"
$guestRequest = Join-Path $guestRoot 'BepInEx\config\NoahCoop.launch'
$guestLogs = [ordered]@{ 'mod.log' = "$guestRoot\BepInEx\LogOutput.log"; 'trace.log' = "$guestRoot\SpacewarTest\GameDriver\trace.log" }
$gameLogs['hang.log'] = Join-Path $testRoot 'BepInEx\NoahCoop-hang.log'
$guestLogs['hang.log'] = Join-Path $guestRoot 'BepInEx\NoahCoop-hang.log'
$current = Join-Path $sessionDir 'current'
$idFile = Join-Path $current 'NoahServer-steam.txt'

function Route([string]$who) { @((Read-Shared $(if ($who -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -split "`r?`n" | Where-Object { $_ -match '\[route\]' } | ForEach-Object { $_ -replace '^.*?\[route\] ', '' }) }
function Wait-Route([string]$who, [string]$pattern, [int]$seconds, [string]$what, [int]$after = 0) {
    $script:hit = $null
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $what" -Seconds $seconds -Condition {
        if ($who -eq 'P2' -and $p2.HasExited) { throw 'P2''s game closed' }
        $m = @(Route $who | Select-Object -Skip $after | Where-Object { $_ -match $pattern })
        if ($m.Count) { $script:hit = $m[0]; return $true }; return $null })
    Step "$who`: $($script:hit)"
    return $script:hit
}
function Ask([string]$who, [string]$command, [string]$pattern = '^route: ') {
    $dir = Join-Path $(if ($who -eq 'P1') { $testRoot } else { $guestRoot }) 'SpacewarTest\GameDriver'
    $trace = Join-Path $dir 'trace.log'
    $lines = { @(Read-ServerLogLines -Path $trace | ForEach-Object { $_ -replace '^\S+ ', '' } | Where-Object { $_ -match $pattern }) }
    $before = @(& $lines).Count
    $tmp = Join-Path $dir ('cmd-' + [guid]::NewGuid().ToString('N') + '.tmp'); [IO.File]::WriteAllText($tmp, $command)
    Move-Item -LiteralPath $tmp -Destination (Join-Path $dir 'command.txt') -Force
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: reply to '$command'" -Seconds 20 -Condition { if (@(& $lines).Count -gt $before) { return $true }; return $null })
    $reply = @(& $lines)[-1]
    Step "$who`: $command -> $reply"
    return $reply
}
function Field([string]$status, [string]$name) { [regex]::Match($status, "\b$name=(\S*)").Groups[1].Value }
function Server-Id { (Read-Shared $idFile).Trim() }
function World { $r = Fields (Join-Path $current 'NoahServer-session.txt'); "$(Session-Id) state=$($r['state']) where=$($r['where']) save=$((Get-FileHash -LiteralPath (Join-Path $current 'SaveData00.sav')).Hash.Substring(0, 12))" }

New-Item -ItemType Directory -Force $guestSaves | Out-Null
foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $ctx.EarlySaves $f) $guestSaves }
foreach ($f in @($guestLogs.Values) + @($guestRequest, "$guestRoot\SpacewarTest\GameDriver\command.txt")) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }

# ---- P1 hosts from the launcher; P1's game makes the lobby ----
Clear-GameLogs; Open-Launcher
Press (Wait-Id $main 'HostCoop') 'Host Co-op'
$picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 300
New-Item -ItemType Directory -Force "$serverCopy\BepInEx\plugins\NoahTestDriver", "$serverCopy\SpacewarTest\GameDriver" | Out-Null
Copy-Item (Join-Path $BuildDirectory 'NoahTestDriver.dll') "$serverCopy\BepInEx\plugins\NoahTestDriver\" -Force
Press (Find-Id $picker 'Slot1') 'slot 1'
Wait-Game 'p1'
[void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town')
$line = Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'
$lobbyId = [regex]::Match($line, 'lobby (\d+)').Groups[1].Value
[void](Wait-Route 'P1' 'the lobby names the server' 20 'the server in the lobby')
$id1 = Server-Id
$st = Ask 'P1' 'route status'
Check 'P1''s game makes one two-slot lobby that names the hosted server' ($line -match 'friends only, 2 slots' -and (Field $st 'lobby') -eq $lobbyId -and (Field $st 'members') -eq '1/2' -and (Field $st 'named') -eq $id1 -and @(Route 'P1' | Where-Object { $_ -match 'reads back True' }).Count -eq 1) "members $(Field $st 'members'), the lobby names the ID in the server's profile"
Check 'the lobby came after the server answered P1''s game' (@(Route 'P1')[0] -match 'the server answered' ) (@(Route 'P1')[0])
[void](Wait-Log 'the link works both ways \(attachment 1\)' 20 'P1''s answer to the server''s probe')
Check 'a probe works in each direction for P1''s game' ($true) 'the server answered a hello and P1''s game answered the server''s probe'
Save-Picture (Get-Process -Id @(Games)[0].ProcessId).MainWindowHandle 'p1-lobby'

# ---- A joining game meets a lobby with a missing, malformed and old server ID ----
[void](Ask 'P1' 'route name none')
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline   # what the launcher's Join Friend writes
$psi = New-Object System.Diagnostics.ProcessStartInfo($guestExe, '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
$psi.UseShellExecute = $false; $psi.WorkingDirectory = $guestRoot
$variables = @{ NOAH_DUAL = 'Guest'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = '640'; NOAH_HEIGHT = '360'; NOAH_QA_INPUT = '1'
    NOAH_BRIDGE = '0'; NOAH_NATIVE_LOBBY = '1'; NOAH_ROUTE_PORT = "$routePort"; NOAH_GOD = '1'; NOAH_LOAD = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
foreach ($n in $variables.Keys) { $psi.EnvironmentVariables[$n] = $variables[$n] }
$p2 = [Diagnostics.Process]::Start($psi); [void]$ctx.ActiveProcesses.Add($p2)
[void](Remember @(Get-CimInstance Win32_Process -Filter "ProcessId=$($p2.Id)") 'player')
Step "P2's game opened with the lobby ID, pid $($p2.Id)"
[void](Wait-ServerCondition -Context $ctx -Description 'P2''s game in play on its isolated saves' -Seconds 180 -Condition {
    $t = Read-Shared $guestLogs['trace.log']
    if ($p2.HasExited) { throw 'P2''s game closed' }
    if ($t -match 'Save path verified=False') { Stop-Process -Id $p2.Id -Force; throw 'P2''s game is not on its isolated saves' }
    if ($t -match "Save path verified=True .*$session" -and $t -match 'Seeded save in play') { return $true }; return $null })
$no = { param($s) (Field $s 'lobby') -eq '0' -and (Field $s 'attached') -eq 'False' }
[void](Wait-Route 'P2' 'refused: the lobby''s server ID is missing' 30 'refuses a missing ID')
$st = Ask 'P2' 'route status'
Check 'a lobby without a server ID is refused and not entered' ((& $no $st) -and (Field $st 'target') -eq '0') "attached $(Field $st 'attached'), nothing asked"
foreach ($bad in '12345', '76500000000000001') {
    $n = @(Route 'P2').Count
    if ($bad -ne '12345') { [void](Ask 'P1' 'route name none'); [void](Wait-Route 'P2' 'server ID is missing' 20 'sees no ID again' $n); $n = @(Route 'P2').Count }
    [void](Ask 'P1' "route name $bad")
    [void](Wait-Route 'P2' 'refused: the lobby''s server ID is malformed' 20 'refuses a malformed ID' $n)
    $st = Ask 'P2' 'route status'
    Check "an ID that is no game server is refused ($(if ($bad -eq '12345') { 'a number' } else { 'a player''s ID' }))" ((& $no $st) -and (Field $st 'target') -eq '0' -and !(@(Route 'P2' | Select-Object -Skip $n) -match 'asking it')) "attached $(Field $st 'attached'), nothing asked"
}
$old = [string]([uint64]$id1 -bxor [uint64]4242)   # well formed, but no running server has it
$n = @(Route 'P2').Count
[void](Ask 'P1' "route name $old")
[void](Wait-Route 'P2' 'refused: the named server .* does not answer' 45 'refuses an ID nobody answers' $n)
$st = Ask 'P2' 'route status'
Check 'an old server ID is refused and the lobby is not entered' ((& $no $st) -and (Field $st 'target') -eq $old) "asked it, no answer, attached $(Field $st 'attached')"

# ---- The right ID ----
$n = @(Route 'P2').Count
[void](Ask 'P1' 'route free')
[void](Wait-Route 'P2' 'attached to the server' 60 'attaches to the hosted server' $n)
$st = Ask 'P2' 'route status'
Check 'Join Friend resolves the current server ID and attaches' ((Field $st 'target') -eq $id1 -and (Field $st 'attached') -eq 'True' -and (Field $st 'lobby') -eq $lobbyId) "same ID as the server's profile, world at $(Field $st 'where')"
[void](Wait-Log 'the link works both ways \(attachment 2\)' 20 'P2''s answer to the server''s probe')
Check 'a probe works in each direction for P2''s game' ([bool](@(Route 'P2') -match 'the server probed this game; answered: True')) 'the server answered a hello and P2''s game answered the server''s probe'
Save-Picture (Get-Process -Id $p2.Id).MainWindowHandle 'p2-attached'

# ---- The lobby's data goes wrong while the server is well: P1's game notices and repairs it by itself ----
$repair = [ordered]@{ id = 'its server ID is missing'; old = 'it names another server'; server = 'its server ID is changing'; mark = 'its route mark is missing' }
Start-Sleep 20   # longer attached than a joining game looks for a lobby, so a short gap must not end its search
foreach ($what in $repair.Keys) {
    $n1 = @(Route 'P1').Count
    [void](Ask 'P1' "route break $what")
    [void](Wait-Route 'P1' "the lobby is wrong: $($repair[$what]); writing it again" 15 'notices the damage' $n1)
    [void](Wait-Route 'P1' 'the lobby names the server .*reads back True' 15 'repairs it' $n1)
    Start-Sleep 5   # past the joining game's next read of the lobby
    [void](Wait-ServerCondition -Context $ctx -Description 'P2 attached to the server' -Seconds 30 -Condition { $script:st = Ask 'P2' 'route status'; if ((Field $st 'attached') -eq 'True' -and (Field $st 'says') -eq $id1) { return $true }; return $null })
    $p1s = Ask 'P1' 'route status'
    Check "the lobby is repaired without help ($($repair[$what]))" ((Field $p1s 'says') -eq $id1 -and (Field $p1s 'lobby') -eq $lobbyId -and (Field $st 'target') -eq $id1 -and (Field $st 'lobby') -eq $lobbyId) 'same lobby, right ID for both games, P2 attached'
}

# ---- Owning the lobby gives no control ----
Start-Sleep 3
$world = World; $lines = @(ServerLog).Count
$p1s = Ask 'P1' 'route status'
[void](Ask 'P1' 'route forge'); [void](Ask 'P2' 'route forge')
Start-Sleep 6
$new = @(ServerLog | Select-Object -Skip $lines)
Check 'the lobby''s owner cannot control the world' ((World) -eq $world -and [bool]($new -match 'ignored a packet from a player') -and !($new -match 'start command|Starting|EnterDungeon|Suspend|Give Up|Room checkpoint') -and (Status $main) -match 'Ready: waiting in town') "forged commands ignored; $world"
Check 'neither game became the prototype''s host or guest' ((Field $p1s 'hosting') -eq 'False' -and (Field $p1s 'playingOnline') -eq 'False' -and (Field $st 'hosting') -eq 'False' -and (Field $st 'playingOnline') -eq 'False') 'Hosting and PlayingOnline are false in both games'

# ---- Steam login lost in the same server process (S32) ----
$n1 = @(Route 'P1').Count; $n2 = @(Route 'P2').Count
Driver 'route logoff' 'route: '
[void](Wait-Route 'P1' 'the lobby names no server now' 60 'takes the lost server out of the lobby' $n1)
[void](Wait-Route 'P2' 'detached' 60 'lets go of the lost server' $n2)
[void](Wait-Route 'P1' 'the lobby names the server .*reads back True' 120 'names the server again' $n1)
[void](Wait-Route 'P2' 'attached to the server' 60 'attaches again' $n2)
Check 'the route comes back after the server''s Steam login was lost' ((Field (Ask 'P2' 'route status') 'target') -eq (Server-Id) -and @(Servers).Count -eq 1) 'same process, lobby and both games back'

# ---- Crash and restart ----
$n1 = @(Route 'P1').Count; $n2 = @(Route 'P2').Count
$id1 = Server-Id
$dead = @(Servers)[0].ProcessId
Keep-ServerLog 'before-crash'
Stop-Process -Id $dead -Force
Step "server pid $dead killed, as in a crash"
[void](Wait-Route 'P1' 'the lobby names no server now' 60 'takes the dead server out of the lobby' $n1)
# Steam refuses the write that names the restarted server: P1's game must not call the lobby ready, and must try again.
function Said { @((Read-Shared $gameLogs['mod.log']) -split "`r?`n" | Where-Object { $_ -match '\[online\]' }) }
[void](Ask 'P1' 'route refuse on'); $s1 = @(Said).Count
[void](Wait-Route 'P1' 'Steam did not take the lobby''s server: Steam refused the write' 300 'sees the refused write' $n1)
Start-Sleep 6
$during = @(Said | Select-Object -Skip $s1); $p1s = Ask 'P1' 'route status'; $st = Ask 'P2' 'route status'
Check 'a refused write is not reported as ready' (!($during -match 'leads to it again|lobby ready') -and [bool]($during -match 'Steam has not updated the co-op lobby yet') -and (Field $p1s 'says') -eq 'missing' -and (Field $st 'attached') -eq 'False') 'P1 is told it is trying again, P2 waits'
[void](Ask 'P1' 'route refuse off')
[void](Wait-Route 'P1' 'the lobby names the server .*reads back True' 30 'names the restarted server once Steam takes it' $n1)
[void](Wait-ServerCondition -Context $ctx -Description 'P1 told that the lobby is back' -Seconds 10 -Condition { if (@(Said | Select-Object -Skip $s1) -match 'leads to it again') { return $true }; return $null })
[void](Wait-Route 'P2' 'attached to the server' 90 'attaches to the restarted server' $n2)
$id2 = Server-Id
$st = Ask 'P2' 'route status'; $p1s = Ask 'P1' 'route status'
$events = @(Route 'P2' | Select-Object -Skip $n2 | ForEach-Object { [regex]::Match($_, '^(detached|the lobby names the server|the server answered|attached)').Value } | Where-Object { $_ })
Check 'the watchdog''s restarted server has a new Steam ID' ($id2 -and $id2 -ne $id1 -and @(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -ne $dead) 'new process, new ID'
Check 'the same lobby was refreshed before P2 attached again' ((Field $st 'target') -eq $id2 -and (Field $p1s 'named') -eq $id2 -and (Field $st 'lobby') -eq $lobbyId -and ($events -join ',') -eq 'detached,the lobby names the server,the server answered,attached') ($events -join ' > ')
Check 'the old ID was never used again' (!(@(Route 'P2' | Select-Object -Skip $n2) -match "attached to the server type 4, \.\.\.$($id1.Substring($id1.Length - 4));")) 'attached only to the new ID'

# ---- Hosting ends ----
$n1 = @(Route 'P1').Count; $n2 = @(Route 'P2').Count
Stop-Hosting 'lobby'
[void](Wait-Route 'P1' "left lobby $lobbyId" 40 'closes the lobby' $n1)
[void](Wait-Route 'P2' 'detached' 60 'lets go of the ended server' $n2)
Start-Sleep 12
$st = Ask 'P1' 'route status'
Check 'Stop Hosting closes the lobby and nothing opens another' ((Field $st 'lobby') -eq '0' -and !(@(Route 'P1' | Select-Object -Skip $n1) -match 'created') -and (Field (Ask 'P2' 'route status') 'attached') -eq 'False') 'P1 left it, P2 is attached to nothing'

# ---- The two-game prototype's own lobby, made without a server, still opens and is still joined as before ----
[void](Ask 'P2' 'route leave')
function Online([string]$who) { @((Read-Shared $(if ($who -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -split "`r?`n" | Where-Object { $_ -match '\[online\] Lobby \d+' }) }
Set-Content -LiteralPath $launchFile 'host' -NoNewline   # the same request as F7
[void](Wait-ServerCondition -Context $ctx -Description 'P1''s lobby without a server' -Seconds 30 -Condition { if (@(Online 'P1').Count) { return $true }; return $null })
$direct = [regex]::Match(@(Online 'P1')[-1], 'Lobby (\d+)').Groups[1].Value
Set-Content -LiteralPath $guestRequest $direct -NoNewline
[void](Wait-Route 'P2' 'made for the two-game prototype' 40 'recognizes the prototype''s lobby')
[void](Wait-ServerCondition -Context $ctx -Description 'P2 in the prototype''s lobby' -Seconds 30 -Condition { if (@(Online 'P2') -match $direct) { return $true }; return $null })
$p1s = Ask 'P1' 'route status'; $st = Ask 'P2' 'route status'
Check 'a two-game lobby without a server still works' ($direct -ne $lobbyId -and (Field $p1s 'hosting') -eq 'True' -and (Field $p1s 'serverLobby') -eq 'False' -and (Field $st 'lobby') -eq $direct -and (Field $st 'hosting') -eq 'False' -and (Field $st 'target') -eq '0') 'P1 hosts it, P2 entered it, no server asked'
