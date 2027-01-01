FROM nousresearch/hermes-agent:v1.1.0@sha256:33935c28e77a282086c6e976adb9887221b846fa7f8ef775a93b8b5d47f0c84e
COPY --chmod=0644 Server/gateway/pairings.py /opt/hermes/hermes_cli/dashboard_auth/pairings.py
COPY Server/gateway /opt/iolite
COPY Integrations/usual-bot /opt/iolite/usual-bot
RUN set -eu; for patch in install-pairing connector-accounts retention mac-surface; do \
    /opt/hermes/.venv/bin/python -B /opt/iolite/$patch.py; done
