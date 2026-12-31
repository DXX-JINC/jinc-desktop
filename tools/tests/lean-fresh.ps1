# Exercise the actual wrapper extraction and Inno file list without registering/installing a desktop.
param([switch]$Layout,[switch]$Storage,[switch]$Clean,[switch]$BinBar,[switch]$Recovery,[switch]$Maint,[switch]$Paths,[switch]$Compact,[switch]$Stable,[switch]$Dock,[switch]$Fast,[switch]$Quick,[switch]$Poll,[switch]$Online,[switch]$Combined,[switch]$Focus,[switch]$Retry,[switch]$Consolidated,[switch]$Batch,[switch]$Idle,[switch]$Unpin,[switch]$Relink)
if($Online){$Combined=$true}
if($Combined){$Focus=$true}
if($Focus){$Retry=$true}
if($Retry){$Consolidated=$true}
if($Consolidated){$Batch=$true}
if($Batch){$Idle=$true}
if($Idle){$Unpin=$true}
if($Unpin){$Relink=$true}
if($Relink){$Stable=$true}
if($Poll){$Stable=$true}
if($Quick){$Stable=$true}
if($Fast){$Stable=$true}
if($Dock){$Stable=$true}
if($Stable){$Compact=$true}
$ErrorActionPreference="Stop"
$root=(Resolve-Path "$PSScriptRoot\..\..").Path
Set-Location $root
$dir=Join-Path $root ("native\build\lean-check-"+[guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $dir|Out-Null
$flavour=if($Online){'online'}elseif($Combined){'combined'}elseif($Focus){'focus'}elseif($Retry){'retry'}elseif($Consolidated){'consolidated'}elseif($Batch){'batch'}elseif($Idle){'idle'}elseif($Unpin){'unpin'}elseif($Relink){'relink'}elseif($Poll){'poll'}elseif($Quick){'quick'}elseif($Fast){'fast'}elseif($Dock){'dock'}elseif($Stable){'stable'}elseif($Compact){'compact'}elseif($Paths){'paths'}elseif($Maint){'maint'}elseif($Recovery){'recovery'}elseif($BinBar){'binbar'}elseif($Clean){'clean'}elseif($Storage){'storage'}elseif($Layout){'layout'}else{'lean'}
$assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($(if($Online){"$root\dist\OnlineRelease\jinc-0.2.6-win-x64.exe"}else{"$root\dist\jinc-0.2.0-$flavour-win-x64.exe"})))
$entry=$assembly.EntryPoint.DeclaringType
$extract=$entry.GetMethod('ExtractPayload',[Reflection.BindingFlags]'Static,NonPublic')
$progress=[Action[int]]{param($n) $script:last=$n}
$extract.Invoke($null,@([string]$dir,$progress))
if($script:last -ne 20){throw 'Extraction incomplete'}
$setup=$assembly.GetManifestResourceStream('setup.exe')
if((Get-FileHash -InputStream $setup).Hash -ne (Get-FileHash "native/build/unified-0.2.6-Jinc020-$flavour/fresh-setup.exe").Hash){throw 'Incorrect setup stub'}
$setup.Dispose()
$list="$root\native\build\unified-0.2.6-Jinc020-$flavour\payload.iss"
@"
[Setup]
AppName=Jinc payload test
AppVersion=0.2.0
AppId=JincIsolatedPayloadTest
DefaultDirName=$dir\test
UsePreviousAppDir=no
PrivilegesRequired=lowest
Uninstallable=no
CreateUninstallRegKey=no
CloseApplications=no
RestartApplications=no
OutputBaseFilename=verify
OutputDir=$dir
[Files]
#include "$list"
"@ | Set-Content "$dir\test.iss" -Encoding utf8BOM
& ISCC.exe /Qp "$dir\test.iss"
if($LASTEXITCODE){throw 'Inno compile error'}
function Invoke-IsolatedCopy {
    $proc=Start-Process "$dir\verify.exe" -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=`"$dir\check.log`"" -Wait -PassThru -WindowStyle Hidden
    return $proc.ExitCode
}
if((Invoke-IsolatedCopy) -ne 0){Get-Content "$dir\check.log" -Tail 15; throw 'Installation failed'}
if($Compact){
    $env:JINC_SETUP_COMPACT='1'
    & "$dir\test\Settings\Maintenance\CompactRuntime.ps1" -ProgramFolder "$dir\test"
    if (!((Get-Item "$dir\test\Settings\Runtime\System.Private.CoreLib.dll").Attributes -band [IO.FileAttributes]::Compressed)){throw 'compression missing'}
}
$m=Get-Content "$dir\test\package-manifest.json" -Raw|ConvertFrom-Json
foreach($file in $m.files){
    if((Get-FileHash -LiteralPath "$dir\test\$($file.path)").Hash -ne $file.sha256){throw $file.path}
}
"PASS: extracted, installed and verified $($m.files.Count) files"
Add-Content "$dir\payload\Documents\ACKNOWLEDGMENTS.md" "test"
if((Invoke-IsolatedCopy) -eq 0){throw 'Corrupt external file accepted'}
"PASS: rejected altered file"
"Temporary test folder: $dir"

