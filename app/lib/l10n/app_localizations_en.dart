// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get navChat => 'Chat';

  @override
  String get navDevices => 'Devices';

  @override
  String get navSettings => 'Settings';

  @override
  String get threadAll => 'All devices';

  @override
  String get threadAllSubtitle => 'Everything sent to all of your devices';

  @override
  String get chatEmpty => 'No messages yet.\nSet up this device to start.';

  @override
  String get composerDisabledHint => 'Set up a space to start sending';

  @override
  String get attach => 'Attach';

  @override
  String get send => 'Send';

  @override
  String get thisDevice => 'This device';

  @override
  String get pairDevice => 'Add a device';

  @override
  String get relayServer => 'Relay server (VPS)';

  @override
  String get settingsTheme => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get languageSystem => 'System';

  @override
  String get about => 'About';

  @override
  String aboutBody(String app, String version, int proto) {
    return '$app $version · protocol MBX v$proto';
  }

  @override
  String get aliasLocalOnly =>
      'Shown on this device; other devices see the name chosen at pairing.';

  @override
  String get bootstrapToken => 'Bootstrap token (from relayd bootstrap-token)';

  @override
  String get cancel => 'Cancel';

  @override
  String get chatEmptyPaired =>
      'No messages yet.\nSend a text or a file to all your devices.';

  @override
  String get close => 'Close';

  @override
  String get composerHint => 'Message';

  @override
  String get copied => 'Copied';

  @override
  String get copy => 'Copy';

  @override
  String get copyLink => 'Copy link';

  @override
  String get createAction => 'Create space';

  @override
  String get createHelp =>
      'First device only: needs your relay URL and a one-time bootstrap token from the server.';

  @override
  String get createSpace => 'New space';

  @override
  String get deviceName => 'Device name';

  @override
  String get devicesInSpace => 'Devices in this space';

  @override
  String get download => 'Download';

  @override
  String get errForbidden => 'Rejected by relay (wrong or used token?)';

  @override
  String get errInviteUsed =>
      'This invite was already used or expired. Create a new one.';

  @override
  String get errNetwork => 'Network error';

  @override
  String get errRelay => 'Relay error';

  @override
  String get fileGeneric => 'File';

  @override
  String get inviteHelp =>
      'Scan with the new device or send it the link. One-time, valid 15 minutes. The link contains the space key — share only with your own devices.';

  @override
  String get itemDeleted => 'Deleted';

  @override
  String get joinAction => 'Join';

  @override
  String get joinExisting => 'Join';

  @override
  String get joinHelp =>
      'On a device that is already set up open Devices → Add a device, then scan its QR or paste the link.';

  @override
  String lastSeen(String time) {
    return 'seen $time';
  }

  @override
  String get leaveSpace => 'Leave space on this device';

  @override
  String get leaveWarning =>
      'Keys are deleted from this device. History stays locally. To come back you will need a new invite.';

  @override
  String get onboardingTitle => 'Set up selfbox';

  @override
  String get onboardingBody =>
      'Your devices share one encrypted space. The relay only sees ciphertext.';

  @override
  String get open => 'Open';

  @override
  String get pairingLink => 'Pairing link';

  @override
  String get paste => 'Paste';

  @override
  String get proxy => 'Proxy';

  @override
  String get proxyHelp =>
      'Relay traffic only. http://host:port or socks5://host:port (e.g. a local v2rayN / Hiddify inbound).';

  @override
  String get proxyOptional => 'Proxy (optional)';

  @override
  String get recoveryHelp => 'Space key backup';

  @override
  String get recoveryKey => 'Recovery key';

  @override
  String get recoveryWarning =>
      'Anyone with this key can read everything in the space. Store it offline.';

  @override
  String get refresh => 'Refresh';

  @override
  String get relayUnavailable =>
      'Relay unavailable — messages wait in the outbox';

  @override
  String get relayUrl => 'Relay URL';

  @override
  String get retry => 'Retry';

  @override
  String get revokeDevice => 'Revoke device';

  @override
  String revokeWarning(String name) {
    return '$name will lose access to the relay. (The space key is not rotated yet.)';
  }

  @override
  String get revoked => 'revoked';

  @override
  String get save => 'Save';

  @override
  String get saveAs => 'Save as…';

  @override
  String savedAt(String path) {
    return 'Saved: $path';
  }

  @override
  String get scanQr => 'Scan QR';

  @override
  String get setupAction => 'Set up devices';

  @override
  String get stateFailed => 'Failed';

  @override
  String get stateQueued => 'Queued';

  @override
  String get stateSent => 'Sent';

  @override
  String get tapToDownload => 'tap to download';

  @override
  String get joinByQr => 'Connect by QR';

  @override
  String get modeLink => 'Link';

  @override
  String get pairQrHelp =>
      'This device shows a QR code. On a device that is already set up open Devices → Add a device → Scan the new device\'s QR (or type the code).';

  @override
  String get pairQrShow => 'Show QR';

  @override
  String get pairWaiting => 'Waiting for confirmation on the other device…';

  @override
  String get pairManualCode => 'Code to type by hand';

  @override
  String get pairVerify => 'Confirmation code';

  @override
  String get pairVerifyHelp =>
      'It must match the code on the other device. If it does not, cancel.';

  @override
  String pairExpiresIn(String time) {
    return 'Valid for $time';
  }

  @override
  String get pairExpired => 'Time is up. Show the QR again.';

  @override
  String get addDeviceScan => 'Scan the new device\'s QR';

  @override
  String get addDeviceCode => 'Enter the new device\'s code';

  @override
  String get addDeviceInvite => 'Show an invite (QR or link)';

  @override
  String get pairEnterCode => 'Code of the new device';

  @override
  String get pairLookup => 'Continue';

  @override
  String get pairConfirmTitle => 'Add this device?';

  @override
  String pairConfirmBody(String name) {
    return '“$name” will get access to everything in this space.';
  }

  @override
  String get pairConfirmCodeHelp =>
      'Check that this code is the same as on the new device.';

  @override
  String get pairConfirm => 'Confirm';

  @override
  String pairDone(String name) {
    return '“$name” was added';
  }

  @override
  String get pairErrBadCode => 'Wrong or unreadable code.';

  @override
  String get pairErrNotFound =>
      'Request not found or expired. Show the QR on the new device again.';

  @override
  String get pairErrAnswered => 'This request was already answered.';

  @override
  String get pairErrOtherRelay => 'The new device uses a different relay.';

  @override
  String get pairErrCorrupt => 'The answer could not be verified. Start again.';

  @override
  String get searchHint => 'Search';

  @override
  String get searchNoResults => 'Nothing found';

  @override
  String get dayToday => 'Today';

  @override
  String get dayYesterday => 'Yesterday';

  @override
  String devicesCount(int n) {
    return '$n devices';
  }

  @override
  String get statusOnline => 'online';

  @override
  String get statusOffline => 'offline';

  @override
  String get dropFiles => 'Drop files to send';

  @override
  String get menu => 'Menu';

  @override
  String get toBottom => 'Scroll to latest';

  @override
  String get you => 'You';

  @override
  String get lanRoute => 'Local network';

  @override
  String get lanRouteHelp =>
      'Auto sends directly when every other device is on this network. If one is away, the relay is used so the message is not delivered twice.';

  @override
  String get lanAuto => 'Auto';

  @override
  String get lanOnly => 'LAN only';

  @override
  String get lanRelay => 'Relay only';

  @override
  String get lanAddress => 'Manual LAN address';

  @override
  String get lanAddressHelp =>
      'IPv4 when multicast is blocked. Separate several with spaces.';

  @override
  String get lanHere => 'on LAN';

  @override
  String get bgKeep => 'Stay reachable with the screen off';

  @override
  String get bgKeepHelp =>
      'After you open the app, it keeps receiving while the screen is off. The system may stop that after a few hours. A transfer keeps the phone awake even when this is off.';

  @override
  String get deskAutostart => 'Start at login';

  @override
  String get deskAutostartHelp => 'Opens selfbox when you sign in.';

  @override
  String get deskHide => 'Close hides to the tray';

  @override
  String get deskHideHelp =>
      'The window hides and sync keeps running. Quit from the tray menu.';

  @override
  String get trayOpen => 'Open';

  @override
  String get trayQuit => 'Quit';

  @override
  String get trayMissing =>
      'The tray is not available, so closing the window still quits.';

  @override
  String get diagTitle => 'Diagnostics';

  @override
  String get diagHelp => 'Network, local network and relay';

  @override
  String get diagRun => 'Check again';

  @override
  String get diagNetOffline => 'No network';

  @override
  String get diagNetVpn => 'Only a VPN is visible outbound';

  @override
  String get diagNetUp => 'Network is up';

  @override
  String get diagLanOffline => 'Local network is unavailable: no interface';

  @override
  String get diagLanVpn =>
      'The local network is hidden by VPN. In the VPN client, enable LAN bypass: 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12.';

  @override
  String get diagLanQuiet =>
      'Nobody is nearby. If the router or a VPN drops multicast, set an IPv4 address in settings.';

  @override
  String diagLanPeers(int n) {
    return 'On the local network: $n';
  }

  @override
  String get diagLanDown => 'The local network did not start';

  @override
  String get diagRelayNone => 'Relay is not set up';

  @override
  String diagRelayOk(int n) {
    return 'Relay answered, $n ms';
  }

  @override
  String get diagRelayOffline => 'No route to the relay';

  @override
  String get diagRelayDns => 'The relay name does not resolve';

  @override
  String get diagRelayDown => 'The relay is not answering';

  @override
  String get diagRelayUnauthorized => 'The relay rejected the sign-in';

  @override
  String get diagRelayRevoked => 'This device is revoked';

  @override
  String get diagRelayLimited => 'The relay is limiting request rate';

  @override
  String diagLastError(String text) {
    return 'Last error: $text';
  }
}
