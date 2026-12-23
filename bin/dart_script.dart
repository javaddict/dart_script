import 'dart:io';
import 'dart:convert';

import 'package:args/args.dart';
import 'package:dart_cli/dart_cli.dart';
import 'package:dart_script/script_info.dart';
import 'package:dart_script/sdk.dart';
import 'package:path/path.dart';

void main(List<String> arguments) async {
  final parser = ArgParser(allowTrailingOptions: false)
    ..addOption(
      'offline',
      help: 'Run in offline mode with specified pub cache path',
    )
    ..addOption(
      'cache',
      help: 'Where .dart_script is stored. The default is \$HOME.',
    )
    ..addOption(
      'command-output',
      help: 'Path to the file where the command output will be written',
    )
    ..addFlag(
      'reset',
      abbr: 'r',
      help: 'Clear the cache (of the script instead specified)',
    );

  final ArgResults results;
  try {
    results = parser.parse(arguments);
  } catch (e) {
    stderr.writeln('Error parsing arguments: $e');
    stderr.writeln(parser.usage);
    exit(1);
  }

  final localPubCache = results['offline'] as String?;
  final isReset = results['reset'] as bool;
  final positionalArgs = List<String>.from(results.rest);

  final dartScriptDir = join(
    results['cache'] ?? env['HOME'] ?? env['USERPROFILE'] ?? '',
    '.dart_script',
  );
  if (positionalArgs.isEmpty) {
    if (isReset) {
      dartScriptDir.clear();
    } else {
      stderr.writeln(
        'Usage: dart_script [--offline <path>] [--command-output <path>] [--reset/-r] <script.dart>',
      );
    }
    exit(1);
  }

  final script = positionalArgs.removeAt(0);
  if (!script.exists()) {
    stderr.writeln('"$script" does not exist.');
    exit(1);
  }
  if (!script.isFile()) {
    stderr.writeln('"$script" is not a file.');
    exit(1);
  }
  if (!script.endsWith('.dart')) {
    stderr.writeln('"$script" is not a Dart file.');
    exit(1);
  }
  final mainSource = canonicalize(script);

  final shadowProject = join(
    dartScriptDir,
    basenameWithoutExtension(
      mainSource.replaceAll(separator, '_').replaceAll(':', ''),
    ),
  );

  if (isReset) {
    shadowProject.delete();
    exit(0);
  }

  final snapshot = join(
    shadowProject,
    '${basename(mainSource)}-$dartSdkVersion.aot',
  );
  final state = _State.load(shadowProject);
  final reason = state.whyOutdated(mainSource, snapshot);
  if (reason != null) {
    print('[dart_script] $reason');
    try {
      _build(state, mainSource, snapshot, localPubCache);
    } on ScriptException catch (e) {
      stderr.writeln('[dart_script] $e');
      exit(1);
    }
  }

  final commandOutputPath = results['command-output'] as String?;
  if (commandOutputPath != null) {
    final cmdFile = commandOutputPath;
    cmdFile.write(
      [dartAotRuntime, snapshot, ...positionalArgs].concatenate(),
      clearFirst: true,
    );
  } else {
    final r = await [
      dartAotRuntime,
      snapshot,
      ...positionalArgs,
    ].running(showCommand: false, interactive: true);
    exit(r.exitCode); // This is necessary if interactive is true
  }
}

/// Brings the shadow project, which holds everything but the sources, up to date
/// and compiles the script.
void _build(
  _State state,
  String mainSource,
  String snapshot,
  String? localPubCache,
) {
  final shadowProject = state.shadowProject;
  if (join(shadowProject, 'source_map.json').exists()) {
    // It was created by an old version, which copied the sources into it.
    shadowProject.delete();
  }
  shadowProject.createDir();
  state.clearSources();
  shadowProject.find('*.aot').forEach(delete);

  final script = ScriptInfo(mainSource);
  // JSON is also valid YAML.
  final pubspec = const JsonEncoder.withIndent('  ').convert({
    'name': 'dart_script_environment',
    'environment': {'sdk': '^$dartSdkVersion'},
    'dependencies': script.packages,
  });
  final packageConfig = join(
    shadowProject,
    '.dart_tool',
    'package_config.json',
  );

  if (pubspec != state.pubspec || !packageConfig.isFile()) {
    print('[dart_script] Import packages.');
    // Forget the old state first, so that this is done again next time if it
    // fails or gets interrupted.
    state.clear();
    join(shadowProject, 'pubspec.yaml').write(pubspec, clearFirst: true);
    if (localPubCache != null) {
      env['PUB_CACHE'] = localPubCache;
    }
    final r = [
      dart,
      'pub',
      'get',
      if (localPubCache != null) '--offline',
    ].run(at: shadowProject, showCommand: false, showMessages: false);
    if (!r.ok) {
      stderr.writeln('[dart_script] Failed to import packages.');
      r.errors.forEach(stderr.writeln);
      exit(r.exitCode);
    }
    state.savePackages(pubspec);
  }

  // Compile the script through an entry in the shadow project. If the script were
  // given directly, `dart compile` would first run `dart pub get` for the project
  // in which the script is located.
  final entry = join(shadowProject, 'entry.dart');
  final uri = '${toUri(mainSource)}'
      .replaceAll("'", '%27')
      .replaceAll(r'$', '%24');
  entry.write("export '$uri' show main;\n", clearFirst: true);

  print('[dart_script] Compile the script.');
  final r = [
    dart,
    'compile',
    'aot-snapshot',
    '--packages=$packageConfig',
    entry,
    '-o',
    snapshot,
  ].run(at: shadowProject, showCommand: false, showMessages: false);
  if (!r.ok) {
    stderr.writeln('[dart_script] Failed to compile the script.');
    r.errors.forEach(stderr.writeln);
    exit(r.exitCode);
  }
  state.saveSources(script.sources);
}

/// What has been done successfully in a shadow project.
class _State {
  final String shadowProject;
  final Map<String, Object?> _values;

  _State._(this.shadowProject, this._values);

  factory _State.load(String shadowProject) {
    var values = <String, Object?>{};
    final file = File(join(shadowProject, 'state.json'));
    if (file.existsSync()) {
      try {
        values = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      } on FormatException {
        // It's incomplete, so start over.
      }
    }
    return _State._(shadowProject, values);
  }

  /// The pubspec whose packages have been imported.
  String? get pubspec => _values['pubspec'] as String?;

  /// The files from which the snapshot was compiled, with their hashes.
  Map<String, Object?>? get _sources =>
      _values['sources'] as Map<String, Object?>?;

  /// Returns `null` if the snapshot can be used as it is.
  String? whyOutdated(String mainSource, String snapshot) {
    final sources = _sources;
    if (_values.isEmpty) {
      return 'First-time execution.';
    }
    if (sources == null) {
      return 'The last build was not finished.';
    }
    if (sources[mainSource] != hashFile(mainSource)) {
      return 'The script had changed.';
    }
    if (sources.entries.any((e) => e.value != hashFile(e.key))) {
      return 'Related scripts had changed.';
    }
    if (!snapshot.isFile()) {
      return 'Dart SDK had changed.';
    }
    return null;
  }

  void clear() {
    _values.clear();
    _save();
  }

  void clearSources() {
    _values.remove('sources');
    _save();
  }

  void savePackages(String pubspec) {
    _values['pubspec'] = pubspec;
    _save();
  }

  void saveSources(Map<String, String> sources) {
    _values['sources'] = sources;
    _save();
  }

  void _save() {
    join(
      shadowProject,
      'state.json',
    ).write(jsonEncode(_values), clearFirst: true);
  }
}
