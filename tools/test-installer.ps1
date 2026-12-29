param([Parameter(Mandatory)][string]$Path,[string]$Previous)
$ErrorActionPreference = 'Stop'
$package = (Resolve-Path -LiteralPath $Path).Path
Set-Location (Join-Path $PSScriptRoot '..')
$target=New-Item -ItemType Directory -Path ".tools\image-$([guid]::NewGuid())"
$msi = Start-Process msiexec.exe -WindowStyle Hidden -ArgumentList "/a `"$package`" /qn TARGETDIR=`"$target`" /L*v `"$target\extract.log`"" -PassThru -Wait
if ($msi.ExitCode -ne 0) {throw "Administrative image failed: $target\extract.log"}
$dir = Join-Path $target.FullName 'Programs\NetPulse'
$expected = 'NetPulse.exe','README.md','CHANGELOG.md','notices/Blood-LICENSE.txt','notices/THIRD-PARTY-NOTICES.md','notices/UNICODE-LICENSE.txt'
$hashes = @(Get-Content "$dir\SHA256SUMS.txt")
if ($hashes.Count -ne $expected.Count) {throw 'Unexpected file count'}
foreach ($file in $expected) {
    $source = if ($file -eq 'NetPulse.exe') { 'dist\NetPulse.exe' } else { $file }
    $hash = (Get-FileHash -LiteralPath $source).Hash
    if ("$hash  $file" -notin $hashes -or (Get-FileHash -LiteralPath "$dir\$file").Hash -ne $hash) {throw "Mismatch: $file"}
}
$wi = New-Object -ComObject WindowsInstaller.Installer
$wi.UILevel = 2
$session = $wi.OpenPackage($package,1)
if ($Previous) {
    $db=$wi.OpenDatabase((Resolve-Path -LiteralPath $Previous).Path,0)
    function Read-InstallerField($sql){
        $view=$db.OpenView($sql)
        try {
            [void]$view.Execute()
            $row=$view.Fetch()
            if (!$row) {throw "Missing row for $sql"}
            $row.StringData(1)
        } finally {[void]$view.Close()}
    }
    $old=@{}
    foreach ($key in 'UpgradeCode','ProductCode','ProductVersion') {
        $old[$key]=Read-InstallerField ('SELECT `Value` FROM `Property` WHERE `Property` = '+"'$key'")
    }
    if ($old.UpgradeCode -ne $session.Property('UpgradeCode') -or
        $old.ProductCode -eq $session.Property('ProductCode') -or
        [version]$old.ProductVersion -ge [version]$session.Property('ProductVersion')) {
        throw 'Incompatible previous MSI'
    }
    $db=$wi.OpenDatabase($package,0)
    foreach ($field in 'VersionMax','VersionMin') {
        $prop=if($field -eq 'VersionMax'){'NPOLDER'}else{'NPNEWER'}
        $query='SELECT `'+$field+'` FROM `Upgrade` WHERE `ActionProperty` = '+ "'$prop'"
        if ((Read-InstallerField $query) -ne $session.Property('ProductVersion')) {throw "Invalid $field"}
    }
    $last=0
    foreach ($action in 'FindRelatedProducts','LaunchConditions','InstallInitialize','RemoveExistingProducts','ProcessComponents') {
        $query='SELECT `Sequence` FROM `InstallExecuteSequence` WHERE `Action` = '+"'$action'"
        $seq=[int](Read-InstallerField $query)
        if ($seq -le $last) {throw "Invalid order for $action"}
        $last=$seq
    }
    'Verified upgrade metadata and execution order'
}
foreach($action in @('CostInitialize','FileCost','CostFinalize')){
    $result=$session.DoAction($action)
    if($result -ne 1){throw "$action returned $result"}
}
if ($session.Property("ProductName") -ne 'NetPulse' -or $session.Property('ALLUSERS') -or !$session.Property('INSTALLDIR').EndsWith('\Programs\NetPulse\')) {throw 'Unexpected installation scope'}
"Verified per-user image at $dir"
