@echo off
cd /d "%~dp0"
if not exist "client\steam_api64.dll" copy /y "..\LittleNoah_Data\Plugins\x86_64\steam_api64.dll" "client\steam_api64.dll" >nul
if not exist "client\steam_api64.dll" (
    echo Extract the SpacewarTest folder beside LittleNoah.exe first.
    pause
    exit /b 1
)
"%~dp0RunTest.exe" --p2
pause

