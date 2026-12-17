# Step 05 (S29-31): one co-op session per native save slot, playthrough identity, archives and version checks.
# Every run uses the isolated server copy, a disposable sessions root and read-only copies of P1's and the
# early save. Part A runs the server as a stand-in for P1's game on a disposable profile to exercise the
# mod's playthrough ID hooks through the game's own save and slot deletion.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '05' -Scenario 'SlotSessions' -EvidenceCategory 'v0.5.0-b-slots' `
    -Decisions @('S29', 'S30', 'S31') -WorkPrefix 'save' -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_SAVE_AUDIT = '1' }

$serverFilter = 'Slot \d session|session|Session|Resuming|New slot|archived|blocked|Mod version|Room checkpoint: |\[playthrough\]|Load menu|failed to start'
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{}
$outcome = 'FAIL'
$store = Join-Path $ctx.ServerDir 'BepInEx\config\NoahCoop-playthroughs.txt'
$storeBackup = Join-Path $ctx.WorkDir 'playthroughs-before.txt'
$storeExisted = Test-Path -LiteralPath $store -PathType Leaf
if ($storeExisted) { Copy-Item -LiteralPath $store -Destination $storeBackup }

$root = Join-Path $ctx.WorkDir 'sessions'
$template = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'template')
Copy-Item (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') $template
$seeds = @{}
foreach ($name in 'p1', 'early') {
    $src = if ($name -eq 'p1') { $ctx.RealSaves } else { $ctx.EarlySaves }
    $dir = New-Item -ItemType Directory (Join-Path $ctx.WorkDir "seed-$name")
    Copy-Item (Join-Path $src 'SaveData00.sav') $dir
    $seeds[$name] = Join-Path $dir 'SaveData00.sav'
}
$slotHash = (Get-FileHash (Join-Path $template 'SaveData00.sav')).Hash
$systemHash = (Get-FileHash (Join-Path $template 'SystemSave.sav')).Hash

function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what" } else { Step "FAILED: $what"; [void]$failures.Add($what) } }
function Tree($dir, $except = '^$') {
    if (!(Test-Path -LiteralPath $dir)) { return '(none)' }
    (Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.Name -notmatch $except } | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($dir.Length)) $((Get-FileHash -LiteralPath $_.FullName).Hash.Substring(0,12))" }) -join '; '
}
function Manifest($slot) { Join-Path $root "slot-$slot\session.txt" }
function Archives($slot) { @(Get-ChildItem -LiteralPath (Join-Path $root "slot-$slot\archive") -Directory -ErrorAction SilentlyContinue | Sort-Object Name) }

function Start-Run($tag, [string]$arguments) {
    foreach ($prop in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $prop.Value -PathType Leaf) { Remove-Item -LiteralPath $prop.Value -Force } }
    $log = Join-Path $ctx.WorkDir "$tag-unity.log"
    $argString = "-batchmode -nographics -logFile `"$log`" $arguments"
    $proc = Start-Process -FilePath (Join-Path $ctx.ServerDir 'LittleNoah.exe') -WorkingDirectory $ctx.ServerDir -WindowStyle Hidden -PassThru -ArgumentList $argString
    $null = $proc.Handle
    $record = [pscustomobject]@{ Tag = $tag; Role = 'server'; Pid = $proc.Id; Process = $proc
        Arguments = (Format-ServerEvidenceText -Context $ctx -Text $argString); UnityLogPath = $log
        StartedUtc = [DateTime]::UtcNow.ToString('O'); StoppedUtc = $null; ExitCode = $null; PeakWorkingSetMB = 0.0
        CpuSeconds = 0.0; RespondingSamples = 0; UnresponsiveSamples = 0; Stopped = $false }
    [void]$ctx.StartupOrder.Add("$tag`:server"); [void]$ctx.Processes.Add($record); [void]$ctx.ActiveProcesses.Add($proc)
    Step "$tag server started, pid $($proc.Id)"
    return $record
}

function Session($tag, $slot, $id, $seed, [string]$extra, [switch]$ExpectBlocked) {
    $sargs = "-noah-sessions `"$root`" -noah-slot $slot -noah-playthrough $id -noah-seed `"$($seeds[$seed])`" " +
        "-noah-session-template `"$template`" -noah-template $slotHash -noah-system-template $systemHash $extra"
    $run = Start-Run $tag $sargs
    if ($ExpectBlocked) {
        Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "$tag to quit" -Seconds 90 -AllowProcessExit -Condition { $false } -PollMilliseconds 1000 | Out-Null
    } else {
        $cp = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "$tag room checkpoint" -Seconds 180 -Condition {
            Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: (stg_\S+) saved to slot \d+: True' } | Select-Object -First 1 }
        Step "$tag reached $([regex]::Match($cp,'checkpoint: (\S+)').Groups[1].Value)"
        Start-Sleep -Seconds 3
    }
    $lines = @(Read-ServerLogLines -Path $ctx.Paths.Server)
    $before = $ctx.ModErrorCount
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    if ($ExpectBlocked -and $ctx.ModErrorCount -gt $before) {
        # The block is reported as the server's start-up error; only that error is expected here.
        $errors = @(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir "$tag-errors.log") -ErrorAction SilentlyContinue)
        if (@($errors | Where-Object { $_ -notmatch 'session blocked|Server mode failed to start' -and $_ -notmatch '^\s*at ' }).Count -eq 0) { $ctx.ModErrorCount = $before; Step "${tag}: the only error is the expected start-up block" }
    }
    return $lines
}

$collected = $false
try {
    # Runs 1-3: two slots stay separate; slot 1 resumes untouched by slot 2.
    $l = Session 'r1' 1 'aaaa1111' 'p1'
    Check ($l -match 'New slot 1 session') 'r1 creates the slot 1 session'
    $slot1 = Tree (Join-Path $root 'slot-1')
    $l = Session 'r2' 2 'bbbb2222' 'early'
    Check ($l -match 'New slot 2 session') 'r2 creates a separate slot 2 session'
    Check ((Tree (Join-Path $root 'slot-1')) -eq $slot1) 'slot 1 files unchanged while slot 2 ran'
    $slot2 = Tree (Join-Path $root 'slot-2')
    $l = Session 'r3' 1 'aaaa1111' 'p1'
    Check ($l -match 'Resuming slot 1 session') 'r3 resumes the suspended slot 1 session'
    Check ($l -match 'loading its own save') 'r3 loads its own checkpoint, not a fresh seed'
    Check ((Tree (Join-Path $root 'slot-2')) -eq $slot2) 'slot 2 files unchanged while slot 1 ran'

    # Runs 4-5: a different playthrough, then lower play time, each archive the old session.
    $keep = Tree (Join-Path $root 'slot-1\current')
    $l = Session 'r4' 1 'cccc3333' 'p1'
    $a = Archives 1
    Check ($l -match 'archived.*another playthrough ID' -and $a.Count -eq 1) 'r4 archives slot 1 on a new playthrough ID'
    Check ((Tree (Join-Path $a[0].FullName 'current')) -eq $keep) 'r4 archive holds the replaced session unchanged'
    Check ($l -match 'New slot 1 session') 'r4 starts a fresh slot 1 session'
    $l = Session 'r5' 1 'cccc3333' 'early'
    Check ($l -match 'archived.*play time went down' -and (Archives 1).Count -eq 2) 'r5 archives slot 1 when P1''s play time goes down'

    # Runs 6-8: an incompatible recorded game version blocks without changes until a fresh session is confirmed.
    $m = Manifest 1
    (Get-Content $m) -replace '^game=.*', 'game=0.0.0-test' | Set-Content $m
    $snap = Tree (Join-Path $root 'slot-1')
    $l = Session 'r6' 1 'cccc3333' 'early' -ExpectBlocked
    Check ($l -match 'Session blocked: incompatible suspended session: game version 0\.0\.0-test') 'r6 explains the game version mismatch'
    Check (((Tree (Join-Path $root 'slot-1') '^NoahServer-blocked\.txt$') -eq $snap) -and (Test-Path (Join-Path $root 'slot-1\NoahServer-blocked.txt'))) 'r6 leaves the session unchanged apart from its notice'
    # The other three formats, one at a time, each restored afterwards.
    $good = Get-Content $m
    foreach ($case in @(
            @{ tag = 'r6b'; line = '^saveFormat=.*'; value = 'saveFormat=18'; expect = 'save format 18 -> 19' },
            @{ tag = 'r6c'; line = '^record=.*'; value = 'record=NoahServer v1'; expect = 'server record format NoahServer v1 -> NoahServer v2' })) {
        $good -replace '^game=.*', 'game=1.0' -replace $case.line, $case.value | Set-Content $m
        $l = Session $case.tag 1 'cccc3333' 'early' -ExpectBlocked
        Check ($l -match ('Session blocked: incompatible suspended session: ' + [regex]::Escape($case.expect))) "$($case.tag) blocks on $($case.expect)"
    }
    $good -replace '^game=.*', 'game=1.0' | Set-Content $m
    $checkpoint = Join-Path $root 'slot-1\current\SaveData00.sav'
    $bytes = [IO.File]::ReadAllBytes($checkpoint); $original = $bytes[0]; $bytes[0] = [byte](($original + 1) % 256)
    [IO.File]::WriteAllBytes($checkpoint, $bytes)
    $l = Session 'r6d' 1 'cccc3333' 'early' -ExpectBlocked
    Check ($l -match 'Session blocked: incompatible suspended session: checkpoint file format') 'r6d blocks on a checkpoint file in another format'
    $bytes[0] = $original; [IO.File]::WriteAllBytes($checkpoint, $bytes)
    $good | Set-Content $m
    $l = Session 'r7' 1 'cccc3333' 'early' '-noah-fresh-session'
    Check ($l -match 'archived.*fresh session confirmed' -and $l -match 'New slot 1 session' -and !(Test-Path (Join-Path $root 'slot-1\NoahServer-blocked.txt'))) 'r7 archives it and starts fresh on confirmation'
    (Get-Content $m) -replace '^mod=.*', 'mod=0.0.0-test' | Set-Content $m
    $l = Session 'r8' 1 'cccc3333' 'early'
    Check ($l -match 'Mod version changed \(0\.0\.0-test' -and $l -match 'Resuming slot 1 session') 'r8 resumes when only the mod version changed'
    $observed.archives = @((Archives 1) | ForEach-Object { (Get-Content (Join-Path $_.FullName 'reason.txt') -Raw).Trim() })

    # Run 9: the playthrough ID hooks in the game's own save and slot deletion.
    $profile = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'p1')
    Copy-Item $seeds['p1'], (Join-Path $ctx.RealSaves 'SystemSave.sav') $profile
    $run = Start-Run 'r9' "-noah-server `"$profile`" -noah-test-reference -noah-save-audit -noah-playthrough-audit"
    $first = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a playthrough ID' -Seconds 180 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match '\[playthrough\] Slot 1 has a new playthrough ID (\w+)' } | Select-Object -First 1 }
    $id1 = [regex]::Match($first, 'ID (\w+)').Groups[1].Value
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a room checkpoint' -Seconds 120 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -First 1 } | Out-Null
    Start-Sleep -Seconds 3
    $saves = @(Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match '\[playthrough\] Slot 1 has a new' }).Count
    Check ($saves -eq 1) 'r9 keeps one ID across repeated saves'
    Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command 'saveslotdelete' -Pattern 'saveslotdelete: ' | Out-Null
    $retired = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the retired ID' -Seconds 20 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match "playthrough ID $id1 retired" } | Select-Object -First 1 }
    Check ([bool]$retired) 'r9 retires the ID when the game deletes the slot'
    Start-Sleep -Seconds 3
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $second = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a new ID on the next save' -Seconds 60 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match '\[playthrough\] Slot 1 has a new playthrough ID (\w+)' } | Select-Object -Skip 1 -First 1 }
    $id2 = [regex]::Match($second, 'ID (\w+)').Groups[1].Value
    Check ($id2 -and $id2 -ne $id1) 'r9 creates a new ID on the next save after deletion'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $observed.playthroughIds = @($id1, $id2)
    $collected = $true
    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
} finally {
    if ($storeExisted) { Copy-Item -LiteralPath $storeBackup -Destination $store -Force } elseif (Test-Path $store) { Remove-Item -LiteralPath $store -Force }
    Step "playthrough store restored: $(if ($storeExisted) { 'previous copy' } else { 'removed' })"
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'slot-sessions' -SourceSave 'p1+early' `
        -AuditModes @('-noah-sessions', '-noah-playthrough-audit', '-noah-save-audit') `
        -Expectations @('Separate slot sessions, resume untouched, archive replaced playthroughs, block incompatible versions until a confirmed fresh session, and create and retire playthrough IDs through the game''s own save and deletion.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
