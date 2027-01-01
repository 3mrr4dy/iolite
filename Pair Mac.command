#!/bin/bash
# Optional local Computer Use. A fresh installation has no paired computer.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
base="$HOME/Library/Containers/app.iolite.desktop/Data/Library/Application Support/UsualBot"
if [[ ! -d "$HOME/Library/Containers/app.iolite.desktop/Data/Library" ]]; then
  echo 'Open the Mac app and sign in first.' >&2
  exit 1
fi
echo 'Allow this iolite installation to request actions from the Mac app?'
echo 'You can review permissions in Settings → Mac Access.'
read -r -p 'Type PAIR to continue: ' reply
[[ "$reply" = PAIR ]] || exit 0
mkdir -p "$base"
test ! -L "$base"
gateway=$(docker compose exec -T web node --input-type=module <<'JS'
const {gateways} = await (await fetch('http://127.0.0.1:8080/api/app')).json()
if (gateways.length!==1 || !gateways[0].signedIn || gateways[0].address!=='http://127.0.0.1:9120') throw Error('Sign in to iolite first.')
console.log(gateways[0].id)
JS
)
[[ "$gateway" =~ ^[A-Za-z0-9_-]{1,128}$ ]]
pair="$base/paired-mac.json"
if [[ -f "$pair" ]]; then
  test ! -L "$pair"
  [[ "$(plutil -extract gateway raw "$pair")" = "$gateway" ]] || { echo 'This Mac already has another pairing.' >&2;exit 1; }
else
  token=$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\n')
  [[ "$token" =~ ^[A-Za-z0-9_-]{43}$ ]]
  tmp=$(mktemp "$base/pair.XXXXXXXX")
  trap 'rm -f "$tmp"' EXIT
  printf '{"gateway":"%s","token":"%s"}' "$gateway" "$token" > "$tmp"
  ln "$tmp" "$pair"
  rm -f "$tmp"
fi
chmod 600 "$pair"
# Pass the token over stdin only. Never print it or put it in an argument.
plutil -extract token raw -o - "$pair" | docker compose exec -u 10000 -T gateway /opt/hermes/.venv/bin/python -IB -c '
from pathlib import Path
import os,re,sys,secrets
os.umask(0o077)
p=Path("/opt/data/work-context/mac-pair.token")
p.parent.mkdir(mode=0o700,exist_ok=True)
if p.resolve()!=p:sys.exit("Unexpected path")
candidate=sys.stdin.read().strip()
if not re.fullmatch("[a-zA-Z0-9_-]{43}",candidate):sys.exit("Invalid pairing")
if not p.exists():
    with p.open("x") as f:f.write(candidate)
if not secrets.compare_digest(p.read_text().strip(),candidate):sys.exit("Another Mac is paired")
'
echo 'Paired. Quit and reopen iolite to use your Mac permissions.'
