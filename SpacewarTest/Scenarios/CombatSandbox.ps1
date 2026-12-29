# The Sandbox part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.2-b step 01: one isolated server and two playable copies, in three cases.
#   a  normal hosting: first with no test driver anywhere (the games keep isolated saves through SpacewarTest\SaveGuard
#      and sit at their first screen, as nothing drives them), then a run with no driver in the server, where the games
#      still have it to be driven: what they refuse there belongs to case b
#   b  the driver in all three, no combat-dev.txt: every developer command is refused and nothing changes
#   c  opted in: both players fight in one room while all three processes record it, then developer commands, each
#      forced action marked in all three records
# What co-op does differently from the solo baseline is recorded, not judged: steps 02-24 own it. A missing capture, a
# command that gets through, a changed save or a forced action that could count as natural fails, and so does a fight
# that is not complete in each player's record (Assert-CombatFight.ps1).
# For one look at one thing: NOAH_SANDBOX_ROOM=<room> takes the fight there, NOAH_SANDBOX_FIGHT_ONLY=1 ends case c after
# the fight, NOAH_SANDBOX_KEYS=<keys> presses them in the two driverless games of case a, NOAH_SANDBOX_HANDOVER=<folder>
# hands P1 to the user in the fight room (Handover.ps1).
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PauseTools.ps1"
. "$PSScriptRoot\CombatTools.ps1"
. "$PSScriptRoot\Assert-CombatTrace.ps1"
. "$PSScriptRoot\Assert-CombatFight.ps1"
. "$PSScriptRoot\Compare-Combat.ps1"
. "$PSScriptRoot\HandoverTools.ps1"
. "$PSScriptRoot\RunGuard.ps1"
. "$PSScriptRoot\Assert-Logs.ps1"
. "$PSScriptRoot\Assert-Run.ps1"
$request = Get-NoahRunRequest $Cases $env:NOAH_AGGRO_PARTS $env:NOAH_TRIGGER_PARTS $env:NOAH_SPAWN_PARTS $env:NOAH_HIT_PARTS $env:NOAH_DMG_PARTS $env:NOAH_TARGET_PARTS $env:NOAH_DISC_PARTS $env:NOAH_PAUSE_PARTS $env:NOAH_REACT_PARTS $env:NOAH_CLEAR_PARTS
$observed.requested = $request.Items; $observed.completed = [Collections.Generic.List[string]]::new()
if ($request.Problems.Count) { throw "$($request.Problems -join '; ')" }
# Each case's body runs as a function: what it sets stays inside it. What cases do share, and only this: $caseFlow.Stop
# (end the part after this case), $script:p2 (P2's process, which the end of the part must close) and the objects the
# run is recorded in ($checks, $failures, $observed, $findings, $ctx).
$caseFlow = @{ Stop = $false }
# A case that recorded no check of its own has left no result.
function Complete-Case([string]$case, [int]$since) { if ($checks.Count -gt $since) { $observed.completed.Add($case) } }
# Counted over everything each game has logged so far; the counts are kept with the evidence.
function Check-Logs([string]$case) {
    $observed["logs $case"] = [ordered]@{}
    foreach ($pair in @(@('P1', $testRoot), @('P2', $guestRoot), @('server', $serverCopy))) {
        $r = Test-NoahLog $pair[0] (Join-Path $pair[1] 'BepInEx\LogOutput.log') $null
        $observed["logs $case"][$pair[0]] = [ordered]@{ lines = $r.Lines; errors = $r.Errors; exceptions = $r.Exceptions }
        Check "$case`: no unhandled exception or error in $($pair[0])'s log" $r.Ok "$($r.Lines) lines, $($r.Errors) errors, $($r.Exceptions) exception lines $(if (!$r.Ok) { $r.First })"
        # A skill the server started that a player's game refused to run is an attack its player never saw.
        if ($pair[0] -ne 'server') {
            $refused = @(Read-ServerLogLines -Path (Join-Path $pair[1] 'BepInEx\LogOutput.log') | Where-Object { $_ -match '\[enemies\] could not run ' })
            Check "$case`: $($pair[0])'s game refused no skill the server started" (!$refused.Count) "$($refused.Count) refusals $(if ($refused.Count) { $refused[0] -replace '^.*\[enemies\] ' })"
        }
    }
}
. "$PSScriptRoot\EnemyReplication.ps1"
$global:NoahGuardHangs = @($testRoot, $guestRoot, $serverCopy | ForEach-Object { Join-Path $_ 'BepInEx\NoahCoop-hang.log' })

$all = 'P1', 'P2', 'server'
$findings = New-Object System.Collections.ArrayList
function Finding([string]$m) { $m = Format-ServerEvidenceText -Context $ctx -Text $m; [void]$findings.Add($m); Step "FINDING: $m" }
function Traced-Of([string]$who, [string]$pattern) { @(Read-ServerLogLines -Path (Join-Path $drivers[$who] 'trace.log') | ForEach-Object { $_ -replace '^\S+ ', '' } | Where-Object { $_ -match $pattern }) }
function Tell([string]$who, [string]$command, [string]$pattern, [int]$seconds = 20) {
    $before = @(Traced-Of $who $pattern).Count; Send-Driver $who $command
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: reply to '$command'" -Seconds $seconds -Condition { if (@(Traced-Of $who $pattern).Count -gt $before) { $true } else { $null } })
    $reply = @(Traced-Of $who $pattern)[-1]; Step "$who`: $command -> $reply"; return $reply
}
function Dev([string]$who, [string]$command, [int]$seconds = 20) { Tell $who "dev $command" '^dev: (done|refused|error)' $seconds }
# Rule 7 of step 05 over a stretch of a case that is not its own: every skill the server starts from here on is started by
# both games' copies. Start-Follow turns the recorder on in all three; Judge-Follow judges what it wrote since.
function Start-Follow([string]$case) { foreach ($w in $all) { [void](Dev $w 'ai off'); $r = Dev $w 'ai on'; Check "$case`: $w records its enemies' skills" ($r -match '^dev: done') $r } }
function Judge-Follow([string]$case, [string]$tag) {
    Keep-Records $tag
    . "$PSScriptRoot\Assert-EnemyAi.ps1"
    $records = @{}
    foreach ($w in $all) {
        $lines = @(@(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir "combat-$tag-$w.log")) -cmatch ' event=(ai-\S+|speed|hit|target|spawn|death)( |$)')
        $on = -1; for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match ' event=ai-setup .* on$') { $on = $i } }
        if ($on -lt 0) { Check "$case`: $w recorded its enemies' skills" $false 'no ai-setup line'; return }
        $records[$w] = @($lines[$on..($lines.Count - 1)])
    }
    $r = Get-EnemyFollow $records
    foreach ($n in $r.Notes) { Step "$case`: $n" }
    Check "$case`: the games' copies start the server's skills (rule 7)" $r.Passed "$($r.Failed.Count) failures $(@($r.Failed | Select-Object -First 3) -join '; ')"
}
# What a developer command could change in one process, without the things that move by themselves.
function State([string]$who) {
    $had = @(Traced-Of $who '^combat: state done').Count
    [void](Tell $who 'combat state' '^combat: state done')
    $lines = @(Traced-Of $who '^combat: state ')
    $from = 0; if ($had) { $seen = 0; for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^combat: state done' -and ++$seen -eq $had) { $from = $i + 1; break } } }
    ($lines[$from..($lines.Count - 1)] | ForEach-Object { $_ -replace ' (pos|noah|view|inview|follows)=\S+', '' }) -join ' | '
}
function Address([string]$who) { ((Tell $who 'combat address' '^combat: address') -replace '^combat: address role=\S+ ', '') -replace ' noah=.*$', '' }
function Room([string]$who) { Value " $(Address $who)" 'room' }
function Record([string]$who, [string]$pattern = '.') { Read-Combat $drivers[$who] $pattern }
# Play is free in a player's game; a get dialog, a scene or a tutorial window is answered as a player would.
function Wait-Play([string]$who, [int]$seconds = 60) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: free play" -Seconds $seconds -Condition {
        $s = Tell $who 'status' '^diag '; $state = Value $s 'state'
        if ($state -eq 'Main' -and (Value $s 'free') -eq 'True' -and (Value $s 'loading') -eq 'False') { return $true }
        if ($state -eq 'Event') { Send-Driver $who 'seq 0 0 2400 Y; 0 0 200'; Start-Sleep 3 }
        elseif ($state -eq 'Get') { Send-Driver $who 'seq 0 0 200 A; 0 0 500'; Start-Sleep 1 }
        elseif ($state -eq 'Menu') { Send-Driver $who 'seq 1 0 150; 0 0 350; 1 0 150; 0 0 350; 1 0 150; 0 0 350; 0 0 200 A; 0 0 500; 0 0 200 B; 0 0 300'; Start-Sleep 3 }
        Start-Sleep 1; return $null })
}
# Whether a process comes into the room another is in.
function Follows([string]$who, [string]$room, [int]$seconds = 60) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        if ((Room $who) -eq $room) { return $true }
        if ($who -ne 'server') { $state = Value (Tell $who 'status' '^diag ') 'state'; if ($state -ne 'Main') { try { Wait-Play $who 20 } catch { } } }
        Start-Sleep 2
    } while ((Get-Date) -lt $until)
    return $false
}
function Mark([string[]]$who, [string]$kind = 'all') { foreach ($w in $who) { [void](Tell $w "combat mark $kind" '^combat: marked') } }
function Clear-Drivers {
    foreach ($w in $all) { foreach ($f in 'combat.log', 'combat-dev.txt', 'command.txt') { $p = Join-Path $drivers[$w] $f; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } } }
}
# Both players' HP at a point of case c: a dead Noah would otherwise show as a later, unexplained failure. Nothing heals.
function Test-Fit([string]$when) {
    # Read from each game's own record (no command, so no added time in the room): the last HP it has for its Noah.
    $hp = [ordered]@{}
    foreach ($w in 'P1', 'P2') {
        $last = @(Record $w ' event=spawn .* side=player type=Player .* hp=\d+/| event=hit .* side=player .* hpAfter=\d+')[-1]
        $hp[$w] = [regex]::Match("$last", ' (?:hp|hpAfter)=(\d+)').Groups[1].Value
    }
    $observed.health[$when] = $hp
    $fit = @($hp.Values | Where-Object { $_ -ne '' -and [int]$_ -gt 0 }).Count -eq 2
    Check "c: both players are alive $when" $fit "HP: P1 $($hp.P1), P2 $($hp.P2)$(if (!$fit) { ' - players too hurt to judge the fight' })"
}
function Keep-Records([string]$tag) {
    foreach ($w in $all) { $p = Join-Path $drivers[$w] 'combat.log'; if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $ctx.EvidenceDir "combat-$tag-$w.log") -Force } }
}
function Close-P2([string]$tag) {
    $global:NoahGuardAlive = @()
    if (!$p2 -or $p2.HasExited) { return }
    [void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { Stop-Process -Id $p2.Id -Force; [void]$p2.WaitForExit(10000) }
    foreach ($n in $guestLogs.Keys) { if (Test-Path -LiteralPath $guestLogs[$n]) { Copy-Item -LiteralPath $guestLogs[$n] -Destination (Join-Path $ctx.EvidenceDir "$tag-p2-$n"); Remove-Item -LiteralPath $guestLogs[$n] -Force } }
}
function Mod-Errors([string]$tag) {
    foreach ($f in $gameLogs['mod.log'], $guestLogs['mod.log'], (Join-Path $serverCopy 'BepInEx\NoahCoop-server.log'), (Join-Path $serverCopy 'BepInEx\LogOutput.log')) {
        $errors = @(Read-ServerLogLines -Path $f | Where-Object { $_ -match 'Exception|\[Error' })
        if ($errors.Count) { $ctx.ModErrorCount += $errors.Count; Check "$tag`: no errors in $f" $false "$($errors.Count): $($errors[0])" }
    }
    foreach ($w in $all) { $e = @(Traced-Of $w '^(combat (tick|hit|death|clear|exit|force)|Error )|^dev: error')
        # The driver reads the command file while the test replaces it; it reads it again 0.2 s later.
        $busy = @($e | Where-Object { $_ -match 'command\.txt'' because it is being used' }); if ($busy.Count) { Finding "$tag`: $w's driver found its command file held $($busy.Count) times and read it at the next look"; $e = @($e | Where-Object { $busy -notcontains $_ }) }
        if ($e.Count) { Check "$tag`: no driver errors in $w" $false "$($e.Count): $($e[0])" } }
}
# The session's record, saves and checkpoints, as far as a session no run has started in has them.
function Stored { @(Get-ChildItem -LiteralPath $sessionDir -Recurse -File | Where-Object { $_.Name -match '\.sav$|session\.txt$' -or $_.Directory.Name -eq 'NoahServer-checkpoints' } | Sort-Object FullName | ForEach-Object { "$($_.Name)=$((Get-FileHash -LiteralPath $_.FullName).Hash.Substring(0, 12))" }) -join ' ' }
function Restore-Drivers {
    foreach ($copy in $testRoot, $guestRoot) {
        $aside = Join-Path $ctx.WorkDir "$(Split-Path $copy -Leaf)-driver-aside.bin"
        if (Test-Path -LiteralPath $aside) { Move-Item -LiteralPath $aside "$copy\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll" -Force }
        $g = "$copy\BepInEx\plugins\NoahSaveGuard"
        if (Test-Path -LiteralPath $g) { Remove-Item -LiteralPath $g -Recurse -Force }
    }
}
function Save-Hashes {
    $h = [ordered]@{}
    foreach ($pair in @(@('P1', "$saves\SaveData00.sav"), @('P2', "$guestSaves\SaveData00.sav"), @('server-slot', "$current\SaveData00.sav"))) {
        $h[$pair[0]] = if (Test-Path -LiteralPath $pair[1]) { (Get-FileHash -LiteralPath $pair[1]).Hash.Substring(0, 12) } else { 'none' }
    }
    $h.originals = @((Get-SourceSaveSnapshot -RealDir $ctx.RealSaves -EarlyDir $ctx.EarlySaves).entries | ForEach-Object { $p = $_ -split ' '; "$($p[0..($p.Count - 2)] -join ' ') $($p[-1].Substring(0, 12))" })
    return $h
}
$devCommands = 'status', 'rooms', 'give gold 100', 'room fight', 'spawn ChrRat0_E 1', 'freeze on', 'clear'
$observed.saves = [ordered]@{}
$observed.health = [ordered]@{}

# Ordinary window input to a game with no driver: each key goes to a window only while that window is in front, so that
# nothing is ever typed into anything else. Keys: names of virtual keys, comma separated, "wait" for 3 s, "shot" for pictures.
if (!('NoahCombat.Keys' -as [type])) { Add-Type -Namespace NoahCombat -Name Keys -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint type);
[DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, IntPtr extra);
'@ }
if (($env:NOAH_SANDBOX_KEYS -or $env:NOAH_SANDBOX_HANDOVER) -and $env:NOAH_WINDOWS_ON_SCREEN -ne '1') { throw 'Real keys and a hands-on check need the screen: only with the user''s agreement (NOAH_WINDOWS_ON_SCREEN=1)' }
function Press-Driverless([string]$keys) {
    $codes = @{ Enter = 13; Space = 32; Esc = 27; Up = 38; Down = 40; Left = 37; Right = 39; Z = 90; X = 88; C = 67; A = 65; S = 83; F = 70; E = 69 }
    $round = 0
    foreach ($key in $keys -split ',') {
        if ($key -eq 'wait') { Start-Sleep 3; continue }
        if ($key -eq 'shot') { $round++; foreach ($w in 'P1', 'P2') { try { [void](Save-CombatPicture (Window $w) (Join-Path $pictures "driverless-$w-$round.png")) } catch { Step "driverless $w picture: $($_.Exception.Message)" } }; continue }
        foreach ($w in 'P1', 'P2') {
            $h = Window $w
            # Windows gives the foreground to a process that has just sent input.
            [NoahCombat.Keys]::keybd_event(18, 0, 0, 0); [void][NoahCombat.Keys]::SetForegroundWindow($h); [NoahCombat.Keys]::keybd_event(18, 0, 2, 0)
            Start-Sleep -Milliseconds 500
            if ([NoahCombat.Keys]::GetForegroundWindow() -ne $h) { Step "driverless: $w's window did not come to the front; $key not pressed"; continue }
            $scan = [byte][NoahCombat.Keys]::MapVirtualKey($codes[$key], 0)
            [NoahCombat.Keys]::keybd_event($codes[$key], $scan, 0, 0); Start-Sleep -Milliseconds 120; [NoahCombat.Keys]::keybd_event($codes[$key], $scan, 2, 0)
            Step "driverless: $key pressed in $w's window"; Start-Sleep -Milliseconds 700
        }
    }
}

try {
    Clear-Drivers
    # ---- a: normal hosting, no driver in the server ----
    function Invoke-CaseA {
        $caseMark = $checks.Count
        Step '==== case a1: normal hosting, no test driver in any of the three ===='
        dotnet build (Join-Path $root 'SpacewarTest\SaveGuard\NoahSaveGuard.csproj') -c Release "-p:GameDir=$root" | Out-Host
        if ($LASTEXITCODE) { throw 'Save guard build failed' }
        $guard = Join-Path $root 'SpacewarTest\SaveGuard\bin\Release\net6.0\NoahSaveGuard.dll'
        foreach ($copy in $testRoot, $guestRoot) {
            New-Item -ItemType Directory -Force "$copy\BepInEx\plugins\NoahSaveGuard" | Out-Null
            Copy-Item -LiteralPath $guard "$copy\BepInEx\plugins\NoahSaveGuard\" -Force
            Move-Item -LiteralPath "$copy\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll" (Join-Path $ctx.WorkDir "$(Split-Path $copy -Leaf)-driver-aside.bin") -Force
        }
        foreach ($f in @($gameLogs.Values) + @($guestLogs.Values)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
        # A game that does not say its saves are isolated is ended at once.
        function Wait-Guarded([string]$who, [string]$log, [string]$folder) {
            [void](Wait-ServerCondition -Context $ctx -Description "$who without the driver is on isolated saves" -Seconds 90 -Condition {
                $t = Read-Shared $log
                if ($t -match 'Save path verified=False') { foreach ($g in Games) { Stop-Process -Id $g.ProcessId -Force }; if ($p2) { Stop-Process -Id $p2.Id -Force }; throw "$who is not on isolated saves" }
                if ($t -match "Save path verified=True [^\r\n]*$session") { $true } else { $null } })
        }
        Open-Launcher
        Press (Wait-Id $main 'HostCoop') 'Host Co-op'
        $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 300
        Press (Find-Id $picker 'Slot1') 'slot 1'
        Wait-Guarded 'P1' $gameLogs['mod.log'] $saves
        [void](Wait-Status $main 'server: ready' 400 'the server is ready')
        $psi = New-Object System.Diagnostics.ProcessStartInfo($guestExe, '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
        $psi.UseShellExecute = $false; $psi.WorkingDirectory = $guestRoot
        foreach ($v in @{ NOAH_DUAL = 'Guest'; NOAH_SESSION = $session; NOAH_NATIVE_LOBBY = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }.GetEnumerator()) { $psi.EnvironmentVariables[$v.Key] = $v.Value }
        $script:p2 = [Diagnostics.Process]::Start($psi); [void]$ctx.ActiveProcesses.Add($p2); [void](Remember @(Get-CimInstance Win32_Process -Filter "ProcessId=$($p2.Id)") 'player')
        Step "P2's game opened without the driver, pid $($p2.Id)"
        Wait-Guarded 'P2' $guestLogs['mod.log'] $guestSaves
        Start-Sleep 40
        if ($env:NOAH_SANDBOX_KEYS) { Press-Driverless $env:NOAH_SANDBOX_KEYS }
        $seen = [ordered]@{ launcher = (Status $main) -replace "`r?`n", ' | ' }
        foreach ($w in 'P1', 'P2') { try { $seen[$w] = Save-CombatPicture (Window $w) (Join-Path $pictures "driverless-$w.png") } catch { $seen[$w] = $_.Exception.Message } }
        $observed.driverless = $seen
        $hashes = Save-Hashes; $record = Stored; $logged = @(ServerLog).Count
        foreach ($w in $all) { New-Item -ItemType Directory -Force $drivers[$w] | Out-Null; Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
        foreach ($c in @('combat track on') + @($devCommands | ForEach-Object { "dev $_" })) { foreach ($w in $all) { [IO.File]::WriteAllText((Join-Path $drivers[$w] 'command.txt'), $c) }; Step "all three: $c (written to the command files)"; Start-Sleep 2 }
        Start-Sleep 10
        foreach ($w in $all) {
            $left = [IO.File]::ReadAllText((Join-Path $drivers[$w] 'command.txt'))
            Check "a1: $w reads no command file" ($left -eq 'dev clear' -and !(Test-Path -LiteralPath (Join-Path $drivers[$w] 'trace.log')) -and !(Test-Path -LiteralPath (Join-Path $drivers[$w] 'combat.log'))) "the file still holds '$left'; no trace, no record"
        }
        foreach ($pair in @(@('P1', $gameLogs['mod.log']), @('P2', $guestLogs['mod.log']), @('server', (Join-Path $serverCopy 'BepInEx\LogOutput.log')))) {
            $lines = @(Read-ServerLogLines -Path $pair[1])
            Check "a1: $($pair[0]) never loads the test driver" ($lines.Count -and !@($lines -match 'NoahTestDriver').Count -and @($lines -match 'Loading \[').Count) "plugins loaded: $(@($lines -match 'Loading \[' | ForEach-Object { $_ -replace '^.*Loading ', '' }) -join ' ')"
        }
        $said = @(ServerLog | Select-Object -Skip $logged | Where-Object { $_ -match '\b(dev|combat):' })
        Check 'a1: the server says nothing about the commands' (!$said.Count) "$($said.Count) lines"
        Check 'a1: what the server keeps of the session is unchanged' ($record -and $record -eq (Stored)) "$record"
        $now = Save-Hashes
        Check 'a1: every save is unchanged' (($now | ConvertTo-Json -Compress) -eq ($hashes | ConvertTo-Json -Compress)) "$($now | ConvertTo-Json -Compress)"
        $observed.saves['a1'] = $now
        foreach ($w in $all) { foreach ($f in 'combat-dev.txt', 'command.txt') { Remove-Item -LiteralPath (Join-Path $drivers[$w] $f) -Force } }
        Mod-Errors 'a1'
        Check-Logs 'a1'
        foreach ($pair in @(@($gameLogs['mod.log'], 'a1-p1-mod.log'), @($guestLogs['mod.log'], 'a1-p2-mod.log'))) { Copy-Item -LiteralPath $pair[0] (Join-Path $ctx.EvidenceDir $pair[1]) }
        [void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { Stop-Process -Id $p2.Id -Force; [void]$p2.WaitForExit(10000) }
        Close-Game 'a1'
        Stop-Hosting 'a1'
        Close-Window $main; [void]$launcher.WaitForExit(10000)
        Restore-Drivers
        Remove-Item -LiteralPath (Join-Path $data 'Sessions') -Recurse -Force
        foreach ($d in $saves, $guestSaves) { foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $ctx.EarlySaves $f) $d -Force } }

        Step '==== case a2: a run hosted with no test driver in the server ===='
        Step '==== case a: normal hosting, no test driver in the server ===='
        Clear-GameLogs; Open-Launcher
        Press (Wait-Id $main 'HostCoop') 'Host Co-op'
        $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 300
        Press (Find-Id $picker 'Slot1') 'slot 1'
        Wait-Game 'a-p1'
        [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town')
        $n = @(ServerLog).Count
        Press (Wait-Id $main 'StartRun') 'Start run'
        [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
        [void](Wait-ServerCondition -Context $ctx -Description 'P1 is in the run' -Seconds 120 -Condition { if ((Room 'P1') -match '^stg_') { $true } else { Start-Sleep 2; $null } })
        Wait-Play 'P1'
        Start-P2 ''
        Start-Sleep 5
        $dir = $drivers.server
        New-Item -ItemType Directory -Force $dir | Out-Null
        Check 'a: the launcher-hosted server has no test driver' (!(Test-Path -LiteralPath "$serverCopy\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll")) 'no driver plugin in the server copy'
        $before = @{ P1 = State 'P1'; P2 = State 'P2'; session = Session-State; world = World }
        Set-Content -LiteralPath (Join-Path $dir 'combat-dev.txt') ''   # even opted in, nothing there reads it
        $logged = @(ServerLog).Count
        foreach ($c in @('combat track on') + @($devCommands | ForEach-Object { "dev $_" })) { [IO.File]::WriteAllText((Join-Path $dir 'command.txt'), $c); Step "server: $c (written to the command file)"; Start-Sleep 2 }
        foreach ($w in 'P1', 'P2') { foreach ($c in $devCommands) { $r = Dev $w $c; Check "b: $w (driver, no opt-in; hosted server without driver) refuses 'dev $c'" ($r -match '^dev: refused: no combat-dev\.txt') $r } }
        Start-Sleep 5
        $left = [IO.File]::ReadAllText((Join-Path $dir 'command.txt'))
        Check 'a: nothing in the server reads the command file' ($left -eq 'dev clear' -and !(Test-Path -LiteralPath (Join-Path $dir 'trace.log')) -and !(Test-Path -LiteralPath (Join-Path $dir 'combat.log'))) "the file still holds '$left'; no trace, no record"
        $said = @(ServerLog | Select-Object -Skip $logged | Where-Object { $_ -match '\b(dev|combat):' })
        Check 'a: the server says nothing about the commands' (!$said.Count) "$($said.Count) lines$(if ($said.Count) { ": $($said[0])" })"
        $after = @{ P1 = State 'P1'; P2 = State 'P2'; session = Session-State; world = World }
        foreach ($k in 'session', 'world', 'P1', 'P2') { Check "$(if ($k -like 'P*') { 'b' } else { 'a' }): $k unchanged" ($before[$k] -eq $after[$k]) "before: $($before[$k]) / after: $($after[$k])" }
        Check 'a: nothing is recorded in any process' (@($all | Where-Object { Test-Path -LiteralPath (Join-Path $drivers[$_] 'combat.log') }).Count -eq 0) 'no combat.log'
        foreach ($f in 'combat-dev.txt', 'command.txt') { Remove-Item -LiteralPath (Join-Path $dir $f) -Force }
        $observed.saves['a'] = Save-Hashes
        Mod-Errors 'a2'
        Check-Logs 'a'   # while the games are open: closing P2 moves its log into the evidence
        Close-P2 'a'
        Close-Game 'a'
        Stop-Hosting 'a'
        Complete-Case 'a' $caseMark   # before the return: a run of this case alone ends here
        if ($Cases -notmatch '[b-k]') { $caseFlow.Stop = $true; return }
        Close-Window $main; [void]$launcher.WaitForExit(10000)
        # The next case hosts a new session on fresh copies of the early save.
        Remove-Item -LiteralPath (Join-Path $data 'Sessions') -Recurse -Force
        foreach ($d in $saves, $guestSaves) { foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $ctx.EarlySaves $f) $d -Force } }
    }
    if ($Cases -match 'a') { Invoke-CaseA; if ($caseFlow.Stop) { return } }

    if ($Cases -match '[bcdefghijklmno]') {
        Host-Both
        $observed.copies = [ordered]@{}
        foreach ($pair in @(@('P1', $testRoot), @('P2', $guestRoot), @('server', $serverCopy))) {
            $observed.copies[$pair[0]] = [ordered]@{}
            foreach ($dll in 'NoahCoop\NoahCoop.dll', 'NoahTestDriver\NoahTestDriver.dll') { $observed.copies[$pair[0]][(Split-Path $dll -Leaf)] = (Get-FileHash -LiteralPath (Join-Path $pair[1] "BepInEx\plugins\$dll")).Hash.Substring(0, 12) }
        }
        $observed.saves['before'] = Save-Hashes
        $global:NoahGuardAlive = @($launcher.Id) + @(Games | ForEach-Object ProcessId) + @($p2.Id)
        # A run's seed can be set in the server's test driver, for a stage that has a wanted room (no mod change).
        if ($env:NOAH_SANDBOX_SEED) { [void](Tell 'server' "seed $($env:NOAH_SANDBOX_SEED)" '^seed: ') }
        Start-Run 'the run'; Start-Sleep 2
        if ($env:NOAH_SANDBOX_SEED) {
            $uses = @(Traced-Of 'server' '^seed: the run''s seed is forced to '); $removed = @(Traced-Of 'server' '^seed: the patch is removed')
            Check 'the forced seed is used exactly once and its patch removed' ($uses.Count -eq 1 -and $removed.Count -eq 1 -and $uses[0] -match "forced to $($env:NOAH_SANDBOX_SEED) ") "$($uses -join '; '); $($removed -join '; ')"
        }
        $global:NoahGuardAlive = @($launcher.Id) + @(Games | ForEach-Object ProcessId) + @($p2.Id) + @(Servers | ForEach-Object ProcessId)
        foreach ($w in 'P1', 'P2') { Wait-Play $w }
    }

    # ---- b: the driver present, no opt-in file ----
    function Invoke-CaseB {
        $caseMark = $checks.Count
        Step '==== case b: the driver in all three, no combat-dev.txt ===='
        foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
        $before = @{}; foreach ($w in $all) { $before[$w] = State $w }
        foreach ($w in $all) { foreach ($c in $devCommands) { $r = Dev $w $c; Check "b: $w refuses 'dev $c'" ($r -match '^dev: refused: no combat-dev\.txt') $r } }
        Start-Sleep 5
        foreach ($w in $all) { $now = State $w; Check "b: $w state unchanged" ($now -eq $before[$w]) "before: $($before[$w]) / after: $now" }
        foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
        Keep-Records 'b'
        foreach ($w in $all) { $forced = @(Record $w ' event=forced '); Check "b: nothing forced in $w's record" (!$forced.Count -and (Record $w ' event=header ').Count -eq 1) "$($forced.Count) forced lines" }
        $observed.saves['b'] = Save-Hashes
        Complete-Case 'b' $caseMark
    }
    if ($Cases -match 'b') { Invoke-CaseB; if ($caseFlow.Stop) { return } }

    function Invoke-CaseE([string]$AskedParts, [string]$AskedEnemy, [string]$AskedRoom, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\AggroSandbox.ps1" }
    if ($Cases -match 'e') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseE -AskedParts $env:NOAH_AGGRO_PARTS -AskedEnemy $env:NOAH_AGGRO_ENEMY -AskedRoom $env:NOAH_SANDBOX_ROOM -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'e'
    }

    function Invoke-CaseF([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\TriggerSandbox.ps1" }
    if ($Cases -match 'f') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseF -AskedParts $env:NOAH_TRIGGER_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'f'
    }

    function Invoke-CaseG([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\SpawnSandbox.ps1" }
    if ($Cases -match 'g') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseG -AskedParts $env:NOAH_SPAWN_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'g'
    }

    function Invoke-CaseH { . "$PSScriptRoot\EnemyAiSandbox.ps1" }
    if ($Cases -match 'h') {
        $caseMark = $checks.Count
        Invoke-CaseH
        Complete-Case 'h' $caseMark; Check-Logs 'h'
    }

    function Invoke-CaseI([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\HitSandbox.ps1" }
    if ($Cases -match 'i') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseI -AskedParts $env:NOAH_HIT_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'i'
    }

    function Invoke-CaseJ([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\DamageSandbox.ps1" }
    if ($Cases -match 'j') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseJ -AskedParts $env:NOAH_DMG_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'j'
    }

    function Invoke-CaseK([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\TargetSandbox.ps1" }
    if ($Cases -match 'k') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseK -AskedParts $env:NOAH_TARGET_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'k'
    }

    function Invoke-CaseL([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\DisconnectSandbox.ps1" }
    if ($Cases -match 'l') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseL -AskedParts $env:NOAH_DISC_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'l'
    }

    function Invoke-CaseM([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\PauseSandbox.ps1" }
    if ($Cases -match 'm') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseM -AskedParts $env:NOAH_PAUSE_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'm'
    }

    function Invoke-CaseN([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\ReactionSandbox.ps1" }
    if ($Cases -match 'n') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseN -AskedParts $env:NOAH_REACT_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'n'
    }

    function Invoke-CaseO([string]$AskedParts, [Collections.Generic.List[string]]$Result) { . "$PSScriptRoot\ClearSandbox.ps1" }
    if ($Cases -match 'o') {
        $caseResult = [Collections.Generic.List[string]]::new()
        Invoke-CaseO -AskedParts $env:NOAH_CLEAR_PARTS -Result $caseResult
        $observed.completed.AddRange($caseResult); Check-Logs 'o'
    }

    function Invoke-CaseC {
        $caseMark = $checks.Count
        Step '==== case c: opted in ===='
        Clear-Drivers
        foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
        foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
        [void](Capture-Sandbox 'start')

        if ($env:NOAH_SANDBOX_HANDOVER) { Save-HandoverScreen }

        # Each player takes the run's starting Lilliputs on foot, as in the solo fight.
        foreach ($w in 'P1', 'P2') {
            foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
            $got = @(Traced-Of $w '^Native local equipment')[-1]; Check "c: $w takes the starting Lilliputs on foot" ([bool]@(Traced-Of $w '^Native local equipment \[ ').Count) "$got"
        }

        # Into a fight room, sent by a developer command: a door on foot is refused in a hosted run (RunStart.cs). That and the
        # held side exit are on record (docs\TESTING.md, step 01); NOAH_SANDBOX_WALKS=1 tries them again.
        $start = Room 'P1'
        if ($env:NOAH_SANDBOX_WALKS) {
            [void](Tell 'P1' 'walk door 30' '^walk: ')
            [void](Wait-ServerCondition -Context $ctx -Description 'P1''s walk' -Seconds 45 -Condition { if (@(Traced-Of 'P1' '^walk: (through|did not|no |not )').Count) { $true } else { $null } })
            Start-Sleep 3
            $left = @($all | Where-Object { (Room $_) -ne $start })
            Finding "P1 walking to a door from $start`: $(@(Traced-Of 'P1' '^walk: ')[-1]); $(@(Record 'P1' ' event=exit .* refused=1 ').Count) refused exits on record; left the room: $(if ($left) { $left -join ', ' } else { 'nobody' }). The solo fight left through a door at once"
        }
        Mark 'P1', 'P2' 'travel'
        # An uncleared fight room of this run's own stage: a map from outside it arrives already cleared and never clears.
        # The platform room ma_0101_C_03_01 is left out unless asked for: the test bot cannot reliably climb it (docs\TESTING.md).
        [void](Dev 'server' 'rooms')
        $offered = @(Traced-Of 'server' '^dev: room key=' | Where-Object { $_ -match 'content=None monsterhouse=0 cleared=False' })
        $names = if ($env:NOAH_SANDBOX_ROOM) { @($env:NOAH_SANDBOX_ROOM) } else {
            @('ma_0101_C_02_01', 'ma_0101_A_02_01', 'ma_0101_A_03_01') + @($offered | ForEach-Object { Value $_ 'map' } | Where-Object { $_ -ne 'ma_0101_C_03_01' }) }
        $wanted = $names | Where-Object { $n = $_; @($offered | Where-Object { (Value $_ 'map') -eq $n }).Count } | Select-Object -First 1
        Check 'c: the run''s stage has a fight room for the test' ([bool]$wanted) "asked: $($names -join ', '); offered: $(@($offered | ForEach-Object { Value $_ 'map' }) -join ', ')"
        if (!$wanted) { throw 'no suitable fight room in this run''s stage' }
        $r = Dev 'server' "room $wanted"; Check 'c: the server moves to a fight room' ($r -match '^dev: (done|started)') $r
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $start) { $true } else { Start-Sleep 1; $null } })
        $fight = Room 'server'; $entry = 'developer command on the server'
        foreach ($w in 'P1', 'P2') { $came = Follows $w $fight 90; Check "c: $w follows into the fight room" $came "$fight; it is in $(Room $w)" }
        $same = @($all | ForEach-Object { Address $_ } | Sort-Object -Unique)
        $observed.fight = [ordered]@{ entry = $entry; room = $fight; addresses = $same }
        Check 'c: all three are in one fight room by its full address' ($same.Count -eq 1) "$($same -join ' / ')"
        foreach ($w in 'P1', 'P2') { Wait-Play $w }
        Start-Sleep 2
        [void](Capture-Sandbox 'fight-start')
        Test-Fit 'before the judged fight'

        if ($env:NOAH_SANDBOX_HANDOVER) {
            . "$PSScriptRoot\Handover.ps1"
            $observed.findings = $findings; Close-P2 'sandbox'; Stop-Hosting 'sandbox'; $caseFlow.Stop = $true; return
        }

        foreach ($w in 'P1', 'P2') { Send-Driver $w 'clear 180 stay' }
        $hits = -1; $hitAt = Get-Date; $began = Get-Date; $middle = $false; $end = 'time ran out after 180 s'
        while (((Get-Date) - $began).TotalSeconds -lt 180) {
            if ($p2.HasExited -or !@(Games).Count) { throw 'a game closed during the fight' }
            & $global:NoahGuard
            $done = @('P1', 'P2' | Where-Object { @(Record $_ " event=clear at=$([regex]::Escape($fight)) by=ClearContent origin=natural").Count })
            if ($done.Count -eq 2) { $end = 'both games call the room clear'; break }
            $now = @(Record 'P1' ' event=hit ').Count + @(Record 'P2' ' event=hit ').Count
            if ($now -ne $hits) { $hits = $now; $hitAt = Get-Date }
            if (((Get-Date) - $hitAt).TotalSeconds -gt 40) { $end = "stalled: no hit in either game for 40 s (clear in: $($done -join ', '))"; break }
            if (!$middle -and ((Get-Date) - $began).TotalSeconds -gt 8) { $middle = $true; [void](Capture-Sandbox 'fight') }
            Start-Sleep 1
        }
        foreach ($w in 'P1', 'P2') { Send-Driver $w 'clear 0' }
        $observed.fight.end = $end
        Check 'c: both games clear the fight within the time, without a stall' ($end -match '^both') $end
        Start-Sleep 5
        foreach ($w in 'P1', 'P2') { $back = $true; try { Wait-Play $w 40 } catch { $back = $false }; Check "c: $w is in free play after the fight" $back (Tell $w 'status' '^diag ') }
        [void](Capture-Sandbox 'after-fight')
        if ($env:NOAH_SANDBOX_WALKS) {
            $walks = @(Traced-Of 'P1' '^walk: (through|did not|no |not )').Count
            [void](Tell 'P1' 'walk door 30' '^walk: ')
            [void](Wait-ServerCondition -Context $ctx -Description 'P1''s walk out' -Seconds 45 -Condition { if (@(Traced-Of 'P1' '^walk: (through|did not|no |not )').Count -gt $walks) { $true } else { $null } })
            $walk = @(Traced-Of 'P1' '^walk: ')[-1]; Start-Sleep 8
            $rooms = @($all | ForEach-Object { "$_ $(Room $_)" })
            $observed.fight.exit = "$walk; then $($rooms -join ', ')"
            Finding "room exit: $($observed.fight.exit)"
            # A side exit that is refused holds Noah on camera (ExitHold.cs); this room is wider than the screen.
            $held = @(Read-ServerLogLines -Path $gameLogs['mod.log'] | Where-Object { $_ -match '\[exit\] ' } | ForEach-Object { $_ -replace '^.*?\[exit\] ', '' })
            if ($held.Count) { Finding "P1 at the refused exit of $(Room 'P1'): $($held[-1]); $((Tell 'P1' 'exit at' '^exit: now ') -replace '^exit: now ', '')" }
        }
        foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
        Keep-Records 'fight'
        $built = [ordered]@{ noahCoop = $ctx.Build.noahCoopShort; driver = $ctx.Build.testDriverShort }
        [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'fight.json'), ([ordered]@{ room = $fight; entry = "hosted run, started by P1; $entry, players follow; marked forced"; builds = $built; end = $end } | ConvertTo-Json))
        $complete = Test-CombatFight -Records (Read-FightRecords $ctx.EvidenceDir) -Room $fight
        Check 'c: the fight is complete in both players'' records' (!$complete.Failures.Count) $(if ($complete.Failures.Count) { $complete.Failures -join '; ' } else { "$($complete.Count | ConvertTo-Json -Compress), $($complete.EnemyAttacksAndHits) enemy attacks and hits on players" })
        if (!$complete.Failures.Count) { $controls = Test-CombatFightControls $ctx.EvidenceDir; $observed.fight.controls = $controls
            foreach ($c in $controls.Keys) { Check "c: an altered fight record is refused: $c" $controls[$c].refused "$($controls[$c].why)" } }
        foreach ($w in 'P1', 'P2') { Check "c: $w never dies" (!((Read-Shared $(if ($w -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -match 'state:Main->Dead')) 'the game''s state log' }
        if ($env:NOAH_SANDBOX_FIGHT_ONLY) {
            # The players' clears do not clear the server's own room, and the game refuses Save & Quit in an uncleared fight (S26).
            $r = Dev 'server' 'clear' 120; Check 'c: dev clear on the server before stopping' ($r -match '^dev: done clear') $r
            $observed.findings = $findings; Close-P2 'sandbox'; Stop-Hosting 'sandbox'; $caseFlow.Stop = $true; return }

        # ---- Developer commands, marked in all three records ----
        foreach ($w in 'P1', 'P2') { try { Wait-Play $w 40 } catch { } }
        foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
        $from = Room 'server'
        Mark 'P1', 'P2' 'travel'
        $r = Dev 'server' 'room fight'; Check 'c: dev room on the server' ($r -match '^dev: (done|started)') $r
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another fight room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
        $room = Room 'server'
        foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "c: $w follows the server's dev room" $came "$room; it is in $(Room $w)" }
        [void](Wait-ServerCondition -Context $ctx -Description 'the server has its enemies' -Seconds 30 -Condition { if (@(Record 'server' " event=spawn at=$([regex]::Escape($room)) .*side=enemy ").Count) { $true } else { $null } })
        Start-Sleep 3
        Mark 'P1', 'P2'
        # The server's enemies stand idle anyway, so where they are says nothing: the game's own clock for enemies and each
        # enemy's animation time are read with real time and the frame count, before, during and after.
        function Clock([string]$who) { (Tell $who 'combat clock' '^combat: clock ') -replace '^combat: clock ', '' }
        function Pair([string]$who, [int]$apart = 2) { $x = Clock $who; Start-Sleep $apart; $y = Clock $who; return @($x, $y) }
        function Read-Clock([string]$t) {
            if ($t -notmatch '^frame=(\d+) real=([\d.]+) game=([\d.]+) scales=\S+ enemies=(\S+)$') { throw "No clock: $t" }
            [pscustomobject]@{ Frame = [long]$Matches[1]; Real = [double]$Matches[2]; Game = [double]$Matches[3]; Enemies = $Matches[4] }
        }
        function Test-Running($pair) { $x = Read-Clock $pair[0]; $y = Read-Clock $pair[1]
            $y.Frame -gt $x.Frame -and $y.Real - $x.Real -ge 1.5 -and $y.Game - $x.Game -gt .5 * ($y.Real - $x.Real) -and $x.Enemies -ne '-' -and $x.Enemies -ne $y.Enemies }
        function Test-Still($pair) { $x = Read-Clock $pair[0]; $y = Read-Clock $pair[1]
            $y.Frame -gt $x.Frame -and $y.Real - $x.Real -ge 1.5 -and $y.Game -eq $x.Game -and $x.Enemies -ne '-' -and $x.Enemies -eq $y.Enemies }
        $before = Pair 'server'
        Check 'c: the server''s clock and enemy animations run before the freeze' (Test-Running $before) "$($before[0]) / $($before[1])"
        Check 'c: the freeze check fails when nothing is frozen (negative control)' (!(Test-Still $before)) 'the same test on the two readings before the command'
        $r = Dev 'server' 'freeze on'; Check 'c: dev freeze on the server' ($r -match '^dev: done') $r
        Start-Sleep -Milliseconds 500
        $held = @{}; foreach ($w in $all) { $held[$w] = Clock $w }; Start-Sleep 3
        $later = @{}; foreach ($w in $all) { $later[$w] = Clock $w }
        Check 'c: freeze stops the server''s enemy clock and animations' (Test-Still @($held.server, $later.server)) "$($held.server) / $($later.server)"
        foreach ($w in 'P1', 'P2') { $x = Read-Clock $held[$w]; $y = Read-Clock $later[$w]; Finding "server freeze: $w's enemy clock $(if ($y.Game -eq $x.Game) { 'stood still too' } else { "went on, $([Math]::Round($y.Game - $x.Game, 1)) s in $([Math]::Round($y.Real - $x.Real, 1)) s" })" }
        # Each game has enemies of its own, which the server's commands do not reach and which kill an idle player within
        # seconds: they are held still at once and then cleared, each forced in its own game and marked in the others.
        Mark $all
        foreach ($w in 'P1', 'P2') { $r = Dev $w 'freeze on'; Check "c: $w holds its own enemies" ($r -match '^dev: done') $r }
        # Since step 04 a game's enemies are the server's. For its own clear below to stay that game's own, as this case
        # means it, the game is taken out of following the server (test-only).
        foreach ($w in 'P1', 'P2') { $r = Dev $w 'native on'; Check "c: $w spawns and clears by itself for its own clear" ($r -match '^dev: done') $r }
        Test-Fit 'when their enemies are held'
        $r = Dev 'server' 'freeze off'; Check 'c: dev freeze off' ($r -match '^dev: done') $r
        Start-Sleep -Milliseconds 500
        $after = Pair 'server'
        Check 'c: the server''s clock and enemy animations run again after the freeze' (Test-Running $after) "$($after[0]) / $($after[1])"
        foreach ($w in 'P2', 'P1') {
            $state = Value (Tell $w 'status' '^diag ') 'state'
            if ($state -ne 'Main') { try { Wait-Play $w 20 } catch { Check "c: $w is in free play before its dev clear" $false "state $state" } }
            if ((Room $w) -ne $room) { Check "c: $w is still in the room for its dev clear" $false "$room; it is in $(Room $w)"; continue }
            Mark @($all | Where-Object { $_ -ne $w })
            $r = Dev $w 'clear' 120
            Check "c: dev clear in $w" ($r -match '^dev: done clear') $r
        }
        foreach ($w in 'P1', 'P2') { $r = Dev $w 'freeze off'; Check "c: $w lets its enemies go again" ($r -match '^dev: done') $r }
        $first = @(Record 'server' " event=spawn at=$([regex]::Escape($room)) .*side=enemy ")[0]
        # A forced spawn is the server's: its own enemies are cleared, both games follow it again and register the record
        # it is about to make, without making the enemy.
        Mark 'P1', 'P2'
        $r = Dev 'server' 'clear' 120
        Check 'c: dev clear on the server before the forced spawn' ($r -match '^dev: (done clear|refused: this room is already clear)') $r
        $kind = "$(Value $first 'chara'):$(Value $first 'ai')"
        $number = [regex]::Match((Dev 'server' 'next'), 'done next (\d+)').Groups[1].Value
        foreach ($w in 'P1', 'P2') {
            $r = Dev $w 'native off'; Check "c: $w follows the server again" ($r -match '^dev: done') $r
            Mark @($all | Where-Object { $_ -ne $w })
            $r = Dev $w "register $kind $number" 30; Check "c: $w registers the server's coming record" ($r -match '^dev: done register') $r
        }
        Mark 'P1', 'P2'
        $r = Dev 'server' "spawn $kind 1" 30
        Check 'c: dev spawn on the server' ($r -match '^dev: done spawn') $r
        Start-Sleep 3
        foreach ($w in 'P1', 'P2') { $n = @(Record $w " event=spawn at=$([regex]::Escape($room)) .*side=enemy .* gen=dev_$('{0:D4}' -f [int]$number) ").Count; Check "c: the server's forced spawn appears in $w" ($n -eq 1) "$n such enemy in its record" }
        Mark 'P1', 'P2'
        $r = Dev 'server' 'clear' 120
        Check 'c: dev clear on the server' ($r -match '^dev: done clear') $r
        Start-Sleep 5
        [void](Capture-Sandbox 'dev-clear')
        [void](Dev 'P1' 'items'); [void](Dev 'P1' 'passives')
        $item = [regex]::Match(@(Traced-Of 'P1' '^dev: item id=.* type=Material ')[0], 'id=(\S+)').Groups[1].Value
        $passive = [regex]::Match(@(Traced-Of 'P1' '^dev: passive id=')[0], 'id=(\S+)').Groups[1].Value
        foreach ($give in @(@('P1', 'gold 100'), @('P1', "item $item"), @('P1', "passive $passive"), @('server', 'gold 50'))) {
            $who = $give[0]; $others = @($all | Where-Object { $_ -ne $who })
            $had = @{}; foreach ($w in $all) { $had[$w] = Value " $(State $w)" 'gold' }
            Mark $others
            $r = Dev $who "give $($give[1])"
            if ($who -eq 'server' -and $give[1] -like 'gold*') { Check 'c: the server''s own Noah is given no gold (the server''s rule)' ($r -match '^dev: refused: the server''s Noah takes no gold') $r; continue }
            Check "c: dev give $($give[1]) in $who" ($r -match '^dev: done (give .*changed=True|give passive .* held=True)') $r
            Start-Sleep 3
            if ($give[1] -like 'gold*') { Finding "give $($give[1]) in $who`: gold $(($all | ForEach-Object { "$_ $($had[$_]) -> $(Value " $(State $_)" 'gold')" }) -join ', ')" }
            if ($who -ne 'server') { try { Wait-Play $who } catch { } }
        }
        [void](Capture-Sandbox 'end')
        foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
        Keep-Records 'dev'
        foreach ($w in $all) { Remove-Item -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') -Force }
        foreach ($w in $all) { $r = Dev $w 'give gold 1'; Check "c: $w refuses again once the opt-in file is gone" ($r -match '^dev: refused') $r }

        # ---- The records ----
        $observed.records = [ordered]@{}
        foreach ($phase in 'fight', 'dev') {
            foreach ($w in $all) {
                $file = Join-Path $ctx.EvidenceDir "combat-$phase-$w.log"
                $report = Test-CombatLines -Text ([IO.File]::ReadAllText($file))
                $observed.records["$phase-$w"] = [ordered]@{ failures = @($report.Failures); count = $report.Count }
                # A player's record must pass whole (off camera included: such a fight is no sample). The server's camera has no
                # viewer and its enemies only idle: there, only what breaks the record or its forced marks fails.
                $broken = @($report.Failures | Where-Object { $w -ne 'server' -or $_ -match 'whole record|has number|no header|room address|incomplete|forced|origin=|changes role|is in room' })
                Check "c: $w's $phase record is whole and marks what was forced" (!$broken.Count) "$(if ($broken.Count) { $broken -join '; ' } else { $report.Count | ConvertTo-Json -Compress })"
                foreach ($f in @($report.Failures | Where-Object { $broken -notcontains $_ })) { Finding "$w's $phase record: $f" }
            }
        }
        foreach ($w in $all) {
            $lines = @(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir "combat-dev-$w.log"))
            # No kill or clear after the first forced line, and nothing paid out in a room a forced line names. Elsewhere, what
            # no command touched (a refused exit, a room's own placements) stays natural.
            $forced = 0; $rooms = @{}; $natural = @(foreach ($l in $lines) {
                if ($l -match ' event=forced ') { $forced++; foreach ($m in [regex]::Matches($l, '(?:room|remote):([^,\s]+)')) { $rooms[$m.Groups[1].Value] = $true } }
                elseif ($forced -and $l -match ' event=(death|clear|drop|gold) .*origin=natural' -and ($Matches[1] -in 'death', 'clear' -or $rooms[(Value $l 'at')])) { $l }
            })
            Check "c: nothing in $w's record counts as natural once something was forced" ($forced -and !$natural.Count) "$forced forced lines, $($natural.Count) natural$(if ($natural.Count) { ": $($natural[0])" })"
        }
        foreach ($w in 'P1', 'P2') { Check "c: $w has not died by the end" (!((Read-Shared $(if ($w -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -match 'state:Main->Dead')) 'the game''s state log' }
        $observed.saves['after'] = Save-Hashes
        Mod-Errors 'c'

        # ---- Against the solo fight ----
        $asked = @{}; if ($baselineAsked) { $asked.Baseline = $Baseline }
        Step "comparison: $(Compare-Combat -Sandbox $ctx.EvidenceDir @asked)"
        Complete-Case 'c' $caseMark
    }
    if ($Cases -match 'c') { Invoke-CaseC; if ($caseFlow.Stop) { return } }
    # ---- d: the server's enemy list beside both players' (step 02) ----
    function Invoke-CaseD {
        $caseMark = $checks.Count
        Step '==== case d: three enemy lists in one known room ===='
        Clear-Drivers
        foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on'); Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
        $map = if ($env:NOAH_SANDBOX_ROOM) { $env:NOAH_SANDBOX_ROOM } else { 'ma_0101_C_02_01' }
        $from = Room 'server'
        Mark 'P1', 'P2' 'travel'
        $r = Dev 'server' "room $map"; Check 'd: the server moves to the known room' ($r -match '^dev: done room') $r
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is in the known room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
        $room = Room 'server'
        foreach ($w in 'P1', 'P2') { $came = Follows $w $room 90; Check "d: $w follows into the known room" $came "$room; it is in $(Room $w)" }
        foreach ($w in $all) { [void](Wait-ServerCondition -Context $ctx -Description "$w has the room's enemies" -Seconds 30 -Condition { if (@(Record $w " event=spawn at=$([regex]::Escape($room)) .*side=enemy ").Count) { $true } else { Start-Sleep 1; $null } }) }
        Start-Sleep 3
        $observed.lists = [ordered]@{ room = $room }; $list = @{ asked = 0; seen = [ordered]@{} }; $kept = [ordered]@{ asked = [ordered]@{}; comparisons = [ordered]@{} }
        function Lists([string]$label, [string]$expect) {
            $list.asked = 0; $list.seen = [ordered]@{}
            $result = Resolve-EnemyComparison -Take {
                param($n)
                $id = "$label-$n"; $list.asked = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
                foreach ($w in $all) { [void](Tell $w "combat census $id" "^combat: census $([regex]::Escape($id)) written") }
                $records = [ordered]@{ server = @(Record 'server'); P1 = @(Record 'P1'); P2 = @(Record 'P2') }
                $r = Compare-EnemyThree -Records $records -Sample $id -Expect $expect -After $list.seen -NotBefore $list.asked
                $list.seen = $r.Frames; $kept.asked[$id] = $list.asked; $kept.comparisons[$id] = $r
                Step "d: lists $id -> $($r.Verdict) living $(($r.Living.Keys | ForEach-Object { "$_=$($r.Living[$_])" }) -join ' ') $(@($r.Rejections + $r.Differences | Select-Object -First 3) -join '; ')"
                Start-Sleep 1
                return $r
            }
            $observed.lists[$label] = [ordered]@{ verdict = $result.Verdict; sample = $result.Last.Sample; tries = $result.Tries; living = $result.Last.Living; rejections = $result.Last.Rejections; differences = $result.Last.Differences }
            return $result
        }
        $r = Lists 'entry' 'Living'
        Check 'd: before anyone fights the three lists match' ($r.Verdict -eq 'Match') "$($r.Verdict) after $($r.Tries): $(@($r.Last.Rejections + $r.Last.Differences) -join '; ')"

        # Since step 04 the games follow the server: to force the lists apart, each game is taken out of that (test-only).
        foreach ($w in 'P1', 'P2') { Mark @($all | Where-Object { $_ -ne $w }); $r = Dev $w 'native on'; Check "d: $w keeps its own enemies" ($r -match '^dev: done') $r }
        Mark 'P1', 'P2'
        $reply = Dev 'server' 'spawn ChrRat0_E'; Check 'd: an enemy is added to the server only' ($reply -match '^dev: (done|started) spawn') $reply
        Start-Sleep 3
        $r = Lists 'serveronly' 'Living'
        Check 'd: the server''s extra enemy is reported' ($r.Verdict -eq 'Differ' -and @($r.Last.Differences | Where-Object { $_ -match '^dev_\S+: alive in server; not listed in P1, P2$' }).Count -eq 1) "$($r.Verdict): $($r.Last.Differences -join '; ')"

        Mark 'server', 'P2'
        $reply = Dev 'P1' 'clear' 120; Check 'd: P1 alone clears its own room' ($reply -match '^dev: done clear') $reply
        Start-Sleep 3
        $r = Lists 'oneclear' 'Clear'
        Check 'd: P1''s clear beside the others'' living enemies is reported' ($r.Verdict -eq 'Differ' -and @($r.Last.Differences | Where-Object { $_ -match ': alive in server, P2; ' }).Count) "$($r.Verdict): $(@($r.Last.Differences | Select-Object -First 4) -join '; ')"

        Mark 'server', 'P1'
        $reply = Dev 'P2' 'clear' 120; Check 'd: P2 clears' ($reply -match '^dev: done clear') $reply
        Mark 'P1', 'P2'
        $reply = Dev 'server' 'clear' 120; Check 'd: the server clears' ($reply -match '^dev: done clear') $reply
        Start-Sleep 3
        $r = Lists 'allclear' 'Clear'
        Check 'd: after all three clear there is no living enemy anywhere' ($r.Verdict -eq 'Match') "$($r.Verdict): $(@($r.Last.Rejections + $r.Last.Differences) -join '; ')"
        # The games stay that way: nothing follows this case, and neither has a record of the server's added enemy to follow it with.

        foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
        Keep-Records 'census'
        # Every single comparison and when it was asked for, so that the run can be judged again offline (Test-Spawns.ps1 -Label).
        [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'lists.json'), (Format-ServerEvidenceText -Context $ctx -Text ($kept | ConvertTo-Json -Depth 6)))
        $any = 0
        foreach ($w in $all) {
            $reused = @(Test-ReusedEnemies @(Record $w)); $any += $reused.Count
            $observed.lists["reused $w"] = $reused
            Check "d: $w keeps any reused object's two enemies apart" (!@($reused | Where-Object { !$_.Distinct -or !$_.SecondSurvives }).Count) "$($reused.Count) reused: $(@($reused | ForEach-Object { "$($_.First) then $($_.Second)" }) -join '; ')"
        }
        Check 'd: a second wave reused an enemy object in this run' ($any -gt 0) "$any reused across the three"
        Mod-Errors 'd'
        Complete-Case 'd' $caseMark
    }
    if ($Cases -match 'd') { Invoke-CaseD; if ($caseFlow.Stop) { return } }
    $observed.findings = $findings
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'saves.json'), (Format-ServerEvidenceText -Context $ctx -Text ($observed.saves | ConvertTo-Json -Depth 5)))
    if ($Cases -match '[bcd]') { Check-Logs 'the sandbox cases' }
    if ($Cases -match '[bcdefghijklmno]') {
        Close-P2 'sandbox'
        Stop-Hosting 'sandbox'
    }
} finally {
    Keep-Records 'last'
    Clear-Drivers
    # A guarded game may still be open when something failed; the driver goes back once it is gone.
    for ($i = 0; $i -lt 30; $i++) { try { Restore-Drivers; break } catch { foreach ($g in Games) { Stop-Process -Id $g.ProcessId -Force }; if ($p2 -and !$p2.HasExited) { Stop-Process -Id $p2.Id -Force }; Start-Sleep 2 } }
}
