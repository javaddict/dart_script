# dart_script

Run a single `.dart` file as a script, third-party packages included, without
creating a project or writing a `pubspec.yaml`.

The script is compiled to an AOT snapshot on the first run. Later runs reuse the
snapshot until something changes.

## Install

```sh
dart pub global activate --source git https://github.com/javaddict/dart_script.git
```

Or, from a local checkout:

```sh
dart pub global activate --source path .
```

Dart 3.14 or later is required, and `dart` must be on your `PATH`. The other SDK tools are taken from the same SDK, so
having several SDKs installed is fine.

## Usage

```sh
dart_script [options] <script.dart> [script arguments]
```

Options must come before the script. Everything after the script is passed to it,
and the script's exit code is passed back.

| Option | Description |
|---|---|
| `--offline <path>` | Resolve packages offline, using the pub cache at `<path>` |
| `--cache <path>` | Directory in which `.dart_script` is stored (default: the home directory) |
| `--command-output <path>` | Write the command that runs the script to a file instead of running it |
| `-r`, `--reset` | Clear the cache of the given script, or of all scripts if none is given |

### Declaring package versions

List the packages in a comment at the top of the script, in the same format as in
`pubspec.yaml`:

```dart
// dependencies:
//   path: ^1.9.0
//   dart_cli:
//     git:
//       url: https://github.com/javaddict/dart_cli.git

import 'package:dart_cli/dart_cli.dart';
import 'package:path/path.dart' as p;

import 'helper.dart';
```

Or put each version in a comment after the import:

```dart
import 'package:dart_cli/dart_cli.dart'; // >git:>>url: https://github.com/javaddict/dart_cli.git
import 'package:path/path.dart' as p; // ^1.9.0
```

- In the comment after an import, `>` starts a new line indented by 4 spaces and
  `>>` one indented by 6. Version ranges like `">=1.0.0 <3.0.0"` therefore only
  work at the top of the script, and need the quotes.
- A package without a version anywhere can be of any version. If it is imported
  several times, declaring the version once is enough.
- Use absolute paths for `path` dependencies.
- Local files that the script imports, exports or includes as parts can declare
  versions too.

## dart_cache

Downloads packages into the pub cache ahead of time, for example to prepare for
`--offline`. Each argument is one dependency, in the same notation:

```sh
dart_cache "path: ^1.9.0" "dart_cli: >git:>>url: https://github.com/javaddict/dart_cli.git"
```

It prints nothing on success. If a download fails, it reports the error, goes on
with the rest, and exits with code 1.

## How it works

1. Collect the packages and local files that the script refers to.
2. Generate a `pubspec.yaml` in a shadow project under `~/.dart_script/`, and run
   `dart pub get` there if it changed.
3. Compile the script, where it is, to an AOT snapshot in the shadow project.
4. Run the snapshot with `dartaotruntime`.

The snapshot is rebuilt when the content of the script or of a local file it refers
to changes, or when the Dart SDK version changes.

## Limitations

- If two files declare different versions of the same package, it is reported as a
  conflict even when the versions are compatible.
- Changes in a `path` dependency don't trigger a rebuild. Use `dart_script -r` first.
