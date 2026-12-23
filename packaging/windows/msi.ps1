# Makes dist\EECaS-<version>.msi of dist\EECaS with WiX 3. Run it in the main folder.
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$wix = Join-Path $env:WIX 'bin'
$work = 'dist\msi'
New-Item -ItemType Directory -Force $work | Out-Null

function Invoke-Wix([string]$Tool, [string[]]$Arguments) {
	& (Join-Path $wix $Tool) @Arguments
	if ($LASTEXITCODE) { throw "$Tool ended with $LASTEXITCODE" }
}
Invoke-Wix heat.exe @('dir', 'dist\EECaS', '-nologo', '-cg', 'Files', '-dr', 'INSTALLFOLDER', '-gg', '-srd', '-sreg', '-scom', '-sfrag', '-var', 'var.Stage', '-out', "$work\files.wxs")
Invoke-Wix candle.exe @('-nologo', '-arch', 'x64', "-dVersion=$Version", '-dStage=dist\EECaS', '-out', "$work\", 'packaging\windows\EECaS.wxs', "$work\files.wxs")
Invoke-Wix light.exe @('-nologo', '-sice:ICE61', '-out', "dist\EECaS-$Version.msi", "$work\EECaS.wixobj", "$work\files.wixobj")
