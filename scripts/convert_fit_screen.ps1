param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string]$InputVideo,

    [int]$Width = 0,
    [int]$Height = 0,
    [int]$Crf = 16,
    [switch]$NoLaunch
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir   = Split-Path -Parent $scriptDir
$outDir    = Join-Path $rootDir "videos"
if (-not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

function Find-MpvExe {
    $cmd = Get-Command "mpv.exe" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $candidates = @(
        (Join-Path $rootDir "mpv\mpv.exe"),
        "C:\Program Files\MPV Player\mpv.exe",
        "C:\Program Files (x86)\MPV Player\mpv.exe",
        (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\mpv.exe"),
        "C:\Program Files\mpv\mpv.exe",
        "C:\tools\mpv\mpv.exe"
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }

    $wingetPkgs = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
    if (Test-Path $wingetPkgs) {
        $found = Get-ChildItem -Path $wingetPkgs -Directory -Filter "*mpv*" -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -Path $_.FullName -Filter "mpv.exe" -Recurse -ErrorAction SilentlyContinue } |
            Select-Object -First 1
        if ($found) { return $found.FullName }
    }

    return $null
}

function Get-PrimaryScreenResolution {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public class ScreenMetricsHelper {
    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int nIndex);

    public static int[] GetSize() {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        int w = GetSystemMetrics(0); // SM_CXSCREEN
        int h = GetSystemMetrics(1); // SM_CYSCREEN
        return new int[] { w, h };
    }
}
"@
    $sz = [ScreenMetricsHelper]::GetSize()
    # Ensure even dimensions for yuv420p H.264
    $w = [int]($sz[0] - ($sz[0] % 2))
    $h = [int]($sz[1] - ($sz[1] % 2))
    if ($w -lt 320 -or $h -lt 240) { return @(1920, 1080) }
    return @($w, $h)
}

if ([string]::IsNullOrWhiteSpace($InputVideo)) {
    Add-Type -AssemblyName System.Windows.Forms
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true
    $owner.ShowInTaskbar = $false
    $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $owner.Location = New-Object System.Drawing.Point(-32000, -32000)
    $owner.Size = New-Object System.Drawing.Size(1, 1)
    $owner.Opacity = 0
    $owner.Show()
    $owner.Activate()
    try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = "Select Video to Optimize for Your Screen Resolution"
        $dlg.Filter = "Video Files (*.mp4;*.mkv;*.webm;*.mov;*.avi)|*.mp4;*.mkv;*.webm;*.mov;*.avi|All Files (*.*)|*.*"
        if ($dlg.ShowDialog($owner) -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }
        $InputVideo = $dlg.FileName
    } finally {
        $owner.Dispose()
    }
}

if (-not (Test-Path -LiteralPath $InputVideo)) {
    Write-Error "File not found: $InputVideo"
    exit 1
}

$mpvExe = Find-MpvExe
if (-not $mpvExe) {
    Write-Error "mpv.exe not found! Install via: winget install --exact --id shinchiro.mpv"
    exit 1
}

if ($Width -le 0 -or $Height -le 0) {
    $res = Get-PrimaryScreenResolution
    $Width  = $res[0]
    $Height = $res[1]
} else {
    $Width  = $Width - ($Width % 2)
    $Height = $Height - ($Height % 2)
}

$baseName = [System.IO.Path]::GetFileNameWithoutExtension($InputVideo)
$baseName = $baseName -replace '\.\d+x\d+$', ''
$outFile  = Join-Path $outDir "${baseName}.${Width}x${Height}.mp4"

Write-Host "Detected target resolution : ${Width}x${Height}" -ForegroundColor Cyan
Write-Host "Input                      : $InputVideo"
Write-Host "Output                     : $outFile"
Write-Host "Encoding (Lanczos + H.264 CRF $Crf, audio stripped)..." -ForegroundColor Yellow
Write-Host ""

$vf = "scale=${Width}:${Height}:force_original_aspect_ratio=increase:flags=lanczos,crop=${Width}:${Height},format=yuv420p"

& $mpvExe --no-config --no-audio `
    --vf="$vf" `
    --ovc=libx264 `
    --ovcopts="preset=medium,crf=$Crf,refs=1,bf=0" `
    --o="$outFile" `
    "$InputVideo"

if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $outFile)) {
    Write-Error "Conversion failed."
    exit 1
}

$sizeMB = [math]::Round((Get-Item -LiteralPath $outFile).Length / 1MB, 2)
Write-Host ""
Write-Host "Done! Saved $outFile (${sizeMB} MB)" -ForegroundColor Green

if (-not $NoLaunch) {
    Write-Host "Applying optimized wallpaper..." -ForegroundColor Cyan
    & (Join-Path $scriptDir "wallpaper.ps1") -VideoPath $outFile
}
