"""Render the single trusted hostname and the exact inline script digest. No environment secrets."""
from pathlib import Path
import sys, re, hashlib, base64, os
folder=Path(__file__).resolve().parent
def render(host):
    label = r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
    if (len(host)>253 or not re.fullmatch(rf'(?:{label}\.)+[a-z][a-z0-9-]{{0,61}}[a-z0-9]',host)
            or host.endswith(('.localhost','.local','.internal','.ts.net')) or host=='ts.net'):
        raise ValueError('Invalid public host')
    source=(folder/'login.html').read_bytes()
    script,=re.findall(rb'<script>(.*?)</script>',source,re.S)
    digest=base64.b64encode(hashlib.sha256(script).digest()).decode()
    conf=(folder/'public.conf.in').read_text().replace('@@HOST@@',host).replace('@@HASH@@',digest)
    if '@@' in conf:raise ValueError('Missing setting')
    return conf
if __name__=='__main__':
    config=render(sys.argv[1])
    path=folder/'public.conf'
    if path.is_symlink():raise ValueError('Invalid target')
    path.write_text(config)
    for file in (path,folder/'login.html'):
        os.chmod(file,0o644)
