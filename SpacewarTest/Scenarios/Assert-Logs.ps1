# Unhandled exceptions and errors in the three games' BepInEx logs: every "[Error"/"[Fatal" line and every line that
# names an Exception counts. A known harmless line is listed here by its exact text with the reason; none is known.
#   pwsh -File Assert-Logs.ps1 -Evidence <folder>   counts the kept logs, controls included
param([Alias('Evidence')][string]$AssertLogsEvidence)
$script:NoahHarmlessLogLines = @{}   # exact line = why it is harmless

function Test-NoahLog([string]$who, [string]$path, [string[]]$lines) {
    if ($null -eq $lines) {
        if (!$path -or !(Test-Path -LiteralPath $path)) { return [pscustomobject]@{ Who = $who; Lines = 0; Errors = 0; Exceptions = 0; Ok = $false; First = 'the log is missing' } }
        $stream = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite,Delete')
        try { $lines = [IO.StreamReader]::new($stream).ReadToEnd() -split "`r?`n" } finally { $stream.Dispose() }
    }
    $counted = @($lines | Where-Object { !$script:NoahHarmlessLogLines.ContainsKey($_) })
    $errors = @($counted | Where-Object { $_ -match '^\[(Error|Fatal)' }); $exceptions = @($counted | Where-Object { $_.Contains('Exception') })
    $read = @($lines | Where-Object { $_ }).Count
    [pscustomobject]@{ Who = $who; Lines = $read; Errors = $errors.Count; Exceptions = $exceptions.Count
        Ok = $read -gt 0 -and !$errors.Count -and !$exceptions.Count
        First = if (!$read) { 'the log is empty' } else { "$(@($exceptions + $errors)[0])" } }
}

# An altered copy (one error added), an empty log and a missing log must each be refused.
function Test-NoahLogControls {
    $clean = @('[Info   :  NoahCoop] ready')
    [ordered]@{
        'an added exception' = !(Test-NoahLog 'x' '' ($clean + 'Exception: System.NullReferenceException')).Ok
        'an added error line' = !(Test-NoahLog 'x' '' ($clean + '[Error  :Il2CppInterop] During invoking')).Ok
        'an empty log' = !(Test-NoahLog 'x' '' @('')).Ok
        'a missing log' = !(Test-NoahLog 'x' (Join-Path ([IO.Path]::GetTempPath()) 'no-such-noah.log') $null).Ok
        'and the clean log passes' = (Test-NoahLog 'x' '' $clean).Ok
    }
}

if ($AssertLogsEvidence) {
    $bad = 0
    foreach ($f in Get-ChildItem -LiteralPath $AssertLogsEvidence -File | Where-Object Name -Match '(bepinex|mod)\.log$') {
        $r = Test-NoahLog $f.Name $f.FullName $null; "$(if ($r.Ok) { 'clean' } else { 'BAD' }) $($r.Who): $($r.Lines) lines, $($r.Errors) errors, $($r.Exceptions) exception lines"; if (!$r.Ok) { $bad = 1 }
    }
    $c = Test-NoahLogControls; foreach ($k in $c.Keys) { "control $k`: $(if ($c[$k]) { 'as it should' } else { 'WRONG' })"; if (!$c[$k]) { $bad = 1 } }
    exit $bad
}
