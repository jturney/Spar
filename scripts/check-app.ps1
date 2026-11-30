# Launches a packaged app from `.build\apps\` and checks that it opens a window with the app's
# icon and keeps running without the host reporting a problem: its page, renderer, plugins and
# extensions load from inside the folder. It quits the app afterwards. Briefly shows the window.
#
#   pwsh scripts/check-app.ps1 <Product> [-StartLink <link>] [-Extension <id>]
#
# -StartLink opens the app on a deep link (SPAR_START_LINK, docs/desktop.md), such as a screen
# that shows an extension; -Extension then checks that the extension's helper is running, from
# the bundle shipped in the app's folder.
#
# The app runs with PATH cut to Windows' own folders and a fresh %LOCALAPPDATA%, as on a machine
# that has never had Swift or the app, so a DLL the folder lacks fails the check.

param([Parameter(Mandatory = $true, Position = 0)][string]$Product, [string]$StartLink, [string]$Extension)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)

$app = Join-Path (Get-Location) ".build\apps\$Product"
$executable = Join-Path $app "$Product.exe"
if (-not (Test-Path $executable)) {
    Write-Error "check: $app isn't built; run scripts/package-windows.ps1 $Product" -ErrorAction Continue
    exit 1
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class SparWindowIcon {
    [DllImport("user32.dll")] static extern IntPtr GetClassLongPtrW(IntPtr window, int index);

    // The large and small icons of the window's class: GCLP_HICON and GCLP_HICONSM.
    public static bool Has(IntPtr window) {
        return GetClassLongPtrW(window, -14) != IntPtr.Zero
            && GetClassLongPtrW(window, -34) != IntPtr.Zero;
    }
}
'@

$log = New-TemporaryFile
$state = Join-Path ([System.IO.Path]::GetTempPath()) "spar-check-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $state | Out-Null
$windows = [Environment]::GetFolderPath('Windows')
$saved = @{ PATH = $env:PATH; LOCALAPPDATA = $env:LOCALAPPDATA; SPAR_REPORT_READY = $env:SPAR_REPORT_READY; SPAR_START_LINK = $env:SPAR_START_LINK }
$env:PATH = "$windows\System32;$windows;$windows\System32\Wbem;$windows\System32\WindowsPowerShell\v1.0"
$env:LOCALAPPDATA = $state
$env:SPAR_REPORT_READY = '1'
$env:SPAR_START_LINK = $StartLink
try {
    $process = Start-Process -FilePath $executable -WorkingDirectory $state -RedirectStandardError $log -PassThru
} finally {
    foreach ($name in $saved.Keys) {
        if ($null -eq $saved[$name]) { Remove-Item "env:$name" -ErrorAction SilentlyContinue }
        else { Set-Item "env:$name" $saved[$name] }
    }
}

function Report([string]$Problem) {
    Write-Host "check: $Product $Problem"
    Get-Content $log | Write-Host
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    exit 1
}

# Up to three minutes: a fresh WebView2 profile starts cold on a busy runner.
$ready = $false
for ($i = 0; $i -lt 1800 -and -not $ready; $i++) {
    Start-Sleep -Milliseconds 100
    if ($process.HasExited) { Report "quit with exit code $($process.ExitCode) before it was ready" }
    $ready = (Get-Content $log -Raw -ErrorAction SilentlyContinue) -match '\[Spar\] ready'
}
if (-not $ready) { Report 'never became ready' }
# Long enough for the page to render with its plugins and extensions.
Start-Sleep -Seconds 4
$process.Refresh()
if ($process.HasExited) { Report "quit with exit code $($process.ExitCode)" }
if (-not [SparWindowIcon]::Has($process.MainWindowHandle)) { Report "opened a window without the app's icon" }
if ($Extension) {
    $bundle = Join-Path $app "Extensions\$Extension.sparextension\"
    $helper = Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($bundle, 'OrdinalIgnoreCase') }
    if (-not $helper) { Report "isn't running its $Extension extension's helper from $bundle" }
}
if ((Get-Content $log -Raw) -match '\[Spar\] (error|warning)') { Report 'reported problems:' }
Stop-Process -Id $process.Id -Force
$process.WaitForExit(10000) | Out-Null
# WebView2's helper processes can outlive the app for a moment and hold the profile, so a
# leftover temporary folder is reported rather than failing the check.
foreach ($path in $log, $state) {
    for ($try = 0; $try -lt 5 -and (Test-Path $path); $try++) {
        try { Remove-Item $path -Recurse -Force -ErrorAction Stop } catch { Start-Sleep -Milliseconds 500 }
    }
    if (Test-Path $path) { Write-Host "left behind: $path" }
}
$running = if ($Extension) { ", ran its $Extension extension," } else { '' }
Write-Host "check: $Product opened its window with its icon$running and ran with no problems reported"
