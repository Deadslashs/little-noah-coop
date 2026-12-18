# Step 09 (S06, S07, S20, S36, S44): protected checkpoints.
# One isolated developer-test profile with the failure audit (save refusal and termination controls), restarted
# several times. Every stop is a hard termination.
#  1. Rotation: two rotating checkpoints and a stage backup, each paired with the slot and the room record.
#  2. A refused save is retried in the same room; the room record does not move meanwhile.
#  3. A real write failure (the slot held open against writing) retries three times, then pauses; P1's retry
#     saves once the slot is free; a second pause is ended by P1 (NoahServer.end) and the restart resumes.
#  4. Termination right after SaveGame returns: the restart keeps or restores a matching pair.
#  5. Interrupted write (simulated: the slot left short, as the native in-place write leaves it while writing):
#     the newest checkpoint is restored, the damaged slot is kept, and no other slot is used.
#  6. The newest checkpoint damaged too: the older one is restored.
#  7. Both rotating checkpoints damaged: restoring the stage backup waits for P1's approval for this request; a
#     stale approval, a wrong one and a restart do not approve it; the right one restores it.
#  8. Nothing valid: everything is kept and the server waits; P1 cancels.
# Review additions: 1b. the stage backup write fails after the rotating copy succeeded, and the retry still writes
# it; 4c. a stop between a checkpoint's save and its manifest; 5b. startup recovery that keeps failing stays held
# through P1's retries until it succeeds.
# Second review: 6b. a room record changed while its save is intact (checksum, then stage named) is not used; 7. a
# malformed record under a matching checksum is unusable; 7b. a stage backup damaged mid-stage is not replaced by a
# later room (S20), and the next stage starts a new one after keeping the damaged one aside.
param([string]$BuildDirectory)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '09' -Scenario 'Checkpoints' -EvidenceCategory 'v0.5.0-b-checkpoints' `
    -Decisions @('S06', 'S07', 'S20', 'S36', 'S44') -WorkPrefix 'failure' -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_FAILURE_AUDIT = '1' }
$serverFilter = 'checkpoint|Checkpoint|Restored|room record|stage backup|rollback|approval|Paused|retry|P1 |Resuming|blocked|Load menu|Server ready|Initialization|Validated|seed restored|Discarded|Status '
$failures = New-Object System.Collections.ArrayList
$observed = [ordered]@{ checks = @() }
$outcome = 'FAIL'
$run = $null
$lock = $null
$runNo = 0
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Check($ok, $what) { if ($ok) { Step "ok: $what"; $observed.checks += @($what) } else { throw "FAILED: $what" } }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }
function Since($mark) { @(Server | Select-Object -Skip $mark) }
function WaitLine($what, $pattern, $seconds, $mark = 0, [switch]$AllowExit) {
    Wait-ServerCondition -Context $ctx -ProcessRecord $script:run -Description $what -Seconds $seconds -AllowProcessExit:$AllowExit -Condition {
        Since $mark | Where-Object { $_ -match $pattern } | Select-Object -First 1 }
}
function Driver($cmd, $pattern) { Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $script:run -Command $cmd -Pattern $pattern }
function StatusText { Get-Content -LiteralPath (Join-Path $prof 'NoahServer-status.txt') -Raw -ErrorAction SilentlyContinue }
function Hash($path) { (Get-FileHash -LiteralPath $path).Hash }
function Manifest($name) {
    $p = Join-Path $cp "$name.txt"
    if (!(Test-Path -LiteralPath $p)) { return $null }
    $m = @{}; foreach ($l in Get-Content -LiteralPath $p) { if ($l -match '^([a-z]+)=(.*)$') { $m[$Matches[1]] = $Matches[2] } }
    $m.file = Join-Path $cp "$name.sav"; return $m
}
function Newest { @('A', 'B') | ForEach-Object { Manifest $_ } | Where-Object { $_ } | Sort-Object { [long]$_.generation } | Select-Object -Last 1 }
function Paired {
    $n = Newest
    $n -and $n.save -eq (Hash $slotPath) -and $n.room -eq (Get-Content -LiteralPath $roomPath -Raw).Trim() -and $n.save -eq (Hash $n.file)
}
# Overwrites a run of bytes with a fixed value: damaging a file twice leaves it damaged.
function Damage($path) { $b = [IO.File]::ReadAllBytes($path); for ($i = 40; $i -lt [Math]::Min($b.Length, 400); $i++) { $b[$i] = 0xEE }; [IO.File]::WriteAllBytes($path, $b) }
function Shorten { $b = [IO.File]::ReadAllBytes($slotPath); [IO.File]::WriteAllBytes($slotPath, $b[0..([Math]::Floor($b.Length / 3))]) }
function StartRun { $script:runNo++; $script:run = Start-IsolatedServerProcess -Context $ctx -Tag "run$script:runNo" -ProfileDir $prof -ExtraArguments '-noah-failure-audit' }
function StopRun { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $script:run -ServerFilter $serverFilter }
function Checkpoints($mark = 0) { @(Since $mark | Where-Object { $_ -match 'Room checkpoint: stg_' }) }
function WaitCheckpoint($what, $mark, $seconds = 120) { WaitLine $what 'Room checkpoint: stg_' $seconds $mark }
function NoSecondSlot { @(Get-ChildItem -LiteralPath $prof -Filter 'SaveData*.sav').Count -eq 1 }
function NameOf($g) { @('A', 'B') | Where-Object { (Manifest $_).generation -eq $g.generation } | Select-Object -First 1 }
# Changes fields of a manifest's room record. With -Recheck the manifest's checksum is made to match again, so only the
# room record's own checks can catch the change.
function EditRoom($name, [scriptblock]$change, [switch]$Recheck) {
    $p = Join-Path $cp "$name.txt"; $t = [IO.File]::ReadAllText($p)
    $at = $t.LastIndexOf("`ncheck="); $body = $t.Substring(0, $at + 1)
    $room = [regex]::Match($body, '(?m)^room=(.*)$').Groups[1].Value
    $f = $room -split ' '; & $change $f; $new = $f -join ' '
    if ($new -eq $room) { throw "EditRoom changed nothing in $name" }
    $body = $body.Replace("room=$room`n", "room=$new`n")
    $check = if ($Recheck) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($body))) } else { $t.Substring($at + 7).Trim() }
    [IO.File]::WriteAllText($p, $body + "check=$check`n")
}

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $ctx.EarlySaves 'SaveData00.sav'), (Join-Path $ctx.EarlySaves 'SystemSave.sav') -Destination $prof -Force
    $slotPath = Join-Path $prof 'SaveData00.sav'
    $roomPath = Join-Path $prof 'NoahServer-room.txt'
    $cp = Join-Path $prof 'NoahServer-checkpoints'

    # 1. Rotation.
    StartRun
    $first = WaitCheckpoint 'the first room checkpoint' 0 200
    Start-Sleep -Seconds 1
    Check ($first -match 'verified \d+ bytes, checkpoint A generation 1, stage backup' -and (Paired) -and (Manifest 'stage').generation -eq '1') 'the first checkpoint is verified, kept as A and as the stage backup, and paired with the slot and room record'
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $second = WaitCheckpoint 'the second room' $m
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $third = WaitCheckpoint 'the third room' $m
    Start-Sleep -Seconds 1
    Check ($second -match 'checkpoint B generation 2;' -and $third -match 'checkpoint A generation 3;' -and (Manifest 'B').generation -eq '2' -and (Manifest 'stage').generation -eq '1' -and (Paired)) 'later rooms alternate between B and A; the stage backup stays at the stage start'

    # 1b. A new run starts a new stage backup. Its write is refused once, after the rotating copy was written: the
    #     retry must still write the stage backup for this stage (not take the new rotating copy as proof of one).
    [void](Driver 'failcheckpoint stage-fail 1' 'failcheckpoint: armed stage backup refusals=1')
    $stageBefore = Manifest 'stage'
    $m = (Server).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the return to town' -Seconds 180 -PollMilliseconds 2500 -Condition {
        $hit = Since $m | Where-Object { $_ -cmatch 'Z In town \(' } | Select-Object -First 1
        if ($hit) { return $hit }
        [void](Driver 'resultclick' 'resultclick: '); $null })
    $stageFailed = WaitLine 'the refused stage backup' 'Room checkpoint failed in' 120 $m
    $stageSaved = WaitCheckpoint 'the retried first room of the new run' $m 30
    Start-Sleep -Seconds 1
    $stageNow = Manifest 'stage'
    $stagePart = { param($l) ($l -split ' ')[0..4] -join ' ' }
    Check ($stageFailed -match 'attempt 1 of 4\): the checkpoint copy failed \(test: the stage backup write was refused\)' -and $stageSaved -match 'stage backup' -and
        $stageSaved -match 'after 2 attempts' -and (& $stagePart $stageNow.room) -eq (& $stagePart (Get-Content -LiteralPath $roomPath -Raw).Trim()) -and
        (& $stagePart $stageNow.room) -ne (& $stagePart $stageBefore.room) -and $stageNow.save -eq (Hash $stageNow.file) -and (Paired)) 'a stage backup write that fails after the rotating copy is retried, and the new stage gets its backup'

    # 2. A refused save.
    $roomBefore = (Get-Content -LiteralPath $roomPath -Raw).Trim()
    [void](Driver 'failsave refuse 1' 'failsave: armed refuse count=1')
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $failed = WaitLine 'the refused attempt' 'Room checkpoint failed in' 60 $m
    $roomDuring = (Get-Content -LiteralPath $roomPath -Raw).Trim()
    $retried = WaitCheckpoint 'the retried checkpoint' $m 30
    $failedRoom = [regex]::Match($failed, 'failed in (\S+)').Groups[1].Value
    Check ($failed -match 'attempt 1 of 4\): the game refused the save request' -and $roomDuring -eq $roomBefore -and
        $retried -match "Room checkpoint: $([regex]::Escape($failedRoom)) saved" -and $retried -match 'after 2 attempts' -and (Paired)) "a refused save is retried in the same room ($failedRoom) and the room record waits for it"

    # 3. A real write failure: the slot held open against writing.
    $pairBefore = @((Manifest 'A').generation, (Manifest 'B').generation, (Hash $slotPath), (Get-Content -LiteralPath $roomPath -Raw).Trim()) -join '|'
    $lock = [IO.File]::Open($slotPath, 'Open', 'Read', 'Read')
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $paused = WaitLine 'the pause after four failed attempts' 'failed in \S+ 4 times' 90 $m
    Start-Sleep -Seconds 2
    $attempts = @(Since $m | Where-Object { $_ -match 'Room checkpoint failed in' })
    $pairDuring = @((Manifest 'A').generation, (Manifest 'B').generation, (Hash $slotPath), (Get-Content -LiteralPath $roomPath -Raw).Trim()) -join '|'
    $observed.writeFailureReasons = @($attempts | ForEach-Object { [regex]::Match($_, '(\): | times: )([^.]*)\.').Groups[2].Value } | Where-Object { $_ } | Select-Object -Unique)
    Check ($attempts.Count -eq 4 -and (StatusText) -match 'state=paused' -and $pairDuring -eq $pairBefore) "a slot that cannot be written fails 4 times ($($observed.writeFailureReasons -join '; ')), pauses, and keeps the last valid pair"
    $lock.Dispose(); $lock = $null
    Start-Sleep -Seconds 4
    Check (@(Since $m | Where-Object { $_ -match 'Room checkpoint failed in' }).Count -eq 4 -and (StatusText) -match 'state=paused') 'while paused, nothing more is attempted'
    $m = (Server).Count
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.retry') ''
    $saved = WaitCheckpoint 'the checkpoint after P1 retries' $m 30
    Start-Sleep -Seconds 2
    Check ((Since $m) -match 'P1 asked to retry the room checkpoint' -and (Paired) -and (StatusText) -notmatch 'state=paused') 'after the slot is free, P1''s retry saves the room and play resumes'

    $lock = [IO.File]::Open($slotPath, 'Open', 'Read', 'Read')
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](WaitLine 'the second pause' 'failed in \S+ 4 times' 90 $m)
    $pairKept = @((Hash $slotPath), (Get-Content -LiteralPath $roomPath -Raw).Trim()) -join '|'
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.end') ''
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the server to quit on P1''s end' -Seconds 60 -AllowProcessExit -Condition { if ($run.Process.HasExited) { $true } })
    $lock.Dispose(); $lock = $null
    StopRun
    Check ((Since $m) -match 'P1 ended hosting at the last valid checkpoint' -and (@((Hash $slotPath), (Get-Content -LiteralPath $roomPath -Raw).Trim()) -join '|') -eq $pairKept -and (Paired)) 'P1 can end hosting during the pause; the last valid pair is what remains'

    StartRun
    $verified = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored ' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Check ($verified -match 'Checkpoint verified at startup' -and !((Server) -match 'Initialization blocked')) 'after ending in the pause, the restart finds the slot and room record matching their checkpoint and resumes'

    # 4. Termination right after SaveGame returns, before the server checks the write.
    [void](Driver 'failsave crash-between' 'failsave: armed termination')
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the termination after SaveGame' -Seconds 60 -AllowProcessExit -Condition { if ($run.Process.HasExited) { $true } })
    StopRun
    $observed.afterCrashBetween = if (Paired) { 'slot and record still paired' } else { 'slot and record no longer paired' }
    StartRun
    $decision = WaitLine 'the startup check' 'Checkpoint verified at startup|Restored ' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Check (!((Server) -match 'Initialization blocked') -and (Paired)) "a stop right after SaveGame leaves a usable pair ($($observed.afterCrashBetween); $([regex]::Match($decision, '(Checkpoint verified|Restored [^:]*)').Value))"
    StopRun

    # 4b. The game saved the next room, and the server stopped before it verified and recorded that save: the slot is
    #     a later save of the same stage, unpaired. Built from a real save: the newer checkpoint's own files are removed
    #     and the room record put back, as they would be had the server stopped first.
    StartRun
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    $x = Newest
    $xName = @('A', 'B') | Where-Object { (Manifest $_).generation -eq $x.generation } | Select-Object -First 1
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](WaitCheckpoint 'the next room' $m)
    StopRun
    $y = Newest
    $yName = @('A', 'B') | Where-Object { (Manifest $_).generation -eq $y.generation } | Select-Object -First 1
    Remove-Item -LiteralPath (Join-Path $cp "$yName.sav"), (Join-Path $cp "$yName.txt")
    Set-Content -LiteralPath $roomPath $x.room -NoNewline
    StartRun
    $restored = WaitLine 'the startup check' 'Restored |Checkpoint verified|It is not replaced' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Check ($restored -match "Restored $xName generation $($x.generation), [^:]*: the slot is a later save of the same stage" -and (Paired)) "a later save of the same stage that was never recorded is replaced by the last verified checkpoint ($xName generation $($x.generation))"
    # One more room, so both rotating copies exist again for the cases below.
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](WaitCheckpoint 'a room after the restore' $m)
    StopRun

    # 4c. A stop between a checkpoint's save and its manifest: that copy no longer matches its manifest, and the
    #     restart restores the other rotating copy over the unrecorded slot.
    StartRun
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    $x = Newest
    $xName = @('A', 'B') | Where-Object { (Manifest $_).generation -eq $x.generation } | Select-Object -First 1
    $target = if ($xName -eq 'A') { 'B' } else { 'A' }
    [void](Driver 'failcheckpoint crash-publish' 'failcheckpoint: armed termination')
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the termination before the manifest' -Seconds 90 -AllowProcessExit -Condition { if ($run.Process.HasExited) { $true } })
    StopRun
    $publishTrace = @(Get-Content -LiteralPath (Join-Path $ctx.EvidenceDir "run$runNo-trace.log") -ErrorAction SilentlyContinue) -match 'terminating after a checkpoint save was published'
    StartRun
    $restored = WaitLine 'the startup check' 'Restored |Checkpoint verified|It is not replaced|unusable' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Check ($publishTrace -and ((Server) -match "Checkpoints: .*$target [^;]*its save does not match its manifest") -and
        $restored -match "Restored $xName generation $($x.generation), [^:]*: the slot is a later save of the same stage" -and (Paired)) "a stop between a checkpoint's save and its manifest leaves that copy ($target) invalid, and the restart restores the other ($xName generation $($x.generation))"
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $rewritten = WaitCheckpoint 'the next room' $m
    Check ($rewritten -match "checkpoint $target generation" -and (Paired)) "the next room writes the invalid copy ($target) again"
    StopRun

    # 5. Interrupted write, simulated: the slot left short.
    $newest = Newest
    Shorten
    StartRun
    $restored = WaitLine 'the restore' 'Restored |Checkpoint verified|No valid|unusable' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    $kept = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'replaced-*' | Sort-Object Name)[-1]
    $newName = @('A', 'B') | Where-Object { (Manifest $_).generation -eq $newest.generation } | Select-Object -First 1
    Check ($restored -match "Restored $newName generation $($newest.generation)") "a short slot is replaced by the newest checkpoint ($newName generation $($newest.generation))"
    Check ($restored -match 'slot is not a complete save' -and $kept -and (Get-Item -LiteralPath (Join-Path $kept.FullName 'SaveData00.sav')).Length -lt 10000 -and (NoSecondSlot) -and !((Server) -match 'new file in slot')) 'the short slot is kept aside, and no other slot is used'
    StopRun

    # 5b. Startup recovery that keeps failing: the short slot is held open so it cannot be replaced. The hold stays
    #     through P1's retry while it still fails, and the game does not load; once the slot is free, the retry restores.
    $newest = Newest
    $newName = @('A', 'B') | Where-Object { (Manifest $_).generation -eq $newest.generation } | Select-Object -First 1
    Shorten
    $lock = [IO.File]::Open($slotPath, 'Open', 'Read', 'Read')
    StartRun
    [void](WaitLine 'the failed recovery' 'Checkpoint recovery failed' 200)
    Start-Sleep -Seconds 5
    $held1 = (StatusText) -match 'state=blocked'
    $m = (Server).Count
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.retry') ''
    [void](WaitLine 'the failed retry' 'still waiting for P1' 30 $m)
    Start-Sleep -Seconds 5
    Check ($held1 -and (StatusText) -match 'state=blocked' -and !((Server) -match 'Title: start|Load menu: loading|Server ready') -and (Get-Item -LiteralPath $slotPath).Length -lt 10000) 'startup recovery that fails stays held through P1''s retry, and the game does not load'
    $lock.Dispose(); $lock = $null
    $m = (Server).Count
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.retry') ''
    $restored = WaitLine 'the restore on retry' 'Restored ' 30 $m
    [void](WaitLine 'the resumed run' 'Server ready' 200 $m)
    Check ($restored -match "Restored $newName generation $($newest.generation)" -and (Since $m) -match 'Checkpoint recovery succeeded after P1''s retry' -and (Paired) -and (NoSecondSlot)) "once the slot is free, P1's retry restores the newest checkpoint ($newName generation $($newest.generation)) and play resumes"
    StopRun

    # 6. The newest checkpoint damaged as well: the older one.
    $order = @('A', 'B') | Sort-Object { [long](Manifest $_).generation }
    $older = $order[0]; $newer = $order[1]
    $olderGen = (Manifest $older).generation
    Damage (Manifest $newer).file
    Shorten
    StartRun
    $restored = WaitLine 'the restore' 'Restored |Checkpoint verified|No valid|unusable' 200
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    Check ($restored -match "Restored $older generation $olderGen" -and ((Server) -match "Checkpoints: .*$newer [^;]*does not match its manifest")) "with the newest checkpoint ($newer) damaged too, the older one ($older generation $olderGen) is restored"
    StopRun

    # 6b. A room record changed while its save is intact. (a) The manifest's checksum catches it; (b) with the checksum
    #     made to match, the record must still name the stage its save was made in. Either way the changed copy is
    #     not used and the other, valid copy is restored instead.
    foreach ($case in @(
            @{ label = 'a changed seed'; recheck = $false; change = { param($f) $f[2] = [string]([int]$f[2] + 1) }; reason = 'its manifest does not match its checksum' },
            @{ label = 'another stage, with a matching checksum'; recheck = $true; change = { param($f) $f[3] = $f[0]; $f[4] = $f[1] }; reason = 'its room record names another stage than its save' })) {
        StartRun
        [void](WaitLine 'the resumed run' 'Server ready' 200)
        $m = (Server).Count
        Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
        [void](WaitCheckpoint 'a room that rewrites the unusable copy' $m)
        StopRun
        $newest = Newest; $newName = NameOf $newest
        $older = if ($newName -eq 'A') { 'B' } else { 'A' }
        $olderGen = (Manifest $older).generation
        EditRoom $newName $case.change -Recheck:$case.recheck
        Shorten
        StartRun
        $restored = WaitLine 'the restore' 'Restored |Checkpoint verified|No valid|unusable' 200
        [void](WaitLine 'the resumed run' 'Server ready' 200)
        $kept = Manifest $older
        Check ($restored -match "Restored $older generation $olderGen" -and ((Server) -match "Checkpoints: .*$newName $([regex]::Escape($case.reason))") -and
            (Hash $slotPath) -eq $kept.save -and (Get-Content -LiteralPath $roomPath -Raw).Trim() -eq $kept.room) "a room record with $($case.label) makes its copy ($newName) unusable ($($case.reason)), and the valid one ($older generation $olderGen) is restored"
        StopRun
    }

    # 7. Both rotating checkpoints unusable: the stage backup waits for P1. A has a malformed room record under a
    #    matching checksum; B's save is damaged.
    StartRun
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    [void](WaitCheckpoint 'a room that rewrites the unusable copy' $m)
    StopRun
    EditRoom 'A' { param($f) $f[7] = 'NaN' } -Recheck
    Damage (Manifest 'B').file
    Shorten
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.rollback') 'approved-earlier'
    StartRun
    $wait = WaitLine 'the approval request' 'Both room checkpoints are unusable' 200
    Start-Sleep -Seconds 15
    $token1 = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-rollback.txt'))[0]
    Check ($wait -match '\(A: its room record is malformed; B: its save does not match its manifest\)') 'a malformed room record under a matching checksum is unusable, like a damaged save'
    Check ((Server) -match 'Discarded NoahServer.rollback left in the profile' -and (StatusText) -match 'state=blocked\s+step=Waiting for P1''s approval to restore the stage backup' -and
        !((Server) -match 'Title: start|Load menu: loading') -and (Get-Item -LiteralPath $slotPath).Length -lt 10000) 'with both rotating checkpoints damaged, the stage backup waits for P1; an approval left from before does not count, and the game does not load'
    $m = (Server).Count
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.rollback') 'not-this-request'
    [void](WaitLine 'the ignored approval' 'Ignored a rollback approval' 20 $m)
    StopRun
    StartRun
    [void](WaitLine 'the approval request again' 'Both room checkpoints are unusable' 200)
    Start-Sleep -Seconds 5
    $token2 = (Get-Content -LiteralPath (Join-Path $prof 'NoahServer-rollback.txt'))[0]
    Check ($token2 -ne $token1 -and !((Server) -match 'Restored ') -and (StatusText) -match 'Waiting for P1''s approval') 'a wrong approval and a restart do not approve it; the restart asks again with a new request'
    $m = (Server).Count
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.rollback') $token2
    $approved = WaitLine 'the approved restore' 'Restored stage generation' 30 $m
    $resumed = WaitCheckpoint 'play from the stage backup' $m 200
    Check ($approved -match 'P1 approved restoring the stage backup' -and (Paired) -and !((Server) -match 'Initialization blocked')) 'P1''s approval for this request restores the stage backup, and play resumes from it'
    StopRun

    # 7b. The stage backup damaged in the middle of a stage (S20): a later room does not take its place, and the
    #     damaged files stay. The next stage starts a new backup, after keeping the unusable one aside.
    # The restart loads at the stage entrance (the room the backup holds) and saves it once settled; with a new
    # dungeon seed that is a new stage start. Damage the backup only after that first save.
    StartRun
    [void](WaitLine 'the resumed run' 'Server ready' 200)
    [void](WaitCheckpoint 'the stage entrance saved after the restart' 0)
    Start-Sleep -Seconds 1
    $stageGen = (Manifest 'stage').generation
    Damage (Manifest 'stage').file
    $damaged = @((Hash (Join-Path $cp 'stage.sav')), (Hash (Join-Path $cp 'stage.txt')))
    $m = (Server).Count
    Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
    $mid = WaitCheckpoint 'a later room of the stage' $m
    Start-Sleep -Seconds 1
    Check ($mid -match 'no stage backup for this stage \(it is unusable: its save does not match its manifest\); a stage-start backup cannot be made in the middle of a stage' -and
        (Hash (Join-Path $cp 'stage.sav')) -eq $damaged[0] -and (Hash (Join-Path $cp 'stage.txt')) -eq $damaged[1] -and (Manifest 'stage').generation -eq $stageGen -and (Paired)) 'a stage backup damaged mid-stage is not replaced by a later room; the damaged files stay as they are'
    $m = (Server).Count
    [void](Driver 'endrun giveup' 'endrun: ')
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the return to town' -Seconds 180 -PollMilliseconds 2500 -Condition {
        $hit = Since $m | Where-Object { $_ -cmatch 'Z In town \(' } | Select-Object -First 1
        if ($hit) { return $hit }
        [void](Driver 'resultclick' 'resultclick: '); $null })
    $started = WaitCheckpoint 'the first room of the next stage' $m
    Start-Sleep -Seconds 1
    $aside = @(Get-ChildItem -LiteralPath $cp -Directory -Filter 'unusable-stage-*' | Sort-Object Name)[-1]
    $stageNow = Manifest 'stage'
    Check ($started -match ', stage backup' -and $started -notmatch 'no stage backup' -and (Since $m) -match 'The unusable stage backup is kept in' -and $aside -and
        (Hash (Join-Path $aside.FullName 'stage.sav')) -eq $damaged[0] -and (Hash (Join-Path $aside.FullName 'stage.txt')) -eq $damaged[1] -and
        $stageNow.room -eq (Get-Content -LiteralPath $roomPath -Raw).Trim() -and $stageNow.save -eq (Hash $stageNow.file) -and (Paired)) 'the next stage starts a new stage backup, and the damaged one is kept aside first'
    StopRun

    # 8. Nothing valid.
    Damage (Manifest 'A').file; Damage (Manifest 'B').file; Damage (Manifest 'stage').file
    Shorten
    $before = @(Get-ChildItem -LiteralPath $prof -Recurse -File | ForEach-Object { "$($_.FullName.Substring($prof.Length)) $(Hash $_.FullName)" } | Where-Object { $_ -notmatch 'NoahServer-(status|steam|lock)' }) -join ';'
    StartRun
    [void](WaitLine 'the hold' 'No valid room checkpoint or stage backup' 200)
    Start-Sleep -Seconds 8
    $m = (Server).Count
    Set-Content -LiteralPath (Join-Path $prof 'NoahServer.end') ''
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the server to quit on P1''s cancel' -Seconds 60 -AllowProcessExit -Condition { if ($run.Process.HasExited) { $true } })
    StopRun
    $after = @(Get-ChildItem -LiteralPath $prof -Recurse -File | ForEach-Object { "$($_.FullName.Substring($prof.Length)) $(Hash $_.FullName)" } | Where-Object { $_ -notmatch 'NoahServer-(status|steam|lock)' }) -join ';'
    Check ((Since $m) -match 'P1 cancelled checkpoint recovery' -and $after -eq $before -and !((Server) -match 'Title: start')) 'with nothing valid, every file is kept unchanged, the game does not load, and P1 can cancel'

    $outcome = if ($failures.Count -eq 0 -and $ctx.ModErrorCount -eq 0) { 'VERIFIED' } else { 'FAIL' }
} catch {
    [void]$failures.Add($_.Exception.Message)
    Step "FAILED: $($_.Exception.Message)"
    $outcome = 'FAIL'
    if ($run -and !$run.Stopped) { try { StopRun } catch { Step "log collection failed: $($_.Exception.Message)" } }
} finally {
    if ($lock) { $lock.Dispose() }
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'whole-isolated' -SourceSave 'early' `
        -AuditModes @('-noah-failure-audit') `
        -Expectations @('A room checkpoint counts only after its native write is verified; two rotating checkpoints and a stage backup keep the last valid pair; failed saves retry three times then pause for P1''s retry or end; at startup a damaged or unpaired slot is replaced by the newest valid checkpoint; a stage rollback waits for P1''s approval for that request; with nothing valid everything is kept.') `
        -Observed $observed -Failures ($failures.ToArray())
    if ($rec.outcome -ne 'VERIFIED') { exit 1 }
}
