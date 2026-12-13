# Send one test-driver command to a running test game. Testing only; see docs/TESTING.md.
#   Send-Command.ps1 -Role Host -Action 'clear 60'
#   Send-Command.ps1 -Role Guest -Frame     (saves a screenshot from inside the game, prints its path)
param([Parameter(Mandatory)][ValidateSet('Host','Guest')][string]$Role,[string]$Action,[switch]$Frame)
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$d="$root\SpacewarTest\Dual\$Role\SpacewarTest\GameDriver"
# wait until the game has read the previous command
$t=(Get-Date).AddSeconds(10); while((Test-Path "$d\command.txt") -and (Get-Date) -lt $t){[Threading.Thread]::Sleep(100)}
if($Frame){Remove-Item "$d\current.png" -EA 0; $Action='frame'}
if(!$Action){ throw 'Give -Action or -Frame.' }
[IO.File]::WriteAllText("$d\cmd.tmp",$Action); Move-Item "$d\cmd.tmp" "$d\command.txt" -Force
if($Frame){
  $t=(Get-Date).AddSeconds(10); while(!(Test-Path "$d\current.png") -and (Get-Date) -lt $t){[Threading.Thread]::Sleep(200)}
  [Threading.Thread]::Sleep(700)
  Add-Type -AssemblyName System.Drawing
  $out="$root\SpacewarTest\Results"; New-Item -ItemType Directory -Force $out | Out-Null; $out="$out\$Role.jpg"
  $b=[Drawing.Image]::FromFile("$d\current.png"); $s=New-Object Drawing.Bitmap $b,([int]($b.Width/2)),([int]($b.Height/2))
  $s.Save($out,[Drawing.Imaging.ImageFormat]::Jpeg); $b.Dispose(); $s.Dispose(); $out
}
