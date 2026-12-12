@echo off
cd /d "%~dp0"
if not exist "%ProgramFiles(x86)%\Steam\steam.exe" (
    echo Installing Steam inside Windows Sandbox...
    start /wait "" "C:\SpacewarClient\SteamSetup.exe" /S
)
if not exist "%ProgramFiles(x86)%\Steam\steam.exe" (
    echo Steam installation did not complete.
    pause
    exit /b 1
)
start "" "%ProgramFiles(x86)%\Steam\steam.exe"
:again
echo Sign in to Steam HERE with your second account, which must be friends with the host.
echo Wait for the Steam Library to open, then press any key here.
pause >nul
if not exist C:\SpacewarHost\lobby.txt (
    echo Waiting for the host to create the test lobby.
    goto again
)
C:\SpacewarClient\Probe.exe guest C:\SpacewarGuest\guest.log C:\SpacewarHost\lobby.txt
if errorlevel 1 goto again
