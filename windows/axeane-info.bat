@echo off
setlocal EnableDelayedExpansion

set "BASE_DIR=%USERPROFILE%\.axeane"
set "SELECTED_FILE="

if not exist "%BASE_DIR%" (
    echo Folder not found: "%BASE_DIR%"
    pause
    exit /b 1
)

:MENU
cls
echo ========================================================
echo   Axeane Info Reader
echo ========================================================
if defined SELECTED_FILE (
    echo Active file: %SELECTED_FILE%
) else (
    echo Active file: [Newest .json in %BASE_DIR%]
)
echo --------------------------------------------------------
echo  [1] Show everything (one per line)
echo  [2] Pick a value to print
echo  [3] Copy adminPassword to clipboard
echo  [4] Copy mariaDbPassword to clipboard
echo  [5] Copy linuxPassword to clipboard
echo  [6] List info files
echo  [7] Select a specific .json file
echo  [8] Use newest .json file (default)
echo  [0] Exit
echo --------------------------------------------------------
set /p "CHOICE=Choose an option: "

if "%CHOICE%"=="1" goto SHOW_ALL
if "%CHOICE%"=="2" goto PICK_VALUE
if "%CHOICE%"=="3" goto COPY_ADMIN
if "%CHOICE%"=="4" goto COPY_MARIADB
if "%CHOICE%"=="5" goto COPY_LINUX
if "%CHOICE%"=="6" goto LIST_FILES
if "%CHOICE%"=="7" goto SELECT_FILE
if "%CHOICE%"=="8" set "SELECTED_FILE=" & goto MENU
if "%CHOICE%"=="0" goto END
goto MENU

:SHOW_ALL
echo.
powershell -NoProfile -Command ^
  "$f = if ($env:SELECTED_FILE) { Get-Item -LiteralPath $env:SELECTED_FILE } else { Get-ChildItem \"$env:USERPROFILE\.axeane\*.json\" | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }; " ^
  "if (-not $f) { Write-Host 'No info file found.'; exit 1 }; " ^
  "$i = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json; " ^
  "$i.PSObject.Properties | ForEach-Object { '{0,-16}: {1}' -f $_.Name, ($_.Value -join ', ') }"
goto PAUSE_MENU

:PICK_VALUE
echo.
echo  1. distro          2. enterDistro     3. linuxUser
echo  4. linuxPassword   5. benchFolder     6. mariaDbUser
echo  7. mariaDbPassword 8. siteName        9. siteLogin
echo 10. adminPassword  11. urls
set /p "PROP_NUM=Enter number (1-11): "

set "PROP="
if "%PROP_NUM%"=="1"  set "PROP=distro"
if "%PROP_NUM%"=="2"  set "PROP=enterDistro"
if "%PROP_NUM%"=="3"  set "PROP=linuxUser"
if "%PROP_NUM%"=="4"  set "PROP=linuxPassword"
if "%PROP_NUM%"=="5"  set "PROP=benchFolder"
if "%PROP_NUM%"=="6"  set "PROP=mariaDbUser"
if "%PROP_NUM%"=="7"  set "PROP=mariaDbPassword"
if "%PROP_NUM%"=="8"  set "PROP=siteName"
if "%PROP_NUM%"=="9"  set "PROP=siteLogin"
if "%PROP_NUM%"=="10" set "PROP=adminPassword"
if "%PROP_NUM%"=="11" set "PROP=urls"

if not defined PROP (
    echo Invalid selection.
    goto PAUSE_MENU
)

powershell -NoProfile -Command ^
  "$f = if ($env:SELECTED_FILE) { Get-Item -LiteralPath $env:SELECTED_FILE } else { Get-ChildItem \"$env:USERPROFILE\.axeane\*.json\" | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }; " ^
  "if (-not $f) { Write-Host 'No info file found.'; exit 1 }; " ^
  "$i = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json; " ^
  "$val = $i.$env:PROP; " ^
  "if ($val -is [System.Array]) { $val -join ', ' } else { $val }"
goto PAUSE_MENU

:COPY_ADMIN
set "PROP=adminPassword"
goto COPY_TO_CLIPBOARD

:COPY_MARIADB
set "PROP=mariaDbPassword"
goto COPY_TO_CLIPBOARD

:COPY_LINUX
set "PROP=linuxPassword"
goto COPY_TO_CLIPBOARD

:COPY_TO_CLIPBOARD
echo.
powershell -NoProfile -Command ^
  "$f = if ($env:SELECTED_FILE) { Get-Item -LiteralPath $env:SELECTED_FILE } else { Get-ChildItem \"$env:USERPROFILE\.axeane\*.json\" | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }; " ^
  "if (-not $f) { Write-Host 'No info file found.'; exit 1 }; " ^
  "$i = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json; " ^
  "$val = $i.$env:PROP; " ^
  "if ([string]::IsNullOrEmpty([string]$val)) { Write-Host \"$env:PROP is empty or not saved.\" } else { $val | Set-Clipboard; Write-Host \"Copied $env:PROP to clipboard.\" }"
goto PAUSE_MENU

:LIST_FILES
echo.
powershell -NoProfile -Command ^
  "Get-ChildItem \"$env:USERPROFILE\.axeane\" | Select-Object Name, LastWriteTime | Format-Table -AutoSize"
goto PAUSE_MENU

:SELECT_FILE
echo.
powershell -NoProfile -Command ^
  "$files = Get-ChildItem \"$env:USERPROFILE\.axeane\*.json\" | Sort-Object LastWriteTime -Descending; " ^
  "for ($idx = 0; $idx -lt $files.Count; $idx++) { '{0}. {1}' -f ($idx + 1), $files[$idx].Name }"
set /p "FILE_IDX=Enter file number (or blank to cancel): "
if "%FILE_IDX%"=="" goto MENU

for /f "delims=" %%F in ('powershell -NoProfile -Command "$files = Get-ChildItem \"$env:USERPROFILE\.axeane\*.json\" | Sort-Object LastWriteTime -Descending; $i = [int]$env:FILE_IDX - 1; if ($i -ge 0 -and $i -lt $files.Count) { $files[$i].FullName }"') do (
    set "SELECTED_FILE=%%F"
)
goto MENU

:PAUSE_MENU
echo.
pause
goto MENU

:END
endlocal
exit /b 0