# A Sandbox run passes only if every requested case and part left its own result. No parameters: it is dot-sourced.
$global:NoahRunKnown = [ordered]@{ a = @(); b = @(); c = @(); d = @(); e = @('own', 'native', 'assign', 'attract', 'noah'); f = @('supply', 'coins', 'door', 'switch') }

# What was asked for: a case letter each, e and f by their parts. $null parts means all. Problems are failures.
function Get-NoahRunRequest([string]$letters, [string]$aggro, [string]$trigger) {
    $items = [Collections.Generic.List[string]]::new(); $problems = [Collections.Generic.List[string]]::new()
    foreach ($c in [string[]][char[]]$letters) {
        if (!$global:NoahRunKnown.Contains($c)) { $problems.Add("run: unknown case '$c'"); continue }
        $known = $global:NoahRunKnown[$c]
        if (!$known.Count) { $items.Add($c); continue }
        $asked = if ($c -ceq 'e') { $aggro } else { $trigger }
        $parts = @(if ($asked) { $asked -split ',' | Where-Object { $_ } } else { $known })
        if (!$parts.Count) { $problems.Add("run: case $c has an empty list of parts") }
        foreach ($p in $parts) { if ($known -cnotcontains $p) { $problems.Add("run: case $c has no part '$p'") } else { $items.Add("$($c):$p") } }
    }
    if (!$items.Count) { $problems.Add('run: nothing was requested') }
    [pscustomobject]@{ Items = @($items); Problems = @($problems) }
}
function Test-NoahRunCompletion($request, [string[]]$completed) {
    @($request.Problems) + @($request.Items | Where-Object { $completed -cnotcontains $_ } | ForEach-Object { "run: $_ was requested and left no result" })
}
# Offline: a complete run passes; one part missing, an unknown part, an unknown case and an empty list are refused.
function Test-NoahRunControls {
    $all = Get-NoahRunRequest 'ce' 'attract,noah' ''
    [ordered]@{
        'a complete run passes' = !@(Test-NoahRunCompletion $all @('c', 'e:attract', 'e:noah')).Count
        'one part missing' = "$(Test-NoahRunCompletion $all @('c', 'e:attract'))" -eq 'run: e:noah was requested and left no result'
        'nothing completed' = @(Test-NoahRunCompletion $all @()).Count -eq 3
        'an unknown part' = "$(Test-NoahRunCompletion (Get-NoahRunRequest 'e' 'attract noah' '') @())" -match "no part 'attract noah'"
        'an unknown case' = "$(Test-NoahRunCompletion (Get-NoahRunRequest 'g' '' '') @())" -match "unknown case 'g'"
        'an empty list of cases' = "$(Test-NoahRunCompletion (Get-NoahRunRequest '' '' '') @())" -match 'nothing was requested'
        'an empty list of parts' = "$(Test-NoahRunCompletion (Get-NoahRunRequest 'f' '' ',') @())" -match 'empty list of parts'
    }
}
