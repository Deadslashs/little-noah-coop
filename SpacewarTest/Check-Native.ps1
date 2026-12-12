param([switch]$Combat)
$ErrorActionPreference='Stop'
$base=Join-Path $PSScriptRoot Dual
function Send-NoahInput($role,$action){
    $dir=Join-Path $base "$role\SpacewarTest\GameDriver"
    $temp=Join-Path $dir "$([guid]::NewGuid()).tmp"
    [IO.File]::WriteAllText($temp,$action)
    [IO.File]::Move($temp,(Join-Path $dir 'command.txt'))
}
function Press-NoahPair($cmd,$delay){
    foreach($role in 'Host','Guest'){Send-NoahInput $role "pad $cmd"}
    Start-Sleep -Milliseconds $delay
}
function Save-NoahPair($name){
    foreach($role in 'Host','Guest'){Send-NoahInput $role frame}
    Start-Sleep -Milliseconds 430
    foreach($role in 'Host','Guest'){
        Copy-Item "$base\$role\SpacewarTest\GameDriver\current.png" "$base\$role-$name.png" -Force
    }
}
function Read-NoahTrace($role){Get-Content "$base\$role\SpacewarTest\GameDriver\trace.log"}
foreach($role in 'Host','Guest'){
    $log=Read-NoahTrace $role
    if(!($log -match 'Save path verified=True') -or !($log -match 'Dual QA first peer packet: Pose')){throw "$role not ready"}
}
if($Combat){
    foreach($step in @('1 0 550','1 0 650 A','0 0 180 X','1 0 1350 A','1 0 230 X','1 0 2700 A')){
        Send-NoahInput Host "pad $step"
        Start-Sleep -Milliseconds ([int]($step.Split(' ')[2])+$(if($step.EndsWith('X')){800}else{260}))
    }
    Start-Sleep -Seconds 5
    1..7 | ForEach-Object {Press-NoahPair '0 0 140 A' 750}
    Start-Sleep -Seconds 2
    Save-NoahPair 'battle-start'
    Send-NoahInput Guest 'pad 1 0 380'
    Start-Sleep -Milliseconds 600
    1..4|ForEach-Object{Send-NoahInput Guest 'pad 0 0 150 X'; Start-Sleep -Milliseconds 620}
    Save-NoahPair 'battle-hit'
    return
}
if((Read-NoahTrace Host) -match 'popItem_'){throw 'Use a fresh isolated pair at the tutorial chest.'}
Send-NoahInput Host 'pad 0 0 145 R1'
Start-Sleep -Milliseconds 3400
Send-NoahInput Guest 'pad 0 0 150 R1'
Start-Sleep -Milliseconds 2200
Send-NoahInput Host 'pad 0 0 155 R1'
Start-Sleep -Milliseconds 2500
Press-NoahPair '0 0 140 A' 1000
Press-NoahPair '0 0 150 B' 1400
Save-NoahPair 'loadout'
foreach($role in 'Host','Guest'){
    $other=if($role -eq 'Host'){'Guest'}else{'Host'}
    $from=@(Read-NoahTrace $other).Count
    Send-NoahInput $role 'pad 0 0 165 X'
    Start-Sleep -Milliseconds 260
    Save-NoahPair "$role-attack"
    Start-Sleep -Milliseconds 700
    Send-NoahInput $role 'pad 1 0 260 A'
    Start-Sleep -Milliseconds 1200
    Send-NoahInput $role 'pad -1 0 210 R2'
    Start-Sleep -Milliseconds 1000
    $observed=Read-NoahTrace $other | Select-Object -Skip $from
    "$role -> $other"
    $observed | Where-Object {$_ -match 'P2 animation|Effect .*Atk|SmnCall|SpawnGtAstral'}
}
foreach($role in 'Host','Guest'){
    $role
    Read-NoahTrace $role | Where-Object {$_ -match 'Native local equipment|Error '}
    Read-NoahTrace $role | Where-Object {$_ -match 'Loot '} | Select-Object -Last 1
}
