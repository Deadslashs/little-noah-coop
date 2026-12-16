# Step 02 (S25–27) probe. Compare the game's own Save & Quit with the server's direct save, on an isolated
# whole copy of P1's save, and see what the game restores from each. Run from a fresh PowerShell process
# after building both projects with SkipDeploy=true. Only the isolated server installation is used;
# original saves must stay unchanged. Save & Quit is pressed through the game's own system menu
# (driver savemenu / savesuspend / saveconfirm, isolated save audit only).
param([ValidateSet('p1','early')][string]$Save='p1', [int]$Rooms=1, [switch]$Combat, [switch]$Force)
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot\..\..").Path
$dir=(Resolve-Path "$root\SpacewarTest\Dual\Server").Path
if (Get-Process LittleNoah -ErrorAction SilentlyContinue) { throw 'A game is running.' }
if (!(Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Desktop Steam is required.' }
$stamp=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
$work=New-Item -ItemType Directory "$dir\Profiles\save-$stamp"
$out=New-Item -ItemType Directory "$root\SpacewarTest\Evidence\v0.5.0-b-savequit\$stamp" -Force
$real="$env:USERPROFILE\AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise"
$early="$root\SpacewarTest\FreshSave"
$src=if ($Save -eq 'early') { $early } else { $real }
$driver="$dir\SpacewarTest\GameDriver"
$trace="$driver\trace.log"
$server="$dir\BepInEx\NoahCoop-server.log"
$mod="$dir\BepInEx\LogOutput.log"
$command="$driver\command.txt"
$files=@{"$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll"="$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll"
         "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll"="$root\SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll"}
function Get-Hashes { Get-ChildItem -LiteralPath $real,$early -Filter '*.sav' | Sort-Object FullName | ForEach-Object { "$($_.FullName) $((Get-FileHash $_.FullName).Hash)" } }
function Write-Step($text) { "$([DateTime]::UtcNow.ToString('O')) $text" | Tee-Object -FilePath "$out\steps.log" -Append }
function Send($text) { Set-Content -LiteralPath $command -Value $text -NoNewline; Write-Step "command: $($text -replace [regex]::Escape($work.FullName),'<work>')" }
function Lines($path) { @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue) }
function Wait-For($what, $seconds, [scriptblock]$test) {
    $deadline=(Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        $r = & $test
        if ($r) { return $r }
        if ($script:p.HasExited) { throw "server exited while waiting for $what" }
    }
    throw "timed out waiting for $what"
}
function Mask($line) { $line -replace [regex]::Escape($env:USERPROFILE),'%USERPROFILE%' -replace [regex]::Escape($work.FullName),'<work>' }
function Start-Server($tag) {
    foreach ($path in $trace,$server,$mod,$command) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
    $script:p=Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -WindowStyle Hidden -PassThru -ArgumentList "-batchmode -nographics -noah-save-audit -logFile `"$work\$tag-game.log`" -noah-server `"$profile`""
    Write-Step "$tag server started pid $($script:p.Id)"
    Wait-For "the save audit" 60 { Lines $trace | Where-Object { $_ -match 'SAVE audit enabled' } } | Out-Null
}
function Stop-Server($tag) {
    if ($script:p -and !$script:p.HasExited) { $script:p.Kill(); $script:p.WaitForExit() }
    if (Test-Path $trace) { Lines $trace | Where-Object { $_ -match 'SAVE|save[a-z]*: |nextroom: ' -and $_ -notmatch 'SAVEDUMP' } | ForEach-Object { Mask $_ } | Set-Content "$out\$tag-trace.log" }
    if (Test-Path $server) { Lines $server | Where-Object { $_ -match 'Room checkpoint: |Resuming|checkpoint not used|Load menu|Title|Starting dungeon|Next routes|Play not free|Closing a prompt|Story scene|Save path verified=' } | ForEach-Object { Mask $_ } | Set-Content "$out\$tag-server.log" }
    if (Test-Path $mod) { $e=@(Select-String -LiteralPath $mod -Pattern 'Exception:|\[Error\s*:'); Write-Step "$tag mod log errors: $($e.Count)"; if ($e.Count) { $e | Select-Object -First 20 | ForEach-Object { Mask $_.Line } | Set-Content "$out\$tag-errors.log"; $script:errors += $e.Count } }
}
function Checkpoints { @(Lines $server | Where-Object { $_ -match 'Room checkpoint: stg_' }) }

$before=Get-Hashes
$script:errors=0
$env:SteamAppId='1883260'; $env:SteamGameId='1883260'; $env:NOAH_SAVE_AUDIT='1'
foreach ($key in 'NOAH_DUAL','NOAH_QA_INPUT','NOAH_GOD','NOAH_LOAD','NOAH_SESSION','NOAH_BRIDGE','NOAH_STORY_AUDIT','NOAH_BOSS_AUDIT') { Remove-Item "env:$key" -ErrorAction SilentlyContinue }
Write-Step "Evidence $stamp. Step 02 probe: $Save save, direct server save versus the game's own Save & Quit, then a fresh start on the suspended save."
$result='FAIL'; $p=$null
try {
    foreach ($path in $files.Keys) {
        Copy-Item -LiteralPath $path -Destination "$work\$(Split-Path $path -Leaf)"
        Copy-Item -LiteralPath $files[$path] -Destination $path -Force
        Write-Step "$(Split-Path $path -Leaf) $((Get-FileHash $path).Hash.Substring(0,12))"
    }
    $profile=New-Item -ItemType Directory "$work\p1"
    Copy-Item "$src\SaveData00.sav","$src\SystemSave.sav" $profile

    # Run 1: reach a room past the stage entrance, keep the server's direct save, then the game's own Save & Quit.
    Start-Server 'run1'
    $first = Wait-For "the first room checkpoint" 150 { Checkpoints | Select-Object -First 1 }
    Write-Step "arrived $([regex]::Match($first,'checkpoint: (\S+) saved').Groups[1].Value)"
    # -Combat: keep going until a room whose fight is not cleared (the server's enemies never act, so it stays that way).
    if ($Combat) { $Rooms=10 }
    for ($i=0; $i -lt $Rooms; $i++) {
        if ($Combat) {
            $seen=(Lines $trace | Where-Object { $_ -match 'savestate: id' }).Count
            Send 'savestate'
            $st = Wait-For 'the room state' 15 { $all=@(Lines $trace | Where-Object { $_ -match 'savestate: id' }); if ($all.Count -gt $seen) { $all[-1] } }
            if ($st -match ' clear=False ') { Write-Step 'this room is not cleared: trying Save & Quit here'; break }
        }
        $count=(Checkpoints).Count
        Start-Sleep -Seconds 3
        Send 'nextroom'
        $c = Wait-For "the next room checkpoint" 60 { $all=Checkpoints; if ($all.Count -gt $count) { $all[-1] } }
        Write-Step "arrived $([regex]::Match($c,'checkpoint: (\S+) saved').Groups[1].Value)"
    }
    Start-Sleep -Seconds 3
    Copy-Item "$profile\SaveData00.sav" "$work\direct.sav"
    Copy-Item "$profile\NoahServer-room.txt" "$work\direct-room.txt"
    Write-Step "kept the server's direct save of this room"
    Send 'savewhere'; Start-Sleep -Seconds 1
    Send 'savestate'; Start-Sleep -Seconds 1
    Send 'savemenu'
    Wait-For "the system menu" 15 { Lines $trace | Where-Object { $_ -match 'savemenu: ' } } | Out-Null
    Start-Sleep -Seconds 2
    Send 'savestate'; Start-Sleep -Seconds 1
    Send $(if ($Force) { 'savesuspend force' } else { 'savesuspend' })
    $press = Wait-For "the Save & Quit press" 15 { Lines $trace | Where-Object { $_ -match 'savesuspend: ' } | Select-Object -Last 1 }
    if ($press -match 'savesuspend: refused') { Write-Step 'the game has disabled Save & Quit in this room; stopping here (rerun with -Force to go past it)'; Send 'savestate'; Start-Sleep -Seconds 1; Stop-Server 'run1'; $result = if ($script:errors -eq 0) { 'PASS: native Save & Quit is disabled in this room' } else { 'FAIL' }; return }
    Start-Sleep -Seconds 2
    Send 'savestate'; Start-Sleep -Seconds 1
    Send 'saveconfirm'
    Wait-For "the confirmation" 15 { Lines $trace | Where-Object { $_ -match 'saveconfirm: ' } } | Out-Null
    $saved = Wait-For "the native save" 30 { Lines $trace | Where-Object { $_ -match 'SAVE call SaveGame' } | Select-Object -Last 1 }
    Wait-For "the title" 40 { Lines $trace | Where-Object { $_ -match 'SAVE call (ReturnTitle|ReserveReturnTitle)' } } | Out-Null
    Start-Sleep -Seconds 6
    Send 'savestate'; Start-Sleep -Seconds 2
    Copy-Item "$profile\SaveData00.sav" "$work\native.sav"
    Write-Step "kept the game's own Save & Quit save"
    Stop-Server 'run1'

    # Runs 2 and 3: a fresh start on each save, with the server's room checkpoint removed, shows what the game itself restores.
    $dump=@()
    foreach ($run in @(@{tag='run2';file='native.sav'}, @{tag='run3';file='direct.sav'})) {
        Copy-Item "$work\$($run.file)" "$profile\SaveData00.sav" -Force
        Remove-Item "$profile\NoahServer-room.txt" -ErrorAction SilentlyContinue
        Start-Server $run.tag
        $resumed = Wait-For "the restored room" 150 { Checkpoints | Select-Object -First 1 }
        Write-Step "$($run.tag) on the $($run.file -replace '\.sav','') save: restored into $([regex]::Match($resumed,'checkpoint: (\S+) saved').Groups[1].Value)"
        Send 'savewhere'
        Wait-For "the position" 15 { Lines $trace | Where-Object { $_ -match 'savewhere: ' } } | Out-Null
        if ($run.tag -eq 'run2') {
            Send "savedump direct $work\direct.sav"
            Wait-For "the direct dump" 30 { Lines $trace | Where-Object { $_ -match 'savedump: direct' } } | Out-Null
            Send "savedump native $work\native.sav"
            Wait-For "the native dump" 30 { Lines $trace | Where-Object { $_ -match 'savedump: native' } } | Out-Null
            $dump = Lines $trace | Where-Object { $_ -match 'SAVEDUMP ' }
        }
        Stop-Server $run.tag
    }
    $dump | ForEach-Object { Mask ($_ -replace "^\S+ SAVEDUMP ","") } | Set-Content "$out\save-dumps.txt"
    $d = @{}; $n = @{}
    foreach ($l in $dump) { if ($l -match 'SAVEDUMP (direct|native) ([^=]+)=(.*)$') { if ($Matches[1] -eq 'direct') { $d[$Matches[2]]=$Matches[3] } else { $n[$Matches[2]]=$Matches[3] } } }
    $keys = @($d.Keys + $n.Keys | Sort-Object -Unique)
    $diff = foreach ($k in $keys) { if ($d[$k] -cne $n[$k]) { "$k : direct=$($d[$k]) | native=$($n[$k])" } }
    $diff | ForEach-Object { Mask $_ } | Set-Content "$out\save-differences.txt"
    Write-Step "save fields: $($keys.Count); different between the direct save and Save & Quit: $(@($diff).Count)"
    $result = if ($script:errors -eq 0) { 'PASS' } else { 'FAIL' }
} finally {
    if ($p -and !$p.HasExited) { $p.Kill(); $p.WaitForExit() }
    if ($script:p -and !$script:p.HasExited) { $script:p.Kill(); $script:p.WaitForExit() }
    foreach ($path in $files.Keys) { $b="$work\$(Split-Path $path -Leaf)"; if (Test-Path $b) { Copy-Item -LiteralPath $b -Destination $path -Force } }
    $same = -not (Compare-Object $before (Get-Hashes))
    Write-Step "original saves unchanged: $same; test plugin backups restored"
    if (!$same) { $result='FAIL' }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    Write-Step "RESULT: $result (probe; read save-differences.txt and the run traces)"
}
