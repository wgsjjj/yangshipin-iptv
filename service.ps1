param(
  [ValidateSet('start', 'stop', 'restart', 'status')]
  [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Node = 'C:\Program Files\nodejs\node.exe'
$Port = 1910
$LogDir = Join-Path $Dir 'logs'
$OutLog = Join-Path $LogDir 'stdout.log'
$ErrLog = Join-Path $LogDir 'stderr.log'
$PidFile = Join-Path $LogDir 'server.pid'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

function Get-ServicePid {
  if (Test-Path $PidFile) {
    $sid = 0
    [void][int]::TryParse((Get-Content $PidFile -Raw).Trim(), [ref]$sid)
    if ($sid -gt 0) {
      $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $sid" -ErrorAction SilentlyContinue
      if ($proc -and $proc.Name -eq 'node.exe' -and $proc.CommandLine -match 'src[\\/]server\.js') { return $sid }
    }
  }
  return $null
}

function Get-PortPid {
  $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($conn) { return [int]$conn.OwningProcess }
  return $null
}

function Show-Status {
  $sid = Get-ServicePid
  $portPid = Get-PortPid
  if ($sid) {
    "service: running (PID $sid), listening on 0.0.0.0:$Port"
  } elseif ($portPid) {
    "port $Port is held by another process (PID $portPid)"
  } else {
    "service: not running"
  }
  if ($sid -and $portPid) {
    $health = curl.exe -sL -m 5 "http://127.0.0.1:$Port/healthz"
    "healthz: $health"
  }
}

function Stop-Service {
  $sid = Get-ServicePid
  if ($sid) {
    Stop-Process -Id $sid -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    "stopped PID $sid"
  } else {
    $portPid = Get-PortPid
    if ($portPid) { "port $Port is held by another process (PID $portPid); not touching it" }
    else { "service was not running" }
  }
  Remove-Item $PidFile -ErrorAction SilentlyContinue
}

function Start-YspService {
  $sid = Get-ServicePid
  if ($sid) { "service already running (PID $sid)"; return }
  $portPid = Get-PortPid
  if ($portPid) { "port $Port is already in use by PID $portPid"; return }

  $env:YSP_PORT = "$Port"
  $env:YSP_HOST = '0.0.0.0'
  # 可选的本机覆盖配置（不入库）：每行 KEY=VALUE，例如 YSP_REFRESH_SECONDS=10
  $EnvFile = Join-Path $Dir 'service.env'
  if (Test-Path $EnvFile) {
    foreach ($line in Get-Content $EnvFile -Encoding UTF8) {
      $t = $line.Trim()
      if (-not $t -or $t.StartsWith('#')) { continue }
      $kv = $t -split '=', 2
      if ($kv.Count -eq 2) { [Environment]::SetEnvironmentVariable($kv[0].Trim(), $kv[1].Trim(), 'Process') }
    }
  }
  $proc = Start-Process -FilePath $Node -ArgumentList 'src/server.js' -WorkingDirectory $Dir -WindowStyle Hidden -RedirectStandardOutput $OutLog -RedirectStandardError $ErrLog -PassThru
  Set-Content -Path $PidFile -Value $proc.Id -Encoding ascii
  Start-Sleep -Seconds 2
  if (Get-Process -Id $proc.Id -ErrorAction SilentlyContinue) {
    "started PID $($proc.Id) on http://0.0.0.0:$Port"
  } else {
    "failed to start; see $ErrLog"
  }
}

switch ($Action) {
  'start'   { Start-YspService }
  'stop'    { Stop-Service }
  'restart' { Stop-Service; Start-Sleep -Seconds 1; Start-YspService }
  'status'  { Show-Status }
}

if ($Action -in @('start', 'restart')) {
  Start-Sleep -Seconds 1
  Show-Status
}
