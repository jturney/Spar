# Fetches Microsoft's WebView2 SDK at the pinned version into Vendor/WebView2, for building the
# Windows host. Run it once on a Windows machine, and again after the pin changes:
#
#   pwsh scripts/fetch-webview2.ps1
#
# It downloads the SDK's NuGet package, checks it against the pinned SHA-256, and keeps only what
# the host uses: the headers, the loader DLL for x64 and arm64, and the license and notices.

$ErrorActionPreference = 'Stop'

$Version = '1.0.4314.35'
$Sha256 = '90778deb1b77e36292828b4b5833c9255c27533f40e0ddd55891ae718944edc4'

$Root = Split-Path -Parent $PSScriptRoot
$Destination = Join-Path $Root 'Vendor/WebView2'
$Stamp = Join-Path $Destination 'VERSION'
if ((Test-Path $Stamp) -and ((Get-Content $Stamp -Raw).Trim() -eq $Version)) {
    Write-Host "WebView2 SDK $Version is already in $Destination"
    exit 0
}

$Work = Join-Path ([System.IO.Path]::GetTempPath()) "spar-webview2-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $Work | Out-Null
try {
    $Package = Join-Path $Work 'webview2.zip'
    $Url = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$Version/microsoft.web.webview2.$Version.nupkg"
    Invoke-WebRequest -Uri $Url -OutFile $Package -UseBasicParsing
    $Actual = (Get-FileHash -Algorithm SHA256 $Package).Hash.ToLowerInvariant()
    if ($Actual -ne $Sha256) {
        throw "the WebView2 SDK package's SHA-256 is $Actual, not the pinned $Sha256"
    }
    $Unpacked = Join-Path $Work 'package'
    Expand-Archive -Path $Package -DestinationPath $Unpacked

    foreach ($Folder in 'include', 'x64', 'arm64') {
        $Path = Join-Path $Destination $Folder
        if (Test-Path $Path) { Remove-Item -Recurse -Force $Path }
        New-Item -ItemType Directory -Path $Path | Out-Null
    }
    $Native = Join-Path $Unpacked 'build/native'
    Copy-Item (Join-Path $Native 'include/WebView2.h') (Join-Path $Destination 'include')
    Copy-Item (Join-Path $Native 'include/WebView2EnvironmentOptions.h') (Join-Path $Destination 'include')
    Copy-Item (Join-Path $Native 'x64/WebView2Loader.dll') (Join-Path $Destination 'x64')
    Copy-Item (Join-Path $Native 'arm64/WebView2Loader.dll') (Join-Path $Destination 'arm64')
    Copy-Item (Join-Path $Unpacked 'LICENSE.txt') $Destination
    Copy-Item (Join-Path $Unpacked 'NOTICE.txt') $Destination
    Set-Content -Path $Stamp -Value $Version -NoNewline
    Write-Host "WebView2 SDK $Version is in $Destination"
} finally {
    Remove-Item -Recurse -Force $Work
}
