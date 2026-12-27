# One command to the game Probe-EnemyReplay.ps1 -Hands holds open, then what trace.log and combat.log gained in the next
# seconds. Without -Command: only what they gain. -All also prints the once-a-second lines. -Stop ends the session.
param([string]$Command, [double]$Seconds = 2, [switch]$All, [switch]$Stop, [ValidateSet('P1', 'P2', 'server')][string]$Who = 'P1')
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
if ($Stop) { Set-Content -LiteralPath (Join-Path $root 'SpacewarTest\runs\hands-stop') ''; 'stop asked'; return }
$copy = @{ P1 = 'Host'; P2 = 'Guest'; server = 'LauncherServer' }[$Who]
$driver = Join-Path $root "SpacewarTest\Dual\$copy\SpacewarTest\GameDriver"
$logs = @((Join-Path $driver 'trace.log'), (Join-Path $driver 'combat.log'))
$from = @($logs | ForEach-Object { if (Test-Path -LiteralPath $_) { (Get-Item -LiteralPath $_).Length } else { 0 } })
if ($Command) {
    $file = Join-Path $driver 'command.txt'
    if (Test-Path -LiteralPath $file) { throw 'the last command has not been read yet' }
    [IO.File]::WriteAllText("$file.tmp", $Command); Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
}
Start-Sleep -Milliseconds ([int]($Seconds * 1000))
foreach ($i in 0, 1) {
    if (!(Test-Path -LiteralPath $logs[$i])) { continue }
    $stream = [IO.File]::Open($logs[$i], 'Open', 'Read', 'ReadWrite')
    try { [void]$stream.Seek($from[$i], 'Begin'); $text = (New-Object IO.StreamReader($stream)).ReadToEnd() } finally { $stream.Dispose() }
    foreach ($line in $text -split "`r?`n") {
        if (!$line -or (!$All -and $line -match ' event=(sample|ai-enemy|ai-second|census) ')) { continue }
        # The record's stamps and room add nothing while watching one room.
        $line -replace '^utc=(\d+) frame=(\d+) seq=\d+ role=\S+ ', '$1 ' -replace ' at=stg_\S+', '' -replace '^\d{4}-\d\d-\d\dT([\d:]+\.\d\d)\d*Z ', '$1 '
    }
}
