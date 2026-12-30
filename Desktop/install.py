"""Install an already built and signed release, retaining the previous app for rollback."""
import ctypes
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parents[1]
stage = repo/'build/SharedMac'
src = stage/'dist/Usual Bot.app'
dest = Path('/Applications/Usual Bot.app')
expected = 'dev.usualbot.local.UsualBot'
def verify(app):
    assert app.is_dir() and not app.is_symlink()
    subprocess.run(['codesign','--verify','--strict','--deep',app],check=True)
    info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
    assert info['CFBundleIdentifier']==expected
    return info

if not __debug__:
    raise RuntimeError("Verification must be enabled")
if len(sys.argv) != 2:
    raise SystemExit("Usage: python3 Desktop/install.py CURRENT_CF_BUNDLE_VERSION")
old=verify(dest)
new=verify(src)
assert new.get('UsualDesktop') == 'WebKit'
assert (src/'Contents/Resources/Web/index.html').is_file()
assert old['CFBundleVersion']==sys.argv[1], 'Unexpected version at destination'
assert new['UsualLocalRevision']==subprocess.check_output(['git','-C',repo,'rev-parse','HEAD'],text=True).strip()
assert old['CFBundleVersion'] < new['CFBundleVersion']
backup=stage/('installed-'+old['CFBundleVersion']+'.app')
assert not backup.exists()
def ditto(a,b):
    subprocess.run(['ditto',a,b],check=True)
    assert verify(b)==verify(a)
ditto(dest,backup)
with tempfile.TemporaryDirectory(prefix='.usualbot-install-',dir=dest.parent) as d:
    copy=Path(d)/dest.name
    ditto(src,copy)
    assert verify(dest)==old
    swap=ctypes.CDLL(None,use_errno=True).renamex_np
    def exchange():
        if swap(os.fsencode(copy),os.fsencode(dest),2):
            raise OSError(ctypes.get_errno(),'Could not exchange app bundles')
    exchange()
    try:
        assert verify(dest)==new
    except BaseException:
        exchange()
        raise
print('Verified',dest,new['UsualLocalRevision'],new['CFBundleVersion'],'previous',backup)
