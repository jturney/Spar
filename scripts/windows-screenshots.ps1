# Screenshots of example apps in their Windows windows, light and dark, for looking at by eye.
#
#   pwsh scripts/windows-screenshots.ps1 [out]
#
# Needs the examples built (swift build). For the dark shots it switches the user's app theme to
# dark while they're taken, and puts it back afterwards, even if a shot fails; on a machine in use,
# windows change color meanwhile.

param([string]$Out = 'screenshots')

$ErrorActionPreference = 'Stop'

# The capture draws with System.Drawing, which is whole on Windows PowerShell and split across
# several assemblies on PowerShell 7; from PowerShell 7 the script runs itself on the former,
# which every Windows has.
if ($PSVersionTable.PSEdition -eq 'Core') {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath $Out
    exit $LASTEXITCODE
}

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class SparWindowShot {
    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out RECT value, int size);

    // PW_RENDERFULLCONTENT: the window as composed, WebView2's content included. The window's
    // rectangle includes the invisible resize borders, which print black, so the shot is cropped
    // to the frame Windows draws (DWMWA_EXTENDED_FRAME_BOUNDS).
    public static void Save(IntPtr window, string path) {
        SetForegroundWindow(window);
        RECT rect;
        GetWindowRect(window, out rect);
        RECT frame;
        if (DwmGetWindowAttribute(window, 9, out frame, Marshal.SizeOf(typeof(RECT))) != 0) {
            frame = rect;
        }
        using (var whole = new Bitmap(rect.Right - rect.Left, rect.Bottom - rect.Top)) {
            using (var graphics = Graphics.FromImage(whole)) {
                IntPtr dc = graphics.GetHdc();
                PrintWindow(window, dc, 2);
                graphics.ReleaseHdc(dc);
            }
            var visible = new Rectangle(
                frame.Left - rect.Left, frame.Top - rect.Top,
                frame.Right - frame.Left, frame.Bottom - frame.Top);
            using (var cropped = whole.Clone(visible, whole.PixelFormat)) {
                cropped.Save(path, ImageFormat.Png);
            }
        }
    }
}
'@

$bin = (swift build --show-bin-path).Trim()
$StationLink = '[{"station":{"_0":3}}]'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Personalize = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$original = (Get-ItemProperty -Path $Personalize -Name AppsUseLightTheme -ErrorAction SilentlyContinue).AppsUseLightTheme

# Removes a run's log and state folder. WebView2's helper processes can outlive the app for a
# moment and hold the profile, so a leftover temporary folder is reported rather than failing.
function Remove-Scratch([string[]]$Paths) {
    foreach ($path in $Paths) {
        for ($try = 0; $try -lt 5 -and (Test-Path $path); $try++) {
            try { Remove-Item $path -Recurse -Force -ErrorAction Stop } catch { Start-Sleep -Milliseconds 500 }
        }
        if (Test-Path $path) { Write-Host "left behind: $path" }
    }
}

function Shoot([string]$App, [string]$Scheme) {
    Set-ItemProperty -Path $Personalize -Name AppsUseLightTheme -Value ($(if ($Scheme -eq 'dark') { 0 } else { 1 })) -Type DWord
    $log = New-TemporaryFile
    $state = Join-Path ([System.IO.Path]::GetTempPath()) "spar-shots-$([guid]::NewGuid())"
    $env:SPAR_REPORT_READY = '1'
    # What a slow or stuck start got to, shown when it doesn't become ready.
    $env:SPAR_TRACE = '1'
    $env:LOCALAPPDATA_SAVED = $env:LOCALAPPDATA
    # A fresh place for the app's window placements and WebView2 profile.
    $env:LOCALAPPDATA = $state
    # Workspace starts on a station, so its form, chart and table show.
    $env:SPAR_START_LINK = $(if ($App -eq 'Workspace') { $StationLink } else { '' })
    try {
        $process = Start-Process -FilePath (Join-Path $bin "$App.exe") -RedirectStandardError $log -PassThru
    } finally {
        $env:LOCALAPPDATA = $env:LOCALAPPDATA_SAVED
    }
    $ready = $false
    # Up to 90 seconds: a fresh WebView2 profile starts cold, and the heaviest example takes a
    # while on a busy runner.
    for ($i = 0; $i -lt 900 -and -not $ready; $i++) {
        Start-Sleep -Milliseconds 100
        $ready = (Get-Content $log -Raw -ErrorAction SilentlyContinue) -match '\[Spar\] ready'
    }
    if (-not $ready) {
        Get-Content $log | Write-Host
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        throw "$App never became ready"
    }
    # The first frames are fetched; give the page time to paint and any motion to settle.
    Start-Sleep -Seconds 2
    $process.Refresh()
    if ($process.HasExited) {
        Get-Content $log | Write-Host
        throw "$App exited with code $($process.ExitCode) before its screenshot"
    }
    $path = Join-Path (Resolve-Path $Out) "$App-$Scheme.png"
    [SparWindowShot]::Save($process.MainWindowHandle, $path)
    if ($process.HasExited) {
        Get-Content $log | Write-Host
        throw "$App exited with code $($process.ExitCode) while its screenshot was taken"
    }
    try {
        Stop-Process -Id $process.Id -Force
    } catch {
        Get-Content $log | Write-Host
        throw "$App exited by itself before it was stopped: $_"
    }
    $process.WaitForExit(10000) | Out-Null
    Get-Content $log | Where-Object { $_ -notmatch '\[Spar\] (ready|trace)' } | Write-Host
    Remove-Scratch $log, $state
    Write-Host $path
}

try {
    foreach ($app in 'Workspace', 'Ledger', 'Counter') {
        Shoot $app 'light'
        Shoot $app 'dark'
    }
} finally {
    if ($null -ne $original) {
        Set-ItemProperty -Path $Personalize -Name AppsUseLightTheme -Value $original -Type DWord
    }
}
