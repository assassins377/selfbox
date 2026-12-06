# selfbox

Личное приложение «файлы и тексты между моими устройствами»: в одной Wi-Fi — напрямую, из разных сетей — через свой VPS (store-and-forward «почтовый ящик»). Не мессенджер для чужих контактов и не форк LocalSend.

- **Клиент:** Flutter (Dart only) — Android, Linux, Windows (Windows-сборку делает Windows-машина или CI).
- **Релей:** один статический бинарь на Go (`relayd`), Docker, за nginx на 443. Содержимое и имена файлов сервер не видит (E2E, протокол MBX v1).
- **Рабочее имя** `selfbox` / `com.assassins377.selfbox` — заглушка, переименовать: правите `identity.env` и запускаете `scripts/rename.sh`.

Статус: закрыты **P0** (каркас), **P1** (Go-релей), **P2** (крипто, клиент релея, CLI) и **P3** (MVP-приложение: лента, сопряжение, очередь, прокси). Дальше — LAN (P4). План — [`docs/PLAN.md`](docs/PLAN.md), протокол — [`docs/protocol.md`](docs/protocol.md).

## Репозиторий

```
app/          Flutter-клиент
server/       Go-модуль github.com/assassins377/selfbox/server  (cmd/relayd)
deploy/       docker-compose.yml + пример nginx
docs/         PLAN, protocol, RUNBOOK
scripts/      ci.sh, dev-setup-linux.sh, rename.sh
identity.env  имя и applicationId в одном месте
```

Лицензия своего кода — MIT (сторонние пакеты — по их лицензиям).

## Разработка (Linux)

```bash
# инструменты (Flutter 3.50.2, Go 1.27, JDK 17, Android SDK, GTK)
source /home/box/sdk/env.sh          # на сборочной машине, где SDK уже стоит
scripts/dev-setup-linux.sh           # проверка

# клиент
cd app && flutter pub get
flutter run -d linux
flutter run -d <android-id>
flutter test && dart analyze
# GUI <-> CLI (Linux, нужен дисплей или xvfb):
# xvfb-run -a flutter test integration_test -d linux \
#   --dart-define=RELAYD=$PWD/../server/bin/relayd --dart-define=MBX=/path/to/mbx
flutter build apk --release --split-per-abi --target-platform android-arm64
flutter build linux --release

# сервер
cd server && go test ./...
go build -o bin/relayd ./cmd/relayd
RELAY_DATA_DIR=./data RELAY_LISTEN=127.0.0.1:8080 ./bin/relayd serve
# одноразовый токен для первого устройства:
RELAY_DATA_DIR=./data ./bin/relayd bootstrap-token

# dev-CLI (P2): два «устройства» через локальный релей
cd app && dart compile exe tool/mbx_cli.dart -o ../server/bin/mbx && cd ..
server/bin/mbx --home /tmp/A init --relay http://127.0.0.1:8080/mbx/v1 --bootstrap <token>
server/bin/mbx --home /tmp/B join "$(server/bin/mbx --home /tmp/A invite)"
server/bin/mbx --home /tmp/A send-file ./big.mkv      # повторный запуск = докачка
server/bin/mbx --home /tmp/B sync --out ~/Downloads    # --follow = WebSocket

# всё сразу
scripts/ci.sh                  # + E2E=1 для приёмки P2 (файл 220 МБ, обрывы, grep)
scripts/e2e_relay.sh

# релей в Docker (слушает только 127.0.0.1:8080)
docker compose -f deploy/docker-compose.yml up --build -d
curl -s http://127.0.0.1:8080/healthz
```

## Приложение (P3)

Первое устройство: **Устройства → Новое** — адрес relay (`https://…` или `http://127.0.0.1:8080`, путь `/mbx/v1` подставится сам) и одноразовый токен `relayd bootstrap-token`. Остальные: **Добавить устройство** — QR или ссылка `lsbox://`. Для устройства без камеры (ПК): на нём **Подключить по QR** (адрес relay → «Показать QR»), на телефоне **Добавить устройство → Сканировать QR нового устройства** (или ввести код), сверить 6-значный код подтверждения на обоих экранах — новое устройство войдёт само (протокол: `docs/protocol.md` §2.2).

Ключи (`K_space`, seed устройства, токен сессии) хранятся в системном хранилище (Android Keystore / libsecret). На Linux без службы ключей — файл `secrets.json` с правами 0600 в каталоге приложения. Принудительно файл: `SELFBOX_SECRETS=file`. История — локальная SQLite (`selfbox.sqlite`), секреты туда не пишутся.

Прокси только для трафика relay (не для LAN): `http://host:port` или `socks5://host:port` (например, локальный inbound v2rayN / Hiddify), задаётся при сопряжении или в настройках relay.

Сборки: `selfbox-arm64-release.apk` (arm64, < 25 МБ) и `selfbox-linux-x64.tar.gz`.

## Живой VPS

Нужны домен с TLS и SSH. Выкладка — [`docs/RUNBOOK.md`](docs/RUNBOOK.md): `deploy/docker-compose.yml` + `deploy/nginx-relay.conf`, затем `relayd bootstrap-token`. В приложении на первом устройстве указать `https://ваш-домен`. Если прямого доступа нет — прокси, как выше.

Release-подпись Android: положите `app/android/key.properties` (git-игнорируется) с `storeFile` / паролями / `keyAlias`. Без файла release собирается debug-ключом. Не коммитьте `*.jks` и `key.properties`.

Выкладка на VPS и бэкап SQLite — [`docs/RUNBOOK.md`](docs/RUNBOOK.md).
