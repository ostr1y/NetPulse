# Run only inside the disposable guest created by test-clean-install.ps1.
$ErrorActionPreference='Stop'
if ($PSScriptRoot -ne 'C:\NPInput' -or $env:USERNAME -ne 'WDAGUtilityAccount') {throw 'Expected Windows Sandbox'}
function Invoke-Package($mode,$file,$stage) {
    $local=Join-Path $env:TEMP "$file.msi"
    if($mode -eq '/i'){Copy-Item "C:\NPInput\$file.msi" $local}
    $p=Start-Process msiexec.exe -ArgumentList "$mode $local /qn /norestart /L*v $env:TEMP\$stage.log" -Wait -PassThru
    Copy-Item "$env:TEMP\$stage.log" C:\NPOutput
    if($p.ExitCode){throw "$stage failed $($p.ExitCode)"}
}
function Get-Registrations {
    $wi=New-Object -ComObject WindowsInstaller.Installer
    $products=$wi.RelatedProducts('{2E860A4C-81D0-4FA5-90AE-BE29B0547882}')
    for($i=0;$i -lt $products.Count;$i++){
        $code=$products.Item($i)
        [pscustomobject]@{Code=$code;DisplayVersion=$wi.ProductInfo($code,'VersionString')}
    }
}
try {
    $folder="$env:LOCALAPPDATA\Programs\NetPulse"
    $shortcut=Join-Path ([Environment]::GetFolderPath('Programs')) 'NetPulse.lnk'
    if((Test-Path $folder) -or (Test-Path $shortcut) -or (Get-Registrations)){throw 'Dirty environment'}
    $shell=New-Object -ComObject WScript.Shell
    foreach($file in 'old','new'){
        Invoke-Package /i $file $file
        $version=Get-Content "C:\NPInput\$file.txt"
        $rows=@(Get-Registrations)
        if($rows.Count -ne 1 -or $rows[0].DisplayVersion -ne $version){throw "Registration $version found $($rows.Count) products $($rows.DisplayVersion)"}
        if(!(Test-Path $shortcut) -or $shell.CreateShortcut($shortcut).TargetPath -ne "$folder\NetPulse.exe"){throw "Shortcut $version"}
        $lines=Get-Content "$folder\SHA256SUMS.txt"
        if($lines.Count -ne 6){throw 'Missing files'}
        foreach($line in $lines){
            $sum,$name=$line -split '  ',2
            if((Get-FileHash -LiteralPath "$folder\$name").Hash -ne $sum){throw "File $name"}
        }
        Add-Content C:\NPOutput\steps.txt "PASS $version"
    }
    Invoke-Package /x new uninstall
    if((Test-Path $folder) -or (Test-Path $shortcut) -or (Get-Registrations)){throw 'Uninstall left artifacts'}
    'PASS' | Set-Content C:\NPOutput\result.txt
} catch { "$_" | Set-Content C:\NPOutput\result.txt }
