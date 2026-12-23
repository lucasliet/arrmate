import 'dart:typed_data';

import 'vault_key_store.dart';

/// Web key store.
///
/// Browsers do not provide an OS keystore. A key kept next to the ciphertext
/// would not protect it, so the web build does not wrap secrets with
/// `enc:v1:` and leaves them in the app's own storage.
VaultKeyStore createPlatformVaultKeyStore() => const WebVaultKeyStore();

/// Reports that this platform cannot hold a vault key.
class WebVaultKeyStore implements VaultKeyStore {
  /// Creates the web store.
  const WebVaultKeyStore();

  @override
  bool get supportsKeys => false;

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(Uint8List key) async {}

  @override
  Future<void> delete() async {}
}
