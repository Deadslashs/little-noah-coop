# Check the evidence itself. A legacy RESULT: PASS line only records that the probe ran.
function Assert-SaveQuit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Evidence,
        [Parameter(Mandatory)][ValidateSet('Room','Combat','Hurt','Chest','Enemies','Boss','GiveUp')][string]$Case,
        [switch]$RequireSnapshot
    )

    function Read-Evidence([string]$Name) {
        $path = Join-Path $Evidence $Name
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing evidence file $Name" }
        @(Get-Content -LiteralPath $path)
    }
    function Require-Lines([string[]]$Lines, [string]$Pattern, [string]$Failure) {
        $line = $Lines | Where-Object { $_ -cmatch $Pattern } | Select-Object -First 1
        if (!$line) { throw $Failure }
        $line
    }
    function Require-Ordered([string[]]$Lines, [string[]]$Patterns) {
        $next = 0
        foreach ($line in $Lines) {
            if ($line -cmatch $Patterns[$next]) {
                $next++
                if ($next -eq $Patterns.Count) { return }
            }
        }
        throw "Missing or out-of-order event: $($Patterns[$next])"
    }
    function Require-Change([string]$Field, [int]$Change) {
        if (!$direct.ContainsKey($Field) -or !$native.ContainsKey($Field) -or
            $direct[$Field] -cnotmatch '^-?\d+$' -or $native[$Field] -cnotmatch '^-?\d+$' -or
            ([int]$native[$Field] - [int]$direct[$Field]) -ne $Change) {
            throw "Unexpected change for $Field"
        }
    }

    $steps = @(Read-Evidence 'steps.log')
    [void](Require-Lines $steps 'original saves unchanged: True\b' 'Original save integrity unverified')
    if ($steps -cmatch 'mod log errors: [1-9]\d*') { throw 'The probe recorded mod errors' }
    $runs = if ($Case -eq 'Combat') { 1 } else { 3 }
    for ($r=1; $r -le $runs; $r++) {
        [void](Require-Lines $steps "run$r mod log errors: 0$" "Missing run$r mod log check")
    }
    $before = @(Read-Evidence 'run1-trace.log')
    $serverBefore = @(Read-Evidence 'run1-server.log')
    [void](Require-Lines $serverBefore 'Save path verified=True' 'Run 1 profile isolation unverified')
    $roomPattern = '(?<stage>stg_\w+)/(?<map>\w+)'
    $beforeLocation = $before | Where-Object { $_ -cmatch "savewhere: state=Main room=$roomPattern " } | Select-Object -Last 1
    if (!$beforeLocation) { throw 'Missing pre-save room' }
    $location = [regex]::Match($beforeLocation, $roomPattern)
    $stage = $location.Groups['stage'].Value
    $map = $location.Groups['map'].Value
    $room = [regex]::Escape($location.Value)
    [void](Require-Lines $serverBefore "Room checkpoint: $room saved to slot \d+: True;" 'Run 1 did not write the direct checkpoint in the expected room')

    if ($Case -eq 'Combat') {
        Require-Ordered $before @(
            "savewhere: state=Main room=$room clear=False",
            'savesuspend: refused, the game has disabled Save & Quit',
            "savestate:.*disableSuspend=True.*room=$room clear=False"
        )
        $refusal = Require-Lines $before 'savesuspend: refused' 'Missing combat refusal'
        if ($refusal -cnotmatch "suspendButton=[^ ]+/disabledView=True .*room=$room clear=False" -or
            $before -cmatch 'SAVE call (SystemMenu.OnClickSuspend|UpdateSaveParam\(Any,|ReturnTitle)') {
            throw 'The combat menu did not block Save & Quit'
        }
        return 'VERIFIED'
    }

    $resume = @(Read-Evidence 'run2-trace.log')
    $directResume = @(Read-Evidence 'run3-trace.log')
    $resumeServer = @(Read-Evidence 'run2-server.log')
    $directServer = @(Read-Evidence 'run3-server.log')
    [void](Require-Lines $resumeServer 'Save path verified=True' 'Native reload profile isolation unverified')
    [void](Require-Lines $directServer 'Save path verified=True' 'Direct reload profile isolation unverified')
    $direct = @{}
    $native = @{}
    foreach ($line in Read-Evidence 'save-dumps.txt') {
        if ($line -cmatch '^(direct|native) ([^=]+)=(.*)$') {
            $fields = if ($Matches[1] -ceq 'direct') { $direct } else { $native }
            if ($fields.ContainsKey($Matches[2])) { throw "Duplicate save field $($Matches[2])" }
            $fields[$Matches[2]] = $Matches[3]
        }
    }
    if ($native['Pos.MapId'] -cne $map -or $native['Pos.StageId'] -cne $stage) {
        throw 'The native save points to the wrong room'
    }
    if ($Case -ne 'Boss' -and $direct['SaveType'] -cne '2') { throw 'Expected a direct stage-entry save' }
    if ($Case -eq 'GiveUp') {
        Require-Ordered $before @(
            "savegiveup: pressed.*room=$room ",
            "SAVE call SystemMenu.OnDecideDialog type=Giveup .*room=$room ",
            "SAVE call UpdateSaveParam\(ResultDead, False\) state=Dead room=$room ",
            "SAVE call SaveGame\(slot \d+\) state=Dead room=$room ",
            'savestate: open menu Game.ResultMenu'
        )
        if ($native['SaveType'] -cne '7' -or $native['DeadCause.Stage'] -cne $stage -or
            $resumeServer -cmatch 'Room checkpoint: stg_') { throw 'Missing Give Up defeat state' }
        Require-Ordered $resume @('savestate: open menu Game.ResultMenu', 'savewhere: state=Menu room=/ clear=False free=False')
        [void](Require-Lines $directResume "savewhere: state=Main room=$room clear=True" 'Direct save control did not resume the run')
        return 'RECOVERY_DEFECT'
    }

    Require-Ordered $before @(
        "SAVE call SystemMenu.OnClickSuspend disableSuspend=False .*room=$room clear=True",
        "SAVE call SystemMenu.OnDecideDialog type=Suspend .*room=$room clear=True",
        "SAVE call UpdateSaveParam\(Any, False\) .*room=$room clear=True",
        "SAVE call SaveGame\(slot \d+\) .*room=$room clear=True",
        "SAVE call ReturnTitle .*room=$room clear=True"
    )
    if ($native['SaveType'] -cne '1') { throw 'Missing native Any save type' }
    [void](Require-Lines $resume "savewhere: state=Main room=$room clear=True free=True" 'Native restart did not resume the cleared room')
    [void](Require-Lines $resumeServer "Room checkpoint: $room saved to slot \d+: True;" 'Native restart has no successful checkpoint in the expected room')
    if ($Case -ne 'Boss') {
        [void](Require-Lines $directResume "savewhere: state=Main room=$stage/\w+_sta clear=True free=True" 'Direct restart did not resume the stage entrance')
        [void](Require-Lines $directServer "Room checkpoint: $stage/\w+_sta saved to slot \d+: True;" 'Direct restart did not write a checkpoint at the stage entrance')
        if ($native['StageStatus.DungeonSeed'] -cnotmatch '^\d+$' -or
            $native['StageStatus.DungeonSeed'] -cne $direct['StageStatus.DungeonSeed']) {
            throw 'The current dungeon seed did not match'
        }
    }

    switch ($Case) {
        'Room' {
            # Older, unchanged room probes did not inject an accessory or move Noah.
            if (!$RequireSnapshot -and !($before -cmatch 'SAVE snapshot|savefixture') -and !($steps -cmatch 'command: savefixture')) { break }
            function Snapshots($lines) {
                foreach ($line in $lines) {
                    if ($line -cmatch 'SAVE snapshot x=(?<x>[-.\d]+) y=(?<y>[-.\d]+) facing=(?<way>Left|Right) seed=(?<seed>-?\d+) gear=\[(?<gear>[^\]]*)\]$') {
                        [pscustomobject]$Matches
                    }
                }
            }
            $pair = @(Snapshots $before)
            $loaded = @(Snapshots $resume)
            $control = @(Snapshots $directResume)
            if ($pair.Count -ne 2 -or $loaded.Count -ne 1 -or $control.Count -ne 1) { throw 'Missing or extra position snapshots' }
            $entry,$saved = $pair
            $after = $loaded[0]
            $old = $control[0]
            Require-Ordered $before @('savefixture: added ', "savewhere: state=Main room=$room clear=True free=True", 'savemenu: open -> True')
            if ($entry.way -ne 'Right' -or $saved.way -ne 'Left' -or $after.way -ne $saved.way -or
                $native['Pos.Way'] -ne '2' -or [Math]::Abs([double]$saved.x - [double]$entry.x) -lt 0.5) {
                throw 'Position or facing challenge failed'
            }
            if ($map -like '*_sta' -and ($old.way -ne $entry.way -or $old.x -ne $entry.x -or $old.y -ne $entry.y)) {
                throw 'Direct control did not restore the original entrance pose'
            }
            foreach ($axis in 'X','Y') {
                if ($native["Pos.$axis"] -notmatch '^-?\d+(\.\d+)?$' -or
                    [Math]::Abs([double]$saved.$axis - [double]$native["Pos.$axis"]) -gt 0.01 -or
                    [Math]::Abs([double]$saved.$axis - [double]$after.$axis) -gt 0.01) { throw "Incorrect restored coordinate $axis" }
            }
            $added = [regex]::Match(($before -join "`n"),'savefixture: added (\w+) count=(\d+)')
            $id = $added.Groups[1].Value
            $index = [int]$added.Groups[2].Value - 1
            Require-Change 'Accessory.count' 1
            if (!$id -or $native["Accessory[$index]"] -cne $id -or $native['Accessory.count'] -ne [string]($index+1) -or
                $saved.gear -cne ((@($entry.gear -split ',' | Where-Object { $_ }) + $id) -join ',') -or
                $after.gear -cne $saved.gear -or $old.gear -cne $entry.gear) { throw 'Accessory mismatch' }
            if ($saved.seed -eq '0' -or $saved.seed -ne $entry.seed -or $saved.seed -ne $native['StageStatus.DungeonSeed']) {
                throw 'Saved dungeon seed mismatch'
            }
            # Compare every declared stage, including missing rows on both sides.
            $countKey='StageStatus.DungeonList.count'
            if ([int]$direct[$countKey] -lt 1 -or $native[$countKey] -ne $direct[$countKey]) { throw 'Missing dungeon list' }
            for ($i=0; $i -lt [int]$direct[$countKey]; $i++) {
                $list="StageStatus.DungeonList[$i].StageList"
                $n=$direct["$list.count"]
                if ([int]$n -lt 1 -or $native["$list.count"] -ne $n) { throw "Missing stage list $i" }
                for ($j=0; $j -lt [int]$n; $j++) {
                    foreach ($axis in '_x','_y','_z') {
                        $key="$list[$j].Seed.$axis"
                        if ($direct[$key] -cnotmatch '^-?\d+$' -or $native[$key] -cne $direct[$key]) { throw "Stage seed mismatch at $key" }
                    }
                }
            }
            if ($after.seed -eq '0' -and $old.seed -eq '0') { return 'SEED_RESET' }
            if ($after.seed -ne $saved.seed -or $old.seed -ne $saved.seed) { throw 'Unexpected live seed after reload' }
        }
        'Hurt' {
            Require-Change 'PotionNum' -1
            Require-Change 'PlayData.UsePotion' 1
            $hp = $native['PlayerParam.Hp']
            [void](Require-Lines $before "saveconfirm: potion can=True request=True use=True -> hp $hp/\d+ potions $($native['PotionNum'])/" 'Missing successful potion use at the saved HP')
            if ($hp -cnotmatch '^\d+$' -or [int]$hp -le 0 -or [int]$hp -ge [int]$direct['PlayerParam.Hp']) {
                throw 'Missing reduced HP in the native save'
            }
            [void](Require-Lines $resume "SAVE noah hp $hp/\d+ potions $($native['PotionNum'])/\d+ \(server refills it now\)" 'Native reload did not restore HP and potions before the server refill')
            [void](Require-Lines $directResume "SAVE noah hp $($direct['PlayerParam.Hp'])/\d+ potions $($direct['PotionNum'])/\d+" 'Direct reload did not match the original checkpoint HP and potions')
        }
        'Chest' {
            Require-Change 'PlayData.OpenTBox' 1
            $drop = Require-Lines $before 'saveobjects before: on the floor .* item=\S+ enable=True' 'Opening the chest produced no recorded drop'
            $item = [regex]::Escape([regex]::Match($drop, ' item=(\S+)').Groups[1].Value)
            [void](Require-Lines $resume "saveobjects run2: on the floor .* item=$item enable=True" 'The chest drop did not survive the native reload')
            if ($resume -cmatch 'saveobjects run2: Tresure_.*get=False activated=False/False.*enable=True') {
                throw 'An unopened chest appeared in the restored room'
            }
        }
        'Enemies' {
            [void](Require-Lines $before "savekill: [1-9]\d* defeated; .*room=$room " 'No enemies were defeated in the test room')
            [void](Require-Lines $resume "saveobjects run2: .* 0 living enemies; .*room=$room clear=True" 'Defeated enemies returned on native reload')
            $chest = Require-Lines $before 'saveobjects before: Tresure_\w+ id=\S+ get=False activated=False/False' 'Missing unopened chest before saving'
            $id = [regex]::Escape([regex]::Match($chest, ' id=(\S+)').Groups[1].Value)
            [void](Require-Lines $resume "saveobjects run2: Tresure_\w+ id=$id get=False activated=False/False .*enable=True" 'The unopened chest did not survive the native reload')
        }
        'Boss' {
            Require-Ordered $before @(
                'savekill: Boss \S+ OnDead\(player\) -> dead=(True|False)',
                "savekill: 1 defeated; .*room=$room clear=False",
                "saveobjects before: .* 0 living enemies; .*room=$room clear=True"
            )
            $bossResult = Require-Lines $serverBefore "Story scene in ${room}: world changes while it played: .*Clear_\w+ \d+ -> \d+, story phase \d+ -> \d+" 'Missing boss counter and story result in the target room'
            $change = [regex]::Match($bossResult, '(Clear_\w+) (\d+) -> (\d+), story phase (\d+) -> (\d+)')
            $flagKeys = @($native.Keys | Where-Object { $_ -cmatch '^GlobalByteFlag\[\d+\]\.Id$' -and $native[$_] -ceq $change.Groups[1].Value })
            if ($flagKeys.Count -ne 1) { throw 'Missing unique boss counter in the native save' }
            $flag = $flagKeys[0] -replace '\.Id$', '.Val'
            if ([int]$change.Groups[3].Value -ne ([int]$change.Groups[2].Value + 1) -or
                $direct[$flag] -cne $change.Groups[2].Value -or $native[$flag] -cne $change.Groups[3].Value -or
                $direct['Phase'] -cne $change.Groups[4].Value -or $native['Phase'] -cne $change.Groups[5].Value) {
                throw 'Boss credit or story phase did not match the save comparison'
            }
            [void](Require-Lines $resume "saveobjects run2: .* 0 living enemies; .*room=$room clear=True" 'Boss returned or the room lost its clear state')
            [void](Require-Lines $resume 'saveobjects run2: Tresure_\w+ id=po_\w*boss\w* get=False' 'Missing boss chest after native reload')
            [void](Require-Lines $directResume "savewhere: state=Main room=$stage/ clear=False" 'The expected direct boss recovery defect was not reproduced')
            [void](Require-Lines $directServer "Room checkpoint: $stage/ saved to slot \d+: True;" 'No checkpoint with the empty room was recorded')
            return 'RECOVERY_DEFECT'
        }
    }
    return 'VERIFIED'
}
