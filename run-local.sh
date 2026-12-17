#!/bin/sh
set -eu
cd "$(dirname "$0")"
unset WEMO_HOST
export WEMO_SETUP=0
case "${1:-}" in
  --setup) export WEMO_SETUP=1 WEMO_ALLOW_WRITES=0 ;;
  --control) export WEMO_ALLOW_WRITES=1 ;;
  "") export WEMO_ALLOW_WRITES=0 ;;
  *) echo "Usage: ./run-local.sh [--control|--setup]" >&2; exit 2 ;;
esac
exec .venv/bin/python -m uvicorn api:app --host 127.0.0.1 --port 8000
