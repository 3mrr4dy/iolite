FROM nousresearch/hermes-agent:v1.1.0@sha256:33935c28e77a282086c6e976adb9887221b846fa7f8ef775a93b8b5d47f0c84e AS render
COPY Server/remote /tmp/edge
ARG IOLITE_HOST
RUN /opt/hermes/.venv/bin/python -IB /tmp/edge/prepare.py "$IOLITE_HOST"
FROM nginx:1.27-alpine@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10
COPY --from=render /tmp/edge/public.conf /etc/nginx/nginx.conf
COPY --from=render /tmp/edge/login.html /etc/nginx/login.html
ENTRYPOINT ["nginx","-g","daemon off;"]
