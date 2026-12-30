# Run in a clean checkout from x64 VS Developer PowerShell 7.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
function Invoke-JincBuildStep([string]$Tool, [string[]]$Parameters) {
    & $Tool @Parameters
    if ($LASTEXITCODE -ne 0) { throw "$Tool failed ($LASTEXITCODE)" }
}
if (Test-Path dist/Jinc020-Online) { throw 'Use a clean output directory.' }
Invoke-JincBuildStep cmake @('-S','native','-B','native/build/stable020','-G','Ninja','-DCMAKE_BUILD_TYPE=Release','-DVITRO_DEVELOPMENT=OFF','-DJINC_AIRFLASH_TEST=OFF')
Invoke-JincBuildStep cmake @('--build','native/build/stable020','--target','jinc_core','--parallel','4')
Invoke-JincBuildStep dotnet @('publish','settings/Jinc.Settings','-c','Release','-r','win-x64','--self-contained','true','-p:Version=0.2.5','-p:PublicBuild=true','-o','dist/Settings020-Online')
if (!(Test-Path dist/notification-identity/Notifications.msix)) {
    & ./tools/installer/build-notifications.ps1 -Version 0.2.5
}
Invoke-JincBuildStep python @('tools/installer/package-public.py')
& ./tools/installer/build-unified.ps1 -Version 0.2.5 -InstallSource Jinc020-Online -IdentitySource notification-identity -UpdateZip native/build/jinc020-online-update.zip
& ./tools/verify-package.ps1 -ZipPath native/build/jinc020-online-update.zip
