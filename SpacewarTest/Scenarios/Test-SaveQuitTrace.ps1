# Replays the recorded sandbox evidence without starting a game or opening save files.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Assert-SaveQuit.ps1"

$fixtures = Join-Path $PSScriptRoot '../Evidence/v0.5.0-b-savequit'
$cases = @(
    @{ Id='162800'; Case='Room'; Expected='SEED_RESET' }
    @{ Id='163046'; Case='Room'; Expected='SEED_RESET' }
    @{ Id='162954'; Case='Combat'; Expected='VERIFIED' }
    @{ Id='163224'; Case='Boss'; Expected='RECOVERY_DEFECT' }
    @{ Id='141141'; Case='Room'; Expected='VERIFIED' }
    @{ Id='141715'; Case='Room'; Expected='VERIFIED' }
    @{ Id='141841'; Case='Room'; Expected='VERIFIED' }
    @{ Id='141432'; Case='Combat'; Expected='VERIFIED' }
    @{ Id='141534'; Case='Combat'; Expected='VERIFIED' }
    @{ Id='141619'; Case='Combat'; Expected='VERIFIED' }
    @{ Id='145012'; Case='Hurt'; Expected='VERIFIED' }
    @{ Id='150935'; Case='Chest'; Expected='VERIFIED' }
    @{ Id='151442'; Case='Enemies'; Expected='VERIFIED' }
    @{ Id='152041'; Case='GiveUp'; Expected='RECOVERY_DEFECT' }
    @{ Id='152338'; Case='Boss'; Expected='RECOVERY_DEFECT' }
)
foreach ($fixture in $cases) {
    $result = Assert-SaveQuit -Case $fixture.Case -Evidence (Join-Path $fixtures "20261216-$($fixture.Id)")
    if ($result -cne $fixture.Expected) {
        throw "Expected $($fixture.Expected) for $($fixture.Id), got $result"
    }
}

$mutations = @(
    @{ Id='163046'; File='run3-trace.log'; Pattern='facing=Right'; Replace='facing=Left'; Error='entrance pose' }
    @{ Id='162954'; File='steps.log'; Pattern='run1 mod log errors: 0'; Replace='missing'; Error='Missing run1 mod log check' }
    @{ Id='162800'; File='run2-trace.log'; Pattern='snapshot x=-1\.25 '; Replace='snapshot x=-2 '; Error='restored coordinate X' }
    @{ Id='162800'; File='run2-trace.log'; Pattern='facing=Left'; Replace='facing=Right'; Error='facing challenge' }
    @{ Id='162800'; File='run2-trace.log'; Pattern='gear=\[acc_0010\]'; Replace='gear=[]'; Error='Accessory mismatch' }
    @{ Id='162800'; File='save-dumps.txt'; Pattern='native Accessory\[0\]=acc_0010'; Replace='native Accessory[0]=other'; Error='Accessory mismatch' }
    @{ Id='162800'; File='save-dumps.txt'; Pattern='(native StageStatus\.DungeonList\[0\]\.StageList\[0\]\.Seed\._x=)\d+'; Replace='${1}GR.Xor96'; Error='Stage seed mismatch' }
    @{ Id='162800'; File='run2-trace.log'; Pattern='seed=0 '; Replace='seed=123 '; Error='Unexpected live seed' }
    @{ Id='141141'; File='steps.log'; Pattern='unchanged: True'; Replace='unchanged: False'; Error='integrity' }
    @{ Id='141141'; File='steps.log'; Pattern='run1 mod log errors: 0'; Replace='run1 mod log errors: 1'; Error='mod errors' }
    @{ Id='141141'; File='run1-server.log'; Pattern='path verified=True'; Replace='path verified=False'; Error='profile isolation' }
    @{ Id='141141'; File='run1-trace.log'; Pattern='UpdateSaveParam\(Any, False\)'; Replace='UpdateSaveParam(InitDungeon, False)'; Error='out-of-order' }
    @{ Id='141141'; File='run2-trace.log'; Pattern='savewhere: state=Main room=stg_0101_n/ma_0101_A_cry_3'; Replace='savewhere: state=Main room=stg_0101_n/ma_other'; Error='resume the cleared room' }
    @{ Id='141141'; File='run2-server.log'; Pattern='(Room checkpoint: stg_0101_n/ma_0101_A_cry_3 saved to slot 1): True'; Replace='$1: False'; Error='no successful checkpoint' }
    @{ Id='141141'; File='save-dumps.txt'; Pattern='native StageStatus\.DungeonSeed=\d+'; Replace='native StageStatus.DungeonSeed=0'; Error='dungeon seed' }
    @{ Id='141432'; File='run1-trace.log'; Pattern='disabledView=True'; Replace='disabledView=False'; Error='did not block' }
    @{ Id='145012'; File='run2-trace.log'; Pattern='SAVE noah hp 30/120'; Replace='SAVE noah hp 120/120'; Error='before the server refill' }
    @{ Id='150935'; File='run2-trace.log'; Pattern='item=idr0004'; Replace='item=idr0003'; Error='chest drop' }
    @{ Id='151442'; File='run2-trace.log'; Pattern='0 living enemies'; Replace='1 living enemies'; Error='Defeated enemies returned' }
    @{ Id='152041'; File='run2-trace.log'; Pattern='Game\.ResultMenu'; Replace='Game.DialogMenu'; Error='out-of-order' }
    @{ Id='152338'; File='run3-trace.log'; Pattern='savewhere: state=Main room=stg_0203_nb_02/ '; Replace='savewhere: state=Main room=stg_0203_nb_02/ma_other '; Error='expected direct boss recovery defect' }
    @{ Id='152338'; File='save-dumps.txt'; Pattern='native GlobalByteFlag\[7\]\.Val=3'; Replace='native GlobalByteFlag[7].Val=9'; Error='Boss credit' }
)

$scratch = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "noah-savequit-$([guid]::NewGuid())")).FullName
try {
    foreach ($mutation in $mutations) {
        $fixture = $cases | Where-Object Id -eq $mutation.Id
        $source = Join-Path $fixtures "20261216-$($fixture.Id)"
        $names = @('steps.log','run1-trace.log','run1-server.log')
        if ($fixture.Case -ne 'Combat') {
            $names += @('run2-trace.log','run2-server.log','run3-trace.log','run3-server.log','save-dumps.txt')
        }
        foreach ($name in $names) {
            Copy-Item -LiteralPath (Join-Path $source $name) -Destination (Join-Path $scratch $name) -Force
        }
        $file = Join-Path $scratch $mutation.File
        $original = Get-Content -LiteralPath $file -Raw
        $changed = $original -creplace $mutation.Pattern, $mutation.Replace
        if ($original -ceq $changed) { throw "Mutation matched no data in $($mutation.Id)/$($mutation.File)" }
        Set-Content -LiteralPath $file -Value $changed -NoNewline
        $failure = try {
            $null = Assert-SaveQuit -Evidence $scratch -Case $fixture.Case
            ''
        } catch {
            $_.Exception.Message
        }
        if ($failure -cnotmatch $mutation.Error) {
            throw "Expected '$($mutation.Error)' for $($mutation.Id)/$($mutation.File), got '$failure'"
        }
    }
} finally {
    foreach ($name in @('steps.log','run1-trace.log','run1-server.log','run2-trace.log','run2-server.log','run3-trace.log','run3-server.log','save-dumps.txt')) {
        $file = Join-Path $scratch $name
        if (Test-Path -LiteralPath $file -PathType Leaf) { [IO.File]::Delete($file) }
    }
    [IO.Directory]::Delete($scratch)
}

$cases | Group-Object Expected | ForEach-Object { Write-Output "$($_.Name) $($_.Count)" }
Write-Output "Checked $($cases.Count) recorded probes and rejected $($mutations.Count) altered probes."
