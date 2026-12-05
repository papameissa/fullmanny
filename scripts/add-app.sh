#!/usr/bin/env bash
# Plug any containerised application into the stack (HTTPS, CrowdSec, optional SSO).
# Usage: add-app.sh NAME IMAGE PORT [protected|public]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

NAME="${1:-}"; IMAGE="${2:-}"; PORT="${3:-}"; ACCESS="${4:-protected}"
if [ -z "$NAME" ] || [ -z "$IMAGE" ] || [ -z "$PORT" ]; then
  echo "Usage: make add-app NAME=wiki IMAGE=requarks/wiki:2 PORT=3000 [ACCESS=protected|public]"
  exit 1
fi
[[ "$NAME" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || { echo "NAME: lowercase letters, digits and dashes only"; exit 1; }
[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "PORT must be a number"; exit 1; }
[[ "$ACCESS" =~ ^(protected|public)$ ]] || { echo "ACCESS must be protected or public"; exit 1; }
case "$NAME" in auth|status|traefik) echo "'$NAME' is reserved by the stack"; exit 1 ;; esac

DIR="$ROOT/apps/$NAME"
[ -e "$DIR" ] && { echo "apps/$NAME already exists"; exit 1; }
mkdir -p "$DIR"

NAME="$NAME" IMAGE="$IMAGE" PORT="$PORT" ACCESS="$ACCESS" python3 - "$ROOT/apps/_template/compose.yml.tpl" "$DIR/compose.yml" <<'PY'
import os, sys
from string import Template
src, dst = sys.argv[1], sys.argv[2]
text = Template(open(src).read()).substitute(
    NAME=os.environ["NAME"], IMAGE=os.environ["IMAGE"],
    PORT=os.environ["PORT"], ACCESS=os.environ["ACCESS"])
open(dst, "w").write(text)
PY

echo "apps/$NAME/compose.yml created ($ACCESS access)."
echo "Next: make up   (local mode: make hosts first)"
