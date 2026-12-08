import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// No description provided for @navChat.
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get navChat;

  /// No description provided for @navDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get navDevices;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @threadAll.
  ///
  /// In en, this message translates to:
  /// **'All devices'**
  String get threadAll;

  /// No description provided for @threadAllSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Everything sent to all of your devices'**
  String get threadAllSubtitle;

  /// No description provided for @chatEmpty.
  ///
  /// In en, this message translates to:
  /// **'No messages yet.\nSet up this device to start.'**
  String get chatEmpty;

  /// No description provided for @composerDisabledHint.
  ///
  /// In en, this message translates to:
  /// **'Set up a space to start sending'**
  String get composerDisabledHint;

  /// No description provided for @attach.
  ///
  /// In en, this message translates to:
  /// **'Attach'**
  String get attach;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @thisDevice.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get thisDevice;

  /// No description provided for @pairDevice.
  ///
  /// In en, this message translates to:
  /// **'Add a device'**
  String get pairDevice;

  /// No description provided for @relayServer.
  ///
  /// In en, this message translates to:
  /// **'Relay server (VPS)'**
  String get relayServer;

  /// No description provided for @settingsTheme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get settingsTheme;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @aboutBody.
  ///
  /// In en, this message translates to:
  /// **'{app} {version} · protocol MBX v{proto}'**
  String aboutBody(String app, String version, int proto);

  /// No description provided for @aliasLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Shown on this device; other devices see the name chosen at pairing.'**
  String get aliasLocalOnly;

  /// No description provided for @bootstrapToken.
  ///
  /// In en, this message translates to:
  /// **'Bootstrap token (from relayd bootstrap-token)'**
  String get bootstrapToken;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @chatEmptyPaired.
  ///
  /// In en, this message translates to:
  /// **'No messages yet.\nSend a text or a file to all your devices.'**
  String get chatEmptyPaired;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @composerHint.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get composerHint;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @copyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get copyLink;

  /// No description provided for @createAction.
  ///
  /// In en, this message translates to:
  /// **'Create space'**
  String get createAction;

  /// No description provided for @createHelp.
  ///
  /// In en, this message translates to:
  /// **'First device only: needs your relay URL and a one-time bootstrap token from the server.'**
  String get createHelp;

  /// No description provided for @createSpace.
  ///
  /// In en, this message translates to:
  /// **'New space'**
  String get createSpace;

  /// No description provided for @deviceName.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get deviceName;

  /// No description provided for @devicesInSpace.
  ///
  /// In en, this message translates to:
  /// **'Devices in this space'**
  String get devicesInSpace;

  /// No description provided for @download.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// No description provided for @errForbidden.
  ///
  /// In en, this message translates to:
  /// **'Rejected by relay (wrong or used token?)'**
  String get errForbidden;

  /// No description provided for @errInviteUsed.
  ///
  /// In en, this message translates to:
  /// **'This invite was already used or expired. Create a new one.'**
  String get errInviteUsed;

  /// No description provided for @errNetwork.
  ///
  /// In en, this message translates to:
  /// **'Network error'**
  String get errNetwork;

  /// No description provided for @errRelay.
  ///
  /// In en, this message translates to:
  /// **'Relay error'**
  String get errRelay;

  /// No description provided for @fileGeneric.
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get fileGeneric;

  /// No description provided for @inviteHelp.
  ///
  /// In en, this message translates to:
  /// **'Scan with the new device or send it the link. One-time, valid 15 minutes. The link contains the space key — share only with your own devices.'**
  String get inviteHelp;

  /// No description provided for @itemDeleted.
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get itemDeleted;

  /// No description provided for @joinAction.
  ///
  /// In en, this message translates to:
  /// **'Join'**
  String get joinAction;

  /// No description provided for @joinExisting.
  ///
  /// In en, this message translates to:
  /// **'Join'**
  String get joinExisting;

  /// No description provided for @joinHelp.
  ///
  /// In en, this message translates to:
  /// **'On a device that is already set up open Devices → Add a device, then scan its QR or paste the link.'**
  String get joinHelp;

  /// No description provided for @lastSeen.
  ///
  /// In en, this message translates to:
  /// **'seen {time}'**
  String lastSeen(String time);

  /// No description provided for @leaveSpace.
  ///
  /// In en, this message translates to:
  /// **'Leave space on this device'**
  String get leaveSpace;

  /// No description provided for @leaveWarning.
  ///
  /// In en, this message translates to:
  /// **'Keys are deleted from this device. History stays locally. To come back you will need a new invite.'**
  String get leaveWarning;

  /// No description provided for @onboardingTitle.
  ///
  /// In en, this message translates to:
  /// **'Set up selfbox'**
  String get onboardingTitle;

  /// No description provided for @onboardingBody.
  ///
  /// In en, this message translates to:
  /// **'Your devices share one encrypted space. The relay only sees ciphertext.'**
  String get onboardingBody;

  /// No description provided for @open.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get open;

  /// No description provided for @pairingLink.
  ///
  /// In en, this message translates to:
  /// **'Pairing link'**
  String get pairingLink;

  /// No description provided for @paste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get paste;

  /// No description provided for @proxy.
  ///
  /// In en, this message translates to:
  /// **'Proxy'**
  String get proxy;

  /// No description provided for @proxyHelp.
  ///
  /// In en, this message translates to:
  /// **'Relay traffic only. http://host:port or socks5://host:port (e.g. a local v2rayN / Hiddify inbound).'**
  String get proxyHelp;

  /// No description provided for @proxyOptional.
  ///
  /// In en, this message translates to:
  /// **'Proxy (optional)'**
  String get proxyOptional;

  /// No description provided for @recoveryHelp.
  ///
  /// In en, this message translates to:
  /// **'Space key backup'**
  String get recoveryHelp;

  /// No description provided for @recoveryKey.
  ///
  /// In en, this message translates to:
  /// **'Recovery key'**
  String get recoveryKey;

  /// No description provided for @recoveryWarning.
  ///
  /// In en, this message translates to:
  /// **'Anyone with this key can read everything in the space. Store it offline.'**
  String get recoveryWarning;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @relayUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Relay unavailable — messages wait in the outbox'**
  String get relayUnavailable;

  /// No description provided for @relayUrl.
  ///
  /// In en, this message translates to:
  /// **'Relay URL'**
  String get relayUrl;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @revokeDevice.
  ///
  /// In en, this message translates to:
  /// **'Revoke device'**
  String get revokeDevice;

  /// No description provided for @revokeWarning.
  ///
  /// In en, this message translates to:
  /// **'{name} will lose access to the relay. (The space key is not rotated yet.)'**
  String revokeWarning(String name);

  /// No description provided for @revoked.
  ///
  /// In en, this message translates to:
  /// **'revoked'**
  String get revoked;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @saveAs.
  ///
  /// In en, this message translates to:
  /// **'Save as…'**
  String get saveAs;

  /// No description provided for @savedAt.
  ///
  /// In en, this message translates to:
  /// **'Saved: {path}'**
  String savedAt(String path);

  /// No description provided for @scanQr.
  ///
  /// In en, this message translates to:
  /// **'Scan QR'**
  String get scanQr;

  /// No description provided for @setupAction.
  ///
  /// In en, this message translates to:
  /// **'Set up devices'**
  String get setupAction;

  /// No description provided for @stateFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get stateFailed;

  /// No description provided for @stateQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get stateQueued;

  /// No description provided for @stateSent.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get stateSent;

  /// No description provided for @tapToDownload.
  ///
  /// In en, this message translates to:
  /// **'tap to download'**
  String get tapToDownload;

  /// No description provided for @joinByQr.
  ///
  /// In en, this message translates to:
  /// **'Connect by QR'**
  String get joinByQr;

  /// No description provided for @modeLink.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get modeLink;

  /// No description provided for @pairQrHelp.
  ///
  /// In en, this message translates to:
  /// **'This device shows a QR code. On a device that is already set up open Devices → Add a device → Scan the new device\'s QR (or type the code).'**
  String get pairQrHelp;

  /// No description provided for @pairQrShow.
  ///
  /// In en, this message translates to:
  /// **'Show QR'**
  String get pairQrShow;

  /// No description provided for @pairWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for confirmation on the other device…'**
  String get pairWaiting;

  /// No description provided for @pairManualCode.
  ///
  /// In en, this message translates to:
  /// **'Code to type by hand'**
  String get pairManualCode;

  /// No description provided for @pairVerify.
  ///
  /// In en, this message translates to:
  /// **'Confirmation code'**
  String get pairVerify;

  /// No description provided for @pairVerifyHelp.
  ///
  /// In en, this message translates to:
  /// **'It must match the code on the other device. If it does not, cancel.'**
  String get pairVerifyHelp;

  /// No description provided for @pairExpiresIn.
  ///
  /// In en, this message translates to:
  /// **'Valid for {time}'**
  String pairExpiresIn(String time);

  /// No description provided for @pairExpired.
  ///
  /// In en, this message translates to:
  /// **'Time is up. Show the QR again.'**
  String get pairExpired;

  /// No description provided for @addDeviceScan.
  ///
  /// In en, this message translates to:
  /// **'Scan the new device\'s QR'**
  String get addDeviceScan;

  /// No description provided for @addDeviceCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the new device\'s code'**
  String get addDeviceCode;

  /// No description provided for @addDeviceInvite.
  ///
  /// In en, this message translates to:
  /// **'Show an invite (QR or link)'**
  String get addDeviceInvite;

  /// No description provided for @pairEnterCode.
  ///
  /// In en, this message translates to:
  /// **'Code of the new device'**
  String get pairEnterCode;

  /// No description provided for @pairLookup.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get pairLookup;

  /// No description provided for @pairConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Add this device?'**
  String get pairConfirmTitle;

  /// No description provided for @pairConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'“{name}” will get access to everything in this space.'**
  String pairConfirmBody(String name);

  /// No description provided for @pairConfirmCodeHelp.
  ///
  /// In en, this message translates to:
  /// **'Check that this code is the same as on the new device.'**
  String get pairConfirmCodeHelp;

  /// No description provided for @pairConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get pairConfirm;

  /// No description provided for @pairDone.
  ///
  /// In en, this message translates to:
  /// **'“{name}” was added'**
  String pairDone(String name);

  /// No description provided for @pairErrBadCode.
  ///
  /// In en, this message translates to:
  /// **'Wrong or unreadable code.'**
  String get pairErrBadCode;

  /// No description provided for @pairErrNotFound.
  ///
  /// In en, this message translates to:
  /// **'Request not found or expired. Show the QR on the new device again.'**
  String get pairErrNotFound;

  /// No description provided for @pairErrAnswered.
  ///
  /// In en, this message translates to:
  /// **'This request was already answered.'**
  String get pairErrAnswered;

  /// No description provided for @pairErrOtherRelay.
  ///
  /// In en, this message translates to:
  /// **'The new device uses a different relay.'**
  String get pairErrOtherRelay;

  /// No description provided for @pairErrCorrupt.
  ///
  /// In en, this message translates to:
  /// **'The answer could not be verified. Start again.'**
  String get pairErrCorrupt;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get searchHint;

  /// No description provided for @searchNoResults.
  ///
  /// In en, this message translates to:
  /// **'Nothing found'**
  String get searchNoResults;

  /// No description provided for @dayToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get dayToday;

  /// No description provided for @dayYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get dayYesterday;

  /// No description provided for @devicesCount.
  ///
  /// In en, this message translates to:
  /// **'{n} devices'**
  String devicesCount(int n);

  /// No description provided for @statusOnline.
  ///
  /// In en, this message translates to:
  /// **'online'**
  String get statusOnline;

  /// No description provided for @statusOffline.
  ///
  /// In en, this message translates to:
  /// **'offline'**
  String get statusOffline;

  /// No description provided for @dropFiles.
  ///
  /// In en, this message translates to:
  /// **'Drop files to send'**
  String get dropFiles;

  /// No description provided for @menu.
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get menu;

  /// No description provided for @toBottom.
  ///
  /// In en, this message translates to:
  /// **'Scroll to latest'**
  String get toBottom;

  /// No description provided for @you.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get you;

  /// No description provided for @lanRoute.
  ///
  /// In en, this message translates to:
  /// **'Local network'**
  String get lanRoute;

  /// No description provided for @lanRouteHelp.
  ///
  /// In en, this message translates to:
  /// **'Auto sends directly when every other device is on this network. If one is away, the relay is used so the message is not delivered twice.'**
  String get lanRouteHelp;

  /// No description provided for @lanAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get lanAuto;

  /// No description provided for @lanOnly.
  ///
  /// In en, this message translates to:
  /// **'LAN only'**
  String get lanOnly;

  /// No description provided for @lanRelay.
  ///
  /// In en, this message translates to:
  /// **'Relay only'**
  String get lanRelay;

  /// No description provided for @lanAddress.
  ///
  /// In en, this message translates to:
  /// **'Manual LAN address'**
  String get lanAddress;

  /// No description provided for @lanAddressHelp.
  ///
  /// In en, this message translates to:
  /// **'IPv4 when multicast is blocked. Separate several with spaces.'**
  String get lanAddressHelp;

  /// No description provided for @lanHere.
  ///
  /// In en, this message translates to:
  /// **'on LAN'**
  String get lanHere;

  /// No description provided for @bgKeep.
  ///
  /// In en, this message translates to:
  /// **'Stay reachable with the screen off'**
  String get bgKeep;

  /// No description provided for @bgKeepHelp.
  ///
  /// In en, this message translates to:
  /// **'After you open the app, it keeps receiving while the screen is off. The system may stop that after a few hours. A transfer keeps the phone awake even when this is off.'**
  String get bgKeepHelp;

  /// No description provided for @deskAutostart.
  ///
  /// In en, this message translates to:
  /// **'Start at login'**
  String get deskAutostart;

  /// No description provided for @deskAutostartHelp.
  ///
  /// In en, this message translates to:
  /// **'Opens selfbox when you sign in.'**
  String get deskAutostartHelp;

  /// No description provided for @deskHide.
  ///
  /// In en, this message translates to:
  /// **'Close hides to the tray'**
  String get deskHide;

  /// No description provided for @deskHideHelp.
  ///
  /// In en, this message translates to:
  /// **'The window hides and sync keeps running. Quit from the tray menu.'**
  String get deskHideHelp;

  /// No description provided for @trayOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get trayOpen;

  /// No description provided for @trayQuit.
  ///
  /// In en, this message translates to:
  /// **'Quit'**
  String get trayQuit;

  /// No description provided for @trayMissing.
  ///
  /// In en, this message translates to:
  /// **'The tray is not available, so closing the window still quits.'**
  String get trayMissing;

  /// No description provided for @diagTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get diagTitle;

  /// No description provided for @diagHelp.
  ///
  /// In en, this message translates to:
  /// **'Network, local network and relay'**
  String get diagHelp;

  /// No description provided for @diagRun.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get diagRun;

  /// No description provided for @diagNetOffline.
  ///
  /// In en, this message translates to:
  /// **'No network'**
  String get diagNetOffline;

  /// No description provided for @diagNetVpn.
  ///
  /// In en, this message translates to:
  /// **'Only a VPN is visible outbound'**
  String get diagNetVpn;

  /// No description provided for @diagNetUp.
  ///
  /// In en, this message translates to:
  /// **'Network is up'**
  String get diagNetUp;

  /// No description provided for @diagLanOffline.
  ///
  /// In en, this message translates to:
  /// **'Local network is unavailable: no interface'**
  String get diagLanOffline;

  /// No description provided for @diagLanVpn.
  ///
  /// In en, this message translates to:
  /// **'The local network is hidden by VPN. In the VPN client, enable LAN bypass: 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12.'**
  String get diagLanVpn;

  /// No description provided for @diagLanQuiet.
  ///
  /// In en, this message translates to:
  /// **'Nobody is nearby. If the router or a VPN drops multicast, set an IPv4 address in settings.'**
  String get diagLanQuiet;

  /// No description provided for @diagLanPeers.
  ///
  /// In en, this message translates to:
  /// **'On the local network: {n}'**
  String diagLanPeers(int n);

  /// No description provided for @diagLanDown.
  ///
  /// In en, this message translates to:
  /// **'The local network did not start'**
  String get diagLanDown;

  /// No description provided for @diagRelayNone.
  ///
  /// In en, this message translates to:
  /// **'Relay is not set up'**
  String get diagRelayNone;

  /// No description provided for @diagRelayOk.
  ///
  /// In en, this message translates to:
  /// **'Relay answered, {n} ms'**
  String diagRelayOk(int n);

  /// No description provided for @diagRelayOffline.
  ///
  /// In en, this message translates to:
  /// **'No route to the relay'**
  String get diagRelayOffline;

  /// No description provided for @diagRelayDns.
  ///
  /// In en, this message translates to:
  /// **'The relay name does not resolve'**
  String get diagRelayDns;

  /// No description provided for @diagRelayDown.
  ///
  /// In en, this message translates to:
  /// **'The relay is not answering'**
  String get diagRelayDown;

  /// No description provided for @diagRelayUnauthorized.
  ///
  /// In en, this message translates to:
  /// **'The relay rejected the sign-in'**
  String get diagRelayUnauthorized;

  /// No description provided for @diagRelayRevoked.
  ///
  /// In en, this message translates to:
  /// **'This device is revoked'**
  String get diagRelayRevoked;

  /// No description provided for @diagRelayLimited.
  ///
  /// In en, this message translates to:
  /// **'The relay is limiting request rate'**
  String get diagRelayLimited;

  /// No description provided for @diagLastError.
  ///
  /// In en, this message translates to:
  /// **'Last error: {text}'**
  String diagLastError(String text);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
