#!/usr/bin/env bash
# Integra Faro con Claude Code (macOS): skill + hooks en ~/.claude/settings.json + recordatorio en CLAUDE.md.
# Idempotente. Lo llama mac/install.sh; también se puede usar a mano:
#   install-claude.sh --bin "$HOME/Library/Application Support/faro/bin" [--uninstall]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BIN=""
UNINSTALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --bin) BIN="$2"; shift 2 ;;
    --uninstall) UNINSTALL=1; shift ;;
    *) echo "opción desconocida: $1" >&2; exit 2 ;;
  esac
done
[ "$UNINSTALL" = 0 ] && [ -z "$BIN" ] && { echo "falta --bin" >&2; exit 2; }

CLAUDE="$HOME/.claude"
SKILL_DIR="$CLAUDE/skills/faro"
FARO_EXE="$BIN/faro"

# --- skill: la misma para Windows y macOS, porque solo llama a `faro` ---
if [ "$UNINSTALL" = 1 ]; then
  rm -rf "$SKILL_DIR"
else
  mkdir -p "$SKILL_DIR"
  { cat "$HERE/frontmatter.md"; echo; cat "$HERE/../FARO.md"; } > "$SKILL_DIR/SKILL.md"
  echo "  skill -> $SKILL_DIR"
fi

# --- hooks + CLAUDE.md ---
python3 "$HERE/merge_settings.py" "$CLAUDE/settings.json" "$FARO_EXE" \
  "$([ "$UNINSTALL" = 1 ] && echo uninstall || echo install)" \
  "$CLAUDE/CLAUDE.md" "$HERE/../snippet.md"
