import 'dart:typed_data';

import 'vault_key_store.dart';

/// Store used where neither `dart:io` nor the browser is available.
///
/// Secrets are left unwrapped. There is no OS keystore to hold a key.
VaultKeyStore createPlatformVaultKeyStore() =>
    const _UnavailableVaultKeyStore();

class _UnavailableVaultKeyStore implements VaultKeyStore {
  const _UnavailableVaultKeyStore();

  @override
  bool get supportsKeys => false;

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(Uint8List key) async {}

  @override
  Future<void> delete() async {}
}
