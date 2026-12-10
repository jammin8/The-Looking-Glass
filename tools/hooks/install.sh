#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
HOOKS_DIR="$REPO_ROOT/.git/hooks"

chmod +x "$REPO_ROOT/tools/hygiene/check_repo.py" \
         "$REPO_ROOT/tools/hooks/pre-commit" \
         "$REPO_ROOT/tools/hooks/pre-push"

cp "$REPO_ROOT/tools/hooks/pre-commit" "$HOOKS_DIR/pre-commit"
cp "$REPO_ROOT/tools/hooks/pre-push" "$HOOKS_DIR/pre-push"

echo "Installed pre-commit and pre-push hooks into $HOOKS_DIR"
echo "Optional: place one private term per line in ~/.config/looking-glass/pii-denylist.txt (kept outside this repo)."
