"""Install an already built and signed release, retaining the previous app for rollback."""
import ctypes
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path
from signing import verify_upgrade

repo = Path(__file__).resolve().parents[1]
stage = repo/'build/SharedMac'
src = stage/'dist/iolite.app'
dest = Path('/Applications/iolite.app')
legacy = dest.with_name('Usual Bot.app')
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
if os.path.lexists(legacy) and os.path.lexists(dest):
    raise SystemExit("Both app names are installed. Keep one verified copy before updating.")
current = legacy if os.path.lexists(legacy) else dest
old=verify(current)
new=verify(src)
verify_upgrade(current,src)
assert new.get('UsualDesktop') == 'WebKit'
assert new['CFBundleDisplayName'] == new['CFBundleName'] == 'iolite'
assert (src/'Contents/Resources/Web/index.html').is_file()
assert old['CFBundleVersion']==sys.argv[1], 'Unexpected version at destination'
assert new['UsualLocalRevision']==subprocess.check_output(['git','-C',repo,'rev-parse','HEAD'],text=True).strip()
assert old['CFBundleVersion'] < new['CFBundleVersion']
backup=stage/('installed-'+old['CFBundleVersion']+'.app')
assert not backup.exists()
def ditto(a,b):
    subprocess.run(['ditto',a,b],check=True)
    assert verify(b)==verify(a)
ditto(current,backup)
with tempfile.TemporaryDirectory(prefix='.usualbot-install-',dir=dest.parent) as d:
    copy=Path(d)/dest.name
    ditto(src,copy)
    assert verify(current)==old
    rename=ctypes.CDLL(None,use_errno=True).renamex_np
    # macOS renamex_np: swap atomically, then refuse any new occupant of the new name.
    RENAME_SWAP, RENAME_EXCL = 2, 4
    def move(a, b, flags):
        if rename(os.fsencode(a),os.fsencode(b),flags):
            raise OSError(ctypes.get_errno(),f'Could not move {a} to {b}')
    def exchange():
        move(copy, current, RENAME_SWAP)
    exchange()
    renamed = False
    try:
        if current != dest:
            move(current, dest, RENAME_EXCL)
            renamed = True
        assert verify(dest)==new
    except BaseException:
        if renamed:
            move(dest, current, RENAME_EXCL)
        exchange()
        raise
print('Verified',dest,new['UsualLocalRevision'],new['CFBundleVersion'],'previous',backup)
