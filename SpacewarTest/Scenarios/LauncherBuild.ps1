# Launcher scenarios use a separate build, never the executable beside LittleNoah.exe.
function Resolve-LauncherTestBuild {
    param([string]$BuildDirectory, [switch]$LauncherOnly, [string]$Launcher)
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    if (!$BuildDirectory -and !$Launcher) {
        & (Join-Path $root 'NoahCoopLauncher\Build.ps1') | Out-Host
        $BuildDirectory = Join-Path $root 'NoahCoopLauncher\obj\package'
        if (!$LauncherOnly) {
            $driver = Join-Path $root 'SpacewarTest\GameDriver'
            dotnet build (Join-Path $driver 'NoahTestDriver.csproj') -c Release -p:SkipDeploy=true "-p:GameDir=$root" | Out-Host
            if ($LASTEXITCODE) { throw 'Test driver build failed' }
            # Keep the driver out of the launcher package and the installed game.
            $stage = Join-Path $root 'NoahCoopLauncher\obj\launcher-tests'
            New-Item -ItemType Directory -Force -Path $stage | Out-Null
            foreach ($file in 'NoahCoopLauncher.exe','NoahCoop.dll') {
                Copy-Item -LiteralPath (Join-Path $BuildDirectory $file) -Destination $stage -Force
            }
            Copy-Item -LiteralPath (Join-Path $driver 'bin\Release\net6.0\NoahTestDriver.dll') -Destination $stage -Force
            $BuildDirectory = $stage
        }
    }
    if ($BuildDirectory) { $BuildDirectory = (Resolve-Path -LiteralPath $BuildDirectory).Path }
    if (!$Launcher) { $Launcher = Join-Path $BuildDirectory 'NoahCoopLauncher.exe' }
    $Launcher = (Resolve-Path -LiteralPath $Launcher).Path
    if ($Launcher -eq (Join-Path $root 'NoahCoopLauncher.exe')) { throw 'Use the project test build, not the installed launcher.' }
    # Load bytes so this check never locks the candidate executable.
    $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($Launcher))
    if (!$assembly.GetType('GameMenuArt') -or !$assembly.GetType('BuildInfo').GetField('DevelopmentStep', [Reflection.BindingFlags]'Static,NonPublic')) {
        throw "Rebuild the launcher with installed game artwork and roadmap step tracking: $Launcher"
    }
    if (!$LauncherOnly -and $BuildDirectory) {
        foreach ($file in 'NoahCoop.dll','NoahTestDriver.dll') {
            if (!(Test-Path -LiteralPath (Join-Path $BuildDirectory $file) -PathType Leaf)) { throw "Missing $file in $BuildDirectory" }
        }
    }
    [pscustomobject]@{ Directory = $BuildDirectory; Launcher = $Launcher }
}
