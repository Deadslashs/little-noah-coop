# Leaving a room together: the guest follows while the host walks right to the exit, twice.
# Films both windows for 12 s each time and prints the host's refusals and the guest's room moves.
# Testing only; see docs/TESTING.md. Pictures go to SpacewarTest\Results\leave.
param([switch]$NoLaunch)
. "$PSScriptRoot\Common.ps1"
$d=Results leave
if(!$NoLaunch){ Launch }; Check
foreach($try in 1..2){
  $mark=@(ModLog Guest).Count; $hmark=@(ModLog Host).Count
  Cmd Guest 'follow 30'; [Threading.Thread]::Sleep(1500)
  Cmd Host 'seq 1 0 12000'
  Film $d "try$try" 12 4 4 | Out-Null
  $hl=@(ModLog Host | Select -Skip $hmark | ? { $_ -match 'refused|Reserve.MapJump' }) -join ' / '
  Log "try ${try}: host -> $hl"
  ModLog Guest | Select -Skip $mark | ? { $_ -match 'Leaving with|left another|Guest transfer|Could not' } | % { Log "   guest: $_" }
  Cmd Host 'seq 0 0 300'; [Threading.Thread]::Sleep(6000)
}
foreach($r in 'Host','Guest'){ Log "$r exceptions=$(Errors $r)" }
