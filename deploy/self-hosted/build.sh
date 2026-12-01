#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."

./gradlew --no-daemon :server:api:installDist
mkdir -p build
runtime="$(mktemp -d build/.self-hosted.XXXXXXXX)"
trap 'rm -rf -- "$runtime"' EXIT
mkdir -p "$runtime"/{api,web,bin,second-mind/public}
install -m 0755 "$(node -p process.execPath)" "$runtime/bin/node"
cp -a server/api/build/install/api/. "$runtime/api/"
cp -a apps/web-bff/{package.json,package-lock.json,server.mjs,session-store.mjs,public,db} "$runtime/web/"
cp apps/second-mind/public/{style.css,icon.svg} "$runtime/second-mind/public/"
cp deploy/self-hosted/start.sh "$runtime/"
cp deploy/self-hosted/bootstrap-db.mjs "$runtime/web/"
npm ci --omit=dev --ignore-scripts --prefix "$runtime/web"
git rev-parse HEAD HEAD^{tree} > "$runtime/SOURCE"
rm -rf -- build/self-hosted
mv -- "$runtime" build/self-hosted
