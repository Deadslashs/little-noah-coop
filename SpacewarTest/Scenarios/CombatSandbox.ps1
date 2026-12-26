# The Sandbox part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.2-b step 01: one isolated server and two playable copies, in three cases.
#   a  normal hosting: first with no test driver anywhere (the games keep isolated saves through SpacewarTest\SaveGuard
#      and sit at their first screen, as nothing drives them), then a run with no driver in the server, where the games
#      still have it to be driven: what they refuse there belongs to case b
#   b  the driver in all three, no combat-dev.txt: every developer command is refused and nothing changes
#   c  opted in: both players fight in one room while all three processes record it, then developer commands, each
#      forced action marked in all three records
# What co-op does differently from the solo baseline is recorded, not judged: steps 02-24 own it. A missing capture, a
# command that gets through, a changed save or a forced action that could count as natural fails.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PauseTools.ps1"
. "$PSScriptRoot\CombatTools.ps1"
. "$PSScriptRoot\Assert-CombatTrace.ps1"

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
function Keep-Records([string]$tag) {
    foreach ($w in $all) { $p = Join-Path $drivers[$w] 'combat.log'; if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $ctx.EvidenceDir "combat-$tag-$w.log") -Force } }
}
function Close-P2([string]$tag) {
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

try {
    Clear-Drivers
    # ---- a: normal hosting, no driver in the server ----
    if ($Cases -match 'a') {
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
        $p2 = [Diagnostics.Process]::Start($psi); [void]$ctx.ActiveProcesses.Add($p2); [void](Remember @(Get-CimInstance Win32_Process -Filter "ProcessId=$($p2.Id)") 'player')
        Step "P2's game opened without the driver, pid $($p2.Id)"
        Wait-Guarded 'P2' $guestLogs['mod.log'] $guestSaves
        Start-Sleep 40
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
        Close-P2 'a'
        Close-Game 'a'
        Stop-Hosting 'a'
        if ($Cases -notmatch '[bc]') { return }
        Close-Window $main; [void]$launcher.WaitForExit(10000)
        # The next case hosts a new session on fresh copies of the early save.
        Remove-Item -LiteralPath (Join-Path $data 'Sessions') -Recurse -Force
        foreach ($d in $saves, $guestSaves) { foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $ctx.EarlySaves $f) $d -Force } }
    }

    if ($Cases -match '[bc]') {
        Host-Both
        $observed.copies = [ordered]@{}
        foreach ($pair in @(@('P1', $testRoot), @('P2', $guestRoot), @('server', $serverCopy))) {
            $observed.copies[$pair[0]] = [ordered]@{}
            foreach ($dll in 'NoahCoop\NoahCoop.dll', 'NoahTestDriver\NoahTestDriver.dll') { $observed.copies[$pair[0]][(Split-Path $dll -Leaf)] = (Get-FileHash -LiteralPath (Join-Path $pair[1] "BepInEx\plugins\$dll")).Hash.Substring(0, 12) }
        }
        $observed.saves['before'] = Save-Hashes
        Start-Run 'the run'; Start-Sleep 2
        foreach ($w in 'P1', 'P2') { Wait-Play $w }
    }

    # ---- b: the driver present, no opt-in file ----
    if ($Cases -match 'b') {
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
    }

    # ---- c: opted in ----
    if ($Cases -match 'c') {
        Step '==== case c: opted in ===='
        Clear-Drivers
        foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
        foreach ($w in $all) { Set-Content -LiteralPath (Join-Path $drivers[$w] 'combat-dev.txt') '' }
        [void](Capture-Sandbox 'start')

        # Each player takes the run's starting Lilliputs on foot, as in the solo fight.
        foreach ($w in 'P1', 'P2') {
            foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
            $got = @(Traced-Of $w '^Native local equipment')[-1]; if (!@(Traced-Of $w '^Native local equipment \[ ').Count) { Finding "$w did not take the starting Lilliputs on foot: $got" } else { Step "$w`: $got" }
        }

        # Into a fight room. The solo fight's way in, a door on foot, is refused in a hosted run (RunStart.cs: "The way on is
        # not open yet"), so P1 tries it once, as the record of that difference, and the server is sent by a developer command.
        $start = Room 'P1'
        [void](Tell 'P1' 'walk door 30' '^walk: ')
        [void](Wait-ServerCondition -Context $ctx -Description 'P1''s walk' -Seconds 45 -Condition { if (@(Traced-Of 'P1' '^walk: (through|did not|no |not )').Count) { $true } else { $null } })
        Start-Sleep 3
        $left = @($all | Where-Object { (Room $_) -ne $start })
        Finding "P1 walking to a door from $start`: $(@(Traced-Of 'P1' '^walk: ')[-1]); $(@(Record 'P1' ' event=exit .* refused=1 ').Count) refused exits on record; left the room: $(if ($left) { $left -join ', ' } else { 'nobody' }). The solo fight left through a door at once"
        Mark 'P1', 'P2' 'travel'
        $r = Dev 'server' 'room fight'; Check 'c: the server moves to a fight room' ($r -match '^dev: (done|started)') $r
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another room' -Seconds 60 -Condition { if ((Room 'server') -ne $start) { $true } else { Start-Sleep 1; $null } })
        $fight = Room 'server'; $entry = 'developer command on the server'
        foreach ($w in 'P1', 'P2') { if (!(Follows $w $fight 90)) { Finding "$w did not follow the server into $fight; it is in $(Room $w)" } }
        $same = @($all | ForEach-Object { Address $_ } | Sort-Object -Unique)
        $observed.fight = [ordered]@{ entry = $entry; room = $fight; addresses = $same }
        Check 'c: all three are in one fight room by its full address' ($same.Count -eq 1) "$($same -join ' / ')"
        foreach ($w in 'P1', 'P2') { Wait-Play $w }
        Start-Sleep 2
        [void](Capture-Sandbox 'fight-start')

        foreach ($w in 'P1', 'P2') { Send-Driver $w 'clear 180 stay' }
        $hits = -1; $hitAt = Get-Date; $began = Get-Date; $middle = $false; $end = 'time ran out after 180 s'
        while (((Get-Date) - $began).TotalSeconds -lt 180) {
            if ($p2.HasExited -or !@(Games).Count) { throw 'a game closed during the fight' }
            $done = @('P1', 'P2' | Where-Object { @(Record $_ " event=clear at=$([regex]::Escape($fight)) ").Count })
            if ($done.Count -eq 2) { $end = 'both games call the room clear'; break }
            $now = @(Record 'P1' ' event=hit ').Count + @(Record 'P2' ' event=hit ').Count
            if ($now -ne $hits) { $hits = $now; $hitAt = Get-Date }
            if (((Get-Date) - $hitAt).TotalSeconds -gt 40) { $end = "stalled: no hit in either game for 40 s (clear in: $($done -join ', '))"; break }
            if (!$middle -and ((Get-Date) - $began).TotalSeconds -gt 8) { $middle = $true; [void](Capture-Sandbox 'fight') }
            Start-Sleep 1
        }
        foreach ($w in 'P1', 'P2') { Send-Driver $w 'clear 0' }
        $observed.fight.end = $end
        if ($end -match '^both') { Step "fight: $end" } else { Finding "fight: $end" }
        Start-Sleep 5
        foreach ($w in 'P1', 'P2') { try { Wait-Play $w 40 } catch { Finding "$w is not in free play after the fight: $(Tell $w 'status' '^diag ')" } }
        [void](Capture-Sandbox 'after-fight')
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
        foreach ($w in $all) { [void](Tell $w 'combat track off' '^dev: combat: tracking off') }
        Keep-Records 'fight'

        # ---- Developer commands, marked in all three records ----
        foreach ($w in 'P1', 'P2') { try { Wait-Play $w 40 } catch { } }
        foreach ($w in $all) { [void](Tell $w 'combat track on' '^dev: combat: tracking on') }
        $from = Room 'server'
        Mark 'P1', 'P2' 'travel'
        $r = Dev 'server' 'room fight'; Check 'c: dev room on the server' ($r -match '^dev: (done|started)') $r
        [void](Wait-ServerCondition -Context $ctx -Description 'the server is in another fight room' -Seconds 60 -Condition { if ((Room 'server') -ne $from) { $true } else { Start-Sleep 1; $null } })
        $room = Room 'server'
        foreach ($w in 'P1', 'P2') { if (!(Follows $w $room 90)) { Finding "$w did not follow the server's dev room into $room; it is in $(Room $w)" } }
        [void](Wait-ServerCondition -Context $ctx -Description 'the server has its enemies' -Seconds 30 -Condition { if (@(Record 'server' " event=spawn at=$([regex]::Escape($room)) .*side=enemy ").Count) { $true } else { $null } })
        Start-Sleep 3
        Mark 'P1', 'P2'
        $r = Dev 'server' 'freeze on'; Check 'c: dev freeze on the server' ($r -match '^dev: done') $r
        Start-Sleep -Milliseconds 500
        function Positions([string]$who) { $had = @(Traced-Of $who '^combat: state status enemy').Count; [void](Tell $who 'combat state' '^combat: state done'); @(Traced-Of $who '^combat: state status enemy' | Select-Object -Skip $had) -join '; ' }
        $held = @{}; foreach ($w in $all) { $held[$w] = Positions $w }; Start-Sleep 3
        $later = @{}; foreach ($w in $all) { $later[$w] = Positions $w }
        Check 'c: freeze holds the server''s room still' ($held.server -and $held.server -eq $later.server) "$($held.server) / $($later.server)"
        foreach ($w in 'P1', 'P2') { Finding "server freeze: $w's enemies $(if ($held[$w] -eq $later[$w]) { 'did not move either' } else { 'went on moving' })" }
        $r = Dev 'server' 'freeze off'; Check 'c: dev freeze off' ($r -match '^dev: done') $r
        # Each game has enemies of its own, which the server's commands do not reach and which kill an idle player within
        # seconds: they are held still at once and then cleared, each forced in its own game and marked in the others.
        Mark $all
        foreach ($w in 'P1', 'P2') { $r = Dev $w 'freeze on'; if ($r -notmatch '^dev: done') { Finding "$w`: its own enemies could not be held: $r" } }
        foreach ($w in 'P2', 'P1') {
            $state = Value (Tell $w 'status' '^diag ') 'state'
            if ($state -ne 'Main') { try { Wait-Play $w 20 } catch { Finding "$w is not in free play before its dev clear (state $state)" } }
            if ((Room $w) -ne $room) { Finding "$w is no longer in $room before its dev clear; it is in $(Room $w)"; continue }
            Mark @($all | Where-Object { $_ -ne $w })
            $r = Dev $w 'clear' 120
            Check "c: dev clear in $w" ($r -match '^dev: done clear') $r
        }
        foreach ($w in 'P1', 'P2') { $r = Dev $w 'freeze off'; if ($r -notmatch '^dev: done') { Finding "$w`: freeze off: $r" } }
        $first = @(Record 'server' " event=spawn at=$([regex]::Escape($room)) .*side=enemy ")[0]
        Mark 'P1', 'P2'
        $r = Dev 'server' "spawn $(Value $first 'chara'):$(Value $first 'ai') 1" 30
        Check 'c: dev spawn on the server' ($r -match '^dev: done spawn') $r
        Start-Sleep 3
        foreach ($w in 'P1', 'P2') { Finding "server dev spawn: $w's record has $(@(Record $w " event=spawn at=$([regex]::Escape($room)) .*side=enemy .* gen=dev_").Count) such enemy" }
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
            Check "c: dev give $($give[1]) in $who" ($r -match '^dev: done give') $r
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
                # A record that is broken or could pass something forced as natural fails; anything else it objects to is
                # something co-op does, and is kept as a finding.
                $broken = @($report.Failures | Where-Object { $_ -match 'whole record|has number|no header|room address|incomplete|forced|origin=|changes role|is in room' })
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
        foreach ($w in 'P1', 'P2') { if ((Read-Shared $(if ($w -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) -match 'state:Main->Dead') { Finding "$w died during the test" } }
        $observed.saves['after'] = Save-Hashes
        Mod-Errors 'c'

        # ---- Against the solo fight ----
        function Fight-Stats([string]$file, [string]$room) {
            $l = @(Get-Content -LiteralPath $file | Where-Object { $_.Contains(" at=$room ") })
            function Lines([string]$p) { @($l | Where-Object { $_ -match $p }) }
            function Seqs([string]$p) { @(Lines $p | Select-Object -First 4 | ForEach-Object { Value $_ 'seq' }) -join ',' }
            $s = [ordered]@{ room = $room }
            foreach ($row in @(@('enemySpawns', ' event=spawn .*side=enemy '), @('reusedLives', ' event=spawn .* h=\S+#\S+ side=enemy '), @('targets', ' event=target '), @('enemyAttacks', ' event=action .*side=enemy type=Skill '),
                    @('damagingHitsOnEnemies', ' event=hit .*side=enemy .* damage=Damage '), @('damagingHitsOnPlayers', ' event=hit .*side=player .* damage=Damage '), @('reactions', ' event=reaction .*state=start'),
                    @('naturalDeaths', ' event=death .*origin=natural'), @('removed', ' event=removed '), @('drops', ' event=drop '), @('goldChanges', ' event=gold '), @('clear', ' event=clear '), @('exit', ' event=exit '))) {
                $s[$row[0]] = [ordered]@{ n = @(Lines $row[1]).Count; seq = Seqs $row[1] }
            }
            $samples = @(Lines ' event=sample ')
            $states = @($samples | ForEach-Object { ($_ -replace '^.* enemies=', '') -split ';' } | Where-Object { $_ -match ':' } | ForEach-Object { $p = $_ -split ':'; "$($p[3])/$($p[4])" })
            $s.enemyAiStates = @($states | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', '
            return $s
        }
        $solo = Join-Path $root 'SpacewarTest\Evidence\v0.5.2-b-baseline\20261226-062522\combat.log'
        $comparison = [ordered]@{ solo = Fight-Stats $solo 'stg_0101_n/ma_0101_C_02_01/0' }
        foreach ($w in $all) { $comparison[$w] = Fight-Stats (Join-Path $ctx.EvidenceDir "combat-fight-$w.log") $fight }
        [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'comparison.json'), ($comparison | ConvertTo-Json -Depth 6))
    }
    $observed.findings = $findings
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'saves.json'), (Format-ServerEvidenceText -Context $ctx -Text ($observed.saves | ConvertTo-Json -Depth 5)))
    if ($Cases -match '[bc]') {
        Close-P2 'sandbox'
        Stop-Hosting 'sandbox'
    }
} finally {
    Keep-Records 'last'
    Clear-Drivers
    # A guarded game may still be open when something failed; the driver goes back once it is gone.
    for ($i = 0; $i -lt 30; $i++) { try { Restore-Drivers; break } catch { foreach ($g in Games) { Stop-Process -Id $g.ProcessId -Force }; if ($p2 -and !$p2.HasExited) { Stop-Process -Id $p2.Id -Force }; Start-Sleep 2 } }
}
