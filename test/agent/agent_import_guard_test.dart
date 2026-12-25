import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Extracts imported, exported, and part URIs from Dart source text.
///
/// Handles directives split across multiple lines and conditional imports or
/// exports (`if (...) '...'`), returning every referenced URI.
List<String> _extractDirectiveUris(String content) {
  final directivePattern = RegExp(
    r'^[ \t]*(?:import|export|part)\b[\s\S]*?;',
    multiLine: true,
  );
  final stringLiteralPattern = RegExp(r'''['"]([^'"\r\n]+)['"]''');
  final uris = <String>[];
  for (final directive in directivePattern.allMatches(content)) {
    for (final literal in stringLiteralPattern.allMatches(
      directive.group(0)!,
    )) {
      uris.add(literal.group(1)!);
    }
  }
  return uris;
}

/// Resolves a Dart URI relative to [fromLibRelativePath] inside `lib/`.
/// Returns a POSIX path relative to `lib/`, or `null` for external/SDK URIs.
String? _resolveLibTarget(String fromLibRelativePath, String uri) {
  if (uri.startsWith('dart:')) return null;
  if (uri.startsWith('package:')) {
    const prefix = 'package:arrmate/';
    if (!uri.startsWith(prefix)) return null;
    return p.posix.normalize(uri.substring(prefix.length));
  }
  final dir = p.posix.dirname(fromLibRelativePath);
  return p.posix.normalize(p.posix.join(dir, uri));
}

bool _isAgentFile(String libRelativePath) {
  return libRelativePath == 'main_agent.dart' ||
      libRelativePath.startsWith('agent/');
}

void main() {
  group('Agent import isolation guard', () {
    test(
      'extracts multiline directives and conditional import/export URIs',
      () {
        const source = '''
import 'direct.dart';
import
  'base.dart'
  if (dart.library.io) 'base_io.dart'
  if (dart.library.html) "base_web.dart";
export 're_export.dart' show Thing;
import 'deferred.dart' deferred as deferred;
part 'piece.dart';
// import 'commented_out.dart';
''';
        expect(_extractDirectiveUris(source), [
          'direct.dart',
          'base.dart',
          'base_io.dart',
          'base_web.dart',
          're_export.dart',
          'deferred.dart',
          'piece.dart',
        ]);
      },
    );

    test(
      'no lib/ file outside lib/agent/ and lib/main_agent.dart imports the agent (directly or transitively)',
      () {
        final libDir = Directory('lib');
        expect(libDir.existsSync(), isTrue);

        final graph = <String, Set<String>>{};
        for (final entity in libDir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final relPath = p.posix.normalize(
            p.relative(entity.path, from: libDir.path).replaceAll('\\', '/'),
          );
          final content = entity.readAsStringSync();
          final targets = <String>{};
          for (final uri in _extractDirectiveUris(content)) {
            final resolved = _resolveLibTarget(relPath, uri);
            if (resolved != null) {
              targets.add(resolved);
            }
          }
          graph[relPath] = targets;
        }

        final violations = <String>[];

        for (final source in graph.keys) {
          if (_isAgentFile(source)) continue;

          // BFS to find any direct or transitive path to an agent file.
          final visited = <String>{source};
          final queue = <List<String>>[
            [source],
          ];
          while (queue.isNotEmpty) {
            final chain = queue.removeAt(0);
            final current = chain.last;
            for (final next in graph[current] ?? const <String>{}) {
              if (_isAgentFile(next)) {
                violations.add('${chain.join(' -> ')} -> $next');
                continue;
              }
              if (visited.add(next)) {
                queue.add([...chain, next]);
              }
            }
          }
        }

        expect(
          violations,
          isEmpty,
          reason:
              'Production files must never import lib/agent/ or '
              'lib/main_agent.dart:\n${violations.join('\n')}',
        );
      },
    );
  });

  group('verify_no_agent_sentinel.py', () {
    test(
      'rejects leaked sentinel in plain binary and APK, passes clean ones, and verifies positive control',
      () {
        final tempDir = Directory.systemTemp.createTempSync(
          'arrmate-sentinel-',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final cleanBin = File(p.join(tempDir.path, 'clean.so'))
          ..writeAsBytesSync([1, 2, 3, 4, 5]);
        final leakedBin = File(p.join(tempDir.path, 'leaked.so'))
          ..writeAsStringSync('prefix arrmate-agent-v1 suffix');

        // Clean binary passes reject mode.
        final cleanResult = Process.runSync('python3', [
          'tool/verify_no_agent_sentinel.py',
          '--mode',
          'reject',
          cleanBin.path,
        ]);
        expect(cleanResult.exitCode, 0, reason: '${cleanResult.stderr}');

        // Leaked binary fails reject mode and passes require (positive control).
        final leakedReject = Process.runSync('python3', [
          'tool/verify_no_agent_sentinel.py',
          '--mode',
          'reject',
          leakedBin.path,
        ]);
        expect(leakedReject.exitCode, isNonZero);

        final leakedRequire = Process.runSync('python3', [
          'tool/verify_no_agent_sentinel.py',
          '--mode',
          'require',
          leakedBin.path,
        ]);
        expect(leakedRequire.exitCode, 0, reason: '${leakedRequire.stderr}');

        // APK inspection checks lib/*/libapp.so inside zip archive.
        final leakedArchive = Archive()
          ..addFile(
            ArchiveFile.string(
              'lib/arm64-v8a/libapp.so',
              'elf arrmate-agent-v1',
            ),
          );
        final leakedApk = File(p.join(tempDir.path, 'leaked.apk'))
          ..writeAsBytesSync(ZipEncoder().encode(leakedArchive));

        final apkReject = Process.runSync('python3', [
          'tool/verify_no_agent_sentinel.py',
          '--mode',
          'reject',
          '--apk',
          leakedApk.path,
        ]);
        expect(apkReject.exitCode, isNonZero);

        final cleanArchive = Archive()
          ..addFile(ArchiveFile.string('lib/arm64-v8a/libapp.so', 'clean elf'));
        final cleanApk = File(p.join(tempDir.path, 'clean.apk'))
          ..writeAsBytesSync(ZipEncoder().encode(cleanArchive));

        final apkClean = Process.runSync('python3', [
          'tool/verify_no_agent_sentinel.py',
          '--mode',
          'reject',
          '--apk',
          cleanApk.path,
        ]);
        expect(apkClean.exitCode, 0, reason: '${apkClean.stderr}');
      },
    );
  });
}
