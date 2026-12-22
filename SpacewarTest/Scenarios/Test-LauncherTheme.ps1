# Windows PowerShell 5.1, after NoahCoopLauncher/Build.ps1. No game launch or deployment.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
. "$root\NoahCoopLauncher\DevelopmentVersion.ps1"
$fixture = @"
const serverMiles=[
 {v:'v0.5.1-b',t:'Two clients',s:'now'}];
const work={
 now:[
 {"h":"01 \u00b7 First","c":[100,[]]},
 {"h":"02 \u00b7 Second","c":[100,[]]},
 {"h":"03 \u00b7 Third","c":[50,[]]},
 {"h":"04 \u00b7 Fourth","c":[0,[]]}],
};
"@
function Check-Progress([string]$html,[int]$step) {
    $r = Get-RoadmapDevelopmentProgress $html
    if ($r.Milestone -ne 'v0.5.1-b' -or $r.Step -ne $step -or $r.Total -ne 4) { throw "Unexpected progress for step $step" }
}
Check-Progress $fixture 2
Check-Progress ($fixture.Replace('[50,','[100,')) 3
Check-Progress ($fixture.Replace('[0,','[100,')) 2
Check-Progress ($fixture.Replace('[50,','[100,').Replace('[0,','[100,')) 4
if (Get-RoadmapDevelopmentProgress ($fixture.Replace('03 ','01 '))) { throw 'Accepted a duplicate step' }

Add-Type -AssemblyName System.Drawing
$assembly = [Reflection.Assembly]::LoadFile("$root\NoahCoopLauncher\bin\NoahCoopLauncher.exe")
$type = $assembly.GetType('GameMenuArt',$true)
$load = $type.GetMethod('Load',[Reflection.BindingFlags]'Static,NonPublic')
$read = $type.GetMethod('Image',[Reflection.BindingFlags]'Instance,NonPublic')
$add = $type.GetMethod('AddFonts',[Reflection.BindingFlags]'Instance,NonPublic')
$cache = Join-Path ([IO.Path]::GetTempPath()) ('noah-theme-' + [guid]::NewGuid().ToString('N'))
# Raw top-down BGRA pixels from the original roadmap sources.
$expected = @{
    UI_bg_dialog_a00_0='02f344f0235fc7f02dc69e6632339de5fa3b361ecd9aeef6e1bc29273b0d97a4'
    UI_bg_dialog_a00_2='66c3b1b64d381d552953d7df09365b39e058ef15197563b3facceabcab8ce2ef'
    UI_bg_dialog_a00_4='0078131d931146cf3887ab7e294c25ecc91d3f72dbb040c88639e55479f4740e'
    UI_portrait_noa_smile='570047af505f9704795b398ef3f420ef83856c09e0bdd8c32bc7a742ab89a459'
    UI_tab_normal='4f12fe9130400db2beba5801cdcbe157cd32a6e28274bc32955b1320f92b2f35'
    UI_tab_selected='580550cac80e0fdef29e29aa33251b7be252425a35a2bfc50899a426bde1ccde'
    UI_titlelogo_en='ea0b528ee1b7147512f903b95c5371a1e7be87c9b7a384b37ce35fc2796ca248'
    still008='f2ea2cccde24b7773669d59ac3fcab0e1450c12988d9e26abe205c5c69eb4d5f'
}
$fonts = [Drawing.Text.PrivateFontCollection]::new()
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $art = $load.Invoke($null,@([string]$root,[string]$cache))
    if (!$art) { throw 'Installed game bundle not recognized' }
    $add.Invoke($art,@($fonts))
    foreach ($font in 'FOT-Humming Std E','FOT-SeuratCapie Pro B') {
        if ($fonts.Families.Name -notcontains $font) { throw "Missing $font" }
    }
    foreach ($key in $expected.Keys) {
        $image = $read.Invoke($art,@("$key.png"))
        $rect = [Drawing.Rectangle]::new(0,0,$image.Width,$image.Height)
        $bits = $image.LockBits($rect,[Drawing.Imaging.ImageLockMode]::ReadOnly,$image.PixelFormat)
        try {
            $pixels = New-Object byte[] ($bits.Stride * $bits.Height)
            [Runtime.InteropServices.Marshal]::Copy($bits.Scan0,$pixels,0,$pixels.Length)
            if ([BitConverter]::ToString($sha.ComputeHash($pixels)).Replace('-','') -ne $expected[$key]) { throw "Wrong pixels for $key" }
        } finally { $image.UnlockBits($bits); $image.Dispose() }
    }
    $saved = $load.Invoke($null,@([string]$cache,[string]$cache))
    if (!$saved) { throw 'Cache did not work without the source' }
    $saved.Dispose()
    $file = Get-ChildItem -LiteralPath $cache -Filter '*.bin' -File
    $stream = $file.OpenWrite()
    try { $stream.WriteByte(0) } finally { $stream.Dispose() }
    if ($load.Invoke($null,@([string]$cache,[string]$cache))) { throw 'Corrupt data accepted' }
    $restored = $load.Invoke($null,@([string]$root,[string]$cache))
    if (!$restored -or (Get-FileHash $file.FullName).Hash -ne $file.BaseName) { throw 'Cache repair failed' }
    $restored.Dispose()
    Write-Host 'PASS roadmap step progression and gaps, eight menu images, two fonts, cold and warm loads, corruption and repair'
} finally {
    $fonts.Dispose()
    if ($art) { $art.Dispose() }
    $sha.Dispose()
    if (Test-Path -LiteralPath $cache) { Get-ChildItem -LiteralPath $cache -File -Filter "*.bin" | Remove-Item -Force }
    if (Test-Path -LiteralPath $cache) { [IO.Directory]::Delete($cache) }
}
