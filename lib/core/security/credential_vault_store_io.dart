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
/// Linux uses a `chmod 600` file when the session bus is missing, or when
/// the Secret Service is not on the bus. A timeout, a locked keyring, or a
/// cancelled unlock stays a failure and does not create a second key. That
/// file is never a fallback on the other platforms, because the app support
/// directory is included in Android Auto Backup.
///
/// Reads wait [secureTimeout] (2 seconds). Writes wait [secureWriteTimeout]
/// (5 seconds) so a slow Keystore or Keychain save is not treated as a
/// failure. Either timeout still throws [VaultKeyUnavailable].
///
/// [allowFileFallback] overrides the Linux check for tests.
VaultKeyStore createPlatformVaultKeyStore({
  bool? useSecureStorage,
  bool? allowFileFallback,
  VaultKeyStore? secure,
  VaultKeyStore? file,
  Duration secureTimeout = const Duration(seconds: 2),
  Duration secureWriteTimeout = const Duration(seconds: 5),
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
    return _SecureOnlyVaultKeyStore(
      primary,
      timeout: secureTimeout,
      writeTimeout: secureWriteTimeout,
    );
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
    writeTimeout: secureWriteTimeout,
  );
}

bool _secureStorageAvailable() {
  if (!Platform.isLinux) return true;
  final bus = Platform.environment['DBUS_SESSION_BUS_ADDRESS'];
  return bus != null && bus.isNotEmpty;
}

/// Whether [error] means the Secret Service is not running.
///
/// A timeout, a locked keyring, or a cancelled unlock is not absence: the
/// key may still be stored and must not be replaced by a file.
bool secretServiceIsAbsent(Object error) {
  if (error is TimeoutException) return false;
  final text = '$error'.toLowerCase();
  if (text.contains('timeout') ||
      text.contains('locked') ||
      text.contains('islocked') ||
      text.contains('cancel') ||
      text.contains('dismiss')) {
    return false;
  }
  final mentionsSecrets =
      text.contains('org.freedesktop.secrets') ||
      text.contains('org.freedesktop.secret.');
  final serviceUnknown =
      text.contains('serviceunknown') ||
      text.contains('service unknown') ||
      text.contains('was not provided by any .service') ||
      text.contains('no owner') ||
      text.contains('name has no owner');
  final noProvider =
      text.contains('no provider') ||
      text.contains('no secret service') ||
      text.contains('secret service is unavailable') ||
      text.contains('cannot find secret service');
  if (noProvider) return true;
  return mentionsSecrets && (serviceUnknown || text.contains('not provided'));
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
  _SecureOnlyVaultKeyStore(
    this._primary, {
    required this.timeout,
    required this.writeTimeout,
  });

  final VaultKeyStore _primary;
  final Duration timeout;
  final Duration writeTimeout;

  @override
  bool get supportsKeys => _primary.supportsKeys;

  @override
  Future<Uint8List?> read() {
    return _requireVault(_primary.read(), timeout);
  }

  @override
  Future<void> write(Uint8List key) {
    return _requireVault(_primary.write(key), writeTimeout);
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
    required this.writeTimeout,
  });

  final VaultKeyStore primary;
  final VaultKeyStore fallback;
  final bool usePrimary;
  final Duration timeout;
  final Duration writeTimeout;
  var _warned = false;
  var _primaryHasKey = false;

  @override
  bool get supportsKeys =>
      usePrimary ? primary.supportsKeys : fallback.supportsKeys;

  void _warnOnce(String message) {
    if (_warned) return;
    _warned = true;
    logger.warning(message);
  }

  @override
  Future<Uint8List?> read() async {
    if (!usePrimary) {
      _warnOnce(
        '[CredentialVault] No D-Bus session bus; storing the vault key in a '
        'private file',
      );
      return fallback.read();
    }
    try {
      final value = await primary.read().timeout(timeout);
      if (value != null) _primaryHasKey = true;
      return value;
    } on VaultKeyUnavailable {
      rethrow;
    } on TimeoutException {
      throw const VaultKeyUnavailable();
    } catch (error) {
      if (_primaryHasKey || !secretServiceIsAbsent(error)) {
        logger.warning(
          '[CredentialVault] Secure storage could not be read '
          '(${error.runtimeType})',
        );
        throw const VaultKeyUnavailable();
      }
      _warnOnce(
        '[CredentialVault] Secret Service is unavailable; storing the vault '
        'key in a private Linux file',
      );
      return fallback.read();
    }
  }

  @override
  Future<void> write(Uint8List key) async {
    if (!usePrimary) {
      _warnOnce(
        '[CredentialVault] No D-Bus session bus; storing the vault key in a '
        'private file',
      );
      await fallback.write(key);
      return;
    }
    try {
      await primary.write(key).timeout(writeTimeout);
    } on VaultKeyUnavailable {
      rethrow;
    } on TimeoutException {
      throw const VaultKeyUnavailable();
    } catch (error) {
      if (_primaryHasKey || !secretServiceIsAbsent(error)) {
        logger.warning(
          '[CredentialVault] Secure storage could not be written '
          '(${error.runtimeType})',
        );
        throw const VaultKeyUnavailable();
      }
      _warnOnce(
        '[CredentialVault] Secret Service is unavailable; storing the vault '
        'key in a private Linux file',
      );
      await fallback.write(key);
    }
  }
}
