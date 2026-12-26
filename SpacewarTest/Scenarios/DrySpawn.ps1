# Test-SandboxDry.ps1's stand-in for case g: there are no finished runs of it to replay, so each part's records of the
# three processes are made here, as a part that works would write them. It shows that the script reaches its end and that
# Assert-Spawn.ps1 and its controls run on whole records; it says nothing about the game.
function New-DrySpawn([string]$part) {
    $room = "stg_0101_n/$part/1"; $follow = if ($part -in 'waves2', 'fliers') { 'P2' } else { 'P1' }
    $waves = $part -notlike 'switch*' -and $part -ne 'mhprobe'
    $records = @{}; $logs = @{}
    foreach ($who in 'server', 'P1', 'P2') {
        $script:n = 0; $late = if ($who -eq 'server') { 0 } else { 50 }
        $lines = [Collections.Generic.List[string]]::new()
        function Line([long]$t, [string]$event, [string]$body) { $script:n++; $lines.Add("utc=$(1000000 + $t + $late) frame=$($script:n) seq=$($script:n) role=$who event=$event $body") }
        function Born([long]$t, [string]$h, [string]$gen, [string]$wave) {
            $at = if ($part -eq 'fliers' -or $part -like 'switch*' -or $part -like 'waves*') { "fly_$gen" } else { "pos_$gen" }
            Line $t 'spawn' "at=$room h=$h side=enemy type=Enemy name=Pfb_X gen=$gen wave=$wave position=$at chara=ChrRat0_E ai=x boss=0 hp=20/20 pos=0.00,5.00"
        }
        function Census([string]$label, [int]$cleared, [object[]]$rows, [int]$hp = 20) {
            $id = "$part-$label-1"
            Line 0 'census' "at=$room sample=$id part=begin dungeon=d0001 seed=1 list=l index=0 select=0 stage=stg_0101_n map=$part key=1 room=$room cleared=$cleared"
            foreach ($r in $rows) { Line 0 'census' "at=$room sample=$id part=row gen=$($r[0]) wave=$($r[1]) position=$(if ($part -eq 'fliers' -or $part -like 'switch*' -or $part -like 'waves*') { "fly_$($r[0])" } else { "pos_$($r[0])" }) chara=ChrRat0_E h=$($r[2]) life=1 name=Pfb_X hp=$hp max=20 alive=1" }
            Line 0 'census' "at=$room sample=$id part=end rows=$($rows.Count)"
            # A census is of one frame.
            for ($i = $lines.Count - $rows.Count - 2; $i -lt $lines.Count; $i++) { $lines[$i] = $lines[$i] -replace ' frame=\d+ ', " frame=$($script:n) " }
        }
        Line 0 'header' "room=$room"
        Line 0 'wave' "at=$room id=w1 condition=Init run=1 popped=1 end=0"
        Born 0 '1.1' 'g1' 'w1'; Born 0 '2.1' 'g2' 'w1'
        Census 'first' 0 @(@('g1', 'w1', '1.1'), @('g2', 'w1', '2.1'))
        if ($part -like 'waves*') { Census 'damaged' 0 @(@('g1', 'w1', '1.1'), @('g2', 'w1', '2.1')) 11 }
        # waves1: P1's copy of g1 leaves five times before anything dies, so everything after comes that much later.
        $alive = '1.1'; $t0 = 0
        if ($part -eq 'waves1') {
            $t0 = 40000
            if ($who -eq 'P1') {
                $at = 1000
                foreach ($i in 1..5) {
                    Line $at 'removed' "at=$room h=$alive reason=not_active"
                    $at += $(if ($i -le 3) { 100 } else { 10100 })
                    $alive = "1$i.1"; Born $at $alive 'g1' 'w1'
                    $at += 1000
                }
            }
            Census 'left' 0 @(@('g1', 'w1', $alive), @('g2', 'w1', '2.1')) 11
        }
        Line ($t0 + 100) 'death' "at=$room h=$alive"; Line ($t0 + 200) 'death' "at=$room h=2.1"
        Line ($t0 + 210) 'wave' "at=$room id=w1 condition=Init run=1 popped=1 end=1"
        if ($waves) {
            Line ($t0 + 300) 'wave' "at=$room id=w2 condition=NextFromAnd run=1 popped=1 end=0"
            Born ($t0 + 300) '3.1' 'g3' 'w2'
            Census 'follow' 0 @(, @('g3', 'w2', '3.1'))
            Line ($t0 + 400) 'death' "at=$room h=3.1"
        }
        Line ($t0 + 500) 'clear' "at=$room by=state"
        Census 'clear' 1 @()
        $records[$who] = @($lines)
        $gens = @('g1', 'g2') + @(if ($waves) { 'g3' })
        $logs[$who] = if ($who -eq 'server') { @("[Info   :  NoahCoop] [server] Enemies: $follow's report killed g2 chara=ChrRat0_E wave=w1 room=$room") }
            else { @("[Info   :  NoahCoop] [enemies] this game makes none of its own here: room=$room seed=1 has 3 records in 2 waves") + @(foreach ($g in $gens) { "[Info   :  NoahCoop] [enemies] made $g chara=ChrRat0_E wave=w room=$room hp=20/20 old=0 because the server has it alive" }) }
    }
    if ($part -eq 'waves1') {
        $again = @($logs.P1 | Where-Object { $_ -match ' made g1 ' })[0]
        $logs.P1 = @($logs.P1) + @(foreach ($i in 1..5) { $again }) + @(foreach ($i in 1..4) { "[Info   :  NoahCoop] [enemies] g1 left this game by itself ($i); the server still has it (room=$room)" })
    }
    if ($part -eq 'solo') { $logs.P1 = @('[Info   :  NoahCoop] ready') }
    [pscustomobject]@{ Part = $part; Room = $room; Records = $records; Logs = $logs }
}
