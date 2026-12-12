# mpv-wallpaper-lite

> Ultra-low-RAM live video wallpaper for **Windows 10 & Windows 11 (including 24H2 / 25H2+)** powered by native `mpv` + Win32 API — no Electron, no Chromium, no Python, no FFmpeg required.

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011%20(24H2%2B)-0078D6?logo=windows)](#)
[![Engine](https://img.shields.io/badge/Engine-mpv%20%2B%20D3D11VA-691F69)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Most live wallpaper apps bundle Chromium/Electron/WebView2 or allocate huge uncompressed frame buffers, easily consuming **500–900 MB of RAM**. `mpv-wallpaper-lite` embeds a minimal, GPU-accelerated `mpv` instance directly behind your desktop icons and immediately exits the launcher script — leaving **only `mpv.exe`** running at **~0.7% CPU** and a fraction of the RAM.

---

## Features

- **Windows 11 24H2 / 25H2+ Ready:** Automatically detects the new Raised Desktop compositor (`Progman` with `WS_EX_NOREDIRECTIONBITMAP` + `WS_EX_LAYERED` child Z-order) and falls back cleanly to legacy `WorkerW` on Windows 10 / Windows 11 ≤ 23H2.
- **Tuned for Ultra-Low RAM:** Strips Lua scripts/OSC, minimizes hardware decode surface pools (`--hwdec-extra-frames=0`), uses 8-bit FBOs (`--fbo-format=rgba8`), dumb GPU mode (`--gpu-dumb-mode=yes`), and tiny demuxer buffers (`2M`).
- **Auto-Fit Screen Converter (No FFmpeg Needed):** Detects your monitor's true physical resolution (DPI-aware) and converts oversized 4K loops into crisp, audio-free Lanczos H.264 (`CRF 16`) MP4s matching your display — cutting RAM by another ~40% with zero visible quality loss.
- **iGPU / dGPU Switcher:** 1-click toggle between Integrated GPU (Intel UHD / Iris / AMD APU) and Discrete GPU (NVIDIA / AMD RX) on dual-GPU laptops.
- **Safe PID Management:** Tracks only its own wallpaper process — stopping or switching wallpapers will never kill normal `mpv` windows you use for watching videos.
- **Zero Extra Runtimes:** Built purely with built-in Windows PowerShell + Win32 P/Invoke + `mpv`.

---

## Real RAM Benchmarks

Measured on a Windows 11 (Build 26300) laptop with **Intel UHD Graphics + NVIDIA RTX 2050** and a **1920×1080 @ 144Hz** display playing a 30 fps H.264 video loop:

| Setup | Video | Working Set | Commit | CPU |
|---|---|---:|---:|---:|
| Typical Chromium/WPF Wallpaper App | 4K (`3840×2160`) | ~700–900 MB | ~750–1000 MB | 2–5% |
| Native Windows `MFPlay.dll` | 4K (`3840×2160`) | 485 MB | 493 MB | ~1.5% |
| Untuned `mpv` (default flags) | 4K (`3840×2160`) | 475 MB | 459 MB | ~1.9% |
| **`mpv-wallpaper-lite` (Intel iGPU)** | **4K (`3840×2160`)** | **271 MB** | **254 MB** | **~1.0%** |
| **`mpv-wallpaper-lite` (RTX 2050 dGPU)** | **1080p (screen-fit)** | **182 MB** | **283 MB** | **~1.1%** |
| **`mpv-wallpaper-lite` (Intel iGPU)** | **1080p (screen-fit)** | **162 MB** | **146 MB** | **~0.7%** |

> **Tip:** On Task Manager's Memory column (*Private Working Set*), the 1080p Intel iGPU mode typically shows around **~110–140 MB** — roughly **5×–6× lower** than common live wallpaper apps.

---

## Quick Start

### 1. Install `mpv`
Open **Command Prompt** or **PowerShell** and run:
```bat
winget install --exact --id shinchiro.mpv
```
*(Alternatively, download a portable Windows build of `mpv` and drop `mpv.exe` into `mpv\mpv.exe` inside this repo folder.)*

### 2. Run
Download or clone this repository, then double-click:
- **`start.bat`** — Pick a video file on first run (or drag & drop any `.mp4` / `.mkv` / `.webm` onto `start.bat`). Your last video is remembered automatically.
- **`convert_fit_screen.bat`** *(Recommended for 4K videos on 1080p/1440p displays)* — Drag & drop a 4K video onto this file (or double-click to choose one) to create a screen-matched, ultra-low-RAM copy in `videos/` and apply it immediately.
- **`stop.bat`** — Cleanly stops the video wallpaper and restores your static Windows wallpaper.

---

## Included Launchers

| File | What It Does |
|---|---|
| `start.bat` | Launch saved wallpaper (or drag & drop a video file onto it) |
| `choose_video.bat` | Open Windows File Picker to switch to a different video |
| `convert_fit_screen.bat` | Auto-detect monitor resolution & convert video to low-RAM H.264 MP4 |
| `stop.bat` | Stop the wallpaper `mpv` instance cleanly |
| `use_igpu.bat` | Switch to Integrated GPU (lowest RAM, coolest, best battery) |
| `use_dgpu.bat` | Switch to Discrete GPU (NVIDIA / dedicated AMD) |
| `switch_gpu.bat` | 1-click toggle between iGPU and dGPU |
| `install_startup.bat` | Register silent auto-start on Windows login (`shell:startup`) |
| `remove_startup.bat` | Remove Windows login auto-start shortcut |

---

## CLI Usage

```powershell
# Launch a specific video
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\wallpaper.ps1 -VideoPath "C:\path\to\video.mp4"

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
1. Enables **Per-Monitor DPI Awareness v2** (`SetProcessDpiAwarenessContext(-4)`) so scaled displays (125%–200%) still render at full native pixels.
2. Checks whether `Progman` has `WS_EX_NOREDIRECTIONBITMAP` with `SHELLDLL_DefView` as a direct child:
   - **Windows 11 24H2+:** Applies `WS_EX_LAYERED` (`alpha = 255`), reparents `mpv` to `Progman`, and sandwiches it via `SetWindowPos` directly **below** `SHELLDLL_DefView` and **above** the child `WorkerW`.
   - **Windows 10 / 11 ≤ 23H2:** Locates the spawned top-level `WorkerW` sibling and reparents `mpv` into it.
3. Saves the `mpv` PID to `.state/.mpv.pid` and exits immediately so PowerShell uses **0 MB RAM**.

---

## Troubleshooting

- **Desktop icons are hidden:** Make sure **Right-click Desktop → View → Show desktop icons** is enabled (required by Windows 11 24H2's shell view hierarchy).
- **Wallpaper disappears after changing Windows theme or waking from Sleep:** Simply double-click `start.bat` to re-attach to the refreshed desktop layer.
- **`mpv.exe not found`:** Install via `winget install --exact --id shinchiro.mpv` or place `mpv.exe` inside `mpv\mpv.exe`.

---

## License

[MIT](LICENSE)
