# RUNBOOK: релей selfbox на VPS

Кратко: TLS держит nginx на 443, `relayd` слушает только localhost:8080, данные в томе `/data` (`relay.sqlite` + `blobs/`).

## 1. Первый запуск

```bash
# на VPS, из клона репозитория (или скопированного deploy/ + образа)
export RELAY_PATH_PREFIX=/mbx/v1   # в проде замените на /<секретный-slug>/v1
docker compose -f deploy/docker-compose.yml up -d --build
curl -sS http://127.0.0.1:8080/healthz          # {"ok":true}
# /healthz в интернет не публиковать
```

Подключите фрагмент `deploy/nginx-relay.conf`: домен, сертификаты Let's Encrypt, `location` с тем же префиксом, что `RELAY_PATH_PREFIX` (без `/v1` в `location` — как в примере `/mbx/`). Обязательно:

- `proxy_set_header X-Forwarded-For $remote_addr;` (затирать, не дописывать);
- `proxy_request_buffering off;` и `client_max_body_size 9m;`
- `proxy_read_timeout 3600s;` для WebSocket и long-poll;
- на `/` — обычный сайт или 404, не релей.

Переменные в `deploy/docker-compose.yml` или `deploy/.env` (не коммитить). В контейнере уже стоит `RELAY_TRUST_PROXY=1`.

## 2. Первое устройство

```bash
docker compose -f deploy/docker-compose.yml exec relayd relayd bootstrap-token
# одноразовый токен, TTL 1 ч — в POST /<prefix>/spaces вместе с space_id и device_pk
```

Дальше устройства присоединяются через `POST /invites` + `POST /devices/join` (в приложении: **Устройства → Добавить устройство**, QR или ссылка `lsbox://`).

## 3. Обслуживание

```bash
docker compose -f deploy/docker-compose.yml exec relayd relayd stats
docker compose -f deploy/docker-compose.yml exec relayd relayd list-devices
docker compose -f deploy/docker-compose.yml exec relayd relayd purge --dry-run
docker compose -f deploy/docker-compose.yml exec relayd relayd purge
```

Janitor и так бежит раз в 10 минут (зависшие uploading > 24 ч, истёкший TTL, полностью ack'нутые после ACK_GRACE, протухшие токены, сироты на диске).

Бэкап SQLite (блобы эфемерны, в бэкап имеет смысл, только если хотите сохранять недокачанное):

```bash
# останавливать не обязательно — WAL
docker compose -f deploy/docker-compose.yml exec relayd \
  sh -c 'echo backup not in distroless; use host sqlite3'
# с хоста, если том смонтирован или через docker cp:
sqlite3 /var/lib/docker/volumes/deploy_relay-data/_data/relay.sqlite ".backup '/tmp/relay.sqlite.bak'"
```

Дистролесс-образ не содержит оболочки. Для `.backup` удобнее смонтировать том в одноразовый контейнер с `sqlite3` или копировать файл тома, пока janitor не пишет.

Смена домена: новый сертификат в nginx, в клиентах — новый URL релея (настройка / QR). Префикс лучше не менять без крайней нужды: старые ссылки сопряжения содержат `u=`.

Квота и TTL: `SPACE_QUOTA_BYTES` (по умолчанию 10 GiB), `DEFAULT_TTL_S=604800` (7 дней), `MAX_TTL_S=2592000`.

## 4. Если IP VPS режется с мобильной сети

Релей — обычный HTTPS на 443. Можно сменить домен, повесить тот же `location` за уже работающий VLESS/Reality fallback, или ходить на релей через системный VPN / SOCKS5 (клиент, P6). CDN (Cloudflare) — запасной вариант, из РФ не опираться.

## 5. Логи

Access-лог `relayd` пишет method, *шаблон* маршрута (без id), status, bytes, duration, IP — без `Authorization`, токенов и query. nginx лучше логировать `$uri` без `$query_string` (см. комментарий в `nginx-relay.conf`).

## Фактическая выкладка (VPS с VPN, без Docker)

Сервер уже занят VPN (xray Reality на 443/tcp, hysteria2 на 443/udp, xray xhttp на 8443/tcp, sing-box, AmneziaWG, WireGuard), поэтому их порты и конфиги не трогаем, Docker не ставим (он правит iptables/FORWARD) и nginx не нужен. Всё лежит отдельно:

- `/opt/selfbox/bin/relayd` — статический бинарь, systemd-юнит `selfbox-relayd` (пользователь `selfbox`, слушает только `127.0.0.1:18080`, данные `/opt/selfbox/data`, `MemoryMax=256M`);
- `/opt/selfbox/bin/caddy` — статический Caddy, юнит `selfbox-caddy`, TLS на **8480/tcp** (8443 занят xray), сертификат Let's Encrypt для `<VPS_IP_с_дефисами>.sslip.io` по HTTP-01 (порт 80 открывается Caddy/certmagic только на время выдачи и продления); HTTP/3 выключен, админ-API выключен, access-логов нет;
- ufw: добавлены только `80/tcp` и `8480/tcp` (комментарий `selfbox …`);
- шаблоны: `deploy/vps/` (`Caddyfile.template`, `relayd.env.template`, юниты, `install.sh`). Секретный префикс `__SLUG__` генерируется при установке (`openssl rand -hex 8`), в репозиторий не попадает.

Адрес для приложения: `https://<VPS_IP_с_дефисами>.sslip.io:8480/<slug>/v1` (хранится на боксе: `/workspace/own-app/secrets/relay-url.txt`). Всё вне `/<slug>/v1/*` и `/healthz` отвечает 404.

Новый одноразовый токен (действует 1 час):

```bash
ssh root@<VPS_IP> 'set -a; . /opt/selfbox/relayd.env; set +a; cd /opt/selfbox; \
  runuser -u selfbox -- env RELAY_DATA_DIR=$RELAY_DATA_DIR RELAY_PATH_PREFIX=$RELAY_PATH_PREFIX \
  /opt/selfbox/bin/relayd bootstrap-token 2>/dev/null'
```

(Не запускать `relayd` без env: по умолчанию он создаст `/data`.)

Обновление (проверено 6 дек 2026 на встречном QR-сопряжении, миграция `0002_pairing` — только новая таблица): бэкап `/opt/selfbox/backup-<ts>/` (старый бинарь + `relay.sqlite*`), скопировать новый `relayd`, `systemctl restart selfbox-relayd` (только свой юнит). Логи: `journalctl -u selfbox-relayd -u selfbox-caddy`. Бэкап: `systemctl stop selfbox-relayd; cp -a /opt/selfbox/data …; systemctl start selfbox-relayd`.

Компромиссы: sslip.io-имя привязано к IP (при смене IP сменится имя и адрес); порт 8480 нестандартный и виден как TLS-сервис; сертификат публичный (виден в CT-логах вместе с именем, но не слагом). Позже релей можно спрятать за существующим VPN: например, SNI-маршрутизацией на 443 (xray fallback/`dest`) — это потребует правки конфига VPN, поэтому сейчас **не делалось**.
