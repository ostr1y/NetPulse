param([Parameter(Mandatory)][string]$Directory)
$ErrorActionPreference = 'Stop'
# Earlier PowerShell builds may use the Windows decimal separator.
function Read-SampleNumber([string]$Value) {
    [double]::Parse($Value.Replace(',','.'), [Globalization.CultureInfo]::InvariantCulture)
}
$rows = Import-Csv (Join-Path $Directory 'samples.csv')
foreach ($phase in 'active','tray','apps','idle') {
    $data = @($rows | Where-Object phase -EQ $phase)
    if ($data.Count -lt 2) {continue}
    $seconds = Read-SampleNumber $data[-1].seconds
    $cpu = Read-SampleNumber $data[-1].cpuSeconds
    $working = $data | ForEach-Object {Read-SampleNumber $_.workingMiB} | Measure-Object -Average -Maximum
    $private = $data | ForEach-Object {Read-SampleNumber $_.privateMiB} | Measure-Object -Average -Maximum
    $handles = $data | ForEach-Object {[int]$_.handles} | Measure-Object -Maximum
    [pscustomobject]@{
        Phase=$phase
        Samples=$data.Count
        Seconds=$seconds
        CpuSeconds=[math]::Round($cpu,4)
        OneCorePercent=[math]::Round(100*$cpu/$seconds,3)
        MeanWorkingMiB=[math]::Round($working.Average,2)
        PeakWorkingMiB=$working.Maximum
        MeanPrivateResidentMiB=if ($data[0].privateResidentMiB) {
            [math]::Round(($data | ForEach-Object {Read-SampleNumber $_.privateResidentMiB} | Measure-Object -Average).Average,2)
        }
        MeanPrivateMiB=[math]::Round($private.Average,2)
        PeakPrivateMiB=$private.Maximum
        HandlesFirst=$data[0].handles
        HandlesLast=$data[-1].handles
        HandlesMax=$handles.Maximum
        ThreadsLast=$data[-1].threads
    }
}
