$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$exe = Join-Path $PSScriptRoot 'bin/NoahCoopLauncher.exe'
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
$version = $assembly.GetName().Version.ToString(3)
$zip = Join-Path $PSScriptRoot "bin/NoahCoop-$version-Windows-x64.zip"
[string]$root = Join-Path $PSScriptRoot "obj/test-$([guid]::NewGuid())"
$dll = Join-Path $root 'BepInEx/plugins/NoahCoop/NoahCoop.dll'
$type = $assembly.GetType('ModInstall', $true)
$inspect = $type.GetMethod('Inspect', [Reflection.BindingFlags]'Static,NonPublic')
$prepare = $type.GetMethod('Prepare', [Reflection.BindingFlags]'Instance,NonPublic')
function Invoke-PluginCheck([bool]$dev) {
    $state = $inspect.Invoke($null, @($root,$dev))
    $prepare.Invoke($state, @($root))
}
function Assert-DevBlocked {
    try { Invoke-PluginCheck $true }
    catch {
        if ($_.Exception.GetBaseException().Message -like 'Development mode needs*') { return }
        throw
    }
    throw 'Development mode accepted an invalid install'
}
[IO.Compression.ZipFile]::ExtractToDirectory($zip, $root)
try {
    if ((Get-FileHash "$root/NoahCoopLauncher.exe").Hash -ne (Get-FileHash $exe).Hash) { throw 'Launcher mismatch' }
    $hash = (Get-FileHash $dll).Hash
    if ((Get-Item $dll).VersionInfo.FileVersion -ne $version -or
        $hash -ne $assembly.GetType('BuildInfo').GetField('Sha256','Static,NonPublic').GetRawConstantValue()) {
        throw 'Generated version or hash mismatch'
    }
    if ((Invoke-PluginCheck $false) -ne $version) { throw 'Release mismatch' }
    [IO.File]::AppendAllText($dll, 'local')
    $local = (Get-FileHash $dll).Hash
    if ((Invoke-PluginCheck $true) -ne $version -or (Get-FileHash $dll).Hash -ne $local) { throw 'Local build replaced' }
    Copy-Item $dll "$dll.extra.dll"
    Assert-DevBlocked
    if (!(Test-Path "$dll.extra.dll")) { throw 'Development mode disabled a duplicate' }
    Invoke-PluginCheck $false | Out-Null
    if ((Get-FileHash $dll).Hash -ne $hash -or (Test-Path "$dll.extra.dll")) { throw 'Release repair failed' }
    # Exercise a local build whose version actually differs from the launcher.
    $fixture = Join-Path $root 'Fixture.cs'
    '[assembly: System.Reflection.AssemblyFileVersion("9.8.7")] public class Fixture {}' |
        Set-Content -LiteralPath $fixture -Encoding ASCII
    & "$env:SystemRoot/Microsoft.NET/Framework64/v4.0.30319/csc.exe" /nologo /target:library "/out:$dll" $fixture
    if ($LASTEXITCODE -or (Invoke-PluginCheck $true) -ne '9.8.7') { throw 'Wrong local version' }
    Remove-Item -LiteralPath $dll
    Assert-DevBlocked
    if (Test-Path $dll) { throw 'Development mode installed the bundle' }
    [IO.File]::WriteAllText($dll, 'invalid')
    Assert-DevBlocked
    if ([IO.File]::ReadAllText($dll) -ne 'invalid') { throw 'Development mode changed invalid file' }
    Invoke-PluginCheck $false | Out-Null
    if ((Get-FileHash $dll).Hash -ne $hash) { throw 'Bundle mismatch' }
    Write-Host "PASS v$version package, development preservation and release repair"
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force
}
