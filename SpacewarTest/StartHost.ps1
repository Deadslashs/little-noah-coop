$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$exe = Join-Path $PSScriptRoot 'client\Probe.exe'
if (Get-Process -Name Probe -ErrorAction SilentlyContinue | Where-Object Path -eq $exe) {
    throw 'The host probe is already running.'
}
$lobby = Join-Path $PSScriptRoot 'host\lobby.txt'
if (Test-Path -LiteralPath $lobby) { Remove-Item -LiteralPath $lobby }
$log = Join-Path $PSScriptRoot 'host\host.log'
$hostProbe = Start-Process $exe -ArgumentList ('host "{0}" "{1}"' -f $log,$lobby) -WorkingDirectory (Split-Path $exe) -PassThru
$until = (Get-Date).AddSeconds(40)
while (!(Test-Path -LiteralPath $lobby) -and !$hostProbe.HasExited -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 250 }
if (!(Test-Path -LiteralPath $lobby)) {
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 5 }
    throw 'Host did not create a lobby. Check that Steam is signed in on this PC.'
}
Start-Process -FilePath (Join-Path $PSScriptRoot 'SpacewarGuest.wsb')

# Both logs use UTC timestamps. Display new records from this run side by side in one console.
$guestLog = Join-Path $PSScriptRoot 'guest\guest.log'
Write-Host 'Watching host and guest logs. Closing this viewer leaves the probe windows running.'
$hostLines = 0
$guestLines = if (Test-Path -LiteralPath $guestLog) { @(Get-Content -LiteralPath $guestLog).Count } else { 0 }
$initialHost = @(Get-Content -LiteralPath $log)
for ($i=$initialHost.Count-1; $i -ge 0; $i--) {
    if ($initialHost[$i] -like '*Starting host Spacewar probe.') { $hostLines=$i; break }
}
while (!$hostProbe.HasExited) {
    $h=@(Get-Content -LiteralPath $log)
    for (; $hostLines -lt $h.Count; $hostLines++) { Write-Host "[host]  $($h[$hostLines])" }
    if (Test-Path -LiteralPath $guestLog) {
        $g=@(Get-Content -LiteralPath $guestLog)
        for (; $guestLines -lt $g.Count; $guestLines++) { Write-Host "[guest] $($g[$guestLines])" }
    }
    Start-Sleep -Seconds 1
}
