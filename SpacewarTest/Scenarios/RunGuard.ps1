# Ends every wait at once when a watched game, server or launcher has gone, or a test game's frames have stopped together
# with a graphics driver error (nvlddmkm): such a run is lost, neither a pass nor a fail. Test-LauncherHosting.ps1's
# waits call $global:NoahGuard; $global:NoahGuardAlive names the processes that must still be running.
$global:NoahGuardSince = Get-Date
$global:NoahGuardNext = Get-Date
$global:NoahGuardAlive = @()
$global:NoahGuardHangs = @()
$global:NoahGuard = {
    if ((Get-Date) -lt $global:NoahGuardNext) { return }
    $global:NoahGuardNext = (Get-Date).AddSeconds(3)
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
