# deploy

- `docker-compose.yml` — релей на `127.0.0.1:8080`, том `/data`, `RELAY_TRUST_PROXY=1`.
- `nginx-relay.conf` — фрагмент для 443 (TLS держит nginx, не Go).

Поднимать из корня репозитория:

```bash
docker compose -f deploy/docker-compose.yml up -d --build
curl -s http://127.0.0.1:8080/healthz
```

Прод: см. `docs/RUNBOOK.md`. В проде смените `RELAY_PATH_PREFIX` на секретный slug.
