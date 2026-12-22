function Get-RoadmapDevelopmentProgress {
    param([string]$Html)

    # Match the data tables used by the roadmap's milestone map and step counts.
    # The numbered step rows are JSON with an optional final comma.
    $milestones = [regex]::Match($Html, '(?ms)^const serverMiles\s*=\s*\[(.*?)\];[ \t]*\r?$')
    $active = [regex]::Matches($milestones.Groups[1].Value,
        '(?m)^[ \t]*\{v:''(v[0-9]+\.[0-9]+\.[0-9]+-b)'',t:''[^''\r\n]+'',s:''(?:now|paused)''\},?(?=[ \t]*(?:\r?$|\z))')
    $work = [regex]::Match($Html, '(?ms)^const work\s*=\s*\{(.*?)\};[ \t]*\r?$')
    $steps = [regex]::Match($work.Groups[1].Value, '(?ms)^[ \t]*now\s*:\s*\[(.*?)\],?[ \t]*\r?$')
    if ($active.Count -ne 1 -or !$steps.Success) { return }

    try {
        $json = '{"steps":[' + ($steps.Groups[1].Value -replace ',\s*\z', '') + ']}'
        $rows = (ConvertFrom-Json -InputObject $json -ErrorAction Stop).steps
    } catch { return }
    if ($rows.Count -eq 0) { return }

    $lastClosed = 0
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $row = $rows[$i]
        $number = $i + 1
        if ($row.h -isnot [string] -or $row.h -notmatch '^([0-9]{2})\s+\u00B7\s+\S' -or [int]$Matches[1] -ne $number -or
            $row.c -isnot [array] -or $row.c.Count -lt 2 -or $row.c[0] -isnot [ValueType] -or
            $row.c[0] -is [bool] -or $row.c[0] -lt 0 -or $row.c[0] -gt 100) { return }
        # c[0] === 100 is the published roadmap's definition of a closed step.
        if ($row.c[0] -eq 100 -and $lastClosed -eq $i) { $lastClosed = $number }
    }
    [pscustomobject]@{ Milestone = $active[0].Groups[1].Value; Step = $lastClosed; Total = $rows.Count }
}

function Get-LauncherDevelopmentVersion {
    param([string]$Root)

    $progress = $null
    $source = 'unknown'
    try {
        $response = Invoke-WebRequest -Uri 'https://deadslashs.github.io/little-noah-coop-roadmap/' `
            -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
        $progress = Get-RoadmapDevelopmentProgress $response.Content
        if ($progress) { $source = 'published' }
    } catch { }
    if (!$progress) {
        try {
            $local = Get-Content -LiteralPath (Join-Path $Root 'docs/Little-Noah-Coop-Roadmap.html') -Encoding UTF8 -Raw -ErrorAction Stop
            $progress = Get-RoadmapDevelopmentProgress $local
            if ($progress) { $source = 'local snapshot' }
        } catch { }
    }

    $revision = ''
    $dirty = $false
    if (Get-Command git -CommandType Application -ErrorAction SilentlyContinue) {
        try {
            $head = & git -C $Root rev-parse --verify HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and $head -cmatch '^[0-9a-f]{40}(?:[0-9a-f]{24})?$') {
                $revision = $head
                $changes = & git --no-optional-locks -C $Root status --porcelain --untracked-files=no 2>$null
                $dirty = $LASTEXITCODE -eq 0 -and [bool]$changes
            }
        } catch { }
    }

    [pscustomobject]@{
        Milestone = if ($progress) { $progress.Milestone } else { '' }
        Step = if ($progress) { $progress.Step } else { 0 }
        Complete = [bool]($progress -and $progress.Step -eq $progress.Total)
        RoadmapSource = $source
        GitCommit = $revision
        GitTrackedChanges = $dirty
    }
}
