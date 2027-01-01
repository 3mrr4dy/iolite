#!/bin/sh
set -eu
i=0
while [ "$i" -lt 90 ]; do
  if docker compose exec -T guard sh -c 'test "$(curl -m 4 -so /dev/null -w "%{http_code}" -H "Host: localhost:9186" http://127.0.0.1:8186/api/auth/me)" = 401 && curl -fsS -m 4 http://127.0.0.1:8080/api/app >/dev/null'; then
    echo 'Open http://localhost:9186 and sign in as owner.'
    exit 0
  fi
  i=$((i+1))
  sleep 4
done
echo 'Still starting. Check docker compose ps and docker compose logs gateway locally.' >&2
exit 1
