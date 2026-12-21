# v0.5.1-b step 01: one server and two players' games, each with its own copy, profile, save folder and logs.
# Used by Start-Dual.ps1 (-Server and -Stop). Testing only; nothing here ships. See docs/TESTING.md.
#
# Every launch is one run: SpacewarTest\runs\three-<session>\ (not in git) holds
#   run.json     the run's processes (pid, start time, path), builds, startup order, folders and save hashes
#   events.log   the startup order with times
#   <Role>\      after the stop: that game's logs and a copy of its saves
# run.json is written after every change, so Stop-ThreeGames can clean up after a launcher that was killed.
# Only processes recorded there are ever stopped, and only while pid and start time (and path, once readable) still match.

$ThreeRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ThreeBase = Join-Path $PSScriptRoot 'Dual'
$ThreeRuns = Join-Path $PSScriptRoot 'runs'
$ThreeRealSaves = Join-Path $env:USERPROFILE 'AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise'

function Save-ThreeRun($Run) {
    $file = Join-Path $Run.folder 'run.json'
    [IO.File]::WriteAllText("$file.tmp", ($Run | ConvertTo-Json -Depth 8))
    Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
}
function Write-ThreeEvent($Run, [string]$Text) {
    $line = "$([DateTime]::UtcNow.ToString('O')) $Text"
    Add-Content -LiteralPath (Join-Path $Run.folder 'events.log') -Value $line
    Write-Host $line
}
# name -> SHA-256 of every save in a folder, with any subfolders
function Get-ThreeSaves([string]$Folder) {
    $map = [ordered]@{}
    if (Test-Path -LiteralPath $Folder) {
        foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Recurse -File -Filter *.sav | Sort-Object FullName)) {
            $map[$f.FullName.Substring($Folder.TrimEnd('\').Length + 1)] = (Get-FileHash -LiteralPath $f.FullName).Hash
        }
    }
    return $map
}
function Get-ThreeLogs([string]$Role) {
    $dir = Join-Path $ThreeBase $Role
    $logs = [ordered]@{
        'mod.log'   = Join-Path $dir 'BepInEx\LogOutput.log'
        'phase.log' = Join-Path $dir 'BepInEx\NoahCoop-phase.log'
        'hang.log'  = Join-Path $dir 'BepInEx\NoahCoop-hang.log'
        'trace.log' = Join-Path $dir 'SpacewarTest\GameDriver\trace.log'
    }
    if ($Role -eq 'Server') { $logs['server.log'] = Join-Path $dir 'BepInEx\NoahCoop-server.log' }
    return $logs
}
# A missing file reads as empty. The games keep some logs open for writing, so the read must allow that.
function Read-ThreeText([string]$Path) {
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try {
        $file = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite,Delete')
        try { return [IO.StreamReader]::new($file).ReadToEnd() } finally { $file.Dispose() }
    } catch [IO.IOException] { return '' }   # being replaced right now: the next poll reads it
}
function Get-ThreeStatus($Run) {
    $slot = Join-Path $Run.serverProfile 'slot-1'
    $current = Read-ThreeText (Join-Path $slot 'current\NoahServer-status.txt')
    if ($current) { return $current }
    return Read-ThreeText (Join-Path $slot 'waiting\NoahServer-status.txt')
}

# The recorded process, or nothing when it has ended or the pid now belongs to something else.
function Get-ThreeProcess($Entry) {
    $p = Get-Process -Id $Entry.pid -ErrorAction SilentlyContinue
    if (!$p) { return $null }
    try {
        if ($p.HasExited -or $p.StartTime.ToUniversalTime().Ticks -ne [long]$Entry.startTicks) { return $null }
        # Windows cannot tell the path of a process in its first milliseconds; pid and exact start time already identify it.
        if ($p.Path -and $p.Path -ne $Entry.path) { return $null }
    } catch { return $null }
    return $p
}
function Get-ThreeEntry($Run, [string]$Role) { @($Run.processes | Where-Object { $_.role -eq $Role }) | Select-Object -First 1 }

# Starts one game with exactly the given NOAH_* variables; the caller's environment is put back afterwards.
function Start-ThreeProcess($Run, [string]$Role, [string]$Arguments, [hashtable]$Variables) {
    $dir = Join-Path $ThreeBase $Role
    $exe = Join-Path $dir 'LittleNoah.exe'
    $Variables = $Variables + @{ SteamAppId = '1883260'; SteamGameId = '1883260' }
    $names = @(@(Get-ChildItem Env: | Where-Object Name -like 'NOAH_*' | ForEach-Object Name) + @($Variables.Keys) | Sort-Object -Unique)
    $before = @{}
    foreach ($n in $names) { $before[$n] = [Environment]::GetEnvironmentVariable($n) }
    try {
        foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $Variables[$n]) }
        $p = Start-Process -FilePath $exe -WorkingDirectory $dir -ArgumentList $Arguments -WindowStyle Hidden -PassThru
    } finally { foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $before[$n]) } }
    $null = $p.Handle
    $Run.processes = @($Run.processes) + @([pscustomobject][ordered]@{
        role = $Role; pid = $p.Id; startTicks = $p.StartTime.ToUniversalTime().Ticks
        startedUtc = [DateTime]::UtcNow.ToString('O'); path = $exe; arguments = $Arguments; stoppedUtc = $null; how = $null })
    $Run.startupOrder = @($Run.startupOrder) + @($Role)
    Save-ThreeRun $Run
    Write-ThreeEvent $Run "$Role started, pid $($p.Id)"
    return $p
}

# Waits for $Condition while every game started so far must stay alive.
function Wait-ThreeGames($Run, [string]$What, [int]$Seconds, [scriptblock]$Condition) {
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        foreach ($e in @($Run.processes)) { if (!(Get-ThreeProcess $e)) { throw "$($e.role) closed while waiting for $What" } }
        $value = & $Condition
        if ($value) { return $value }
        Start-Sleep -Milliseconds 500
    }
    throw "Timed out after $Seconds s waiting for $What"
}

function Start-ThreeServer($Run, [switch]$Fail) {
    $p1Save = Join-Path $Run.saves.Host 'SaveData00.sav'
    $slotHash = (Get-FileHash -LiteralPath (Join-Path $Run.template 'SaveData00.sav')).Hash
    $systemHash = (Get-FileHash -LiteralPath (Join-Path $Run.template 'SystemSave.sav')).Hash
    # A forced failure gives the server a template hash that cannot match: its own startup check refuses it.
    if ($Fail) { $slotHash = '0' * 64; Write-ThreeEvent $Run 'forcing the server launch to fail (wrong template hash)' }
    $log = Join-Path $Run.folder 'Server-unity.log'
    $arguments = "-batchmode -nographics -logFile `"$log`" -noah-sessions `"$($Run.serverProfile)`" -noah-slot 1 -noah-seed `"$p1Save`" " +
        "-noah-session-template `"$($Run.template)`" -noah-template $slotHash -noah-system-template $systemHash -noah-playthrough-store `"$($Run.store)`""
    [void](Start-ThreeProcess $Run 'Server' $arguments @{})
}
function Test-ThreeServerState($Run, [string]$State) {
    $status = Get-ThreeStatus $Run
    if ($status -match 'state=blocked') { throw "The server stopped its startup: $($status -replace '\s+', ' ')" }
    return $status -match "state=$State\b"
}

function Start-ThreePlayer($Run, [string]$Role, [switch]$Fail, [scriptblock]$OnPlayer) {
    $load = Test-Path -LiteralPath (Join-Path $Run.saves.$Role 'SaveData00.sav')
    $variables = @{
        NOAH_SESSION = $Run.session; NOAH_PORT = [string]$Run.port; NOAH_WIDTH = [string]$Run.width; NOAH_HEIGHT = [string]$Run.height
        NOAH_QA_INPUT = '1'; NOAH_BRIDGE = '0'; NOAH_GOD = $(if ($Run.god) { '1' } else { '0' }); NOAH_LOAD = $(if ($load) { '1' } else { '0' }); NOAH_DUAL = $Role
    }
    if (!$load) { $variables.NOAH_NATIVE_INTRO = '1' }   # a new file plays the game's own introduction
    $log = Join-Path $Run.folder "$Role-unity.log"
    $p = Start-ThreeProcess $Run $Role "-screen-fullscreen 0 -screen-width $($Run.width) -screen-height $($Run.height) -logFile `"$log`"" $variables
    if ($Fail) { Write-ThreeEvent $Run "forcing the $Role launch to fail (closing its process)"; Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(15000) }
    # The driver moves the game's save folder before the game reads it. Without this line the game may be on the real saves.
    $trace = (Get-ThreeLogs $Role)['trace.log']
    [void](Wait-ThreeGames $Run "$Role to confirm its own save folder" 120 {
        $t = Read-ThreeText $trace
        if ($t -match 'Save path verified=False') { throw "$Role is not on its own save folder" }
        $t -match "Save path verified=True .*$($Run.session)" })
    Write-ThreeEvent $Run "$Role uses its own save folder"
    if ($OnPlayer) { & $OnPlayer $Role $p | Out-Null }
}

# Server first. With a save past the introduction, both games wait until the server is ready. With -Tutorial, P1 starts a
# new file as soon as the server waits for it, and P2 is held until the server is ready. -EarlyJoin starts P2 before
# the server is ready instead, for rejection tests.
function Start-ThreeGames {
    param([switch]$Candidate, [string]$SeedSave, [switch]$God, [switch]$Tutorial, [switch]$EarlyJoin, [string]$FailLaunch,
          [int]$ReadyTimeout, [int]$Width, [int]$Height, [string]$Session, [scriptblock]$OnPlayer)
    if (Get-Process LittleNoah -ErrorAction SilentlyContinue) { throw 'Close every copy of Little Noah first (Start-Dual.ps1 -Stop <session> closes a three-game run).' }
    if (!(Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Desktop Steam must be running.' }
    if (!$SeedSave) { $SeedSave = Join-Path $PSScriptRoot 'FreshSave' }
    $SeedSave = (Resolve-Path -LiteralPath $SeedSave).Path
    $fresh = Join-Path $PSScriptRoot 'FreshSave'
    foreach ($f in (Join-Path $SeedSave 'SaveData00.sav'), (Join-Path $fresh 'SaveData00.sav'), (Join-Path $fresh 'SystemSave.sav')) {
        if (!(Test-Path -LiteralPath $f)) { throw "Missing $f" } }
    $roles = 'Server', 'Host', 'Guest'
    foreach ($r in $roles) { if (!(Test-Path -LiteralPath (Join-Path $ThreeBase "$r\LittleNoah.exe"))) { throw "Missing the $r game copy (see docs/TESTING.md)." } }
    if ($Session) { $Session = [guid]::Parse($Session).ToString('N') } else { $Session = [guid]::NewGuid().ToString('N') }
    $folder = Join-Path $ThreeRuns "three-$Session"
    if (Test-Path -LiteralPath $folder) { throw "Run $Session already exists" }
    $profiles = Join-Path $ThreeBase "Server\Profiles\three-$Session"
    New-Item -ItemType Directory -Path $folder, $profiles | Out-Null

    $run = [pscustomobject][ordered]@{
        session = $Session; state = 'starting'; mode = $(if ($Tutorial) { 'tutorial' } else { 'seeded' }); earlyJoin = [bool]$EarlyJoin
        failLaunch = $FailLaunch; god = [bool]$God; error = $null; startedUtc = [DateTime]::UtcNow.ToString('O')
        folder = $folder; serverProfiles = $profiles; serverProfile = (Join-Path $profiles 'sessions'); template = (Join-Path $profiles 'template')
        store = (Join-Path $ThreeBase 'Host\BepInEx\config\NoahCoop-playthroughs.txt'); seedSave = $SeedSave
        port = (Get-Random -Minimum 31000 -Maximum 46000); width = $Width; height = $Height
        saves = [pscustomobject][ordered]@{ Host = (Join-Path $ThreeBase "Host\TestSaves\$Session"); Guest = (Join-Path $ThreeBase "Guest\TestSaves\$Session") }
        builds = $null; startupOrder = @(); processes = @()
        originals = [pscustomobject][ordered]@{ before = $null; after = $null; unchanged = $null }
        atLaunch = $null; atReady = $null; atStop = $null; captured = $false
    }
    Save-ThreeRun $run
    try {
        $run.originals.before = [ordered]@{ real = (Get-ThreeSaves $ThreeRealSaves); seed = (Get-ThreeSaves $SeedSave) }
        # The same mod and driver in all three copies.
        $mod = if ($Candidate) { "$ThreeRoot\NoahCoop\bin\Release\net6.0\NoahCoop.dll" } else { "$ThreeRoot\BepInEx\plugins\NoahCoop\NoahCoop.dll" }
        $driver = "$PSScriptRoot\GameDriver\bin\Release\net6.0\NoahTestDriver.dll"
        $prior = New-Item -ItemType Directory -Path (Join-Path $folder 'prior')
        $builds = [ordered]@{}
        foreach ($r in $roles) {
            $plugins = Join-Path $ThreeBase "$r\BepInEx\plugins"
            New-Item -ItemType Directory -Force -Path "$plugins\NoahCoop", "$plugins\NoahTestDriver", (Join-Path $ThreeBase "$r\SpacewarTest\GameDriver") | Out-Null
            Copy-Item -LiteralPath $mod -Destination "$plugins\NoahCoop\NoahCoop.dll" -Force
            Copy-Item -LiteralPath $driver -Destination "$plugins\NoahTestDriver\NoahTestDriver.dll" -Force
            $builds[$r] = [ordered]@{ mod = (Get-FileHash "$plugins\NoahCoop\NoahCoop.dll").Hash; driver = (Get-FileHash "$plugins\NoahTestDriver\NoahTestDriver.dll").Hash }
            # Logs and commands of earlier runs must never be read as this run's.
            foreach ($log in @((Get-ThreeLogs $r).Values) + @(Join-Path $ThreeBase "$r\SpacewarTest\GameDriver\command.txt")) {
                if (Test-Path -LiteralPath $log) { Move-Item -LiteralPath $log -Destination (Join-Path $prior "$r-$(Split-Path $log -Leaf)") }
            }
        }
        $run.builds = $builds
        # Each game's own saves. The server gets a template and only reads P1's save.
        New-Item -ItemType Directory -Path $run.saves.Host, $run.saves.Guest, $run.serverProfile, $run.template | Out-Null
        foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item -LiteralPath (Join-Path $fresh $f) -Destination $run.template }
        if (!$Tutorial) {
            Get-ChildItem -LiteralPath $SeedSave -Filter *.sav | Copy-Item -Destination $run.saves.Host
            # P1's game records a playthrough ID when it saves. A copied save needs one too, as if P1 had played it before.
            $key = [IO.Path]::GetFullPath($run.saves.Host).ToUpperInvariant() + '|1'
            [IO.File]::AppendAllText($run.store, "$key`t$([guid]::NewGuid().ToString('N'))`t$([DateTimeOffset]::UtcNow.ToString('O'))$([Environment]::NewLine)")
        }
        Get-ChildItem -LiteralPath $SeedSave -Filter *.sav | Copy-Item -Destination $run.saves.Guest
        $run.atLaunch = [ordered]@{ Host = (Get-ThreeSaves $run.saves.Host); Guest = (Get-ThreeSaves $run.saves.Guest) }
        Save-ThreeRun $run

        Start-ThreeServer $run -Fail:($FailLaunch -eq 'Server')
        # A second game started before the server's Steam login can keep the server out (v0.5.0-b step 07).
        $steam = { (Read-ThreeText (Get-ThreeLogs 'Server')['server.log']) -match 'Steam: logged on' }
        if ($EarlyJoin) {
            [void](Wait-ThreeGames $run 'the server''s Steam login' 180 $steam)
            if (Test-ThreeServerState $run 'ready') { throw 'The server was ready before P2 could try to join early' }
            Write-ThreeEvent $run "early join: starting P2 before the server is ready ($((Get-ThreeStatus $run) -replace '\s+', ' '))"
            Start-ThreePlayer $run 'Guest' -Fail:($FailLaunch -eq 'Guest') -OnPlayer $OnPlayer
        }
        if ($Tutorial) {
            [void](Wait-ThreeGames $run 'the server to wait for P1' 180 { Test-ThreeServerState $run 'waiting' })
            Write-ThreeEvent $run 'server waiting for P1''s introduction'
            [void](Wait-ThreeGames $run 'the server''s Steam login' 120 $steam)
            Start-ThreePlayer $run 'Host' -Fail:($FailLaunch -eq 'Host') -OnPlayer $OnPlayer
        }
        [void](Wait-ThreeGames $run 'the server to be ready' $ReadyTimeout { Test-ThreeServerState $run 'ready' })
        # In a seeded run only the server has run so far, so any change to the players' saves is its doing.
        $run.atReady = [ordered]@{ Host = (Get-ThreeSaves $run.saves.Host); Guest = (Get-ThreeSaves $run.saves.Guest) }
        Write-ThreeEvent $run 'server ready'
        if (!$Tutorial) { Start-ThreePlayer $run 'Host' -Fail:($FailLaunch -eq 'Host') -OnPlayer $OnPlayer }
        if (!$EarlyJoin) { Start-ThreePlayer $run 'Guest' -Fail:($FailLaunch -eq 'Guest') -OnPlayer $OnPlayer }
        $run.state = 'running'
        Save-ThreeRun $run
        Write-ThreeEvent $run "all three games running; stop them with Start-Dual.ps1 -Stop $Session"
        return $run
    } catch {
        $why = $_.Exception.Message
        Write-ThreeEvent $run "launch failed: $why"
        $run.state = 'failed'; $run.error = $why
        Save-ThreeRun $run
        [void](Stop-ThreeGames -Session $Session)
        throw "Launch failed: $why. Only this run's processes were stopped; logs are in $folder"
    }
}

function Read-ThreeRun([string]$Session) {
    $file = Join-Path $ThreeRuns "three-$([guid]::Parse($Session).ToString('N'))\run.json"
    if (!(Test-Path -LiteralPath $file)) { throw "No three-game run $Session" }
    return Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
}

# Players first, then the server. Then collects all three games' logs and saves and removes the run's test profiles.
function Stop-ThreeGames([string]$Session) {
    $run = Read-ThreeRun $Session
    if ($run.captured) { Write-Host "Run $($run.session) is already stopped."; return $run }
    foreach ($e in @(@($run.processes | Where-Object role -ne 'Server') + @($run.processes | Where-Object role -eq 'Server'))) {
        $p = Get-ThreeProcess $e
        if (!$p) { if (!$e.how) { $e.how = 'already closed' } }
        else {
            $null = $p.Handle
            $e.how = 'closed'
            if ($e.role -eq 'Server' -or !$p.CloseMainWindow() -or !$p.WaitForExit(20000)) {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                $e.how = 'stopped'
                if (!$p.WaitForExit(20000)) { throw "$($e.role) (pid $($e.pid)) did not stop. Its logs and saves were left in place." }
            }
        }
        $e.stoppedUtc = [DateTime]::UtcNow.ToString('O')
        Write-ThreeEvent $run "$($e.role) $($e.how), pid $($e.pid)"
        Save-ThreeRun $run
    }
    Start-Sleep -Seconds 1
    $sources = [ordered]@{ Server = $run.serverProfile; Host = $run.saves.Host; Guest = $run.saves.Guest }
    $hashes = [ordered]@{}
    foreach ($r in $sources.Keys) {
        $out = New-Item -ItemType Directory -Force -Path (Join-Path $run.folder $r)
        if (Get-ThreeEntry $run $r) {
            foreach ($log in (Get-ThreeLogs $r).GetEnumerator()) { if (Test-Path -LiteralPath $log.Value) { Copy-Item -LiteralPath $log.Value -Destination (Join-Path $out $log.Key) -Force } }
        }
        $hashes[$r] = Get-ThreeSaves $sources[$r]
        if (Test-Path -LiteralPath $sources[$r]) { Copy-Item -LiteralPath $sources[$r] -Destination (Join-Path $out 'saves') -Recurse -Force }
        $copied = Get-ThreeSaves (Join-Path $out 'saves')
        if (($copied | ConvertTo-Json) -cne ($hashes[$r] | ConvertTo-Json)) { throw "$r's saves could not be captured. They were left in place." }
    }
    $run.atStop = $hashes
    $before = $run.originals.before
    if ($before) {
        $run.originals.after = [ordered]@{ real = (Get-ThreeSaves $ThreeRealSaves); seed = (Get-ThreeSaves $run.seedSave) }
        $run.originals.unchanged = ($before | ConvertTo-Json -Depth 4) -ceq ($run.originals.after | ConvertTo-Json -Depth 4)
        if (!$run.originals.unchanged) { Write-ThreeEvent $run 'WARNING: the original saves changed during this run' }
    }
    # Everything is captured: remove this run's test profiles and its lines in the Host copy's ID store.
    if (Test-Path -LiteralPath $run.store) {
        $lines = @([IO.File]::ReadAllLines($run.store)); $keep = @($lines | Where-Object { $_ -notlike "*\$($run.session)|*" })
        if ($keep.Count -ne $lines.Count) { [IO.File]::WriteAllLines($run.store, [string[]]$keep) }
    }
    foreach ($d in $run.saves.Host, $run.saves.Guest, $run.serverProfiles) {
        if ($d -like "$ThreeBase\*$($run.session)" -and (Test-Path -LiteralPath $d)) { Remove-Item -LiteralPath $d -Recurse -Force }
    }
    $run.captured = $true
    if ($run.state -ne 'failed') { $run.state = 'stopped' }
    Save-ThreeRun $run
    Write-ThreeEvent $run "logs and saves collected in $($run.folder); original saves unchanged: $($run.originals.unchanged)"
    return $run
}
