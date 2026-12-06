#!/usr/bin/env bash
# Builds the worker Lambda dependency layer into .build/worker-layer.zip.
# Dependencies are pinned in app/worker/requirements.txt and installed for the
# Lambda platform (arm64, Python 3.12) so the zip works regardless of the
# machine that builds it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/.build"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$OUT"
python3 -m pip install \
  --quiet \
  --requirement "$ROOT/app/worker/requirements.txt" \
  --target "$STAGE/python" \
  --platform manylinux2014_aarch64 \
  --implementation cp \
  --python-version 3.12 \
  --only-binary=:all:

(cd "$STAGE" && find . -name '__pycache__' -prune -exec rm -rf {} + && zip -qr9 "$OUT/worker-layer.zip" python)
echo "built $OUT/worker-layer.zip"
