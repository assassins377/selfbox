import 'package:flutter_test/flutter_test.dart';
import 'package:selfbox/core/sync_engine.dart';

void main() {
  test('POSIX: a file under the download dir is inside', () {
    expect(
      pathContainedIn(
        '/home/rosa/Downloads/selfbox/note.txt',
        '/home/rosa/Downloads/selfbox',
      ),
      isTrue,
    );
  });

  test('POSIX: the download dir itself is not a file inside it', () {
    expect(
      pathContainedIn(
        '/home/rosa/Downloads/selfbox',
        '/home/rosa/Downloads/selfbox',
      ),
      isFalse,
    );
    expect(
      pathContainedIn(
        '/home/rosa/Downloads/selfbox/',
        '/home/rosa/Downloads/selfbox',
      ),
      isFalse,
    );
  });

  test('POSIX: a sibling directory is outside', () {
    expect(
      pathContainedIn(
        '/home/rosa/Downloads/selfbox-old/note.txt',
        '/home/rosa/Downloads/selfbox',
      ),
      isFalse,
    );
  });

  test('POSIX: case differences do not match', () {
    expect(
      pathContainedIn(
        '/Home/Rosa/Downloads/selfbox/note.txt',
        '/home/rosa/Downloads/selfbox',
      ),
      isFalse,
    );
  });

  test('Windows: mixed separators and case still count as inside', () {
    expect(
      pathContainedIn(
        r'c:\Users\Rosa\Downloads\selfbox\note.txt',
        r'C:\Users\Rosa/Downloads/selfbox',
        ignoreCase: true,
      ),
      isTrue,
    );
    expect(
      pathContainedIn(
        r'C:\Users\Rosa\Downloads\selfbox\note.txt',
        r'C:\Users\Rosa\Downloads\selfbox\',
        ignoreCase: true,
      ),
      isTrue,
    );
  });

  test('Windows: a sibling folder is outside', () {
    expect(
      pathContainedIn(
        r'C:\Users\Rosa\Downloads\selfbox-old\note.txt',
        r'C:\Users\Rosa\Downloads\selfbox',
        ignoreCase: true,
      ),
      isFalse,
    );
  });

  test('Windows: the download dir itself is not inside', () {
    expect(
      pathContainedIn(
        r'C:\Users\Rosa\Downloads\selfbox',
        r'c:\users\rosa\downloads\selfbox\',
        ignoreCase: true,
      ),
      isFalse,
    );
  });
}
