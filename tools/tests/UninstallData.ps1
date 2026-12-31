# Uses only generated files. Import functions without running the real uninstall entry point.
$ErrorActionPreference='Stop'
$source=Get-Content -LiteralPath "$PSScriptRoot\..\Uninstall.ps1" -Raw -Encoding UTF8
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$null,[ref]$null)
foreach($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){
    . ([scriptblock]::Create($fn.Extent.Text))
}
$test=Join-Path $env:TEMP ('jinc-purge-test-'+[Guid]::NewGuid().ToString('N'))
$root="$test\自定义 目录\JincData"
$app="$test\自定义 目录\Program"
function Put-TestFile($p,$v='demo'){
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p))
    [IO.File]::WriteAllText($p,$v)
}
function Must-Reject($block){
    $rejected=$false
    try {& $block|Out-Null}catch{$rejected=$true}
    if(!$rejected){throw 'unsafe input accepted'}
}
$KeepData=$true
$Quiet=$true
$AskData=$false
if(Test-InteractiveRemoval){throw 'silent removal'}
Put-TestFile "$root\Profile\settings.json"
Must-Reject {Get-DataPlan $root $app $false}
Put-TestFile "$root\.jinc-storage-v1" '2'
Must-Reject {Get-DataPlan $root $app $false}
Put-TestFile "$root\.jinc-storage-v1" '1'
Must-Reject {Get-DataPlan $root "$root\app" $false}
Must-Reject {Get-DataPlan $root $test $false}
Must-Reject {Get-DataPlan $test $app $true}
Put-TestFile "$test\outside\core.log"
Put-TestFile "$root\Profile\家庭照片.jpg"
Put-TestFile "$root\个人笔记.txt"
Put-TestFile "$app\other.txt"
Put-TestFile "$root\Plugins\Battery\Jinc.Battery.exe"
Put-TestFile "$root\Plugins\Battery\私有文件.txt"
Put-TestFile "$root\Backups\Profile-1234567890ABCDEF\start.json"
Put-TestFile "$root\Accounts\accounts.sqlite3"
Put-TestFile "$root\Cache\weather.json"
Put-TestFile "$root\Updates\B6115E03BB1BEBE9\mindset.json"
[void](New-Item -ItemType Junction -Path "$root\Logs" -Target "$test\outside")
Must-Reject {Get-DataPlan $root $app $false}
[IO.Directory]::Delete("$root\Logs",$false)
Put-TestFile "$root\Logs\core.log"
$plan=Get-DataPlan $root $app $false
if($plan.Files.Count -ne 7){throw "bad plan $($plan.Files.Count)"}
if(!(Test-Path -LiteralPath "$root\Profile\settings.json")){throw 'preview deleted files'}
Remove-DataPlan $plan
foreach($p in $plan.Files.Keys){if([IO.File]::Exists($p)){throw 'missed owned file'}}
foreach($p in "$test\outside\core.log","$root\个人笔记.txt","$root\Profile\家庭照片.jpg","$app\other.txt","$root\Plugins\Battery\私有文件.txt"){
    if([IO.File]::ReadAllText($p) -ne 'demo'){throw 'unrelated file lost'}
    [IO.File]::Delete($p)
}
Put-TestFile "$root\.jinc-storage-v1" '1'
Put-TestFile "$root\Profile\settings.json"
$plan=Get-DataPlan $root $app $false
Put-TestFile "$root\Profile\settings.json" 'changed'
Must-Reject {Remove-DataPlan $plan}
Put-TestFile "$root\Plugins\Battery\Jinc.Battery.exe"
Put-TestFile "$root\Plugins\Community\state-v1.json"
Put-TestFile "$root\Plugins\Community\menu.txt"
Put-TestFile "$root\Plugins\BinaryV1\.jinc-binary-v1" '1'
Put-TestFile "$root\Plugins\BinaryV1\Records\demo.agent.json"
Put-TestFile "$root\Plugins\BinaryV1\Data\demo.agent\.jinc-binary-v1" '1'
Put-TestFile "$root\Plugins\BinaryV1\Data\demo.agent\main\prefs\x.txt"
Put-TestFile "$root\Plugins\BinaryV1\Logs\demo.agent\host.log"
Put-TestFile "$root\Plugins\BinaryV1\Locks\demo.agent.lock"
Put-TestFile "$root\Plugins\BinaryV1\Packages\demo.agent\$('a'*64).jincbin"
Remove-DataPlan (Get-DataPlan $root $app $false)
if([IO.Directory]::Exists($root)){throw 'residual data'}
foreach($dir in "$test\outside",$app,"$test\自定义 目录",$test){[IO.Directory]::Delete($dir,$false)}
'PASS silent keep, preview, marker, overlap, junction, unrelated files, edits, full cleanup'