#!/usr/bin/env bash
# Publishes dashboard/index.html and infra/Caddyfile to the server, then recreates Caddy (picks up env changes).
set -euo pipefail
cd "$(dirname "$0")/.."
SSH_TARGET="${SSH_TARGET:-ec2-user@54.163.193.44}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/anand-n8n.pem}"
scp -q -i "$SSH_KEY" -o LogLevel=ERROR dashboard/index.html "$SSH_TARGET:~/n8n/dashboard/index.html"
scp -q -i "$SSH_KEY" -o LogLevel=ERROR infra/Caddyfile "$SSH_TARGET:~/n8n/Caddyfile.new"
ssh -i "$SSH_KEY" -o LogLevel=ERROR "$SSH_TARGET" 'cd ~/n8n && cp Caddyfile backups/Caddyfile.bak-$(date +%s) && mv Caddyfile.new Caddyfile \
  && sudo docker compose up -d caddy >/dev/null 2>&1 && sleep 3 \
  && sudo docker compose exec -T caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile 2>&1 | tail -1'
echo "published: https://n8n.abhishekanandok.com/dashboard/"
