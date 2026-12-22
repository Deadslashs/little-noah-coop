$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$obj = Join-Path $PSScriptRoot 'obj/package'
$bin = Join-Path $PSScriptRoot 'bin'
New-Item -ItemType Directory -Force -Path $obj,$bin | Out-Null
dotnet build "$root/NoahCoop/NoahCoop.csproj" -c Release -p:SkipDeploy=true "-p:GameDir=$root"
if ($LASTEXITCODE) { throw 'Plugin build failed' }

# Freeze the same bytes for hashing, embedding and packaging.
$dll = Join-Path $obj 'NoahCoop.dll'
Copy-Item "$root/NoahCoop/bin/Release/net6.0/NoahCoop.dll" $dll -Force
$version = (Get-Item $dll).VersionInfo.FileVersion
if ($version -notmatch '^\d+\.\d+\.\d+$' -or ([version]$version).ToString() -ne $version) {
    throw 'Plugin.Version must be major.minor.patch'
}
$hash = (Get-FileHash $dll -Algorithm SHA256).Hash
. (Join-Path $PSScriptRoot 'DevelopmentVersion.ps1')
$development = Get-LauncherDevelopmentVersion $root
$gitTrackedChanges = $development.GitTrackedChanges.ToString().ToLowerInvariant()
$info = Join-Path $obj 'BuildInfo.g.cs'
@"
internal static class BuildInfo {
    internal const string Version = "$version";
    internal const string Sha256 = "$hash";
    internal const string DevelopmentMilestone = "$($development.Milestone)";
    internal const int DevelopmentStep = $($development.Step);
    internal const bool DevelopmentComplete = $($development.Complete.ToString().ToLowerInvariant());
    internal const string RoadmapSource = "$($development.RoadmapSource)";
    internal const string GitCommit = "$($development.GitCommit)";
    internal const bool GitTrackedChanges = $gitTrackedChanges;
}
"@ | Set-Content $info -Encoding ASCII

$exe = Join-Path $obj 'NoahCoopLauncher.exe'
$sources = (Get-ChildItem $PSScriptRoot -Filter '*.cs' -File).FullName
& "$env:SystemRoot/Microsoft.NET/Framework64/v4.0.30319/csc.exe" /nologo /target:winexe /platform:x64 /optimize+ "/out:$exe" `
    /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Runtime.Serialization.dll `
    "/resource:$PSScriptRoot/Runtime793.txt,Runtime793" "/resource:$PSScriptRoot/PluginVersions.txt,PluginVersions" `
    "/resource:$dll,BundledPlugin" $info $sources
if ($LASTEXITCODE) { throw 'Launcher build failed' }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = Join-Path $bin "NoahCoop-$version-Windows-x64.zip"
$temp = "$obj/$([guid]::NewGuid()).zip"
$archive = [IO.Compression.ZipFile]::Open($temp, 'Create')
try {
    [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$exe,'NoahCoopLauncher.exe') | Out-Null
    [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$dll,'BepInEx/plugins/NoahCoop/NoahCoop.dll') | Out-Null
} finally { $archive.Dispose() }
Move-Item $temp $zip -Force
Copy-Item $exe $bin -Force
Write-Host "Packaged $zip (plugin SHA-256 $hash)"
