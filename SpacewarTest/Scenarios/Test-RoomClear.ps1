# Bots clear the first room; checks both games agree on when the room is cleared and on its chest.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
param([switch]$NoLaunch,[int]$Seconds=90)
. "$PSScriptRoot\Common.ps1"
$d=Results clearroom
if(!$NoLaunch){ Launch }; Check
if(!$NoLaunch){ Cmd Host 'seq 1 0 1400; 0 0 400'; [Threading.Thread]::Sleep(6000); Cmd Host $close; [Threading.Thread]::Sleep(8000); Cmd Guest $close }; Check
Cmd Host "clear $Seconds"; Cmd Guest "clear $Seconds assist"
$t0=Get-Date; $k=0; $shot=@{}
while(((Get-Date)-$t0).TotalSeconds -lt $Seconds){
  Check; [Threading.Thread]::Sleep(3000); $k++
  $row=foreach($r in 'Host','Guest'){ $cl=@(Ask $r cleared cleared 700)[0]; $e=@(Ask $r enemies enemies 700); $alive=@($e | ? { $_ -match 'death=False' -and $_ -match 'active=True' }).Count; "$r[$(Room $r)] $cl alive=$alive" }
  Log ($row -join '  ||  ')
  if($row[0] -match 'alive=[1-9]' -and $k % 2 -eq 0){ Cmd Host pull }
  if($k % 3 -eq 1){ Pair ("$d\tick-{0:d3}.jpg" -f $k) "tick $k" }
  $hc=$row[0] -match 'clear=True'; $gc=$row[1] -match 'clear=True'
  if($hc -ne $gc){ $key="$(Room Host)-$hc-$gc"; if(!$shot[$key]){ $shot[$key]=1; Pair "$d\mismatch-$k.jpg" "cleared host=$hc guest=$gc"; foreach($r in 'Host','Guest'){ Log "  $r enemies:"; Ask $r enemies enemies 900 | Select -First 8 | % { "     $_".Substring(0,[Math]::Min(230,"     $_".Length)) } } } }
}
Log "room rule lines:"; ModLog Guest | ? { $_ -match "\[room\]|Moved " } | Select -Last 14
foreach($r in 'Host','Guest'){ Log "$r items:"; Ask $r items items | ? { $_ -notmatch 'popItem' } | Select -First 8 | % { "   $_".Substring(0,[Math]::Min(200,"   $_".Length)) } }
Log "exceptions: host=$(@(ModLog Host | ? { $_ -match 'Exception|\[Error' }).Count) guest=$(@(ModLog Guest | ? { $_ -match 'Exception|\[Error' }).Count)"
