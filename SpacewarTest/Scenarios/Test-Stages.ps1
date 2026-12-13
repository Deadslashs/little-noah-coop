# Long play-through: bots clear room after room for up to $Minutes. Every 30 s it logs stage, room,
# room changes, kills, gold, refused exits and fall rescues for both games; stops on a freeze, a
# closed game, 3 minutes without a room change, or a 4th stage.
# Testing only; see docs/TESTING.md. Pictures and copied logs go to SpacewarTest\Results\stages.
param([int]$Minutes=35)
. "$PSScriptRoot\Common.ps1"
$d=Results stages
Launch
$start=Get-Date; $lastRooms=0; $idle=0
for($tick=1; ((Get-Date)-$start).TotalMinutes -lt $Minutes; $tick++){
  Cmd Host $close; Cmd Guest $close; [Threading.Thread]::Sleep(2500)
  Cmd Host 'clear 40'; Cmd Guest 'clear 40 assist'
  [Threading.Thread]::Sleep(28000)
  Cmd Host gold; Cmd Guest gold; [Threading.Thread]::Sleep(1500)
  $hr=Rooms Host; $gr=Rooms Guest; $hs=Stages Host; $gs=Stages Guest
  Log ("t{0,-2} stage h/g {1}/{2}  room h/g {3}/{4} ({5} moves)  kills h/g {6}/{7}  gold h/g {8}/{9}  held {10}  rescues h/g {11}/{12}" -f $tick,
    ($hs|Select -Last 1),($gs|Select -Last 1),($hr|Select -Last 1),($gr|Select -Last 1),$hr.Count,
    @(ModLog Host | ? { $_ -match 'HP \d+ -> 0\b' }).Count, @(ModLog Guest | ? { $_ -match 'HP \d+ -> 0\b' }).Count, (GoldNow Host), (GoldNow Guest),
    @(ModLog Host | ? { $_ -match 'refused' }).Count, @(ModLog Host | ? { $_ -match 'putting it back' }).Count, @(ModLog Guest | ? { $_ -match 'putting it back' }).Count)
  if($tick % 2 -eq 0){ Pair "$d\t$tick.jpg" "tick $tick" }
  if(@(Get-Process LittleNoah -EA 0).Count -lt 2){ Log "a game closed; stopping"; Shot Host "$d\h-end.jpg"; break }
  $fz=Frozen; if($fz){ Log "$fz game is frozen (not responding); stopping"; Shot Host "$d\h-frozen.jpg"; Shot Guest "$d\g-frozen.jpg"; break }
  if($hr.Count -eq $lastRooms){ $idle++ } else { $idle=0 }; $lastRooms=$hr.Count
  if($idle -ge 6){ Log "host has not changed room for 3 minutes; stopping"; Pair "$d\stuck.jpg" 'stuck'; break }
  if(@($hs | Select -Unique).Count -ge 4){ Log "host has reached a 4th stage; stopping"; break }
}
Log "== host stages: $((Stages Host | Select -Unique) -join ' > ')"
Log "== guest stages: $((Stages Guest | Select -Unique) -join ' > ')"
Log "== host rooms ($((Rooms Host).Count)): $((Rooms Host) -join ' > ')"
Log "== guest rooms ($((Rooms Guest).Count)): $((Rooms Guest) -join ' > ')"
foreach($r in 'Host','Guest'){
  Copy-Item "$root\SpacewarTest\Dual\$r\BepInEx\LogOutput.log" "$d\$r.log" -Force -EA 0
  Copy-Item "$root\SpacewarTest\Dual\$r\BepInEx\NoahCoop-phase.log" "$d\$r-phase.log" -Force -EA 0
  Log "$r exceptions=$(Errors $r)  climbs failed=$(@(Trace $r | ? { $_ -match 'climb failed' }).Count)  skipped=$(@(Trace $r | ? { $_ -match 'cannot reach' }).Count)" }
