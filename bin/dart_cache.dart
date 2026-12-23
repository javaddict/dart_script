import 'dart:io';

import 'package:dart_cli/dart_cli.dart';
import 'package:dart_script/sdk.dart';
import 'package:path/path.dart';

void main(List<String> args) {
  final tempDir = Directory.systemTemp.createTempSync('dart_temp_project');
  final pubspec = join(tempDir.path, 'pubspec.yaml');

  for (final arg in args) {
    pubspec.writeln('''name: temp
environment:
  sdk: ^$dartSdkVersion
dependencies:
  ${arg.replaceAll('>>', '\n      ').replaceAll('>', '\n    ')}
''', clearFirst: true);
    final r = [
      dart,
      'pub',
      'get',
    ].run(at: tempDir.path, showCommand: false, showMessages: false);
    if (!r.ok) {
      stderr.writeln('[dart_cache] Failed to download "$arg".');
      r.errors.forEach(stderr.writeln);
      exitCode = 1;
    }
  }
  tempDir.deleteSync(recursive: true);
}
