# Jebat C2 — Windows installer (Docker)
#
# One-command install: checks Docker Desktop, generates TLS certs, builds and
# starts the Jebat container, and prints the web UI URL.
#
# Usage (PowerShell):
#   powershell -ExecutionPolicy Bypass -File .\install.ps1
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -SkipBuild
#
# Or run it directly from the repo:
#   irm https://raw.githubusercontent.com/aimansam/jebat-panglima/main/install.ps1 | iex

param(
    [switch]$SkipBuild,        # reuse the existing image (skip `docker compose build`)
    [string]$Domain = "localhost"  # CN for the self-signed TLS cert
)

$ErrorActionPreference = "Stop"

Write-Host ""
Write-Host "==============================================" -ForegroundColor Green
Write-Host "  JEBAT C2 - Windows Installer (Docker)"
Write-Host "==============================================" -ForegroundColor Green
Write-Host ""

function Step($msg) { Write-Host "`n[+] $msg" -ForegroundColor Cyan }

# ── 1. Check Docker Desktop ────────────────────────────────────────────
Step "1/5 Checking Docker Desktop..."
try {
    docker version --format '{{.Server.Version}}' 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Docker is not running" }
    $ver = docker version --format '{{.Server.Version}}'
    Write-Host "    Docker $ver OK"
} catch {
    Write-Host "[!] Docker Desktop is not running." -ForegroundColor Red
    Write-Host "    Install Docker Desktop from https://www.docker.com/products/docker-desktop/"
    Write-Host "    Start it, wait for the whale icon to stop animating, then re-run this script."
    exit 1
}

# ── 2. Navigate to the repo dir ────────────────────────────────────────
Step "2/5 Locating repo..."
if (-not (Test-Path "docker-compose.yml")) {
    Write-Host "[!] Run this script from inside the jebat repo (where docker-compose.yml lives)." -ForegroundColor Red
    exit 1
}

# ── 3. Generate TLS certs (if missing) ─────────────────────────────────
Step "3/5 TLS certificates..."
if (Test-Path "config\cert.pem" -and Test-Path "config\key.pem") {
    Write-Host "    certs already exist - skipping"
} else {
    New-Item -ItemType Directory -Force -Path "config" | Out-Null
    $openssl = Get-Command openssl -ErrorAction SilentlyContinue
    if (-not $openssl) {
        Write-Host "[!] openssl not found." -ForegroundColor Yellow
        Write-Host "    Install it (e.g. 'winget install ShiningLight.OpenSSL.Light') or use Git Bash."
        Write-Host "    Alternatively, generate config\cert.pem + config\key.pem manually."
        exit 1
    }
    openssl req -x509 -newkey rsa:4096 -keyout "config\key.pem" `
        -out "config\cert.pem" -days 365 -nodes -subj "/CN=$Domain" 2>$null
    Write-Host "    generated config\cert.pem + config\key.pem"
}

# The container runs as a non-root user; the bind-mounted key must be readable.
# On Windows (NTFS) the perms are usually fine, but grant Everyone read to be safe.
try {
    icacls "config\key.pem" /grant "Everyone:R" 2>$null | Out-Null
    icacls "config\cert.pem" /grant "Everyone:R" 2>$null | Out-Null
} catch { }

# ── 4. Build + start ────────────────────────────────────────────────────
Step "4/5 Building + starting (this can take a few minutes the first time)..."
if ($SkipBuild) {
    docker compose up -d
} else {
    docker compose up -d --build
}
if ($LASTEXITCODE -ne 0) {
    Write-Host "[!] docker compose failed." -ForegroundColor Red
    docker compose logs jebat
    exit 1
}

# ── 5. Wait for API + print info ───────────────────────────────────────
Step "5/5 Waiting for Jebat to come up..."
$ready = $false
for ($i = 0; $i -lt 30; $i++) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:9090/api/auth/verify" -Method Post `
            -Body '{"token":"x"}' -ContentType "application/json" -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop
        $ready = $true
        break
    } catch {
        Start-Sleep -Seconds 2
    }
}

Write-Host ""
Write-Host "==============================================" -ForegroundColor Green
Write-Host "  JEBAT IS UP"
Write-Host "==============================================" -ForegroundColor Green
Write-Host "  Web UI:   http://localhost:9090" -ForegroundColor Yellow
Write-Host "  Login:    admin / admin" -ForegroundColor Yellow
Write-Host "  HTTPS:    :443   |   SMB: :4445" -ForegroundColor Yellow
Write-Host "==============================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Logs:     docker compose logs -f jebat"
Write-Host "  Stop:     docker compose down"
Write-Host ""
