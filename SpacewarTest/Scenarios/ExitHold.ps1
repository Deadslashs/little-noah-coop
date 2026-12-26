# The ExitHold part of Test-LauncherHosting.ps1 (dot-sourced; uses its variables and functions).
# A refused way on keeps the player at the exit, running on the spot (hosted run, RunStart.cs). One server, two games:
# P1 alone, then P2 alone, pushes into the start room's door.
. "$PSScriptRoot\TwoGames.ps1"
. "$PSScriptRoot\MoveTracks.ps1"
. "$PSScriptRoot\LinkTools.ps1"
. "$PSScriptRoot\PauseTools.ps1"
. "$PSScriptRoot\CombatTools.ps1"

function Traced-Of([string]$who, [string]$pattern) { @(Read-ServerLogLines -Path (Join-Path $drivers[$who] 'trace.log') | ForEach-Object { $_ -replace '^\S+ ', '' } | Where-Object { $_ -match $pattern }) }
function Tell([string]$who, [string]$command, [string]$pattern, [int]$seconds = 20) {
    $before = @(Traced-Of $who $pattern).Count; Send-Driver $who $command
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: reply to '$command'" -Seconds $seconds -Condition { if (@(Traced-Of $who $pattern).Count -gt $before) { $true } else { $null } })
    $reply = @(Traced-Of $who $pattern)[-1]; Step "$who`: $command -> $reply"; return $reply
}
function Wait-Play([string]$who, [int]$seconds = 60) {
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: free play" -Seconds $seconds -Condition {
        $s = Tell $who 'status' '^diag '; $state = Value $s 'state'
        if ($state -eq 'Main' -and (Value $s 'free') -eq 'True' -and (Value $s 'loading') -eq 'False') { return $true }
        if ($state -eq 'Event') { Send-Driver $who 'seq 0 0 2400 Y; 0 0 200'; Start-Sleep 3 }
        elseif ($state -eq 'Get') { Send-Driver $who 'seq 0 0 200 A; 0 0 500'; Start-Sleep 1 }
        Start-Sleep 1; return $null })
}
function ModLog([string]$who) { @(Read-ServerLogLines -Path $(if ($who -eq 'P1') { $gameLogs['mod.log'] } else { $guestLogs['mod.log'] })) }
function Refusals([string]$who) { @(ModLog $who | Where-Object { $_ -match '\[exit\] (held|no side)' }) }
# Holds the pad for some seconds and returns the summary of the part after Noah has stopped advancing.
function Push([string]$who, [string]$way, [int]$seconds, [string]$tag) {
    $before = @(Traced-Of $who '^exit: pushed ').Count
    [void](Tell $who "exit push $way $seconds" '^exit: pushing ')
    Start-Sleep ([int]($seconds * .7))
    [void](Save-CombatPicture (Window $who) (Join-Path $pictures "$tag-$who.png"))
    [void](Wait-ServerCondition -Context $ctx -Description "$who`: the push ends" -Seconds ($seconds + 30) -Condition { if (@(Traced-Of $who '^exit: pushed ').Count -gt $before) { $true } else { $null } })
    $sum = @(Traced-Of $who '^exit: pushed ')[-1]; Step "$who $tag`: $sum"; return $sum
}
function Span([string]$sum, [string]$name) { $m = [regex]::Match($sum, " $name=(-?[\d.]+)\.\.(-?[\d.]+)"); [double]$m.Groups[2].Value - [double]$m.Groups[1].Value }

$ProbeOnly = $Cases -eq 'probe'
try {
    Host-Both
    $observed.saves = [ordered]@{}
    Start-Run 'the run'; Start-Sleep 2
    foreach ($w in 'P1', 'P2') { Wait-Play $w }
    # The start room's door stays shut until the run's starting Lilliputs are taken, on foot.
    foreach ($w in 'P1', 'P2') {
        foreach ($walk in @('1') * 6 + @('-1') * 12 + @('1') * 6) { if (@(Traced-Of $w '^Native local equipment \[ ').Count) { break }; Send-Driver $w "seq $walk 0 400; 0 0 200"; Start-Sleep 1; Wait-Play $w }
        Step "$w`: $(@(Traced-Of $w '^Native local equipment')[-1])"
    }
    foreach ($w in 'P1', 'P2') {
        [void](Tell $w 'exit probe' '^exit: noah ')
        Start-Sleep 1
        Traced-Of $w '^exit: (noah|noahcol|wall|point|mappoint)' | ForEach-Object { Step "$w probe: $_" }
    }
    if ($ProbeOnly) {
        foreach ($w in 'P1', 'P2') { [void](Push $w 'right' 8 'probe'); Traced-Of $w '^exit: t=' | ForEach-Object { Step "$w`: $_" }; [void](Tell $w 'exit probe' '^exit: noah ') }
    } else {
        $room = @{}
        foreach ($w in 'P1', 'P2') {
            $room[$w] = Value " $((Tell $w 'combat address' '^combat: address') -replace ' noah=.*$', '')" 'room'
            $n = @(Refusals $w).Count
            $sum = Push $w 'right' 9 'held'
            Check "$w`: held at the refused exit, running on the spot" ((Value $sum 'frames') -ne '0' -and [int](Value $sum 'run') -ge .95 * [int](Value $sum 'frames') -and (Span $sum 'x') -le .05 -and (Span $sum 'y') -le .05) $sum
            Check "$w`: stays on camera" ((Value $sum 'offview') -eq '0') $sum
            Check "$w`: still in the same room" ((Value " $((Tell $w 'combat address' '^combat: address') -replace ' noah=.*$', '')" 'room') -eq $room[$w]) $room[$w]
            $new = @(Refusals $w).Count - $n
            Check "$w`: the refusal is logged once, not every frame" ($new -ge 1 -and $new -le 2) "$new lines: $(@(Refusals $w)[-1])"
            $heldAt = [double][regex]::Match($sum, ' x=(-?\d+\.\d+)').Groups[1].Value
            $away = Push $w 'left' 4 'away'
            $now = Tell $w 'exit at' '^exit: now '
            Check "$w`: walks away" ([double](Value $now 'x') -lt $heldAt - 1.5) "held at $heldAt; now $now"
            [void](Tell $w "seq 1 0 250; 1 0 250 B; 1 0 250; 0 0 300" '^')
            Start-Sleep 2
            $back = Push $w 'right' 9 'back'
            Check "$w`: held again when coming back" ([int](Value $back 'run') -ge .95 * [int](Value $back 'frames') -and (Span $back 'x') -le .05 -and (Value $back 'offview') -eq '0') $back
            # Jumping at the exit must not get past it.
            [void](Tell $w 'seq 1 0 300 A; 1 0 900; 1 0 300 A; 1 0 900' '^')
            Start-Sleep 4
            $jumped = Tell $w 'exit at' '^exit: now '
            Check "$w`: a jump at the exit does not get through or past it" ((Value " $((Tell $w 'combat address' '^combat: address') -replace ' noah=.*$', '')" 'room') -eq $room[$w] -and [double](Value $jumped 'x') -le $heldAt + .1) $jumped
            [void](Push $w 'left' 3 'leave')
            Traced-Of $w '^exit: t=' | Set-Content -LiteralPath (Join-Path $ctx.EvidenceDir "exit-samples-$w.log")
        }
    }
} finally {
    foreach ($w in 'P1', 'P2') { Copy-Item -LiteralPath (Join-Path $drivers[$w] 'trace.log') (Join-Path $ctx.EvidenceDir "exit-$w-trace.log") -ErrorAction SilentlyContinue }
}
if ($p2 -and !$p2.HasExited) { [void]$p2.CloseMainWindow(); if (!$p2.WaitForExit(20000)) { Stop-Process -Id $p2.Id -Force; [void]$p2.WaitForExit(10000) } }
Stop-Hosting 'exit'
