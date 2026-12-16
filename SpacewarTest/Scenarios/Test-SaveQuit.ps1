# Step 02 (S25–27) probe. Compare the game's own Save & Quit with the server's direct save, on an isolated
# whole copy of P1's save, and see what the game restores from each. Run from a fresh PowerShell process
# after building both projects with SkipDeploy=true. Only the isolated server installation is used;
# original saves must stay unchanged. Save & Quit is pressed through the game's own system menu
# (driver savemenu / savesuspend / saveconfirm, isolated save audit only).
# -Case Room (default, change gear and pose in the start room, or -Rooms N rooms in), Combat (an uncleared fight room), Enemies (clear a fight room first), Chest
# (open a chest first), Boss (defeat the -Boss stage's boss first), Hurt (lower HP to -Hp and use one potion count at
# the confirmation), GiveUp (the native Give Up instead of Save & Quit).
param([ValidateSet('p1','early')][string]$Save='p1', [ValidateSet('Room','Combat','Enemies','Chest','Boss','Hurt','GiveUp')][string]$Case='Room',
      [ValidateRange(0,50)][int]$Rooms=0, [string]$Boss='stg_0203_nb_', [int]$Hp=37)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/Assert-SaveQuit.ps1"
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
function Write-Step($text) { $l="$([DateTime]::UtcNow.ToString('O')) $text"; Add-Content -LiteralPath "$out\steps.log" -Value $l; Write-Host $l }
function Send($text) { Set-Content -LiteralPath $command -Value $text -NoNewline; Write-Step "command: $($text -replace [regex]::Escape($work.FullName),'<work>')" }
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
function Mask($line) { $line -replace [regex]::Escape($env:USERPROFILE),'%USERPROFILE%' -replace [regex]::Escape($work.FullName),'<work>' }
function Start-Server($tag) {
    foreach ($path in $trace,$server,$mod,$command) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
    $script:p=Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -WindowStyle Hidden -PassThru -ArgumentList "-batchmode -nographics -noah-save-audit -logFile `"$work\$tag-game.log`" -noah-server `"$profile`""
    Write-Step "$tag server started pid $($script:p.Id)"
    Wait-For "the isolated save audit" 60 {
        if ((Lines $server) -match 'Save path verified=False') { throw 'Profile isolation failed' }
        ((Lines $server) -match ('Save path verified=True: ' + [regex]::Escape($profile.FullName + '\'))) -and
            ((Lines $trace) -match 'SAVE audit enabled')
    } | Out-Null
}
function Stop-Server($tag) {
    if ($script:p -and !$script:p.HasExited) { $script:p.Kill(); $script:p.WaitForExit() }
    if (Test-Path $trace) { Lines $trace | Where-Object { $_ -match 'SAVE|save[a-z]*: |saveobjects |nextroom: |nextstage: ' -and $_ -notmatch 'SAVEDUMP' } | ForEach-Object { Mask $_ } | Set-Content "$out\$tag-trace.log" }
    if (Test-Path $server) { Lines $server | Where-Object { $_ -match 'Room checkpoint: |Resuming|checkpoint not used|Load menu|Title|Starting dungeon|Next routes|Play not free|Closing a prompt|Story scene|In town|Save path verified=' } | ForEach-Object { Mask ($_.TrimEnd()) } | Set-Content "$out\$tag-server.log" }
    if (Test-Path $mod) { $e=@(Select-String -LiteralPath $mod -Pattern 'Exception:|\[Error\s*:'); Write-Step "$tag mod log errors: $($e.Count)"; if ($e.Count) { $e | Select-Object -First 20 | ForEach-Object { Mask $_.Line } | Set-Content "$out\$tag-errors.log"; $script:errors += $e.Count } }
    else { $script:errors++; Write-Step "$tag missing mod log" }
}
function Checkpoints {
    foreach ($line in (Lines $server)) {
        if ($line -notmatch 'Room checkpoint: stg_') { continue }
        if ($line -notmatch 'Room checkpoint: stg_\w+/\w* saved to slot \d+: True;') { throw "Invalid checkpoint: $line" }
        if ($line -match '/ saved' -and !($Case -eq 'Boss' -and $run.tag -eq 'run3')) { throw 'Empty room id' }
        $line
    }
}

$before=Get-Hashes
$script:errors=0
$env:SteamAppId='1883260'; $env:SteamGameId='1883260'; $env:NOAH_SAVE_AUDIT='1'
foreach ($key in 'NOAH_DUAL','NOAH_QA_INPUT','NOAH_GOD','NOAH_LOAD','NOAH_SESSION','NOAH_BRIDGE','NOAH_STORY_AUDIT','NOAH_BOSS_AUDIT') { Remove-Item "env:$key" -ErrorAction SilentlyContinue }
Write-Step "Evidence $stamp. Step 02 probe: $Save save, case $Case, direct server save versus the game's own Save & Quit or Give Up, then a fresh start on each save."
$result='FAIL'; $p=$null; $prior=@{}; $backups=@{}; $run=$null
try {
    foreach ($path in $trace,$server,$mod,$command) {
        if (Test-Path -LiteralPath $path) {
            $backup="$work\prior-$(Split-Path $path -Leaf)"
            Move-Item -LiteralPath $path -Destination $backup
            $prior[$path]=$backup
        }
    }
    foreach ($path in $files.Keys) {
        Copy-Item -LiteralPath $path -Destination "$work\$(Split-Path $path -Leaf)"
        $backups[$path]="$work\$(Split-Path $path -Leaf)"
        Copy-Item -LiteralPath $files[$path] -Destination $path -Force
        Write-Step "$(Split-Path $path -Leaf) $((Get-FileHash $path).Hash.Substring(0,12))"
    }
    $profile=New-Item -ItemType Directory "$work\p1"
    Copy-Item "$src\SaveData00.sav","$src\SystemSave.sav" $profile

    # Run 1: reach the room for this case, keep the server's direct save, then the game's own Save & Quit (or Give Up).
    Start-Server 'run1'
    $first = Wait-For "the first room checkpoint" 150 { Checkpoints | Select-Object -First 1 }
    $room = [regex]::Match($first,'checkpoint: (\S+) saved').Groups[1].Value
    Write-Step "arrived $room"
    function Ask($text, $pattern, $seconds=15) {
        $seen=@(Lines $trace | Where-Object { $_ -match $pattern }).Count
        Send $text
        Wait-For "the reply to $text" $seconds { $all=@(Lines $trace | Where-Object { $_ -match $pattern }); if ($all.Count -gt $seen) { $all[-1] } }
    }
    function Next-Room {
        $count=(Checkpoints).Count
        Start-Sleep -Seconds 3
        Send 'nextroom'
        $c = Wait-For "the next room checkpoint" 60 { $all=Checkpoints; if ($all.Count -gt $count) { $all[-1] } }
        $script:room = [regex]::Match($c,'checkpoint: (\S+) saved').Groups[1].Value
        Write-Step "arrived $script:room"
    }
    function Clear-Room {
        # Waves keep coming after the first group, so defeat whatever is alive every few seconds until the room clears.
        $st = Wait-For 'the room to clear' 90 {
            $s = Ask 'savestate' 'savestate: id'
            if ($s -match ' clear=True free=True') { $s } else {
                $k = Ask 'savekill all' 'savekill: \d+ defeated'
                Write-Step ([regex]::Match($k,'savekill: .*').Value)
                Ask 'saveobjects wave' 'saveobjects wave: \d+ placements' | Out-Null
                Start-Sleep -Seconds 4
            }
        }
        Write-Step 'the room is cleared'
    }
    switch ($Case) {
        'Room' { for ($i=0; $i -lt $Rooms; $i++) { Next-Room } }
        'Combat' { for ($i=0; $i -lt 10; $i++) { if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') { Write-Step 'this room is not cleared: trying Save & Quit here'; break }; Next-Room }; if ($i -ge 10) { throw 'No uncleared fight room' } }
        'Enemies' {
            for ($i=0; $i -lt 10; $i++) { if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') { break }; Next-Room }
            if ($i -ge 10) { throw 'No uncleared fight room' }
            Ask 'saveobjects fight' 'saveobjects fight: \d+ placements' | Out-Null
            Clear-Room
        }
        'Chest' {
            $opened=$false
            for ($i=0; $i -lt 14 -and !$opened; $i++) {
                if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') { Clear-Room; Start-Sleep -Seconds 3 }
                $c = Ask 'savechest' 'savechest: '
                if ($c -match 'OnAction -> False' -and $c -notmatch 'no closed chest') { Write-Step ($c -replace '^.*savechest: ','not opened from the door: '); Ask 'savechest near' 'savechest: moved' | Out-Null; Start-Sleep -Seconds 2; $c = Ask 'savechest' 'savechest: [A-Z]'; Write-Step ($c -replace '^.*savechest: ','next to it: ') }
                if ($c -match '(OnAction|Activate) -> True') {
                    $opened=$true; Write-Step ($c -replace '^.*savechest: ','interaction accepted: ')
                    Start-Sleep -Seconds 4
                    Ask 'saveobjects chest' 'saveobjects chest: \d+ placements' | Out-Null
                    if (!((Lines $trace | Where-Object { $_ -match 'saveobjects chest: Tresure' }) -match 'get=True|activated=True')) {
                        $c = Ask 'savechest event' 'savechest: .*anim events'; Write-Step ($c -replace '^.*savechest: ','') }
                } else { Next-Room }
            }
            if (!$opened) { throw 'no closed chest found' }
            Start-Sleep -Seconds 8
        }
        'Boss' {
            for ($i=0; $i -lt 16 -and $room -notlike "$Boss*"; $i++) {
                $count=(Checkpoints).Count
                Start-Sleep -Seconds 3
                Send 'nextstage 0'
                $c = Wait-For "the next stage checkpoint" 130 { $all=Checkpoints; if ($all.Count -gt $count) { $all[-1] } }
                $room = [regex]::Match($c,'checkpoint: (\S+) saved').Groups[1].Value
                Write-Step "arrived $room"
            }
            if ($room -notlike "$Boss*") { throw 'boss stage not reached' }
            Start-Sleep -Seconds 8
            Ask 'saveobjects boss' 'saveobjects boss: \d+ placements' | Out-Null
            $k = Ask 'savekill boss' 'savekill: \d+ defeated'
            Write-Step ($k -replace '^\S+ ','')
            if ($k -notmatch 'savekill: 1 defeated') { throw 'expected one boss' }
            Wait-For 'the boss room to clear after its scene' 90 { Start-Sleep -Seconds 2; $s = Ask 'savestate' 'savestate: id'; if ($s -match 'state=Main .* clear=True free=True') { $s } } | Out-Null
            Write-Step 'the boss room is cleared'
            Start-Sleep -Seconds 5
        }
        'Hurt' { }
        'GiveUp' { }
    }
    Start-Sleep -Seconds 3
    Copy-Item "$profile\SaveData00.sav" "$work\direct.sav"
    Copy-Item "$profile\NoahServer-room.txt" "$work\direct-room.txt"
    Write-Step "kept the server's direct save of this room"
    if ($Case -eq 'Room') {
        Ask 'savewhere' 'savewhere: state=' | Out-Null
        Ask 'savefixture' 'savefixture: added ' | Out-Null
        Start-Sleep -Seconds 2
        if ((Ask 'savestate' 'savestate: id') -notmatch 'state=Main .*clear=True free=True') {
            throw 'Fixture requires a cleared room in free play'
        }
    }
    Ask 'saveobjects before' 'saveobjects before: \d+ placements' | Out-Null
    Ask 'savewhere' 'savewhere: state=' | Out-Null
    Ask 'savemenu' 'savemenu: ' | Out-Null
    Start-Sleep -Seconds 2
    Send 'savestate'; Start-Sleep -Seconds 1
    if ($Case -eq 'GiveUp') {
        $press = Ask 'savegiveup' 'savegiveup: '
        if ($press -notmatch 'savegiveup: pressed') { throw "Give Up not pressed: $press" }
    } else {
        $press = Ask 'savesuspend' 'savesuspend: '
        if ($Case -eq 'Combat' -and $press -match 'savesuspend: refused') {
            Write-Step 'the game has disabled Save & Quit in this room'
            Send 'savestate'; Start-Sleep -Seconds 1; Stop-Server 'run1'; $result='COLLECTED'; return
        }
        if ($Case -eq 'Combat' -or $press -notmatch 'savesuspend: pressed') { throw "Unexpected suspension response: $press" }
    }
    Start-Sleep -Seconds 2
    Send 'savestate'; Start-Sleep -Seconds 1
    $saves=@(Lines $trace | Where-Object { $_ -match 'SAVE call SaveGame\(slot \d+\) ' }).Count
    Ask $(if ($Case -eq 'Hurt') { "saveconfirm hurt $Hp" } else { 'saveconfirm' }) 'saveconfirm: confirmed' | Out-Null
    Wait-For "the native save" 40 { if (@(Lines $trace | Where-Object { $_ -match 'SAVE call SaveGame\(slot \d+\) ' }).Count -gt $saves) { $true } } | Out-Null
    if ($Case -eq 'GiveUp') {
        # Give Up leaves the run; record where the game goes and every save it makes on the way.
        Start-Sleep -Seconds 30
    } else {
        Wait-For "the title" 40 { Lines $trace | Where-Object { $_ -match 'SAVE call (ReturnTitle|ReserveReturnTitle)' } } | Out-Null
        Start-Sleep -Seconds 6
    }
    Send 'savestate'; Start-Sleep -Seconds 2
    Copy-Item "$profile\SaveData00.sav" "$work\native.sav"
    Write-Step "kept the game's own $(if ($Case -eq 'GiveUp') { 'Give Up' } else { 'Save & Quit' }) save"
    Stop-Server 'run1'

    # Runs 2 and 3: a fresh start on each save, with the server's room checkpoint removed, shows what the game itself restores.
    $dump=@()
    foreach ($run in @(@{tag='run2';file='native.sav'}, @{tag='run3';file='direct.sav'})) {
        Copy-Item "$work\$($run.file)" "$profile\SaveData00.sav" -Force
        $roomFile=Join-Path $profile.FullName 'NoahServer-room.txt'
        if (Test-Path -LiteralPath $roomFile) { Remove-Item -LiteralPath $roomFile -Force }
        Start-Server $run.tag
        if ($Case -eq 'GiveUp' -and $run.tag -eq 'run2') {
            # A Give Up save may not lead back into a room: record where the game waits instead.
            $deadline=(Get-Date).AddSeconds(60); $resumed=$null
            while (!$resumed -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1; $resumed = Checkpoints | Select-Object -First 1 }
            if (!$resumed) {
                Send 'savestate'; Start-Sleep -Seconds 2
                $menus = (Lines $trace | Where-Object { $_ -match 'savestate: open menu ' } | ForEach-Object { ($_ -split 'open menu ')[1] }) -join ', '
                $waiting = Lines $server | Where-Object { $_ -match 'Waiting at' } | Select-Object -Last 1
                Write-Step "run2 on the Give Up save: no room after 60 s; open menus: $menus; $([regex]::Match($waiting,'game .*').Value)"
                $resumed = 'checkpoint: (none) saved'
            }
        } else { $resumed = Wait-For "the restored room" 150 { Checkpoints | Select-Object -First 1 } }
        Write-Step "$($run.tag) on the $($run.file -replace '\.sav','') save: restored into $([regex]::Match($resumed,'checkpoint: (\S+) saved').Groups[1].Value)"
        Send 'savewhere'
        Wait-For "the position" 15 { Lines $trace | Where-Object { $_ -match 'savewhere: ' } } | Out-Null
        Start-Sleep -Seconds 4
        Send "saveobjects $($run.tag)"
        Wait-For "the room contents" 15 { Lines $trace | Where-Object { $_ -match "saveobjects $($run.tag): \d+ placements" } } | Out-Null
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
    $result='COLLECTED'
} finally {
    if ($script:p -and !$script:p.HasExited) {
        try { Stop-Server 'failed' } catch { $script:errors++; Write-Warning $_ }
    }
    foreach ($path in $backups.Keys) {
        try {
            Copy-Item -LiteralPath $backups[$path] -Destination $path -Force
            if ((Get-FileHash -LiteralPath $path).Hash -ne (Get-FileHash -LiteralPath $backups[$path]).Hash) {
                throw "Plugin restore failed for $path"
            }
        } catch { $script:errors++; Write-Warning $_ }
    }
    foreach ($path in $prior.Keys) {
        try { Move-Item -LiteralPath $prior[$path] -Destination $path -Force }
        catch { $script:errors++; Write-Warning $_ }
    }
    $same = -not (Compare-Object $before (Get-Hashes))
    Write-Step "original saves unchanged: $same; mod or cleanup errors: $script:errors"
    foreach ($file in 'p1\SaveData00.sav','p1\SystemSave.sav','native.sav','direct.sav') {
        $temporary=Join-Path $work.FullName $file
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
    if (!$same -or $script:errors) { Write-Step 'RESULT: FAIL'; throw 'Source saves changed, mod logs missing/dirty, or sandbox cleanup failed' }
    if ($result -eq 'COLLECTED') {
        try {
            $result=Assert-SaveQuit -Evidence $out.FullName -Case $Case -RequireSnapshot
        } catch {
            Write-Step "RESULT: FAIL ($($_.Exception.Message))"
            throw
        }
    }
    Write-Step "RESULT: $result"
    if ($result -eq 'RECOVERY_DEFECT') { throw "Native evidence verified but server recovery failed for $Case. See $out" }
}
