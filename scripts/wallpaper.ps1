param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string]$VideoPath,

    [ValidateSet("", "igpu", "dgpu", "intel", "nvidia", "toggle")]
    [string]$Gpu = "",

    [string]$Monitor = "",

    [ValidateSet("", "on", "off", "toggle")]
    [string]$AutoPause = "",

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

$pidFile       = Join-Path $stateDir ".mpv.pid"
$apPidFile     = Join-Path $stateDir ".autopause.pid"
$apExePath     = Join-Path $stateDir "autopause.exe"
$apSrcPath     = Join-Path $scriptDir "autopause.cs"
$lastFile      = Join-Path $stateDir "last_video.txt"
$gpuFile       = Join-Path $stateDir "gpu.txt"
$monitorFile   = Join-Path $stateDir "monitor.txt"
$autoPauseFile = Join-Path $stateDir "autopause.txt"
$titleTag      = "MPV_WALLPAPER_LITE_HOST"
$ipcPipeName   = "mpv-wallpaper-lite"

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

function Ask-YesNo {
    param([string]$Message, [string]$Title = "mpv-wallpaper-lite")
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $res = [System.Windows.Forms.MessageBox]::Show(
            $Message,
            $Title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        return ($res -eq [System.Windows.Forms.DialogResult]::Yes)
    } catch {
        return $false
    }
}

function Stop-AutoPauseWatcher {
    if (Test-Path $apPidFile) {
        $savedPid = (Get-Content -Path $apPidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($savedPid -and $savedPid.Trim() -match '^\d+$') {
            $p = Get-Process -Id ([int]$savedPid.Trim()) -ErrorAction SilentlyContinue
            if ($p -and $p.ProcessName -eq "autopause") {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            }
        }
        Remove-Item -Path $apPidFile -Force -ErrorAction SilentlyContinue
    }
}

function Stop-WallpaperMpv {
    Stop-AutoPauseWatcher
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

function Ensure-AutoPauseBinary {
    if (-not (Test-Path -LiteralPath $apSrcPath)) { return $null }
    $needsBuild = (-not (Test-Path -LiteralPath $apExePath)) -or
        ((Get-Item -LiteralPath $apSrcPath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $apExePath).LastWriteTimeUtc)
    if (-not $needsBuild) { return $apExePath }

    $csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    if (-not (Test-Path $csc)) {
        $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    }
    if (-not (Test-Path $csc)) { return $null }

    & $csc /nologo /optimize /target:winexe "/out:$apExePath" "$apSrcPath" | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $apExePath)) {
        return $apExePath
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

# Locate mpv.exe (with 1-click auto-install via winget if missing)
$mpvExe = Find-MpvExe
if (-not $mpvExe) {
    $winget = Get-Command "winget.exe" -ErrorAction SilentlyContinue
    if ($winget -and (Ask-YesNo "mpv.exe was not found on this PC.`n`nWould you like to install mpv automatically using winget now?`n(Package: shinchiro.mpv)")) {
        Start-Process -FilePath $winget.Source -ArgumentList "install --exact --id shinchiro.mpv --accept-package-agreements --accept-source-agreements" -Wait
        $mpvExe = Find-MpvExe
    }
    if (-not $mpvExe) {
        Show-Alert "mpv.exe not found!`n`nPlease run install_mpv.bat or execute:`nwinget install --exact --id shinchiro.mpv"
        exit 1
    }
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

# Resolve Monitor preference (1, 2, ..., or all)
$monitorSpec = "1"
if (Test-Path $monitorFile) {
    $savedMon = (Get-Content -Path $monitorFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($savedMon -and ($savedMon.Trim() -eq "all" -or $savedMon.Trim() -match '^\d+$')) {
        $monitorSpec = $savedMon.Trim()
    }
}
if (-not [string]::IsNullOrWhiteSpace($Monitor)) {
    $mTrim = $Monitor.Trim().ToLower()
    if ($mTrim -eq "all" -or $mTrim -match '^\d+$') {
        $monitorSpec = $mTrim
        Set-Content -Path $monitorFile -Value $monitorSpec -Encoding ASCII
    }
}

# Resolve Auto-Pause preference (on / off; default off for lowest RAM)
$autoPauseEnabled = $false
if (Test-Path $autoPauseFile) {
    $savedAp = (Get-Content -Path $autoPauseFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($savedAp -and $savedAp.Trim() -eq "on") { $autoPauseEnabled = $true }
}
if ($AutoPause -eq "toggle") {
    $autoPauseEnabled = -not $autoPauseEnabled
    Set-Content -Path $autoPauseFile -Value $(if ($autoPauseEnabled) { "on" } else { "off" }) -Encoding ASCII
} elseif ($AutoPause -in @("on", "off")) {
    $autoPauseEnabled = ($AutoPause -eq "on")
    Set-Content -Path $autoPauseFile -Value $AutoPause -Encoding ASCII
}

$adapterName = Resolve-GpuAdapter -Mode $gpuMode
$gpuDisplay = if ($adapterName) { "$adapterName ($gpuMode)" } else { "System Default ($gpuMode)" }
Write-Host "Wallpaper GPU  : $gpuDisplay" -ForegroundColor Cyan
Write-Host "Target Monitor : $monitorSpec" -ForegroundColor Cyan
Write-Host "Auto-Pause     : $(if ($autoPauseEnabled) { 'ON (pauses on fullscreen/maximized apps)' } else { 'OFF (lowest RAM)' })" -ForegroundColor Cyan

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
if ($autoPauseEnabled) {
    $mpvArgs += "--input-ipc-server=\\.\pipe\$ipcPipeName"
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

# 2. Embed mpv behind Desktop icons (supports Win 10/11 23H2, Win 11 24H2+, and Multi-Monitor)
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class DesktopWallpaperHelper {
    public delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
    public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr FindWindowEx(IntPtr parentHandle, IntPtr childAfter, string className, string windowTitle);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    [DllImport("user32.dll")]
    public static extern int GetSystemMetrics(int nIndex);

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

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
    }

    public class AttachResult {
        public bool Ok;
        public int ScreenLeft, ScreenTop, ScreenRight, ScreenBottom;
    }

    class MonRect {
        public RECT R;
        public bool Primary;
    }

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

    static List<MonRect> GetSortedMonitors() {
        var list = new List<MonRect>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMon, IntPtr hdc, ref RECT r, IntPtr data) => {
            var mi = new MONITORINFO();
            mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            if (GetMonitorInfo(hMon, ref mi)) {
                list.Add(new MonRect { R = mi.rcMonitor, Primary = (mi.dwFlags & 1) != 0 });
            }
            return true;
        }, IntPtr.Zero);
        list.Sort((a, b) => {
            if (a.Primary != b.Primary) return a.Primary ? -1 : 1;
            int cmp = a.R.Left.CompareTo(b.R.Left);
            return cmp != 0 ? cmp : a.R.Top.CompareTo(b.R.Top);
        });
        return list;
    }

    static void ResolvePlacement(IntPtr parentHwnd, string monitorSpec, out int relX, out int relY, out int width, out int height, out RECT screenBounds) {
        RECT parentRect;
        GetClientRect(parentHwnd, out parentRect);
        int virtX = GetSystemMetrics(76); // SM_XVIRTUALSCREEN
        int virtY = GetSystemMetrics(77); // SM_YVIRTUALSCREEN
        int virtW = GetSystemMetrics(78); // SM_CXVIRTUALSCREEN
        int virtH = GetSystemMetrics(79); // SM_CYVIRTUALSCREEN

        if (string.Equals(monitorSpec, "all", StringComparison.OrdinalIgnoreCase)) {
            relX = 0;
            relY = 0;
            width = parentRect.Right - parentRect.Left;
            height = parentRect.Bottom - parentRect.Top;
            screenBounds = new RECT { Left = virtX, Top = virtY, Right = virtX + virtW, Bottom = virtY + virtH };
            return;
        }

        var monitors = GetSortedMonitors();
        int idx = 1;
        int.TryParse(monitorSpec, out idx);
        if (idx < 1 || idx > monitors.Count) idx = 1;

        if (monitors.Count > 0) {
            RECT m = monitors[idx - 1].R;
            relX = m.Left - virtX;
            relY = m.Top - virtY;
            width = m.Right - m.Left;
            height = m.Bottom - m.Top;
            screenBounds = m;
        } else {
            relX = 0;
            relY = 0;
            width = parentRect.Right - parentRect.Left;
            height = parentRect.Bottom - parentRect.Top;
            screenBounds = new RECT { Left = 0, Top = 0, Right = width, Bottom = height };
        }
    }

    public static AttachResult Attach(IntPtr mpvHwnd, string monitorSpec) {
        var res = new AttachResult { Ok = false };
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }

        IntPtr progman = FindWindow("Progman", null);
        if (progman == IntPtr.Zero) return res;

        IntPtr msgRes;
        SendMessageTimeout(progman, 0x052C, new IntPtr(0xD), new IntPtr(0x1), 0x0, 1000, out msgRes);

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

        int relX, relY, w, h;
        RECT bounds;

        if (isRaisedDesktop) {
            // Windows 11 24H2+ (Progman -> SHELLDLL_DefView -> mpv -> WorkerW)
            exStyle |= WS_EX_LAYERED;
            SetWindowLongPtr(mpvHwnd, GWL_EXSTYLE, new IntPtr(exStyle));
            SetLayeredWindowAttributes(mpvHwnd, 0, 255, LWA_ALPHA);

            SetParent(mpvHwnd, progman);
            ResolvePlacement(progman, monitorSpec, out relX, out relY, out w, out h, out bounds);
            SetWindowPos(mpvHwnd, defViewInProgman, relX, relY, w, h, SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);

            if (childWorkerW != IntPtr.Zero) {
                SetWindowPos(childWorkerW, mpvHwnd, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            }
        } else {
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

            ResolvePlacement(targetParent, monitorSpec, out relX, out relY, out w, out h, out bounds);
            SetWindowPos(mpvHwnd, IntPtr.Zero, relX, relY, w, h, SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
        }

        res.Ok = true;
        res.ScreenLeft   = bounds.Left;
        res.ScreenTop    = bounds.Top;
        res.ScreenRight  = bounds.Right;
        res.ScreenBottom = bounds.Bottom;
        return res;
    }
}
"@

$attachRes = [DesktopWallpaperHelper]::Attach($mpvHwnd, $monitorSpec)
if (-not $attachRes.Ok) {
    Stop-WallpaperMpv | Out-Null
    Show-Alert "Could not locate Windows desktop (Progman)."
    exit 1
}

# 3. Optionally start ultra-lightweight C# Auto-Pause watcher (~10 MB, 0% CPU)
if ($autoPauseEnabled) {
    $apExe = Ensure-AutoPauseBinary
    if ($apExe) {
        $apArgs = @(
            $proc.Id
            $ipcPipeName
            $attachRes.ScreenLeft
            $attachRes.ScreenTop
            $attachRes.ScreenRight
            $attachRes.ScreenBottom
        )
        $apProc = Start-Process -FilePath $apExe -ArgumentList $apArgs -PassThru
        Set-Content -Path $apPidFile -Value $apProc.Id -Encoding ASCII
    }
}
