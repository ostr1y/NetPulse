param([switch]$Run, [switch]$Offline, [switch]$CheckOnly, [switch]$PortableLLVM, [switch]$SdkOnly, [switch]$DpiTest)
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
$version = '0.0.25'
$sha = '5a1b0c39c73243f5371d05e60f9f9880255f1d8e3b5069a86c4c77f4bf81b914'
$archive = "blood-$version-windows-x86_64.zip"
$work = Join-Path $PSScriptRoot '.tools'
$root = Join-Path $work "blood-$version"
$blood = Join-Path $root 'bin\blood.exe'
New-Item -ItemType Directory -Force -Path $work | Out-Null
. "$PSScriptRoot\tools\dependencies.ps1"
if (!$CheckOnly -or $SdkOnly) { & "$PSScriptRoot\tools\check-sdk.ps1" }
if ($SdkOnly) { return }
if ($Offline) { $env:BLOOD_OFFLINE = '1' }
$env:BLOOD_TOOLCHAIN = 'local'
$env:BLOOD_DB = Join-Path $work 'db'
function Invoke-NetPulseCompiler {
    & $blood @args
    if ($LASTEXITCODE -ne 0) { throw "blood $args failed ($LASTEXITCODE)" }
}
if (!(Test-Path "$root\.ready") -or !(Test-Path -LiteralPath $blood)) {
    $url = "https://github.com/anomalyco/blood/releases/download/v$version/$archive"
    $zip = Get-NetPulseArchive $archive $url $sha
    Expand-Archive -LiteralPath $zip -DestinationPath $root -Force
    if (!(Test-Path "$root\share\blood\std-store")) { throw 'Missing Blood standard library' }
    Set-Content "$root\.ready" $version
}
$env:BLOOD_STD_STORE = Join-Path $root 'share\blood\std-store'
$banner = & $blood --version
if ($LASTEXITCODE -ne 0 -or "$banner" -notmatch '\b0\.0\.25\b') { throw "Unexpected compiler: $banner" }
Write-Host $banner
$sourceZip = Get-NetPulseArchive "blood-$version.zip" "https://github.com/anomalyco/blood/archive/refs/tags/v$version.zip" 'E3E3BF34DFE6E1D7E46330D032DBA02C240EB001F0675936CE367C51F8881419'
$ws = Join-Path $work 'offline'
$app = Join-Path $ws 'netpulse'
New-Item -Type Directory -Force "$app\src" | Out-Null
if (!(Test-Path "$ws\.source-$version")) {
    $parts = 'abi','color','gpu','motion','ui','verify'
    $members = foreach ($part in $parts) { "blood-$version/pkg/$part" }
    & tar.exe -xf $sourceZip --strip-components=1 -C $ws @members
    if ($LASTEXITCODE -ne 0) { throw 'Failed to unpack Blood UI sources' }
    Set-Content "$ws\.source-$version" $version
}
# NetPulse uses a small set of UI fonts. Limit the DirectWrite cache in the
# local build copy only. Keep the 512-byte D3D12 upload alignment.
$win = Join-Path $ws 'pkg\ui\win'
function Set-NetPulseUiConstant($file, $before, $after) {
    $path = Join-Path $win $file
    $code = [IO.File]::ReadAllText($path)
    if ($code.Contains($after)) { return }
    if (!$code.Contains($before)) { throw "Unexpected Blood UI version in $file" }
    [IO.File]::WriteAllText($path, $code.Replace($before, $after))
}
Set-NetPulseUiConstant 'text_win.c' 'if (t->shelf_x + uw + 1u >= UI_ATLAS_DIM) {' "if (uw >= UI_ATLAS_DIM - 2u || uh >= UI_ATLAS_DIM - 2u) return NULL;`n    if (t->shelf_x + uw + 1u >= UI_ATLAS_DIM) {"
Set-NetPulseUiConstant 'ui_win.h' '#define UI_ATLAS_DIM         2048u' '#define UI_ATLAS_DIM         1024u'
# One queued frame at most. Keep two independently fenced slots for the dashboard.
Set-NetPulseUiConstant 'd3d12_win.c' '#define RING_COUNT            3u' '#define RING_COUNT            2u'
Set-NetPulseUiConstant 'd3d12_win.c' '#define SWAPCHAIN_BUFFERS     3u' '#define SWAPCHAIN_BUFFERS     2u'
Set-NetPulseUiConstant 'd3d12_win.c' '#define MAX_GLYPHS         32768u' '#define MAX_GLYPHS         8192u'
'Workspace { members: ["pkg/abi", "pkg/color", "pkg/gpu", "pkg/motion", "pkg/ui", "pkg/ui/authority", "pkg/ui/doc", "pkg/ui/handoff", "pkg/ui/render_plan", "pkg/ui/tokens", "pkg/verify", "netpulse"] }' | Set-Content "$ws\workspace.blood" -Encoding ascii
Copy-Item src\*.blood,src\tray_win.c,src\apps_win.c,src\network_win.c,src\https_win.c "$app\src" -Force
if ($DpiTest) {
    $tray = Join-Path $app 'src\tray_win.c'
    Set-Content $tray ("#define NETPULSE_DPI_TEST 1`n" + (Get-Content $tray -Raw)) -Encoding utf8
}
$manifest = (Get-Content package.blood -Raw).Replace('source: .Blood, ','').Replace(', allow_callbacks: ["blood_ui_live_relayout_cb"]','').Replace('toolchain: "0.0.25"','')
Set-Content "$app\package.blood" $manifest -Encoding ascii
$env:BLOOD_OFFLINE='1'
$dist = Join-Path $PSScriptRoot 'dist'
if ($DpiTest) { $dist = Join-Path $work 'dpi-test' }
New-Item -ItemType Directory -Force -Path $dist | Out-Null
if (!$CheckOnly) { Initialize-NetPulseLLVM }
Push-Location $ws
try {
    Invoke-NetPulseCompiler pkg lock --offline
    Copy-Item package.lock $PSScriptRoot -Force
    Invoke-NetPulseCompiler check netpulse
    if ($CheckOnly) { return }
    Invoke-NetPulseCompiler test netpulse/src/monitor_tests.blood
    Invoke-NetPulseCompiler lint netpulse
    Invoke-NetPulseCompiler build netpulse.main -o "$dist\NetPulse.exe"
} finally { Pop-Location }
Get-FileHash "$dist\NetPulse.exe"
if ($Run) {
    $app = Start-Process -FilePath "$dist\NetPulse.exe" -PassThru
    if ($app.WaitForExit(1500) -and $app.ExitCode -ne 0) {
        throw "NetPulse failed to start ($($app.ExitCode))"
    }
}




