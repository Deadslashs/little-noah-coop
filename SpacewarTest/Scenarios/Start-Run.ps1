# Launch both test games from the fresh save and walk the host into a run (Floating Ruins).
# The guest follows. Testing only; see docs/TESTING.md.
param([switch]$NoRestart)
. "$PSScriptRoot\Common.ps1"
# walk right to the stone platform, A opens the world map, right enters Floating Ruins
$walk='seq 1 0 14000; 0 0 2500; 0 0 300 A; 0 0 2500; 1 0 6000; 0 0 500'

if(!$NoRestart){
  $fresh="$root\SpacewarTest\FreshSave"   # level 1, no passives, no Lilliputs, no gold
  if(!(Test-Path "$fresh\SaveData00.sav")){ throw "No fresh save in $fresh (see docs/TESTING.md)." }
  pwsh -NoProfile -ExecutionPolicy Bypass -File "$root\SpacewarTest\Start-Dual.ps1" -Restart -Candidate -God -SeedSave $fresh | Select -Last 2
  Log "town: host=$(WaitFor Host 'MapJump->Main' 120) guest=$(WaitFor Guest 'MapJump->Main' 120)"
  [Threading.Thread]::Sleep(10000)
}
for($try=1;$try -le 4;$try++){
  Cmd Host $walk
  if(WaitFor Host 'EnterDungeon' 45){ Log "host entering run (walk try $try)"; break }
  Log "walk try ${try}: host still in town"; Cmd Host 'seq 0 0 300 B; 0 0 500; 0 0 300 B; 0 0 500'
}
Log "host in run: $(WaitFor Host 'EnteringRun->InRun' 120)"
Log "guest in run: $(WaitFor Guest 'phase .*->InRun|state:MapJump->Main.*freeplay' 120)"
[Threading.Thread]::Sleep(12000)
Log "done"
