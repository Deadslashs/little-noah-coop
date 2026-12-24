# Shared by LoseLinks.ps1 (step 12) and LoseSteam.ps1 (step 13): how both games and the server see the links.
function Link([string]$who, [string]$command = 'link status') { Ask $who $command '^link: ' }
function Links { [void](Driver 'link status' 'link: server'); $r = @(Read-ServerLogLines -Path $serverTrace | Where-Object { $_ -match 'link: server' })[-1] -replace '^\S+ ', ''; Step $r; return $r }
function Wait-Links([string]$pattern, [string]$what, [int]$seconds = 15) {
    [void](Wait-ServerCondition -Context $ctx -Description "the server: $what" -Seconds $seconds -Condition { $script:ls = Links; if ($ls -match $pattern) { return $true }; return $null })
}
function Wait-Link([string]$who, [string]$pattern, [string]$what, [int]$seconds = 20) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: $what" -Seconds $seconds -Condition { $script:gl = Link $who; if ($gl -match $pattern) { return $true }; return $null })
}
function Since([int]$from, [string]$pattern) { , @(ServerLog | Select-Object -Skip $from | Where-Object { $_ -match $pattern } | ForEach-Object { $_ -replace '^\S+ ', '' }) }
function When([string]$line) { [DateTimeOffset]::Parse(($line -split ' ')[0], [cultureinfo]::InvariantCulture) }
function Said-After([string]$who, [int]$from, [string]$text, [string]$what) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who is told: $what" -Seconds 15 -Condition { $script:line = @(Said $who | Select-Object -Skip $from) -match $text; if (@($line).Count) { return $true }; return $null })
    return ([string]@($line)[0]) -replace '^.*\[online\] ', ''
}
# Its player pushes the stick: nothing may happen in a game that stands still.
function Pushed([string]$who) {
    $a = Spot ((Field (Link $who) 'own') + ',x'); Send-Driver $who 'seq -1 0 700; 0 0 200; 1 0 300; 0 0 100'; Start-Sleep 2
    $b = Spot ((Field (Link $who) 'own') + ',x'); [Math]::Round([Math]::Abs($a.X - $b.X) + [Math]::Abs($a.Y - $b.Y), 3)
}
function Start-Run([string]$what) {
    [void](Wait-Status $main 'Ready: waiting in town' 90 "ready for $what"); $n = @(ServerLog).Count
    Press (Wait-Id $main 'StartRun') 'Start run'
    [void](Wait-Log 'Room checkpoint: stg_.* saved to slot 1: True' 240 "the first room checkpoint of $what" $n)
    $there = Field (Moves 'server') 'place'
    foreach ($w in 'P1', 'P2') { [void](Wait-ServerCondition -Context $ctx -Description "$w is in the run's room and sees the other" -Seconds 120 -Condition { $m = Moves $w; if ((Field $m 'place') -eq $there -and (Field $m 'free') -eq 'True' -and (Field $m 'other') -ne 'none') { return $true }; Start-Sleep 1; return $null }) }
}
# What the launcher tells P1 about the players (step 14 correction). Only a P1 whose game is closed is told to open it.
function Launcher-Says([string]$name, [string]$pattern, [string]$picture = '') {
    $s = ''; for ($i = 0; $i -lt 16; $i++) { $s = Status $main; if ($s -match $pattern) { break }; Start-Sleep -Milliseconds 500 }
    if ($picture) { Save-Picture ([IntPtr]$main.Current.NativeWindowHandle) $picture }
    Check $name ($s -match $pattern -and ($s -notmatch 'open Little Noah from Steam' -or $pattern -match 'open Little Noah')) "P2: $(($s -split 'P2: ')[1] -replace "`r?`n.*", '')"
}
