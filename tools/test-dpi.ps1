param([switch]$Minimum)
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
$p=Start-Process .\.tools\dpi-test\NetPulse.exe -PassThru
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
function Set-TestScale($pct){
$dpi=[int](96*$pct/100)
[NPWin]::PostMessage($h,33078,$dpi,0)
Start-Sleep -Milliseconds 350
[NPWin]::SetWindowPos($h,0,0,0,([int]($width*$pct/100)+$dw),([int]($height*$pct/100)+$dh),6)
for ($i=0;$i -lt 15;$i++){
    Start-Sleep -Milliseconds 120
    [void][NPWin]::GetClientRect($h,$r)
    if($r[2] -eq $width*$pct/100 -and $r[3] -eq $height*$pct/100){break}
}
Start-Sleep -Milliseconds 300
[NPWin]::GetClientRect($h,$r)
if ($r[2] -ne $width*$pct/100 -or $r[3] -ne $height*$pct/100) {throw "Unexpected size at $pct%"}
"$pct% $($r[2]) x $($r[3])"
}
$wr=New-Object int[] 4
[NPWin]::GetWindowRect($h,$wr)
$dw=$wr[2]-$wr[0]-$r[2]
$dh=$wr[3]-$wr[1]-$r[3]
Set-TestScale 100
Invoke-NetPulseClick 75 247
Start-Sleep -Milliseconds 400
Save-NetPulseWindow "catalog100"
Invoke-NetPulseClick 75 38
 Save-NetPulseWindow start100
 Invoke-NetPulseClick 276 120
Start-Sleep 4
 foreach($k in 100,125,150,175,200){
Set-TestScale $k
Save-NetPulseWindow "live$k"
Invoke-NetPulseClick 75 86
Save-NetPulseWindow "log$k"
Invoke-NetPulseClick 248 89
Start-Sleep -Milliseconds 400
Save-NetPulseWindow "period$k"
Invoke-NetPulseClick 75 136
Save-NetPulseWindow "info$k"
Invoke-NetPulseClick 246 92
Save-NetPulseWindow "compare$k"
Invoke-NetPulseClick 75 136
Invoke-NetPulseClick 390 92
Save-NetPulseWindow "provider$k"
Invoke-NetPulseClick 75 181
Save-NetPulseWindow "network$k"
Invoke-NetPulseClick 75 412
Save-NetPulseWindow "prefs$k"
Invoke-NetPulseClick 491 498
Start-Sleep -Milliseconds 350
Save-NetPulseWindow "updates$k"
Invoke-NetPulseClick 75 247
Start-Sleep -Milliseconds 350
Save-NetPulseWindow "games$k"
Invoke-NetPulseClick 75 412
Invoke-NetPulseClick 700 108
Start-Sleep -Milliseconds 350
Save-NetPulseWindow "alerts$k"
[NPWin]::PostMessage($h,256,112,1)
[NPWin]::PostMessage($h,257,112,-1073741823)
Start-Sleep -Milliseconds 300
Save-NetPulseWindow "help$k"
Invoke-NetPulseClick 75 464
[NPWin]::PostMessage($h,256,27,1)
[NPWin]::PostMessage($h,257,27,-1073741823)
Start-Sleep -Milliseconds 300
Save-NetPulseWindow "other$k"
}
} finally {
    if ($h) { [NPWin]::PostMessage($h,16,0,0) }
    if ($p -and (!$p.WaitForExit(3000) -or $p.ExitCode -ne 0)) {throw 'Unexpected exit'}
}

