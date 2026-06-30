#!/usr/bin/env bash
#
# Install ai-toolbox skills into ~/.claude/skills/
#
# Usage:
#   ./install.sh            # symlink each skill (updates flow through git pull)
#   ./install.sh --copy     # copy each skill instead of symlinking
#
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$REPO_DIR/skills"
DEST_DIR="${CLAUDE_SKILLS_DIR:-$HOME/.claude/skills}"

MODE="symlink"
if [[ "${1:-}" == "--copy" ]]; then
  MODE="copy"
fi

mkdir -p "$DEST_DIR"

for skill_path in "$SRC_DIR"/*/; do
  skill="$(basename "$skill_path")"
  dest="$DEST_DIR/$skill"

  if [[ -e "$dest" || -L "$dest" ]]; then
    echo "skip   $skill (already exists at $dest — remove it first to reinstall)"
    continue
  fi

  if [[ "$MODE" == "copy" ]]; then
    cp -R "$skill_path" "$dest"
    echo "copied $skill -> $dest"
  else
    ln -s "$skill_path" "$dest"
    echo "linked $skill -> $dest"
  fi
done

echo
echo "Done. Start a new Claude Code session to pick up the skills."
