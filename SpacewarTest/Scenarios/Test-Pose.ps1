# Pictures and model-tree reports of both Noahs facing each way, running, jumping and attacking.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
param([switch]$NoLaunch)
. "$PSScriptRoot\Common.ps1"
$d=Results pose
if(!$NoLaunch){ Launch }
# both face right, standing apart
Cmd Host 'seq 1 0 400; 0 0 300'; Cmd Guest 'seq -1 0 700; 1 0 150; 0 0 300'; [Threading.Thread]::Sleep(2000)
Pair "$d\1-right.jpg" 'both facing right'
foreach($r in 'Host','Guest'){ Log "== $r"; Ask $r pose pose | Select -First 40 | % { "   $_" } }
Cmd Host 'seq -1 0 150; 0 0 300'; Cmd Guest 'seq -1 0 150; 0 0 300'; [Threading.Thread]::Sleep(1500)
Pair "$d\2-left.jpg" 'both facing left'
# running, jumping and attacking, filmed together
Cmd Host 'seq 1 0 1200; 0 0 200; 0 0 150 A; 0 0 600; 0 0 150 X; 0 0 250; 0 0 150 X; 0 0 250; 0 0 150 X; 0 0 600'
Cmd Guest 'seq 1 0 1200; 0 0 200; 0 0 150 A; 0 0 600; 0 0 150 X; 0 0 250; 0 0 150 X; 0 0 250; 0 0 150 X; 0 0 600'
for($k=0;$k -lt 14;$k++){ Pair ("$d\3-move-{0:d2}.jpg" -f $k) ("t={0:0.0}s run, jump, 3 attacks" -f ($k*0.35)); [Threading.Thread]::Sleep(150) }
foreach($r in 'Host','Guest'){ Log "$r enemies:"; Ask $r enemies enemies | Select -First 12 | % { "   $_" } }
