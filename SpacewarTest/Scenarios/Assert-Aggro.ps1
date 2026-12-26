# v0.5.2-b step 03: judges the server's record of case e (AggroSandbox.ps1) by what each line says, never by a step's
# name alone. A step counts only the lines of the enemy its label names; a record in which nothing happened fails.
#   Test-Aggro -Lines <combat record>                      @{ Failures; Facts }
#   Test-AggroControls -Lines <a record that passes>       each altered copy must be refused, and by its own rule
#   pwsh -File Assert-Aggro.ps1 -Record <combat-aggro-server.log>   both, printed; exit 1 on a failure
param([Alias('Record')][string]$AssertAggroRecord, [Alias('Parts')][string]$AssertAggroParts = 'native,assign,attract,noah')

function ConvertFrom-AggroLine([string]$line) {
    $m = [regex]::Match($line, '^utc=(?<utc>\d+) frame=\d+ seq=(?<seq>\d+) role=(?:server|P1|P2) event=(?<event>\S+)(?: at=\S+)? ?(?<body>.*)$')
    if (!$m.Success) { return $null }
    $f = @{}; foreach ($p in [regex]::Matches($m.Groups['body'].Value, '(\w+)=(\S+)')) { $f[$p.Groups[1].Value] = $p.Groups[2].Value }
    [pscustomobject]@{ Utc = [long]$m.Groups['utc'].Value; Seq = [long]$m.Groups['seq'].Value; Event = $m.Groups['event'].Value; F = $f }
}
# One "aggro" line: every field it must have, and every actor's distance, colliders, notice and place. $null if any is missing.
function ConvertFrom-AggroState($row) {
    foreach ($k in 'h', 'enemy', 'mode', 'native', 'noticed', 'cam', 'way', 'condition', 'action', 'calls', 'actors') { if (!$row.F.ContainsKey($k)) { return $null } }
    if (!$row.F.ContainsKey('chosen') -and !$row.F.ContainsKey('given')) { return $null }
    if ($row.F.mode -eq 'candidates' -and !($row.F.ContainsKey('chosen') -and $row.F.ContainsKey('held'))) { return $null }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $actors = @{}
    foreach ($a in $row.F.actors -split ';') {
        $m = [regex]::Match($a, '^(?<who>noah|P1|P2):(?<d>[\d.]+):col(?<c>[01]):noticed(?<n>[01]):(?<x>-?[\d.]+),(?<y>-?[\d.]+):hp(?<hp>\d*)$')
        if (!$m.Success) { return $null }
        $actors[$m.Groups['who'].Value] = [pscustomobject]@{ D = [double]::Parse($m.Groups['d'].Value, $inv); Col = $m.Groups['c'].Value -eq '1'
            Noticed = $m.Groups['n'].Value -eq '1'; X = [double]::Parse($m.Groups['x'].Value, $inv); Y = [double]::Parse($m.Groups['y'].Value, $inv); Hp = $m.Groups['hp'].Value }
    }
    if (!$actors.ContainsKey('noah') -or !$actors.ContainsKey('P1') -or !$actors.ContainsKey('P2')) { return $null }
    $enemy = @($row.F.enemy -split ',' | ForEach-Object { [double]::Parse($_, $inv) })
    $wrong = @(foreach ($w in 'noah', 'P1', 'P2') { $a = $actors[$w]; if ([Math]::Abs([Math]::Sqrt([Math]::Pow($a.X - $enemy[0], 2) + [Math]::Pow($a.Y - $enemy[1], 2)) - $a.D) -gt .02) { "$w $($a.D)" } })
    [pscustomobject]@{ Wrong = $wrong -join ', '; Utc = $row.Utc; Seq = $row.Seq; H = $row.F.h; EnemyX = [double]::Parse(($row.F.enemy -split ',')[0], $inv); Mode = $row.F.mode
        Condition = $row.F.condition; Way = $row.F.way; Held = $row.F.held; Native = $row.F.native; Chosen = $(if ($row.F.chosen) { $row.F.chosen } else { $row.F.given }); Cam = $row.F.cam -eq '1'; Action = $row.F.action; Actors = $actors }
}

function Test-Aggro {
    param([string[]]$Lines, [string[]]$Parts = @('native', 'assign', 'attract', 'noah'), [hashtable]$Players)
    $failures = [Collections.Generic.List[string]]::new(); $facts = [ordered]@{}
    function Fail([string]$m) { $failures.Add($m) }
    # A step whose setting did not come about says nothing either way.
    $invalid = [Collections.Generic.List[string]]::new()
    # Candidates steps: who walks up, and so who may be held as the placeholder (never that one).
    $approacher = @{ 'attract-P1' = 'P1'; 'attract-P2' = 'P2'; 'noah-excluded' = 'P1'; 'noah-let-in' = 'P1' }
    # Fixed before the run: the native patrol (measured 2.8..4.24 in the 142332 record) with half a unit to spare.
    $patrol = 2.3, 4.7
    $rows = @($Lines | Where-Object { $_ } | ForEach-Object { $r = ConvertFrom-AggroLine $_; if (!$r) { Fail "order: a line that is not a record line: $_" } else { $r } })
    for ($i = 1; $i -lt $rows.Count; $i++) {
        if ($rows[$i].Seq -ne $rows[$i - 1].Seq + 1) { Fail "order: sequence $($rows[$i - 1].Seq) is followed by $($rows[$i].Seq)"; break }
        if ($rows[$i].Utc -lt $rows[$i - 1].Utc) { Fail "order: time goes back at sequence $($rows[$i].Seq)"; break }
    }
    # Only the parts asked for are judged: lines of a candidates step say nothing about native or assign.
    $skip = $Parts -notcontains 'attract' -and $Parts -notcontains 'noah'
    $states = @(foreach ($r in $rows | Where-Object { $_.Event -eq 'aggro' -and !($skip -and $_.F.mode -ceq 'candidates') }) { $s = ConvertFrom-AggroState $r; if (!$s) { Fail "fields: aggro line $($r.Seq) lacks a field or an actor" } else { if ($s.Wrong) { Fail "distance: line $($r.Seq) says $($s.Wrong), its positions say otherwise" }; $s } })
    if (!$states.Count) { Fail 'silent: the record has no aggro line' }
    $labels = @($rows | Where-Object Event -EQ 'aggro-step' | ForEach-Object { $n = $_.F.name -split '@'; [pscustomobject]@{ Name = $n[0]; H = $n[1]; Utc = $_.Utc; Seq = $_.Seq } })

    $script:initFacts = [ordered]@{}
    # A start is a change into Attack in one enemy's lines: a line is written on every change of action.
    function Starts($mine) { $was = ''; foreach ($x in $mine) { if ($x.Action -eq 'Attack' -and $was -ne 'Attack') { $x }; $was = $x.Action } }
    function Listed($starts, $mine) { "$(@($starts).Count) attack starts: $((@($starts) | ForEach-Object { "$([Math]::Round(($_.Utc - $mine[0].Utc) / 1000, 1)) s at $($_.Chosen)" }) -join ', ')" }
    # The enemy's walking in a run of lines: its range and its speed (median over lines half a second or more apart).
    function Patrol($mine) {
        $r = $mine | ForEach-Object EnemyX | Measure-Object -Minimum -Maximum
        $v = @(for ($i = 1; $i -lt $mine.Count; $i++) { $d = $mine[$i].Utc - $mine[$i - 1].Utc; if ($d -ge 500 -and $mine[$i].Action -eq 'Walk' -and $mine[$i - 1].Action -eq 'Walk') { [Math]::Abs($mine[$i].EnemyX - $mine[$i - 1].EnemyX) * 1000 / $d } }) | Sort-Object
        "x $($r.Minimum)..$($r.Maximum), walking at $(if ($v) { [Math]::Round(@($v)[[int][Math]::Floor(@($v).Count / 2)], 2) } else { 'no' }) per second"
    }
    function Lines-Of([string]$step) {
        $l = @($labels | Where-Object Name -EQ $step)
        if ($l.Count -ne 1 -or !$l[0].H) { Fail "$step`: not exactly one label with an enemy ($($l.Count))"; return @() }
        # A new enemy is in Init on its first calls and not yet where it was put (x -3): those lines are kept in the
        # record and reported, and judged apart. It must have left Init and stand at its place before anything counts.
        $all = @($states | Where-Object H -CEQ $l[0].H)
        $init = @($all | Where-Object Condition -EQ 'Init'); $mine = @($all | Where-Object Condition -NE 'Init')
        if ($init.Count -and $mine.Count) {
            if (@($init | Where-Object Seq -GT $mine[0].Seq).Count) { Fail "$step`: init: an Init line after the enemy had left Init" }
            if ($init[0].Mode -eq 'candidates' -and @($init | Where-Object Chosen -NE '-').Count) { Fail "$step`: init: a notice during Init was counted as attraction" }
            $who = @(foreach ($w in 'noah', 'P1', 'P2') { if (@($init | Where-Object { $_.Actors.$w.Noticed }).Count) { $w } })
            $script:initFacts[$step] = "$($init.Count) Init lines over $($mine[0].Utc - $init[0].Utc) ms at x $(($init.EnemyX | Select-Object -Unique) -join ' then '), noticed there: $(if ($who) { $who -join ',' } else { 'nobody' }); first line after Init at x $($mine[0].EnemyX)"
        }
        if ($all.Count -and $all[0].Mode -eq 'candidates') {
            # Until something is chosen the enemy is handed the player who does not walk up, as a placeholder: never the
            # server's Noah, never none, and it thinks as usual.
            $walks = $approacher[$step]; $holds = if ($walks -eq 'P1') { 'P2' } else { 'P1' }
            $before = @(foreach ($x in $all) { if ($x.Chosen -ne '-') { break }; $x })
            if (@($all | Where-Object { $_.Chosen -eq '-' -and $_.Held -ne $holds }).Count) { Fail "$step`: held: with nothing chosen the enemy must hold $holds, the player who does not walk up" }
            if (@($all | Where-Object { $_.Chosen -ne '-' -and $_.Held -ne '-' }).Count) { Fail "$step`: held: a line with a choice still names a held player" }
            if (@($before | Where-Object { $_.Actors.$holds.Noticed }).Count) { Fail "$step`: held-noticed: the held player was noticed before the choice" }
            if (@($before | Where-Object Action -EQ 'Attack').Count) { Fail "$step`: held-attacked: an attack started before anything was chosen" }
        }
        if ($mine.Count -lt 8) { Fail "$step`: silent: $($mine.Count) lines for its enemy $($l[0].H)" }
        return $mine
    }

    # Native: the server's Noah is the target, whoever comes near.
    $s = @(if ($Parts -contains 'native') { Lines-Of 'native' })
    if ($s.Count) {
        if (@($s | Where-Object { $_.Native -ne 'noah' -or $_.Chosen -ne 'noah' }).Count) { Fail 'native: a target other than the server''s Noah' }
        if (@($s | Where-Object { $_.Actors.P1.Noticed -or $_.Actors.P2.Noticed -or $_.Actors.noah.Noticed }).Count) { Fail 'native: someone was noticed' }
        if (@($s | Where-Object Action -EQ 'Attack').Count) { Fail 'native: an attack' }
        foreach ($w in 'P1', 'P2') { if (($s | ForEach-Object { $_.Actors.$w.D } | Measure-Object -Minimum).Minimum -gt 3) { Fail "native: $w never came near" } }
        $facts.native = "$($s.Count) lines, target the server's Noah on every one; nearest P1 $(($s.ForEach{ $_.Actors.P1.D } | Measure-Object -Minimum).Minimum), P2 $(($s.ForEach{ $_.Actors.P2.D } | Measure-Object -Minimum).Minimum)"
    }
    $s = @(if ($Parts -contains 'native') { Lines-Of 'native-noah-collides' })
    if ($s.Count) {
        if (@($s | Where-Object Chosen -NE 'noah').Count) { Fail 'native-noah-collides: a target other than the server''s Noah' }
        if (!@($s | Where-Object { $_.Actors.noah.Noticed -and $_.Actors.noah.Col }).Count) { Fail 'native-noah-collides: the control never noticed it' }
        if (!@(Starts $s).Count) { Fail 'native-noah-collides: no attack start' }
        if (@(Starts $s | Where-Object { !$_.Cam }).Count) { Fail 'native-noah-collides: an attack started without the camera on the enemy' }
        if (@($s | Where-Object { $_.Actors.noah.Hp -ne '100' }).Count) { Fail 'native-noah-collides: the server''s Noah lost HP' }
        $facts.control = "$(Listed (Starts $s) $s); the server's Noah's HP 100 throughout"
    }
    # Hits: the game reads every actor's hit list (hitlooks), so a hit on a stand-in would be in the record.
    $hits = @($rows | Where-Object Event -EQ 'aggro-hit' | ForEach-Object { $_.F.actor })
    if ($Parts -contains 'native' -and 'noah' -notin $hits) { Fail 'hits: the control, a hit on the server''s Noah, is not in the record' }
    $looks = @($rows | Where-Object { $_.Event -eq 'aggro' -and $_.F.hitlooks } | ForEach-Object { $_.F.hitlooks })[-1]
    if ("$looks" -notmatch 'P1:[1-9]' -or "$looks" -notmatch 'P2:[1-9]') { Fail "hits: the stand-ins' hit lists were not read ($looks)" }
    $facts.hits = "server's Noah $(@($hits -eq 'noah').Count), P1 stand-in $(@($hits -eq 'P1').Count), P2 stand-in $(@($hits -eq 'P2').Count); hit lists read: $looks"
    # Assigned: the camera condition.
    $s = @(if ($Parts -contains 'assign') { Lines-Of 'assign-P1' })
    if ($s.Count) {
        if (@($s | Where-Object Chosen -NE 'P1').Count) { Fail 'assign-P1: a target other than P1' }
        if (!@($s | Where-Object { $_.Actors.P1.Noticed }).Count) { Fail 'assign-P1: P1 never noticed' }
        if (@($s | Where-Object Cam).Count) { Fail 'assign-P1: the camera was on the enemy, so this says nothing about an attack without it' }
        if (@($s | Where-Object Action -EQ 'Attack').Count) { Fail 'assign-P1: an attack without the camera' }
        $facts.assignNoCamera = "$($s.Count) lines, P1 noticed, camera never on the enemy, no attack"
    }
    foreach ($w in 'P1', 'P2') {
        $s = @(if ($Parts -contains 'assign') { Lines-Of "assign-$w-camera" }); if (!$s.Count) { continue }
        if (@($s | Where-Object Chosen -NE $w).Count) { Fail "assign-$w-camera: a target other than $w" }
        $att = @(Starts $s)
        if (!$att.Count) { Fail "assign-$w-camera: no attack start" }
        if (@($att | Where-Object { !$_.Cam -or $_.Chosen -ne $w }).Count) { Fail "assign-$w-camera: an attack started without the camera or not aimed at $w" }
        $facts["assign-$w-camera"] = Listed $att $s
    }
    # Attraction.
    foreach ($w in 'P1', 'P2') {
        if ($Parts -notcontains 'attract') { break }
        $step = "attract-$w"; $other = if ($w -eq 'P1') { 'P2' } else { 'P1' }
        $s = @(Lines-Of $step); if (!$s.Count) { continue }
        $go = @($labels | Where-Object { $_.Name -eq "approach-$w" -and $_.H -ceq $s[0].H })
        if ($go.Count -ne 1) { Fail "$step`: no approach label for its enemy"; continue }
        $quiet = @($s | Where-Object Seq -LT $go[0].Seq); $after = @($s | Where-Object Seq -GT $go[0].Seq)
        if ($quiet.Count -lt 8 -or $go[0].Utc - $quiet[0].Utc -lt 10000) { Fail "$step`: quiet: fewer than 10 s of record before the approach"; continue }
        $range = $quiet | ForEach-Object EnemyX | Measure-Object -Minimum -Maximum
        if ($range.Minimum -lt $patrol[0] -or $range.Maximum -gt $patrol[1]) { $invalid.Add("$step`: patrol: the enemy went from $($range.Minimum) to $($range.Maximum) in the quiet period, outside $($patrol -join '..')") }
        $gap = { param($line, $who) [Math]::Abs($line.Actors.$who.X - $line.EnemyX) }
        if ((& $gap $quiet[0] $w) -lt 7.5) { Fail "$step`: start: $w was only $(& $gap $quiet[0] $w) from the enemy when the quiet period began" }
        if ((& $gap $quiet[0] $other) -le (& $gap $quiet[0] $w)) { Fail "$step`: start: $other did not start further off than $w" }
        if (@($quiet | Where-Object { $_.Actors.P1.Noticed -or $_.Actors.P2.Noticed }).Count) { Fail "$step`: before: a player was noticed before the approach"; continue }
        if (@($s | Where-Object { $_.Chosen -eq 'noah' }).Count) { Fail "$step`: the server's Noah was the target" }
        if (@($quiet | Where-Object Chosen -NE '-').Count) { Fail "$step`: a target before anything was noticed" }
        $first = @($after | Where-Object { $_.Actors.P1.Noticed -or $_.Actors.P2.Noticed })[0]
        if (!$first) { Fail "$step`: silent: nobody was noticed after the approach"; continue }
        if ($first.Actors.$other.Noticed -or !$first.Actors.$w.Noticed) { Fail "$step`: first: the player noticed first is not $w alone"; continue }
        if ($first.Chosen -ne $w) { Fail "$step`: target: noticed, but the target is $($first.Chosen)" }
        if (@($after | Where-Object { $_.Seq -ge $first.Seq -and $_.Chosen -ne $w }).Count) { Fail "$step`: target: it changed after the notice" }
        $from = $quiet[-1].Actors
        $moved = ($first.Actors.$w.X - $from.$w.X) * [Math]::Sign($quiet[-1].EnemyX - $from.$w.X)
        if ($moved -lt 2) { Fail "$step`: moved: $w moved only $moved toward the enemy before the notice" }
        if ([Math]::Abs($first.Actors.$other.X - $from.$other.X) -gt 1) { Fail "$step`: moved: $other moved" }
        if ($first.EnemyX -lt $range.Minimum - 1 -or $first.EnemyX -gt $range.Maximum + 1) { Fail "$step`: came: the enemy was at $($first.EnemyX) at the notice, outside its quiet range $($range.Minimum)..$($range.Maximum)" }
        $facts[$step] = "quiet $([Math]::Round(($go[0].Utc - $quiet[0].Utc) / 1000, 1)) s, patrol $(Patrol $quiet); $w started $([Math]::Round((& $gap $quiet[0] $w), 2)) and $other $([Math]::Round((& $gap $quiet[0] $other), 2)) from it; $w walked $([Math]::Round($moved, 2)); noticed at distance $($first.Actors.$w.D) with the enemy at x $($first.EnemyX)"
    }
    # The server's Noah, nearest and noticeable: left out, then let in. Both at the same place.
    $front = { param($line) if ($line.Way -eq 'Left') { $line.Actors.noah.X -lt $line.EnemyX } else { $line.Actors.noah.X -gt $line.EnemyX } }
    $s = @(if ($Parts -contains 'noah') { Lines-Of 'noah-excluded' })
    if ($s.Count) {
        if (@($s | Where-Object Chosen -EQ 'noah').Count) { Fail 'noah-excluded: the server''s Noah was the target' }
        $go = @($labels | Where-Object { $_.Name -eq 'approach-noah-excluded' -and $_.H -ceq $s[0].H })
        if ($go.Count -ne 1) { Fail 'noah-excluded: no approach label for its enemy' } else {
            $quiet = @($s | Where-Object Seq -LT $go[0].Seq)
            if ($quiet.Count -lt 8 -or $go[0].Utc - $quiet[0].Utc -lt 10000) { Fail 'noah-excluded: quiet: fewer than 10 s of record before the approach' } else {
                $range = $quiet | ForEach-Object EnemyX | Measure-Object -Minimum -Maximum
                if ($range.Minimum -lt $patrol[0] -or $range.Maximum -gt $patrol[1]) { $invalid.Add("noah-excluded: patrol: the enemy went from $($range.Minimum) to $($range.Maximum) in the quiet period, outside $($patrol -join '..')") }
                if (@($quiet | Where-Object { $_.Actors.P1.Noticed -or $_.Actors.P2.Noticed }).Count) { Fail 'noah-excluded: before: a player was noticed before the approach' }
                if (!@($quiet | Where-Object { $_.Actors.noah.Noticed -and $_.Actors.noah.Col -and $_.Chosen -eq '-' }).Count) { Fail 'noah-excluded: it was never noticed while there was no target' }
                $facts['noah-excluded quiet'] = "patrol $(Patrol $quiet)"
            }
        }
        $first = @($s | Where-Object { $_.Chosen -ne '-' })[0]
        if (!$first -or $first.Chosen -ne 'P1') { Fail 'noah-excluded: choice: P1 was not chosen' } else {
            if (!($first.Actors.noah.D -lt $first.Actors.P1.D)) { Fail 'noah-excluded: choice: the server''s Noah was not nearer than P1' }
            if (!(& $front $first)) { Fail 'noah-excluded: choice: the server''s Noah was behind the enemy' }
            if (!$first.Actors.noah.Col -or !$first.Actors.noah.Noticed) { Fail 'noah-excluded: choice: the server''s Noah was not solid and noticed' }
            if (!$first.Actors.P1.Noticed) { Fail 'noah-excluded: choice: P1 was not noticed' }
            $facts.excluded = "P1 chosen at distance $($first.Actors.P1.D) with the server's Noah in front, noticed, at $($first.Actors.noah.D)"
        }
        $att = @(Starts $s)
        if (!@($att | Where-Object { $_.Chosen -eq 'P1' -and $_.Cam }).Count) { Fail 'noah-excluded: no attack start aimed at the attracted P1' }
        if (@($att | Where-Object Chosen -NE 'P1').Count) { Fail 'noah-excluded: an attack started that was not aimed at P1' }
        $facts['noah-excluded attacks'] = Listed $att $s
    }
    $s = @(if ($Parts -contains 'noah') { Lines-Of 'noah-let-in' })
    if ($s.Count) {
        $first = @($s | Where-Object { $_.Chosen -ne '-' })[0]
        if (!$first -or $first.Chosen -ne 'noah' -or $first.Mode -ne 'candidates') { Fail "noah-let-in: the control did not choose the server's Noah first ($($first.Chosen))" } else {
            if (!($first.Actors.noah.D -lt $first.Actors.P1.D) -or !(& $front $first) -or !$first.Actors.noah.Col -or !$first.Actors.noah.Noticed) { Fail 'noah-let-in: choice: the server''s Noah was not nearer, in front, solid and noticed' }
            $facts.letIn = "let in as a candidate, the server's Noah is chosen at distance $($first.Actors.noah.D), P1 at $($first.Actors.P1.D)"
        }
        $facts['noah-let-in attacks'] = Listed (Starts $s) $s
    }
    # The players' own games: nothing may hurt either player from the first server step to the last label.
    $from = @($labels | Where-Object Name -NE 'own-game')[0].Utc; $to = @($rows | Where-Object Event -EQ 'aggro')[-1].Utc
    foreach ($w in 'P1', 'P2') {
        $mine = @(if ($Players) { $Players[$w] | Where-Object { $_ } | ForEach-Object { ConvertFrom-AggroLine $_ } })
        if (!$mine.Count -or !$from -or $mine[0].Utc -gt $from -or $mine[-1].Utc -lt $to) { Fail "players: $w's record is missing or does not cover the server steps"; continue }
        $hurt = @($mine | Where-Object { $_.Utc -ge $from -and $_.Utc -le $to -and $_.Event -in 'hit', 'hurt', 'death' -and ($_.Event -eq 'hurt' -or $_.F.side -eq 'player') })
        if ($hurt.Count) { Fail "players: $w was hurt during a server step ($($hurt[0].Event), sequence $($hurt[0].Seq))" }
        $before = @($mine | Where-Object { $_.Utc -lt $from -and $_.Event -eq 'hit' -and $_.F.side -eq 'player' }).Count
        $facts["players $w"] = "no hit or HP loss during the server steps ($([Math]::Round(($to - $from) / 1000)) s); $before hits before them, in its own game"
    }
    foreach ($k in $script:initFacts.Keys) { $facts["init $k"] = $script:initFacts[$k] }
    return [pscustomobject]@{ Failures = @($failures); Facts = $facts; Invalid = @($invalid) }
}

# Each copy of a passing record is altered in one way; it must be refused, with a failure of the kind named.
function Test-AggroControls {
    param([string[]]$Lines, [hashtable]$Players, [string[]]$Parts = @('native', 'assign', 'attract', 'noah'))
    $h = @{}; foreach ($l in $Lines) { if ($l -match ' event=aggro-step .*name=([\w-]+)@(\S+)') { $h[$Matches[1]] = [regex]::Escape($Matches[2]) } }
    function Of([string]$step) { " event=aggro .* h=$($h[$step]) .* condition=(?!Init)" }
    function Renumber([string[]]$set) { $n = 0; foreach ($l in $set) { $n++; $l -replace ' seq=\d+ ', " seq=$n " } }
    function Edit-Where([string]$match, [string]$from, [string]$to, [int]$limit = [int]::MaxValue) {
        $done = 0; foreach ($l in $Lines) { if ($done -lt $limit -and $l -match $match -and $l -match $from) { $done++; $l -replace $from, $to } else { $l } } }
    # The step the general alterations are made in: one that is judged.
    $base = if ($Parts -contains 'attract') { 'attract-P1' } elseif ($Parts -contains 'noah') { 'noah-excluded' } elseif ($Parts -contains 'native') { 'native' } else { 'assign-P1' }
    $w1 = @($Lines | Where-Object { $_ -match (Of $base) })
    $cases = [ordered]@{
        'a field removed from one line'          = @((Edit-Where (Of $base) ' chosen=\S+' '' 1), '^fields')
        'two lines in the wrong order'           = @($(
            $a = [array]::IndexOf($Lines, $w1[2]); $copy = $Lines.Clone(); $copy[$a] = $Lines[$a + 1]; $copy[$a + 1] = $Lines[$a]; $copy), '^order')
        'a line missing'                         = @(@($Lines | Where-Object { $_ -cne $w1[3] }), '^order')
        'the target changed after the notice'    = @(@($(
            $seen = 0; foreach ($l in $Lines) { if ($l -match (Of 'attract-P1') -and $l -match ' chosen=P1 ' -and ++$seen -eq 3) { $l -replace ' chosen=P1 ', ' chosen=P2 ' } else { $l } })), 'attract-P1: target')
        'a notice before the approach'           = @((Edit-Where (Of 'attract-P1') '(P1:[\d.]+:col1:)noticed0' '${1}noticed1' 1), 'attract-P1: before')
        'the other player noticed first'         = @((Edit-Where (Of 'attract-P2') 'P1:([\d.]+:col1:)noticed0(?=.*P2:[\d.]+:col1:noticed1)' 'P1:${1}noticed1'), 'attract-P2: first')
        'the player did not move'                = @((Edit-Where (Of 'attract-P1') '(P1:[\d.]+:col\d:noticed\d:)-?[\d.]+' '${1}-5.00'), 'attract-P1: moved')
        'the server Noah chosen though left out' = @((Edit-Where (Of 'noah-excluded') ' chosen=P1 ' ' chosen=noah ' 1), 'noah-excluded')
        'nothing happened'                       = @(@(Renumber @($Lines | Where-Object { $_ -notmatch ' event=aggro ' })), '^silent')
        'steps that noticed nobody'              = @(@($Lines | ForEach-Object { if ($_ -match (" event=aggro .* h=(?:$($h['attract-P1'])|$($h['attract-P2'])) ")) { $_ -replace 'noticed1', 'noticed0' } else { $_ } }), '^attract-P[12]: silent: nobody')
    }
    $cases['a notice during Init counted as attraction'] = @((Edit-Where " event=aggro .* h=$($h['attract-P1']) .* condition=Init " ' chosen=- ' ' chosen=P1 ' 1), 'attract-P1: init')
    $cases['the only notice is during Init'] = @(@($Lines | ForEach-Object {
        if ($_ -match " event=aggro .* h=$($h['attract-P1']) ") {
            if ($_ -match ' condition=Init ') { $_ -replace '(P1:[\d.]+:col1:)noticed0', '${1}noticed1' } else { $_ -replace 'noticed1', 'noticed0' } } else { $_ } }), 'attract-P1: silent: nobody')
    $cases['native given a player'] = @((Edit-Where (Of 'native') ' chosen=noah ' ' chosen=P1 ' 1), '^native: a target other than')
    $cases['native with a notice'] = @((Edit-Where (Of 'native') '(P1:[\d.]+:col\d:)noticed0' '${1}noticed1' 1), '^native: someone was noticed')
    $cases['no hit on the server Noah'] = @(@(Renumber @($Lines | Where-Object { $_ -notmatch ' event=aggro-hit .*actor=noah ' })), '^hits: the control')
    $cases['stand-in hit lists not read'] = @(@($Lines | ForEach-Object { $_ -replace ' hitlooks=\S+', ' hitlooks=-' }), "^hits: the stand-ins' hit lists")
    $cases['assigned step with the wrong target'] = @((Edit-Where (Of 'assign-P1-camera') ' chosen=P1 ' ' chosen=P2 ' 1), '^assign-P1-camera: a target other than')
    $cases['an attack without the camera'] = @((Edit-Where " event=aggro .* h=$($h['assign-P2-camera']) .* action=Attack " ' cam=1 ' ' cam=0 '), '^assign-P2-camera: an attack started without')
    $cases['let-in choosing P1'] = @((Edit-Where (Of 'noah-let-in') ' chosen=noah ' ' chosen=P1 '), '^noah-let-in: the control did not')
    # The setting's rules. One field of one line is changed to what each must refuse.
    $cases['the approaching player held'] = @((Edit-Where (Of 'attract-P1') ' chosen=- held=P2 ' ' chosen=- held=P1 ' 1), '^attract-P1: held: ')
    $cases['the held player noticed'] = @((Edit-Where (Of 'attract-P1') '(P2:[\d.]+:col1:)noticed0' '${1}noticed1' 1), '^attract-P1: held-noticed')
    $cases['an attack before anything is chosen'] = @((Edit-Where (Of 'attract-P2') ' action=\S+' ' action=Attack' 1), '^attract-P2: held-attacked')
    $cases['the patrol leaving its range'] = @((Edit-Where (Of 'attract-P1') ' enemy=-?[\d.]+,' ' enemy=5.20,' 1), '^attract-P1: patrol')
    $cases['the approaching player starting near'] = @((Edit-Where (Of 'attract-P1') '(P1:[\d.]+:col\d:noticed\d:)-?[\d.]+' '${1}-2.00' 1), '^attract-P1: start')
    $cases['the server Noah behind the enemy at the choice'] = @(@($(
        $done = $false; foreach ($l in $Lines) {
            if (!$done -and $l -match (Of 'noah-excluded') -and $l -match ' chosen=P1 ') { $done = $true
                $behind = if ($l -match ' way=Left ') { '9.00' } else { '-9.00' }
                $l -replace '(noah:[\d.]+:col\d:noticed\d:)-?[\d.]+', "`${1}$behind" } else { $l } })), "^noah-excluded: choice: the server's Noah was behind")
    $cases['a label naming another enemy'] = @(@($Lines | ForEach-Object { $_ -replace 'name=attract-P1@\S+', "name=attract-P1@$($h['attract-P2'] -replace '\\', '')" }), '^attract-P1')
    $cases['a distance that does not fit its positions'] = @((Edit-Where (Of 'attract-P2') 'P2:[\d.]+:' 'P2:1.00:' 1), '^distance')
    # An alteration of a part that was not run has nothing to alter.
    $needs = @{ 'native given a player' = 'native'; 'native with a notice' = 'native'; 'no hit on the server Noah' = 'native'
        'assigned step with the wrong target' = 'assign'; 'an attack without the camera' = 'assign'
        'the server Noah chosen though left out' = 'noah'; 'let-in choosing P1' = 'noah'; 'the server Noah behind the enemy at the choice' = 'noah' }
    foreach ($name in @($cases.Keys)) { if ($Parts -notcontains $(if ($needs[$name]) { $needs[$name] } else { 'attract' })) { if ($name -notin 'a field removed from one line', 'two lines in the wrong order', 'a line missing', 'nothing happened', 'stand-in hit lists not read') { $cases.Remove($name) } } }
    $results = [ordered]@{}
    foreach ($name in $cases.Keys) {
        $altered = [string[]]$cases[$name][0]
        $changed = ($altered -join "`n") -cne ($Lines -join "`n")
        $judged = Test-Aggro -Lines $altered -Players $Players -Parts $Parts
        $why = @(@($judged.Failures) + @($judged.Invalid) | Where-Object { $_ -match $cases[$name][1] })
        $results[$name] = [pscustomobject]@{ refused = $changed -and $why.Count -gt 0; why = if (!$changed) { 'the copy was not altered' } elseif ($why.Count) { $why[0] } else { 'not refused by its rule' } }
    }
    # A hit on a player during a server step, put into a copy of that player's own record.
    $in = $w1[0] -replace '^(utc=\d+).*$', '$1'
    $copy = @{ P1 = @($Players.P1); P2 = @($Players.P2) }
    $at = [long]($in -replace 'utc=', '')
    $copy.P1 = @(@($copy.P1 | Where-Object { [long]($_ -replace '^utc=(\d+).*$', '$1') -le $at }) + "$in frame=1 seq=1 role=P1 event=hit h=3.1 side=player" + @($copy.P1 | Where-Object { [long]($_ -replace '^utc=(\d+).*$', '$1') -gt $at }))
    $why = @((Test-Aggro -Lines $Lines -Players $copy -Parts $Parts).Failures | Where-Object { $_ -match '^players: P1 was hurt' })
    $results['a player hit during a server step'] = [pscustomobject]@{ refused = $why.Count -gt 0; why = "$($why[0])" }
    return $results
}

if ($AssertAggroRecord) {
    # Records before 150353 name the target "given", which meant the same outside the candidates steps.
    $lines = [string[]]@([IO.File]::ReadAllLines((Resolve-Path -LiteralPath $AssertAggroRecord)) | ForEach-Object { if ($_ -match ' mode=(native|assign) ' -and $_ -notmatch ' chosen=') { $_ -replace ' given=', ' chosen=' } else { $_ } })
    $players = @{}; foreach ($w in 'P1', 'P2') { $f = Join-Path (Split-Path (Resolve-Path -LiteralPath $AssertAggroRecord).Path) "combat-aggro-$w.log"; if (Test-Path -LiteralPath $f) { $players[$w] = [IO.File]::ReadAllLines($f) } }
    $list = @($AssertAggroParts -split ',')
    $result = Test-Aggro -Lines $lines -Players $players -Parts $list
    foreach ($k in $result.Facts.Keys) { "FACT $k`: $($result.Facts[$k])" }
    foreach ($f in $result.Failures) { "FAIL $f" }
    foreach ($f in $result.Invalid) { "INVALID $f" }
    if (!$result.Failures.Count -and !$result.Invalid.Count) {
        $controls = Test-AggroControls -Lines $lines -Players $players -Parts $list
        foreach ($k in $controls.Keys) { "CONTROL $(if ($controls[$k].refused) { 'refused' } else { 'ACCEPTED' }) - $k`: $($controls[$k].why)" }
        if (@($controls.Values | Where-Object { !$_.refused }).Count) { exit 1 }
    }
    exit [int][bool]($result.Failures.Count + $result.Invalid.Count)
}
