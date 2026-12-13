# v0.5.0-b Steam test. Runs the anonymous game server and P1's signed-in client under
# Little Noah's App ID in both startup orders, checks messages both ways, and checks that the
# server stays signed in for 10 s after P1's client closes. Evidence (Steam IDs masked) is kept in
# SpacewarTest/Evidence/v0.5.0-b-steam/<time>/.
param([int]$StaySeconds = 10)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$proj = Join-Path $root 'SpacewarTest\SteamServerTest'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
$evidence = New-Item -ItemType Directory -Force (Join-Path $root "SpacewarTest\Evidence\v0.5.0-b-steam\$stamp")
$run = New-Item -ItemType Directory -Force (Join-Path $env:TEMP "noah-steam-server-test\$stamp")

if (Get-Process LittleNoah -ErrorAction SilentlyContinue) { throw 'Close Little Noah first: P1 is signed in under its App ID during this test.' }
dotnet build $proj -c Release -o "$run\bin" -v q -nologo | Out-Null
if ($LASTEXITCODE) { throw 'Build failed.' }
Copy-Item (Join-Path $root 'LittleNoah_Data\Plugins\x86_64\steam_api64.dll') "$run\bin"   # the game's own Steam library, never kept in git
Set-Content "$run\bin\steam_appid.txt" '1883260' -NoNewline
$env:SteamAppId = '1883260'; $env:SteamGameId = '1883260'
$exe = "$run\bin\SteamServerTest.exe"

function Start-Side($role, $dir, $stay, $order) {
    Start-Process $exe -ArgumentList $role, "`"$dir`"", $stay -WorkingDirectory "$run\bin" -NoNewWindow -PassThru `
        -RedirectStandardOutput "$evidence\$order-$role.log" -RedirectStandardError "$evidence\$order-$role.err"
}
$results = @()
foreach ($order in 'server-first', 'client-first') {
    $x = New-Item -ItemType Directory -Force "$run\$order"
    $first, $second = if ($order -eq 'server-first') { 'server', 'client' } else { 'client', 'server' }
    $stay = @{ server = $StaySeconds; client = 0 }
    $a = Start-Side $first $x $stay[$first] $order
    Start-Sleep -Seconds 3
    $b = Start-Side $second $x $stay[$second] $order
    foreach ($p in $a, $b) { if (!$p.WaitForExit(180000)) { $p.Kill(); } }
    $logs = @{}; foreach ($r in 'server', 'client') { $logs[$r] = Get-Content "$evidence\$order-$r.log" -Raw }
    $clientEnd = [datetime]::Parse((($logs.client -split "`n") | ? { $_ -match ' Done\.' } | Select -First 1).Split(' ')[0], $null, 'RoundtripKind')
    $signedAfter = @(($logs.server -split "`n") | ? { $_ -match 'Still signed in: True' } | ? { [datetime]::Parse($_.Split(' ')[0], $null, 'RoundtripKind') -gt $clientEnd }).Count
    $results += [pscustomobject]@{
        order                 = $order
        serverExit            = $a.ExitCode * [int]($first -eq 'server') + $b.ExitCode * [int]($second -eq 'server')
        clientExit            = $a.ExitCode * [int]($first -eq 'client') + $b.ExitCode * [int]($second -eq 'client')
        serverAnonymous       = $logs.server -match 'App ID 1883260 as type 4'
        clientSignedIn        = $logs.client -match 'App ID 1883260 as type 1'
        bothWays              = ($logs.server -match 'PASS') -and ($logs.client -match 'PASS')
        signedInChecksAfterP1Closed = $signedAfter
    }
}
# Steam's own library prints the full Steam ID to stderr: mask every 17-digit ID in the kept files.
Get-ChildItem $evidence -File | % { (Get-Content $_.FullName -Raw) -replace '\b7656\d{9}(\d{4})\b','...$1' | Set-Content $_.FullName -NoNewline }
$results | ConvertTo-Json | Set-Content "$evidence\summary.json"
$results | Format-Table -AutoSize | Out-String -Width 200
$pass = @($results | ? { $_.serverExit -eq 0 -and $_.clientExit -eq 0 -and $_.serverAnonymous -and $_.clientSignedIn -and $_.bothWays -and $_.signedInChecksAfterP1Closed -ge 3 }).Count -eq 2
"RESULT: " + $(if ($pass) { 'PASS' } else { 'FAIL' }) | Tee-Object -Append "$evidence\summary.txt"
Remove-Item -Recurse -Force $run
if (!$pass) { exit 1 }
