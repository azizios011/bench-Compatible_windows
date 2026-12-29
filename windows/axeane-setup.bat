@echo off
setlocal

set "RAW=https://raw.githubusercontent.com/azizios011/bench-Compatible_windows/bench-6.1.0"

:MENU
cls
echo ========================================================
echo   Axeane Setup
echo ========================================================
echo  [1] Install   (downloads the latest Install-AxeaneWsl.ps1)
echo  [2] Uninstall (downloads the latest Uninstall-AxeaneWsl.ps1)
echo  [0] Exit
echo --------------------------------------------------------
set "CHOICE="
set /p "CHOICE=Choose an option: "

if "%CHOICE%"=="1" set "SCRIPT=Install-AxeaneWsl.ps1" & goto RUN
if "%CHOICE%"=="2" set "SCRIPT=Uninstall-AxeaneWsl.ps1" & goto RUN
if "%CHOICE%"=="0" exit /b 0
goto MENU

:RUN
rem Work from TEMP: the uninstaller deletes the .axeane folder, including this file.
cd /d "%TEMP%"
rem Keep this as one block so cmd has read all of it before the file is deleted.
(
    powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol='Tls12'; Invoke-WebRequest -UseBasicParsing -Uri '%RAW%/%SCRIPT%' -OutFile '%SCRIPT%'" && powershell -NoProfile -ExecutionPolicy Bypass -File ".\%SCRIPT%"
    pause
    exit /b
)
