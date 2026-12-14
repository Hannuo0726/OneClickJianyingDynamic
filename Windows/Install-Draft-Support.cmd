@echo off
setlocal
set "PYLAUNCHER=py.exe"
where py.exe >nul 2>nul
if errorlevel 1 set "PYLAUNCHER=%LocalAppData%\Programs\Python\Launcher\py.exe"
"%PYLAUNCHER%" -3.11 -m pip install --user "pyjianyingdraft==0.2.7"
if errorlevel 1 (
    echo Draft support installation failed. Check the output above.
    pause
    exit /b 1
)
echo Draft support installed. Open Start.cmd.
pause
