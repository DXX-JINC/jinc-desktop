$ErrorActionPreference='Stop'
$source=(Resolve-Path "$PSScriptRoot/../installer/NotificationIdentity.ps1").Path
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$null,[ref]$errors)
if($errors.Count){throw $errors[0]}
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$true)){
    . ([scriptblock]::Create($fn.Extent.Text))
}
if(!(Select-String -LiteralPath "$PSScriptRoot/../installer/ApplyLocalUpdate.ps1" -SimpleMatch (Get-FileHash $source).Hash -Quiet)){throw 'Helper pin mismatch'}
$name='Jinc.Desktop.Notifications'
$publisher='CN=Jinc Desktop Notifications'
$msix='fixture.msix'
$root=Join-Path $env:TEMP ('JincRelocation-'+[guid]::NewGuid().ToString('N'))
$InstallDir=Join-Path $root 'new'
function Get-AppxPackage([string]$Name,[string]$ErrorAction){
    if($Name -ne 'Jinc.Desktop.Notifications' -or $args.Count){throw 'Wrong scope'}
    if($script:identity){$script:identity}
}
function Get-JincExternalPath($identity){$identity.External}
function Remove-AppxPackage([string]$Package,[string]$ErrorAction){
    if($args.Count -or $Package -cne $script:identity.PackageFullName -or $script:identity.Publisher -ne $publisher){throw 'Unsafe removal'}
    $script:removed++
    $script:identity=$null
}
function Add-AppxPackage($Path,$ExternalLocation,$ErrorAction){
    if($args.Count -or $Path -ne $msix -or $ExternalLocation -ne $InstallDir){throw 'Unexpected target'}
    $script:added++
    if($case -eq 'other'){throw '0x80070005'}
    if($case -eq 'double' -or ($case -eq 'retry' -and $script:added -eq 1)){throw 'HRESULT: 0x80073D0B'}
    if($case -eq 'code' -and $script:added -eq 1){throw [Runtime.InteropServices.COMException]::new('conflict',0x80073D0B)}
    $script:identity=New-Identity $ExternalLocation
    if($case -eq 'badstatus'){$script:identity.Status='Error'}
    if($case -eq 'badpath'){$script:identity.External=$root}
}
function New-Identity($location){
    [pscustomobject]@{Name=$name;PackageFullName=$name+'_0.2.6.0_x64__test';Publisher=$publisher;Version='0.2.6.0';Status='Ok';External=$location}
}
function Check-Case($case,$adds,$removes,$fail){
    $script:added=$script:removed=0
    $script:identity=New-Identity $InstallDir
    if($case -eq 'move'){$script:identity.External=Join-Path $root 'old'}
    if($case -eq 'foreign'){$script:identity.Publisher='foreign'}
    if($case -eq 'fresh'){$script:identity=$null}
    $errorText=$null
    try {Register-JincIdentity '0.2.6'}catch{$errorText=$_.Exception.Message}
    if($script:added -ne $adds -or $script:removed -ne $removes -or [bool]$errorText -ne $fail){throw "$case adds=$script:added removes=$script:removed $errorText"}
    if(!$fail -and ($script:identity.External -ne $InstallDir -or $script:identity.Status -ne 'Ok')){throw 'wrong final state'}
    "PASS mocked $case"
}
$files=@('old\Jinc.exe','new\Jinc.exe','JincData\profile','JincData\Plugins\fixture')
try {
    foreach($file in $files){
        $path=Join-Path $root $file
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path,$file)
    }
    Check-Case fresh 1 0 $false
    Check-Case move 1 1 $false
    Check-Case same 1 0 $false
    Check-Case retry 2 1 $false
    Check-Case code 2 1 $false
    Check-Case double 2 1 $true
    Check-Case other 1 0 $true
    Check-Case foreign 0 0 $true
    Check-Case badstatus 1 0 $true
    Check-Case badpath 1 0 $true
    foreach($file in $files){if([IO.File]::ReadAllText((Join-Path $root $file)) -cne $file){throw 'Changed unrelated data'}}
    'PASS mocked relocation and file preservation'
} finally {
    foreach($file in $files){[IO.File]::Delete((Join-Path $root $file))}
    foreach($dir in 'old','new','JincData\Plugins','JincData','.') {[IO.Directory]::Delete((Join-Path $root $dir))}
}
