# The published roadmap: compare, check an edit, confirm it is live. Commits and pushes stay ordinary git commands.
#   roadmap.ps1            compares the live page, the roadmap repo and the local copy (fetches the repo into SpacewarTest\runs\roadmap-repo)
#   roadmap.ps1 -Check     after editing index.html there: every script and step card parses; lists the cards that changed
#   roadmap.ps1 -Verify    after the push: waits for the live page to equal the commit, then refreshes the local copy and compares it
param([switch]$Check, [switch]$Verify)
. "$PSScriptRoot\common.ps1"
$repo = Join-Path $test 'runs\roadmap-repo'
if (!(Test-Path (Join-Path $repo '.git'))) { git clone -q -c core.autocrlf=false https://github.com/Deadslashs/little-noah-coop-roadmap.git $repo; if ($LASTEXITCODE) { exit 1 } }
$sha = { param([byte[]]$b) [BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($b)).Replace('-', '') }
function Get-Committed([string]$rev) { $f = New-TemporaryFile; cmd /c "git -C `"$repo`" cat-file blob $($rev):index.html > `"$f`""; $b = [IO.File]::ReadAllBytes($f); Remove-Item $f; , $b }
function Get-Live { , (Invoke-WebRequest "$($liveUrl)?r=$(Get-Random)" -TimeoutSec 20).RawContentStream.ToArray() }
function Get-Table([string]$text) { $o = [ordered]@{}; foreach ($c in Get-Cards $text) { if ($c.Bad) { "CARD $($c.Title)" | Out-Host; $script:bad = $true } else { $o["v$($c.M)-b $('{0:00}' -f $c.N) $($c.Title)"] = @{ Percent = $c.Done; Line = $c.Line } } }; $o }
$dirty = git -C $repo status --short
if ($Check) {
    $script:bad = $false
    $file = Join-Path $repo 'index.html'; $new = [IO.File]::ReadAllText($file)
    $js = 'const h=require("fs").readFileSync(process.argv[1],"utf8");let n=0;for(const m of h.matchAll(/<script(?![^>]*src)[^>]*>([\s\S]*?)<\/script>/g)){new Function(m[1]);n++}console.log("scripts parse: "+n)'
    node -e $js $file; if ($LASTEXITCODE) { $script:bad = $true }
    $a = Get-Table ([Text.Encoding]::UTF8.GetString((Get-Committed 'HEAD'))); $b = Get-Table $new
    $changed = @($b.Keys | Where-Object { !$a.Contains($_) -or $a[$_].Line -ne $b[$_].Line }); $gone = @($a.Keys | Where-Object { !$b.Contains($_) })
    foreach ($k in $changed) { "changed: $k  $(if ($a.Contains($k)) { "$($a[$k].Percent) %" } else { 'new' }) -> $($b[$k].Percent) %" }
    foreach ($k in $gone) { "GONE or renamed: $k (a plan change needs the user's approval)" }
    git -C $repo diff --stat
    if ($script:bad) { 'NOT READY'; exit 1 }; "ready: $($changed.Count) cards changed, $($b.Count) cards parse"; exit 0
}
if ($Verify) {
    git -C $repo fetch -q; if ($dirty) { "uncommitted edits in the roadmap repo: $dirty"; exit 1 }
    if ((git -C $repo rev-parse HEAD) -ne (git -C $repo rev-parse '@{u}')) { 'the commit is not pushed, or the repo is behind'; exit 1 }
    $want = & $sha (Get-Committed 'HEAD')
    foreach ($i in 1..24) {
        $bytes = Get-Live
        if ((& $sha $bytes) -eq $want) { [IO.File]::WriteAllBytes($localPage, $bytes); "live equals commit $(git -C $repo rev-parse --short HEAD) ($($want.Substring(0, 12))); local copy refreshed, $(if ((Get-FileHash $localPage).Hash -eq $want) { 'same bytes' } else { 'BUT IT DIFFERS' })"; exit 0 }
        Start-Sleep 5
    }
    "NOT LIVE after 2 minutes: live $((& $sha $bytes).Substring(0, 12)), commit $($want.Substring(0, 12)). Run -Verify again; do not report it as published"; exit 1
}
git -C $repo fetch -q; if (!$dirty) { git -C $repo merge -q --ff-only '@{u}' }
$live = (& $sha (Get-Live)).Substring(0, 12); $head = (& $sha (Get-Committed 'HEAD')).Substring(0, 12); $copy = Hash12 $localPage
"live $live, repo HEAD $head ($(git -C $repo log -1 --format='%h %s')), local copy $copy"
if ($dirty) { "uncommitted edits in the roadmap repo, keep them for review: $dirty" }
if ($live -eq $head -and $head -eq $copy) { 'all three are the same' } else { 'THEY DIFFER: reconcile before editing; the live page counts and unpublished work is kept' }
"edit: SpacewarTest\runs\roadmap-repo\index.html"
