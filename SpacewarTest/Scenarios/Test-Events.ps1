# Films the summon stone from each side, facing, attacks both ways, and the "gather together" refusal banner.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
param([switch]$NoLaunch)
. "$PSScriptRoot\Common.ps1"
$d=Results events
function Crops($tag){ foreach($r in 'Host','Guest'){ $b=Grab $r; if(!$b){continue}; $W=$b.Width; $H=$b.Height; $crop=$b.Clone([Drawing.Rectangle]::new([int]($W*0.1),[int]($H*0.3),[int]($W*0.8),[int]($H*0.5)),$b.PixelFormat); $crop.Save("$d\$tag-$r.jpg"); $crop.Dispose(); $b.Dispose() } }
if(!$NoLaunch){ Launch }; Check
Log "rooms: host=$(Room Host) guest=$(Room Guest)"
# 1. host takes the summon stone while the guest watches
Cmd Guest 'seq -1 0 300; 1 0 120; 0 0 300'
Cmd Host 'seq 1 0 1400; 0 0 400'
Film $d gate-host 6 4 2
Cmd Host $close; [Threading.Thread]::Sleep(1500)
# 2. guest takes it while the host watches
Cmd Host 'seq -1 0 500; 1 0 120; 0 0 300'
Cmd Guest 'seq 1 0 1700; 0 0 400'
Film $d gate-guest 6 4 2
Cmd Guest $close; Cmd Host $close; [Threading.Thread]::Sleep(1500)
# 3. facing: both left, both right, facing each other
Check; Cmd Guest 'follow 3'; [Threading.Thread]::Sleep(4000); Check
Cmd Host 'seq -1 0 150; 0 0 400'; Cmd Guest 'seq -1 0 150; 0 0 400'; [Threading.Thread]::Sleep(1500); Crops face-left
Cmd Host 'seq 1 0 150; 0 0 400'; Cmd Guest 'seq 1 0 150; 0 0 400'; [Threading.Thread]::Sleep(1500); Crops face-right
foreach($r in 'Host','Guest'){ $p=Ask $r pose pose; Log "$r $($p[0])" }
# 4. attacks facing left, filmed
Cmd Host 'seq -1 0 120; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 700'
Cmd Guest 'seq -1 0 120; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 700'
Film $d attack-left 2.5 6 1
Cmd Host 'seq 1 0 120; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 700'
Cmd Guest 'seq 1 0 120; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 700'
Film $d attack-right 2.5 6 1
# 5. host tries to leave while the guest stays far behind: both games should show the banner
Cmd Guest 'seq -1 0 2500; 0 0 300'; [Threading.Thread]::Sleep(2600)
Cmd Host 'seq 1 0 6000; 0 0 300'
Film $d refuse 7 3 2
foreach($r in 'Host','Guest'){ Log "$r breakables:"; Ask $r breakables breakables | Select -First 10 | % { "   $_" } }
Log "host show/break lines:"; ModLog Host | ? { $_ -match '\[show\]|\[break\]|refused' } | Select -Last 6
Log "guest show/break lines:"; ModLog Guest | ? { $_ -match '\[show\]|\[break\]|Remote rendering' } | Select -Last 6
Log "exceptions: host=$(@(ModLog Host | ? { $_ -match 'Exception|\[Error' }).Count) guest=$(@(ModLog Guest | ? { $_ -match 'Exception|\[Error' }).Count)"
