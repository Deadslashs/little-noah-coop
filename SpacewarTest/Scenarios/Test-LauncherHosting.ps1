# v0.5.1-b step 02 (S09, S37, D8): Join Friend and Host Co-op from the real launcher window, with P1's
# game opened by the launcher. The launcher runs on the P1 test copy (SpacewarTest\Dual\Host) with its own data folder.
# P1's game uses an isolated profile under Dual\Host\TestSaves.
#   join      a wrong lobby ID starts nothing; a full one opens the game, which reads it; no server
#   host      Host Co-op clicked three times, with Join clicked too: one server, one watchdog, one game,
#             opened after the server's Steam login. A second server started on the same session is refused
#   failed    a start that fails, then a retry: the checkpoints stay as they were and the same session resumes
#   occupied  hosting against a session another server owns: refused before and after the slot choice, nothing changes
#   -Part Tutorial (v0.5.1-b step 03; S09, S18, S19): P1 is already playing the introduction in their own game when Host
#             Co-op is clicked. The server waits, follows P1's first save and becomes ready. Nothing is restarted
#   -Part Lobby (v0.5.1-b step 04; S09, S32, D7): P1's game makes the lobby for the hosted server; P2's game (Dual\Guest)
#             finds the server through it. Missing, malformed and old IDs, a lost Steam login, a crash and Stop Hosting
#   -Part Access (v0.5.1-b step 05; S18, S33, S35, D8): whom the server lets join: versions, Steam account, friendship,
#             invitation and each player's own tutorial, one at a time (WhoCanJoin.ps1)
#   -Part Slots (v0.5.1-b step 06; S09, S16, S18, S33, D7): both games come into the world: two slots, one character each;
#             early, duplicate and third players stay out (TwoPlayers.ps1)
#   -Part Start (v0.5.1-b step 07; S02, S10, S12): one command of P1's per run; P2's ready is advice (StartRuns.ps1)
#   -Part Reserve (v0.5.1-b step 08; S16, S33, S34, D8): a run stays with the two accounts that began it, also after P2
#             closed its game, lost its invitation, or the server crashed (KeepSlots.ps1)
#   -Part Move (v0.5.1-b step 09; D5, D7): each player moves their own Noah, seen in both games and on the server (MovePlayers.ps1)
#   -Part Party (v0.5.1-b step 10; D7): skins, attacks, Lilliputs, HP and effects of each player in the other game (PartyViews.ps1)
#   -Part Encounter (v0.5.1-b step 11; D7): native encounter boundaries triggered near and beyond the server's camera by P1 and P2 (TriggerEncounters.ps1)
#   -Part Link (v0.5.1-b step 12; S51, D5): either player's link to the server is cut, for a while or for good; crashes and exits (LoseLinks.ps1)
#   -Part Steam (v0.5.1-b step 13; S32, S51): Steam goes away with working and with broken links, and comes back with the same and
#             with another server ID (LoseSteam.ps1)
#   -Part Exit (v0.5.1-b step 14; S12, S13, S34, D5): either player's game closes, the other goes on through the end of the run (ContinueAlone.ps1)
#   -Part Empty (v0.5.1-b step 15; S11, S51): an empty session stands still and ends at its limit; one connected player prevents that (EmptySession.ps1)
#   -Part Pause (v0.5.1-b step 16; S38, S39): players pause the world together and go on together; their own menus hold only themselves (VotePause.ps1)
#   -Part Cancel (v0.5.1-b step 17; S12, S43): P1 leaves while a pause is asked for: the request ends and P2 leads (CancelRequest.ps1)
#   -Part Controls (v0.5.1-b step 18; S15, S24, S44): only P1 stops hosting or approves a rollback; P2 may retry a failed save while P1 is away, wait or leave (HostControls.ps1)
#   -Part Sandbox (v0.5.2-b step 01): the combat sandbox, one server and two games: developer commands ignored in normal hosting and
#             without opt-in, then a co-op fight recorded in all three processes (CombatSandbox.ps1). -Cases runs single cases (a, b, c)
#   -Part Decide (v0.5.1-b step 20; S01, S17, D7): with two players there, the server's Noah takes no part and an unknown window stops everyone (DecideCombat.ps1)
param([string]$BuildDirectory, [ValidateSet('Hosting', 'Tutorial', 'Lobby', 'Access', 'Slots', 'Start', 'Reserve', 'Move', 'Party', 'Encounter', 'Link', 'Steam', 'Exit', 'Empty', 'Pause', 'Cancel', 'Controls', 'Decide', 'Sandbox', 'ExitHold')][string]$Part = 'Hosting', [switch]$RunOnly, [string]$Cases = 'abc', [string]$Baseline)
# Test windows stay off the user's screen: run through Run-Hidden.ps1. NOAH_WINDOWS_ON_SCREEN=1 only when the user agreed.
if (!$env:NOAH_HIDDEN_DESKTOP -and $env:NOAH_WINDOWS_ON_SCREEN -ne '1') { throw 'Start this through Run-Hidden.ps1 (no window on the screen), or set NOAH_WINDOWS_ON_SCREEN=1 when the user agreed to windows' }
$ErrorActionPreference = 'Stop'
$baselineAsked = $PSBoundParameters.ContainsKey('Baseline')
. "$PSScriptRoot\LauncherBuild.ps1"
$testBuild = Resolve-LauncherTestBuild -BuildDirectory $BuildDirectory
$BuildDirectory = $testBuild.Directory
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step @{ Hosting = '02'; Tutorial = '03'; Lobby = '04'; Access = '05'; Slots = '06'; Start = '07'; Reserve = '08'; Move = '09'; Party = '10'; Encounter = '11'; Link = '12'; Steam = '13'; Exit = '14'; Empty = '15'; Pause = '16'; Cancel = '17'; Controls = '18'; Decide = '20'; Sandbox = '01'; ExitHold = '01' }[$Part] -Scenario 'LauncherHosting' `
    -EvidenceCategory $(if ($Part -eq 'Sandbox') { 'v0.5.2-b-sandbox' } elseif ($Part -eq 'ExitHold') { 'v0.5.2-b-exithold' } else { "v0.5.1-b-$($Part.ToLowerInvariant())" }) `
    -Decisions @{ Hosting = @('S09', 'S37', 'D8'); Tutorial = @('S09', 'S18', 'S19', 'S37'); Lobby = @('S09', 'S32', 'D7'); Access = @('S18', 'S33', 'S35', 'D8'); Slots = @('S09', 'S16', 'S18', 'S33', 'D7'); Start = @('S02', 'S10', 'S12'); Reserve = @('S16', 'S33', 'S34', 'D8'); Move = @('D5', 'D7'); Party = @('D7'); Encounter = @('D7'); Link = @('S51', 'D5'); Steam = @('S32', 'S51', 'S33'); Exit = @('S12', 'S13', 'S34', 'D5'); Empty = @('S11', 'S51'); Pause = @('S38', 'S39'); Cancel = @('S12', 'S43', 'D5'); Controls = @('S15', 'S24', 'S44'); Decide = @('S01', 'S17', 'D7'); Sandbox = @('D7'); ExitHold = @('D5') }[$Part] -WorkPrefix 'hosting' -BuildDirectory $BuildDirectory -SkipServerCopy
$checks = New-Object System.Collections.ArrayList
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{}
$outcome = 'FAIL'
$root = $ctx.Root
$testRoot = Join-Path $root 'SpacewarTest\Dual\Host'
$stamp = Split-Path $ctx.EvidenceDir -Leaf
$data = Join-Path $root "SpacewarTest\Dual\LauncherRuns\$stamp"
$pictures = Join-Path $root "SpacewarTest\runs\hosting-$stamp"   # git-ignored: they show the game's artwork
$serverCopy = Join-Path $root 'SpacewarTest\Dual\LauncherServer'
$configFile = Join-Path $testRoot 'BepInEx\config\NoahCoop-host.txt'
$launchFile = Join-Path $testRoot 'BepInEx\config\NoahCoop.launch'
$store = Join-Path $testRoot 'BepInEx\config\NoahCoop-playthroughs.txt'
$launcherExe = $testBuild.Launcher
$session = [guid]::NewGuid().ToString('N')
$saves = Join-Path $testRoot "TestSaves\$session"
$template = Join-Path $data 'SeedTemplate'
$gameLogs = [ordered]@{ 'mod.log' = "$testRoot\BepInEx\LogOutput.log"; 'trace.log' = "$testRoot\SpacewarTest\GameDriver\trace.log" }
$launcher = $null
$main = $null
$serverLogIndex = 0
$lock = $null
. "$PSScriptRoot\LauncherCommon.ps1"
# Every part's waits end a run at a graphics driver error. The sandbox cases also name the games to watch.
. "$PSScriptRoot\RunGuard.ps1"
Add-Type -AssemblyName System.Drawing
Add-Type -Namespace NoahUi -Name Shot -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
[DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr h);
'@

function Save-Picture([IntPtr]$window, [string]$name) {
    # PrintWindow waits for the window to answer, so a frozen game would hold the test for ever
    # The run guard is asked first: a game the graphics driver has just stopped does not count as hung for 5 s, and
    # PrintWindow on it would hold the test, guard and all.
    if ($global:NoahGuard) { & $global:NoahGuard }
    for ($i = 0; [NoahUi.Shot]::IsHungAppWindow($window); $i++) { if ($i -ge 60) { throw "The window for the picture $name does not answer for 60 s: the game is frozen" }; if ($global:NoahGuard) { & $global:NoahGuard }; Start-Sleep 1 }
    $r = New-Object NoahUi.Shot+Rect
    if (![NoahUi.Shot]::GetWindowRect($window, [ref]$r) -or $r.Right -le $r.Left) { Step "no picture of $name (window $window)"; return }
    $bmp = New-Object Drawing.Bitmap ($r.Right - $r.Left), ($r.Bottom - $r.Top)
    $g = [Drawing.Graphics]::FromImage($bmp); $dc = $g.GetHdc()
    [void][NoahUi.Shot]::PrintWindow($window, $dc, 2)
    $g.ReleaseHdc($dc); $g.Dispose(); $bmp.Save((Join-Path $pictures "$name.png")); $bmp.Dispose()
}
function Write-Settings([string]$launchGame = '0') {
    [IO.File]::WriteAllText($configFile, (@("data=$data", "serverCopy=$serverCopy", "saves=$saves", "template=$template", "launchGame=$launchGame", 'emptyTimeout=15', 'startup=300') + @(if ($Part -eq 'Reserve') { 'stable=20' } elseif ($Part -eq 'Controls') { 'stable=10' }) -join "`r`n") + "`r`n")
}
$hostExe = Join-Path $testRoot 'LittleNoah.exe'
function Games { Remember @(Get-CimInstance Win32_Process -Filter "Name='LittleNoah.exe'" | Where-Object { $_.ExecutablePath -eq $hostExe }) 'player' }
function Read-Shared([string]$path) { @(Read-ServerLogLines -Path $path) -join "`n" }
function Open-Launcher {
    $script:launcher = Start-Launcher @{ NOAH_TEST_GAME = "NOAH_DUAL=Host;NOAH_SESSION=$session;NOAH_PORT=$(Get-Random -Minimum 31000 -Maximum 46000);NOAH_WIDTH=640;NOAH_HEIGHT=360;NOAH_QA_INPUT=1;NOAH_BRIDGE=0;NOAH_NATIVE_LOBBY=1$(if ($Part -in 'Lobby', 'Access', 'Slots', 'Start', 'Reserve', 'Move', 'Party', 'Encounter', 'Link', 'Steam', 'Exit', 'Empty', 'Pause', 'Cancel', 'Controls', 'Decide', 'Sandbox', 'ExitHold') { ";NOAH_ROUTE_PORT=$routePort" });$(if ($Part -ne 'Sandbox') { 'NOAH_GOD=1;' })NOAH_LOAD=1;SteamAppId=1883260;SteamGameId=1883260" }
    $script:main = Wait-Window $script:launcher.Id '*Co-op*' 30
}
function Clear-GameLogs { foreach ($f in $gameLogs.Values) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } } }
function Wait-Game([string]$tag) {
    # The driver moves the save folder before the game reads it. Anything else is stopped at once.
    $script:gameSeen = $false
    [void](Wait-ServerCondition -Context $ctx -Description "$tag`: P1's game on its isolated saves" -Seconds 120 -Condition {
        $t = Read-Shared $gameLogs['trace.log']
        if ($t -match 'Save path verified=False') { foreach ($g in Games) { Stop-Process -Id $g.ProcessId -Force }; throw "P1's game is not on its isolated saves" }
        if ($t -match 'Native Steam lobby kept' -and $t -match "Save path verified=True .*$session") { return $true }
        # A game that has gone is not waited for.
        if (@(Games).Count) { $script:gameSeen = $true } elseif ($script:gameSeen) { throw "P1's game ended while starting" }; return $null })
    [void](Wait-ServerCondition -Context $ctx -Description "$tag`: P1's game in play" -Seconds 150 -Condition {
        if ((Read-Shared $gameLogs['trace.log']) -match 'Seeded save in play') { return $true }
        if (!@(Games).Count) { throw "P1's game ended while starting" }; return $null })
    Start-Sleep 5
    Save-Picture (Get-Process -Id @(Games)[0].ProcessId).MainWindowHandle "$tag-game"
}
function Close-Game([string]$tag) {
    foreach ($g in Games) {
        $p = Get-Process -Id $g.ProcessId -ErrorAction SilentlyContinue
        if ($p) { [void]$p.CloseMainWindow(); if (!$p.WaitForExit(20000)) { Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(10000) } }
    }
    foreach ($n in $gameLogs.Keys) { if (Test-Path -LiteralPath $gameLogs[$n]) { Copy-Item -LiteralPath $gameLogs[$n] -Destination (Join-Path $ctx.EvidenceDir "$tag-game-$n") } }
}
# Everything a session needs to resume: its record, every checkpoint and the slot save, plus P1's own slot save.
function Session-State {
    $files = @(Get-Item -LiteralPath (Join-Path $sessionDir 'session.txt'), (Join-Path $sessionDir 'current\SaveData00.sav')) + @(Get-ChildItem -LiteralPath (Join-Path $sessionDir 'current\NoahServer-checkpoints') -File | Sort-Object Name)
    ($files | ForEach-Object { "$($_.Name)=$((Get-FileHash -LiteralPath $_.FullName).Hash.Substring(0, 12))" }) -join ' '
}
# Which session this is. Its record also holds the last start time, which every start changes.
function Session-Id { $r = Fields (Join-Path $sessionDir 'session.txt'); "$($r['playthrough']) $($r['created'])" }
function Archives { @(Get-ChildItem -LiteralPath $sessionDir -Directory | Where-Object Name -ne 'current').Count }
function Click($element) { [void][NoahUi.Native]::PostMessage([IntPtr]$element.Current.NativeWindowHandle, 0x00F5, [IntPtr]0, [IntPtr]0) }
function Stop-Hosting([string]$tag) {
    [void](Wait-Status $main 'server: ready' 400 'ready')
    Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
    Press (Find-Id (Wait-Window $launcher.Id 'Stop Hosting' 10) 'SaveQuit') 'Save & Quit'
    Stop-Anyway
    Wait-Ended 'the server to stop' 120
    Keep-ServerLog $tag
    Back-ToLobby
}
$pluginFiles = @{}
$hostingFile = Join-Path $testRoot 'BepInEx\config\NoahCoop-hosting.txt'   # written by the launcher for P1's game
$routePort = Get-Random -Minimum 20000 -Maximum 30000   # sorts the two games' packets (RouteAudit.cs)
$guestLogs = [ordered]@{}; $guestSaves = $null; $guestRequest = $null; $p2 = $null

try {
    if ((Launchers).Count -gt 0 -or (Watchdogs).Count -gt 0) { throw 'Close every NoahCoopLauncher first.' }
    if (Test-Path -LiteralPath $configFile) { throw "A host settings file already exists in the test root: $configFile" }
    if (Test-Path -LiteralPath $serverCopy) { Remove-Item -LiteralPath $serverCopy -Recurse -Force; Step 'removed a server copy left by an earlier launcher test' }
    New-Item -ItemType Directory -Force $saves, $template, $pictures | Out-Null
    foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { foreach ($d in $(if ($Part -eq 'Tutorial') { $template } else { $saves, $template })) { Copy-Item (Join-Path $ctx.EarlySaves $f) $d } }
    [IO.File]::WriteAllText("$template\template.txt", "slot=$((Get-FileHash "$template\SaveData00.sav").Hash)`r`nsystem=$((Get-FileHash "$template\SystemSave.sav").Hash)`r`nphase=10030`r`n")
    [IO.File]::WriteAllText("$template\compat.txt", "gameAssembly=$((Get-FileHash (Join-Path $testRoot 'GameAssembly.dll')).Hash)`r`n")
    # The same mod and driver for P1's game and the server; the copies' own plugins and playthrough record come back at the end.
    foreach ($copy in @($testRoot) + @($(if ($Part -in 'Lobby', 'Access', 'Slots', 'Start', 'Reserve', 'Move', 'Party', 'Encounter', 'Link', 'Steam', 'Exit', 'Empty', 'Pause', 'Cancel', 'Controls', 'Decide', 'Sandbox', 'ExitHold') { Join-Path $root 'SpacewarTest\Dual\Guest' }) | Where-Object { $_ })) { foreach ($n in 'NoahCoop', 'NoahTestDriver') {
        $target = Join-Path $copy "BepInEx\plugins\$n\$n.dll"; $keep = Join-Path $ctx.WorkDir "$(Split-Path $copy -Leaf)-$n.dll"
        Copy-Item -LiteralPath $target -Destination $keep; $pluginFiles[$target] = $keep
        # The harness also puts these back, retrying while a dead game still holds them, and checks their hashes.
        if ($Part -in 'Sandbox', 'ExitHold') { $ctx.PluginBackups = @($ctx.PluginBackups | Where-Object { $_ }) + [pscustomobject]@{ Existed = $true; Target = $target; Backup = $keep } }
        Copy-Item -LiteralPath (Join-Path $BuildDirectory "$n.dll") -Destination $target -Force
    } }
    $storeText = if (Test-Path -LiteralPath $store) { [IO.File]::ReadAllText($store) } else { $null }
    # A new file has no playthrough ID until P1's game writes its first save.
    if ($Part -ne 'Tutorial') { [IO.File]::AppendAllText($store, "$($saves.ToUpperInvariant())|1`t$([guid]::NewGuid().ToString('N'))`t$([DateTimeOffset]::UtcNow.ToString('O'))`r`n") }
    $marker = Join-Path $testRoot '.doorstop_version'
    $markerAdded = !(Test-Path -LiteralPath $marker)
    if ($markerAdded) { Copy-Item (Join-Path $root '.doorstop_version') $marker }
    $ctx.Build.noahCoopSha256 = (Get-FileHash (Join-Path $BuildDirectory 'NoahCoop.dll')).Hash; $ctx.Build.noahCoopShort = $ctx.Build.noahCoopSha256.Substring(0, 12)
    $ctx.Build.testDriverSha256 = (Get-FileHash (Join-Path $BuildDirectory 'NoahTestDriver.dll')).Hash; $ctx.Build.testDriverShort = $ctx.Build.testDriverSha256.Substring(0, 12)
    $ctx.TestDriverLoaded = $true
    $observed.build = [ordered]@{ launcher = (Get-FileHash $launcherExe).Hash.Substring(0, 12); noahCoop = $ctx.Build.noahCoopShort; driver = $ctx.Build.testDriverShort }
    Write-Settings -launchGame '1'
    $oldLobby = '109775240917155841'; $lobby = '109775240917155842'   # well-formed lobby IDs that name no lobby

    if ($Part -eq 'ExitHold') { . "$PSScriptRoot\ExitHold.ps1" } elseif ($Part -eq 'Sandbox') { . "$PSScriptRoot\CombatSandbox.ps1" } elseif ($Part -eq 'Tutorial') { . "$PSScriptRoot\HostDuringTutorial.ps1" } elseif ($Part -eq 'Lobby') { . "$PSScriptRoot\LobbyToServer.ps1" } elseif ($Part -eq 'Access') { . "$PSScriptRoot\WhoCanJoin.ps1" } elseif ($Part -eq 'Slots') { . "$PSScriptRoot\TwoPlayers.ps1" } elseif ($Part -eq 'Start') { . "$PSScriptRoot\StartRuns.ps1" } elseif ($Part -eq 'Reserve') { . "$PSScriptRoot\KeepSlots.ps1" } elseif ($Part -eq 'Move') { . "$PSScriptRoot\MovePlayers.ps1" } elseif ($Part -eq 'Party') { . "$PSScriptRoot\PartyViews.ps1" } elseif ($Part -eq 'Encounter') { . "$PSScriptRoot\TriggerEncounters.ps1" } elseif ($Part -eq 'Link') { . "$PSScriptRoot\LoseLinks.ps1" } elseif ($Part -eq 'Steam') { . "$PSScriptRoot\LoseSteam.ps1" } elseif ($Part -eq 'Exit') { . "$PSScriptRoot\ContinueAlone.ps1" } elseif ($Part -eq 'Empty') { . "$PSScriptRoot\EmptySession.ps1" } elseif ($Part -eq 'Pause') { . "$PSScriptRoot\VotePause.ps1" } elseif ($Part -eq 'Cancel') { . "$PSScriptRoot\CancelRequest.ps1" } elseif ($Part -eq 'Controls') { . "$PSScriptRoot\HostControls.ps1" } elseif ($Part -eq 'Decide') { . "$PSScriptRoot\DecideCombat.ps1" } else {
    # ---- join ----
    Clear-GameLogs; Open-Launcher
    Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'launcher'
    $edit = @($main.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.ClassName -like '*.EDIT.*' })[0]
    function Set-Lobby([string]$text) { [void][NoahUi.Native]::SendMessage([IntPtr]$edit.Current.NativeWindowHandle, 0x000C, [IntPtr]0, $text) }   # WM_SETTEXT
    Set-Lobby '12345'
    Press (Wait-Id $main 'JoinFriend') 'Join friend with a wrong ID'
    $text = Answer-Box 'Little Noah Co-op' 'OK'
    Check 'a wrong lobby ID starts nothing' ($text -match 'full numeric Steam lobby ID' -and @(Games).Count -eq 0 -and !(Test-Path -LiteralPath $launchFile)) $text
    Set-Lobby $lobby
    $join = Wait-Id $main 'JoinFriend'
    Step 'Join friend clicked twice at once'; 1..2 | ForEach-Object { Click $join }
    $closed = $launcher.WaitForExit(30000)
    Wait-Game 'join'
    [void](Wait-ServerCondition -Context $ctx -Description 'P1''s game to read the join request' -Seconds 60 -Condition { if ((Read-Shared $gameLogs['mod.log']) -match "\[online\] Joining lobby $lobby") { return $true }; return $null })
    Check 'Join Friend opens one game, which reads the request' ($closed -and @(Games).Count -eq 1 -and !(Test-Path -LiteralPath $launchFile)) "games $(@(Games).Count), request read, launcher closed $closed"
    Check 'Join Friend starts no server' (@(Servers).Count -eq 0 -and @(Watchdogs).Count -eq 0 -and !(Test-Path -LiteralPath $serverCopy) -and !(Test-Path -LiteralPath $watch)) "servers $(@(Servers).Count), watchdogs $(@(Watchdogs).Count)"
    Close-Game 'join'

    # ---- host ----
    [IO.File]::WriteAllText($launchFile, $oldLobby)
    Clear-GameLogs; Open-Launcher
    $hostButton = Wait-Id $main 'HostCoop'; $join = Find-Id $main 'JoinFriend'
    Step 'Host Co-op clicked three times, then Join friend, all at once'
    1..3 | ForEach-Object { Click $hostButton }; Click $join
    $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 300
    $pickers = @(Get-Windows $launcher.Id | Where-Object { $_.Current.Name -eq 'Host Co-op: choose a save slot' }).Count
    Check 'clicks during the preparation start nothing else' ($pickers -eq 1 -and @(Games).Count -eq 0 -and @(Servers).Count -eq 0 -and !$launcher.HasExited) "slot pickers $pickers, games $(@(Games).Count), servers $(@(Servers).Count)"
    New-Item -ItemType Directory -Force "$serverCopy\BepInEx\plugins\NoahTestDriver", "$serverCopy\SpacewarTest\GameDriver" | Out-Null
    Copy-Item (Join-Path $BuildDirectory 'NoahTestDriver.dll') "$serverCopy\BepInEx\plugins\NoahTestDriver\" -Force
    Press (Find-Id $picker 'Slot1') 'slot 1'
    Wait-Game 'host'
    [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town')
    Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) 'hosting'
    $sv = @(Servers); $wd = @(Watchdogs); $gm = @(Games)
    Check 'Host Co-op runs one server, one watchdog and one game' ($sv.Count -eq 1 -and $wd.Count -eq 1 -and $gm.Count -eq 1 -and $sv[0].ParentProcessId -eq $wd[0].ProcessId) "servers $($sv.Count), watchdogs $($wd.Count), games $($gm.Count)"
    $on = @(ServerLog | Where-Object { $_ -match 'Steam: logged on' })[0]
    $onAt = [DateTimeOffset]::Parse(($on -split '\s+')[0]).UtcDateTime
    $gameAt = $gm[0].CreationDate.ToUniversalTime()
    Check 'P1''s game opens after the server''s Steam login' ($onAt -le $gameAt.AddSeconds(1)) "login $($onAt.ToString('HH:mm:ss.f')), game $($gameAt.ToString('HH:mm:ss.f'))"
    Check 'hosting drops an older join request' (!((Read-Shared $gameLogs['mod.log']) -match '\[online\] Joining lobby') -and !(Test-Path -LiteralPath $launchFile)) 'no request left, no join tried'
    # A run, so the session has real room checkpoints to protect. P1 starts it while in: a closed game leaves at once (step 12).
    $n = @(ServerLog).Count
    Press (Wait-Id $main 'StartRun') 'Start run'
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
    Close-Game 'host'
    Write-Settings
    [void](Wait-Status $main 'server: ready' 120 'ready in the run')
    Start-Sleep 5
    # A second server on the same session, past the launcher: the server itself refuses.
    Keep-ServerLog 'hosting'
    $before = Session-State
    $serverArgs = (Fields (Join-Path $watch 'watchdog.txt'))['args'] -replace [regex]::Escape((Join-Path $watch 'server-unity.log')), (Join-Path $data 'second-unity.log')
    $second = Start-Process -FilePath "$serverCopy\LittleNoah.exe" -WorkingDirectory $serverCopy -ArgumentList $serverArgs -WindowStyle Hidden -PassThru; $null = $second.Handle
    $ended = $second.WaitForExit(90000); if (!$ended) { Stop-Process -Id $second.Id -Force }
    Start-Sleep 3
    Check 'a second server on the same session is refused' ($ended -and $second.ExitCode -eq 3 -and @(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $sv[0].ProcessId -and (Session-State) -eq $before) "exit code $($second.ExitCode), owner still pid $($sv[0].ProcessId), checkpoints unchanged $((Session-State) -eq $before)"
    Check 'the first server keeps hosting' ((Status $main) -match 'server: ready') ((Status $main) -replace "`r?`n", ' | ')
    Stop-Hosting 'host-stop'

    # ---- failed ----
    $before = Session-State; $id = Session-Id; $own = (Get-FileHash "$saves\SaveData00.sav").Hash; $archives = Archives
    Host-Slot 'resume'
    # Another server takes ownership after the launcher's last look and before this server's own check, which refuses it.
    $until = (Get-Date).AddSeconds(30)
    while (!(Get-Process LittleNoah -ErrorAction SilentlyContinue)) { if ((Get-Date) -gt $until) { throw 'the server was not started' }; Start-Sleep -Milliseconds 50 }
    $lock = New-Object System.Threading.Mutex($false, 'Global\NoahCoopServer')
    if (!$lock.WaitOne(0)) { throw 'the test was too late to take the session lock' }
    $st = Wait-Status $main 'Hosting has ended' 90 'the failed start'
    Check 'a failed start says so and leaves nothing running' ($st -match 'could not start' -and $st -match 'try again' -and @(Servers).Count -eq 0 -and @(Watchdogs).Count -eq 0) ($st -replace "`r?`n", ' | ')
    Check 'a failed start keeps every checkpoint' ((Session-State) -eq $before) $before
    Keep-ServerLog 'failed-start'
    $lock.ReleaseMutex(); $lock.Dispose(); $lock = $null
    Back-ToLobby
    Host-Slot 'resume'
    [void](Wait-Status $main 'server: ready' 400 'ready after the retry')
    Start-Sleep 5
    Check 'the retry resumes the same session' ((Session-Id) -eq $id -and (Archives) -eq $archives -and @(Servers).Count -eq 1) "same playthrough and creation time, archives $archives -> $(Archives), servers $(@(Servers).Count)"

    # ---- occupied: this server outlives its launcher and watchdog ----
    $owner = @(Servers)[0].ProcessId; $before = Session-State
    foreach ($w in @(Watchdogs)) { Stop-Process -Id $w.ProcessId -Force }
    $launcher.Kill(); [void]$launcher.WaitForExit(10000)
    Step "launcher and watchdog ended; the server (pid $owner) still owns the session"
    Open-Launcher
    1..2 | ForEach-Object {
        Press (Wait-Id $main 'HostCoop' 20) "Host Co-op against the occupied session (try $_)"
        $text = Answer-Box 'Host Co-op' 'OK' 60
        Check "an occupied session is refused with the reason (try $_)" ($text -match 'already running' -and $text -match "process $owner\b" -and @(Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $owner -and @(Watchdogs).Count -eq 0 -and (Session-State) -eq $before) ($text -replace "`r?`n", ' | ')
    }
    Stop-Process -Id $owner -Force
    [void](Wait-ServerCondition -Context $ctx -Description 'the old server to end' -Seconds 20 -Condition { if (@(Servers).Count -eq 0) { return $true }; return $null })
    # Another server takes ownership while P1 is choosing a slot (its system mutex, held by this test).
    Press (Wait-Id $main 'HostCoop' 20) 'Host Co-op'
    $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 120
    $lock = New-Object System.Threading.Mutex($false, 'Global\NoahCoopServer')
    Press (Find-Id $picker 'Slot1') 'slot 1'
    Press (Find-Id (Wait-Window $launcher.Id 'Co-op session in slot 1' 20) 'ResumeSession') 'Resume Session'
    $text = Answer-Box 'Host Co-op' 'OK' 20
    Check 'a server that appeared during the slot choice is found' ($text -match 'already running' -and @(Servers).Count -eq 0 -and @(Watchdogs).Count -eq 0 -and (Session-State) -eq $before) ($text -replace "`r?`n", ' | ')
    $lock.Dispose(); $lock = $null
    Host-Slot 'resume'
    [void](Wait-Status $main 'server: ready' 400 'ready once the session is free')
    Check 'the freed session resumes under one server' ((Session-Id) -eq $id -and (Archives) -eq $archives -and @(Servers).Count -eq 1 -and @(Watchdogs).Count -eq 1) "servers $(@(Servers).Count), watchdogs $(@(Watchdogs).Count), archives $(Archives)"
    Stop-Hosting 'final-stop'
    Check 'the server never wrote P1''s save' ((Get-FileHash "$saves\SaveData00.sav").Hash -eq $own) 'unchanged since P1''s game closed'
    }
    Close-Window $main; [void]$launcher.WaitForExit(10000)
    if ($Part -eq 'Sandbox') { foreach ($missing in @(Test-NoahRunCompletion $request @($observed.completed))) { [void]$failures.Add($missing); Step "FAILED: $missing" } }
    $outcome = if ($failures.Count) { 'FAIL' } else { 'VERIFIED' }
} catch {
    [void]$failures.Add($_.Exception.Message); Step "FAILED: $($_.Exception.Message) $(($_.ScriptStackTrace -split "`n")[0])"
    if ($_.Exception.Message -match 'GUARD: LOST RUN') { Step 'LOST (graphics driver): this run is neither a pass nor a fail' }
    try { if ($launcher -and !$launcher.HasExited) { Step ("windows: " + (@(Get-Windows $launcher.Id | ForEach-Object { $_.Current.Name + $(if ($_.Current.ClassName -eq '#32770') { ' [' + (@($_.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text } | ForEach-Object { $_.Current.Name -replace '\s+', ' ' }) -join ' ') + ']' }) }) -join ' / ')) } } catch { }
    try { Keep-ServerLog 'failure' } catch { }
} finally {
    $global:NoahGuard = $null
    if ($lock) { $lock.Dispose() }
    foreach ($p in @(Watchdogs) + @(Servers)) { try { Stop-Process -Id $p.ProcessId -Force } catch { } }
    if ($p2) {
        try { if (!$p2.HasExited) { [void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { Stop-Process -Id $p2.Id -Force; [void]$p2.WaitForExit(10000) } } } catch { $ctx.CleanupErrors++ }
        foreach ($n in $guestLogs.Keys) { if (Test-Path -LiteralPath $guestLogs[$n]) { Copy-Item -LiteralPath $guestLogs[$n] -Destination (Join-Path $ctx.EvidenceDir "p2-game-$n") } }
    }
    try { Close-Game 'last' } catch { $ctx.CleanupErrors++ }
    if (Get-Command Restore-Handover -ErrorAction SilentlyContinue) { try { Start-Sleep 2; Restore-Handover } catch { Step "cleanup: $($_.Exception.Message)"; $ctx.CleanupErrors++ } }
    if ($launcher -and !$launcher.HasExited) { try { $launcher.Kill() } catch { } }
    Start-Sleep 2
    try {
        foreach ($t in $pluginFiles.Keys) { Copy-Item -LiteralPath $pluginFiles[$t] -Destination $t -Force }
        if ($pluginFiles.Count) { if ($null -ne $storeText) { [IO.File]::WriteAllText($store, $storeText) } elseif (Test-Path -LiteralPath $store) { Remove-Item -LiteralPath $store } }
        foreach ($f in @($configFile, $launchFile, $hostingFile, $guestRequest) | Where-Object { $_ }) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
        if ($markerAdded) { Remove-Item -LiteralPath $marker -Force }
        foreach ($d in @($data, $serverCopy, $saves, $guestSaves) | Where-Object { $_ }) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
    } catch { Step "cleanup: $($_.Exception.Message)"; $ctx.CleanupErrors++ }
    $observed.checks = $checks
    foreach ($r in $script:seenProcesses.Values) { [void]$ctx.StartupOrder.Add("$($r.Tag):$($r.Role)"); [void]$ctx.Processes.Add($r) }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'isolated' -SourceSave $(if ($Part -eq 'Tutorial') { 'new file in an isolated P1 profile' } else { 'FreshSave copy in an isolated P1 profile' }) `
        -Expectations $(if ($Part -eq 'ExitHold') { @('A player whose way on is refused stays at the exit, running on the spot and on camera, and can turn and walk away.') } elseif ($Part -eq 'Sandbox') { @('Developer commands do nothing in normal hosting or without the opt-in file; opted in, one server and two games record a co-op fight, with everything forced marked in each record.') } elseif ($Part -eq 'Tutorial') { @('Hosting started during P1''s introduction waits, then initializes from P1''s first save in the same server process, without restarting P1''s game.') } elseif ($Part -eq 'Lobby') { @('P1''s game leads a two-slot lobby to the hosted server. A joining game attaches only to the server ID the lobby names now, once that server answers, also after a lost Steam login and a crash.') } elseif ($Part -eq 'Access') { @('A game that reached the server may join only with matching versions, an account Steam confirms, P1''s friendship and invitation for a guest, and that player''s own tutorial finished. Each is refused alone, with what to do.') } elseif ($Part -eq 'Start') { @('Each run starts from one command of P1''s, given in the launcher or by leaving town in P1''s own game, with P2 absent, unready or ready. P2''s ready state is shown and starts nothing, P2''s own start is refused, and after each return to town the server waits for a new command.') } elseif ($Part -eq 'Reserve') { @('A run stays with the two accounts that began it: after P2 closed its game, after P1 took the invitation back and after a server crash P2 is recognized and nobody else gets the slot. In town P1 may change guests.') } elseif ($Part -eq 'Move') { @('Each player moves their own Noah. The other game and the server show it at the same place, facing the same way, also over a slow and lossy link and in the run''s first room. Commands for another player''s character change nothing.') } elseif ($Part -eq 'Party') { @('Each player looks the same in the other game: skin, size, animations, Lilliputs, HP and effects, in both directions, in town and in the run''s first room. The server''s own Noah is in neither game.') } elseif ($Part -eq 'Encounter') { @('Native encounter boundaries are validated on the server by reporting player, room and position. Near and distant triggers activate once for P1 and P2 matching native activation; duplicates, invalid locations and idle server Noah triggers are rejected.') } elseif ($Part -eq 'Steam') { @('While Steam is away both players play on over working links and nobody new comes in. Broken links follow step 12. When Steam is back the lobby leads to the current server ID, the same or another, without anyone doing anything.') } elseif ($Part -eq 'Exit') { @('When either game closes, the server and the other player go on: that player leads, returns to town when the run ends and waits there. Only P1 starts the next run.') } elseif ($Part -eq 'Empty') { @('The empty session begins with the loss of the last connection. Time stops, the server stays reachable, and it saves and stops at the limit. A connected player who waits prevents it.') } elseif ($Part -eq 'Pause') { @('The world stands still once everyone who takes part agrees, and goes on three seconds after everyone is ready. Own menus hold only their player. A player who waits or is lost has no vote. Safety pauses come first.') } elseif ($Part -eq 'Controls') { @('Stopping, a rollback and recovery data stay P1''s decision in the launcher. P2 is told what the server waits for, may retry a failed room save only while P1 takes no part, and may always wait or leave.') } elseif ($Part -eq 'Decide') { @('With two players connected the server''s own Noah is never hurt, collides with nothing, collects nothing and triggers nothing. A window the server knows is closed; one it does not know stops the world and both games until it is gone or P1 ends hosting.') } elseif ($Part -eq 'Cancel') { @('P1 leaving ends a pause request that has not become a pause, and P2 leads. Votes under way for it do nothing later. A standing pause and the safety pauses stay.') } elseif ($Part -eq 'Slots') { @('Two players come into one ready world in town, each bound to one slot and one character. Early, duplicate, third and mid-run requests get no slot, and the server''s own copy is never a player.') } else { @('Only Host Co-op starts a local server and watchdog. Repeated clicks, a failed start and an occupied session never give a session a second server or change its checkpoints.') }) `
        -Observed $observed -Failures ($failures.ToArray()) -SummaryObject $observed `
        -CoverageGaps @('P1''s game is opened from the test copy, not through Steam.', $(if ($Part -eq 'Sandbox') { 'Both games use one Steam account on one PC, P2 let in by the server driver''s stand-in, so without the driver on the server only P1 is in the world. A forced action is marked in the other processes by the test script, not by the mod.' } elseif ($Part -eq 'Tutorial') { 'The tutorial rooms were skipped through the game''s own tutorial end. Joining the server is steps 04-06.' } elseif ($Part -eq 'Lobby') { 'Both games use one Steam account on one PC, so the second lobby slot and a change of lobby owner were not exercised. The join request file was written by the test: the launcher refuses to join while a game runs on the same PC. Who may join is step 05.' } elseif ($Part -eq 'Access') { 'Both games use one Steam account: P2 is judged as a stand-in player whose friendship the test sets, while Steam confirms the real account. Other versions and P1''s unfinished tutorial are reported by the driver. The invitation has no screen before v0.5.6-b. Taking a slot is step 06.' } elseif ($Part -eq 'Start') { 'Both games use one Steam account: P2 is judged as a stand-in player. Runs end through the driver''s own request to the game, not a finished stage. Both players'' own Noahs stay in their games'' town: input and movement in the hosted world are step 09.' } elseif ($Part -eq 'Reserve') { 'Both games use one Steam account: the guests A and B are judged as stand-ins, one after the other from the same game. Identity only: characters and items after a restart are v0.5.3-b, coming back into a run is v0.5.5-b. Runs end through the driver''s own request to the game.' } elseif ($Part -eq 'Move') { 'Both games use one Steam account on one PC, so latency and loss were made by the test driver. Looks, attacks and effects are step 10, encounters step 11, moving on through a stage v0.5.2-b.' } elseif ($Part -eq 'Party') { 'Both games use one Steam account on one PC: the names above the heads came from the test driver, as did the slow link and the lost HP. Hits, damage and enemies are v0.5.2-b, encounters step 11.' } elseif ($Part -eq 'Encounter') { 'Both games use one Steam account on one PC. Room selection used the test driver to reach rooms with InFuncPoint waves. Enemy replication and combat belong to v0.5.2-b.' } elseif ($Part -eq 'Steam') { 'Both games use one Steam account on one PC. Only the server''s own Steam login really went away; what Steam says when a player''s Steam goes away and the loss of the lobby were made by the test driver.' } elseif ($Part -eq 'Exit') { 'Both games use one Steam account on one PC, so a real change of lobby owner did not happen. The driver ended the runs through the game''s own end of a dungeon and moved the world between rooms.' } elseif ($Part -eq 'Empty') { 'The links were cut inside the games, and the driver made the empty session older instead of waiting out 15 minutes. Fights are v0.5.5-b.' } elseif ($Part -eq 'Pause') { 'The failed save was stood in for by its flag on the server, and the key by the reading of it inside the game. P1 leaving during a request is step 17.' } elseif ($Part -eq 'Controls') { 'Both games use one Steam account on one PC. P1 took no part with its game still open: while it is closed, a restarted server''s new ID reaches nobody. The checkpoints were damaged on disk by the test.' } elseif ($Part -eq 'Decide') { 'Both games use one Steam account on one PC. The test driver opened the windows and moved the server''s Noah. Enemies choose no target at all before v0.5.2-b.' } elseif ($Part -eq 'Cancel') { 'The failed save and the unknown menu were made by the test driver, as was the cut link. Queued Save & Quit and room transitions are v0.5.3-b.' } elseif ($Part -eq 'Slots') { 'Both games use one Steam account: P2 and a third player are judged as stand-ins, and the second lobby member was not exercised. Characters stand still in town: input and movement are step 09, coming back into a run is v0.5.5-b.' } else { 'The joined lobby does not exist; joining the server is steps 04-06.' }))
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
