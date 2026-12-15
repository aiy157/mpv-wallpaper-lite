param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string]$VideoPath,

    [ValidateSet("", "igpu", "dgpu", "intel", "nvidia", "toggle")]
    [string]$Gpu = "",

    [string]$Monitor = "",

    [ValidateSet("", "on", "off", "toggle")]
    [string]$AutoPause = "",

    [switch]$Pick,
    [switch]$Stop,
    [switch]$ForceRestart,
    [switch]$NoPoster,
    [int]$StartupDelay = 0
)

$ErrorActionPreference = "Stop"

if ($StartupDelay -gt 0) {
    Start-Sleep -Seconds $StartupDelay
}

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
$helperDllPath = Join-Path $stateDir "DesktopHelper.dll"
$helperSrcPath = Join-Path $scriptDir "desktop_helper.cs"
$gpuCacheFile     = Join-Path $stateDir "gpu_cache.json"
$posterPath       = Join-Path $stateDir "poster.jpg"
$posterSourceFile = Join-Path $stateDir "poster_source.txt"
$lastFile         = Join-Path $stateDir "last_video.txt"
$gpuFile       = Join-Path $stateDir "gpu.txt"
$monitorFile   = Join-Path $stateDir "monitor.txt"
$autoPauseFile = Join-Path $stateDir "autopause.txt"
$titleTag      = "MPV_WALLPAPER_LITE_HOST"
$ipcPipeName   = "mpv-wallpaper-lite"

function New-TopMostOwner {
    Add-Type -AssemblyName System.Windows.Forms
    $f = New-Object System.Windows.Forms.Form
    $f.TopMost = $true
    $f.ShowInTaskbar = $false
    $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedToolWindow
    $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $f.Location = New-Object System.Drawing.Point(-32000, -32000)
    $f.Size = New-Object System.Drawing.Size(1, 1)
    $f.Opacity = 0
    $f.Show()
    $f.Activate()
    return $f
}

function Show-Alert {
    param([string]$Message, [string]$Title = "mpv-wallpaper-lite")
    try {
        $owner = New-TopMostOwner
        try {
            [System.Windows.Forms.MessageBox]::Show(
                $owner,
                $Message,
                $Title,
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
        } finally {
            $owner.Dispose()
        }
    } catch {
        Write-Warning $Message
    }
}

function Ask-YesNo {
    param([string]$Message, [string]$Title = "mpv-wallpaper-lite")
    try {
        $owner = New-TopMostOwner
        try {
            $res = [System.Windows.Forms.MessageBox]::Show(
                $owner,
                $Message,
                $Title,
                [System.Windows.Forms.MessageBoxButtons]::YesNo,
                [System.Windows.Forms.MessageBoxIcon]::Question
            )
            return ($res -eq [System.Windows.Forms.DialogResult]::Yes)
        } finally {
            $owner.Dispose()
        }
    } catch {
        return $false
    }
}

function Select-VideoDialog {
    $owner = New-TopMostOwner
    try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = "Select Video Wallpaper (MP4 / MKV / WebM)"
        $dlg.Filter = "Video Files (*.mp4;*.mkv;*.webm;*.mov;*.avi)|*.mp4;*.mkv;*.webm;*.mov;*.avi|All Files (*.*)|*.*"
        if (Test-Path $lastFile) {
            $prev = (Get-Content -Path $lastFile -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($prev -and (Test-Path (Split-Path -Parent $prev.Trim()))) {
                $dlg.InitialDirectory = Split-Path -Parent $prev.Trim()
            }
        }
        if ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) {
            return $dlg.FileName
        }
        return $null
    } finally {
        $owner.Dispose()
    }
}

function Get-CscPath {
    $csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    if (Test-Path $csc) { return $csc }
    $csc32 = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
    if (Test-Path $csc32) { return $csc32 }
    return $null
}

function Ensure-DesktopHelperLoaded {
    if ("DesktopWallpaperHelper" -as [type]) { return }

    $needsBuild = (-not (Test-Path -LiteralPath $helperDllPath)) -or
        ((Test-Path -LiteralPath $helperSrcPath) -and
         ((Get-Item -LiteralPath $helperSrcPath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $helperDllPath).LastWriteTimeUtc))

    if ($needsBuild -and (Test-Path -LiteralPath $helperSrcPath)) {
        $csc = Get-CscPath
        if ($csc) {
            & $csc /nologo /optimize /target:library "/out:$helperDllPath" "$helperSrcPath" | Out-Null
        }
    }

    if (Test-Path -LiteralPath $helperDllPath) {
        Add-Type -Path $helperDllPath
    } elseif (Test-Path -LiteralPath $helperSrcPath) {
        Add-Type -Path $helperSrcPath
    } else {
        throw "Desktop helper source missing: $helperSrcPath"
    }
}

function Ensure-AutoPauseBinary {
    if (-not (Test-Path -LiteralPath $apSrcPath)) { return $null }
    $needsBuild = (-not (Test-Path -LiteralPath $apExePath)) -or
        ((Get-Item -LiteralPath $apSrcPath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $apExePath).LastWriteTimeUtc)
    if (-not $needsBuild) { return $apExePath }

    $csc = Get-CscPath
    if (-not $csc) { return $null }

    & $csc /nologo /optimize /target:winexe "/out:$apExePath" "$apSrcPath" | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $apExePath)) {
        return $apExePath
    }
    return $null
}

function Get-RunningWallpaperPid {
    if (Test-Path $pidFile) {
        $savedPid = (Get-Content -Path $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($savedPid -and $savedPid.Trim() -match '^\d+$') {
            $p = Get-Process -Id ([int]$savedPid.Trim()) -ErrorAction SilentlyContinue
            if ($p -and $p.ProcessName -eq "mpv") {
                return $p.Id
            }
        }
    }
    return $null
}

function Send-MpvIpcCommand {
    param([object[]]$CommandArgs)
    try {
        $pipe = New-Object System.IO.Pipes.NamedPipeClientStream(".", $ipcPipeName, [System.IO.Pipes.PipeDirection]::Out)
        try {
            $pipe.Connect(350)
            $payload = (@{ command = $CommandArgs } | ConvertTo-Json -Compress) + "`n"
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
            $pipe.Write($bytes, 0, $bytes.Length)
            $pipe.Flush()
            return $true
        } finally {
            $pipe.Dispose()
        }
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

    $runningPid = Get-RunningWallpaperPid
    if ($runningPid) {
        Stop-Process -Id $runningPid -Force -ErrorAction SilentlyContinue
        $stopped = $true
    }
    Remove-Item -Path $pidFile -Force -ErrorAction SilentlyContinue

    # Only query WMI if any mpv.exe is still running (avoids ~700ms WMI stall on normal runs)
    $remainingMpv = @(Get-Process -Name "mpv" -ErrorAction SilentlyContinue)
    if ($remainingMpv.Count -gt 0) {
        $orphans = Get-CimInstance Win32_Process -Filter "Name='mpv.exe'" -ErrorAction SilentlyContinue |
            Where-Object {
                $_.CommandLine -and (
                    $_.CommandLine -like "*$titleTag*" -or
                    $_.CommandLine -like "*MPV_WALLPAPER_HOST*"
                )
            }
        foreach ($o in $orphans) {
            Stop-Process -Id $o.ProcessId -Force -ErrorAction SilentlyContinue
            $stopped = $true
        }
    }

    return $stopped
}

function Check-ConflictingWallpaperApps {
    $conflictNames = @("Lively.Watchdog", "Lively", "wallpaper64", "wallpaper32", "Sucrose.Watchdog", "Sucrose.Launcher")
    $found = @(Get-Process -Name $conflictNames -ErrorAction SilentlyContinue)
    if ($found.Count -eq 0) { return }

    $appList = ($found | Select-Object -ExpandProperty ProcessName -Unique) -join ", "
    $msg = "Another live wallpaper app is currently running ($appList).`n`nIt can cover mpv-wallpaper-lite and make the old wallpaper appear stuck on screen.`n`nClose it now so your new wallpaper shows up?"
    if (Ask-YesNo $msg) {
        # Kill watchdogs first so they do not respawn the main app
        foreach ($name in @("Lively.Watchdog", "Sucrose.Watchdog", "Lively", "Sucrose.Launcher", "wallpaper64", "wallpaper32")) {
            Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        # Also kill any mpv child spawned by Lively / Freely Wallpaper (never kills normal user mpv)
        $remaining = @(Get-Process -Name "mpv" -ErrorAction SilentlyContinue)
        if ($remaining.Count -gt 0) {
            Get-CimInstance Win32_Process -Filter "Name='mpv.exe'" -ErrorAction SilentlyContinue |
                Where-Object { $_.CommandLine -and ($_.CommandLine -match 'FreelyWallpaper|Lively|Live Wallpapers') } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        }
        Start-Sleep -Milliseconds 300
    }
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

function Resolve-GpuAdapter {
    param([string]$Mode)

    # Read cached GPU adapter map first (eliminates ~3000ms WMI query on every launch!)
    if (Test-Path -LiteralPath $gpuCacheFile) {
        try {
            $cache = Get-Content -LiteralPath $gpuCacheFile -Raw | ConvertFrom-Json
            if ($Mode -eq "dgpu") {
                if ($cache.dgpu) { return [string]$cache.dgpu }
                return $null
            } else {
                if ($cache.igpu) { return [string]$cache.igpu }
                return $null
            }
        } catch { }
    }

    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -and $_.Name -notlike "*Basic Display*" -and $_.Name -notlike "*Virtual*" })

    $discrete = ($gpus | Where-Object {
        $_.Name -match 'NVIDIA|GeForce|RTX|GTX|Quadro|Radeon RX|Intel.*Arc'
    } | Select-Object -First 1).Name

    $integrated = ($gpus | Where-Object {
        ($_.Name -match 'Intel.*(UHD|Iris|HD Graphics|Graphics)' -and $_.Name -notmatch 'Arc') -or
        ($_.Name -match 'AMD Radeon\(TM\) Graphics|Radeon Graphics|Vega')
    } | Select-Object -First 1).Name

    try {
        @{ igpu = $integrated; dgpu = $discrete } | ConvertTo-Json -Compress | Set-Content -LiteralPath $gpuCacheFile -Encoding UTF8
    } catch { }

    if ($Mode -eq "dgpu") { return $discrete }
    return $integrated
}

function Test-PosterNeedsUpdate {
    param([string]$Video)
    if ($NoPoster) { return $false }
    if (-not (Test-Path -LiteralPath $posterPath)) { return $true }
    if (-not (Test-Path -LiteralPath $posterSourceFile)) { return $true }
    $prev = (Get-Content -LiteralPath $posterSourceFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    return (-not $prev) -or ($prev.Trim() -ne $Video)
}

function Update-StaticPosterWallpaper {
    param([string]$MpvPath, [string]$Video)
    if ($NoPoster) { return }
    try {
        $tmpDir = Join-Path $stateDir "poster_tmp"
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        & $MpvPath --no-config --no-audio --no-terminal --frames=1 --vo=image --vo-image-format=jpg --vo-image-jpeg-quality=92 "--vo-image-outdir=$tmpDir" "$Video" 2>&1 | Out-Null
        $frame = Get-ChildItem -LiteralPath $tmpDir -Filter "*.jpg" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($frame) {
            Copy-Item -LiteralPath $frame.FullName -Destination $posterPath -Force
            Ensure-DesktopHelperLoaded
            [DesktopWallpaperHelper]::SetStaticWallpaper($posterPath) | Out-Null
            Set-Content -LiteralPath $posterSourceFile -Value $Video -Encoding UTF8
            Start-Sleep -Milliseconds 150
        }
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    } catch { }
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

# Warn & optionally close conflicting live wallpaper apps (e.g. Lively / Freely Wallpaper / Wallpaper Engine)
Check-ConflictingWallpaperApps

# Track whether hardware/layout config changed (determines if instant IPC hot-swap is possible)
$configChanged = $ForceRestart.IsPresent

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
    $configChanged = $true
} elseif ($normalizedGpu -in @("igpu", "dgpu")) {
    if ($normalizedGpu -ne $gpuMode) { $configChanged = $true }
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
        if ($mTrim -ne $monitorSpec) { $configChanged = $true }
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
    $configChanged = $true
} elseif ($AutoPause -in @("on", "off")) {
    $newAp = ($AutoPause -eq "on")
    if ($newAp -ne $autoPauseEnabled) { $configChanged = $true }
    $autoPauseEnabled = $newAp
    Set-Content -Path $autoPauseFile -Value $AutoPause -Encoding ASCII
}

$posterNeedsUpdate = Test-PosterNeedsUpdate -Video $resolvedVideo

# Fast path: if our mpv is already running with the same settings & poster is up to date, hot-swap in ~50ms!
if ((-not $configChanged) -and (-not $posterNeedsUpdate)) {
    $existingPid = Get-RunningWallpaperPid
    if ($existingPid) {
        if (Send-MpvIpcCommand @("loadfile", $resolvedVideo, "replace")) {
            Send-MpvIpcCommand @("set_property", "pause", $false) | Out-Null
            Write-Host "Switched wallpaper instantly via IPC: $resolvedVideo" -ForegroundColor Green
            exit 0
        }
    }
}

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

# Update Windows static fallback wallpaper to frame #1 once whenever a new video is chosen
if ($posterNeedsUpdate) {
    Update-StaticPosterWallpaper -MpvPath $mpvExe -Video $resolvedVideo
}

$adapterName = Resolve-GpuAdapter -Mode $gpuMode
$gpuDisplay = if ($adapterName) { "$adapterName ($gpuMode)" } else { "System Default ($gpuMode)" }
Write-Host "Wallpaper GPU  : $gpuDisplay" -ForegroundColor Cyan
Write-Host "Target Monitor : $monitorSpec" -ForegroundColor Cyan
Write-Host "Auto-Pause     : $(if ($autoPauseEnabled) { 'ON (pauses on fullscreen/maximized apps)' } else { 'OFF (lowest RAM)' })" -ForegroundColor Cyan

# Stop previous wallpaper instance so videos never stack
Stop-WallpaperMpv | Out-Null

# 1. Launch mpv with GPU hardware decode, IPC pipe (0 MB extra RAM), and minimal buffers
$mpvArgs = @(
    "--hwdec=d3d11va"
    "--vo=gpu"
    "--gpu-api=d3d11"
)
if ($adapterName) {
    $mpvArgs += "--d3d11-adapter=`"$adapterName`""
}
$mpvArgs += @(
    "--input-ipc-server=\\.\pipe\$ipcPipeName"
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

# Pre-load pre-compiled DesktopHelper.dll while mpv initializes its window (parallelized!)
Ensure-DesktopHelperLoaded

# Wait until mpv creates its video window (poll fast every 40ms, up to ~6 seconds)
$mpvHwnd = [IntPtr]::Zero
for ($i = 0; $i -lt 150; $i++) {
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
    Start-Sleep -Milliseconds 40
}

if ($mpvHwnd -eq [IntPtr]::Zero) {
    Stop-WallpaperMpv | Out-Null
    Show-Alert "Timed out waiting for mpv window."
    exit 1
}

# 2. Embed mpv behind Desktop icons (Win 10/11 23H2, Win 11 24H2+, and Multi-Monitor)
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
