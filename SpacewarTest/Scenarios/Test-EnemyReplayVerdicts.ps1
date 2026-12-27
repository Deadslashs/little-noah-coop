# Lines made by hand through the probe's verdicts: every verdict must come out as the case says. No game.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Probe-EnemyReplayVerdicts.ps1"
$bad = 0
function Expect([string]$case, $got, $want) {
    $ok = "$got" -eq "$want"; if (!$ok) { $script:bad++ }
    "{0} {1}: {2} (expected {3})" -f $(if ($ok) { 'ok  ' } else { 'FAIL' }), $case, $got, $want
}
function Act($h, $skill, $was) { "utc=1 frame=1 seq=1 role=solo event=ai-action at=r h=$h gen=g action=- skill=$skill was=- wasskill=$was noahhp=90" }
function Hit($h, $bullet = 0, $damage = 'Damage') { "utc=1 frame=1 seq=1 role=solo event=hit at=r h=3.1 side=player name=Pfb_ChrNoa0 attacker=$h attackerName=x attackerType=Enemy value=5 crit=0 damage=$damage heal=0 element=None bullet=$bullet of=1/1 hpBefore=90 hpAfter=85" }
$start = Act '18.1' 'S' '-'; $end = Act '18.1' '-' 'S'
$n = Get-NaturalVerdict @($start, (Hit '18.1'), $end) @('18.1'); Expect 'natural hit' $n.Ok $true
$n = Get-NaturalVerdict @($start, (Hit '17.1'), $end) @('18.1'); Expect 'natural, hit by another enemy' $n.Ok $false
$n = Get-NaturalVerdict @($start, $end) @('18.1'); Expect 'natural, no hit' $n.Ok $false
$n = Get-NaturalVerdict @((Hit '18.1')) @('18.1'); Expect 'natural, hit without a start' $n.Ok $false
$n = Get-NaturalVerdict @($start, (Hit '18.1' 0), $end) @('18.1') -Bullet; Expect 'shooter, body hit only' $n.Ok $false
$n = Get-NaturalVerdict @($start, (Hit '18.1' 1), $end) @('18.1') -Bullet; Expect 'shooter, bullet hit' $n.Ok $true
$r = Get-ReplayVerdict @($start, (Hit '18.1'), $end) '18.1'; Expect 'replay hurts and ends' "$($r.Hits) $($r.Ended)" '1 True'
$r = Get-ReplayVerdict @($start, (Hit '17.1'), $end) '18.1'; Expect 'replay, hit by another enemy' "$($r.Hits) $($r.Others)" '0 1'
$r = Get-ReplayVerdict @($start, (Hit '-'), $end) '18.1'; Expect 'replay, only a burn' "$($r.Hits) $($r.Others)" '0 0'
$r = Get-ReplayVerdict @($start, $end) '18.1'; Expect 'replay, no hit' "$($r.Hits) $($r.Ended)" '0 True'
$r = Get-ReplayVerdict @($start, (Hit '18.1')) '18.1'; Expect 'replay, skill never ends' $r.Ended $false
$r = Get-ReplayVerdict @((Hit '18.1')) '18.1'; Expect 'replay, skill never seen' "$($r.Started) $($r.Ended)" 'False False'
$r = Get-ReplayVerdict @($start, (Hit '18.1' 0), $end) '18.1' -Bullet; Expect 'shooter replay, body hit only' $r.Hits 0
$quiet = "utc=1 frame=1 seq=1 role=solo event=ai-second at=r updates=60 think=0 thinkskipped=60 act=0 actskipped=60 enemies=5"
Expect 'held, quiet' (Get-HeldVerdict @($quiet) $true).Ok $true
Expect 'held, nothing had attacked' (Get-HeldVerdict @($quiet) $false).Ok $false
Expect 'held, a leftover hit' (Get-HeldVerdict @($quiet, (Hit '18.1')) $true).Ok $false
Expect 'held, a burn ticking on' (Get-HeldVerdict @($quiet, (Hit '-')) $true).Ok $true
Expect 'held, a start' (Get-HeldVerdict @($quiet, $start) $true).Ok $false
Expect 'held, silent recorder' (Get-HeldVerdict @() $true).Ok $false
if ($bad) { "$bad wrong"; exit 1 }
'all verdicts as expected'
