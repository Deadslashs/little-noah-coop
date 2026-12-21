# Step 13 review: offline checks of the launcher's own code, loaded from the built NoahCoopLauncher.exe (no game,
# no server). Run with Windows PowerShell 5.1, which runs on .NET Framework like the launcher:
#   powershell -NoProfile -File Test-LauncherUnits.ps1 [-BuildDirectory <prebuilt folder>]
#  1. Status comes only from the server the watchdog runs now: a heartbeat from another process is ignored (shown as
#     starting, no profile, so no command can be sent), and a matching one is used.
#  1b. (second review) A missing or locked status file reads as unknown, never as a state. A command or a startup stop
#     goes only to the process P1 chose on (process id and start time, and profile): a replacement with the same id
#     text, a server that became ready or blocked, or an unknown process is refused, and nothing is written or ended.
#  2. A template is reused only when its files match its record and its compat.txt names this game build. Missing,
#     incomplete, damaged, unrecorded and other-build templates are reported; setting one aside moves it, keeping it.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\LauncherBuild.ps1"
$testBuild = Resolve-LauncherTestBuild -BuildDirectory $BuildDirectory -LauncherOnly
$BuildDirectory = $testBuild.Directory
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
$evidence = Join-Path $root "SpacewarTest\Evidence\v0.5.0-b-launcher-units\$stamp"
New-Item -ItemType Directory -Force $evidence | Out-Null
$log = Join-Path $evidence 'steps.log'
$work = Join-Path ([IO.Path]::GetTempPath()) ("noah-launcher-units-" + [guid]::NewGuid().ToString('N'))
$fail = 0; $pass = 0
function Step($m) { $line = (Get-Date).ToUniversalTime().ToString('o') + ' ' + $m.Replace($work, '<work>'); Add-Content -LiteralPath $log $line; Write-Host $line }
function Check([string]$name, [bool]$ok, [string]$detail) {
    if ($ok) { $script:pass++ } else { $script:fail++ }
    Step ("CHECK " + $(if ($ok) { 'PASS' } else { 'FAIL' }) + ": $name - $detail")
}

$exe = $testBuild.Launcher
Step "launcher $((Get-FileHash $exe).Hash.Substring(0, 12)), .NET $([Environment]::Version), PowerShell $($PSVersionTable.PSVersion)"
$asm = [Reflection.Assembly]::LoadFile($exe)
$hc = $asm.GetType('HostCoop')
$flags = [Reflection.BindingFlags]'Static,NonPublic,Public'
$configType = $hc.GetNestedType('Config', [Reflection.BindingFlags]'NonPublic,Public')
function New-Config {
    $c = [Activator]::CreateInstance($configType, $true)
    $c.Root = Join-Path $work 'game'; $c.Watch = Join-Path $work 'Watch'; $c.Template = Join-Path $work 'Template'
    $c.Data = Join-Path $work 'data'; $c.ServerCopy = Join-Path $work 'servercopy'
    return $c
}
function Call([string]$name, [object[]]$a) { $hc.GetMethod($name, $flags).Invoke($null, $a) }

try {
    New-Item -ItemType Directory -Force (Join-Path $work 'game'), (Join-Path $work 'Watch\server'), (Join-Path $work 'profile-old'), (Join-Path $work 'profile-new') | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $work 'game\GameAssembly.dll'), [byte[]](1, 2, 3, 4))
    $c = New-Config

    # 1. Status from the current server only.
    Set-Content (Join-Path $work 'profile-old\NoahServer-status.txt') "state=ready`r`nstep=Ready: old session"
    Set-Content (Join-Path $work 'profile-new\NoahServer-status.txt') "state=ready`r`nstep=Ready: new session"
    Set-Content (Join-Path $work 'Watch\watchdog-status.txt') "state=watching`r`npid=2222`r`nrestarts=1`r`nwhy=restarted"
    Set-Content (Join-Path $work 'Watch\server\NoahServer-heartbeat.txt') "pid=1111`r`nstate=ready`r`nprofile=$(Join-Path $work 'profile-old')"
    $s = Call 'Read' @($c, $null)
    Check 'a heartbeat from the previous server is ignored' ($null -eq $s.Profile -and $null -eq $s.Server -and $s.Stale -and $s.ServerPid -eq '2222') "profile $($s.Profile), server $($s.Server), stale $($s.Stale), watchdog's server pid $($s.ServerPid)"
    $sent = $null
    try { Call 'Send' @($s, 'NoahServer.suspend', '') } catch { $sent = $_.Exception.InnerException.Message }
    Check 'no command can be sent until the current server reports' ($sent -match 'cannot take commands yet' -and !(Test-Path (Join-Path $work 'profile-old\NoahServer.suspend'))) "$sent"
    Set-Content (Join-Path $work 'Watch\server\NoahServer-heartbeat.txt') "pid=2222`r`nstate=ready`r`nprofile=$(Join-Path $work 'profile-new')"
    $s = Call 'Read' @($c, $null)
    Check 'the current server''s heartbeat is used' ($s.Profile -eq (Join-Path $work 'profile-new') -and $s.Step -eq 'Ready: new session' -and !$s.Stale) "profile $($s.Profile), step $($s.Step)"

    # 1b. Missing and locked status; commands bound to the chosen process.
    $me = [Diagnostics.Process]::GetCurrentProcess()
    $snapType = $hc.GetNestedType('Snapshot', [Reflection.BindingFlags]'NonPublic,Public')
    function Snap([string]$procId, $started, $server, $profile) {
        $s = [Activator]::CreateInstance($snapType, $true); $s.Hosting = $true; $s.ServerPid = $procId; $s.ServerStarted = $started; $s.Server = $server; $s.Profile = $profile; $s
    }
    $statusNew = Join-Path $work 'profile-new\NoahServer-status.txt'
    Rename-Item $statusNew 'status-aside.txt'
    $s = Call 'Read' @($c, $me)
    Check 'a missing status file is unknown, not a state' ($s.Profile -eq (Join-Path $work 'profile-new') -and $null -eq $s.Server -and $null -eq $s.Step) "server $($s.Server), step $($s.Step)"
    Rename-Item (Join-Path $work 'profile-new\status-aside.txt') 'NoahServer-status.txt'
    $lock = [IO.File]::Open($statusNew, 'Open', 'Read', 'None')
    try { $s = Call 'Read' @($c, $me); $locked = $s } finally { $lock.Dispose() }
    Check 'a locked status file is unknown, not a state' ($null -eq $locked.Server -and $locked.Profile -ne $null) "server $($locked.Server) while the file was locked"
    $t0 = [DateTime]::UtcNow.AddMinutes(-3)
    $check = $hc.GetMethod('StopCheck', $flags)
    $same = $hc.GetMethod('SameServer', $flags)
    $chosen = Snap '2222' $t0 'starting' 'P'
    Check 'the same starting process may be asked to stop' ($null -eq $check.Invoke($null, @($chosen, (Snap '2222' $t0 $null 'P')))) 'same pid, start time and profile; still starting'
    Check 'waiting for P1''s save may be asked to stop' ($null -eq $check.Invoke($null, @((Snap '2222' $t0 'waiting' 'P'), (Snap '2222' $t0 'waiting' 'P')))) 'still waiting'
    $r = $check.Invoke($null, @($chosen, (Snap '2222' $t0.AddSeconds(40) 'starting' 'P')))
    Check 'a replacement with the same process id text is refused' ($r -match 'restarted or replaced') "$r"
    $r = $check.Invoke($null, @($chosen, (Snap '2223' $t0 'starting' 'P')))
    Check 'another process id is refused' ($r -match 'restarted or replaced') "$r"
    $r = $check.Invoke($null, @($chosen, (Snap '2222' $t0 'ready' 'P')))
    Check 'a server that became ready during the question is refused' ($r -match 'state changed') "$r"
    $r = $check.Invoke($null, @($chosen, (Snap '2222' $t0 'blocked' 'P')))
    Check 'a server that became blocked during the question is refused' ($r -match 'state changed') "$r"
    $r = $check.Invoke($null, @($chosen, (Snap '2222' $t0 'starting' 'Q')))
    Check 'a changed session is refused' ($r -match 'session changed') "$r"
    # Step 13 review: a starting server with no session yet that chooses one is the same server, still bound by its
    # process; a ready one is refused for its state, a lost session for the change.
    $early = Snap '2222' $t0 'waiting' $null
    Check 'a session chosen after the question is the same server' ($null -eq $check.Invoke($null, @($early, (Snap '2222' $t0 'waiting' 'P')))) 'no session at the choice, then P; still waiting'
    $r = $check.Invoke($null, @($early, (Snap '2222' $t0 'ready' 'P')))
    Check 'a server with no session at the choice that became ready is refused for its state' ($r -match 'state changed' -and $r -match 'ready') "$r"
    $r = $check.Invoke($null, @((Snap '2222' $t0 'waiting' 'P'), (Snap '2222' $t0 'ready' 'Q')))
    Check 'the same process that moved into its session and became ready is refused for its state' ($r -match 'state changed' -and $r -match 'ready') "$r"
    $r = $check.Invoke($null, @($chosen, (Snap '2223' $t0 'ready' 'Q')))
    Check 'a replaced process is refused as replaced, whatever its state' ($r -match 'restarted or replaced') "$r"
    $r = $check.Invoke($null, @($chosen, (Snap '2222' $t0 'starting' $null)))
    Check 'a session known at the choice and now missing is refused' ($r -match 'session changed') "$r"
    $r = $check.Invoke($null, @((Snap '2222' $null 'starting' $null), (Snap '2222' $null 'starting' $null)))
    Check 'an unknown process is refused' ($r -match 'not known') "$r"
    $gone = Snap '2222' $t0 'starting' 'P'; $gone.Hosting = $false
    $r = $check.Invoke($null, @($chosen, $gone))
    Check 'ended hosting is refused' ($r -match 'hosting has ended') "$r"
    # The real calls: the watchdog names process 2222, which is not a running game here (start time unknown).
    $r = Call 'StopUnstarted' @($c, $me, $chosen)
    Check 'StopUnstarted refuses a process it cannot confirm and writes nothing' ($r -match 'Nothing was stopped' -and !(Test-Path (Join-Path $work 'Watch\server\NoahServer.stopstartup'))) "$r"
    $sent = $null
    try { Call 'SendTo' @($c, $me, $chosen, 'NoahServer.suspend', '') } catch { $sent = $_.Exception.InnerException.Message }
    Check 'a command for a replaced server is not sent' ($sent -match 'Nothing was sent' -and !(Test-Path (Join-Path $work 'profile-new\NoahServer.suspend'))) "$sent"
    # The launcher's own process stands in for "a process the watchdog names that is not the server copy's game".
    Set-Content (Join-Path $work 'Watch\watchdog-status.txt') "state=watching`r`npid=$($me.Id)`r`nrestarts=0"
    $s = Call 'Read' @($c, $me)
    Check 'a process that is not the server copy''s game is not taken as the server' ($null -eq $s.ServerStarted) "pid $($s.ServerPid) start $($s.ServerStarted)"

    # 2. Templates.
    $problem = $null
    $t = $hc.GetMethod('CheckTemplate', $flags)
    $args1 = [object[]]@($c, $null)
    $r = $t.Invoke($null, $args1)
    Check 'no template yet: nothing to report' ($null -eq $r -and $null -eq $args1[1]) "problem: $($args1[1])"
    $tdir = Join-Path $work 'Template'
    New-Item -ItemType Directory $tdir | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $tdir 'SaveData00.sav'), [byte[]](10, 11, 12))
    $args1 = [object[]]@($c, $null); $r = $t.Invoke($null, $args1)
    Check 'an incomplete template is reported' ($null -eq $r -and $args1[1] -match 'incomplete') "$($args1[1])"
    [IO.File]::WriteAllBytes((Join-Path $tdir 'SystemSave.sav'), [byte[]](20, 21))
    $slotH = (Get-FileHash (Join-Path $tdir 'SaveData00.sav')).Hash; $sysH = (Get-FileHash (Join-Path $tdir 'SystemSave.sav')).Hash
    Set-Content (Join-Path $tdir 'template.txt') "slot=$slotH`r`nsystem=$sysH`r`nphase=10020"
    $args1 = [object[]]@($c, $null); $r = $t.Invoke($null, $args1)
    Check 'a template without a game-build record is reported' ($null -eq $r -and $args1[1] -match 'no record of the game build') "$($args1[1])"
    Set-Content (Join-Path $tdir 'compat.txt') "gameAssembly=$((Get-FileHash (Join-Path $work 'game\GameAssembly.dll')).Hash)"
    $args1 = [object[]]@($c, $null); $r = $t.Invoke($null, $args1)
    Check 'a matching template is reused' ($null -ne $r -and $null -eq $args1[1]) "template $($r.Folder)"
    [IO.File]::WriteAllBytes((Join-Path $tdir 'SystemSave.sav'), [byte[]](20, 21, 0))
    $args1 = [object[]]@($c, $null); $r = $t.Invoke($null, $args1)
    Check 'a damaged template is reported' ($null -eq $r -and $args1[1] -match 'does not match its own record') "$($args1[1])"
    [IO.File]::WriteAllBytes((Join-Path $tdir 'SystemSave.sav'), [byte[]](20, 21))
    [IO.File]::WriteAllBytes((Join-Path $work 'game\GameAssembly.dll'), [byte[]](1, 2, 3, 5))
    $args1 = [object[]]@($c, $null); $r = $t.Invoke($null, $args1)
    Check 'a template from another game build is reported' ($null -eq $r -and $args1[1] -match 'different build') "$($args1[1])"
    $aside = Call 'SetAsideTemplate' @($c)
    Check 'setting a template aside keeps it' (!(Test-Path $tdir) -and (Test-Path (Join-Path $aside 'SystemSave.sav')) -and $aside -like "$tdir.set-aside-*") "moved to $(Split-Path $aside -Leaf)"
    $made = $null
    try { Call 'MakeTemplate' @($c, [Action[string]] { param($x) }) } catch { $made = $_.Exception.InnerException.GetType().Name }
    Check 'with the bad template set aside, a new one is made' ($made -in @('Win32Exception', 'FileNotFoundException', 'InvalidOperationException')) "MakeTemplate went on to start the server copy (none here: $made)"
} catch {
    $fail++; Step "FAILED: $($_.Exception.ToString())"
} finally {
    try { Remove-Item -LiteralPath $work -Recurse -Force } catch { }
    $outcome = if ($fail -eq 0) { 'VERIFIED' } else { 'FAIL' }
    Step "OUTCOME $outcome ($pass passed, $fail failed)"
    @{ outcome = $outcome; passed = $pass; failed = $fail; launcher = (Get-FileHash $exe).Hash } | ConvertTo-Json | Set-Content (Join-Path $evidence 'summary.json')
}
