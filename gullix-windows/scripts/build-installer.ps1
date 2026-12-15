param([string]$Compiler = '', [string]$Version = '', [ValidateSet('amd64','arm64')][string]$Architecture = 'amd64')
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
if (-not $Version) {
  $manifest = Get-Content -LiteralPath (Join-Path $projectRoot 'pubspec.yaml') -Raw
  $Version = [regex]::Match($manifest, '(?m)^version:\s*([^+\s]+)').Groups[1].Value
  if (-not $Version) { throw 'Missing application version' }
}
$flutterArch = if ($Architecture -eq 'amd64') { 'x64' } else { 'arm64' }
$bundle = Join-Path $projectRoot "build\windows\$flutterArch\runner\Release"
foreach ($required in @('gullix_desktop.exe','gullix_startup.exe','flutter_windows.dll','data\icudtl.dat','runtime\gullix-core.exe','runtime\gullix-init.exe')) {
  if (-not (Test-Path -LiteralPath (Join-Path $bundle $required))) { throw "Release bundle incomplete: $required. Run build-windows.ps1 first." }
}
if (-not $Compiler) {
  $command = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
  if ($command) { $Compiler = $command.Source }
  else {
    foreach ($candidate in @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")) {
      if (Test-Path -LiteralPath $candidate) { $Compiler = $candidate; break }
    }
  }
}
if (-not $Compiler) { throw 'Inno Setup 6 compiler is required to produce the EXE installer; supply -Compiler with its ISCC.exe path.' }
$output = Join-Path $projectRoot 'dist'
New-Item -ItemType Directory -Path $output -Force | Out-Null
& $Compiler "/DAppVersion=$Version" "/DReleaseRoot=$bundle" "/DOutputRoot=$output" "/DAppArchitecture=$Architecture" (Join-Path $projectRoot 'installer\Gullix.iss')
if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed' }
$installer = Join-Path $output "Gullix-Windows-$Architecture-Setup.exe"
if (-not (Test-Path -LiteralPath $installer)) { throw 'Installer output missing' }
Get-FileHash -LiteralPath $installer -Algorithm SHA256 | Format-List
Write-Output $installer
