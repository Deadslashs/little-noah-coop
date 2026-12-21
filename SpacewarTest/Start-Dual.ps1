# Two games: Start-Dual.ps1 -Restart -Candidate -SeedSave <folder>
# Server and two games (v0.5.1-b): Start-Dual.ps1 -Server -Candidate [-Tutorial] [-EarlyJoin], then -Stop <session>.
# See docs/TESTING.md.
param([switch]$ArrangeOnly,[switch]$Restart,[switch]$Candidate,[switch]$SteamBridge,[string]$SeedSave,[switch]$God,
    [switch]$Server,[switch]$Tutorial,[switch]$EarlyJoin,[ValidateSet('','Server','Host','Guest')][string]$FailLaunch='',
    [int]$ReadyTimeout=0,[string]$Session,[string]$Stop)
$ErrorActionPreference='Stop'
if($Stop){
    . "$PSScriptRoot\ThreeGames.ps1"
    [void](Stop-ThreeGames -Session $Stop)
    return
}
if(!$Server -and ($Tutorial -or $EarlyJoin -or $FailLaunch -or $Session -or $ReadyTimeout)){throw '-Tutorial, -EarlyJoin, -FailLaunch, -Session and -ReadyTimeout need -Server.'}
if($Server -and ($ArrangeOnly -or $Restart -or $SteamBridge)){throw '-Server cannot be combined with -ArrangeOnly, -Restart or -SteamBridge.'}
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$base=Join-Path $PSScriptRoot Dual
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class NoahPair {
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,IntPtr title);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window,out uint process);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after,int x,int y,int width,int height,uint flags);
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern bool SetWindowText(IntPtr hwnd,string text);
public struct Rect {public int left,top,right,bottom;}
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect rect);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd,int cmd);
}
"@
[void][NoahPair]::SetProcessDPIAware()
$area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$half=[int][math]::Floor($area.Width/2)
$width=[int][math]::Min($half-24,1280)
$height=[int]($width*9/16)
$apps=@{}
$roles='Host','Guest'
if(!$Server){
foreach($role in $roles){
    $exe=Join-Path $base "$role\LittleNoah.exe"
    $proc=Get-Process LittleNoah -ErrorAction SilentlyContinue|Where-Object Path -eq $exe
    if($proc){
        if($ArrangeOnly){$apps[$role]=$proc;continue}
        if(!$Restart){throw "Already running. Use -ArrangeOnly or -Restart."}
        if(!$proc.CloseMainWindow() -or !$proc.WaitForExit(15000)){throw "$role is still open"}
    }
}
}
if(!$Server -and !$ArrangeOnly){
    if(Get-Process LittleNoah -ErrorAction SilentlyContinue){throw 'Close the regular game first.'}
    $env:NOAH_SESSION=[guid]::NewGuid().ToString('N')
    $env:NOAH_PORT=[string](Get-Random -Minimum 31000 -Maximum 46000)
    $env:NOAH_WIDTH=[string]$width
    $env:NOAH_HEIGHT=[string]$height
    $env:NOAH_QA_INPUT="1"
    $env:NOAH_BRIDGE=if($SteamBridge){"1"}else{"0"}
    $env:SteamAppId='1883260'
    $env:SteamGameId='1883260'
    foreach($role in $roles){
        $dir=Join-Path $base $role
        $driver="$dir\SpacewarTest\GameDriver"
        if(Test-Path "$driver\command.txt"){Move-Item -LiteralPath "$driver\command.txt" -Destination "$driver\unused-$env:NOAH_SESSION.txt"}
        if(Test-Path "$driver\trace.log"){Move-Item -LiteralPath "$driver\trace.log" -Destination "$driver\before-$env:NOAH_SESSION.log"}
        Copy-Item -LiteralPath "$PSScriptRoot\GameDriver\bin\Release\net6.0\NoahTestDriver.dll" -Destination "$dir\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll" -Force
        $plugin=if($Candidate){"$root\NoahCoop\bin\Release\net6.0\NoahCoop.dll"}else{"$root\BepInEx\plugins\NoahCoop\NoahCoop.dll"}
        Copy-Item -LiteralPath $plugin -Destination "$dir\BepInEx\plugins\NoahCoop\NoahCoop.dll" -Force
        $env:NOAH_LOAD=if($SeedSave){"1"}else{"0"}
        $env:NOAH_GOD=if($God){"1"}else{"0"}
        if($SeedSave){
            # Copies (never moves) the given save folder's .sav files into this session's test save folder.
            $saves=New-Item -ItemType Directory -Force -Path "$dir\TestSaves\$env:NOAH_SESSION"
            Get-ChildItem -LiteralPath $SeedSave -Filter *.sav | Copy-Item -Destination $saves.FullName
        }
        $env:NOAH_DUAL=$role
        $argsGame="-screen-fullscreen 0 -screen-width $width -screen-height $height -logFile Player-$role.log"
        $apps[$role]=Start-Process -FilePath "$dir\LittleNoah.exe" -WorkingDirectory $dir -ArgumentList $argsGame -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 1400
    }
}
function Set-NoahPairLayout{
    $win=[IntPtr]::Zero
    while(($win=[NoahPair]::FindWindowEx([IntPtr]::Zero,$win,'UnityWndClass',[IntPtr]::Zero)) -ne [IntPtr]::Zero){
        [uint32]$owner=0
        [void][NoahPair]::GetWindowThreadProcessId($win,[ref]$owner)
        foreach($role in $roles){
            if($apps[$role].Id -ne $owner){continue}
            $index=[int]($role -eq 'Guest')
            $rect=New-Object NoahPair+Rect
            [void][NoahPair]::GetWindowRect($win,[ref]$rect)
            $x=$area.X+$index*$half+[int](($half-($rect.right-$rect.left))/2)
            $y=$area.Y+[int](($area.Height-($rect.bottom-$rect.top))/2)
            [void][NoahPair]::SetWindowText($win,"Little Noah  |  P$($index+1) $role  |  Co-op Test")
            [void][NoahPair]::ShowWindow($win,4)
            [void][NoahPair]::SetWindowPos($win,[IntPtr]::Zero,$x,$y,($width+16),($height+40),0x51)
        }
    }
}
if($Server){
    # Server first, then both games (ThreeGames.ps1). Each window is placed as soon as its game runs, so P1 can be
    # watched or played during a tutorial run.
    . "$PSScriptRoot\ThreeGames.ps1"
    if(!$ReadyTimeout){$ReadyTimeout=if($Tutorial){1800}else{300}}
    $place={param($role,$proc) $apps[$role]=$proc;Start-Sleep -Seconds 2;Set-NoahPairLayout}
    [void](Start-ThreeGames -Candidate:$Candidate -SeedSave $SeedSave -God:$God -Tutorial:$Tutorial -EarlyJoin:$EarlyJoin -FailLaunch $FailLaunch -ReadyTimeout $ReadyTimeout -Width $width -Height $height -Session $Session -OnPlayer $place)
}
if(!$ArrangeOnly -and $SteamBridge){
    $env:SteamAppId="480"
    $env:SteamGameId="480"
    $run=New-Item -ItemType Directory -Path "$PSScriptRoot\runs\dual-$env:NOAH_SESSION"
    foreach($side in "server","client"){
        $game=if($side -eq "client"){$apps.Host}else{$apps.Guest}
        $paramsGame=' {0} "{1}" {2}' -f $side,$run.FullName,$game.Id
        Start-Process -FilePath "$PSScriptRoot\client\NativeBridge.exe" -WorkingDirectory "$PSScriptRoot\client" -WindowStyle Hidden -ArgumentList $paramsGame -RedirectStandardOutput "$run\$side.log" -RedirectStandardError "$run\$side.err"
    }
    "Steam bridge logs $run"
}
if(!$ArrangeOnly){Start-Sleep -Seconds 5;Set-NoahPairLayout;Start-Sleep -Seconds 11}
Set-NoahPairLayout
foreach($role in $roles){$apps[$role].Refresh();"$role pid=$($apps[$role].Id) exited=$($apps[$role].HasExited) $($apps[$role].MainWindowTitle)"}







