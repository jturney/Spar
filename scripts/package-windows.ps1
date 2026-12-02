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
#   -BuildSystem <default|native>
#                              Which build system `swift build` uses: SwiftPM's default, or the
#                              native one (`--build-system native`), for every build here.
#   -SilenceLimitMinutes <n>   How long a build may print nothing before it is taken as stalled,
#                              diagnosed, killed and tried once more (default: 8).
#   -StallTest                 For testing the watchdog: the build is replaced by a command that
#                              prints a line and hangs, so it should stall twice and fail.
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
    [string]$ExtensionKeys,
    [ValidateSet('default', 'native')][string]$BuildSystem = 'default',
    [double]$SilenceLimitMinutes = 8,
    [switch]$StallTest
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
if ($BuildSystem -eq 'native') { $swiftOptions += @('--build-system', 'native') }

# On a runner, `swift build` sometimes stops printing in its planning phase and never resumes,
# which takes the step's whole timeout to notice. So the build runs under a watchdog: a build
# that prints nothing for the silence limit is stalled. Before it is killed, what it was doing is
# kept in .build\stall-diagnostics\ (every process in its tree, their thread stacks and dumps),
# and the build is tried once more.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Diagnostics;

// A child process whose standard output and error are read on other threads into a queue, so the
// script can show each line as it comes and also tell how long it has been since the last one.
public sealed class SparBuildProcess {
    readonly Process process;
    readonly ConcurrentQueue<string> lines = new ConcurrentQueue<string>();

    SparBuildProcess(Process process) { this.process = process; }

    public static SparBuildProcess Start(string file, string arguments) {
        var info = new ProcessStartInfo(file, arguments) {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
        };
        var process = new Process { StartInfo = info };
        var result = new SparBuildProcess(process);
        process.OutputDataReceived += (sender, e) => { if (e.Data != null) result.lines.Enqueue(e.Data); };
        process.ErrorDataReceived += (sender, e) => { if (e.Data != null) result.lines.Enqueue(e.Data); };
        process.Start();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        return result;
    }

    public int Id { get { return process.Id; } }
    public bool HasExited { get { return process.HasExited; } }
    public int ExitCode { get { return process.ExitCode; } }
    public bool TryRead(out string line) { return lines.TryDequeue(out line); }
    // A grandchild that outlives the process can hold the pipes open, so this waits only briefly.
    public void Settle() { process.WaitForExit(5000); }
}
'@

$stallDirectory = Join-Path $repository '.build\stall-diagnostics'

# The build's process tree: the processes under $RootId, and Swift Build's service by name, since
# it can outlive its parent and be reparented.
function Get-Process-Tree([int]$RootId) {
    $all = @(Get-CimInstance Win32_Process)
    $keep = [System.Collections.Generic.HashSet[int]]::new()
    $null = $keep.Add($RootId)
    do {
        $grew = $false
        foreach ($candidate in $all) {
            if (-not $keep.Contains([int]$candidate.ProcessId) -and $keep.Contains([int]$candidate.ParentProcessId)) {
                $null = $keep.Add([int]$candidate.ProcessId)
                $grew = $true
            }
        }
    } while ($grew)
    $all | Where-Object { $keep.Contains([int]$_.ProcessId) -or $_.Name -match '^SWBBuildService' }
}

# The debugger from the Windows SDK, if the runner has one.
function Find-Cdb {
    foreach ($root in @(${env:ProgramFiles(x86)}, $env:ProgramFiles) | Where-Object { $_ }) {
        $candidate = Join-Path $root 'Windows Kits\10\Debuggers\x64\cdb.exe'
        if (Test-Path $candidate) { return $candidate }
    }
    $onPath = Get-Command cdb.exe -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    return $null
}

# Records the build's processes, their stacks and dumps in a folder of its own, before the
# build is killed. Nothing here may fail the script: a stall is already the bad case.
function Save-Stall-Diagnostics([int]$RootId, [string]$Label) {
    $folder = Join-Path $stallDirectory $Label
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    try {
        $tree = @(Get-Process-Tree $RootId)
        $table = @(foreach ($entry in $tree) {
            $live = Get-Process -Id $entry.ProcessId -ErrorAction SilentlyContinue
            [pscustomobject]@{
                Name = $entry.Name; ProcessId = $entry.ProcessId; ParentProcessId = $entry.ParentProcessId
                ThreadCount = $entry.ThreadCount
                UserSeconds = [math]::Round($entry.UserModeTime / 1e7, 2)
                KernelSeconds = [math]::Round($entry.KernelModeTime / 1e7, 2)
                WorkingSetMB = [math]::Round($entry.WorkingSetSize / 1MB, 1)
                Started = if ($live) { try { $live.StartTime.ToString('o') } catch { '' } } else { '' }
                CommandLine = $entry.CommandLine
            }
        })
        $table | ConvertTo-Json -Depth 3 | Set-Content (Join-Path $folder 'processes.json') -Encoding utf8
        $table | Format-Table Name, ProcessId, ParentProcessId, ThreadCount, UserSeconds, KernelSeconds, WorkingSetMB -AutoSize |
            Out-String -Width 200 | Set-Content (Join-Path $folder 'processes.txt') -Encoding utf8
        Write-Host "package: stall: $($tree.Count) process(es) in the build's tree"
        $table | ForEach-Object { Write-Host "package: stall:   $($_.ProcessId) <- $($_.ParentProcessId) $($_.Name) threads=$($_.ThreadCount) cpu=$($_.UserSeconds + $_.KernelSeconds)s" }

        $cdb = Find-Cdb
        if ($cdb) {
            Write-Host "package: stall: cdb is $cdb"
        } else {
            Write-Host "package: stall: cdb.exe isn't on this runner; dumping with comsvcs.dll, which gives no stacks here"
            'cdb.exe not found under the Windows Kits debugger folders or PATH' | Set-Content (Join-Path $folder 'no-cdb.txt')
        }
        foreach ($entry in $tree) {
            $id = [int]$entry.ProcessId
            if ($id -eq $PID) { continue }
            $stem = "$($entry.Name -replace '\.exe$', '')-$id"
            $dump = Join-Path $folder "$stem.dmp"
            if ($cdb) {
                # -pv attaches without suspending or changing the process, so a hung one is only read.
                # The commands are in a script file: Start-Process doesn't quote an argument that
                # holds spaces, which would split them.
                $commands = Join-Path $folder "$stem.commands.txt"
                # A compiler's stacks are kept, but not its dump: there can be many, and they're large.
                $lines = @('~*k')
                if ($entry.Name -notmatch '^(swift-frontend|clang|lld|link|cl)') { $lines += ".dump /ma `"$dump`"" }
                Set-Content $commands -Value ($lines + 'qd') -Encoding ascii
                $arguments = @('-pv', '-p', $id, '-logo', "`"$(Join-Path $folder "$stem.stacks.txt")`"", '-cf', "`"$commands`"")
                $debugger = Start-Process -FilePath $cdb -ArgumentList $arguments -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $folder "$stem.cdb-out.txt")
                if (-not $debugger.WaitForExit(240000)) {
                    Write-Host "package: stall: cdb on $id took over 4 minutes; stopped"
                    Stop-Process -Id $debugger.Id -Force -ErrorAction SilentlyContinue
                }
            } else {
                # The same full dump without the debugger; Windows' own library writes it.
                Start-Process -FilePath rundll32.exe -ArgumentList "$env:SystemRoot\System32\comsvcs.dll, MiniDump $id `"$dump`" full" -Wait -NoNewWindow -ErrorAction SilentlyContinue
            }
            $size = if (Test-Path $dump) { [math]::Round((Get-Item $dump).Length / 1MB, 1) } else { 'none' }
            Write-Host "package: stall: $stem dump $size MB"
        }
        if ($cdb) {
            # The stacks of the processes that aren't compilers, in the log itself.
            foreach ($stacks in Get-ChildItem $folder -Filter '*.stacks.txt' | Where-Object { $_.Name -notmatch '^(swift-frontend|clang)' }) {
                Write-Host "package: stall: ---- $($stacks.Name)"
                $text = @(Get-Content $stacks.FullName)
                $first = 0
                for ($i = 0; $i -lt $text.Count; $i++) { if ($text[$i] -match '^[.# ]\s*0\s+Id:') { $first = $i; break } }
                $text | Select-Object -Skip $first -First 400 | ForEach-Object { Write-Host "  $_" }
            }
        }
    } catch {
        Write-Host "package: stall: the diagnostics were cut short: $($_.Exception.Message)"
    }
}

# Kills the build and everything under it, Swift Build's service included.
function Stop-Build-Tree([int]$RootId) {
    & taskkill.exe /T /F /PID $RootId 2>&1 | Out-Null
    Get-Process -Name SWBBuildService -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

# Runs `swift build` and shows its lines as they come, timed. Returns the exit code, or $null if
# the build printed nothing for the silence limit (after saving diagnostics and killing it).
function Invoke-Watched-Build([string[]]$Arguments, [string]$Label) {
    $file = (Get-Command swift -ErrorAction Stop).Source
    if ($StallTest) {
        # A line, then a child that sleeps and a parent that sleeps, so the tree has to be killed.
        $self = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        $script = 'Write-Host "stall test: one line, then nothing"; Start-Process -FilePath "' + $self + '" -ArgumentList "-NoProfile","-Command","Start-Sleep 3600" -NoNewWindow; Start-Sleep 3600'
        $file = $self
        $Arguments = @('-NoProfile', '-OutputFormat', 'Text', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script)))
    }
    $quoted = ($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $build = [SparBuildProcess]::Start($file, $quoted)
    $lastOutput = [System.Diagnostics.Stopwatch]::StartNew()
    $line = $null
    while ($true) {
        $any = $false
        while ($build.TryRead([ref]$line)) {
            $any = $true
            Write-Host "$([int]$clock.Elapsed.TotalSeconds)s $line"
        }
        if ($any) { $lastOutput.Restart() }
        if ($build.HasExited) {
            $build.Settle()
            while ($build.TryRead([ref]$line)) { Write-Host "$([int]$clock.Elapsed.TotalSeconds)s $line" }
            return $build.ExitCode
        }
        if (-not $any) {
            if ($lastOutput.Elapsed.TotalMinutes -ge $SilenceLimitMinutes) {
                Write-Host "package: stall: no output for $([int]$lastOutput.Elapsed.TotalSeconds)s (limit $SilenceLimitMinutes minute(s)); keeping diagnostics before killing it"
                Save-Stall-Diagnostics $build.Id $Label
                Stop-Build-Tree $build.Id
                $build.Settle()
                return $null
            }
            Start-Sleep -Milliseconds 200
        }
    }
}

function Swift-Build([string]$Target) {
    # Windows PowerShell turns a native command's standard error into errors, which would stop.
    $ErrorActionPreference = 'Continue'
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($attempt in 1, 2) {
        $code = Invoke-Watched-Build (@('build') + $swiftOptions + @('--product', $Target)) "$Target-attempt$attempt"
        # A build that failed is a real failure, with its own messages; only a stall is retried.
        if ($null -ne $code) {
            if ($code -ne 0) { Fail "swift build --product $Target failed" }
            Write-Host "package: built $Target in $([int]$clock.Elapsed.TotalSeconds)s"
            return
        }
        if ($attempt -eq 1) {
            Write-Host "::warning::swift build --product $Target stalled (no output for $SilenceLimitMinutes minute(s)) and was retried; the stacks are in the windows-stall-diagnostics artifact"
        }
    }
    Fail "swift build --product $Target stalled twice with no output for $SilenceLimitMinutes minute(s); the stacks are in $stallDirectory"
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
            id = $shipped.Id; protocol = @(5, 5); elements = $shipped.Elements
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
