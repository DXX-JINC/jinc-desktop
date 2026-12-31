# Register as the installing user. Only the temporary trust helper needs elevation.
param(
    [Parameter(Mandatory)][ValidateSet('Enable','Remove')][string]$Action,
    [Parameter(Mandatory)][string]$InstallDir,
    [ValidatePattern('^[A-F0-9]{64}$')][string]$CertificateHash,
    [ValidatePattern('^[A-F0-9]{64}$')][string]$PackageHash,
    [switch]$RemovalWorker
)
$ErrorActionPreference = 'Stop'
if ($Action -eq 'Remove' -and !$RemovalWorker) {
    $arguments='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Action Remove -InstallDir "{1}" -RemovalWorker' -f $PSCommandPath,$InstallDir
    # Notification identity is optional. Do not block program removal on an unavailable AppX service.
    $log=Join-Path $env:TEMP ("jinc-uninstall-notifications-"+[guid]::NewGuid().ToString('N')+'.log')
    try {
        $worker=Start-Process "$PSHOME\powershell.exe" -ArgumentList $arguments -WindowStyle Hidden -PassThru -RedirectStandardError $log
        if(!$worker.WaitForExit(15000)){
            try {$worker.Kill()} catch {}
            throw 'Windows notification removal timed out.'
        }
        if($worker.ExitCode -ne 0){throw "Windows notification removal returned $($worker.ExitCode)"}
        if([IO.File]::Exists($log) -and [IO.FileInfo]::new($log).Length -eq 0){[IO.File]::Delete($log)}
    } catch {
        try {[IO.File]::AppendAllText($log,[Environment]::NewLine+$_.Exception.Message)}catch{}
    } finally {if($worker){$worker.Dispose()}}
    exit 0
}
# Setup may inherit PowerShell 7 module paths. Load inbox modules from Windows PowerShell only.
$env:PSModulePath = "$PSHOME\Modules"
Import-Module "$PSHOME\Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1" -ErrorAction Stop
$name = 'Jinc.Desktop.Notifications'
$publisher = 'CN=Jinc Desktop Notifications'
# Inno's Windows PowerShell session may not expose the Get-FileHash function.
function Get-IdentityFileHash([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($Path))).Replace('-', '')
    } finally {
        $sha.Dispose()
    }
}
function Get-JincIdentity {
    $items = @(Get-AppxPackage -Name $name -ErrorAction Stop)
    if (!$items.Count) { return }
    if ($items.Count -ne 1 -or $items[0].Publisher -ne $publisher -or
        $items[0].Name -ne 'Jinc.Desktop.Notifications' -or
        $items[0].PackageFullName -notmatch '^Jinc\.Desktop\.Notifications_[a-z0-9._-]+$') {
        throw 'Unexpected notification package identity or publisher'
    }
    return $items[0]
}
function Get-JincExternalPath($identity) {
    if (!('JincNotificationPaths' -as [type])) {
        Add-Type -TypeDefinition @"
using System.Runtime.InteropServices;
public static class JincNotificationPaths {
    [DllImport("kernelbase.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    public static extern int GetPackagePathByFullName2(string fullName, int kind, ref uint length, System.Text.StringBuilder path);
}
"@
    }
    # PackagePathType_EffectiveExternal. InstallLocation is the MSIX location.
    $length = [uint32]32768
    $path = New-Object Text.StringBuilder 32768
    $result = [JincNotificationPaths]::GetPackagePathByFullName2($identity.PackageFullName,5,[ref]$length,$path)
    if ($result -ne 0) { throw "Cannot query notification external location ($result)" }
    return $path.ToString()
}
function Remove-JincRegistration($identity) {
    $now = Get-JincIdentity
    if (!$now) { return }
    if ($now.PackageFullName -ne $identity.PackageFullName) { throw 'Notification identity changed during registration' }
    Remove-AppxPackage -Package $now.PackageFullName -ErrorAction Stop
    if (Get-JincIdentity) { throw 'Old notification identity still registered' }
}
function Register-JincIdentity([string]$expected) {
    $target = [IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
    $old = Get-JincIdentity
    if ($old) {
        $previousPath = $null
        try { $previousPath = Get-JincExternalPath $old }
        catch { [Console]::Error.WriteLine($_.Exception.Message) }
        if ($previousPath -and [IO.Path]::GetFullPath($previousPath).TrimEnd('\') -ne $target) {
            $script:step='移除当前用户旧目录的通知身份'
            Remove-JincRegistration $old
        }
    }
    for ($attempt=0; $attempt -lt 2; $attempt++) {
        $script:step="注册当前用户的通知身份包（第 $($attempt+1) 次）"
        try {
            Add-AppxPackage -Path $msix -ExternalLocation $InstallDir -ErrorAction Stop
            break
        } catch {
            $conflict = "$($_.Exception) $($_.FullyQualifiedErrorId) $($_.ErrorDetails)" -match '\b0x80073D0B\b'
            for ($ex=$_.Exception; $ex; $ex=$ex.InnerException) {
                if ($ex.HResult -eq 0x80073D0B) { $conflict=$true }
            }
            if ($attempt -ne 0 -or !$conflict) { throw }
            [Console]::Error.WriteLine('0x80073D0B. Retrying notification registration once.')
            $script:step='核对当前用户冲突的通知身份'
            $current = Get-JincIdentity
            if ($current) { Remove-JincRegistration $current }
        }
    }
    $script:step='确认通知注册状态、版本和外部位置'
    $registered = Get-JincIdentity
    if (!$registered -or [string]$registered.Status -ne 'Ok' -or
        ([version]$registered.Version).ToString(3) -ne $expected -or
        [IO.Path]::GetFullPath((Get-JincExternalPath $registered)).TrimEnd('\') -ne $target) {
        throw "Notification identity mismatch: expected $expected at $target, found $($registered.Version) ($($registered.Status))"
    }
}
$step='读取当前用户的通知注册信息'
trap {
    [Console]::Error.WriteLine($step+' / '+$_.Exception.Message)
    exit 1
}
$existing = Get-JincIdentity
if ($Action -eq 'Remove') {
    if ($existing) { Remove-AppxPackage -Package $existing.PackageFullName }
    exit 0
}

$step='校验通知包和签名'
$msix = "$PSScriptRoot\Notifications.msix"
$cer = "$PSScriptRoot\Notifications.cer"
if (!(Test-Path -LiteralPath "$InstallDir\Jinc.exe" -PathType Leaf) -or
    (Get-IdentityFileHash $cer) -ne $CertificateHash -or
    (Get-IdentityFileHash $msix) -ne $PackageHash) {
    throw 'Notification package verification failed'
}
$cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($cer)
if ($cert.Subject -ne $publisher -or (Get-AuthenticodeSignature -LiteralPath $msix).SignerCertificate.Thumbprint -ne $cert.Thumbprint) {
    throw 'Notification package signer mismatch'
}
$runId = [guid]::NewGuid().ToString('N')
$signal = "$PSScriptRoot\$runId.done"
$storePath = "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)"
$helper = $null
try {
    $step='请求临时证书授权'
    if (!(Test-Path -LiteralPath $storePath)) {
        $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}\TrustNotifications.ps1" -CertificateHash {1} -RunId {2}' -f $PSScriptRoot,$CertificateHash,$runId
        $helper = Start-Process -FilePath "$PSHOME\powershell.exe" -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while (!(Test-Path -LiteralPath $storePath)) {
            if ($helper.HasExited -or $timer.Elapsed.TotalSeconds -gt 20) { throw 'Temporary certificate trust unavailable' }
            Start-Sleep -Milliseconds 150
        }
    }
    $step='验证系统信任状态'
    if ((Get-AuthenticodeSignature -LiteralPath $msix).Status -ne 'Valid') { throw 'Untrusted notification identity' }
    $expected=([version](Get-Item -LiteralPath "$InstallDir\Jinc.exe").VersionInfo.FileVersion).ToString(3)
    Register-JincIdentity $expected
} finally {
    if ($helper) {
        New-Item -ItemType File -Path $signal | Out-Null
        if (!$helper.WaitForExit(15000) -or $helper.ExitCode -ne 0 -or (Test-Path -LiteralPath $storePath)) {
            throw "Check temporary trust cleanup for $($cert.Thumbprint)"
        }
        Remove-Item -LiteralPath $signal
    }
}
