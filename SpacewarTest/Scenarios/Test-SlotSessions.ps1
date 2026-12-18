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

$serverFilter = 'Slot \d session|session|Session|Resuming|New slot|archiv|blocked|Mod version|Room checkpoint: |\[playthrough\]|Load menu|failed to start|Slot selection|Dungeon seed restored|Starting dungeon|Validated existing|Initialization verified|Recovered interrupted'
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
    (Get-Item $seeds[$name]).IsReadOnly = $true
}
$slotHash = (Get-FileHash (Join-Path $template 'SaveData00.sav')).Hash
$systemHash = (Get-FileHash (Join-Path $template 'SystemSave.sav')).Hash

function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) {
    if ($ok) { Step "ok: $what"; $observed.checks += @($what) }
    else { throw "FAILED: $what" }
}
$observed.checks = @()
function Tree($dir, $except = '^$') {
    if (!(Test-Path -LiteralPath $dir)) { return '(none)' }
    (Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.Name -notmatch $except } | Sort-Object FullName | ForEach-Object {
        "$($_.FullName.Substring($dir.Length)) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join '; '
}
function Manifest($slot) { Join-Path $root "slot-$slot\session.txt" }
function Archives($slot) { @(Get-ChildItem -LiteralPath (Join-Path $root "slot-$slot\archive") -Directory -ErrorAction SilentlyContinue | Sort-Object Name) }

function Start-Run($tag, [string]$arguments) {
    foreach ($prop in $ctx.Paths.PSObject.Properties) { if (Test-Path -LiteralPath $prop.Value -PathType Leaf) { Remove-Item -LiteralPath $prop.Value -Force } }
    $log = Join-Path $ctx.WorkDir "$tag-unity.log"
    $argString = "-batchmode -nographics -logFile `"$log`" $arguments -noah-dev-autostart"   # unattended entry (S10)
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
    $slotDir = Join-Path $root "slot-$slot"
    if ($ExpectBlocked) { $prior = Tree $slotDir '^NoahServer-blocked\.txt$' }
    $sargs = "-noah-sessions `"$root`" -noah-slot $slot -noah-playthrough $id -noah-seed `"$($seeds[$seed])`" " +
        "-noah-session-template `"$template`" -noah-template $slotHash -noah-system-template $systemHash $extra"
    $run = Start-Run $tag $sargs
    if ($ExpectBlocked) {
        Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "$tag to quit" -Seconds 90 -AllowProcessExit -Condition { $false } -PollMilliseconds 1000 | Out-Null
    } else {
        $cp = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description "$tag room checkpoint" -Seconds 180 -Condition {
            $log = @(Read-ServerLogLines -Path $ctx.Paths.Server)
            if ($log -match 'Initialization blocked:|Slot selection stopped:') { throw ($log | Select-Object -Last 4 | Out-String) }
            $log | Where-Object { $_ -match 'Room checkpoint: (stg_\S+) saved to slot \d+: True' } | Select-Object -First 1 }
        Step "$tag reached $([regex]::Match($cp,'checkpoint: (\S+)').Groups[1].Value)"
        Start-Sleep -Seconds 3
    }
    $lines = @(Read-ServerLogLines -Path $ctx.Paths.Server)
    $before = $ctx.ModErrorCount
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    if ($ExpectBlocked) {
        Check (($prior -ceq (Tree $slotDir '^NoahServer-blocked\.txt$')) -and
            !($lines -match 'Load menu:|Starting dungeon|Room checkpoint:|Session archived')) "$tag preserves all session files and stops before loading"
    } else {
        Check ($lines -match 'Slot session committed after world validation') "$tag commits the record after validation"
    }
    if ($ExpectBlocked -and $ctx.ModErrorCount -gt $before) {
        # The block is reported as the server's start-up error; only that error is expected here.
        $errors = @(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir "$tag-errors.log") -ErrorAction SilentlyContinue)
        if ($errors.Count -and @($errors | Where-Object { $_ -notmatch 'session blocked|Server mode failed to start' -and $_ -notmatch '^\s*at ' }).Count -eq 0) { $ctx.ModErrorCount = $before; Step "${tag}: the only error is the expected start-up block" }
    }
    return $lines
}

$collected = $false
try {
    # Runs 1-3: two slots stay separate; slot 1 resumes untouched by slot 2.
    $l = Session 'r1' 1 'aaaa1111' 'p1'
    Check ($l -match 'New slot 1 session') 'r1 creates the slot 1 session'
    $room = Join-Path $root 'slot-1\current\NoahServer-room.txt'
    $seed1 = (Get-Content $room -Raw).Split(' ')[2]
    $slot1 = Tree (Join-Path $root 'slot-1')
    $l = Session 'r2' 2 'bbbb2222' 'early'
    Check ($l -match 'New slot 2 session') 'r2 creates a separate slot 2 session'
    Check ((Tree (Join-Path $root 'slot-1')) -eq $slot1) 'slot 1 files unchanged while slot 2 ran'
    $slot2 = Tree (Join-Path $root 'slot-2')
    $l = Session 'r2b' 3 'dddd4444' 'early'
    Check (($l -match 'New slot 3 session') -and (Tree (Join-Path $root 'slot-1')) -eq $slot1 -and
        (Tree (Join-Path $root 'slot-2')) -eq $slot2) 'slot 3 leaves both suspended slots unchanged'
    $slot3 = Tree (Join-Path $root 'slot-3')
    $l = Session 'r3' 1 'aaaa1111' 'p1'
    Check ($l -match 'Resuming slot 1 session') 'r3 resumes the suspended slot 1 session'
    Check ($l -match 'loading its own save') 'r3 loads its own checkpoint, not a fresh seed'
    Check (($l -match 'Validated existing world:') -and !($l -match 'Starting dungeon|Initialization verified:') -and
        (Get-Content $room -Raw).Split(' ')[2] -eq $seed1 -and $seed1 -ne '0') 'r3 restored the original dungeon seed'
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
    # Runs 8b-8d (step 09 review): the suspended session's slot missing, empty or cut to 3 bytes (the game rewrites
    # it in place). Normal slot hosting must still reach checkpoint recovery and resume from the newest checkpoint.
    $live = Join-Path $root 'slot-1\current\SaveData00.sav'
    foreach ($case in @(
            @{ tag = 'r8b'; what = 'missing'; act = { Remove-Item -LiteralPath $live } },
            @{ tag = 'r8c'; what = 'empty'; act = { [IO.File]::WriteAllBytes($live, [byte[]]@()) } },
            @{ tag = 'r8d'; what = 'cut to 3 bytes'; act = { $b = [IO.File]::ReadAllBytes($live); [IO.File]::WriteAllBytes($live, $b[0..2]) } })) {
        & $case.act
        $l = Session $case.tag 1 'cccc3333' 'early'
        Check ($l -match 'Resuming slot 1 session' -and $l -match 'Restored (A|B) generation \d+' -and !($l -match 'Slot selection stopped|Session blocked|New slot 1 session') -and
            @(Get-ChildItem -LiteralPath (Join-Path $root 'slot-1\current') -Filter 'SaveData*.sav').Count -eq 1) "$($case.tag): a $($case.what) slot resumes through checkpoint recovery"
    }
    Check ((Tree (Join-Path $root 'slot-3')) -eq $slot3) 'slot 3 stayed unchanged during all slot 1 runs'
    $valid = Get-Content $m
    foreach ($bad in @('slot=2','playTime=NaN','challenges=bad','playthrough=')) {
        $field = $bad.Split('=')[0]
        $valid -replace "^$field=.*",$bad | Set-Content $m
        $l = Session "bad-$field" 1 'cccc3333' 'early' -ExpectBlocked
        Check ($l -match 'Invalid or mismatched slot record') "invalid $field blocks before any replacement"
    }
    $valid -replace '^challenges=.*','challenges=99' | Set-Content $m
    $l = Session 'runs-down' 1 'cccc3333' 'early'
    Check ($l -match 'run count went down') 'falling run count alone archives the session'
    $archive = $a[0]
    $restore = "-noah-restore-archive $($archive.Name)"
    $l = Session 'wrong-id' 1 'cccc3333' 'p1' $restore -ExpectBlocked
    Check ($l -match 'Archive identity, progression or version mismatch') 'cannot restore an unrelated archive'
    $l = Session 'older-id' 1 'aaaa1111' 'early' $restore -ExpectBlocked
    Check ($l -match 'Archive identity, progression or version mismatch') 'an older backup cannot attach to a later archive'
    $archived = Tree $archive.FullName
    $l = Session 'restore' 1 'aaaa1111' 'p1' $restore
    Check (($l -match 'Restoring matching archived playthrough') -and (Tree $archive.FullName) -ceq $archived -and
        (Get-Content $room -Raw).Split(' ')[2] -eq $seed1) 'matching archive restores its seed and keeps the archive intact'
    $observed.archives = @((Archives 1) | ForEach-Object { (Get-Content (Join-Path $_.FullName 'reason.txt') -Raw).Trim() })

    # Construct an interrupted swap in the disposable slot. Keep the committed record
    # and move its profile, then simulate a partial replacement before the commit.
    $slotPath = Join-Path $root 'slot-1'
    $current = Join-Path $slotPath 'current'
    $txn = [guid]::NewGuid().ToString('N')
    $journal = Join-Path $slotPath 'pending-swap.txt'
    $interrupted = New-Item -ItemType Directory -Path (Join-Path $slotPath "archive\$txn")
    Copy-Item $m $interrupted.FullName
    [IO.File]::WriteAllText($journal, $txn)
    Move-Item -LiteralPath $current -Destination (Join-Path $interrupted.FullName 'current')
    [void](New-Item -ItemType Directory -Path $current)
    Copy-Item $seeds['early'] (Join-Path $current 'partial.sav')
    $l = Session 'interrupted' 1 'aaaa1111' 'p1'
    Check (($l -match 'Recovered interrupted slot replacement') -and !(Test-Path $journal) -and
        (Test-Path (Join-Path $interrupted.FullName 'incomplete\partial.sav')) -and
        (Get-Content $room -Raw).Split(' ')[2] -eq $seed1) 'interrupted replacement preserves partial files and recovers the old checkpoint'

    # Failed Step 04 validation must not advance the saved growth anchors.
    $marker = Join-Path $current 'NoahServer.txt'
    $priorMarker = [IO.File]::ReadAllBytes($marker)
    $priorRecord = (Get-FileHash $m).Hash
    [IO.File]::WriteAllText($marker, 'invalid marker')
    $invalid = Start-Run 'bad-world' "-noah-sessions `"$root`" -noah-slot 1 -noah-playthrough aaaa1111 -noah-seed `"$($seeds['p1'])`""
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $invalid -Description 'blocked world validation' -Seconds 45 -Condition {
        (Read-ServerLogLines -Path $ctx.Paths.Server) -match 'Initialization blocked: Unrecognized initialization marker' })
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $invalid -ServerFilter $serverFilter
    Check ((Get-FileHash $m).Hash -ceq $priorRecord) 'invalid existing world cannot update the session record'
    [IO.File]::WriteAllBytes($marker,$priorMarker)

    $aliasPath = Join-Path $ctx.WorkDir 'redirected-sessions'
    $target = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'link-target')).FullName
    [void](New-Item -ItemType Junction -Path $aliasPath -Target $target)
    try {
        $linked = Start-Run 'linked' "-noah-sessions `"$aliasPath`" -noah-slot 1 -noah-playthrough aaaa1111 -noah-seed `"$($seeds['p1'])`""
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $linked -Description 'reject linked session' -Seconds 45 -AllowProcessExit -Condition { $false })
        $messages = @(Read-ServerLogLines -Path $ctx.Paths.Server)
        Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $linked -ServerFilter $serverFilter
        Check (($messages -match 'Slot selection stopped: .*filesystem link') -and !(Get-ChildItem -Force $target)) 'redirected root rejected before writing'
    } finally {
        [IO.Directory]::Delete($aliasPath)
    }

    # Run 9: the playthrough ID hooks in the game's own save and slot deletion.
    $profile = New-Item -ItemType Directory (Join-Path $ctx.WorkDir 'p1')
    Copy-Item $seeds['p1'], (Join-Path $ctx.RealSaves 'SystemSave.sav') $profile
    (Get-Item (Join-Path $profile 'SaveData00.sav')).IsReadOnly = $false
    $run = Start-Run 'r9' "-noah-server `"$profile`" -noah-test-reference -noah-save-audit -noah-playthrough-audit"
    $first = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a playthrough ID' -Seconds 180 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match '\[playthrough\] Slot 1 has a new playthrough ID (\w+)' } | Select-Object -First 1 }
    $id1 = [regex]::Match($first, 'ID (\w+)').Groups[1].Value
    Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a room checkpoint' -Seconds 120 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Room checkpoint: stg_' } | Select-Object -First 1 } | Out-Null
    Start-Sleep -Seconds 3
    $saves = @(Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match '\[playthrough\] Slot 1 has a new' }).Count
    Check ($saves -eq 1) 'r9 keeps one ID across repeated saves'
    function QueryIdentity($command, $pattern) {
        Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $run -Command $command -Pattern $pattern
    }
    Check ((QueryIdentity 'saveidrefuse save' 'saveidrefuse: save') -match 'False') 'native slot 2 save refusal injected'
    Check ((QueryIdentity 'saveidstatus' 'saveidstatus: slot 2') -match 'ID none file=False') 'refused save creates neither file nor ID'
    Check ((QueryIdentity 'saveidrefuse delete' 'saveidrefuse: delete') -match 'False') 'native slot 1 deletion refusal injected'
    Check ((QueryIdentity 'saveidstatus' 'saveidstatus: slot 1') -match "ID $id1 file=True") 'refused deletion preserves slot and ID'
    Check ((QueryIdentity 'saveslotdelete' 'saveslotdelete: ') -match 'True') 'native deletion accepted'
    $retired = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the retired ID' -Seconds 20 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match "playthrough ID $id1 retired" } | Select-Object -First 1 }
    Check ([bool]$retired) 'r9 retires the ID when the game deletes the slot'
    Check ((QueryIdentity 'saveidstatus' 'saveidstatus: slot 1') -match 'ID none file=False') 'deletion completed on disk'
    Start-Sleep -Seconds 3
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $second = Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'a new ID on the next save' -Seconds 60 -Condition {
        Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match '\[playthrough\] Slot 1 has a new playthrough ID (\w+)' } | Select-Object -Skip 1 -First 1 }
    $id2 = [regex]::Match($second, 'ID (\w+)').Groups[1].Value
    Check ($id2 -and $id2 -ne $id1) 'r9 creates a new ID on the next save after deletion'
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter $serverFilter
    $run = Start-Run 'r10' "-noah-server `"$profile`" -noah-test-reference -noah-save-audit -noah-playthrough-audit"
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'reload after slot recreation' -Seconds 90 -Condition {
        (Read-ServerLogLines -Path $ctx.Paths.Server) -match 'Next routes at this start:' })
    Check ((QueryIdentity 'saveidstatus' 'saveidstatus: slot 1') -match "ID $id2 file=True") 'new ID survives process restart'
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
