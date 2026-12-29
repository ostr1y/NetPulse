param([string]$OutputFolder = '.')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$folder = (Resolve-Path $OutputFolder).Path
$base = 'NetPulse-TP02.20-Windows-x64'
$versionFile = Join-Path $folder 'NetPulse-TP02.20-version.txt'
$portable = Join-Path $folder "$base-Portable.zip"
$sources = Join-Path $folder "$base.zip"
$msi = Join-Path $folder "$base.msi"
$hashFile = Join-Path $folder "$base-SHA256.txt"
foreach ($path in @($portable, $sources, $msi, $hashFile, $versionFile)) {
    if (Test-Path -LiteralPath $path) { throw "Output already exists: $path" }
}
$work = New-Item -ItemType Directory -Path ".tools\release-$([guid]::NewGuid())"
$bin = New-Item -ItemType Directory -Path "$work\portable"
$src = New-Item -ItemType Directory -Path "$work\sources"
function New-NetPulseArchive([string]$Directory,[string]$Zip) {
    $items = @(Get-ChildItem -LiteralPath $Directory -Recurse -File)
    foreach ($item in $items) {
        $relative = [IO.Path]::GetRelativePath($Directory,$item.FullName)
        if ($relative -match '(^|\\)(\.tools|__pycache__|\.git)\\|\.(tmp|obj|pyc)$') { throw "Unexpected file: $relative" }
    }
    $items | Sort-Object FullName | ForEach-Object {
        (Get-FileHash $_.FullName).Hash+'  '+[IO.Path]::GetRelativePath($Directory,$_.FullName).Replace('\','/')
    } | Set-Content "$Directory\SHA256SUMS.txt" -Encoding ascii
    Compress-Archive -Path "$Directory\*" -DestinationPath $Zip
    $check = "$Directory-check"
    Expand-Archive -LiteralPath $Zip -DestinationPath $check
    foreach($name in 'NetPulse.exe','notices\Blood-LICENSE.txt','notices\THIRD-PARTY-NOTICES.md','notices\UNICODE-LICENSE.txt','SHA256SUMS.txt') {
        if (!(Test-Path -LiteralPath "$check\$name" -PathType Leaf)) { throw "Missing $name" }
    }
    foreach ($line in Get-Content "$check\SHA256SUMS.txt") {
        $hash,$file = $line -split '  ',2
        if ((Get-FileHash -LiteralPath "$check\$file").Hash -ne $hash) { throw "Hash mismatch: $file" }
    }
}
Copy-Item dist\NetPulse.exe,notices,README.md,CHANGELOG.md -Destination $bin.FullName -Recurse
Copy-Item src,tools,notices,*.md,package.lock,package.blood,Build.cmd,build.ps1,test-loopback.ps1,dist\NetPulse.exe -Destination $src.FullName -Recurse
New-NetPulseArchive $bin.FullName $portable
New-NetPulseArchive $src.FullName $sources
& "$PSScriptRoot\build-installer.ps1" -Source $bin.FullName -Destination $msi
Set-Content -LiteralPath $versionFile -Encoding ascii -Value '02.20'
Get-FileHash $portable,$sources,$msi,$versionFile | ForEach-Object { $_.Hash+'  '+[IO.Path]::GetFileName($_.Path) } | Set-Content $hashFile -Encoding ascii
Get-Content $hashFile
