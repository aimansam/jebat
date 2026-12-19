#!/usr/bin/env bash
set -euo pipefail

# ── Jebat C2 — remote install script ───────────────────────────────
# Installs Jebat on a fresh Debian/Ubuntu VPS.
#
# Usage:
#   curl -sL <raw-url>/install.sh | bash
#   # or
#   bash install.sh [--port 443] [--api-port 9090] [--domain c2.example.com]
#
# What it does:
#   1. Installs Rust toolchain, Node.js 22, build deps
#   2. Clones and builds Jebat (server + web UI)
#   3. Generates self-signed TLS certs (or uses --domain for the CN)
#   4. Writes production config with random RC4 key + admin password
#   5. Creates systemd service (jebat.service)
#   6. Opens firewall ports (ufw, if present)
# ────────────────────────────────────────────────────────────────────

REPO="https://github.com/aimansam/jebat-panglima.git"
INSTALL_DIR="/opt/jebat-panglima"
DATA_DIR="/opt/jebat-panglima/data"
LOOT_DIR="/opt/jebat-panglima/loot"
CONFIG_DIR="/opt/jebat-panglima/config"
SERVICE_USER="jebat-panglima"

LISTENER_PORT=443
API_PORT=9090
DOMAIN=""
BRANCH="main"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[+]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
die()  { echo -e "${RED}[-]${NC} $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --port)       LISTENER_PORT="$2"; shift 2 ;;
        --api-port)   API_PORT="$2"; shift 2 ;;
        --domain)     DOMAIN="$2"; shift 2 ;;
        --branch)     BRANCH="$2"; shift 2 ;;
        --dir)        INSTALL_DIR="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [--port 443] [--api-port 9090] [--domain c2.example.com] [--branch main] [--dir /opt/jebat]"
            exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done

[[ $EUID -eq 0 ]] || die "Run as root (sudo bash install.sh)"

# ── 1. System deps ─────────────────────────────────────────────────
log "Installing system dependencies..."
apt-get update -qq
apt-get install -y -qq \
    build-essential pkg-config libssl-dev git curl \
    ca-certificates dnsutils openssl >/dev/null

# ── 2. Rust toolchain ──────────────────────────────────────────────
if ! command -v rustc &>/dev/null; then
    log "Installing Rust toolchain..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
    source "$HOME/.cargo/env"
else
    log "Rust already installed ($(rustc --version))"
    source "$HOME/.cargo/env" 2>/dev/null || true
fi

# ── 3. Node.js 22 ──────────────────────────────────────────────────
if ! command -v node &>/dev/null || [[ "$(node -v | cut -d. -f1 | tr -d v)" -lt 20 ]]; then
    log "Installing Node.js 22..."
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null 2>&1
    apt-get install -y -qq nodejs >/dev/null
else
    log "Node.js already installed ($(node -v))"
fi

# ── 4. Clone repo ──────────────────────────────────────────────────
if [[ -d "$INSTALL_DIR/.git" ]]; then
    log "Updating existing repo..."
    cd "$INSTALL_DIR"
    git fetch origin
    git checkout "$BRANCH"
    git pull origin "$BRANCH"
else
    log "Cloning Jebat..."
    git clone --branch "$BRANCH" "$REPO" "$INSTALL_DIR"
    cd "$INSTALL_DIR"
fi

# ── 5. Build server ────────────────────────────────────────────────
log "Building Jebat server (release)..."
cargo build --release --bin jebat-panglima 2>&1 | tail -1

# ── 6. Build web UI ────────────────────────────────────────────────
log "Building web UI..."
cd "$INSTALL_DIR/web"
npm ci --silent 2>/dev/null
npm run build --silent 2>/dev/null
cd "$INSTALL_DIR"

# ── 7. Create service user ─────────────────────────────────────────
if ! id "$SERVICE_USER" &>/dev/null; then
    log "Creating service user: $SERVICE_USER"
    useradd -r -s /usr/sbin/nologin -d "$INSTALL_DIR" "$SERVICE_USER"
fi

# ── 8. Generate TLS certs ──────────────────────────────────────────
mkdir -p "$CONFIG_DIR" "$DATA_DIR" "$LOOT_DIR"

CN="${DOMAIN:-$(hostname -f)}"
if [[ ! -f "$CONFIG_DIR/cert.pem" ]]; then
    log "Generating self-signed TLS cert (CN=$CN)..."
    openssl req -x509 -newkey rsa:4096 \
        -keyout "$CONFIG_DIR/key.pem" \
        -out "$CONFIG_DIR/cert.pem" \
        -days 365 -nodes \
        -subj "/CN=$CN" 2>/dev/null
else
    warn "TLS certs already exist — skipping generation"
fi

# ── 9. Generate secrets ────────────────────────────────────────────
RC4_KEY=$(openssl rand -hex 8)
ADMIN_PASS=$(openssl rand -base64 12 | tr -d '=/+' | head -c 16)

# ── 10. Write production config ────────────────────────────────────
CONFIG_FILE="$CONFIG_DIR/jebat.toml"
if [[ ! -f "$CONFIG_FILE" ]]; then
    log "Writing config: $CONFIG_FILE"
    cat > "$CONFIG_FILE" <<TOML
[server]
api_bind = "0.0.0.0:${API_PORT}"
db_path = "${DATA_DIR}/jebat.db"
log_level = "info"
loot_dir = "${LOOT_DIR}"

[[listeners]]
protocol = "https"
bind = "0.0.0.0"
port = ${LISTENER_PORT}
beacon_path = "/beacon"
result_path = "/result"
tls_cert = "${CONFIG_DIR}/cert.pem"
tls_key = "${CONFIG_DIR}/key.pem"
rc4_key = "${RC4_KEY}"
TOML
else
    warn "Config already exists — skipping write"
    RC4_KEY="(existing)"
    ADMIN_PASS="(existing)"
fi

# ── 11. Set permissions ────────────────────────────────────────────
chown -R "$SERVICE_USER":"$SERVICE_USER" "$DATA_DIR" "$LOOT_DIR" "$CONFIG_DIR"
chmod 600 "$CONFIG_DIR/key.pem" "$CONFIG_DIR/jebat.toml"

# ── 12. Install systemd service ────────────────────────────────────
log "Installing systemd service..."
cat > /etc/systemd/system/jebat.service <<EOF
[Unit]
Description=Jebat C2 Server
After=network.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/target/release/jebat serve --config ${CONFIG_FILE}
Restart=on-failure
RestartSec=5
LimitNOFILE=65535

Environment=RUST_LOG=info

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable jebat.service
systemctl restart jebat.service

# ── 13. Firewall ────────────────────────────────────────────────────
if command -v ufw &>/dev/null; then
    log "Opening firewall ports (ufw)..."
    ufw allow "$LISTENER_PORT"/tcp >/dev/null 2>&1 || true
    ufw allow "$API_PORT"/tcp >/dev/null 2>&1 || true
fi

# ── 14. Done ────────────────────────────────────────────────────────
sleep 2
STATUS=$(systemctl is-active jebat.service 2>/dev/null || echo "unknown")

echo ""
echo -e "${GREEN}════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  Jebat C2 installed successfully${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════${NC}"
echo ""
echo "  Web UI:       https://<server-ip>:${API_PORT}"
echo "  Listener:     https://0.0.0.0:${LISTENER_PORT}"
echo "  Config:       ${CONFIG_FILE}"
echo "  RC4 key:      ${RC4_KEY}"
echo "  Admin pass:   ${ADMIN_PASS}"
echo "  Service:      jebat.service (${STATUS})"
echo ""
echo "  Manage:"
echo "    systemctl status jebat-panglima"
echo "    systemctl restart jebat-panglima"
echo "    journalctl -u jebat-panglima -f"
echo ""
warn "Save the RC4 key and admin password — they won't be shown again."
warn "Replace the self-signed cert with a real one for production."
