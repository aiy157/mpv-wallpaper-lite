@echo off
if "%~1"=="" (
    powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0scripts\wallpaper.ps1"
) else (
    powershell -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0scripts\wallpaper.ps1" -VideoPath "%~1"
)
