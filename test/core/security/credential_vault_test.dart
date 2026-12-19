import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arrmate/core/security/credential_vault.dart';
import 'package:arrmate/core/security/credential_vault_store_io.dart';
import 'package:arrmate/core/security/file_vault_key_store.dart';
import 'package:arrmate/core/security/vault_key_store.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const secret = 'server-key-value';

  Instance named(String id) {
    return Instance(
      id: id,
      type: InstanceType.radarr,
      label: id,
      url: 'http://radarr.local',
      apiKey: secret,
    );
  }

  Instance sample() {
    return Instance(
      id: 'radarr-home',
      type: InstanceType.radarr,
      label: 'Home',
      url: 'http://radarr.local',
      apiKey: secret,
      headers: [InstanceHeader(name: 'X-Token', value: 'header-secret')],
      ownedApiKey: 'owned-key',
      userSession: const InstanceUserSession(
        accessToken: 'session-token',
        deviceId: 'device-1',
      ),
    );
  }

  test('migrates plaintext secrets once and keeps them readable', () async {
    final vault = CredentialVault(MemoryVaultKeyStore());
    final original = jsonEncode([sample().toJson()]);
    final values = <String, String>{'instances': original};

    final first = await vault.load(values['instances']);
    expect(first.needsCommit, isTrue);
    expect(first.instances.single.apiKey, secret);
    final committed = await vault.commit(
      original: first.originalPayload!,
      encrypted: first.migratedPayload!,
      write: (key, value) async {
        values[key] = value;
        return true;
      },
      read: (key) => values[key],
      remove: (key) async {
        values.remove(key);
      },
    );

    expect(committed, isTrue);
    expect(values['instances'], contains(credentialCipherPrefix));
    expect(values['instances'], isNot(contains(secret)));
    expect(values['instances'], isNot(contains('header-secret')));
    expect(values['instances'], isNot(contains('session-token')));
    expect(values.containsKey(instancesMigrationKey), isFalse);

    final stored = values['instances']!;
    final second = await vault.load(stored);
    expect(second.needsCommit, isFalse);
    expect(second.instances.single.apiKey, secret);
    expect(second.instances.single.credentialsUnreadable, isFalse);
    expect(await vault.encode(second.instances), isNot(stored));
    final reread = await vault.load(stored);
    expect(reread.needsCommit, isFalse);
    expect(values['instances'], stored);
  });

  test('keeps an instance when ciphertext cannot be decrypted', () async {
    final originalStore = MemoryVaultKeyStore();
    final sealed = await CredentialVault(originalStore).encode([sample()]);
    final restored = CredentialVault(MemoryVaultKeyStore());

    final loaded = await restored.load(sealed);

    final instance = loaded.instances.single;
    expect(loaded.needsCommit, isFalse);
    expect(instance.label, 'Home');
    expect(instance.url, 'http://radarr.local');
    expect(instance.credentialsUnreadable, isTrue);
    expect(instance.apiKey, isEmpty);
    expect(instance.userSession?.accessToken, isEmpty);
    final rewritten = await restored.encode(loaded.instances);
    expect(rewritten, contains(credentialCipherPrefix));
    expect(rewritten, isNot(contains(secret)));
    final readable = await CredentialVault(originalStore).load(rewritten);
    expect(readable.instances.single.apiKey, secret);
    expect(readable.instances.single.credentialsUnreadable, isFalse);
  });

  test(
    'restores the previous plaintext when the encrypted write fails',
    () async {
      final vault = CredentialVault(MemoryVaultKeyStore());
      final original = jsonEncode([sample().toJson()]);
      final values = <String, String>{'instances': original};
      final loaded = await vault.load(original);

      final committed = await vault.commit(
        original: loaded.originalPayload!,
        encrypted: loaded.migratedPayload!,
        write: (key, value) async {
          if (key == 'instances') return false;
          values[key] = value;
          return true;
        },
        read: (key) => values[key],
        remove: (key) async {
          values.remove(key);
        },
      );

      expect(committed, isFalse);
      expect(values['instances'], original);
      expect(values.containsKey(instancesMigrationKey), isFalse);
    },
  );

  test(
    'aborts migration without modifying preferences when the key write fails',
    () async {
      final vault = CredentialVault(_RejectingKeyStore());
      final original = jsonEncode([sample().toJson()]);
      final values = <String, String>{'instances': original};

      Object? failure;
      try {
        final loaded = await vault.load(original);
        if (loaded.needsCommit) {
          await vault.commit(
            original: loaded.originalPayload!,
            encrypted: loaded.migratedPayload!,
            write: (key, value) async {
              values[key] = value;
              return true;
            },
            read: (key) => values[key],
            remove: (key) async {
              values.remove(key);
            },
          );
        }
      } catch (error) {
        failure = error;
      }

      expect(failure, isA<VaultKeyUnavailable>());
      expect(failure.toString(), contains('could not be opened'));
      expect(values, {'instances': original});
      expect(values.containsKey(instancesMigrationKey), isFalse);
      expect(values['instances'], contains(secret));
    },
  );

  test('uses a private file when secure storage is unavailable', () async {
    final secure = _HangingKeyStore();
    final directory = await Directory.systemTemp.createTemp('vault-key');
    addTearDown(() => directory.delete(recursive: true));
    final vault = CredentialVault(
      createPlatformVaultKeyStore(
        useSecureStorage: false,
        allowFileFallback: true,
        secure: secure,
        file: FileVaultKeyStore(directory: () async => directory),
      ),
    );

    final encoded = await vault.encode([sample()]);

    expect(secure.calls, 0);
    expect(encoded, contains(credentialCipherPrefix));
    expect(
      directory.listSync().map((entity) => entity.uri.pathSegments.last),
      contains(FileVaultKeyStore.fileName),
    );
    final loaded = await vault.load(encoded);
    expect(loaded.instances.single.apiKey, secret);
  });

  test('does not create a file key when secure storage times out', () async {
    final file = MemoryVaultKeyStore();
    final before = await file.read();
    final vault = CredentialVault(
      createPlatformVaultKeyStore(
        useSecureStorage: true,
        allowFileFallback: true,
        secure: _HangingKeyStore(),
        file: file,
        secureTimeout: const Duration(milliseconds: 20),
      ),
    );

    await expectLater(
      vault.encode([sample()]),
      throwsA(isA<VaultKeyUnavailable>()),
    );

    expect(await file.read(), before);
  });

  test('does not replace the key when the first read fails', () async {
    final key = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final sealed = await CredentialVault(
      MemoryVaultKeyStore(key: Uint8List.fromList(key)),
    ).encode([sample()]);
    final store = _FailFirstReadStore(key);
    final vault = CredentialVault(store);

    await expectLater(
      vault.encode([sample()]),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    await expectLater(
      vault.encode([sample()]),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(store.reads, 1);
    expect(store.writes, 0);

    vault.retryKeyRead();
    final encoded = await vault.encode([sample()]);
    expect(store.reads, 2);
    expect(store.writes, 0);
    expect(encoded, contains(credentialCipherPrefix));
    expect(
      (await CredentialVault(
        MemoryVaultKeyStore(key: Uint8List.fromList(key)),
      ).load(encoded)).instances.single.apiKey,
      secret,
    );
    expect(
      (await CredentialVault(store).load(sealed)).instances.single.apiKey,
      secret,
    );
    expect(store.writes, 0);
  });

  test('keeps the instance when the key file cannot be read', () async {
    final key = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final sealed = await CredentialVault(
      MemoryVaultKeyStore(key: Uint8List.fromList(key)),
    ).encode([sample()]);
    final store = _ThrowingReadStore();

    final loaded = await CredentialVault(store).load(sealed);

    expect(loaded.instances, hasLength(1));
    expect(loaded.instances.single.label, 'Home');
    expect(loaded.instances.single.credentialsUnreadable, isTrue);
    expect(loaded.instances.single.apiKey, isEmpty);
    expect(loaded.needsCommit, isFalse);
    expect(store.writes, 0);
    expect(
      (await CredentialVault(
        MemoryVaultKeyStore(key: Uint8List.fromList(key)),
      ).load(sealed)).instances.single.apiKey,
      secret,
    );
  });

  test('does not keep a failed key write in memory', () async {
    final before = await MemoryVaultKeyStore.shared.read();
    final file = _RejectingKeyStore();
    final vault = CredentialVault(
      createPlatformVaultKeyStore(
        allowFileFallback: true,
        useSecureStorage: false,
        secure: _HangingKeyStore(),
        file: file,
      ),
    );

    await expectLater(
      vault.encode([sample()]),
      throwsA(isA<VaultKeyUnavailable>()),
    );

    expect(file.writes, 1);
    expect(await MemoryVaultKeyStore.shared.read(), before);
  });

  test('uses a file fallback only when the platform is Linux', () async {
    final file = MemoryVaultKeyStore();
    final secure = _RejectingKeyStore();
    final store = createPlatformVaultKeyStore(
      useSecureStorage: false,
      secure: secure,
      file: file,
      secureTimeout: const Duration(milliseconds: 20),
    );
    final key = Uint8List(32);

    if (Platform.isLinux) {
      await store.write(key);
      expect(await file.read(), isNotNull);
    } else {
      await expectLater(store.write(key), throwsA(isA<VaultKeyUnavailable>()));
      expect(secure.writes, 1);
      expect(await file.read(), isNull);
    }
  });

  test('does not fall back to a file outside Linux', () async {
    final file = MemoryVaultKeyStore();
    final secure = _RejectingKeyStore();
    final store = createPlatformVaultKeyStore(
      allowFileFallback: false,
      useSecureStorage: true,
      secure: secure,
      file: file,
    );
    final original = jsonEncode([sample().toJson()]);
    final values = <String, String>{'instances': original};
    final vault = CredentialVault(store);

    await expectLater(
      store.write(Uint8List(32)),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(secure.writes, 1);
    expect(await file.read(), isNull);

    Object? failure;
    try {
      final loaded = await vault.load(original);
      if (loaded.needsCommit) {
        await vault.commit(
          original: loaded.originalPayload!,
          encrypted: loaded.migratedPayload!,
          write: (key, value) async {
            values[key] = value;
            return true;
          },
          read: (key) => values[key],
          remove: (key) async {
            values.remove(key);
          },
        );
      }
    } catch (error) {
      failure = error;
    }

    expect(failure, isA<VaultKeyUnavailable>());
    expect(values, {'instances': original});
    expect(await file.read(), isNull);
    expect(await store.read(), isNull);
  });

  test(
    'does not treat a secure-storage read failure as a missing key',
    () async {
      final file = MemoryVaultKeyStore();
      final store = createPlatformVaultKeyStore(
        allowFileFallback: false,
        secure: _UnreadableKeyStore(),
        file: file,
      );

      await expectLater(store.read(), throwsA(isA<VaultKeyUnavailable>()));
      expect(await file.read(), isNull);
    },
  );

  test(
    'uses the Linux key file when the Secret Service has no provider',
    () async {
      final file = MemoryVaultKeyStore();
      final secure = _NoSecretServiceStore();
      final vault = CredentialVault(
        createPlatformVaultKeyStore(
          useSecureStorage: true,
          allowFileFallback: true,
          secure: secure,
          file: file,
        ),
      );

      final encoded = await vault.encode([sample()]);

      expect(encoded, isNot(contains(secret)));
      expect(await file.read(), isNotNull);
      expect((await vault.load(encoded)).instances.single.apiKey, secret);
    },
  );

  test('does not write a file key when Secret Service times out', () async {
    final file = MemoryVaultKeyStore();
    final secure = _TimeoutKeyStore();
    final vault = CredentialVault(
      createPlatformVaultKeyStore(
        useSecureStorage: true,
        allowFileFallback: true,
        secure: secure,
        file: file,
      ),
    );

    await expectLater(
      vault.encode([sample()]),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(secure.writes, 0);
    expect(await file.read(), isNull);
  });

  test('does not write a file key when the keyring stays locked', () async {
    final file = MemoryVaultKeyStore();
    final secure = _LockedKeyStore();
    final vault = CredentialVault(
      createPlatformVaultKeyStore(
        useSecureStorage: true,
        allowFileFallback: true,
        secure: secure,
        file: file,
      ),
    );

    await expectLater(
      vault.encode([sample()]),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(secure.writes, 0);
    expect(await file.read(), isNull);
  });

  test('does not copy an existing Secret Service key into the file', () async {
    final key = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final file = MemoryVaultKeyStore();
    final secure = _ExistingKeyThenAbsent(key);
    final store = createPlatformVaultKeyStore(
      useSecureStorage: true,
      allowFileFallback: true,
      secure: secure,
      file: file,
    );

    expect(await store.read(), key);
    await expectLater(
      store.write(Uint8List(32)),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(secure.writes, 1);
    expect(await file.read(), isNull);
  });

  test('asks the vault once per session when a read fails', () async {
    final key = Uint8List.fromList(
      List<int>.generate(32, (index) => index + 1),
    );
    final sealed = await CredentialVault(
      MemoryVaultKeyStore(key: Uint8List.fromList(key)),
    ).encode([named('one'), named('two'), named('three')]);
    final store = _CountingFailRead();
    final vault = CredentialVault(store);

    final loaded = await vault.load(sealed);

    expect(store.reads, 1);
    expect(loaded.instances, hasLength(3));
    expect(
      loaded.instances.every((instance) => instance.credentialsUnreadable),
      isTrue,
    );
    await expectLater(
      vault.encode([named('four')]),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(store.reads, 1);
    expect(store.writes, 0);

    await vault.load(sealed);
    expect(store.reads, 1);

    vault.retryKeyRead();
    await vault.load(sealed);
    expect(store.reads, 2);
    expect(store.writes, 0);
  });

  test('allows a vault write that finishes after the read timeout', () async {
    final secure = _DelayedWriteKeyStore(
      delay: const Duration(milliseconds: 60),
    );
    final store = createPlatformVaultKeyStore(
      allowFileFallback: false,
      secure: secure,
      secureTimeout: const Duration(milliseconds: 20),
      secureWriteTimeout: const Duration(milliseconds: 200),
    );
    final key = Uint8List.fromList(List<int>.generate(32, (index) => index));

    await store.write(key);

    expect(await store.read(), key);
  });

  test('fails closed when a vault write exceeds the write timeout', () async {
    final file = MemoryVaultKeyStore();
    final secure = _DelayedWriteKeyStore(
      delay: const Duration(milliseconds: 80),
    );
    final store = createPlatformVaultKeyStore(
      useSecureStorage: true,
      allowFileFallback: true,
      secure: secure,
      file: file,
      secureTimeout: const Duration(milliseconds: 20),
      secureWriteTimeout: const Duration(milliseconds: 20),
    );

    await expectLater(
      store.write(Uint8List(32)),
      throwsA(isA<VaultKeyUnavailable>()),
    );
    expect(secure.writes, 1);
    expect(await file.read(), isNull);
  });

  test('uses the login keychain on macOS', () {
    expect(
      SecureVaultKeyStore.macOsOptions.usesDataProtectionKeychain,
      isFalse,
    );
  });

  test('restricts the key file before writing the key bytes', () async {
    final directory = await Directory.systemTemp.createTemp(
      'vault-chmod-order',
    );
    addTearDown(() => directory.delete(recursive: true));
    final key = Uint8List.fromList(List<int>.generate(32, (index) => index));
    var lengthAtChmod = -1;
    final store = FileVaultKeyStore(
      directory: () async => directory,
      chmod: (filePath) async {
        lengthAtChmod = File(filePath).lengthSync();
        return 0;
      },
    );

    await store.write(key);

    expect(lengthAtChmod, 0);
    expect(await store.read(), key);
    expect(
      directory.listSync().where((entity) => entity.path.endsWith('.tmp')),
      isEmpty,
    );
  });

  test('does not leave a key file when chmod fails', () async {
    final directory = await Directory.systemTemp.createTemp('vault-chmod');
    addTearDown(() => directory.delete(recursive: true));
    final store = FileVaultKeyStore(
      directory: () async => directory,
      chmod: (_) async => 1,
    );

    await expectLater(
      store.write(Uint8List(32)),
      throwsA(isA<FileSystemException>()),
    );
    expect(directory.listSync(), isEmpty);
  });

  test('deletes the temporary key file when chmod throws', () async {
    final directory = await Directory.systemTemp.createTemp(
      'vault-chmod-throw',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = FileVaultKeyStore(
      directory: () async => directory,
      chmod: (_) async => throw const FileSystemException('chmod missing'),
    );

    await expectLater(
      store.write(Uint8List(32)),
      throwsA(isA<FileSystemException>()),
    );
    expect(directory.listSync(), isEmpty);
  });

  test('exports ciphertext as plaintext and skips a malformed entry', () async {
    final vault = CredentialVault(MemoryVaultKeyStore());
    final encoded = await vault.encode([sample()]);
    final exported = await vault.exportPlaintext(encoded);
    expect(exported, contains(secret));
    expect(exported, isNot(contains(credentialCipherPrefix)));

    final mixed = jsonEncode([
      {'not': 'an instance'},
      jsonDecode(encoded) as List,
    ]);
    final loaded = await vault.load(
      jsonEncode([
        {'id': 'broken'},
        ...(jsonDecode(encoded) as List),
      ]),
    );
    expect(loaded.instances, hasLength(1));
    expect(loaded.instances.single.apiKey, secret);
    expect(mixed, isNotEmpty);
  });

  test(
    'leaves plaintext untouched when the platform has no keystore',
    () async {
      final vault = CredentialVault(const _WebKeyStore());
      final raw = jsonEncode([sample().toJson()]);

      final loaded = await vault.load(raw);

      expect(loaded.needsCommit, isFalse);
      expect(loaded.instances.single.apiKey, secret);
      expect(await vault.encode(loaded.instances), contains(secret));
    },
  );
}

class _FailFirstReadStore implements VaultKeyStore {
  _FailFirstReadStore(Uint8List key) : _key = Uint8List.fromList(key);

  Uint8List _key;
  int reads = 0;
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async {
    reads++;
    if (reads == 1) throw TimeoutException('keystore');
    return Uint8List.fromList(_key);
  }

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    _key = Uint8List.fromList(key);
  }
}

class _ThrowingReadStore implements VaultKeyStore {
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async =>
      throw const FileSystemException('key file');

  @override
  Future<void> write(Uint8List key) async {
    writes++;
  }
}

class _NoSecretServiceStore implements VaultKeyStore {
  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => throw StateError(
    'org.freedesktop.DBus.Error.ServiceUnknown: The name '
    'org.freedesktop.secrets was not provided by any .service files',
  );

  @override
  Future<void> write(Uint8List key) async => throw StateError(
    'org.freedesktop.DBus.Error.ServiceUnknown: The name '
    'org.freedesktop.secrets was not provided by any .service files',
  );
}

class _TimeoutKeyStore implements VaultKeyStore {
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => throw TimeoutException('keystore');

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    throw TimeoutException('keystore');
  }
}

class _LockedKeyStore implements VaultKeyStore {
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => throw StateError(
    'org.freedesktop.Secret.Error.IsLocked: The unlock prompt was cancelled',
  );

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    throw StateError(
      'org.freedesktop.Secret.Error.IsLocked: The unlock prompt was cancelled',
    );
  }
}

class _ExistingKeyThenAbsent implements VaultKeyStore {
  _ExistingKeyThenAbsent(this.key);

  final Uint8List key;
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => Uint8List.fromList(key);

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    throw StateError(
      'org.freedesktop.DBus.Error.ServiceUnknown: The name '
      'org.freedesktop.secrets was not provided by any .service files',
    );
  }
}

class _CountingFailRead implements VaultKeyStore {
  int reads = 0;
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async {
    reads++;
    throw TimeoutException('locked prompt');
  }

  @override
  Future<void> write(Uint8List key) async {
    writes++;
  }
}

class _RejectingKeyStore implements VaultKeyStore {
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    throw StateError('Credential vault key was not stored');
  }
}

class _UnreadableKeyStore implements VaultKeyStore {
  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async => throw StateError('bad padding');

  @override
  Future<void> write(Uint8List key) async {}
}

class _DelayedWriteKeyStore implements VaultKeyStore {
  _DelayedWriteKeyStore({required this.delay});

  final Duration delay;
  Uint8List? _key;
  int writes = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() async =>
      _key == null ? null : Uint8List.fromList(_key!);

  @override
  Future<void> write(Uint8List key) async {
    writes++;
    await Future<void>.delayed(delay);
    _key = Uint8List.fromList(key);
  }
}

class _HangingKeyStore implements VaultKeyStore {
  int calls = 0;

  @override
  bool get supportsKeys => true;

  @override
  Future<Uint8List?> read() {
    calls++;
    return Completer<Uint8List?>().future;
  }

  @override
  Future<void> write(Uint8List key) {
    calls++;
    return Completer<void>().future;
  }
}

class _WebKeyStore implements VaultKeyStore {
  const _WebKeyStore();

  @override
  bool get supportsKeys => false;

  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> write(Uint8List key) async {}
}
