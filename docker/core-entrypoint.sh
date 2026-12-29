#!/bin/sh
# Applies pending Prisma migrations, then starts the Lunal API server.
set -eu

cd /app/core

echo "[core] applying database migrations..."
./node_modules/.bin/prisma migrate deploy

echo "[core] starting server on port ${PORT:-4000}..."
exec node dist/index.js
