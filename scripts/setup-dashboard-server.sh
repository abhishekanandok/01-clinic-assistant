#!/usr/bin/env bash
# One-time (idempotent) server setup for /dashboard: bcrypt the dashboard password, add Caddy env + volume.
# Reads DASHBOARD_USER, DASHBOARD_PASSWORD, CLINIC_ADMIN_SECRET from ../.env (local). Re-run to change the password.
set -euo pipefail
cd "$(dirname "$0")/.."
SSH_TARGET="${SSH_TARGET:-ec2-user@54.163.193.44}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/anand-n8n.pem}"
get() { grep -E "^$1=" ../.env | head -1 | cut -d= -f2-; }
USER_=$(get DASHBOARD_USER); PASS=$(get DASHBOARD_PASSWORD); SECRET=$(get CLINIC_ADMIN_SECRET)
[[ -n "$USER_" && -n "$PASS" && -n "$SECRET" ]] || { echo "Set DASHBOARD_USER, DASHBOARD_PASSWORD, CLINIC_ADMIN_SECRET in .env"; exit 1; }
ssh -i "$SSH_KEY" -o LogLevel=ERROR "$SSH_TARGET" "DU='$USER_' DP='$PASS' DS='$SECRET' bash -s" <<'REMOTE'
set -euo pipefail
cd ~/n8n
mkdir -p dashboard
HASH=$(sudo docker compose exec -T caddy caddy hash-password --plaintext "$DP" </dev/null | tr -d '\r')
for k in DASHBOARD_USER DASHBOARD_HASH CLINIC_ADMIN_SECRET; do sed -i "/^$k=/d" .env; done
{ echo "DASHBOARD_USER=$DU"; echo "DASHBOARD_HASH='$HASH'"; echo "CLINIC_ADMIN_SECRET=$DS"; } >> .env
python3 - <<'PY'
p = 'docker-compose.yml'; s = open(p).read()
if '/srv/dashboard' not in s:
    s = s.replace("      - ./Caddyfile:/etc/caddy/Caddyfile:ro\n",
                  "      - ./Caddyfile:/etc/caddy/Caddyfile:ro\n      - ./dashboard:/srv/dashboard:ro\n", 1)
if 'DASHBOARD_HASH' not in s:
    s = s.replace("  caddy:\n    image: caddy:2\n    restart: unless-stopped\n",
                  "  caddy:\n    image: caddy:2\n    restart: unless-stopped\n    environment:\n"
                  "      - DASHBOARD_USER=${DASHBOARD_USER}\n      - DASHBOARD_HASH=${DASHBOARD_HASH}\n"
                  "      - CLINIC_ADMIN_SECRET=${CLINIC_ADMIN_SECRET}\n", 1)
open(p, 'w').write(s)
PY
sudo docker compose config -q && echo "compose ok"
REMOTE
echo "server prepared; now run: bash scripts/deploy-dashboard.sh"
