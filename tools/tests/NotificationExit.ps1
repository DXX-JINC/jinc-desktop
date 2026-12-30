$ErrorActionPreference='Stop'
$installer=Join-Path $PSScriptRoot '..\installer'
foreach($name in 'NotificationIdentity.ps1','ApplyLocalUpdate.ps1'){
    $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Resolve-Path "$installer\$name").Path,[ref]$null,[ref]$errors)
    if($errors.Count){throw $errors[0]}
}
$fn=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-JincRegistration'},$true)
. ([scriptblock]::Create($fn.Extent.Text))
$exe="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
foreach($case in 'success','failure','timeout'){
    $file=Join-Path $env:TEMP ("jinc-check-"+[guid]::NewGuid()+".log")
    $command=switch($case){
        'success' {'exit 0'}
        'failure' {"[Console]::Error.WriteLine('probe-message'); exit 7"}
        'timeout' {'Start-Sleep -Seconds 15'}
    }
    $timeout=if($case -eq 'timeout'){300}else{10000}
    $failed=$false
    try{Invoke-JincRegistration $exe "-NoProfile -NonInteractive -Command $command" $env:TEMP $file $timeout}
    catch{$failed=$true}
    if($case -eq 'success'){
        if($failed -or [IO.File]::Exists($file)){throw 'False warning'}
    }else{
        if(!$failed){throw 'Missing warning'}
        $text=[IO.File]::ReadAllText($file)
        if($case -eq 'failure' -and $text -notmatch '(?s)exit 7.*probe-message'){throw $text}
        if($case -eq 'timeout' -and $text -notmatch '超时'){throw $text}
        [IO.File]::Delete($file)
    }
    "PASS $case"
}
