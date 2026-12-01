#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."

version=26.8.2
digest=dd124787283918bc597628887168333465ee2a811a389e0003569e52be7e487f
archive=$(mktemp "${TMPDIR:-/tmp}/whitehat-keycloak.XXXXXX")
trap 'rm -f -- "$archive"' EXIT
curl --fail --silent --show-error --location --retry 3 \
  "https://github.com/keycloak/keycloak/releases/download/$version/keycloak-$version.tar.gz" --output "$archive"
if command -v shasum >/dev/null 2>&1; then
  checksum=$(shasum -a 256 < "$archive")
elif command -v sha256sum >/dev/null 2>&1; then
  checksum=$(sha256sum < "$archive")
else
  echo 'Install shasum or sha256sum to verify the Keycloak archive.' >&2
  exit 1
fi
if [[ ${checksum%%[[:space:]]*} != "$digest" ]]; then
  echo 'Keycloak archive checksum verification failed.' >&2
  exit 1
fi
mkdir -p build
runtime="$(mktemp -d build/.whitehat-idp.XXXXXXXX)"
trap 'rm -rf -- "$archive" "$runtime"' EXIT
tar -xzf "$archive" --strip-components=1 -C "$runtime"
KC_DB=postgres bash "$runtime/bin/kc.sh" build
rm -rf -- build/whitehat-idp
mv -- "$runtime" build/whitehat-idp
