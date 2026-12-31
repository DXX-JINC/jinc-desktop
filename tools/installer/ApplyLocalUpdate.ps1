param([string]$InstallDirectory,[switch]$CheckOnly,[switch]$EnableNotifications,[string]$ConfirmedFrom)
$ErrorActionPreference='Stop'

function Invoke-JincRegistration([string]$exe,[string]$arguments,[string]$directory,[string]$log,[int]$timeout) {
    # Windows PowerShell 5.1 may return a null ExitCode for Start-Process with stderr redirected.
    $start=[Diagnostics.ProcessStartInfo]::new($exe,$arguments)
    $start.WorkingDirectory=$directory
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.RedirectStandardError=$true
    $process=$null
    try {
        $process=[Diagnostics.Process]::Start($start)
        $read=$process.StandardError.ReadToEndAsync()
        if(!$process.WaitForExit($timeout)) {
            try {$process.Kill()} catch {}
            throw '通知注册超时，请检查 Windows 通知设置。'
        }
        if($process.ExitCode -ne 0) {
            $detail=if($read.Wait(2000)){$read.Result}else{'Standard error unavailable'}
            throw "Windows PowerShell exit $($process.ExitCode) $detail"
        }
    } catch {
        [IO.File]::WriteAllText($log,$_.Exception.Message,[Text.Encoding]::UTF8)
        throw "Windows 通知未重新注册。日志 $log"
    } finally {
        if($process){$process.Dispose()}
    }
}
# Keep progress out of the PowerShell object pipeline and the result file.
function Send-JincProgress([int]$Start,[int]$Span=0,[int]$Done=0,[int]$Total=1) {
    if ($env:JINC_INSTALL_PROGRESS -ne '1') { return }
    $percent = $Start + [int][Math]::Floor($Span * $Done / [Math]::Max(1,$Total))
    if ($script:lastJincProgress -ne $percent) {
        $script:lastJincProgress = $percent
        try { [Console]::Out.WriteLine("JINC_PROGRESS:$percent") } catch { }
    }
}
$root=[IO.Path]::GetFullPath($InstallDirectory).TrimEnd('\')
$pkg=Join-Path $PSScriptRoot 'payload'
function Test-JincTask($Task,[string[]]$Owned) {
    return ($null -ne $Task -and $Task.Actions.Count -eq 1 -and $Task.Actions[0].Execute -and
        !$Task.Actions[0].Arguments -and $Task.Actions[0].Execute.Trim('"') -in $Owned)
}
function Update-JincLinks($shell,[string]$root,[string]$folder) {
    $oldExe=Join-Path $root 'Vitro.exe'
    $installedExe=Join-Path $root 'Jinc.exe'
    foreach($linkName in @('jinc桌面.lnk','FengJin桌面.lnk','Vitro.lnk','Vitro.Core.lnk')) {
        $link=Join-Path $folder $linkName
        if((Test-Path -LiteralPath $link -PathType Leaf) -and !([IO.File]::GetAttributes($link) -band [IO.FileAttributes]::ReparsePoint)) {
            $shortcut=$shell.CreateShortcut($link)
            if($shortcut.TargetPath -in @($oldExe,$installedExe,(Join-Path $root "Vitro.Core.exe"))) {
                $shortcut.TargetPath=$installedExe
                $shortcut.IconLocation=$installedExe+',0'
                $shortcut.Save()
                $newLink=Join-Path $folder "jinc$([char]0x684c)$([char]0x9762).lnk"
                if ($link -ine $newLink -and !(Test-Path -LiteralPath $newLink)) {
                    [IO.File]::Move($link,$newLink)
                }
            }
        }
    }
}

# Resolve the active profile after migration/rollback. Never create a Jinc
# folder before the legacy migration has decided which profile owns the data.
function Write-InstallLog([string]$Message, [bool]$Failed) {
    $text="$startLine"+[Environment]::NewLine+"$(Get-Date -Format s)  $Message"+[Environment]::NewLine
    try {
        $active=[Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Jinc\Storage','DataRoot',$null)
        if ($active) {
            if (![IO.File]::Exists("$active\.jinc-storage-v1") -or ![IO.Directory]::Exists("$active\Profile")) {throw 'Data drive unavailable'}
        } else {
            $active=Join-Path $env:LOCALAPPDATA 'Jinc'
            if (![IO.Directory]::Exists($active)) {throw 'No migrated profile'}
        }
        $dir=Join-Path $active 'Logs'
        $file=Join-Path $dir 'local-update.log'
        for($path=$file;$path;$path=[IO.Path]::GetDirectoryName($path)) {
            if ((Test-Path -LiteralPath $path) -and ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint)) {throw 'Linked log path'}
        }
        [void][IO.Directory]::CreateDirectory($dir)
        [IO.File]::AppendAllText($file,$text,[Text.UTF8Encoding]::new($true))
        return $file
    } catch {
        if (!$Failed) {return}
        # No writable data drive. Keep one diagnostic outside the disposable installer directory.
        try {
            $file=Join-Path ([IO.Path]::GetTempPath()) ('jinc-setup-'+[guid]::NewGuid().ToString('N')+'.log')
            $stream=[IO.File]::Open($file,'CreateNew','Write','None')
            try {$raw=[Text.Encoding]::UTF8.GetBytes($text);$stream.Write($raw,0,$raw.Length)} finally {$stream.Dispose()}
            return $file
        } catch {return}
    }
}
$startLine="$(Get-Date -Format s)  检查更新 $root"
try {
    $exe=Join-Path $root 'Jinc.exe'
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) {$exe=Join-Path $root 'Vitro.exe'}
    $newExe=Join-Path $pkg 'Jinc.exe'
    $settings=Join-Path $root 'Settings\Runtime\Jinc.Settings.exe'
    if (!(Test-Path -LiteralPath $settings)) {$settings=Join-Path $root 'Settings\Jinc.Settings.exe'}
    if (!(Test-Path -LiteralPath $settings)) {$settings=Join-Path $root 'Settings\Vitro.Settings.exe'}
    $old=(Get-Item -LiteralPath $exe).VersionInfo
    $new=(Get-Item -LiteralPath $newExe).VersionInfo
    if($old.ProductName -notin @('FengJin桌面','jinc桌面') -or $new.ProductName -ne 'jinc桌面' -or !(Test-Path -LiteralPath $settings)){throw '安装目录不是 jinc桌面。'}
    $downgrade=[version]$old.FileVersion -gt [version]$new.FileVersion
    if($downgrade -and $ConfirmedFrom -cne ([version]$old.FileVersion).ToString(3)){throw '当前版本更高或安装状态已变化，请重新运行安装包并确认回装。'}
    if (!$CheckOnly) { Send-JincProgress 20 }
    foreach($base in @($root,$pkg)){
        $manifest=Get-Content -LiteralPath (Join-Path $base 'package-manifest.json') -Raw -Encoding UTF8|ConvertFrom-Json
        if($manifest.schema -ne 1 -or $manifest.files.Count -lt 1){throw '清单无效。'}
        $checked=0
        foreach($f in $manifest.files){
            $path=[IO.Path]::GetFullPath((Join-Path $base $f.path))
            if(!$path.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)){throw '清单路径无效。'}
            if(($base -eq $pkg -or $f.path -in @('Vitro.exe','Jinc.exe')) -and (Get-FileHash -LiteralPath $path).Hash -ne $f.sha256){throw "文件校验失败 $path"}
            if (!$CheckOnly -and $base -eq $pkg) { $checked++; Send-JincProgress 20 14 $checked $manifest.files.Count }
        }
    }
    if($CheckOnly){Write-Output "OK $($old.FileVersion) -> $($new.FileVersion), $($manifest.files.Count) files";return}
    Send-JincProgress 35
    foreach($p in @(Get-Process -Name 'Vitro.Settings','Jinc.Settings' -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $settings})){
        $eventName='Local\Jinc.Host.Stop.'+$p.Id
        $signal=$null
        try {
            if([Threading.EventWaitHandle]::TryOpenExisting($eventName,[ref]$signal)){
                [void]$signal.Set()
                if(!$p.WaitForExit(12000)){throw '本地插件宿主尚未退出，操作已停止。'}
                continue
            }
        } finally {if($signal){$signal.Dispose()}}
        if(!$p.HasExited){[void]$p.CloseMainWindow()}
        if(!$p.WaitForExit(60000)){throw '设置中心尚未关闭，请保存未完成的更改后重试。'}
    }
    $state=Join-Path $PSScriptRoot 'state.json'
    $update=if(Test-Path -LiteralPath "$pkg\Settings\Maintenance\Update.ps1"){"$pkg\Settings\Maintenance\Update.ps1"}else{"$pkg\Settings\Update.ps1"}
    $dataArgs=@{}
    if ($env:JINC_SETUP_DATA -and (Test-Path -LiteralPath "$pkg\Settings\Maintenance\Storage.ps1")) {
        $dataArgs.NewDataRoot=$env:JINC_SETUP_DATA
    }
    & $update @dataArgs -InstallDirectory $root -PackageDirectory $pkg -StatePath $state -WaitForProcessId 0 -StartCore 1 -StartupTimeoutSeconds 40
    $result=Get-Content -LiteralPath "$PSScriptRoot\result.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    if($result.error){throw $result.error}
    # Inno retains this non-manifest helper across in-place upgrades. Only replace known builds.
    try {
        $dest=Join-Path $root 'NotificationIdentity.ps1'
        $source=Join-Path $PSScriptRoot 'notification\NotificationIdentity.ps1'
        if([IO.File]::Exists($dest) -and [IO.File]::Exists($source)){
            foreach($item in $dest,$root,$source){
                if([IO.File]::GetAttributes($item) -band [IO.FileAttributes]::ReparsePoint){throw 'Linked notification helper'}
            }
            $previous=(Get-FileHash -LiteralPath $dest).Hash
            if($previous -in @('99316E3CB782A4920BC3AC1731F780EDDAEFAA0567007F54091A4813B36C6CF5','5D563F1E01BA59D9A22A1E3CC2BAD7B7F034D654D3CAEC1D36FD51243B4CBA6A','55195A1002349E8AA8F36AA7287A7F545A36F0723A3AF62224164815CDDFBA8B','EFEE864AB6D6C7B6952FED31ABCEE3C5A1888E69997E097EAD8E241606AE7B24','D8367A772A94DD0C02A05A31F7F7BA82EC72B3106878935204D03EFB53B34E0A')){
                $temp=$dest+'.'+[guid]::NewGuid().ToString('N')
                [IO.File]::Copy($source,$temp,$false)
                try {
                    if((Get-FileHash -LiteralPath $temp).Hash -ne 'C599AD0F21EECC717BC8CD9EF5727E747F29A174C9BD9E55D28A0331F3354C38' -or (Get-FileHash -LiteralPath $dest).Hash -ne $previous){throw 'Notification helper changed'}
                    [IO.File]::Replace($temp,$dest,($temp+'.old'))
                    [IO.File]::Delete($temp+'.old')
                } finally {if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
            }
        }
    } catch {Write-Warning $_.Exception.Message}
    Send-JincProgress 98
    if((Get-FileHash (Join-Path $root 'Jinc.exe')).Hash -ne (Get-FileHash $newExe).Hash){throw '安装后的程序未通过校验。'}
    try {
        $shell=New-Object -ComObject WScript.Shell
        foreach($folder in @([Environment]::GetFolderPath('Programs'),[Environment]::GetFolderPath('DesktopDirectory'),[Environment]::GetFolderPath('Startup'))) {
            if ($folder) {Update-JincLinks $shell $root $folder}
        }
    } catch { Write-Warning $_.Exception.Message }
    # Keep the original Inno uninstall key for old installations.
    $key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\JincDesktop_is1'
    if (!(Test-Path $key)) { $key=$key.Replace('JincDesktop_is1','FengJinDesktop_is1') }
    if((Test-Path $key) -and ([string](Get-ItemProperty -LiteralPath $key).InstallLocation).TrimEnd('\') -ieq $root){
        try {
            Set-ItemProperty -LiteralPath $key -Name DisplayVersion -Value $new.FileVersion
            Set-ItemProperty -LiteralPath $key -Name DisplayIcon -Value ((Join-Path $root "Jinc.exe") + ",0")
            Set-ItemProperty -LiteralPath $key -Name DisplayName -Value "jinc桌面 $($new.FileVersion)"
        }catch{Write-Warning $_.Exception.Message}
    }
    try {
        $registration="HKCU:\Software\jinc$([char]0x684c)$([char]0x9762)"
        $registered=(Get-ItemProperty -LiteralPath $registration -ErrorAction SilentlyContinue).InstallDir
        if (!$registered -or $registered -ieq $root) {
            if (!(Test-Path $registration)) { New-Item -Path $registration | Out-Null }
            Set-ItemProperty -LiteralPath $registration -Name InstallDir -Value $root
        }
        $legacyRegistration='HKCU:\Software\FengJin桌面'
        if ((Get-ItemProperty -LiteralPath $registration -ErrorAction SilentlyContinue).InstallDir -ieq $root -and
            (Get-ItemProperty -LiteralPath $legacyRegistration -ErrorAction SilentlyContinue).InstallDir -ieq $root) {
            Remove-ItemProperty -LiteralPath $legacyRegistration -Name InstallDir
        }
        # Only retire startup entries that point at this installation.
        $runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        $run=Get-ItemProperty -LiteralPath $runKey -ErrorAction SilentlyContinue
        $core=Join-Path $root 'Jinc.exe'
        $owned=@($core,(Join-Path $root 'Vitro.exe'),(Join-Path $root 'Vitro.Core.exe'))
        $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $newTask=Get-ScheduledTask -TaskPath '\' -TaskName "Jinc Startup-$sid" -ErrorAction SilentlyContinue
        $legacyTask=Get-ScheduledTask -TaskPath '\' -TaskName "FengJin Startup-$sid" -ErrorAction SilentlyContinue
        $replacement=($run.Jinc -eq ('"'+$core+'"')) -or (($newTask.State -in 'Ready','Running') -and (Test-JincTask $newTask @($core)))
        if ($replacement -and $run.FengJin -and $run.FengJin.Trim('"') -in $owned) {
            Remove-ItemProperty -LiteralPath $runKey -Name FengJin
        }
        if ($replacement -and (Test-JincTask $legacyTask $owned)) {
            Unregister-ScheduledTask -TaskPath '\' -TaskName "FengJin Startup-$sid" -Confirm:$false
        }
        $legacyVerb='HKCU:\Software\Classes\DesktopBackground\Shell\FengJinNewFence'
        $oldCommand=(Get-ItemProperty -LiteralPath "$legacyVerb\command" -ErrorAction SilentlyContinue).'(default)'
        if ($oldCommand -eq ('"'+$core+'" --new-fence') -and ((Get-ItemProperty -LiteralPath ($legacyVerb.Replace('FengJinNewFence','JincNewFence')+'\command') -ErrorAction SilentlyContinue).'(default)' -eq $oldCommand)) {
            $verbNode=Get-Item -LiteralPath $legacyVerb
            $cmdNode=Get-Item -LiteralPath "$legacyVerb\command"
            if ($verbNode.SubKeyCount -eq 1 -and $cmdNode.SubKeyCount -eq 0 -and $cmdNode.ValueCount -eq 1 -and
                !@($verbNode.GetValueNames() | Where-Object {$_ -notin 'Icon','MUIVerb'}).Count -and
                $verbNode.GetValue('Icon') -ieq ($core+',0')) {
                Remove-Item -LiteralPath "$legacyVerb\command" -Force
                Remove-Item -LiteralPath $legacyVerb -Force
            }
        }
    } catch { Write-Warning $_.Exception.Message }
    if($EnableNotifications){
        Send-JincProgress 99
        $core=Join-Path $root 'Jinc.exe'
        $stopped=$false
        try{
            $identity=Join-Path $PSScriptRoot 'notification'
            $hashes=Get-Content -LiteralPath "$identity\hashes.json" -Raw -Encoding UTF8 | ConvertFrom-Json
            $quit=Start-Process -FilePath $core -ArgumentList '--exit' -WorkingDirectory $env:USERPROFILE -WindowStyle Hidden -PassThru
            try {
                if(!$quit.WaitForExit(15000) -or $quit.ExitCode -ne 0){throw 'Jinc.exe 未正常退出，无法重新注册通知。'}
            } finally {$quit.Dispose()}
            $stopped=$true
            $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $args='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Action Enable -InstallDir "{1}" -CertificateHash {2} -PackageHash {3}' -f "$identity\NotificationIdentity.ps1",$root,$hashes.certificate,$hashes.package
            $noticeLog=Join-Path $env:TEMP ('jinc-notify-'+[guid]::NewGuid().ToString('N')+'.log')
            Invoke-JincRegistration $ps $args $identity $noticeLog 90000
        }catch{
            [IO.File]::WriteAllText("$PSScriptRoot\notification-warning.txt","新版已安装，但 Windows 通知注册未完成：$($_.Exception.Message)。请查看日志后重试。",[Text.Encoding]::Unicode)
        }finally{
            if($stopped){
                try {Start-Process -FilePath $core -WorkingDirectory $env:USERPROFILE -WindowStyle Hidden}
                catch{[IO.File]::WriteAllText("$PSScriptRoot\notification-warning.txt","新版已安装，但核心程序未能重新启动，请手动打开 jinc桌面。",[Text.Encoding]::Unicode)}
            }
        }
    }
    # POST_INSTALL_MAINTENANCE
    [void](Write-InstallLog "已安装到 $($new.FileVersion)" $false)
} catch {
    if($CheckOnly){throw}
    $message=$_.Exception.Message
    $actualLog=Write-InstallLog $message $true
    if ($actualLog) {$message+="`n`n更新日志：$actualLog"}
    [IO.File]::WriteAllText("$PSScriptRoot\failure.txt",$message,[Text.Encoding]::Unicode)
    exit 1
}
