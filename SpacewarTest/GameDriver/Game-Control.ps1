param([Parameter(Mandatory=$true)][ValidatePattern('^(start|new|difficulty|hard|notice|status|frame|stop|replay|pad (-1|0|1) (-1|0|1) [0-9]{2,4}( (A|B|X|Y|L1|R1|L2|R2|DPadDown|Plus|Minus))*)$')][string]$Action)
$ErrorActionPreference='Stop'
if($Action -eq 'replay'){
    $driver=Get-Item (Join-Path $PSScriptRoot '..\..\BepInEx\plugins\NoahTestDriver\NoahTestDriver.dll')
    $game=Get-Process LittleNoah -ErrorAction Stop
    if($game.StartTime -lt $driver.LastWriteTime){throw 'The running game predates the P2-only driver.'}
}
$target=Join-Path $PSScriptRoot 'command.txt'
if(Test-Path -LiteralPath $target){throw 'The game has a pending command.'}
$temp=Join-Path $PSScriptRoot ([guid]::NewGuid().ToString('N')+'.tmp')
try{[IO.File]::WriteAllText($temp,$Action);[IO.File]::Move($temp,$target)}
finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp}}








