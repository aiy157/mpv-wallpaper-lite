param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string]$VideoPath,

    [ValidateSet("", "igpu", "dgpu", "intel", "nvidia", "toggle")]
    [string]$Gpu = "",

    [switch]$Pick,
    [switch]$Stop
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir   = Split-Path -Parent $scriptDir
$stateDir  = Join-Path $rootDir ".state"
if (-not (Test-Path $stateDir)) {
    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
}

$pidFile   = Join-Path $stateDir ".mpv.pid"
$lastFile  = Join-Path $stateDir "last_video.txt"
$gpuFile   = Join-Path $stateDir "gpu.txt"
$titleTag  = "MPV_WALLPAPER_LITE_HOST"

function Show-Alert {
    param([string]$Message, [string]$Title = "mpv-wallpaper-lite")
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            $Message,
            $Title,
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
    } catch {
        Write-Warning $Message
    }
}

function Stop-WallpaperMpv {
    $stopped = $false

    if (Test-Path $pidFile) {
        $savedPid = (Get-Content -Path $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($savedPid -and $savedPid.Trim() -match '^\d+$') {
            $p = Get-Process -Id ([int]$savedPid.Trim()) -ErrorAction SilentlyContinue
            if ($p -and $p.ProcessName -eq "mpv") {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                $stopped = $true
            }
        }
        Remove-Item -Path $pidFile -Force -ErrorAction SilentlyContinue
    }

    # Fallback: stop any orphaned mpv launched by this wallpaper script (never touches normal mpv windows)
    $orphans = Get-CimInstance Win32_Process -Filter "Name='mpv.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -like "*$titleTag*" }
    foreach ($o in $orphans) {
        Stop-Process -Id $o.ProcessId -Force -ErrorAction SilentlyContinue
        $stopped = $true
    }

    return $stopped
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

function Select-VideoDialog {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = "Select Video Wallpaper (MP4 / MKV / WebM)"
    $dlg.Filter = "Video Files (*.mp4;*.mkv;*.webm;*.mov;*.avi)|*.mp4;*.mkv;*.webm;*.mov;*.avi|All Files (*.*)|*.*"
    if (Test-Path $lastFile) {
        $prev = (Get-Content -Path $lastFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($prev -and (Test-Path (Split-Path -Parent $prev.Trim()))) {
            $dlg.InitialDirectory = Split-Path -Parent $prev.Trim()
        }
    }
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        return $dlg.FileName
    }
    return $null
}

function Resolve-GpuAdapter {
    param([string]$Mode)
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -and $_.Name -notlike "*Basic Display*" -and $_.Name -notlike "*Virtual*" })

    if ($gpus.Count -eq 0) { return $null }

    $discrete = $gpus | Where-Object {
        $_.Name -match 'NVIDIA|GeForce|RTX|GTX|Quadro|Radeon RX|Intel.*Arc'
    } | Select-Object -First 1

    $integrated = $gpus | Where-Object {
        ($_.Name -match 'Intel.*(UHD|Iris|HD Graphics|Graphics)' -and $_.Name -notmatch 'Arc') -or
        ($_.Name -match 'AMD Radeon\(TM\) Graphics|Radeon Graphics|Vega')
    } | Select-Object -First 1

    if ($Mode -eq "dgpu") {
        if ($discrete) { return $discrete.Name }
        return $null
    } else {
        if ($integrated) { return $integrated.Name }
        return $null
    }
}

# Handle -Stop mode
if ($Stop) {
    Stop-WallpaperMpv | Out-Null
    exit 0
}

# Resolve video path
if ($Pick) {
    $VideoPath = Select-VideoDialog
    if (-not $VideoPath) { exit 0 }
} elseif ([string]::IsNullOrWhiteSpace($VideoPath)) {
    if (Test-Path $lastFile) {
        $saved = (Get-Content -Path $lastFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($saved -and (Test-Path -LiteralPath $saved.Trim())) {
            $VideoPath = $saved.Trim()
        }
    }
    if ([string]::IsNullOrWhiteSpace($VideoPath)) {
        $VideoPath = Select-VideoDialog
        if (-not $VideoPath) { exit 0 }
    }
}

if (-not (Test-Path -LiteralPath $VideoPath)) {
    Show-Alert "Video file not found:`n$VideoPath"
    exit 1
}

$resolvedVideo = (Resolve-Path -LiteralPath $VideoPath).Path
Set-Content -Path $lastFile -Value $resolvedVideo -Encoding UTF8

# Locate mpv.exe
$mpvExe = Find-MpvExe
if (-not $mpvExe) {
    Show-Alert "mpv.exe not found!`n`nInstall mpv first by running this command in Command Prompt:`nwinget install --exact --id shinchiro.mpv"
    exit 1
}

# Normalize GPU preference (igpu / dgpu)
$normalizedGpu = switch ($Gpu) {
    "intel"  { "igpu" }
    "nvidia" { "dgpu" }
    default  { $Gpu }
}

$gpuMode = "igpu"
if (Test-Path $gpuFile) {
    $savedGpu = (Get-Content -Path $gpuFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($savedGpu -and $savedGpu.Trim() -in @("igpu", "dgpu")) {
        $gpuMode = $savedGpu.Trim()
    }
}

if ($normalizedGpu -eq "toggle") {
    $gpuMode = if ($gpuMode -eq "dgpu") { "igpu" } else { "dgpu" }
    Set-Content -Path $gpuFile -Value $gpuMode -Encoding ASCII
} elseif ($normalizedGpu -in @("igpu", "dgpu")) {
    $gpuMode = $normalizedGpu
    Set-Content -Path $gpuFile -Value $gpuMode -Encoding ASCII
}

$adapterName = Resolve-GpuAdapter -Mode $gpuMode
if ($adapterName) {
    Write-Host "Wallpaper GPU: $adapterName ($gpuMode)" -ForegroundColor Cyan
} else {
    Write-Host "Wallpaper GPU: System Default ($gpuMode)" -ForegroundColor Cyan
}

# Stop previous wallpaper instance so videos never stack
Stop-WallpaperMpv | Out-Null

# 1. Launch mpv with GPU hardware decode and minimal RAM buffers
$mpvArgs = @(
    "--hwdec=d3d11va"
    "--vo=gpu"
    "--gpu-api=d3d11"
)
if ($adapterName) {
    $mpvArgs += "--d3d11-adapter=`"$adapterName`""
}
$mpvArgs += @(
    "--loop-file=inf"
    "--no-audio"
    "--no-config"
    "--load-scripts=no"
    "--osc=no"
    "--osd-level=0"
    "--no-osd-bar"
    "--no-border"
    "--no-terminal"
    "--no-taskbar-progress"
    "--no-input-default-bindings"
    "--input-vo-keyboard=no"
    "--panscan=1.0"
    "--cache=no"
    "--demuxer-max-bytes=2M"
    "--demuxer-max-back-bytes=512K"
    "--vd-lavc-threads=1"
    "--hwdec-extra-frames=0"
    "--fbo-format=rgba8"
    "--gpu-dumb-mode=yes"
    "--swapchain-depth=1"
    "--force-window=yes"
    "--title=$titleTag"
    "`"$resolvedVideo`""
)

$proc = Start-Process -FilePath $mpvExe -ArgumentList $mpvArgs -PassThru
Set-Content -Path $pidFile -Value $proc.Id -Encoding ASCII

# Wait until mpv creates its video window (up to ~6 seconds)
$mpvHwnd = [IntPtr]::Zero
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Milliseconds 100
    if ($proc.HasExited) {
        Show-Alert "mpv exited unexpectedly. Verify the video file is valid."
        Remove-Item -Path $pidFile -Force -ErrorAction SilentlyContinue
        exit 1
    }
    $proc.Refresh()
    if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
        $mpvHwnd = $proc.MainWindowHandle
        break
    }
}

if ($mpvHwnd -eq [IntPtr]::Zero) {
    Stop-WallpaperMpv | Out-Null
    Show-Alert "Timed out waiting for mpv window."
    exit 1
}

# 2. Embed mpv behind Desktop icons (supports Win 10 / Win 11 23H2 and Win 11 24H2+ Raised Desktop)
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public class DesktopWallpaperHelper {
    public delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr FindWindowEx(IntPtr parentHandle, IntPtr childAfter, string className, string windowTitle);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr SetParent(IntPtr hWndChild, IntPtr hWndNewParent);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")]
    public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtr")]
    public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

    [DllImport("user32.dll")]
    public static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint crKey, byte bAlpha, uint dwFlags);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    public static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    const int GWL_STYLE = -16;
    const int GWL_EXSTYLE = -20;
    const long WS_CHILD = 0x40000000L;
    const long WS_POPUP = 0x80000000L;
    const long WS_CAPTION = 0x00C00000L;
    const long WS_THICKFRAME = 0x00040000L;
    const long WS_EX_TOOLWINDOW = 0x00000080L;
    const long WS_EX_APPWINDOW = 0x00040000L;
    const long WS_EX_LAYERED = 0x00080000L;
    const long WS_EX_NOREDIRECTIONBITMAP = 0x00200000L;
    const long WS_EX_NOACTIVATE = 0x08000000L;
    const uint LWA_ALPHA = 0x02;
    const uint SWP_NOSIZE = 0x0001;
    const uint SWP_NOMOVE = 0x0002;
    const uint SWP_NOACTIVATE = 0x0010;
    const uint SWP_FRAMECHANGED = 0x0020;
    const uint SWP_SHOWWINDOW = 0x0040;

    public static bool Attach(IntPtr mpvHwnd) {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }

        IntPtr progman = FindWindow("Progman", null);
        if (progman == IntPtr.Zero) return false;

        IntPtr result;
        SendMessageTimeout(progman, 0x052C, new IntPtr(0xD), new IntPtr(0x1), 0x0, 1000, out result);

        // Detect Windows 11 24H2+ Raised Desktop first
        long progmanEx = GetWindowLongPtr(progman, GWL_EXSTYLE).ToInt64();
        IntPtr defViewInProgman = FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        IntPtr childWorkerW = FindWindowEx(progman, IntPtr.Zero, "WorkerW", null);
        bool isRaisedDesktop = ((progmanEx & WS_EX_NOREDIRECTIONBITMAP) != 0) && (defViewInProgman != IntPtr.Zero);

        long style = GetWindowLongPtr(mpvHwnd, GWL_STYLE).ToInt64();
        style &= ~(WS_CAPTION | WS_THICKFRAME | WS_POPUP);
        style |= WS_CHILD;
        SetWindowLongPtr(mpvHwnd, GWL_STYLE, new IntPtr(style));

        long exStyle = GetWindowLongPtr(mpvHwnd, GWL_EXSTYLE).ToInt64();
        exStyle &= ~WS_EX_APPWINDOW;
        exStyle |= (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);

        if (isRaisedDesktop) {
            // Windows 11 24H2+ (Progman -> SHELLDLL_DefView -> mpv -> WorkerW)
            exStyle |= WS_EX_LAYERED;
            SetWindowLongPtr(mpvHwnd, GWL_EXSTYLE, new IntPtr(exStyle));
            SetLayeredWindowAttributes(mpvHwnd, 0, 255, LWA_ALPHA);

            SetParent(mpvHwnd, progman);
            RECT r;
            GetClientRect(progman, out r);
            SetWindowPos(mpvHwnd, defViewInProgman, 0, 0, r.Right - r.Left, r.Bottom - r.Top, SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);

            if (childWorkerW != IntPtr.Zero) {
                SetWindowPos(childWorkerW, mpvHwnd, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            }
            return true;
        }

        // Legacy Windows 10 / Windows 11 <= 23H2
        IntPtr workerw = IntPtr.Zero;
        EnumWindows((top, _) => {
            IntPtr p = FindWindowEx(top, IntPtr.Zero, "SHELLDLL_DefView", null);
            if (p != IntPtr.Zero) {
                workerw = FindWindowEx(IntPtr.Zero, top, "WorkerW", null);
            }
            return true;
        }, IntPtr.Zero);

        IntPtr targetParent = (workerw != IntPtr.Zero) ? workerw : progman;
        SetWindowLongPtr(mpvHwnd, GWL_EXSTYLE, new IntPtr(exStyle));
        SetParent(mpvHwnd, targetParent);

        RECT lr;
        GetClientRect(targetParent, out lr);
        SetWindowPos(mpvHwnd, IntPtr.Zero, 0, 0, lr.Right - lr.Left, lr.Bottom - lr.Top, SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
        return true;
    }
}
"@

$ok = [DesktopWallpaperHelper]::Attach($mpvHwnd)
if (-not $ok) {
    Stop-WallpaperMpv | Out-Null
    Show-Alert "Could not locate Windows desktop (Progman)."
    exit 1
}
