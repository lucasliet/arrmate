import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'agent_constants.dart';

/// Runs `chmod` with [mode] on [targetPath] and returns the process exit code.
typedef AgentChmod = Future<int> Function(String mode, String targetPath);

/// Thrown when the agent connection info file cannot be created safely.
class AgentConnectionFileException implements Exception {
  final String message;

  const AgentConnectionFileException(this.message);

  @override
  String toString() => 'AgentConnectionFileException: $message';
}

/// Manages the `{port, token}` connection file written while the local agent
/// server is running.
///
/// Security invariants:
/// - Refuses to overwrite any existing file, directory, or symlink at the
///   target path (`followLinks: false` pre-check plus atomic publication).
/// - On POSIX platforms (Linux and macOS), restricts the parent directory to
///   `0700` (unless it is a shared system temp root such as `/tmp`), builds
///   the file in a fresh private `0700` temporary directory, applies
///   `chmod 600` to the temporary file before writing any bytes, and publishes
///   it at the target path with an atomic hard link that fails if anything
///   already exists there. The target path never exists with a permissive
///   mode, partial content, or the bearer token.
/// - On Windows, POSIX `0600`/`0700` modes do not exist; protection falls back
///   to the user profile directory's default Windows ACL.
/// - Removes the file when [delete] is called on server shutdown.
class AgentConnectionFile {
  static const String defaultFileName = 'agent_info.json';

  static const Set<String> _sharedTempRoots = {
    '/tmp',
    '/var/tmp',
    '/private/tmp',
  };

  final String filePath;
  final bool _isPosix;
  final AgentChmod _chmod;
  bool _written = false;

  AgentConnectionFile(this.filePath, {bool? isPosix, AgentChmod? chmod})
    : _isPosix = isPosix ?? (Platform.isLinux || Platform.isMacOS),
      _chmod = chmod ?? _runChmod;

  /// Resolves the target file path from `ARRMATE_AGENT_INFO_FILE`, falling back
  /// to `agent_info.json` inside the application support directory.
  static Future<String> resolveDefaultPath({
    Map<String, String>? environment,
    Future<Directory> Function()? supportDirectory,
  }) async {
    final env = environment ?? Platform.environment;
    final override = env[agentInfoFileEnv]?.trim();
    if (override != null && override.isNotEmpty) {
      return override;
    }
    final dir = await (supportDirectory ?? getApplicationSupportDirectory)();
    return p.join(dir.path, defaultFileName);
  }

  /// Creates the connection file exclusively and writes `{port, token}`.
  Future<void> write({required int port, required String token}) async {
    final existingType = FileSystemEntity.typeSync(
      filePath,
      followLinks: false,
    );
    if (existingType != FileSystemEntityType.notFound) {
      throw AgentConnectionFileException(
        'Refusing to write agent info file over existing $existingType at '
        '$filePath.',
      );
    }

    final file = File(filePath);
    final parent = file.parent;
    final normalizedParent = p.normalize(parent.path);
    final parentExisted = await parent.exists();

    if (!parentExisted) {
      await parent.create(recursive: true);
    }

    if (_isPosix) {
      if (!_sharedTempRoots.contains(normalizedParent)) {
        final dirCode = await _chmod('700', parent.path);
        if (dirCode != 0) {
          throw AgentConnectionFileException(
            'Failed to set 0700 permissions on ${parent.path} (exit $dirCode).',
          );
        }
      }
      await _writeAtomicPosix(file, port: port, token: token);
      return;
    }

    await _writeExclusive(file, port: port, token: token);
  }

  /// POSIX path: builds the file inside a fresh `0700` temporary directory
  /// with `0600` applied before any bytes are written, then publishes it
  /// atomically with a hard link that fails if anything already exists at
  /// [file] (including a symlink or a concurrent writer).
  ///
  /// The target path never exists with a permissive mode or partial content,
  /// even when its parent is a shared directory such as `/tmp`.
  Future<void> _writeAtomicPosix(
    File file, {
    required int port,
    required String token,
  }) async {
    final tempDir = await _createPrivateTempDir(file.parent);
    try {
      final tempFile = File(p.join(tempDir.path, 'info.json'));
      try {
        await tempFile.create(exclusive: true);
      } on FileSystemException catch (error) {
        throw AgentConnectionFileException(
          'Failed to create temporary agent info file: ${error.message}',
        );
      }

      final fileCode = await _chmod('600', tempFile.path);
      if (fileCode != 0) {
        throw AgentConnectionFileException(
          'Failed to set 0600 permissions on ${file.path} (exit $fileCode).',
        );
      }

      final payload = jsonEncode({'port': port, 'token': token});
      await tempFile.writeAsString('$payload\n', flush: true);

      // Hard-link publication is atomic and refuses an existing target
      // (file, directory, or symlink) without ever replacing it.
      final linkResult = await Process.run('ln', [tempFile.path, file.path]);
      if (linkResult.exitCode != 0) {
        throw AgentConnectionFileException(
          'Refusing to overwrite existing file or symlink at ${file.path}: '
          '${linkResult.stderr.toString().trim()}',
        );
      }
      _written = true;
    } finally {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {
        // Best-effort cleanup of the private staging directory.
      }
    }
  }

  Future<Directory> _createPrivateTempDir(Directory parent) async {
    final random = Random.secure();
    for (var attempt = 0; attempt < 8; attempt++) {
      final suffix = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final dir = Directory(p.join(parent.path, '.arrmate-agent-$suffix'));
      try {
        await dir.create(recursive: false);
      } on FileSystemException {
        continue;
      }
      final type = FileSystemEntity.typeSync(dir.path, followLinks: false);
      if (type != FileSystemEntityType.directory) {
        throw AgentConnectionFileException(
          'Refusing to use non-directory temporary path ${dir.path}.',
        );
      }
      final code = await _chmod('700', dir.path);
      if (code != 0) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // Best-effort cleanup.
        }
        throw AgentConnectionFileException(
          'Failed to set 0700 permissions on ${dir.path} (exit $code).',
        );
      }
      return dir;
    }
    throw AgentConnectionFileException(
      'Could not create a private temporary directory under ${parent.path}.',
    );
  }

  /// Windows path: POSIX modes do not exist; rely on the user profile ACL and
  /// exclusive creation.
  Future<void> _writeExclusive(
    File file, {
    required int port,
    required String token,
  }) async {
    try {
      await file.create(exclusive: true);
    } on FileSystemException catch (error) {
      throw AgentConnectionFileException(
        'Refusing to overwrite existing file or symlink at $filePath: '
        '${error.message}',
      );
    }

    try {
      final payload = jsonEncode({'port': port, 'token': token});
      await file.writeAsString('$payload\n', flush: true);
      _written = true;
    } catch (_) {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // Best-effort cleanup on fail-closed path.
      }
      rethrow;
    }
  }

  /// Deletes the connection file created by this instance.
  Future<void> delete() async {
    if (!_written) return;
    _written = false;
    final file = File(filePath);
    try {
      final type = FileSystemEntity.typeSync(filePath, followLinks: false);
      if (type == FileSystemEntityType.file) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup on shutdown.
    }
  }

  static Future<int> _runChmod(String mode, String targetPath) async {
    final result = await Process.run('chmod', [mode, targetPath]);
    return result.exitCode;
  }
}
