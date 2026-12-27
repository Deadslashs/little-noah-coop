# v0.5.2-b step 05, the probe before the mod: does an attack started by hand hurt Noah, fly and finish while the enemy's
# own game thinks and acts for it no more? One game alone. The enemies attack a standing Noah by themselves first (that
# gives each one's skill), then both of the enemy controller's routines are held and each skill is started again with the
# game's own BattleSkill.RunSkill, the way a player's game will start the server's choice.
# The fight room has both kinds of its own (rats and ChrGag0, which shoots), placed by the game. Noah is healed and put
# beside an enemy before the natural phase and before every replay, at the next of a few distances if the one before gave
# no hit (a shot can end in a wall). Only the replayed enemy's own hits count (Probe-EnemyReplayVerdicts.ps1); a
# shooter's must be a bullet's.
param([string]$BuildDirectory, [int]$Seed = 796719460, [string]$Room = 'ma_0101_C_03_01',
    # -Hands <minutes> (usual: 12, at most 20): no script after the fight room; the game stays open for commands sent with
    # Step-Hands.ps1, until SpacewarTest\runs\hands-stop appears or the time is up. Its evidence is an exploration.
    [ValidateRange(0, 20)][int]$Hands = 0,
    # -Rhythm: a measurement, no pass or fail. Noah stands beside the shooter for 3 minutes, put there and healed every
    # 6 s as P1 is in case h's rhythm part (NOAH_AI_PARTS=rhythm), and the pauses between the shooter's attacks are listed.
    [switch]$Rhythm)
if (!$env:NOAH_HIDDEN_DESKTOP -and $env:NOAH_WINDOWS_ON_SCREEN -ne '1') { throw 'Start this through Run-Hidden.ps1 (no window on the screen), or set NOAH_WINDOWS_ON_SCREEN=1 when the user agreed to windows' }
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
. "$PSScriptRoot\CombatTools.ps1"
. "$PSScriptRoot\Assert-CombatTrace.ps1"
. "$PSScriptRoot\Probe-EnemyReplayVerdicts.ps1"

$ctx = New-ServerTestContext -Step '05' -Scenario 'EnemyReplay-solo' -EvidenceCategory 'v0.5.2-b-replay' -Decisions @('D7') -WorkPrefix 'combat' -SkipServerCopy
$root = $ctx.Root
$game = Join-Path $root 'SpacewarTest\Dual\Host'
$driver = Join-Path $game 'SpacewarTest\GameDriver'
$trace = Join-Path $driver 'trace.log'
$optIn = Join-Path $driver 'combat-dev.txt'
$session = [guid]::NewGuid().ToString('N')
$saves = Join-Path $game "TestSaves\$session"
$pictures = Join-Path $root "SpacewarTest\runs\replay-$(Split-Path $ctx.EvidenceDir -Leaf)"   # git-ignored: they show the game's artwork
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
function Lines([int]$from) { @(Record '.' | Select-Object -Skip $from | ForEach-Object { [string]$_ }) }
function Enemies {
    [void](Dev 'ai list')
    $n = [int]([regex]::Match(@(Traced '^dev: done ai list ')[-1], '\d+$').Value)
    @(Traced '^dev: ai enemy ' | Select-Object -Last $n)
}
function Kind([string]$chara) { @(Enemies | Where-Object { $_ -match " chara=${chara}_E " } | ForEach-Object { if ($_ -match 'ai enemy (?:camera=\S+ )?h=(\S+) ') { $Matches[1] } }) }
# Noah beside this enemy (dx to one side, the other if a doorway is there), standing and on camera before going on.
function Put-Near([string]$h, [double]$dx) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $r = Dev "ai near $h $($dx.ToString($inv))"
    if ($r -match 'doorway') { $r = Dev "ai near $h $((-$dx).ToString($inv))" }
    if ($r -notmatch '^dev: done') { throw "Noah could not be put beside ${h}: $r" }
    $script:stood = ''

    [void](Wait-For 'Noah to stand' 10 { $y = (Value (Ask 'combat address' '^combat: address') 'noah'); if ($y -eq $script:stood) { return $true }; $script:stood = $y; Start-Sleep -Milliseconds 300 })
    In-View "beside $h"
}
function Heal { [void](Dev 'ai heal') }
# Watch these enemies until one has started an attack and one has hit Noah (a shooter's with a bullet). Beside the next
# of them, at the next distance, every 8 s until then.
function Natural([string]$what, [string[]]$who, [double[]]$dx, [switch]$Bullet) {
    Heal; $from = @(Record '.').Count
    $n = 0; Put-Near $who[0] $dx[0]
    $since = Get-Date; $again = Get-Date
    while ($true) {
        Start-Sleep 1
        $v = Get-NaturalVerdict (Lines $from) $who -Bullet:$Bullet
        if ($v.Ok) { break }
        if (!$v.Starts -and ((Get-Date) - $since).TotalSeconds -ge 20) { throw "${what}: no attack within 20 s beside an enemy. $(@(Enemies) -join ' | ') | $(Ask 'combat address' '^combat: address')" }
        if (((Get-Date) - $since).TotalSeconds -ge 50) { break }
        if (((Get-Date) - $again).TotalSeconds -ge 8) { $n++; Heal; Put-Near $who[$n % $who.Count] $dx[$n % $dx.Count]; $again = Get-Date }
    }
    foreach ($l in @(Lines $from | Where-Object { $_ -match ' event=(ai-action|hit) ' } | Select-Object -Last 8)) { Step "$what $($l -replace '^.*? role=\S+ ')" }
    Check "${what}: attacks by themselves started and hit Noah first" $v.Ok "$($v.Starts) attack starts, $($v.Hits) hits$(if ($Bullet) { ' by bullet' })"
    return $v.Ok
}
# Hold both routines, then start each of these enemies' last attack by hand.
function Replays([string]$what, [string[]]$who, [bool]$natural, [double[]]$dx, [switch]$Bullet) {
    Send 'dev ai hold on'; Start-Sleep 6
    $from = @(Record '.').Count; Start-Sleep 5
    $held = Get-HeldVerdict (Lines $from) $natural
    Check "${what}: held 5 s, nothing decides, starts or hits" $held.Ok "natural=$($held.Natural) counted=$($held.Counted) decided=$($held.Decided) hits=$($held.Hits) burn ticks=$($held.Burns)"
    $results = [ordered]@{}
    $seen = @{}; foreach ($l in (Enemies)) { if ($l -match 'ai enemy (?:camera=\S+ )?h=(\S+) .* seen=(\S+) ' -and $Matches[2] -ne '-' -and $who -contains $Matches[1]) { $seen[$Matches[1]] = $Matches[2] } }
    foreach ($h in @($seen.Keys | Select-Object -First 2)) {
        foreach ($try in 1..$dx.Count) {
            Heal; Put-Near $h $dx[$try - 1]
            $from = @(Record '.').Count
            $r = Dev "ai replay $h"
            if ($r -notmatch 'ran=1') { Step "replay of $h did not run"; Start-Sleep 2; continue }
            Start-Sleep 6
            $new = Lines $from
            $v = Get-ReplayVerdict $new $h -Bullet:$Bullet
            foreach ($l in @($new | Where-Object { $_ -match ' event=(ai-replay|hit|ai-action) ' })) { Step "replay $($l -replace '^.*? role=\S+ ')" }
            $results["$h try $try"] = [ordered]@{ skill = $seen[$h]; hits = $v.Hits; others = $v.Others; started = $v.Started; ended = $v.Ended }
            Step "replay of $h ($($seen[$h])), try ${try}: its own hits on Noah $($v.Hits), others $($v.Others), skill ended $($v.Ended)"
            if ($v.Hits) { break }
        }
    }
    $script:observed["replays-$what"] = $results
    Check "${what}: a replayed attack of a held enemy hurts Noah$(if ($Bullet) { ' with its bullet' })" ([bool]@($results.Values | Where-Object { $_.hits -gt 0 }).Count) "$(@($results.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value.skill) hits=$($_.Value.hits) ended=$($_.Value.ended)" }) -join '; ')"
    Check "${what}: every replayed skill ran to its end" ($results.Count -gt 0 -and !@($results.Values | Where-Object { !$_.ended }).Count) "$($results.Count) replays"
    Send 'dev ai hold off'; Start-Sleep 1
}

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

    Send 'combat track on'; Start-Sleep 1
    [void](Ask "tryentry $Seed" '^tryentry: ')
    [void](Wait-For 'the run' 90 { if ((Here) -match '^stg_') { $true }; Start-Sleep 1 })
    Wait-Free
    Set-Content -LiteralPath $optIn ''
    if ((Dev 'ai on') -notmatch '^dev: done') { throw 'the recorder did not start' }
    $start = Here; [void](Dev "room $Room")
    [void](Wait-For 'the fight room' 60 { if ((Here) -ne $start) { $true }; Start-Sleep 1 })
    $fight = Here; Wait-Free
    $at = " at=$([regex]::Escape($fight)) "
    [void](Wait-For 'an enemy' 30 { if (@(Record " event=spawn$at.*side=enemy ").Count) { $true } })
    Start-Sleep 2
    if ($Hands) {
        $stop = Join-Path $root 'SpacewarTest\runs\hands-stop'
        if (Test-Path -LiteralPath $stop) { Remove-Item -LiteralPath $stop -Force }
        . "$PSScriptRoot\RunGuard.ps1"
        $global:NoahGuardAlive = @($process.Id); $global:NoahGuardHangs = @(Join-Path $game 'BepInEx\NoahCoop-hang.log')
        Step "open for hands for $Hands min"
        $end = (Get-Date).AddMinutes($Hands)
        while (!(Test-Path -LiteralPath $stop) -and !$process.HasExited -and (Get-Date) -lt $end) { & $global:NoahGuard; Start-Sleep 1 }
        Step "hands: closing (stop file $(Test-Path -LiteralPath $stop), game exited $($process.HasExited))"
        if (Test-Path -LiteralPath $stop) { Remove-Item -LiteralPath $stop -Force }
        $outcome = 'EXPLORATION'
    } elseif ($Rhythm) {
        . "$PSScriptRoot\RunGuard.ps1"
        $global:NoahGuardAlive = @($process.Id); $global:NoahGuardHangs = @(Join-Path $game 'BepInEx\NoahCoop-hang.log')
        $shooter = @(Kind 'ChrGag0')[0]
        if (!$shooter) { throw 'the room has no shooter' }
        $from = @(Record '.').Count; $start = Get-Date
        foreach ($i in 1..30) {
            & $global:NoahGuard; Heal
            foreach ($dx in '1', '-1', '1.6', '-1.6', '0.6', '-0.6') { if ((Dev "ai near $shooter $dx") -match '^dev: done') { break } }
            $left = ($start.AddSeconds(6 * $i) - (Get-Date)).TotalMilliseconds; if ($left -gt 0) { Start-Sleep -Milliseconds $left }
        }
        $new = @(Lines $from)
        $field = { param($line, $name) [regex]::Match($line, "(^| )$name=(\S*)").Groups[2].Value }
        $now = @{}; $ended = @{}; $pauses = @(); $starts = 0; $first = $null; $last = $null
        foreach ($line in $new) {
            if ($line -notmatch ' event=(ai-action|ai-enemy|ai-second) ') { continue }
            $u = [long](& $field $line 'utc'); if (!$first) { $first = @($u, [long](& $field $line 'frame')) }; $last = @($u, [long](& $field $line 'frame'))
            $gen = & $field $line 'gen'; $event = & $field $line 'event'
            if ($event -ceq 'ai-enemy') { if ((& $field $line 'reaction') -eq '1') { $ended.Remove($gen) }; continue }
            if ($event -cne 'ai-action') { continue }
            $skill = & $field $line 'skill'; $was = "$($now[$gen])"; $now[$gen] = $skill
            if ("$skill $(& $field $line 'wasskill')" -notmatch 'en_Gag0') { continue }
            if ($skill -eq '-') { $ended[$gen] = $u }
            elseif ($skill -cne $was) { $starts++; if ($ended.ContainsKey($gen)) { $pauses += $u - $ended[$gen]; $ended.Remove($gen) } }
        }
        $sorted = @($pauses | Sort-Object); $seconds = ($last[0] - $first[0]) / 1000
        $observed.rhythm = [ordered]@{ fps = [Math]::Round(($last[1] - $first[1]) / $seconds); seconds = [Math]::Round($seconds); pauses = $sorted.Count
            middle = if ($sorted.Count) { $sorted[[int][Math]::Floor($sorted.Count / 2)] }; mean = if ($sorted.Count) { [Math]::Round(($sorted | Measure-Object -Average).Average) }
            shortest = if ($sorted.Count) { $sorted[0] }; perMinute = [Math]::Round($starts * 60 / $seconds, 1); all = $sorted -join ' ' }
        Step "solo shooter, $($observed.rhythm.fps) fps over $($observed.rhythm.seconds) s: $($observed.rhythm.pauses) pauses, middle $($observed.rhythm.middle) ms, mean $($observed.rhythm.mean) ms, shortest $($observed.rhythm.shortest) ms, $($observed.rhythm.perMinute) attacks a minute; all $($observed.rhythm.all)"
        $outcome = 'EXPLORATION'
    } else {
    $rats = @(Kind 'ChrRat0'); $shooters = @(Kind 'ChrGag0')
    if (!$rats.Count -or !$shooters.Count) { throw "the room has $($rats.Count) rats and $($shooters.Count) shooters" }
    $natural = Natural 'rat' $rats @(1.0, -1.0)
    Replays 'rat' $rats $natural @(1.0, -1.0, 0.8)
    # ---- The shooter, apart: what fails here does not undo the rat's result ----
    try {
        $natural = Natural 'shooter' $shooters @(2.0, -2.0, 4.0, -4.0) -Bullet
        Replays 'shooter' $shooters $natural @(2.0, -2.0, 4.0, -4.0) -Bullet
    } catch {
        Check 'shooter: the check ran through' $false $_.Exception.Message
        Send 'dev ai hold off'; Start-Sleep 1
    }
    Picture 'replay-end'
    $outcome = if ($failures.Count) { 'FAIL' } else { 'VERIFIED' }
    }
    Send 'combat track off'; Start-Sleep 1
    Copy-Item -LiteralPath (Join-Path $driver 'combat.log') (Join-Path $ctx.EvidenceDir 'combat.log')
    Remove-Item -LiteralPath $optIn -ErrorAction SilentlyContinue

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
    if ($errors.Count -or $driverErrors.Count) { [void]$failures.Add("Errors in the logs: $(@($errors + $driverErrors)[0])"); if (!$Hands) { $outcome = 'FAIL' } }
    try {
        foreach ($f in $optIn, (Join-Path $driver 'command.txt')) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
        if (Test-Path -LiteralPath $saves) { Remove-Item -LiteralPath $saves -Recurse -Force }
    } catch { Step "cleanup: $($_.Exception.Message)"; $ctx.CleanupErrors++ }
    $observed.checks = $checks
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'isolated' -SourceSave 'FreshSave copy in an isolated profile' `
        -Expectations @('An attack started by hand hurts Noah and runs to its end while the controller thinks and acts for no enemy.') `
        -Observed $observed -Failures ($failures.ToArray()) -SummaryObject $observed `
        -CoverageGaps @('The run and the fight room are reached by test commands. Noah is warped beside each enemy and only stands.')
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
