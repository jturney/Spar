# Checks that a packaged app's executable reserves at least 8 MB of main-thread stack, as the
# linker directive in Sources/CWebView2/webview2.c asks. Reads SizeOfStackReserve from the PE
# optional header, the field `dumpbin /headers` prints as "size of stack reserve".
#
#   pwsh scripts/check-stack.ps1 <Product>...

param([Parameter(Mandatory = $true, Position = 0, ValueFromRemainingArguments = $true)][string[]]$Product)

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)

$required = 8MB
$failed = $false
foreach ($name in $Product) {
    $executable = Join-Path (Get-Location) ".build\apps\$name\$name.exe"
    $bytes = [System.IO.File]::ReadAllBytes($executable)
    $optional = [BitConverter]::ToInt32($bytes, 0x3C) + 4 + 20
    if ([BitConverter]::ToUInt16($bytes, $optional) -ne 0x20B) { throw "check-stack: $name.exe isn't a PE32+ executable" }
    # PE32+ optional header: SizeOfStackReserve is at offset 72.
    $reserve = [BitConverter]::ToUInt64($bytes, $optional + 72)
    Write-Host "check-stack: $name.exe reserves $reserve bytes of stack ($([math]::Round($reserve / 1MB, 2)) MB)"
    if ($reserve -lt $required) {
        Write-Host "check-stack: $name.exe reserves less than 8 MB"
        $failed = $true
    }
}
if ($failed) { exit 1 }
