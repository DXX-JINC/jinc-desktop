param([string]$Destination, [string]$ProgramFolder)
# Per-user, versioned storage. Never merge independent profiles or delete the source.
function Get-JincRoot {
    return [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Jinc\Storage','DataRoot',$null)
}
function Set-JincRoot([string]$Root) {
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Jinc\Storage')
    try {
        if ($Root) { $key.SetValue('DataRoot',$Root,[Microsoft.Win32.RegistryValueKind]::String) }
        else { $key.DeleteValue('DataRoot',$false) }
    } finally { $key.Dispose() }
}
function Assert-JincLocalFolder([string]$Folder) {
    if ($Folder -notmatch '^[a-zA-Z]:\\' -or $Folder.Length -gt 180 -or $Folder.Substring(2) -match '[:*?"<>|]' -or $Folder -match '[. ](\\|$)') { throw '请选择本地磁盘上的有效目录。' }
    $drive=[IO.DriveInfo]::new($Folder.Substring(0,3))
    if ($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -notin 'NTFS','ReFS') { throw '个人数据需要使用支持权限保护的本地固定磁盘。' }
    for($dir=[IO.DirectoryInfo]::new($Folder); $dir; $dir=$dir.Parent) {
        if ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '请勿使用链接或挂载目录。' }
    }
}
function Assert-JincSeparate([string]$A,[string]$B) {
    $aPath=[IO.Path]::GetFullPath($A).TrimEnd('\')+'\'
    $bPath=[IO.Path]::GetFullPath($B).TrimEnd('\')+'\'
    if ($aPath.StartsWith($bPath,[StringComparison]::OrdinalIgnoreCase) -or $bPath.StartsWith($aPath,[StringComparison]::OrdinalIgnoreCase)) { throw '个人数据、原数据和程序目录必须相互独立。' }
}
function Copy-JincStorage([string]$From,[string]$To,[bool]$Legacy) {
    [void][IO.Directory]::CreateDirectory($To)
    foreach($item in Get-ChildItem -LiteralPath $From -Force -ErrorAction Stop) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "数据中存在链接，已停止迁移：$($item.Name)" }
        $target=Join-Path $To $item.Name
        if ($Legacy) {
            $target=Join-Path "$To\Profile" $item.Name
            switch -Regex ($item.Name) {
                '^Backups$' { $target="$To\Backups" }
                '^logs$' { $target="$To\Logs" }
                '^PluginCenter$' { $target="$To\Plugins" }
                '^Updates$' { $target="$To\Updates" }
                '^(weather\.json|start_layout_cache\.txt)$' { $target=Join-Path "$To\Cache" $item.Name }
                '^accounts\.sqlite3($|-)' { $target=Join-Path "$To\Accounts" $item.Name }
            }
        }
        if ($item.PSIsContainer) { Copy-JincStorage $item.FullName $target $false }
        else {
            [IO.File]::Copy($item.FullName,$target,$false)
            if ((Get-FileHash -LiteralPath $item.FullName).Hash -ne (Get-FileHash -LiteralPath $target).Hash) { throw "数据校验失败：$($item.Name)" }
        }
    }
}
function Get-JincRecoveryMode([string]$OldRoot,[string]$Target,[string]$Program) {
    $mode=$env:JINC_SETUP_RECOVER_MODE
    if (!$mode) {return ''}
    if ($mode -notin 'new','link' -or !$OldRoot -or $env:JINC_SETUP_RECOVER_FROM -ine $OldRoot -or !$Target) {
        throw '原数据位置已改变，请重新运行安装包。'
    }
    if ([IO.File]::Exists("$OldRoot\.jinc-storage-v1") -and [IO.Directory]::Exists("$OldRoot\Profile")) {
        throw '原数据盘已恢复，请重新选择沿用原位置。'
    }
    Assert-JincLocalFolder $Target
    $full=[IO.Path]::GetFullPath($Target).TrimEnd('\')
    if ([IO.Path]::GetFileName($full) -ine 'JincData') {throw '请选择 JincData 文件夹。'}
    Assert-JincSeparate $full $Program
    Assert-JincSeparate $full $OldRoot
    if ($mode -eq 'new') {
        if (Test-Path -LiteralPath $full) {throw '新位置已存在，未覆盖任何数据。'}
    } else {
        $marker="$full\.jinc-storage-v1"
        if (![IO.File]::Exists($marker) -or ![IO.Directory]::Exists("$full\Profile")) {throw '所选数据目录不可用，请确认数据盘已连接。'}
        foreach ($entry in Get-ChildItem -LiteralPath $full -Force -ErrorAction Stop) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw '数据目录包含链接，请先检查原数据。'}
        }
        if ([IO.FileInfo]::new($marker).Length -gt 32 -or [IO.File]::ReadAllText($marker).Trim() -ne '1') {throw '无法确认所选数据目录的版本。'}
        foreach($dir in $full,"$full\Profile") {
            $probe=Join-Path $dir ('.jinc-write-'+[guid]::NewGuid().ToString('N'))
            $handle=[IO.FileStream]::new($probe,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,1,[IO.FileOptions]::DeleteOnClose)
            $handle.Dispose()
        }
    }
    return $mode
}
function Initialize-JincStorage([string]$Requested,[string]$InstallPath,[string]$LocalBase) {
    $old=Get-JincRoot
    if (!$Requested) { return }
    Assert-JincLocalFolder $Requested
    $dest=[IO.Path]::GetFullPath($Requested).TrimEnd('\')
    Assert-JincSeparate $dest $InstallPath
    $mode=Get-JincRecoveryMode $old $dest $InstallPath
    if ($mode -eq 'link') {
        $script:priorDataRoot=$old
        $script:nextDataRoot=$dest
        Set-JincRoot $dest
        return
    }
    if ($old -and $old -ieq $dest) {
        if (!(Test-Path -LiteralPath "$dest\.jinc-storage-v1") -or !(Test-Path -LiteralPath "$dest\Profile" -PathType Container)) { throw '原数据目录不可用。' }
        return
    }
    if ((Split-Path -Leaf $dest) -ne 'JincData' -or (Test-Path -LiteralPath $dest)) { throw '请指定新的 JincData 文件夹，已有数据不会被覆盖。' }
    $src=if($mode -eq 'new'){$null}elseif($old){$old}elseif(Test-Path -LiteralPath "$LocalBase\Jinc"){"$LocalBase\Jinc"}else{"$LocalBase\FengJin"}
    if($src -and $old -and (!(Test-Path -LiteralPath "$src\.jinc-storage-v1") -or !(Test-Path -LiteralPath "$src\Profile" -PathType Container))){throw '原个人数据目录不可用。'}
    foreach($folder in @($src,"$LocalBase\Jinc","$LocalBase\FengJin")){if($folder){Assert-JincSeparate $dest $folder}}
    $stage=$dest+'.staging-'+[guid]::NewGuid().ToString('N')
    [void][IO.Directory]::CreateDirectory($stage)
    $acl=Get-Acl -LiteralPath $stage
    $acl.SetAccessRuleProtection($true,$false)
    foreach($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User.Value,'S-1-5-18','S-1-5-32-544')) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    Set-Acl -LiteralPath $stage -AclObject $acl -ErrorAction Stop
    if (!(Get-Acl -LiteralPath $stage).AreAccessRulesProtected) { throw '个人目录权限保护未生效，已停止迁移。' }
    foreach($part in 'Profile','Accounts','Cache','Logs','Updates','Plugins'){[void][IO.Directory]::CreateDirectory((Join-Path $stage $part))}
    if($src -and (Test-Path -LiteralPath $src -PathType Container)) {
        Assert-JincLocalFolder $src
        Copy-JincStorage $src $stage (!$old)
    }
    [IO.File]::WriteAllText("$stage\.jinc-storage-v1",'1')
    [IO.Directory]::Move($stage,$dest)
    $script:priorDataRoot=$old
    $script:nextDataRoot=$dest
    Set-JincRoot $dest
}
function Undo-JincStorage {
    if ($script:nextDataRoot -and (Get-JincRoot) -eq $script:nextDataRoot) {
        Set-JincRoot $script:priorDataRoot
        $script:nextDataRoot=$null
    }
}
if($Destination){
    $ErrorActionPreference='Stop'
    Initialize-JincStorage $Destination $ProgramFolder $env:LOCALAPPDATA
}
