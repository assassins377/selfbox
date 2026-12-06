# План: своё приложение «файлы и тексты между моими устройствами» (LAN + свой VPS)

> Спецификация для AI-кодинг-агентов: монорепозиторий пишется **с нуля**, без форка LocalSend и без совместимости с его протоколом.
> Язык клиента — **только Dart/Flutter**, без Rust и без flutter_rust_bridge. Релей-сервер — **один бинарь на Go**.
> Идеи и «подводные камни» взяты из чтения LocalSend (`/workspace/localsend-fork/src`, коммит `2da80e7`, приложение 1.19.0). Версии пакетов проверены на pub.dev / proxy.golang.org / GitHub **6 декабря 2026**. Перед внедрением версии стоит перепроверить.
> Рабочее имя репозитория и приложения — `selfbox` (сменить в фазе P0). Протокол — **MBX v1**.

---

## 0. Решения в одном экране

| Вопрос | Решение |
|---|---|
| Клиент | Flutter, Dart only, платформы: **Android, Linux, Windows**. iOS/macOS — вне скоупа. |
| Сервер | Go, один статический бинарь (`CGO_ENABLED=0`), Docker, за nginx на **443**. SQLite + файлы на диске. |
| LAN | Прямая передача HTTP между устройствами. Обнаружение: свой UDP multicast + broadcast-запасной + mDNS (Bonsoir) как второй канал. На Android — MulticastLock и runtime-разрешение `ACCESS_LOCAL_NETWORK` (Android 17+). |
| Интернет | Store-and-forward «почтовый ящик» на VPS: чанки с докачкой, уведомление по WebSocket, запасной long-poll. |
| Идентичность | Устройство = пара Ed25519. Пространство «все мои устройства» = ключ `K_space`. Сопряжение по QR (работает **и без VPS**). |
| E2E | VPS не читает содержимое и имена файлов. ChaCha20-Poly1305 + HKDF-SHA256, ключ на каждый элемент. Тот же формат — и в реле и в LAN (один код). |
| История | Лента как «Избранное» в Telegram: drift/SQLite, тред «Все устройства» + треды по устройству. |
| Оффлайн | Очередь исходящих переживает перезапуск, докачка чанков. |
| Фон Android | Foreground service (`dataSync`) на время передач; HTTP-сервер LAN в фоне — отдельная опция. |
| Совместимость с LocalSend | **Не нужна.** Свой порт и своя multicast-группа, чтобы не пересекаться, если LocalSend установлен рядом. |
| State / маршруты | Riverpod 3 + go_router (больше документации и примеров для агентов, чем у refena). |
| Крипто в Dart | `cryptography_plus` + `cryptography_flutter_plus` (нативное ускорение на Android). Тяжёлая работа — в `Isolate.run`. |

**Фазы:** P0 каркас → P1 Go-сервер → P2 Dart-протокол и крипто → **P3 MVP (QR + текст/файлы через VPS между телефоном и ПК)** → P4 LAN и маршрутизация → P5 лента-чат → P6 надёжность и фон → P7 шлифовка и релизы.

Оценка «вечерами с AI» (вечер ≈ 3–4 часа): **примерно 24–34 вечера** до удобного личного приложения (P0–P6), из них MVP (P0–P3) — **12–17 вечеров**.

---

## 1. Цели и не-цели

**Нужно**
- С телефона на ПК и обратно: тексты, файлы, фото, видео.
- В одной Wi-Fi/LAN-сети — напрямую, быстро, без интернета и без VPS.
- В разных сетях — через свой VPS, даже если получатель сейчас офлайн (заберёт позже).
- История передач в виде чата, в том числе когда оба устройства не в сети (локальная БД).
- Личное использование (2+ своих устройства), не публичный мессенджер.

**Не нужно (упрощаем относительно форка LocalSend)**
- Совместимость с протоколом LocalSend, WebRTC, TURN, публичный signaling.
- iOS, macOS, веб-клиент, шаринг в браузер по ссылке.
- Несколько пространств, чужие контакты, группы, боты.
- Публикация в F-Droid / сторы (личная сборка APK / AppImage / zip).
- Forward secrecy, ротация эпох ключей — не в MVP (честно описано в §5.6).

---

## 2. Структура монорепозитория

```
selfbox/
  AGENTS.md                 # правила для AI-агентов (выжимка §14)
  README.md
  docs/
    PLAN.md                 # этот документ (или ссылка)
    protocol.md             # канон протокола MBX v1 (вынести из §5, как только стабилизируется)
    MANUAL_QA.md
    RUNBOOK.md              # VPS, смена домена, бэкап SQLite
  app/                      # Flutter-проект (pubspec.yaml здесь)
    lib/
      main.dart
      app.dart
      crypto/               # обёртки над cryptography_plus, test vectors
      protocol/             # DTO, подписи, ссылки lsbox://, константы (чистый Dart)
      lan/                  # UDP discovery, HttpServer, LAN-клиент
      relay/                # HTTP/WS клиент релея, sync, pairing
      data/                 # drift: таблицы, DAO, app_database.dart
      transfer/             # очередь, чанкер, маршрутизация LAN/релей
      ui/                   # страницы и виджеты
      platform/             # MethodChannel: MulticastLock, share intent, content URI
      l10n/                 # slang или gen-l10n (ru, en)
    android/  linux/  windows/  test/
  packages/                 # необязательно на старте; если разрастётся —
                            # вынести protocol в packages/mbx_protocol (чистый Dart)
  server/                   # Go-модуль github.com/<you>/selfbox/server
    cmd/relayd/main.go      # подкоманды: serve, bootstrap-token, list-devices, purge, stats
    internal/
      api/  auth/  store/  blob/  janitor/  notify/  config/
    migrations/0001_init.sql
    Dockerfile
    go.mod  go.sum
  deploy/
    docker-compose.yml
    nginx-relay.conf
    README.md
  scripts/
    ci.sh  e2e_relay.sh  dev-setup-linux.sh
```

Один git-репозиторий, две независимо собираемые части: `app/` и `server/`. Общий контракт — `docs/protocol.md` (и зеркальные константы в Dart и Go: версии, имена заголовков, коды ошибок). Автогенерацию общего кода между Dart и Go **не делаем** — типов мало, расхождения ловят контрактные тесты (§13).

---

## 3. Рекомендуемые библиотеки

Версии зафиксированы на 2026-12-06. В `pubspec.yaml` / `go.mod` пинить точно; комментарий «зачем» — в CHANGELOG или в AGENTS.md.

### 3.1 Flutter / Dart (проверено на pub.dev)

| Назначение | Пакет | Версия | Заметки |
|---|---|---|---|
| SDK | Flutter stable **3.50.2** (Dart **3.14.2**) | релиз 2026-12-05 | Ставить через официальный tarball или FVM. |
| Состояние | `flutter_riverpod` | 3.5.0 | Документации больше, чем у refena. |
| Навигация | `go_router` | 18.1.5 | |
| БД | `drift` 2.35.4 + `drift_flutter` 0.3.1 + `sqlite3` 3.9.2 | | **`sqlite3_flutter_libs` помечен EOL** — не брать, использовать `drift_flutter`. |
| Крипто | `cryptography_plus` 3.0.0 + `cryptography_flutter_plus` 3.2.0 | 2026-03 / 2026-09 | Форк `package:cryptography` (оригинал 2.9.0 последний раз выходил 2025-11). Есть Ed25519, ChaCha20-Poly1305, HKDF-SHA256; на Android — платформенное ускорение. |
| HTTP-клиент | `dio` | 5.11.1 | Прогресс, CancelToken, прокси. Для простых запросов достаточно. |
| WebSocket | `web_socket_channel` | 3.0.3 | Клиент релея. |
| mDNS | `bonsoir` | 7.1.6 | Advertise + browse, нативные реализации Android/Linux/Windows. Не путать с `multicast_dns` (только запросы, без нормального анонса). |
| UDP multicast/broadcast | `dart:io` `RawDatagramSocket` | — | Свой протокол (§5.4). Отдельный пакет `udp` заброшен (2022). |
| MulticastLock | **свой MethodChannel** (10–20 строк Kotlin) | — | Пакет `multicast_lock` 0.0.5 (2018) не брать. `wifi_iot` слишком тяжёлый для одной функции. |
| Секреты | `flutter_secure_storage` | 11.2.0 | Android Keystore, Windows DPAPI, Linux libsecret; на Linux без keyring — файл 0600 и предупреждение в UI. |
| QR показать | `pretty_qr_code` | 3.6.0 | |
| QR сканировать | `mobile_scanner` | 7.5.0 | На Android по умолчанию CameraX/ML Kit (для личного приложения ок). |
| Файлы | `file_picker` 13.4.1, `file_selector` 1.1.0 (desktop) | | Для медиа на телефоне достаточно `file_picker` / `image_picker` 1.2.4; `wechat_assets_picker` — только если не хватит UX галереи. |
| content:// | `uri_content` | 4.0.1 | Чтение Android URI (share intent и SAF). |
| Открыть файл | `open_filex` | 5.0.0 | Более живой форк `open_file`. |
| Share incoming | `share_handler` | 0.0.25 | Последний релиз 2025-07, но рабочих альтернатив мало. Обязательно учесть гонку `onNewIntent` (§4). |
| Фон Android | `flutter_foreground_task` | 11.0.3 | Тип `dataSync`. |
| Периодический sync | `workmanager` | 0.10.10 | Минимум раз в 15 мин, не «мгновенно». |
| Уведомления | `flutter_local_notifications` | 23.0.4 | |
| Сеть/устройство | `connectivity_plus` 7.3.2, `network_info_plus` 8.2.2, `device_info_plus` 13.3.0, `permission_handler` 13.0.2, `wakelock_plus` 1.8.2 | | |
| Десктоп | `window_manager` 0.7.2, `tray_manager` 0.9.2, `desktop_drop` 0.9.2, `pasteboard` 0.6.2 | | Все обновлялись в 2026. |
| Прочее | `path_provider` 2.1.6, `uuid` 4.6.0 (есть v7), `mime` 2.1.0, `logging` 1.3.0, `intl`, `collection` | | |
| i18n | `slang` 4.19.3 + `slang_flutter` 4.19.0 **или** встроенный `gen-l10n` | | Для двух языков (ru/en) `gen-l10n` проще и меньше магии. Рекомендация: **gen-l10n**. |
| Картинки/превью | `image` 4.13.1 | | Миниатюры в изоляте. `video_thumbnail` 0.5.6 давно не обновлялся — в MVP превью видео не делать (иконка + имя + размер). |
| Кодоген | `drift_dev` + `build_runner` 2.17.1 | | Только drift (и l10n). **Не подключать** freezed/json_serializable/dart_mappable на старте: DTO протокола немного, пишем руками или через `package:json`/ручной `toJson`. |

HTTP-сервер на устройстве: **`dart:io` `HttpServer`**, без shelf.

### 3.2 Go (проверено на GitHub / proxy.golang.org)

Текущий стабильный Go: **1.27.4** (также жив 1.26.11). Пишем под 1.27, в Dockerfile — `golang:1.27`.

| Назначение | Модуль | Версия | Заметки |
|---|---|---|---|
| Роутер | `github.com/go-chi/chi/v5` | v5.5.0 | Лёгкий, идиоматичный. gin/echo не нужны. |
| Rate limit | `github.com/go-chi/httprate` | v0.16.1 | |
| WebSocket | `github.com/coder/websocket` | v1.8.15 | Активно сопровождаются (push 2026-12). `gorilla/websocket` последний push — 2025-03, не брать как основу. |
| SQLite без CGO | `modernc.org/sqlite` | v1.64.0 | Чистый Go, простой кросс-компил и Docker. `mattn/go-sqlite3` требует CGO — хуже для «один статический бинарь». |
| Миграции | `github.com/pressly/goose/v3` | v3.30.2 | SQL-файлы в `server/migrations/`. |
| Логи | `github.com/rs/zerolog` | v1.35.1 | JSON, без секретов. |
| Крипто на сервере | стандартная библиотека (`crypto/ed25519`, `crypto/sha256`, `crypto/rand`) | — | Сервер **только проверяет подписи** устройств, содержимое не шифрует. `golang.org/x/crypto` v0.60.0 — только если понадобится что-то сверх std. |
| CLI | стандартный `flag` + простые подкоманды | — | cobra не обязателен. |
| CORS | не нужен (нет веб-клиента) | | |

---

## 4. Куда подсмотреть в LocalSend (не копировать протокол)

Исходники: `/workspace/localsend-fork/src`. Смотреть идеи и грабли, писать свой код.

| Тема | Файлы | Зачем смотреть |
|---|---|---|
| UDP multicast, группа `224.0.0.0/24`, один сокет на интерфейс, burst анонсов | `packages/core/src/multicast/mod.rs`, `multicast/socket.rs`; константы в `packages/localsend_isolates/lib/constants.dart` | На части Android **принимается только группа из 224.0.0.0/24**. Один сокет на весь хост часто шлёт не на тот интерфейс (VPN, docker0). Burst 100/500/2000 мс — чтобы не терять первый пакет. |
| Список интерфейсов, фильтр VPN/виртуальных | `packages/localsend_isolates/lib/util/network_interfaces.dart`, `packages/core/src/util/interface.rs` | Игнорировать tun/wg/docker по умолчанию, но дать белый/чёрный список (иначе при VPN пропадает LAN). |
| Поэтапный scan: сначала multicast, потом HTTP по подсети | `app/lib/provider/network/scan_facade.dart` | Дешёвое обнаружение первым, сканирование /24 — только если за ~1 с никого не нашли. |
| Android 17+ `ACCESS_LOCAL_NETWORK` | `app/android/app/src/main/AndroidManifest.xml`; `MainActivity.kt` (`PERMISSION_ACCESS_LOCAL_NETWORK`, `API_LEVEL_ANDROID_17 = 37`, `requestLocalNetworkPermission`) | Без runtime-разрешения локальный трафик на новых Android просто молчит. Константы в SDK может ещё не быть — строка `"android.permission.ACCESS_LOCAL_NETWORK"`. |
| Foreground service | `packages/localsend_isolates/lib/util/foreground_service.dart`, `transfer_notification.dart`; манифест `FOREGROUND_SERVICE_DATA_SYNC` + `foregroundServiceType="dataSync"` | Старт **только из переднего плана** (Android 12+ иначе отказывает); троттлинг обновления уведомления (~500 мс); очередь start/update/stop, чтобы не гоняться за флагом; `allowWakeLock` + `allowWifiLock`; POST_NOTIFICATIONS на Android 13+. |
| Share intent, гонка при холодном старте | `MainActivity.kt` (`pendingShareIntents`, `shareIntentReady`); `app/lib/util/native/channel/android_channel.dart` (`flushPendingShareIntentsAndroid`); `app/lib/config/init.dart` (~строки 285–310) | `share_handler` **теряет** `ACTION_SEND`, если `onNewIntent` пришёл до подписки Dart на поток. Нужно буферизовать в Activity и отдать после `shareIntentReady`. Не чистить кэш входящих файлов, если шаринг уже пришёл. |
| Выбор файлов и content URI | `app/lib/util/native/file_picker.dart`, `cross_file_converters.dart`; `packages/localsend_isolates/lib/util/content_uri_helper.dart`; Kotlin `FastDocumentFile.kt`, `FileOpener.kt`; пакет `uri_content` | На Android путь — часто `content://`, не POSIX. Нужно уметь читать/писать через URI, угадывать имя, открывать в системном просмотрщике. |
| Открыть файл/папку | `app/lib/util/native/open_file.dart`, `open_folder.dart` | Desktop vs Android content URI. |
| Сохранение входящего | `packages/localsend_isolates/lib/src/task/server/file_saver.dart` | Имена-коллизии, «сохранить в Загрузки», обход path traversal. |
| HTTP discovery timeout | `constants.dart`: `defaultDiscoveryTimeout = 500` | LAN отвечает сразу или никак; длинный таймаут тормозит скан подсети. |

Что **не** тащить: протокол `/api/localsend/v2`, mTLS на самоподписанных RSA-сертификатах, WebRTC-signaling (`webRTCEnabled = false`), историю из 30 записей в SharedPreferences, refena, Rust-мост.

---

## 5. Протокол MBX v1

Канон после стабилизации — вынести в `docs/protocol.md`. Любое несовместимое изменение — bump `v` и тесты совместимости. Префикс путей релея настраивается (секретный slug).

Общие правила: JSON UTF-8 для управляющих запросов; бинарь для чанков; id — UUID v7 (строка) или 16 байт hex; время — Unix seconds UTC; в URL — hex/uuid, не сырой бинарь.

### 5.1 Константы по умолчанию

| Параметр | Значение |
|---|---|
| LAN HTTP и UDP порт | **18764** (не 53317, чтобы не конфликтовать с LocalSend) |
| Multicast IPv4 | **224.0.0.179** (обязательно из `224.0.0.0/24`, но не `.167` LocalSend) |
| Multicast IPv6 (опционально, не MVP) | не обязателен |
| mDNS тип | `_selfbox._tcp` (или `_mbx._tcp`), порт 18764 |
| Чанк (шифртекст) | 1 MiB; клиент может выбрать 256 KiB…4 MiB; сервер принимает до 8 MiB |
| Макс. элемент / квота пространства | 4 GiB / 10 GiB (настройки сервера) |
| TTL элемента на VPS | 7 суток после commit, макс. 30 суток |
| Inline-текст | ≤ 4 KiB шифртекста, без чанков, в манифесте |
| Токен релея | 24 ч, opaque (на сервере хранится SHA-256) |
| Приглашение релея | 10 мин, одноразовое |
| Префикс релея | `/mbx/v1` или `/<secret-slug>/v1` |

### 5.2 Идентичность и сопряжение

- Устройство: `device_sk` / `device_pk` (Ed25519), `device_id = hex(SHA-256(device_pk)[:16])`.
- Пространство: `K_space` — 32 случайных байта на первом устройстве. `space_id = hex(HKDF-SHA256(K_space, info="mbx/space-id")[:16])`. Сервер и LAN-пакеты видят `space_id`, обратить его в `K_space` нельзя.
- Сопряжение **без VPS** (обязательный сценарий): существующее устройство показывает QR/ссылку

  `lsbox://join?s=<space_id>&k=<b64url K_space>&d=<device_id>&p=<b64url pk>&a=<alias>&v=1`

  Новое устройство сохраняет `K_space`, генерирует свои ключи, считает устройство-источник уже известным пиром. Дальше они находят друг друга по LAN.
- Сопряжение **с VPS**: в ссылку добавляются `u=<https base URL релея>` и `i=<invite_token>`. Новое устройство ещё и вызывает `POST /devices/join`. Существующее перед этим делает `POST /invites`.
- QR содержат секрет — показывать лично, TTL 10 минут. ПК без камеры вставляет ссылку текстом (можно передать её уже сопряжённым LAN-каналом).
- Отзыв устройства: локально удалить из пиров + `DELETE /devices/{id}` на сервере. У отозванного остаётся `K_space` (ограничение MVP, см. §5.6).
- Резервная копия: 24 слова (BIP-39-подобная кодировка `K_space`) на экране «фраза восстановления». Потеря всех устройств + фразы = невозможность расшифровать то, что ещё лежит на VPS.

### 5.3 Криптография содержимого

Кейдеривация (HKDF-SHA256, IKM = `K_space`):

| Ключ | `info` / salt | Назначение |
|---|---|---|
| `k_meta` | info=`mbx/meta` | не используем отдельно; метаданные шифруются ключом элемента |
| `k_item` | salt=`item_id` (16 raw bytes), info=`mbx/item/v1` | корень элемента |
| `k_item_meta` | HKDF(`k_item`, info=`meta`) | AEAD метаданных |
| `k_chunk` | HKDF(`k_item`, info=`chunk`) | AEAD чанков |

Формат (не менять без bump `v` в конверте):

- Метаданные: `0x01 || nonce(12, random) || ChaCha20-Poly1305(k_item_meta, nonce, plaintext_meta, aad="mbx1/meta" || item_id)`.
  Plaintext JSON (затем паддинг до кратного 256 B): `{v:1, kind:"text|file|image|video|audio", name, mime, size, sha256, created_at, sender_device_id, reply_to?, text?, chunk_size, chunk_count}`. Для текста короткое тело можно класть в `text` и не делать чанки.
- Чанк `i` (u32): nonce = `0x00000000 || u64_be(i)` (12 B, детерминированный — безопасно, потому что `k_item` уникален).
  `ct_i = ChaCha20-Poly1305(k_chunk, nonce, pt_i, aad="mbx1/chunk" || item_id || u32_be(i) || last_flag)`, `last_flag=1` у последнего чанка (защита от усечения).
- Каждый чанк расшифровывается независимо → параллелизм и докачка.
- `X-Chunk-Sha256` (hex SHA-256 шифртекста) — транспортная целостность; сервер сверяет, но секрета не знает.
- SHA-256 открытого файла внутри метаданных проверяет получатель после сборки.

Тест-векторы (фиксированные ключи, item_id, plaintext) кладём в `app/test/crypto/vectors.json` и, зеркально, в `server/internal/...` не нужно — сервер крипто не делает. Достаточно Dart-тестов + «сервер не содержит открытого текста» в e2e.

### 5.4 Обнаружение в LAN

Три канала, независимые, результат сливается по `device_id`:

1. **UDP multicast** на `224.0.0.179:18764` — основной.
2. **UDP broadcast** на `255.255.255.255:18764` и направленный broadcast подсети — запасной, если IGMP/multicast режут (некоторые гостевые Wi-Fi, Windows, корпоративные AP).
3. **mDNS** через Bonsoir (`_selfbox._tcp`), TXT: `id=<device_id>`, `space=<space_id>`, `ver=1`. Не единственный канал: на Android NSD бывает капризным.

Пакет UDP — JSON, ≤ 1200 байт:

```json
{
  "v": 1,
  "t": "hello",
  "space": "<hex space_id>",
  "device": "<hex device_id>",
  "pk": "<b64url>",
  "port": 18764,
  "alias": "Pixel",
  "ts": 1765000000,
  "sig": "<b64url Ed25519(sk, \"MBX1-hello\" || space || device || port || ts)>"
}
```

Правила: игнорировать чужой `space`, плохую подпись, свой `device_id`, `|now-ts| > 5 мин`. Анонс при старте бурстом (0 / 0.5 / 2 с) и каждые 15 с, пока «доступен в LAN». Ответ отдельным hello не обязателен (достаточно регулярных анонсов). Опционально `t":"bye"`.

Если за 1 с никого не видно — **HTTP-проба** известных пиров по последним IP и, по кнопке «Найти в сети», ограниченный скан /24 (`GET /lan/v1/health` или `POST /lan/v1/hello`, таймаут 400–500 мс, конкурентность ~50, как идея из `scan_facade.dart`). Ручной ввод IP — всегда есть.

На Android перед bind/join:

1. Взять **MulticastLock** (`WifiManager.createMulticastLock`, reference-counted) и держать, пока discovery включён.
2. Запросить `ACCESS_LOCAL_NETWORK`, если SDK ≥ 37.
3. Разрешения: `CHANGE_WIFI_MULTICAST_STATE`, `ACCESS_WIFI_STATE`, `ACCESS_NETWORK_STATE`, `INTERNET`.

Сокеты: SO_REUSEADDR; **по одному UDP-сокету на интерфейс** (урок LocalSend); не джоиниться на tun/wg/docker по умолчанию. Windows: предупреждение про брандмауэр, если bind удался, а входящих нет.

### 5.5 LAN API (прямая передача)

Получатель поднимает `HttpServer` на `0.0.0.0:18764`. В MVP — **обычный HTTP** (не TLS): аутентификация подписью, содержимое и так в E2E. TLS на LAN — фаза P7, если понадобится.

Сессия:

1. `POST /lan/v1/session` `{device_id, pk}` → `{nonce}` (32 байта).
2. `POST /lan/v1/session/auth` `{device_id, sig: Ed25519(sk, "MBX1-lan" || nonce)}` → `{token, expires_in}` (токен только в памяти получателя, 1 ч). Дальше `Authorization: Bearer <token>`.
3. Принимаем только устройства того же `space`, чей `pk` уже известен (из QR или из подписанного hello). Неизвестного — 403 «сначала сопрягите».

Передача (формат тела как у релея, один клиентский код):

- `POST /lan/v1/items` — манифест: `item_id`, `chunk_size`, `chunk_count`, `cipher_size`, `meta` (AEAD), опционально `inline`. Ответ `201` или `409`, если получатель занят/отклонил. В настройках: «автоприём от своих устройств» (по умолчанию **вкл** — это личное приложение).
- `GET /lan/v1/items/{id}` — состояние и `chunks_present` (для докачки).
- `PUT /lan/v1/items/{id}/chunks/{n}` — тело = шифртекст, заголовки `Content-Length`, `X-Chunk-Sha256`. Идемпотентно: тот же хеш → 200, другой → 409.
- `GET /lan/v1/items/{id}/chunks/{n}` — не обязателен в LAN (получатель уже пишет на диск).
- `POST /lan/v1/items/{id}/commit` | `POST .../cancel`.
- `GET /lan/v1/health` → `{v:1, device, alias}` без секретов (для скана).

Отправитель выбирает лучший известный IPv4 пира (последний успешный), таймаут коннекта короткий (2 с), при неудаче — следующий адрес или релей.

### 5.6 Релей API

Базовый URL: `https://<домен>/<prefix>` (prefix = `/mbx/v1` или секретный).

**Auth**

1. `POST /auth/challenge` `{device_id}` → `{nonce, expires_in: 60}`.
2. `POST /auth/token` `{device_id, nonce, sig: Ed25519(sk, "MBX1-auth" || nonce || device_id)}` → `{token, expires_in}`.
3. `Authorization: Bearer <token>`. Для WebSocket — **заголовок**, не query (иначе токен попадёт в логи nginx).

401 → клиент проходит challenge заново. 403 — устройство отозвано. 429 + `Retry-After`.

**Пространство и устройства**

- Разово на VPS: `relayd bootstrap-token` печатает одноразовый токен (в БД — хеш, TTL 1 ч).
- `POST /spaces` `{bootstrap_token, space_id, device_pk, enc_profile}` → 201. `enc_profile` = AEAD(`k_item`-подобный ключ из `K_space`, info=`mbx/profile`, тело `{alias, deviceType, model}`) — сервер имён не знает.
- `POST /invites` → `{invite_token, expires_in}`.
- `POST /devices/join` `{space_id, invite_token, device_pk, enc_profile}` → 201 `{device_id}`.
- `GET /devices`, `DELETE /devices/{device_id}`.

**Элементы (почтовый ящик)**

- `POST /items` — `item_id` задаёт клиент (идемпотентный повтор с тем же телом → 200). Тело:

  `{item_id, recipients: "all" | ["<device_id>", ...], chunk_size, chunk_count, cipher_size, meta, inline?, ttl_s}`

  Ответ `201 {item_id, state:"uploading"}`; 413/507 — лимит/квота.
- `GET /items/{id}` — манифест + `chunks_present` + `state`.
- `PUT /items/{id}/chunks/{n}` — как в LAN, плюс идемпотентность и 422 при неверном хеше.
- `POST /items/{id}/commit` — проверка, что все чанки на месте; выдаётся монотонный `seq` пространства; создаются `deliveries`; в WS уходит уведомление. Ответ `{seq}`.
- `GET /items/{id}/chunks/{n}` — шифртекст, желательно `Range` и `ETag=sha256`. В MVP скачиваем только после `committed`.
- `POST /items/{id}/ack` — получатель подтвердил у себя. `DELETE /items/{id}` — удалить у всех.

**Лента и «будильник»**

- `GET /feed?after=<seq>&limit=100&wait=25` — `{items:[...], next_seq}`. `wait>0` = long-poll (работает через любой прокси, даже без WS).
- `GET /events` — Upgrade WebSocket. Сообщения: `{"t":"new","seq":123}`, `{"t":"deleted","item_id":"..."}`, `{"t":"device",...}`, ping каждые 30 с. Клиент после события **всегда** тянет `/feed?after=`: источник правды — лента, WS можно потерять.
- Нет WS → long-poll; нет и его → периодический опрос (15–30 с, с backoff).

**Прочее:** `GET /healthz` только на localhost (не публиковать в nginx). `GET /version` (`{proto:1, server:"0.1.0"}`) в проде можно выключить. Ошибки: `{"error":"code","message":"..."}`.

**Что VPS видит и чего не видит.** Видит: размеры (с точностью до паддинга), время, число устройств, IP клиентов, id устройств. Не видит: тексты, имена файлов, mime, алиасы, содержимое. Нет forward secrecy: кража `K_space` раскрывает всё, что ещё лежит на диске в пределах TTL. Для личного приложения это принято.

---

## 6. Клиент: архитектура

Слои в `app/lib/` (зависимости только вниз):

```
ui  →  transfer (очередь, роутер LAN/релей)  →  lan/ + relay/  →  protocol/ + crypto/
ui  →  data/ (drift)
platform/ — тонкие каналы
```

- **`crypto/`** — единственное место, где вызывается `cryptography_plus`. Векторы + негативные тесты (подмена, усечение, перестановка чанка). Хеширование и шифрование больших файлов — `Isolate.run` / свой isolate с портами, чтобы не замораживать UI. Читать и писать потоково, не грузить гигабайт в память.
- **`protocol/`** — константы, сборка/разбор `lsbox://`, подпись hello/auth, DTO. Чистый Dart, юнит-тесты без Flutter.
- **`data/`** — drift, файл `selfbox.sqlite` через `path_provider`. Таблицы (минимально):

  ```
  peers        (device_id PK, alias, pk, is_self, last_lan_ip, last_seen, revoked)
  chat_items   (id PK=item_id, thread_id /* 'all' | device_id */, direction,
                sender_id, kind, text, file_name, mime, size, sha256, local_path,
                transport /* lan|relay */, relay_seq, state, progress, error,
                created_at, received_at, reply_to)
  outbox       (item_id PK, attempts, next_retry_at, last_error, source_path, source_uri)
  relay_cursor (id PK, last_seq)
  kv           (key, value)
  ```

  Индекс `(thread_id, created_at DESC)`, уникальность `relay_seq`. Миграции drift с первого дня.
- **`transfer/`** — единая очередь: пользователь нажал «отправить» → запись в `chat_items`+`outbox` в одной транзакции → воркер. Маршрутизация (P4): если пир виден в LAN (свежий hello и короткий probe) — LAN, иначе релей. «Все устройства» — всегда релей (без дублей по LAN). Настройка «только LAN / только релей / авто».
- **`relay/`** — dio + WS, курсор, backoff, прокси (`http://`, `socks5://` из настроек).
- **`lan/`** — сокеты, HttpServer, клиент сессии.
- **Riverpod**: `chatRepositoryProvider`, `outboxProvider`, `relaySyncProvider`, `lanDiscoveryProvider`, `settingsProvider`, `peersProvider`. Один долгий цикл sync (как «слушатель на всё время жизни приложения»).
- **Секреты:** `K_space` и `device_sk` только в `flutter_secure_storage`, не в drift и не в логах.

UI (простой Material 3, ru/en, светлая/тёмная тема системы):

- Главное — **чат**: список тредов («Все устройства» + по пиру, бейдж непрочитанного, значок LAN/облако) и лента пузырей. На десктопе — две панели, на телефоне — стек.
- Композер: текст, вложение, на десктопе drag-and-drop и вставка из буфера.
- Экран «Устройства»: QR «добавить», вставка ссылки, фраза восстановления, URL релея, префикс, прокси, статус sync, отзыв.
- Настройки: автоприём, только Wi-Fi для больших, порог автозагрузки (по умолчанию 25 МБ), папка сохранений, «доступен в LAN в фоне».
- Системный шаринг Android: «Отправить в selfbox» → композер / «Все устройства».

---

## 7. Сервер релея (Go)

Один бинарь `relayd`. Подкоманды: `serve`, `bootstrap-token`, `list-devices`, `purge [--dry-run]`, `stats`.

Конфиг из env:

```
RELAY_LISTEN=0.0.0.0:8080
RELAY_DATA_DIR=/data
RELAY_PATH_PREFIX=/mbx/v1
RELAY_TRUST_PROXY=1          # IP из X-Forwarded-For, только последний элемент
MAX_CHUNK_BYTES=8388608  MAX_ITEM_BYTES=4294967296  SPACE_QUOTA_BYTES=10737418240
DEFAULT_TTL_S=604800  MAX_TTL_S=2592000  ACK_GRACE_S=3600
RATE_AUTH_PER_IP_PER_MIN=20  MAX_WS_PER_DEVICE=3
LOG_LEVEL=info
```

Схема SQLite — как логическая модель в предыдущих набросках: `spaces` (в т.ч. `next_seq`, `used_bytes`), `devices`, `tokens` (hash), `invites`, `bootstrap`, `items` (state: uploading/committed/deleted, `seq` уникален в пространстве), `chunks`, `deliveries`. Блобы: `/data/blobs/<space>/<item>/<n>.bin`, запись во временный файл → fsync → rename (атомарно).

Поведение:

- Store-and-forward, не «живой стрим»: получатель может быть офлайн.
- Janitor раз в 10 мин: зависший `uploading` > 24 ч; committed и все ack + `ACK_GRACE_S`; истёкший TTL; протухшие токены; сироты на диске. `purge --dry-run` в CLI.
- Rate limit на `/auth/*` по IP; квота; при `TRUST_PROXY` затирать клиентский XFF на nginx (`proxy_set_header X-Forwarded-For $remote_addr`).
- Логи без токенов, ключей и plaintext. Бэкап: `sqlite3 .backup` файла БД; блобы эфемерны.

Docker (многоэтапный: `golang:1.27` → `gcr.io/distroless/static` или `alpine`, user non-root, volume `/data`, `CGO_ENABLED=0`). `deploy/docker-compose.yml` публикует только `127.0.0.1:8080:8080`.

nginx (фрагмент, 443 ssl http2; остальное — заглушка или уже существующий маскирующий сайт):

```nginx
location /mbx/ {                      # или секретный slug
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_request_buffering off;
    proxy_buffering off;
    client_max_body_size 9m;
    client_body_timeout 120s;
    proxy_read_timeout 3600s;
    proxy_send_timeout 120s;
}
```

Если на VPS уже стоит VLESS Reality / xhttp-443 с fallback на nginx — достаточно добавить `location`. Let's Encrypt — как обычно у nginx, сам Go TLS не держит (проще операционно).

---

## 8. Оффлайн-очередь, фон, Android

- Отправка: FIFO, один файл за раз, 2–3 чанка параллельно. Состояние на диске; после краша — `GET /items/{id}` (или LAN-аналог) и докачка.
- Retry: backoff 2 с → 5 мин + jitter; сброс при смене сети (`connectivity_plus`). 4xx кроме 401/429 не ретраим; 401 — новый challenge; 429 — `Retry-After`.
- Приём: курсор `relay_cursor`; идемпотентная запись по `item_id` / `relay_seq`. Автозагрузка ≤ порога; большие — по тапу; опция «только Wi-Fi».
- Android:
  - Foreground service на время активных передач (и, по опции, пока включён LAN-приём в фоне). Старт из UI, не из фона. Постоянное уведомление. На Android 15+ у `dataSync` есть лимит времени работы (порядка нескольких часов в сутки) — **сверить документацию в момент реализации**, в UI не обещать «висит сутками».
  - Опция «всегда на связи» (постоянный WS в сервисе) — по умолчанию выкл (батарея).
  - Базовый фон: при открытии приложения — немедленный sync; `workmanager` ≥ 15 мин.
  - UnifiedPush/ntfy — не в MVP, можно в P7.
- Десктоп: sync, пока приложение запущено; трей + автозапуск — в P6, не блокируют MVP.
- `wakelock_plus` на время передачи, чтобы CPU не засыпал на большом файле.

---

## 9. Сеть в РФ, Йота, VPN, CGNAT

- Релей — только обычный HTTPS на 443, без UDP и нестандартных портов. Никакого WebRTC/STUN/TURN.
- Если на устройстве включён системный VPN (VLESS/Hysteria2 и т.п.) — релей идёт через него сам. **LAN при этом часто ломается** (маршруты, multicast не ходит в tun): в VPN-клиенте включить обход LAN (`192.168.0.0/16`, `10.0.0.0/8`, `172.16.0.0/12`, `224.0.0.0/4`). В приложении — экран диагностики «LAN виден / релей доступен» (P6) и фильтр интерфейсов.
- Если системного VPN нет — в настройках HTTP/SOCKS5-прокси **только для релея** (локальный порт v2rayN/Hiddify/sing-box). LAN идёт напрямую. `dio` и WS должны уважать этот прокси.
- Если IP VPS режется с мобильной сети, а VLESS работает — ходить к релею через этот прокси или сменить домен (RUNBOOK). CDN (Cloudflare) — запасной вариант с оговоркой про доступность из РФ, не опираться в MVP.
- Медленный канал: чанки 256 KiB–1 MiB, 2 потока, таймаут чанка 60–120 с, всегда докачка, не пережимаем уже сжатые фото/видео, опция «большие только по Wi-Fi».
- Внешний вид трафика: обычный TLS, нейтральный User-Agent, секретный префикс, на `/` — обычный сайт или 404. Специальной маскировки не делаем.

---

## 10. Окружение разработки (Linux)

Скрипт-шпаргалка: `scripts/dev-setup-linux.sh` (поставить пакеты, проверить версии, не обязан ставить Flutter автоматически, если уже есть).

**Обязательное**

1. **Flutter 3.50.2 stable** (Dart 3.14.2): [docs.flutter.dev](https://docs.flutter.dev/install/linux), в `PATH`. Либо FVM (`fvm use 3.50.2`). Проверка: `flutter doctor`.
2. Зависимости Linux-десктопа Flutter:
   `sudo apt install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev`
   Для `flutter_secure_storage` / keyring: `libsecret-1-dev`, `gnome-keyring` (или осознанно жить без keyring).
3. **Android SDK** (без NDK: Rust нет): cmdline-tools, `platform-tools`, платформа API 36, build-tools, эмулятор по желанию. **JDK 17**. Принять лицензии `sdkmanager --licenses`. `ANDROID_HOME` в профиле шелла. Физический телефон с USB-отладкой — предпочтительнее эмулятора для multicast/LAN.
4. **Go 1.27.x**: tarball с go.dev в `/usr/local/go`, `PATH=$PATH:/usr/local/go/bin`, `GOPROXY=https://proxy.golang.org,direct`.
5. **Docker** + compose plugin; **git**, **curl**, **jq**, **sqlite3** (для отладки БД релея).
6. Для локальной проверки nginx-конфига — `nginx` не обязателен, в P1 достаточно `docker compose` + curl на 8080; 443 проверять уже на VPS.

**Не нужно:** rustup, FVM-субмодуль, cargokit, MSVC на Linux.

**Сборка под Windows:** Flutter с Linux **не кросс-компилирует** Windows-приложение. Нужна Windows-машина или CI (GitHub Actions `windows-latest`). APK и Linux-сборку делаем здесь: `flutter build apk`, `flutter build linux`.

**Полезные команды**

```bash
# клиент
cd app && flutter pub get && dart run build_runner build --delete-conflicting-outputs
flutter run -d linux
flutter run -d <android-id>
flutter test && dart analyze
flutter build apk --release
flutter build linux --release

# сервер
cd server && go test ./...
go build -o bin/relayd ./cmd/relayd
docker compose -f ../deploy/docker-compose.yml up --build
```

CI (`scripts/ci.sh` + GitHub Actions): `go test ./...`, `go vet`, `flutter analyze`, `flutter test`, плюс e2e релея на loopback.

---

## 11. Дорожная карта

Формат: цель, задачи, критерии приёмки (AC), оценка в вечерах с AI. AC — единственный критерий «фаза закрыта».

### P0. Каркас монорепо и сборка «пустого» приложения — 1–2 вечера

**Задачи:** git-репозиторий по §2; `flutter create` в `app/` с applicationId вроде `dev.<вы>.selfbox` (не `org.localsend...`); имя и простая иконка; Riverpod + go_router + gen-l10n ru/en; пустая страница «Чат» и «Настройки»; `server/` — Hello `relayd serve` на `:8080` + `/healthz`; `AGENTS.md`; Linux- и Android-debug запуск.

**AC:** (a) `flutter run` на Linux и на Android открывает приложение; (b) `go run ./cmd/relayd serve` отвечает на `/healthz`; (c) `flutter analyze` и `go test` зелёные; (d) applicationId не конфликтует с установленным LocalSend.

### P1. Go-релей MVP — 3–4 вечера

**Задачи:** весь API §5.6 (можно без красивого CLI, но с `bootstrap-token` / `purge` / `stats`); SQLite + блобы + janitor; Docker + compose + пример nginx; интеграционные тесты на httptest / loopback (шифртекст = случайные байты, крипто клиента ещё нет).

**AC:** (a) тесты: идемпотентный PUT, докачка после «убитого» аплоада (`chunks_present`), чужой токен 401, повтор invite 403/410, квота, TTL на ускоренных таймерах; (b) docker-образ поднимается локально; (c) на VPS за nginx: HTTPS, WS живёт > 10 мин, чанк 8 MiB проходит; (d) в логах нет токенов; (e) память разумна (нет буферизации гигабайтных тел целиком — потоковая запись на диск).

### P2. Dart-протокол, крипто, CLI-проверка — 3–4 вечера

**Задачи:** `crypto/` + `protocol/` по §5.2–5.3; векторы и негативные тесты; маленький dev-CLI (Dart: `dart run tool/mbx_cli.dart`) — `init`, `invite`, `join`, `send-text`, `send-file`, `sync` / `recv` против сервера P1. Потоки, `Isolate.run`, докачка. Прокси-параметр уже здесь.

**AC:** (a) два CLI-«устройства» обмениваются текстом и файлом ≥ 200 МБ (лучше 1 ГБ) через локальный сервер, SHA-256 сходится; (b) обрыв посреди загрузки и скачивания → докачка, хеш верный; (c) grep по каталогу данных сервера не находит открытое имя файла и тестовую строку; (d) подмена/усечение/перестановка чанка — ошибка у клиента; (e) все crypto-тесты зелёные; (f) UI не нужен, но модуль не зависит от Flutter (кроме опционального `cryptography_flutter_plus` на устройстве — в тестах на Linux достаточно чистого Dart).

### P3. MVP приложения — текст и файлы через VPS — 5–7 вечеров

**Цель первой полезной версии:** сопрячь телефон и ПК по QR и обмениваться через свой VPS.

**Задачи:** drift-схема §6; secure storage; экран сопряжения (URL релея, bootstrap, QR, вставка ссылки, фраза восстановления); одна лента «Все устройства»; композер текст+файл; пузыри со статусами и прогрессом; `outbox` + `relaySyncProvider`; скачивание по тапу / авто для текста и мелких файлов; хуки жизненного цикла (sync при старте).

**AC:** (a) Android и Linux/Windows сопряжены QR/ссылкой; (b) текст при обоих онлайн приходит за ≤ 5 с (WS) и ≤ 30 с (long-poll, если WS выключен); (c) файл 200 МБ с телефона (мобильная сеть) на ПК (другая сеть) целый, SHA-256 сходится; (d) убийство приложения во время отправки → докачка после открытия; (e) перезапуск сохраняет ленту; (f) выключенный VPS не роняет запуск приложения, видна плашка «релей недоступен»; (g) сервер не содержит открытых имён/текстов.

### P4. LAN: обнаружение и прямая передача — 3–4 вечера

**Задачи:** MulticastLock + UDP multicast/broadcast + Bonsoir; HttpServer §5.5; сессия по подписи; тот же чанкер; автоприём от своих; маршрутизация «виден в LAN → напрямую, иначе релей»; фильтр интерфейсов; ручной IP; не конфликтовать с LocalSend (свой порт/группа).

**AC:** (a) телефон и ПК в одной Wi-Fi передают файл 1 ГБ **без обращения к VPS** (счётчик байт на сервере не растёт); (b) multicast выключен на AP, broadcast или HTTP-scan/ручной IP всё ещё работают; (c) выключили Wi-Fi у получателя — отправитель уходит на релей, дубля в ленте нет; (d) рядом стоящий LocalSend не видит наши анонсы как свои и наоборот; (e) на Android 17-устройстве (или эмуляторе соответствующего API, если появится) запрос `ACCESS_LOCAL_NETWORK` происходит явно; (f) при активном VPN LAN либо работает с обходом, либо диагностика честно говорит «multicast не уходит, проверьте исключение LAN в VPN».

### P5. Лента как в Telegram и удобства — 3–4 вечера

**Задачи:** треды «Все» + по устройству; двухпанельный десктоп; статусы ⏳/↑/✓/✓✓; удалить у себя / у всех; копирование текста; открыть / показать в папке; превью картинок; share-target Android (с буфером `onNewIntent`); drag-and-drop и буфер на десктопе; пагинация ленты.

**AC:** (a) и LAN-, и релей-сообщения в одной ленте в правильном треде; (b) 10 000 элементов скроллятся без зависаний (keyset/limit); (c) шаринг фото из Галереи на Android открывает композер, файл не пропадает на холодном старте; (d) на Linux файл, перетащенный в окно, уходит в выбранный тред.

### P6. Надёжность, фон, диагностика — 4–6 вечеров

**Задачи:** деградация WS → long-poll → poll; foreground service по образцу §4; workmanager; реакция на смену сети; адаптивный размер чанка; настройки прокси; «только Wi-Fi»; экран диагностики (LAN / релей / RTT / последняя ошибка / версия протокола); уведомление о входящем; трей и автозапуск на десктопе; проверка на реальной Йоте с VPN вкл/выкл.

**AC:** (a) 1 ГБ через мобильную сеть с тремя искусственными обрывами доходит без ручных действий; (b) Android в фоне получает текст ≤ 20 мин в базовом режиме и заметно быстрее в «всегда на связи» (порядок десятков секунд, без гарантии 10 с); (c) смена Wi-Fi ↔ мобильная не сбрасывает прогресс; (d) SOCKS5-прокси для релея подтверждён; (e) диагностика различает: нет сети, домен не резолвится, 401/отзыв, 429, LAN заблокирован VPN.

### P7. Шлифовка и дальше — по 1–2 вечера на пункт

По приоритету, каждый пункт независим: RUNBOOK и скрипты релизных сборок (APK / AppImage / Windows zip на CI); бэкап `relay.sqlite` по cron; превью видео; поиск по ленте; UnifiedPush/ntfy; pipelined-скачивание до commit; ротация `K_space`; TLS на LAN; контекстное меню «Отправить в selfbox» на десктопе; бэкфилл истории новому устройству.

---

## 12. Риски

| Риск | Что делать |
|---|---|
| Блокировка/троттлинг IP VPS с Йоты | 443 + секретный префикс + прокси через уже рабочий VLESS; смена домена в настройках; RUNBOOK. Не рассчитывать на «белый» IP. |
| CGNAT мобильной сети, серый IP телефона | Релей — исходящие соединения с телефона, входящие на телефон из интернета не нужны. Для LAN телефон и ПК должны быть в одной L2/L3 сети. |
| VPN ломает multicast/LAN | Фильтр интерфейсов, диагностика, инструкция по bypass LAN. Это будет частый кейс. |
| Лимиты Android на фон (Doze, лимит `dataSync`, запрет стартовать FGS из фона) | Не обещать мгновенную доставку в фоне в MVP; стартовать сервис из UI; workmanager как пол; опция «всегда на связи» явно про батарею. |
| Dart-крипто медленнее Rust на больших видео | Изоляты, потоки, нативное ускорение `cryptography_flutter_plus`; чанки 1 MiB; измерить на реальном телефоне в P2/P3 (ориентир: не хуже нескольких десятков МБ/с на современном чипе; узкое место чаще сеть). |
| `share_handler` давно не обновлялся | Изолировать за своим API; заложить буфер в Activity сразу (урок LocalSend). |
| Расхождение Dart- и Go-DTO | Контрактные e2e и одна `docs/protocol.md`; константы версий. |
| Потеря `K_space` | Фраза восстановления обязательна в P3, напоминание в UI. |
| Нет forward secrecy | Документировано; для личного TTL 7 дней на сервере приемлемо. |
| Сборка Windows | Отдельная машина/CI, не блокирует Android+Linux. |
| Агенты «улучшают» крипто | Запрет в AGENTS.md: только схема §5.3, векторы не переписывать без ревью. |

---

## 13. Тестирование (сводка)

- Dart unit: крипто-векторы, парсер `lsbox://`, подписи hello/auth, DAO/миграции, state machine outbox.
- Go unit/integration: API §5.6, janitor, идемпотентность, auth.
- e2e `scripts/e2e_relay.sh`: два CLI + docker-сервер.
- Ручной чек-лист `docs/MANUAL_QA.md`: две реальные машины, Wi-Fi, мобильный интернет, VPN вкл/выкл.
- Регрессия: передача 0-байт, имя файла с пробелами и юникодом, контент URI с Android-шаринга, файл > 2 ГБ (если файловая система позволяет).

---

## 14. Правила для AI-агентов (положить в корневой `AGENTS.md`)

1. Сначала прочитать этот план и `docs/protocol.md` (когда появится). Критерии приёмки фазы — единственный Definition of Done; не закрывать фазу без тестов из её AC.
2. Не тащить протокол и зависимость от LocalSend. Подсматривать файлы из §4 можно, копировать пакеты «как есть» — нет.
3. Крипто только как в §5.3; смена формата = новая версия + векторы + ревью человека. Не логировать и не коммитить ключи, токены, plaintext, `.env`, keystore.
4. Не добавлять Rust, FFI-крипто и лишние кодогены (freezed и т.п.) без записи в этот план. Кодоген по умолчанию — только drift и l10n.
5. Новые зависимости — только с версией, лицензией (совместимой с тем, что выберем в P0; рекомендация: **Apache-2.0 или MIT** на свой код) и строкой «зачем». Перед добавлением перепроверить pub.dev / GitHub (не discontinued, не EOL).
6. Dart: `dart format`, `dart analyze` без ворнингов в новом коде. Go: `gofmt`, `go test ./...`, `go vet`. Один PR/коммит — одна задача фазы, в описании — какой AC и как проверяли.
7. Секреты и VPS: агент может поднять docker локально; выкладка на VPS и правки живого nginx — только если пользователь явно попросил и дал доступ.
8. Неясности протокола — править SPEC, а не «додумывать» в коде одной стороны.

Лицензия своего кода (рекомендация): Apache-2.0 или MIT, зафиксировать в P0. Сторонние пакеты — соблюдать их лицензии.

---

## 15. Открытые вопросы (решить в P0)

1. Окончательные имя приложения, applicationId, иконка.
2. Домен и секретный префикс релея; есть ли уже nginx / Reality-fallback на VPS, куда вешать `location`.
3. Нужен ли Windows в первой сборке или сначала Android + Linux.
4. Квота и TTL под реальный диск VPS; хранить ли тексты дольше файлов.
5. Держится ли VPN на телефоне постоянно (от этого зависит приоритет прокси и LAN-диагностики).
6. Лицензия репозитория.

---

## Приложение. Допущения этой спецификации

- Пакеты и релизы Flutter/Go проверены по публичным индексам 2026-12-06; на box в этой сессии клиент и сервер не собирались.
- Поведение Йоты, блокировок и Cloudflare из РФ не измерялось; проверка — в AC P1(c) и P6.
- Лимит foreground `dataSync` на актуальном Android нужно сверить по документации в P6.
- Лицензионные советы не являются юридической консультацией.
