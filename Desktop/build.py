#!/usr/bin/env python3
"""Package one signed local macOS app with the same React entry as the website."""
import argparse
import datetime
import os
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path
from signing import signing_identity

source = Path(__file__).resolve().parent
root = source.parent
stage = root/'build'/'SharedMac'
stage.mkdir(parents=True, exist_ok=True)
args = argparse.ArgumentParser()
args.add_argument('--checks', action='store_true', help='Build isolated UI test bundle')
args.add_argument('--public', action='store_true', help='Portable ad hoc build with its own container and no operator configuration')
opts = args.parse_args()
qa = opts.checks
if opts.public and qa:
    args.error('Choose one package')
if opts.public:
    if any((root/'Web').glob('.env*')) or (root/'Web/src/theme/fonts/whatsapp-sans.woff2').exists():
        args.error('Use an unconfigured source archive for publication')
    for key in list(os.environ):
        if key.startswith(('VITE_', 'IOLITE_', 'USUALBOT_')):
            del os.environ[key]
    os.environ['USUALBOT_VERSION'] = '0.3.0'
    os.environ['IOLITE_PUBLIC_PACKAGE'] = '1'

name = 'iolite QA' if qa else 'iolite'
identity = '-' if opts.public else signing_identity()
if identity == '-' and not qa:
    print('Local ad hoc signature. macOS may require new Accessibility and Screen Recording grants after installation.', flush=True)
identifier = 'dev.usualbot.local.desktopchecks' if qa else 'dev.usualbot.local.UsualBot'

if opts.public:
    identifier = 'app.iolite.desktop'

def run(*cmd, cwd=root, **kw):
    subprocess.run(cmd, check=True, cwd=cwd, **kw)

with tempfile.TemporaryDirectory(dir=stage) as tmp:
    work = Path(tmp)
    app = work/(name+'.app')
    resources = app/'Contents/Resources'
    resources.mkdir(parents=True)
    binary = app/'Contents/MacOS'/('UsualBot' if qa else 'iolite')
    binary.parent.mkdir()
    flags = ['-D', 'DESKTOP_CHECKS', source/'Tests/HeaderChecks.swift', source/'Tests/SettingsChecks.swift', source/'Tests/DraftIntakeChecks.swift'] if qa else []
    if opts.public:
        flags += ['-D', 'PUBLIC_IOLITE', '-debug-prefix-map', str(root)+'=/src']
    run('taskpolicy', '-c', 'utility', 'swiftc', '-swift-version', '5', '-O', '-j', '1',
        '-parse-as-library', *flags, *sorted(source.glob('*.swift')), source/'Tests/Checks.swift', '-o', binary)
    with (stage/'web-build.log').open('w') as log:
        run('taskpolicy', '-c', 'utility', 'node_modules/.bin/vite', 'build',
            '--base=usualassets://bundle/', '--outDir', resources/'Web', '--sourcemap', 'false',
            cwd=root/'Web', stdout=log, stderr=subprocess.STDOUT,
            env=dict(os.environ, GOMAXPROCS='1', RAYON_NUM_THREADS='1'))
    web = resources/'Web'
    # Dock icons and updates are native. Do not fetch a web manifest or favicon.
    entry = web/'index.html'
    entry.write_text('\n'.join(line for line in entry.read_text().splitlines()
                               if not any(f'rel="{rel}"' in line for rel in ('manifest','icon','apple-touch-icon'))))
    if not any((web/'assets').glob('whatsapp-sans-*.woff2')):
        print('Optional local Arabic font is absent. Using the system font.')
    for path in web.rglob('*.map'):
        path.unlink()
    icons = work/'AppIcon.iconset'
    icons.mkdir()
    # These Mac exports already contain the tile, shadow and outer margin.
    # The opaque ios-1024.png in the same catalog is for the iPhone only.
    catalog = root/'App/Assets.xcassets'/('AppIconDev.appiconset' if qa else 'AppIcon.appiconset')
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            icon = catalog/f'icon-{size*scale}.png'
            shutil.copyfile(icon, icons/f'icon_{size}x{size}{"@2x" if scale==2 else ""}.png')
    run('iconutil','--convert','icns',icons,'--output',resources/'AppIcon.icns')
    shutil.copyfile(source/'IoTemplate.svg', resources/'IoTemplate.svg')
    base = plistlib.loads((root/'Config/Info.plist').read_bytes())
    build = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d%H%M%S')
    version = next(line.split('=')[1].strip() for line in (root/'Config/Shared.xcconfig').read_text().splitlines()
                   if line.startswith('MARKETING_VERSION'))
    version = os.environ.get('USUALBOT_VERSION') or version
    info = dict(CFBundleIdentifier=identifier, CFBundleName=name, CFBundleDisplayName=name,
        CFBundleExecutable=binary.name, CFBundlePackageType='APPL', CFBundleIconFile='AppIcon',
        CFBundleVersion=build, CFBundleShortVersionString=version, CFBundleDevelopmentRegion='en',
        CFBundleInfoDictionaryVersion='6.0', LSMinimumSystemVersion='26.0', NSHighResolutionCapable=True,
        NSPrincipalClass='NSApplication', LSApplicationCategoryType='public.app-category.productivity',
        NSMicrophoneUsageDescription='Record a voice note or dictate a message when you choose the microphone.',
        NSLocalNetworkUsageDescription='Connect to your private Hermes gateway.',
        NSHumanReadableCopyright='An independent app, not made by, affiliated with or endorsed by Nous Research.',
        UsualLocalRevision='public-0.3.0' if opts.public else subprocess.check_output(['git','rev-parse','HEAD'],cwd=root,text=True).strip(),
        UsualDesktop='WebKit')
    if not qa:
        info['NSServices'] = base['NSServices']
        info['NSServices'][0]['NSSendTypes'] = ['public.utf8-plain-text']
        info['CFBundleURLTypes'] = [dict(CFBundleURLName='iolite chat link', CFBundleURLSchemes=['iolite' if opts.public else 'usualbot'])]
    (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    run(source/'CommandService/build.sh', app, identifier, build, identity)
    ent = plistlib.loads((root/'Config/UsualBot-macOS.entitlements').read_bytes())
    ent['com.apple.security.files.bookmarks.app-scope'] = True
    for key in ('com.apple.security.application-groups','com.apple.security.network.server'):
        ent.pop(key, None)
    (work/'sandbox.plist').write_bytes(plistlib.dumps(ent))
    run('codesign','--force','--sign',identity,'--options','runtime','--entitlements',work/'sandbox.plist',app)
    run('codesign','--verify','--strict','--deep',app)
    dest = stage/'dist'
    dest.mkdir(exist_ok=True)
    target = dest/app.name
    if target.exists():
        target.rename(work/'old.app')
    app.rename(target)
    print(target,build)
