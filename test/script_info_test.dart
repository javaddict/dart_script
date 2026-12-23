import 'dart:io';

import 'package:dart_script/script_info.dart';
import 'package:path/path.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('dart_script_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  String add(String name, String content) {
    final file = File(join(dir.path, name))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return canonicalize(file.path);
  }

  test('reads versions from the comments after imports', () {
    final main = add('main.dart', '''
#!/usr/bin/env -S dart_script_run
import 'dart:io';
import 'package:a/a.dart';
import 'package:b/b.dart' as b; // ^1.2.3
import 'package:c/c.dart'; // >path: /some/where
import 'package:d/d.dart'; // >git:>>url: https://example.com/d.git>>ref: dev
import 'package:e/e.dart'
    show
        E; // 2.0.0
// 3.0.0
void main() {}
''');
    expect(ScriptInfo(main).packages, {
      'a': null,
      'b': '^1.2.3',
      'c': {'path': '/some/where'},
      'd': {
        'git': {'url': 'https://example.com/d.git', 'ref': 'dev'},
      },
      'e': '2.0.0',
    });
  });

  test('reads versions from the header', () {
    final main = add('main.dart', '''
#!/usr/bin/env -S dart_script_run
// A script.
//
// dependencies:
//   a: ">=1.0.0 <3.0.0"
//   b:
//     git:
//       url: https://example.com/b.git
//
//   c: ^1.0.0
// Not a dependency: really

import 'package:a/a.dart';
import 'package:z/z.dart';

// dependencies:
//   not_in_header: 1.0.0
void main() {}
''');
    expect(ScriptInfo(main).packages, {
      'a': '>=1.0.0 <3.0.0',
      'b': {
        'git': {'url': 'https://example.com/b.git'},
      },
      'c': '^1.0.0',
      'z': null,
    });
  });

  test('ignores text that only looks like an import', () {
    final main = add('main.dart', """
// import 'package:a/a.dart';
/* import 'package:b/b.dart'; */
const s = '''
import 'package:c/c.dart';
''';
void main() {}
""");
    expect(ScriptInfo(main).packages, isEmpty);
  });

  test('follows every kind of reference to local files', () {
    final main = add('bin/main.dart', '''
import 'as.dart' as x;
import "show.dart" show y;
import 'default.dart'
    if (dart.library.io) 'io.dart'
    if (dart.library.js_interop) 'missing.dart';
import '../lib/up.dart';
export 'export.dart';
part 'part.dart';
''');
    final others = [
      add('bin/as.dart', "import 'main.dart'; import 'nested.dart';"),
      add('bin/nested.dart', ''),
      add('bin/show.dart', ''),
      add('bin/default.dart', ''),
      add('bin/io.dart', ''),
      add('lib/up.dart', "import 'package:a/a.dart'; // ^1.0.0"),
      add('bin/export.dart', ''),
      add('bin/part.dart', "part of 'main.dart';"),
    ];
    final info = ScriptInfo(main);
    expect(info.sources.keys, unorderedEquals([main, ...others]));
    expect(info.packages, {'a': '^1.0.0'});
  });

  test('a version is needed only once', () {
    final main = add('main.dart', '''
import 'package:a/a.dart';
import 'package:a/b.dart'; // ^1.0.0
import 'package:a/c.dart';
import 'other.dart';
''');
    add('other.dart', '''
import 'package:a/a.dart'; // ^1.0.0
import 'package:a/d.dart';
''');
    expect(ScriptInfo(main).packages, {'a': '^1.0.0'});
  });

  test('reports conflicting versions', () {
    final main = add('main.dart', '''
import 'package:a/a.dart'; // ^1.0.0
import 'other.dart';
''');
    add('other.dart', "import 'package:a/a.dart'; // ^2.0.0");
    expect(() => ScriptInfo(main), throwsA(isA<ScriptException>()));
  });

  test('reports an invalid header', () {
    final main = add('main.dart', '''
// dependencies:
//   a: >=1.0.0 <2.0.0
void main() {}
''');
    expect(() => ScriptInfo(main), throwsA(isA<ScriptException>()));
  });
}
