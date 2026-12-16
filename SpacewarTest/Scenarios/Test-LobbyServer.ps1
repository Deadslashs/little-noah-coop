# v0.5.0-b lobby check: a Steam lobby points to the headless server's own Steam ID, and the server
# never takes a player slot. Runs the isolated server (SpacewarTest\Dual\Server) and two stand-ins
# from SpacewarTest\SteamServerTest through ServerCommon.ps1.
param([int]$LobbySeconds = 600, [string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '12' -Scenario 'LobbyServer' `
    -EvidenceCategory 'v0.5.0-b-lobby' `
    -Decisions @('S09', 'S10', 'S32') `
    -WorkPrefix 'lobby' `
    -BuildDirectory $BuildDirectory

function SrvLines { Read-ServerLogLines -Path $ctx.Paths.Server }
function Wait-LoggedOn($rec) {
    try {
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description 'anonymous Steam game-server login' -Seconds 120 -PollMilliseconds 1000 -Condition {
            if (((SrvLines) | Select-Object -Last 300) -match 'Steam ID is written|Steam: game server (init failed|could not start)|no anonymous login') {
                return $true
            }
            return $null
        })
        return $true
    } catch { return $false }
}

$outcome = 'FAIL'
$summaryObj = $null
$lobbyBg = $null
$failures = New-Object System.Collections.ArrayList

try {
    [void](Build-ServerSteamProbe -Context $ctx)
    $exchange = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'exchange') -Force).FullName
    $serverProfile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'profile') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $serverProfile -Force
    $idFile = Join-Path $serverProfile 'NoahServer-steam.txt'

    # Run 1: server logs on, lobby stand-in points at it, join stand-in discovers and reaches it.
    $run1 = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $serverProfile
    $on1 = Wait-LoggedOn $run1
    Write-ServerStep -Context $ctx -Message "run 1 logged on and wrote its Steam ID: $on1"

    $lobbyBg = Invoke-ServerSteamProbe -Context $ctx -Tag 'lobby' -Arguments @('lobby', "`"$exchange`"", "`"$idFile`"", "$LobbySeconds") -PassThru
    $t = (Get-Date).AddSeconds(90)
    while (!(Test-Path -LiteralPath (Join-Path $exchange 'lobby.id') -PathType Leaf) -and (Get-Date) -lt $t -and !$lobbyBg.Process.HasExited) {
        Start-Sleep -Seconds 1
    }
    Write-ServerStep -Context $ctx -Message "lobby ready: $(Test-Path -LiteralPath (Join-Path $exchange 'lobby.id') -PathType Leaf)"

    $town = $false
    try {
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'town arrival' -Seconds 150 -PollMilliseconds 1000 -Condition {
            if ((SrvLines) -match 'In town') { return $true }
            return $null
        })
        $town = $true
    } catch { }
    Write-ServerStep -Context $ctx -Message "run 1 in town: $town"

    $join1Res = Invoke-ServerSteamProbe -Context $ctx -Tag 'join1' -Arguments @('join', "`"$exchange`"") -TimeoutSeconds 120

    # Run 2: crash-stop, clear stale ID file, restart with new Steam ID, verify lobby repoints and join2 succeeds.
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run1 `
        -ServerLogName 'server-run1.log' -ModLogName 'mod-run1.log' -PhaseLogName 'phase-run1.log' -TraceLogName 'driver-run1.log'
    Remove-Item -LiteralPath $idFile -Force -ErrorAction SilentlyContinue

    $run2 = Start-IsolatedServerProcess -Context $ctx -Tag 'run2' -ProfileDir $serverProfile
    $on2 = Wait-LoggedOn $run2
    Write-ServerStep -Context $ctx -Message "run 2 logged on and wrote its Steam ID: $on2"

    $t = (Get-Date).AddSeconds(30)
    while (!((Read-ServerLogLines -Path $lobbyBg.RawOutPath) -match 're-pointed') -and (Get-Date) -lt $t) {
        Start-Sleep -Seconds 1
    }
    $join2Res = Invoke-ServerSteamProbe -Context $ctx -Tag 'join2' -Arguments @('join', "`"$exchange`"") -TimeoutSeconds 120

    New-Item -Path (Join-Path $exchange 'stop') -ItemType File -Force | Out-Null
    $lobbyRes = Complete-ServerSteamProbe -Context $ctx -ProbeRecord $lobbyBg -TimeoutSeconds 30
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run2 `
        -ServerLogName 'server-run2.log' -ModLogName 'mod-run2.log' -PhaseLogName 'phase-run2.log' -TraceLogName 'driver-run2.log'

    $s1 = Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'server-run1.log')
    $s2 = Read-ServerLogLines -Path (Join-Path $ctx.EvidenceDir 'server-run2.log')
    $lobbyLog = $lobbyRes.Lines
    $j1 = $join1Res.Lines
    $j2 = $join2Res.Lines
    function Last4([string[]]$lines) {
        $m = [regex]::Match(($lines -join "`n"), 'logged on anonymously.*?id \.\.\.(\d{4})')
        if ($m.Success) { return $m.Groups[1].Value }
        return $null
    }
    $id1 = Last4 $s1
    $id2 = Last4 $s2

    $afterSnap = Get-SourceSaveSnapshot -RealDir $ctx.RealSaves -EarlyDir $ctx.EarlySaves
    $savesUnchanged = (Compare-SourceSaveSnapshot -Before $ctx.BeforeSaves -After $afterSnap).unchanged

    $summaryObj = [pscustomobject][ordered]@{
        build               = $ctx.Build.noahCoopShort
        probeBuild          = $ctx.Build.steamProbeShort
        serverId1           = $id1
        serverId2           = $id2
        newIdAfterRestart   = [bool]($id1 -and $id2 -and ($id1 -ne $id2))
        lobbyCreated        = [bool]($lobbyLog -match 'Lobby created: type 8, .*friends only, 2 slots; owner is P1.s account: True')
        lobbyPointedRun1    = [bool]($lobbyLog -match "Lobby points to the server type 4, \.\.\.$id1; the lobby reads back type 4, \.\.\.$id1`: True")
        lobbyRepointedRun2  = [bool]($lobbyLog -match "Lobby points to the server type 4, \.\.\.$id2 \(re-pointed.*reads back type 4, \.\.\.$id2`: True")
        membersSeen         = @($lobbyLog | Where-Object { $_ -match 'Lobby members:|At the end:' } | ForEach-Object { $_ -replace '^\S+ ', '' })
        serverNeverMember   = (![bool]($lobbyLog -match 'the server is a member: True')) -and [bool]($lobbyLog -match 'the server is a member: False')
        slotFreeForP2       = [bool]($lobbyLog -match 'At the end: 1 of 2 members')
        join1FoundServer    = [bool]($j1 -match "Found the server through the lobby: type 4, \.\.\.$id1\.")
        join1Answered       = [string](($j1 -match 'PASS: the server answered') -replace '^\S+ ', '')
        join2FoundNewServer = [bool]($j2 -match "Found the server through the lobby: type 4, \.\.\.$id2\.")
        join2Answered       = [string](($j2 -match 'PASS: the server answered') -replace '^\S+ ', '')
        serverRun1          = @($s1 | Where-Object { $_ -match 'Steam: (connection|hello)' } | ForEach-Object { $_ -replace '^\S+ ', '' })
        serverRun2          = @($s2 | Where-Object { $_ -match 'Steam: (connection|hello)' } | ForEach-Object { $_ -replace '^\S+ ', '' })
        exitCodes           = "join1 $($join1Res.ExitCode), join2 $($join2Res.ExitCode), lobby $($lobbyRes.ExitCode)"
        realSaveUnchanged   = $savesUnchanged
        exceptions          = $ctx.ModErrorCount
    }

    $summaryObj | Format-List | Out-String -Width 220 | Out-Host
    $pass = $on1 -and $on2 -and $summaryObj.newIdAfterRestart -and $summaryObj.lobbyCreated -and
            $summaryObj.lobbyPointedRun1 -and $summaryObj.lobbyRepointedRun2 -and
            $summaryObj.serverNeverMember -and $summaryObj.slotFreeForP2 -and
            $summaryObj.join1FoundServer -and [bool]$summaryObj.join1Answered -and
            $summaryObj.join2FoundNewServer -and [bool]$summaryObj.join2Answered -and
            ($join1Res.ExitCode -eq 0) -and ($join2Res.ExitCode -eq 0) -and ($lobbyRes.ExitCode -eq 0) -and
            (@($summaryObj.serverRun1 -match 'hello from a player').Count -ge 1) -and
            (@($summaryObj.serverRun2 -match 'hello from a player').Count -ge 1) -and
            $summaryObj.realSaveUnchanged -and ($summaryObj.exceptions -eq 0)

    if ($pass) {
        $outcome = 'PASS'
    } else {
        $outcome = 'FAIL'
        [void]$failures.Add('Lobby server routing or restart re-pointing predicate failed.')
    }
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add("Unhandled exception: $($_.Exception.Message)")
    throw
} finally {
    if ($lobbyBg -and !$lobbyBg.Stopped) {
        try { [void](Complete-ServerSteamProbe -Context $ctx -ProbeRecord $lobbyBg -TimeoutSeconds 5) } catch { }
    }
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'fresh-unseeded' `
        -SourceSave 'early' `
        -Expectations @(
            'Point a 2-slot friends-only lobby at the anonymous game server without occupying P2 slot.',
            'Discover and reach the server via lobby metadata before and after a forced server restart with a new Steam ID.'
        ) `
        -Observed ($(if ($summaryObj) { $summaryObj } else { @{} })) `
        -Failures ($failures.ToArray()) `
        -CoverageGaps @(
            'Both stand-ins run under P1 Steam account on one PC; second account/PC and S33 friendship admission belong to v0.5.1-b.',
            'S09 readiness gating and in-process S32 service drop are tested separately by Test-ServerFailures.ps1.'
        ) `
        -SummaryObject $summaryObj

    if ($rec.outcome -cne 'PASS') { exit 1 }
}
