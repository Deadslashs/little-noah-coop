# Shared by the tests that drive the real launcher window. Dot-source after setting $ctx, $checks, $failures, $root,
# $data, $serverCopy, $testRoot and $launcherExe; the functions use the caller's $launcher and $main.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$UIA = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]

function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check([string]$name, [bool]$ok, [string]$detail) {
    [void]$checks.Add([ordered]@{ check = $name; passed = $ok; detail = (Format-ServerEvidenceText -Context $ctx -Text $detail) })
    Step ("CHECK " + $(if ($ok) { 'PASS' } else { 'FAIL' }) + ": $name - $detail")
    if (!$ok) { [void]$failures.Add("$name - $detail") }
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
        if ($global:NoahGuard) { & $global:NoahGuard }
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
$ControlText = @{ HostCoop = 'Host Co-op'; JoinFriend = 'Join friend'; EmptyTimeout = 'Empty-session timeout:*'; HostStatus = 'Hosting *'; StartRun = 'Start run'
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
        if ($global:NoahGuard) { & $global:NoahGuard }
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
        if ($global:NoahGuard) { & $global:NoahGuard }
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

# While P2 is connected, stopping needs one more Yes (v0.5.1-b step 18). Without that question nothing is pressed.
function Stop-Anyway {
    for ($i = 0; $i -lt 8; $i++) {
        foreach ($w in Get-Windows $launcher.Id) { try { if ($w.Current.ClassName -eq '#32770' -and $w.Current.Name -eq 'Stop Hosting') { [void](Answer-Box 'Stop Hosting' 'Yes'); return } } catch { } }
        Start-Sleep -Milliseconds 250
    }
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
function Start-Launcher([hashtable]$Variables = @{ NOAH_TEST_LAUNCH_FAIL = '1' }) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo($launcherExe, "--dev --test-root `"$testRoot`"")
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables['NOAH_FAILURE_AUDIT'] = '1'
    # Development mode only: with launchGame=1 the launcher's game launch fails on purpose instead of opening Steam.
    foreach ($n in $Variables.Keys) { $psi.EnvironmentVariables[$n] = $Variables[$n] }
    $p = [System.Diagnostics.Process]::Start($psi)
    [void]$ctx.ActiveProcesses.Add($p)
    [void](Launchers)
    return $p
}
