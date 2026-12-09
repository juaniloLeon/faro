<div align="center">

<img src="docs/faro.png" width="112" alt="Faro">

# Faro

**El agente trabaja. Tú te enteras cuando importa.**
Avisos visuales y gestión segura de secretos para agentes de IA (Claude Code y cualquier otro) en
Windows y macOS.

![Windows 11](https://img.shields.io/badge/Windows-11-0078D4?logo=windows11&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-AppKit%20%C2%B7%20SwiftUI-000000?logo=apple&logoColor=white)
![.NET 10](https://img.shields.io/badge/.NET-10-512BD4?logo=dotnet&logoColor=white)
![Claude Code](https://img.shields.io/badge/Claude%20Code-integrado-D97757)
![Licencia CC BY-NC 4.0](https://img.shields.io/badge/licencia-CC%20BY--NC%204.0-lightgrey)

</div>

---

Lanzas una tarea larga a tu agente y te vas a otra ventana. ¿Ha terminado? ¿Lleva diez minutos parado
esperando un permiso? ¿Ha roto algo? Y cuando necesita una API key, ¿la pegas en el chat para que se
quede en el historial para siempre? **Faro resuelve las dos cosas:** te avisa con una luz que no se
pierde y guarda tus claves sin que el agente llegue a verlas.

## ✨ Por qué te va a gustar

| | |
|---|---|
| 🟢🟡🔴 **Tres luces, cero ruido** | **Verde**: terminado, se cierra solo a los 30 s. **Amarillo**: necesita tu decisión. **Rojo**: algo grave. Lo entiendes de un vistazo. |
| 🎯 **Te lleva a la ventana exacta** | Cada aviso tiene un botón «Ir a la ventana» que te devuelve al terminal, VS Code o IntelliJ del agente que te llama. |
| 🗂️ **Avisos que no se pisan** | Se apilan en una esquina sin solaparse. Clic en la hora y cierras todos los de ese nivel o inferior. |
| 🕘 **Historial a mano** | Ctrl+Alt+F (⌃⌥F en Mac), clic en el faro o `faro history`. Lo que te perdiste sigue ahí. |
| 🔐 **Secretos que el agente nunca ve** | El agente pide una clave, tú la escribes en una tarjeta y queda cifrada (DPAPI en Windows, Llavero en macOS) con caducidad. El agente la usa con `faro secret exec` sin leerla jamás. |
| 🛡️ **Guardián incluido** | Un hook bloquea cualquier intento del agente de leer los secretos directamente. |
| 🤝 **Para cualquier agente** | Todo pasa por la línea de comandos `faro`. Claude Code viene integrado de serie y el resto se conecta con unas instrucciones agnósticas. |

## 🌉 Hace equipo con Pasarela

[**Pasarela**](https://github.com/juaniloLeon/pasarela) mueve enlaces y archivos entre tu PC y tus
móviles por la Wi-Fi. Cuando un dispositivo pide conectarse, **Faro te lo enseña** con un aviso amarillo
y te lleva directo a la ventana para aceptarlo. Instala los dos y se encuentran solos.

## 🚀 Instalar

### Windows

**Requisitos:** [SDK de .NET 10](https://dotnet.microsoft.com/download) y PowerShell 7.

```powershell
git clone https://github.com/juaniloLeon/faro.git
cd faro
./install.ps1                 # compila, instala en %LOCALAPPDATA%\faro\bin, PATH, autoarranque y Claude Code
./install.ps1 -Agents @()     # sin integrar ningún agente
./install.ps1 -Uninstall
```

### macOS

AppKit + SwiftUI, con paneles que no te roban el foco y el faro en la barra de menús.

```bash
git clone https://github.com/juaniloLeon/faro.git
cd faro/mac
./install.sh                  # compila, instala en ~/Library/Application Support/faro y crea FaroDaemon.app
./install.sh --agents none    # sin integrar Claude Code
./install.sh --uninstall
```

- La primera vez, macOS pedirá permiso para que `faro` lea el Llavero: elige «Permitir siempre».
- Para que Faro vea los títulos de las ventanas y elija la exacta, concede «Grabación de pantalla» a tu
  app de terminal. Sin ese permiso, Faro trae la aplicación al frente.

## 🧭 Cómo se usa

```bash
faro notify --level green  --title "Migración terminada" --body "142 tablas, 0 errores"
faro notify --level yellow --title "¿Despliego a producción?"
faro notify --level red    --title "Los tests de pago fallan"

faro secret request OPENAI_KEY --reason "Generar embeddings"   # aparece una tarjeta para escribirla
faro secret exec OPENAI_KEY --env OPENAI_API_KEY -- python embed.py
```

```mermaid
sequenceDiagram
    autonumber
    participant A as 🤖 Agente
    participant F as 🗼 Faro
    participant T as 🧑 Tú
    A->>F: faro secret request API_KEY
    F->>T: Tarjeta: «El agente necesita API_KEY»
    T->>F: Escribes la clave (cifrada y con caducidad)
    A->>F: faro secret exec API_KEY -- comando
    F-->>A: Ejecuta el comando con la clave en su entorno
    Note over A: El agente nunca ve el valor
    A->>F: faro notify --level green "Hecho"
    F->>T: 🟢 Aviso con «Ir a la ventana»
```

## 🔌 Usarlo con otro agente

1. Dale al agente el contenido de [`agents/FARO.md`](agents/FARO.md) (como skill, regla o en su
   `AGENTS.md`/`GEMINI.md`) y pon [`agents/snippet.md`](agents/snippet.md) en sus instrucciones globales.
2. Opcional, si el agente tiene hooks:
   - Cuando se bloquea esperando permiso: `faro notify --level yellow --title "..."`.
   - Antes de ejecutar herramientas: `faro hook guard`. Lee el JSON de la llamada por stdin y bloquea las
     lecturas de secretos. El formato de salida es el de Claude Code; adáptalo si hace falta.
3. Para añadir su instalador: `agents/<agente>/install-<agente>.ps1 -Bin <ruta>` y
   `./install.ps1 -Agents <agente>`.

## 🧩 Bajo el capó

| Ruta | Qué es |
|---|---|
| `src/Faro.Daemon` | Programa residente para Windows (WPF): tarjetas, bandeja, historial y servidor de named pipe. |
| `src/Faro.Cli` | `faro.exe`, el contrato para cualquier agente: avisos, secretos y hooks. |
| `src/Faro.Core` | Protocolo, almacén de secretos y localización de ventanas. |
| `mac/` | Versión para macOS: daemon AppKit/SwiftUI, CLI `faro` y FaroKit, en Swift Package. |
| `agents/` | Instrucciones agnósticas y adaptador de Claude Code (skill, hooks y CLAUDE.md). |
| `tools/make-icon.ps1` | Dibuja el faro en vectorial y genera `faro.ico`. |

**Datos:** `%LOCALAPPDATA%\faro\` en Windows y `~/Library/Application Support/faro` en macOS
(`history.jsonl`, `state/`, `faro.log`). Los secretos van cifrados por usuario con DPAPI en Windows y
en el Llavero de macOS.

## 📄 Licencia

[Creative Commons Atribución-NoComercial 4.0](LICENSE) (CC BY-NC 4.0): puedes usar, modificar y compartir
Faro siempre que **cites la autoría original** (Juanilo León · [github.com/juaniloLeon/faro](https://github.com/juaniloLeon/faro))
y **no lo uses con fines comerciales**.
