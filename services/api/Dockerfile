# syntax=docker/dockerfile:1
# ---------- Stage 1: install production dependencies ----------
FROM node:26.13.1-alpine3.24 AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && npm cache clean --force

# ---------- Stage 2: minimal runtime ----------
FROM node:26.13.1-alpine3.24 AS runtime
ARG APP_VERSION=dev
ENV NODE_ENV=production \
    PORT=3000 \
    APP_VERSION=${APP_VERSION}

# npm/npx/corepack are not needed at runtime; removing them shrinks the
# image and removes their bundled dependencies from the attack surface.
# Security patches newer than the base image (Trivy stage 10): OpenSSL
# CVE-2026-124709 is fixed in 3.5.9-r2. Pinned; drop once the base image
# is rebuilt with it (see SECURITY.md).
RUN apk add --no-cache libcrypto3=3.5.9-r2 libssl3=3.5.9-r2

RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
           /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack /opt/yarn* /usr/local/bin/yarn*

WORKDIR /app
COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src

# Run as the unprivileged "node" user (uid 1000) shipped with the image.
USER node
EXPOSE 3000

HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

CMD ["node", "src/server.js"]
