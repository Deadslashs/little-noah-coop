# Offline dry run of the Sandbox part: CombatSandbox.ps1 itself, with the live functions replaced by the answers of
# finished runs. No game, launcher or server is started. Run it before every live run.
#   Test-SandboxDry.ps1 [-Cases fg | e] [-AggroEvidence <folder>] [-TriggerEvidence <folder>]
# NOAH_AGGRO_PARTS and NOAH_TRIGGER_PARTS are read as a live run reads them. It passes when the script reaches its end,
# every requested case and part has left its own result, and nothing a case set has reached the caller. It does not judge
# the recorded game behaviour: failed checks are listed, not counted.
# Case k has no made answers: its body runs on empty ones, which shows that it reaches its end and leaves its parts.
# Not covered: the bodies of cases a to d (they start and drive real processes); only e, f, g and k can be asked for,
# and e on its own (as live): run it once as it is and once with -Cases e.
# Case g has no finished runs: its records are made by DrySpawn.ps1.
# Without NOAH_AGGRO_PARTS and NOAH_TRIGGER_PARTS it asks only for what the default records hold: attract and noah of
# run 153312, switch and coins of run 152849. Other parts need -AggroEvidence or -TriggerEvidence with their record.
# -Scripts is the folder the scripts under test are taken from. -Forget removes a pattern from the recorded case-f record.
param([string]$Cases = 'fg', [string]$AggroEvidence, [string]$TriggerEvidence, [string]$Scripts = $PSScriptRoot, [string]$Forget)
$ErrorActionPreference = 'Stop'
if (!$env:NOAH_AGGRO_PARTS) { $env:NOAH_AGGRO_PARTS = 'attract,noah' }
if (!$env:NOAH_TRIGGER_PARTS) { $env:NOAH_TRIGGER_PARTS = 'switch,coins' }
if ($Cases -notmatch '^[efgk]+$') { throw "dry run: only cases e, f, g and k are covered, not '$Cases'" }
. "$PSScriptRoot\DrySpawn.ps1"
$evidence = Join-Path $PSScriptRoot '..\Evidence\v0.5.2-b-sandbox'
$dry = @{
    cases = $Cases; scripts = $Scripts; forget = $Forget; answers = @{}; last = @{}; done = @{}; pins = 0; pinLines = @()
    aggro = if ($AggroEvidence) { $AggroEvidence } else { Join-Path $evidence '20261226-153312' }
    trigger = if ($TriggerEvidence) { $TriggerEvidence } else { Join-Path $evidence '20261226-152849' }
    temp = Join-Path ([IO.Path]::GetTempPath()) "noah-dry-$PID"
}
$dry.launcher = Join-Path $PSScriptRoot 'Test-LauncherHosting.ps1'
# The caller's side as a live run has it: Test-LauncherHosting's own parameters, attributes and all, then its variables.
$ast = [Management.Automation.Language.Parser]::ParseFile($dry.launcher, [ref]$null, [ref]$null)
$dry.caller = [scriptblock]::Create(@"
$($ast.ParamBlock.Extent.Text)
`$baselineAsked = `$false
. `$dry.setup
`$held = @{}; foreach (`$v in Get-Variable -Scope 0) { `$held[`$v.Name] = `$v.Value }
. `$dry.body
`$dry.done.leaks = @(Get-Variable -Scope 0 | Where-Object { `$_.Name -notin 'held', 'v', 'matches', '_', 'PSItem', 'null', '?', '^', '`$', 'foreach', 'switch', 'input', 'args', 'Error', 'StackTrace', 'LASTEXITCODE', 'PSBoundParameters', 'PSScriptRoot', 'PSCommandPath', 'MyInvocation' } |
    Where-Object { !`$dry.allowed[`$_.Name] -and (!`$held.ContainsKey(`$_.Name) -or ![object]::Equals(`$held[`$_.Name], `$_.Value)) } | ForEach-Object Name)
"@)

# The replaced functions. An alias wins over a function of the same name, so the scripts stay as they are.
function Dry-Tell([string]$who, [string]$command, [string]$pattern, [int]$seconds) {
    foreach ($key in "$who|$command", "$who|$(($command -split ' ')[0..1] -join ' ')") {
        if ($dry.answers[$key].Count) { $dry.last[$key] = $dry.answers[$key].Dequeue() }
        if ($dry.last[$key]) { return $dry.last[$key] }
    }
    if ($command -like 'tryentry*') { $dry.spawn = New-DrySpawn 'solo'; $dry.records = $dry.spawn.Records }
    if ($command -like 'dev leave*') { return 'dev: done left gen=g1' }
    "dev: done $($command -replace '^dev ', '')"
}
# Case g: the part's made records stand in for the live ones.
function Dry-BeginPart([string]$part) { $dry.spawn = New-DrySpawn $part; $dry.records = $dry.spawn.Records }
function Dry-EnterRoom { $dry.spawn.Room }
function Dry-Room([string]$who) { if ($dry.spawn) { $dry.spawn.Room } else { '' } }
function Dry-Address { 'dungeon=d0001 seed=1' }
function Dry-PartLog([string]$who) { $dry.spawn.Logs[$who] }
function Dry-Sample([string]$label) { "$label-1" }
function Dry-Damaged { $true }
function Dry-MhMaps { 'mhmap id=ma_0101_A_mns_01', 'mhmap id=ma_0101_A_mns_02' }
function Dry-Record([string]$who, [string]$pattern = '.') { @($dry.records[$who] | Where-Object { $_ -match $pattern }) }
function Dry-Keep([string]$tag) {
    if ($tag -like 'spawn-*') { foreach ($w in 'P1', 'P2', 'server') { [IO.File]::WriteAllLines((Join-Path $ctx.EvidenceDir "combat-$tag-$w.log"), [string[]]$dry.records[$w]) }; return }
    $from = if ($tag -eq 'aggro') { $dry.aggro } else { $dry.trigger }
    foreach ($w in 'P1', 'P2', 'server') {
        $file = Join-Path $from "combat-$tag-$w.log"
        if (!(Test-Path -LiteralPath $file)) { continue }
        $lines = [IO.File]::ReadAllLines($file)
        if ($dry.forget -and $tag -eq 'trigger') { $lines = @($lines | Where-Object { $_ -notmatch $dry.forget }) }
        [IO.File]::WriteAllLines((Join-Path $ctx.EvidenceDir "combat-$tag-$w.log"), [string[]]$lines)
    }
}
function Dry-Check([string]$name, [bool]$ok, [string]$detail) { [void]$checks.Add([ordered]@{ check = $name; passed = $ok; detail = $detail }) }
function Dry-Nothing { }
# The pin corrections grow as they do live: one more of the recorded ones each time the log is read.
function Dry-ServerLog { $dry.pins++; @($dry.pinLines | Select-Object -First ($dry.pins - 1)) }
function Dry-True { $true }
function Dry-Empty { @() }
function Dry-Hashes { @{} }
function Dry-False { $false }
function Dry-LogCheck { [pscustomobject]@{ Lines = 1; Errors = 0; Exceptions = 0; Ok = $true; First = '' } }
function Dry-Text { param($Context, $Text) $Text }
function Dry-ReadLog { param($Path)
    # P2's game log is cleared when the second game is set up, so its lines come from the part's made ones.
    if ($dry.spawn -and $Path -like '*Dual\Guest\BepInEx\LogOutput.log') { return $dry.spawn.Logs.P2 }
    if (Test-Path -LiteralPath $Path) { Get-Content -LiteralPath $Path } }
$replaced = @{ Tell = 'Dry-Tell'; Record = 'Dry-Record'; 'Keep-Records' = 'Dry-Keep'; Check = 'Dry-Check'; 'Test-NoahLog' = 'Dry-LogCheck'; 'Failed-Since' = 'Dry-False'; 'Save-Hashes' = 'Dry-Hashes'
    Follows = 'Dry-True'; 'Format-ServerEvidenceText' = 'Dry-Text'; 'Read-ServerLogLines' = 'Dry-ReadLog'; Games = 'Dry-Empty'; Servers = 'Dry-Empty'; ServerLog = 'Dry-ServerLog' }
foreach ($n in 'Send-Driver', 'Capture-Sandbox', 'Wait-ServerCondition', 'Wait-Play', 'Start-Sleep', 'Step', 'Host-Both', 'Start-Run', 'Close-P2', 'Stop-Hosting', 'Clear-Drivers', 'Restore-Drivers') { $replaced[$n] = 'Dry-Nothing' }

function Add-Answer([string]$who, [string]$command, [string]$reply) {
    foreach ($key in "$who|$command", "$who|$(($command -split ' ')[0..1] -join ' ')") {
        if (!$dry.answers[$key]) { $dry.answers[$key] = [Collections.Generic.Queue[string]]::new() }
        $dry.answers[$key].Enqueue($reply)
    }
}

$dry.setup = {
    $root = $dry.temp
    $testRoot = Join-Path $root 'SpacewarTest\Dual\Host'
    $serverCopy = Join-Path $root 'SpacewarTest\Dual\LauncherServer'
    $ctx = [pscustomobject]@{ Root = $root; EvidenceDir = (Join-Path $root 'evidence'); WorkDir = $root; ModErrorCount = 0; EarlySaves = $root; RealSaves = $root; ActiveProcesses = [Collections.ArrayList]::new() }
    $checks = [Collections.ArrayList]::new(); $failures = [Collections.ArrayList]::new(); $observed = [ordered]@{}
    $data = $root; $pictures = $root; $launcher = $null; $main = $null; $p2 = $null; $session = 'dry'; $saves = $root; $sessionDir = Join-Path $root 'session'
    $gameLogs = [ordered]@{ 'mod.log' = (Join-Path $testRoot 'mod.log') }; $guestLogs = [ordered]@{ 'mod.log' = (Join-Path $root 'guest-mod.log') }
}
$dry.body = {
    . (Join-Path $dry.scripts 'CombatSandbox.ps1')
    @(Test-NoahRunCompletion $request @($observed.completed)) | ForEach-Object { [void]$failures.Add($_) }
    $dry.done = @{ completed = @($observed.completed); requested = @($request.Items); failures = @($failures); checks = @($checks) }
}

try {
    foreach ($copy in 'Host', 'Guest', 'LauncherServer') {
        $c = Join-Path $dry.temp "SpacewarTest\Dual\$copy"
        foreach ($dll in 'NoahCoop\NoahCoop.dll', 'NoahTestDriver\NoahTestDriver.dll') { New-Item -ItemType Directory -Force (Split-Path "$c\BepInEx\plugins\$dll") | Out-Null; Set-Content -LiteralPath "$c\BepInEx\plugins\$dll" 'dry' }
        New-Item -ItemType Directory -Force "$c\SpacewarTest\GameDriver" | Out-Null
    }
    New-Item -ItemType Directory -Force (Join-Path $dry.temp 'evidence') | Out-Null
    foreach ($f in 'SaveData00.sav', 'SystemSave.sav') { Set-Content -LiteralPath (Join-Path $dry.temp $f) 'dry' }
    $wanted = @(if ($Cases -match 'e') { $dry.aggro }) + @(if ($Cases -match 'f') { $dry.trigger })
    foreach ($folder in $wanted) {
        foreach ($line in [IO.File]::ReadAllLines((Join-Path $folder 'steps.log'))) {
            if ($line -match '^\S+ (P1|P2|server): (.+?) -> (.+)$') { Add-Answer $Matches[1] $Matches[2] $Matches[3] }
        }
    }
    $dry.records = @{}
    $dry.pinLines = @(foreach ($folder in $wanted) { Get-ChildItem -LiteralPath $folder -Filter 'server-*.log' | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) } | Where-Object { $_ -match 'put back at its pin' } })
    foreach ($w in 'P1', 'P2', 'server') { $dry.records[$w] = @(foreach ($folder in $wanted) { Get-ChildItem -LiteralPath $folder -Filter "combat-*-$w.log" | ForEach-Object { [IO.File]::ReadAllLines($_.FullName) } }) }
    $traces = @{ 'LauncherServer' = '01-sandbox-driver-trace.log'; 'Host' = 'last-game-trace.log'; 'Guest' = 'sandbox-p2-trace.log' }
    foreach ($copy in $traces.Keys) {
        $lines = @(foreach ($folder in $wanted) { $f = Join-Path $folder $traces[$copy]; if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f } })
        Set-Content -LiteralPath (Join-Path $dry.temp "SpacewarTest\Dual\$copy\SpacewarTest\GameDriver\trace.log") $lines
    }
    if ($Cases -match 'k') { $replaced.Settle = 'Dry-Nothing' }
    if ($Cases -match 'g') {
        $replaced += @{ 'Begin-Part' = 'Dry-BeginPart'; 'Enter-Room' = 'Dry-EnterRoom'; Room = 'Dry-Room'; Address = 'Dry-Address'; 'Part-Log' = 'Dry-PartLog'; Sample = 'Dry-Sample'; 'Test-Damaged' = 'Dry-Damaged'; 'Enc-MhMaps' = 'Dry-MhMaps'; 'MapJump-And-Follow' = 'Dry-Nothing'; 'Answer-Windows' = 'Dry-Nothing'; 'Verify-Switch' = 'Dry-Nothing'; 'Use-Room' = 'Dry-Damaged' }
        $dry.spawn = New-DrySpawn 'waves1'
        Set-Content -LiteralPath (Join-Path $dry.temp 'SpacewarTest\Dual\Host\mod.log') $dry.spawn.Logs.P1
        Set-Content -LiteralPath (Join-Path $dry.temp 'SpacewarTest\Dual\Host\SpacewarTest\GameDriver\combat.log') (New-DrySpawn 'solo').Records.P1
    }
    foreach ($n in $replaced.Keys) { Set-Alias -Name $n -Value $replaced[$n] -Scope Script -Force }

    # What the caller holds before and after: only what CombatSandbox.ps1 and the files it loads set outside functions
    # may be new or changed.
    $allowed = @{}
    # The files CombatSandbox.ps1 loads at its top keep their parameter names in the caller: listed in the output.
    $fromLibraries = [Collections.Generic.List[string]]::new()
    $files = @(Join-Path $dry.scripts 'CombatSandbox.ps1')
    $files += [regex]::Matches((Get-Content -Raw $files[0]), '(?m)^\. "\$PSScriptRoot\\([\w-]+\.ps1)"') | ForEach-Object { Join-Path $dry.scripts $_.Groups[1].Value }
    foreach ($file in $files) {
        $tree = [Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
        if ($file -ne $files[0] -and $tree.ParamBlock) { foreach ($x in $tree.ParamBlock.Parameters) { $n = $x.Name.VariablePath.UserPath; $allowed[$n] = $true; $fromLibraries.Add("`$$n ($(Split-Path $file -Leaf))") } }
        foreach ($a in $tree.FindAll({ param($x) $x -is [Management.Automation.Language.AssignmentStatementAst] -or $x -is [Management.Automation.Language.ForEachStatementAst] }, $true)) {
            $up = $a.Parent; while ($up -and $up -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $up = $up.Parent }
            if ($up) { continue }
            $left = if ($a -is [Management.Automation.Language.ForEachStatementAst]) { $a.Variable } else { $a.Left }
            if ($left -is [Management.Automation.Language.VariableExpressionAst]) { $allowed[$left.VariablePath.UserPath -replace '^(script|global):', ''] = $true }
        }
    }
    $dry.allowed = $allowed
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $stopped = $null
    try { & $dry.caller -Part Sandbox -Cases $Cases } catch { $stopped = "$($_.Exception.Message) $(($_.ScriptStackTrace -split "`n")[0])" }
    $seconds = [int]$watch.Elapsed.TotalSeconds
    $controls = & { . (Join-Path $Scripts 'Assert-Run.ps1'); Test-NoahRunControls }
    "run request controls: $($controls.Count), failed: $(@($controls.Keys | Where-Object { !$controls[$_] }) -join ', ')"
    $problems = @($controls.Keys | Where-Object { !$controls[$_] } | ForEach-Object { "run request control: $_" }) + @(if ($stopped) { "stopped: $stopped" }) + @($dry.done.failures | Where-Object { $_ }) + @($dry.done.leaks | Where-Object { $_ } | ForEach-Object { "the caller's `$$_ was set or changed by the run" })
    "requested: $($dry.done.requested -join ' ')"
    "completed: $($dry.done.completed -join ' ')"
    $failed = @($dry.done.checks | Where-Object { $_ -and !$_.passed })
    "checks: $(@($dry.done.checks | Where-Object { $_ }).Count), of which $($failed.Count) failed on the recorded answers (listed, not counted):"
    $failed | ForEach-Object { "  $($_.check) - $("$($_.detail)" -replace '(?<=^.{160}).*')" }
    "library parameters that reach the caller: $($fromLibraries -join ', ')"
    $problems | ForEach-Object { "PROBLEM $_" }
    "DRY RUN $(if ($problems.Count) { 'FAIL' } else { 'PASS' }) in $seconds s"
    if ($problems.Count) { exit 1 }
} finally {
    Remove-Item -LiteralPath $dry.temp -Recurse -Force -ErrorAction SilentlyContinue
}
