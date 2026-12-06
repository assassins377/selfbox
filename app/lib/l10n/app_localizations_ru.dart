// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get navChat => 'Чат';

  @override
  String get navDevices => 'Устройства';

  @override
  String get navSettings => 'Настройки';

  @override
  String get threadAll => 'Все устройства';

  @override
  String get threadAllSubtitle => 'Всё, что отправлено на все ваши устройства';

  @override
  String get chatEmpty =>
      'Сообщений пока нет.\nНастройте устройство, чтобы начать.';

  @override
  String get composerDisabledHint => 'Настройте пространство, чтобы отправлять';

  @override
  String get attach => 'Прикрепить';

  @override
  String get send => 'Отправить';

  @override
  String get thisDevice => 'Это устройство';

  @override
  String get pairDevice => 'Добавить устройство';

  @override
  String get relayServer => 'Релей-сервер (VPS)';

  @override
  String get settingsTheme => 'Тема';

  @override
  String get themeSystem => 'Системная';

  @override
  String get themeLight => 'Светлая';

  @override
  String get themeDark => 'Тёмная';

  @override
  String get settingsLanguage => 'Язык';

  @override
  String get languageSystem => 'Системный';

  @override
  String get about => 'О приложении';

  @override
  String aboutBody(String app, String version, int proto) {
    return '$app $version · протокол MBX v$proto';
  }

  @override
  String get aliasLocalOnly =>
      'Показывается на этом устройстве; другие видят имя, заданное при подключении.';

  @override
  String get bootstrapToken => 'Токен создания (relayd bootstrap-token)';

  @override
  String get cancel => 'Отмена';

  @override
  String get chatEmptyPaired =>
      'Сообщений пока нет.\nОтправьте текст или файл на все свои устройства.';

  @override
  String get close => 'Закрыть';

  @override
  String get composerHint => 'Сообщение';

  @override
  String get copied => 'Скопировано';

  @override
  String get copy => 'Копировать';

  @override
  String get copyLink => 'Копировать ссылку';

  @override
  String get createAction => 'Создать пространство';

  @override
  String get createHelp =>
      'Только для первого устройства: нужен адрес вашего relay и одноразовый токен с сервера.';

  @override
  String get createSpace => 'Новое';

  @override
  String get deviceName => 'Имя устройства';

  @override
  String get devicesInSpace => 'Устройства в пространстве';

  @override
  String get download => 'Скачать';

  @override
  String get errForbidden =>
      'Relay отклонил запрос (неверный или использованный токен?)';

  @override
  String get errInviteUsed =>
      'Приглашение уже использовано или истекло. Создайте новое.';

  @override
  String get errNetwork => 'Ошибка сети';

  @override
  String get errRelay => 'Ошибка relay';

  @override
  String get fileGeneric => 'Файл';

  @override
  String get inviteHelp =>
      'Отсканируйте новым устройством или передайте ему ссылку. Одноразовая, 15 минут. Ссылка содержит ключ пространства — передавайте только своим устройствам.';

  @override
  String get itemDeleted => 'Удалено';

  @override
  String get joinAction => 'Подключиться';

  @override
  String get joinExisting => 'Подключить';

  @override
  String get joinHelp =>
      'На уже настроенном устройстве откройте «Устройства → Добавить устройство», затем отсканируйте QR или вставьте ссылку.';

  @override
  String lastSeen(String time) {
    return 'был $time';
  }

  @override
  String get leaveSpace => 'Выйти из пространства на этом устройстве';

  @override
  String get leaveWarning =>
      'Ключи удаляются с этого устройства, история остаётся локально. Чтобы вернуться, понадобится новое приглашение.';

  @override
  String get onboardingTitle => 'Настройка selfbox';

  @override
  String get onboardingBody =>
      'Ваши устройства делят одно зашифрованное пространство. Relay видит только шифротекст.';

  @override
  String get open => 'Открыть';

  @override
  String get pairingLink => 'Ссылка подключения';

  @override
  String get paste => 'Вставить';

  @override
  String get proxy => 'Прокси';

  @override
  String get proxyHelp =>
      'Только для трафика relay. http://host:port или socks5://host:port (например, локальный inbound v2rayN / Hiddify).';

  @override
  String get proxyOptional => 'Прокси (необязательно)';

  @override
  String get recoveryHelp => 'Резервная копия ключа пространства';

  @override
  String get recoveryKey => 'Ключ восстановления';

  @override
  String get recoveryWarning =>
      'Любой с этим ключом прочитает всё в пространстве. Храните офлайн.';

  @override
  String get refresh => 'Обновить';

  @override
  String get relayUnavailable => 'Relay недоступен — сообщения ждут в очереди';

  @override
  String get relayUrl => 'Адрес relay';

  @override
  String get retry => 'Повторить';

  @override
  String get revokeDevice => 'Отключить устройство';

  @override
  String revokeWarning(String name) {
    return '$name потеряет доступ к relay. (Ключ пространства пока не меняется.)';
  }

  @override
  String get revoked => 'отключено';

  @override
  String get save => 'Сохранить';

  @override
  String get saveAs => 'Сохранить как…';

  @override
  String savedAt(String path) {
    return 'Сохранено: $path';
  }

  @override
  String get scanQr => 'Сканировать QR';

  @override
  String get setupAction => 'Настроить устройства';

  @override
  String get stateFailed => 'Ошибка';

  @override
  String get stateQueued => 'В очереди';

  @override
  String get tapToDownload => 'нажмите, чтобы скачать';

  @override
  String get joinByQr => 'Подключить по QR';

  @override
  String get modeLink => 'Ссылка';

  @override
  String get pairQrHelp =>
      'Это устройство покажет QR. На уже настроенном устройстве откройте «Устройства → Добавить устройство → Сканировать QR нового устройства» (или введите код вручную).';

  @override
  String get pairQrShow => 'Показать QR';

  @override
  String get pairWaiting => 'Ждём подтверждения на другом устройстве…';

  @override
  String get pairManualCode => 'Код для ввода вручную';

  @override
  String get pairVerify => 'Код подтверждения';

  @override
  String get pairVerifyHelp =>
      'Он должен совпасть с кодом на другом устройстве. Если не совпал — отмените.';

  @override
  String pairExpiresIn(String time) {
    return 'Действует ещё $time';
  }

  @override
  String get pairExpired => 'Время вышло. Покажите QR заново.';

  @override
  String get addDeviceScan => 'Сканировать QR нового устройства';

  @override
  String get addDeviceCode => 'Ввести код нового устройства';

  @override
  String get addDeviceInvite => 'Показать приглашение (QR или ссылка)';

  @override
  String get pairEnterCode => 'Код нового устройства';

  @override
  String get pairLookup => 'Продолжить';

  @override
  String get pairConfirmTitle => 'Подключить это устройство?';

  @override
  String pairConfirmBody(String name) {
    return '«$name» получит доступ ко всему в этом пространстве.';
  }

  @override
  String get pairConfirmCodeHelp =>
      'Убедитесь, что код такой же, как на новом устройстве.';

  @override
  String get pairConfirm => 'Подтвердить';

  @override
  String pairDone(String name) {
    return 'Устройство «$name» подключено';
  }

  @override
  String get pairErrBadCode => 'Неверный или нечитаемый код.';

  @override
  String get pairErrNotFound =>
      'Заявка не найдена или истекла. Покажите QR на новом устройстве заново.';

  @override
  String get pairErrAnswered => 'Эта заявка уже обработана.';

  @override
  String get pairErrOtherRelay => 'Новое устройство использует другой relay.';

  @override
  String get pairErrCorrupt => 'Ответ не удалось проверить. Начните заново.';

  @override
  String get searchHint => 'Поиск';

  @override
  String get searchNoResults => 'Ничего не найдено';

  @override
  String get dayToday => 'Сегодня';

  @override
  String get dayYesterday => 'Вчера';

  @override
  String devicesCount(int n) {
    return 'Устройств: $n';
  }

  @override
  String get statusOnline => 'в сети';

  @override
  String get statusOffline => 'не в сети';

  @override
  String get dropFiles => 'Отпустите файлы, чтобы отправить';

  @override
  String get menu => 'Меню';

  @override
  String get toBottom => 'К последним';

  @override
  String get you => 'Вы';

  @override
  String get lanRoute => 'Локальная сеть';

  @override
  String get lanRouteHelp =>
      'Авто отправляет напрямую, когда все остальные устройства в этой сети. Если кого-то нет рядом, используется релей, чтобы сообщение не пришло дважды.';

  @override
  String get lanAuto => 'Авто';

  @override
  String get lanOnly => 'Только LAN';

  @override
  String get lanRelay => 'Только релей';

  @override
  String get lanAddress => 'Адрес в LAN вручную';

  @override
  String get lanAddressHelp =>
      'IPv4, если multicast не ходит. Несколько адресов через пробел.';

  @override
  String get lanHere => 'в локальной сети';
}
