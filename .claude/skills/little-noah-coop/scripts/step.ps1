# One roadmap step with everything it refers to: its card, the S and D rules in full, the neighbours, and where its test notes are.
#   step.ps1 [-Milestone 0.5.2] [-Step 3]        no arguments = the first unfinished step of the current milestone
param([string]$Milestone, [int]$Step)
. "$PSScriptRoot\common.ps1"
try { $page = (Invoke-WebRequest "$($liveUrl)?r=$(Get-Random)" -TimeoutSec 20).Content; 'source: live roadmap' }
catch { $page = Get-Content -Raw -LiteralPath $localPage; "source: LOCAL COPY, unverified (live page unreachable: $($_.Exception.Message))" }
$cards = @(Get-Cards $page | Where-Object { if ($_.Bad) { Write-Warning $_.Title }; !$_.Bad })
if (!$cards) { 'no step cards found: the page layout has changed, read it directly'; exit 1 }
if (!$Milestone) { $Milestone = ($cards | Where-Object Done -lt 100 | Select-Object -First 1).M } ; $Milestone = $Milestone -replace '^v|-b$', ''
$mine = @($cards | Where-Object M -eq $Milestone)
$c = if ($Step) { $mine | Where-Object N -eq $Step } else { $mine | Where-Object Done -lt 100 | Select-Object -First 1 }
if (!$c) { "no step $Step in $Milestone. Steps with cards: $(($cards | Group-Object M | ForEach-Object { "$($_.Name) (1-$($_.Count))" }) -join ', ')"; exit 1 }
"v$($c.M)-b step $($c.N): $($c.Title)  [$($c.Done) %]"; "  $($c.Card.p)"
if ($c.Card.l) { '  To do:'; $c.Card.l | ForEach-Object { "  - $_" } }
if ($c.Card.c[1]) { '  Done:'; $c.Card.c[1] | ForEach-Object { "  - $_" } }
'Neighbours:'; $mine | Where-Object { [math]::Abs($_.N - $c.N) -le 2 -and $_.N -ne $c.N } | ForEach-Object { "  $($_.N). $($_.Title) [$($_.Done) %]" }
$ids = foreach ($d in $c.Card.d) { if ($d -match '^([SD])(\d+)–(\d+)$') { $k = $Matches[1]; $w = $Matches[2].Length; [int]$Matches[2]..[int]$Matches[3] | ForEach-Object { "$k$("$_".PadLeft($w, '0'))" } } else { $d } }
$design = Get-Content -LiteralPath (Join-Path $root 'docs\PERSISTENT-SESSION.md')
'Rules it names:'
foreach ($id in $ids) {
    $t = if ($id -match '^S') { [regex]::Match($page, "(?s)<dt id=`"$id`">(.*?)</dd>").Groups[1].Value } else { $design -match "^\| $id \|" | Select-Object -First 1 }
    $t = [Net.WebUtility]::HtmlDecode((($t -replace '<span class="scope">', ' [' -replace '</span>', ']' -replace '</dt><dd>', ': ') -replace '<[^>]+>', '')).Trim('| ')
    "  $(if ($t) { $t } else { "${id}: not found on the page or in docs\PERSISTENT-SESSION.md" })"
}
$notes = Select-String -LiteralPath (Join-Path $root 'docs\TESTING.md') -Pattern "^#+ .*v$([regex]::Escape($c.M))-b step 0?$($c.N)\b"
"Test notes: $(if ($notes) { ($notes | ForEach-Object { "docs\TESTING.md:$($_.LineNumber)" }) -join ', ' } else { 'none yet in docs\TESTING.md' })"
