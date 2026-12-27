# The parsing and verdicts of Probe-EnemyReplay.ps1, apart so that lines made by hand can be run through them
# (Test-EnemyReplayVerdicts.ps1). Lines are combat.log lines.
function Get-NoahHits([string[]]$lines, [string]$h) {
    $who = if ($h) { [regex]::Escape($h) } else { '\S+' }
    @($lines | Where-Object { $_ -match " event=hit .* side=player .* attacker=$who .* damage=Damage " })
}
function Get-AttackStarts([string[]]$lines, [string]$h) {
    $who = if ($h) { [regex]::Escape($h) } else { '\S+' }
    @($lines | Where-Object { $_ -match " event=ai-action .* h=$who .* skill=(?<new>\S+) .* wasskill=(?<was>\S+)" -and $Matches.new -ne '-' -and $Matches.new -ne $Matches.was })
}
# The natural phase: these enemies (of one kind) started an attack and one of them hit Noah. A shooter's hit counts only
# if a bullet made it.
function Get-NaturalVerdict([string[]]$lines, [string[]]$enemies, [switch]$Bullet) {
    $starts = 0; $hits = 0
    foreach ($h in $enemies) {
        $starts += @(Get-AttackStarts $lines $h).Count
        $hits += @(Get-NoahHits $lines $h | Where-Object { !$Bullet -or $_ -match ' bullet=1 ' }).Count
    }
    [pscustomobject]@{ Ok = ($starts -gt 0 -and $hits -gt 0); Starts = $starts; Hits = $hits }
}
# One replay: only the replayed enemy's own hits count; the skill has ended when its last action line says so.
function Get-ReplayVerdict([string[]]$lines, [string]$h, [switch]$Bullet) {
    $mine = @(Get-NoahHits $lines $h | Where-Object { !$Bullet -or $_ -match ' bullet=1 ' })
    $others = @(Get-NoahHits $lines '' | Where-Object { $_ -notmatch " attacker=($([regex]::Escape($h))|-) " })
    $acts = @($lines | Where-Object { $_ -match " event=ai-action .* h=$([regex]::Escape($h)) " })
    $started = @(Get-AttackStarts $lines $h).Count -gt 0
    [pscustomobject]@{ Hits = $mine.Count; Others = $others.Count; Started = $started; Ended = ($started -and $acts[-1] -match ' skill=- ') }
}
# Held before the first replay: the natural phase must have had something to hold, the recorder must count, no routine may
# run, nothing may start and nothing may hit Noah.
function Get-HeldVerdict([string[]]$lines, [bool]$natural) {
    $counted = @($lines | Where-Object { $_ -match ' event=ai-second .* think=0 thinkskipped=[1-9]\d* act=0 actskipped=[1-9]' }).Count
    $decided = @($lines | Where-Object { $_ -match ' event=(ai-target|ai-first) ' }).Count + @(Get-AttackStarts $lines '').Count
    # A burn a hit left on Noah goes on ticking and names no attacker: counted apart and said, it is no enemy's hit.
    $burns = @(Get-NoahHits $lines '' | Where-Object { $_ -match ' attacker=- ' }).Count
    $hits = @(Get-NoahHits $lines '').Count - $burns
    [pscustomobject]@{ Ok = ($natural -and $counted -gt 0 -and $decided -eq 0 -and $hits -eq 0); Natural = $natural; Counted = $counted; Decided = $decided; Hits = $hits; Burns = $burns }
}
