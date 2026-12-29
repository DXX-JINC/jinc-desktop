param([Parameter(Mandatory)][string]$InstallDirectory)
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($InstallDirectory).TrimEnd('\')
$marker=Join-Path $root '.jinc-transition'
function Assert-DirectPath([string]$path) {
    for ($item=$path;$item;$item=[IO.Path]::GetDirectoryName($item)) {
        try {$attributes=[IO.File]::GetAttributes($item)}
        catch [IO.FileNotFoundException] {continue}
        catch [IO.DirectoryNotFoundException] {continue}
        if ($attributes -band [IO.FileAttributes]::ReparsePoint) {throw "Linked path: $item"}
    }
}
# Sharing/lock violations from short-lived file readers can clear in milliseconds.
# Do not retry a hash conflict, access denial or missing drive.
function Invoke-FileOperation([string]$path,[string]$target,[string]$expected) {
    for ($attempt=0;;$attempt++) {
        try {
            if ($target) {[IO.File]::Move($path,$target);return}
            return [IO.File]::OpenRead($path)
        } catch {
            $code=$_.Exception.GetBaseException().HResult -band 0xffff
            if ($attempt -ge 5 -or $code -notin 32,33) {throw}
            Start-Sleep -Milliseconds (60 -shl $attempt)
            Assert-DirectPath $path
            if ($target) {
                Assert-DirectPath $target
                if ((Read-Digest $path) -ne $expected -or (Read-Digest $target)) {throw "Conflict: $target"}
            }
        }
    }
}
function Read-Digest([string]$path) {
    Assert-DirectPath $path
    if ([IO.File]::Exists($path)) {
        $stream=Invoke-FileOperation $path
        try {return [BitConverter]::ToString($hasher.ComputeHash($stream)).Replace('-','')}
        finally {$stream.Dispose()}
    }
    return ''
}
function Move-Verified([string]$from,[string]$to,[string]$hash) {
    if (!$hash -or (Read-Digest $from) -ne $hash -or (Read-Digest $to)) {throw "Conflict: $to"}
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
    Invoke-FileOperation $from $to $hash
}
Add-Type -AssemblyName System.Security
$key=[Text.Encoding]::UTF8.GetBytes($root.ToUpperInvariant())
$sha=[Security.Cryptography.SHA256]::Create()
try {$id=[BitConverter]::ToString($sha.ComputeHash($key)).Replace('-','').Substring(0,16)} finally {$sha.Dispose()}
$lock=[Threading.Mutex]::new($false,"Local\Personal.Jinc.Update.Install.$id")
$hasher=[Security.Cryptography.SHA256]::Create()
$held=$false
try {
    try {$held=$lock.WaitOne(0)} catch [Threading.AbandonedMutexException] {$held=$true}
    if (!$held) {throw '另一个安装程序仍在运行。'}
    Assert-DirectPath $marker
    if (![IO.File]::Exists($marker)) {return}
    $raw=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($marker),$key,'CurrentUser')
    $plan=[Text.Encoding]::UTF8.GetString($raw)|ConvertFrom-Json
    if ($plan.id -notmatch '^[a-f0-9]{32}$' -or $plan.version -ne 1) {throw 'Invalid recovery record'}
    $old="$root.previous-$($plan.id)"
    $stage="$root.update-$($plan.id)"
    foreach ($proc in Get-Process -Name Jinc,Vitro,Jinc.Settings,Vitro.Settings -ErrorAction SilentlyContinue) {
        if ($proc.Path -and $proc.Path.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) {throw '请先退出 jinc 桌面和设置。'}
    }
    $undo=[Collections.Generic.List[object]]::new()
    $restore=[Collections.Generic.List[object]]::new()
    foreach ($entry in $plan.files) {
        $rel=$entry.path
        if (!$rel -or $rel -match '[:/*?"<>|]|(^|\\)(\.{1,2}|)(\\|$)|[. ](\\|$)' -or $rel -eq '.jinc-transition') {throw 'Invalid recovery path'}
        $live=Read-Digest "$root\$rel"
        $saved=Read-Digest "$old\$rel"
        $pending=Read-Digest "$stage\$rel"
        if ($saved -and $saved -ne $entry.before) {throw "备份校验失败：$rel"}
        if ($pending -and $pending -ne $entry.after) {throw "临时文件校验失败：$rel"}
        if ($live -and $live -eq $entry.before -and !$saved) {continue}
        if ($entry.before -and !$saved) {throw "缺少备份：$rel"}
        if ($live) {
            if ($live -ne $entry.after -or $pending) {throw "文件已更改：$rel"}
            $undo.Add($entry)
        }
        if ($saved) {$restore.Add($entry)}
    }
    foreach ($e in $undo) {Move-Verified "$root\$($e.path)" "$stage\$($e.path)" $e.after}
    foreach ($e in $restore) {Move-Verified "$old\$($e.path)" "$root\$($e.path)" $e.before}
    foreach ($e in $plan.files) {
        if ((Read-Digest "$root\$($e.path)") -ne $e.before) {throw "恢复复核失败：$($e.path)"}
    }
    # A completed migration has its own verified copy. Revert only our own pointer.
    if ($plan.next -and $plan.next -ne $plan.prior -and !($plan.PSObject.Properties['recovering'] -and $plan.recovering -eq $true -and
        [IO.File]::Exists("$($plan.next)\.jinc-storage-v1") -and [IO.Directory]::Exists("$($plan.next)\Profile"))) {
        $reg=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Jinc\Storage',$true)
        if ($reg) {
            try {
                if ($reg.GetValue('DataRoot') -eq $plan.next) {
                    if ($plan.prior) {
                        if (![IO.File]::Exists("$($plan.prior)\.jinc-storage-v1")) {throw '原数据盘不可用。'}
                        $reg.SetValue('DataRoot',$plan.prior)
                    } else {$reg.DeleteValue('DataRoot',$false)}
                }
            } finally {$reg.Dispose()}
        }
    }
    [IO.File]::Delete($marker)
    $folders=@{}
    # Remove only known, unchanged staged bytes. Leave unknown files alone.
    foreach ($e in $plan.files) {
        try {
            $path="$stage\$($e.path)"
            if ($e.after -and (Read-Digest $path) -eq $e.after) {[IO.File]::Delete($path)}
            foreach ($base in $old,$stage) {
                $dir=[IO.Path]::GetDirectoryName("$base\$($e.path)")
                while ($dir.Length -ge $base.Length -and !$folders.ContainsKey($dir)) {
                    $folders[$dir]=$true
                    $dir=[IO.Path]::GetDirectoryName($dir)
                }
            }
        } catch {Write-Warning $_.Exception.Message}
    }
    foreach ($dir in ($folders.Keys|Sort-Object Length -Descending)) {
        try {
            Assert-DirectPath $dir
            if ([IO.Directory]::Exists($dir)) {[IO.Directory]::Delete($dir,$false)}
        } catch {Write-Warning $_.Exception.Message}
    }
} finally {
    if ($held) {$lock.ReleaseMutex()}
    $hasher.Dispose()
    $lock.Dispose()
}
