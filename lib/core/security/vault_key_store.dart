import 'dart:typed_data';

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
}

/// In-memory key store used by tests and when no private file can be opened.
class MemoryVaultKeyStore implements VaultKeyStore {
  /// Creates an empty store, or one that already holds [key].
  MemoryVaultKeyStore({Uint8List? key}) : _key = key;

  /// Process-wide store used when the platform directory cannot be resolved.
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
}
