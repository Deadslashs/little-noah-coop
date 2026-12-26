# Shared by the tools in this folder (dot-sourced).
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path
$test = Join-Path $root 'SpacewarTest'
$built = Join-Path $root 'NoahCoopLauncher\obj\launcher-tests'
$liveUrl = 'https://deadslashs.github.io/little-noah-coop-roadmap/'
$localPage = Join-Path $root 'docs\Little-Noah-Coop-Roadmap.html'
function Hash12([string]$file) { if (Test-Path -LiteralPath $file) { try { (Get-FileHash -LiteralPath $file -ErrorAction Stop).Hash.Substring(0, 12) } catch { 'in use' } } else { 'missing' } }
function Get-TestScripts {
    # Only real test processes: pwsh started with -File on a scenario or the hidden runner. Shells that merely mention them do not count.
    @(Get-CimInstance Win32_Process -Filter "Name='pwsh.exe'" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match '-File\s+"?[^"]*?SpacewarTest[\\/]+(Scenarios[\\/]+)?(Run-Hidden|Test-|Probe-|Start-)[\w-]*\.ps1' } |
        ForEach-Object { [pscustomobject]@{ Id = $_.ProcessId; Started = $_.CreationDate; What = ([regex]::Matches($_.CommandLine, '(Test|Probe|Start)-\w+\.ps1.*$').Value | Select-Object -First 1) -replace '-BuildDirectory\s+("[^"]*"|\S+)\s*', '' } })
}
function Get-Games { @(Get-Process LittleNoah, NoahCoopLauncher -ErrorAction SilentlyContinue) }
function Get-DriverErrors([datetime]$from, [datetime]$to = [datetime]::MaxValue) {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nvlddmkm'; StartTime = $from } -ErrorAction SilentlyContinue | Where-Object { $_.TimeCreated -le $to } | Sort-Object TimeCreated)
}
# Evidence folders, newest last: <category>[/<case>]/<yyyyMMdd-HHmmss in UTC>
function Get-Runs { @(Get-ChildItem (Join-Path $test 'Evidence') -Directory -Recurse -Depth 2 | Where-Object Name -match '^\d{8}-\d{6}$' | Sort-Object Name) }
function Get-Copies([string]$file) { foreach ($c in 'Host', 'Guest', 'Server') { [pscustomobject]@{ Copy = $c; Hash = Hash12 (Join-Path $test "Dual\$c\BepInEx\plugins\$([IO.Path]::GetFileNameWithoutExtension($file))\$file") } } }
function Get-Known { Get-Content -Raw (Join-Path $PSScriptRoot 'known.json') | ConvertFrom-Json }
# The numbered step cards of the roadmap page. Each milestone has its own list, in the order of the page's serverMiles; a comment before a list, where there is one, must agree.
function Get-Cards([string]$page) {
    $names = @([regex]::Matches($page, "\{v:'v(\d+\.\d+\.\d+)-b'") | ForEach-Object { $_.Groups[1].Value })
    $list = -1; $comment = ''; $fresh = $false
    foreach ($line in $page -split "`n") {
        if ($line -match '^\s*//\s*v(\d+\.\d+\.\d+)-b') { $comment = $Matches[1] }
        elseif ($line -match '^\s*\w+:\[\s*$') { $fresh = $true }
        elseif ($line -match '^\s*(\{"a":.*\})\s*\]?,?\s*$') {
            try { $c = $Matches[1] | ConvertFrom-Json -AsHashtable } catch { [pscustomobject]@{ M = '?'; N = 0; Title = "DOES NOT PARSE: $($line.Trim().Substring(0, [math]::Min(110, $line.Trim().Length)))"; Done = 0; Card = $null; Line = $line; Bad = $true }; continue }
            if ($c.h -notmatch '^(\d+) · (.*)') { continue }
            $n = [int]$Matches[1]; $title = $Matches[2]
            if ($fresh) { $list++; $fresh = $false; if ($comment -and $comment -ne $names[$list]) { throw "The page's lists no longer follow its milestones ($comment against $($names[$list])): read the page directly" }; $comment = '' }
            [pscustomobject]@{ M = $names[$list]; N = $n; Title = $title; Done = $c.c[0]; Card = $c; Line = $line.Trim().TrimEnd(','); Bad = $false }
        }
    }
}
# Safety net around a run: older two-game scripts leave their games open and their builds in the copies.
function Save-Copies([string]$to, [string]$dual = (Join-Path $test 'Dual')) {
    foreach ($c in 'Host', 'Guest', 'Server') { foreach ($p in 'NoahCoop', 'NoahTestDriver') { $f = "$dual\$c\BepInEx\plugins\$p\$p.dll"; if (Test-Path -LiteralPath $f) { [void](New-Item -ItemType Directory -Force "$to\$c"); Copy-Item -LiteralPath $f "$to\$c\$p.dll" } } }
}
# Closes only games of the test copies started after $since, puts back only files that differ, and reports by hash.
function Restore-Copies([string]$from, [datetime]$since, [string]$dual = (Join-Path $test 'Dual')) {
    foreach ($g in Get-Process LittleNoah -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dual\*" -and $_.StartTime -gt $since }) { "closing a game this run left open: $($g.Id) $($g.Path.Substring($dual.Length + 1))"; Stop-Process -Id $g.Id -Force; [void]$g.WaitForExit(15000) }
    foreach ($kept in Get-ChildItem -LiteralPath $from -Recurse -File) {
        $f = "$dual\$($kept.Directory.Name)\BepInEx\plugins\$($kept.BaseName)\$($kept.Name)"; $want = Hash12 $kept.FullName
        if ((Hash12 $f) -eq $want) { continue }
        foreach ($i in 1..10) { try { Copy-Item -LiteralPath $kept.FullName $f -Force -ErrorAction Stop; break } catch { Start-Sleep 1 } }   # a closing game may still hold it
        "$($kept.Directory.Name) $($kept.Name): $(if ((Hash12 $f) -eq $want) { 'put back' } else { 'NOT PUT BACK, do it by hand from ' + $kept.FullName })"
    }
}
