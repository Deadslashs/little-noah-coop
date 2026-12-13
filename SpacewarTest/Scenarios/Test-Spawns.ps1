# Bots clear rooms while the script compares both games: live enemies per room and chests, pictures on any difference.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
param([switch]$NoLaunch,[int]$Seconds=150)
. "$PSScriptRoot\Common.ps1"
$d=Results spawns
if(!$NoLaunch){ Launch }; Check
if(!$NoLaunch){ Cmd Host 'seq 1 0 1400; 0 0 400'; [Threading.Thread]::Sleep(6000); Cmd Host $close; [Threading.Thread]::Sleep(8000); Cmd Guest $close }; Check
Cmd Host "clear $Seconds"; Cmd Guest "clear $Seconds assist"
$t0=Get-Date; $k=0; $shot=@{}; $same=0; $diff=0; $chestSame=0; $chestDiff=0
while(((Get-Date)-$t0).TotalSeconds -lt $Seconds){
  Check; [Threading.Thread]::Sleep(2500); $k++
  $n=@{}; $rm=@{}
  foreach($r in 'Host','Guest'){ $rm[$r]=Room $r; $e=@(Ask $r enemies enemies 700); $n[$r]=@($e | ? { $_ -match 'death=False' -and $_ -match 'active=True' }).Count }
  Log "Host[$($rm.Host)] alive=$($n.Host)  ||  Guest[$($rm.Guest)] alive=$($n.Guest)"
  if($n.Host -gt 0 -and $k % 2 -eq 0){ Cmd Host pull }
  if($rm.Host -eq $rm.Guest){
    if($n.Host -eq $n.Guest){ $same++ } else { $diff++
      $key="$($rm.Host)-$($n.Host)-$($n.Guest)"
      if(!$shot[$key]){ $shot[$key]=1; Pair "$d\diff-$k.jpg" "alive host=$($n.Host) guest=$($n.Guest)"
        foreach($r in 'Host','Guest'){ Log "  $r enemies:"; Ask $r enemies enemies 900 | Select -First 10 | % { "     $_".Substring(0,[Math]::Min(200,"     $_".Length)) } } } }
  }
  if($rm.Host -eq $rm.Guest -and $k % 2 -eq 1){ $ch=@{}; foreach($r in 'Host','Guest'){ $ch[$r]=@(Ask $r items items 900 | ? { $_ -match 'Tresure' -and $_ -match 'active=True' } | % { ($_ -split ' ')[0] } | Sort-Object) -join ',' }; Log "  chests host=[$($ch.Host)] guest=[$($ch.Guest)]"; if($ch.Host -ne $ch.Guest){ $chestDiff++; Pair "$d\chestdiff-$k.jpg" "chests differ" } else { $chestSame++ } }
  if($k % 4 -eq 1){ Pair ("$d\tick-{0:d3}.jpg" -f $k) "tick $k" }
}
Log "chest checks: same=$chestSame different=$chestDiff"; Log "ticks in the same room: counts equal=$same, different=$diff"
foreach($r in 'Host','Guest'){ Log "$r spawn lines:"; ModLog $r | ? { $_ -match "\[spawn\] Partner|\[loot\] (Removed|Added)" } | Select -Last 20 }
Log "exceptions: host=$(@(ModLog Host | ? { $_ -match 'Exception|\[Error' }).Count) guest=$(@(ModLog Guest | ? { $_ -match 'Exception|\[Error' }).Count)"
