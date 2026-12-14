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
/// Android, iOS, macOS, and Windows use only the OS vault. A missing key
/// comes back as null. A read or write failure throws [VaultKeyUnavailable]
/// so the caller does not replace the stored key or the saved ciphertext.
/// Linux uses a `chmod 600` file only when the session bus is missing. A
/// timeout or error from libsecret is a failure, not a reason to create a
/// second key in a file. That file is never a fallback on the other
/// platforms, because the app support directory is included in Android Auto
/// Backup.
///
/// [allowFileFallback] overrides the Linux check for tests.
VaultKeyStore createPlatformVaultKeyStore({
  bool? useSecureStorage,
  bool? allowFileFallback,
  VaultKeyStore? secure,
  VaultKeyStore? file,
  Duration secureTimeout = const Duration(seconds: 2),
}) {
  // Widget tests do not answer path_provider, and a pending platform call
  // leaves instance loading unfinished. The in-memory key is process-wide
  // so a test can save and load the same secrets. It is never used when a
  // caller injects [secure] or [file].
  if (Platform.environment['FLUTTER_TEST'] == 'true' &&
      file == null &&
      secure == null &&
      useSecureStorage == null &&
      allowFileFallback == null) {
    return MemoryVaultKeyStore.shared;
  }
  final primary = secure ?? SecureVaultKeyStore();
  final fileAllowed = allowFileFallback ?? Platform.isLinux;
  if (!fileAllowed) {
    return _SecureOnlyVaultKeyStore(primary, timeout: secureTimeout);
  }
  final fallback =
      file ??
      FileVaultKeyStore(
        directory: () => getApplicationSupportDirectory().timeout(
          const Duration(milliseconds: 400),
        ),
      );
  final enabled = useSecureStorage ?? _secureStorageAvailable();
  return _FallbackVaultKeyStore(
    primary: primary,
    fallback: fallback,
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
  /// macOS login-keychain options.
  ///
  /// Ad-hoc signed builds have no `keychain-access-groups` entitlement, so
  /// the data-protection keychain fails with error -34018. The login
  /// keychain is the same choice the Google token store makes.
  static const macOsOptions = MacOsOptions(usesDataProtectionKeychain: false);

  /// Creates the store, optionally injecting [storage] for tests.
  SecureVaultKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage(mOptions: macOsOptions);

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

/// OS vault with no file fallback.
///
/// A missing key is null. A timeout or any other failure is
/// [VaultKeyUnavailable], so the caller cannot mistake it for a missing key
/// and create a new one.
class _SecureOnlyVaultKeyStore implements VaultKeyStore {
  _SecureOnlyVaultKeyStore(this._primary, {required this.timeout});

  final VaultKeyStore _primary;
  final Duration timeout;

  @override
  bool get supportsKeys => _primary.supportsKeys;

  @override
  Future<Uint8List?> read() {
    return _requireVault(_primary.read(), timeout);
  }

  @override
  Future<void> write(Uint8List key) {
    return _requireVault(_primary.write(key), timeout);
  }
}

/// Runs [action] and turns a timeout or platform error into
/// [VaultKeyUnavailable]. A result of null is left as null.
Future<T> _requireVault<T>(Future<T> action, Duration timeout) async {
  try {
    return await action.timeout(timeout);
  } on VaultKeyUnavailable {
    rethrow;
  } catch (error) {
    logger.warning(
      '[CredentialVault] Secure storage could not be used '
      '(${error.runtimeType})',
    );
    throw const VaultKeyUnavailable();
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
  Future<Uint8List?> read() => _call(primary.read, fallback.read);

  @override
  Future<void> write(Uint8List key) {
    return _call(() => primary.write(key), () => fallback.write(key));
  }

  Future<T> _call<T>(
    Future<T> Function() primaryCall,
    Future<T> Function() fallbackCall,
  ) {
    if (!usePrimary) {
      _warnOnce(
        '[CredentialVault] No D-Bus session bus; storing the vault key in a '
        'private file',
      );
      return fallbackCall();
    }
    return _requireVault(primaryCall(), timeout);
  }
}
