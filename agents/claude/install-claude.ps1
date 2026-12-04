#requires -Version 7
# Integra Faro con Claude Code: skill + hooks en ~/.claude/settings.json (idempotente).
param(
    [Parameter(Mandatory)][string]$Bin,
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'

$claude = Join-Path $HOME '.claude'
$skillDir = Join-Path $claude 'skills\faro'
$settingsPath = Join-Path $claude 'settings.json'

# --- skill ---
if ($Uninstall) {
    Remove-Item -Recurse -Force $skillDir -ErrorAction SilentlyContinue
} else {
    New-Item -ItemType Directory -Force $skillDir | Out-Null
    $front = Get-Content -Raw (Join-Path $PSScriptRoot 'frontmatter.md')
    $core = Get-Content -Raw (Join-Path $PSScriptRoot '..\FARO.md')
    Set-Content -Path (Join-Path $skillDir 'SKILL.md') -Value ($front + "`n" + $core) -Encoding utf8NoBOM -NoNewline
    Write-Host "  skill -> $skillDir"
}

# --- hooks ---
$settings = if (Test-Path $settingsPath) {
    Copy-Item $settingsPath "$settingsPath.bak-faro" -Force
    Get-Content -Raw $settingsPath | ConvertFrom-Json -AsHashtable
} else { [ordered]@{} }

if (-not $settings.Contains('hooks')) { $settings['hooks'] = [ordered]@{} }
$exe = (Join-Path $Bin 'faro.exe') -replace '\\', '/'
function HookCmd($sub) { "`"$exe`" hook $sub" }

$want = [ordered]@{
    Notification     = [ordered]@{ hooks = @([ordered]@{ type = 'command'; command = (HookCmd 'claude-notification'); timeout = 20 }) }
    PreToolUse       = [ordered]@{ matcher = 'Bash|PowerShell|Read|Grep|Glob|Edit|Write'
                                   hooks = @([ordered]@{ type = 'command'; command = (HookCmd 'guard'); timeout = 10 }) }
}

# Eventos que gestiona Faro (incluye los de versiones anteriores, para limpiarlos).
$managed = @('UserPromptSubmit', 'Stop', 'Notification', 'PreToolUse')
foreach ($ev in $managed) {
    $kept = @()
    if ($settings.hooks.Contains($ev)) {
        $kept = @($settings.hooks[$ev] | Where-Object {
            $cmds = @($_.hooks | ForEach-Object { $_.command })
            -not ($cmds | Where-Object { $_ -match 'faro(\.exe)?"? hook' })
        })
    }
    if (-not $Uninstall -and $want.Contains($ev)) { $kept += $want[$ev] }
    if ($kept.Count -gt 0) { $settings.hooks[$ev] = $kept } else { $settings.hooks.Remove($ev) }
}
if ($settings.hooks.Count -eq 0) { $settings.Remove('hooks') }

$settings | ConvertTo-Json -Depth 30 | Set-Content $settingsPath -Encoding utf8NoBOM
Write-Host "  hooks -> $settingsPath (copia: settings.json.bak-faro)"

# --- recordatorio global (CLAUDE.md), entre marcas para poder actualizarlo o quitarlo ---
$md = Join-Path $claude 'CLAUDE.md'
$begin = '<!-- faro:begin -->'; $end = '<!-- faro:end -->'
$text = if (Test-Path $md) { Get-Content -Raw $md } else { '' }
$text = [regex]::Replace($text, "(?s)\r?\n?$([regex]::Escape($begin)).*?$([regex]::Escape($end))\r?\n?", '')
if (-not $Uninstall) {
    $snippet = (Get-Content -Raw (Join-Path $PSScriptRoot '..\snippet.md')).Trim()
    $text = ($text.TrimEnd() + "`n`n$begin`n$snippet`n$end`n").TrimStart()
}
if ($text.Trim()) { Set-Content $md $text -Encoding utf8NoBOM -NoNewline } elseif (Test-Path $md) { Remove-Item $md }
Write-Host "  recordatorio -> $md"
