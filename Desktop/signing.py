"""Preserve the macOS identity of an existing certificate-signed installation."""
from pathlib import Path
import subprocess
import hashlib
import os


def signing_identity():
    override = os.environ.get('IOLITE_MAC_SIGNING_IDENTITY')
    if override:
        return override
    # Public DER certificate only. The non-exportable signing key stays in Keychain.
    local = Path.home() / 'Library/Application Support/iolite/Signing/iolite-local.cer'
    if local.is_file():
        return hashlib.sha1(local.read_bytes()).hexdigest().upper()
    return '-'


def requirement(bundle):
    info = subprocess.check_output(
        ['codesign', '--display', '--verbose', '-r-', bundle],
        text=True, stderr=subprocess.STDOUT).splitlines()
    # Ad hoc requirements pin one exact build. Let it migrate to a certificate.
    if 'Signature=adhoc' in info:
        return None
    for line in info:
        if line.lstrip('# ').startswith('designated => '):
            return line.split('designated => ', 1)[1]
    raise SystemExit(f'Cannot verify the signing identity of {bundle.name}.')


def verify_upgrade(current: Path, candidate: Path):
    for subpath in ('.', 'Contents/XPCServices/MacUserCommands.xpc', 'Contents/XPCServices/MacCommands.xpc'):
        previous = current / subpath
        if not previous.exists():
            continue
        rule = requirement(previous)
        if rule is None:
            continue
        result = subprocess.run(['codesign', '--verify', '--strict', '-R=' + rule, candidate / subpath])
        if result.returncode:
            raise SystemExit(f'{previous.name} would change identity. Rebuild with the same signing identity.')
