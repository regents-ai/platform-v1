#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ ! -x node_modules/.bin/everystate ] && [ -z "${EVERYSTATE_BIN:-}" ]; then
  npm ci --ignore-scripts --no-audit --no-fund --loglevel=error
fi
PYTHONDONTWRITEBYTECODE=1 python3 check.py "$@"
