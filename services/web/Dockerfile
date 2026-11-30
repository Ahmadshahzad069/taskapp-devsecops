# syntax=docker/dockerfile:1
# ---------- Stage 1: build the static site ----------
FROM node:24.22.3-alpine3.24 AS build
ARG APP_VERSION=dev
WORKDIR /app
# build.mjs only uses Node built-ins, so no npm install is needed here.
COPY build.mjs ./
COPY public ./public
RUN APP_VERSION=${APP_VERSION} node build.mjs

# ---------- Stage 2: serve with unprivileged nginx ----------
# nginx-unprivileged runs as uid 101 and listens on 8080 (no root needed).
FROM nginxinc/nginx-unprivileged:1.30.6-alpine3.24 AS runtime
COPY --chown=101:101 nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build --chown=101:101 /app/dist /usr/share/nginx/html

USER 101
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/healthz"]
