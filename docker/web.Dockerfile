# syntax=docker/dockerfile:1
# Lunal web app (static Vite build served by nginx, which also proxies /api to core).
# Build from the repository root:
#   docker build -f docker/web.Dockerfile \
#     --build-arg VITE_CLERK_PUBLISHABLE_KEY=pk_... -t lunal-web .

FROM node:22-bookworm-slim AS build

ENV PNPM_HOME=/pnpm \
    PATH=/pnpm:$PATH \
    npm_config_fetch_retries=5 \
    npm_config_fetch_timeout=120000 \
    npm_config_network_concurrency=8
RUN npm install -g pnpm@10.27.0

WORKDIR /app

# Vite inlines these at build time. VITE_API_URL defaults to /api (same origin),
# which the nginx container proxies to the core service.
ARG VITE_API_URL=/api
ARG VITE_CLERK_PUBLISHABLE_KEY
ARG VITE_CLERK_PROXY_URL=
ENV VITE_API_URL=$VITE_API_URL \
    VITE_CLERK_PUBLISHABLE_KEY=$VITE_CLERK_PUBLISHABLE_KEY \
    VITE_CLERK_PROXY_URL=$VITE_CLERK_PROXY_URL

# Manifests and install-time sources first, so this layer is cached until the lockfile changes.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY shared/package.json shared/tsconfig.json ./shared/
COPY shared/src ./shared/src
COPY web/package.json ./web/package.json
COPY web/scripts ./web/scripts
COPY core/package.json ./core/
COPY daemon/package.json ./daemon/
COPY cli/package.json ./cli/
COPY landing/package.json ./landing/
COPY mobile/package.json ./mobile/

RUN pnpm install --frozen-lockfile --filter web...

COPY shared ./shared
COPY web ./web

RUN pnpm --filter @lunal/shared build && pnpm --filter web build


FROM nginx:alpine AS runtime

COPY docker/web.nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/web/dist /usr/share/nginx/html

EXPOSE 80
