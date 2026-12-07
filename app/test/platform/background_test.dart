import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/platform/background_policy.dart';

void main() {
  test('foreground hold follows keep-awake or an active transfer', () {
    expect(holdForeground(keepAwake: false, transferActive: false), isFalse);
    expect(holdForeground(keepAwake: true, transferActive: false), isTrue);
    expect(holdForeground(keepAwake: false, transferActive: true), isTrue);
    expect(holdForeground(keepAwake: true, transferActive: true), isTrue);
  });

  test('autostart entry quotes the executable path', () {
    final text = autostartDesktop(
      name: 'selfbox',
      execPath: '/home/rosa/Документы/selfbox/selfbox',
    );
    expect(text, contains('Name=selfbox'));
    expect(text, contains('Exec="/home/rosa/Документы/selfbox/selfbox"'));
    expect(text, contains('X-GNOME-Autostart-enabled=true'));
    expect(text, isNot(contains('Terminal=true')));
    expect(
      autostartFilePath('/home/rosa', 'com.assassins377.selfbox'),
      '/home/rosa/.config/autostart/com.assassins377.selfbox.desktop',
    );
  });

  test('desktop quote escapes quotes and backslashes', () {
    expect(desktopQuote(r'a"b\c'), r'"a\"b\\c"');
  });

  test('Windows autostart vbs quotes the executable path', () {
    final text = autostartVbs(r'C:\Program Files\selfbox\selfbox.exe');
    expect(text, contains('CreateObject("WScript.Shell")'));
    expect(
      text,
      contains(r'sh.Run """C:\Program Files\selfbox\selfbox.exe""", 1, False'),
    );
    expect(
      autostartVbsPath(
        r'C:\Users\Rosa\AppData\Roaming',
        'com.assassins377.selfbox',
      ),
      r'C:\Users\Rosa\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\com.assassins377.selfbox.vbs',
    );
  });
}
