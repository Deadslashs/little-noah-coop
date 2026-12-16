# Step 01 / S48. Trace the native death handler on an isolated whole save, through the first mandatory
# scene and the next stage. Run from a fresh PowerShell process after building both projects with
# SkipDeploy=true. Only the isolated server installation is used; original saves must stay unchanged.
# Route crossings use the driver's nextstage (observation only); the boss is defeated through the
# game's own hit entry or, when that leaves HP unchanged, its own death handler with the server Noah as the killer
# (driver bosshit), so defeat, clearance, rewards and story run natively from there.
param([ValidateSet('p1','early')][string]$Save='p1', [string]$Boss='stg_0205_nb_', [ValidateRange(1,600)][int]$WatchSeconds=90, [float]$Damage=99999999, [string]$BuildDirectory)
. "$PSScriptRoot\Assert-BossTrace.ps1"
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
if ($BuildDirectory) {
    foreach ($path in @($files.Keys)) {
        $files[$path]=(Resolve-Path -LiteralPath (Join-Path $BuildDirectory (Split-Path $path -Leaf))).Path
    }
}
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
$env:SteamAppId='1883260'; $env:SteamGameId='1883260'; $env:NOAH_STORY_AUDIT='1'; $env:NOAH_BOSS_AUDIT='1'; $env:NOAH_TEST_ENEMIES_ACT=$null
foreach ($key in 'NOAH_DUAL','NOAH_QA_INPUT','NOAH_GOD','NOAH_LOAD','NOAH_SESSION','NOAH_BRIDGE') { Remove-Item "env:$key" -ErrorAction SilentlyContinue }
Write-Step "Dedicated boss audit requested. Verify activation in the driver trace."
Write-Step "Evidence $stamp. S48: isolated whole copy of the $Save save in server mode; cross to $Boss*, try a native hit and use the death handler if needed, trace to the next stage."
$result='FAIL'; $p=$null; $errors=@()
try {
    foreach ($path in $files.Keys) {
        Copy-Item -LiteralPath $path -Destination "$work\$(Split-Path $path -Leaf)"
        Copy-Item -LiteralPath $files[$path] -Destination $path -Force
        Write-Step "$(Split-Path $path -Leaf) $((Get-FileHash $path).Hash.Substring(0,12))"
    }
    $profile=New-Item -ItemType Directory "$work\p1"
    Copy-Item "$src\SaveData00.sav","$src\SystemSave.sav" $profile
    foreach ($path in $trace,$server,$mod,$command) { if (Test-Path -LiteralPath $path) { Move-Item -LiteralPath $path -Destination "$work\prior-$(Split-Path $path -Leaf)" } }
    $script:p=Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -WindowStyle Hidden -PassThru -ArgumentList "-batchmode -nographics -noah-boss-audit -logFile `"$work\game.log`" -noah-server `"$profile`""
    $p=$script:p
    Write-Step "server started pid $($p.Id), whole copy of the $Save save"

    Wait-For 'isolated audit and save redirection' 60 {
        if ((Lines $server) -match 'Save path verified=False') { throw 'Profile isolation failed' }
        ((Lines $server) -match 'Save path verified=True') -and ((Lines $trace) -match 'AUDIT isolated boss controls enabled')
    } | Out-Null
    # Cross stage ends until the boss stage.
    $previous=''
    for ($i=0; $i -lt 16; $i++) {
        $last = Wait-For "a room checkpoint" 130 { $c = Lines $server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -Last 1; if ($c -and $c -ne $previous) { $c } }
        if ($last -notmatch 'saved to slot [0-9]+: True;') { throw 'Invalid checkpoint' }
        $previous=$last
        $room = [regex]::Match($last,'checkpoint: (\S+) saved').Groups[1].Value
        Write-Step "arrived $room"
        if ($room -like "$Boss*") { break }
        Start-Sleep -Seconds 3
        Send 'nextstage 0'
    }
    if ($room -notlike "$Boss*") { throw "boss stage not reached" }

    # Use the most recent target-room snapshot. A boss from a prior stage cannot satisfy this check.
    $roomPattern='AUDIT boss room='+[regex]::Escape($room)+' '
    $bossLine = Wait-For 'a living boss in the target room' 60 {
        $current = Lines $trace | Where-Object { $_ -match 'AUDIT boss room=' } | Select-Object -Last 1
        if ($current -match $roomPattern -and $current -match 'bosses=\[[^\]]*:dead=False:active=True') { $current }
    }
    Write-Step "Living boss in $room"
    Start-Sleep -Seconds 10
    Send 'enemies'
    Start-Sleep -Seconds 1
    $offset = @(Lines $trace).Count
    $amount = $Damage.ToString([Globalization.CultureInfo]::InvariantCulture)
    Send "bosshit $amount"
    $hit = Wait-For 'the target hit report' 10 {
        Lines $trace | Select-Object -Skip $offset | Where-Object { $_ -match 'bosshit: \d+ bosses' } | Select-Object -Last 1
    }
    if ($hit -notmatch 'bosshit: 1 bosses$') { throw 'Expected exactly one boss' }
    Start-Sleep -Seconds 2
    $deathPattern = $roomPattern + '.*bosses=\[(?:\]|[^\]]*:dead=True)'
    if (!((Lines $trace | Select-Object -Skip $offset) -match $deathPattern)) {
        Send "bosshit $amount dead"
    }
    Wait-For 'target boss death after the hit' 20 {
        Lines $trace | Select-Object -Skip $offset | Where-Object { $_ -match $deathPattern } | Select-Object -First 1
    } | Out-Null
    Start-Sleep -Seconds $WatchSeconds
    Send 'cleared'
    Wait-For 'room clearance report' 10 {
        Lines $trace | Select-Object -Skip $offset | Where-Object { $_ -match 'cleared: map=' } | Select-Object -Last 1
    } | Out-Null
    Assert-BossTrace -Trace (Lines $trace) -Room $room -Save $Save
    if ((Lines $server) -match 'using its own skip') { throw 'Forced story skip' }
    Write-Step "Verified ordered boss trace for $room before leaving"
    $checkpointOffset = @(Lines $server).Count
    Send 'nextstage 0'
    $next = Wait-For 'a successful checkpoint in the following stage' 130 {
        Lines $server | Select-Object -Skip $checkpointOffset | Where-Object {
            $_ -match 'Room checkpoint: (stg_\w+)/\S+ saved to slot \d+: True;' -and $Matches[1] -ne $room.Split('/')[0]
        } | Select-Object -First 1
    }
    Write-Step "next stage: $([regex]::Match($next,'checkpoint: (\S+) saved').Groups[1].Value)"
    Start-Sleep -Seconds 10
    if ($p.HasExited -or !(Test-Path $mod) -or ((Lines $trace) -match 'AUDIT ERROR')) { throw 'Missing evidence or observer error' }
    $result='PASS'
} catch {
    Write-Step "Failure: $($_.Exception.Message)"
    throw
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
    # Preserve pre-existing sandbox logs and commands. Remove only this run's disposable saves.
    foreach ($path in $trace,$server,$mod,$command) {
        $prior="$work\prior-$(Split-Path $path -Leaf)"
        if (Test-Path -LiteralPath $prior) { Move-Item -LiteralPath $prior -Destination $path -Force }
    }
    foreach ($saveFile in 'SaveData00.sav','SystemSave.sav') {
        $temporary=Join-Path $work.FullName "p1\$saveFile"
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
    Write-Step "RESULT: $result (native outcome sequence, save integrity and next stage)"
    if ($result -eq 'FAIL' -and $same -and $errors.Count) { throw "Mod errors in $out" }
    if (!$same) { throw "Source save hashes changed" }
}
