# Ends every wait at once when a watched game, server or launcher has gone, or a test game's frames have stopped together
# with a graphics driver error (nvlddmkm), or a driver error (13 or 153) is logged at all: the run is then lost, neither a
# pass nor a fail. Test-LauncherHosting.ps1's
# waits call $global:NoahGuard; $global:NoahGuardAlive names the processes that must still be running.
$global:NoahGuardSince = Get-Date
$global:NoahGuardNext = Get-Date
$global:NoahGuardAlive = @()
$global:NoahGuardHangs = @()
# The first graphics driver error that ends a run: nvlddmkm 13 or 153 logged after $since (and by $until).
function Get-NoahDriverError([datetime]$since, [datetime]$until = [datetime]::MaxValue) {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nvlddmkm'; Id = 13, 153; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $_.TimeCreated -ge $since -and $_.TimeCreated -le $until } | Sort-Object TimeCreated)[0]
}
$global:NoahGuard = {
    if ((Get-Date) -lt $global:NoahGuardNext) { return }
    $global:NoahGuardNext = (Get-Date).AddSeconds(3)
    $lost = Get-NoahDriverError $global:NoahGuardSince
    if ($lost) { throw "GUARD: LOST RUN (graphics driver): nvlddmkm $($lost.Id) at $($lost.TimeCreated.ToString('T')); neither a pass nor a fail" }
    foreach ($p in $global:NoahGuardAlive) { if (!(Get-Process -Id $p -ErrorAction SilentlyContinue)) { throw "GUARD: watched process $p has exited" } }
    foreach ($file in $global:NoahGuardHangs) {
        $f = Get-Item -LiteralPath $file -ErrorAction SilentlyContinue
        # The mod writes HANG after 5 s without a frame; 10 s more without another line makes 15 s.
        if (!$f -or $f.LastWriteTime -lt $global:NoahGuardSince -or ((Get-Date) - $f.LastWriteTime).TotalSeconds -lt 10) { continue }
        if (@(Get-Content -LiteralPath $file -Tail 1) -notmatch 'HANG: no frame') { continue }
        $driver = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nvlddmkm'; StartTime = $global:NoahGuardSince } -ErrorAction SilentlyContinue)
        if ($driver.Count) { throw "GUARD: LOST RUN: frames stopped ($file) with nvlddmkm $($driver[0].Id) at $($driver[0].TimeCreated.ToString('T'))" }
    }
}
