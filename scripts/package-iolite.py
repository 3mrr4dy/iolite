"""Pack tracked server inputs and an optional clean public Mac build. Never recurse over the checkout."""
import argparse
import hashlib
import plistlib
import re
import stat
import tarfile
import io
import subprocess
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

root=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser()
parser.add_argument('output',type=Path)
parser.add_argument('--mac',type=Path,help="iolite.app built with Desktop/build.py --public")
args=parser.parse_args()
args.output.mkdir(parents=True,exist_ok=True)

def tracked(*args):
    return subprocess.check_output(['git',*args],cwd=root)

parts=['Server','compose.yaml','start','Start iolite.command','Start iolite.cmd','Pair Mac.command',
       'LICENSE','UPSTREAM.md','Config/Shared.xcconfig','Integrations/usual-bot','Web/Dockerfile','Web/.npmrc',
       'Web/index.html','Web/package.json','Web/pnpm-lock.yaml','Web/public','Web/src','Web/shared',
       'Web/vendor','Web/server','Web/tsconfig.json','Web/tsconfig.server.json','Web/vite.config.ts',
       'Packages/UsualUI/Sources/UsualUI/Resources','.dockerignore']
files={}
for item in tracked('ls-tree','-r','-z','HEAD','--',*parts).split(b'\0'):
    if not item:continue
    header,name=item.split(b'\t',1)
    mode,kind,oid=header.split()
    if mode not in (b'100644',b'100755') or kind!=b'blob': raise RuntimeError('Unsupported release entry')
    name=name.decode()
    if re.search(r'(^|/)(\.env.*|.*\.(p12|pfx|key|pem|jks|mobileprovision|woff2|sqlite|db|log))$',name,re.I):
        raise ValueError('Unexpected local configuration')
    files[name]=(oid.decode(),0o755 if mode==b'100755' else 0o644)

with tarfile.open(fileobj=io.BytesIO(tracked('archive','--format=tar','HEAD','--',*parts))) as export:
    contents={f.name:export.extractfile(f).read() for f in export if f.isfile()}
if contents.keys()!=files.keys():raise ValueError('Incomplete archive')

def put(z,name,mode,contents):
    from zipfile import ZipInfo
    entry=ZipInfo('iolite/'+name, (2027,1,1,0,0,0))
    entry.create_system=3
    entry.external_attr=(stat.S_IFREG|mode)<<16
    z.writestr(entry,contents,compress_type=ZIP_DEFLATED)

def make(name,app=None):
    path=args.output/name
    with ZipFile(path,'w') as z:
        for dest,(oid,mode) in files.items():
            data=contents[dest]
            put(z,dest,mode,data)
            if dest=='Server/README.md':put(z,'START-HERE.md',0o644,data)
        if app:
            info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
            if info['CFBundleIdentifier']!='app.iolite.desktop' or info['UsualLocalRevision']!='public-0.3.0':
                raise ValueError('Build the public Mac target')
            subprocess.run(['codesign','--verify','--strict','--deep',app],check=True)
            for f in sorted(app.rglob('*')):
                if f.is_symlink():raise ValueError('Unexpected link')
                if f.is_file():put(z,'iolite.app/'+f.relative_to(app).as_posix(),0o755 if f.stat().st_mode&0o111 else 0o644,f.read_bytes())
    print(name,hashlib.sha256(path.read_bytes()).hexdigest())

make('iolite-Server.zip')
if args.mac:make('iolite-macOS-Apple-Silicon.zip',args.mac)
