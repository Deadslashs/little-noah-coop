# Historical: only -Case Combat still applies. Since step 09 the server restores its own checkpoints, not the save this
# script puts in place; see "v0.5.1-b step 19" in docs/TESTING.md.
# Step 02 (S25-27) probe connected to Step 03 shared server testing infrastructure.
# Compares native Save & Quit (or Give Up) against the server's direct SaveGame call on an isolated
# whole copy of P1's or the early save, reloads each without NoahServer-room.txt, and evaluates
# restoration and recovery defects via Assert-SaveQuit.ps1 and Assert-ServerEvidence.ps1.
param(
    [ValidateSet('p1', 'early')][string]$Save = 'p1',
    [ValidateSet('Room', 'Combat', 'Enemies', 'Chest', 'Boss', 'Hurt', 'GiveUp')][string]$Case = 'Room',
    [ValidateRange(0, 50)][int]$Rooms = 0,
    [string]$Boss = 'stg_0203_nb_',
    [int]$Hp = 37,
    [string]$BuildDirectory
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"
. "$PSScriptRoot\Assert-SaveQuit.ps1"

$ctx = New-ServerTestContext -Step '02' -Scenario "SaveQuit-$Save-$Case" `
    -EvidenceCategory 'v0.5.0-b-savequit' `
    -Decisions @('S10', 'S25', 'S26', 'S27') `
    -WorkPrefix 'save' `
    -BuildDirectory $BuildDirectory `
    -Environment @{ NOAH_SAVE_AUDIT = '1' }

$traceFilter = 'SAVE|save[a-z]*: |saveobjects |nextroom: |nextstage: '
$serverFilter = 'Room checkpoint: |Resuming|checkpoint not used|Load menu|Title|Starting dungeon|Next routes|Play not free|Closing a prompt|Story scene|In town|Save path verified='
$currentRun = $null
$currentRunTag = ''

function Start-SaveAuditRun([string]$tag) {
    $script:currentRunTag = $tag
    $rec = Start-IsolatedServerProcess -Context $ctx -Tag $tag -ProfileDir $profile -ExtraArguments '-noah-save-audit'
    $script:currentRun = $rec
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $rec -Description 'the isolated save audit' -Seconds 60 -Condition {
        $srv = Read-ServerLogLines -Path $ctx.Paths.Server
        $tr = Read-ServerLogLines -Path $ctx.Paths.Trace
        if ($srv -match 'Save path verified=False') { throw 'Profile isolation failed' }
        if (($srv -match ('Save path verified=True: ' + [regex]::Escape($profile + '\'))) -and ($tr -match 'SAVE audit enabled')) {
            return $true
        }
        return $null
    })
    return $rec
}

function Stop-SaveAuditRun($rec) {
    if ($null -eq $rec -or $rec.Stopped) { return }
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $rec `
        -TraceFilter $traceFilter -TraceExcludeFilter 'SAVEDUMP' -TraceLogName "$($rec.Tag)-trace.log" `
        -ServerFilter $serverFilter -ServerLogName "$($rec.Tag)-server.log"
}

function Checkpoints {
    foreach ($line in (Read-ServerLogLines -Path $ctx.Paths.Server)) {
        if ($line -notmatch 'Room checkpoint: stg_') { continue }
        if ($line -notmatch 'Room checkpoint: stg_\w+/\w* saved to slot \d+: True;') { throw "Invalid checkpoint: $line" }
        if ($line -match '/ saved' -and !($Case -eq 'Boss' -and $script:currentRunTag -eq 'run3')) { throw 'Empty room id' }
        $line
    }
}

$collected = $false
$outcome = 'FAIL'
$observed = [ordered]@{ save = $Save; case = $Case }
$failures = New-Object System.Collections.ArrayList
$gaps = New-Object System.Collections.ArrayList

try {
    $src = if ($Save -eq 'early') { $ctx.EarlySaves } else { $ctx.RealSaves }
    $profile = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'p1') -Force).FullName
    Copy-Item -LiteralPath (Join-Path $src 'SaveData00.sav'), (Join-Path $src 'SystemSave.sav') -Destination $profile -Force
    Write-ServerStep -Context $ctx -Message "Step 02 probe: $Save save, case $Case, direct server save versus native Save & Quit or Give Up."

    $run1 = Start-SaveAuditRun 'run1'
    $first = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the first room checkpoint' -Seconds 150 -Condition {
        Checkpoints | Select-Object -First 1
    }
    $room = [regex]::Match($first, 'checkpoint: (\S+) saved').Groups[1].Value
    Write-ServerStep -Context $ctx -Message "arrived $room"

    function Ask([string]$text, [string]$pattern, [int]$seconds = 15) {
        Invoke-ServerDriverQuery -Context $ctx -ProcessRecord $script:currentRun -Command $text -Pattern $pattern -Seconds $seconds
    }
    function Next-Room {
        $count = @(Checkpoints).Count
        Start-Sleep -Seconds 3
        Send-ServerDriverCommand -Context $ctx -Command 'nextroom'
        $c = Wait-ServerCondition -Context $ctx -ProcessRecord $script:currentRun -Description 'the next room checkpoint' -Seconds 60 -Condition {
            $all = @(Checkpoints)
            if ($all.Count -gt $count) { return $all[-1] }
            return $null
        }
        $script:room = [regex]::Match($c, 'checkpoint: (\S+) saved').Groups[1].Value
        Write-ServerStep -Context $ctx -Message "arrived $script:room"
    }
    function Clear-Room {
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $script:currentRun -Description 'the room to clear' -Seconds 90 -Condition {
            $s = Ask 'savestate' 'savestate: id'
            if ($s -match ' clear=True free=True') { return $s }
            $k = Ask 'savekill all' 'savekill: \d+ defeated'
            Write-ServerStep -Context $ctx -Message ([regex]::Match($k, 'savekill: .*').Value)
            [void](Ask 'saveobjects wave' 'saveobjects wave: \d+ placements')
            Start-Sleep -Seconds 4
            return $null
        })
        Write-ServerStep -Context $ctx -Message 'the room is cleared'
    }

    switch ($Case) {
        'Room' {
            for ($i = 0; $i -lt $Rooms; $i++) { Next-Room }
        }
        'Combat' {
            $foundFight = $false
            for ($i = 0; $i -lt 10; $i++) {
                if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') {
                    Write-ServerStep -Context $ctx -Message 'this room is not cleared: trying Save & Quit here'
                    $foundFight = $true
                    break
                }
                Next-Room
            }
            if (!$foundFight) { throw 'No uncleared fight room' }
        }
        'Enemies' {
            $foundFight = $false
            for ($i = 0; $i -lt 10; $i++) {
                if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') { $foundFight = $true; break }
                Next-Room
            }
            if (!$foundFight) { throw 'No uncleared fight room' }
            [void](Ask 'saveobjects fight' 'saveobjects fight: \d+ placements')
            Clear-Room
        }
        'Chest' {
            $opened = $false
            for ($i = 0; $i -lt 14 -and !$opened; $i++) {
                if ((Ask 'savestate' 'savestate: id') -match ' clear=False ') { Clear-Room; Start-Sleep -Seconds 3 }
                $c = Ask 'savechest' 'savechest: '
                if ($c -match 'OnAction -> False' -and $c -notmatch 'no closed chest') {
                    Write-ServerStep -Context $ctx -Message ($c -replace '^.*savechest: ', 'not opened from the door: ')
                    [void](Ask 'savechest near' 'savechest: moved')
                    Start-Sleep -Seconds 2
                    $c = Ask 'savechest' 'savechest: [A-Z]'
                    Write-ServerStep -Context $ctx -Message ($c -replace '^.*savechest: ', 'next to it: ')
                }
                if ($c -match '(OnAction|Activate) -> True') {
                    $opened = $true
                    Write-ServerStep -Context $ctx -Message ($c -replace '^.*savechest: ', 'interaction accepted: ')
                    Start-Sleep -Seconds 4
                    [void](Ask 'saveobjects chest' 'saveobjects chest: \d+ placements')
                    if (!((Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'saveobjects chest: Tresure' }) -match 'get=True|activated=True')) {
                        $c = Ask 'savechest event' 'savechest: .*anim events'
                        Write-ServerStep -Context $ctx -Message ($c -replace '^.*savechest: ', '')
                    }
                } else {
                    Next-Room
                }
            }
            if (!$opened) { throw 'no closed chest found' }
            Start-Sleep -Seconds 8
        }
        'Boss' {
            for ($i = 0; $i -lt 16 -and $room -notlike "$Boss*"; $i++) {
                $count = @(Checkpoints).Count
                Start-Sleep -Seconds 3
                Send-ServerDriverCommand -Context $ctx -Command 'nextstage 0'
                $c = Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the next stage checkpoint' -Seconds 130 -Condition {
                    $all = @(Checkpoints)
                    if ($all.Count -gt $count) { return $all[-1] }
                    return $null
                }
                $room = [regex]::Match($c, 'checkpoint: (\S+) saved').Groups[1].Value
                Write-ServerStep -Context $ctx -Message "arrived $room"
            }
            if ($room -notlike "$Boss*") { throw 'boss stage not reached' }
            Start-Sleep -Seconds 8
            [void](Ask 'saveobjects boss' 'saveobjects boss: \d+ placements')
            $k = Ask 'savekill boss' 'savekill: \d+ defeated'
            Write-ServerStep -Context $ctx -Message ($k -replace '^\S+ ', '')
            if ($k -notmatch 'savekill: 1 defeated') { throw 'expected one boss' }
            [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the boss room to clear after its scene' -Seconds 90 -Condition {
                Start-Sleep -Seconds 2
                $s = Ask 'savestate' 'savestate: id'
                if ($s -match 'state=Main .* clear=True free=True') { return $s }
                return $null
            })
            Write-ServerStep -Context $ctx -Message 'the boss room is cleared'
            Start-Sleep -Seconds 5
        }
        'Hurt'   { }
        'GiveUp' { }
    }

    Start-Sleep -Seconds 3
    Copy-Item -LiteralPath (Join-Path $profile 'SaveData00.sav') -Destination (Join-Path $ctx.WorkDir 'direct.sav') -Force
    Copy-Item -LiteralPath (Join-Path $profile 'NoahServer-room.txt') -Destination (Join-Path $ctx.WorkDir 'direct-room.txt') -Force
    Write-ServerStep -Context $ctx -Message "kept the server's direct save of this room"

    if ($Case -eq 'Room') {
        [void](Ask 'savewhere' 'savewhere: state=')
        [void](Ask 'savefixture' 'savefixture: added ')
        Start-Sleep -Seconds 2
        if ((Ask 'savestate' 'savestate: id') -notmatch 'state=Main .*clear=True free=True') {
            throw 'Fixture requires a cleared room in free play'
        }
    }

    [void](Ask 'saveobjects before' 'saveobjects before: \d+ placements')
    [void](Ask 'savewhere' 'savewhere: state=')
    [void](Ask 'savemenu' 'savemenu: ')
    Start-Sleep -Seconds 2
    Send-ServerDriverCommand -Context $ctx -Command 'savestate'
    Start-Sleep -Seconds 1

    $combatStoppedEarly = $false
    if ($Case -eq 'GiveUp') {
        $press = Ask 'savegiveup' 'savegiveup: '
        if ($press -notmatch 'savegiveup: pressed') { throw "Give Up not pressed: $press" }
    } else {
        $press = Ask 'savesuspend' 'savesuspend: '
        if ($Case -eq 'Combat' -and $press -match 'savesuspend: refused') {
            Write-ServerStep -Context $ctx -Message 'the game has disabled Save & Quit in this room'
            Send-ServerDriverCommand -Context $ctx -Command 'savestate'
            Start-Sleep -Seconds 1
            Stop-SaveAuditRun $run1
            $collected = $true
            $combatStoppedEarly = $true
        } elseif ($Case -eq 'Combat' -or $press -notmatch 'savesuspend: pressed') {
            throw "Unexpected suspension response: $press"
        }
    }

    if (!$combatStoppedEarly) {
        Start-Sleep -Seconds 2
        Send-ServerDriverCommand -Context $ctx -Command 'savestate'
        Start-Sleep -Seconds 1
        $saves = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'SAVE call SaveGame\(slot \d+\) ' }).Count
        $confirmCmd = if ($Case -eq 'Hurt') { "saveconfirm hurt $Hp" } else { 'saveconfirm' }
        [void](Ask $confirmCmd 'saveconfirm: confirmed')
        [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the native save' -Seconds 40 -Condition {
            if (@(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'SAVE call SaveGame\(slot \d+\) ' }).Count -gt $saves) { return $true }
            return $null
        })
        if ($Case -eq 'GiveUp') {
            Start-Sleep -Seconds 30
        } else {
            [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run1 -Description 'the title' -Seconds 40 -Condition {
                Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'SAVE call (ReturnTitle|ReserveReturnTitle)' } | Select-Object -First 1
            })
            Start-Sleep -Seconds 6
        }
        Send-ServerDriverCommand -Context $ctx -Command 'savestate'
        Start-Sleep -Seconds 2
        Copy-Item -LiteralPath (Join-Path $profile 'SaveData00.sav') -Destination (Join-Path $ctx.WorkDir 'native.sav') -Force
        Write-ServerStep -Context $ctx -Message "kept the game's own $(if ($Case -eq 'GiveUp') { 'Give Up' } else { 'Save & Quit' }) save"
        Stop-SaveAuditRun $run1

        $dump = @()
        foreach ($spec in @(@{ tag = 'run2'; file = 'native.sav' }, @{ tag = 'run3'; file = 'direct.sav' })) {
            Copy-Item -LiteralPath (Join-Path $ctx.WorkDir $spec.file) -Destination (Join-Path $profile 'SaveData00.sav') -Force
            $roomFile = Join-Path $profile 'NoahServer-room.txt'
            if (Test-Path -LiteralPath $roomFile -PathType Leaf) { Remove-Item -LiteralPath $roomFile -Force }

            $reloadRec = Start-SaveAuditRun $spec.tag
            if ($Case -eq 'GiveUp' -and $spec.tag -eq 'run2') {
                $deadline = (Get-Date).AddSeconds(60)
                $resumed = $null
                while (!$resumed -and (Get-Date) -lt $deadline) {
                    if ($reloadRec.Process.HasExited) { throw 'The native reload exited while waiting for the Give Up results screen' }
                    Start-Sleep -Seconds 1
                    $resumed = Checkpoints | Select-Object -First 1
                }
                if (!$resumed) {
                    Send-ServerDriverCommand -Context $ctx -Command 'savestate'
                    Start-Sleep -Seconds 2
                    $menus = (Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'savestate: open menu ' } | ForEach-Object { ($_ -split 'open menu ')[1] }) -join ', '
                    $waiting = Read-ServerLogLines -Path $ctx.Paths.Server | Where-Object { $_ -match 'Waiting at' } | Select-Object -Last 1
                    Write-ServerStep -Context $ctx -Message "run2 on the Give Up save: no room after 60 s; open menus: $menus; $([regex]::Match($waiting, 'game .*').Value)"
                    $resumed = 'checkpoint: (none) saved'
                }
            } else {
                $resumed = Wait-ServerCondition -Context $ctx -ProcessRecord $reloadRec -Description 'the restored room' -Seconds 150 -Condition {
                    Checkpoints | Select-Object -First 1
                }
            }
            Write-ServerStep -Context $ctx -Message "$($spec.tag) on the $($spec.file -replace '\.sav', '') save: restored into $([regex]::Match($resumed, 'checkpoint: (\S+) saved').Groups[1].Value)"
            Send-ServerDriverCommand -Context $ctx -Command 'savewhere'
            [void](Wait-ServerCondition -Context $ctx -ProcessRecord $reloadRec -Description 'the position' -Seconds 15 -Condition {
                Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'savewhere: ' } | Select-Object -First 1
            })
            Start-Sleep -Seconds 4
            Send-ServerDriverCommand -Context $ctx -Command "saveobjects $($spec.tag)"
            [void](Wait-ServerCondition -Context $ctx -ProcessRecord $reloadRec -Description 'the room contents' -Seconds 15 -Condition {
                Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match "saveobjects $($spec.tag): \d+ placements" } | Select-Object -First 1
            })
            if ($spec.tag -eq 'run2') {
                Send-ServerDriverCommand -Context $ctx -Command "savedump direct $(Join-Path $ctx.WorkDir 'direct.sav')"
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $reloadRec -Description 'the direct dump' -Seconds 30 -Condition {
                    Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'savedump: direct' } | Select-Object -First 1
                })
                Send-ServerDriverCommand -Context $ctx -Command "savedump native $(Join-Path $ctx.WorkDir 'native.sav')"
                [void](Wait-ServerCondition -Context $ctx -ProcessRecord $reloadRec -Description 'the native dump' -Seconds 30 -Condition {
                    Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'savedump: native' } | Select-Object -First 1
                })
                $dump = @(Read-ServerLogLines -Path $ctx.Paths.Trace | Where-Object { $_ -match 'SAVEDUMP ' })
            }
            Stop-SaveAuditRun $reloadRec
        }

        $dumpClean = @($dump | ForEach-Object { Format-ServerEvidenceText -Context $ctx -Text ($_ -replace '^\S+ SAVEDUMP ', '') })
        Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'save-dumps.txt') -Value $dumpClean -Encoding UTF8
        $d = @{}
        $n = @{}
        foreach ($l in $dump) {
            if ($l -match 'SAVEDUMP (direct|native) ([^=]+)=(.*)$') {
                if ($Matches[1] -eq 'direct') { $d[$Matches[2]] = $Matches[3] } else { $n[$Matches[2]] = $Matches[3] }
            }
        }
        $keys = @($d.Keys + $n.Keys | Sort-Object -Unique)
        $diff = @(foreach ($k in $keys) {
            if ($d[$k] -cne $n[$k]) { Format-ServerEvidenceText -Context $ctx -Text "$k : direct=$($d[$k]) | native=$($n[$k])" }
        })
        Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir 'save-differences.txt') -Value $diff -Encoding UTF8
        Write-ServerStep -Context $ctx -Message "save fields: $($keys.Count); different between the direct save and Save & Quit: $($diff.Count)"
        $observed['saveFieldCount'] = $keys.Count
        $observed['differingFieldCount'] = $diff.Count
        $collected = $true
    }
} catch {
    $outcome = 'FAIL'
    [void]$failures.Add($_.Exception.Message)
    throw
} finally {
    if ($currentRun -and !$currentRun.Stopped) {
        try { Stop-SaveAuditRun $currentRun } catch {
            $ctx.CleanupErrors++
            [void]$failures.Add("Collecting final run evidence failed: $($_.Exception.Message)")
        }
    }

    if ($collected) {
        try {
            if ($ctx.ModErrorCount -ne 0) { throw "Mod log check reported $($ctx.ModErrorCount) error(s)." }
            $preCmp = Compare-SourceSaveSnapshot -Before $ctx.BeforeSaves -After (Get-SourceSaveSnapshot -RealDir $ctx.RealSaves -EarlyDir $ctx.EarlySaves)
            if (!$preCmp.unchanged) { throw 'Original saves changed before evidence evaluation.' }
            Write-ServerStep -Context $ctx -Message "original saves unchanged: $($preCmp.unchanged) (pre-evaluation)"
            $outcome = Assert-SaveQuit -Evidence $ctx.EvidenceDir -Case $Case -RequireSnapshot
            if ($outcome -ceq 'SEED_RESET') {
                [void]$gaps.Add('Both reloads reported a live dungeon seed of 0 without NoahServer-room.txt. Step 09 owns paired world and room metadata verification.')
            } elseif ($outcome -ceq 'RECOVERY_DEFECT') {
                [void]$failures.Add("Native menu sequence verified. Server recovery reproduced the known $Case reload defect (Steps 09–11/14).")
            }
        } catch {
            $outcome = 'FAIL'
            [void]$failures.Add($_.Exception.Message)
        }
    }

    $rec = Complete-ServerTestContext -Context $ctx `
        -Outcome $outcome `
        -ProfileMode 'whole-isolated' `
        -SourceSave $Save `
        -AuditModes @('NOAH_SAVE_AUDIT', '-noah-save-audit') `
        -Expectations @(
            "Compare native Save & Quit / Give Up (UpdateSaveParam + SaveGame) against direct server SaveGame for case $Case and verify reload state."
        ) `
        -Observed $observed `
        -Failures ($failures.ToArray()) `
        -CoverageGaps ($gaps.ToArray())

    if ($rec.outcome -ceq 'RECOVERY_DEFECT') {
        throw "Native evidence verified but server recovery failed for $Case. See $($ctx.EvidenceDir)"
    }
    if ($rec.outcome -notin @('VERIFIED', 'SEED_RESET')) {
        exit 1
    }
}
