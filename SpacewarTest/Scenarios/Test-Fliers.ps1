# Bots clear rooms; every 2 s logs each live enemy with its position in both games, to spot enemies stuck in walls or ledges.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
param([int]$Seconds=200)
. "$PSScriptRoot\Common.ps1"
$d=Results fliers
Launch; Check
Cmd Host "clear $Seconds"; Cmd Guest "clear $Seconds assist"
$t0=Get-Date; $k=0
while(((Get-Date)-$t0).TotalSeconds -lt $Seconds){
  Check; [Threading.Thread]::Sleep(2000); $k++
  $rows=foreach($r in 'Host','Guest'){ $room=Room $r; Ask $r enemies enemies 700 | ? { $_ -match 'active=True' -and $_ -match 'death=False' } | % { "$r [$room] $_" } }
  $rows | % { Log $_ }
  if($k % 5 -eq 0 -and $rows){ Pair ("$d\f-{0:d3}.jpg" -f $k) "enemies $k" }
  if(@($rows | ? { $_ -like 'Host *' }).Count -gt 0 -and $k % 2 -eq 0){ Cmd Host pull }
}
