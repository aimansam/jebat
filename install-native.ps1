# Jebat C2 - Windows native installer (NO Docker)
#
# Runs the pre-built jebat.exe directly as a scheduled task, so it survives
# SSH/logout and needs no Docker, WSL, Node, or Rust on the target.
#
# Prereqs: the jebat directory must contain:
#   jebat.exe           (x86_64-pc-windows-gnu build, built on Linux)
#   web/dist/           (React UI build)
#   config/cert.pem     (TLS cert, CN=localhost)
#   config/key.pem      (TLS key)
#   config/jebat.toml   (config; relative paths OK)
#   payloads/           (campaign artifact output dir)
#
# Usage (PowerShell, from inside the jebat dir):
#   powershell -ExecutionPolicy Bypass -File .\install-native.ps1
#
# Optional:
#   -SkipFirewall   don't add inbound firewall rules
#   -Stop           stop + delete the scheduled task instead of starting

param(
    [switch]$SkipFirewall,
    [switch]$Stop
)

$ErrorActionPreference = "Stop"
$TaskName = "JebatC2"

function Step($msg) { Write-Host "`n[+] $msg" -ForegroundColor Cyan }

Write-Host ""
Write-Host "==============================================" -ForegroundColor Green
Write-Host "  JEBAT C2 - Native Windows Installer"
Write-Host "==============================================" -ForegroundColor Green
Write-Host ""

# ── Stop mode ───────────────────────────────────────────────────────────
if ($Stop) {
    Step "Stopping Jebat..."
    schtasks /End /TN $TaskName 2>$null | Out-Null
    schtasks /Delete /TN $TaskName /F 2>$null | Out-Null
    Get-Process jebat -ErrorAction SilentlyContinue | Stop-Process -Force
    Write-Host "    stopped."
    exit 0
}

# ── 1. Verify files ─────────────────────────────────────────────────────
Step "1/4 Verifying files..."
if (-not (Test-Path "jebat.exe")) {
    Write-Host "[!] jebat.exe not found in current directory." -ForegroundColor Red
    Write-Host "    Build it on the Linux dev box: cargo build --release -p jebat --target x86_64-pc-windows-gnu"
    exit 1
}
if (-not (Test-Path "web\dist\index.html")) {
    Write-Host "[!] web\dist\index.html not found. Build the UI first (npm run build in web/)." -ForegroundColor Red
    exit 1
}
if (-not (Test-Path "config\jebat.toml")) {
    Write-Host "[!] config\jebat.toml not found." -ForegroundColor Red
    exit 1
}
Write-Host "    jebat.exe + web/dist + config present."

# ── 2. Required dirs ────────────────────────────────────────────────────
Step "2/4 Creating dirs..."
New-Item -ItemType Directory -Force -Path "loot", "payloads" | Out-Null

# ── 3. Firewall (inbound) ───────────────────────────────────────────────
if (-not $SkipFirewall) {
    Step "3/4 Firewall rules..."
    foreach ($port in 9090, 443, 4445) {
        $name = "JebatC2-$port"
        netsh advfirewall firewall delete rule name=$name 2>$null | Out-Null
        netsh advfirewall firewall add rule name=$name dir=in action=allow protocol=TCP localport=$port 2>$null | Out-Null
        Write-Host "    allow TCP $port"
    }
} else {
    Step "3/4 Skipping firewall..."
}

# ── 4. Install + start as scheduled task ────────────────────────────────
Step "4/4 Registering + starting..."
$runPath = Join-Path (Get-Location) "run.bat"
if (-not (Test-Path "run.bat")) {
    # emit run.bat if missing
    @"
@echo off
cd /d "%~dp0"
if not exist loot mkdir loot
if not exist payloads mkdir payloads
jebat.exe serve --config config\jebat.toml
"@ | Set-Content -Path "run.bat" -Encoding ASCII
}

schtasks /Delete /TN $TaskName /F 2>$null | Out-Null
schtasks /Create /TN $TaskName /TR "cmd /c `"$runPath`"" /SC ONCE /ST 00:00 /RL HIGHEST /F | Out-Null
schtasks /Run /TN $TaskName | Out-Null

Start-Sleep -Seconds 3
$p = Get-Process jebat -ErrorAction SilentlyContinue
if (-not $p) {
    Write-Host "[!] jebat.exe did not start." -ForegroundColor Red
    Write-Host "    Check server.log in this directory."
    exit 1
}

Write-Host ""
Write-Host "==============================================" -ForegroundColor Green
Write-Host "  JEBAT IS UP (native)"
Write-Host "==============================================" -ForegroundColor Green
Write-Host "  Web UI:   http://localhost:9090" -ForegroundColor Yellow
Write-Host "  Login:    admin / admin" -ForegroundColor Yellow
Write-Host "  HTTPS:    :443   |   SMB: :4445" -ForegroundColor Yellow
Write-Host "==============================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Logs:     server.log (this directory)"
Write-Host "  Stop:     powershell -File .\install-native.ps1 -Stop"
Write-Host "  Task:     schtasks /Query /TN JebatC2"
Write-Host ""
