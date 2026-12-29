"""Build the desktop payload without optional plugin binaries or private fonts."""
from pathlib import Path
import shutil, hashlib, json, zipfile
root = Path.cwd()
version = '0.2.0'
payload = root/'dist/Jinc020-Online'
core = 'native/build/stable020/Jinc.exe'
zip_path = root/'native/build/jinc020-online-update.zip'
if payload.exists() or zip_path.exists():
    raise FileExistsError('Use an empty output directory')
payload.mkdir()
shutil.copytree(root/'dist/Settings020-Online',payload/'Settings',ignore=shutil.ignore_patterns('*.pdb','*.binlog','*.user'))
for rel in ['LICENSE','ACKNOWLEDGMENTS.md']:
 if not (root/rel).is_file(): raise FileNotFoundError(rel)
for candidate in payload.rglob('*'):
 if candidate.suffix.lower() in {'.key','.pem','.p12','.pfx','.user','.log','.binlog','.dmp','.pdb'}:
  raise RuntimeError(f'Unexpected release file: {candidate.name}')
shutil.copytree(root/'locales',payload/'locales')
for src,dest in [(core,'Jinc.exe'),('LICENSE','LICENSE'),('ACKNOWLEDGMENTS.md','ACKNOWLEDGMENTS.md'),('tools/Uninstall.ps1','Uninstall.ps1'),('tools/Update.ps1','Settings/Update.ps1')]:
 shutil.copy2(root/src,payload/dest)
shutil.copytree(root/'third_party/notices',payload/'ThirdPartyNotices')
for name in ['user-agreement.txt','user-agreement.en.txt','privacy-policy.txt','privacy-policy.en.txt']:
 shutil.copy2(root/'tools/installer'/name,payload/name)
docs=payload/'Documents'
docs.mkdir()
for name in ['LICENSE','ACKNOWLEDGMENTS.md','user-agreement.txt','user-agreement.en.txt','privacy-policy.txt','privacy-policy.en.txt','ThirdPartyNotices']:
 (payload/name).rename(docs/name)
assert sorted(p.name for p in (payload/'Settings/Fonts').glob('*.otf'))==[]
assert not (payload/'Settings/Jinc.AirOutput.exe').exists()
for f in payload.rglob('*'):
 if f.suffix.lower() in {'.ttf','.otf','.ttc','.woff','.woff2'}:
  raise RuntimeError('Unexpected font outside Settings/Fonts: '+str(f))
settings=payload/'Settings'
for name in ['Runtime','Help','Maintenance']:
 (settings/name).mkdir()
for f in list(settings.iterdir()):
 if f.name in ('Runtime','Help','Maintenance','Fonts'): continue
 group='Help' if f.name in ('Credits.html','Design.html') else 'Maintenance' if f.name=='Update.ps1' else 'Runtime'
 f.rename(settings/group/f.name)
assert (settings/'Runtime/Jinc.Settings.exe').is_file()
assert (settings/'Maintenance/Update.ps1').is_file()
shutil.copy2(root/'tools/installer/Storage.ps1',payload/'Settings/Maintenance/Storage.ps1')
shutil.copy2(root/'tools/installer/CompactRuntime.ps1',payload/'Settings/Maintenance/CompactRuntime.ps1')
files=[{'path':str(p.relative_to(payload)).replace('/','\\'),'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(payload.rglob('*')) if p.is_file()]
(payload/'package-manifest.json').write_text(json.dumps({'schema':1,'version':version,'files':files},ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
print('Package files:',len(files))
identity=root/'dist/notification-identity'
with zipfile.ZipFile(zip_path,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
 script=(root/'tools/installer/ApplyLocalUpdate.ps1').read_bytes()
 script=script.replace(b'# POST_INSTALL_MAINTENANCE',br'''try {
        $helper=Join-Path $root 'Settings\Runtime\Jinc.Settings.exe'
        if ((Get-FileHash -LiteralPath $helper).Hash -eq (Get-FileHash -LiteralPath "$pkg\Settings\Runtime\Jinc.Settings.exe").Hash) {
            Start-Process -FilePath $helper -WorkingDirectory $env:USERPROFILE -ArgumentList '--cleanup-expired' -WindowStyle Hidden
        }
    } catch { Write-Warning $_.Exception.Message }''')
 z.writestr('ApplyLocalUpdate.ps1',script)
 for p in payload.rglob('*'):
  if p.is_file():z.write(p,'payload/'+p.relative_to(payload).as_posix())
 for name in ['NotificationIdentity.ps1','TrustNotifications.ps1']:
  z.write(root/'tools/installer'/name,'notification/'+name)
 for name in ['Notifications.cer','Notifications.msix']:
  z.write(identity/name,'notification/'+name)
 z.writestr('notification/hashes.json',json.dumps({'certificate':hashlib.sha256((identity/'Notifications.cer').read_bytes()).hexdigest().upper(),'package':hashlib.sha256((identity/'Notifications.msix').read_bytes()).hexdigest().upper()}))
print('ZIP bytes:',zip_path.stat().st_size)


