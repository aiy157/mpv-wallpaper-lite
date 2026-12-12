@echo off
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0scripts\wallpaper.ps1" -Gpu dgpu
timeout /t 2 /nobreak >nul
