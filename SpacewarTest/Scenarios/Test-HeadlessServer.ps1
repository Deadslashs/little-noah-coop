# v0.5.0-b headless server test. Runs the server from its own game copy (SpacewarTest\Dual\Server,
# built by New-ServerCopy.ps1, Unity audio disabled) through the shared Step 03 harness:
#   run 1: fresh profile seeded with P1's world data only -> town -> first dungeon, with no test
#          commands; then one room change (the driver's "nextroom", standing in for a player
#          leading the room change); stopped as in a crash.
#   run 2: same command line (seed given again, must be ignored); must load its own save in the
#          room it reached.
# -Tour: after the first room change, visit every other room of the stage; each must settle.
# Checks: no audio session and no Windows audio libraries in the server process, original saves
# unchanged, P1's personal data not copied, 0 exceptions, validated evidence.json.
param([int]$SettleSeconds = 12, [switch]$NoSeed, [switch]$Tour, [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
if (-not ('AudioSessions' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'AudioSessions.cs')
}

$ctx = New-ServerTestContext -Step '03' -Scenario ($(if ($Tour) { 'HeadlessServer-Tour' } else { 'HeadlessServer' })) `
    -EvidenceCategory 'v0.5.0-b-server' `
    -Decisions @('S04', 'S06', 'S10', 'S18', 'S28') `
    -WorkPrefix 'headless' `
    -BuildDirectory $BuildDirectory

$script:audio = New-Object System.Collections.ArrayList
$script:modules = New-Object 'System.Collections.Generic.HashSet[string]'
function Watch-Audio($procRecord) {
    if ($null -eq $procRecord -or $null -eq $procRecord.Process) { return }
    $pidVal = $procRecord.Process.Id
    foreach ($s in [AudioSessions]::List()) {
        if ($s -match "pid=$pidVal ") { [void]$script:audio.Add("$((Get-Date).ToString('HH:mm:ss')) $s") }
    }
    try {
        foreach ($m in (Get-Process -Id $pidVal -ErrorAction SilentlyContinue).Modules) {
            if ($m.ModuleName -match '^(MMDevApi|AUDIOSES|dsound|XAudio|AudioEng)') {
                [void]$script:modules.Add($m.ModuleName)
            }
        }
    } catch { }
}
function PhaseLines { Read-ServerLogLines -Path $ctx.Paths.Phase }
function ModLines   { Read-ServerLogLines -Path $ctx.Paths.Mod }
function SrvLines   { Read-ServerLogLines -Path $ctx.Paths.Server }
function LastRoom {
    $line = PhaseLines | Where-Object { $_ -match '\| room\s+\|.*map:\S*->(\S+)' } | Select-Object -Last 1
    if ($line) { return ($line -replace '.*map:\S*->(\S+).*', '$1') }
    return $null
}
function LastStage {
    $s = @(PhaseLines | Where-Object { $_ -match 'stage:\S*->(stg_\w+)' } | ForEach-Object { [regex]::Match($_, 'stage:\S*->(stg_\w+)').Groups[1].Value })
    if ($s.Count -gt 0) { return $s[-1] }
    return $null
}
function Wait-Match($rec, [scriptblock]$source, [string]$pattern, [int]$sec) {
    try {
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description $pattern -Seconds $sec -PollMilliseconds 1200 -OnPoll { Watch-Audio $rec } -Condition {
            if (((& $source) | Select-Object -Last 300) -match $pattern) { return $true }
            return $null
        })
        return $true
    } catch {
        Write-ServerStep -Context $ctx -Message "wait failed ($pattern): $($_.Exception.Message)"
        return $false
    }
}

$outcome = 'FAIL'
$summaryObj = $null
$failures = New-Object System.Collections.ArrayList
$gaps = @('Uses S10 unattended developer dungeon entry; normal hosting town wait is covered in Step 08.')

try {
    $serverProfile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'profile') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $serverProfile -Force
    $seedFile = $null
    if (!$NoSeed) {
        $seedFile = Join-Path $ctx.WorkDir 'P1-SaveData00.sav'
        Copy-Item -LiteralPath (Join-Path $ctx.RealSaves 'SaveData00.sav') -Destination $seedFile -Force
        Set-ItemProperty -LiteralPath $seedFile -Name IsReadOnly -Value $true
    }
    Write-ServerStep -Context $ctx -Message "profile ready; seed=$(!$NoSeed); real saves=$($ctx.BeforeSaves.realSaveCount); early saves=$($ctx.BeforeSaves.earlySaveCount)"

    function SaveTimes { Get-ChildItem -LiteralPath $serverProfile -Filter 'SaveData*.sav' | ForEach-Object { $_.LastWriteTimeUtc } | Sort-Object | Select-Object -Last 1 }

    # Run 1
    $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $serverProfile -SeedFile $seedFile -UnityLogPath (Join-Path $ctx.EvidenceDir 'unity-run1.log')
    $audioOff = Wait-Match $run1 ${function:SrvLines} 'Unity audio disabled: True' 60
    $steamOn = Wait-Match $run1 ${function:SrvLines} 'Steam: logged on anonymously|Steam: game server (init failed|could not start)|no anonymous login' 100
    $steamLine = (SrvLines | Where-Object { $_ -match 'Steam:' } | ForEach-Object { $_ -replace '^\S+ ', '' }) -join ' / '
    $steamOk = ($steamLine -match 'logged on anonymously') -and ($steamLine -match 'account type 4 \(4 = anonymous') -and ($steamLine -match 'differs from the game.s player login: True')
    Write-ServerStep -Context $ctx -Message "steam: $steamLine"

    $town = Wait-Match $run1 ${function:SrvLines} 'In town' 150
    Write-ServerStep -Context $ctx -Message "run 1 in town: $town $((SrvLines | Where-Object { $_ -match 'In town' } | Select-Object -First 1))"

    $seededLine = ''
    if (!$NoSeed) {
        [void](Wait-Match $run1 ${function:SrvLines} 'Seeded from|Personal data' 30)
        [void](Wait-Match $run1 ${function:ModLines} 'Personal data|Seeding from P1.*failed' 10)
        $seededLine = (@(SrvLines | Where-Object { $_ -match 'Seed|Personal' } | ForEach-Object { $_ -replace '^\S+ ', '' }) + @(ModLines | Where-Object { $_ -match 'Seeding from P1.*failed' })) -join ' / '
    }
    Write-ServerStep -Context $ctx -Message "seed: $seededLine"

    $inRun = (Wait-Match $run1 ${function:PhaseLines} 'EnterDungeon' 60) -and (Wait-Match $run1 ${function:PhaseLines} 'map:\S*->ma_' 120)
    Start-Sleep -Seconds $SettleSeconds
    Watch-Audio $run1
    $stage1 = LastStage
    $room1 = LastRoom
    Write-ServerStep -Context $ctx -Message "run 1 in dungeon without test commands: $inRun stage=$stage1 room=$room1"

    $saveBefore = SaveTimes
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $moved = $false
    $t = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $t -and !$moved) {
        Watch-Audio $run1
        Start-Sleep -Milliseconds 1500
        $rNow = LastRoom
        $moved = [bool]($rNow -and ($rNow -ne $room1))
    }
    Start-Sleep -Seconds $SettleSeconds
    Watch-Audio $run1
    $room2 = LastRoom
    $stage2 = LastStage
    $t = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $t -and (SaveTimes) -le $saveBefore) {
        Watch-Audio $run1
        Start-Sleep -Milliseconds 1500
    }
    $savedAfterMove = ((SaveTimes) -gt $saveBefore)
    Write-ServerStep -Context $ctx -Message "room change: $moved -> $stage2/$room2; save written after it: $savedAfterMove"

    $tourLog = @()
    if ($Tour -and $moved) {
        function LastJump { Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'nextroom: \S+ -> (\S+) \((\d+)/(\d+)\)' } | Select-Object -Last 1 }
        $count = [int][regex]::Match((LastJump), '/(\d+)\)').Groups[1].Value
        Write-ServerStep -Context $ctx -Message "tour: $count rooms in this stage"
        for ($i = 2; $i -le ($count - 1) -and !$run1.Process.HasExited; $i++) {
            $jumps = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'nextroom: ' }).Count
            $checkpoints = @(SrvLines | Where-Object { $_ -match 'Room checkpoint:' }).Count
            Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
            $target = $null
            $settled = $false
            $t = (Get-Date).AddSeconds(60)
            while ((Get-Date) -lt $t -and !$settled -and !$run1.Process.HasExited) {
                Watch-Audio $run1
                Start-Sleep -Milliseconds 1500
                if (!$target -and @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'nextroom: ' }).Count -gt $jumps) {
                    $target = [regex]::Match((LastJump), '-> (\S+) ').Groups[1].Value
                }
                if ($target) {
                    $settled = @(SrvLines | Where-Object { $_ -match 'Room checkpoint:' } | Select-Object -Skip $checkpoints | Where-Object { $_ -match "/$target saved" }).Count -gt 0
                }
            }
            $tourLog += [pscustomobject]@{ room = $target; settled = $settled }
            Write-ServerStep -Context $ctx -Message "tour ${i}/$($count - 1): $target settled=$settled"
        }
        Start-Sleep -Seconds 3
        $room2 = LastRoom
        $stage2 = LastStage
    }
    $prompts = @(SrvLines | Where-Object { $_ -match 'Closing a prompt|menu the server does not know' } | ForEach-Object { $_ -replace '^\S+ ', '' })
    $marker = Test-Path -LiteralPath (Join-Path $serverProfile 'NoahServer.txt') -PathType Leaf
    Watch-Audio $run1
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 `
        -ServerLogName 'server-run1.log' -ModLogName 'mod-run1.log' -PhaseLogName 'phase-run1.log' -TraceLogName 'driver-run1.log'
    Write-ServerStep -Context $ctx -Message 'run 1 stopped (process ended, as in a crash)' -RecordAction

    # Run 2: same command line; must load its own save, not seed again
    $run2 = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $serverProfile -SeedFile $seedFile -UnityLogPath (Join-Path $ctx.EvidenceDir 'unity-run2.log')
    $back = Wait-Match $run2 ${function:PhaseLines} 'map:\S*->ma_' 150
    Start-Sleep -Seconds $SettleSeconds
    Watch-Audio $run2
    $stage3 = LastStage
    $room3 = LastRoom
    $reseeded = [bool](SrvLines | Where-Object { $_ -match 'Seeded from|Seed: reading' })
    Write-ServerStep -Context $ctx -Message "run 2 back in play: $back stage=$stage3 room=$room3; seeded again: $reseeded"
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run2 `
        -ServerLogName 'server-run2.log' -ModLogName 'mod-run2.log' -PhaseLogName 'phase-run2.log' -TraceLogName 'driver-run2.log'

    $s1 = @(Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'server-run1.log') | ForEach-Object { $_ -replace '^\S+ ', '' })
    $s2 = @(Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'server-run2.log') | ForEach-Object { $_ -replace '^\S+ ', '' })
    $chosen = ($s1 | Where-Object { $_ -match '^Dungeon chosen: ' } | Select-Object -Last 1)
    $routes1 = ($s1 | Where-Object { $_ -match '^Next routes: ' } | Select-Object -Last 1) -replace '^Next routes: '
    $routes2 = ($s2 | Where-Object { $_ -match '^Next routes at this start: ' } | Select-Object -First 1) -replace '^Next routes at this start: '
    $noah = @($s1 | Where-Object { $_ -match '^Server Noah' } | Select-Object -First 1) + @($s1 | Where-Object { $_ -match '^Server Noah: ' } | Select-Object -Last 1) + @($s2 | Where-Object { $_ -match '^Server Noah: ' } | Select-Object -Last 1)

    $afterSnap = Get-SourceSaveSnapshot -RealDir $ctx.RealSaves -EarlyDir $ctx.EarlySaves
    $savesUnchanged = (Compare-SourceSaveSnapshot -Before $ctx.BeforeSaves -After $afterSnap).unchanged

    $summaryObj = [pscustomobject][ordered]@{
        build                  = $ctx.Build.noahCoopShort
        driverBuild            = $ctx.Build.testDriverShort
        unityAudioDisabled     = $audioOff
        steamAnonymousServer   = $steamOk
        steam                  = $steamLine
        audioSessions          = $script:audio.ToArray()
        audioLibrariesLoaded   = @($script:modules)
        seeded                 = $seededLine
        reachedTown            = $town
        enteredDungeon         = $inRun
        firstStage             = $stage1
        firstRoom              = $room1
        roomChanged            = $moved
        roomAfterChange        = "$stage2/$room2"
        savedAfterRoomChange   = $savedAfterMove
        tourRooms              = @($tourLog | ForEach-Object { "$($_.room) settled=$($_.settled)" })
        promptsHandled         = $prompts
        tutorialsMarkedSeen    = ($s1 | Where-Object { $_ -match '^Tutorials marked seen' }) -join ' / '
        tutorialsShown         = @($prompts | Where-Object { $_ -match 'TutorialMenu' }).Count
        seedMarkerWritten      = $marker
        dungeonChosen          = $chosen
        dungeonCandidates      = ($s1 | Where-Object { $_ -match '^Dungeons (in the stage table|the server may start)' }) -join ' / '
        nextRoutesBeforeStop   = $routes1
        nextRoutesAfterRestart = $routes2
        sameNextRoutes         = [bool]($routes1 -and ($routes1 -eq $routes2) -and ($routes1 -notmatch '^unknown'))
        serverNoah             = $noah
        serverNoahKeptOut      = [bool]($s1 | Where-Object { $_ -match '^Server Noah kept out of play' })
        steamRun2              = ($s2 | Where-Object { $_ -match 'Steam: logged on' }) -join ' / '
        restartRoom            = "$stage3/$room3"
        sameRoomAfterRestart   = [bool]($stage3 -and ($stage3 -eq $stage2) -and ($room3 -eq $room2))
        seededAgainOnRestart   = $reseeded
        realSaveUnchanged      = $savesUnchanged
        exceptions             = $ctx.ModErrorCount
    }

    $summaryObj | Format-List | Out-String -Width 220 | Out-Host

    $pass = $summaryObj.unityAudioDisabled -and $summaryObj.steamAnonymousServer -and ($summaryObj.audioSessions.Count -eq 0) -and
            $summaryObj.reachedTown -and $summaryObj.enteredDungeon -and $summaryObj.roomChanged -and
            $summaryObj.savedAfterRoomChange -and $summaryObj.sameRoomAfterRestart -and (!$summaryObj.seededAgainOnRestart) -and
            $summaryObj.realSaveUnchanged -and ($summaryObj.exceptions -eq 0) -and
            ($NoSeed -or ($summaryObj.tutorialsMarkedSeen -match 'turned on')) -and ($summaryObj.tutorialsShown -eq 0) -and
            ($NoSeed -or ($summaryObj.seeded -match 'Seeded')) -and [bool]$summaryObj.dungeonChosen -and $summaryObj.sameNextRoutes -and
            $summaryObj.serverNoahKeptOut -and ($summaryObj.steamRun2 -match 'account type 4 \(4 = anonymous') -and
            (!$Tour -or ($tourLog.Count -gt 0 -and @($tourLog | Where-Object { !$_.settled }).Count -eq 0)) -and
            (@($prompts | Where-Object { $_ -match 'does not know' }).Count -eq 0)

    if ($pass) {
        $outcome = 'PASS'
    } else {
        $outcome = 'FAIL'
        [void]$failures.Add('One or more headless server acceptance predicates evaluated false; inspect summary.json.')
    }
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add("Unhandled exception: $($_.Exception.Message)")
    throw
} finally {
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode ($(if ($NoSeed) { 'fresh-unseeded' } else { 'seeded' })) `
        -SourceSave ($(if ($NoSeed) { 'early' } else { 'p1+early' })) `
        -Expectations @(
            'Run headless with Unity audio disabled and zero Windows audio sessions.',
            'Log on as an anonymous Steam game server (type 4) alongside desktop Steam.',
            'Seed world progress once without copying P1 personal data, checkpoint room transitions, and reload the same room without reseeding.'
        ) `
        -Observed ($(if ($summaryObj) { $summaryObj } else { @{} })) `
        -Failures ($failures.ToArray()) `
        -CoverageGaps $gaps `
        -SummaryObject $summaryObj

    if ($rec.outcome -cne 'PASS') { exit 1 }
}
