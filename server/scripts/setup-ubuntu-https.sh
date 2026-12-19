#!/usr/bin/env bash
# Install Caddy reverse proxy for cinema.example.com on Ubuntu.
# Run on the home server (nas.example), not the desktop.
set -euo pipefail

HOST="${HOMECINEMA_HTTPS_HOST:-cinema.example.com}"
UPSTREAM="${HOMECINEMA_UPSTREAM:-localhost:8787}"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run with sudo: sudo bash $0" >&2
  exit 1
fi

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y caddy

tee /etc/caddy/Caddyfile >/dev/null <<EOF
# Home Cinema — Cloudflare proxied. SSL/TLS mode: Full (recommended) or Flexible.
http://${HOST} {
	reverse_proxy ${UPSTREAM}
}

https://${HOST} {
	tls internal
	reverse_proxy ${UPSTREAM}
}
EOF

caddy validate --config /etc/caddy/Caddyfile
systemctl enable --now caddy
systemctl reload caddy

echo "Caddy listening on :80 and :443 for ${HOST} -> ${UPSTREAM}"
echo "Ensure router forwards TCP 80+443 to this host, OR use Cloudflare Tunnel (deploy/cloudflare-tunnel.md)."
