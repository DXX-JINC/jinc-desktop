param([Parameter(Mandatory)][string]$ProgramFolder)
# Optional NTFS file compression only. Do not set a directory compression flag.
if ($env:JINC_SETUP_COMPACT -ne '1') {return}
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($ProgramFolder).TrimEnd('\')
$runtime=Join-Path $root 'Settings\Runtime'
$tool=Join-Path ([Environment]::SystemDirectory) 'compact.exe'
$files=@{}
try {
    $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($root))
    if ($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -ne 'NTFS' -or ![IO.File]::Exists($tool)) {return}
    for ($p=$runtime;$p;$p=[IO.Path]::GetDirectoryName($p)) {
        if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) {return}
    }
    $manifest=Get-Content -LiteralPath "$root\package-manifest.json" -Raw -Encoding UTF8|ConvertFrom-Json
    foreach ($entry in $manifest.files) {
        if ($entry.path -notmatch '^Settings\\Runtime\\[a-z0-9_.-]+\.(dll|pri)$') {continue}
        $path=Join-Path $root $entry.path
        $item=Get-Item -LiteralPath $path -Force
        if ($item.Length -lt 65536 -or ($item.Attributes -band [IO.FileAttributes]'Compressed,Encrypted,ReparsePoint,ReadOnly,Directory')) {continue}
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq $entry.sha256) {$files[$path]=$entry.sha256}
    }
} catch {Write-Warning $_.Exception.Message;return}
$names=@($files.Keys)
for ($i=0;$i -lt $names.Count;$i+=24) {
    $batch=$names[$i..([Math]::Min($i+23,$names.Count-1))]
    try {& $tool /C /Q /I @batch | Out-Null} catch {Write-Warning $_.Exception.Message}
    foreach ($file in $batch) {
        if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $files[$file]) {
            throw "运行库内容校验失败：$file"
        }
    }
}
