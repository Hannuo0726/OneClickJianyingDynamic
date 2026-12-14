@echo off
setlocal
set "PYLAUNCHER=py.exe"
where py.exe >nul 2>nul
if errorlevel 1 set "PYLAUNCHER=%LocalAppData%\Programs\Python\Launcher\py.exe"
"%PYLAUNCHER%" -3.11 -c "import tkinter" >nul 2>nul
if errorlevel 1 (
    echo Python 3.11 with Tkinter is required. Run Setup-Windows.cmd first.
    pause
    exit /b 1
)
"%PYLAUNCHER%" -3.11 -B "%~dp0app.pyw"
if errorlevel 1 pause
