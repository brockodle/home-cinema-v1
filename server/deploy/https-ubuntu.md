# HTTPS for Google Cast (Ubuntu LTS home server)

Google Cast **Custom Receiver** registration requires:

```
https://YOUR-HOSTNAME/cast-receiver/caf.html
```

Chromecast needs a **publicly trusted** TLS certificate. A bare `https://192.168.x.x` self-signed cert will not work.

Home Cinema itself listens on **HTTP** `:8787`. Terminate TLS in front with a reverse proxy.

## Pick a hostname

You need *some* DNS name that resolves to your server (from the internet for Let's Encrypt, and from your LAN for Chromecast).

| Option | Cost | Notes |
|--------|------|--------|
| **DuckDNS** | Free | e.g. `brockhome.duckdns.org` — [duckdns.org](https://www.duckdns.org/) |
| **No-IP / Dynu / etc.** | Free tier | Same idea |
| **Domain you own** | Paid | Point `A` record at your public IP |
| **Cloudflare Tunnel** | Free | No port forwarding; use a `*.cfargotunnel.com` name or your domain on Cloudflare |

Forward **TCP 80 and 443** on your router to the Ubuntu box (unless you use Cloudflare Tunnel only).

## Option A — Caddy (simplest on Ubuntu)

```bash
sudo apt install -y caddy
sudo tee /etc/caddy/Caddyfile <<'EOF'
homecinema.duckdns.org {
    reverse_proxy localhost:8787
}
EOF
sudo systemctl reload caddy
```

Replace `homecinema.duckdns.org` with your hostname. Caddy obtains and renews Let's Encrypt automatically.

Set on the server `.env`:

```env
PUBLIC_APP_URL=https://homecinema.duckdns.org
GOOGLE_CAST_RECEIVER_APP_ID=XXXXXXXX
```

Restart Home Cinema (`docker compose up -d` or your systemd unit).

Verify:

```bash
curl -sI https://homecinema.duckdns.org/cast-receiver/caf.html
curl -s https://homecinema.duckdns.org/api/cast/config | jq .receiverPageUrl
```

Register in [Cast Developer Console](https://developers.google.com/cast/docs/registration):

```
https://homecinema.duckdns.org/cast-receiver/caf.html
```

## Option B — nginx + Certbot

```bash
sudo apt install -y nginx certbot python3-certbot-nginx
sudo tee /etc/nginx/sites-available/homecinema <<'EOF'
server {
    listen 80;
    server_name homecinema.duckdns.org;

    location / {
        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_buffering off;
        proxy_read_timeout 3600s;
    }
}
EOF
sudo ln -sf /etc/nginx/sites-available/homecinema /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
sudo certbot --nginx -d homecinema.duckdns.org
```

Use the same `PUBLIC_APP_URL` and Cast URL as in Option A.

## Option C — Cloudflare Tunnel (no open ports)

If you cannot forward ports:

```bash
# Install cloudflared — see https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/
cloudflared tunnel --url http://localhost:8787
```

For a stable hostname, create a named tunnel in the Cloudflare Zero Trust dashboard and point it at `http://localhost:8787`. Set `PUBLIC_APP_URL` to that `https://…` URL.

## LAN / hairpin NAT

Chromecast on your Wi‑Fi must reach the **same hostname** in the Cast URL. If `curl https://your-host/...` works from a PC but the TV fails:

- Enable **NAT hairpin / loopback** on your router, or
- Add a **local DNS** override (Pi-hole, router DNS) so the hostname resolves to `192.168.x.x` on LAN while Let's Encrypt still validated via your public IP.

## Desktop app

You can keep direct LAN HTTP for the desktop:

```env
HOMECINEMA_BASE_URL=http://nas.example:8787
```

Only `PUBLIC_APP_URL` on the **server** must match the HTTPS Cast URL. Optionally use HTTPS everywhere:

```env
HOMECINEMA_BASE_URL=https://homecinema.duckdns.org
```
