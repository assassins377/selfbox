#!/bin/bash
# Idempotent, additive installer. Touches only /opt/selfbox, two new systemd units,
# and adds two ufw allow rules. Does not touch existing services.
set -euo pipefail
id selfbox >/dev/null 2>&1 || useradd --system --home-dir /opt/selfbox --shell /usr/sbin/nologin selfbox
install -d -o root -g root -m 755 /opt/selfbox /opt/selfbox/bin
install -d -o selfbox -g selfbox -m 700 /opt/selfbox/data /opt/selfbox/caddy
install -m 755 /tmp/selfbox-stage/relayd /opt/selfbox/bin/relayd
install -m 755 /tmp/selfbox-stage/caddy  /opt/selfbox/bin/caddy
install -m 640 -o root -g selfbox /tmp/selfbox-stage/relayd.env /opt/selfbox/relayd.env
install -m 644 /tmp/selfbox-stage/Caddyfile /opt/selfbox/Caddyfile
install -m 644 /tmp/selfbox-stage/selfbox-relayd.service /etc/systemd/system/
install -m 644 /tmp/selfbox-stage/selfbox-caddy.service  /etc/systemd/system/
/opt/selfbox/bin/caddy validate --config /opt/selfbox/Caddyfile --adapter caddyfile
systemctl daemon-reload
systemctl enable --now selfbox-relayd.service
sleep 1
curl -fsS http://127.0.0.1:18080/healthz; echo
ufw allow 80/tcp comment 'selfbox ACME http-01'
ufw allow 8480/tcp comment 'selfbox relay TLS'
systemctl enable --now selfbox-caddy.service
