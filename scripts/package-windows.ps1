# Packages a Spar example as a Windows app: the folder `.build\apps\<Product>\`, which runs from
# wherever it's unzipped, and `.build\apps\<Product>.zip` of it.
#
#   pwsh scripts/package-windows.ps1 <Product> [options]
#
#   -Name <display name>       The app's name in Task Manager, Explorer and Start (default: the
#                              product).
#   -Version <x.y.z>           The version (default: 1.0.0).
#   -Build <n>                 The version's fourth part (default: the number of commits).
#   -Publisher <name>          The company Explorer shows (default: none).
#   -Glyph <code point>        The icon's Segoe Fluent Icons glyph, in hex (default: E71D, All
#                              apps).
#   -Extension <Product>=<id>:<element>[,<element>...]
#                              Builds an extension's helper and ships it in Extensions\, signed
#                              with the publisher's key; repeat it for each extension.
#   -ExtensionKeys <folder>    Where the publisher's key pair is, made there if there's none
#                              (default: .build\extension-keys).
#
# Windows has no system Swift runtime, so the folder carries the DLLs its executables import:
# Swift's runtime and Foundation, and the C++ runtime from Visual Studio's redistributable files.
# It relies on the WebView2 Runtime, which Windows 10 and 11 keep up to date. Run it on Windows
# with the WebView2 SDK fetched (scripts/fetch-webview2.ps1). See docs/packaging.md.

param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Product,
    [string]$Name,
    [string]$Version = '1.0.0',
    [string]$Build,
    [string]$Publisher,
    [string]$Glyph = 'E71D',
    [string[]]$Extension = @(),
    [string]$ExtensionKeys
)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$repository = (Get-Location).Path

function Fail([string]$Message) {
    Write-Error "package: $Message" -ErrorAction Continue
    exit 1
}

if (-not $Name) { $Name = $Product }
if (-not $ExtensionKeys) { $ExtensionKeys = Join-Path $repository '.build\extension-keys' }
if (-not $Build) { $Build = (git rev-list --count HEAD).Trim() }
$parts = @($Version -split '\.') + @($Build)
if ($parts.Count -ne 4 -or ($parts | Where-Object { $_ -notmatch '^\d+$' -or [int64]$_ -gt 65535 })) {
    Fail "the version and build make $($parts -join '.'), not four numbers up to 65535"
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public static class SparPackage {
    // The DLLs a PE file imports, directly or delay-loaded, as its import tables name them.
    public static string[] Imports(string path) {
        byte[] file = File.ReadAllBytes(path);
        int pe = BitConverter.ToInt32(file, 0x3C);
        if (BitConverter.ToUInt32(file, pe) != 0x00004550) {
            throw new InvalidDataException(path + " isn't a Windows executable");
        }
        int coff = pe + 4;
        int sectionCount = BitConverter.ToUInt16(file, coff + 2);
        int optional = coff + 20;
        int sections = optional + BitConverter.ToUInt16(file, coff + 16);
        bool wide = BitConverter.ToUInt16(file, optional) == 0x20B;
        int directoryCount = BitConverter.ToInt32(file, optional + (wide ? 108 : 92));
        int directories = optional + (wide ? 112 : 96);
        var names = new List<string>();
        // The import table's descriptors are 20 bytes with the name at 12; the delay-load
        // table's are 32 bytes with the name at 4.
        Names(file, sections, sectionCount, directories, directoryCount, 1, 20, 12, names);
        Names(file, sections, sectionCount, directories, directoryCount, 13, 32, 4, names);
        return names.ToArray();
    }

    static void Names(
        byte[] file, int sections, int sectionCount, int directories, int directoryCount,
        int directory, int stride, int nameField, List<string> names) {
        if (directory >= directoryCount) return;
        uint table = BitConverter.ToUInt32(file, directories + directory * 8);
        if (table == 0) return;
        int offset = Offset(file, sections, sectionCount, table);
        for (int entry = offset; ; entry += stride) {
            uint name = BitConverter.ToUInt32(file, entry + nameField);
            if (name == 0) break;
            int start = Offset(file, sections, sectionCount, name);
            int end = Array.IndexOf(file, (byte)0, start);
            names.Add(Encoding.ASCII.GetString(file, start, end - start));
        }
    }

    static int Offset(byte[] file, int sections, int sectionCount, uint rva) {
        for (int i = 0; i < sectionCount; i++) {
            int section = sections + i * 40;
            uint size = Math.Max(
                BitConverter.ToUInt32(file, section + 8), BitConverter.ToUInt32(file, section + 16));
            uint address = BitConverter.ToUInt32(file, section + 12);
            if (rva >= address && rva < address + size) {
                return (int)(rva - address + BitConverter.ToUInt32(file, section + 20));
            }
        }
        throw new InvalidDataException("an import names an address outside every section");
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr BeginUpdateResource(string file, bool deleteExisting);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool UpdateResource(
        IntPtr update, IntPtr type, IntPtr name, ushort language, byte[] data, uint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool EndUpdateResource(IntPtr update, bool discard);

    const int Icon = 3, GroupIcon = 14, VersionInfo = 16;
    const ushort Neutral = 0, English = 0x0409;

    // Embeds an .ico as the executable's icon resource 1, which Explorer, the taskbar and the
    // host's windows show, and a version resource, whose description Task Manager shows.
    public static void Stamp(
        string executable, string ico, ushort[] version, Dictionary<string, string> strings) {
        byte[] icon = File.ReadAllBytes(ico);
        int count = BitConverter.ToUInt16(icon, 4);
        IntPtr update = BeginUpdateResource(executable, false);
        if (update == IntPtr.Zero) throw new Win32Exception();
        bool done = false;
        try {
            // RT_GROUP_ICON is the .ico's directory with each image's offset replaced by the
            // ID of the RT_ICON resource that holds it.
            var group = new MemoryStream();
            var writer = new BinaryWriter(group);
            writer.Write(icon, 0, 6);
            for (int i = 0; i < count; i++) {
                int entry = 6 + i * 16;
                int size = BitConverter.ToInt32(icon, entry + 8);
                int offset = BitConverter.ToInt32(icon, entry + 12);
                var image = new byte[size];
                Array.Copy(icon, offset, image, 0, size);
                Update(update, Icon, i + 1, Neutral, image);
                writer.Write(icon, entry, 12);
                writer.Write((ushort)(i + 1));
            }
            writer.Flush();
            Update(update, GroupIcon, 1, Neutral, group.ToArray());
            Update(update, VersionInfo, 1, English, Version(version, strings));
            done = true;
        } finally {
            if (!EndUpdateResource(update, !done) && done) throw new Win32Exception();
        }
    }

    static void Update(IntPtr update, int type, int name, ushort language, byte[] data) {
        if (!UpdateResource(update, new IntPtr(type), new IntPtr(name), language, data, (uint)data.Length)) {
            throw new Win32Exception();
        }
    }

    // VS_VERSIONINFO: the fixed version numbers, then the strings in US English, Unicode.
    static byte[] Version(ushort[] version, Dictionary<string, string> strings) {
        var fixedInfo = new MemoryStream();
        var writer = new BinaryWriter(fixedInfo);
        uint high = (uint)version[0] << 16 | version[1];
        uint low = (uint)version[2] << 16 | version[3];
        writer.Write(0xFEEF04BDu);
        writer.Write(0x00010000u);
        writer.Write(high);
        writer.Write(low);
        writer.Write(high);
        writer.Write(low);
        writer.Write(0x3Fu);
        writer.Write(0u);
        writer.Write(0x00040004u);
        writer.Write(1u);
        writer.Write(0u);
        writer.Write(0u);
        writer.Write(0u);
        writer.Flush();
        var entries = new List<byte[]>();
        foreach (KeyValuePair<string, string> pair in strings) {
            entries.Add(Block(
                pair.Key, Encoding.Unicode.GetBytes(pair.Value + "\0"),
                (ushort)(pair.Value.Length + 1), 1));
        }
        byte[] table = Block("040904B0", null, 0, 1, entries.ToArray());
        byte[] translation = Block("Translation", new byte[] { 0x09, 0x04, 0xB0, 0x04 }, 4, 0);
        return Block(
            "VS_VERSION_INFO", fixedInfo.ToArray(), 52, 0,
            Block("StringFileInfo", null, 0, 1, table),
            Block("VarFileInfo", null, 0, 1, translation));
    }

    // A version block: its length, its value's length, its type (1 for text), its key, then its
    // value and children, each on a four-byte boundary.
    static byte[] Block(
        string key, byte[] value, ushort valueLength, ushort type, params byte[][] children) {
        var block = new MemoryStream();
        var writer = new BinaryWriter(block);
        writer.Write((ushort)0);
        writer.Write(valueLength);
        writer.Write(type);
        writer.Write(Encoding.Unicode.GetBytes(key + "\0"));
        Align(writer);
        if (value != null) writer.Write(value);
        foreach (byte[] child in children) {
            Align(writer);
            writer.Write(child);
        }
        writer.Flush();
        byte[] bytes = block.ToArray();
        BitConverter.GetBytes((ushort)bytes.Length).CopyTo(bytes, 0);
        return bytes;
    }

    static void Align(BinaryWriter writer) {
        while (writer.BaseStream.Position % 4 != 0) writer.Write((byte)0);
    }
}
'@

$architecture = switch ($env:PROCESSOR_ARCHITECTURE) {
    'AMD64' { 'x64' }
    'ARM64' { 'arm64' }
    default { Fail "Windows on $($env:PROCESSOR_ARCHITECTURE) isn't supported" }
}
$loader = Join-Path $repository "Vendor\WebView2\$architecture\WebView2Loader.dll"
if (-not (Test-Path $loader)) { Fail "the WebView2 SDK isn't fetched; run scripts/fetch-webview2.ps1" }

# Visual Studio 18's C++ library refuses Swift 6.4.2's clang 21 unless this check is off
# (docs/toolchain.md); swift-crypto's BoringSSL has C++ files.
$swiftOptions = @('-c', 'release', '-Xcxx', '-D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH')
function Swift-Build([string]$Target) {
    # Windows PowerShell turns a native command's standard error into errors, which would stop.
    $ErrorActionPreference = 'Continue'
    # The build's lines are shown as they come, timed, so a slow build shows where it is.
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    swift build @swiftOptions --product $Target 2>&1 | ForEach-Object { Write-Host "$([int]$clock.Elapsed.TotalSeconds)s $_" }
    if ($LASTEXITCODE -ne 0) { Fail "swift build --product $Target failed" }
    Write-Host "package: built $Target in $([int]$clock.Elapsed.TotalSeconds)s"
}
Write-Host "package: building $Product in release"
Swift-Build $Product
$extensions = @()
foreach ($spec in $Extension) {
    if ($spec -notmatch '^([^=]+)=([^:]+):(.+)$') { Fail "-Extension $spec isn't <Product>=<id>:<element>,..." }
    $extensions += [pscustomobject]@{ Helper = $Matches[1]; Id = $Matches[2]; Elements = @($Matches[3] -split ',') }
    Swift-Build $Matches[1]
}
if ($extensions) { Swift-Build 'spar-sign' }
$bin = (swift build @swiftOptions --show-bin-path).Trim()

# Where the DLLs an executable imports come from: the build folder, then the folders on PATH
# outside Windows' own, which is where Swift's installer puts its runtime. Anything else, such as
# kernel32.dll or an api-ms-win-* set, is Windows'. The C++ runtime is also in System32, but only
# Visual Studio's redistributable copies may ship with an app.
$windows = [Environment]::GetFolderPath('Windows')
$searchPath = @($bin) + @($env:PATH -split ';' | Where-Object { $_ -and -not $_.StartsWith($windows, 'OrdinalIgnoreCase') })
$cppRuntime = '^(vcruntime140(_1)?|msvcp140(_\d|_atomic_wait|_codecvt_ids)?|concrt140)\.dll$'
$redistributable = $null
function Cpp-Runtime-Folder {
    if ($script:redistributable) { return $script:redistributable }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) { Fail "Visual Studio isn't installed, so the C++ runtime can't be shipped" }
    $studio = (& $vswhere -latest -products * -property installationPath).Trim()
    $folder = Get-ChildItem (Join-Path $studio 'VC\Redist\MSVC') -Directory |
        Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending |
        ForEach-Object { Get-ChildItem (Join-Path $_.FullName $architecture) -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue } |
        Select-Object -First 1
    if (-not $folder) { Fail "Visual Studio has no redistributable C++ runtime for $architecture" }
    $script:redistributable = $folder.FullName
    return $script:redistributable
}

# Copies every DLL the executable needs, and those they need, into the folder beside it.
function Copy-Imports([string]$Executable) {
    $folder = Split-Path -Parent $Executable
    $pending = [System.Collections.Generic.Queue[string]]::new()
    $pending.Enqueue($Executable)
    $seen = @{}
    while ($pending.Count -gt 0) {
        foreach ($dll in [SparPackage]::Imports($pending.Dequeue())) {
            $key = $dll.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $source = $null
            # Windows' API sets and its universal C runtime are part of every Windows 10 and 11,
            # though other folders on PATH may hold copies; an app never ships them.
            if ($key -match '^(api|ext)-ms-' -or $key -eq 'ucrtbase.dll') { continue }
            if ($key -match $cppRuntime) {
                $source = Join-Path (Cpp-Runtime-Folder) $dll
                if (-not (Test-Path $source)) { Fail "Visual Studio's redistributable C++ runtime has no $dll" }
            } else {
                foreach ($directory in $searchPath) {
                    $candidate = Join-Path $directory $dll
                    if (Test-Path $candidate -PathType Leaf) { $source = $candidate; break }
                }
            }
            if ($source) {
                $destination = Join-Path $folder $dll
                if (-not (Test-Path $destination)) {
                    Copy-Item $source $destination
                    $pending.Enqueue($destination)
                }
            }
        }
    }
}

$apps = Join-Path $repository '.build\apps'
$app = Join-Path $apps $Product
if (Test-Path $app) { Remove-Item $app -Recurse -Force }
New-Item -ItemType Directory -Force -Path $app | Out-Null
$executable = Join-Path $app "$Product.exe"
Copy-Item (Join-Path $bin "$Product.exe") $executable
Copy-Item $loader $app

# Resource bundles: the page and renderer, and any other module's the product uses, which SwiftPM
# builds beside the executable as <package>_<module>.bundle folders (.resources with its older
# build system). The build folder is shared and keeps bundles of modules since renamed, so only
# those whose names the executable holds, as SwiftPM's resource accessor embeds them. The graph
# inspector's renderer is only for debug builds.
$text = [System.Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($executable))
$bundles = Get-ChildItem $bin -Directory | Where-Object { $_.Extension -in '.bundle', '.resources' }
foreach ($resources in $bundles) {
    # A directory's BaseName keeps its extension, so the module name is taken from the Name.
    $module = [System.IO.Path]::GetFileNameWithoutExtension($resources.Name)
    # The product's own bundle, if it still has one, holds its Assets folder, which nothing in the
    # executable names.
    if ($module.EndsWith("_$Product") -or $text -match "(^|[^A-Za-z0-9_])$([regex]::Escape($module))([^A-Za-z0-9_]|$)") {
        Copy-Item $resources.FullName $app -Recurse
    }
}
# An app's Assets folder is in the product's target's source folder (docs/packaging.md); the
# package carries it beside the executable, or Image("name") draws nothing. Each file is copied
# by content, so a link in the folder leaves the package holding no link to this machine. An app
# that still declares it as a resource has it in its bundle, as before.
$describe = (swift package describe --type json 2>$null) -join "`n" | ConvertFrom-Json
$assetsSource = $null
foreach ($name in ($describe.products | Where-Object { $_.name -eq $Product } | ForEach-Object { $_.targets })) {
    $target = $describe.targets | Where-Object { $_.name -eq $name } | Select-Object -First 1
    $candidate = Join-Path (Join-Path $describe.path $target.path) 'Assets'
    if ($target -and (Test-Path $candidate -PathType Container)) { $assetsSource = $candidate; break }
}
if ($assetsSource) {
    $assetsFolder = Join-Path $app 'Assets'
    New-Item -ItemType Directory -Force -Path $assetsFolder | Out-Null
    foreach ($file in Get-ChildItem $assetsSource -File) {
        # .NET's copy reads through a link, so the copy is the file the link leads to.
        [System.IO.File]::Copy($file.FullName, (Join-Path $assetsFolder $file.Name), $true)
    }
    $count = (Get-ChildItem $assetsFolder -File | Measure-Object).Count
    Write-Host "package: assets: $count file(s) from $assetsSource"
} elseif (Get-ChildItem $app -Directory -Filter "*_$Product.*" | ForEach-Object { Join-Path $_.FullName 'Assets' } | Where-Object { Test-Path $_ }) {
    Write-Host "package: assets: from the product's resource bundle (deprecated: move Assets out of resources, docs/packaging.md)"
}
# Every app has Spar's page and renderer; without them it can't start.
if (-not (Get-ChildItem $app -Directory -Filter 'Spar_SparNative.*')) {
    Write-Host "package: the build folder, $bin, has no Spar_SparNative bundle; what .build has:"
    Get-ChildItem (Join-Path $repository '.build') -Recurse -Filter 'Spar_SparNative*' -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host "  $($_.FullName)$(if ($_.PSIsContainer) { '\' })" }
    Fail "Spar's page and renderer weren't found"
}
Get-ChildItem $app -Recurse -File -Filter 'devtools.js' | Where-Object { $_.Directory.Name -eq 'plugins' } | Remove-Item
Copy-Imports $executable

# Extensions: each a flat bundle of its manifest, its helper and the DLLs the helper imports,
# sealed with the publisher's key, which the app ships as extensions.pub (docs/extensions.md).
if ($extensions) {
    $publicKey = (& (Join-Path $bin 'spar-sign.exe') keys $ExtensionKeys | Select-Object -Last 1).Trim()
    if ($LASTEXITCODE -ne 0) { Fail "spar-sign couldn't make or read the keys in $ExtensionKeys" }
    Set-Content -Path (Join-Path $app 'extensions.pub') -Value $publicKey -NoNewline -Encoding ascii
    foreach ($shipped in $extensions) {
        $bundle = Join-Path $app "Extensions\$($shipped.Id).sparextension"
        New-Item -ItemType Directory -Force -Path $bundle | Out-Null
        $helper = Join-Path $bundle "$($shipped.Helper).exe"
        Copy-Item (Join-Path $bin "$($shipped.Helper).exe") $helper
        Copy-Imports $helper
        $manifest = [ordered]@{
            id = $shipped.Id; protocol = @(4, 4); elements = $shipped.Elements
            executable = "$($shipped.Helper).exe"
        }
        Set-Content -Path (Join-Path $bundle 'manifest.json') -Value ($manifest | ConvertTo-Json -Compress) -Encoding ascii
        & (Join-Path $bin 'spar-sign.exe') sign $bundle (Join-Path $ExtensionKeys 'ed25519-private.key')
        if ($LASTEXITCODE -ne 0) { Fail "spar-sign couldn't sign $bundle" }
        & (Join-Path $bin 'spar-sign.exe') verify $bundle $publicKey | Out-Null
        if ($LASTEXITCODE -ne 0) { Fail "$bundle doesn't verify with the publisher's key" }
    }
}

# The icon and version, in the executable itself: there's no other place Windows looks for them.
$icons = Join-Path ([System.IO.Path]::GetTempPath()) "spar-icon-$([guid]::NewGuid())"
& (Join-Path $PSScriptRoot 'make-icon.ps1') $Glyph $icons
if ($LASTEXITCODE -ne 0) { Fail "the icon couldn't be drawn" }
$strings = [System.Collections.Generic.Dictionary[string, string]]::new()
$strings['FileDescription'] = $Name
$strings['ProductName'] = $Name
$strings['FileVersion'] = $parts -join '.'
$strings['ProductVersion'] = $Version
$strings['InternalName'] = $Product
$strings['OriginalFilename'] = "$Product.exe"
if ($Publisher) { $strings['CompanyName'] = $Publisher }
[SparPackage]::Stamp($executable, (Join-Path $icons 'icon.ico'), [uint16[]]$parts, $strings)
Copy-Item (Join-Path $icons 'icon.png') (Join-Path $apps "$Product-icon.png")
Remove-Item $icons -Recurse -Force

$zip = Join-Path $apps "$Product.zip"
if (Test-Path $zip) { Remove-Item $zip }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory($app, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $true)

$executableSize = (Get-Item $executable).Length
$folderSize = (Get-ChildItem $app -Recurse -File | Measure-Object -Property Length -Sum).Sum
$zipSize = (Get-Item $zip).Length
$line = "package: $app (executable $executableSize bytes, folder $folderSize bytes, zip $zipSize bytes)"
Write-Host $line
if ($env:GITHUB_STEP_SUMMARY) {
    Add-Content $env:GITHUB_STEP_SUMMARY "| $Product | $executableSize | $folderSize | $zipSize |"
}
