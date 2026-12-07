# syntax=docker/dockerfile:1
# ---------- Stage 1: build the static site ----------
FROM node:26.14.0-alpine3.24 AS build
ARG APP_VERSION=dev
WORKDIR /app
# build.mjs only uses Node built-ins, so no npm install is needed here.
COPY build.mjs ./
COPY public ./public
RUN APP_VERSION=${APP_VERSION} node build.mjs

# ---------- Stage 2: serve with unprivileged nginx ----------
# nginx-unprivileged runs as uid 101 and listens on 8080 (no root needed).
FROM nginxinc/nginx-unprivileged:1.30.6-alpine3.24 AS runtime

# The upstream image (last rebuilt 2026-10-19) lags behind Alpine's security
# fixes, and Trivy (stage 10) found 26 HIGH/CRITICAL CVEs with fixes
# available. Remove the optional nginx modules we do not use (they pin the
# old nginx and pull in libxml2/libxslt/expat), then install exactly the
# patched versions (pinned, see SECURITY.md). Drop this block once the base
# image is rebuilt with these fixes.
USER root
RUN apk del --no-cache \
      nginx-module-geoip nginx-module-image-filter nginx-module-njs nginx-module-xslt \
 && apk add --no-cache \
      brotli-libs=1.2.1-r0 \
      curl=8.23.0-r0 libcurl=8.23.0-r0 \
      musl=1.2.6-r3 musl-utils=1.2.6-r3 \
      nginx=1.30.8-r1 \
      zlib=1.4-r0 \
      libssl3=3.5.9-r2 libcrypto3=3.5.9-r2

# Files stay owned by root and are only readable by the nginx user (uid 101),
# so the running process cannot modify its own config or site content.
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html

USER 101
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/healthz"]
