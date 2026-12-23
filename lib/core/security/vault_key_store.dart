import 'dart:typed_data';

/// The vault could not be read or written.
///
/// This is not a missing key. The stored key may still be there, so callers
/// must not create a replacement or overwrite what is already saved.
class VaultKeyUnavailable implements Exception {
  /// Creates the error.
  const VaultKeyUnavailable();

  @override
  String toString() => 'Credential vault could not be opened';
}

/// Persists the AES-256 key that protects instance secrets.
///
/// Implementations must not hang when the platform secret service is missing.
abstract class VaultKeyStore {
  /// Whether this store can keep a key that the app storage cannot read.
  ///
  /// Browsers have no OS keystore, so the web store reports `false` and
  /// secrets stay in the app's own storage without an `enc:v1:` wrapper.
  bool get supportsKeys;

  /// Returns the stored key, or null when none is available.
  Future<Uint8List?> read();

  /// Persists [key]. Throws when the key could not be stored privately.
  Future<void> write(Uint8List key);

  /// Removes the stored key when this store can delete it.
  Future<void> delete();
}

/// In-memory key store used by tests.
///
/// Production never falls back to this store. A key that exists only in RAM
/// would encrypt preferences and then be gone on the next launch.
class MemoryVaultKeyStore implements VaultKeyStore {
  /// Creates an empty store, or one that already holds [key].
  MemoryVaultKeyStore({Uint8List? key}) : _key = key;

  /// Process-wide store used while `FLUTTER_TEST` is set.
  static final MemoryVaultKeyStore shared = MemoryVaultKeyStore();

  Uint8List? _key;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => _key;

  @override
  Future<void> write(Uint8List key) async {
    _key = Uint8List.fromList(key);
  }

  @override
  Future<void> delete() async {
    _key = null;
  }
}

/// Store that cannot keep a key, so secrets stay plaintext.
///
/// Used after a production key store refuses a write, so the migration stops
/// without replacing the saved plaintext.
class PlaintextVaultKeyStore implements VaultKeyStore {
  /// Creates a store that never persists a key.
  const PlaintextVaultKeyStore();

  @override
  bool get supportsKeys => false;

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(Uint8List key) {
    throw StateError(
      'Credential vault key was not stored (${key.length} bytes)',
    );
  }

  @override
  Future<void> delete() async {}
}
