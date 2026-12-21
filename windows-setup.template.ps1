# Chelka: статусы Claude Code с этого ПК в чёлке Mac.
# Через ntfy.sh уходят: папка проекта, название чата, номер чата для ссылки и статус. Текст переписки и файлы не отправляются.
# Удалить: запустите этот же файл с параметром -Remove
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$dir = Join-Path $HOME '.claude'
$hook = Join-Path $dir 'chelka-hook.ps1'
$settings = Join-Path $dir 'settings.json'
$utf8 = New-Object System.Text.UTF8Encoding $false

$code = @'
try {
    $topic = '__TOPIC__'
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $j = (New-Object System.IO.StreamReader ([Console]::OpenStandardInput()), $utf8).ReadToEnd() | ConvertFrom-Json
    $e = [string]$j.hook_event_name
    $s = @{ UserPromptSubmit = 'running'; PostToolUse = 'working'; PostToolUseFailure = 'working'; PermissionRequest = 'waiting'
            Stop = 'done'; StopFailure = 'failed'; SessionEnd = 'remove'; Interrupt = 'remove' }[$e]
    if ($e -eq 'PreToolUse' -and $j.tool_name -eq 'AskUserQuestion') { $s = 'waiting' }
    if ($e -eq 'Notification' -and @('permission_prompt', 'elicitation_dialog') -contains $j.notification_type) { $s = 'waiting' }
    if (-not $s) { exit 0 }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $id = -join ($sha.ComputeHash($utf8.GetBytes([string]$j.session_id))[0..7] | ForEach-Object { $_.ToString('x2') })
    $mark = Join-Path ([System.IO.Path]::GetTempPath()) "chelka-$id"
    $last = ''; $age = [double]::MaxValue
    if (Test-Path -LiteralPath $mark) {
        $last = [System.IO.File]::ReadAllText($mark)
        $age = ([DateTime]::UtcNow - [System.IO.File]::GetLastWriteTimeUtc($mark)).TotalSeconds
    }
    # The relay has a daily limit: send changes, and "still working" at most every 10 minutes.
    if ($s -eq $last -or ($s -eq 'working' -and $last -eq 'running')) { if ($s -ne 'working' -or $age -lt 600) { exit 0 } }
    $root = if ($env:CLAUDE_PROJECT_DIR) { $env:CLAUDE_PROJECT_DIR } else { [string]$j.cwd }
    $project = ($root -split '[\\/]' | Where-Object { $_ } | Select-Object -Last 1)
    $title = ''; $number = [string]$env:CLAUDE_CODE_BRIDGE_SESSION_ID
    $local = [string]$env:CLAUDE_CODE_HOST_SESSION_ID
    if ($local -match '^local_[0-9a-f-]+$') {
        $f = @("$env:APPDATA/Claude", "$env:LOCALAPPDATA/Claude-Data") | ForEach-Object { Get-ChildItem -Path "$_/claude-code-sessions/*/*/$local.json" -ErrorAction SilentlyContinue } | Select-Object -First 1
        if ($f) {
            $r = [System.IO.File]::ReadAllText($f.FullName, $utf8) | ConvertFrom-Json
            $title = [string]$r.title
            if (-not $number -and $r.bridgeSessionIds) { $number = [string]@($r.bridgeSessionIds)[-1] }
        }
    }
    if ($title.Length -gt 80) { $title = $title.Substring(0, 80) }
    $body = @{ id = $id; s = $s; h = 'pc'; p = [string]$project; t = $title; b = $number } | ConvertTo-Json -Compress
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $null = Invoke-WebRequest -UseBasicParsing -Method Post -Uri "https://ntfy.sh/$topic" -Headers @{ Firebase = 'no' } -Body $utf8.GetBytes($body) -TimeoutSec 5
    [System.IO.File]::WriteAllText($mark, $s)
} catch { }
exit 0
'@

try {
    $d = New-Object PSObject
    if (Test-Path -LiteralPath $settings) {
        $raw = [System.IO.File]::ReadAllText($settings, $utf8)
        # An unreadable file stops here and stays as it was.
        if ($raw.Trim()) { $d = $raw | ConvertFrom-Json }
        Copy-Item -LiteralPath $settings -Destination "$settings.before-chelka-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    } elseif ($Remove) { Write-Host 'Нечего удалять.'; return }
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir }
    if (-not $d.PSObject.Properties['hooks']) { $d | Add-Member -NotePropertyName hooks -NotePropertyValue (New-Object PSObject) }

    $events = 'UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'PostToolUseFailure', 'PermissionRequest', 'Notification', 'Stop', 'StopFailure', 'SessionEnd', 'Interrupt'
    foreach ($e in $events) {
        $old = @()
        if ($d.hooks.PSObject.Properties[$e]) { $old = @($d.hooks.$e) }
        # Drop our earlier entry, keep everybody else's.
        $keep = @($old | Where-Object { $_ -and -not (@($_.hooks) | Where-Object { (@($_.args) -join ' ') -like '*chelka-hook.ps1*' }) })
        if (-not $Remove) {
            $h = [ordered]@{ type = 'command'; command = 'powershell.exe'; args = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $hook); timeout = 10 }
            # In the background, so that tools are not slowed down.
            if ($e -like 'PostToolUse*') { $h.async = $true }
            $g = [ordered]@{}
            if ($e -eq 'PreToolUse') { $g.matcher = 'AskUserQuestion' }
            $g.hooks = @($h)
            $keep += [pscustomobject]$g
        }
        if ($d.hooks.PSObject.Properties[$e]) { $d.hooks.PSObject.Properties.Remove($e) }
        if ($keep.Count) { $d.hooks | Add-Member -NotePropertyName $e -NotePropertyValue $keep }
    }
    $json = $d | ConvertTo-Json -Depth 100
    $check = $json | ConvertFrom-Json
    foreach ($e in $events) {
        if ($check.hooks.PSObject.Properties[$e] -and @($check.hooks.$e | Where-Object { -not $_.hooks }).Count) { throw "не удалось собрать настройки ($e)" }
    }
    if ($Remove) { if (Test-Path -LiteralPath $hook) { Remove-Item -LiteralPath $hook } }
    else { [System.IO.File]::WriteAllText($hook, $code, $utf8) }
    [System.IO.File]::WriteAllText($settings, $json, $utf8)
    if ($Remove) { Write-Host 'Готово: Chelka удалена из настроек Claude Code.' }
    else { Write-Host 'Готово. Перезапустите Claude на этом ПК и напишите что-нибудь в чат: он появится в чёлке Mac.' }
} catch {
    Write-Host "Не получилось, настройки не изменены: $($_.Exception.Message)"
}
if ($Host.Name -eq 'ConsoleHost' -and -not $env:CHELKA_TEST) { Read-Host 'Нажмите Enter, чтобы закрыть' | Out-Null }
