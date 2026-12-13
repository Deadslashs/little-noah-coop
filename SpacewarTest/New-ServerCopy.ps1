# v0.5.0-b: builds the server's own game copy in SpacewarTest\Dual\Server.
# Game files are hard links to the installed game (no extra disk space; the game never writes
# them). BepInEx and its loader are real copies, so the server's logs and config stay its own.
# globalgamemanagers is a real copy with Unity's "Disable Unity Audio" setting turned on: the
# server then never starts its sound system, opens no audio device and never shows in Windows'
# volume mixer. Unity 2020.3 cannot turn audio off at run time, so this is done in the file.
# Run again after a game update; -Force rebuilds the copy. Testing and launcher use only.
param([switch]$Force)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$host1 = Join-Path $root 'SpacewarTest\Dual\Host'   # proven BepInEx setup for test copies
$dest = Join-Path $root 'SpacewarTest\Dual\Server'
if (Get-Process LittleNoah -EA 0 | ? { $_.Path -like "$dest\*" }) { throw 'The server copy is running. Stop it first.' }

# Reads Unity's serialized globalgamemanagers (format 22, Unity 2020.3) and returns the offset of
# AudioManager.m_DisableAudio, checking the fields around it so a different layout is refused.
function Find-DisableAudio([byte[]]$b) {
    function BE32($o) { ([uint32]$b[$o] -shl 24) -bor ([uint32]$b[$o + 1] -shl 16) -bor ([uint32]$b[$o + 2] -shl 8) -bor $b[$o + 3] }
    if ((BE32 8) -ne 22) { throw "globalgamemanagers format $(BE32 8) is not 22; the game was updated. Check the layout before patching." }
    $dataOff = [uint64](BE32 32) * 4294967296 + (BE32 36)
    $o = 48; while ($b[$o] -ne 0) { $o++ }
    $unity = [Text.Encoding]::ASCII.GetString($b, 48, $o - 48); $o += 5
    if ($b[$o]) { throw 'globalgamemanagers has type trees; layout not handled.' }; $o++
    $types = @(); $n = [BitConverter]::ToInt32($b, $o); $o += 4
    for ($i = 0; $i -lt $n; $i++) { $cid = [BitConverter]::ToInt32($b, $o); $o += 7; if ($cid -eq 114) { $o += 16 }; $o += 16; $types += $cid }
    $n = [BitConverter]::ToInt32($b, $o); $o += 4
    for ($i = 0; $i -lt $n; $i++) {
        $o = ($o + 3) -band -bnot 3
        $start = [BitConverter]::ToInt64($b, $o + 8); $len = [BitConverter]::ToUInt32($b, $o + 16); $cid = $types[[BitConverter]::ToInt32($b, $o + 20)]; $o += 24
        if ($cid -ne 11) { continue }   # 11 = AudioManager
        $p = [int]($dataOff + $start)
        # volume, rolloff, doppler, speaker mode, sample rate, DSP buffer, virtual voices, real voices,
        # then two empty plugin-name strings, then m_DisableAudio and m_VirtualizeEffects.
        if ($len -ne 48 -or [BitConverter]::ToInt32($b, $p + 32) -ne 0 -or [BitConverter]::ToInt32($b, $p + 36) -ne 0) { throw "AudioManager layout unexpected (size $len)." }
        return [pscustomobject]@{ Offset = $p + 40; Unity = $unity }
    }
    throw 'AudioManager not found in globalgamemanagers.'
}

if ($Force -and (Test-Path $dest)) { Remove-Item -Recurse -Force $dest }
New-Item -ItemType Directory -Force $dest | Out-Null
$linked = 0
foreach ($item in 'LittleNoah.exe', 'UnityPlayer.dll', 'GameAssembly.dll', 'baselib.dll', 'UnityCrashHandler64.exe', 'LittleNoah_Data') {
    $src = Join-Path $root $item
    foreach ($f in @(if ((Get-Item $src).PSIsContainer) { Get-ChildItem $src -Recurse -File } else { Get-Item $src })) {
        $rel = $f.FullName.Substring($root.Length + 1)
        if ($rel -eq 'LittleNoah_Data\globalgamemanagers') { continue }
        $to = Join-Path $dest $rel
        if (Test-Path $to) { continue }
        New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
        New-Item -ItemType HardLink -Path $to -Target $f.FullName | Out-Null; $linked++
    }
}
# Loader and runtime: real copies. Logs, caches of other copies and test saves are left out.
foreach ($item in 'winhttp.dll', 'doorstop_config.ini') { Copy-Item (Join-Path $host1 $item) (Join-Path $dest $item) -Force }
foreach ($dir in 'dotnet', 'BepInEx') {
    robocopy (Join-Path $host1 $dir) (Join-Path $dest $dir) /E /NFL /NDL /NJH /NJS /NP /XF *.log /XD plugins | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying $dir failed (robocopy $LASTEXITCODE)." }
}
foreach ($p in 'NoahCoop', 'NoahTestDriver') { New-Item -ItemType Directory -Force "$dest\BepInEx\plugins\$p" | Out-Null }
Copy-Item "$root\BepInEx\plugins\NoahCoop\NoahCoop.dll" "$dest\BepInEx\plugins\NoahCoop\" -Force

# Audio off.
$gg = Join-Path $dest 'LittleNoah_Data\globalgamemanagers'
$b = [IO.File]::ReadAllBytes((Join-Path $root 'LittleNoah_Data\globalgamemanagers'))
$at = Find-DisableAudio $b
$b[$at.Offset] = 1
Remove-Item $gg -Force -EA 0
[IO.File]::WriteAllBytes($gg, $b)
$check = [IO.File]::ReadAllBytes($gg)
if ($check[(Find-DisableAudio $check).Offset] -ne 1) { throw 'Audio flag did not stick.' }
"Server copy ready: $dest ($linked files linked, Unity $($at.Unity), audio disabled at byte $($at.Offset))."
