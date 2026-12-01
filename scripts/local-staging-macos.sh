#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

if [[ $(uname -s) != Darwin ]]; then
  echo 'On Linux, use bash scripts/local-staging.sh.' >&2
  exit 2
fi
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --install-deps ) ]]; then
  echo 'Usage: bash scripts/local-staging-macos.sh [--install-deps]' >&2
  exit 2
fi

brew_bin=$(command -v brew || true)
for cellar in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [[ -z $brew_bin && -x $cellar ]]; then brew_bin=$cellar; fi
done
if [[ $# -eq 1 ]]; then
  if [[ -z $brew_bin ]]; then
    echo 'Homebrew was not found. Install it from https://brew.sh/ or use existing JDK, Node and PostgreSQL installations.' >&2
    exit 2
  fi
  "$brew_bin" install openjdk@21 node@24 postgresql@16
fi

if [[ -n $brew_bin ]]; then
  jdk_prefix=$("$brew_bin" --prefix openjdk@21 2>/dev/null || true)
  node_prefix=$("$brew_bin" --prefix node@24 2>/dev/null || true)
  postgres_prefix=$("$brew_bin" --prefix postgresql@16 2>/dev/null || true)
  brew_jdk="$jdk_prefix/libexec/openjdk.jdk/Contents/Home"
  if [[ -n $jdk_prefix && -x "$brew_jdk/bin/javac" ]]; then export JAVA_HOME="$brew_jdk"; fi
  if [[ -n $node_prefix && -x "$node_prefix/bin/node" ]]; then export PATH="$node_prefix/bin:$PATH"; fi
  if [[ -n $postgres_prefix && -x "$postgres_prefix/bin/pg_ctl" ]]; then export WH_LOCAL_PG_BIN="$postgres_prefix/bin"; fi
fi

has_java_21() {
  [[ -n ${JAVA_HOME:-} && -x "$JAVA_HOME/bin/javac" ]] || return 1
  local version
  version=$("$JAVA_HOME/bin/javac" -version 2>&1) || return 1
  [[ $version == 'javac 21' || $version == 'javac 21.'* ]]
}
if ! has_java_21; then
  JAVA_HOME=$(/usr/libexec/java_home -v 21 2>/dev/null || true)
fi
if ! has_java_21; then
  echo 'JDK 21 is required. Install it or run this launcher with --install-deps.' >&2
  exit 2
fi
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"

if ! node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major === 24 && minor >= 15 ? 0 : 1)' 2>/dev/null || ! command -v npm >/dev/null; then
  echo 'Node 24.15 or newer in the Node 24 series, with npm, is required. Run with --install-deps if using Homebrew.' >&2
  exit 2
fi
if [[ -z ${WH_LOCAL_PG_BIN:-} || ! -x "$WH_LOCAL_PG_BIN/pg_ctl" ]]; then
  export WH_LOCAL_PG_BIN=/Applications/Postgres.app/Contents/Versions/16/bin
fi
if [[ ! -x "$WH_LOCAL_PG_BIN/initdb" || ! -x "$WH_LOCAL_PG_BIN/pg_ctl" || $("$WH_LOCAL_PG_BIN/pg_ctl" --version) != 'pg_ctl (PostgreSQL) 16.'* ]]; then
  echo 'PostgreSQL 16 server tools are required. Run with --install-deps or set WH_LOCAL_PG_BIN to the PostgreSQL 16 bin directory.' >&2
  exit 2
fi

export WH_LOCAL_KEYCLOAK_HOME="${WH_LOCAL_KEYCLOAK_HOME:-$PWD/build/whitehat-idp}"
if [[ ! -x "$WH_LOCAL_KEYCLOAK_HOME/bin/kc.sh" ]]; then
  bash deploy/self-hosted/build-idp.sh
fi
exec bash scripts/local-staging.sh
