# mpv-wallpaper-lite

> **~97 MB RAM** live video wallpaper for **Windows 10 & Windows 11 (24H2 / 25H2+)** powered by native `mpv` + Win32 API — no Electron, no Chromium, no Python, no FFmpeg required.

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011%20(24H2%2B)-0078D6?logo=windows)](#)
[![RAM Usage](https://img.shields.io/badge/RAM%20Usage-~97%20MB-10B981)](#real-ram-benchmarks)
[![Engine](https://img.shields.io/badge/Engine-mpv%20%2B%20D3D11VA-691F69)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Most live wallpaper apps bundle Chromium/Electron/WebView2 or allocate huge uncompressed frame buffers, easily consuming **500–900 MB of RAM**. `mpv-wallpaper-lite` embeds a minimal, GPU-accelerated `mpv` instance directly behind your desktop icons and immediately exits PowerShell — leaving **only `mpv.exe`** running at **< 100 MB RAM** (less than Windows Explorer!) and **~1% CPU**.

<p align="center">
  <img src="assets/benchmark-taskmgr.png" alt="mpv-wallpaper-lite using 97.2 MB RAM and 1.6% CPU in Windows 11 Task Manager" width="760">
</p>

---

## Features

- **Windows 11 24H2 / 25H2+ Ready:** Automatically detects the new Raised Desktop compositor (`Progman` with `WS_EX_NOREDIRECTIONBITMAP` + `WS_EX_LAYERED` child Z-order) and falls back cleanly to legacy `WorkerW` on Windows 10 / Windows 11 ≤ 23H2.
- **Instant Launch & ~0.2s Video Hot-Swap:** Pre-compiles its Win32 helper once (`.state/DesktopHelper.dll`, ~90 ms warm load) and caches GPU adapter info (eliminating slow WMI queries). Switching videos via `choose_video.bat` or drag-and-drop hot-swaps over `mpv`'s named pipe IPC in **~200 ms** with zero flicker.
- **Seamless Static Poster Fallback:** Automatically extracts frame #1 of your chosen video and sets it as Windows' native wallpaper once per video change — so you never see a jarring flash of your old static wallpaper on boot or after clicking `stop.bat` (pass `-NoPoster` to disable).
- **Boot-Safe Auto-Start:** `install_startup.bat` installs a silent Startup shortcut with a short boot delay and automatic `Progman` retry loop so your wallpaper reliably restores after every reboot.
- **Conflict Detector:** Automatically detects running wallpaper apps (Lively / Freely Wallpaper / Wallpaper Engine / Sucrose) that would cover the desktop and offers to close them cleanly in 1 click.
- **Tuned for Ultra-Low RAM:** Strips Lua scripts/OSC, minimizes hardware decode surface pools (`--hwdec-extra-frames=0`), uses 8-bit FBOs (`--fbo-format=rgba8`), dumb GPU mode (`--gpu-dumb-mode=yes`), and tiny demuxer buffers (`2M`).
- **Auto-Fit Screen Converter (No FFmpeg Needed):** Detects your monitor's true physical resolution (DPI-aware) and converts oversized 4K loops into crisp, audio-free Lanczos H.264 (`CRF 16`) MP4s matching your display — cutting RAM dramatically with zero visible quality loss.
- **Optional Ultra-Light Auto-Pause (`~10 MB`, `0% CPU`):** Built-in native C# watcher pauses `mpv` via its named pipe IPC whenever a fullscreen game or maximized app covers the wallpaper monitor, and resumes when you return to the desktop.
- **Multi-Monitor Support:** Pick Monitor 1, Monitor 2, or span across all monitors (`select_monitor.bat`).
- **iGPU / dGPU Switcher:** 1-click toggle between Integrated GPU (Intel UHD / Iris / AMD APU) and Discrete GPU (NVIDIA / AMD RX) on dual-GPU laptops.
- **1-Click `mpv` Auto-Install:** Prompts to install `mpv` automatically via `winget` on first run if missing (or run `install_mpv.bat`).
- **Safe PID Management:** Tracks only its own wallpaper process — stopping or switching wallpapers will never close normal `mpv` windows you use for watching videos.

---

## Real RAM Benchmarks

Measured on a Windows 11 (Build 26300) laptop with **Intel UHD Graphics + NVIDIA RTX 2050** and a **1920×1080 @ 144Hz** display playing a 30 fps H.264 video loop:

| Setup | Video | Working Set | Task Manager RAM | CPU |
|---|---|---:|---:|---:|
| Typical Chromium/WPF Wallpaper App | 4K (`3840×2160`) | ~700–900 MB | ~700+ MB | 2–5% |
| Native Windows `MFPlay.dll` | 4K (`3840×2160`) | 485 MB | ~430 MB | ~1.5% |
| Untuned `mpv` (default flags) | 4K (`3840×2160`) | 475 MB | 423 MB | ~1.9% |
| **`mpv-wallpaper-lite` (Intel iGPU)** | **4K (`3840×2160`)** | **271 MB** | **~210–240 MB** | **~1.0%** |
| **`mpv-wallpaper-lite` (RTX 2050 dGPU)** | **1080p (screen-fit)** | **182 MB** | **~130–150 MB** | **~1.1%** |
| **`mpv-wallpaper-lite` (Intel iGPU)** | **1080p (screen-fit)** | **162 MB** | **97.2 MB** | **~0.7–1.6%** |

---

## Quick Start

### 1. Download
- **Easiest (Recommended):** Download the latest `.zip` from **[Releases](../../releases)** and extract it anywhere (e.g. `C:\wallpaper\mpv-wallpaper-lite`).
- **Or clone with Git:**
  ```bat
  git clone https://github.com/aiy157/mpv-wallpaper-lite.git
  ```

### 2. Install `mpv` (1 Click)
Double-click **`install_mpv.bat`** (or just run `start.bat` — it will offer to install `mpv` via `winget` automatically!).

*(Prefer portable? Drop `mpv.exe` into `mpv\mpv.exe` inside the folder.)*

### 3. Set Your Wallpaper
- **Any video:** Double-click **`start.bat`** to pick a video (or drag & drop any `.mp4` / `.mkv` / `.webm` onto `start.bat`).
- **Have a 4K video on a 1080p/1440p screen? (Recommended):** Drag & drop it onto **`convert_fit_screen.bat`** to create a razor-sharp screen-matched copy in `videos/` and drop RAM under ~100 MB.
- **Stop anytime:** Double-click **`stop.bat`**.

---

## Included 1-Click Launchers

| File | What It Does |
|---|---|
| `start.bat` | Launch saved wallpaper (or drag & drop a video file onto it) |
| `choose_video.bat` | Open Windows File Picker to switch videos |
| `convert_fit_screen.bat` | Auto-detect monitor resolution & convert video to low-RAM H.264 MP4 |
| `stop.bat` | Cleanly stop wallpaper `mpv` (and Auto-Pause watcher if running) |
| `toggle_autopause.bat` | Toggle Auto-Pause ON/OFF when fullscreen games or maximized apps run |
| `select_monitor.bat` | Choose Monitor 1, Monitor 2, or Span All Monitors |
| `use_igpu.bat` | Switch to Integrated GPU (lowest RAM, coolest, best battery) |
| `use_dgpu.bat` | Switch to Discrete GPU (NVIDIA / dedicated AMD) |
| `switch_gpu.bat` | 1-click toggle between iGPU and dGPU |
| `install_mpv.bat` | Install `mpv` automatically via `winget` |
| `install_startup.bat` | Register silent auto-start on Windows login (`shell:startup`) |
| `remove_startup.bat` | Remove Windows login auto-start shortcut |

---

## CLI Usage

```powershell
# Launch a specific video on Monitor 1 with Auto-Pause enabled
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\wallpaper.ps1 -VideoPath "C:\path\to\video.mp4" -Monitor 1 -AutoPause on

# Switch GPU explicitly (igpu | dgpu | toggle)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\wallpaper.ps1 -Gpu igpu

# Convert a 4K video to match your monitor (or specify custom -Width / -Height / -Crf)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\convert_fit_screen.ps1 -InputVideo "C:\path\to\4k.mp4"

# Stop wallpaper
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\wallpaper.ps1 -Stop
```

---

## How It Works (Windows 11 24H2+ Architecture)

Older live wallpaper tools sent `0x052C` to `Progman` and called `SetParent(hwnd, workerW)` on a top-level `WorkerW` sibling. Starting in **Windows 11 24H2**, Microsoft switched `Progman` to a Raised Desktop model with `WS_EX_NOREDIRECTIONBITMAP`, placing both `SHELLDLL_DefView` (desktop icons) and `WorkerW` (static wallpaper) as layered child windows under `Progman`.

`scripts/wallpaper.ps1` handles both architectures automatically:
1. Enables **Per-Monitor DPI Awareness v2** (`SetProcessDpiAwarenessContext(-4)`) so scaled displays (125%–200%) render at exact physical pixels.
2. Checks whether `Progman` has `WS_EX_NOREDIRECTIONBITMAP` with `SHELLDLL_DefView` as a direct child:
   - **Windows 11 24H2+:** Applies `WS_EX_LAYERED` (`alpha = 255`), reparents `mpv` to `Progman`, and sandwiches it via `SetWindowPos` directly **below** `SHELLDLL_DefView` and **above** the child `WorkerW`.
   - **Windows 10 / 11 ≤ 23H2:** Locates the spawned top-level `WorkerW` sibling and reparents `mpv` into it.
3. Saves the `mpv` PID to `.state/.mpv.pid` and exits immediately so PowerShell uses **0 MB RAM**.
4. When **Auto-Pause** is enabled, compiles `scripts/autopause.cs` once using Windows' built-in .NET `csc.exe` into a tiny native executable that polls foreground window coverage every 500ms and toggles `mpv` playback over its named pipe IPC (`\\.\pipe\mpv-wallpaper-lite`).

---

## Troubleshooting

- **Desktop icons are hidden:** Enable **Right-click Desktop → View → Show desktop icons** (required by Windows 11 24H2's shell view hierarchy).
- **Wallpaper disappears after changing Windows theme or waking from Sleep:** Double-click `start.bat` to re-attach to the refreshed desktop layer.
- **`mpv.exe not found`:** Double-click `install_mpv.bat` or place portable `mpv.exe` inside `mpv\mpv.exe`.

---

## License

[MIT](LICENSE)
