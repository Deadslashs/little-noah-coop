# Offline checks against the tracked S48 records. Run with PowerShell from any directory.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Assert-BossTrace.ps1"

$fixtures = Join-Path $PSScriptRoot '../Evidence/v0.5.0-b-boss'
$earlyRoom = 'stg_0103_nb_01/ma_01_bos_m_01'
$storyRoom = 'stg_0203_nb_01/ma_02_bos_m_01'
$controlRoom = 'stg_0205_nb_01/ma_02_bos_01'
$cases = @(
    @{ Folder='20261215-180933'; Save='p1'; Room=$controlRoom }
    @{ Folder='20261215-181731'; Save='p1'; Room=$storyRoom }
    @{ Folder='20261215-182134'; Save='p1'; Room=$storyRoom }
    @{ Folder='20261215-200914'; Save='early'; Room=$earlyRoom }
    @{ Folder='20261215-201231'; Save='early'; Room=$earlyRoom }
)

function Read-BossFixture([string]$Folder) {
    Get-Content -LiteralPath (Join-Path $fixtures "$Folder/trace.log")
}

function Assert-TraceRejected([string]$Case, [string[]]$Trace, [string]$Room=$earlyRoom, [string]$Save='early') {
    try {
        Assert-BossTrace -Trace $Trace -Room $Room -Save $Save
    } catch {
        return
    }
    throw "False pass: $Case"
}

foreach ($case in $cases) {
    $trace = @(Read-BossFixture $case.Folder)
    Assert-BossTrace -Trace $trace -Room $case.Room -Save $case.Save
    $clearedIndex = [Array]::FindIndex($trace, [Predicate[object]]{ param($line) $line -cmatch ' cleared: map=' })
    if ($clearedIndex -lt 0) { throw "Fixture is missing the cleared command: $($case.Folder)" }
    Assert-BossTrace -Trace $trace[0..$clearedIndex] -Room $case.Room -Save $case.Save
}

$earlyTrace = @(Read-BossFixture '20261215-200914')
$controlTrace = @(Read-BossFixture '20261215-180933')
$missingAfter = 'phase=10060/0'
$wrongCounter = 'Clear_Kng0:1'
$clearedLine = $earlyTrace | Where-Object { $_ -cmatch ' cleared: map=' }
$actualDeath = ' bosses=\[Pfb_ChrBos1\(Clone\):0/'
$firstHitCommandIndex = [Array]::FindIndex($earlyTrace, [Predicate[object]]{ param($line) $line -cmatch ' Command bosshit ' })
$firstHitSummaryIndex = $firstHitCommandIndex + 2

# Exercise the alternative where the initial hit is lethal. The recorded runs used OnDead.
$controlHitIndices = @(0..($controlTrace.Count - 1) | Where-Object { $controlTrace[$_] -cmatch ' Command bosshit ' })
$directHit = @($controlTrace[0..($controlHitIndices[0] - 1)]) +
    @($controlTrace[$controlHitIndices[0]], ($controlTrace[$controlHitIndices[0] + 1] -creplace ' -> 8125/8125 dead=False', ' -> 0/8125 dead=True')) +
    $controlTrace[($controlHitIndices[1] + 2)..($controlTrace.Count - 1)]
Assert-BossTrace -Trace $directHit -Room $controlRoom -Save 'p1'

Assert-TraceRejected 'unknown save/room pairing' $earlyTrace $earlyRoom 'p1'
Assert-TraceRejected 'known room from a different trace' $earlyTrace $storyRoom 'p1'
Assert-TraceRejected 'no living boss' ($earlyTrace -creplace 'dead=False:active=True', 'dead=False:active=False')
Assert-TraceRejected 'unrelated boss hit' ($earlyTrace -creplace 'bosshit: Pfb_ChrKng0_E', 'bosshit: Pfb_ChrJck0_E')
Assert-TraceRejected 'zero boss hits' ($earlyTrace -creplace 'bosshit: 1 bosses', 'bosshit: 0 bosses')
Assert-TraceRejected 'two bosses hit' ($earlyTrace -creplace 'bosshit: 1 bosses', 'bosshit: 2 bosses')
Assert-TraceRejected 'damage with no lethal evidence' ($directHit -creplace ' -> 0/8125 dead=True', ' -> 1/8125 dead=False') $controlRoom 'p1'
Assert-TraceRejected 'no observed death animation in control' ($controlTrace | Where-Object { $_ -cnotmatch $actualDeath }) $controlRoom 'p1'
Assert-TraceRejected 'missing scene start' ($earlyTrace | Where-Object { $_ -cnotmatch 'AUDIT room=.* event=sev0060 ' })
Assert-TraceRejected 'missing scene completion flag' ($earlyTrace -creplace 'flag=sev0060:True', 'flag=sev0060:False')
Assert-TraceRejected 'phase did not advance' ($earlyTrace -creplace $missingAfter, 'phase=10050/0')
Assert-TraceRejected 'counter double increment' ($earlyTrace -creplace $wrongCounter, 'Clear_Kng0:2')
Assert-TraceRejected 'wrong counter increment' ($earlyTrace -creplace $wrongCounter, 'Clear_Kng0:0')
Assert-TraceRejected 'cleared command missing' ($earlyTrace | Where-Object { $_ -cne $clearedLine })
Assert-TraceRejected 'cleared command from a different room' ($earlyTrace -creplace 'cleared: map=ma_01_bos_m_01', 'cleared: map=ma_01_bos_m_02')
Assert-TraceRejected 'left the room before clearance' ($earlyTrace[0..$firstHitSummaryIndex] + @(
    'nextstage: stage 3 of 16 (stg_0103_nb_01), option 0 of stg_0104_n'
) + $earlyTrace[($firstHitSummaryIndex + 1)..($earlyTrace.Count - 1)])

$premature = $earlyTrace.Clone()
$livingIndex = $firstHitCommandIndex - 1
while ($livingIndex -ge 0 -and $premature[$livingIndex] -cnotmatch 'AUDIT boss .*phase=10050/0 clear=False.*dead=False:active=True') {
    $livingIndex--
}
if ($livingIndex -lt 1) { throw 'Fixture is missing a living boss sample before the hit' }
$premature = $premature[0..$livingIndex] + @($premature[$livingIndex] -creplace 'clear=False', 'clear=True') +
    $premature[($livingIndex + 1)..($premature.Count - 1)]
Assert-TraceRejected 'premature room clearance' $premature

# A missing hit record cannot establish a damage-based victory.
$combatDamageTrace = @($directHit | Where-Object { $_ -cnotmatch 'Command bosshit |bosshit: ' })
Assert-TraceRejected 'missing hit records' $combatDamageTrace $controlRoom 'p1'

Write-Output 'S48 trace checks passed for five recorded traces, a synthetic lethal hit and 18 rejection cases.'
