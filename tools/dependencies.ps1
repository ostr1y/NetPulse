function Get-NetPulseArchive {
    param([string]$Name, [string]$Url, [string]$Sha256)
    $cached = Join-Path $work $Name
    $downloads = Join-Path $HOME "Downloads\$Name"
    foreach ($item in @($cached, $downloads)) {
        if (Test-Path -LiteralPath $item -PathType Leaf) {
            if ((Get-FileHash -LiteralPath $item -Algorithm SHA256).Hash -ne $Sha256) {
                throw "SHA-256 mismatch: $item"
            }
            return $item
        }
    }
    if ($Offline) { throw "Missing $Name in Downloads or .tools" }
    Write-Host "Fetching $Name from GitHub Releases (resume enabled)"
    $partial = "$cached.part"
    & curl.exe --fail --location --retry 2 --connect-timeout 15 --continue-at - --output $partial $Url
    if ($LASTEXITCODE -ne 0) { throw "Download failed. Retry or place $Name in Downloads." }
    if ((Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash -ne $Sha256) {
        throw "SHA-256 mismatch: $partial"
    }
    Move-Item -LiteralPath $partial -Destination $cached
    return $cached
}

function Initialize-NetPulseLLVM {
    # Same portable package and digest as Blood v0.0.25, .github/workflows/windows.yml.
    $llvm = Join-Path $work 'llvm-21.1.8'
    $env:Path = "$llvm\bin;C:\Program Files\LLVM\bin;$env:Path"
    if (!(Test-Path "$llvm\.ready") -and ($PortableLLVM -or !(Get-Command clang.exe -ErrorAction SilentlyContinue) -or !(Get-Command lld-link.exe -ErrorAction SilentlyContinue))) {
        $name = 'clang+llvm-21.1.8-x86_64-pc-windows-msvc.tar.xz'
        $url = "https://github.com/llvm/llvm-project/releases/download/llvmorg-21.1.8/$name"
        $tar = Get-NetPulseArchive $name $url '749d22f565fcd5718dbed06512572d0e5353b502c03fe1f7f17ee8b8aca21a47'
        New-Item -ItemType Directory -Force -Path $llvm | Out-Null
        & tar.exe -xf $tar --strip-components=1 -C $llvm
        if ($LASTEXITCODE -ne 0) { throw 'LLVM extraction failed' }
        Set-Content "$llvm\.ready" '21.1.8'
    }
    $env:BLOOD_CC = (Get-Command clang.exe -CommandType Application -ErrorAction Stop).Source
    $null = Get-Command lld-link.exe -CommandType Application -ErrorAction Stop
    $compilerInfo = & $env:BLOOD_CC --version
    if ("$compilerInfo" -notmatch 'clang version (\d+)\.' -or [int]$Matches[1] -lt 19) {
        throw 'Clang 19+ required. Run build.ps1 -PortableLLVM'
    }
    Write-Host $compilerInfo[0]
}
