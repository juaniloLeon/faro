#!/usr/bin/env bash
# Instala Faro en macOS: compila, copia los binarios, crea FaroDaemon.app, lo arranca al iniciar sesión
# e integra los agentes indicados (por defecto Claude Code).
#
#   ./install.sh                    # todo, con Claude Code
#   ./install.sh --agents none      # solo Faro, sin integrar ningún agente
#   ./install.sh --no-autostart     # no arrancar al iniciar sesión
#   ./install.sh --uninstall
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/faro"
BIN="$SUPPORT/bin"
APP="$HOME/Applications/FaroDaemon.app"
LABEL="com.faro.daemon"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
AGENTS="claude"
AUTOSTART=1
UNINSTALL=0

while [ $# -gt 0 ]; do
  case "$1" in
    --agents) AGENTS="$2"; shift 2 ;;
    --no-autostart) AUTOSTART=0; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "opción desconocida: $1" >&2; exit 2 ;;
  esac
done

stop_faro() {
  if [ -x "$BIN/faro" ]; then "$BIN/faro" stop >/dev/null 2>&1 || true; fi
  pkill -x FaroDaemon 2>/dev/null || true
  sleep 0.5
}

unload_agent() {
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
}

if [ "$UNINSTALL" = 1 ]; then
  stop_faro
  unload_agent
  rm -f "$PLIST"
  for a in $AGENTS; do
    [ "$a" = none ] && continue
    bash "$REPO/agents/$a/install-$a.sh" --bin "$BIN" --uninstall || true
  done
  rm -rf "$APP" "$BIN"
  rm -f "$HOME/.local/bin/faro"
  echo "Faro desinstalado. Historial y secretos pendientes siguen en $SUPPORT (bórralo si quieres)."
  echo "Los secretos del Llavero de macOS, si quedan, puedes verlos en la app Llavero buscando «faro.secret.v1»."
  exit 0
fi

echo "Compilando..."
cd "$HERE"
swift build -c release
BUILD_DIR="$(swift build -c release --show-bin-path)"

stop_faro

mkdir -p "$BIN"
install -m 755 "$BUILD_DIR/faro" "$BIN/faro"
echo "  binario -> $BIN/faro"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BUILD_DIR/FaroDaemon" "$APP/Contents/MacOS/FaroDaemon"
cp "$HERE/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "  app -> $APP"

# `faro` en el PATH (~/.local/bin), igual que el PATH de usuario en Windows.
mkdir -p "$HOME/.local/bin"
ln -sf "$BIN/faro" "$HOME/.local/bin/faro"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *)
    RC="$HOME/.zshrc"
    if ! grep -q 'faro: PATH' "$RC" 2>/dev/null; then
      printf '\n# faro: PATH\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$RC"
      echo "  PATH actualizado en $RC (abre una terminal nueva para verlo)"
    fi
    ;;
esac

if [ "$AUTOSTART" = 1 ]; then
  mkdir -p "$(dirname "$PLIST")"
  cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$APP/Contents/MacOS/FaroDaemon</string></array>
    <key>RunAtLoad</key><true/>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
PLISTEOF
  unload_agent
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  echo "  arranque al iniciar sesión activado"
fi

for a in $AGENTS; do
  [ "$a" = none ] && continue
  if [ ! -f "$REPO/agents/$a/install-$a.sh" ]; then
    echo "aviso: no hay integración para el agente '$a'" >&2
    continue
  fi
  echo "Integrando $a..."
  bash "$REPO/agents/$a/install-$a.sh" --bin "$BIN"
done

"$BIN/faro" start >/dev/null
"$BIN/faro" notify --level green --title "Faro instalado" \
  --body "Avisos y secretos listos. Historial: ⌃⌥F o clic en el faro de la barra de menús." >/dev/null
echo "Listo."
