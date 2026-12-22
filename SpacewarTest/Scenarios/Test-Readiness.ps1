# v0.5.1-b step 03 (S09): the server never reports ready too early. One server starts as P1's Host Co-op would and is
# held just short of its first ready. Each readiness condition in turn is the only one failing: world loading, the
# server Noah, a blocking screen, networking, the Steam login and save isolation. Every time the server must stay
# unready and leave a real Steam hello unanswered. Once all hold it becomes ready and answers; four conditions are then
# broken again on the ready server. Runs only on the isolated server copy with a disposable profile.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
$ctx = New-ServerTestContext -Step '03' -Scenario 'ReadinessGate' -EvidenceCategory 'v0.5.1-b-readiness' `
    -Decisions @('S09') -WorkPrefix 'failure' -BuildDirectory $BuildDirectory -Environment @{ NOAH_FAILURE_AUDIT = '1' }
$failures = New-Object System.Collections.ArrayList
$checks = New-Object System.Collections.ArrayList
$gates = New-Object System.Collections.ArrayList
$outcome = 'FAIL'; $run = $null
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check([string]$name, [bool]$ok, [string]$detail) {
    [void]$checks.Add([ordered]@{ check = $name; passed = $ok; detail = (Format-ServerEvidenceText -Context $ctx -Text $detail) })
    Step ("CHECK " + $(if ($ok) { 'PASS' } else { 'FAIL' }) + ": $name - $detail")
    if (!$ok) { [void]$failures.Add("$name - $detail") }
}
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Ask([string]$command, [string]$pattern) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command $command -Pattern $pattern }
function Gate([string]$what = 'status') { Ask "failgate $what" 'failgate: ' }
function Field([string]$line, [string]$name) { [regex]::Match($line, "$name=(\[[^\]]*\]|`"[^`"]*`"|\S+)").Groups[1].Value.Trim('[', ']', '"') }
function Wait-Failing([string]$only, [int]$seconds = 40) {
    $end = (Get-Date).AddSeconds($seconds)
    do { $g = Gate; if ((Field $g 'failing') -eq $only) { return $g }; Start-Sleep -Milliseconds 400 } while ((Get-Date) -lt $end)
    throw "the failing conditions did not become [$only] within $seconds s: $g"
}
function Test-Gate([string]$phase, [string]$condition, [string]$status, [string]$milliseconds = '2500') {
    $g = Wait-Failing $condition
    if (Test-Path -LiteralPath $idFile) { Copy-Item -LiteralPath $idFile -Destination $idCopy -Force }   # the file goes with the Steam login
    $probe = Invoke-ServerSteamProbe -Context $ctx -Tag "$phase-$condition" -Arguments @('probe', "`"$idCopy`"", $milliseconds, 'expect-no-answer') -TimeoutSeconds 30
    $after = Gate
    $published = ((Get-Content -LiteralPath $statusFile -Raw) -replace '\s+since=.*', '' -replace '\s+', ' ').Trim()
    $declined = [int](Field $after 'declined') - [int](Field $g 'declined')
    # Without a Steam login or networking the hello never reaches the server's check, so nothing is counted as declined.
    $reached = $condition -in 'network', 'steam' -or $declined -gt 0
    $ok = (Field $after 'failing') -eq $condition -and (Field $after 'ready') -eq 'False' -and (Field $after 'answered') -eq (Field $g 'answered') -and
        $published -match $status -and $published -notmatch 'state=ready' -and $probe.ExitCode -eq 0 -and ($probe.Lines -match 'PROBE status=NO_ANSWER') -and $reached
    [void]$gates.Add([ordered]@{ phase = $phase; condition = $condition; before = $g; after = $after; published = $published; declined = $declined })
    Check "$phase ready: only '$condition' failing keeps the server unready" $ok "$published; hellos declined $declined, answered 0"
}
try {
    [void](Build-ServerSteamProbe -Context $ctx)
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $seed = Join-Path (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'seed') -Force) 'SaveData00.sav'
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav') -Destination $seed
    $seedHash = (Get-FileHash -LiteralPath $seed).Hash
    $statusFile = Join-Path $prof 'NoahServer-status.txt'; $idFile = Join-Path $prof 'NoahServer-steam.txt'; $idCopy = Join-Path $ctx.WorkDir 'server-id.txt'
    $away = Join-Path $ctx.WorkDir 'saves-away'
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'gate' -ProfileDir $prof -SeedFile $seed -ExtraArguments '-noah-failure-audit -noah-fail-world-hold' -NormalHosting
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'town and the Steam login' -Seconds 150 -Condition {
        $l = Server; if ($l -match 'Initialization blocked:') { throw ($l | Select-Object -Last 3 | Out-String) }; $l -match 'In town' -and $l -match "Steam ID is written" })

    # Before the first ready. The next condition is broken before the last one is mended, so no moment has them all.
    Test-Gate 'before' 'world' 'step=Validating the world' '9000'   # Steam's first connection takes a few seconds
    [void](Gate 'noah on'); [void](Gate 'world off')
    Test-Gate 'before' 'noah' "step=Keeping the server's Noah out of play"
    [void](Ask 'failtutorial open unknown' 'failtutorial: reserved')
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the unknown menu' -Seconds 30 -Condition { (Server) -match 'Status paused' })
    [void](Gate 'noah off')
    Test-Gate 'before' 'menu' 'state=paused'
    [void](Ask 'failsteam network-off' 'failsteam: network'); [void](Ask 'failtutorial close' 'failtutorial: closed')
    Test-Gate 'before' 'network' 'step=Waiting for Steam networking'
    [void](Ask 'failsteam refuse 50' 'failsteam: refusing'); [void](Ask 'failsteam logoff' 'failsteam: LogOff'); [void](Wait-Failing 'steam,network')
    [void](Ask 'failsteam network-on' 'failsteam: network')
    Test-Gate 'before' 'steam' 'step=Logging in to Steam'
    [void](Gate 'saves on'); [void](Ask 'failsteam refuse 0' 'failsteam: refusing')
    [void](Wait-Failing 'saves' 90)
    Test-Gate 'before' 'saves' 'step=Saves do not point to the isolated folder'
    $early = @(Server | Where-Object { $_ -match 'Server ready|Status ready' })
    Check 'the server never reported ready while a condition was failing' ($early.Count -eq 0 -and (Field (Gate) 'everReady') -eq 'False') "ready lines $($early.Count)"

    [void](Gate 'saves off')
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the first ready' -Seconds 30 -Condition { (Server) -match 'Server ready' })
    function Test-Answer([string]$when) {
        $g = Wait-Failing ''
        # A condition is restored one frame before the server judges it, so the driver can answer in between. Nothing else is given more time.
        if ((Field $g 'ready') -ne 'True') { $g = Wait-Failing '' }
        $p = Invoke-ServerSteamProbe -Context $ctx -Tag "answer-$($when -replace '\W+', '-')" -Arguments @('probe', "`"$idFile`"", '10000') -TimeoutSeconds 40
        Check "with every condition met the server is ready and answers ($when)" ((Field $g 'ready') -eq 'True' -and $p.ExitCode -eq 0 -and ($p.Lines -match 'PROBE status=ANSWERED')) (Field $g 'status')
    }
    Test-Answer 'first ready'

    # On the ready server. The Steam login loss after ready is Test-SteamServer's and SteamDrop's subject.
    [void](Gate 'noah on'); Test-Gate 'after' 'noah' "state=unavailable step=Keeping the server's Noah out of play"; [void](Gate 'noah off')
    Test-Answer 'after the server Noah'
    $noah = Ask 'failnoah status' 'failnoah: '
    Check 'the server Noah is switched off again' ($noah -match 'colliders on 0/') ([regex]::Match($noah, 'colliders on \S+').Value)
    [void](Gate 'saves on'); Test-Gate 'after' 'saves' 'state=unavailable step=Saves do not point to the isolated folder'; [void](Gate 'saves off')
    [void](Ask 'failsteam network-off' 'failsteam: network'); Test-Gate 'after' 'network' 'state=unavailable step=Waiting for Steam networking'; [void](Ask 'failsteam network-on' 'failsteam: network')
    [void](Ask 'failtutorial open unknown' 'failtutorial: reserved'); Test-Gate 'after' 'menu' 'state=(paused|unavailable)'; [void](Ask 'failtutorial close' 'failtutorial: closed')
    Test-Answer 'after every condition'
    $stray = @(Get-ChildItem -LiteralPath $away -Recurse -File -ErrorAction SilentlyContinue)
    Check 'nothing was saved outside the isolated folder' ($stray.Count -eq 0 -and (Test-Path -LiteralPath $away)) "files outside $($stray.Count)"
    Check 'P1''s save was only read' ((Get-FileHash -LiteralPath $seed).Hash -eq $seedHash) 'unchanged'
    Check 'one server process throughout' (!$run.Process.HasExited) "pid $($run.Pid)"
    $outcome = if ($failures.Count) { 'FAIL' } else { 'VERIFIED' }
} catch {
    [void]$failures.Add($_.Exception.Message); Step "FAILED: $($_.Exception.Message) $(($_.ScriptStackTrace -split "`n")[0])"
} finally {
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter 'Status|Startup|Steam|ready|Noah|menu|Save path|Initialization|Seeded|town' -TraceFilter 'fail' } catch { Step "stop failed: $($_.Exception.Message)"; [void]$failures.Add('stop failed') } }
    if ($ctx.ModErrorCount) { $outcome = 'FAIL' }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early' -AuditModes @('-noah-failure-audit') `
        -Expectations @('Any single failing condition keeps the server unready and hellos unanswered; it is ready only once all hold.') `
        -Observed ([ordered]@{ checks = $checks; gates = $gates }) -Failures ($failures.ToArray()) `
        -CoverageGaps @('Conditions are broken by the isolated test driver. The hello is the network probe''s; players'' games join from step 04.')
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
