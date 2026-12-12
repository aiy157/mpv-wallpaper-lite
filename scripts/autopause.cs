using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

// Ultra-lightweight auto-pause watcher for mpv-wallpaper-lite.
// Pauses mpv via its Windows named pipe IPC whenever a maximized or fullscreen
// application/game covers the target monitor, and resumes when desktop is visible.
class AutoPauseWatcher {
    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    static extern bool IsZoomed(IntPtr hWnd);

    [DllImport("user32.dll")]
    static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

    [DllImport("user32.dll")]
    static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("dwmapi.dll")]
    static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out int pvAttribute, int cbAttribute);

    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }

    static bool IsDesktopOrShell(IntPtr hwnd) {
        var sb = new StringBuilder(128);
        GetClassName(hwnd, sb, sb.Capacity);
        string cls = sb.ToString();
        return cls == "Progman"
            || cls == "WorkerW"
            || cls == "Shell_TrayWnd"
            || cls == "Shell_SecondaryTrayWnd"
            || cls == "NotifyIconOverflowWindow"
            || cls == "TaskListThumbnailWnd";
    }

    static bool IsCloaked(IntPtr hwnd) {
        int cloaked = 0;
        if (DwmGetWindowAttribute(hwnd, 14 /* DWMWA_CLOAKED */, out cloaked, sizeof(int)) == 0) {
            return cloaked != 0;
        }
        return false;
    }

    static bool IsMonitorCovered(int monL, int monT, int monR, int monB) {
        IntPtr fg = GetForegroundWindow();
        if (fg == IntPtr.Zero || !IsWindowVisible(fg) || IsIconic(fg) || IsCloaked(fg)) {
            return false;
        }
        if (IsDesktopOrShell(fg)) {
            return false;
        }

        RECT r;
        if (!GetWindowRect(fg, out r)) return false;

        int monW = Math.Max(1, monR - monL);
        int monH = Math.Max(1, monB - monT);
        long monArea = (long)monW * monH;

        int interL = Math.Max(monL, r.Left);
        int interT = Math.Max(monT, r.Top);
        int interR = Math.Min(monR, r.Right);
        int interB = Math.Min(monB, r.Bottom);
        if (interR <= interL || interB <= interT) return false;

        long interArea = (long)(interR - interL) * (interB - interT);
        double coverage = (double)interArea / monArea;

        // Pause if foreground app is maximized on this monitor or covers >= 90% of it (fullscreen game/app)
        if (IsZoomed(fg) && coverage >= 0.70) return true;
        if (coverage >= 0.90) return true;
        return false;
    }

    static bool SendPauseCommand(string pipeName, bool pause) {
        try {
            using (var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.Out)) {
                pipe.Connect(400);
                string json = pause
                    ? "{\"command\":[\"set_property\",\"pause\",true]}\n"
                    : "{\"command\":[\"set_property\",\"pause\",false]}\n";
                byte[] data = Encoding.UTF8.GetBytes(json);
                pipe.Write(data, 0, data.Length);
                pipe.Flush();
                return true;
            }
        } catch {
            return false;
        }
    }

    static bool IsProcessAlive(int pid) {
        try {
            var p = Process.GetProcessById(pid);
            return !p.HasExited && string.Equals(p.ProcessName, "mpv", StringComparison.OrdinalIgnoreCase);
        } catch {
            return false;
        }
    }

    static int Main(string[] args) {
        if (args.Length < 6) return 1;

        int mpvPid;
        int monL, monT, monR, monB;
        if (!int.TryParse(args[0], out mpvPid)) return 1;
        string pipeName = args[1];
        if (!int.TryParse(args[2], out monL)) return 1;
        if (!int.TryParse(args[3], out monT)) return 1;
        if (!int.TryParse(args[4], out monR)) return 1;
        if (!int.TryParse(args[5], out monB)) return 1;

        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }

        // Give mpv a short moment to create the IPC pipe
        Thread.Sleep(800);

        bool currentlyPaused = false;
        while (IsProcessAlive(mpvPid)) {
            bool shouldPause = IsMonitorCovered(monL, monT, monR, monB);
            if (shouldPause != currentlyPaused) {
                if (SendPauseCommand(pipeName, shouldPause)) {
                    currentlyPaused = shouldPause;
                }
            }
            Thread.Sleep(500);
        }

        return 0;
    }
}
