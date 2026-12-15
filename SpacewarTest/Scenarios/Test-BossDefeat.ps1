# Step 01 / S48. Trace a real boss defeat on an isolated copy of P1's save, through the first mandatory
# scene and the next stage. Run from a fresh PowerShell process after building both projects with
# SkipDeploy=true. Only the isolated server installation is used; original saves must stay unchanged.
# Route crossings use the driver's nextstage (observation only); the boss is defeated through the
# game's own hit entry or, when that leaves HP unchanged, its own death handler with P1's Noah as the killer
# (driver bosshit), so defeat, clearance, rewards and story run natively from there.
param([ValidateSet('p1','early')][string]$Save='p1', [string]$Boss='stg_0205_nb_', [int]$WatchSeconds=90, [float]$Damage=99999999)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..\..").Path
$dir=(Resolve-Path "$root\SpacewarTest\Dual\Server").Path
if (Get-Process LittleNoah -ErrorAction SilentlyContinue) { throw 'A game is running.' }
if (!(Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Desktop Steam is required.' }
$stamp=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
$work=New-Item -ItemType Directory "$dir\Profiles\boss-$stamp"
$out=New-Item -ItemType Directory "$root\SpacewarTest\Evidence\v0.5.0-b-boss\$stamp" -Force
$real="$env:USERPROFILE\AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise"
$early="$root\SpacewarTest\FreshSave"
$src=if ($Save -eq 'early') { $early } else { $real }   # early: past the opening tutorial, story phase 10030, no miniboss cleared
$driver="$dir\SpacewarTest\GameDriver"
$trace="$driver\trace.log"
$server="$dir\BepInEx\NoahCoop-server.log"
$mod="$dir\BepInEx\LogOutput.log"
$command="$driver\command.txt"
$files=@{"$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll"="$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll"
         "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll"="$root\SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll"}
function Get-Hashes { Get-ChildItem -LiteralPath $real,$early -Filter '*.sav' | Sort-Object Name | ForEach-Object { "$($_.Name) $((Get-FileHash $_.FullName).Hash)" } }
function Write-Step($text) { "$([DateTime]::UtcNow.ToString('O')) $text" | Tee-Object -FilePath "$out\steps.log" -Append }
function Send($text) { Set-Content -LiteralPath $command -Value $text -NoNewline; Write-Step "command: $text" }
function Lines($path) { @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue) }
function Wait-For($what, $seconds, [scriptblock]$test) {
    $deadline=(Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        if ($script:p.HasExited) { throw "server exited while waiting for $what" }
        $r = & $test
        if ($r) { return $r }
    }
    throw "timed out waiting for $what"
}

$before=Get-Hashes
$env:SteamAppId='1883260'; $env:SteamGameId='1883260'; $env:NOAH_STORY_AUDIT='1'; $env:NOAH_BOSS_AUDIT='1'; $env:NOAH_TEST_ENEMIES_ACT='1'
foreach ($key in 'NOAH_DUAL','NOAH_QA_INPUT','NOAH_GOD','NOAH_LOAD','NOAH_SESSION','NOAH_BRIDGE') { Remove-Item "env:$key" -ErrorAction SilentlyContinue }
Write-Step "Enemies act as if a player were present (NOAH_TEST_ENEMIES_ACT, test only)."
Write-Step "Evidence $stamp. S48: isolated whole copy of the $Save save in server mode; cross to $Boss*, defeat the boss with one native hit, trace to the next stage."
$result='FAIL'; $p=$null
try {
    foreach ($path in $files.Keys) {
        Copy-Item -LiteralPath $path -Destination "$work\$(Split-Path $path -Leaf)"
        Copy-Item -LiteralPath $files[$path] -Destination $path -Force
        Write-Step "$(Split-Path $path -Leaf) $((Get-FileHash $path).Hash.Substring(0,12))"
    }
    $profile=New-Item -ItemType Directory "$work\p1"
    Copy-Item "$src\SaveData00.sav","$src\SystemSave.sav" $profile
    foreach ($path in $trace,$server,$mod,$command) { if (Test-Path -LiteralPath $path) { Move-Item -LiteralPath $path -Destination "$work\prior-$(Split-Path $path -Leaf)" } }
    $script:p=Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -WindowStyle Hidden -PassThru -ArgumentList "-batchmode -nographics -logFile `"$work\game.log`" -noah-server `"$profile`""
    $p=$script:p
    Write-Step "server started pid $($p.Id), whole copy of the $Save save"

    # Cross stage ends until the boss stage.
    $previous=''
    for ($i=0; $i -lt 16; $i++) {
        $last = Wait-For "a room checkpoint" 130 { $c = Lines $server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -Last 1; if ($c -and $c -ne $previous) { $c } }
        $previous=$last
        $room = [regex]::Match($last,'checkpoint: (\S+) saved').Groups[1].Value
        Write-Step "arrived $room"
        if ($room -like "$Boss*") { break }
        Start-Sleep -Seconds 3
        Send 'nextstage 0'
    }
    if ($room -notlike "$Boss*") { throw "boss stage not reached" }

    # Wait for a living boss, then one native hit.
    $bossLine = Wait-For "a living, active boss" 60 { Lines $trace | Where-Object { $_ -match 'AUDIT boss .*bosses=\[[^\]]*:dead=False:active=True' } | Select-Object -Last 1 }
    Write-Step "boss present: $(($bossLine -split 'AUDIT boss ')[1].Substring(0, [Math]::Min(400, ($bossLine -split 'AUDIT boss ')[1].Length)))"
    Start-Sleep -Seconds 10
    Send 'enemies'
    Start-Sleep -Seconds 1
    Send "bosshit $Damage"
    $hit = Wait-For "the hit report" 10 { Lines $trace | Where-Object { $_ -match 'bosshit: \d+ bosses' } | Select-Object -Last 1 }
    Write-Step (Lines $trace | Where-Object { $_ -match 'bosshit: ' } | Select-Object -Last 2 | Out-String).Trim()
    if ($hit -match 'bosshit: 0 bosses') { throw 'no boss was hit' }
    Start-Sleep -Seconds 2
    if (!(Lines $trace | Where-Object { $_ -match 'AUDIT boss .*:dead=True' })) {
        Send "bosshit $Damage dead"
        Start-Sleep -Seconds 2
        Write-Step (Lines $trace | Where-Object { $_ -match 'bosshit: ' } | Select-Object -Last 2 | Out-String).Trim()
    }
    # Some bosses play a death animation (dead=True), others are removed at once (no boss left in the room).
    $dead = Wait-For "the boss's death" 20 { $after=$false; foreach ($l in Lines $trace) { if ($l -match 'bosshit: \d+ bosses') { $after=$true }; if ($after -and $l -match 'AUDIT boss .*(:dead=True|bosses=\[\])') { return $l } } }
    Write-Step "boss defeated in the trace"

    # Watch the native sequence. Leave the stage only once play is free again after the defeat.
    Start-Sleep -Seconds $WatchSeconds
    Send 'cleared'
    Start-Sleep -Seconds 2
    Send 'nextstage 0'
    $next = Wait-For "the next stage" 130 { $c = Lines $server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -Last 1; if ($c -and $c -ne $previous -and $c -notmatch "checkpoint: $Boss") { $c } }
    Write-Step "next stage: $([regex]::Match($next,'checkpoint: (\S+) saved').Groups[1].Value)"
    Start-Sleep -Seconds 10
    $result='PASS'
} finally {
    if ($p -and $p.HasExited -and (Test-Path "$work\game.log")) { Get-Content "$work\game.log" -Tail 80 | ForEach-Object { $_ -replace [regex]::Escape($env:USERPROFILE),'%USERPROFILE%' } | Set-Content "$out\game-exit.log"; Write-Step "server exited by itself; tail of its game log kept" }
    if ($p -and !$p.HasExited) { $p.Kill(); $p.WaitForExit() }
    if (Test-Path $trace) { Get-Content $trace | Where-Object { $_ -match 'AUDIT |bosshit|nextstage: |enemies: |cleared: |Loot ' } | Set-Content "$out\trace.log" }
    if (Test-Path $server) { Get-Content $server | Where-Object { $_ -match 'Story scene|Room checkpoint: |Play not free|Closing a prompt|Next routes|Starting dungeon|World report: story phase|Save path verified=|Server Noah:' } | ForEach-Object { $_ -replace [regex]::Escape($env:USERPROFILE),'%USERPROFILE%' } | Set-Content "$out\server.log" }
    if (Test-Path $mod) { $errors=@(Select-String -LiteralPath $mod -Pattern 'Exception:|\[Error\s*:'); Write-Step "mod log errors: $($errors.Count)"; if ($errors.Count) { $errors | Select-Object -First 20 | ForEach-Object Line | Set-Content "$out\errors.log"; $result='FAIL' } }
    foreach ($path in $files.Keys) { $b="$work\$(Split-Path $path -Leaf)"; if (Test-Path $b) { Copy-Item -LiteralPath $b -Destination $path -Force } }
    $same = -not (Compare-Object $before (Get-Hashes))
    Write-Step "original saves unchanged: $same; test plugin backups restored"
    if (!$same) { $result='FAIL' }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    Write-Step "RESULT: $result (trace only; read the order of events in trace.log)"
}
