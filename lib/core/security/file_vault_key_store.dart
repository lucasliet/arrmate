import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;

import '../services/logger_service.dart';
import 'vault_key_store.dart';

/// Runs `chmod` on [filePath] and returns the process exit code.
typedef VaultChmod = Future<int> Function(String filePath);

/// AES key file readable only by the current user.
///
/// Used on macOS, and on Linux when the Secret Service is unavailable. [chmod]
/// `600` is applied to an empty file first and is fail-closed: a failed
/// restriction deletes the temporary file and throws before any key bytes are
/// written.
class FileVaultKeyStore implements VaultKeyStore {
  /// Name of the key file inside the app support directory.
  static const String fileName = 'credential_vault.key';

  /// Creates a store that keeps the key in [directory].
  FileVaultKeyStore({
    required Future<Directory> Function() directory,
    VaultChmod? chmod,
  }) : _directory = directory,
       _chmod = chmod ?? _chmodOwnerOnly;

  final Future<Directory> Function() _directory;
  final VaultChmod _chmod;

  @override
  bool get supportsKeys => true;

  /// Reads the key, or null when the file is missing or the wrong length.
  @override
  Future<Uint8List?> read() async {
    final file = await _keyFile();
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length != 32) return null;
    return bytes;
  }

  /// Deletes the key file when it exists.
  @override
  Future<void> delete() async {
    final file = await _keyFile();
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// Writes [key] to a private file. Throws when it cannot be restricted.
  ///
  /// The temporary file is created empty and restricted to the owner before
  /// the key bytes are written, so a failed [chmod] never leaves the key
  /// readable.
  @override
  Future<void> write(Uint8List key) async {
    final file = await _keyFile();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString('');
    try {
      final exitCode = await _chmod(temporary.path);
      if (exitCode != 0) {
        throw FileSystemException(
          'chmod 600 failed',
          temporary.path,
          OSError('exit $exitCode', exitCode),
        );
      }
      await temporary.writeAsBytes(key, flush: true);
    } catch (error) {
      logger.warning(
        '[CredentialVault] Could not restrict the vault key file '
        '(${error.runtimeType})',
      );
      if (await temporary.exists()) {
        await temporary.delete();
      }
      rethrow;
    }
    await temporary.rename(file.path);
  }

  Future<File> _keyFile() async {
    final directory = await _directory();
    return File(path.join(directory.path, fileName));
  }

  static Future<int> _chmodOwnerOnly(String filePath) async {
    final result = await Process.run('chmod', ['600', filePath]);
    return result.exitCode;
  }
}
