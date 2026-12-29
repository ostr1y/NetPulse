param([string]$Exe='dist\NetPulse.exe')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$width = if ($Minimum) {768} else {804}
$height = if ($Minimum) {532} else {544}
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class NPWin {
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
"@
try {
$work=New-Item -ItemType Directory ".tools\group-$([guid]::NewGuid())"
Copy-Item $Exe "$work\NetPulse.exe"
# A non-executable filename fixture only. NetPulse must not attempt to run it.
Set-Content "$work\NetPulse-TP09.78-Windows-x64-Portable.zip" 'test fixture'
$env:NETPULSE_TEST_DEFAULTS='1'
$p=Start-Process "$work\NetPulse.exe" -PassThru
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
if (![NPWin]::PrintWindow($h,$d,3)) { throw "PrintWindow failed" }
$g.ReleaseHdc($d)
if ($Minimum) { $name = "min-$name" }
$b.Save("$pwd\.tools\$name.png")
$g.Dispose()
$b.Dispose()
}
function Invoke-NetPulseClick($x,$y){
$l=[int]($x*$r[2]/804)+65536*[int]($y*$r[3]/544)
foreach($m in 512,513,514){[NPWin]::PostMessage($h,$m,[int]($m -eq 513),$l);Start-Sleep -Milliseconds 90}
}

function Enter-Address($y,$ip){
    Invoke-NetPulseClick 310 $y
    foreach($c in $ip.ToCharArray()){
        [void][NPWin]::PostMessage($h,258,[int]$c,1)
        Start-Sleep -Milliseconds 55
    }
}
Invoke-NetPulseClick 75 412
Invoke-NetPulseClick 480 500
Start-Sleep 1
Save-NetPulseWindow "version14"
Invoke-NetPulseClick 75 247
Start-Sleep 1
Save-NetPulseWindow "group14"
Invoke-NetPulseClick 700 148
Start-Sleep -Milliseconds 500
Enter-Address 139 "127.0.0.1"
Enter-Address 186 "127.0.0.2"
Enter-Address 233 "127.0.0.3"
Save-NetPulseWindow "group14-input"
Invoke-NetPulseClick 730 139
Save-NetPulseWindow "star15"
Invoke-NetPulseClick 610 139
Invoke-NetPulseClick 500 144
Start-Sleep -Milliseconds 500
Save-NetPulseWindow "favorites15"
Invoke-NetPulseClick 265 103
Start-Sleep -Milliseconds 400
Save-NetPulseWindow "picked15"
Invoke-NetPulseClick 300 281
Start-Sleep 6
Save-NetPulseWindow "group14-live"
if([NPWin]::Check($h) -ne 0){throw 'Missing tray icon'}
[void][NPWin]::ShowWindow($h,6)
Start-Sleep 1
if([NPWin]::IsWindowVisible($h)){throw 'Window still visible'}
Start-Sleep 15
[void][NPWin]::PostMessage($h,32979,1,514)
Start-Sleep 1
Save-NetPulseWindow "group14-back"
[void][NPWin]::ShowWindow($h,6)
Start-Sleep 1
if([NPWin]::IsWindowVisible($h)){throw 'Expected a hidden window'}
} finally {
    if ($h) { [void][NPWin]::PostMessage($h,16,0,0) }
    if ($p -and (!$p.WaitForExit(5000) -or $p.ExitCode -ne 0)) {throw 'Unexpected exit'}
    if ($h -and [NPWin]::Check($h) -eq 0){throw 'Tray icon remained after exit'}
}
