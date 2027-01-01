@echo off
setlocal
cd /d "%~dp0"
docker compose version || goto :failed
docker compose ps -q gateway | findstr . >NUL && goto :open
docker compose config | findstr /R "VITE_USUALBOT_PHONE_ORIGIN:.*https://[a-z0-9]" >NUL && set COMPOSE_PROFILES=mobile
docker compose build || goto :failed
docker compose run --rm --no-deps setup || goto :failed
docker compose up --no-build -d || goto :failed
powershell -NoProfile -Command "foreach ($i in 1..90) {if ((curl.exe -m 5 -s -o NUL -w '%%{http_code}' http://localhost:9186/api/auth/me) -eq '401') {exit 0}; Start-Sleep 4};exit 1" || goto :failed
:open
start "" http://localhost:9186
exit /b 0
:failed
echo Check Docker Desktop and docker compose ps.
pause
exit /b 1
