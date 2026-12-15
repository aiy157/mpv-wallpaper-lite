param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("install", "remove")]
    [string]$Action
)

$ErrorActionPreference = "Stop"

$scriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir     = Split-Path -Parent $scriptDir
$wallpaperPs = Join-Path $scriptDir "wallpaper.ps1"
$startupDir  = [Environment]::GetFolderPath("Startup")
$shortcutPath = Join-Path $startupDir "mpv-wallpaper-lite.lnk"

if ($Action -eq "install") {
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($shortcutPath)
    $sc.TargetPath = "powershell.exe"
    $sc.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$wallpaperPs`" -StartupDelay 3"
    $sc.WorkingDirectory = $rootDir
    $sc.WindowStyle = 7
    $sc.Description = "Start mpv-wallpaper-lite on Windows login"
    $sc.Save()
    Write-Host "Startup shortcut installed:" -ForegroundColor Green
    Write-Host "  $shortcutPath"
} else {
    if (Test-Path -LiteralPath $shortcutPath) {
        Remove-Item -LiteralPath $shortcutPath -Force
        Write-Host "Startup shortcut removed:" -ForegroundColor Yellow
        Write-Host "  $shortcutPath"
    } else {
        Write-Host "No startup shortcut was installed." -ForegroundColor Gray
    }
}
