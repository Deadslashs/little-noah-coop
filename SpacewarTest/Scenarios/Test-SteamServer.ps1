# v0.5.0-b Steam test. Runs the anonymous game server and P1's signed-in client under
# Little Noah's App ID in both startup orders via ServerCommon.ps1, checks messages both ways,
# and checks that the server stays signed in after P1's client closes.
param([int]$StaySeconds = 10)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '12' -Scenario 'SteamServer' `
    -EvidenceCategory 'v0.5.0-b-steam' `
    -Decisions @('S10', 'S32') `
    -WorkPrefix 'steam' `
    -SkipServerCopy

$outcome = 'FAIL'
$results = @()
$failures = New-Object System.Collections.ArrayList

try {
    [void](Build-ServerSteamProbe -Context $ctx)

    foreach ($order in @('server-first', 'client-first')) {
        $exchange = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir $order) -Force).FullName
        $first = if ($order -eq 'server-first') { 'server' } else { 'client' }
        $second = if ($order -eq 'server-first') { 'client' } else { 'server' }
        $stayMap = @{ server = $StaySeconds; client = 0 }

        $aRec = Invoke-ServerSteamProbe -Context $ctx -Tag "$order-$first" -Arguments @($first, "`"$exchange`"", "$($stayMap[$first])") -PassThru
        Start-Sleep -Seconds 3
        $bRec = Invoke-ServerSteamProbe -Context $ctx -Tag "$order-$second" -Arguments @($second, "`"$exchange`"", "$($stayMap[$second])") -PassThru

        $aRes = Complete-ServerSteamProbe -Context $ctx -ProbeRecord $aRec -TimeoutSeconds 180
        $bRes = Complete-ServerSteamProbe -Context $ctx -ProbeRecord $bRec -TimeoutSeconds 180

        $serverRes = if ($first -eq 'server') { $aRes } else { $bRes }
        $clientRes = if ($first -eq 'client') { $aRes } else { $bRes }
        $serverLogRaw = ($serverRes.Lines -join "`n")
        $clientLogRaw = ($clientRes.Lines -join "`n")

        $doneLine = $clientRes.Lines | Where-Object { $_ -match ' Done\.' } | Select-Object -First 1
        $signedAfter = 0
        if ($doneLine) {
            $clientEnd = [datetime]::Parse($doneLine.Split(' ')[0], $null, 'RoundtripKind')
            $signedAfter = @($serverRes.Lines | Where-Object { $_ -match 'Still signed in: True' } | Where-Object {
                [datetime]::Parse($_.Split(' ')[0], $null, 'RoundtripKind') -gt $clientEnd
            }).Count
        }

        $results += [pscustomobject][ordered]@{
            order                       = $order
            serverExit                  = $serverRes.ExitCode
            clientExit                  = $clientRes.ExitCode
            serverAnonymous             = [bool]($serverLogRaw -match 'App ID 1883260 as type 4')
            clientSignedIn              = [bool]($clientLogRaw -match 'App ID 1883260 as type 1')
            bothWays                    = [bool](($serverLogRaw -match 'PASS') -and ($clientLogRaw -match 'PASS'))
            signedInChecksAfterP1Closed = $signedAfter
        }
    }

    $results | Format-Table -AutoSize | Out-String -Width 200 | Out-Host
    $pass = (@($results | Where-Object {
        $_.serverExit -eq 0 -and $_.clientExit -eq 0 -and $_.serverAnonymous -and $_.clientSignedIn -and $_.bothWays -and $_.signedInChecksAfterP1Closed -ge 3
    }).Count -eq 2)

    if ($pass) {
        $outcome = 'PASS'
    } else {
        $outcome = 'FAIL'
        [void]$failures.Add('Steam anonymous server / signed-in client exchange failed in at least one launch order.')
    }
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add("Unhandled exception: $($_.Exception.Message)")
    throw
} finally {
    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'standalone-probe' `
        -SourceSave 'none' `
        -Expectations @(
            'Authenticate an anonymous game server (type 4) alongside P1 signed-in client (type 1) under App ID 1883260 in both startup orders.',
            'Exchange P2P packets both ways and keep the server signed in after P1 client exits.'
        ) `
        -Observed ([ordered]@{ orders = $results }) `
        -Failures ($failures.ToArray()) `
        -CoverageGaps @('Standalone Steam library probe; full game server login and in-process drop are covered by Test-HeadlessServer.ps1 and Test-ServerFailures.ps1.') `
        -SummaryObject $results

    if ($rec.outcome -cne 'PASS') { exit 1 }
}
