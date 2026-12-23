import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart';
import 'package:yaml/yaml.dart';

/// A problem in a script that the user has to fix.
class ScriptException implements Exception {
  final String message;

  ScriptException(this.message);

  @override
  String toString() => message;
}

/// What a script needs to be compiled.
class ScriptInfo {
  /// The script and all the local files it refers to, with their hashes.
  final sources = <String, String>{};

  /// Package names and their constraints as in the `dependencies` section of
  /// pubspec.yaml. `null` means any version.
  final packages = <String, Object?>{};

  /// The file from which each constraint in [packages] comes.
  final _origins = <String, String>{};

  ScriptInfo(String script) {
    _add(canonicalize(script));
  }

  void _add(String source) {
    final bytes = File(source).readAsBytesSync();
    sources[source] = _hash(bytes);
    final info = parseSource(utf8.decode(bytes, allowMalformed: true), source);
    for (final (name, constraint) in info.packages) {
      _addPackage(name, constraint, source);
    }
    for (final uri in info.localUris) {
      final another = canonicalize(fromUri(toUri(source).resolveUri(uri)));
      // Leave it to the compiler to complain about missing files, because it's
      // fine to miss one in a conditional import that isn't selected.
      if (!sources.containsKey(another) && File(another).existsSync()) {
        _add(another);
      }
    }
  }

  void _addPackage(String name, Object? constraint, String source) {
    final current = packages[name];
    if (current == null) {
      packages[name] = constraint;
      _origins[name] = source;
    } else if (constraint != null && !_isSame(constraint, current)) {
      // TODO: should resolve those with versions like "^1.5.9" and "^1.6.3"
      throw ScriptException(
        'Found conflicting versions for "$name":\n'
        '  $current in ${_origins[name]}\n'
        '  $constraint in $source',
      );
    }
  }
}

String _hash(List<int> bytes) => sha256.convert(bytes).toString();

/// The hash of the file at [path], or `null` if there is no such file.
String? hashFile(String path) {
  final file = File(path);
  return file.existsSync() ? _hash(file.readAsBytesSync()) : null;
}

/// Finds the packages, with their constraints, and the local files that a single
/// file refers to. A package may appear more than once.
({List<(String, Object?)> packages, List<Uri> localUris}) parseSource(
  String content,
  String source,
) {
  final result = parseString(content: content, throwIfDiagnostics: false);
  final unit = result.unit;
  final first = unit.directives.firstOrNull ?? unit.declarations.firstOrNull;
  final header = content.substring(0, first?.offset ?? content.length);

  final packages = [
    for (final MapEntry(:key, :value) in _parseHeader(header, source).entries)
      (key, value),
  ];
  final localUris = <Uri>[];
  for (final directive in unit.directives.whereType<UriBasedDirective>()) {
    final uris = [
      directive.uri.stringValue,
      if (directive is NamespaceDirective)
        for (final c in directive.configurations) c.uri.stringValue,
    ].nonNulls.map(Uri.tryParse).nonNulls;
    for (final uri in uris) {
      if (uri.isScheme('package') && uri.pathSegments.isNotEmpty) {
        final name = uri.pathSegments.first;
        final comment = _trailingComment(directive, result.lineInfo);
        packages.add((
          name,
          comment == null ? null : _parseComment(name, comment, source),
        ));
      } else if (!uri.hasScheme || uri.isScheme('file')) {
        localUris.add(uri);
      }
    }
  }
  return (packages: packages, localUris: localUris);
}

/// The text of the `//` comment that follows [directive] on the same line.
String? _trailingComment(Directive directive, LineInfo lineInfo) {
  int lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;

  final end = directive.endToken;
  final comment = end.next?.precedingComments;
  if (comment == null ||
      !comment.lexeme.startsWith('//') ||
      lineOf(comment.offset) != lineOf(end.offset)) {
    return null;
  }
  final text = comment.lexeme.substring(2).trim();
  return text.isEmpty ? null : text;
}

/// Parses the constraint after an import, in which `>` and `>>` stand for a new
/// line indented by 4 and 6 spaces.
Object? _parseComment(String name, String comment, String source) {
  final value = comment.replaceAll('>>', '\n      ').replaceAll('>', '\n    ');
  return _parseDependencies('  $name: $value', source)[name];
}

final _headerStart = RegExp(r'^//\s*dependencies:\s*$');

/// Parses the dependencies declared at the top of a file like this:
///
///     // dependencies:
///     //   path: ^1.9.0
Map<String, Object?> _parseHeader(String header, String source) {
  final lines = LineSplitter.split(header).toList();
  final start = lines.indexWhere(_headerStart.hasMatch);
  if (start == -1) {
    return {};
  }
  final indent = lines[start].indexOf('dependencies:');
  final body = lines
      .skip(start + 1)
      .takeWhile((e) => e.startsWith('//'))
      .map((e) => e.length > indent ? e.substring(indent) : '')
      .takeWhile((e) => e.trim().isEmpty || e.startsWith(' '));
  return _parseDependencies(body.join('\n'), source);
}

Map<String, Object?> _parseDependencies(String yaml, String source) {
  final Object? value;
  try {
    value = _toPlain(loadYaml(yaml));
  } on YamlException catch (e) {
    throw ScriptException('Invalid dependencies in $source:\n$e');
  }
  return switch (value) {
    null => {},
    Map<String, Object?>() => value,
    _ => throw ScriptException('Invalid dependencies in $source:\n$yaml'),
  };
}

Object? _toPlain(Object? node) => switch (node) {
  Map() => <String, Object?>{
    for (final MapEntry(:key, :value) in node.entries) '$key': _toPlain(value),
  },
  List() => [for (final e in node) _toPlain(e)],
  _ => node,
};

bool _isSame(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
