# v0.5.0-b saves test. For each save (early: SpacewarTest\FreshSave, just past the opening tutorial;
# p1: P1's current save), in the server's own copy (SpacewarTest\Dual\Server):
#   reference: the whole save loaded as the server's own profile (a copy; deleted afterwards).
#   seeded:    a fresh profile seeded from a read-only copy of the save, as in real use.
# Both log a world report (NoahCoop/ServerWorld.cs): story phase, which stages each step of each
# world-map dungeon offers or locks, and which story, room and boss triggers the world allows. Every
# line must be the same in both: the seed must carry all the world progress those decisions read.
# Then the seeded server crosses -Stages stage ends (the driver's "nextstage", standing in for the
# players choosing a route at the goal; option 0 each time), each must settle with a room checkpoint,
# and after a stop as in a crash it must come back in the stage and room it reached, with the same
# next route choices.
# Checks P1's real save unchanged and 0 exceptions. Evidence (logs only, no saves) in
# SpacewarTest\Evidence\v0.5.0-b-saves\<time>\. Testing only; see docs/TESTING.md.
param([ValidateSet('early', 'p1', 'both')][string]$Save = 'both', [int]$Stages = 3, [int]$SettleSeconds = 6)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$dir = Join-Path $root 'SpacewarTest\Dual\Server'
$phaseLog = "$dir\BepInEx\NoahCoop-phase.log"; $modLog = "$dir\BepInEx\LogOutput.log"; $serverLog = "$dir\BepInEx\NoahCoop-server.log"
$trace = "$dir\SpacewarTest\GameDriver\trace.log"
$real = Join-Path $env:USERPROFILE 'AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
$evidence = New-Item -ItemType Directory -Force (Join-Path $root "SpacewarTest\Evidence\v0.5.0-b-saves\$stamp")
$work = New-Item -ItemType Directory -Force "$dir\Profiles\saves-$stamp"
# If the script stops early, stop the server it started (and only that one).
trap { if ($script:p -and !$script:p.HasExited) { Stop-Process -Id $script:p.Id -Force -EA 0; "stopped server pid $($script:p.Id) after an error" | Out-Host }; break }
function Log($m) { $l = "$((Get-Date).ToUniversalTime().ToString('O')) $m"; $l | Out-Host; Add-Content "$evidence\steps.log" $l }
function Hashes($folder) { Get-ChildItem $folder -Filter *.sav | Sort Name | % { "$($_.Name) $((Get-FileHash $_.FullName).Hash)" } }
function Srv { Get-Content $serverLog -EA 0 }
function Phase { Get-Content $phaseLog -EA 0 }
function Cmd($a) { Set-Content "$dir\SpacewarTest\GameDriver\command.txt" $a -NoNewline }
function LastRoom { (Phase | ? { $_ -match '\| room\s+\|.*map:\S*->(\S+)' } | Select -Last 1) -replace '.*map:\S*->(\S+).*', '$1' }
function LastStage { $s = @(Phase | ? { $_ -match 'stage:\S*->(stg_\w+)' } | % { [regex]::Match($_, 'stage:\S*->(stg_\w+)').Groups[1].Value }); if ($s) { $s[-1] } }
function WaitFor($p, $pattern, $sec) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) {
        if ((Srv) -match $pattern) { return $true }
        if ($p.HasExited) { Log "server exited (code $($p.ExitCode))"; return $false }
        Start-Sleep -Milliseconds 1000
    }
    $false
}
function Checkpoints { @(Srv | ? { $_ -match 'Room checkpoint: (stg_\w+)/(\S+) saved' }) }

if (Get-Process LittleNoah -EA 0) { throw 'Close every copy of Little Noah first.' }
if (!(Test-Path "$dir\LittleNoah.exe")) { & (Join-Path $root 'SpacewarTest\New-ServerCopy.ps1') }
New-Item -ItemType Directory -Force "$dir\BepInEx\plugins\NoahTestDriver", "$dir\SpacewarTest\GameDriver" | Out-Null
Copy-Item "$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll" "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll" -Force
Copy-Item "$root\SpacewarTest\GameDriver\bin\Release\net6.0\NoahTestDriver.dll" "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll" -Force
$build = (Get-FileHash "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll").Hash.Substring(0, 12)
$env:SteamAppId = '1883260'; $env:SteamGameId = '1883260'
foreach ($v in 'NOAH_DUAL', 'NOAH_QA_INPUT', 'NOAH_GOD', 'NOAH_LOAD', 'NOAH_SESSION', 'NOAH_BRIDGE') { Remove-Item "env:$v" -EA 0 }
$before = Hashes $real
Log "build $build; saves: $Save; stage ends to cross: $Stages"

function Start-Server($tag, $profileDir, $seedFile) {
    foreach ($f in $phaseLog, $modLog, $serverLog, $trace, "$dir\SpacewarTest\GameDriver\command.txt") { Remove-Item $f -EA 0 }
    $a = "-batchmode -nographics -logFile `"$work\unity-$tag.log`" -noah-server `"$profileDir`""
    if ($seedFile) { $a += " -noah-seed `"$seedFile`"" }
    $p = Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -PassThru -ArgumentList $a
    Log "${tag}: server started without graphics, pid $($p.Id)$(if ($seedFile) { ', seeded' } else { ', whole save' })"; $p
}
function Stop-Server($p, $tag) {
    if (!$p.HasExited) { Stop-Process -Id $p.Id -Force; $p.WaitForExit(20000) | Out-Null }
    Start-Sleep 2
    Copy-Item $serverLog "$evidence\$tag-server.log" -EA 0; Copy-Item $modLog "$evidence\$tag-mod.log" -EA 0
    Copy-Item $phaseLog "$evidence\$tag-phase.log" -EA 0; Copy-Item $trace "$evidence\$tag-driver.log" -EA 0
}
function Report($file) { @(Get-Content $file -EA 0 | ? { $_ -match 'World report: ' } | % { $_ -replace '^\S+ ', '' }) }

$cases = @()
if ($Save -in 'early', 'both') { $cases += @{ name = 'early'; src = Join-Path $root 'SpacewarTest\FreshSave' } }
if ($Save -in 'p1', 'both') { $cases += @{ name = 'p1'; src = $real } }
$results = @()
foreach ($c in $cases) {
    $n = $c.name
    # Reference: the whole save, loaded as the server's own.
    $ref = New-Item -ItemType Directory -Force "$work\$n-whole"
    Copy-Item "$($c.src)\SaveData00.sav" $ref; Copy-Item "$($c.src)\SystemSave.sav" $ref -EA 0
    $script:p = Start-Server "$n-whole" $ref $null
    $refOk = WaitFor $script:p 'World report: phase triggers allowed|World report failed' 200
    Stop-Server $script:p "$n-whole"
    # Seeded: a fresh profile, seeded from a read-only copy of the save.
    $seed = "$work\$n-SaveData00.sav"; Copy-Item "$($c.src)\SaveData00.sav" $seed; Set-ItemProperty $seed IsReadOnly $true
    $prof = New-Item -ItemType Directory -Force "$work\$n-seeded"; Copy-Item "$root\SpacewarTest\FreshSave\*.sav" $prof
    $script:p = Start-Server "$n-seeded" $prof $seed
    $seedOk = WaitFor $script:p 'World report: phase triggers allowed|World report failed' 200
    $first = WaitFor $script:p 'Room checkpoint: ' 150
    $crossings = @()
    for ($i = 1; $i -le $Stages -and $first; $i++) {
        Start-Sleep $SettleSeconds
        $had = @(Checkpoints).Count; $from = [regex]::Match(@(Checkpoints)[-1], 'checkpoint: (stg_\w+)/').Groups[1].Value
        $routesBefore = ((Srv | ? { $_ -match '^\S+ Next routes: ' } | Select -Last 1) -replace '^\S+ Next routes: ', '')
        $last = [regex]::Match(((Srv | ? { $_ -match '^\S+ Next routes: ' } | Select -Last 1)), 'none \(stage (\d+) of (\d+) is the last\)')
        if ($last.Success) { Log "crossing ${i}: stage $($last.Groups[1].Value) of $($last.Groups[2].Value) is the last; stopping here"; break }
        $sent = Get-Date; Cmd 'nextstage 0'
        $to = $null; $t = (Get-Date).AddSeconds(120)
        while (!$to -and (Get-Date) -lt $t -and !$script:p.HasExited) {
            Start-Sleep 1
            $new = @(Checkpoints | Select -Skip $had | ? { [regex]::Match($_, 'checkpoint: (stg_\w+)/').Groups[1].Value -ne $from })
            if ($new) { $to = $new[0] }
        }
        $drv = (Get-Content $trace -EA 0 | ? { $_ -match 'nextstage: ' } | Select -Last 1) -replace '^\S+ ', ''
        $stuck = [string]((Srv | ? { $_ -match 'Play not free for' } | Select -Last 1) -replace '^\S+ ', '')
        $scenes = @(Srv | ? { $_ -match 'Story scene in .* passed' } | % { $_ -replace '^\S+ ', '' })
        $row = [ordered]@{ crossing = $i; from = $from; routesOffered = $routesBefore; driver = $drv
            reached = if ($to) { [regex]::Match($to, 'checkpoint: (\S+) saved').Groups[1].Value } else { $null }
            seconds = [math]::Round(((Get-Date) - $sent).TotalSeconds); nextRoutes = ((Srv | ? { $_ -match '^\S+ Next routes: ' } | Select -Last 1) -replace '^\S+ Next routes: ', '')
            stuck = $stuck; storyScenesSoFar = $scenes }
        $crossings += [pscustomobject]$row
        Log "crossing ${i}: $from -> $($row.reached) in $($row.seconds)s; next routes $($row.nextRoutes)"
        if (!$to) { break }
    }
    $stageBefore = LastStage; $roomBefore = LastRoom
    $routesBeforeStop = ((Srv | ? { $_ -match '^\S+ Next routes: ' } | Select -Last 1) -replace '^\S+ Next routes: ', '')
    Stop-Server $script:p "$n-seeded"
    # Restart as after a crash: must load its own save in the stage and room it reached.
    $script:p = Start-Server "$n-restart" $prof $seed
    $back = WaitFor $script:p 'Next routes at this start' 180
    Start-Sleep 4
    $stageAfter = LastStage; $roomAfter = LastRoom
    $routesAfter = ((Srv | ? { $_ -match 'Next routes at this start: ' } | Select -Last 1) -replace '^.*Next routes at this start: ', '')
    Stop-Server $script:p "$n-restart"

    $a = Report "$evidence\$n-whole-server.log"; $b = Report "$evidence\$n-seeded-server.log"
    $diff = @(Compare-Object $a $b | % { "$(if ($_.SideIndicator -eq '<=') { 'whole save only' } else { 'seeded only' }): $($_.InputObject)" })
    $story = ($b | ? { $_ -match 'story phase' } | Select -First 1)
    $results += [pscustomobject][ordered]@{
        save                  = $n
        reportWhole           = $refOk -and $a.Count -gt 0
        reportSeeded          = $seedOk -and $b.Count -gt 0
        reportLines           = "$($a.Count) whole / $($b.Count) seeded"
        story                 = $story
        sameWorldReport       = $a.Count -gt 0 -and $diff.Count -eq 0
        differences           = $diff
        stepsOffered          = @($b | ? { $_ -match 'step \d+: offers' } | % { $_ -replace '^World report: ', '' -replace '; depends on.*', '' })
        crossings             = $crossings
        crossed               = @($crossings | ? { $_.reached }).Count
        reachedLast           = [bool]((Get-Content "$evidence\$n-seeded-server.log" -EA 0) -match 'Next routes: none \(stage \d+ of \d+ is the last\)')
        storyScenes           = @(Get-Content "$evidence\$n-seeded-server.log" -EA 0 | ? { $_ -match 'Story scene in .* (passed|still open)' } | % { ($_ -replace '^\S+ ', '') -replace '; steps .*', '' })
        stagesVisited         = (@($crossings | ? { $_.reached } | % { ($_.reached -split '/')[0] }) -join ' > ')
        restartStage          = "$stageBefore -> $stageAfter"
        restartRoom           = "$roomBefore -> $roomAfter"
        sameStageAndRoom      = $back -and $stageBefore -and $stageBefore -eq $stageAfter -and $roomBefore -eq $roomAfter
        nextRoutesAfterRestart = "$routesBeforeStop -> $routesAfter"
        sameNextRoutes        = $back -and $routesBeforeStop -and $routesBeforeStop -eq $routesAfter
        exceptions            = @(Get-Content "$evidence\$n-whole-mod.log", "$evidence\$n-seeded-mod.log", "$evidence\$n-restart-mod.log" -EA 0 | ? { $_ -match 'Exception|\[Error' }).Count
    }
}
$after = Hashes $real
$realSaveUnchanged = (($before -join "`n") -eq ($after -join "`n"))
$results | ConvertTo-Json -Depth 4 | Set-Content "$evidence\summary.json"
$results | Format-List save, reportLines, story, sameWorldReport, differences, crossed, reachedLast, stagesVisited, storyScenes, restartStage, restartRoom, sameStageAndRoom, nextRoutesAfterRestart, sameNextRoutes, exceptions | Out-String -Width 250 | Out-Host
"realSaveUnchanged: $realSaveUnchanged" | Out-Host
$pass = $realSaveUnchanged -and @($results | ? { !($_.reportWhole -and $_.reportSeeded -and $_.sameWorldReport -and ($_.crossed -eq $Stages -or $_.reachedLast) -and $_.sameStageAndRoom -and $_.sameNextRoutes -and $_.exceptions -eq 0) }).Count -eq 0
"RESULT: " + $(if ($pass) { 'PASS' } else { 'FAIL' }) | Tee-Object -Append "$evidence\summary.txt"
Remove-Item -Recurse -Force $work -EA 0
if (!$pass) { exit 1 }
