# Shared by the Lobby and Access parts of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions):
# P1's game hosted from the launcher and a second real game (Dual\Guest). Both use the PC's one Steam account.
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

# P1 hosts slot 1 from the launcher, with the test driver in the server's copy.
function Host-ForTwo {
    Clear-GameLogs; Open-Launcher
    Press (Wait-Id $main 'HostCoop') 'Host Co-op'
    $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 300
    New-Item -ItemType Directory -Force "$serverCopy\BepInEx\plugins\NoahTestDriver", "$serverCopy\SpacewarTest\GameDriver" | Out-Null
    Copy-Item (Join-Path $BuildDirectory 'NoahTestDriver.dll') "$serverCopy\BepInEx\plugins\NoahTestDriver\" -Force
    Press (Find-Id $picker 'Slot1') 'slot 1'
    Wait-Game 'p1'
    [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town')
}
function Start-P2([string]$say) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo($guestExe, '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $guestRoot
    $variables = @{ NOAH_DUAL = 'Guest'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = '640'; NOAH_HEIGHT = '360'; NOAH_QA_INPUT = '1'
        NOAH_BRIDGE = '0'; NOAH_NATIVE_LOBBY = '1'; NOAH_ROUTE_PORT = "$routePort"; NOAH_GOD = '1'; NOAH_LOAD = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
    foreach ($n in $variables.Keys) { $psi.EnvironmentVariables[$n] = $variables[$n] }
    if ($say) { $psi.EnvironmentVariables['NOAH_ROUTE_SAY'] = $say }
    $script:p2 = [Diagnostics.Process]::Start($psi); [void]$ctx.ActiveProcesses.Add($p2)
    [void](Remember @(Get-CimInstance Win32_Process -Filter "ProcessId=$($p2.Id)") 'player')
    Step "P2's game opened, pid $($p2.Id)"
    [void](Wait-ServerCondition -Context $ctx -Description 'P2''s game in play on its isolated saves' -Seconds 180 -Condition {
        $t = Read-Shared $guestLogs['trace.log']
        if ($p2.HasExited) { throw 'P2''s game closed' }
        if ($t -match 'Save path verified=False') { Stop-Process -Id $p2.Id -Force; throw 'P2''s game is not on its isolated saves' }
        if ($t -match "Save path verified=True .*$session" -and $t -match 'Seeded save in play') { return $true }; return $null })
}
