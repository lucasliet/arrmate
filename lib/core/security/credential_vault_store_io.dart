import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../services/logger_service.dart';
import 'file_vault_key_store.dart';
import 'vault_key_store.dart';

/// Creates the key store for the current native platform.
///
/// Linux without a D-Bus session bus never calls libsecret. Secure-storage
/// failures and timeouts fall back to a `chmod 600` file.
VaultKeyStore createPlatformVaultKeyStore({
  bool? useSecureStorage,
  VaultKeyStore? secure,
  VaultKeyStore? file,
  Duration secureTimeout = const Duration(seconds: 2),
}) {
  // Widget tests do not answer path_provider, and a pending platform call
  // leaves instance loading unfinished. The in-memory key is process-wide
  // so a test can save and load the same secrets.
  if (Platform.environment['FLUTTER_TEST'] == 'true' &&
      file == null &&
      secure == null) {
    return MemoryVaultKeyStore.shared;
  }
  final fallback =
      file ??
      FileVaultKeyStore(
        directory: () => getApplicationSupportDirectory().timeout(
          const Duration(milliseconds: 400),
        ),
      );
  final primary = secure ?? SecureVaultKeyStore();
  final enabled = useSecureStorage ?? _secureStorageAvailable();
  return _FallbackVaultKeyStore(
    primary: primary,
    fallback: _SafeFileVaultKeyStore(fallback),
    usePrimary: enabled,
    timeout: secureTimeout,
  );
}

bool _secureStorageAvailable() {
  if (!Platform.isLinux) return true;
  final bus = Platform.environment['DBUS_SESSION_BUS_ADDRESS'];
  return bus != null && bus.isNotEmpty;
}

/// OS secure storage (Keystore, Keychain, DPAPI, libsecret).
class SecureVaultKeyStore implements VaultKeyStore {
  /// Creates the store, optionally injecting [storage] for tests.
  SecureVaultKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _keyName = 'arrmate_credential_vault_key';

  final FlutterSecureStorage _storage;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async {
    final stored = await _storage.read(key: _keyName);
    if (stored == null || stored.isEmpty) return null;
    try {
      final bytes = base64Decode(stored);
      if (bytes.length != 32) return null;
      return Uint8List.fromList(bytes);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(Uint8List key) async {
    await _storage.write(key: _keyName, value: base64Encode(key));
  }
}

class _SafeFileVaultKeyStore implements VaultKeyStore {
  _SafeFileVaultKeyStore(this._file);

  final VaultKeyStore _file;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async {
    try {
      return await _file.read();
    } catch (error) {
      logger.warning(
        '[CredentialVault] Private key file is unavailable '
        '(${error.runtimeType}); using an in-memory key',
      );
      return MemoryVaultKeyStore.shared.read();
    }
  }

  @override
  Future<void> write(Uint8List key) async {
    try {
      await _file.write(key);
    } catch (error) {
      logger.warning(
        '[CredentialVault] Private key file was not written '
        '(${error.runtimeType}); using an in-memory key',
      );
      await MemoryVaultKeyStore.shared.write(key);
    }
  }
}

class _FallbackVaultKeyStore implements VaultKeyStore {
  _FallbackVaultKeyStore({
    required this.primary,
    required this.fallback,
    required this.usePrimary,
    required this.timeout,
  });

  final VaultKeyStore primary;
  final VaultKeyStore fallback;
  final bool usePrimary;
  final Duration timeout;
  var _warned = false;

  @override
  bool get supportsKeys =>
      usePrimary ? primary.supportsKeys : fallback.supportsKeys;

  void _warnOnce(String message) {
    if (_warned) return;
    _warned = true;
    logger.warning(message);
  }

  @override
  Future<Uint8List?> read() => _read(primary.read, fallback.read);

  @override
  Future<void> write(Uint8List key) {
    return _read(() => primary.write(key), () => fallback.write(key));
  }

  Future<T> _read<T>(
    Future<T> Function() primaryCall,
    Future<T> Function() fallbackCall,
  ) async {
    if (!usePrimary) {
      _warnOnce(
        '[CredentialVault] No D-Bus session bus; storing the vault key in a '
        'private file',
      );
      return fallbackCall();
    }
    try {
      return await primaryCall().timeout(timeout);
    } catch (error) {
      _warnOnce(
        '[CredentialVault] Secure storage failed (${error.runtimeType}); '
        'storing the vault key in a private file',
      );
      return fallbackCall();
    }
  }
}
