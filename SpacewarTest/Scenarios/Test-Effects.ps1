# Films the summon stone and each Noah swinging, to check effects show in both games.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results.
param([switch]$NoLaunch)
. "$PSScriptRoot\Common.ps1"
$d=Results fx
if(!$NoLaunch){ Launch }; Check
Log "rooms: host=$(Room Host) guest=$(Room Guest)"
# host takes the stone, guest watches
Cmd Guest 'seq -1 0 300; 1 0 120; 0 0 300'
Cmd Host 'seq 1 0 1400; 0 0 400'
Film $d gate 5 4 1
Cmd Host $close; [Threading.Thread]::Sleep(1500); Check
Cmd Guest 'follow 3'; [Threading.Thread]::Sleep(4000); Check
# host swings while the guest stands still, then the other way round
Cmd Host 'seq -1 0 120; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 700'
Film $d host-swings 2 6 1
Cmd Guest 'seq 1 0 120; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 220; 0 0 150 X; 0 0 700'
Film $d guest-swings 2 6 1
[Threading.Thread]::Sleep(5500)
foreach($r in 'Host','Guest'){ Log "$r fx:"; ModLog $r | ? { $_ -match '\[fx\]|Remote visual effect' } | Select -Last 5 | % { "   $_".Substring(0,[Math]::Min(400,"   $_".Length)) } }
Log "exceptions: host=$(@(ModLog Host | ? { $_ -match 'Exception|\[Error' }).Count) guest=$(@(ModLog Guest | ? { $_ -match 'Exception|\[Error' }).Count)"
