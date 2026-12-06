# Правила для AI-агентов (selfbox)

Рабочее имя приложения — `selfbox` (сменить через `identity.env` + `scripts/rename.sh`).
Протокол — **MBX v1**. Клиент — только Dart/Flutter, без Rust. Релей — один статический бинарь на Go.

1. Сначала прочитать `docs/PLAN.md` и `docs/protocol.md`. Критерии приёмки фазы (AC в PLAN §11) — единственный Definition of Done; не закрывать фазу без тестов из её AC.
2. Не тащить протокол и зависимость от LocalSend. Подсматривать идеи можно, копировать пакеты «как есть» — нет.
3. Крипто только как в `docs/protocol.md` §3 / PLAN §5.3, единственная точка вызова — `app/lib/crypto/mbx_crypto.dart`; векторы `app/test/crypto/vectors.json` генерирует независимый `app/tool/gen_vectors.py` — не перегенерировать ради зелёного Dart-теста; смена формата = новая версия + векторы + ревью человека. Не логировать и не коммитить ключи, токены, plaintext, `.env`, `key.properties`, keystore (`*.jks`).
4. Не добавлять Rust, FFI-крипто и лишние кодогены (freezed и т.п.) без записи в план. Кодоген по умолчанию — только drift и l10n.
5. Новые зависимости — только с версией, лицензией (совместимой с MIT) и строкой «зачем». Перед добавлением перепроверить pub.dev / GitHub (не discontinued, не EOL).
6. Dart: `dart format`, `dart analyze` без ворнингов в новом коде. Go: `gofmt`, `go test ./...`, `go vet`. Один коммит — одна задача фазы; в сообщении — какой AC и как проверяли. Локальный CI: `scripts/ci.sh`.
7. Секреты и VPS: агент может поднять docker локально; выкладка на VPS и правки живого nginx — только если пользователь явно попросил и дал доступ. Не пушить в GitHub, пока пользователь не попросил.
8. Неясности протокола — править `docs/protocol.md`, а не «додумывать» в коде одной стороны. Константы зеркалятся в `app/lib/protocol/constants.dart` и `server/internal/config`.
9. Имя/applicationId живут в `identity.env` и `app/lib/app_identity.dart`. Не размазывать новые вхождения без обновления `scripts/rename.sh`.

Версии стека (зафиксированы 2026-12-06, проверены при P0–P2): Flutter 3.50.2 / Dart 3.14.2, cryptography_plus 3.0.0, crypto 3.0.8, Go 1.27.x, chi v5.5.0, modernc.org/sqlite v1.64.0, coder/websocket v1.8.15, goose v3.30.2, zerolog v1.35.1, flutter_riverpod 3.5.0, go_router 18.1.5.
