param([ValidateSet('Jinc013-final','Jinc020-final','Jinc011-final','Jinc012-final','Jinc020-signed','Jinc020-panel','Jinc021-Fixed','Jinc022-Stereo','Jinc023-Direct','Jinc020-Layout','Jinc020-Storage','Jinc020-Clean','Jinc020-BinBar','Jinc020-Recovery','Jinc020-Maint','Jinc020-Paths','Jinc020-Compact','Jinc020-Stable','Jinc020-Dock','Jinc020-Fast','Jinc020-Quick','Jinc020-Poll','Jinc020-Relink','Jinc020-Unpin','Jinc020-Idle','Jinc020-Batch','Jinc020-Consolidated','Jinc020-Retry','Jinc020-Focus','Jinc020-Combined')][string]$Previous='Jinc020-signed',[switch]$AirFix,[switch]$Stereo,[switch]$Direct,[switch]$Lean,[switch]$Reinstall,[switch]$Layout,[switch]$Storage,[switch]$MigrateTest,[switch]$Clean,[switch]$BinBar,[switch]$Recovery,[switch]$Maint,[switch]$Paths,[switch]$Compact,[switch]$Stable,[switch]$Dock,[switch]$Fast,[switch]$Quick,[switch]$Poll,[switch]$HoldCore,[switch]$Online,[switch]$Combined,[switch]$Focus,[switch]$Retry,[switch]$Consolidated,[switch]$Batch,[switch]$Idle,[switch]$Unpin,[switch]$Relink,[switch]$MissingRoot)
if($Online){$Combined=$true}
if($Combined){$Focus=$true}
if($Focus){$Retry=$true}
if($Retry){$Consolidated=$true}
if($Consolidated){$Batch=$true}
if($Batch){$Idle=$true}
if($MissingRoot -and (!$MigrateTest -or !($Relink -or $Unpin -or $Idle))){throw "Use -Relink -MigrateTest for this case"}
if($Idle){$Unpin=$true}
if($Unpin){$Relink=$true}
if($Relink){$Stable=$true}
if($Poll){$Stable=$true}
if($Quick){$Stable=$true}
if($Fast){$Stable=$true}
if($Dock){$Stable=$true}
if($Stable){$Compact=$true}
if($Compact){$Paths=$true}
if($Paths){$Maint=$true}
if($Maint){$Recovery=$true}
if($Recovery){$BinBar=$true}
if($BinBar){$Clean=$true}
if($Clean){$Storage=$true}
if($Storage){$Layout=$true}
$ErrorActionPreference='Stop'
$project=(Resolve-Path "$PSScriptRoot\..\..").Path
Set-Location $project
$work=Join-Path (Resolve-Path native/build) ('rename-test-'+[guid]::NewGuid().ToString('N'))
New-Item -Path $work -ItemType Directory | Out-Null
$env:LOCALAPPDATA=Join-Path $work 'local'
$legacy=Join-Path $env:LOCALAPPDATA 'FengJin'
New-Item -ItemType Directory -Path "$legacy\accounts" -Force | Out-Null
[IO.File]::WriteAllText("$legacy\settings.json",'{"windowGap":13}')
[IO.File]::WriteAllText("$legacy\widgets.json",'{"widgets":[]}')
[IO.File]::WriteAllBytes("$legacy\accounts\fixture.bin",[byte[]](0,3,255,7))
$payload=Join-Path $work 'payload'
$package=if($Online){"dist/Jinc020-Online"}elseif($Combined){"dist/Jinc020-Combined"}elseif($Focus){"dist/Jinc020-Focus"}elseif($Retry){"dist/Jinc020-Retry"}elseif($Consolidated){"dist/Jinc020-Consolidated"}elseif($Batch){"dist/Jinc020-Batch"}elseif($Idle){"dist/Jinc020-Idle"}elseif($Unpin){"dist/Jinc020-Unpin"}elseif($Relink){"dist/Jinc020-Relink"}elseif($Poll){"dist/Jinc020-Poll"}elseif($Quick){"dist/Jinc020-Quick"}elseif($Fast){"dist/Jinc020-Fast"}elseif($Dock){"dist/Jinc020-Dock"}elseif($Stable){"dist/Jinc020-Stable"}elseif($Compact){"dist/Jinc020-Compact"}elseif($Paths){"dist/Jinc020-Paths"}elseif($Maint){"dist/Jinc020-Maint"}elseif($Recovery){"dist/Jinc020-Recovery"}elseif($BinBar){"dist/Jinc020-BinBar"}elseif($Clean){"dist/Jinc020-Clean"}elseif($Storage){"dist/Jinc020-Storage"}elseif($Layout){"dist/Jinc020-Layout"}elseif($Reinstall){"dist/Jinc020-Reinstall"}elseif($Lean){"dist/Jinc020-Lean"}elseif($Direct){"dist/Jinc023-Direct"}elseif($Stereo){"dist/Jinc022-Stereo"}elseif($AirFix){"dist/Jinc021-Fixed"}else{"dist/Jinc020-panel"}
Copy-Item -LiteralPath $package -Destination $payload -Recurse
Copy-Item -LiteralPath tools/installer/ApplyLocalUpdate.ps1 -Destination $work
$original=(Resolve-Path $env:JINC_PREVIOUS_PAYLOAD).Path
$opts=@{}
if(($Reinstall -or $Layout) -and ([version](Get-Item "$original\Jinc.exe").VersionInfo.FileVersion -gt [version]'0.2.1.0')){
    foreach($v in '','0.0.1'){
        $rejected=$false
        try { & "$work\ApplyLocalUpdate.ps1" -InstallDirectory $original -CheckOnly -ConfirmedFrom $v }
        catch { if($_.Exception.Message -notlike '*确认回装*'){throw}; $rejected=$true }
        if(!$rejected){throw 'Missing or mismatched confirmation accepted'}
    }
    $opts.ConfirmedFrom=([version](Get-Item "$original\Jinc.exe").VersionInfo.FileVersion).ToString(3)
}
& "$work\ApplyLocalUpdate.ps1" -InstallDirectory $original -CheckOnly @opts
$scriptPath=if($Layout){"$payload\Settings\Maintenance\Update.ps1"}else{"$payload\Settings\Update.ps1"}
$script=[IO.File]::ReadAllText($scriptPath)
if($MigrateTest) {
 if(!$Storage){throw 'Use -Storage for migration checks'}
 $fixture=[IO.File]::ReadAllText("$payload\Settings\Maintenance\Storage.ps1")+[Environment]::NewLine+
 'function Get-JincRoot {return $script:mockRoot}'+[Environment]::NewLine+
 'function Set-JincRoot([string]$Root){$script:mockRoot=$Root; [IO.File]::WriteAllText("$PSScriptRoot\pointer.txt",$Root)}'
 [IO.File]::WriteAllText("$work\Storage.ps1",$fixture,[Text.UTF8Encoding]::new($true))
}
$idx=$script.IndexOf('$script:packageCleaned = $false')
if($idx -lt 0){throw 'No test injection point'}
$sim=$script.Substring(0,$idx)+@'
$script:mockRoot=$env:JINC_FIXTURE_ROOT
function Get-ActiveJincStorage {return $script:mockRoot}
function Start-Verified([string]$Executable,[string]$Kind,[string]$Arguments) {
    if (!(Test-Path -LiteralPath $Executable -PathType Leaf)){throw "missing $Executable"}
    if ($Kind -eq 'Core' -and (Split-Path -Leaf $Executable) -ne 'Jinc.exe'){throw "wrong core name: $Executable"}
    if ($Kind -eq 'Settings' -and (Test-Path "$PSScriptRoot\Storage.ps1") -and $Arguments -ne '--verify-layout'){throw 'unexpected settings window'}
    if ($env:FJ_TEST_FAILURE -eq '1' -and $Kind -eq 'Settings'){throw 'mock startup failed'}
}
function Start-Process {
    $p=[pscustomobject]@{ExitCode=0}
    $p|Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {param($ms) $true}
    $p|Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
    return $p
}
function Get-InstallProcesses {return @()}
'@+[Environment]::NewLine+$script.Substring($idx)
if ($HoldCore) {
    if (!$Retry) {throw 'HoldCore requires Retry'}
    $inject = @"
if (`$env:FJ_TEST_FAILURE -eq '0') {
    Add-Type -TypeDefinition 'using System.IO;using System.Threading;
    public static class HoldFixture {
        public static void Start(string path) {
            var input=File.Open(path,FileMode.Open,FileAccess.Read,FileShare.Read);
            ThreadPool.QueueUserWorkItem(delegate {Thread.Sleep(3600); input.Dispose();});
        }
    }'
    [HoldFixture]::Start(`$coreExe)
    `$heldAt=[Diagnostics.Stopwatch]::StartNew()
}
"@
    $needle='    $backedUp = New-Object'
    if (!$sim.Contains($needle)) {throw 'Backup injection failed'}
    $sim=$sim.Replace($needle, $inject+[Environment]::NewLine+$needle)
    $sim=$sim.Replace('    Send-JincProgress 78', '    if ($heldAt) {if ($heldAt.ElapsedMilliseconds -lt 3500) {throw "No lock wait"}; [IO.File]::WriteAllText("$PSScriptRoot\\wait.txt",$heldAt.ElapsedMilliseconds)}'+[Environment]::NewLine+'    Send-JincProgress 78')
}
[IO.File]::WriteAllText("$work\simulate.ps1",$sim,[Text.UTF8Encoding]::new($true))
foreach($source in @((Resolve-Path $env:JINC_PREVIOUS_PAYLOAD).Path)){
 $test=Join-Path $work ('install-'+[guid]::NewGuid().ToString('N'))
 Copy-Item -LiteralPath $source -Destination $test -Recurse
 $unchangedPath=Join-Path $test 'Settings\Fonts\MiSans-Medium.otf'
 if($Lean -and (Test-Path $unchangedPath)){ (Get-Item $unchangedPath).LastWriteTimeUtc=[datetime]'2020-01-01' }
 $oldHash=(Get-FileHash "$test\Jinc.exe").Hash
 Set-Content -LiteralPath "$test\personal.user" -Value 'untouched'
 if ($Recovery) {
    $flavour=if($Online){'online'}elseif($Combined){'combined'}elseif($Focus){'focus'}elseif($Retry){'retry'}elseif($Consolidated){'consolidated'}elseif($Batch){'batch'}elseif($Idle){'idle'}elseif($Unpin){'unpin'}elseif($Relink){'relink'}elseif($Poll){'poll'}elseif($Quick){'quick'}elseif($Fast){'fast'}elseif($Dock){'dock'}elseif($Stable){'stable'}elseif($Compact){'compact'}elseif($Paths){'paths'}elseif($Maint){'maint'}else{'recovery'}
    $assembly=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes($(if($Online){"$project\dist\OnlineRelease\jinc-0.2.6-win-x64.exe"}else{"$project\dist\jinc-0.2.0-$flavour-win-x64.exe"})))
    $repair=$assembly.EntryPoint.DeclaringType.GetMethod('Repair',[Reflection.BindingFlags]'Static,NonPublic')
    $before=(Get-FileHash "$test\package-manifest.json").Hash
    foreach ($stopAt in 'Send-JincProgress 78','Send-JincProgress 90') {
        $cut=$sim.Replace("    $stopAt"+[Environment]::NewLine,"    [Environment]::Exit(73)"+[Environment]::NewLine)
        if ($cut -eq $sim) {$cut=$sim.Replace("    $stopAt"+[char]10,"    [Environment]::Exit(73)"+[char]10)}
        if ($cut -eq $sim) {throw 'No interruption point'}
        [IO.File]::WriteAllText("$work\cut.ps1",$cut,[Text.UTF8Encoding]::new($true))
        & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "$work\cut.ps1" -InstallDirectory $test -PackageDirectory $payload -StatePath "$work\state.json" -WaitForProcessId 0 -StartCore 1
        if ($LASTEXITCODE -ne 73 -or !(Test-Path "$test\.jinc-transition")) {throw "interruption failed $LASTEXITCODE"}
        if ($stopAt -eq 'Send-JincProgress 90') {
            $manifest="$test\package-manifest.json"
            $bytes=[IO.File]::ReadAllBytes($manifest)
            [IO.File]::AppendAllText($manifest,'changed')
            $blocked=$false
            try {$repair.Invoke($null,@([string]$test))} catch {$blocked=$true}
            if (!$blocked -or !(Test-Path "$test\.jinc-transition") -or ![IO.File]::ReadAllText($manifest).EndsWith('changed')) {throw 'conflict not preserved'}
            [IO.File]::WriteAllBytes($manifest,$bytes)
        }
        $repair.Invoke($null,@([string]$test))
        if ((Test-Path "$test\.jinc-transition") -or (Get-FileHash "$test\package-manifest.json").Hash -ne $before) {throw 'manifest recovery failed'}
        foreach($f in (Get-Content "$test\package-manifest.json" -Raw|ConvertFrom-Json).files) {
            if ((Get-FileHash -LiteralPath "$test\$($f.path)").Hash -ne $f.sha256) {throw "recovery failed $($f.path)"}
        }
        Write-Output "PASS interrupted at $stopAt"
    }
    if (!$Paths) {
    $copies=@(Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\Jinc.Update\Backups" -Filter 'Profile-*')
    if ($copies.Count -ne 1 -or (Get-FileHash "$($copies[0].FullName)\settings.json").Hash -ne (Get-FileHash "$legacy\settings.json").Hash) {throw 'backup test failed'}
    Write-Output 'PASS deduplicated preference snapshot'
    } elseif (Test-Path "$env:LOCALAPPDATA\Jinc.Update") {throw 'created legacy folder before migration'}
 }
 foreach($fail in @('1','0')){
  if($Compact){$env:JINC_SETUP_COMPACT='1'}
  $env:FJ_TEST_FAILURE=$fail
  $extra=@{}
  if($MigrateTest){ $extra.NewDataRoot="$work\data-$fail\JincData" }
  if ($MissingRoot) {
    $env:JINC_FIXTURE_ROOT="$work\missing-drive\JincData"
    $env:JINC_SETUP_RECOVER_FROM=$env:JINC_FIXTURE_ROOT
    if ($fail -eq '1') {
        $env:JINC_SETUP_RECOVER_MODE='new'
    } else {
        $env:JINC_SETUP_RECOVER_MODE='link'
        [void][IO.Directory]::CreateDirectory($extra.NewDataRoot)
        Copy-Item -LiteralPath $legacy -Destination "$($extra.NewDataRoot)\Profile" -Recurse
        [IO.File]::WriteAllText("$($extra.NewDataRoot)\.jinc-storage-v1",'1')
    }
  }
  & "$work\simulate.ps1" @extra -InstallDirectory $test -PackageDirectory $payload -StatePath "$work\state.json" -WaitForProcessId 0 -StartCore 1
  $res=Get-Content "$work\result.json" -Raw|ConvertFrom-Json
  if((Get-Content "$test\personal.user") -ne 'untouched'){throw 'user data changed'}
  if($fail -eq '1'){
    if($res.error -notlike '*mock startup failed*' -or !(Test-Path "$test\Jinc.exe") -or (Get-FileHash "$test\Jinc.exe").Hash -ne $oldHash){throw "Rollback failed: $($res.error)"}
    if(Test-Path -LiteralPath "$env:LOCALAPPDATA\Jinc"){throw 'profile rollback failed'}
    if(!(Test-Path -LiteralPath "$legacy\settings.json")){throw 'legacy profile missing'}
    if ($MissingRoot) {
        if ([IO.File]::ReadAllText("$work\pointer.txt") -ne $env:JINC_FIXTURE_ROOT) {throw 'failed to restore prior root'}
        if (!(Test-Path "$($extra.NewDataRoot)\.jinc-storage-v1") -or (Test-Path "$($extra.NewDataRoot)\Profile\settings.json")) {throw 'expected isolated new profile'}
        'PASS explicit empty profile and rollback with offline storage'
    } elseif($MigrateTest -and [IO.File]::ReadAllText("$work\pointer.txt")){throw 'storage pointer not restored'}
    Write-Output "Rollback $Previous passed: $source"
  }else{
    if($res.error){throw $res.error}
    if($Previous -eq 'Jinc013-final'){
        foreach($part in Get-ChildItem -LiteralPath "$source\JincBattery" -File){
            if((Get-FileHash -LiteralPath "$test\JincBattery\$($part.Name)").Hash -ne (Get-FileHash -LiteralPath $part.FullName).Hash){ throw "Legacy battery file changed: $($part.Name)" }
        }
    }elseif(Test-Path -LiteralPath "$test\JincBattery\Jinc.Battery.exe"){throw "Unexpected bundled CLI"}
    if(!(Test-Path -LiteralPath "$test\Jinc.exe")){throw 'New core missing'}
    if($Lean -and $Previous -eq 'Jinc020-final'){
        if(!$Online -and (Get-Item $unchangedPath).LastWriteTimeUtc.Year -ne 2020){throw 'Unchanged font was replaced'}
        if(Test-Path "$test\Settings\Fonts\MiSans-Demibold.otf"){throw 'Retired font remains'}
        if(!(Test-Path "$test\Documents\LICENSE")){throw 'License missing'}
    }
    if($Layout){
        if(Get-ChildItem "$test\Settings" -File){throw 'Unexpected files at settings root'}
        if(!(Test-Path "$test\Settings\Runtime\Jinc.Settings.exe")){throw 'Missing runtime'}
        if($Online){
            if(Get-ChildItem "$test\Settings" -Recurse -Filter 'MiSans-*.otf'){throw 'Old fonts remain'}
        }elseif((Get-ChildItem "$test\Settings\Fonts" -Filter '*.otf').Count -ne 2){throw 'Font layout'}
    }
    if($Layout -or $Reinstall){
        foreach($stale in 'AirFlash\AirFlash.exe','Settings\Jinc.AirOutput.exe','Settings\Fonts\MiSans-Demibold.otf'){
            if(Test-Path -LiteralPath (Join-Path $test $stale)){throw "Stale $stale"}
        }
    }
    if($Direct){
        if((Get-FileHash -LiteralPath "$test\AirFlash\AirFlash.exe").Hash -ne '55D81BAEF0ACF81C970575C4DB2842563A713A34C0C92641435671E5CFFC866D'){throw 'Unexpected AirFlash build'}
        if(Test-Path -LiteralPath "$test\Settings\Jinc.AirOutput.exe"){throw 'Old output helper still present'}
    }
    $entries=(Get-Content "$test\package-manifest.json" -Raw|ConvertFrom-Json).files
    foreach($f in $entries){if((Get-FileHash -LiteralPath (Join-Path $test $f.path)).Hash -ne $f.sha256){throw $f.path}}
    $destProfile="$env:LOCALAPPDATA\Jinc"
    if($MigrateTest){
        if([IO.File]::ReadAllText("$work\pointer.txt") -ne $extra.NewDataRoot){throw 'wrong storage pointer'}
        $destProfile="$($extra.NewDataRoot)\Profile"
    }
    foreach($entry in @('settings.json' ,'widgets.json','accounts\fixture.bin')){
        if((Get-FileHash -LiteralPath "$legacy\$entry").Hash -ne (Get-FileHash -LiteralPath "$destProfile\$entry").Hash){throw "profile mismatch $entry"}
    }
    if ($Compact -and !((Get-Item "$test\Settings\Runtime\System.Private.CoreLib.dll").Attributes -band [IO.FileAttributes]::Compressed)) {throw 'runtime compression missing'}
    if ($Paths) {
        $data=if($MigrateTest){$extra.NewDataRoot}else{$destProfile}
        $copies=@(Get-ChildItem -LiteralPath "$data\Backups" -Filter 'Profile-*')
        if ($copies.Count -ne 1 -or (Get-FileHash "$($copies[0].FullName)\settings.json").Hash -ne (Get-FileHash "$legacy\settings.json").Hash) {throw 'backup location failed'}
        if (Test-Path "$env:LOCALAPPDATA\Jinc.Update") {throw 'old folder recreated'}
        'PASS backup in active root and no Jinc.Update writes'
    }
    Write-Output "Upgrade $Previous -> $package passed: $source ($($entries.Count) files)"
  }
 }
}
if ($HoldCore) { "PASS delayed Jinc.exe release, backup time $([IO.File]::ReadAllText("$work\wait.txt")) ms" }
Remove-Item Env:FJ_TEST_FAILURE -ErrorAction SilentlyContinue
Write-Output "Temporary test folder: $work"





