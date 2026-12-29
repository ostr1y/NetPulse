param([string]$Exe='dist\NetPulse.exe',[switch]$RunSpeed)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$width = if ($Minimum) {768} else {804}
$height = if ($Minimum) {532} else {544}
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class NPWin { 
[DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
[DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr w,int attr,out uint value,int size);
[DllImport("user32.dll",EntryPoint="SendMessageW")] public static extern IntPtr Icon(IntPtr w,int msg,int arg,int dpi);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,[Out] int[] r);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr z,int x,int y,int w,int height,int f);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[StructLayout(LayoutKind.Sequential)] public struct ID { public uint size; public IntPtr hwnd; public uint id; public Guid guid; }
[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr d,int f);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int c);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int m,int w,int l);
[DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,[Out] int[] r);
}
"@
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$dir=New-Item -ItemType Directory ".tools\session-$([guid]::NewGuid())"
$dir.FullName
$prior=$env:NETPULSE_TEST_DEFAULTS
try {
$env:NETPULSE_TEST_DEFAULTS='1'
$p=Start-Process $Exe -PassThru
$env:NETPULSE_TEST_DEFAULTS=$prior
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
$b.Save("$dir\$name.png")
$g.Dispose()
$b.Dispose()
}
function Invoke-NetPulseClick($x,$y){
$l=[int]($x*$r[2]/804)+65536*[int]($y*$r[3]/544)
foreach($m in 512,513,514){[NPWin]::PostMessage($h,$m,[int]($m -eq 513),$l);Start-Sleep -Milliseconds 90}
}

$root=[Windows.Automation.AutomationElement]::FromHandle($h)
function Invoke-NetPulseButton([string]$name) {
    $filter=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$name)
    $item=$root.FindFirst([Windows.Automation.TreeScope]::Descendants,$filter)
    if(!$item){throw "Button missing: $name"}
    $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 600
}
function Test-CaptionColor($name,$expected){
    [uint32]$color=0
    $hr=[NPWin]::DwmGetWindowAttribute($h,35,[ref]$color,4)
    "$name DWM=$hr color=$color"
    if($hr -eq 0 -and $color -ne $expected){throw "Unexpected caption color"}
    if(![NPWin]::Icon($h,127,0,0)){throw "Missing icon"}
    $wr=New-Object int[] 4
    [void][NPWin]::GetWindowRect($h,$wr)
    $b=New-Object Drawing.Bitmap(($wr[2]-$wr[0]),($wr[3]-$wr[1]))
    $g=[Drawing.Graphics]::FromImage($b)
    $d=$g.GetHdc()
    [void][NPWin]::PrintWindow($h,$d,2)
    $g.ReleaseHdc($d)
    $b.Save("$dir\$name.png")
    $pixel=$b.GetPixel([int]($b.Width/2),16)
    if(($pixel.R+256*$pixel.G+65536*$pixel.B) -ne $expected){throw "Rendered caption mismatch"}
    $g.Dispose()
    $b.Dispose()
}
Test-CaptionColor light 0xfaf3ef
Invoke-NetPulseButton 'Тёмная тема'
Test-CaptionColor dark 0x311f14
Invoke-NetPulseButton 'Тест скорости'
Save-NetPulseWindow speed
if($RunSpeed){
    Invoke-NetPulseButton 'Непрерывно'
    Invoke-NetPulseButton 'Начать замер'
    Start-Sleep 4
    Save-NetPulseWindow first
    Start-Sleep 31
    Save-NetPulseWindow second
    Invoke-NetPulseButton 'Остановить'
    Start-Sleep 2
    Save-NetPulseWindow stopped
    $filter=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Непрерывно')
    if(!$root.FindFirst([Windows.Automation.TreeScope]::Descendants,$filter)){throw 'Not stopped'}
}
} finally {
    $env:NETPULSE_TEST_DEFAULTS=$prior
    if($h){[void][NPWin]::PostMessage($h,16,0,0)}
    if($p -and !$p.WaitForExit(5000)){throw 'Unexpected exit'}
}

