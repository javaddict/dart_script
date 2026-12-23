import 'dart:io';

import 'package:dart_cli/dart_cli.dart';
import 'package:path/path.dart';

// Several SDKs may be on PATH (e.g. Flutter's and Homebrew's), and a snapshot
// only runs on the runtime of the SDK that compiled it. So take every tool from
// the SDK running this program, and use PATH only if it isn't there.
final dart = _sdkTool('dart');
final dartAotRuntime = _sdkTool('dartaotruntime');

String _sdkTool(String name) {
  final tool = join(
    dirname(Platform.resolvedExecutable),
    Platform.isWindows ? '$name.exe' : name,
  );
  return tool.isFile() ? tool : name;
}

// The path of the tool may contain spaces, so don't use a string command.
final dartSdkVersion = [
  dart,
  '--version',
].run(showCommand: false, showMessages: false).output.split(' ')[3];
