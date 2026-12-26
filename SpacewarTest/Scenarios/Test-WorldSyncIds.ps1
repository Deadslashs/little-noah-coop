# v0.5.2-b step 02: offline check of the older hosting mode's enemy IDs and tombstones when the game reuses an enemy object
# under the same handle. NoahCoop\WorldSync.cs cannot run without the game, so this is a transcription of the host's ID
# binding in WorldSync.Tick and of what the guest does with what is sent. The lines it copies are checked to be there still;
# a change to them fails the check until the transcription is brought up to date. It shows what the logic does, not that
# the game ever produces the case.
$ErrorActionPreference = 'Stop'
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\NoahCoop\WorldSync.cs') -Raw
$copied = @(
    'if(d.bDead)',
    'dead.Add(row.Key);',
    'if(!ids.TryGetValue(HandleKey(c.Hdl),out var was) || was!=row.Key){ ids[HandleKey(c.Hdl)]=row.Key;',
    'if(!ids.TryGetValue(HandleKey(actor.Hdl),out var actorId))',
    'if(actor.IsDeath()){dead.Add(actorId);continue;}',
    'foreach(var tombstone in dead)Send(tombstone,null,0);',
    'if(!actors.TryGetValue(id,out var c) || c==null || c.IsDeath())continue;')
$missing = @($copied | Where-Object { !$source.Contains($_) })
if ($missing.Count) { throw "WorldSync.cs no longer has: $($missing -join ' | ')" }

# One tick of one game. $rows: the room's generator records (Key, Handle, Dead). $active: enemies present (Handle, Dead).
function Tick($game, $rows, $active) {
    $byHandle = @{}; foreach ($a in $active) { $byHandle[$a.Handle] = $a }
    foreach ($row in $rows) {
        if ($row.Dead) { $game.dead[$row.Key] = $true; continue }
        if ($byHandle.ContainsKey($row.Handle)) { $game.ids[$row.Handle] = $row.Key }
    }
    $actors = @{}
    foreach ($a in $active) {
        if (!$game.ids.ContainsKey($a.Handle)) { $game.ordinal++; $game.ids[$a.Handle] = "dynamic#$($game.ordinal)" }
        $id = $game.ids[$a.Handle]; $actors[$id] = $a
        if ($a.Dead) { $game.dead[$id] = $true }
    }
    return $actors
}
function Game { @{ ids = @{}; dead = @{}; ordinal = 0 } }
function Enemy([string]$handle, [bool]$dead = $false) { [pscustomobject]@{ Handle = $handle; Dead = $dead } }
function Row([string]$key, [string]$handle, [bool]$dead = $false) { [pscustomobject]@{ Key = $key; Handle = $handle; Dead = $dead } }

# The first enemy lives, dies, and its object comes back as the second under the same handle. The host then repeats its
# tombstones; the guest, bound by the same rules, applies them. Returns the second's ID and whether it lives in the guest's game.
function Run-Reuse([bool]$firstHasRecord, [bool]$secondHasRecord) {
    $hostGame = Game; $guest = Game
    $rows = @(if ($firstHasRecord) { Row 'ge_first' '17.1' })
    foreach ($g in $hostGame, $guest) { [void](Tick $g $rows @(Enemy '17.1')) }
    if ($firstHasRecord) { $rows = @(Row 'ge_first' '17.1' $true) }
    foreach ($g in $hostGame, $guest) { [void](Tick $g $rows @(Enemy '17.1' $true)) }
    $rows = @($rows) + @(if ($secondHasRecord) { Row 'ge_second' '17.1' })
    $second = Enemy '17.1'
    [void](Tick $hostGame $rows @($second))
    $actors = Tick $guest $rows @($second)
    $id = $hostGame.ids['17.1']
    $killed = @($hostGame.dead.Keys | Where-Object { $actors.ContainsKey($_) })
    [pscustomobject]@{ SecondId = $id; SecondLives = !$killed.Count }
}

# Expected: what a second enemy needs is an ID of its own and to stay alive.
$cases = [ordered]@{
    'both from generator records'                  = @($true, $true)
    'first from a record, second spawned by an event' = @($true, $false)
    'both spawned by events'                       = @($false, $false)
    'first spawned by an event, second from a record' = @($false, $true)
}
$faults = 0
foreach ($name in $cases.Keys) {
    $r = Run-Reuse $cases[$name][0] $cases[$name][1]
    if (!$r.SecondLives) { $faults++ }
    "$(if ($r.SecondLives) { 'ok   ' } else { 'FAULT' }) $name`: the second enemy has ID $($r.SecondId), $(if ($r.SecondLives) { 'and lives' } else { "and the first's tombstone ends it in the guest's game" })"
}
if ($faults) { exit 1 }
