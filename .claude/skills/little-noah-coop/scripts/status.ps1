# Everything a session needs to know before it acts, in one look. Reads only.
#   status.ps1 [-Runs 5] [-Online]      -Online also compares the live roadmap with the local copy
param([int]$Runs = 5, [switch]$Online)
. "$PSScriptRoot\common.ps1"
$here = $PSScriptRoot
$slow = @(
    Start-ThreadJob { . "$using:here\common.ps1"; $b = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime; [pscustomobject]@{ Boot = $b; Errors = @(Get-DriverErrors $b | ForEach-Object { "$($_.Id) at $($_.TimeCreated.ToString('HH:mm:ss'))" }) } }
    Start-ThreadJob { nvidia-smi --query-gpu=driver_version,utilization.gpu,memory.free --format=csv,noheader 2>$null }
    Start-ThreadJob { . "$using:here\common.ps1"; Get-TestScripts }
    Start-ThreadJob { Set-Location $using:root; git status --short --branch }
    Start-ThreadJob { if ($using:Online) { try { [BitConverter]::ToString([Security.Cryptography.SHA256]::HashData((Invoke-WebRequest "$($using:liveUrl)?r=$(Get-Random)" -TimeoutSec 20).RawContentStream.ToArray())).Replace('-', '').Substring(0, 12) } catch { "unreachable ($($_.Exception.Message))" } } }
)
$pc, $gpu, $scripts, $git, $live = $slow | ForEach-Object { , @($_ | Receive-Job -Wait -AutoRemoveJob) }
$games = Get-Games
"TIME     $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') local; evidence stamps are UTC ($([DateTime]::UtcNow.ToString('HH:mm')) now)"
"GPU      $($gpu -join ' | '); PC started $($pc[0].Boot.ToString('MM-dd HH:mm')); driver errors since: $(if ($pc[0].Errors) { "$($pc[0].Errors.Count), last $($pc[0].Errors[-1])" } else { 'none' })"
if ($scripts -or $games) {
    "RUNNING  $(@($games | Where-Object Name -eq LittleNoah).Count) games, $(@($games | Where-Object Name -ne LittleNoah).Count) launchers. The game copies are in use: do not start a run, build into launcher-tests or touch Dual\"
    foreach ($s in $scripts) { "         pid $($s.Id) since $($s.Started.ToString('HH:mm:ss')): $($s.What)" }
    if (!$scripts) { '         no test script owns them: a leftover, or opened by the user. Find out before closing anything' }
} else { 'RUNNING  nothing at this second (another session can start a run at any time: look again before you act on this or tell the user)' }
$known = Get-Known
$wrong = foreach ($f in 'NoahCoop.dll', 'NoahTestDriver.dll') { foreach ($c in Get-Copies $f) { if ($c.Hash -ne $known.$f) { "$($c.Copy) $f $($c.Hash)" } } }
"COPIES   $(if (!$wrong) { 'original plugins in all three' } elseif ($scripts) { 'test builds in place (normal during a run)' } else { "NOT RESTORED: $($wrong -join '; '). Restore before any run, or the next run backs up the wrong files" })"
$src = { param($dir) (Get-ChildItem (Join-Path $root $dir) -Filter *.cs | Sort-Object LastWriteTime | Select-Object -Last 1).LastWriteTime }
$b = foreach ($p in @(@('NoahCoop.dll', 'NoahCoop'), @('NoahTestDriver.dll', 'SpacewarTest\GameDriver'))) {
    $f = Join-Path $built $p[0]; "$($p[0]) $(Hash12 $f)$(if ((Test-Path $f) -and (& $src $p[1]) -gt (Get-Item $f).LastWriteTime) { ' (sources are newer)' })" }
"BUILT    $($b -join '; ')"
"GIT      $($git[0]); $(@($git | Select-Object -Skip 1).Count) uncommitted"
$git | Select-Object -Skip 1 | Group-Object { ($_ -replace '/\d{8}-\d{6}/$', '/<runs>') } | ForEach-Object { "         $($_.Name)$(if ($_.Count -gt 1) { " x$($_.Count)" })" }
"SAVES    personal saves last changed $((Get-ChildItem "$env:USERPROFILE\AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise" -Filter *.sav -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1).LastWriteTime.ToString('yyyy-MM-dd HH:mm')) (tests must never move this)"
if ($Online) { $l = Hash12 $localPage; "ROADMAP  live $($live[0]), local copy $l$(if ($live[0] -eq $l) { ': same' } else { ': DIFFERENT, the live page counts' })" }
$all = Get-Runs
$today = @($all | Where-Object { [DateTime]::SpecifyKind([DateTime]::ParseExact($_.Name, 'yyyyMMdd-HHmmss', $null), 'Utc').ToLocalTime().Date -eq (Get-Date).Date })
$bad = @(Get-DriverErrors (Get-Date).Date | ForEach-Object { $_.TimeCreated })
$hit = { param($run)   # a driver error between its first and last line, and no VERIFIED: older scripts did not call that LOST
    $f = Get-Item (Join-Path $run.FullName 'steps.log') -ErrorAction SilentlyContinue; if (!$f -or !$bad) { return $false }
    $from = [DateTime]::SpecifyKind([DateTime]::ParseExact($run.Name, 'yyyyMMdd-HHmmss', $null), 'Utc').ToLocalTime()
    @($bad | Where-Object { $_ -ge $from -and $_ -le $f.LastWriteTime }).Count -and !(Select-String -LiteralPath $f.FullName -Pattern 'RESULT: VERIFIED' -Quiet) }
$lost = @($today | Where-Object { Select-String -Path "$($_.FullName)\*.log", "$($_.FullName)\*.json", "$($_.FullName)\*.txt" -Pattern 'LOST RUN' -SimpleMatch -Quiet -ErrorAction SilentlyContinue })
$maybe = @($today | Where-Object { $_ -notin $lost -and (& $hit $_) })
"TODAY    $($today.Count) runs with an evidence folder, $($lost.Count) lost to the graphics driver$(if ($lost) { " ($($lost.Name.ForEach({ $_.Substring(9) }) -join ', '))" })$(if ($maybe) { "; $($maybe.Count) more failed with a driver error during them ($($maybe.Name.ForEach({ $_.Substring(9) }) -join ', '))" })"
"LAST RUNS (oldest first; run-report.ps1 <stamp> for one)"
foreach ($r in ($all | Select-Object -Last $Runs)) { & "$PSScriptRoot\run-report.ps1" $r.Name -Brief }
