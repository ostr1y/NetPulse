@echo off
cd /d "%~dp0"
setlocal
set "shell=pwsh.exe"
where.exe pwsh.exe >nul 2>&1
if errorlevel 1 set "shell=powershell.exe"
if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "shell=%ProgramFiles%\PowerShell\7\pwsh.exe"
"%shell%" -NoProfile -File "%~dp0build.ps1" -Run %*
if not errorlevel 1 exit /b 0
echo Build failed. See the first error above. Use PowerShell 7 if script execution is disabled.
if "%~1"=="" pause
exit /b 1
