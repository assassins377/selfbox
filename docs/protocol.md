# Протокол MBX v1

Канон протокола. Любое несовместимое изменение — bump `v` и тесты совместимости.
Зеркальные константы: `app/lib/protocol/constants.dart`, `server/internal/config`, `server/internal/auth`.
Общий план и мотивация — `docs/PLAN.md` §5.

## 0. Общие правила

- JSON UTF-8 для управляющих запросов; сырой бинарь для тел чанков.
- Идентификаторы: `device_id` и `space_id` — **32 символа lowercase hex** (16 байт). `item_id` — UUID (каноническая форма с дефисами, lowercase) **или** 32 hex.
- Время — Unix seconds UTC.
- В URL — hex/uuid, не сырой бинарь.
- Кодирование бинарных полей в JSON: **unpadded base64url** (`A-Za-z0-9-_`, без `=`). Сервер также принимает padded base64url и raw std-base64 как любезность; клиентам следует слать только unpadded base64url.
- Ошибки релея: `{"error":"<code>","message":"<human>"}`. Не логировать токены, ключи, тела, query-строки.
- Префикс путей релея настраивается (`RELAY_PATH_PREFIX`, по умолчанию `/mbx/v1`). В проде лучше секретный slug.

## 1. Константы по умолчанию

| Параметр | Значение |
|---|---|
| LAN HTTP и UDP порт | **18764** (не 53317 LocalSend) |
| Multicast IPv4 | **224.0.0.179** (из `224.0.0.0/24`, не `.167`) |
| mDNS тип | `_selfbox._tcp`, порт 18764 |
| Чанк (шифртекст) | 1 MiB; клиент 256 KiB…4 MiB; сервер принимает до 8 MiB |
| Макс. элемент / квота пространства | 4 GiB / 10 GiB (настройки сервера) |
| TTL элемента на VPS | 7 суток после commit, макс. 30 суток |
| Inline-текст | ≤ 4 KiB шифртекста, без чанков, в манифесте |
| Токен релея | 24 ч, opaque; на сервере хранится SHA-256 (hex) |
| Приглашение релея | 10 мин, одноразовое |
| Bootstrap-токен | 1 ч, одноразовый (`relayd bootstrap-token`) |
| Префикс релея | `/mbx/v1` |
| Challenge TTL | 60 с, одноразовый (даже неудачная попытка сжигает nonce) |
| Заявка встречного сопряжения (`pair_requests`) | 10 мин (`PAIR_TTL_S`), ответ одноразовый; после ответа запись живёт ещё ≤ 2 мин |
| Лимиты сопряжения | создание заявки 10 / IP / мин; чтение (в т.ч. long-poll) 120 / IP / мин; не более 200 активных заявок |
| Auth rate limit | 20 запросов / IP / мин на `/auth/*`, `/spaces`, `/devices/join` |
| Max WS на устройство | 3 |
| WS ping | каждые 30 с, `{"t":"ping"}` |
| Long-poll `/feed?wait=` | максимум 60 с |
| Janitor | каждые 10 мин |
| ACK grace | 1 ч после последнего ack (или commit, если получателей не было) |
| Stale upload | `uploading` старше 24 ч удаляется |

Заголовки: `Authorization: Bearer <token>`, `X-Chunk-Sha256: <64 lowercase hex SHA-256 шифртекста>`. Для WebSocket токен **только в заголовке**, не в query.

## 2. Идентичность и сопряжение

- Устройство: пара Ed25519 (`device_sk` / `device_pk`).  
  `device_id = hex(SHA-256(device_pk)[:16])`.
- Пространство: `K_space` — 32 случайных байта на первом устройстве.  
  `space_id = hex(HKDF-SHA256(K_space, info="mbx/space-id")[:16])`.  
  Сервер и LAN видят только `space_id`; обратить его в `K_space` нельзя.
- Сопряжение **без VPS**: QR/ссылка

  `lsbox://join?s=<space_id>&k=<b64url K_space>&d=<device_id>&p=<b64url pk>&a=<alias>&v=1`

  Новое устройство сохраняет `K_space`, генерирует свои ключи, считает устройство-источник уже известным пиром.
- Сопряжение **с VPS**: в ссылку добавляются `u=<https base URL релея>` и `i=<invite_token>`. Существующее устройство делает `POST /invites`, новое — `POST /devices/join`.
- QR содержат секрет — показывать лично, TTL приглашения 10 минут.

### 2.2 Встречное сопряжение по QR / коду (reverse pairing)

Для устройств без камеры (ПК): **новое** устройство показывает QR, **существующее** (телефон) его сканирует или принимает короткий код вводом. Старый поток (§2: ссылка/QR от существующего устройства) остаётся и работает без изменений.

**Код** — 16 символов Crockford base32 (`0-9a-z` без `i l o u`, регистр не важен, `-`/пробелы игнорируются; `o→0`, `i,l→1`):
`rid` (6 симв., 30 бит) — имя ящика на релее; `secret` (10 симв., 50 бит) — **на релей не уходит**. Для людей: `ABCD-EFGH-JKMN-PQRS`.
QR: `lsbox://pair?u=<https базовый URL релея вместе со slug>&c=<код>&v=1`. В QR нет ни K_space, ни ключей устройства: ключи лежат в зашифрованной заявке на релее, а `secret` из QR открывает её (то же самое, что набрать код руками).

Поток:

1. Новое устройство: `device_sk/pk` (Ed25519), эфемерная пара X25519 `E_new`, случайный `code`. Шифрует заявку
   `req = envelope(HKDF-SHA256(ikm=secret, salt=rid, info="mbx/pair/req/v1"), aad="mbx1/pair-req"||rid, {v:1, pk, e:E_new.pub, a:alias, t:deviceType})`
   (формат конверта как у мета: §3, паддинг до 256 B) и `POST /pair/requests {rid, req}`. Затем long-poll `GET /pair/requests/{rid}?wait=25` (ответ `resp` появляется после подтверждения).
2. Существующее устройство: сканирует QR / вводит код → `GET /pair/requests/{rid}` → расшифровывает `req` через `secret` (неверный secret или подделка ⇒ AEAD не сходится ⇒ «неверный код»). Если `u` из QR ≠ релей этого устройства — отказ. Показывает **имя устройства и код подтверждения**.
3. Код подтверждения (6 цифр, показывается на **обоих** экранах):
   `n = u32_be(SHA-256("mbx1/pair-code" || rid || device_pk || E_new.pub || secret)[:4]) mod 10^6`, вид `123 456`. Пользователь сверяет цифры и нажимает «Подтвердить».
4. После подтверждения: `POST /invites` (обычный одноразовый invite на 10 мин), затем эфемерная `E_ex`, `shared = X25519(E_ex.sk, E_new.pub)` (нулевой результат — отказ), 
   `resp = E_ex.pub(32) || envelope(HKDF-SHA256(ikm=shared, salt=rid||secret, info="mbx/pair/resp/v1"), aad="mbx1/pair-resp"||rid||device_pk||E_new.pub||E_ex.pub, {v:1, space_id, k_space, invite, relay, from, alias})`
   и `POST /pair/requests/{rid}/deliver {resp}` (Bearer существующего устройства).
5. Новое устройство получает `resp`, расшифровывает (нужны и `E_new.sk`, и `secret`), проверяет `HKDF(K_space) == space_id`, делает обычный `POST /devices/join` с `invite`, `device_pk`, `enc_profile` — и становится участником. Релей, на котором оно зарегистрировало заявку, и есть его релей.

Безопасность:

- Релей хранит только два шифртекста; K_space, invite, имя и ключи устройств ему не видны. Журнал не содержит `rid`/blob (в access-log только шаблон маршрута).
- **MITM/релей:** без `secret` (он есть только в QR/коде, т.е. вне релея) нельзя ни прочитать, ни подделать заявку и ответ; эфемерные ключи защищают от последующей утечки `secret`. Код подтверждения дополнительно защищает от «не тот QR / подсмотренный код»: подменённый ключ даёт другие цифры. Остаточный риск: тот, кто увидел QR/код **и** контролирует релей, может подсунуть своё устройство, если пользователь не сверит цифры — поэтому сверка обязательна. Грубый подбор `secret` офлайн ограничен 50 битами и TTL 10 мин.
- **Одноразовость:** на `rid` принимается ровно один `deliver` (повтор → 409 `pair_delivered`); invite одноразовый; после ответа запись живёт ≤ 2 мин и удаляется janitor-ом (по TTL — через 10 мин).
- **Доступность:** создание заявки без авторизации (новому устройству нечем авторизоваться), поэтому лимиты по IP и потолок 200 активных заявок. Участник любого пространства на этом релее может «испортить» чужой `rid`, если его знает (деструктивно, но K_space не раскрывает): новое устройство получает «ответ не удалось проверить» и начинает заново.
- Время жизни: 10 мин. Уход с экрана / «Отмена» на новом устройстве просто прекращает опрос.

Эндпоинты (под префиксом релея):

| Метод и путь | Авторизация | Тело / ответ |
|---|---|---|
| `POST /pair/requests` | нет, лимит 10/мин/IP | `{rid, req}` → `201 {expires_in}`; 409 `pair_exists`; 429 `pair_capacity` |
| `GET /pair/requests/{rid}[?wait=N]` | нет, лимит 120/мин/IP | `{req, resp?, delivered, expires_in}`; `wait` ≤ 60 с, возвращается сразу при появлении `resp`; 404 `not_found` (нет/истекла) |
| `POST /pair/requests/{rid}/deliver` | Bearer | `{resp}` (≤ 4 KiB) → `204`; 404 `not_found`; 409 `pair_delivered` |

`rid` — `^[0-9a-hjkmnp-tv-z]{6}$`; `req` ≤ 1 KiB, `resp` ≤ 4 KiB (base64url).

## 3. Криптография содержимого (клиент; сервер её не делает)

IKM = `K_space`, HKDF-SHA256.

| Ключ | salt / info | Назначение |
|---|---|---|
| `k_item` | salt=`item_id` (16 raw bytes), info=`mbx/item/v1` | корень элемента |
| `k_item_meta` | HKDF(`k_item`, info=`meta`) | AEAD метаданных |
| `k_chunk` | HKDF(`k_item`, info=`chunk`) | AEAD чанков |

Формат (не менять без bump `v` в конверте):

- Метаданные: `0x01 || nonce(12, random) || ChaCha20-Poly1305(k_item_meta, nonce, plaintext_meta, aad="mbx1/meta" || item_id)`.  
  Plaintext JSON (затем паддинг до кратного 256 B):  
  `{v:1, kind:"text|file|image|video|audio", name, mime, size, sha256, created_at, sender_device_id, reply_to?, text?, chunk_size, chunk_count}`.  
  Для короткого текста тело можно класть в `text` и не делать чанки.
- Чанк `i` (u32): nonce = `0x00000000 || u64_be(i)` (12 B, детерминированный — безопасно, потому что `k_item` уникален).  
  `ct_i = ChaCha20-Poly1305(k_chunk, nonce, pt_i, aad="mbx1/chunk" || item_id || u32_be(i) || last_flag)`,  
  `last_flag=1` у последнего чанка (защита от усечения).
- `X-Chunk-Sha256` — транспортная целостность; сервер сверяет, секрета не знает.
- SHA-256 открытого файла внутри метаданных проверяет получатель после сборки.
- `enc_profile` при регистрации: AEAD от ключа, производного из `K_space` с info=`mbx/profile`, тело `{alias, deviceType, model}` — сервер имён не знает.

### 3.1 Уточнения, зафиксированные в P2 (реализация `app/lib/crypto/mbx_crypto.dart`)

- **HKDF без salt** (`space_id`, `k_item_meta`, `k_chunk`, профиль) = salt из 32 нулевых байт (RFC 5869: «HashLen zeros»). `k_item` использует salt = 16 сырых байт `item_id`.
- **`item_id`** — UUID v7, на проводе каноническая строка lowercase; в HKDF и AAD — её 16 сырых байт (без дефисов). Принимается и 32-hex форма.
- **Длины:** `space_id` = HKDF с `L=16` (то же, что первые 16 байт от `L=32`). Все ключи — 32 байта.
- **Конверт** (meta и `enc_profile`): `0x01 || nonce(12) || ct || tag(16)`. Plaintext = компактный JSON UTF-8, дополненный **пробелами (0x20)** до кратного 256 байт; получатель делает `trimRight()` и парсит JSON. Байт версии ≠ `0x01` → ошибка.
- **`enc_profile`**: ключ `HKDF(K_space, info="mbx/profile")`, `aad = "mbx1/profile" || device_id (ASCII hex)`, тело `{alias, deviceType, model}`.
- **Чанки:** `chunk_size` в манифесте — размер **шифртекста** чанка; plaintext на чанк = `chunk_size − 16`. `chunk_count = max(1, ceil(size / (chunk_size − 16)))`, `cipher_size = size + 16·chunk_count`. Файл 0 байт = один чанк из 16 байт (только тег). Шифрование детерминировано для данного `k_item`, поэтому повторно зашифрованный при докачке чанк даёт тот же SHA-256 и PUT остаётся идемпотентным.
- **Текст (v1):** короткий текст кладётся в `meta.text`, `kind:"text"`, `chunk_count=0`, `cipher_size=0`, `chunk_size=0`. Поле манифеста `inline` зарезервировано и клиентами v1 не используется. Длинный текст отправляется файлом.
- **Проверки получателя:** `meta.v == 1`; `meta.sender_device_id == manifest.sender`; `meta.chunk_count/chunk_size` совпадают с манифестом; `ChunkLayout(meta.size)` даёт те же `chunk_count`/`cipher_size`; каждый чанк проверяется AEAD с флагом `last` (защита от усечения и перестановки); после сборки — длина и SHA-256 открытого файла. Любое несовпадение = отказ, файл не публикуется.
- **Имя файла** из meta недоверенное: берётся basename, управляющие символы и `<>:"|?*` заменяются на `_`, коллизии — суффикс ` (1)`.
- **Подпись auth** — `Ed25519(sk, "MBX1-auth" || nonce_raw || device_id_ascii)`; тот же код в Dart (`authMessage`) и Go (`auth.AuthMessage`).

Тест-векторы: `app/test/crypto/vectors.json` генерирует **независимая** реализация на Python (`app/tool/gen_vectors.py`, pyca/cryptography). Dart-тесты обязаны воспроизвести байты точно; перегенерировать векторы, чтобы «починить» Dart, запрещено.

### 3.2 Клиентская докачка (CLI/приложение)

- Отправка: состояние `{item_id, path, size, mtime, chunk_size, recipients, meta}` сохраняется **до** `POST /items`. После рестарта: тот же `item_id` и тот же зашифрованный `meta` → повтор `POST /items` даёт 200 + `chunks_present`, догружаются только недостающие. Если файл изменился (size/mtime) — новый элемент.
- Приём: `<out>/.mbx-part/<item_id>.part` (запись по смещениям) + `<item_id>.json` со списком готовых чанков. Курсор ленты двигается только после успешной публикации файла и `ack`.
- Сетевые ошибки, 5xx и 429 — повтор с экспоненциальной паузой (до 5 попыток), 4xx — нет. 401 — один повторный вход по challenge.
- Токен можно кэшировать рядом с секретами устройства (CLI: `state.json`, 0600), чтобы не упираться в rate limit `/auth/*`.

### 3.3 Клиентский прокси (P3)

Только трафик к релею. LAN его не использует. Схема: `http://host:port` (HTTP CONNECT) или `socks5://host:port` (RFC 1928, без аутентификации). Задаётся в приложении; в CLI пока нет.

## 4. Релей API

Базовый URL: `https://<домен>/<prefix>` (например `/mbx/v1`).

Ниже пути указаны относительно префикса. `/healthz` живёт **на корне процесса** (`GET /healthz`) и в nginx **не публикуется**. `GET /version` (`{"proto":1,"server":"0.1.0"}`) можно выключить (`RELAY_EXPOSE_VERSION=0`).

### 4.1 Auth

1. `POST /auth/challenge` `{device_id}` → `{nonce, expires_in: 60}`.  
   Nonce — 32 случайных байта, в JSON как unpadded base64url. Выдаётся и для неизвестных `device_id` (без enumeration).
2. `POST /auth/token` `{device_id, nonce, sig}` → `{token, expires_in}`.
3. `Authorization: Bearer <token>`.

**Подпись challenge (зафиксировано в P1):**

```
msg = "MBX1-auth" || nonce_raw_bytes || device_id_ascii_hex
sig = Ed25519(device_sk, msg)
```

То есть строка ASCII `MBX1-auth`, затем 32 сырых байта nonce (не их base64-форма), затем 32 символа hex `device_id`. Клиент должен декодировать `nonce` из JSON, прежде чем подписывать.

Коды: 401 — нет/просрочен/неизвестен токен или плохая подпись (`bad_signature` на `/auth/token`); 403 `device_revoked` — устройство отозвано (в т.ч. повторный `/auth/token`); 429 + `Retry-After`.

Токен на сервере хранится только как `hex(SHA-256(token))`. Challenge одноразовый: даже неверная подпись его удаляет.

### 4.2 Пространство и устройства

Разово на VPS: `relayd bootstrap-token` печатает одноразовый токен (в БД — хеш, TTL 1 ч).

- `POST /spaces` `{bootstrap_token, space_id, device_pk, enc_profile}` → 201 `{space_id, device_id}`.  
  Повторно использованный bootstrap → 410 `bootstrap_token_used`. Неизвестный/просроченный → 403. Уже существующие space или device → 409.
- `POST /invites` (auth) → 201 `{invite_token, expires_in}`.
- `POST /devices/join` `{space_id, invite_token, device_pk, enc_profile}` → 201 `{device_id}`.  
  Повтор invite → 410 `invite_used`. Неизвестный, просроченный или чужой `space_id` → 403 `bad_invite`. Уже зарегистрированный `device_id` → 409.
- `GET /devices` (auth) → `{devices:[{device_id, pk, enc_profile?, created_at, last_seen, revoked, revoked_at?}]}`.
- `DELETE /devices/{device_id}` (auth, то же пространство) → 204. Дальше запросы отозванного устройства — 403, не 401. WebSocket закрывается кодом **4403**.

`device_pk` / `pk` — unpadded base64url 32-байтного Ed25519 public key. `enc_profile` — opaque base64url, ≤ 4 KiB.

### 4.3 Элементы (почтовый ящик)

- `POST /items` (auth) — `item_id` задаёт клиент. Тело:

  `{item_id, recipients: "all" | ["<device_id>", ...], chunk_size, chunk_count, cipher_size, meta, inline?, ttl_s}`

  `meta` обязателен (base64url AEAD-блоб). `inline` — опциональный шифртекст ≤ 4 KiB.  
  `chunk_count=0` допускается только вместе с `cipher_size=0` (весь полезный текст в `inline`/`meta`).  
  Иначе `cipher_size` должен удовлетворять `(chunk_count-1)*chunk_size < cipher_size <= chunk_count*chunk_size`.  
  Размер последнего чанка = `cipher_size - (chunk_count-1)*chunk_size`.

  Ответ `201 {item_id, state:"uploading"}`. Повтор с **тем же** каноническим телом (item_id + recipients + размеры + ttl + meta + inline) → `200` и `chunks_present`. Другое тело на тот же `item_id` → 409 `item_exists`.  
  413 — элемент или чанк слишком большой; 507 `quota_exceeded`; 400 `unknown_recipient`.

  **Квота** считается как `cipher_size + len(meta) + len(inline)` (байты на диске/в БД). При удалении квота освобождается.

- `GET /items/{id}` — манифест + всегда `chunks_present` (массив индексов, может быть пустым) + `state`.  
  Видят: отправитель (в любом состоянии) и получатели **только после** `committed`. Чужое пространство / не получатель — 404 (без enumeration).
- `PUT /items/{id}/chunks/{n}` — тело = шифртекст ровно ожидаемой длины, заголовок `X-Chunk-Sha256` (64 hex). Только отправитель, только пока `uploading` (повтор уже записанного чанка с тем же хешем разрешён и после commit).  
  Идемпотентность: тот же хеш → 200 `{status:"exists"}`; другой хеш → 409 `chunk_conflict`; несовпадение хеша тела и заголовка → **422** `chunk_hash_mismatch`; неверная длина → 400. Новый чанк → 201 `{status:"stored"}`.
- `GET /items/{id}/chunks/{n}` — шифртекст, `ETag="<sha256>"`, `X-Chunk-Sha256`, поддерживается `Range` (`http.ServeContent`). В MVP скачиваем после `committed` (отправитель может скачать и раньше, для своих нужд).
- `POST /items/{id}/commit` — все чанки на месте; выдаётся монотонный `seq` пространства; создаются `deliveries` (всем активным устройствам кроме отправителя, либо явному списку). Ответ `{seq}`. Повторный commit того же item — 200 с тем же `seq`. Не хватает чанков → 409 `{"error":"chunks_missing","missing":[...]}`. В WebSocket/long-poll уходит событие `{"t":"new","seq":N}`.
- `POST /items/{id}/ack` — получатель подтвердил у себя (204). Отправитель ack'ать свою доставку не может (404).
- `DELETE /items/{id}` — удалить у всех: блобы стираются, committed-элемент становится tombstone (`state:"deleted"`, meta/inline обнулены, `seq` сохраняется, чтобы лента увидела удаление). Uncommitted удаляется начисто. Событие `{"t":"deleted","item_id":"..."}`. Повторный DELETE — 204.

Запись чанка на диск: временный файл в каталоге элемента → сверка размера и SHA-256 → `fsync` → `rename` на `<n>.bin`. Каталог: `/data/blobs/<space_id>/<item_id>/<n>.bin`. Тело не буферизуется целиком в память.

### 4.4 Лента и «будильник»

- `GET /feed?after=<seq>&limit=100&wait=25` → `{items:[...], next_seq}`.  
  Возвращаются committed и deleted items с `seq > after`, видимые устройству (отправитель или запись в `deliveries`), по возрастанию `seq`. `next_seq` — максимальный возвращённый seq, либо `after`, если лента пуста.  
  `wait>0` — long-poll (секунды, потолок 60). Подписка на события ставится **до** первого чтения, чтобы не пропустить commit между запросом и ожиданием. Клиент после события WS **всегда** тянет `/feed?after=`: источник правды — лента.
- `GET /events` — Upgrade WebSocket. Первое сообщение `{"t":"hello","proto":1}`, далее `{"t":"new","seq":N}`, `{"t":"deleted","item_id":"..."}`, `{"t":"device","device_id":"...","action":"joined|revoked"}`, ping `{"t":"ping"}` каждые 30 с. Лимит соединений на устройство — 3 (429 `too_many_ws`).

Нет WS → long-poll; нет и его → периодический опрос (15–30 с, с backoff) — это уже клиент (P3/P6).

### 4.5 Коды ошибок (релей)

| HTTP | `error` | Когда |
|---|---|---|
| 400 | `bad_json`, `bad_pair_id`, `bad_pair_req`, `bad_pair_resp`, `bad_wait`, `bad_device_id`, `bad_space_id`, `bad_device_pk`, `bad_enc_profile`, `bad_item_id`, `bad_recipients`, `bad_sizes`, `bad_meta`, `bad_inline`, `bad_chunk_index`, `bad_chunk_sha256`, `bad_chunk_size`, `unknown_recipient`, `upload_aborted` | некорректный ввод |
| 401 | `unauthorized`, `bad_signature` | нет/просрочен токен; плохая подпись challenge |
| 403 | `device_revoked`, `bad_bootstrap_token`, `bad_invite`, `not_sender` | отзыв / чужой секрет / не отправитель |
| 404 | `not_found`, `chunk_not_found` | нет сущности **или** нет права видеть |
| 409 | `exists`, `pair_exists`, `pair_delivered`, `device_exists`, `item_exists`, `chunk_conflict`, `chunks_missing`, `item_committed` | конфликт идемпотентности / неполный commit |
| 410 | `bootstrap_token_used`, `invite_used`, `item_deleted` | одноразовое уже использовано / удалено |
| 413 | `item_too_large`, `chunk_too_large`, `meta_too_large`, `inline_too_large` | лимиты размера |
| 422 | `chunk_hash_mismatch` | тело чанка не совпало с `X-Chunk-Sha256` |
| 429 | `rate_limited`, `pair_capacity`, `too_many_ws` | + `Retry-After` |
| 507 | `quota_exceeded` | квота пространства |

### 4.6 Что видит VPS

Видит: размеры (с точностью до паддинга), время, число устройств, IP клиентов, id устройств. Не видит: тексты, имена файлов, mime, алиасы, содержимое, `K_space`, `secret` встречного сопряжения. Нет forward secrecy: кража `K_space` раскрывает всё, что ещё лежит на диске в пределах TTL.

## 5. LAN (спека для P4, в P0–P2 не реализовано)

Обнаружение: UDP multicast `224.0.0.179:18764` + broadcast на тот же порт + mDNS `_selfbox._tcp`. Пакет hello — JSON ≤ 1200 байт, подпись `Ed25519(sk, "MBX1-hello" || space || device || port || ts)`. Все части подписи — ASCII: `space` и `device` как в JSON, `port` и `ts` в десятичной записи без разделителей. `device` обязан быть `hex(SHA-256(pk)[:16])`. Сессия LAN: `Ed25519(sk, "MBX1-lan" || nonce)`, `nonce` — сырые 32 байта из ответа `/session`, не их base64.

HTTP получателя на `0.0.0.0:18764` (в MVP без TLS):

1. `POST /lan/v1/session` `{device_id, pk}` → `{nonce}`.
2. `POST /lan/v1/session/auth` `{device_id, sig: Ed25519(sk, "MBX1-lan" || nonce)}` → `{token, expires_in}`.
3. Дальше те же `/lan/v1/items` и чанки, что у релея (один клиентский код). Автоприём от своих — по умолчанию вкл. Неизвестный пир — 403 «сначала сопрягите».

## 6. Конфиг релея (env)

```
RELAY_LISTEN=0.0.0.0:8080
RELAY_DATA_DIR=/data
RELAY_PATH_PREFIX=/mbx/v1
RELAY_TRUST_PROXY=1          # IP = последний элемент X-Forwarded-For
MAX_CHUNK_BYTES=8388608
MAX_ITEM_BYTES=4294967296
SPACE_QUOTA_BYTES=10737418240
DEFAULT_TTL_S=604800
MAX_TTL_S=2592000
ACK_GRACE_S=3600
RATE_AUTH_PER_IP_PER_MIN=20
PAIR_TTL_S=600
PAIR_MAX_PENDING=200
RATE_PAIR_CREATE_PER_IP_PER_MIN=10
RATE_PAIR_POLL_PER_IP_PER_MIN=120
MAX_WS_PER_DEVICE=3
JANITOR_INTERVAL_S=600
RELAY_EXPOSE_VERSION=1
LOG_LEVEL=info
```

CLI: `relayd serve | bootstrap-token | list-devices | purge [--dry-run] | stats | version`.

При `TRUST_PROXY` nginx обязан затирать клиентский XFF: `proxy_set_header X-Forwarded-For $remote_addr`.
