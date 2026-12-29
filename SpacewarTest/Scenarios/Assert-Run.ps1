# A Sandbox run passes only if every requested case and part left its own result. No parameters: it is dot-sourced.
$global:NoahRunKnown = [ordered]@{ a = @(); b = @(); c = @(); d = @(); e = @('own', 'native', 'assign', 'attract', 'noah'); f = @('supply', 'coins', 'door', 'switch'); g = @('waves1', 'waves2', 'fliers', 'mhprobe', 'switch1', 'switch2', 'solo'); h = @(); i = @('fight', 'forge'); j = @('strike', 'status', 'heal', 'lethal', 'solo'); k = @('near', 'moving', 'pull', 'chase', 'attacks', 'gone'); l = @('steam', 'drop-p2', 'drop-p1'); m = @('personal', 'shared', 'unknown', 'failsave', 'solo-depart'); n = @('interrupt', 'noflinch', 'invul', 'stun', 'hurt'); o = @('waves-p1', 'oob-p2', 'doorguard', 'mh') }

# What was asked for: a case letter each, e, f and g by their parts. $null parts means all. Problems are failures.
function Get-NoahRunRequest([string]$letters, [string]$aggro, [string]$trigger, [string]$spawn, [string]$hit, [string]$dmg, [string]$targets, [string]$disc, [string]$pause, [string]$react, [string]$clear) {
    $items = [Collections.Generic.List[string]]::new(); $problems = [Collections.Generic.List[string]]::new()
    foreach ($c in [string[]][char[]]$letters) {
        if (!$global:NoahRunKnown.Contains($c)) { $problems.Add("run: unknown case '$c'"); continue }
        $known = $global:NoahRunKnown[$c]
        if (!$known.Count) { $items.Add($c); continue }
        $asked = if ($c -ceq 'e') { $aggro } elseif ($c -ceq 'g') { $spawn } elseif ($c -ceq 'i') { $hit } elseif ($c -ceq 'j') { $dmg } elseif ($c -ceq 'k') { $targets } elseif ($c -ceq 'l') { $disc } elseif ($c -ceq 'm') { $pause } elseif ($c -ceq 'n') { $react } elseif ($c -ceq 'o') { $clear } else { $trigger }
        $parts = @(if ($asked) { $asked -split ',' | Where-Object { $_ } } else { $known })
        if (!$parts.Count) { $problems.Add("run: case $c has an empty list of parts") }
        foreach ($p in $parts) { if ($known -cnotcontains $p) { $problems.Add("run: case $c has no part '$p'") } else { $items.Add("$($c):$p") } }
    }
    if (!$items.Count) { $problems.Add('run: nothing was requested') }
    # Case e leaves both games making their own enemies, in a room where the server lists ones they have no record of.
    if ($letters -cmatch 'e' -and $letters -cmatch '[cdfgh]') { $problems.Add('run: case e runs on its own since step 04, not with c, d, f or g') }
    [pscustomobject]@{ Items = @($items); Problems = @($problems) }
}
function Test-NoahRunCompletion($request, [string[]]$completed) {
    @($request.Problems) + @($request.Items | Where-Object { $completed -cnotcontains $_ } | ForEach-Object { "run: $_ was requested and left no result" })
}
# Offline: a complete run passes; one part missing, an unknown part, an unknown case and an empty list are refused.
function Test-NoahRunControls {
    $all = Get-NoahRunRequest 'be' 'attract,noah' ''
    [ordered]@{
        'a complete run passes' = !@(Test-NoahRunCompletion $all @('b', 'e:attract', 'e:noah')).Count
        'one part missing' = "$(Test-NoahRunCompletion $all @('b', 'e:attract'))" -eq 'run: e:noah was requested and left no result'
        'nothing completed' = @(Test-NoahRunCompletion $all @()).Count -eq 3
        'an unknown part' = "$(Test-NoahRunCompletion (Get-NoahRunRequest 'e' 'attract noah' '') @())" -match "no part 'attract noah'"
        'an unknown case' = "$(Test-NoahRunCompletion (Get-NoahRunRequest 'z' '' '') @())" -match "unknown case 'z'"
        'an empty list of cases' = "$(Test-NoahRunCompletion (Get-NoahRunRequest '' '' '') @())" -match 'nothing was requested'
        'case e with another that needs the server''s enemies' = !@('ce', 'de', 'ef', 'eg' | Where-Object { "$((Get-NoahRunRequest $_ 'noah' '').Problems)" -notmatch 'runs on its own' }).Count
        'case e alone' = !(Get-NoahRunRequest 'e' 'noah' '').Problems.Count
        'an empty list of parts' = "$(Test-NoahRunCompletion (Get-NoahRunRequest 'f' '' ',') @())" -match 'empty list of parts'
    }
}
