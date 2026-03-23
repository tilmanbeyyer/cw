#!/usr/bin/env bash
set -euo pipefail

DEST="${1:-$HOME/.local/bin}"
mkdir -p "$DEST"
cp cw "$DEST/cw"
chmod +x "$DEST/cw"
echo "Installed cw to $DEST/cw"
echo "Make sure $DEST is in your PATH."
