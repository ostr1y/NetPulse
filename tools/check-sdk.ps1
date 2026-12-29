$ErrorActionPreference = 'Stop'
$tempDir = $env:TEMP
$tmpDir = $env:TMP
$originalPath = $env:Path
$vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Install Visual Studio with Desktop development with C++ and a Windows SDK.' }
Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
Enter-VsDevShell -VsInstallPath $vs -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
$env:TEMP = $tempDir
$env:TMP = $tmpDir
$env:Path += ";$originalPath"
if (!$env:WindowsSDKVersion) { throw 'Windows SDK unavailable' }
# Compile-time ABI assertions only. No C++ objects are linked into NetPulse.
$check = Join-Path $env:TEMP ("netpulse-sdk-" + [guid]::NewGuid() + ".cpp")
try {
    @'
#include <winsock2.h>
#include <windows.h>
#include <iphlpapi.h>
#include <icmpapi.h>
#include <stddef.h>
static_assert(sizeof(MIB_IPFORWARDROW) == 56);
static_assert(offsetof(MIB_IPFORWARDROW, dwForwardNextHop) == 12);
static_assert(sizeof(HANDLE) == 8);
static_assert(IP_REQ_TIMED_OUT == 11010);
static_assert(sizeof(ICMP_ECHO_REPLY) + 4 + 8 <= 64);
static_assert(sizeof(ICMP_ECHO_REPLY32) + 4 + 8 <= 64);
static_assert(offsetof(ICMP_ECHO_REPLY, Status) == 4);
static_assert(offsetof(ICMP_ECHO_REPLY, RoundTripTime) == 8);
static_assert(offsetof(ICMP_ECHO_REPLY32, Status) == 4);
static_assert(offsetof(ICMP_ECHO_REPLY32, RoundTripTime) == 8);
'@ | Set-Content -Encoding ascii -LiteralPath $check
    & cl.exe /nologo /std:c++17 /Zs $check
    if ($LASTEXITCODE -ne 0) { throw 'Windows ICMP ABI check failed' }
    Write-Host "PASS: Windows SDK $env:WindowsSDKVersion ICMP x64 layout"
} finally {
    if (Test-Path -LiteralPath $check) { Remove-Item -LiteralPath $check }
}

