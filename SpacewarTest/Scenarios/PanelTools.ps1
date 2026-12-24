# Shared by StartRuns.ps1 (step 07) and VotePause.ps1 (step 16).
# A spot of the 960 x 550 lobby panel, clicked with window messages.
function Click-Panel([string]$who, [double]$x, [double]$y) {
    $scale = [Math]::Min([Math]::Min(640 * .9 / 960, 360 * .86 / 550), [Math]::Max(360 / 1080 * 1.15, .6))
    $at = [IntPtr](([int]((360 - 550 * $scale) / 2 + $y * $scale) -shl 16) -bor [int]((640 - 960 * $scale) / 2 + $x * $scale))
    foreach ($m in @(0x200, 0), @(0x201, 1), @(0x202, 0)) { [void][NoahUi.Native]::PostMessage((Window $who), $m[0], [IntPtr]$m[1], $at); Start-Sleep -Milliseconds 150 }
}
