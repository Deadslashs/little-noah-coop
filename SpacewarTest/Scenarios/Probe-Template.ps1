# Step 13 (S37) native investigation: the server copy makes the isolated template on its own, the game's way:
# a new file in slot 1 of an empty profile, the opening pressed through, the game's own tutorial end, the town
# scene and the slot's first save. Investigation only; Test-Launcher covers the launcher's use of it.
param([string]$BuildDirectory, [int]$Seconds = 900, [switch]$SkipDriver)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ServerCommon.ps1"

$ctx = New-ServerTestContext -Step '13' -Scenario 'TemplateProbe' -EvidenceCategory 'v0.5.0-b-template-probe' `
    -Decisions @('S37') -WorkPrefix 'save' -BuildDirectory $BuildDirectory -SkipDriver:$SkipDriver
$observed = [ordered]@{}
$failures = New-Object System.Collections.ArrayList
$outcome = 'FAIL'
$run = $null
function Step($m) { Write-ServerStep -Context $ctx -Message $m }
function Server { @(Read-ServerLogLines -Path $ctx.Paths.Server) }

try {
    $prof = (New-Item -ItemType Directory -Path (Join-Path $ctx.WorkDir 'template-profile') -Force).FullName
    $out = Join-Path $ctx.WorkDir 'template'
    $run = Start-IsolatedServerProcess -Context $ctx -Tag 'run1' -ProfileDir $prof -ExtraArguments "-noah-make-template `"$out`"" -NormalHosting
    [void](Wait-ServerCondition -Context $ctx -ProcessRecord $run -Description 'the template run to end' -Seconds $Seconds -AllowProcessExit -Condition {
        if ($run.Process.HasExited) { return $true }
        return $null
    })
    $code = $run.Process.ExitCode
    $lines = @(Server | Where-Object { $_ -match 'Template' })
    foreach ($l in $lines) { Step "  $l" }
    $observed.exitCode = $code
    $observed.templateLines = @($lines | ForEach-Object { Format-ServerEvidenceText -Context $ctx -Text $_ })
    if (Test-Path -LiteralPath (Join-Path $out 'template.txt')) {
        $observed.template = Get-Content -LiteralPath (Join-Path $out 'template.txt')
        $fresh = Join-Path $ctx.Root 'SpacewarTest\FreshSave'
        $observed.sameSizeAsFreshSave = ((Get-Item (Join-Path $out 'SaveData00.sav')).Length -eq (Get-Item (Join-Path $fresh 'SaveData00.sav')).Length)
        Copy-Item -LiteralPath (Join-Path $out 'template.txt') -Destination $ctx.EvidenceDir
        Step "template made: $($observed.template -join '; ')"
        $outcome = 'PASS'
    } else { [void]$failures.Add("no template (exit code $code)") }
    Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter 'Template|Story scene|Server mode|Save path'
} catch {
    [void]$failures.Add($_.Exception.Message); Step "FAILED: $($_.Exception.Message)"
    if ($run -and !$run.Stopped) { try { Stop-IsolatedServerProcess -Context $ctx -ProcessRecord $run -ServerFilter 'Template|Story scene|Server mode|Save path' } catch { } }
} finally {
    $rec = Complete-ServerTestContext -Context $ctx -Outcome $outcome -ProfileMode 'isolated' -SourceSave 'none' `
        -Expectations @('Investigation: the server copy makes a template from a new file through the game''s own tutorial end.') -Observed $observed -Failures ($failures.ToArray())
}
