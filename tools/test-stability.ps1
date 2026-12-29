param([string]$Exe = 'dist\NetPulse.exe',[ValidateRange(1,1440)][int]$Minutes = 10)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$dir = New-Item -ItemType Directory -Path ".tools\soak-$([guid]::NewGuid())"
$dir.FullName
$source = (Resolve-Path $Exe).Path
# Launch a private copy so a running test never locks the next build's output.
$Exe = Join-Path $dir.FullName 'NetPulse.exe'
Copy-Item -LiteralPath $source -Destination $Exe
$hash = (Get-FileHash $Exe).Hash
if ($hash -ne (Get-FileHash $source).Hash) {throw 'Build changed while copying'}
$hash | Set-Content "$dir\sha256.txt"
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class NPWin {
[DllImport("psapi.dll",SetLastError=true)] static extern bool QueryWorkingSet(IntPtr process,[Out] ulong[] pages,int bytes);
static readonly ulong[] pages=new ulong[524288];
public static double PrivateResident(IntPtr process) {
    if(!QueryWorkingSet(process,pages,pages.Length*8))
        throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    int count=0;
    for(int i=1;i<=(int)pages[0];i++) if((pages[i]&256UL)==0) count++;
    return Math.Round(count*(double)Environment.SystemPageSize/1048576,2);
}
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,[Out] int[] r);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr z,int x,int y,int w,int height,int f);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[StructLayout(LayoutKind.Sequential)] public struct ID { public uint size; public IntPtr hwnd; public uint id; public Guid guid; }
[DllImport("shell32.dll")] public static extern int Shell_NotifyIconGetRect(ref ID icon,[Out] int[] r);
public static int Check(IntPtr h) { ID id=new ID(); id.hwnd=h; id.id=1; id.size=(uint)Marshal.SizeOf(id);return Shell_NotifyIconGetRect(ref id,new int[4]); }
[DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr d,int f);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int c);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int m,int w,int l);
[DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,[Out] int[] r);
}
'@
$priorDefaults=$env:NETPULSE_TEST_DEFAULTS
try {
    $env:NETPULSE_TEST_DEFAULTS='1'
    $p=Start-Process $Exe -PassThru
} finally { $env:NETPULSE_TEST_DEFAULTS=$priorDefaults }
try {
Start-Sleep 2
$h=$p.MainWindowHandle
if(!$h){throw 'no window'}
[NPWin]::SetThreadDpiAwarenessContext(-4)
$r=New-Object int[] 4
[NPWin]::GetClientRect($h,$r)
$r
function Save-NetPulseWindow($name){
$b=New-Object Drawing.Bitmap($r[2],$r[3])
$g=[Drawing.Graphics]::FromImage($b)
$d=$g.GetHdc()
try {
    try {
        if (![NPWin]::PrintWindow($h,$d,3)) {throw "Could not capture $name"}
    } finally { $g.ReleaseHdc($d) }
    $b.Save("$dir\$name.png")
} finally {
    $g.Dispose()
    $b.Dispose()
}
}
function Invoke-NetPulseClick($x,$y){
$l=[int]($x*$r[2]/804)+65536*[int]($y*$r[3]/544)
foreach($m in 512,513,514){[NPWin]::PostMessage($h,$m,[int]($m -eq 513),$l);Start-Sleep -Milliseconds 90}
}

function Measure-NetPulsePhase($phase,$seconds) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $p.Refresh()
    $base=$p.CPU
    do {
        $p.Refresh()
        if ($p.HasExited -or !$p.Responding) { throw "Unresponsive during $phase" }
        $hidden=![NPWin]::IsWindowVisible($h)
        if ($hidden -ne ($phase -eq 'tray')) { throw "Visibility mismatch during $phase" }
        [pscustomobject]@{
            phase=$phase
            seconds=[math]::Round($timer.Elapsed.TotalSeconds,2)
            cpuSeconds=$p.CPU-$base
            workingMiB=[math]::Round($p.WorkingSet64/1MB,2)
            privateResidentMiB=[NPWin]::PrivateResident($p.Handle)
            privateMiB=[math]::Round($p.PrivateMemorySize64/1MB,2)
            handles=$p.HandleCount
            threads=$p.Threads.Count
        } | Export-Csv "$dir\samples.csv" -Append
        if ($timer.Elapsed.TotalSeconds -ge $seconds) { break }
        Start-Sleep -Seconds 3
    } while ($true)
    "$phase done"
}
# Keep the test window out of the user's work area, at the same monitor DPI.
if (![NPWin]::SetWindowPos($h,0,-($r[2]+100),30,0,0,21)) {throw 'Cannot position test window'}
Start-Sleep -Milliseconds 400
Invoke-NetPulseClick 74 38
Invoke-NetPulseClick 276 110
Start-Sleep 2
Save-NetPulseWindow started
Measure-NetPulsePhase active ($Minutes*12)
Save-NetPulseWindow active
[NPWin]::ShowWindow($h,6)
Start-Sleep -Milliseconds 800
Measure-NetPulsePhase tray ($Minutes*30)
[NPWin]::PostMessage($h,32979,1,514)
Start-Sleep -Milliseconds 800
Save-NetPulseWindow restored
Invoke-NetPulseClick 74 86
Save-NetPulseWindow history
Invoke-NetPulseClick 74 296
Start-Sleep 1
Invoke-NetPulseClick 568 92
Measure-NetPulsePhase apps ($Minutes*12)
Invoke-NetPulseClick 75 38
Save-NetPulseWindow final
Invoke-NetPulseClick 265 149
Measure-NetPulsePhase idle ($Minutes*6)
} finally {
    if ($h) { [NPWin]::PostMessage($h,16,0,0) }
    if (!$p.WaitForExit(5000) -or $p.ExitCode -ne 0) {throw 'Abnormal shutdown'}
    if ($h -and [NPWin]::Check($h) -eq 0) {throw 'Stale tray icon'}
}
'PASS' | Set-Content "$dir\result.txt"
'PASS'
