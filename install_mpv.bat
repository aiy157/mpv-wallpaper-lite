@echo off
echo Installing mpv via winget (shinchiro.mpv)...
winget install --exact --id shinchiro.mpv --accept-package-agreements --accept-source-agreements
if errorlevel 1 (
    echo.
    echo If winget reported mpv is already installed, you are ready to run start.bat!
)
echo.
pause
