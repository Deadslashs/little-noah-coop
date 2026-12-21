# v0.5.1-b step 01 (S01, S10): the three-process setup.
# One command (Start-Dual.ps1 -Server) starts a server and both players' games on separate copies and profiles.
#  Failures  each launch in turn is made to fail while an unrelated process named LittleNoah.exe runs. Only the test's
#            own processes may be stopped.
#  Early     P2 starts while the server still waits for P1, and a hello sent then is declined. The launcher is killed,
#            and -Stop cleans up from the run's own record.
#  Seeded    server first; both games start only once it is ready. The server then plays rooms and saves while both
#            players stand in town, and again after both have closed. Their saves must not change.
#  Tutorial  P1 plays a new file while the server waits, and P2 is held until the server is ready.
# The players' games do not connect to the server yet (steps 04-06): this checks the setup, not co-op through the server.
param([ValidateSet('Failures', 'Early', 'Seeded', 'Tutorial')][string[]]$Part = @('Failures', 'Early', 'Seeded', 'Tutorial'))
. "$PSScriptRoot\Common.ps1"          # filming
. "$PSScriptRoot\ServerCommon.ps1"    # evidence
. "$PSScriptRoot\..\ThreeGames.ps1"
$ErrorActionPreference = 'Stop'

$ctx = New-ServerTestContext -Step '01' -Scenario 'ThreeGames' -EvidenceCategory 'v0.5.1-b-setup' -Decisions @('S01', 'S10') -WorkPrefix 'setup'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ parts = @($Part); checks = @(); runs = [ordered]@{}; expectedErrors = @() }
$starter = Join-Path $ctx.Root 'SpacewarTest\Start-Dual.ps1'
$script:open = $null      # the run to clean up after a failure
$script:launcher = $null
$script:other = $null

function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Assert-That($ok, $what) { if ($ok) { Step "ok: $what"; $observed.checks += @($what) } else { throw "FAILED: $what" } }
function Same($a, $b) { ($a | ConvertTo-Json -Depth 5) -ceq ($b | ConvertTo-Json -Depth 5) }
function Until($what, $seconds, [scriptblock]$condition, [scriptblock]$each) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { if ($each) { & $each }; $v = & $condition; if ($v) { return $v }; Start-Sleep -Milliseconds 700 }
    throw "FAILED: timed out waiting for $what"
}
function Events($id) { Read-ThreeText (Join-Path $ThreeRuns "three-$id\events.log") }
function LogText($role, $name) { Read-ThreeText (Get-ThreeLogs $role)[$name] }
function Order($text, [string[]]$parts) { $at = -1; foreach ($p in $parts) { $i = $text.IndexOf($p); if ($i -le $at) { return $false }; $at = $i }; return $true }
function PlayerSaves($run) { [ordered]@{ Host = (Get-ThreeSaves $run.saves.Host); Guest = (Get-ThreeSaves $run.saves.Guest) } }

# The one command under test, in its own process as a tester would run it.
function Start-Launcher([string]$tag, [string]$options) {
    $id = [guid]::NewGuid().ToString('N')
    $script:open = $id
    $command = "Start-Dual.ps1 -Server -Candidate $options".Trim()
    Write-ServerStep -Context $ctx -Message "${tag}: $command" -RecordAction
    $script:launcher = Start-Process pwsh -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$starter`" -Server -Candidate $options -Session $id" `
        -RedirectStandardOutput (Join-Path $ctx.WorkDir "$tag-launcher.out") -RedirectStandardError (Join-Path $ctx.WorkDir "$tag-launcher.err")
    $null = $script:launcher.Handle
    [void](Until "$tag to create its run" 60 { if ($script:launcher.HasExited) { throw "FAILED: the launcher ended early: $(Read-ThreeText (Join-Path $ctx.WorkDir "$tag-launcher.err"))" }; (Events $id) -match 'Server started' })
    return $id
}
function Wait-Launcher($seconds) {
    if (!$script:launcher.WaitForExit($seconds * 1000)) { throw 'FAILED: the launch command did not finish' }
    return $script:launcher.ExitCode
}
# After -Stop: everything captured, nothing left behind. Copies the logs into the evidence folder.
function Complete-Run([string]$tag, [string]$id, [switch]$ErrorsExpected) {
    $run = Read-ThreeRun $id
    Assert-That ($run.captured -and !@($run.processes | Where-Object { Get-ThreeProcess $_ })) "${tag}: every process of the run is stopped"
    Assert-That ($run.originals.unchanged -eq $true) "${tag}: P1's real saves and the seed save are unchanged"
    $builds = @('Server', 'Host', 'Guest' | ForEach-Object { "$($run.builds.$_.mod)/$($run.builds.$_.driver)" } | Sort-Object -Unique)
    Assert-That ($builds.Count -eq 1 -and $builds[0] -eq "$($ctx.Build.noahCoopSha256)/$($ctx.Build.testDriverSha256)") "${tag}: all three copies ran the same recorded build"
    Assert-That (!(Test-Path $run.saves.Host) -and !(Test-Path $run.saves.Guest) -and !(Test-Path $run.serverProfiles) -and !((Read-ThreeText $run.store) -match $id)) "${tag}: its test profiles and playthrough ID are removed after capture"
    $missing = @()
    foreach ($e in $run.processes) {
        $dir = Join-Path $run.folder $e.role
        $need = @('mod.log', 'trace.log') + $(if ($e.role -eq 'Server') { @('server.log') })
        if ($run.state -ne 'failed') { $missing += @($need | Where-Object { !(Test-Path (Join-Path $dir $_)) } | ForEach-Object { "$($e.role)/$_" }) }
        $errors = 0
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -Filter *.log)) {
            $lines = @(Get-Content -LiteralPath $f.FullName | ForEach-Object { Format-ServerEvidenceText -Context $ctx -Text $_ })
            Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir "$tag-$($e.role.ToLower())-$($f.Name)") -Value $lines
            if ($f.Name -eq 'mod.log') {
                $bad = @($lines | Where-Object { $_ -match 'Exception:|\[Error\s*:' }); $errors = $bad.Count
                if ($errors -and $ErrorsExpected) { $observed.expectedErrors += @($bad | Select-Object -First 5 | ForEach-Object { "$tag $($e.role): $_" }) }
                elseif ($errors) { $ctx.ModErrorCount += $errors; Step "$tag $($e.role) mod errors: $errors, first: $($bad[0])" }
            }
            if ($f.Name -eq 'hang.log') { $ctx.HangCount += @($lines | Where-Object { $_ -match '\bHANG:\s' }).Count }
        }
        [void]$ctx.StartupOrder.Add("${tag}:$($e.role)")
        [void]$ctx.Processes.Add([pscustomobject]@{ Tag = $tag; Role = $e.role; Pid = $e.pid; Arguments = (Format-ServerEvidenceText -Context $ctx -Text $e.arguments)
            StartedUtc = "$($e.startedUtc)"; StoppedUtc = "$($e.stoppedUtc)"; ExitCode = $e.how })
    }
    Assert-That (!$missing.Count) "${tag}: every started game's logs are collected$(if ($missing) { " (missing $($missing -join ', '))" })"
    Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir "$tag-events.log") -Value (Format-ServerEvidenceText -Context $ctx -Text (Events $id))
    $observed.runs[$tag] = [ordered]@{ session = $id; mode = $run.mode; earlyJoin = $run.earlyJoin; failLaunch = $run.failLaunch; state = $run.state; error = $run.error
        startupOrder = @($run.startupOrder); builds = $run.builds; originals = $run.originals; savesAtLaunch = $run.atLaunch; savesAtReady = $run.atReady; savesAtStop = $run.atStop }
    $script:open = $null
    return $run
}
function Stop-Run([string]$tag, [string]$id) {
    & pwsh -NoProfile -ExecutionPolicy Bypass -File $starter -Stop $id *> (Join-Path $ctx.WorkDir "$tag-stop.out")
    if ($LASTEXITCODE) { throw "FAILED: -Stop failed: $(Read-ThreeText (Join-Path $ctx.WorkDir "$tag-stop.out"))" }
}
function Start-Films([string]$tag, [string]$id, [int]$seconds) {
    $dir = Join-Path $ThreeRuns "three-$id\film"
    $sheet = Film $dir $tag $seconds 2 2 | Select-Object -Last 1
    Assert-That ($sheet -and (Test-Path $sheet) -and @(Get-ChildItem $dir -Filter "$tag-*.jpg").Count -gt $seconds) "${tag}: both windows were filmed for $seconds s"
    Step "film: SpacewarTest\runs\three-$id\film"
}

try {
    if ($Part -contains 'Failures') {
        # An unrelated process with the game's name, as another copy of the game would look.
        $otherDir = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'unrelated')
        Set-Content (Join-Path $otherDir 'Other.cs') 'class Other { static void Main() { System.Threading.Thread.Sleep(3600000); } }'
        & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$otherDir\LittleNoah.exe" "$otherDir\Other.cs" | Out-Host
        foreach ($role in 'Server', 'Host', 'Guest') {
            $tag = "fail-$($role.ToLower())"
            $id = Start-Launcher $tag "-FailLaunch $role"
            $script:other = Start-Process "$otherDir\LittleNoah.exe" -WindowStyle Hidden -PassThru
            $code = Wait-Launcher 420
            $err = Read-ThreeText (Join-Path $ctx.WorkDir "$tag-launcher.err")
            $run = Read-ThreeRun $id
            Assert-That ($code -ne 0 -and $run.state -eq 'failed' -and $err -match 'Launch failed') "${tag}: the command fails and says why ($($run.error))"
            $expected = @{ Server = 'Server'; Host = 'Server,Host'; Guest = 'Server,Host,Guest' }[$role]
            Assert-That (($run.startupOrder -join ',') -eq $expected) "${tag}: started $expected and nothing after the failure"
            $left = @(Get-Process LittleNoah -ErrorAction SilentlyContinue)
            Assert-That ($left.Count -eq 1 -and $left[0].Id -eq $script:other.Id -and !$script:other.HasExited) "${tag}: only the unrelated process is still running"
            Stop-Process -Id $script:other.Id -Force; [void]$script:other.WaitForExit(10000); $script:other = $null
            [void](Complete-Run $tag $id -ErrorsExpected:($role -eq 'Server'))
        }
    }

    if ($Part -contains 'Early') {
        $id = Start-Launcher 'early' '-Tutorial -EarlyJoin'
        [void](Until 'P2 and P1 to start' 300 { if ($script:launcher.HasExited) { throw "FAILED: launch ended: $(Events $id)" }; (Events $id) -match 'Host uses its own save folder' })
        $run = Read-ThreeRun $id
        Assert-That (Order (Events $id) @('Server started', 'early join: starting P2', 'Guest started', 'server waiting', 'Host started')) 'early: P2 starts before the server is ready'
        Assert-That ((Get-ThreeStatus $run) -match 'state=waiting') 'early: the server is still waiting for P1'
        $idFile = Join-Path $run.serverProfile 'slot-1\waiting\NoahServer-steam.txt'
        $hello = Invoke-ServerSteamProbe -Context $ctx -Tag 'early-hello' -Arguments @('probe', "`"$idFile`"", '8000', 'expect-no-answer') -TimeoutSeconds 40
        $declined = Until 'the server to decline the hello' 20 { [regex]::Match((LogText 'Server' 'server.log'), '.*declined: the server is not ready.*').Value.Trim() }
        Assert-That (!($hello.Lines -match 'PROBE status=ANSWERED') -and $declined) 'early: a hello sent before the server is ready is declined'
        $observed.earlyDecline = $declined
        Stop-Process -Id $script:launcher.Id -Force; [void]$script:launcher.WaitForExit(10000)
        Assert-That (@(Get-Process LittleNoah -ErrorAction SilentlyContinue).Count -eq 3) 'early: the launch command was killed with all three games running'
        Stop-Run 'early' $id
        Assert-That (!(Get-Process LittleNoah -ErrorAction SilentlyContinue)) 'early: -Stop closes all three from the run''s record'
        [void](Complete-Run 'early' $id)
    }

    if ($Part -contains 'Seeded') {
        $id = Start-Launcher 'seeded' ''
        Assert-That ((Wait-Launcher 480) -eq 0) 'seeded: one command starts all three'
        $run = Read-ThreeRun $id
        Assert-That (Order (Events $id) @('Server started', 'server ready', 'Host started', 'Host uses its own save folder', 'Guest started', 'Guest uses its own save folder', 'all three games running')) 'seeded: the server starts first and both games wait until it is ready'
        $live = @(Get-Process LittleNoah)
        Assert-That ($live.Count -eq 3 -and @($live.Path | Sort-Object -Unique).Count -eq 3) 'seeded: three processes run from three separate copies'
        Assert-That (Same $run.atLaunch $run.atReady) 'seeded: neither player''s save changed while the server started alone'
        foreach ($r in 'Host', 'Guest') { [void](Until "$r to reach town" 150 { (LogText $r 'trace.log') -match 'Seeded save in play' }) }
        Start-Sleep -Seconds 12
        Start-Films 'seeded-town' $id 6

        # The server saves while both players stand in town.
        $world = Join-Path $run.serverProfile 'slot-1\current'
        [void](Until 'the server to accept a start' 60 { (Get-ThreeStatus $run) -match "waiting in town for P1's start command" })
        $players = PlayerSaves $run; $server = Get-ThreeSaves $world
        function Checkpoints { [regex]::Matches((LogText 'Server' 'server.log'), 'Z Room checkpoint: \S+').Count }
        Set-Content -LiteralPath (Join-Path $world 'NoahServer.start') ''
        [void](Until 'the server''s first room' 120 { (Checkpoints) -ge 1 })
        Start-Sleep -Seconds 5
        Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
        [void](Until 'the server''s second room' 120 { (Checkpoints) -ge 2 })
        Start-Films 'seeded-serverrun' $id 6
        $serverAfter = Get-ThreeSaves $world
        Assert-That (!(Same $server $serverAfter)) 'seeded: the server saved its own world in two rooms'
        Assert-That (Same $players (PlayerSaves $run)) 'seeded: neither player''s save changed while the server saved'

        # And after both have closed, when any change could only come from the server.
        foreach ($r in 'Host', 'Guest') {
            $p = Get-ThreeProcess (Get-ThreeEntry $run $r)
            Assert-That ($p -and $p.CloseMainWindow() -and $p.WaitForExit(30000)) "seeded: $r closes normally from its window"
        }
        $players = PlayerSaves $run
        Start-Sleep -Seconds 3
        Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
        [void](Until 'the server''s third room' 120 { (Checkpoints) -ge 3 })
        Start-Sleep -Seconds 3
        Assert-That (!(Same $serverAfter (Get-ThreeSaves $world)) -and (Same $players (PlayerSaves $run))) 'seeded: with both games closed, the server saves only its own world'
        Assert-That ([bool](Get-ThreeProcess (Get-ThreeEntry $run 'Server'))) 'seeded: the server keeps running after both games close'
        Stop-Run 'seeded' $id
        [void](Complete-Run 'seeded' $id)
    }

    if ($Part -contains 'Tutorial') {
        $id = Start-Launcher 'tutorial' '-Tutorial -ReadyTimeout 900'
        $phase = { LogText 'Host' 'phase.log' }
        $command = Join-Path $ThreeBase 'Host\SpacewarTest\GameDriver\command.txt'
        $alive = { if ($script:launcher.HasExited -and (Events $id) -match 'launch failed') { throw "FAILED: $(Events $id)" } }
        # Scenes end with the game's own Skip, held as a player would (Y, 1.5 s). The single A after it turns a page
        # where a scene does not allow skipping.
        $script:skipNext = Get-Date
        $skip = {
            & $alive
            if ((Get-Date) -ge $script:skipNext) {
                Set-Content -LiteralPath $command 'seq 0 0 2400 Y; 0 0 200; 0 0 150 A; 0 0 150' -NoNewline
                $script:skipNext = (Get-Date).AddSeconds(3.2)
            }
        }
        [void](Until 'P1 to enter the introduction' 120 { (& $phase) -match 'map:\S*->ma_tutorial_01' } $alive)
        [void](Until 'P1''s opening scenes to end' 200 {
            $last = @((& $phase) -split "`n" | Where-Object { $_ -match '\| phase ' }) | Select-Object -Last 1
            $last -match 'Event->Main.*freeplay:False->True' -and ((Get-Date) - (Get-Item (Get-ThreeLogs 'Host')['phase.log']).LastWriteTime).TotalSeconds -gt 5
        } $skip)
        $run = Read-ThreeRun $id
        Assert-That (Order (Events $id) @('Server started', 'server waiting', 'Host started')) 'tutorial: P1 starts while the server waits'
        Assert-That ((Get-ThreeStatus $run) -match 'state=waiting' -and !(Test-Path (Join-Path $run.saves.Host 'SaveData00.sav'))) 'tutorial: the server keeps waiting while P1 plays the introduction'
        Assert-That (!((Events $id) -match 'Guest started') -and @(Get-Process LittleNoah).Count -eq 2) 'tutorial: P2 is held'
        $guest = Get-ThreeSaves $run.saves.Guest
        Set-Content -LiteralPath $command 'town' -NoNewline   # the game's own end of the tutorial; the bot cannot play its rooms
        [void](Until 'P1 to reach town' 150 { (& $phase) -match 'map:\S*->Town0001' } $alive)
        [void](Until 'P1''s first save' 240 { Test-Path (Join-Path $run.saves.Host 'SaveData00.sav') } $skip)
        Assert-That ((Wait-Launcher 400) -eq 0) 'tutorial: the same command finishes once P1''s save makes the server ready'
        Assert-That (Order (Events $id) @('Host started', 'server ready', 'Guest started', 'all three games running')) 'tutorial: P2 starts only after the server is ready'
        $run = Read-ThreeRun $id
        Assert-That ((Same $guest $run.atReady.Guest) -and (LogText 'Server' 'server.log') -match 'P1 finished the introduction') 'tutorial: the server read P1''s own first save and left P2''s save alone'
        [void](Until 'P2 to reach town' 150 { (LogText 'Guest' 'trace.log') -match 'Seeded save in play' })
        Start-Sleep -Seconds 10
        Start-Films 'tutorial-town' $id 6
        Stop-Run 'tutorial' $id
        [void](Complete-Run 'tutorial' $id)
    }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "$($_.Exception.Message) $($_.ScriptStackTrace -split "`n" | Select-Object -First 1)"
} finally {
    if ($script:launcher -and !$script:launcher.HasExited) { Stop-Process -Id $script:launcher.Id -Force -ErrorAction SilentlyContinue; [void]$script:launcher.WaitForExit(10000) }
    if ($script:other -and !$script:other.HasExited) { Stop-Process -Id $script:other.Id -Force; [void]$script:other.WaitForExit(10000) }
    if ($script:open) {
        $id = $script:open
        try { Stop-Run 'cleanup' $id; [void](Complete-Run 'cleanup' $id) } catch { [void]$failures.Add("cleanup: $($_.Exception.Message)"); Step "cleanup: $($_.Exception.Message)" }
    }
    $outcome = if ($failures.Count -or $ctx.ModErrorCount) { 'FAIL' } else { 'VERIFIED' }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'three separate copies and profiles' -SourceSave 'early+new file' `
        -Expectations @('One command starts the server first and both games when their conditions hold; a failed launch stops only its own processes; the server never writes a player''s save; original saves stay unchanged.') `
        -Observed $observed -Failures ($failures.ToArray()) `
        -CoverageGaps @('The players'' games do not connect to the server yet (steps 04-06). They still use the prototype''s direct link to each other.',
            'The tutorial rooms were skipped through the game''s own tutorial end. One PC and one Steam account.')
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
