/// When the Android process should hold a foreground service.
///
/// A transfer holds it on its own, so a file keeps moving after the screen
/// locks. [keepAwake] holds it for the whole time the app is open, which is
/// what lets a text arrive while the screen is off.
bool holdForeground({required bool keepAwake, required bool transferActive}) =>
    keepAwake || transferActive;

/// Quote one Exec value for an XDG desktop file.
String desktopQuote(String path) =>
    '"${path.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// Autostart entry that launches [execPath] at login.
String autostartDesktop({required String name, required String execPath}) =>
    '[Desktop Entry]\n'
    'Type=Application\n'
    'Name=$name\n'
    'Exec=${desktopQuote(execPath)}\n'
    'Terminal=false\n'
    'Categories=Network;\n'
    'X-GNOME-Autostart-enabled=true\n';

String autostartFilePath(String home, String appId) =>
    '$home/.config/autostart/$appId.desktop';

/// Quote [path] so WScript.Shell.Run starts that executable.
String autostartVbs(String execPath) {
  final escaped = execPath.replaceAll('"', '""');
  return 'Set sh = CreateObject("WScript.Shell")\r\n'
      'sh.Run """$escaped""", 1, False\r\n';
}

String autostartVbsPath(String appData, String appId) =>
    '$appData\\Microsoft\\Windows\\Start Menu\\Programs\\Startup\\$appId.vbs';
