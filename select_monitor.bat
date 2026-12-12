@echo off
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0scripts\select_monitor.ps1"
timeout /t 2 /nobreak >nul
