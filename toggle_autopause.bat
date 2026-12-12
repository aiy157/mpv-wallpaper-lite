@echo off
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0scripts\wallpaper.ps1" -AutoPause toggle
timeout /t 3 /nobreak >nul
