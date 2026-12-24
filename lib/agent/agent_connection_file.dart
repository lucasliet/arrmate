import 'dart:convert';
import 'dart:io';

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
///   target path (`followLinks: false` pre-check plus `exclusive: true`).
/// - On POSIX platforms (Linux and macOS), restricts the parent directory to
///   `0700` (unless it is a shared system temp root such as `/tmp`), creates
///   the file exclusively, applies `chmod 600` before writing any bytes, and
///   fails closed by deleting the empty file if `chmod` fails.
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

    if (_isPosix && !_sharedTempRoots.contains(normalizedParent)) {
      final dirCode = await _chmod('700', parent.path);
      if (dirCode != 0) {
        throw AgentConnectionFileException(
          'Failed to set 0700 permissions on ${parent.path} (exit $dirCode).',
        );
      }
    }

    // Atomic O_CREAT | O_EXCL rejects symlinks and concurrent writers.
    try {
      await file.create(exclusive: true);
    } on FileSystemException catch (error) {
      throw AgentConnectionFileException(
        'Refusing to overwrite existing file or symlink at $filePath: '
        '${error.message}',
      );
    }

    try {
      if (_isPosix) {
        final fileCode = await _chmod('600', file.path);
        if (fileCode != 0) {
          throw AgentConnectionFileException(
            'Failed to set 0600 permissions on $filePath (exit $fileCode).',
          );
        }
      }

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
