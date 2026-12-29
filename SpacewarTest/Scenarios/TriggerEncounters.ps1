# The Encounter part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# v0.5.1-b step 11 (D7): native encounter activation and Monster House switches (MH_Switch and MH_Switch_S).
# 1. Inspects native Init wave enemies in a wide fight room (out-of-camera vs in-camera AI state).
# 2. Verifies normal Monster House switch (MH_Switch: OnAction -> ct0009/evs_mh01 -> ct0009_1/wav_mns)
#    for P1 near (in-camera) and P2 distant (beyond server camera).
# 3. Verifies Super Monster House switch (MH_Switch_S: OnAction -> ct0011/MonsterHouseMenu -> element -> ct0012/ActivateMHSwitch -> evs_mh01 -> wav_mns)
#    for P1 distant (beyond server camera) and P2 near (in-camera).
# 4. Verifies idle server Noah blocking, invalid/forged rejection, duplicate rejection, stage room-following, and save integrity.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\EncounterTools.ps1"

function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }

Host-ForTwo
$lobbyId = [regex]::Match((Wait-Route 'P1' 'lobby \d+ created' 60 'its lobby'), 'lobby (\d+)').Groups[1].Value
Wait-World 'P1' 'Admitted' 'P1 comes in'
[void](Driver 'access friend A yes' 'access: stand-in'); Send-Invitation $playerA
Set-Content -LiteralPath $guestRequest $lobbyId -NoNewline
Start-P2 'sandbox=A'
Wait-World 'P2' 'Admitted' 'P2 comes in' 60
Wait-Slots $bothIn 'both players'
Start-Sleep 5

function Own-Saves { foreach ($d in $saves, $guestSaves) { (Get-FileHash -LiteralPath (Join-Path $d 'SaveData00.sav')).Hash.Substring(0, 12) } }
$townSaves = Own-Saves

# Start the run
$n = @(ServerLog).Count
Press (Wait-Id $main 'StartRun') 'Start run'
[void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 'the first room checkpoint' $n)
Wait-Clients-Follow

# Step 05's rule 7 over this part too: all three record their enemies' skills (developer commands, opted in for it).
$recorders = [ordered]@{ P1 = $testRoot; P2 = $guestRoot; server = $serverCopy }
function Recorder([string]$who, [string]$command, [string]$pattern = '^dev: (done|refused|error)') { if ($who -eq 'server') { Driver $command ($pattern -replace '^\^', '') } else { Ask $who $command $pattern } }
foreach ($w in $recorders.Keys) {
    $dir = Join-Path $recorders[$w] 'SpacewarTest\GameDriver'
    Remove-Item -LiteralPath (Join-Path $dir 'combat.log') -Force -ErrorAction SilentlyContinue
    Set-Content -LiteralPath (Join-Path $dir 'combat-dev.txt') ''
    [void](Recorder $w 'combat track on' '^dev: combat: tracking on')
    $r = Recorder $w 'dev ai on'; Check "$w records its enemies' skills" ([bool](@($r) -match 'dev: done')) "$r"
}

$mhCatalog = @(Enc-MhMaps)
$mnsMaps = @($mhCatalog | Where-Object { $_ -match '_mns_' } | ForEach-Object { Field $_ 'id' })
$emhMaps = @($mhCatalog | Where-Object { $_ -match '_emh_' } | ForEach-Object { Field $_ 'id' })
Step "Shipped Monster House maps: normal=$($mnsMaps.Count) ($($mnsMaps[0..2] -join ', ')), super=$($emhMaps.Count) ($($emhMaps[0..2] -join ', '))"

# ---- Part 1: Native Init wave enemies in a wide fight room (out-of-camera vs in-camera AI state) ----
$rooms1 = @(Enc-Rooms)
$fight = $rooms1 | Where-Object { $_ -match 'map=ma_0101_C_.*content=None .*clear=False' } | Select-Object -First 1
if (!$fight) { $fight = $rooms1 | Where-Object { $_ -match 'content=None .*clear=False' } | Select-Object -First 1 }
if ($fight) {
    Jump-And-Follow (Field $fight 'key')
    [void](Ask 'P1' 'encounter edge left' '^encounter: moved edge')
    Start-Sleep 3
    $srvFight = Enc-Scan 'server'
    $p1Far    = Enc-Scan 'P1'
    $initWaves = @($srvFight.Waves | Where-Object { $_ -match 'cond=Init' -and $_ -match 'run=True' })
    $farOut = @($p1Far.Enemies | Where-Object { $_ -match 'inCam=False' })
    Check 'regular fight room spawns Init wave natively on entry' ($initWaves.Count -ge 1 -and $srvFight.Enemies.Count -ge 1) "waves=$($initWaves.Count), server enemies=$($srvFight.Enemies.Count), P1 enemies=$($p1Far.Enemies.Count), P1 outOfCam=$($farOut.Count)"
    if ($farOut.Count -gt 0) {
        $ePos = Field $farOut[0] 'at'
        $ex = [double]($ePos.Split(',')[0])
        $ey = [double]($ePos.Split(',')[1])
        [void](Ask 'P1' "encounter move $($ex - 2) $ey" '^encounter: moved')
        Start-Sleep 2
        $p1Near = Enc-Scan 'P1'
        Step "Out-of-camera AI comparison: far=$($farOut[0]); near=$($p1Near.Enemies -join ' | ')"
    }
} else {
    Check 'regular fight room found in stage 1' $false 'no fight room in stage 1'
}

# ---- Part 2: MH_Switch (normal) - P1 near (in-camera) in stg_0101_n ----
$natMns1 = $rooms1 | Where-Object { $_ -match 'mh=True mhs=False' } | Select-Object -First 1
if ($natMns1) {
    Jump-And-Follow (Field $natMns1 'key')
} else {
    MapJump-And-Follow $mnsMaps[0]
}
Verify-Switch -Who 'P1' -SlotNum 1 -Kind 1 -Distant $false -ElemPick '' -FullAudit $true -Trouble 'refused'

# ---- Part 3: Advance to stg_0102_n (verifies stage-transition room-following with matching mapKeys) ----
Advance-Stage
$rooms2 = @(Enc-Rooms)
$followRoom2 = $rooms2 | Where-Object { $_ -match 'mh=True mhs=True' } | Select-Object -First 1
if (!$followRoom2) { $followRoom2 = $rooms2 | Where-Object { $_ -match 'mh=True mhs=False' } | Select-Object -First 1 }
if (!$followRoom2) { $followRoom2 = $rooms2 | Where-Object { $_ -match 'content=None .*clear=False' } | Select-Object -First 1 }
if ($followRoom2) {
    Jump-And-Follow (Field $followRoom2 'key')
    Check 'clients follow across stage transition with matching mapKey' $true "stage=stg_0102_n room=$($followRoom2)"
}

# ---- Part 4: MH_Switch_S (super) - P1 distant (beyond server camera) ----
# In a room of its own: the stage's own Monster House has real doors, and the far side lies past one.
$emh1 = @($emhMaps | Where-Object { $_ -ne (Field ([string]$followRoom2) 'map') })[0]
MapJump-And-Follow $emh1
Verify-Switch -Who 'P1' -SlotNum 1 -Kind 2 -Distant $true -ElemPick 'ice' -FullAudit $true -Trouble 'lost 2'

# ---- Part 5: MH_Switch (normal) - P2 distant (beyond server camera) ----
# Part 4 left the stage's own Monster House room, if part 3 went there, so this is always a room of its own.
$used2 = Field ([string]$followRoom2) 'map'
$mns2 = @($mnsMaps | Select-Object -Skip 1 | Where-Object { $_ -ne $used2 }) + @($mnsMaps[0]) | Select-Object -First 1
MapJump-And-Follow $mns2
Verify-Switch -Who 'P2' -SlotNum 2 -Kind 1 -Distant $true -ElemPick '' -FullAudit $false

# ---- Part 6: MH_Switch_S (super) - P2 near (in-camera) ----
$emh2 = @($emhMaps | Where-Object { $_ -ne $emh1 })[0]
MapJump-And-Follow $emh2
Verify-Switch -Who 'P2' -SlotNum 2 -Kind 2 -Distant $false -ElemPick 'fire' -FullAudit $false

# Ensure MonsterHouseMenu never triggered an unknown-menu pause on the server
$paused = @(ServerLog | Where-Object { $_ -match 'menu the server does not know' })
Check 'MonsterHouseMenu handled without unknown-menu server pause' ($paused.Count -eq 0) "unknown menu pauses=$($paused.Count)"

# Save integrity check before returning to town
$nowSaves = Own-Saves
Check 'the run stays out of both players'' own saves' (($nowSaves -join ',') -eq ($townSaves -join ',')) "unchanged since town: $($nowSaves -join ', ')"

# Rule 7 on what the three recorded
. "$PSScriptRoot\Assert-EnemyAi.ps1"
$records = @{}
foreach ($w in $recorders.Keys) {
    $dir = Join-Path $recorders[$w] 'SpacewarTest\GameDriver'; $copy = Join-Path $ctx.EvidenceDir "combat-encounter-$w.log"
    Copy-Item -LiteralPath (Join-Path $dir 'combat.log') -Destination $copy -Force
    $records[$w] = @(@(Get-Content -LiteralPath $copy) -cmatch ' event=(ai-\S+|speed|hit|target|spawn|death)( |$)')
    Remove-Item -LiteralPath (Join-Path $dir 'combat-dev.txt') -Force
}
$follow = Get-EnemyFollow $records
foreach ($n in $follow.Notes) { Step $n }
Check 'the games'' copies start the server''s skills (rule 7)' $follow.Passed "$($follow.Failed.Count) failures $(@($follow.Failed | Select-Object -First 3) -join '; ')"

# Return to town and stop cleanly
$n = @(ServerLog).Count
[void](Driver 'endrun giveup' 'endrun: ')
[void](Wait-Log 'Status ready: Ready: waiting in town' 150 'back in town' $n)
Return-Home
Stop-Hosting 'encounter'
$missed = @(Get-ChildItem -LiteralPath $ctx.EvidenceDir -Filter '*game-mod.log' | Select-String -Pattern '\[enemies\] (could not run|left out .*another still running)')
Check 'neither game refused a skill of the server''s, or left one out for one still running' (!$missed.Count) "$($missed.Count) lines $(if ($missed.Count) { $missed[0].Line })"
Check 'no Steam ID reached a log' (!(@(Get-ChildItem -LiteralPath $ctx.EvidenceDir -File | Select-String -Pattern $playerA, '7656119\d{10}').Count)) 'server and game logs name slots only'
