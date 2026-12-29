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
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h,int m,IntPtr w,string data);
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string title);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd,out int id);
public static IntPtr Find(int id,string cls){
    IntPtr h=IntPtr.Zero;
    while((h=FindWindowEx(IntPtr.Zero,h,cls,null))!=IntPtr.Zero){
        int pid;
        GetWindowThreadProcessId(h,out pid);
        if(pid==id)return h;
    }
    return IntPtr.Zero;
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
Invoke-NetPulseButton 'Начать проверку'
Invoke-NetPulseButton 'Виджет'
$hud=[NPWin]::Find($p.Id,'NetPulse.Status')
if(!$hud){throw 'No widget'}
[void][NPWin]::ShowWindow($h,6)
Start-Sleep 12
if(![NPWin]::IsWindowVisible($hud) -or [NPWin]::IsWindowVisible($h)){throw 'Visibility mismatch'}
$old=$h
$h=$hud
[void][NPWin]::GetClientRect($h,$r)
try {Save-NetPulseWindow widget} finally {$h=$old}
[void][NPWin]::GetClientRect($h,$r)
[void][NPWin]::PostMessage($h,32979,1,514)
Start-Sleep 5
[void][NPWin]::GetClientRect($h,$r)
Save-NetPulseWindow home
Invoke-NetPulseButton 'Скрыть виджет'
if([NPWin]::IsWindowVisible($hud)){throw 'Widget still visible'}
Invoke-NetPulseClick 75 136
Start-Sleep 1
Invoke-NetPulseButton 'Сравнить'
Save-NetPulseWindow compare
Invoke-NetPulseButton 'Сохранить как А'
Save-NetPulseWindow baseline
Invoke-NetPulseButton 'Остановить'
Invoke-NetPulseButton 'Начать Б'
Start-Sleep 13
Save-NetPulseWindow second
Invoke-NetPulseClick 75 136
Start-Sleep 1
Invoke-NetPulseButton 'Отчёт провайдеру'
Save-NetPulseWindow provider
Invoke-NetPulseButton 'Сохранить отчёт (.txt)'
Start-Sleep 1
$dlg=[NPWin]::Find($p.Id,'#32770')
if(!$dlg){throw 'No Save dialog'}
$dialog=[Windows.Automation.AutomationElement]::FromHandle($dlg)
$filter=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,'1001')
$edit=$dialog.FindFirst([Windows.Automation.TreeScope]::Descendants,$filter)
$target=[IntPtr]$edit.Current.NativeWindowHandle
if(!$edit -or $edit.Current.ClassName -ne 'Edit' -or $target -eq [IntPtr]::Zero){throw 'Report name field missing'}
$path=Join-Path $dir.FullName 'report.txt'
[void][NPWin]::SendMessage($target,12,[IntPtr]::Zero,$path)
Start-Sleep -Milliseconds 500
if($edit.Current.Name -ne $path){throw 'Unexpected destination'}
[void][NPWin]::PostMessage($dlg,273,1,0)
for($i=0;$i -lt 50 -and !(Test-Path $path);$i++){Start-Sleep -Milliseconds 200}
if(!(Test-Path $path)){throw 'Report not saved'}
if((Get-Content $path -Raw) -notmatch '1\.1\.1\.1'){throw 'Report missing target'}
'PASS widget, comparison and text export'
} finally {
    $env:NETPULSE_TEST_DEFAULTS=$prior
    if($dlg -and [NPWin]::IsWindowVisible($dlg)){[void][NPWin]::PostMessage($dlg,16,0,0);Start-Sleep 1}
    if($h){[void][NPWin]::PostMessage($h,16,0,0)}
    if($p -and !$p.WaitForExit(5000)){throw 'Unexpected exit'}
}
