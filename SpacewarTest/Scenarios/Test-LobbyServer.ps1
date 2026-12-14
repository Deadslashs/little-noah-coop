# v0.5.0-b lobby check: a Steam lobby points to the headless server's own Steam ID, and the server
# never takes a player slot. Runs the real server (SpacewarTest\Dual\Server, as Test-HeadlessServer.ps1)
# and two stand-ins built from SpacewarTest\SteamServerTest:
#   lobby: P1's game. Friends-only lobby with 2 slots (P1 and P2), pointed at the server's Steam ID,
#          which the server writes to NoahServer-steam.txt in its profile.
#   join:  P2. Knows only the lobby ID, finds the server through the lobby and needs its answer.
# Then the server is stopped as in a crash and started again: it comes back with a new Steam ID, the
# lobby is pointed again, and a second join must reach the new ID.
# On one PC both stand-ins use P1's own Steam account; a second account is the two-PC test (v0.5.1-b).
# Evidence (every 17-digit Steam ID masked to its last 4 digits) in
# SpacewarTest\Evidence\v0.5.0-b-lobby\<time>\. Testing only; see docs/TESTING.md.
param([int]$LobbySeconds = 600)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$dir = Join-Path $root 'SpacewarTest\Dual\Server'
$modLog = "$dir\BepInEx\LogOutput.log"; $serverLog = "$dir\BepInEx\NoahCoop-server.log"; $phaseLog = "$dir\BepInEx\NoahCoop-phase.log"
$real = Join-Path $env:USERPROFILE 'AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
$evidence = New-Item -ItemType Directory -Force (Join-Path $root "SpacewarTest\Evidence\v0.5.0-b-lobby\$stamp")
$run = New-Item -ItemType Directory -Force (Join-Path $env:TEMP "noah-lobby-test\$stamp")
$x = New-Item -ItemType Directory -Force "$run\exchange"
# If the script stops early, stop only what it started.
trap {
    foreach ($q in $script:p, $script:lobby) { if ($q -and !$q.HasExited) { Stop-Process -Id $q.Id -Force -EA 0; "stopped pid $($q.Id) after an error" | Out-Host } }
    break
}
function Log($m) { $l = "$((Get-Date).ToUniversalTime().ToString('O')) $m"; $l | Out-Host; Add-Content "$evidence\steps.log" $l }
function Hashes($folder) { Get-ChildItem $folder -Filter *.sav | Sort Name | % { "$($_.Name) $((Get-FileHash $_.FullName).Hash)" } }
function Srv { Get-Content $serverLog -EA 0 }
function WaitFor($p, $source, $pattern, $sec) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) {
        if (((& $source) | Select -Last 300) -match $pattern) { return $true }
        if ($p.HasExited) { Log "process $($p.Id) exited (code $($p.ExitCode))"; return $false }
        Start-Sleep -Milliseconds 1000
    }
    $false
}

if (Get-Process LittleNoah -EA 0) { throw 'Close every copy of Little Noah first.' }
if (!(Test-Path "$dir\LittleNoah.exe")) { & (Join-Path $root 'SpacewarTest\New-ServerCopy.ps1') }
dotnet build (Join-Path $root 'SpacewarTest\SteamServerTest') -c Release -o "$run\bin" -v q -nologo | Out-Null
if ($LASTEXITCODE) { throw 'Building the stand-ins failed.' }
Copy-Item (Join-Path $root 'LittleNoah_Data\Plugins\x86_64\steam_api64.dll') "$run\bin"   # the game's own Steam library, never kept in git
Set-Content "$run\bin\steam_appid.txt" '1883260' -NoNewline
$tool = "$run\bin\SteamServerTest.exe"
Copy-Item "$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll" "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll" -Force
Remove-Item "$dir\SpacewarTest\GameDriver\command.txt" -EA 0
$build = (Get-FileHash "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll").Hash.Substring(0, 12)
$before = Hashes $real
$serverProfile = New-Item -ItemType Directory -Force "$dir\Profiles\lobby-$stamp"
Copy-Item "$root\SpacewarTest\FreshSave\*.sav" $serverProfile
$idFile = "$serverProfile\NoahServer-steam.txt"
$env:SteamAppId = '1883260'; $env:SteamGameId = '1883260'
foreach ($v in 'NOAH_DUAL', 'NOAH_QA_INPUT', 'NOAH_GOD', 'NOAH_LOAD', 'NOAH_SESSION', 'NOAH_BRIDGE') { Remove-Item "env:$v" -EA 0 }
Log "build $build; profile lobby-$stamp; no seed"

function Start-Server($n) {
    foreach ($f in $modLog, $serverLog, $phaseLog) { Remove-Item $f -EA 0 }
    $p = Start-Process "$dir\LittleNoah.exe" -WorkingDirectory $dir -PassThru `
        -ArgumentList "-batchmode -nographics -logFile `"$run\unity-run$n.log`" -noah-server `"$serverProfile`""
    Log "run ${n}: server started without graphics, pid $($p.Id)"; $p
}
function Stop-Server($p, $n) {
    if (!$p.HasExited) { Stop-Process -Id $p.Id -Force; $p.WaitForExit(20000) | Out-Null }
    Start-Sleep 2
    Copy-Item $modLog "$evidence\mod-run$n.log" -EA 0; Copy-Item $serverLog "$evidence\server-run$n.log" -EA 0
}
function Join($n) {
    $j = Start-Process $tool -ArgumentList 'join', "`"$x`"" -WorkingDirectory "$run\bin" -NoNewWindow -PassThru `
        -RedirectStandardOutput "$evidence\join$n.log" -RedirectStandardError "$run\join$n.err"
    $null = $j.Handle   # keeps the exit code readable after it ends
    if (!$j.WaitForExit(120000)) { $j.Kill() }
    Log "join ${n}: exit $($j.ExitCode); $((Get-Content "$evidence\join$n.log" -EA 0 | Select -Last 2) -join ' / ')"
    $j.ExitCode
}
function LoggedOn { WaitFor $script:p ${function:Srv} 'Steam ID is written|Steam: game server (init failed|could not start)|no anonymous login' 120 }

# Run 1: the server logs on, P1's stand-in makes the lobby and points it at the server.
$script:p = Start-Server 1
$on1 = LoggedOn; Log "run 1 logged on and wrote its Steam ID: $on1"
$script:lobby = Start-Process $tool -ArgumentList 'lobby', "`"$x`"", "`"$idFile`"", $LobbySeconds -WorkingDirectory "$run\bin" -NoNewWindow -PassThru `
    -RedirectStandardOutput "$evidence\lobby.log" -RedirectStandardError "$run\lobby.err"
$null = $script:lobby.Handle
$t = (Get-Date).AddSeconds(90); while (!(Test-Path "$x\lobby.id") -and (Get-Date) -lt $t -and !$script:lobby.HasExited) { Start-Sleep 1 }
Log "lobby ready: $(Test-Path "$x\lobby.id")"
$town = WaitFor $script:p ${function:Srv} 'In town' 150; Log "run 1 in town: $town"
$join1 = Join 1

# Run 2: stopped as in a crash, started again with a new Steam ID; the lobby must follow it.
Stop-Server $script:p 1
Remove-Item $idFile -EA 0   # a crash leaves the old ID behind; the launcher clears it before a restart
$script:p = Start-Server 2
$on2 = LoggedOn; Log "run 2 logged on and wrote its Steam ID: $on2"
$t = (Get-Date).AddSeconds(30); while (!((Get-Content "$evidence\lobby.log" -EA 0) -match 're-pointed') -and (Get-Date) -lt $t) { Start-Sleep 1 }
$join2 = Join 2

New-Item "$x\stop" -ItemType File | Out-Null
if (!$script:lobby.WaitForExit(30000)) { $script:lobby.Kill() }
Stop-Server $script:p 2

# Steam's library prints full Steam IDs; keep only the last 4 digits of every 17-digit number.
Get-ChildItem $evidence -File | % { (Get-Content $_.FullName -Raw) -replace '\b\d{13}(\d{4})\b', '...$1' | Set-Content $_.FullName -NoNewline }
$after = Hashes $real
$s1 = Get-Content "$evidence\server-run1.log" -EA 0; $s2 = Get-Content "$evidence\server-run2.log" -EA 0
$lobbyLog = Get-Content "$evidence\lobby.log" -EA 0; $j1 = Get-Content "$evidence\join1.log" -EA 0; $j2 = Get-Content "$evidence\join2.log" -EA 0
function Last4($lines) { $m = [regex]::Match(($lines -join "`n"), 'logged on anonymously.*?id \.\.\.(\d{4})'); if ($m.Success) { $m.Groups[1].Value } }
$id1 = Last4 $s1; $id2 = Last4 $s2
$r = [ordered]@{
    serverId1               = $id1
    serverId2               = $id2
    newIdAfterRestart       = $id1 -and $id2 -and $id1 -ne $id2
    lobbyCreated            = [bool]($lobbyLog -match 'Lobby created: type 8, .*friends only, 2 slots; owner is P1.s account: True')
    lobbyPointedRun1        = [bool]($lobbyLog -match "Lobby points to the server type 4, \.\.\.$id1; the lobby reads back type 4, \.\.\.$id1`: True")
    lobbyRepointedRun2      = [bool]($lobbyLog -match "Lobby points to the server type 4, \.\.\.$id2 \(re-pointed.*reads back type 4, \.\.\.$id2`: True")
    membersSeen             = @($lobbyLog | ? { $_ -match 'Lobby members:|At the end:' } | % { $_ -replace '^\S+ ', '' })
    serverNeverMember       = !($lobbyLog -match 'the server is a member: True') -and [bool]($lobbyLog -match 'the server is a member: False')
    slotFreeForP2           = [bool]($lobbyLog -match 'At the end: 1 of 2 members')
    join1FoundServer        = [bool]($j1 -match "Found the server through the lobby: type 4, \.\.\.$id1\.")
    join1Answered           = [string](($j1 -match 'PASS: the server answered') -replace '^\S+ ', '')
    join2FoundNewServer     = [bool]($j2 -match "Found the server through the lobby: type 4, \.\.\.$id2\.")
    join2Answered           = [string](($j2 -match 'PASS: the server answered') -replace '^\S+ ', '')
    serverRun1              = @($s1 | ? { $_ -match 'Steam: (connection|hello)' } | % { $_ -replace '^\S+ ', '' })
    serverRun2              = @($s2 | ? { $_ -match 'Steam: (connection|hello)' } | % { $_ -replace '^\S+ ', '' })
    exitCodes               = "join1 $join1, join2 $join2, lobby $($script:lobby.ExitCode)"
    realSaveUnchanged       = (($before -join "`n") -eq ($after -join "`n"))
    exceptions              = @(Get-Content "$evidence\mod-run1.log", "$evidence\mod-run2.log" -EA 0 | ? { $_ -match 'Exception|\[Error' }).Count
}
$pass = $on1 -and $on2 -and $r.newIdAfterRestart -and $r.lobbyCreated -and $r.lobbyPointedRun1 -and $r.lobbyRepointedRun2 -and
    $r.serverNeverMember -and $r.slotFreeForP2 -and $r.join1FoundServer -and $r.join1Answered -and $r.join2FoundNewServer -and
    $r.join2Answered -and $join1 -eq 0 -and $join2 -eq 0 -and $script:lobby.ExitCode -eq 0 -and
    @($r.serverRun1 -match 'hello from a player').Count -ge 1 -and @($r.serverRun2 -match 'hello from a player').Count -ge 1 -and
    $r.realSaveUnchanged -and $r.exceptions -eq 0
[pscustomobject]$r | ConvertTo-Json -Depth 3 | Set-Content "$evidence\summary.json"
[pscustomobject]$r | Format-List | Out-String -Width 220 | Out-Host
"RESULT: " + $(if ($pass) { 'PASS' } else { 'FAIL' }) | Tee-Object -Append "$evidence\summary.txt"
Remove-Item -Recurse -Force $serverProfile -EA 0
if ($pass) { Remove-Item -Recurse -Force $run -EA 0 } else { "Kept for a look: $run (Unity logs, stand-in errors)" | Out-Host }
if (!$pass) { exit 1 }
