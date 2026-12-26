# What one test run did, without reading its logs. Reads only; also works while the run is going.
#   run-report.ps1 [<stamp>] [-Brief] [-All]     no stamp = the newest run; -All lists every check
param([string]$Stamp, [switch]$Brief, [switch]$All)
. "$PSScriptRoot\common.ps1"
$run = Get-Runs | Where-Object { !$Stamp -or $_.Name -like "*$Stamp" } | Select-Object -Last 1
if (!$run) { Write-Output "no run $Stamp in the evidence"; exit 1 }
$name = $run.FullName.Substring((Join-Path $test 'Evidence').Length + 1).Replace('\', '/')
$file = Join-Path $run.FullName 'steps.log'
if (!(Test-Path -LiteralPath $file)) { Write-Output "  $name  no steps.log (stopped before it began, or a note only)"; return }
$lines = @(Get-Content -LiteralPath $file)
$time = { param($l) if ($l -match '^(\d{4}-\d\d-\d\dT[\d:.]+Z)') { [DateTime]::Parse($Matches[1], $null, 'RoundtripKind').ToLocalTime() } }
$first = & $time $lines[0]; $last = & $time ($lines | Where-Object { $_ -match '^\d{4}-' } | Select-Object -Last 1)
$text = { param($l) $l -replace '^\S+Z\s+', '' }
$result = ($lines -match ' RESULT: ' | Select-Object -Last 1) -replace '.*RESULT: ', ''
$going = !$result -and ((Get-Date) - (Get-Item -LiteralPath $file).LastWriteTime).TotalMinutes -lt 6
$pass = @($lines -cmatch 'Z CHECK PASS').Count; $fails = @($lines -cmatch 'Z CHECK FAIL|Z FAILED'); $lost = $lines -match 'LOST RUN' | Select-Object -First 1
$errors = Get-DriverErrors $first $(if ($going) { [datetime]::MaxValue } else { $last.AddSeconds(5) })
$cleanup = $lines -match 'cleanup errors' | Select-Object -Last 1
$clean = if (!$cleanup) { if ($going) { 'not yet' } else { 'NO CLEANUP LINE: check the copies and saves' } } elseif ($cleanup -match 'unchanged: True.*restored.*errors: 0') { 'saves unchanged, plugins restored' } else { "PROBLEM: $(& $text $cleanup)" }
$verdict = if ($going) { 'RUNNING' } elseif ($lost) { 'LOST (graphics driver: neither pass nor fail)' } elseif ($result) { $result } else { 'NO RESULT (cut off)' }
if (!$going -and !$lost -and $errors -and $verdict -ne 'VERIFIED') { $verdict += ' with a graphics driver error during it: probably lost, see which came first' }
# Someone may have left a note beside the logs: it overrules what the script said of itself
$notes = @(Get-ChildItem -LiteralPath $run.FullName -File | Where-Object { $_.Name -match '^(not-evidence|notes?|lost-run|readme|invalid)\b.*\.(txt|md)$' })
if ($notes.Name -match '^(not-evidence|invalid)') { $verdict = "NOT EVIDENCE, by the note in its folder (the script said $verdict)" }
elseif ($notes.Name -match '^lost-run' -and !$lost) { $verdict = 'LOST, by the note in its folder (neither pass nor fail)' }
# Offline checkers leave their verdict beside the logs (assert-aggro.txt from Assert-Aggro.ps1). It counts only while the checker is unchanged
$checks = @(foreach ($c in Get-ChildItem -LiteralPath $run.FullName -Filter 'assert-*.txt') {
    $says = @(Get-Content -LiteralPath $c.FullName | Where-Object { $_ -match '^\W*(RESULT|VERDICT|PASS|FAIL|REFUSED|VERIFIED)' } | Select-Object -Last 1)
    $by = Get-Item (Join-Path $test "Scenarios\$($c.BaseName).ps1") -ErrorAction SilentlyContinue
    "$($c.Name) $($c.LastWriteTime.ToString('HH:mm')): $(if ($says) { $says[0] -replace '^(.{160}).*', '$1...' } else { $said = @(Get-Content -LiteralPath $c.FullName); "$(@($said -match '^FACT').Count) facts found, $(@($said -match '^CONTROL refused').Count) altered copies refused; it is the real proof of this run, read it" })$(if ($by -and $by.LastWriteTime -gt $c.LastWriteTime) { "; $($c.BaseName).ps1 was changed at $($by.LastWriteTime.ToString('HH:mm')), run it again (no game needed)" })"
})
# Exceptions in the games' and server's own logs: a script can report VERIFIED over thousands of them
$thrown = @(foreach ($l in Get-ChildItem -LiteralPath $run.FullName -Filter *.log | Where-Object { $_.Length -and $_.Name -notmatch '^(steps|combat-|gpu)' }) {
    $n = 0; $one = ''; foreach ($x in [IO.File]::ReadLines($l.FullName)) { if ($x.Contains('Exception:') -and !$x.StartsWith('System.'))   # an IL2CPP error repeats its text on a line of its own
            { if (!$n++) { $one = $x.Trim() } } }
    if ($n) { [pscustomobject]@{ Log = $l.Name; Count = $n; First = $one -replace '^(.{170}).*', '$1...' } }
})
$sum = ($thrown | Measure-Object Count -Sum).Sum
if ($Brief) { "  $name  $($first.ToString('HH:mm'))-$($last.ToString('HH:mm'))  $verdict  $pass passed, $($fails.Count) failed$(if ($errors -and !$lost) { ", $($errors.Count) driver errors during it" })$(if ($clean -notmatch '^(saves|not yet)') { "  $clean" })$(if ($sum) { ", $sum exceptions in $($thrown.Log -join ', ')" })$(foreach ($c in $checks) { "`n      checked by $c" })"; return }
"$name"
"  $($first.ToString('yyyy-MM-dd HH:mm:ss')) to $($last.ToString('HH:mm:ss')) local, $([math]::Round(($last - $first).TotalMinutes, 1)) min; $(& $text $lines[0])"
$json = Join-Path $run.FullName 'summary.json'
if (Test-Path -LiteralPath $json) { try { $s = Get-Content -Raw -LiteralPath $json | ConvertFrom-Json; if ($s.build) { "  builds: $(($s.build.PSObject.Properties | ForEach-Object { "$($_.Name) $($_.Value)" }) -join ', ')" } } catch { '  summary.json does not parse' } }
"  verdict: $verdict; $pass checks passed, $($fails.Count) failed; cleanup: $clean"
foreach ($c in $checks) { "  checked by $c" }
foreach ($x in $thrown) { "  $($x.Count) exceptions in $($x.Log): $($x.First)" }
foreach ($n in $notes) { "  note $($n.Name): $(((Get-Content -Raw -LiteralPath $n.FullName) -replace '\s+', ' ') -replace '^(.{500}).*', '$1...')" }
foreach ($e in $errors) { "  driver error $($e.Id) at $($e.TimeCreated.ToString('HH:mm:ss'))" }
foreach ($f in $fails) { "  $((& $text $f) -replace '^(.{400}).*', '$1...')" }
$found = @($lines -match ' FINDING'); if ($found) { "  findings (observed, not judged): $($found.Count)"; $found | Select-Object -First 12 | ForEach-Object { "    $((& $text $_) -replace '^(.{260}).*', '$1...')" } }
if ($All) { $lines -match 'CHECK PASS' | ForEach-Object { "  $((& $text $_) -replace '^(.{260}).*', '$1...')" } }
if ($going) { "  now: $((& $text $lines[-1]) -replace '^(.{260}).*', '$1...')" }
"  folder: $($run.FullName.Substring($root.Length + 1)) ($(@(Get-ChildItem $run.FullName -File).Count) files)"
'  VERIFIED means the script''s own checks passed. What they prove is a separate question: references/evidence.md'
