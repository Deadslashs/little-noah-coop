# Step 13 (S08, S11, S24-25, S37): drives the real launcher window with Windows UI Automation.
# The launcher runs in development mode from a test copy of the game (--test-root SpacewarTest\Dual\Host) with its
# own data, slot saves (FreshSave in slot 1) and playthrough store, and does not open P1's game (launchGame=0).
# It makes its own server copy and the template the first time, the same way it does on P1's PC.
# Phases:
#   closetemplate  (step 13 review) closing the launcher while it makes the template leaves no template run behind
#   first     Host Co-op clicked three times at once: one server copy, one template, one slot picker, one watchdog
#   tray      closing the window keeps hosting; opening the launcher again brings the same window back
#   idle      S11 driven directly (driver: players N): initial waiting exempt, freeze, resume, timeout
#   timeout   the timeout setting in the launcher, saved and passed to the next start
#   prompt    S08: Cancel and a declined Start New Session change nothing; Resume starts without a new session
#   fight     a run's empty fight times out; the next start resumes the session; Give Up through the launcher
#             (step 13 review: a Save & Quit refused before it starts, while a Give Up waits, is shown too)
#   unlimited (step 13 review) P1's game launch fails: hosting goes on and is managed; the unlimited timeout never stops
#   holds     (step 13 review) Stop Hosting while the server holds for P1 (both room checkpoints damaged) ends it through
#             End: every checkpoint file is kept and nothing is approved. Then (second review) the launcher's rollback
#             approval: declined, nothing changes; approved, the stage backup named in the request is restored. And the
#             launcher's Retry once checkpoints the server found unusable are good again.
#   template  (step 13 review) a damaged template is refused before use; No starts nothing; Yes sets it aside and makes
#             a new one natively
#   stop      Save & Quit through the launcher; stopping a server that is still starting; closing the launcher.
#             (second review) A server that becomes ready while P1 reads the stop question is not stopped; the server
#             ignores a startup stop for another process and refuses one once it hosts; a starting server stops itself.
param([string]$BuildDirectory, [string]$Phases = 'closetemplate,first,tray,idle,timeout,prompt,fight,unlimited,holds,template,stop')
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\LauncherBuild.ps1"
$testBuild = Resolve-LauncherTestBuild -BuildDirectory $BuildDirectory
$BuildDirectory = $testBuild.Directory
. "$PSScriptRoot\ServerCommon.ps1"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$UIA = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]

$ctx = New-ServerTestContext -Step '13' -Scenario 'Launcher' -EvidenceCategory 'v0.5.0-b-launcher' `
    -Decisions @('S08', 'S11', 'S24', 'S25', 'S37') -WorkPrefix 'launcher' -BuildDirectory $BuildDirectory -SkipServerCopy
$phaseList = $Phases.Split(',')
$checks = New-Object System.Collections.ArrayList
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{}
$outcome = 'FAIL'
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check([string]$name, [bool]$ok, [string]$detail) {
    [void]$checks.Add([ordered]@{ check = $name; passed = $ok; detail = (Format-ServerEvidenceText -Context $ctx -Text $detail) })
    Step ("CHECK " + $(if ($ok) { 'PASS' } else { 'FAIL' }) + ": $name - $detail")
    if (!$ok) { [void]$failures.Add("$name - $detail") }
}

$root = $ctx.Root
$testRoot = Join-Path $root 'SpacewarTest\Dual\Host'
$stamp = Split-Path $ctx.EvidenceDir -Leaf
$data = Join-Path $root "SpacewarTest\Dual\LauncherRuns\$stamp"
$saves = Join-Path $data 'saves'
$serverCopy = Join-Path $root 'SpacewarTest\Dual\LauncherServer'   # directly under Dual, where the test driver runs (IsIsolatedTestCopy)
$configFile = Join-Path $testRoot 'BepInEx\config\NoahCoop-host.txt'
$launcherExe = $testBuild.Launcher
$plugin = Join-Path $testRoot 'BepInEx\plugins\NoahCoop\NoahCoop.dll'
$pluginBackup = Join-Path $ctx.WorkDir 'host-NoahCoop.dll'
$slotSave = Join-Path $saves 'SaveData00.sav'
$launcher = $null
$serverLogIndex = 0

$script:templateFolder = $null   # null: the launcher's own template, made natively on the first Host Co-op
function Write-Config([string]$timeout, [switch]$LaunchGame) {
    $lines = @("data=$data", "serverCopy=$serverCopy", "saves=$saves", "store=$(Join-Path $data 'playthroughs.txt')", "launchGame=$(if ($LaunchGame) { '1' } else { '0' })",
        "emptyTimeout=$timeout", 'startup=300')
    if ($script:templateFolder) { $lines += "template=$($script:templateFolder)" }
    [IO.File]::WriteAllText($configFile, ($lines -join "`r`n") + "`r`n")
}

# ---- UI Automation ----
function Get-Windows([int]$procId) {
    # Top-level windows, and the dialogs they own: UI Automation lists a WinForms modal dialog and a message box
    # inside the main window, not beside it (seen 19 December 2026: the slot picker was open but not found).
    $cond = New-Object System.Windows.Automation.PropertyCondition($UIA::ProcessIdProperty, $procId)
    $isWindow = New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window)
    $all = New-Object System.Collections.ArrayList
    foreach ($top in $UIA::RootElement.FindAll($Tree::Children, $cond)) {
        [void]$all.Add($top)
        foreach ($owned in $top.FindAll($Tree::Descendants, $isWindow)) { [void]$all.Add($owned) }
    }
    return @($all)
}
function Wait-Window([int]$procId, [string]$name, [int]$seconds = 20) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        foreach ($w in Get-Windows $procId) { try { if ($w.Current.Name -like $name) { return $w } } catch { } }
        Start-Sleep -Milliseconds 300
    }
    throw "No window '$name' within $seconds s"
}
# The launcher's flat-style WinForms buttons expose no UI Automation patterns and report window handles as their
# automation IDs (checked 2026-12-19 in both PowerShells), so controls are found by their visible text and pressed
# with the button-click window message (BM_CLICK), which WinForms handles as a real click.
Add-Type -Namespace NoahUi -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int index);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, string l);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, System.Text.StringBuilder l);
'@
$ControlText = @{ HostCoop = 'Host Co-op'; EmptyTimeout = 'Empty-session timeout:*'; HostStatus = 'Hosting *'; StartRun = 'Start run'
    StopHosting = 'Stop Hosting...'; HostBack = 'Back'; Slot1 = 'Slot 1:*'; Slot2 = 'Slot 2:*'; Slot3 = 'Slot 3:*'
    RecoveryText = 'This slot has a co-op session.*'; ResumeSession = 'Resume Session'; NewSession = 'Start New Session'
    CancelSession = 'Cancel'; StopCancel = 'Cancel'; TimeoutSave = 'Save'; GiveUp = 'Give Up...'; SaveQuit = 'Save*Quit'
    ApproveRollback = 'Approve rollback...'; RetryServer = 'Retry'; EndAtCheckpoint = 'End at checkpoint' }
function Find-Id($parent, [string]$id) {
    if ($id -ne 'TimeoutChoice' -and !$ControlText.ContainsKey($id)) { throw "No control text for $id" }
    foreach ($e in $parent.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
        try {
            if ($id -eq 'TimeoutChoice') { if ($e.Current.ClassName -like '*COMBOBOX*') { return $e } }
            elseif ($e.Current.Name -like $ControlText[$id]) { return $e }
        } catch { }
    }
    return $null
}
function Find-Name($parent, [string]$name) {
    $cond = New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, $name)
    return $parent.FindFirst($Tree::Descendants, $cond)
}
function Close-Window($window) { [void][NoahUi.Native]::PostMessage([IntPtr]$window.Current.NativeWindowHandle, 0x0112, [IntPtr]0xF060, [IntPtr]0) }   # WM_SYSCOMMAND SC_CLOSE, as the title bar's X
function Press-Link($element, [string]$what) {
    # A LinkLabel: a left click on its (right-aligned) link text.
    Step "press: $what"
    $r = $element.Current.BoundingRectangle
    $l = [IntPtr]((([int]($r.Height / 2)) -shl 16) -bor ([int]$r.Width - 12))
    [void][NoahUi.Native]::PostMessage([IntPtr]$element.Current.NativeWindowHandle, 0x0201, [IntPtr]1, $l)
    [void][NoahUi.Native]::PostMessage([IntPtr]$element.Current.NativeWindowHandle, 0x0202, [IntPtr]0, $l)
    Start-Sleep -Milliseconds 400
}
function Wait-Id($parent, [string]$id, [int]$seconds = 20) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $e = Find-Id $parent $id
        if ($e -and !$e.Current.IsOffscreen) { return $e }
        Start-Sleep -Milliseconds 300
    }
    throw "No control '$id' within $seconds s"
}
# Posted, not sent: a button that opens a modal dialog does not return until the dialog closes.
function Press($element, [string]$what) {
    if ($null -eq $element) { throw "Nothing to press for $what" }
    Step "press: $what"
    [void][NoahUi.Native]::PostMessage([IntPtr]$element.Current.NativeWindowHandle, 0x00F5, [IntPtr]0, [IntPtr]0)   # BM_CLICK
    Start-Sleep -Milliseconds 400
}
function Status($main) { $e = Find-Id $main 'HostStatus'; if ($e) { return $e.Current.Name } ; return '' }
function Wait-Status($main, [string]$pattern, [int]$seconds, [string]$what) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $s = Status $main
        if ($s -match $pattern) { Step "status: $($s -replace "`r?`n", ' | ')"; return $s }
        Start-Sleep -Milliseconds 500
    }
    throw "Launcher status did not show $what within $seconds s (last: $(Status $main))"
}
function Answer-Box([string]$title, [string]$button, [int]$seconds = 20) {
    $box = Wait-Window $launcher.Id $title $seconds
    $text = @($box.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name } | Where-Object { $_ }) -join ' | '
    Step "dialog '$title': $text"
    Press (Find-Name $box $button) "$button in '$title'"
    return $text
}

# ---- Processes and files ----
# Every launcher, watchdog and server process seen, in the order first seen, for the evidence record (the launcher
# starts them, so the shared helpers never do).
$script:seenProcesses = [ordered]@{}
function Remember($procs, [string]$role) {
    foreach ($p in @($procs)) {
        if ($null -eq $p -or $script:seenProcesses.Contains([string]$p.ProcessId)) { continue }
        $script:seenProcesses[[string]$p.ProcessId] = [pscustomobject]@{ Tag = "$role-$($script:seenProcesses.Count + 1)"; Role = $role; Pid = $p.ProcessId
            Arguments = (Format-ServerEvidenceText -Context $ctx -Text ([string]$p.CommandLine)); StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null }
    }
    return @($procs)
}
function Watchdogs { Remember @(Get-CimInstance Win32_Process -Filter "Name='NoahCoopLauncher.exe'" | Where-Object { $_.CommandLine -match '--watchdog' }) 'watchdog' }
function Launchers { Remember @(Get-CimInstance Win32_Process -Filter "Name='NoahCoopLauncher.exe'" | Where-Object { $_.CommandLine -notmatch '--watchdog' }) 'launcher' }
function Servers { Remember @(Get-CimInstance Win32_Process -Filter "Name='LittleNoah.exe'" | Where-Object { $_.ExecutablePath -like "$serverCopy\*" }) 'server' }
function ServerLog { @(Read-ServerLogLines -Path (Join-Path $serverCopy 'BepInEx\NoahCoop-server.log')) }
function Fields([string]$file) {
    $d = @{}
    if (Test-Path -LiteralPath $file) { foreach ($l in Get-Content -LiteralPath $file) { $i = $l.IndexOf('='); if ($i -gt 0) { $d[$l.Substring(0, $i)] = $l.Substring($i + 1) } } }
    return $d
}
$watch = Join-Path $data 'Watch'
$sessionDir = Join-Path $data 'Sessions\slot-1'
function Keep-ServerLog([string]$tag) {
    $script:serverLogIndex++
    $src = Join-Path $serverCopy 'BepInEx\NoahCoop-server.log'
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $ctx.EvidenceDir ("server-{0:00}-{1}.log" -f $script:serverLogIndex, $tag)) }
    foreach ($pair in @(@((Join-Path $serverCopy 'BepInEx\LogOutput.log'), 'bepinex.log'), @((Join-Path $serverCopy 'SpacewarTest\GameDriver\trace.log'), 'driver-trace.log'))) {
        if (Test-Path -LiteralPath $pair[0]) { Copy-Item -LiteralPath $pair[0] -Destination (Join-Path $ctx.EvidenceDir ("{0:00}-{1}-{2}" -f $script:serverLogIndex, $tag, $pair[1])) }
    }
    foreach ($f in 'watchdog.log', 'watchdog-status.txt', 'watchdog.txt') {
        $p = Join-Path $watch $f
        if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $ctx.EvidenceDir ("{0:00}-{1}-{2}" -f $script:serverLogIndex, $tag, $f)) }
    }
}
function Wait-Log([string]$pattern, [int]$seconds, [string]$what, [int]$after = 0) {
    $script:hit = $null
    [void](Wait-ServerCondition -Context $ctx -Description $what -Seconds $seconds -Condition {
        $m = @(ServerLog | Select-Object -Skip $after | Where-Object { $_ -match $pattern })
        if ($m.Count -gt 0) { $script:hit = $m[0]; return $true }
        return $null
    })
    Step "log: $(Format-ServerEvidenceText -Context $ctx -Text ($script:hit.Substring([Math]::Min(28, $script:hit.Length))))"
    return $script:hit
}
function Driver([string]$command, [string]$pattern) {
    $dir = Join-Path $serverCopy 'SpacewarTest\GameDriver'
    $trace = Join-Path $dir 'trace.log'
    $seen = @(Read-ServerLogLines -Path $trace | Where-Object { $_ -match $pattern }).Count
    $tmp = Join-Path $dir ('cmd-' + [guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllText($tmp, $command)
    Move-Item -LiteralPath $tmp -Destination (Join-Path $dir 'command.txt') -Force
    Step "driver: $command"
    [void](Wait-ServerCondition -Context $ctx -Description "driver reply to '$command'" -Seconds 20 -Condition {
        if (@(Read-ServerLogLines -Path $trace | Where-Object { $_ -match $pattern }).Count -gt $seen) { return $true }
        return $null
    })
}
function Wait-Ended([string]$what, [int]$seconds = 180) {
    [void](Wait-ServerCondition -Context $ctx -Description $what -Seconds $seconds -Condition { if ((Watchdogs).Count -eq 0 -and (Servers).Count -eq 0) { return $true }; return $null })
}
function Host-Slot([string]$then) {
    # Host Co-op, slot 1, then the S08 choice ($then: resume, new-no, cancel), from the lobby.
    $main = $script:main
    Press (Wait-Id $main 'HostCoop') 'Host Co-op'
    $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 120
    $slot = Find-Id $picker 'Slot1'
    $script:slotText = $slot.Current.Name
    Step "slot 1: $($script:slotText)"
    Press $slot 'slot 1'
    if ($then -eq 'none') { return }
    $prompt = Wait-Window $launcher.Id 'Co-op session in slot 1' 20
    $script:recovery = (Find-Id $prompt 'RecoveryText').Current.Name
    Step "S08 prompt: $($script:recovery -replace "`r?`n", ' | ')"
    switch ($then) {
        'resume' { Press (Find-Id $prompt 'ResumeSession') 'Resume Session' }
        'cancel' { Press (Find-Id $prompt 'CancelSession') 'Cancel' }
        'new-no' {
            Press (Find-Id $prompt 'NewSession') 'Start New Session'
            [void](Answer-Box 'Start New Session' 'No')
            $again = Wait-Window $launcher.Id 'Co-op session in slot 1' 20
            Press (Find-Id $again 'CancelSession') 'Cancel'
        }
        'new-yes' {
            Press (Find-Id $prompt 'NewSession') 'Start New Session'
            [void](Answer-Box 'Start New Session' 'Yes')
        }
    }
}
function Back-ToLobby {
    Press (Wait-Id $script:main 'HostBack' 30) 'Back'
    [void](Wait-Id $script:main 'HostCoop' 10)
}
function Start-Launcher {
    $psi = New-Object System.Diagnostics.ProcessStartInfo($launcherExe, "--dev --test-root `"$testRoot`"")
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables['NOAH_FAILURE_AUDIT'] = '1'
    # Development mode only: with launchGame=1 the launcher's game launch fails on purpose instead of opening Steam.
    $psi.EnvironmentVariables['NOAH_TEST_LAUNCH_FAIL'] = '1'
    $psi.EnvironmentVariables['NOAH_TEST_ART'] = Join-Path $root 'docs\roadmap-local'
    $p = [System.Diagnostics.Process]::Start($psi)
    [void]$ctx.ActiveProcesses.Add($p)
    [void](Launchers)
    return $p
}

try {
    if ((Launchers).Count -gt 0 -or (Watchdogs).Count -gt 0) { throw 'Close every NoahCoopLauncher first.' }
    if (Test-Path -LiteralPath $configFile) { throw "A host settings file already exists in the test root: $configFile" }
    # Only this test makes the LauncherServer copy; one left by a stopped run is removed so each run starts from nothing.
    if (Test-Path -LiteralPath $serverCopy) { Remove-Item -LiteralPath $serverCopy -Recurse -Force; Step "removed a server copy left by an earlier run" }
    New-Item -ItemType Directory -Force $saves | Out-Null
    Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav') $slotSave
    Copy-Item (Join-Path $ctx.EarlySaves 'SystemSave.sav') (Join-Path $saves 'SystemSave.sav')
    $slotHash = (Get-FileHash $slotSave).Hash
    # P1's game records a playthrough ID when it loads a slot; the test opens no game, so it writes that record
    # (key, ID, time, tab-separated, as NoahCoop's Playthroughs store) for slot 1's save folder.
    [IO.File]::WriteAllText((Join-Path $data 'playthroughs.txt'), $saves.ToUpperInvariant() + "|1`t" + [guid]::NewGuid().ToString('N') + "`t" + [DateTimeOffset]::UtcNow.ToString('O') + "`r`n")
    Copy-Item $plugin $pluginBackup
    Copy-Item (Join-Path $BuildDirectory 'NoahCoop.dll') $plugin -Force
    Write-Config '0.5'
    # The test copy lacks only BepInEx 793's version marker: copied from the install so the launcher's runtime check
    # passes without a download, and removed afterwards.
    $marker = Join-Path $testRoot '.doorstop_version'
    $markerAdded = !(Test-Path -LiteralPath $marker)
    if ($markerAdded) { Copy-Item (Join-Path $root '.doorstop_version') $marker }
    $observed.build = [ordered]@{ noahCoop = (Get-FileHash $plugin).Hash.Substring(0, 12); launcher = (Get-FileHash $launcherExe).Hash.Substring(0, 12)
        driver = (Get-FileHash (Join-Path $BuildDirectory 'NoahTestDriver.dll')).Hash.Substring(0, 12) }
    # The shared record (-SkipServerCopy leaves it empty): the NoahCoop and driver builds this test deploys itself.
    $ctx.Build.noahCoopSha256 = (Get-FileHash $plugin).Hash.ToUpperInvariant()
    $ctx.Build.noahCoopShort = $ctx.Build.noahCoopSha256.Substring(0, 12)
    $ctx.Build.testDriverSha256 = (Get-FileHash (Join-Path $BuildDirectory 'NoahTestDriver.dll')).Hash.ToUpperInvariant()
    $ctx.Build.testDriverShort = $ctx.Build.testDriverSha256.Substring(0, 12)
    $ctx.TestDriverLoaded = $true
    Step "launcher test root $testRoot, data $data, empty timeout 0.5 min"

    $launcher = Start-Launcher
    $main = Wait-Window $launcher.Id '*Co-op*' 30
    $timeoutLink = Wait-Id $main 'EmptyTimeout'
    Check 'timeout shown' ($timeoutLink.Current.Name -match '0\.5 min') $timeoutLink.Current.Name

    # ---- closetemplate: closing the launcher while the template is being made ----
    $runsBefore = 0
    if ($phaseList -contains 'closetemplate') {
        Press (Wait-Id $main 'HostCoop') 'Host Co-op (to be closed during the template run)'
        [void](Wait-ServerCondition -Context $ctx -Description 'the template run' -Seconds 900 -PollMilliseconds 1000 -Condition {
            if ((Servers).Count -ge 1 -and @(Get-ChildItem (Join-Path $data 'TemplateRuns') -Directory -ErrorAction SilentlyContinue).Count -ge 1) { return $true }; return $null })
        Start-Sleep 8
        $tplPid = @(Servers)[0].ProcessId
        Close-Window $main
        $exited = $launcher.WaitForExit(30000)
        Start-Sleep 3
        $left = @(Servers).Count
        $runsBefore = @(Get-ChildItem (Join-Path $data 'TemplateRuns') -Directory -ErrorAction SilentlyContinue).Count
        Keep-ServerLog 'closed-template'
        Check 'closing during the template run leaves nothing running' ($exited -and $left -eq 0 -and !(Get-Process -Id $tplPid -ErrorAction SilentlyContinue) -and !(Test-Path -LiteralPath (Join-Path $data 'Template'))) "launcher exited $exited; server-copy processes left $left; template published: $(Test-Path -LiteralPath (Join-Path $data 'Template')); template run profiles kept $runsBefore"
        $launcher = Start-Launcher
        $main = Wait-Window $launcher.Id '*Co-op*' 30
    }

    # ---- first: repeated clicks on first use ----
    $host1 = Wait-Id $main 'HostCoop'
    Step 'Host Co-op pressed three times at once'
    1..3 | ForEach-Object { [void][NoahUi.Native]::PostMessage([IntPtr]$host1.Current.NativeWindowHandle, 0x00F5, [IntPtr]0, [IntPtr]0) }
    $maxServers = 0
    $script:picker = $null; $script:hostError = $null
    [void](Wait-ServerCondition -Context $ctx -Description 'the slot picker (server copy and template first)' -Seconds 1200 -PollMilliseconds 1000 -Condition {
        $script:maxServers = [Math]::Max($script:maxServers, (Servers).Count)
        foreach ($w in Get-Windows $launcher.Id) { try { if ($w.Current.Name -eq 'Host Co-op: choose a save slot') { $script:picker = $w; return $true } } catch { } }
        foreach ($w in Get-Windows $launcher.Id) { try { if ($w.Current.Name -eq 'Host Co-op') { $script:hostError = @($w.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name } | Where-Object { $_ }) -join ' | '; return $true } } catch { } }
        return $null
    })
    if ($script:hostError) { throw "Host Co-op failed: $($script:hostError)" }
    $templateRuns = @(Get-ChildItem (Join-Path $data 'TemplateRuns') -Directory -ErrorAction SilentlyContinue)
    $tpl = Fields (Join-Path $data 'Template\template.txt')
    Check 'one template run' ($templateRuns.Count -eq $runsBefore + 1 -and $maxServers -le 1) "template runs $($templateRuns.Count - $runsBefore) (plus $runsBefore closed earlier), most server processes at once $maxServers"
    Check 'the template records the game build' ((Fields (Join-Path $data 'Template\compat.txt'))['gameAssembly'] -eq (Get-FileHash (Join-Path $testRoot 'GameAssembly.dll')).Hash) 'compat.txt names this GameAssembly.dll'
    Check 'template made natively' ($tpl['phase'] -eq '10020') "template phase $($tpl['phase']), difficulty $($tpl['difficulty'])"
    Copy-Item (Join-Path $data 'Template\template.txt') (Join-Path $ctx.EvidenceDir 'template.txt')
    $tplLog = @(ServerLog | Where-Object { $_ -match 'Template ready|Template failed|asking the game to end the tutorial' })
    Check 'tutorial ended the game''s way' ($tplLog.Count -ge 2 -and ($tplLog -join ' ') -match 'EndDungeonTarget\(Tutorial\)') ($tplLog -join ' / ')
    Keep-ServerLog 'template'
    $copyAudio = [IO.File]::ReadAllBytes((Join-Path $serverCopy 'LittleNoah_Data\globalgamemanagers'))
    $linkedExe = (fsutil hardlink list (Join-Path $serverCopy 'LittleNoah.exe') 2>$null | Measure-Object).Count
    Check 'server copy linked' ($linkedExe -ge 2) "LittleNoah.exe hard links: $linkedExe"
    $pickerWindows = @(Get-Windows $launcher.Id | Where-Object { $_.Current.Name -eq 'Host Co-op: choose a save slot' }).Count
    $slots = 1..3 | ForEach-Object { (Find-Id $script:picker "Slot$_").Current.Name }
    $observed.slots = $slots
    Check 'one slot picker' ($pickerWindows -eq 1) "slot pickers open: $pickerWindows"
    Check 'slot summaries' ($slots[0] -match '^Slot 1: save from .*no co-op session yet' -and $slots[1] -match 'no save yet' -and $slots[2] -match 'no save yet') ($slots -join ' / ')
    # The test driver goes into the server copy before its first hosted start (the launcher never copies plugins).
    New-Item -ItemType Directory -Force (Join-Path $serverCopy 'BepInEx\plugins\NoahTestDriver'), (Join-Path $serverCopy 'SpacewarTest\GameDriver') | Out-Null
    Copy-Item (Join-Path $BuildDirectory 'NoahTestDriver.dll') (Join-Path $serverCopy 'BepInEx\plugins\NoahTestDriver\') -Force
    Press (Find-Id $script:picker 'Slot1') 'slot 1'
    [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town')
    $wd = Watchdogs; $sv = Servers
    $args1 = (Fields (Join-Path $watch 'watchdog.txt'))['args']
    Check 'one watchdog and server' ($wd.Count -eq 1 -and $sv.Count -eq 1) "watchdogs $($wd.Count), servers $($sv.Count)"
    Check 'normal hosting arguments' ($args1 -match '-noah-sessions' -and $args1 -match '-noah-slot 1' -and $args1 -match '-noah-playthrough-store' -and $args1 -match '-noah-empty-timeout 0\.5' -and $args1 -notmatch 'dev-autostart' -and $args1 -notmatch 'fresh-session') (Format-ServerEvidenceText -Context $ctx -Text $args1)
    $hostHidden = Find-Id $main 'HostCoop'
    Check 'Host Co-op unavailable while hosting' ($null -eq $hostHidden -or $hostHidden.Current.IsOffscreen -or !$hostHidden.Current.IsEnabled) 'the Host Co-op button is hidden while hosting'
    Check 'Start run offered in town' ($null -ne (Find-Id $main 'StartRun')) 'Start run shown'

    # ---- tray ----
    if ($phaseList -contains 'tray') {
        Close-Window $main
        Start-Sleep 2
        $visible = @(Get-Windows $launcher.Id | Where-Object { $_.Current.Name -like '*Co-op*' -and !$_.Current.IsOffscreen }).Count
        Check 'close goes to the tray' (!$launcher.HasExited -and $visible -eq 0 -and (Watchdogs).Count -eq 1 -and (Servers).Count -eq 1) "launcher running $(!$launcher.HasExited), windows shown $visible, watchdogs $((Watchdogs).Count), servers $((Servers).Count)"
        $second = Start-Launcher
        $secondExited = $second.WaitForExit(10000)
        $main = Wait-Window $launcher.Id '*Co-op*' 10
        $script:main = $main
        Check 'reopening shows the same launcher' ($secondExited -and (Launchers).Count -eq 1 -and (Status $main) -match 'Ready') "second launcher exited $secondExited, launchers $((Launchers).Count), status $((Status $main) -replace "`r?`n", ' | ')"
    }
    $script:main = $main

    # ---- idle (S11) ----
    if ($phaseList -contains 'idle') {
        $n = (ServerLog).Count
        Driver 'players 0' 'players: connected = 0'
        [void](Wait-Log 'initial waiting is exempt' 10 'initial waiting exemption' $n)
        Start-Sleep 40
        $frozeEarly = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'frozen|timed out' }).Count
        Check 'initial waiting never times out' ($frozeEarly -eq 0 -and (Servers).Count -eq 1) "40 s past the 30 s timeout with nobody ever connected: freeze or timeout lines $frozeEarly"
        Driver 'players 1' 'players: connected = 1'
        $n = (ServerLog).Count
        Driver 'players 0' 'players: connected = 0'
        [void](Wait-Log 'the last player left' 10 'empty session' $n)
        $fz = Wait-Log 'play is frozen' 30 'freeze' $n
        $st = Wait-Status $main 'Session empty' 15 'the empty session'
        Check 'empty session freezes play' ($fz -match 'system menu') ($st -replace "`r?`n", ' | ')
        Driver 'players 1' 'players: connected = 1'
        [void](Wait-Log 'a player is back' 10 'return' $n)
        [void](Wait-Log 'play resumes' 15 'resume' $n)
        $st = Wait-Status $main 'Ready: waiting in town' 20 'ready again'
        Check 'a returning player resumes play' ((ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'timed out' }).Count -eq 0) 'no timeout after the player came back'
    }

    # ---- timeout setting ----
    if ($phaseList -contains 'timeout') {
        Press (Find-Id $main 'EmptyTimeout') 'the empty-session timeout'
        $dlg = Wait-Window $launcher.Id 'Empty-session timeout' 10
        $combo = Find-Id $dlg 'TimeoutChoice'
        # The choice list: its entries by text (CB_FINDSTRINGEXACT), then 30 minutes selected (CB_SETCURSEL).
        $ch = [IntPtr]$combo.Current.NativeWindowHandle
        $observed.timeoutChoices = @('5 minutes', '10 minutes', '15 minutes', '30 minutes', '60 minutes', 'Unlimited' | Where-Object { [int][NoahUi.Native]::SendMessage($ch, 0x0158, [IntPtr](-1), $_) -ge 0 })
        [void][NoahUi.Native]::SendMessage($ch, 0x014E, [IntPtr]([int][NoahUi.Native]::SendMessage($ch, 0x0158, [IntPtr](-1), '30 minutes')), [IntPtr]0)
        Press (Find-Id $dlg 'TimeoutSave') 'Save'
        [void](Answer-Box 'Little Noah Co-op' 'OK')
        Start-Sleep 1
        $saved = (Fields $configFile)['emptyTimeout']
        $shown = (Find-Id $main 'EmptyTimeout').Current.Name
        Check 'timeout setting saved' ($saved -eq '30' -and $shown -match '30 min') "settings file emptyTimeout=$saved, shown '$shown'"
        Check 'unlimited offered' (($observed.timeoutChoices -join ',') -match 'Unlimited') ($observed.timeoutChoices -join ', ')
        Write-Config '0.5'   # the short test timeout again, for the next starts
    }

    # ---- S11 timeout in town (Save & Quit) ----
    if ($phaseList -contains 'idle') {
        $n = (ServerLog).Count
        Driver 'players 1' 'players: connected = 1'
        Driver 'players 0' 'players: connected = 0'
        [void](Wait-Log 'play is frozen' 30 'freeze' $n)
        $to = Wait-Log 'timed out' 90 'the timeout' $n
        Wait-Ended 'the server to stop after the timeout'
        $exit = Fields (Join-Path $watch 'server\NoahServer-exit.txt')
        $wstat = Fields (Join-Path $watch 'watchdog-status.txt')
        $session = Fields (Join-Path $sessionDir 'current\NoahServer-session.txt')
        $st = Wait-Status $main 'Hosting has ended' 15 'hosting ended'
        Keep-ServerLog 'town-timeout'
        $townStop = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'does not offer Save & Quit in this town' }).Count -gt 0
        $observed.townTimeout = if ($townStop) { 'the game offered no Save & Quit in this town: the town checkpoint was kept' } else { 'Save & Quit' }
        Check 'timeout stops cleanly in town' ($exit['kind'] -eq 'timeout' -and $wstat['state'] -eq 'finished' -and ($exit['why'] -match 'Save & Quit' -or $townStop)) "exit kind $($exit['kind'])  ($($exit['why'])); $($observed.townTimeout); watchdog $($wstat['state']): $($wstat['why'])"
        Check 'no restart after the timeout' (@(Get-Content (Join-Path $watch 'watchdog.log') | Where-Object { $_ -match 'Restart \d' }).Count -eq 0) 'the watchdog log has no restart'
        Check 'session kept for resume' ($session['state'] -in @('suspended', 'town') -and $session['where'] -eq 'town') "session state $($session['state']), where $($session['where']), checkpoint $($session['checkpoint'])"
        Check 'launcher shows the end' ($st -match 'timed out') ($st -replace "`r?`n", ' | ')
        Back-ToLobby
    }

    # ---- S08 prompt ----
    if ($phaseList -contains 'prompt') {
        $before = (Get-FileHash (Join-Path $sessionDir 'session.txt')).Hash
        $archives = @(Get-ChildItem $sessionDir -Directory | Where-Object Name -ne 'current').Count
        Host-Slot 'cancel'
        Check 'slot shows its session' ($script:slotText -match 'co-op session: (suspended|in town)') $script:slotText
        Check 'S08 summary' ($script:recovery -match 'Where: town' -and $script:recovery -match 'Difficulty: ' -and $script:recovery -match 'Checkpoint time: \d' -and $script:recovery -match 'Players: ') ($script:recovery -replace "`r?`n", ' | ')
        Start-Sleep 3
        Check 'Cancel changes nothing' ((Watchdogs).Count -eq 0 -and (Get-FileHash (Join-Path $sessionDir 'session.txt')).Hash -eq $before) "watchdogs $((Watchdogs).Count), session record unchanged"
        Host-Slot 'new-no'
        Start-Sleep 3
        $archivesNow = @(Get-ChildItem $sessionDir -Directory | Where-Object Name -ne 'current').Count
        Check 'declined Start New Session changes nothing' ((Watchdogs).Count -eq 0 -and $archivesNow -eq $archives -and (Get-FileHash (Join-Path $sessionDir 'session.txt')).Hash -eq $before) "watchdogs $((Watchdogs).Count), archives $archives -> $archivesNow"
        Host-Slot 'resume'
        [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town after resume')
        $args2 = (Fields (Join-Path $watch 'watchdog.txt'))['args']
        $archivesNow = @(Get-ChildItem $sessionDir -Directory | Where-Object Name -ne 'current').Count
        Check 'Resume keeps the session' ($args2 -notmatch 'fresh-session' -and $archivesNow -eq $archives) "fresh-session passed: $($args2 -match 'fresh-session'); archives $archives -> $archivesNow"
    }

    # ---- fight: an empty fight times out, the next start resumes, Give Up through the launcher ----
    if ($phaseList -contains 'fight') {
        $n = (ServerLog).Count
        Press (Wait-Id $main 'StartRun') 'Start run'
        [void](Wait-Log 'Starting dungeon .* on P1.s start command' 30 'the start command' $n)
        [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
        # Through the game's own room changes to the first uncleared fight, where the game offers no Save & Quit.
        $fight = $false
        for ($i = 0; $i -lt 6 -and !$fight; $i++) {
            Start-Sleep 3
            $trace = Join-Path $serverCopy 'SpacewarTest\GameDriver\trace.log'
            Driver 'cleared' 'cleared: map='
            $c = @(Read-ServerLogLines -Path $trace | Where-Object { $_ -match 'cleared: map=' })[-1]
            Step "room: $c"
            if ($c -match ' clear=False') { $fight = $true; break }
            $n2 = (ServerLog).Count
            Driver 'nextroom' 'nextroom: '
            [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 90 'the next room checkpoint' $n2)
        }
        Check 'an uncleared fight reached' $fight $c
        Start-Sleep 5
        $n = (ServerLog).Count
        Driver 'players 1' 'players: connected = 1'
        Driver 'players 0' 'players: connected = 0'
        [void](Wait-Log 'play is frozen' 60 'freeze in the run' $n)
        $to = Wait-Log 'timed out' 90 'the timeout in the run' $n
        Wait-Ended 'the server to stop after the run timeout'
        $exit = Fields (Join-Path $watch 'server\NoahServer-exit.txt')
        $session = Fields (Join-Path $sessionDir 'current\NoahServer-session.txt')
        Keep-ServerLog 'run-timeout'
        $observed.runTimeout = (Format-ServerEvidenceText -Context $ctx -Text $to)
        Check 'run timeout stops cleanly' ($exit['kind'] -eq 'timeout') "exit kind $($exit['kind']) ($($exit['why'])); $($observed.runTimeout)"
        Check 'empty fight keeps its entrance checkpoint (S47)' ((@(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'disabled it here' }).Count -gt 0) -and $exit['why'] -match 'last valid checkpoint') "$($exit['why']); the game's menu refused Save & Quit: $(@(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'disabled it here' }).Count -gt 0)"
        Check 'run session kept' ($session['where'] -ne 'town' -and $session['state'] -in @('run', 'suspended')) "session state $($session['state']), where $($session['where']), checkpoint $($session['checkpoint'])"
        Back-ToLobby
        Host-Slot 'resume'
        Check 'S08 shows the run' ($script:recovery -notmatch 'Where: town') ($script:recovery -replace "`r?`n", ' | ')
        [void](Wait-Status $main 'server: ready' 400 'ready in the run')
        $n = (ServerLog).Count
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'StopCancel') 'Cancel'
        Start-Sleep 3
        Check 'Stop Hosting Cancel sends nothing' ((Get-ChildItem (Join-Path $sessionDir 'current') -Filter 'NoahServer.*' -File | Where-Object Name -match '\.(suspend|giveup|cancel)$').Count -eq 0 -and (Servers).Count -eq 1) 'no choice file, server running'
        # A new game keeps Give Up off until its story passes phase 10020 (step 13 finding: the game sets the switch when
        # the file is made; seeds at 10030 have it on). The launcher must show the game's refusal, and hosting goes on.
        [void](Wait-ServerCondition -Context $ctx -Description 'free play for Give Up' -Seconds 120 -Condition { if ((Status $main) -match 'server: ready') { return $true }; return $null })
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'GiveUp') 'Give Up'
        $text = Answer-Box 'Confirm Give Up' 'Yes'
        Check 'Give Up names the run' ($text -match 'Give Up the run in') $text
        $refusal = Answer-Box 'Stop Hosting' 'OK' 30
        Check 'the launcher shows the game''s Give Up refusal' ($refusal -match 'disabled it here' -and $refusal -match 'Hosting continues' -and (Servers).Count -eq 1) ($refusal -replace "`r?`n", ' | ')
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'SaveQuit') 'Save & Quit'
        $refusal = Answer-Box 'Stop Hosting' 'OK' 30
        Check 'the launcher shows the game''s Save & Quit refusal in a fight' ($refusal -match 'disabled it here' -and (Servers).Count -eq 1) ($refusal -replace "`r?`n", ' | ')
        # Hosting ends by the empty-session timeout, at the room's entrance.
        $n = (ServerLog).Count
        Driver 'players 1' 'players: connected = 1'
        Driver 'players 0' 'players: connected = 0'
        [void](Wait-Log 'timed out' 90 'the timeout after the refusals' $n)
        Wait-Ended 'the server to stop after the second run timeout'
        Keep-ServerLog 'refusals'
        Back-ToLobby

        # A session from a template further into the story (the step 10 seed, phase 10030), started through the
        # confirmed Start New Session: Give Up through the launcher ends the run.
        $seedTemplate = Join-Path $data 'SeedTemplate'
        New-Item -ItemType Directory -Force $seedTemplate | Out-Null
        foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Copy-Item (Join-Path $ctx.EarlySaves $f) (Join-Path $seedTemplate $f) }
        [IO.File]::WriteAllText((Join-Path $seedTemplate 'template.txt'), "slot=$((Get-FileHash (Join-Path $seedTemplate 'SaveData00.sav')).Hash)`r`nsystem=$((Get-FileHash (Join-Path $seedTemplate 'SystemSave.sav')).Hash)`r`nphase=10030`r`ncreated=$([DateTime]::UtcNow.ToString('o'))`r`n")
        [IO.File]::WriteAllText((Join-Path $seedTemplate 'compat.txt'), "gameAssembly=$((Get-FileHash (Join-Path $testRoot 'GameAssembly.dll')).Hash)`r`n")
        $script:templateFolder = $seedTemplate
        Write-Config '0.5'
        $archives = @(Get-ChildItem $sessionDir -Directory | Where-Object Name -ne 'current').Count
        Host-Slot 'new-yes'
        [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town in the new session')
        $args3 = (Fields (Join-Path $watch 'watchdog.txt'))['args']
        $archivesNow = @(Get-ChildItem $sessionDir -Directory | Where-Object Name -ne 'current').Count
        Check 'confirmed Start New Session keeps the old one aside' ($args3 -match 'fresh-session' -and $archivesNow -eq $archives + 1) "fresh-session passed: $($args3 -match 'fresh-session'); archives $archives -> $archivesNow"
        $n = (ServerLog).Count
        Press (Wait-Id $main 'StartRun') 'Start run'
        [void](Wait-Log 'Starting dungeon .* on P1.s start command' 30 'the start command' $n)
        [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
        [void](Wait-ServerCondition -Context $ctx -Description 'free play for Give Up' -Seconds 120 -Condition { if ((Status $main) -match 'server: ready') { return $true }; return $null })
        # Step 13 review: a Save & Quit refused before it starts (here: a Give Up request waits for confirmation) is
        # shown with the server's reason, like the game's own refusals.
        $prof = Join-Path $sessionDir 'current'
        $m = (ServerLog).Count
        [IO.File]::WriteAllText((Join-Path $prof 'NoahServer.giveup'), '')
        [void](Wait-Log 'P1 asked to Give Up' 20 'a Give Up request left waiting' $m)
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'SaveQuit') 'Save & Quit'
        $refusal = Answer-Box 'Stop Hosting' 'OK' 30
        Check 'a Save & Quit refused before it starts is shown' ($refusal -match 'Save & Quit refused' -and $refusal -match 'Hosting continues' -and (Servers).Count -eq 1) ($refusal -replace "`r?`n", ' | ')
        $m = (ServerLog).Count
        [IO.File]::WriteAllText((Join-Path $prof 'NoahServer.cancel'), '')
        [void](Wait-Log 'P1 cancelled Give Up' 20 'the waiting Give Up cancelled' $m)
        [void](Wait-ServerCondition -Context $ctx -Description 'free play for Give Up' -Seconds 120 -Condition { if ((Status $main) -match 'server: ready') { return $true }; return $null })
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'GiveUp') 'Give Up'
        $text = Answer-Box 'Confirm Give Up' 'Yes'
        [void](Wait-Log 'P1 confirmed Give Up' 30 'the confirmed Give Up' $n)
        Wait-Ended 'the server to stop after Give Up' 300
        $wstat = Fields (Join-Path $watch 'watchdog-status.txt')
        $session = Fields (Join-Path $sessionDir 'current\NoahServer-session.txt')
        Keep-ServerLog 'giveup'
        Check 'Give Up ends hosting in town' ($wstat['state'] -eq 'finished' -and $session['where'] -eq 'town') "watchdog $($wstat['state']): $($wstat['why']); session $($session['state']) in $($session['where'])"
        Back-ToLobby
    }

    # ---- unlimited: a failed game launch, and the unlimited timeout ----
    if ($phaseList -contains 'unlimited') {
        Write-Config 'unlimited' -LaunchGame
        Host-Slot 'resume'
        $box = Answer-Box 'Host Co-op' 'OK' 60
        [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town after the failed game launch')
        Check 'a failed game launch keeps hosting managed' ($box -match 'your game could not be opened' -and $null -ne (Find-Id $main 'StopHosting') -and (Watchdogs).Count -eq 1 -and (Servers).Count -eq 1) "$($box -replace "`r?`n", ' | '); Stop Hosting shown: $($null -ne (Find-Id $main 'StopHosting'))"
        $args4 = (Fields (Join-Path $watch 'watchdog.txt'))['args']
        $n = (ServerLog).Count
        Driver 'players 1' 'players: connected = 1'
        Driver 'players 0' 'players: connected = 0'
        [void](Wait-Log 'play is frozen' 30 'the freeze with no timeout' $n)
        Start-Sleep 75
        $ended = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'timed out|Stopping at the last valid' }).Count
        Check 'the unlimited timeout never stops the session' ($args4 -match '-noah-empty-timeout unlimited' -and $ended -eq 0 -and (Servers).Count -eq 1 -and (Status $main) -match 'Session empty') "arguments name unlimited: $($args4 -match '-noah-empty-timeout unlimited'); stop lines after 75 s empty: $ended; status $((Status $main) -replace "`r?`n", ' | ')"
        Driver 'players 1' 'players: connected = 1'
        [void](Wait-Log 'play resumes' 15 'resume' $n)
        $m = (ServerLog).Count
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'SaveQuit') 'Save & Quit'
        Wait-Ended 'the server to stop after Save & Quit' 120
        Keep-ServerLog 'unlimited'
        $exit = Fields (Join-Path $watch 'server\NoahServer-exit.txt')
        Check 'hosting ends on P1''s Save & Quit' ($exit['kind'] -in @('suspended', 'stopped')) "exit kind $($exit['kind']) ($($exit['why']))"
        Write-Config '0.5'
        Back-ToLobby
    }

    # ---- holds: Stop Hosting while the server holds for P1 ----
    if ($phaseList -contains 'holds') {
        $cur = Join-Path $sessionDir 'current'
        $cpDir = Join-Path $cur 'NoahServer-checkpoints'
        $keep = Join-Path $ctx.WorkDir 'holds-current'
        Copy-Item -LiteralPath $cur -Destination $keep -Recurse
        $damaged = @()
        foreach ($nm in 'A', 'B') {
            $p = Join-Path $cpDir "$nm.sav"
            if (Test-Path -LiteralPath $p) { $b = [IO.File]::ReadAllBytes($p); for ($i = 40; $i -lt [Math]::Min($b.Length, 400); $i++) { $b[$i] = 0xEE }; [IO.File]::WriteAllBytes($p, $b); $damaged += $nm }
        }
        $b = [IO.File]::ReadAllBytes((Join-Path $cur 'SaveData00.sav')); [IO.File]::WriteAllBytes((Join-Path $cur 'SaveData00.sav'), $b[0..([Math]::Floor($b.Length / 3))])
        function Recovery-Hashes { @(Get-ChildItem -LiteralPath $cpDir -File | Sort-Object Name | ForEach-Object { "$($_.Name)=$((Get-FileHash -LiteralPath $_.FullName).Hash)" }) + @("slot=$((Get-FileHash -LiteralPath (Join-Path $cur 'SaveData00.sav')).Hash)") -join ';' }
        $before = Recovery-Hashes
        Step "damaged checkpoints $($damaged -join ', ') and cut the slot save; recovery files: $(@(Get-ChildItem -LiteralPath $cpDir -File).Count)"
        $n = (ServerLog).Count
        Host-Slot 'resume'
        $st = Wait-Status $main 'server: blocked' 400 'the server holding for P1'
        $approve = $null -ne (Find-Id $main 'ApproveRollback')
        Check 'the server holds for P1 with damaged checkpoints' ($st -match 'Waiting for P1|No valid checkpoint') "$($st -replace "`r?`n", ' | '); rollback approval offered: $approve"
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting while the server holds'
        $text = Answer-Box 'Stop Hosting' 'Yes'
        Wait-Ended 'the held server to end' 60
        Keep-ServerLog 'holds'
        $exit = Fields (Join-Path $watch 'server\NoahServer-exit.txt')
        $wstat = Fields (Join-Path $watch 'watchdog-status.txt')
        $after = Recovery-Hashes
        $since = @(ServerLog | Select-Object -Skip $n)
        Check 'Stop Hosting during a hold ends it through End, keeping every recovery file' ($text -match 'waiting for your choice' -and $text -match 'nothing is approved' -and $text -notmatch 'nothing is lost' -and
            $exit['kind'] -eq 'stopped' -and $wstat['state'] -eq 'finished' -and $after -eq $before -and !($since -match 'Restored stage generation|P1 approved')) "$($text -replace "`r?`n", ' | '); exit $($exit['kind']) ($($exit['why'])); watchdog $($wstat['state']); recovery files unchanged: $($after -eq $before)"
        # Second review: the launcher's rollback approval. The same damage again, from the copy kept before it.
        function Damage-Session([switch]$Stage) {
            Remove-Item -LiteralPath $cur -Recurse -Force
            Copy-Item -LiteralPath $keep -Destination $cur -Recurse
            $names = @('A', 'B') + $(if ($Stage) { @('stage') } else { @() })
            foreach ($nm in $names) {
                $p = Join-Path $cpDir "$nm.sav"
                if (Test-Path -LiteralPath $p) { $b = [IO.File]::ReadAllBytes($p); for ($i = 40; $i -lt [Math]::Min($b.Length, 400); $i++) { $b[$i] = 0xEE }; [IO.File]::WriteAllBytes($p, $b) }
            }
            $b = [IO.File]::ReadAllBytes((Join-Path $cur 'SaveData00.sav')); [IO.File]::WriteAllBytes((Join-Path $cur 'SaveData00.sav'), $b[0..([Math]::Floor($b.Length / 3))])
        }
        function End-ByTimeout([string]$what) {
            $m = (ServerLog).Count
            Driver 'players 1' 'players: connected = 1'
            Driver 'players 0' 'players: connected = 0'
            [void](Wait-Log 'timed out' 120 "the timeout after $what" $m)
            Wait-Ended "the server to stop after $what" 180
        }
        Back-ToLobby
        Damage-Session
        $stageMf = Fields (Join-Path $cpDir 'stage.txt')
        $before = Recovery-Hashes
        $n = (ServerLog).Count
        Host-Slot 'resume'
        [void](Wait-Status $main 'server: blocked' 400 'the hold for the rollback approval')
        $req = Get-Content -LiteralPath (Join-Path $cur 'NoahServer-rollback.txt') -Raw
        Press (Wait-Id $main 'ApproveRollback' 20) 'Approve rollback (to decline)'
        $text = Answer-Box 'Approve rollback' 'No'
        Start-Sleep 6
        $since = @(ServerLog | Select-Object -Skip $n)
        Check 'declining the rollback in the launcher changes nothing' ($text -match 'Approve this rollback' -and !($since -match 'Restored stage generation|P1 approved') -and (Recovery-Hashes) -eq $before -and
            (Status $main) -match 'server: blocked' -and !(Test-Path -LiteralPath (Join-Path $cur 'NoahServer.rollback'))) "$($text -replace "`r?`n", ' | '); still blocked, recovery files unchanged, no approval written"
        Press (Wait-Id $main 'ApproveRollback' 20) 'Approve rollback'
        [void](Answer-Box 'Approve rollback' 'Yes')
        $restored = Wait-Log 'Restored stage generation' 60 'the approved restore' $n
        [void](Wait-Status $main 'server: ready' 400 'ready after the approved rollback')
        Keep-ServerLog 'rollback-approved'
        Check 'approving in the launcher restores the stage backup named in the request' ($restored -match 'P1 approved restoring the stage backup' -and $restored -match "generation $($stageMf['generation'])\b" -and
            $req -match "generation $($stageMf['generation'])\b" -and (Get-FileHash $slotSave).Hash -eq $slotHash) "request: $(($req -split "`r?`n")[1]); log: $($restored.Substring([Math]::Min(28, $restored.Length))); stage manifest generation $($stageMf['generation']); P1's slot save unchanged"
        End-ByTimeout 'the restored session'
        Keep-ServerLog 'rollback-end'
        Back-ToLobby

        # The launcher's Retry: nothing usable at all (both room checkpoints and the stage backup damaged), then the
        # files are good again and P1 presses Retry.
        Damage-Session -Stage
        $n = (ServerLog).Count
        Host-Slot 'resume'
        $st = Wait-Status $main 'server: blocked' 400 'the hold with nothing usable'
        $retryShown = $null -ne (Find-Id $main 'RetryServer')
        Remove-Item -LiteralPath $cur -Recurse -Force
        Copy-Item -LiteralPath $keep -Destination $cur -Recurse
        Press (Wait-Id $main 'RetryServer' 20) 'Retry'
        $ok = Wait-Log 'Checkpoint recovery succeeded after P1.s retry' 60 'the retried recovery' $n
        [void](Wait-Status $main 'server: ready' 400 'ready after the retry')
        Keep-ServerLog 'retry'
        Check 'the launcher''s Retry recovers once the checkpoints are good again' ($st -match 'No valid checkpoint' -and $retryShown -and $ok -and !(@(ServerLog | Select-Object -Skip $n) -match 'P1 approved') -and (Get-FileHash $slotSave).Hash -eq $slotHash) "$($st -replace "`r?`n", ' | '); Retry shown $retryShown; $($ok.Substring([Math]::Min(28, $ok.Length)))"
        End-ByTimeout 'the retried session'

        # The session as it was before the damage, for the next phases.
        Remove-Item -LiteralPath $cur -Recurse -Force
        Copy-Item -LiteralPath $keep -Destination $cur -Recurse
        Back-ToLobby
    }

    # ---- template: a damaged template is refused before use ----
    if ($phaseList -contains 'template') {
        $tdir = if ($script:templateFolder) { $script:templateFolder } else { Join-Path $data 'Template' }
        $sys = Join-Path $tdir 'SystemSave.sav'
        [IO.File]::WriteAllBytes($sys, [IO.File]::ReadAllBytes($sys) + [byte[]](0))
        $damagedHash = (Get-FileHash $sys).Hash
        Press (Wait-Id $script:main 'HostCoop') 'Host Co-op with a damaged template'
        $text = Answer-Box 'Server template' 'No' 60
        Start-Sleep 3
        Check 'a damaged template is refused before use' ($text -match 'does not match its own record' -and (Watchdogs).Count -eq 0 -and (Servers).Count -eq 0 -and (Get-FileHash $sys).Hash -eq $damagedHash) "$($text -replace "`r?`n", ' | '); nothing started, template untouched"
        Press (Wait-Id $script:main 'HostCoop' 20) 'Host Co-op, then make a new template'
        [void](Answer-Box 'Server template' 'Yes' 60)
        $picker = Wait-Window $launcher.Id 'Host Co-op: choose a save slot' 900
        Close-Window $picker
        Start-Sleep 2
        $aside = @(Get-ChildItem (Split-Path $tdir) -Directory | Where-Object Name -like "$(Split-Path $tdir -Leaf).set-aside-*")
        $tpl = Fields (Join-Path $tdir 'template.txt')
        Check 'Yes sets the damaged template aside and makes a new one natively' ($aside.Count -eq 1 -and (Get-FileHash (Join-Path $aside[0].FullName 'SystemSave.sav')).Hash -eq $damagedHash -and $tpl['phase'] -eq '10020' -and (Test-Path (Join-Path $tdir 'compat.txt'))) "set aside: $($aside.Name -join ', '); new template phase $($tpl['phase'])"
        Keep-ServerLog 'template-remade'
    }

    # ---- stop: Save & Quit, stopping while starting, closing the launcher ----
    if ($phaseList -contains 'stop') {
        Host-Slot 'resume'
        [void](Wait-Status $main 'Ready: waiting in town' 400 'ready in town')
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Check 'Give Up unavailable in town' (!(Find-Id $dlg 'GiveUp').Current.IsEnabled) 'Give Up disabled outside a run'
        $n = (ServerLog).Count
        Press (Find-Id $dlg 'SaveQuit') 'Save & Quit'
        Wait-Ended 'the server to stop after Save & Quit' 120
        $exit = Fields (Join-Path $watch 'server\NoahServer-exit.txt')
        $st = Wait-Status $main 'Hosting has ended' 15 'hosting ended'
        Keep-ServerLog 'save-quit'
        # The game offers Save & Quit in a town reached from a run, and turns it off in a town the session was loaded into,
        # where the town save is the checkpoint and hosting stops keeping it (step 13 finding). Either is a clean stop.
        $townStop = @(ServerLog | Select-Object -Skip $n | Where-Object { $_ -match 'does not offer Save & Quit in this town' }).Count -gt 0
        Check 'Stop Hosting in town through the launcher' (($exit['kind'] -eq 'suspended' -and !$townStop) -or ($exit['kind'] -eq 'stopped' -and $townStop)) "exit kind $($exit['kind'])  ($($exit['why'])); game offered Save & Quit: $(!$townStop); $($st -replace "`r?`n", ' | ')"
        # A label shows "&" only with UseMnemonic off, which WinForms sets as the static control's SS_NOPREFIX (0x80)
        # style (seen 19 December 2026 as "Save  Quit" on screen). UI Automation on .NET Framework reads "Save  Quit"
        # either way, so the style is what is checked; the window's text must still hold the "&".
        $label = Find-Id $main 'HostStatus'
        $style = [NoahUi.Native]::GetWindowLong([IntPtr]$label.Current.NativeWindowHandle, -16)
        $sb = New-Object System.Text.StringBuilder 512
        [void][NoahUi.Native]::SendMessage([IntPtr]$label.Current.NativeWindowHandle, 0x000D, [IntPtr]512, $sb)   # WM_GETTEXT
        Check 'the status shows "&" as written' ((($style -band 0x80) -ne 0) -and ($townStop -or $sb.ToString() -match 'Save & Quit')) "SS_NOPREFIX $(($style -band 0x80) -ne 0); text: $($sb.ToString() -replace "`r?`n", ' | ')"
        Back-ToLobby
        # Second review: the server becomes ready while P1 reads the stop question. Nothing is stopped.
        Host-Slot 'resume'
        [void](Wait-ServerCondition -Context $ctx -Description 'the server process' -Seconds 60 -Condition { if ((Servers).Count -eq 1) { return $true }; return $null })
        Start-Sleep 2
        $pidBefore = @(Servers)[0].ProcessId
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting while starting (answered once ready)'
        $q = Wait-Window $launcher.Id 'Stop Hosting' 20
        $qText = @($q.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name } | Where-Object { $_ }) -join ' | '
        [void](Wait-Status $main 'Ready: waiting in town' 400 'ready while the question is open')
        Press (Find-Name $q 'Yes') 'Yes, after the server became ready'
        Start-Sleep 1
        $text = Answer-Box 'Stop Hosting' 'OK' 30
        Start-Sleep 3
        Check 'a server that became ready during the question is not stopped' ($qText -match 'not hosting a world yet' -and $text -match 'Nothing was stopped' -and $text -match 'now ready' -and
            (Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $pidBefore -and !(Test-Path -LiteralPath (Join-Path $watch 'server\NoahServer.stopstartup'))) "question: $($qText -replace "`r?`n", ' | '); answer: $($text -replace "`r?`n", ' | ')"
        # The server's own guard: a request naming another process is ignored; one for this process is refused once ready.
        $req = Join-Path $watch 'server\NoahServer.stopstartup'
        $m = (ServerLog).Count
        [IO.File]::WriteAllText($req, "pid=$($pidBefore + 1)`r`n")
        $ign = Wait-Log 'Ignored a startup stop request for another server process' 20 'the request for another process ignored' $m
        [IO.File]::WriteAllText($req, "pid=$pidBefore`r`n")
        $ref = Wait-Log 'Startup stop refused' 20 'the request refused once ready' $m
        Start-Sleep 2
        $refFile = Get-Content -LiteralPath (Join-Path $watch 'server\NoahServer-startstop-refused.txt') -Raw -ErrorAction SilentlyContinue
        Check 'the server ignores another process''s startup stop and refuses one once it hosts' ($ign -and $ref -match 'hosting a world' -and $refFile -match 'hosting a world' -and (Servers).Count -eq 1 -and @(Servers)[0].ProcessId -eq $pidBefore) "$($ign.Substring([Math]::Min(28, $ign.Length))) / $($ref.Substring([Math]::Min(28, $ref.Length)))"
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting'
        $dlg = Wait-Window $launcher.Id 'Stop Hosting' 10
        Press (Find-Id $dlg 'SaveQuit') 'Save & Quit'
        Wait-Ended 'the server to stop after Save & Quit' 120
        Keep-ServerLog 'ready-during-question'
        Back-ToLobby

        # A starting server, asked by the launcher, stops itself (normal startup cancellation).
        Host-Slot 'resume'
        [void](Wait-ServerCondition -Context $ctx -Description 'the server process' -Seconds 60 -Condition { if ((Servers).Count -eq 1) { return $true }; return $null })
        Start-Sleep 2
        Press (Wait-Id $main 'StopHosting') 'Stop Hosting while starting'
        $text = Answer-Box 'Stop Hosting' 'Yes'
        Wait-Ended 'the starting server to stop' 90
        $wstat = Fields (Join-Path $watch 'watchdog-status.txt')
        $exit = Fields (Join-Path $watch 'server\NoahServer-exit.txt')
        Keep-ServerLog 'stop-starting'
        $err = @(Get-Windows $launcher.Id | Where-Object { $_.Current.Name -eq 'Stop Hosting' }).Count
        Check 'stopping a starting server' ($text -match 'not hosting a world yet' -and $exit['kind'] -eq 'stopped' -and $exit['why'] -match 'before hosting a world' -and $wstat['state'] -eq 'finished' -and (Servers).Count -eq 0 -and $err -eq 0) "watchdog $($wstat['state']): $($wstat['why']); exit $($exit['kind']); $text"
        Back-ToLobby
        Close-Window $main
        $closed = $launcher.WaitForExit(10000)
        Check 'closing without hosting exits' $closed "launcher exited $closed"
    }

    Check 'P1 slot save untouched' ((Get-FileHash $slotSave).Hash -eq $slotHash) 'the test slot save hash is unchanged'
    $outcome = if ($failures.Count -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message); Step "FAILED: $($_.Exception.Message)"
    try { Keep-ServerLog 'failure' } catch { }
    try { $shot = Join-Path $ctx.EvidenceDir 'failure-windows.txt'; Get-Windows $launcher.Id | ForEach-Object { $_.Current.Name } | Set-Content $shot } catch { }
} finally {
    foreach ($w in Watchdogs) { try { Stop-Process -Id $w.ProcessId -Force } catch { } }
    foreach ($s in Servers) { try { Stop-Process -Id $s.ProcessId -Force } catch { } }
    # (nothing runs in the background: clicks are posted messages)
    if ($launcher -and !$launcher.HasExited) { try { $launcher.Kill() } catch { } }
    Start-Sleep 2
    try { if (Test-Path -LiteralPath $pluginBackup) { Copy-Item $pluginBackup $plugin -Force } } catch { $ctx.CleanupErrors++ }
    try { if (Test-Path -LiteralPath $configFile) { Remove-Item -LiteralPath $configFile -Force } } catch { $ctx.CleanupErrors++ }
    try { if ($markerAdded) { Remove-Item -LiteralPath $marker -Force } } catch { $ctx.CleanupErrors++ }
    try { foreach ($f in Get-ChildItem $data -Recurse -File -Filter '*.sav' -ErrorAction SilentlyContinue) { } ; Remove-Item -LiteralPath $data -Recurse -Force; if (Test-Path -LiteralPath $serverCopy) { Remove-Item -LiteralPath $serverCopy -Recurse -Force } } catch { Step "could not remove $data`: $($_.Exception.Message)"; $ctx.CleanupErrors++ }
    $observed.checks = $checks
    foreach ($r in $script:seenProcesses.Values) { [void]$ctx.StartupOrder.Add("$($r.Tag):$($r.Role)"); [void]$ctx.Processes.Add($r) }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'isolated' -SourceSave 'FreshSave copy in a test slot folder' `
        -Expectations @('Step 13: Host Co-op, slot picker, S08 prompt, tray, S11 inactivity and timeout settings, Stop Hosting and shutdown, driven through the real launcher window.') `
        -Observed $observed -Failures ($failures.ToArray()) -SummaryObject $observed
}
