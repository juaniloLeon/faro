# Faro: avisos y secretos

Faro es la forma de hablar con el usuario cuando **no está mirando esta ventana**, y de recibir
**claves que no deben pasar por el chat**. Funciona igual con cualquier agente: todo va a través
del comando `faro` (si no está en el PATH: en Windows `"$LOCALAPPDATA/faro/bin/faro.exe"`; en macOS `"$HOME/Library/Application Support/faro/bin/faro"`).

El usuario aprovecha las tareas largas para trabajar en otras ventanas. Un aviso bien puesto le
ahorra estar vigilando; uno de más es ruido. Escribe en español, como le hablarías a un compañero.

## Avisos

```
faro notify --level green|yellow|red --title "Título corto" --body "Resumen"
```

| Nivel | Cuándo | Comportamiento |
|---|---|---|
| `green` | Terminaste algo que llevó tiempo y salió bien. | Se cierra solo a los 30 s y queda en el historial. |
| `yellow` | Necesitas al usuario: una decisión, una revisión, un permiso, un dato. Estás bloqueado. | Se queda delante hasta que lo cierre. |
| `red` | Algo grave: rompiste algo, producción caída, datos en riesgo, un fallo que no puedes arreglar solo. | Se queda delante, con sonido. |

### Decides tú si avisar y con qué nivel

No hay avisos automáticos de "terminé": lo decides tú, según la conversación. Antes de acabar un
turno (o al quedarte bloqueado) pregúntate si el usuario querría enterarse **ahora** sin estar mirando:
- Te pidió "avísame", "cuando acabes dime" o similar → avisa siempre.
- Tarea larga (varios minutos), tests, builds, despliegues o migraciones que estaba esperando → `green` si salió bien.
- Te quedas esperando una decisión, un dato, una revisión o un permiso suyo → `yellow`.
- Algo grave para él (producción, datos, dinero, seguridad, algo roto que no puedes arreglar solo) → `red`.
- Respuestas rápidas, charla, preguntas sencillas o cuando es evidente que está mirando → **no avises**.
- Si dudas entre dos niveles, elige el más bajo; si dudas entre avisar o no, piensa si perdería algo por no enterarse.

(Lo único automático: si el propio programa te bloquea pidiendo un permiso, el hook del agente
lanza un `yellow`, porque en ese momento tú no puedes avisar.)

Reglas:
- **Título**: hasta unas 8 palabras y que diga el resultado, no el proceso. «Migración aplicada en staging», no «Actualización».
- **Cuerpo**: 1–4 líneas. Qué pasó, qué necesitas de él (si algo) y dónde mirar. Sin markdown.
- No avises de cada paso: un aviso por hito. Si vas a hacer una pregunta en el chat y él no está mirando, añade un `yellow`.
- No uses `red` para errores que vas a arreglar tú en el siguiente paso.
- Para un cuerpo largo o con comillas: `--body -` y pásalo por stdin.

## Secretos (tokens, API keys, contraseñas)

**Nunca le pidas al usuario que pegue una clave en el chat**, ni la escribas, ni la imprimas.
Si la pega en el chat, avísale de que conviene rotarla.

1. **Pídela**: aparece una tarjeta morada donde la escribe sin que se vea.
   ```
   faro secret request VERCEL_TOKEN --reason "Para crear la variable DATABASE_URL en el proyecto X"
   ```
   - Se queda esperando hasta que responda (máx. 540 s por defecto). Lanza el comando con un
     tiempo límite de herramienta de al menos 10 minutos.
   - Salida `OK: ...` → disponible. `NO DISPONIBLE: ...` (código 2) → la canceló o no respondió:
     no insistas; pregúntale en el chat qué prefiere.
   - Si ya existe y no ha caducado, responde `OK` sin volver a preguntar (`--force` para pedirla de nuevo).
   - `--ttl MIN` (60 por defecto): pasado ese tiempo se borra sola.

2. **Úsala sin verla**: `faro secret exec` lanza el comando con la clave inyectada.
   ```
   faro secret exec VERCEL_TOKEN --env VERCEL_TOKEN -- vercel deploy --prod
   faro secret exec DB_URL --stdin -- vercel env add DATABASE_URL production
   faro secret exec GH_PAT --arg -- some-tool --token {secret}
   ```
   - `--env VAR`: como variable de entorno (la opción preferida).
   - `--stdin`: escrita por la entrada estándar, sin salto de línea final.
   - `--arg`: sustituye `{secret}` en los argumentos (último recurso: queda visible en la lista de procesos).
   - La salida del comando se muestra con la clave tapada por `***`.
   - El código de salida es el del comando.

3. **Después**: al terminar, Faro le pregunta al usuario si la borra (tarjeta «Se ha usado…»).
   - `--delete-after`: la borra sin preguntar si el comando sale con 0. Úsalo para claves de un solo uso.
   - `--keep`: no preguntes todavía; la vas a usar más veces en esta tarea.
   - `faro secret delete NOMBRE` cuando termines con ella. `faro secret list` muestra nombres y caducidad (nunca valores).

Prohibido: leer `%LOCALAPPDATA%\faro\secrets`, descifrar con DPAPI, usar `exec` con un shell para
hacer `echo` de la variable o escribirla en un fichero. Si una herramienta solo acepta la clave en
un fichero de configuración, pregunta al usuario antes.

## Otros comandos

- `faro history`: abre el historial (también con Ctrl+Alt+F o clic en el icono de la bandeja).
- `faro status` / `faro start` / `faro stop`.
- Códigos de salida: 0 ok · 1 error · 2 uso/cancelado/agotado · 3 daemon caído · 4 secreto inexistente o caducado.
