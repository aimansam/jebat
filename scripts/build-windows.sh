#!/usr/bin/env bash
# Build Jebat for Windows and ship it to a target over SSH (no Docker on target).
#
# Produces a self-contained bundle: jebat.exe + web/dist + config + run.bat,
# tars it, SCPs it to the target, extracts, and registers a scheduled task.
#
# Usage:
#   scripts/build-windows.sh [TARGET_HOST] [TARGET_USER] [TARGET_PASSWORD]
#
# Defaults: 192.168.0.166 dropper Testing123!
set -euo pipefail

HOST="${1:-192.168.0.166}"
USER="${2:-dropper}"
PASS="${3:-Testing123!}"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

command -v sshpass >/dev/null || { echo "need sshpass"; exit 1; }
command -v x86_64-w64-mingw32-gcc >/dev/null || { echo "need mingw-w64"; exit 1; }

echo "[1/5] cross-compiling jebat-panglima for x86_64-pc-windows-gnu..."
cargo build --release -p jebat-panglima --target x86_64-pc-windows-gnu

echo "[2/5] assembling bundle..."
STAGE="$(mktemp -d)"
mkdir -p "$STAGE/config" "$STAGE/payloads" "$STAGE/web"
cp target/x86_64-pc-windows-gnu/release/jebat.exe "$STAGE/"
cp -r web/dist "$STAGE/web/"
cp config/cert.pem config/key.pem "$STAGE/config/"
cp config/jebat.toml "$STAGE/config/"
cp install-native.ps1 "$STAGE/"

# emit run.bat
cat > "$STAGE/run.bat" <<'EOF'
@echo off
cd /d "%~dp0"
if not exist loot mkdir loot
if not exist payloads mkdir payloads
jebat.exe serve --config config\jebat.toml
EOF

echo "[3/5] tarring..."
TARBALL="$(mktemp -d)/jebat-deploy.tar.gz"
(cd "$STAGE" && tar -czf "$TARBALL" .)

echo "[4/5] shipping to ${USER}@${HOST}..."
sshpass -p "$PASS" scp -o StrictHostKeyChecking=no "$TARBALL" "$USER@$HOST:C:/Users/$USER/jebat-deploy.tar.gz"

echo "[5/5] extracting + starting via scheduled task..."
sshpass -p "$PASS" ssh -o StrictHostKeyChecking=no "$USER@$HOST" \
  "cmd /c \"cd /d C:\\Users\\$USER && (if exist jebat rmdir /s /q jebat) && mkdir jebat && cd jebat && tar -xzf C:\\Users\\$USER\\jebat-deploy.tar.gz\""

sshpass -p "$PASS" ssh -o StrictHostKeyChecking=no "$USER@$HOST" \
  "powershell -Command \"Set-Location 'C:\Users\$USER\jebat'; .\install-native.ps1 -SkipFirewall\""

rm -rf "$STAGE" "$(dirname "$TARBALL")"

echo ""
echo "Done. Web UI: http://${HOST}:9090  (admin / admin)"
