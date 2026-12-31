# Launched only after the user chooses to restart. Runs outside the install folder.
param(
    [Parameter(Mandatory)][string]$InstallDirectory,
    [Parameter(Mandatory)][string]$PackageDirectory,
    [Parameter(Mandatory)][string]$StatePath,
    [Parameter(Mandatory)][int]$WaitForProcessId,
    [ValidateSet('0', '1')][string]$StartCore = '1',
    [ValidateRange(1, 60)][int]$StartupTimeoutSeconds = 20,
    [string]$NewDataRoot = '',
    [string]$LegacyManifestPath = ''
)
$ErrorActionPreference = 'Stop'

# Keep progress out of the PowerShell object pipeline and the result file.
function Send-JincProgress([int]$Start,[int]$Span=0,[int]$Done=0,[int]$Total=1) {
    if ($env:JINC_INSTALL_PROGRESS -ne '1') { return }
    $percent = $Start + [int][Math]::Floor($Span * $Done / [Math]::Max(1,$Total))
    if ($script:lastJincProgress -ne $percent) {
        $script:lastJincProgress = $percent
        try { [Console]::Out.WriteLine("JINC_PROGRESS:$percent") } catch { }
    }
}
$install = [IO.Path]::GetFullPath($InstallDirectory).TrimEnd('\')
$package = [IO.Path]::GetFullPath($PackageDirectory).TrimEnd('\')
$StatePath = [IO.Path]::GetFullPath($StatePath)
$cache = Split-Path -Parent $StatePath
$parent = Split-Path -Parent $install
$name = Split-Path -Leaf $install
$suffix = [Guid]::NewGuid().ToString('N')
$incoming = Join-Path $parent "$name.update-$suffix"
$backup = Join-Path $parent "$name.previous-$suffix"
$result = Join-Path $cache 'result.json'
$transition = Join-Path $install '.jinc-transition'
$coreStopped = $false
$backupStarted = $false
$incomingStarted = $false
$confirmed = $false
$restored = $false
$installMutex = $null
$installMutexAcquired = $false
$cacheResultMutex = $null
$cacheResultMutexAcquired = $false
$started = New-Object 'System.Collections.Generic.List[System.Diagnostics.Process]'
# Never the install folder: what starts there would hold it, and the next update could not replace it.
$workingDirectory = [Environment]::GetFolderPath('UserProfile')

function Assert-TemporaryPath([string]$Path) {
    $absolute = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ((Split-Path -Parent $absolute) -ne $parent -or
        ((Split-Path -Leaf $absolute) -ne "$name.update-$suffix" -and
         (Split-Path -Leaf $absolute) -ne "$name.previous-$suffix")) { throw '更新临时目录无效。' }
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

# The legacy profile is the rollback copy. Never merge two independent profiles.
function Copy-JincProfileTree([string]$From, [string]$To) {
    [void][IO.Directory]::CreateDirectory($To)
    foreach ($item in Get-ChildItem -LiteralPath $From -Force -ErrorAction Stop) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Profile link requires manual review: $($item.Name)"
        }
        $dest = Join-Path $To $item.Name
        if ($item.PSIsContainer) {
            Copy-JincProfileTree $item.FullName $dest
        } else {
            [IO.File]::Copy($item.FullName, $dest, $false)
            if ((Get-FileSha256 $item.FullName) -ne (Get-FileSha256 $dest)) {
                throw "Profile verification failed: $($item.Name)"
            }
        }
    }
}

function Get-ActiveJincStorage {
    return [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Jinc\Storage','DataRoot',$null)
}

function Save-JincPreferences([string]$Root) {
    if ($Root) {
        $src=Join-Path $Root 'Profile'
        if (![IO.File]::Exists("$Root\.jinc-storage-v1") -or ![IO.Directory]::Exists($src)) {throw '原数据目录不可用，请连接数据盘后重试。'}
        $dest=Join-Path $Root 'Backups'
    } else {
        $src=Join-Path $env:LOCALAPPDATA 'Jinc'
        $dest=Join-Path $src 'Backups'
    }
    if (![IO.Directory]::Exists($src)) {return}
    foreach ($path in $src,$dest) {
        for ($d=[IO.DirectoryInfo]::new($path);$d;$d=$d.Parent) {
            if ($d.Exists -and ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw "数据路径包含链接：$d"}
        }
    }
    $items=@{}
    foreach ($file in 'settings.json','widgets.json','fences.json','launchpad.json','start.json') {
        $path=Join-Path $src $file
        if (![IO.File]::Exists($path)) {continue}
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw "配置包含链接：$file"}
        $items[$file]=Get-FileSha256 $path
    }
    if (!$items.Count) {return}
    $digest=Get-StringSha256Prefix (($items.Keys | Sort-Object | ForEach-Object {"$_=$($items[$_])"}) -join ';')
    $snapshot=Join-Path $dest "Profile-$digest"
    if (![IO.Directory]::Exists($snapshot)) {
        $tmp=Join-Path $dest "Profile-$suffix.tmp"
        [void][IO.Directory]::CreateDirectory($tmp)
        foreach ($file in $items.Keys) {
            [IO.File]::Copy("$src\$file","$tmp\$file")
            if ((Get-FileSha256 "$tmp\$file") -ne $items[$file]) {throw "配置备份失败：$file"}
        }
        [IO.Directory]::Move($tmp,$snapshot)
    }
    if ([IO.File]::GetAttributes($snapshot) -band [IO.FileAttributes]::ReparsePoint) {throw '备份目录包含链接。'}
    foreach ($file in $items.Keys) {
        if (([IO.File]::GetAttributes("$snapshot\$file") -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileSha256 "$snapshot\$file") -ne $items[$file]) {throw "已有备份损坏：$file"}
    }
}

function Write-JincTransition([string]$prior) {
    Add-Type -AssemblyName System.Security
    $entries=@{}
    foreach ($rel in $toBackup) {
        $entries[$rel]=@{path=$rel;before=(Get-FileSha256 "$install\$rel");after=''}
    }
    foreach ($rel in $incomingFiles) {
        if (!$entries.ContainsKey($rel)) {$entries[$rel]=@{path=$rel;before='';after=''}}
        $entries[$rel].after=Get-FileSha256 "$incoming\$rel"
        if ($entries[$rel].after -ne (Get-FileSha256 "$package\$rel")) {throw "暂存文件校验失败：$rel"}
    }
    $script:movePlan=$entries
    $plan=@{version=1;id=$suffix;files=@($entries.Values);prior=$prior;next=$NewDataRoot;recovering=$recovering}
    $raw=[Text.Encoding]::UTF8.GetBytes(($plan|ConvertTo-Json -Depth 5 -Compress))
    $bytes=[Security.Cryptography.ProtectedData]::Protect($raw,[Text.Encoding]::UTF8.GetBytes($install.ToUpperInvariant()),'CurrentUser')
    $tmp="$incoming\.jinc-transition"
    $out=[IO.File]::Open($tmp,'CreateNew','Write','None')
    try {$out.Write($bytes,0,$bytes.Length);$out.Flush($true)} finally {$out.Dispose()}
    [IO.File]::Move($tmp,$transition)
}

function Initialize-JincProfile([string]$Base) {
    $source = Join-Path $Base 'FengJin'
    $target = Join-Path $Base 'Jinc'
    if (!(Test-Path -LiteralPath $source -PathType Container)) { return }
    if ((Get-Item -LiteralPath $source -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked legacy profile' }
    if (!(Test-Path -LiteralPath "$source\settings.json") -and !(Test-Path -LiteralPath "$source\widgets.json") -and
        !(@(Get-ChildItem -LiteralPath $source -Force | Where-Object Name -ne 'logs').Count)) { return }
    if (Test-Path -LiteralPath $target) {
        if ((Get-Item -LiteralPath $target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked target profile' }
        if (Test-Path -LiteralPath "$target\.migrated-from-fengjin" -PathType Leaf) { return }
        throw 'Both Jinc and FengJin profiles exist. No files were merged.'
    }
    $stage = Join-Path $Base ("Jinc.staging-" + $suffix)
    if (Test-Path -LiteralPath $stage) { throw 'Profile staging conflict' }
    Copy-JincProfileTree $source $stage
    [IO.File]::WriteAllText("$stage\.migrated-from-fengjin", $suffix)
    [IO.Directory]::Move($stage,$target)
    $script:migratedProfile = $target
}

function Undo-JincProfile {
    if ($script:migratedProfile -and
        [IO.File]::ReadAllText("$script:migratedProfile\.migrated-from-fengjin") -eq $suffix) {
        [IO.Directory]::Move($script:migratedProfile, "$script:migratedProfile.rollback-$suffix")
        $script:migratedProfile = $null
    }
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

function Read-PackageManifest([string]$RootDir, [string]$Label, [switch]$VerifyHashes) {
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
    $checked=0
    foreach ($entry in $entries) {
        $norm = Normalize-ManifestRelPath ([string]$entry.path) $RootDir
        if ($map.ContainsKey($norm)) { throw "${Label}的 package-manifest.json 包含重复路径：$norm" }
        $expected = [string]$entry.sha256
        Add-ExpectedHash $map $norm $expected
        if ($VerifyHashes) {
            $full = Join-Path $RootDir $norm
            if (!(Test-Path -LiteralPath $full -PathType Leaf)) { throw "${Label}缺少清单文件：$norm" }
            $actual = Get-FileSha256 $full
            $checked++
            Send-JincProgress 36 9 $checked $entries.Count
            if ($actual -cne $expected) { throw "${Label}文件校验失败：$norm" }
        }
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

function Remove-EmptyDirectoryIfEmpty([string]$DirPath) {
    if (!(Test-Path -LiteralPath $DirPath -PathType Container)) { return }
    if (Get-ChildItem -LiteralPath $DirPath -Force | Select-Object -First 1) { return }
    try {
        [IO.Directory]::Delete($DirPath, $false)
    } catch [UnauthorizedAccessException] {
        try {
            [IO.File]::SetAttributes($DirPath, ([IO.File]::GetAttributes($DirPath) -band (-bnot [IO.FileAttributes]::ReadOnly)))
            [IO.Directory]::Delete($DirPath, $false)
        } catch { }
    } catch { }
}

function Get-JincBlockers([string]$Path) {
    # Query only. Never shut down unrelated applications or Windows services.
    try {
        if (!('JincFileOwners' -as [type])) {
            Add-Type -ErrorAction Stop -TypeDefinition '
using System;
using System.Runtime.InteropServices;
public static class JincFileOwners {
    [StructLayout(LayoutKind.Sequential)]
    struct ProcessKey { public int pid; public System.Runtime.InteropServices.ComTypes.FILETIME start; }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct Owner {
        public ProcessKey key;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=256)] public string title;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=64)] public string service;
        public uint kind,status,session,restartable;
    }
    [DllImport("rstrtmgr.dll",CharSet=CharSet.Unicode)] static extern int RmStartSession(out uint h,uint flags,string key);
    [DllImport("rstrtmgr.dll",CharSet=CharSet.Unicode)] static extern int RmRegisterResources(uint h,uint count,string[] files,uint apps,IntPtr keys,uint n,IntPtr services);
    [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint h,out uint needed,ref uint count,[Out] Owner[] list,ref uint reason);
    [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint h);
    public static int[] Query(string path) {
        uint h;
        if(RmStartSession(out h,0,Guid.NewGuid().ToString("N"))!=0) return null;
        try {
            if(RmRegisterResources(h,1,new[]{path},0,IntPtr.Zero,0,IntPtr.Zero)!=0) return null;
            uint needed,reason=0,count=64;
            Owner[] owners=new Owner[count];
            if(RmGetList(h,out needed,ref count,owners,ref reason)!=0) return null;
            int[] ids=new int[count];
            for(int i=0;i<count;i++) ids[i]=owners[i].key.pid;
            return ids;
        } finally {RmEndSession(h);}
    }
}'
        }
        foreach ($ownerId in [JincFileOwners]::Query($Path)) {
            $owner=Get-Process -Id $ownerId -ErrorAction SilentlyContinue
            if ($owner) {"$($owner.ProcessName) (PID $ownerId)"}
        }
    } catch { }
}

function Move-SingleFile(
    [string]$Source,
    [string]$Destination,
    [switch]$BestEffort,
    [System.Collections.Generic.List[string]]$Errors = $null,
    [string]$ExpectedHash = ''
) {
    $destDir = [IO.Path]::GetDirectoryName($Destination)
    [void][IO.Directory]::CreateDirectory($destDir)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $limit=if ($BestEffort) {5000} elseif ([IO.Path]::GetExtension($Source) -eq '.exe') {20000} else {5000}
    $delay=100
    $expected=$ExpectedHash
    while ($true) {
        try {
            # Staging and backup are siblings on the same volume. Never overwrite
            # a file that appeared after validation, including during rollback.
            if ($delay -gt 100 -and $expected -and (Get-FileSha256 $Source) -ne $expected) {throw "等待期间文件已变化：$Source"}
            [IO.File]::Move($Source,$Destination)
            return
        } catch {
            $cause=$_.Exception.GetBaseException()
            $code=$cause.HResult -band 0xffff
            if ($code -in 5,32,33 -and $clock.ElapsedMilliseconds -lt $limit) {
                if (!$expected) {
                    try {$expected=Get-FileSha256 $Source} catch { }
                }
                Start-Sleep -Milliseconds $delay
                $delay=[Math]::Min(1000,2*$delay)
                continue
            }
            $owners=if ($code -in 5,32,33) {@(Get-JincBlockers $Source) -join '、'}
            $why=if ($owners) {"占用进程：$owners。请关闭对应程序后重试。"}
                elseif ($code -eq 5) {'访问被拒绝，请检查安装目录写入权限及安全软件拦截记录。'}
                elseif ($code -in 32,33) {'文件仍被占用，请稍后重试。'}
                else {$cause.Message}
            $message="无法移动 $Source 至 $Destination（错误码 $code，等待 $($clock.ElapsedMilliseconds) ms）。$why"
            if ($BestEffort) { if ($null -ne $Errors) { $Errors.Add($message) }; return }
            throw $message
        }
    }
}

# What settings wrote to its crash log since $Since (its exception's first line), for the message.
function Get-CrashCause([datetime]$Since) {
    try {
        $active=Get-ActiveJincStorage
        if (!$active) {$active=Join-Path $env:LOCALAPPDATA 'Jinc'}
        $log=Join-Path $active 'Logs\settings.log'
        if (!(Test-Path -LiteralPath $log) -or (Get-Item -LiteralPath $log).LastWriteTime -lt $Since) { return '' }
        $last = Get-Content -LiteralPath $log -Tail 60 -Encoding UTF8 |
            Where-Object { $_ -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} ' } | Select-Object -Last 1
        if (!$last) { return '' }
        $cause = $last.Substring(20).Trim()
        if ($cause.Length -gt 200) { $cause = $cause.Substring(0, 200) + '...' }
        return "：$cause"
    } catch { return '' }
}

# Smart App Control or an App Control (WDAC) policy refused a file: ERROR_SYSTEM_INTEGRITY_* 4550-4559 and
# 4580-4582. Windows PowerShell's Start-Process keeps only the system message, not the code, so compare that.
function Test-AppControlBlock([string]$Message) {
    foreach ($code in @(4550..4559) + @(4580..4582)) {
        $text = ([ComponentModel.Win32Exception]::new($code)).Message.Trim().TrimEnd('。', '.')
        if ($text -and $Message.Contains($text)) { return $true }
    }
    return $false
}

function Get-JincSettingsPath([string]$RootFolder) {
    foreach ($rel in @('Settings\Runtime\Jinc.Settings.exe','Settings\Jinc.Settings.exe','Settings\Vitro.Settings.exe')) {
        if (Test-Path -LiteralPath (Join-Path $RootFolder $rel) -PathType Leaf) { return $rel }
    }
    return 'Settings\Jinc.Settings.exe'
}

function Start-Verified([string]$Executable, [string]$Kind, [string]$Arguments) {
    $eventName = "Local\Personal.Jinc.Update.$Kind.$suffix"
    $ready = New-Object System.Threading.EventWaitHandle($false, [Threading.EventResetMode]::ManualReset, $eventName)
    try {
        $startedAt = (Get-Date).AddSeconds(-1)
        try {
            $process = Start-Process -FilePath $Executable -ArgumentList "$Arguments --ready-event $eventName" -WorkingDirectory $workingDirectory `
                -WindowStyle Hidden -PassThru
        } catch {
            if (!(Test-AppControlBlock $_.Exception.Message)) { throw }
            # The release is not code-signed; each version's new files have no reputation yet.
            throw ("Windows 应用程序控制阻止了新版 $Kind 运行，已保留旧版本。新版文件没有代码签名，可能被智能应用控制或单位的应用控制策略拦截：" +
                   "可在 Windows 安全中心 › 应用和浏览器控制 › 智能应用控制中查看；单位电脑请联系管理员放行 jinc桌面 所在目录。（$($_.Exception.Message.Trim())）")
        }
        if ($Kind -eq 'Settings' -and $Arguments -eq '--verify-layout') {
            # This probe checks WinUI, fonts and the core path without opening a window.
            try {
                if (!$process.WaitForExit([int]($StartupTimeoutSeconds * 1000))) {
                    if (!$process.HasExited) { $process.Kill(); $process.WaitForExit(5000) | Out-Null }
                    throw 'Settings validation timed out.'
                }
                if ($process.ExitCode -ne 0) { throw ("Settings validation failed (0x{0:X8})." -f $process.ExitCode) }
            } finally { $process.Dispose() }
            return
        }
        $started.Add($process)
        $until = [DateTime]::UtcNow.AddSeconds($StartupTimeoutSeconds)
        do {
            if ($process.HasExited) {
                $cause = if ($Kind -eq 'Settings') { Get-CrashCause $startedAt } else { '' }
                throw ("$Kind 启动失败（退出码 0x{0:X8}）{1}。" -f $process.ExitCode, $cause)
            }
            if ($ready.WaitOne(100)) {
                if ($process.HasExited) { throw "$Kind 在就绪后退出。" }
                return
            }
        } while ([DateTime]::UtcNow -lt $until)
        throw "$Kind 未确认启动就绪，已保留旧版本。"
    } finally { $ready.Dispose() }
}

# Use the manifest's installed generation when both names exist.
function Resolve-CoreExecutable([string]$Directory) {
    foreach ($file in @('Jinc.exe', 'Vitro.exe')) {
        $candidate = Join-Path $Directory $file
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return (Join-Path $Directory 'Jinc.exe')
}

function Get-InstallProcesses {
    $prefix = $install + '\'
    $byId = @{}
    $names=@('Jinc','Vitro','Jinc.Settings','Vitro.Settings','octans-cli','Jinc.Battery','Jinc.AirOutput')
    foreach ($process in @(Get-Process -Name $names -ErrorAction SilentlyContinue)) {
        try {
            if ($process.Id -ne $PID -and $process.ProcessName -in @('Jinc','Vitro', 'Jinc.Settings','Vitro.Settings','octans-cli','Jinc.Battery','Jinc.AirOutput') -and $process.Path -and
                $process.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                $byId[$process.Id] = [pscustomobject]@{ Process = $process; Path = $process.Path }
            }
        } catch { }
    }
    try {
        $filter=($names | ForEach-Object {"Name='$($_).exe'"}) -join ' OR '
        foreach ($cim in @(Get-CimInstance -ClassName Win32_Process -Filter $filter -Property ProcessId,Name,ExecutablePath -ErrorAction Stop)) {
            $procId = [int]$cim.ProcessId
            if ($procId -ne $PID -and $cim.Name -in @('Jinc.exe','Vitro.exe', 'Vitro.Settings.exe', 'Jinc.Settings.exe','octans-cli.exe','Jinc.Battery.exe','Jinc.AirOutput.exe') -and $cim.ExecutablePath -and
                $cim.ExecutablePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and !$byId.ContainsKey($procId)) {
                $process = Get-Process -Id $procId -ErrorAction SilentlyContinue
                if ($process) { $byId[$procId] = [pscustomobject]@{ Process = $process; Path = $cim.ExecutablePath } }
            }
        }
    } catch { }
    return @($byId.Values)
}

function Stop-InstallProcesses([int]$WaitMilliseconds, [System.Diagnostics.Process[]]$Tracked = @()) {
    for ($pass = 1; $pass -le 2; $pass++) {
        $byId = @{}
        $discovered = @(Get-InstallProcesses | ForEach-Object { $_.Process })
        try {
            foreach ($process in @($Tracked) + $discovered) {
                try {
                    if ($process -and $process.Id -ne $PID -and !$process.HasExited -and !$byId.ContainsKey($process.Id)) { $byId[$process.Id] = $process }
                } catch { }
            }
            $processes = @($byId.Values)
            if ($processes.Count -eq 0) { return }
            if ($pass -eq 1 -and $WaitMilliseconds -gt 0) {
                $until = [DateTime]::UtcNow.AddMilliseconds($WaitMilliseconds)
                while ([DateTime]::UtcNow -lt $until) {
                    $alive = $false; foreach ($process in $processes) { try { if (!$process.HasExited) { $alive = $true; break } } catch { } }
                    if (!$alive) { break }; Start-Sleep -Milliseconds 100
                }
            }
            foreach ($process in $processes) {
                try { if (!$process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue; [void]$process.WaitForExit(3000) } } catch { }
            }
        } finally {
            foreach ($found in $discovered) { $found.Dispose() }
        }
    }
}

function Remove-ConfirmedTempDirectories {
    $cleanup = New-Object 'System.Collections.Generic.List[string]'
    if ($script:incoming) { $cleanup.Add($script:incoming) }
    $backupEmpty = !$script:backup -or !(Test-Path -LiteralPath $script:backup) -or
        (@(Get-ChildItem -LiteralPath $script:backup -Recurse -File -Force -ErrorAction SilentlyContinue).Count -eq 0)
    if ($script:backup -and ($script:confirmed -or $backupEmpty)) { $cleanup.Add($script:backup) }
    foreach ($temporary in $cleanup) {
        Assert-TemporaryPath $temporary
        if (Test-Path -LiteralPath $temporary) {
            try { Remove-Item -LiteralPath $temporary -Recurse -Force } catch { Write-Warning $_.Exception.Message }
        }
    }
}

function Remove-PackageWorkDirectory {
    $work = $script:package
    while ($work.StartsWith($script:cache + '\', [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Parent $work) -ne $script:cache) {
        $work = Split-Path -Parent $work
    }
    $absoluteWork = [IO.Path]::GetFullPath($work)
    if ((Split-Path -Parent $absoluteWork) -eq $script:cache -and (Split-Path -Leaf $absoluteWork) -match '^package-(background|[0-9a-f]{32})$') {
        if (Test-Path -LiteralPath $absoluteWork) {
            try { Remove-Item -LiteralPath $absoluteWork -Recurse -Force } catch { Write-Warning $_.Exception.Message }
        }
    }
    $script:packageCleaned = $true
}

function Release-UpdateMutexes {
    if ($script:installMutexAcquired -and $script:installMutex) {
        try { $script:installMutex.ReleaseMutex() } catch { }
    }
    $script:installMutexAcquired = $false
    if ($script:installMutex) { $script:installMutex.Dispose(); $script:installMutex = $null }
    if ($script:cacheResultMutexAcquired -and $script:cacheResultMutex) {
        try { $script:cacheResultMutex.ReleaseMutex() } catch { }
    }
    $script:cacheResultMutexAcquired = $false
    if ($script:cacheResultMutex) { $script:cacheResultMutex.Dispose(); $script:cacheResultMutex = $null }
}

function Write-Result([string]$ErrorText) {
    $temporary = "$result.$PID.$([Guid]::NewGuid().ToString('N')).tmp"
    @{ error = $ErrorText } | ConvertTo-Json | Set-Content -LiteralPath $temporary -Encoding UTF8
    Move-Item -LiteralPath $temporary -Destination $result -Force
}

$script:packageCleaned = $false
try {
    if (!$parent -or !$name -or $install -eq [IO.Path]::GetPathRoot($install).TrimEnd('\') -or
        !$package.StartsWith($cache + '\', [StringComparison]::OrdinalIgnoreCase)) { throw '更新目录无效。' }
    Assert-TemporaryPath $incoming
    Assert-TemporaryPath $backup
    $cacheHash = Get-StringSha256Prefix ($cache.ToUpperInvariant())
    $cacheResultMutex = New-Object System.Threading.Mutex($false, "Local\Personal.Jinc.Update.Result.$cacheHash")
    try {
        $cacheResultMutexAcquired = $cacheResultMutex.WaitOne(10000)
    } catch [System.Threading.AbandonedMutexException] {
        $cacheResultMutexAcquired = $true
    }
    if (!$cacheResultMutexAcquired) { throw '另一个安装包正在使用更新临时目录。请等待完成后仅运行一个安装包。' }
    $installHash = Get-StringSha256Prefix ($install.ToUpperInvariant())
    $installMutex = New-Object System.Threading.Mutex($false, "Local\Personal.Jinc.Update.Install.$installHash")
    try {
        $installMutexAcquired = $installMutex.WaitOne(10000)
    } catch [System.Threading.AbandonedMutexException] {
        $installMutexAcquired = $true
    }
    if (!$installMutexAcquired) { throw '安装目录仍在使用中。请关闭之前的卸载和安装窗口。如果已卡住，请重启电脑后直接运行本安装包，选择原位修复。' }
    if (Test-Path -LiteralPath $transition) {throw '上次更新未完成，请运行完整安装包恢复。'}
    foreach ($root in @($install, $package)) {
        if (!(Test-Path -LiteralPath (Resolve-CoreExecutable $root)) -or
            !(Test-Path -LiteralPath (Join-Path $root (Get-JincSettingsPath $root)) -PathType Leaf)) { throw '找不到完整的 jinc桌面 程序文件。' }
    }
    Send-JincProgress 36
    $newFiles = Read-PackageManifest $package '新安装包' -VerifyHashes
    Send-JincProgress 46
    $oldManifestPath = Join-Path $install 'package-manifest.json'
    $hasOldManifest = Test-Path -LiteralPath $oldManifestPath -PathType Leaf
    if ($hasOldManifest) {
        $ownedHashes = Read-PackageManifest $install '当前安装目录'
        # The original Inno installer copied these files outside the package manifest.
        # Accept only the exact legacy bytes. Locally edited files remain protected.
        $oldNotices = @{
            'user-agreement.txt' = '05f0251a0b9357c42eba2287aed50d0091030839f533037b920a85d2cec170bc'
            'user-agreement.en.txt' = '6f4f2c3324f0765d89e512be2dfcf0328b3260d604ab7bbf79852fcd669552d9'
            'privacy-policy.txt' = 'c22da1da66a884d5594660b160afdbe4464f6bc1ab3b2bbeb6beca63db9c334c'
            'privacy-policy.en.txt' = 'd3b70e3adb1ec740d29623fce283fc3e80db1068ca794528bb2bb76d1fefbf02'
        }
        foreach ($notice in $oldNotices.Keys) {
            if (!$ownedHashes.ContainsKey($notice) -and $newFiles.ContainsKey($notice)) {
                Add-ExpectedHash $ownedHashes $notice $oldNotices[$notice]
            }
        }
    } else {
        $catalogCandidates = @((Join-Path $package 'Settings\legacy-manifests.json'), (Join-Path $PSScriptRoot 'legacy-manifests.json'))
        $ownedHashes = Resolve-LegacyHashCatalog $LegacyManifestPath $catalogCandidates $install
    }
    $toBackup = New-Object 'System.Collections.Generic.List[string]'
    $toBackupSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $unchanged = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $retired = New-Object 'System.Collections.Generic.List[string]'
    $conflicts = New-Object 'System.Collections.Generic.List[string]'
    $existingFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in @(Get-ChildItem -LiteralPath $install -Recurse -File -Force)) {
        $rel = $file.FullName.Substring($install.Length + 1).Replace('/', '\')
        [void]$existingFiles.Add($rel)
        if ($rel -ieq 'development.txt') { continue }
        if ($hasOldManifest -and $rel -ieq 'package-manifest.json') {
            $toBackup.Add($rel); [void]$toBackupSet.Add($rel)
            continue
        }
        # Retain the prior battery helper, corresponding sources and notices on upgrade.
        if ($rel -in @('JincBattery\Jinc.Battery.exe','JincBattery\LICENSE','JincBattery\README.md','JincBattery\TRADEMARK.md','JincBattery\Jinc.Battery-source.zip') -and !$newFiles.ContainsKey($rel)) { continue }
        $ownership = Get-PackageFileOwnership $rel $file.FullName $ownedHashes
        if ($ownership -eq 'Owned') {
            # Both manifests and the installed bytes have already been checked.
            if ($newFiles.ContainsKey($rel) -and $newFiles[$rel].SetEquals($ownedHashes[$rel])) {
                [void]$unchanged.Add($rel)
                continue
            }
            $toBackup.Add($rel); [void]$toBackupSet.Add($rel)
            if (!$newFiles.ContainsKey($rel)) { $retired.Add($rel) }
        } elseif ($ownership -eq 'Modified') {
            $conflicts.Add("$rel (已修改的官方文件)")
        } elseif ($newFiles.ContainsKey($rel)) {
            $conflicts.Add("$rel (未声明归属的同名文件)")
        }
    }
    foreach ($rel in $newFiles.Keys) {
        $parts = $rel.Split('\')
        for ($i = 0; $i -lt $parts.Length - 1; $i++) {
            $anc = ($parts[0..$i]) -join '\'
            if ($existingFiles.Contains($anc) -and !$toBackupSet.Contains($anc)) {
                $conflicts.Add("$rel (与已有文件 $anc 冲突)")
                break
            }
        }
        $targetPath = Join-Path $install $rel
        if (Test-Path -LiteralPath $targetPath -PathType Container) {
            $keptInside = @(Get-ChildItem -LiteralPath $targetPath -Recurse -File -Force | Where-Object {
                $subRel = $_.FullName.Substring($install.Length + 1).Replace('/', '\')
                $subRel -ieq 'development.txt' -or !$toBackupSet.Contains($subRel)
            })
            if ($keptInside.Count -gt 0) { $conflicts.Add("$rel (与已有非空目录冲突)") }
        }
    }
    if ($conflicts.Count -gt 0) {
        throw ("检测到文件冲突，已取消更新并保留原文件：" + (($conflicts | Select-Object -Unique) -join '、'))
    }
    Send-JincProgress 52
    # Copy only verified manifest files before stopping the app; disk/access failures leave the old app running.
    New-Item -ItemType Directory -Path $incoming | Out-Null
    $incomingFiles = New-Object 'System.Collections.Generic.List[string]'
    foreach ($rel in @($newFiles.Keys) + @('package-manifest.json')) {
        if ($unchanged.Contains($rel)) { continue }
        $src = Join-Path $package $rel
        $dst = Join-Path $incoming $rel
        $dstDir = Split-Path -Parent $dst
        if ($dstDir -and !(Test-Path -LiteralPath $dstDir -PathType Container)) {
            New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        $incomingFiles.Add($rel)
        Send-JincProgress 52 12 $incomingFiles.Count ($newFiles.Count+1-$unchanged.Count)
    }
    Send-JincProgress 65
    $settingsProcess = if ($WaitForProcessId -gt 0) { Get-Process -Id $WaitForProcessId -ErrorAction SilentlyContinue }
    if ($settingsProcess -and !$settingsProcess.WaitForExit(30000)) { throw '设置中心尚未退出，更新未安装。' }
    $priorRoot=Get-ActiveJincStorage
    $recovering=$false
    if ($env:JINC_SETUP_RECOVER_MODE -and $NewDataRoot) {
        . (Join-Path $PSScriptRoot 'Storage.ps1')
        $recovering=[bool](Get-JincRecoveryMode $priorRoot $NewDataRoot $install)
    }
    if (!$recovering -and $priorRoot -and (![IO.File]::Exists("$priorRoot\.jinc-storage-v1") -or ![IO.Directory]::Exists("$priorRoot\Profile"))) {
        throw "原数据位置不可用：$priorRoot。请接回数据盘或重新运行二合一安装包选择数据位置。"
    }
    $coreExe = Resolve-CoreExecutable $install
    $coreRunning = @(Get-InstallProcesses | Where-Object { $_.Path -and [string]::Equals($_.Path, $coreExe, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { $_.Process.Id; $_.Process.Dispose() })
    if ($coreRunning.Count -gt 0) {
        $quit = Start-Process -FilePath $coreExe -ArgumentList '--exit' -WorkingDirectory $workingDirectory -WindowStyle Hidden -PassThru
        try {
            if (!$quit.WaitForExit(15000) -or $quit.ExitCode -ne 0) { throw 'jinc桌面 尚未正常退出，更新未安装。' }
        } finally { $quit.Dispose() }
        $coreStopped = $true
    }
    # Let each per-component agent reap its own job before the legacy process sweep.
    foreach ($entry in @(Get-InstallProcesses)) {
        $signal=$null
        try {
            if([Threading.EventWaitHandle]::TryOpenExisting(('Local\Jinc.Host.Stop.'+$entry.Process.Id),[ref]$signal)){
                [void]$signal.Set()
                if(!$entry.Process.WaitForExit(12000)){throw '本地组件停止超时，终止更新。'}
            }
        } finally {if($signal){$signal.Dispose()}; $entry.Process.Dispose()}
    }
    Stop-InstallProcesses -WaitMilliseconds 5000
    $remaining=@(Get-InstallProcesses)
    if ($remaining.Count) {
        $names=($remaining | ForEach-Object {"$($_.Process.ProcessName) (PID $($_.Process.Id))"}) -join '、'
        throw "安装目录中的程序尚未退出：$names。原文件未改动。"
    }
    $coreIndex=$toBackup.IndexOf([IO.Path]::GetFileName($coreExe))
    if ($coreIndex -gt 0) {
        $first=$toBackup[$coreIndex]
        $toBackup.RemoveAt($coreIndex)
        $toBackup.Insert(0,$first)
    }
    Assert-TemporaryPath $backup
    Assert-TemporaryPath $incoming
    Send-JincProgress 68
    if ((Get-ActiveJincStorage) -ne $priorRoot) {throw "个人数据位置已改变，请重新安装。"}
    # An unmigrated FengJin tree remains intact as the recovery source.
    # Delay its extra snapshot until the selected destination exists.
    if (!$recovering -and (!$NewDataRoot -or $priorRoot)) {Save-JincPreferences $priorRoot}
    Write-JincTransition $priorRoot
    $backupStarted = $true
    New-Item -ItemType Directory -Path $backup | Out-Null
    $backedUp = New-Object 'System.Collections.Generic.List[string]'
    foreach ($rel in $toBackup) {
        Move-SingleFile (Join-Path $install $rel) (Join-Path $backup $rel) -ExpectedHash $script:movePlan[$rel].before
        $backedUp.Add($rel)
        Send-JincProgress 68 9 $backedUp.Count $toBackup.Count
    }
    Send-JincProgress 78
    $incomingStarted = $true
    $placed = New-Object 'System.Collections.Generic.List[string]'
    $createdDirs = New-Object 'System.Collections.Generic.List[string]'
    foreach ($rel in $incomingFiles) {
        $target = Join-Path $install $rel
        if (Test-Path -LiteralPath $target -PathType Container) {
            foreach ($sub in @(Get-ChildItem -LiteralPath $target -Recurse -Directory -Force | Sort-Object { $_.FullName.Length } -Descending)) {
                Remove-EmptyDirectoryIfEmpty $sub.FullName
            }
            Remove-EmptyDirectoryIfEmpty $target
        }
        $parentRel = Split-Path -Parent $rel
        if ($parentRel) {
            $curRel = ''
            foreach ($seg in $parentRel.Split('\')) {
                $curRel = if ($curRel) { "$curRel\$seg" } else { $seg }
                $curFull = Join-Path $install $curRel
                if (!(Test-Path -LiteralPath $curFull -PathType Container)) {
                    New-Item -ItemType Directory -Path $curFull -Force | Out-Null
                    $createdDirs.Add($curRel)
                }
            }
        }
        Move-SingleFile (Join-Path $incoming $rel) $target -ExpectedHash $script:movePlan[$rel].after
        $placed.Add($rel)
        Send-JincProgress 78 11 $placed.Count $incomingFiles.Count
    }
    Send-JincProgress 90
    if ($NewDataRoot) {
        . (Join-Path $PSScriptRoot 'Storage.ps1')
        Initialize-JincStorage $NewDataRoot $install $env:LOCALAPPDATA
    } elseif (!(Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Jinc\Storage' -Name DataRoot -ErrorAction SilentlyContinue)) {
        Initialize-JincProfile $env:LOCALAPPDATA
    }
    if ($NewDataRoot -and $NewDataRoot -ne $priorRoot) {Save-JincPreferences $NewDataRoot}
    elseif (!$priorRoot -and $script:migratedProfile) {Save-JincPreferences ''}
    if ($env:JINC_SETUP_COMPACT -eq '1' -and (Test-Path -LiteralPath "$package\Settings\Maintenance\CompactRuntime.ps1" -PathType Leaf)) {
        Send-JincProgress 91
        & "$package\Settings\Maintenance\CompactRuntime.ps1" -ProgramFolder $install
        Remove-Item Env:JINC_SETUP_COMPACT -ErrorAction SilentlyContinue
    }
    Send-JincProgress 92
    $env:JINC_SETUP_RECOVER_MODE=$null
    $env:JINC_SETUP_RECOVER_FROM=$null
    if ($StartCore -eq '1') { Start-Verified (Resolve-CoreExecutable $install) 'Core' '' }
    $settingsArguments = if (Test-Path -LiteralPath (Join-Path $install 'Settings\Maintenance\Storage.ps1') -PathType Leaf) {
        '--verify-layout'
    } elseif ($StartCore -eq '1') { '--page about --require-core-ready' } else { '--page about' }
    Send-JincProgress 95
    Start-Verified (Join-Path $install (Get-JincSettingsPath $package)) 'Settings' $settingsArguments
    foreach ($process in $started) {
        if ($process.HasExited) { throw '新版程序在启动确认期间退出。' }
    }
    # With the core intentionally off, only settings is launched and verified.
    [IO.File]::Delete($transition)
    $confirmed = $true
    Send-JincProgress 97
    foreach ($rel in $retired) {
        $dirRel = Split-Path -Parent $rel
        while ($dirRel) {
            Remove-EmptyDirectoryIfEmpty (Join-Path $install $dirRel)
            $dirRel = Split-Path -Parent $dirRel
        }
    }
    Remove-ConfirmedTempDirectories
    if (Test-Path -LiteralPath $StatePath -PathType Leaf) { Remove-Item -LiteralPath $StatePath -Force }
    Write-Result ''
    Remove-PackageWorkDirectory
    Release-UpdateMutexes
} catch {
    $failure = $_.Exception.Message
    if ($backupStarted -and !$confirmed) {
        Send-JincProgress -1
        $rollbackErrors = New-Object 'System.Collections.Generic.List[string]'
        if ($incomingStarted) {
            try {
                $newCore = Resolve-CoreExecutable $install
                if ($StartCore -eq '1' -and (Test-Path -LiteralPath $newCore)) {
                    $quit = Start-Process -FilePath $newCore -ArgumentList '--exit' -WorkingDirectory $workingDirectory -WindowStyle Hidden -PassThru
                    try { [void]$quit.WaitForExit(8000) } finally { $quit.Dispose() }
                }
            } catch { }
            try { Stop-InstallProcesses -WaitMilliseconds 3000 -Tracked @($started) } catch { }
            if ($NewDataRoot -and $script:nextDataRoot) {
                try { Undo-JincStorage } catch { $rollbackErrors.Add($_.Exception.Message) }
            }
            try { Undo-JincProfile } catch { $rollbackErrors.Add($_.Exception.Message) }
            try {
                Assert-TemporaryPath $incoming
                foreach ($rel in $placed) {
                    $src = Join-Path $install $rel
                    if ([IO.File]::Exists($src)) {
                        Move-SingleFile $src (Join-Path $incoming $rel) -BestEffort -Errors $rollbackErrors
                    }
                }
                for ($i = $createdDirs.Count - 1; $i -ge 0; $i--) {
                    Remove-EmptyDirectoryIfEmpty (Join-Path $install $createdDirs[$i])
                }
            } catch { $rollbackErrors.Add($_.Exception.Message) }
        }
        try {
            Assert-TemporaryPath $backup
            foreach ($rel in $backedUp) {
                $src = Join-Path $backup $rel
                if ([IO.File]::Exists($src)) {
                    Move-SingleFile $src (Join-Path $install $rel) -BestEffort -Errors $rollbackErrors
                }
            }
        } catch { $rollbackErrors.Add($_.Exception.Message) }
        $remainingBackupFiles = if (Test-Path -LiteralPath $backup) {
            @(Get-ChildItem -LiteralPath $backup -Recurse -File -Force -ErrorAction SilentlyContinue)
        } else { @() }
        $restored = ($rollbackErrors.Count -eq 0 -and $remainingBackupFiles.Count -eq 0)
        if ($restored) {
            try {[IO.File]::Delete($transition)} catch {$rollbackErrors.Add($_.Exception.Message);$restored=$false}
        }
        if (!$restored) {
            $detail = (($rollbackErrors | Select-Object -Unique) -join ' ')
            if ($detail) { $failure += " 恢复旧包未完成：$detail" }
            $failure += "；恢复副本保留在 $backup，已跳过自动重启。"
        }
    }
    if ($cacheResultMutexAcquired) { Write-Result $failure }
} finally {
    # Never delete an unconfirmed recovery point, and never clean up directories unless this process holds the install mutex.
    if ($installMutexAcquired) {
        Remove-ConfirmedTempDirectories
    }
    if (!$recovering -and $installMutexAcquired -and !$confirmed -and (!$backupStarted -or $restored)) {
        $restoredCore = Resolve-CoreExecutable $install; $backupCore = Resolve-CoreExecutable $backup
        if ($coreStopped -and !@(Get-InstallProcesses | Where-Object { $_.Path -eq $restoredCore }).Count -and $StartCore -eq '1' -and (Test-Path -LiteralPath $restoredCore) -and !(Test-Path -LiteralPath $backupCore)) {
            try { Start-Process -FilePath $restoredCore -WorkingDirectory $workingDirectory -WindowStyle Hidden } catch { Write-Warning $_.Exception.Message }
        }
        $settingsRel = Get-JincSettingsPath $install
        $restoredSettings = Join-Path $install $settingsRel
        $backupSettings = Join-Path $backup $settingsRel
        $backupSettingsDll = [IO.Path]::ChangeExtension($backupSettings, '.dll')
        if ((Test-Path -LiteralPath $restoredSettings) -and !(Test-Path -LiteralPath $backupSettings) -and !(Test-Path -LiteralPath $backupSettingsDll)) {
            try { Start-Process -FilePath $restoredSettings -ArgumentList '--page about' -WorkingDirectory $workingDirectory -WindowStyle Hidden }
            catch { Write-Warning $_.Exception.Message }
        }
    }
    if ($confirmed -and !$script:packageCleaned -and $cacheResultMutexAcquired) { Remove-PackageWorkDirectory }
    foreach ($process in $started) { $process.Dispose() }
    Release-UpdateMutexes
}
