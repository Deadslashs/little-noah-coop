# Shared helpers for the test scenarios. Dot-source it: . "$PSScriptRoot\Common.ps1"
# Testing only: nothing here ships in the mod. See docs/TESTING.md.
$ErrorActionPreference='Continue'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Results=Join-Path $root 'SpacewarTest\Results'   # pictures and copied logs; not in git
$send=Join-Path $PSScriptRoot 'Send-Command.ps1'
# closes a dialog or menu: B, then A
$close='seq 0 0 250 B; 0 0 600; 0 0 250 A; 0 0 600'

function Log($m){ "$(Get-Date -Format HH:mm:ss) $m" }
# a fresh, empty results folder for one test
function Results($name){ $d=Join-Path $Results $name; New-Item -ItemType Directory -Force $d | Out-Null; Remove-Item "$d\*" -EA 0; $d }
function Cmd($r,$a){ pwsh -NoProfile -File $send -Role $r -Action $a }
function Trace($r){ Get-Content "$root\SpacewarTest\Dual\$r\SpacewarTest\GameDriver\trace.log" -EA 0 }
function Phase($r){ Get-Content "$root\SpacewarTest\Dual\$r\BepInEx\NoahCoop-phase.log" -EA 0 }
function ModLog($r){ Get-Content "$root\SpacewarTest\Dual\$r\BepInEx\LogOutput.log" -EA 0 }
function Errors($r){ @(ModLog $r | ? { $_ -match 'Exception|\[Error' }).Count }
function Room($r){ (Phase $r | ? { $_ -match '\| room\s+\| map:' } | Select -Last 1) -replace '.*map:\S+->(\S+).*','$1' }
function Rooms($r){ @(Phase $r | ? { $_ -match '\| room\s+\| map:' } | % { $_ -replace '.*map:\S+->(\S+).*','$1' }) }
function Stages($r){ @(Phase $r | ? { $_ -match '\| room\s+\| stage:\S*->(stg_\w+)' } | % { $Matches[1] }) }
function GoldNow($r){ (Trace $r | ? { $_ -match 'gold: gold' } | Select -Last 1) -replace '.*gold: gold=(\d+).*','$1' }
function WaitFor($r,$pattern,$sec){ $t=(Get-Date).AddSeconds($sec); while((Get-Date) -lt $t){ if((Phase $r | Select -Last 150) -match $pattern){ return $true }; [Threading.Thread]::Sleep(1500) }; return $false }
# run a driver report command and return only the lines it logged that start with "$prefix: "
function Ask($r,$cmd,$prefix,$wait=1200){ $n=@(Trace $r).Count; Cmd $r $cmd; [Threading.Thread]::Sleep($wait); @(Trace $r | Select -Skip $n | ? { $_ -match " ${prefix}: " } | % { $_ -replace "^\S+ ${prefix}: ",'' }) }

if(-not ('WinCap' -as [type])){
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class WinCap { [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L,T,R,B; }
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
 [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
"@
[void][WinCap]::SetProcessDPIAware() }
function Win($r){ Get-Process LittleNoah -EA 0 | ? { $_.MainWindowTitle -match $r } | Select -First 1 }
# what a window really shows, even when covered (PrintWindow)
function Grab($r){ $p=Win $r; if(!$p){return $null}; $rc=New-Object WinCap+RECT; [void][WinCap]::GetClientRect($p.MainWindowHandle,[ref]$rc); if($rc.R -le 0){return $null}
  $b=[Drawing.Bitmap]::new($rc.R,$rc.B); $g=[Drawing.Graphics]::FromImage($b); $dc=$g.GetHdc(); [void][WinCap]::PrintWindow($p.MainWindowHandle,$dc,3); $g.ReleaseHdc($dc); $g.Dispose(); $b }
# one window to a file
function Shot($r,$file){ $b=Grab $r; if(!$b){return}; $b.Save($file,[Drawing.Imaging.ImageFormat]::Jpeg); $b.Dispose() }
# both windows side by side in one picture, with a caption
function Pair($file,$caption,$w=640){ Check; $a=Grab Host; $b=Grab Guest; if(!$a -or !$b){ throw "GAME WINDOW MISSING" }
  $ht=[int]($a.Height*$w/$a.Width); $sheet=[Drawing.Bitmap]::new($w*2+6,$ht); $gr=[Drawing.Graphics]::FromImage($sheet); $gr.Clear([Drawing.Color]::Black)
  $gr.DrawImage($a,0,0,$w,$ht); $gr.DrawImage($b,$w+6,0,$w,$ht); $gr.DrawString("$caption   host | guest",[Drawing.Font]::new('Arial',13),[Drawing.Brushes]::Yellow,6,6)
  $sheet.Save($file,[Drawing.Imaging.ImageFormat]::Jpeg); $gr.Dispose(); $sheet.Dispose(); $a.Dispose(); $b.Dispose() }
# the role of a game that stopped responding, or nothing
function Frozen(){ foreach($r in 'Host','Guest'){ $p=Win $r; if($p -and !$p.Responding){ [Threading.Thread]::Sleep(3000); $p.Refresh(); if(!$p.Responding){ Stacks $r; return $r } } }; return $null }
# on a hang: show the last lines of the mod's hang log for that game
function Stacks($r){ [Threading.Thread]::Sleep(2000); Write-Host "=== $r hang log:"; Get-Content "$root\SpacewarTest\Dual\$r\BepInEx\NoahCoop-hang.log" -EA 0 | Select -Last 3 | % { Write-Host "   $_" } }
# fail fast when a game stops responding
function Check(){ $hung=Frozen; if($hung){ throw "GAME NOT RESPONDING: $hung" } }
# close any test games, launch both from the fresh save and walk into the first room of a run
function Launch(){ Get-Process LittleNoah -EA 0 | ? { $_.Path -like "$root\SpacewarTest\Dual\*" } | % { if(!$_.Responding){ Stop-Process -Id $_.Id -Force } else { [void]$_.CloseMainWindow(); if(!$_.WaitForExit(20000)){ Stop-Process -Id $_.Id -Force -EA 0 } } }
  pwsh -NoProfile -File (Join-Path $PSScriptRoot 'Start-Run.ps1') | Select -Last 1; [Threading.Thread]::Sleep(6000); Cmd Host $close; Cmd Guest $close; [Threading.Thread]::Sleep(2500) }
# film both windows side by side for $sec seconds at ~$fps, then build a contact sheet of every $step-th frame
function Film($dir,$name,$sec=6,$fps=4,$step=2){ New-Item -ItemType Directory -Force $dir | Out-Null; $n=[int]($sec*$fps); $t0=Get-Date
  for($k=0;$k -lt $n;$k++){ Pair ("$dir\$name-{0:d3}.jpg" -f $k) ("$name t={0:0.00}s" -f ((Get-Date)-$t0).TotalSeconds); $wait=[int](1000/$fps - 120); if($wait -gt 0){ [Threading.Thread]::Sleep($wait) } }
  $files=Get-ChildItem "$dir\$name-*.jpg" | Sort Name | ? { $_.BaseName -match '-\d{3}$' -and [int]($_.BaseName.Split('-')[-1]) % $step -eq 0 }
  if(!$files){ return }; $im0=[Drawing.Image]::FromFile($files[0].FullName); $w=$im0.Width; $h=$im0.Height; $im0.Dispose()
  $sheet=[Drawing.Bitmap]::new($w,$h*$files.Count); $g=[Drawing.Graphics]::FromImage($sheet)
  for($i=0;$i -lt $files.Count;$i++){ $im=[Drawing.Image]::FromFile($files[$i].FullName); $g.DrawImage($im,0,$i*$h,$w,$h); $im.Dispose() }
  $sheet.Save("$dir\$name-sheet.jpg",[Drawing.Imaging.ImageFormat]::Jpeg); $g.Dispose(); $sheet.Dispose(); "$dir\$name-sheet.jpg" }
