# v0.5.2-b step 01: the solo fight that co-op is compared with. One playable copy alone (Dual\Host, a copy of the early
# save in its own folder, no lobby, no server, no god mode) starts the story dungeon, reaches a fight room and fights it
# with the game's own attacks until the game calls it clear, then leaves through a door on foot. Getting into the run
# (tryentry) and into the fight room (dev room) is forced and marked; the fight and the way out use the pad only.
# After that, in another room, every developer command once: its effect, and that what it kills or clears says forced.
# -Seed gives the solo fight the dungeon seed of the co-op run it is compared with.
# -Part Climb (with -Seed) is the bot alone against the two waves on the platforms of ma_0101_C_03_01.
# -Part Camera looks only at where each door of each room puts Noah and the camera (no fight, not the accepted record).
param([string]$BuildDirectory, [ValidateSet('All', 'Camera', 'Arrive', 'Climb')][string]$Part = 'All', [int]$Seed = 4242, [string]$Room = 'ma_0101_C_02_01')
# Test windows stay off the user's screen: run through Run-Hidden.ps1. NOAH_WINDOWS_ON_SCREEN=1 only when the user agreed.
if (!$env:NOAH_HIDDEN_DESKTOP -and $env:NOAH_WINDOWS_ON_SCREEN -ne '1') { throw 'Start this through Run-Hidden.ps1 (no window on the screen), or set NOAH_WINDOWS_ON_SCREEN=1 when the user agreed to windows' }
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
. "$PSScriptRoot\CombatTools.ps1"
. "$PSScriptRoot\Assert-CombatTrace.ps1"

$ctx = New-ServerTestContext -Step '01' -Scenario 'CombatBaseline-solo' -EvidenceCategory $(if ($Part -eq 'Climb') { 'v0.5.2-b-climb' } else { 'v0.5.2-b-baseline' }) -Decisions @('D7') -WorkPrefix 'combat' -SkipServerCopy
$root = $ctx.Root
$game = Join-Path $root 'SpacewarTest\Dual\Host'
$driver = Join-Path $game 'SpacewarTest\GameDriver'
$trace = Join-Path $driver 'trace.log'
$optIn = Join-Path $driver 'combat-dev.txt'
$session = [guid]::NewGuid().ToString('N')
$saves = Join-Path $game "TestSaves\$session"
$pictures = Join-Path $root "SpacewarTest\runs\baseline-$(Split-Path $ctx.EvidenceDir -Leaf)"   # git-ignored: they show the game's artwork
$checks = New-Object System.Collections.ArrayList; $failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{}; $outcome = 'FAIL'; $process = $null

function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check([string]$name, [bool]$ok, [string]$detail) {
    [void]$checks.Add([ordered]@{ check = $name; passed = $ok; detail = (Format-ServerEvidenceText -Context $ctx -Text $detail) })
    Step ("CHECK " + $(if ($ok) { 'PASS' } else { 'FAIL' }) + ": $name - $detail")
    if (!$ok) { [void]$failures.Add("$name - $detail") }
}
function Traced([string]$pattern) { @(Read-ServerLogLines -Path $trace | ForEach-Object { $_ -replace '^\S+ ', '' } | Where-Object { $_ -match $pattern }) }
function Send([string]$command) {
    $file = Join-Path $driver 'command.txt'
    $until = (Get-Date).AddSeconds(5); while ((Test-Path -LiteralPath $file) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 20 }
    [IO.File]::WriteAllText("$file.tmp", $command); Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
}
function Wait-For([string]$what, [int]$seconds, [scriptblock]$is) {
    $until = (Get-Date).AddSeconds($seconds)
    do { if ($process.HasExited) { throw 'the game closed' }; $r = & $is; if ($r) { return $r }; Start-Sleep -Milliseconds 300 } while ((Get-Date) -lt $until)
    throw "Waited $seconds s for $what"
}
function Ask([string]$command, [string]$pattern, [int]$seconds = 20) {
    $before = @(Traced $pattern).Count; Send $command
    [void](Wait-For "the reply to '$command'" $seconds { if (@(Traced $pattern).Count -gt $before) { $true } })
    $reply = @(Traced $pattern)[-1]; Step "$command -> $reply"; return $reply
}
function Dev([string]$command, [int]$seconds = 20) { Ask "dev $command" '^dev: (done|refused|error)' $seconds }
function Record([string]$pattern) { Read-Combat $driver $pattern }
function Here { Value (Ask 'combat address' '^combat: address') 'room' }
# Play is free; a get dialog, a scene or a menu on the way is answered as a player would.
function Wait-Free([int]$seconds = 60) {
    [void](Wait-For 'free play' $seconds {
        $s = Ask 'status' '^diag ' ; $state = Value $s 'state'
        if ($state -eq 'Main' -and (Value $s 'free') -eq 'True' -and (Value $s 'loading') -eq 'False') { return $true }
        if ($state -eq 'Event') { Send 'seq 0 0 2400 Y; 0 0 200'; Start-Sleep 3 }
        elseif ($state -eq 'Get') { Send 'seq 0 0 200 A; 0 0 500'; Start-Sleep 1 }
        # A tutorial window has pages: turn them, then close.
        elseif ($state -eq 'Menu') { Send 'seq 1 0 150; 0 0 350; 1 0 150; 0 0 350; 1 0 150; 0 0 350; 0 0 200 A; 0 0 500; 0 0 200 B; 0 0 300'; Start-Sleep 3 }
        Start-Sleep 1 })
}
# Noah in the camera's view (given 2 s to catch up after a move): the native enemy AI acts on what the camera shows.
function In-View([string]$when) {
    $r = Ask 'combat camera' '^combat: camera'
    if ($r -match ' inview=0 ') { Start-Sleep 2; $r = Ask 'combat camera' '^combat: camera' }
    Check "Noah is on camera $when" ($r -match ' inview=1 ') $r
}
function Picture([string]$name) { $process.Refresh(); $p = Save-CombatPicture $process.MainWindowHandle (Join-Path $pictures "$name.png"); $observed["picture-$name"] = $p.sha256 }
function Hp { $l = @(Record ' event=hurt ')[-1]; if ($l) { [int](Value $l 'to') } else { -1 } }

try {
    if (!$BuildDirectory) { $BuildDirectory = $null }
    $mod = if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahCoop.dll' } else { Join-Path $root 'NoahCoop\bin\Release\net6.0\NoahCoop.dll' }
    $drv = if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahTestDriver.dll' } else { Join-Path $root 'SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll' }
    foreach ($pair in @(@($mod, 'NoahCoop'), @($drv, 'NoahTestDriver'))) {
        $target = Join-Path $game "BepInEx\plugins\$($pair[1])\$($pair[1]).dll"; $keep = Join-Path $ctx.WorkDir "$($pair[1]).dll"
        # The harness puts these back and checks their hashes, on success and failure.
        Copy-Item -LiteralPath $target -Destination $keep; $ctx.PluginBackups = @($ctx.PluginBackups | Where-Object { $_ }) + [pscustomobject]@{ Existed = $true; Target = $target; Backup = $keep }
        Copy-Item -LiteralPath $pair[0] -Destination $target -Force
    }
    $ctx.Build.noahCoopSha256 = (Get-FileHash $mod).Hash; $ctx.Build.noahCoopShort = $ctx.Build.noahCoopSha256.Substring(0, 12)
    $ctx.Build.testDriverSha256 = (Get-FileHash $drv).Hash; $ctx.Build.testDriverShort = $ctx.Build.testDriverSha256.Substring(0, 12)
    $ctx.TestDriverLoaded = $true
    $observed.build = [ordered]@{ noahCoop = $ctx.Build.noahCoopShort; driver = $ctx.Build.testDriverShort }
    New-Item -ItemType Directory -Force $saves, $driver, $pictures | Out-Null
    foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $ctx.EarlySaves $f) $saves }
    foreach ($f in "$game\BepInEx\LogOutput.log", $trace, (Join-Path $driver 'command.txt'), (Join-Path $driver 'combat.log'), $optIn, "$game\BepInEx\config\NoahCoop.launch") { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }

    $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $game 'LittleNoah.exe'), '-screen-fullscreen 0 -screen-width 640 -screen-height 360')
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = $game
    # NOAH_ROUTE_PORT: with it the driver keeps real controllers out of the test game.
    $variables = @{ NOAH_DUAL = 'Host'; NOAH_SESSION = $session; NOAH_PORT = "$(Get-Random -Minimum 31000 -Maximum 46000)"; NOAH_WIDTH = '640'; NOAH_HEIGHT = '360'; NOAH_QA_INPUT = '1'
        NOAH_BRIDGE = '0'; NOAH_NATIVE_LOBBY = '1'; NOAH_ROUTE_PORT = "$(Get-Random -Minimum 20000 -Maximum 30000)"; NOAH_LOAD = '1'; SteamAppId = '1883260'; SteamGameId = '1883260' }
    foreach ($n in $variables.Keys) { $psi.EnvironmentVariables[$n] = $variables[$n] }
    $psi.EnvironmentVariables.Remove('NOAH_GOD')
    $process = [Diagnostics.Process]::Start($psi); [void]$ctx.ActiveProcesses.Add($process)
    [void]$ctx.StartupOrder.Add('solo:player'); [void]$ctx.Processes.Add([pscustomobject]@{ Tag = 'solo'; Role = 'player'; Pid = $process.Id; Arguments = $psi.Arguments; StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null })
    [void](Wait-For 'the isolated save folder' 120 { $t = (Traced '.') -join "`n"; if ($t -match 'Save path verified=False') { throw 'not on isolated saves' }; if ($t -match "Save path verified=True .*$session" -and $t -match 'Seeded save in play') { $true } })
    Start-Sleep 5

    # ---- Into the run and a fight room ----
    Send 'combat track on'; Start-Sleep 1
    [void](Ask "tryentry $Seed" '^tryentry: ')
    [void](Wait-For 'the run' 90 { if ((Here) -match '^stg_') { $true }; Start-Sleep 1 })
    Wait-Free
    if ($Part -eq 'Climb') {
        foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced '^Native local equipment \[ ').Count) { break }; Send "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Free }
        Set-Content -LiteralPath $optIn ''; [void](Dev 'room ma_0101_C_03_01'); Remove-Item -LiteralPath $optIn
        [void](Wait-For 'the room' 60 { if ((Here) -match 'ma_0101_C_03_01') { $true }; Start-Sleep 1 })
        $fight = Here; Wait-Free
        Send 'clear 120 stay'; $began = Get-Date; $done = $false
        while (((Get-Date) - $began).TotalSeconds -lt 120 -and !$done) { if ((Hp) -eq 0) { Step 'Noah died'; break }; $done = [bool]@(Record " event=clear at=$([regex]::Escape($fight)) ").Count; Start-Sleep 1 }
        Send 'clear 0'; Start-Sleep 2; try { Picture 'climb-end' } catch { Step "no picture: $($_.Exception.Message)" }
        $there = " at=$([regex]::Escape($fight)) "
        Check 'the bot clears both waves of the platform room' $done "seed $Seed; $(@(Record "$there.*event=death|event=death$there").Count) deaths of $(@(Record " event=spawn$there.*side=enemy ").Count) enemies in $([int]((Get-Date) - $began).TotalSeconds) s; $(@(Traced '^bot: climb failed').Count) failed climbs"
        Send 'combat track off'; Start-Sleep 1
        $outcome = if ($failures.Count) { 'FAIL' } else { 'VERIFIED' }
    } elseif ($Part -eq 'Camera') {
        Set-Content -LiteralPath $optIn ''; [void](Dev 'rooms')
        foreach ($line in @(Traced '^dev: room key=')) {
            $key = Value $line 'key'
            foreach ($door in (Value $line 'doors') -split ',') {
                $id = ($door -split '>')[0]; if ($id -eq '-') { continue }
                Wait-Free; [void](Dev "room $key $id"); Start-Sleep 3; Wait-Free; Start-Sleep 1
                $view = Ask 'combat camera' '^combat: camera'
                Step "CAMERA room=$key door=$door $(Value $line 'map') -> $($view -replace '^combat: camera ', '')"
                Picture "room$key-$id"
            }
        }
        # The goal room once more, entered from the room its door leads to, as walking through that door would.
        Wait-Free; [void](Dev 'room 0 door_2'); Start-Sleep 3; Wait-Free
        [void](Dev 'room 2 door_1')
        foreach ($i in 1..6) { Start-Sleep 1; Step "GOAL +${i}s $((Ask 'combat camera' '^combat: camera') -replace '^combat: camera ', '') $((Ask 'status' '^diag ') -replace '^diag ', '')" }
        Picture 'goal-again'
        $outcome = 'VERIFIED'
    } elseif ($Part -eq 'Arrive') {
        # Short probe: how Noah gets into a fight room, then 30 s standing there.
        foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced '^Native local equipment \[ ').Count) { break }; Send "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Free }
        $from = Here
        if ($env:NOAH_COMBAT_ARRIVE -eq 'walk') { [void](Ask 'walk door 30' '^walk: '); $end = Wait-For 'the walk' 40 { @(Traced '^walk: (through|did not)')[-1] }; Step $end }
        else { Set-Content -LiteralPath $optIn ''; [void](Dev "$env:NOAH_COMBAT_ARRIVE"); Remove-Item -LiteralPath $optIn }
        [void](Wait-For 'the next room' 40 { if ((Here) -ne $from) { $true }; Start-Sleep 1 })
        foreach ($i in 1..6) { Start-Sleep 5; Step (Ask 'combat camera' '^combat: camera'); Picture "arrive-$($i * 5)" }
        Send 'combat track off'; Start-Sleep 1
        $outcome = 'VERIFIED'
    } else {
    # Noah attacks with the run's starting Lilliputs, which the start room gives when he walks up to where they are.
    $supplied = { @(Traced '^Native local equipment \[ ').Count }
    foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (& $supplied) { break }; Send "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Free }
    Check 'the run''s starting Lilliputs are taken on foot' ([bool](& $supplied)) "$(@(Traced '^Native local equipment')[-1])"
    [void](Ask 'dev give gold 100' '^dev: refused')   # no opt-in file yet
    Set-Content -LiteralPath $optIn ''; [void](Dev 'rooms'); $start = Here
    [void](Dev "room $Room"); Remove-Item -LiteralPath $optIn
    [void](Wait-For 'the fight room' 60 { if ((Here) -ne $start) { $true }; Start-Sleep 1 })
    $fight = Here; Step "fight room $fight"
    $observed.fight = [ordered]@{ room = $fight; seed = $Seed; entry = 'one copy alone; tryentry and dev room, both marked forced'; build = $observed.build }
    $noah = Value (@(Record ' event=spawn .* side=player ')[-1]) 'h'
    [void](Wait-For 'an enemy' 30 { if (@(Record " event=spawn at=$([regex]::Escape($fight)) .*side=enemy ").Count) { $true } })
    # Noah arrives just inside a door, where walking in would put him.
    Wait-Free
    In-View 'as the fight starts'
    Picture 'fight-start'
    # Noah stands and lets them come: they have to choose him, attack and hit him.
    $hit = $true; try { [void](Wait-For 'a hit on Noah' 25 { if (@(Record ' event=hurt ').Count) { $true } }) } catch { $hit = $false; Step 'no enemy reached the standing Noah in 25 s' }
    Picture 'fight-hit'
    Send 'clear 180 stay'
    # A fight with no hit on either side for 40 s is stuck: say so then, with where everyone stands.
    $script:hits = -1; $script:hitAt = Get-Date
    [void](Wait-For 'the room clear' 185 {
        if ((Hp) -eq 0) { throw 'Noah died' }; if (@(Record " event=clear at=$([regex]::Escape($fight)) ").Count) { return $true }
        $n = @(Record ' event=hit ').Count; if ($n -ne $script:hits) { $script:hits = $n; $script:hitAt = Get-Date }
        if (((Get-Date) - $script:hitAt).TotalSeconds -gt 40) { throw "no hit for 40 s: $(@(Record ' event=sample ')[-1])" }
        Start-Sleep 1 })
    Send 'clear 0'; Start-Sleep 5; Wait-Free
    Picture 'fight-clear'
    $walked = $false
    foreach ($try in 1..3) {
        if ((Ask 'walk door 30' '^walk: ') -notmatch '^walk: to ') { break }
        $end = Wait-For 'the walk' 40 { $l = @(Traced '^walk: (through|did not)'); if ($l.Count -ge $try) { $l[-1] } }
        Step $end; if ($end -match 'through') { $walked = $true; break }
    }
    Wait-Free
    $baseline = @(Record '.').Count

    # ---- What the solo fight showed ----
    $here = " at=$([regex]::Escape($fight)) "
    $enemy = @(Record " event=spawn$here.*side=enemy ")
    $target = @(Record " event=target$here.* to=$noah( |$)")
    Check 'enemies appear natively' ($enemy.Count -ge 1 -and @($enemy | Where-Object { $_ -match ' gen=- ' }).Count -eq 0) "$($enemy.Count) enemies, all with a generator record"
    Check 'an enemy chooses Noah' ($target.Count -ge 1) "$($target.Count) times; $(@($target)[0])"
    # A landing is an action too and a heal a hit too: only skills and damage count here.
    $attacks = @(Record " event=action$here.*side=enemy type=Skill ").Count
    $dealt = @(Record " event=hit$here.*side=enemy .* damage=Damage ").Count; $taken = @(Record " event=hit$here.*side=player .* damage=Damage ").Count
    Check 'an enemy starts an attack' ($attacks -ge 1) "$attacks enemy attacks"
    Check 'hits go both ways' ($dealt -ge 1 -and $taken -ge 1 -and $hit) "$dealt damaging hits on enemies, $taken on Noah"
    Check 'a reaction is seen' (@(Record " event=reaction$here.*state=start ").Count -ge 1) "$(@(Record " event=reaction$here.*state=start ").Count) reactions"
    Check 'the fight''s enemies die naturally' (@(Record " event=death$here.*origin=natural").Count -ge 1 -and @(Record " event=death$here.*origin=forced").Count -eq 0) "$(@(Record " event=death$here.*origin=natural").Count) natural deaths, 0 forced"
    Check 'drops or gold are seen' (@(Record " event=(drop|gold)$here").Count -ge 1) "$(@(Record " event=drop$here").Count) drops, $(@(Record " event=gold$here").Count) gold changes"
    Check 'the room clears naturally' (@(Record " event=clear$here.*origin=natural").Count -ge 1) "$(@(Record " event=clear$here")[0])"
    Check 'Noah leaves through a door on foot' ($walked -and @(Record " event=exit$here.*origin=natural").Count -ge 1) "$(@(Record " event=exit$here")[-1])"

    # ---- Every developer command once ----
    Set-Content -LiteralPath $optIn ''
    [void](Dev 'status'); [void](Dev 'rooms'); [void](Dev 'enemytable'); [void](Dev 'items'); [void](Dev 'passives')
    $chara = Value (@($enemy)[0]) 'chara'; $ai = Value (@($enemy)[0]) 'ai'
    $from = Here
    [void](Dev 'room fight')
    [void](Wait-For 'another fight room' 60 { if ((Here) -ne $from) { $true }; Start-Sleep 1 })
    $room = Here; $there = " at=$([regex]::Escape($room)) "
    Wait-Free; [void](Wait-For 'its enemies' 30 { if (@(Record " event=spawn$there.*side=enemy ").Count) { $true } })
    In-View 'after the move to another fight room'
    foreach ($bad in 'spawn nobody', 'give item nothing', 'give passive nothing', 'give gold many', 'room nowhere', 'freeze off', 'spawn') {
        $reply = Ask "dev $bad" '^dev: (done|refused|error|started)'
        Check "'dev $bad' is refused" ($reply -match '^dev: refused') $reply
    }
    [void](Dev 'freeze on')
    function Positions { $had = @(Traced '^dev: status enemy').Count; [void](Dev 'status'); @(Traced '^dev: status enemy' | Select-Object -Skip $had) }
    Start-Sleep -Milliseconds 500; $a = @(Positions); Start-Sleep 3; $b = @(Positions); $frozen = @(Traced '^dev: status role=')[-1] -match ' frozen=True '
    Check 'freeze holds the room still' ($a.Count -and ($a -join ';') -eq ($b -join ';') -and $frozen) "$($a.Count) enemies over 3 s: $(@($a)[0]) / $(@($b)[0])"
    [void](Dev 'freeze off')
    Start-Sleep 3; $c = @(Positions)
    Check 'the room goes on after the freeze' (($b -join ';') -ne ($c -join ';')) "$(@($c)[0])"
    $before = @(Record " event=spawn$there.*gen=dev_").Count
    $spawn = Dev "spawn ${chara}:$ai 1" 30
    [void](Wait-For 'the spawned enemy in the record' 10 { if (@(Record " event=spawn$there.*gen=dev_").Count -gt $before) { $true } })
    $made = [regex]::Match($spawn, ' h=(\S+)').Groups[1].Value
    Check 'a named enemy is spawned by the room''s own generator' ($spawn -match '^dev: done spawn' -and $made) $spawn
    Picture 'dev-spawn'
    Send 'clear 90 stay'
    [void](Wait-For 'the bot to kill the spawned enemy' 95 { if (@(Record " event=death$there.*h=$([regex]::Escape($made)) ").Count -or (Hp) -eq 0) { $true }; Start-Sleep 1 })
    Send 'clear 0'
    $death = @(Record " event=death$there.*h=$([regex]::Escape($made)) ")[-1]
    Check 'a spawned enemy killed by real hits is not a natural kill' ($death -match 'origin=forced:' -and @(Record " event=hit$there.*h=$([regex]::Escape($made)) ").Count -ge 1) $death
    $from = Here
    [void](Dev 'room fight')
    [void](Wait-For 'a third fight room' 60 { if ((Here) -ne $from) { $true }; Start-Sleep 1 })
    $room = Here; $there = " at=$([regex]::Escape($room)) "
    Wait-Free; [void](Wait-For 'its enemies' 30 { if (@(Record " event=spawn$there.*side=enemy ").Count) { $true } })
    In-View 'after the move to the third fight room'
    $cleared = Dev 'clear' 100
    Start-Sleep 2
    Check 'clear kills every wave until the game calls the room clear' ($cleared -match '^dev: done clear') $cleared
    Check 'what it cleared says forced' (@(Record " event=clear$there.*origin=forced:").Count -ge 1 -and @(Record " event=clear$there.*origin=natural").Count -eq 0) "$(@(Record " event=clear$there")[-1])"
    Wait-Free
    Picture 'dev-clear'
    $ids = @(Traced '^dev: item id=')
    function Pick([string]$type) { $l = @($ids | Where-Object { $_ -match " type=$type " })[0]; if ($l) { [regex]::Match($l, 'id=(\S+)').Groups[1].Value } }
    $passive = [regex]::Match(@(Traced '^dev: passive id=')[0], 'id=(\S+)').Groups[1].Value
    # The early save has no potion slot: first refused, then a slot through the belt's own setter, then given.
    foreach ($give in 'gold 100', 'mana 50', 'potion 1', 'potionmax 1', 'potion 1', 'key 1', "item $(Pick 'Material')", "accessory $(Pick 'Accessory')", "crystal $(Pick 'Crystal')", "passive $passive") {
        $reply = Dev "give $give"
        # A full potion belt (none unlocked in the early save) is a refusal by the game's own rule.
        if ($give -like 'potion*' -and $reply -match '^dev: refused: no more potions') { Check 'no potion is given past what can be carried' $true $reply; continue }
        Check "give $give" ($reply -match '^dev: done give' -and ($reply -match 'changed=True' -or $reply -match 'held=True')) $reply
        Wait-Free
    }
    Check 'a potion is given once a slot is there' (@(Traced '^dev: done give potion 1 ').Count -ge 1) "$(@(Traced '^dev: done give potion 1 ')[-1])"
    $from = Here
    $boss = Dev 'room boss'
    # A stage with no boss room refuses the command, and that is what it should do: opening a boss room is then not verified
    # (roadmap step 13, summoning a boss, has to prove it).
    [void](Dev 'rooms')
    if ($boss -match '^dev: refused: no boss room here') { Check 'dev room boss is refused where the stage has no boss room' (!@(Traced '^dev: room key=.* content=\S*Boss').Count) $boss }
    else { Check 'dev room boss is accepted' ($boss -match '^dev: done room') $boss }
    if ($boss -match '^dev: done room') {
        [void](Wait-For 'the boss room' 90 { if ((Here) -ne $from) { $true }; Start-Sleep 1 })
        $room = Here; Wait-Free 120; Start-Sleep 3
        Check 'the boss room has its boss' (@(Record " event=spawn at=$([regex]::Escape($room)) .*side=enemy .* boss=1 ").Count -ge 1) "$room; $(@(Record " event=spawn at=$([regex]::Escape($room)) .*side=enemy ")[0])"
        In-View 'in the boss room'
        Picture 'dev-boss'
    }
    [void](Dev 'status')
    Remove-Item -LiteralPath $optIn
    [void](Ask 'dev clear' '^dev: refused')
    Send 'combat track off'; [void](Wait-For 'the end of the record' 15 { if (@(Record ' event=end$').Count) { $true } })

    Copy-Item (Join-Path $driver 'combat.log') (Join-Path $ctx.EvidenceDir 'combat.log')
    $report = Assert-CombatTrace -Path (Join-Path $ctx.EvidenceDir 'combat.log') -SelfTest
    [IO.File]::WriteAllText((Join-Path $ctx.EvidenceDir 'combat-check.json'), ($report | ConvertTo-Json -Depth 6))
    $observed.record = $report.files[0].count; $observed.controls = $report.controls
    Check 'the record passes its own check' (!$report.files[0].failures.Count) "$($report.files[0].failures -join '; ') $($report.files[0].count | ConvertTo-Json -Compress)"
    foreach ($c in $report.controls.Keys) { Check "an altered record is refused: $c" ($report.controls[$c].applied -ge 1 -and $report.controls[$c].refused -eq $report.controls[$c].applied) "$($report.controls[$c].why)" }
    $outcome = if ($failures.Count) { 'FAIL' } else { 'VERIFIED' }
    }
} catch {
    [void]$failures.Add($_.Exception.Message); Step "FAILED: $($_.Exception.Message) $(($_.ScriptStackTrace -split "`n")[0])"
    try { if ($process -and !$process.HasExited) { Picture 'failure' } } catch { }
} finally {
    try { if ($process -and !$process.HasExited) { [void]$process.CloseMainWindow(); if (!$process.WaitForExit(20000)) { Stop-Process -Id $process.Id -Force; [void]$process.WaitForExit(10000) } } } catch { $ctx.CleanupErrors++ }
    foreach ($pair in @(@($trace, 'trace.log'), @("$game\BepInEx\LogOutput.log", 'mod.log'), @((Join-Path $driver 'combat.log'), 'combat.log'))) {
        if ((Test-Path -LiteralPath $pair[0]) -and !(Test-Path -LiteralPath (Join-Path $ctx.EvidenceDir $pair[1]))) { Copy-Item -LiteralPath $pair[0] -Destination (Join-Path $ctx.EvidenceDir $pair[1]) }
    }
    $errors = @(Read-ServerLogLines -Path "$game\BepInEx\LogOutput.log" | Where-Object { $_ -match 'Exception|\[Error' })
    $driverErrors = @(Traced '^(combat (tick|hit|death|clear|exit|force)|Error )|^dev: error')
    $ctx.ModErrorCount = $errors.Count
    if ($errors.Count -or $driverErrors.Count) { [void]$failures.Add("Errors in the logs: $(@($errors + $driverErrors)[0])"); $outcome = 'FAIL' }
    try {
        foreach ($f in $optIn, (Join-Path $driver 'command.txt')) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
        if (Test-Path -LiteralPath $saves) { Remove-Item -LiteralPath $saves -Recurse -Force }
    } catch { Step "cleanup: $($_.Exception.Message)"; $ctx.CleanupErrors++ }
    $observed.checks = $checks
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'isolated' -SourceSave 'FreshSave copy in an isolated profile' `
        -Expectations @('A solo fight is recorded from natural spawns to a natural clear and a door exit, and every developer command has its effect and marks what it forces.') `
        -Observed $observed -Failures ($failures.ToArray()) -SummaryObject $observed `
        -CoverageGaps @('The run is entered and the fight room reached by test commands, both marked forced.', 'Noah is played by the driver''s bot through the game''s controller.')
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
