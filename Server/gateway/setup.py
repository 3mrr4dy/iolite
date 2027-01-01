"""Initialize one installation. No provider, account, model or API key is bundled."""
import getpass
import os
import secrets
import shutil
import sys
from pathlib import Path
import yaml
from plugins.dashboard_auth.basic import hash_password

os.umask(0o077)
home = Path('/opt/data')
config = home/'config.yaml'
source = Path('/opt/iolite')
marker = home/'.iolite-install'
host = os.getenv('IOLITE_HOST','').strip()
if host:
    from hermes_cli.dashboard_auth.pairings import PUBLIC
    if not PUBLIC.fullmatch('https://'+host) or host.endswith(('.localhost','.local','.internal','.ts.net')) or host=='ts.net' or len(host)>253:
        sys.exit('Use a public DNS name without scheme, port or path.')
if config.exists() and not marker.exists():
    sys.exit('Unmanaged configuration. Start in a fresh Compose project.')
if not config.exists():
    if sys.stdin.isatty():
        password = getpass.getpass('Choose your iolite password (12+ characters): ')
        if password != getpass.getpass('Repeat password: '):
            sys.exit('Passwords differ.')
    else:
        password = sys.stdin.readline().rstrip('\r\n')
    if len(password)<12:
        sys.exit('Use at least 12 characters.')
    settings = {
        'dashboard':{'basic_auth':{'username':'owner','password_hash':hash_password(password),'secret':secrets.token_urlsafe(48)}},
        'webapp':{'enabled':True,'host':'0.0.0.0','port':9120},
        'plugins':{'enabled':['usual-bot','mac-tools']},
        'gateway':{'multiplex_profiles':True}
    }
    marker.write_text('1\n')
else:
    settings=yaml.safe_load(config.read_text())
origin=home/'.iolite-phone-origin'
settings['webapp']['public_url']='http://localhost:9120'
if host:
    origin.write_text('https://'+host+'\n')
else:
    origin.unlink(missing_ok=True)
for name in ('mac-tools','usual-bot'):
    installed=home/'plugins'/name
    if installed.is_symlink():
        sys.exit('Unexpected plugin path.')
    shutil.copytree(source/name,installed,dirs_exist_ok=True)
skill=home/'skills/mac-computer-use'
skill.mkdir(parents=True,exist_ok=True)
shutil.copyfile(source/'mac-tools/SKILL.md',skill/'SKILL.md')
temp=home/'.iolite-config.tmp'
temp.write_text(yaml.safe_dump(settings,allow_unicode=True,sort_keys=False))
os.replace(temp,config)
for folder,dirs,files in os.walk(home):
    for name in [folder]+[str(Path(folder)/f) for f in files]:
        os.chown(name,10000,10000,follow_symlinks=False)
print('iolite ready for owner. Your password and chats stay in the Docker volume.')
