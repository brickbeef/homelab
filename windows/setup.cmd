@echo off
setlocal
rem Step 1: with no arguments, choose one-click, guided, or the walkthrough only.
rem With arguments (for example: setup.cmd -SkipWsl or setup.cmd -Guided), skip the menu.
if not "%~1"=="" goto run_args

:menu
cls
echo.
echo   Homelab setup - Step 1: how do you want to set it up?
echo.
echo   [1] One-click auto setup (runs everything automatically)
echo   [2] Guided setup (opens walkthrough in Notepad + steps through each phase)
echo   [3] Walkthrough only (opens walkthrough in Notepad for manual setup, runs nothing)
echo   [Q] Quit
echo.
set "CHOICE="
set /p "CHOICE=  Your choice: "
if "%CHOICE%"=="1" goto auto
if "%CHOICE%"=="2" goto guided
if "%CHOICE%"=="3" goto walkthrough
if /i "%CHOICE%"=="Q" goto quit
echo.
echo   Please type 1, 2, 3 or Q.
pause
goto menu

:auto
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1"
goto done

:guided
call :open_walkthrough
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" -Guided
goto done

:walkthrough
call :open_walkthrough
echo.
echo   The walkthrough is open in Notepad. Nothing was installed or changed.
echo.
pause
exit /b 0

:quit
echo.
echo   Quit. Nothing was installed or changed.
exit /b 0

:run_args
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
goto done

:done
set EXITCODE=%ERRORLEVEL%
echo.
if not "%EXITCODE%"=="0" (
  echo Setup failed, see the message above and the log file.
  echo %LOCALAPPDATA%\homelab\setup.log
) else (
  echo Setup finished.
)
echo.
pause
exit /b %EXITCODE%

:open_walkthrough
if exist "%~dp0GUIDED-SETUP.txt" (
  start "" notepad "%~dp0GUIDED-SETUP.txt"
) else (
  echo   GUIDED-SETUP.txt was not found next to setup.cmd.
)
exit /b 0
