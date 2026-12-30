param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [Parameter(Mandatory)][string]$InstallSource,
    [Parameter(Mandatory)][string]$IdentitySource,
    [Parameter(Mandatory)][string]$UpdateZip,
    [switch]$PluginPreview
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..").Path
$compiler = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source
if (!$compiler) {
    $portable = "$root\native\build\inno-portable\ISCC.exe"
    if (Test-Path $portable) { $compiler = $portable }
}
if (!$compiler) { throw 'Inno Setup compiler not found.' }
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$work = "$root\native\build\unified-$Version-$InstallSource"
New-Item -ItemType Directory -Path $work -Force | Out-Null
# Check actual Windows binary metadata, not just the manifest's version.
$settingsRel = if($InstallSource -in 'Jinc020-Layout','Jinc020-Storage','Jinc020-Clean','Jinc020-BinBar','Jinc020-Recovery','Jinc020-Maint','Jinc020-Paths','Jinc020-Compact','Jinc020-Stable','Jinc020-Dock','Jinc020-Fast','Jinc020-Quick','Jinc020-Poll','Jinc020-Relink','Jinc020-Unpin','Jinc020-Idle','Jinc020-Batch','Jinc020-Consolidated','Jinc020-Retry','Jinc020-Focus','Jinc020-Combined','Jinc020-Online'){'Settings\Runtime\Jinc.Settings.exe'}else{'Settings\Jinc.Settings.exe'}
foreach ($exe in @('Jinc.exe',$settingsRel)) {
    $binaryVersion = [version](Get-Item -LiteralPath "$root\dist\$InstallSource\$exe").VersionInfo.FileVersion
    if ($binaryVersion.ToString(3) -ne $Version) { throw "Binary version mismatch: $exe is $binaryVersion, expected $Version" }
}
$zip = (Resolve-Path $UpdateZip).Path
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($zip)
try {
    $entry = $archive.GetEntry('payload/package-manifest.json')
    if (!$entry) { throw 'Missing update manifest' }
    $reader = New-Object IO.StreamReader($entry.Open())
    try { $manifest = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
    if ($manifest.version -ne $Version) { throw 'Update version mismatch' }
    foreach ($f in $manifest.files) {
        $path = Join-Path "$root\dist\$InstallSource" $f.path
        if ((Get-FileHash -LiteralPath $path).Hash -ne $f.sha256) { throw "Setup payload mismatch: $path" }
        $entry = $archive.GetEntry('payload/' + $f.path.Replace('\','/'))
        if (!$entry) { throw "Missing update payload: $($f.path)" }
        $sha = [Security.Cryptography.SHA256]::Create()
        $stream = $entry.Open()
        try { $hex = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
        finally { $stream.Dispose(); $sha.Dispose() }
        if ($hex -ne $f.sha256) { throw "Update payload mismatch: $($f.path)" }
    }
} finally { $archive.Dispose() }
$certHash = (Get-FileHash "$root\dist\$IdentitySource\Notifications.cer").Hash
$pkgHash = (Get-FileHash "$root\dist\$IdentitySource\Notifications.msix").Hash
# Generate an explicit Inno file list. Only signed-off manifest entries are installed.
$list = Join-Path $work 'payload.iss'
$entries = foreach ($rel in @($manifest.files.path) + 'package-manifest.json') {
    if ($rel -match '(^|\\)\.\.?(\\|$)|[\x00-\x1f*?:"{};/]' -or [IO.Path]::IsPathRooted($rel)) { throw "Invalid package path: $rel" }
    $file = Get-Item -LiteralPath (Join-Path "$root\dist\$InstallSource" $rel)
    $dir = Split-Path -Parent $rel
    $dest = if ($dir) { "{app}\$dir" } else { '{app}' }
    'Source: "{src}\payload\' + $rel + '"; DestDir: "' + $dest + '"; ExternalSize: ' + $file.Length + '; Hash: ' + (Get-FileHash -LiteralPath $file.FullName).Hash + '; Flags: external ignoreversion'
}
$entries | Set-Content -LiteralPath $list -Encoding utf8BOM
& $compiler /Qp "/DSharedFileList=$list" "/DAppVersion=$Version" "/DInstallSource=$InstallSource" "/DIdentitySource=$IdentitySource" "/DCertificateHash=$certHash" "/DPackageHash=$pkgHash" /DUnifiedSetup "/O$work" /Ffresh-setup "$PSScriptRoot\jinc.iss"
if ($LASTEXITCODE) { throw "Inno error $LASTEXITCODE" }
@"
using System.Reflection;
[assembly: AssemblyTitle("jinc\u684c\u9762 Installer")]
[assembly: AssemblyDescription("jinc\u684c\u9762 Installer and Updater")]
[assembly: AssemblyCompany("jinc")]
[assembly: AssemblyProduct("jinc\u684c\u9762")]
[assembly: AssemblyVersion("$Version.0")]
[assembly: AssemblyFileVersion("$Version.0")]
"@ | Set-Content "$work\Version.cs" -Encoding UTF8
$out = "$root\dist\jinc-$Version-win-x64.exe"
if ($InstallSource -eq "Jinc020-Online") {
    $out = "$root\dist\OnlineRelease\jinc-$Version-win-x64.exe"
    if (Test-Path -LiteralPath $out) {throw "Existing release must not be overwritten"}
    New-Item -Path "$root\dist\OnlineRelease" -ItemType Directory -Force | Out-Null
}
if ($PluginPreview) { $out = "$root\dist\jinc-$Version-plugin-update-win-x64.exe" }
if ($InstallSource -eq "Jinc020-panel") { $out = "$root\dist\jinc-$Version-panel-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Idle") { $out = "$root\dist\jinc-$Version-idle-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Combined") { $out = "$root\dist\jinc-$Version-combined-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Focus") { $out = "$root\dist\jinc-$Version-focus-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Retry") { $out = "$root\dist\jinc-$Version-retry-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Consolidated") { $out = "$root\dist\jinc-$Version-consolidated-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Batch") { $out = "$root\dist\jinc-$Version-batch-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Unpin") { $out = "$root\dist\jinc-$Version-unpin-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Relink") { $out = "$root\dist\jinc-$Version-relink-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Poll") { $out = "$root\dist\jinc-$Version-poll-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Quick") { $out = "$root\dist\jinc-$Version-quick-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Fast") { $out = "$root\dist\jinc-$Version-fast-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Dock") { $out = "$root\dist\jinc-$Version-dock-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Stable") { $out = "$root\dist\jinc-$Version-stable-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Compact") { $out = "$root\dist\jinc-$Version-compact-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Paths") { $out = "$root\dist\jinc-$Version-paths-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Maint") { $out = "$root\dist\jinc-$Version-maint-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Recovery") { $out = "$root\dist\jinc-$Version-recovery-win-x64.exe" }
if ($InstallSource -eq "Jinc020-BinBar") { $out = "$root\dist\jinc-$Version-binbar-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Clean") { $out = "$root\dist\jinc-$Version-clean-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Storage") { $out = "$root\dist\jinc-$Version-storage-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Layout") { $out = "$root\dist\jinc-$Version-layout-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Reinstall") { $out = "$root\dist\jinc-$Version-reinstall-win-x64.exe" }
if ($InstallSource -eq "Jinc020-Lean") { $out = "$root\dist\jinc-$Version-lean-win-x64.exe" }
if ($InstallSource -eq "Jinc020-AirTest") { $out = "$root\dist\jinc-$Version-airtest-win-x64.exe" }
if ($Version -eq '0.2.1' -and (Test-Path -LiteralPath $out)) { throw "Preserving existing 0.2.1 artifact: $out" }
$payloadResources = @("/resource:$zip,update.zip")
if ($InstallSource -in 'Jinc020-Consolidated','Jinc020-Retry','Jinc020-Focus','Jinc020-Combined','Jinc020-Online') {
    python "$PSScriptRoot\build-cab.py" $zip $work
    if ($LASTEXITCODE) {throw "Cabinet compression failed"}
    $payloadResources = @("/resource:$work\data.cab,data.cab","/resource:$work\data.index,data.index")
}
$terms = @("/resource:$PSScriptRoot\user-agreement.txt,terms.info",
    "/resource:$root\third_party\notices\Microsoft.WindowsAppSDK.WinUI-license.txt,terms.appsdk",
    "/resource:$root\third_party\notices\Windows-SDK-NET-terms.txt,terms.sdk",
    "/resource:$root\LICENSE,terms.agpl")
$uiSource = (Get-Content -LiteralPath "$PSScriptRoot\UnifiedInstaller.cs" -Encoding UTF8 -Raw).Replace('CERT_DIGEST',$certHash).Replace('MSIX_DIGEST',$pkgHash)
Set-Content -LiteralPath "$work\UnifiedInstaller.cs" -Value $uiSource -Encoding utf8BOM
& $csc @terms /nologo /target:winexe /platform:x64 "/out:$out" "/win32icon:$root\assets\jinc.ico" "/resource:$PSScriptRoot\RepairInterrupted.ps1,RepairInterrupted.ps1" /reference:System.Drawing.dll /reference:System.Windows.Forms.dll /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll "/resource:$work\fresh-setup.exe,setup.exe" @payloadResources "$work\UnifiedInstaller.cs" "$work\Version.cs"
if ($LASTEXITCODE) { throw "C# compiler error $LASTEXITCODE" }
Get-Item $out | Select-Object FullName,Length
Get-FileHash $out
