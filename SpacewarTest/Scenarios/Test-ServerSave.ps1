# v0.5.0-b save test. One game copy runs without graphics (-batchmode -nographics) from a fresh
# profile, reaches town and the first regular dungeon (Floating Ruins), is stopped, then restarted
# from its own save. Checks where it comes back and that P1's real save is unchanged.
# Evidence is kept in SpacewarTest/Evidence/v0.5.0-b-save/<time>/. Testing only; see docs/TESTING.md.
param([int]$SettleSeconds = 25, [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$dir = Join-Path $root 'SpacewarTest\Dual\Host'
$phaseLog = "$dir\BepInEx\NoahCoop-phase.log"
$real = Join-Path $env:USERPROFILE 'AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
$evidence = New-Item -ItemType Directory -Force (Join-Path $root "SpacewarTest\Evidence\v0.5.0-b-save\$stamp")
$walk = 'seq 1 0 14000; 0 0 2500; 0 0 300 A; 0 0 2500; 1 0 6000; 0 0 500'
function Log($m) { $l = "$((Get-Date).ToUniversalTime().ToString('O')) $m"; $l; Add-Content "$evidence\steps.log" $l }
function Hashes($folder) { Get-ChildItem $folder -Filter *.sav | Sort Name | % { "$($_.Name) $((Get-FileHash $_.FullName).Hash)" } }
function Phase { Get-Content $phaseLog -EA 0 }
function WaitFor($pattern, $sec) { $t = (Get-Date).AddSeconds($sec); while ((Get-Date) -lt $t) { if ((Phase | Select -Last 200) -match $pattern) { return $true }; Start-Sleep -Milliseconds 1500 }; $false }
function Cmd($a) { Set-Content "$dir\SpacewarTest\GameDriver\command.txt" $a -NoNewline }
function LastRoom { (Phase | ? { $_ -match '\| room\s+\|.*map:\S*->(\S+)' } | Select -Last 1) -replace '.*map:\S*->(\S+).*', '$1' }
function LastStage { $s = @(Phase | ? { $_ -match 'stage:\S*->(stg_\w+)' } | % { [regex]::Match($_, 'stage:\S*->(stg_\w+)').Groups[1].Value }); if ($s) { $s[-1] } }

if (Get-Process LittleNoah -EA 0) { throw 'Close every copy of Little Noah first.' }
$before = Hashes $real
$env:NOAH_SESSION = [guid]::NewGuid().ToString('N'); $env:NOAH_PORT = [string](Get-Random -Minimum 31000 -Maximum 46000)
$env:NOAH_QA_INPUT = '1'; $env:NOAH_BRIDGE = '0'; $env:NOAH_GOD = '1'; $env:NOAH_DUAL = 'Host'; $env:NOAH_LOAD = '1'
$env:SteamAppId = '1883260'; $env:SteamGameId = '1883260'
$driver = if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahTestDriver.dll' } else { "$root\SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll" }
$mod = if ($BuildDirectory) { Join-Path $BuildDirectory 'NoahCoop.dll' } else { "$root\BepInEx\plugins\NoahCoop\NoahCoop.dll" }
Copy-Item $driver "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll" -Force
Copy-Item $mod "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll" -Force
$saves = New-Item -ItemType Directory -Force "$dir\TestSaves\$($env:NOAH_SESSION)"
Copy-Item "$root\SpacewarTest\FreshSave\*.sav" $saves   # fresh profile: level 1, nothing unlocked
$fresh = Hashes $saves
Log "session $($env:NOAH_SESSION.Substring(0,8)); fresh profile copied; real save files: $(@($before).Count); NoahCoop=$((Get-FileHash $mod).Hash.Substring(0,12)) TestDriver=$((Get-FileHash $driver).Hash.Substring(0,12))"

function Start-Game($n) {
    if (Test-Path $phaseLog) { Move-Item $phaseLog "$evidence\phase-before-$n.log" -Force }
    Remove-Item "$dir\SpacewarTest\GameDriver\command.txt" -EA 0
    $p = Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -ArgumentList "-batchmode -nographics -logFile Player-Save$n.log" -PassThru
    Log "launch $n without graphics, pid $($p.Id)" | Out-Host; $p
}
function Stop-Game($p, $n) {
    Stop-Process -Id $p.Id -Force; $p.WaitForExit(20000) | Out-Null; Start-Sleep 2
    Copy-Item $phaseLog "$evidence\phase-run$n.log"; Copy-Item "$dir\BepInEx\LogOutput.log" "$evidence\mod-run$n.log"
    Copy-Item "$dir\SpacewarTest\GameDriver\trace.log" "$evidence\driver-run$n.log" -EA 0
}

# Run 1: fresh profile -> town -> first dungeon
$p = Start-Game 1
$town = WaitFor 'map:\S*->Town0001' 150; Log "run 1 reached town: $town"
$inPlay = WaitFor 'MapJump->Main.*freeplay:False->True' 60; Start-Sleep 8
$entered = $false
for ($try = 1; $try -le 4 -and !$entered; $try++) { Cmd $walk; $entered = WaitFor 'EnterDungeon' 45; Log "walk try ${try}: entering dungeon $entered"; if (!$entered) { Cmd 'seq 0 0 300 B; 0 0 500; 0 0 300 B; 0 0 500'; Start-Sleep 3 } }
$inRun = WaitFor 'EnteringRun->InRun' 120; Start-Sleep $SettleSeconds
$room1 = LastRoom; $stage1 = LastStage
$saveWrites = Get-ChildItem $saves -Filter *.sav | % { "$($_.Name) $($_.LastWriteTimeUtc.ToString('O'))" }
$own = Hashes $saves
Log "run 1 in dungeon: $inRun stage=$stage1 room=$room1; profile changed since fresh: $(($own -join '|') -ne ($fresh -join '|'))"
Stop-Game $p 1; Log 'run 1 stopped (process ended, as in a crash)'

# Run 2: restart from the server's own save only
$p = Start-Game 2
$back = WaitFor 'MapJump->Main.*freeplay:False->True|EnterDungeon|->InRun' 150; Start-Sleep 15
$room2 = LastRoom; $stage2 = LastStage
$resumeLine = (Phase | ? { $_ -match 'session .*phase' } | Select -Last 1)
Log "run 2 back in play: $back stage=$stage2 room=$room2"
Stop-Game $p 2
$after = Hashes $real

$r = [pscustomobject]@{
    reachedTown         = $town
    enteredFirstDungeon = $entered -and $inRun
    firstStage          = $stage1
    firstRoom           = $room1
    wroteOwnSave        = ($own -join '|') -ne ($fresh -join '|')
    saveWriteTimes      = $saveWrites
    restartStage        = $stage2
    restartRoom         = $room2
    sameStageAndRoom    = $stage2 -and $stage1 -eq $stage2 -and $room1 -eq $room2
    restartPhase        = $resumeLine
    realSaveUnchanged   = ($before -join '|') -eq ($after -join '|')
    exceptions          = @(Get-Content "$evidence\mod-run1.log", "$evidence\mod-run2.log" | ? { $_ -match 'Exception|\[Error' }).Count
}
$r | ConvertTo-Json | Set-Content "$evidence\summary.json"
$r | Format-List | Out-String -Width 200
$pass = $r.reachedTown -and $r.enteredFirstDungeon -and $r.wroteOwnSave -and $r.sameStageAndRoom -and $r.realSaveUnchanged
"RESULT: " + $(if ($pass) { 'PASS' } else { 'FAIL' }) | Tee-Object -Append "$evidence\summary.txt"
Remove-Item -Recurse -Force $saves -EA 0
if (!$pass) { exit 1 }
