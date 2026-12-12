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
echo.
echo Sign in to Steam in the window that opens, with your SECOND account
echo (it must be friends with the host). Nothing else to do here: this
echo window keeps retrying and joins the host's lobby once you're signed in.
echo.
:again
if not exist C:\SpacewarHost\lobby.txt (
    echo Waiting for the host to create the test lobby...
    timeout /t 5 /nobreak >nul
    goto again
)
C:\SpacewarClient\Probe.exe guest C:\SpacewarGuest\guest.log C:\SpacewarHost\lobby.txt
if errorlevel 1 goto retry
echo Joined and finished. You can close the sandbox.
goto :eof
:retry
echo Not joined yet, Steam may still be signing in. Retrying in 10 seconds...
timeout /t 10 /nobreak >nul
goto again
