# syntax=docker/dockerfile:1
# Lunal core (API). Build from the repository root:
#   docker build -f docker/core.Dockerfile -t lunal-core .

FROM node:22-bookworm-slim AS build

ENV PNPM_HOME=/pnpm \
    PATH=/pnpm:$PATH \
    npm_config_fetch_retries=5 \
    npm_config_fetch_timeout=120000 \
    npm_config_network_concurrency=8
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates openssl \
 && rm -rf /var/lib/apt/lists/* \
 && npm install -g pnpm@10.27.0

WORKDIR /app

# Manifests first so dependency installation is cached until the lockfile changes.
# Every workspace package.json is copied because pnpm resolves the whole workspace
# against pnpm-lock.yaml, even when installing only a few packages.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY shared/package.json shared/tsconfig.json ./shared/
COPY shared/src ./shared/src
COPY core/package.json core/tsconfig.json core/prisma.config.ts ./core/
COPY core/prisma ./core/prisma
COPY web/package.json ./web/
COPY daemon/package.json ./daemon/
COPY cli/package.json ./cli/
COPY landing/package.json ./landing/
COPY mobile/package.json ./mobile/

# core's postinstall runs `prisma generate`, which does not need a database.
RUN pnpm install --frozen-lockfile --filter core... --filter @lunal/shared...

COPY shared ./shared
COPY core ./core

# Generate the Prisma client without a live database (same as CI does for builds).
ENV PRISMA_GENERATE_ONLY=1
RUN pnpm --filter @lunal/shared build && pnpm --filter core build


FROM node:22-bookworm-slim AS runtime

ENV NODE_ENV=production \
    PORT=4000

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates openssl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# pnpm's node_modules are symlinks into /app/node_modules/.pnpm, so keep the
# /app/<package>/node_modules layout intact when copying.
COPY --from=build /app/package.json ./package.json
COPY --from=build /app/pnpm-workspace.yaml ./pnpm-workspace.yaml
COPY --from=build /app/node_modules ./node_modules

COPY --from=build /app/shared/package.json ./shared/package.json
COPY --from=build /app/shared/node_modules ./shared/node_modules
COPY --from=build /app/shared/dist ./shared/dist

COPY --from=build /app/core/package.json ./core/package.json
COPY --from=build /app/core/node_modules ./core/node_modules
COPY --from=build /app/core/dist ./core/dist
COPY --from=build /app/core/assets ./core/assets
COPY --from=build /app/core/prisma ./core/prisma
COPY --from=build /app/core/prisma.config.ts ./core/prisma.config.ts

COPY docker/core-entrypoint.sh /usr/local/bin/core-entrypoint.sh
RUN chmod +x /usr/local/bin/core-entrypoint.sh

WORKDIR /app/core
USER node
EXPOSE 4000

ENTRYPOINT ["/usr/local/bin/core-entrypoint.sh"]
