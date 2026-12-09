"""Integra o quita Faro en ~/.claude/settings.json y en el bloque de CLAUDE.md. Idempotente.

Uso: merge_settings.py <settings.json> <ruta-a-faro> <install|uninstall> <CLAUDE.md> <snippet.md>
"""
import json
import os
import re
import shutil
import sys

settings_path, faro_bin, mode, claude_md, snippet_path = sys.argv[1:6]
uninstall = mode == "uninstall"


def hook_cmd(sub):
    return f'"{faro_bin}" hook {sub}'


WANT = {
    "Notification": [{"hooks": [{"type": "command", "command": hook_cmd("claude-notification"), "timeout": 20}]}],
    "PreToolUse": [{
        "matcher": "Bash|Read|Grep|Glob|Edit|Write",
        "hooks": [{"type": "command", "command": hook_cmd("guard"), "timeout": 10}],
    }],
}
# Eventos que gestiona Faro (incluye los de versiones anteriores, para limpiarlos).
MANAGED = ["UserPromptSubmit", "Stop", "Notification", "PreToolUse"]
FARO_RX = re.compile(r'faro(\.exe)?"? hook')

settings = {}
if os.path.exists(settings_path):
    shutil.copy(settings_path, settings_path + ".bak-faro")
    with open(settings_path, encoding="utf-8") as f:
        settings = json.load(f)

hooks = settings.setdefault("hooks", {})
for ev in MANAGED:
    kept = [
        entry for entry in hooks.get(ev, [])
        if not any(FARO_RX.search(h.get("command", "")) for h in entry.get("hooks", []))
    ]
    if not uninstall and ev in WANT:
        kept += WANT[ev]
    if kept:
        hooks[ev] = kept
    else:
        hooks.pop(ev, None)
if not hooks:
    settings.pop("hooks", None)

os.makedirs(os.path.dirname(settings_path), exist_ok=True)
with open(settings_path, "w", encoding="utf-8") as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(f"  hooks -> {settings_path} (copia: settings.json.bak-faro)")

# Recordatorio global entre marcas, para poder actualizarlo o quitarlo.
begin, end = "<!-- faro:begin -->", "<!-- faro:end -->"
text = open(claude_md, encoding="utf-8").read() if os.path.exists(claude_md) else ""
text = re.sub(r"\n?" + re.escape(begin) + r".*?" + re.escape(end) + r"\n?", "", text, flags=re.S)
if not uninstall:
    snippet = open(snippet_path, encoding="utf-8").read().strip()
    text = (text.rstrip() + f"\n\n{begin}\n{snippet}\n{end}\n").lstrip()
if text.strip():
    with open(claude_md, "w", encoding="utf-8") as f:
        f.write(text)
elif os.path.exists(claude_md):
    os.remove(claude_md)
print(f"  recordatorio -> {claude_md}")
