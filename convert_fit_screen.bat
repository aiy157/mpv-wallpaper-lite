@echo off
if "%~1"=="" (
    powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0scripts\convert_fit_screen.ps1"
) else (
    powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0scripts\convert_fit_screen.ps1" -InputVideo "%~1"
)
if errorlevel 1 pause
