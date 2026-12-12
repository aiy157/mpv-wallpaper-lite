@echo off
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0scripts\wallpaper.ps1" -Gpu igpu
timeout /t 2 /nobreak >nul
