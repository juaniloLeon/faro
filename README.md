# Faro

Avisos y secretos para agentes de IA en Windows.

- **Avisos** con tres niveles: verde (completado; se cierra solo a los 30 s), amarillo (requiere
  atención) y rojo (algo grave). Se apilan abajo a la derecha sin solaparse, con botón para cerrar
  y botón para ir a la ventana del agente (Windows Terminal, consola, VS Code, IntelliJ).
  Al hacer clic en la hora de un aviso se cierran todos los de ese nivel o inferior.
- **Historial**: Ctrl+Alt+F, clic en el faro de la bandeja, la pastilla «↺ N completados» o
  `faro history`. Por defecto muestra los completados; «Ver todo» muestra el resto.
- **Secretos**: el agente pide una clave (`faro secret request`), tú la escribes en una tarjeta,
  se guarda cifrada con DPAPI y caduca. El agente la usa con `faro secret exec` sin verla nunca.

## Estructura

| Ruta | Qué es |
|---|---|
| `src/Faro.Daemon` | Programa residente (WPF): tarjetas, bandeja, historial, servidor de named pipe. |
| `src/Faro.Cli` | `faro.exe`: el contrato para cualquier agente (avisos, secretos, hooks). |
| `src/Faro.Core` | Protocolo, almacén de secretos y localización de ventanas. |
| `agents/FARO.md` | Instrucciones para el agente, **independientes del agente**. |
| `agents/snippet.md` | Recordatorio corto para el fichero de instrucciones globales del agente. |
| `agents/claude/` | Adaptador de Claude Code: skill + hooks + CLAUDE.md. |
| `tools/make-icon.ps1` | Genera `faro.ico`. |

## Instalar

Requiere el SDK de .NET 10 y PowerShell 7.

```powershell
./install.ps1                 # compila, instala en %LOCALAPPDATA%\faro\bin, PATH, autoarranque, Claude Code
./install.ps1 -Agents @()     # sin integrar ningún agente
./install.ps1 -Uninstall
```

## Usarlo con otro agente

Todo pasa por `faro.exe`, así que cualquier agente que ejecute comandos sirve:

1. Da al agente el contenido de `agents/FARO.md` (como skill, regla o en su `AGENTS.md`/`GEMINI.md`)
   y pon `agents/snippet.md` en su fichero de instrucciones globales.
2. Opcional: si el agente tiene hooks, conecta:
   - aviso cuando se bloquea esperando permiso → `faro notify --level yellow --title "..."`
   - antes de ejecutar herramientas → `faro hook guard` (lee el JSON de la llamada por stdin y
     bloquea lecturas de secretos; formato de salida de Claude Code, adáptalo si hace falta).
3. Para añadir un instalador: `agents/<agente>/install-<agente>.ps1 -Bin <ruta>` y `./install.ps1 -Agents <agente>`.

## Datos

`%LOCALAPPDATA%\faro\`: `history.jsonl`, `secrets\` (cifrados, por usuario), `state\`, `faro.log`.

## macOS

Misma interfaz de comandos (`faro notify`, `faro secret ...`, `faro hook ...`) y misma skill. El código está en `mac/`:
AppKit + SwiftUI, con paneles no activables y el icono de la barra de menús.

```bash
cd mac && ./install.sh                  # compila, instala en ~/Library/Application Support/faro, crea FaroDaemon.app
./install.sh --agents none              # sin integrar Claude Code
./install.sh --uninstall
```

- Atajo del historial: ⌃⌥F. Los secretos se guardan en el Llavero de macOS, bajo un servicio propio de Faro.
- Primera vez: macOS pedirá permiso para que `faro` lea el Llavero; elige «Permitir siempre».
- Para ver los títulos de las ventanas de origen (y elegir la ventana exacta), concede
  «Grabación de pantalla» a la app de terminal. Sin ese permiso, Faro trae la aplicación al frente.
