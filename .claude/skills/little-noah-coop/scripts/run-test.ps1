# Starts one test on the hidden desktop, the same safe way every time, and reports it. Takes minutes: start it in the background.
#   run-test.ps1 -Part Sandbox -Cases d [-Seed 796719460] [-Room <key or map>]      a part of Test-LauncherHosting.ps1
#   run-test.ps1 -Script Test-CombatBaseline.ps1 [further arguments of that script]
#   -DirectPad      start even if the game would see a DualSense itself (it then often crashes while starting)
#   -DryRun        only the checks and the command      -NeedMiB 7000   with less free video memory the GPU is noted as busy
#   -RebuildMod    also builds NoahCoop (without it only the test driver is rebuilt, when its sources are newer)
param([string]$Part, [string]$Cases, [string]$Script = 'Test-LauncherHosting.ps1', [string]$Seed, [string]$Room, [int]$NeedMiB = 7000,
    [switch]$RebuildMod, [switch]$DryRun, [switch]$DirectPad, [Parameter(ValueFromRemainingArguments)][string[]]$Rest)
. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Stop'
$path = Join-Path $test "Scenarios\$Script"
if (!(Test-Path -LiteralPath $path)) { Write-Output "REFUSED: no $Script in SpacewarTest\Scenarios"; exit 2 }
$takes = (Get-Command $path).Parameters.Keys
$stop = @(); $known = Get-Known
$scripts = Get-TestScripts; $games = Get-Games
if ($scripts -or $games) { $stop += "a test or game is running ($((@($scripts | ForEach-Object { $_.What }) + "$($games.Count) game or launcher processes") -join ', ')). One run at a time: they share the copies and the GPU" }
else {
    $wrong = foreach ($f in 'NoahCoop.dll', 'NoahTestDriver.dll') { foreach ($c in Get-Copies $f) { if ($c.Hash -ne $known.$f) { "$($c.Copy) $f $($c.Hash)" } } }
    if ($wrong) { $stop += "the copies do not hold their original plugins ($($wrong -join '; ')). Restore them first" }
}
# A game that sees a DualSense itself, not DS4Windows' stand-in, often crashes while starting (docs/TESTING.md, step 06).
# DS4Windows running is not enough: without its virtual Xbox controller the game still gets the DualSense.
$pads = @(Get-PnpDevice -PresentOnly -Class HIDClass -ErrorAction SilentlyContinue | Where-Object InstanceId -match '^HID\\.*054C.*PID(&|_)(0CE6|0DF2)')   # BTHENUM\ is only the pairing: it stays when the controller is off
if ($pads -and !$DirectPad) {
    $standIn = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object InstanceId -match 'VID_045E&PID_028E')
    if (!(Get-Process DS4Windows -ErrorAction SilentlyContinue) -or !$standIn) {
        $stop += 'a DualSense is connected and DS4Windows is not standing in for it, so a test game would likely crash while starting. Turn the controller off or let DS4Windows take it (-DirectPad starts anyway)'
    }
}
if (!$DryRun) {   # Noted, never a reason to refuse: no driver crash has been traced to other programs' GPU use (the user's decision)
    $g = 1..5 | ForEach-Object { , ((nvidia-smi --query-gpu=utilization.gpu,memory.free --format=csv,noheader,nounits) -split ',' | ForEach-Object { [int]$_ }); Start-Sleep 1 }
    $use = ($g | ForEach-Object { $_[0] } | Measure-Object -Minimum).Minimum; $free = ($g | ForEach-Object { $_[1] } | Measure-Object -Minimum).Minimum
    "GPU at the start: never below $use %, $free MiB free$(if ($use -ge 90 -or $free -lt $NeedMiB) { '. BUSY: take no speed figures from this run' })"
}
if ($stop) { $stop | ForEach-Object { "REFUSED: $_" }; if (!$DryRun) { exit 3 } }
$newest = { param($dir) (Get-ChildItem (Join-Path $root $dir) -Filter *.cs | Sort-Object LastWriteTime | Select-Object -Last 1).LastWriteTime }
$own = 'BuildDirectory' -in $takes   # these take the builds in launcher-tests; the older two-game scripts take bin\Release
$bin = @{ 'NoahCoop' = Join-Path $root 'NoahCoop\bin\Release\net6.0\NoahCoop.dll'; 'SpacewarTest\GameDriver' = Join-Path $test 'GameDriver\bin\Release\net6.0\NoahTestDriver.dll' }
$old = foreach ($dir in 'NoahCoop', 'SpacewarTest\GameDriver') {
    $file = if ($own) { Join-Path $built (Split-Path $bin[$dir] -Leaf) } else { $bin[$dir] }
    if (!(Test-Path $file) -or (& $newest $dir) -gt (Get-Item $file).LastWriteTime) { $dir }
}
$build = @()
if ($RebuildMod -and $own) { 'the script builds the mod, launcher and driver itself' }
elseif ($RebuildMod) { $build = @($bin.Keys) }
else {
    if ('NoahCoop' -in $old) { 'NOTE: NoahCoop sources are newer than the built mod. A game started by this run plays the OLD mod unless you pass -RebuildMod' }
    if ('SpacewarTest\GameDriver' -in $old) { $build = @('SpacewarTest\GameDriver') }
}
foreach ($dir in $build) {
    $name = [IO.Path]::GetFileNameWithoutExtension($bin[$dir])
    if ($DryRun) { "$name would be built first"; continue }
    $out = dotnet build (Join-Path $root "$dir\$name.csproj") -c Release -p:SkipDeploy=true "-p:GameDir=$root" 2>&1
    if ($LASTEXITCODE) { $out | Select-String 'error' | Select-Object -Unique -First 12; "REFUSED: $name does not build"; exit 4 }
    if ($own) { Copy-Item $bin[$dir] $built -Force }
    "$name built: $(Hash12 $bin[$dir]), $(@($out | Select-String 'warning CS' | Select-Object -Unique).Count) warnings"
}
$arguments = @()
if ('BuildDirectory' -in $takes -and !$RebuildMod) { $arguments += '-BuildDirectory', $built }
if ($Part) { $arguments += '-Part', $Part }; if ($Cases) { $arguments += '-Cases', $Cases }; if ($Rest) { $arguments += $Rest }
$logs = Join-Path $test 'runs\logs'; $log = Join-Path $logs "$([IO.Path]::GetFileNameWithoutExtension($Script))$(if ($Part) { "-$Part$Cases" })-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"
"$(if ($Seed) { "NOAH_SANDBOX_SEED=$Seed " })$(if ($Room) { "NOAH_SANDBOX_ROOM=$Room " })Run-Hidden.ps1 -Log $($log.Substring($root.Length + 1)) $Script $($arguments -join ' ')"
if ($DryRun) { exit $(if ($stop) { 3 } else { 0 }) }
[void](New-Item -ItemType Directory -Force $logs)
if ($Seed) { $env:NOAH_SANDBOX_SEED = $Seed }; if ($Room) { $env:NOAH_SANDBOX_ROOM = $Room }
$before = @((Get-Runs).Name); Set-Location $root
$keep = Join-Path $logs "plugins-$PID"; Save-Copies $keep; $since = Get-Date
"started $($since.ToString('HH:mm:ss'))"
& (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File (Join-Path $test 'Scenarios\Run-Hidden.ps1') -Log $log $path @arguments
$code = $LASTEXITCODE
"ended $(Get-Date -Format 'HH:mm:ss'), exit code $code"
if ($other = Get-TestScripts) { "another run has begun ($($other[0].What)): copies left alone, this run's originals are in $keep" } else { Restore-Copies $keep $since }
$new = @(Get-Runs | Where-Object { $_.Name -notin $before })
foreach ($r in $new) { & "$PSScriptRoot\run-report.ps1" $r.Name }
if (!$new) { 'no evidence folder; the end of its output:'; Get-Content -LiteralPath $log -Tail 15 }
if (!(@(Get-Copies 'NoahCoop.dll') + @(Get-Copies 'NoahTestDriver.dll') | Where-Object { $_.Hash -notin $known.'NoahCoop.dll', $known.'NoahTestDriver.dll' })) { Remove-Item -Recurse -Force $keep; 'copies hold their original plugins' }
$left = Get-Games; if ($left) { "LEFT RUNNING: $(($left | ForEach-Object { "$($_.Name) $($_.Id)" }) -join ', ')" }
exit $code
