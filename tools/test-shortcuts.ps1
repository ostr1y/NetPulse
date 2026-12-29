param([string]$Exe = 'dist\NetPulse.exe')
$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class NetPulseKey {
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd,int message,int key,int state);
}
'@
function Send-NetPulseKey([int]$key) {
    if (![NetPulseKey]::PostMessage($h,256,$key,1)) {throw 'Key down failed'}
    if (![NetPulseKey]::PostMessage($h,257,$key,-1073741823)) {throw 'Key up failed'}
}
function Wait-NetPulsePanel([string]$expected,[string]$key) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 150
        $buttons=$window.FindAll([Windows.Automation.TreeScope]::Descendants,$filter)
        $names=@($buttons|ForEach-Object {$_.Current.Name})
        if ($expected -in $names) {
            if (@($names | Where-Object {[string]::IsNullOrWhiteSpace($_)}).Count) {throw "Unnamed button ($key)"}
            foreach($button in $buttons){
                if(!$button.Current.IsEnabled){continue}
                if(!$button.Current.IsKeyboardFocusable){throw "Not focusable at $key ($($button.Current.Name))"}
                if(!$button.GetCurrentPropertyValue([Windows.Automation.AutomationElement]::IsInvokePatternAvailableProperty)){
                    throw "Missing Invoke at $key ($($button.Current.Name))"
                }
            }
            "$key · $($names.Count) named buttons, enabled controls support focus and Invoke"
            return
        }
    } while ($timer.ElapsedMilliseconds -lt 3000)
    throw "Unexpected panel for $key ($names)"
}
$priorDefaults=$env:NETPULSE_TEST_DEFAULTS
try {
    $env:NETPULSE_TEST_DEFAULTS='1'
    $p=Start-Process $Exe -PassThru
} finally { $env:NETPULSE_TEST_DEFAULTS=$priorDefaults }
try {
    Start-Sleep 2
    $h=$p.MainWindowHandle
    if (!$h) {throw 'Missing window'}
    $window=[Windows.Automation.AutomationElement]::FromHandle($h)
    $filter=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)
    $checks=@('На главную','Начать проверку','Перебои','Начать проверку','Обновить','Клавиши · F1','Ввести адрес','Обновить')
    foreach($n in 1..8){
        Send-NetPulseKey (111+$n)
        Wait-NetPulsePanel $checks[$n-1] "F$n"
    }
    Send-NetPulseKey 27
    Wait-NetPulsePanel 'Начать проверку' 'Esc'
} finally {
    if ($h) { [NetPulseKey]::PostMessage($h,16,0,0) | Out-Null }
    if (!$p.WaitForExit(5000) -or $p.ExitCode -ne 0) {throw 'Unexpected application exit'}
}
