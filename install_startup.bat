@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\startup.ps1" -Action install
timeout /t 3 /nobreak >nul
