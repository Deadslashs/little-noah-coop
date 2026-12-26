# Bots clear rooms while the script compares both games: live enemies per room and chests, pictures on any difference.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
# -Records <folder> -Sample <id> compares the server's list with both players' offline (v0.5.2-b step 02), from the three
# combat-census-<process>.log records of a run; -Controls alters that sample and requires every fault to be caught. One
# sample cannot show that it was fresh: -Label <entry, allclear, ...> judges all samples of that label in order, as the run did.
# -Out <file> keeps every single result.
param([switch]$NoLaunch,[int]$Seconds=150,[switch]$ReplicationOnly,[switch]$ExpectClear,[string]$Records,[string]$Sample,[string]$Label,[string]$Out,[switch]$Controls)
if($Records){
  $ErrorActionPreference='Stop'
  . "$PSScriptRoot\EnemyReplication.ps1"
  $three=[ordered]@{}; foreach($w in 'server','P1','P2'){ $three[$w]=@(Get-Content -LiteralPath (Join-Path $Records "combat-census-$w.log")) }
  $expect=if($ExpectClear){'Clear'}else{'Living'}
  function Keep($v){ $j=$v | ConvertTo-Json -Depth 6; if($Out){ [IO.File]::WriteAllText($Out,$j+"`n") }; $j }
  if($Label){
    $file=Join-Path $Records 'lists.json'; $asked=if(Test-Path -LiteralPath $file){ (Get-Content -Raw -LiteralPath $file | ConvertFrom-Json).asked }
    $r=Resolve-RecordedComparison $three $Label $expect $asked; Keep $r
    if($r.Verdict -ne 'Match'){ throw "The three lists: $($r.Verdict)." }
    return
  }
  if($Controls){ $c=if($ExpectClear){ Test-EnemyClearControls $three $Sample }else{ Test-EnemyThreeControls $three $Sample $expect }; Keep $c; if(@($c.Values | Where-Object { !$_.passed }).Count){ throw 'A control was not caught.' }; return }
  $r=Compare-EnemyThree -Records $three -Sample $Sample -Expect $expect
  Keep $r
  if($r.Verdict -ne 'Match'){ throw "The three lists: $($r.Verdict)." }
  return
}
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\EnemyReplication.ps1"
if($ReplicationOnly -or $ExpectClear){
  $ErrorActionPreference='Stop'
  # Observe a controlled encounter without starting bots or replacing the prototype.
  $a=@(Ask Host enemies enemies 700)
  $b=@(Ask Guest enemies enemies 700)
  $pair=Compare-EnemyReplication $a $b
  [pscustomobject]@{HostRows=$a; GuestRows=$b; Comparison=$pair} | ConvertTo-Json -Depth 6
  if(!$pair.Complete -or $pair.Issues.Count){ throw 'Replication snapshot failed. Review the reports and repeat after settling.' }
  if($ExpectClear -and $pair.Counts.Host){ throw 'Expected a cleared encounter.' }
  if(!$ExpectClear -and !$pair.Counts.Host){ throw 'No live enemies to verify.' }
  return
}
$d=Results spawns
if(!$NoLaunch){ Launch }; Check
if(!$NoLaunch){ Cmd Host 'seq 1 0 1400; 0 0 400'; [Threading.Thread]::Sleep(6000); Cmd Host $close; [Threading.Thread]::Sleep(8000); Cmd Guest $close }; Check
Cmd Host "clear $Seconds"; Cmd Guest "clear $Seconds assist"
$t0=Get-Date; $k=0; $shot=@{}; $same=0; $diff=0; $chestSame=0; $chestDiff=0
while(((Get-Date)-$t0).TotalSeconds -lt $Seconds){
  Check; [Threading.Thread]::Sleep(2500); $k++
  $reports=@{}; $rm=@{}
  foreach($r in 'Host','Guest'){ $rm[$r]=Room $r; $reports[$r]=@(Ask $r enemies enemies 700) }
  $pair=Compare-EnemyReplication $reports.Host $reports.Guest
  $n=$pair.Counts
  Log "Host[$($rm.Host)] alive=$($n.Host)  ||  Guest[$($rm.Guest)] alive=$($n.Guest)"
  if($n.Host -gt 0 -and $k % 2 -eq 0){ Cmd Host pull }
  if($rm.Host -eq $rm.Guest){
    if(!$pair.Issues.Count){ $same++ } else { $diff++
      Log "Replication: $($pair.Issues -join '; ')"
      $key="$($rm.Host)-$($n.Host)-$($n.Guest)"
      if(!$shot[$key]){ $shot[$key]=1; Pair "$d\diff-$k.jpg" "alive host=$($n.Host) guest=$($n.Guest)"
        foreach($r in 'Host','Guest'){ Log "  $r enemies:"; $reports[$r] } } }
  }
  if($rm.Host -eq $rm.Guest -and $k % 2 -eq 1){ $ch=@{}; foreach($r in 'Host','Guest'){ $ch[$r]=@(Ask $r items items 900 | ? { $_ -match 'Tresure' -and $_ -match 'active=True' } | % { ($_ -split ' ')[0] } | Sort-Object) -join ',' }; Log "  chests host=[$($ch.Host)] guest=[$($ch.Guest)]"; if($ch.Host -ne $ch.Guest){ $chestDiff++; Pair "$d\chestdiff-$k.jpg" "chests differ" } else { $chestSame++ } }
  if($k % 4 -eq 1){ Pair ("$d\tick-{0:d3}.jpg" -f $k) "tick $k" }
}
Log "chest checks: same=$chestSame different=$chestDiff"; Log "same-room replication snapshots: matched=$same, flagged=$diff"
foreach($r in 'Host','Guest'){ Log "$r spawn lines:"; ModLog $r | ? { $_ -match "\[spawn\] Partner|\[loot\] (Removed|Added)" } | Select -Last 20 }
Log "exceptions: host=$(@(ModLog Host | ? { $_ -match 'Exception|\[Error' }).Count) guest=$(@(ModLog Guest | ? { $_ -match 'Exception|\[Error' }).Count)"
