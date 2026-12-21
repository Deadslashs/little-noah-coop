# v0.5.0-b saves test. For each save (early: SpacewarTest\FreshSave; p1: P1's current save),
# in the isolated server copy (SpacewarTest\Dual\Server) via ServerCommon.ps1:
#   reference: the whole save loaded as the server's own profile (a disposable copy).
#   seeded:    a fresh profile seeded from a read-only copy of the save.
# Both log a world report (NoahCoop/ServerWorld.cs): story phase, offered/locked stages at each
# step, and allowed triggers. Every line must match. Then the seeded server crosses -Stages stage
# ends and must reload in the reached stage and room with matching next routes after forced stop.
param([ValidateSet('early', 'p1', 'both')][string]$Save = 'both', [int]$Stages = 3, [int]$SettleSeconds = 6, [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '01' -Scenario "ServerSaves-$Save" `
    -EvidenceCategory 'v0.5.0-b-saves' `
    -Decisions @('S04', 'S06', 'S10') `
    -WorkPrefix 'saves' `
    -BuildDirectory $BuildDirectory

function SrvLines   { Read-ServerLogLines -Path $ctx.Paths.Server }
function PhaseLines { Read-ServerLogLines -Path $ctx.Paths.Phase }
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
function Checkpoints { @(SrvLines | Where-Object { $_ -match 'Room checkpoint: (stg_\w+)/(\S+) saved|Room checkpoint in (stg_\w+)/(\S+) waits until the room is cleared' }) }
function CheckpointRoom([string]$line) {
    if ($line -match 'Room checkpoint: (stg_\w+/\S+) saved') { return $Matches[1] }
    if ($line -match 'Room checkpoint in (stg_\w+/\S+) waits until the room is cleared') { return $Matches[1] }
    return $null
}
function Wait-Srv($rec, [string]$pattern, [int]$sec) {
    try {
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description $pattern -Seconds $sec -PollMilliseconds 1000 -Condition {
            if ((SrvLines) -match $pattern) { return $true }
            return $null
        })
        return $true
    } catch { return $false }
}
function ReportLines([string]$file) {
    @(Read-ServerLogLines -Path $file | Where-Object { $_ -match 'World report: ' } | ForEach-Object { $_ -replace '^\S+ ', '' })
}

$outcome = 'FAIL'
$results = @()
$failures = New-Object System.Collections.ArrayList

try {
    Write-ServerStep -Context $ctx -Message "saves=$Save; stage ends to cross=$Stages"
    $cases = @()
    if ($Save -in @('early', 'both')) { $cases += @{ name = 'early'; src = $ctx.EarlySaves } }
    if ($Save -in @('p1', 'both'))    { $cases += @{ name = 'p1'; src = $ctx.RealSaves } }

    foreach ($c in $cases) {
        $n = $c.name
        $ref = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir "$n-whole") -Force).FullName
        Copy-Item -LiteralPath (Join-Path $c.src 'SaveData00.sav') -Destination $ref -Force
        if (Test-Path -LiteralPath (Join-Path $c.src 'SystemSave.sav') -PathType Leaf) {
            Copy-Item -LiteralPath (Join-Path $c.src 'SystemSave.sav') -Destination $ref -Force
        }
        $wholeRun = Start-IsolatedServerProcess -Context $ctx -Tag "$n-whole" -ProfileDir $ref
        $refOk = Wait-Srv $wholeRun 'World report: phase triggers allowed|World report failed' 200
        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $wholeRun -TraceLogName "$n-whole-driver.log"

        $seed = Join-Path $ctx.WorkDir "$n-SaveData00.sav"
        Copy-Item -LiteralPath (Join-Path $c.src 'SaveData00.sav') -Destination $seed -Force
        Set-ItemProperty -LiteralPath $seed -Name IsReadOnly -Value $true
        $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir "$n-seeded") -Force).FullName
        Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force

        $seedRun = Start-IsolatedServerProcess -Context $ctx -Tag "$n-seeded" -ProfileDir $prof -SeedFile $seed
        $seedOk = Wait-Srv $seedRun 'World report: phase triggers allowed|World report failed' 200
        $first = Wait-Srv $seedRun 'Room checkpoint: ' 150
        $crossings = @()
        for ($i = 1; $i -le $Stages -and $first; $i++) {
            Start-Sleep -Seconds $SettleSeconds
            $had = @(Checkpoints).Count
            $from = (CheckpointRoom @(Checkpoints)[-1]).Split('/')[0]
            $routesBefore = ((SrvLines | Where-Object { $_ -match '^\S+ Next routes: ' } | Select-Object -Last 1) -replace '^\S+ Next routes: ', '')
            $last = [regex]::Match(((SrvLines | Where-Object { $_ -match '^\S+ Next routes: ' } | Select-Object -Last 1)), 'none \(stage (\d+) of (\d+) is the last\)')
            if ($last.Success) {
                Write-ServerStep -Context $ctx -Message "crossing ${i}: stage $($last.Groups[1].Value) of $($last.Groups[2].Value) is the last; stopping here"
                break
            }
            $sent = Get-Date
            Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
            $to = $null
            $t = (Get-Date).AddSeconds(120)
            while (!$to -and (Get-Date) -lt $t -and !$seedRun.Process.HasExited) {
                Start-Sleep -Seconds 1
                $new = @(Checkpoints | Select-Object -Skip $had | Where-Object { (CheckpointRoom $_).Split('/')[0] -ne $from })
                if ($new.Count -gt 0) { $to = $new[0] }
            }
            $drv = ((Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'nextstage: ' } | Select-Object -Last 1) -replace '^\S+ ', '')
            $stuck = [string]((SrvLines | Where-Object { $_ -match 'Play not free for' } | Select-Object -Last 1) -replace '^\S+ ', '')
            $scenes = @(SrvLines | Where-Object { $_ -match 'Story scene in .* passed' } | ForEach-Object { $_ -replace '^\S+ ', '' })
            $reachedVal = if ($to) { CheckpointRoom $to } else { $null }
            $row = [ordered]@{
                crossing         = $i
                from             = $from
                routesOffered    = $routesBefore
                driver           = $drv
                reached          = $reachedVal
                seconds          = [math]::Round(((Get-Date) - $sent).TotalSeconds)
                nextRoutes       = ((SrvLines | Where-Object { $_ -match '^\S+ Next routes: ' } | Select-Object -Last 1) -replace '^\S+ Next routes: ', '')
                stuck            = $stuck
                storyScenesSoFar = $scenes
            }
            $crossings += [pscustomobject]$row
            Write-ServerStep -Context $ctx -Message "crossing ${i}: $from -> $($row.reached) in $($row.seconds)s; next routes $($row.nextRoutes)"
            if (!$to) { break }
        }
        $stageBefore = LastStage
        $roomBefore = LastRoom
        $routesBeforeStop = ((SrvLines | Where-Object { $_ -match '^\S+ Next routes: ' } | Select-Object -Last 1) -replace '^\S+ Next routes: ', '')
        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $seedRun -TraceLogName "$n-seeded-driver.log"

        $restartRun = Start-IsolatedServerProcess -Context $ctx -Tag "$n-restart" -ProfileDir $prof -SeedFile $seed
        $back = Wait-Srv $restartRun 'Next routes at this start' 180
        Start-Sleep -Seconds 4
        $stageAfter = LastStage
        $roomAfter = LastRoom
        $routesAfter = ((SrvLines | Where-Object { $_ -match 'Next routes at this start: ' } | Select-Object -Last 1) -replace '^.*Next routes at this start: ', '')
        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $restartRun -TraceLogName "$n-restart-driver.log"

        $a = ReportLines (Join-Path $ctx.EvidenceDir "$n-whole-server.log")
        $b = ReportLines (Join-Path $ctx.EvidenceDir "$n-seeded-server.log")
        $diff = @(Compare-Object $a $b | ForEach-Object {
            $side = if ($_.SideIndicator -eq '<=') { 'whole save only' } else { 'seeded only' }
            "${side}: $($_.InputObject)"
        })
        $story = ($b | Where-Object { $_ -match 'story phase' } | Select-Object -First 1)
        $caseExceptions = @(
            Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$n-whole-mod.log")
            Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$n-seeded-mod.log")
            Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$n-restart-mod.log")
        ) | Where-Object { $_ -match 'Exception:|\[Error\s*:' }

        $results += [pscustomobject][ordered]@{
            save                   = $n
            reportWhole            = ($refOk -and $a.Count -gt 0)
            reportSeeded           = ($seedOk -and $b.Count -gt 0)
            reportLines            = "$($a.Count) whole / $($b.Count) seeded"
            story                  = $story
            sameWorldReport        = ($a.Count -gt 0 -and $diff.Count -eq 0)
            differences            = $diff
            stepsOffered           = @($b | Where-Object { $_ -match 'step \d+: offers' } | ForEach-Object { $_ -replace '^World report: ', '' -replace '; depends on.*', '' })
            crossings              = $crossings
            crossed                = @($crossings | Where-Object { $_.reached }).Count
            reachedLast            = [bool]((Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$n-seeded-server.log")) -match 'Next routes: none \(stage \d+ of \d+ is the last\)')
            storyScenes            = @(Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir "$n-seeded-server.log") | Where-Object { $_ -match 'Story scene in .* (passed|still open)' } | ForEach-Object { ($_ -replace '^\S+ ', '') -replace '; steps .*', '' })
            stagesVisited          = (@($crossings | Where-Object { $_.reached } | ForEach-Object { ($_.reached -split '/')[0] }) -join ' > ')
            restartStage           = "$stageBefore -> $stageAfter"
            restartRoom            = "$roomBefore -> $roomAfter"
            sameStageAndRoom       = [bool]($back -and $stageBefore -and ($stageBefore -eq $stageAfter) -and ($roomBefore -eq $roomAfter))
            nextRoutesAfterRestart = "$routesBeforeStop -> $routesAfter"
            sameNextRoutes         = [bool]($back -and $routesBeforeStop -and ($routesBeforeStop -eq $routesAfter))
            exceptions             = @($caseExceptions).Count
        }
    }

    $results | Format-List save, reportLines, story, sameWorldReport, differences, crossed, reachedLast, stagesVisited, storyScenes, restartStage, restartRoom, sameStageAndRoom, nextRoutesAfterRestart, sameNextRoutes, exceptions | Out-String -Width 250 | Out-Host
    $failedArms = @($results | Where-Object {
        !($_.reportWhole -and $_.reportSeeded -and $_.sameWorldReport -and ($_.crossed -eq $Stages -or $_.reachedLast) -and $_.sameStageAndRoom -and $_.sameNextRoutes -and $_.exceptions -eq 0)
    })
    if ($failedArms.Count -eq 0 -and $ctx.ModErrorCount -eq 0) {
        $outcome = 'PASS'
    } else {
        $outcome = 'FAIL'
        [void]$failures.Add("World report or stage-crossing check failed on $($failedArms.Count) save arm(s).")
    }
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add("Unhandled exception: $($_.Exception.Message)")
    throw
} finally {
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'whole-vs-seeded' `
        -SourceSave $Save `
        -Expectations @(
            'Match every World report line (16 route steps and 333 triggers) between whole-save and seeded profiles.',
            'Cross requested stage boundaries via nextstage 0 and reload the reached stage, room and routes after forced stop.'
        ) `
        -Observed ([ordered]@{ arms = $results }) `
        -Failures ($failures.ToArray()) `
        -CoverageGaps @('Route crossings use nextstage 0 for world observation and do not establish a boss victory.') `
        -SummaryObject $results

    if ($rec.outcome -cne 'PASS') { exit 1 }
}
