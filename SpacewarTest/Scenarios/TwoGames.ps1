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
    $until = (Get-Date).AddSeconds(5); while ((Test-Path -LiteralPath (Join-Path $dir 'command.txt')) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 20 }   # the one before is still to be read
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
    # A fight that is compared with the solo one is fought without god mode (step 01 of v0.5.2-b).
    if ($Part -eq 'Sandbox') { $variables.Remove('NOAH_GOD') }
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

# After a run each game shows its own results (step 09): press them away, as the players would, with what the game shows after them.
$homeTries = 0
function Return-Home([string[]]$who = @('P1', 'P2')) {
    foreach ($w in $who) {
        if ($w -eq 'P2' -and (!$p2 -or $p2.HasExited)) { continue }
        $dir = Join-Path $(if ($w -eq 'P1') { $testRoot } else { $guestRoot }) 'SpacewarTest\GameDriver'
        [void](Wait-ServerCondition -Context $ctx -Description "$w's own game is back in town, past its results" -Seconds 90 -Condition {
            $play = Field (Ask $w 'route status') 'play'
            # Between two scenes the game is free for a frame, so it must still be free a moment later.
            if ($play -eq 'town,Main,free') { Start-Sleep 2; if ((Field (Ask $w 'route status') 'play') -eq 'town,Main,free') { return $true }; return $null }
            # The results, then the game's first-time message (A turns its page, B closes it), then its scenes (Y held skips them).
            $press = if ($play -like 'town,Event*') { 'seq 0 0 2400 Y; 0 0 200' } elseif ($homeTries % 2) { 'seq 0 0 200 A; 0 0 500; 0 0 200 B; 0 0 200' } else { 'resultclick' }
            [IO.File]::WriteAllText("$dir\home.tmp", $press); Move-Item -LiteralPath "$dir\home.tmp" -Destination "$dir\command.txt" -Force; Start-Sleep 1
            if (++$script:homeTries % 8 -eq 0) { Save-Picture $(if ($w -eq 'P1') { (Get-Process -Id @(Games)[0].ProcessId).MainWindowHandle } else { (Get-Process -Id $p2.Id).MainWindowHandle }) "$w-results-$homeTries" }
            return $null })
    }
}

# ---- Two players in one world (the Slots and Reserve parts) ----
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
