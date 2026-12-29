# Build an unsigned per-user x64 Windows Installer package from a verified portable directory.
param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Source).Path
$out = [IO.Path]::GetFullPath($Destination,$pwd.Path)
if (Test-Path -LiteralPath $out) { throw "Already exists: $out" }
$stage = New-Item -ItemType Directory -Path "$PSScriptRoot\..\.tools\installer-$([guid]::NewGuid())"
$wi = New-Object -ComObject WindowsInstaller.Installer
$db = $wi.OpenDatabase("$stage\build.msi",3)
function Invoke-InstallerQuery([string]$sql) {
    $query = $db.OpenView($sql)
    try { $query.Execute() } finally { $query.Close() }
}
function New-InstallerTable([string]$table,[string]$fields,[string]$keys) {
    $parts = foreach ($field in ($fields -split ',')) {
        $name, $type = $field.Trim() -split ' ',2
        '`'+$name+'` '+$type
    }
    Invoke-InstallerQuery ('CREATE TABLE `'+$table+'` ('+($parts -join ',')+' PRIMARY KEY `'+$keys.Replace(',', '`,`')+'`)')
}
function Add-InstallerRow([string]$table,[object[]]$values) {
    $query = $db.OpenView('SELECT * FROM `'+$table+'`')
    $record = $wi.CreateRecord($values.Length)
    try {
        $query.Execute()
        for($i=0; $i -lt $values.Length; $i++) {
            $value = $values[$i]
            if ($null -eq $value) {continue}
            if ($value -is [int]) { $record.IntegerData($i+1) = $value }
            else { $record.StringData($i+1) = [string]$value }
        }
        $query.Modify(1,$record)
    } catch {throw "$table / $values - $_"} finally { $query.Close() }
}
New-InstallerTable Property 'Property CHAR(72) NOT NULL,Value CHAR(0) NOT NULL LOCALIZABLE' Property
New-InstallerTable Directory 'Directory CHAR(72) NOT NULL,Directory_Parent CHAR(72),DefaultDir CHAR(255) NOT NULL LOCALIZABLE' Directory
New-InstallerTable Component 'Component CHAR(72) NOT NULL,ComponentId CHAR(38),Directory_ CHAR(72) NOT NULL,Attributes SHORT NOT NULL,Condition CHAR(255),KeyPath CHAR(72)' Component
New-InstallerTable Feature 'Feature CHAR(38) NOT NULL,Feature_Parent CHAR(38),Title CHAR(64) LOCALIZABLE,Description CHAR(255) LOCALIZABLE,Display SHORT,Level SHORT NOT NULL,Directory_ CHAR(72),Attributes SHORT NOT NULL' Feature
New-InstallerTable FeatureComponents 'Feature_ CHAR(38) NOT NULL,Component_ CHAR(72) NOT NULL' 'Feature_,Component_'
New-InstallerTable File 'File CHAR(72) NOT NULL,Component_ CHAR(72) NOT NULL,FileName CHAR(255) NOT NULL LOCALIZABLE,FileSize LONG NOT NULL,Version CHAR(72),Language CHAR(20),Attributes SHORT,Sequence SHORT NOT NULL' File
New-InstallerTable Media 'DiskId SHORT NOT NULL,LastSequence SHORT NOT NULL,DiskPrompt CHAR(64) LOCALIZABLE,Cabinet CHAR(255),VolumeLabel CHAR(32),Source CHAR(72)' DiskId
New-InstallerTable Registry 'Registry CHAR(72) NOT NULL,Root SHORT NOT NULL,Key CHAR(255) NOT NULL LOCALIZABLE,Name CHAR(255) LOCALIZABLE,Value CHAR(0) LOCALIZABLE,Component_ CHAR(72) NOT NULL' Registry
New-InstallerTable Shortcut 'Shortcut CHAR(72) NOT NULL,Directory_ CHAR(72) NOT NULL,Name CHAR(128) NOT NULL LOCALIZABLE,Component_ CHAR(72) NOT NULL,Target CHAR(72) NOT NULL,Arguments CHAR(255),Description CHAR(255) LOCALIZABLE,Hotkey SHORT,Icon_ CHAR(72),IconIndex SHORT,ShowCmd SHORT,WkDir CHAR(72)' Shortcut
New-InstallerTable RemoveFile 'FileKey CHAR(72) NOT NULL,Component_ CHAR(72) NOT NULL,FileName CHAR(255) LOCALIZABLE,DirProperty CHAR(72) NOT NULL,InstallMode SHORT NOT NULL' FileKey
$props = @{
    ProductName='NetPulse'; Manufacturer='NetPulse'; ProductLanguage='1033'; ProductVersion='0.2.20'
    ProductCode='{C6BF6EBE-368F-469D-ABDF-3427FD93852B}'; UpgradeCode='{2E860A4C-81D0-4FA5-90AE-BE29B0547882}'
    SecureCustomProperties='NPOLDER;NPNEWER'
    INSTALLLEVEL='1'; ARPNOMODIFY='1'; ARPNOREPAIR='1'
}
foreach($entry in $props.GetEnumerator()) { Add-InstallerRow Property @($entry.Key,$entry.Value) }
New-InstallerTable Upgrade 'UpgradeCode CHAR(38) NOT NULL,VersionMin CHAR(20),VersionMax CHAR(20),Language CHAR(255),Attributes LONG NOT NULL,Remove CHAR(255),ActionProperty CHAR(72) NOT NULL' 'UpgradeCode,VersionMin,VersionMax,Language,Attributes'
Add-InstallerRow Upgrade @($props.UpgradeCode,$null,$props.ProductVersion,$null,0,$null,'NPOLDER')
Add-InstallerRow Upgrade @($props.UpgradeCode,$props.ProductVersion,$null,$null,2,$null,'NPNEWER')
New-InstallerTable LaunchCondition 'Condition CHAR(255) NOT NULL,Description CHAR(255) NOT NULL LOCALIZABLE' Condition
Add-InstallerRow LaunchCondition @('Installed OR NOT NPNEWER','A newer version of NetPulse is already installed.')
Add-InstallerRow Directory @('TARGETDIR',$null,'SourceDir')
Add-InstallerRow Directory @('LocalAppDataFolder','TARGETDIR','.')
Add-InstallerRow Directory @('ProgramMenuFolder','TARGETDIR','.')
Add-InstallerRow Directory @('Programs','LocalAppDataFolder','Programs')
Add-InstallerRow Directory @('INSTALLDIR','Programs','NetPulse')
Add-InstallerRow Directory @('Notices','INSTALLDIR','notices')
Add-InstallerRow Feature @('Main',$null,'NetPulse',$null,1,1,'INSTALLDIR',0)
Add-InstallerRow Component @('Core','{6DEBDC35-E514-49F2-9A83-69DE5B334A04}','INSTALLDIR',260,$null,'InstallPath')
Add-InstallerRow Component @('Legal','{DE4E7FD9-49D7-49AA-A2A8-3BF528F070E9}','Notices',260,$null,'Licenses')
Add-InstallerRow FeatureComponents @('Main','Core')
Add-InstallerRow FeatureComponents @('Main','Legal')
Add-InstallerRow Registry @('InstallPath',1,'Software\NetPulse','InstallPath','[INSTALLDIR]','Core')
Add-InstallerRow Registry @('Licenses',1,'Software\NetPulse','Licenses','[Notices]','Legal')
Add-InstallerRow RemoveFile @('AppDir','Core',$null,'INSTALLDIR',2)
Add-InstallerRow RemoveFile @('LegalDir','Legal',$null,'Notices',2)
Add-InstallerRow Shortcut @('Start','ProgramMenuFolder','NetPulse','Core','[#F1]',$null,'NetPulse',$null,$null,$null,1,'INSTALLDIR')
$actions = @{
    InstallExecuteSequence = 'CostInitialize:800 FileCost:900 CostFinalize:1000 InstallValidate:1400 InstallInitialize:1500 ProcessComponents:1600 UnpublishFeatures:1800 RemoveRegistryValues:2600 RemoveShortcuts:3200 RemoveFiles:3500 RemoveFolders:3600 InstallFiles:4000 CreateShortcuts:4500 WriteRegistryValues:5000 RegisterUser:6000 RegisterProduct:6100 PublishFeatures:6300 PublishProduct:6400 InstallFinalize:6600'
    InstallUISequence = 'CostInitialize:800 FileCost:900 CostFinalize:1000 ExecuteAction:1300'
    AdminExecuteSequence = 'CostInitialize:800 FileCost:900 CostFinalize:1000 InstallValidate:1400 InstallInitialize:1500 InstallAdminPackage:3900 InstallFiles:4000 InstallFinalize:6600'
    AdminUISequence = 'CostInitialize:800 FileCost:900 CostFinalize:1000 ExecuteAction:1300'
}
foreach($entry in $actions.GetEnumerator()) {
    New-InstallerTable $entry.Key 'Action CHAR(72) NOT NULL,Condition CHAR(255),Sequence SHORT' Action
    if ($entry.Key -like 'Install*') {
        Add-InstallerRow $entry.Key @('FindRelatedProducts',$null,25)
        Add-InstallerRow $entry.Key @('LaunchConditions',$null,100)
    }
    if ($entry.Key -eq 'InstallExecuteSequence') {
        Add-InstallerRow $entry.Key @('RemoveExistingProducts','NPOLDER',1510)
    }
    foreach ($action in ($entry.Value -split ' ')) {
        $name, $sequence = $action -split ':'
        Add-InstallerRow $entry.Key @($name,$null,[int]$sequence)
    }
}
$ddf = @('.OPTION EXPLICIT','.Set CabinetNameTemplate=payload.cab','.Set DiskDirectoryTemplate=.','.Set CompressionType=MSZIP','.Set Cabinet=on','.Set Compress=on','.Set MaxDiskSize=0')
$files = @('NetPulse.exe','README.md','CHANGELOG.md','SHA256SUMS.txt','notices\Blood-LICENSE.txt','notices\THIRD-PARTY-NOTICES.md','notices\UNICODE-LICENSE.txt')
$i = 0
foreach ($relative in $files) {
    $i++
    $sourceFile = Get-Item -LiteralPath (Join-Path $root $relative)
    $component = if ($relative.StartsWith('notices')) {'Legal'} else {'Core'}
    $fileName = $sourceFile.Name
    if ($sourceFile.BaseName.Length -gt 8) { $fileName = "NP$i$($sourceFile.Extension)|$fileName" }
    Add-InstallerRow File @("F$i",$component,$fileName,[int]$sourceFile.Length,$null,$null,16384,$i)
    Copy-Item -LiteralPath $sourceFile.FullName -Destination "$stage\F$i"
    $ddf += "F$i"
}
Add-InstallerRow Media @(1,$i,$null,'#payload.cab',$null,$null)
Push-Location $stage.FullName
try {
    Set-Content -LiteralPath payload.ddf -Value $ddf -Encoding ascii
    & makecab.exe /F payload.ddf | Out-Null
    if ($LASTEXITCODE -ne 0) {throw 'Cabinet build failed'}
} finally {Pop-Location}
$v = $db.OpenView('INSERT INTO `_Streams` (`Name`,`Data`) VALUES (?,?)')
$r = $wi.CreateRecord(2)
$r.StringData(1) = 'payload.cab'
$r.SetStream(2,"$stage\payload.cab")
$v.Execute($r)
$v.Close()
$summary = $db.SummaryInformation(10)
$summary.Property(2) = 'Installation Database'
$summary.Property(3) = 'NetPulse'
$summary.Property(4) = 'NetPulse'
$summary.Property(7) = 'x64;1033'
$summary.Property(9) = [guid]::NewGuid().ToString('B').ToUpperInvariant()
$summary.Property(14) = 500
$summary.Property(15) = 10
$summary.Persist()
$db.Commit()
Copy-Item -LiteralPath "$stage\build.msi" -Destination $out
Get-FileHash $out
