# Removes this distribution only. Personal data is kept unless explicitly confirmed.
param(
    [switch]$Confirmed,
    [switch]$Quiet,
    [switch]$IntegrationOnly,
    [switch]$AskData,
    [switch]$ReviewData,
    [switch]$KeepData,
    [string]$LegacyManifestPath = ''
)

$ErrorActionPreference = 'Stop'
$traceFile=Join-Path ([IO.Path]::GetTempPath()) ("jinc-uninstall-"+[guid]::NewGuid().ToString('N')+'.log')
function Write-UninstallStep([string]$Text) {
    try {[IO.File]::AppendAllText($traceFile,([datetime]::Now.ToString('HH:mm:ss.fff')+' '+$Text+[Environment]::NewLine))}catch{}
}
Write-UninstallStep 'Starting'
Add-Type -AssemblyName System.Windows.Forms
if (-not ('JincUninstallNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class JincUninstallNative
{
    private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lparam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lparam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hwnd, uint msg, UIntPtr wparam, IntPtr lparam);

    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern int MessageBox(IntPtr owner, string text, string caption, uint type);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int show);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr attributes, uint mode, uint flags, IntPtr template);
    public static void CheckRemoval(string path)
    {
        for(int attempt=0;;attempt++){
            using(var handle=CreateFile(path,0x10000,7,IntPtr.Zero,3,0,IntPtr.Zero)){
                if(!handle.IsInvalid)return;
                int error=Marshal.GetLastWin32Error();
                if(error!=32 || attempt>=8)
                    throw new System.IO.IOException(path+" : "+new System.ComponentModel.Win32Exception(error).Message);
            }
            System.Threading.Thread.Sleep(250);
        }
    }
    public static void PostCloseForUninstall(int pid)
    {
        var handles = new List<IntPtr>();
        EnumWindows((hwnd, _) =>
        {
            uint owner = 0;
            GetWindowThreadProcessId(hwnd, out owner);
            if (owner == (uint)pid) handles.Add(hwnd);
            return true;
        }, IntPtr.Zero);
        foreach (IntPtr hwnd in handles)
            PostMessage(hwnd, 0x8000 + 32, UIntPtr.Zero, IntPtr.Zero);
    }
}
'@
}

function Get-StringSha256Prefix([string]$Text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').Substring(0, 16)
    } finally { $sha.Dispose() }
}

function Get-FileSha256([string]$Path) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
        try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
        finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

function Normalize-ManifestRelPath([string]$Rel, [string]$RootDir) {
    if ([string]::IsNullOrWhiteSpace($Rel) -or [IO.Path]::IsPathRooted($Rel) -or
        $Rel.StartsWith('\') -or $Rel.StartsWith('/') -or $Rel.EndsWith('\') -or $Rel.EndsWith('/')) {
        throw "安装包清单路径无效：$Rel"
    }
    $norm = $Rel.Replace('/', '\')
    if ($norm.Split('\') | Where-Object { $_ -eq '' -or $_ -eq '.' -or $_ -eq '..' }) {
        throw "安装包清单路径越界：$Rel"
    }
    $fullRoot = $RootDir.TrimEnd('\') + '\'
    $full = [IO.Path]::GetFullPath((Join-Path $RootDir $norm))
    if (!$full.StartsWith($fullRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "安装包清单路径越界：$Rel"
    }
    return $norm
}

function Add-ExpectedHash($Map, [string]$Rel, [string]$Sha) {
    if ($Sha -cnotmatch '^[0-9a-f]{64}$') { throw "安装包清单摘要格式无效：$Rel" }
    if (!$Map.ContainsKey($Rel)) {
        $Map[$Rel] = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    }
    [void]$Map[$Rel].Add($Sha)
}

function Read-PackageManifest([string]$RootDir, [string]$Label) {
    $manifestPath = Join-Path $RootDir 'package-manifest.json'
    if (!(Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "${Label}缺少 package-manifest.json。"
    }
    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw "${Label}的 package-manifest.json 已损坏：$($_.Exception.Message)"
    }
    if ($null -eq $manifest -or (($manifest.schema -isnot [int]) -and ($manifest.schema -isnot [long])) -or
        $manifest.schema -ne 1 -or [string]::IsNullOrWhiteSpace([string]$manifest.version)) {
        throw "${Label}的 package-manifest.json 格式或 schema 不受支持。"
    }
    $entries = @($manifest.files)
    if ($entries.Count -eq 0) { throw "${Label}的 package-manifest.json 文件列表为空。" }
    $map = New-Object 'System.Collections.Generic.Dictionary[string, System.Collections.Generic.HashSet[string]]' (
        [StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $entries) {
        $norm = Normalize-ManifestRelPath ([string]$entry.path) $RootDir
        if ($map.ContainsKey($norm)) { throw "${Label}的 package-manifest.json 包含重复路径：$norm" }
        Add-ExpectedHash $map $norm ([string]$entry.sha256)
    }
    return $map
}

function Read-LegacyHashCatalog([string]$CatalogPath, [string]$RootDir) {
    try {
        $catalog = Get-Content -LiteralPath $CatalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw "已知旧版清单已损坏：$($_.Exception.Message)"
    }
    if ($null -eq $catalog -or (($catalog.schema -isnot [int]) -and ($catalog.schema -isnot [long])) -or
        $catalog.schema -ne 1 -or $null -eq $catalog.releases) {
        throw '已知旧版清单格式或 schema 不受支持。'
    }
    $map = New-Object 'System.Collections.Generic.Dictionary[string, System.Collections.Generic.HashSet[string]]' (
        [StringComparer]::OrdinalIgnoreCase)
    foreach ($release in @($catalog.releases)) {
        if ($null -eq $release -or $null -eq $release.files) { continue }
        foreach ($entry in @($release.files)) {
            $norm = Normalize-ManifestRelPath ([string]$entry.path) $RootDir
            Add-ExpectedHash $map $norm ([string]$entry.sha256)
        }
    }
    return $map
}

function Resolve-LegacyHashCatalog([string]$ExplicitPath, [string[]]$DefaultCandidates, [string]$RootDir) {
    if (![string]::IsNullOrWhiteSpace($ExplicitPath)) {
        if (!(Test-Path -LiteralPath $ExplicitPath -PathType Leaf)) {
            throw "找不到指定的旧版清单：$ExplicitPath"
        }
        return Read-LegacyHashCatalog $ExplicitPath $RootDir
    }
    foreach ($candidate in $DefaultCandidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return Read-LegacyHashCatalog $candidate $RootDir
        }
    }
    return New-Object 'System.Collections.Generic.Dictionary[string, System.Collections.Generic.HashSet[string]]' (
        [StringComparer]::OrdinalIgnoreCase)
}

function Get-PackageFileOwnership([string]$Rel, [string]$FullPath, $ExpectedHashes) {
    if ($null -eq $ExpectedHashes -or !$ExpectedHashes.ContainsKey($Rel)) { return 'Unowned' }
    $actualSha = Get-FileSha256 $FullPath
    if ($ExpectedHashes[$Rel].Contains($actualSha)) { return 'Owned' }
    return 'Modified'
}

function Remove-PackageFile([string]$Path) {
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    try {
        Remove-Item -LiteralPath $Path -Force
    } catch [UnauthorizedAccessException] {
        $attrs = [IO.File]::GetAttributes($Path)
        if ($attrs -band [IO.FileAttributes]::ReadOnly) {
            [IO.File]::SetAttributes($Path, ($attrs -band (-bnot [IO.FileAttributes]::ReadOnly)))
        }
        Remove-Item -LiteralPath $Path -Force
    }
}

# Purge is interactive only. Never traverse a user-selected tree recursively.
function Assert-PlainPath([string]$Path) {
    for ($p=$Path; $p; $p=[IO.Path]::GetDirectoryName($p)) {
        if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) { throw "路径包含链接，已停止清理。$p" }
    }
}

function Get-DataPlan([string]$Root,[string]$Program,[bool]$Legacy) {
    if ($Root -notmatch '^[A-Za-z]:\\' -or $Root.Substring(2) -match '[:*?"<>|]' -or $Root -match '[. ](\\|$)' -or
        [IO.Path]::GetFullPath($Root) -cne $Root -or [IO.DriveInfo]::new($Root.Substring(0,3)).DriveType -ne 'Fixed') {throw '数据路径不安全。'}
    foreach($pair in @(@($Root,$Program),@($Program,$Root))) {
        if (($pair[0]+'\').StartsWith($pair[1]+'\',[StringComparison]::OrdinalIgnoreCase)) {throw '程序和个人数据路径重叠。'}
    }
    Assert-PlainPath $Root
    if ($Legacy) {
        if ($Root -ine (Join-Path $env:LOCALAPPDATA 'Jinc') -or ![IO.File]::Exists("$Root\settings.json")) {throw '无法识别旧版数据。'}
    } else {
        $marker="$Root\.jinc-storage-v1"
        Assert-PlainPath $marker
        Assert-PlainPath "$Root\Profile"
        if ([IO.Path]::GetFileName($Root) -ine 'JincData' -or ![IO.Directory]::Exists("$Root\Profile") -or
            [IO.FileInfo]::new($marker).Length -gt 32 -or [IO.File]::ReadAllText($marker).Trim() -ne '1') {throw '无法验证 jinc 数据标记。'}
    }
    $profile='(settings|widgets|fences|launchpad|start|stage|system)\.json|feedback-minutes\.txt|instance\.gen|\.migrated-from-fengjin|desktop-(mirrors|update-source)\.txt'
    $accounts='accounts\.sqlite3(-wal|-shm|-journal)?'
    $cache='weather\.json|start_layout_cache\.txt|\.jinc-maintenance'
    $plugin=if($Legacy){'PluginCenter'}else{'Plugins'}
    $rules=@{
        'Logs'='(core|settings|local-update)([._-]\d+)?\.log|crash-\d{8}-\d{6}-\d+\.dmp'
        'Updates'='desktop-(mirrors|update-source)\.txt|jinc-update\.json|jinc-\d+\.\d+\.\d+-win-x64\.exe'
        'Backups'=''
        'Cache'=$cache
        'Accounts'=$accounts
    }
    if($Legacy){$rules['.']="$profile|$accounts|$cache"}else{$rules['Profile']=$profile}
    $rules[$plugin]='(Battery|PluginPanel|WishWall|ext-airflash)\.(jincplugin|disabled|removed)|market-auto\.enabled|market-mirrors\.txt'
    $rules["$plugin\Community"]='state-v1\.json|(menu|dock|control|widget|settings)\.txt'
    $rules["$plugin\Cache"]='catalog-v1\.json'
    $rules["$plugin\Data"]=''
    $rules["$plugin\Data\WishWall"]='drafts\.json|board\.json'
    # Only claim marked, host-managed binary roots. Preserve unrelated files and links.
    $binary="$plugin\BinaryV1"
    $markerPath="$Root\$binary\.jinc-binary-v1"
    $binaryId='[a-z][a-z0-9-]{1,30}\.[a-z][a-z0-9-]{1,30}'
    if ([IO.File]::Exists($markerPath)) {
        Assert-PlainPath $markerPath
        if ([IO.FileInfo]::new($markerPath).Length -eq 1 -and [IO.File]::ReadAllText($markerPath) -ceq '1'){
            $rules[$binary]='\.jinc-binary-v1|developer\.enabled'
            $rules["$binary\Records"]="$binaryId\.json(\.pending)?"
            $rules["$binary\Locks"]="($binaryId|mode)\.lock"
            foreach($child in 'Packages','Logs','Run','Data'){$rules["$binary\$child"]=''}
        }
    }
    $files=@{}
    $dirs=@()
    $todo=[Collections.Generic.Queue[string]]::new()
    foreach($key in $rules.Keys){$todo.Enqueue($key)}
    while($todo.Count){
        $key=$todo.Dequeue()
        $dir=if($key -eq '.'){$Root}else{Join-Path $Root $key}
        if(![IO.Directory]::Exists($dir)){continue}
        Assert-PlainPath $dir
        if($dir -ne $Root){$dirs+=$dir}
        foreach($item in Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop){
            if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
            if($item.PSIsContainer){
                $sub="$key\$($item.Name)"
                if($key -eq "$binary\Packages" -and $item.Name -cmatch "^$binaryId$"){
                    $rules[$sub]='[0-9a-f]{64}\.jincbin'
                }elseif($key -eq "$binary\Logs" -and $item.Name -cmatch "^$binaryId$"){
                    $rules[$sub]='host\.log'
                }elseif($key -in @("$binary\Data","$binary\Run") -and $item.Name -cmatch "^$binaryId$"){
                    $flag=Join-Path $item.FullName '.jinc-binary-v1'
                    if(![IO.File]::Exists($flag)){continue}
                    Assert-PlainPath $flag
                    if([IO.FileInfo]::new($flag).Length -ne 1 -or [IO.File]::ReadAllText($flag) -cne '1'){continue}
                    $rules[$sub]=if($key -eq "$binary\Run"){'.+'}else{'\.jinc-binary-v1'}
                }elseif($key.StartsWith("$binary\Data\",[StringComparison]::OrdinalIgnoreCase)){
                    # User explicitly confirms the per-file preview before purge.
                    if($rules[$key] -ne '.+' -and $item.Name -cnotmatch '^[a-z][a-z0-9-]{0,30}$'){continue}
                    $rules[$sub]='.+'
                }elseif($key -eq 'Backups'  -and $item.Name -match '^Profile-[0-9a-f]{16}$'){
                    $rules[$sub]='(settings|widgets|fences|launchpad|start)\.json'
                }elseif($key -eq $plugin -and $item.Name -match '^Battery([0-9a-f]{32}\.old)?$' -and [IO.File]::Exists("$dir\$($item.Name)\Jinc.Battery.exe")){
                    $rules[$sub]='LICENSE|README\.md|TRADEMARK\.md|Jinc\.Battery-source\.zip|Jinc\.Battery\.exe(\.sig)?'
                }elseif($key -eq 'Updates' -and $item.Name -match '^[0-9a-f]{16}$'){
                    $rules[$sub]='mindset\.json'
                }else{continue}
                $todo.Enqueue($sub)
            }elseif($item.Name -match ('^(?:'+$rules[$key]+')$')){
                $files[$item.FullName]=Get-FileSha256 $item.FullName
            }
        }
    }
    return @{Root=$Root;Files=$files;Dirs=$dirs;Legacy=$Legacy}
}

function Remove-DataPlan($Plan) {
    $root=$Plan.Root
    foreach($file in $Plan.Files.Keys){
        Assert-PlainPath $file
        if((Get-FileSha256 $file) -ne $Plan.Files[$file]){throw '数据已变化，停止清理。'}
        [IO.File]::Delete($file)
    }
    foreach($dir in ($Plan.Dirs|Sort-Object Length -Descending)){
        Assert-PlainPath $dir
        if(![IO.Directory]::GetFileSystemEntries($dir).Length){[IO.Directory]::Delete($dir,$false)}
    }
    Assert-PlainPath $root
    if(!$Plan.Legacy){
        Assert-PlainPath "$root\.jinc-storage-v1"
        [IO.File]::Delete("$root\.jinc-storage-v1")
    }
    if(![IO.Directory]::GetFileSystemEntries($root).Length){[IO.Directory]::Delete($root,$false)}
}

function Show-DataChoice($Plan) {
    $form=[Windows.Forms.Form]::new()
    try {
        $form.Text='卸载 jinc桌面 · 个人数据'
        $form.Width=650
        $form.Height=470
        $form.StartPosition='CenterScreen'
        $form.TopMost=$true
        $form.AutoScaleMode='Dpi'
        $label=[Windows.Forms.Label]::new()
        $label.SetBounds(18,14,594,70)
        $label.Text="默认保留个人设置、账号、插件、备份和缓存。删除仅限下列文件及存储标记，其他文件保留。"+[Environment]::NewLine+$Plan.Root
        $list=[Windows.Forms.ListBox]::new()
        $list.SetBounds(18,86,594,270)
        $list.HorizontalScrollbar=$true
        foreach($file in ($Plan.Files.Keys|Sort-Object)){[void]$list.Items.Add($file.Substring($Plan.Root.Length+1))}
        $keep=[Windows.Forms.Button]::new()
        $keep.SetBounds(448,370,164,36)
        $keep.Text='保留个人数据'
        $keep.DialogResult='Cancel'
        $delete=[Windows.Forms.Button]::new()
        $delete.SetBounds(18,370,204,36)
        $delete.Text="删除所列数据（$($Plan.Files.Count) 个文件）"
        $delete.DialogResult='Yes'
        $form.Controls.AddRange([Windows.Forms.Control[]]@($label,$list,$keep,$delete))
        $form.AcceptButton=$keep
        $form.CancelButton=$keep
        $form.ActiveControl=$keep
        $form.add_Shown({
            [void][JincUninstallNative]::ShowWindow($form.Handle,5)
            [void][JincUninstallNative]::SetForegroundWindow($form.Handle)
            $form.Activate()
        })
        if($form.ShowDialog() -ne 'Yes'){return $false}
        return [JincUninstallNative]::MessageBox([IntPtr]::Zero,'永久删除刚才列出的 jinc 数据？此操作无法撤销。','再次确认',0x50134) -eq 6
    } finally {$form.Dispose()}
}

function Invoke-DataChoice([string]$Program) {
    $key='HKEY_CURRENT_USER\Software\Jinc\Storage'
    try {
        $saved=[Microsoft.Win32.Registry]::GetValue($key,'DataRoot',$null)
        $root=if($saved){$saved}else{Join-Path $env:LOCALAPPDATA 'Jinc'}
        if(!$saved -and ![IO.Directory]::Exists($root)){throw '未找到可安全删除的个人数据。'}
        $plan=Get-DataPlan $root $Program (!$saved)
        if(!(Show-DataChoice $plan)){return}
        if([Microsoft.Win32.Registry]::GetValue($key,'DataRoot',$null) -ne $saved){throw '数据位置已更改。'}
        $current=Get-DataPlan $root $Program (!$saved)
        if($current.Files.Count -ne $plan.Files.Count){throw '数据文件数量变化。'}
        foreach($file in $plan.Files.Keys){if($current.Files[$file] -ne $plan.Files[$file]){throw '文件已变化。'}}
        Remove-DataPlan $plan
        if($saved){
            $reg=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Jinc\Storage',$true)
            try {if($reg -and $reg.GetValue('DataRoot') -eq $saved){$reg.DeleteValue('DataRoot',$false)}} finally {if($reg){$reg.Dispose()}}
        }
        if([IO.Directory]::Exists($root)){
            [void][Windows.Forms.MessageBox]::Show("已保留未列出的文件，请自行检查。"+[Environment]::NewLine+$root,'jinc桌面')
        }
    } catch {
        [void][Windows.Forms.MessageBox]::Show("个人数据未完全清理，程序将继续卸载。"+[Environment]::NewLine+$_.Exception.Message,'jinc桌面')
    }
}

function Test-InteractiveRemoval {
    if(![Environment]::UserInteractive -or $KeepData){return $false}
    if($ReviewData -or $AskData -or !$Quiet){return $true}
    # In-place upgrades retain the original Inno bootstrap. Never prompt on an unknown or silent caller.
    if($IntegrationOnly){
        try {
            $parentId=(Get-CimInstance Win32_Process -OperationTimeoutSec 3 -Filter "ProcessId=$PID" -ErrorAction Stop).ParentProcessId
            $parent=Get-CimInstance Win32_Process -OperationTimeoutSec 3 -Filter "ProcessId=$parentId" -ErrorAction Stop
            if($parent.CommandLine -and $parent.Name -match '^(unins\d+\.exe|_iu[a-z0-9]+\.tmp)$' -and $parent.CommandLine -notmatch '/(VERY)?SILENT|/SUPPRESSMSGBOXES'){return $true}
        }catch{}
    }
    return $false
}

$installMutex = $null
$installMutexAcquired = $false
$failed = $false
try {
    if (!$IntegrationOnly -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'unins000.dat'))) {
        throw '请在 Windows 设置的“已安装的应用”中卸载 jinc桌面。'
    }
    $installRoot = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\')
    Assert-PlainPath $installRoot
    $coreExe = Join-Path $installRoot 'Jinc.exe'
    if (!(Test-Path -LiteralPath $coreExe -PathType Leaf)) { $coreExe = Join-Path $installRoot 'Vitro.exe' }
    $settingsExe = Join-Path $installRoot 'Settings\Runtime\Jinc.Settings.exe'
    if (!(Test-Path -LiteralPath $settingsExe -PathType Leaf)) { $settingsExe = Join-Path $installRoot 'Settings\Jinc.Settings.exe' }
    $manifestPath = Join-Path $installRoot 'package-manifest.json'
    if (!$installRoot -or $installRoot -eq [IO.Path]::GetPathRoot($installRoot).TrimEnd('\')) {
        throw '请从 jinc桌面 安装目录运行卸载程序。'
    }
    $hasBothExes = (Test-Path -LiteralPath $coreExe -PathType Leaf) -and (Test-Path -LiteralPath $settingsExe -PathType Leaf)
    $hasManifest = Test-Path -LiteralPath $manifestPath -PathType Leaf

    if (!$Confirmed) {
        if (!$hasBothExes -and !$hasManifest) {
            throw '请从 jinc桌面 安装目录运行卸载程序。'
        }
        $answer = [Windows.Forms.MessageBox]::Show(
            '确定卸载 jinc桌面吗？',
            'jinc桌面', 'YesNo', 'Question', 'Button2')
        if ($answer -ne [Windows.Forms.DialogResult]::Yes) { exit 0 }
    }

    $deleteRequested=$false
    $interactiveRemoval=Test-InteractiveRemoval
    Write-UninstallStep 'Checking data preference'
    if($interactiveRemoval){
        $deleteRequested=$ReviewData -or ([JincUninstallNative]::MessageBox([IntPtr]::Zero,
            "是否保留 jinc 个人数据？"+[Environment]::NewLine+"是：保留个人数据。否：查看清单，再确认删除。",'卸载 jinc桌面',0x50024) -eq 7)
    }
    Write-UninstallStep 'Checking program manifest'
    $installHash = Get-StringSha256Prefix ($installRoot.ToUpperInvariant())
    $installMutex = New-Object System.Threading.Mutex($false, "Local\Personal.Jinc.Update.Install.$installHash")
    try {
        $installMutexAcquired = $installMutex.WaitOne(5000)
    } catch [System.Threading.AbandonedMutexException] {
        $installMutexAcquired = $true
    }
    if (!$installMutexAcquired) { throw '当前安装目录正在执行更新或卸载，请等待其完成后重试。' }

    $hasBothExes = (Test-Path -LiteralPath $coreExe -PathType Leaf) -and (Test-Path -LiteralPath $settingsExe -PathType Leaf)
    $hasManifest = Test-Path -LiteralPath $manifestPath -PathType Leaf
    if (!$hasBothExes -and !$hasManifest) {
        throw '请从 jinc桌面 安装目录运行卸载程序。'
    }

    # Resolve and verify ownership by path + SHA-256 before stopping running apps or deleting files.
    $filesToDelete = New-Object 'System.Collections.Generic.List[string]'
    $seenFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if ($hasManifest) {
        $ownedHashes = Read-PackageManifest $installRoot '当前安装目录'
        if (!$hasBothExes -and ((!$ownedHashes.ContainsKey('Jinc.exe') -and !$ownedHashes.ContainsKey('Vitro.exe')) -or (!$ownedHashes.ContainsKey('Settings\Jinc.Settings.exe') -and !$ownedHashes.ContainsKey('Settings\Runtime\Jinc.Settings.exe')))) {
            throw '请从 jinc桌面 安装目录运行卸载程序。'
        }
    } else {
        $catalogCandidates = @((Join-Path $installRoot 'Settings\legacy-manifests.json'), (Join-Path $PSScriptRoot 'legacy-manifests.json'))
        $ownedHashes = Resolve-LegacyHashCatalog $LegacyManifestPath $catalogCandidates $installRoot
    }
    $regularFiles = New-Object 'System.Collections.Generic.List[string]'
    $deferredOwned = New-Object 'System.Collections.Generic.List[string]'
    $selfUninstall = $null
    $verifiedOwnedCount = 0
    foreach ($rel in $ownedHashes.Keys) {
        $file = [IO.FileInfo]::new((Join-Path $installRoot $rel))
        if (!$file.Exists) {continue}
        Assert-PlainPath $file.FullName
        $ownership = Get-PackageFileOwnership $rel $file.FullName $ownedHashes
        if ($IntegrationOnly -and $ownership -eq 'Modified') {throw '有程序文件被替换，为保护文件已停止卸载。请先备份并修复安装。'}
        if ($ownership -eq 'Owned') {
            $verifiedOwnedCount++
            if ($rel -ieq 'Uninstall.ps1') {
                $selfUninstall = $file.FullName
            } elseif ($rel -ieq 'Settings\legacy-manifests.json' -or $rel -ieq 'legacy-manifests.json') {
                if ($seenFiles.Add($file.FullName)) { $deferredOwned.Add($file.FullName) }
            } else {
                if ($seenFiles.Add($file.FullName)) { $regularFiles.Add($file.FullName) }
            }
        }
    }
    if ($verifiedOwnedCount -eq 0) {
        $reason = if ($hasManifest) {
            'package-manifest.json 中没有任何未修改的官方文件与当前目录匹配，已取消卸载并保留全部文件。'
        } else {
            '缺少 package-manifest.json 且未匹配到已知旧版安装包文件，已取消卸载并保留全部文件。'
        }
        throw $reason
    }
    foreach ($full in @($regularFiles | Sort-Object)) { $filesToDelete.Add($full) }
    foreach ($full in @($deferredOwned | Sort-Object)) { $filesToDelete.Add($full) }
    if ($hasManifest) {
        foreach ($extra in @('package-manifest.json')) {
            $norm = Normalize-ManifestRelPath $extra $installRoot
            $full = Join-Path $installRoot $norm
            if ((Test-Path -LiteralPath $full -PathType Leaf) -and $seenFiles.Add($full)) {
                $filesToDelete.Add($full)
            }
        }
    }
    if ($selfUninstall -and $seenFiles.Add($selfUninstall)) { $filesToDelete.Add($selfUninstall) }

    if ([IO.File]::Exists($coreExe) -and !$seenFiles.Contains($coreExe)) {throw '核心文件已被更改，已停止卸载。'}
    Write-UninstallStep 'Stopping settings and core'
    $settings = @(Get-Process -Name 'Jinc.Settings','Vitro.Settings' -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and [string]::Equals($_.Path, $settingsExe, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
    })
    foreach ($process in $settings) {
        try {
        $eventName='Local\Jinc.Host.Stop.'+$process.Id
        $signal=$null
        try {
            if([Threading.EventWaitHandle]::TryOpenExisting($eventName,[ref]$signal)){
                [void]$signal.Set()
                if(!$process.WaitForExit(12000)){throw '本地插件宿主尚未退出，操作已停止。'}
                continue
            }
        } finally {if($signal){$signal.Dispose()}}

            if ($Confirmed) {
                [JincUninstallNative]::PostCloseForUninstall($process.Id)
                if (!$process.WaitForExit(1000)) {
                    [void]$process.CloseMainWindow()
                    if (!$process.WaitForExit(9000)) { throw '请关闭 jinc桌面 设置中心后重试。' }
                }
            } else {
                [void]$process.CloseMainWindow()
                if (!$process.WaitForExit(10000)) { throw '请关闭 jinc桌面 设置中心后重试。' }
            }
        } finally { $process.Dispose() }
    }
    $activeCore=@(Get-Process -Name 'Jinc','Vitro' -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -ieq $coreExe } catch { $false }
    })
    if ($activeCore.Count -gt 0) {
        Write-UninstallStep 'Requesting core exit'
        $quit = Start-Process -FilePath $coreExe -ArgumentList '--exit' -WindowStyle Hidden -PassThru
        try {
            if (!$quit.WaitForExit(15000) -or $quit.ExitCode -ne 0) { throw 'jinc桌面 未能退出，请关闭后重试。' }
        } finally { $quit.Dispose() }
    }
    foreach($running in $activeCore){
        try { if(!$running.HasExited -and !$running.WaitForExit(5000)){throw '请先从菜单退出 jinc桌面后再卸载。'} } finally {$running.Dispose()}
    }
    # Check for locked files before deleting anything from the program directory.
    foreach ($file in $filesToDelete) {
        if ($IntegrationOnly -and $file -ieq $PSCommandPath) {continue}
        Assert-PlainPath $file
        [JincUninstallNative]::CheckRemoval($file)
    }
    Write-UninstallStep 'Removing shell integration'
    $appKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\FengJinDesktop_is1'
    if (Test-Path -LiteralPath $appKey.Replace('FengJinDesktop_is1','JincDesktop_is1')) {
        $appKey=$appKey.Replace('FengJinDesktop_is1','JincDesktop_is1')
    }
    $registeredLocation = (Get-ItemProperty -LiteralPath $appKey -ErrorAction SilentlyContinue).InstallLocation
    $normalizedRegistered = ''
    if (![string]::IsNullOrWhiteSpace($registeredLocation)) {
        try { $normalizedRegistered = [IO.Path]::GetFullPath($registeredLocation).TrimEnd('\') }
        catch { $normalizedRegistered = $registeredLocation.TrimEnd('\') }
    }
    $ownsSharedInstall = [string]::IsNullOrWhiteSpace($normalizedRegistered) -or
        [string]::Equals($normalizedRegistered, $installRoot, [StringComparison]::OrdinalIgnoreCase)
    $indexerExe = Join-Path $installRoot 'VitroIndexer.exe'
    $indexerService = if([IO.File]::Exists($indexerExe)){Get-Service -Name 'VitroIndexer' -ErrorAction SilentlyContinue}
    if ($ownsSharedInstall -and $indexerService -and (Test-Path -LiteralPath $indexerExe -PathType Leaf)) {
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
        $uninstArgs = @{ FilePath = $indexerExe; ArgumentList = '--uninstall'; WindowStyle = 'Hidden'; PassThru = $true }
        if (!$isAdmin) { $uninstArgs['Verb'] = 'RunAs' }
        $uninst = Start-Process @uninstArgs
        try {
            if (!$uninst.WaitForExit(30000) -or $uninst.ExitCode -ne 0) {
                throw '未能卸载 jinc桌面 增强搜索服务，请确认权限后重试。'
            }
        } finally { $uninst.Dispose() }
    }

    try {
    $shell = New-Object -ComObject WScript.Shell
    $owned=@($coreExe,(Join-Path $installRoot 'Jinc.exe'),(Join-Path $installRoot 'Vitro.exe'),(Join-Path $installRoot 'Vitro.Core.exe'))
    foreach ($location in 'Programs','DesktopDirectory','Startup') {
        $folder=[Environment]::GetFolderPath($location)
        if (!$folder) {continue}
        foreach ($name in @('jinc桌面.lnk', 'FengJin桌面.lnk', 'Vitro.lnk', 'Vitro.Core.lnk')) {
            $shortcut=Join-Path $folder $name
            if ((Test-Path -LiteralPath $shortcut -PathType Leaf) -and !([IO.File]::GetAttributes($shortcut) -band [IO.FileAttributes]::ReparsePoint)) {
                $link=$shell.CreateShortcut($shortcut)
                if (!$link.Arguments -and $link.TargetPath -in $owned) {Remove-Item -LiteralPath $shortcut -Force}
            }
        }
    }
    foreach ($registration in 'HKCU:\Software\jinc桌面','HKCU:\Software\FengJin桌面') {
        if ((Get-ItemProperty -LiteralPath $registration -ErrorAction SilentlyContinue).InstallDir -eq $installRoot) {
            Remove-ItemProperty -LiteralPath $registration -Name InstallDir
        }
    }
    foreach ($brand in @('Jinc','FengJin')) {
    $taskName = "$brand Startup-" + [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # Avoid the CIM provider scanning all registered tasks.
    try {
        $scheduler=New-Object -ComObject Schedule.Service
        $scheduler.Connect()
        $folder=$scheduler.GetFolder('\')
        $actions=$folder.GetTask($taskName).Definition.Actions
        if($actions.Count -eq 1){
            $action=$actions.Item(1)
            if($action.Type -eq 0 -and !$action.Arguments -and $action.Path -and $action.Path.Trim('"') -in $owned){
                $folder.DeleteTask($taskName,0)
            }
        }
    } catch {
        if($_.Exception.HResult -ne -2147024894){Write-UninstallStep 'Task unavailable'}
    }
    $fenceVerbKey = "HKCU:\Software\Classes\DesktopBackground\Shell\${brand}NewFence"
    $fenceVerb = (Get-ItemProperty -LiteralPath "$fenceVerbKey\command" -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
    if ($fenceVerb -and $fenceVerb -eq ('"' + $coreExe + '" --new-fence')) {
        $verbNode=Get-Item -LiteralPath $fenceVerbKey
        $cmdNode=Get-Item -LiteralPath "$fenceVerbKey\command"
        if ($verbNode.SubKeyCount -eq 1 -and $cmdNode.SubKeyCount -eq 0 -and $cmdNode.ValueCount -eq 1 -and
            !@($verbNode.GetValueNames() | Where-Object {$_ -notin 'Icon','MUIVerb'}).Count -and
            $verbNode.GetValue('Icon') -ieq ($coreExe+',0')) {
            Remove-Item -LiteralPath "$fenceVerbKey\command" -Force
            Remove-Item -LiteralPath $fenceVerbKey -Force
        }
    }
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $startup = (Get-ItemProperty -LiteralPath $runKey -Name $brand -ErrorAction SilentlyContinue).$brand
    if ($startup -eq ('"' + $coreExe + '"') -or $startup -eq ('"' + (Join-Path $installRoot 'Vitro.Core.exe') + '"')) {
        Remove-ItemProperty -LiteralPath $runKey -Name $brand
    }

    }
    } catch {Write-UninstallStep ('Shell integration warning: '+$_.Exception.Message)}
    if($deleteRequested){
        Write-UninstallStep 'Reviewing personal data'
        if($ownsSharedInstall -and $hasManifest){Invoke-DataChoice $installRoot}
        else {[void][JincUninstallNative]::MessageBox([IntPtr]::Zero,'无法确认安装归属，已保留个人数据。','jinc桌面',0x50030)}
    }
    Write-UninstallStep 'Removing verified files'
    # An older Inno uninstall log cannot know filenames introduced by later updates.
    # Delete only manifest-verified owned files so an updated Jinc.exe is not left behind.
    # Leave the running script and Inno's own files to Inno.
    $folders=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in $filesToDelete) {
        if ($IntegrationOnly -and $file -ieq $PSCommandPath) {continue}
        Assert-PlainPath $file
        Remove-PackageFile $file
        for($dir=[IO.Path]::GetDirectoryName($file);$dir -and $dir -ine $installRoot;$dir=[IO.Path]::GetDirectoryName($dir)){
            if(!$dir.StartsWith($installRoot+'\',[StringComparison]::OrdinalIgnoreCase)){break}
            [void]$folders.Add($dir)
        }
    }
    foreach($dir in ($folders | Sort-Object Length -Descending)){
        try {Assert-PlainPath $dir;[IO.Directory]::Delete($dir,$false)} catch {}
    }
    if ($IntegrationOnly) {return}
    if (![string]::IsNullOrWhiteSpace($normalizedRegistered) -and
        [string]::Equals($normalizedRegistered, $installRoot, [StringComparison]::OrdinalIgnoreCase)) {
        if($appKey -like '*\FengJinDesktop_is1' -or $appKey -like '*\JincDesktop_is1'){
            Remove-Item -LiteralPath $appKey -Force
        }
    }
    # Leave any files the user added to the application folder.
    # An app some process started there may still be in it: the empty folder then stays.
    if (!(Get-ChildItem -LiteralPath $installRoot -Force | Select-Object -First 1)) {
        try { [IO.Directory]::Delete($installRoot,$false) } catch { }
    }
}
catch {
    Write-UninstallStep $_.Exception.Message
    $failed = $true
    if ($Quiet) {
        if($interactiveRemoval -and [Environment]::UserInteractive){
            [void][JincUninstallNative]::MessageBox([IntPtr]::Zero,($_.Exception.Message+[Environment]::NewLine+$traceFile),'jinc桌面 · 卸载暂停',0x50010)
        }
        [Console]::Error.WriteLine($_.Exception.Message)
    } else {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'jinc桌面', 'OK', 'Error')
    }
}
finally {
    if(!$failed){Write-UninstallStep 'Complete'}
    if ($installMutexAcquired) { try { $installMutex.ReleaseMutex() } catch { } }
    if ($installMutex) { $installMutex.Dispose() }
}
if ($failed) { exit 1 }
