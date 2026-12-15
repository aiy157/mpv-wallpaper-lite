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

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, string pvParam, uint fWinIni);

    public static bool SetStaticWallpaper(string imagePath) {
        // SPI_SETDESKWALLPAPER = 0x0014, SPIF_UPDATEINIFILE | SPIF_SENDCHANGE = 0x03
        return SystemParametersInfo(0x0014, 0, imagePath, 0x03);
    }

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

        // On Windows cold boot, Explorer/Progman can take a few seconds to finish initializing.
        IntPtr progman = IntPtr.Zero;
        for (int attempt = 0; attempt < 40; attempt++) {
            progman = FindWindow("Progman", null);
            if (progman != IntPtr.Zero) break;
            System.Threading.Thread.Sleep(250);
        }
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
