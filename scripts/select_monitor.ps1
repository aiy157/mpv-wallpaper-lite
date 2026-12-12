$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir   = Split-Path -Parent $scriptDir
$stateDir  = Join-Path $rootDir ".state"
if (-not (Test-Path $stateDir)) {
    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
}

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class MonitorListHelper {
    public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("user32.dll")]
    public static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
    }

    public class MonEntry {
        public int Left, Top, Width, Height;
        public bool IsPrimary;
    }

    public static List<MonEntry> GetMonitors() {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        var list = new List<MonEntry>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMon, IntPtr hdc, ref RECT r, IntPtr data) => {
            var mi = new MONITORINFO();
            mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            if (GetMonitorInfo(hMon, ref mi)) {
                list.Add(new MonEntry {
                    Left = mi.rcMonitor.Left,
                    Top = mi.rcMonitor.Top,
                    Width = mi.rcMonitor.Right - mi.rcMonitor.Left,
                    Height = mi.rcMonitor.Bottom - mi.rcMonitor.Top,
                    IsPrimary = (mi.dwFlags & 1) != 0
                });
            }
            return true;
        }, IntPtr.Zero);
        list.Sort((a, b) => {
            if (a.IsPrimary != b.IsPrimary) return a.IsPrimary ? -1 : 1;
            int cmp = a.Left.CompareTo(b.Left);
            return cmp != 0 ? cmp : a.Top.CompareTo(b.Top);
        });
        return list;
    }
}
"@

$monitors = [MonitorListHelper]::GetMonitors()
Write-Host "=== Select Wallpaper Monitor ===" -ForegroundColor Cyan
Write-Host ""
for ($i = 0; $i -lt $monitors.Count; $i++) {
    $m = $monitors[$i]
    $tag = if ($m.IsPrimary) { " (Primary)" } else { "" }
    Write-Host ("  [{0}] Monitor {0}{1} - {2}x{3} at ({4},{5})" -f ($i + 1), $tag, $m.Width, $m.Height, $m.Left, $m.Top)
}
Write-Host "  [A] Span across ALL monitors"
Write-Host ""

$choice = (Read-Host "Enter choice (1-$($monitors.Count) or A)").Trim().ToLower()
if ($choice -eq "a" -or $choice -eq "all") {
    $target = "all"
} elseif ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $monitors.Count) {
    $target = $choice
} else {
    Write-Host "Cancelled." -ForegroundColor Yellow
    exit 0
}

Write-Host "Switching wallpaper to monitor: $target" -ForegroundColor Green
& (Join-Path $scriptDir "wallpaper.ps1") -Monitor $target
