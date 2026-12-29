param([string]$Previous='NetPulse-TP02.19-Windows-x64.msi',
      [string]$Current='NetPulse-TP02.20-Windows-x64.msi')
$ErrorActionPreference='Stop'
$dir=New-Item -ItemType Directory -Path "$PSScriptRoot\..\.tools\clean-$([guid]::NewGuid())"
$inputDir=New-Item -ItemType Directory "$dir\input"
$outputDir=New-Item -ItemType Directory "$dir\output"
Copy-Item -LiteralPath $Previous -Destination "$inputDir\old.msi"
Copy-Item -LiteralPath $Current -Destination "$inputDir\new.msi"
Copy-Item "$PSScriptRoot\guest-install.ps1" "$inputDir\guest.ps1"
foreach($item in 'old','new'){
    $path=if($item -eq 'old'){$Previous}else{$Current}
    if($path -notmatch 'NetPulse-TP02\.(\d+)-Windows-x64\.msi$'){throw 'Expected a versioned NetPulse MSI'}
    "0.2.$($Matches[1])" | Set-Content "$inputDir\$item.txt" -Encoding ascii
}
$src=[Security.SecurityElement]::Escape($inputDir.FullName)
$dst=[Security.SecurityElement]::Escape($outputDir.FullName)
$config="<Configuration><Networking>Disable</Networking><ClipboardRedirection>Disable</ClipboardRedirection><MappedFolders><MappedFolder><HostFolder>$src</HostFolder><SandboxFolder>C:\NPInput</SandboxFolder><ReadOnly>true</ReadOnly></MappedFolder><MappedFolder><HostFolder>$dst</HostFolder><SandboxFolder>C:\NPOutput</SandboxFolder><ReadOnly>false</ReadOnly></MappedFolder></MappedFolders><LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\NPInput\guest.ps1</Command></LogonCommand></Configuration>"
$id=[guid]::NewGuid().ToString()
$outputDir.FullName
wsb.exe start --id $id --config $config
if($LASTEXITCODE){throw 'Sandbox startup failed'}
try {
    wsb.exe connect --id $id
    if($LASTEXITCODE){throw 'Sandbox user login failed'}
    for($i=0;$i -lt 480;$i++){
        Start-Sleep 1
        if(Test-Path "$outputDir\result.txt"){
            $result=Get-Content "$outputDir\result.txt"
            if($result -ne 'PASS'){throw "Guest: $result"}
            Get-Content "$outputDir\steps.txt"
            'PASS uninstall'
            return
        }
    }
    throw 'Sandbox timed out'
} finally { wsb.exe stop --id $id }
