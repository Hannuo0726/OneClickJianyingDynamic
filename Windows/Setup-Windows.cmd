@echo off
setlocal
where winget.exe >nul 2>nul
if errorlevel 1 (
    echo WinGet is missing. See the manual setup steps in the README.
    pause
    exit /b 1
)
winget install --exact --id Python.Python.3.11 --source winget --no-upgrade
if errorlevel 1 goto error
winget install --exact --id Gyan.FFmpeg --source winget --no-upgrade
if errorlevel 1 goto error
echo Setup complete. Close this window, then open Start.cmd.
pause
exit /b 0
:error
echo Setup stopped. See the error above and the manual setup steps in the README.
pause
exit /b 1
