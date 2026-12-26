# v0.5.2-b step 03, case f of the Sandbox part: what the server's Noah and P1's own set off, judged from the trace
# records. Each part has its outcomes told apart: done (call, request, world change), refused (call, no world change)
# and never fired (no call, no request, no change).
#   Assert-Trigger.ps1 -Record <folder with combat-trigger-P1.log and -server.log> [-Parts supply,coins,switch,door]
# The doorway rules were fixed before the run they judge. The supply, coins and switch rules were written after the
# runs 145153 and 152849 had been read: for those they are a second reading with controls, not a prediction.
# Parameters are prefixed: a file that dot-sources this one keeps its own.
param([Alias('Record')][string]$AssertTriggerRecord, [Alias('Parts')][string]$AssertTriggerParts = 'supply,coins,switch,door')

# A record's lines, with what happened after each label and before the next. $null if the lines are out of order.
function Read-TriggerRecord([string[]]$lines) {
    $segments = @{}; $count = @{}; $label = $null; $seq = $null; $utc = 0; $problem = $null
    foreach ($line in $lines | Where-Object { $_ }) {
        $m = [regex]::Match($line, '^utc=(\d+) frame=\d+ seq=(\d+) role=\S+ event=(\S+)(?: at=(\S+))? ?(.*)$')
        if (!$m.Success) { $problem = "a line that is not a record line: $line"; break }
        $n = [long]$m.Groups[2].Value
        if ($null -ne $seq -and $n -ne $seq + 1) { $problem = "sequence $seq is followed by $n"; break }
        if ([long]$m.Groups[1].Value -lt $utc) { $problem = "time goes back at sequence $n"; break }
        $seq = $n; $utc = [long]$m.Groups[1].Value; $event = $m.Groups[3].Value; $at = $m.Groups[4].Value; $body = $m.Groups[5].Value
        if ($event -eq 'trace-step') {
            $label = [regex]::Match($body, 'name=(\S+)').Groups[1].Value
            $count[$label] = 1 + $count[$label]
            $segments[$label] = [pscustomobject]@{ Room = $at; Gold = ''; Events = [Collections.Generic.List[string]]::new(); Rooms = [Collections.Generic.List[string]]::new() }
            continue
        }
        if ($event -ne 'trace' -or !$label) { continue }
        $segments[$label].Events.Add($body); if ($at) { $segments[$label].Rooms.Add($at) }
    }
    [pscustomobject]@{ Problem = $problem; Segments = $segments; Count = $count }
}

function Test-Trigger {
    param([string[]]$P1, [string[]]$Server, [string[]]$Parts = @('supply', 'coins', 'switch', 'door'), [string[]]$PinLines = @())
    $failures = [Collections.Generic.List[string]]::new(); $facts = [ordered]@{}
    $records = @{ P1 = Read-TriggerRecord $P1; server = Read-TriggerRecord $Server }
    foreach ($w in 'P1', 'server') { if ($records[$w].Problem) { $failures.Add("order: $w`: $($records[$w].Problem)") } }
    function Part([string]$who, [string]$label) {
        $r = $records[$who]
        if ($r.Count[$label] -ne 1) { $failures.Add("$who`: label $label`: in the record $([int]$r.Count[$label]) times"); return $null }
        $s = $r.Segments[$label]
        $golds = @($s.Events | ForEach-Object { [regex]::Match($_, '^world .* gold=(\d+)').Groups[1].Value } | Where-Object { $_ })
        [pscustomobject]@{
            Room = $s.Room; Left = [bool]@($s.Rooms | Where-Object { $_ -cne $s.Room }).Count; Moved = [bool]($s.Events -match '^moved ')
            Door = [bool]($s.Events -match '^call=function-point inside=door'); Supply = [bool]($s.Events -match '^call=function-point inside=fp_getally')
            Get = [bool]($s.Events -match '^request=Get '); Getting = [bool]($s.Events -match '^world .* state=Get ')
            Jump = [bool]($s.Events -match '^request=MapJump '); Gold = [bool]($s.Events -match '^call=add-gold '); Golds = $golds
            Action = [bool]($s.Events -match '^call=object-action '); Request = [bool]($s.Events -match '^request='); Event = [bool]($s.Events -match '^request=Event '); InEvent = [bool]($s.Events -match '^world .* state=Event ')
        }
    }
    function Need([string]$rule, $value) { if (!$value) { $failures.Add($rule) } }
    foreach ($part in $Parts) {
        $before = $failures.Count
        if ($part -eq 'supply') {
            $p = Part 'P1' 'supply-P1'; $s = Part 'server' 'supply-server'; if (!$p -or !$s) { continue }
            Need 'supply: control: P1 did not get the supply (call, request, state Get)' ($p.Supply -and $p.Get -and $p.Getting)
            Need 'supply: call: the server''s Noah did not fire the trigger call' ($s.Supply -and $s.Moved)
            Need 'supply: request: no get request from the server''s Noah' $s.Get
            Need 'supply: refused: the server''s get went through' (!$s.Getting)
            Need 'supply: room: the server''s room changed' (!$s.Left)
            $text = 'server: call, get request, no get state (refused); P1: call, request, get state (done)'
        } elseif ($part -eq 'coins') {
            $p = Part 'P1' 'pickups-P1'; $s = Part 'server' 'pickups-server'; if (!$p -or !$s) { continue }
            Need 'coins: control: P1 gained no gold by an add-gold call' ($p.Gold -and $p.Golds.Count -and [int]$p.Golds[-1] -gt 0)
            Need 'coins: call: no add-gold call for the server''s Noah' ($s.Gold -and $s.Moved)
            Need 'coins: refused: the server''s gold changed' (!@($s.Golds | Where-Object { [int]$_ -gt 0 }).Count)
            Need 'coins: room: the server''s room changed' (!$s.Left)
            $text = "server: add-gold call, gold unchanged (refused); P1: add-gold calls, gold $($p.Golds[-1]) (done)"
        } elseif ($part -eq 'switch') {
            $touch = Part 'server' 'switch-server'; $forced = Part 'server' 'switch-server-forced'; $p = Part 'P1' 'switch-P1'; if (!$touch -or !$forced -or !$p) { continue }
            Need 'switch: control: P1''s forced interact did not run the event (call, request, state Event)' ($p.Action -and $p.Event -and $p.InEvent)
            Need 'switch: contact: the server''s Noah was not moved onto it' $touch.Moved
            Need 'switch: never: contact alone called or requested something' (!$touch.Action -and !$touch.Request -and !$touch.InEvent)
            Need 'switch: call: the forced call on the server is not in the record' $forced.Action
            Need 'switch: refused: the forced call on the server went through' (!$forced.Request -and !$forced.InEvent)
            Need 'switch: room: the server''s room changed' (!$touch.Left -and !$forced.Left)
            $text = 'server, contact only: nothing (never fired); server, forced call: no request (refused); P1, test move and forced call: event (done)'
        } elseif ($part -eq 'door') {
            $p = Part 'P1' 'door-P1'; $never = Part 'server' 'door-server-pinned'; $done = Part 'server' 'door-server-unpinned'; if (!$p -or !$never -or !$done) { continue }
            Need 'door: refused: P1''s walk is not call and request without a room change' ($p.Door -and $p.Jump -and !$p.Left)
            Need 'door: pinned: the server''s Noah was not moved' $never.Moved
            Need 'door: never: a warp short of the zone called, requested or changed room' (!$never.Door -and !$never.Request -and !$never.Left)
            # The warp stands 1 short of door_3's zone (11 +/- 0.5), and on the floor when the pin takes it back.
            Need 'door: correction: no pin correction from the spot short of the zone, on the floor' ([bool]($PinLines -match 'put back at its pin from 9\.50,-?0\.[0-4]'))
            Need 'door: start: the control did not start in the first room' ($done.Room -ceq $p.Room -and $never.Room -ceq $p.Room)
            Need 'door: done: the unpinned control is not call, request and room change' ($done.Door -and $done.Jump -and $done.Left)
            $text = 'P1 walking: call, request, no room change (refused); server pinned, 1 short of the zone: nothing, pin correction (never fired); server unpinned, in the zone: call, request, room change (done)'
        } else { $failures.Add("run: no rules for part $part"); continue }
        if ($failures.Count -eq $before -and !$records.P1.Problem -and !$records.server.Problem) { $facts[$part] = $text }
    }
    [pscustomobject]@{ Failures = @($failures); Facts = $facts }
}

# Each copy of a passing record is altered in one way; it must be refused, by the rule named.
function Test-TriggerControls {
    param([string[]]$P1, [string[]]$Server, [string[]]$Parts, [string[]]$PinLines = @())
    function Renumber([string[]]$set) { $n = [long][regex]::Match($set[0], ' seq=(\d+) ').Groups[1].Value; foreach ($l in $set) { $l -replace ' seq=\d+ ', " seq=$n "; $n++ } }
    # Lines of one label: dropped, rewritten, or a new line put right after the label.
    function Change([string[]]$lines, [string]$label, [string]$match, $replace, [string]$add) {
        $in = $false
        $out = foreach ($l in $lines | Where-Object { $_ }) {
            if ($l -match ' event=trace-step ') {
                $in = $l -match " name=$label$"
                $l
                if ($in -and $add) { $l -replace ' event=trace-step (at=\S+) name=.*$', " event=trace `$1 $add" }
                continue
            }
            if ($in -and $match -and $l -match $match) { if ($null -ne $replace) { $l -replace $match, $replace }; continue }
            $l
        }
        Renumber $out
    }
    $gone = $null
    $cases = [ordered]@{
        supply = [ordered]@{
            'missing call' = 'server', 'supply-server', ' call=function-point inside=fp_getally', ' call=function-point inside=-', '', '^supply: call'
            'refused turned into done' = 'server', 'supply-server', '', $gone, 'world room=x state=Get gold=0 ', '^supply: refused'
            'control missing' = 'P1', 'supply-P1', ' request=Get ', $gone, '', '^supply: control'
            'room changed' = 'server', 'supply-server', ' at=\S+ moved ', ' at=elsewhere moved ', '', '^supply: room' }
        coins = [ordered]@{
            'missing call' = 'server', 'pickups-server', ' call=add-gold ', $gone, '', '^coins: call'
            'refused turned into done' = 'server', 'pickups-server', '', $gone, 'world room=x state=Main gold=220 ', '^coins: refused'
            'control missing' = 'P1', 'pickups-P1', ' call=add-gold ', $gone, '', '^coins: control' }
        switch = [ordered]@{
            'missing call' = 'server', 'switch-server-forced', ' call=object-action ', $gone, '', '^switch: call'
            'refused turned into done' = 'server', 'switch-server-forced', '', $gone, 'request=Event id=x ', '^switch: refused'
            'fired when it should never have' = 'server', 'switch-server', '', $gone, 'call=object-action id=x ', '^switch: never'
            'control missing' = 'P1', 'switch-P1', ' request=Event ', $gone, '', '^switch: control' }
        door = [ordered]@{
            'missing call' = 'server', 'door-server-unpinned', ' call=function-point inside=door\S*', $gone, '', '^door: done'
            'refused turned into done' = 'P1', 'door-P1', '', $gone, 'world room=x state=Main gold=0 ', '^door: refused'
            'fired when it should never have' = 'server', 'door-server-pinned', '', $gone, 'call=function-point inside=door_3 ', '^door: never'
            'control missing' = 'server', 'door-server-unpinned', ' request=MapJump ', $gone, '', '^door: done' }
    }
    $results = [ordered]@{}
    function Judge([string]$name, [string[]]$a, [string[]]$b, [string[]]$pins, [string]$rule) {
        $why = @((Test-Trigger -P1 $a -Server $b -Parts $Parts -PinLines $pins).Failures | Where-Object { $_ -match $rule })
        $results[$name] = [pscustomobject]@{ refused = $why.Count -gt 0; why = if ($why.Count) { $why[0] } else { 'not refused by its rule' } }
    }
    foreach ($part in $Parts) {
        foreach ($name in $cases[$part].Keys) {
            $who, $label, $match, $replace, $add, $rule = $cases[$part][$name]
            $a = $P1; $b = $Server
            # 'refused turned into done' for the door: P1's lines after the call say another room.
            if ($part -eq 'door' -and $name -eq 'refused turned into done') { $a = Change $P1 $label ' at=\S+ call=' ' at=elsewhere call=' '' }
            elseif ($who -eq 'P1') { $a = Change $P1 $label $match $replace $add } else { $b = Change $Server $label $match $replace $add }
            if (($a -join "`n") -ceq ($P1 -join "`n") -and ($b -join "`n") -ceq ($Server -join "`n")) { $results["$part`: $name"] = [pscustomobject]@{ refused = $false; why = 'the copy was not altered' }; continue }
            Judge "$part`: $name" $a $b $PinLines $rule
        }
    }
    if ($Parts -contains 'door') {
        Judge 'door: pin correction missing' $P1 $Server @() '^door: correction'
        Judge 'door: the correction from off the floor' $P1 $Server @('Server Noah put back at its pin from 9.50,-1597.00 (1 times)') '^door: correction'
    }
    $swapped = @($Server | Where-Object { $_ }); $i = [int]($swapped.Count / 2); $keep = $swapped[$i]; $swapped[$i] = $swapped[$i + 1]; $swapped[$i + 1] = $keep
    Judge 'lines out of order' $P1 $swapped $PinLines '^order: server'
    return $results
}

if ($AssertTriggerRecord) {
    $folder = (Resolve-Path -LiteralPath $AssertTriggerRecord).Path
    $mine = [IO.File]::ReadAllLines((Join-Path $folder 'combat-trigger-P1.log')); $server = [IO.File]::ReadAllLines((Join-Path $folder 'combat-trigger-server.log'))
    $pins = @(Get-ChildItem -LiteralPath $folder -Filter 'server-*.log' | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) } | Where-Object { $_ -match 'put back at its pin' })
    $list = @($AssertTriggerParts -split ',')
    $result = Test-Trigger -P1 $mine -Server $server -Parts $list -PinLines $pins
    foreach ($k in $result.Facts.Keys) { "FACT $k`: $($result.Facts[$k])" }
    foreach ($f in $result.Failures) { "FAIL $f" }
    if (!$result.Failures.Count) {
        $controls = Test-TriggerControls -P1 $mine -Server $server -Parts $list -PinLines $pins
        foreach ($k in $controls.Keys) { "CONTROL $(if ($controls[$k].refused) { 'refused' } else { 'ACCEPTED' }) - $k`: $($controls[$k].why)" }
        if (@($controls.Values | Where-Object { !$_.refused }).Count) { exit 1 }
    }
    exit [int][bool]$result.Failures.Count
}
