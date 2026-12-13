# v0.5.0-b headless server test. Runs the server from its own game copy (SpacewarTest\Dual\Server,
# built by New-ServerCopy.ps1, Unity audio disabled) with the mod's server mode:
#   run 1: fresh profile seeded with P1's world data only -> town -> first dungeon, with no test
#          commands; then one room change (the driver's "nextroom", standing in for a player
#          leading the room change); stopped as in a crash.
#   run 2: same command line (seed given again, must be ignored); must load its own save in the
#          room it reached.
# Checks: no audio session and no Windows audio libraries in the server process, P1's real save
# unchanged, P1's personal data not copied, 0 exceptions. Evidence in
# SpacewarTest\Evidence\v0.5.0-b-server\<time>\ (no save files). Testing only; see docs/TESTING.md.
param([int]$SettleSeconds = 12, [switch]$NoSeed)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$dir = Join-Path $root 'SpacewarTest\Dual\Server'
$phaseLog = "$dir\BepInEx\NoahCoop-phase.log"; $modLog = "$dir\BepInEx\LogOutput.log"; $serverLog = "$dir\BepInEx\NoahCoop-server.log"
$real = Join-Path $env:USERPROFILE 'AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
$evidence = New-Item -ItemType Directory -Force (Join-Path $root "SpacewarTest\Evidence\v0.5.0-b-server\$stamp")
Add-Type -Path (Join-Path $PSScriptRoot 'AudioSessions.cs')
function Log($m) { $l = "$((Get-Date).ToUniversalTime().ToString('O')) $m"; $l | Out-Host; Add-Content "$evidence\steps.log" $l }
function Hashes($folder) { Get-ChildItem $folder -Filter *.sav | Sort Name | % { "$($_.Name) $((Get-FileHash $_.FullName).Hash)" } }
function Phase { Get-Content $phaseLog -EA 0 }
function Mod { Get-Content $modLog -EA 0 }
function Srv { Get-Content $serverLog -EA 0 }   # server lines, written straight to disk
function Cmd($a) { Set-Content "$dir\SpacewarTest\GameDriver\command.txt" $a -NoNewline }
function LastRoom { (Phase | ? { $_ -match '\| room\s+\|.*map:\S*->(\S+)' } | Select -Last 1) -replace '.*map:\S*->(\S+).*', '$1' }
function LastStage { $s = @(Phase | ? { $_ -match 'stage:\S*->(stg_\w+)' } | % { [regex]::Match($_, 'stage:\S*->(stg_\w+)').Groups[1].Value }); if ($s) { $s[-1] } }
$script:audio = [Collections.Generic.List[string]]::new(); $script:modules = [Collections.Generic.HashSet[string]]::new()
function Watch($p) {
    foreach ($s in [AudioSessions]::List()) { if ($s -match "pid=$($p.Id) ") { $script:audio.Add("$((Get-Date).ToString('HH:mm:ss')) $s") } }
    try { foreach ($m in (Get-Process -Id $p.Id).Modules) { if ($m.ModuleName -match '^(MMDevApi|AUDIOSES|dsound|XAudio|AudioEng)') { [void]$script:modules.Add($m.ModuleName) } } } catch {}
}
function WaitFor($p, $source, $pattern, $sec) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) {
        Watch $p
        if (((& $source) | Select -Last 300) -match $pattern) { return $true }
        if ($p.HasExited) { Log "server exited (code $($p.ExitCode))"; return $false }
        Start-Sleep -Milliseconds 1500
    }
    $false
}

if (Get-Process LittleNoah -EA 0) { throw 'Close every copy of Little Noah first.' }
if (!(Test-Path "$dir\LittleNoah.exe")) { & (Join-Path $root 'SpacewarTest\New-ServerCopy.ps1') }
New-Item -ItemType Directory -Force "$dir\BepInEx\plugins\NoahTestDriver", "$dir\SpacewarTest\GameDriver" | Out-Null
Copy-Item "$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll" "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll" -Force
# The driver only waits for commands here; it is used once, for the room change.
Copy-Item "$root\SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll" "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll" -Force
$build = (Get-FileHash "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll").Hash.Substring(0, 12)

$before = Hashes $real
$serverProfile = New-Item -ItemType Directory -Force "$dir\Profiles\$stamp"
Copy-Item "$root\SpacewarTest\FreshSave\*.sav" $serverProfile   # fresh profile: level 1, nothing unlocked
$seedArgs = ''
if (!$NoSeed) {
    # A read-only copy of P1's save; the server reads it once and keeps only world data.
    $seedDir = New-Item -ItemType Directory -Force "$dir\Seed"
    Copy-Item "$real\SaveData00.sav" "$seedDir\P1-SaveData00.sav" -Force
    Set-ItemProperty "$seedDir\P1-SaveData00.sav" IsReadOnly $true
    $seedArgs = " -noah-seed `"$seedDir\P1-SaveData00.sav`""
}
$env:SteamAppId = '1883260'; $env:SteamGameId = '1883260'
foreach ($v in 'NOAH_DUAL', 'NOAH_QA_INPUT', 'NOAH_GOD', 'NOAH_LOAD', 'NOAH_SESSION', 'NOAH_BRIDGE') { Remove-Item "env:$v" -EA 0 }
Log "build $build; profile $stamp; seed: $(!$NoSeed); real save files: $(@($before).Count)"

function Start-Server($n) {
    foreach ($f in $phaseLog, $modLog, $serverLog) { Remove-Item $f -EA 0 }
    Remove-Item "$dir\SpacewarTest\GameDriver\command.txt", "$dir\SpacewarTest\GameDriver\trace.log" -EA 0
    $p = Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -PassThru `
        -ArgumentList "-batchmode -nographics -logFile `"$evidence\unity-run$n.log`" -noah-server `"$serverProfile`"$seedArgs"
    Log "run ${n}: server started without graphics, pid $($p.Id)"; $p
}
function Stop-Server($p, $n) {
    Watch $p
    if (!$p.HasExited) { Stop-Process -Id $p.Id -Force; $p.WaitForExit(20000) | Out-Null }
    Start-Sleep 2
    Copy-Item $phaseLog "$evidence\phase-run$n.log" -EA 0; Copy-Item $modLog "$evidence\mod-run$n.log" -EA 0; Copy-Item $serverLog "$evidence\server-run$n.log" -EA 0
    Copy-Item "$dir\SpacewarTest\GameDriver\trace.log" "$evidence\driver-run$n.log" -EA 0
}
function SaveTimes { Get-ChildItem $serverProfile -Filter SaveData*.sav | % { $_.LastWriteTimeUtc } | Sort | Select -Last 1 }

# Run 1
$p = Start-Server 1
$audioOff = WaitFor $p ${function:Srv} 'Unity audio disabled: True' 60
$town = WaitFor $p ${function:Srv} 'In town' 150; Log "run 1 in town: $town $((Srv | ? { $_ -match 'In town' } | Select -First 1))"
# Seeding runs once in town, before the first dungeon.
$seededLine = ''
if (!$NoSeed) {
    [void](WaitFor $p ${function:Srv} 'Seeded from|Personal data' 30)
    [void](WaitFor $p ${function:Mod} 'Personal data|Seeding from P1.*failed' 10)
    $seededLine = (@(Srv | ? { $_ -match 'Seed|Personal' } | % { $_ -replace '^\S+ ', '' }) + @(Mod | ? { $_ -match 'Seeding from P1.*failed' })) -join ' / '
}
Log "seed: $seededLine"
# In the dungeon: its stage starts and the server is free to move in its first room.
$inRun = (WaitFor $p ${function:Phase} 'EnterDungeon' 60) -and (WaitFor $p ${function:Phase} 'map:\S*->ma_' 120)
Start-Sleep $SettleSeconds; Watch $p
$stage1 = LastStage; $room1 = LastRoom
Log "run 1 in dungeon without test commands: $inRun stage=$stage1 room=$room1"
$saveBefore = SaveTimes
Cmd 'nextroom'
$moved = $false; $t = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $t -and !$moved) { Watch $p; Start-Sleep 1.5; $r = LastRoom; $moved = $r -and $r -ne $room1 }
Start-Sleep $SettleSeconds; Watch $p
$room2 = LastRoom; $stage2 = LastStage
$t = (Get-Date).AddSeconds(30); while ((Get-Date) -lt $t -and (SaveTimes) -le $saveBefore) { Watch $p; Start-Sleep 1.5 }
$savedAfterMove = (SaveTimes) -gt $saveBefore
Log "room change: $moved -> $stage2/$room2; save written after it: $savedAfterMove"
$marker = Test-Path "$serverProfile\NoahServer.txt"
Stop-Server $p 1; Log 'run 1 stopped (process ended, as in a crash)'

# Run 2: same command line; must load its own save, not seed again
$p = Start-Server 2
$back = WaitFor $p ${function:Phase} 'map:\S*->ma_' 150; Start-Sleep $SettleSeconds; Watch $p
$stage3 = LastStage; $room3 = LastRoom
$reseeded = [bool](Srv | ? { $_ -match 'Seeded from|Seed: reading' })
Log "run 2 back in play: $back stage=$stage3 room=$room3; seeded again: $reseeded"
Stop-Server $p 2
$after = Hashes $real

$r = [pscustomobject]@{
    build                  = $build
    unityAudioDisabled     = $audioOff
    audioSessions          = @($script:audio)
    audioLibrariesLoaded   = @($script:modules)
    seeded                 = $seededLine
    reachedTown            = $town
    enteredDungeon         = $inRun
    firstStage             = $stage1; firstRoom = $room1
    roomChanged            = $moved; roomAfterChange = "$stage2/$room2"
    savedAfterRoomChange   = $savedAfterMove
    seedMarkerWritten      = $marker
    restartRoom            = "$stage3/$room3"
    sameRoomAfterRestart   = $stage3 -and $stage3 -eq $stage2 -and $room3 -eq $room2
    seededAgainOnRestart   = $reseeded
    realSaveUnchanged      = ($before -join '|') -eq ($after -join '|')
    exceptions             = @(Get-Content "$evidence\mod-run1.log", "$evidence\mod-run2.log" -EA 0 | ? { $_ -match 'Exception|\[Error' }).Count
}
$r | ConvertTo-Json | Set-Content "$evidence\summary.json"
$r | Format-List | Out-String -Width 220 | Out-Host
$pass = $r.unityAudioDisabled -and $r.audioSessions.Count -eq 0 -and $r.reachedTown -and $r.enteredDungeon -and $r.roomChanged -and
        $r.savedAfterRoomChange -and $r.sameRoomAfterRestart -and !$r.seededAgainOnRestart -and $r.realSaveUnchanged -and $r.exceptions -eq 0 -and
        ($NoSeed -or $r.seeded -match 'Seeded')
"RESULT: " + $(if ($pass) { 'PASS' } else { 'FAIL' }) | Tee-Object -FilePath "$evidence\summary.txt"
Remove-Item -Recurse -Force $serverProfile -EA 0
if (!$NoSeed) { Set-ItemProperty "$dir\Seed\P1-SaveData00.sav" IsReadOnly $false; Remove-Item -Recurse -Force "$dir\Seed" -EA 0 }
if (!$pass) { exit 1 }
