# PowerShell 7 on Windows. Keep the protected signing key outside the source tree.
param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$KeyFile,
    [Parameter(Mandatory)][ValidateLength(1,2000)][string]$Notes
)
$ErrorActionPreference='Stop'
$file=Get-Item -LiteralPath $Installer
$v=$file.VersionInfo
$version="$($v.FileMajorPart).$($v.FileMinorPart).$($v.FileBuildPart)"
if ($v.ProductName.Trim() -notin 'jinc桌面','jinc Desktop' -or $v.FilePrivatePart -ne 0 -or
    $file.Name -cne "jinc-$version-win-x64.exe" -or $file.Length -gt 512MB){ throw 'Unexpected product or version' }
$out=Join-Path $file.DirectoryName 'jinc-update.json'
$key=[Security.Cryptography.RSA]::Create()
$secret=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Get-Item -LiteralPath $KeyFile).FullName),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
try {
    $read=0
    $key.ImportPkcs8PrivateKey($secret,[ref]$read)
    $pub=[Convert]::ToBase64String($key.ExportSubjectPublicKeyInfo())
    if(!(Get-Content -LiteralPath "$PSScriptRoot/../settings/Jinc.Settings/ReleaseKey.cs" -Raw).Contains('"'+$pub+'"')){throw 'Publisher key mismatch'}
    $item=[ordered]@{product='jinc-desktop-win-x64-v1';version=$version;sha256=(Get-FileHash -LiteralPath $file.FullName).Hash;size=$file.Length;notes=$Notes}
    $bytes=[Text.Encoding]::UTF8.GetBytes(($item | ConvertTo-Json -Compress))
    $sig=$key.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pss)
    $manifest=[ordered]@{payload=[Convert]::ToBase64String($bytes);signature=[Convert]::ToBase64String($sig)}|ConvertTo-Json -Compress
    $writer=[IO.File]::Open($out,[IO.FileMode]::CreateNew)
    try {$writer.Write([Text.Encoding]::UTF8.GetBytes($manifest))} finally {$writer.Dispose()}
    Get-Item -LiteralPath $out | Select-Object Name,Length
} finally {
    [Array]::Clear($secret,0,$secret.Length)
    $key.Dispose()
}
