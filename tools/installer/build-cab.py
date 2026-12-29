"""Build one LZX cabinet from the already verified update ZIP."""
from pathlib import Path, PurePosixPath
import zipfile,sys,subprocess,tempfile,hashlib,os

def build(source,out):
    out=Path(out).resolve()
    with tempfile.TemporaryDirectory(dir=out) as temp, zipfile.ZipFile(source) as archive:
        t=Path(temp)
        lines=['.OPTION EXPLICIT','.Set Cabinet=ON','.Set Compress=ON','.Set CompressionType=LZX','.Set CompressionMemory=21','.Set MaxDiskSize=0','.Set MaxCabinetSize=0','.Set FolderSizeThreshold=0','.Set FolderFileCountThreshold=0','.Set CabinetNameTemplate=data.cab','.Set DiskDirectoryTemplate=.']
        index=[]
        for entry in sorted(archive.infolist(),key=lambda f:(PurePosixPath(f.filename).suffix,f.filename)):
            if entry.is_dir():continue
            if any(c in entry.filename for c in "\t\r\n:") or ".." in PurePosixPath(entry.filename).parts:
                raise ValueError(entry.filename)
            key='p%05d'%len(index)
            data=archive.read(entry)
            (t/key).write_bytes(data)
            index.append(hashlib.sha256(data).hexdigest()+'\t'+entry.filename)
            lines.append(key)
        (t/'files.ddf').write_text('\n'.join(lines)+'\n',encoding='ascii')
        proc=subprocess.run([str(Path(os.environ['SystemRoot'])/'System32/makecab.exe'),'/F','files.ddf'],cwd=t,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        if proc.returncode:raise RuntimeError(proc.stdout[-500:])
        (out/'data.index').write_text('\n'.join(index)+'\n',encoding='utf8')
        (t/'data.cab').replace(out/'data.cab')
        print(len(index),(out/'data.cab').stat().st_size)
if __name__=='__main__':build(*sys.argv[1:])