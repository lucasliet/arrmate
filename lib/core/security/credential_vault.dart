import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../domain/models/models.dart';
import '../services/logger_service.dart';
import 'credential_vault_store.dart';
import 'vault_key_store.dart';

/// Prefix of an AES-GCM ciphertext stored in place of a secret.
const credentialCipherPrefix = 'enc:v1:';

/// Side preference written before plaintext instance secrets are replaced.
const instancesMigrationKey = 'instances_migration';

/// Instances decoded from storage, plus a ciphertext payload when plaintext
/// secrets still need to be replaced.
class InstanceLoad {
  /// Creates a load result.
  const InstanceLoad({
    required this.instances,
    this.migratedPayload,
    this.originalPayload,
  });

  /// No instances were stored.
  static const empty = InstanceLoad(instances: []);

  /// Instances ready for the app. Unreadable secrets are blank.
  final List<Instance> instances;

  /// Encrypted replacement for [originalPayload], when a migration is due.
  final String? migratedPayload;

  /// Plaintext payload the migration must not discard until the write is
  /// verified.
  final String? originalPayload;

  /// Whether [commit] still has to replace plaintext secrets.
  bool get needsCommit => migratedPayload != null && originalPayload != null;
}

/// Encrypts instance secrets before they are written to app storage.
///
/// The AES-256-GCM key lives in the OS vault. Ciphertext in preferences is
/// tagged [credentialCipherPrefix]. A missing key (a backup restored on a new
/// device) leaves the instance in place and marks its secrets unreadable.
/// Browsers have no OS keystore, so the web build stores secrets without the
/// prefix.
class CredentialVault {
  /// Creates a vault backed by [store].
  CredentialVault(this._store);

  /// Vault for the current platform.
  factory CredentialVault.platform() =>
      CredentialVault(createPlatformVaultKeyStore());

  final VaultKeyStore _store;
  final AesGcm _algorithm = AesGcm.with256bits();
  final Map<String, Map<String, dynamic>> _sealed = {};
  SecretKey? _key;
  var _keyLoaded = false;
  var _readUnavailable = false;

  /// Clears a remembered read failure so the next read asks the vault again.
  ///
  /// A failed read stays unavailable for the rest of this vault's life, which
  /// is one app session. Opening the app again builds a new vault. This is
  /// the explicit retry.
  void retryKeyRead() {
    _readUnavailable = false;
    _keyLoaded = false;
    _key = null;
  }

  /// Original ciphertext for [instanceId] when its secrets cannot be read.
  Map<String, dynamic>? sealedSecrets(String instanceId) => _sealed[instanceId];

  /// Decodes [raw] instances, skipping malformed entries.
  ///
  /// Plaintext secrets set [InstanceLoad.needsCommit]. The caller must
  /// [commit] only after it has verified the replacement.
  Future<InstanceLoad> load(String? raw) async {
    if (raw == null || raw.trim().isEmpty) return InstanceLoad.empty;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (error, stackTrace) {
      logger.error(
        '[CredentialVault] Instances payload is not JSON',
        error.runtimeType,
        stackTrace,
      );
      return InstanceLoad.empty;
    }
    if (decoded is! List) {
      logger.error(
        '[CredentialVault] Instances payload is not a list',
        decoded.runtimeType,
      );
      return InstanceLoad.empty;
    }

    final instances = <Instance>[];
    var migrated = false;
    for (final item in decoded) {
      if (item is! Map) {
        logger.error(
          '[CredentialVault] Skipping malformed instance',
          item.runtimeType,
        );
        continue;
      }
      final original = Map<String, dynamic>.from(item);
      try {
        final opened = await _openInstance(original);
        if (opened.migrated) migrated = true;
        instances.add(opened.instance);
      } catch (error, stackTrace) {
        logger.error(
          '[CredentialVault] Skipping malformed instance',
          error.runtimeType,
          stackTrace,
        );
      }
    }

    if (!migrated || !_store.supportsKeys) {
      return InstanceLoad(instances: instances);
    }
    final encrypted = await encode(instances);
    if (encrypted == raw) {
      return InstanceLoad(instances: instances);
    }
    return InstanceLoad(
      instances: instances,
      migratedPayload: encrypted,
      originalPayload: raw,
    );
  }

  /// Encodes [instances], keeping ciphertext that this device cannot read.
  Future<String> encode(List<Instance> instances) async {
    final encoded = <Map<String, dynamic>>[];
    for (final instance in instances) {
      final map = instance.toJson();
      final sealed = instance.credentialsUnreadable
          ? _sealed[instance.id]
          : null;
      if (instance.credentialsUnreadable) {
        if (sealed == null) {
          throw const VaultKeyUnavailable();
        }
        map['apiKey'] = sealed['apiKey'];
        map['ownedApiKey'] = sealed['ownedApiKey'];
        map['headers'] = sealed['headers'];
        map['userSession'] = sealed['userSession'];
      } else {
        _sealed.remove(instance.id);
        await _protectMap(map);
      }
      encoded.add(map);
    }
    return jsonEncode(encoded);
  }

  /// Replaces plaintext [original] with [encrypted] only after both writes
  /// read back successfully.
  ///
  /// Returns false without discarding [original] when the replacement cannot
  /// be verified. The side key is removed either way once the main value is
  /// confirmed.
  Future<bool> commit({
    required String original,
    required String encrypted,
    required Future<bool> Function(String key, String value) write,
    required String? Function(String key) read,
    required Future<void> Function(String key) remove,
    String instancesKey = 'instances',
  }) async {
    if (!await _matches(original, encrypted)) {
      logger.warning(
        '[CredentialVault] Refusing to replace plaintext secrets; '
        'the ciphertext did not round-trip',
      );
      return false;
    }
    if (!await write(instancesMigrationKey, encrypted) ||
        read(instancesMigrationKey) != encrypted) {
      await remove(instancesMigrationKey);
      logger.warning(
        '[CredentialVault] Migration snapshot was not stored; '
        'plaintext secrets were kept',
      );
      return false;
    }
    if (!await write(instancesKey, encrypted) ||
        read(instancesKey) != encrypted) {
      await write(instancesKey, original);
      await remove(instancesMigrationKey);
      logger.warning(
        '[CredentialVault] Replacing plaintext secrets failed; '
        'the previous value was restored',
      );
      return false;
    }
    await remove(instancesMigrationKey);
    return true;
  }

  /// Returns [stored] with secrets in the clear for a portable backup.
  ///
  /// Values that are not [credentialCipherPrefix] are unchanged, so an older
  /// plaintext backup stays valid. Ciphertext is decrypted when the key is
  /// present and left untouched when it is not.
  Future<String> exportPlaintext(String stored) async {
    if (!stored.contains(credentialCipherPrefix)) return stored;
    final Object? decoded;
    try {
      decoded = jsonDecode(stored);
    } catch (_) {
      return stored;
    }
    if (decoded is! List) return stored;
    final exported = <Object?>[];
    for (final item in decoded) {
      if (item is! Map) {
        exported.add(item);
        continue;
      }
      final map = Map<String, dynamic>.from(item);
      await _exportMap(map);
      exported.add(map);
    }
    return jsonEncode(exported);
  }

  Future<({Instance instance, bool migrated})> _openInstance(
    Map<String, dynamic> original,
  ) async {
    final working = jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
    var migrated = false;
    var unreadable = false;

    Future<void> openString(
      void Function(String value) assign,
      Object? value,
    ) async {
      if (value is! String || value.isEmpty) return;
      if (!value.startsWith(credentialCipherPrefix)) {
        if (_store.supportsKeys) migrated = true;
        return;
      }
      final clear = await _unprotect(value);
      if (clear == null) {
        unreadable = true;
        assign('');
      } else {
        assign(clear);
      }
    }

    await openString((value) => working['apiKey'] = value, working['apiKey']);
    await openString(
      (value) => working['ownedApiKey'] = value,
      working['ownedApiKey'],
    );

    final headers = working['headers'];
    if (headers is List) {
      for (final header in headers) {
        if (header is! Map) continue;
        final headerMap = Map<String, dynamic>.from(header);
        await openString(
          (value) => headerMap['value'] = value,
          headerMap['value'],
        );
        final index = headers.indexOf(header);
        headers[index] = headerMap;
      }
    }

    final session = working['userSession'];
    if (session is Map) {
      final sessionMap = Map<String, dynamic>.from(session);
      await openString(
        (value) => sessionMap['accessToken'] = value,
        sessionMap['accessToken'],
      );
      working['userSession'] = sessionMap;
    }

    final instance = Instance.fromJson(
      working,
    ).copyWith(credentialsUnreadable: unreadable);
    if (unreadable) {
      _sealed[instance.id] =
          jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
    } else {
      _sealed.remove(instance.id);
    }
    return (instance: instance, migrated: migrated && !unreadable);
  }

  Future<void> _protectMap(Map<String, dynamic> map) async {
    Future<String?> protect(Object? value) async {
      if (value is! String || value.isEmpty) return value as String?;
      if (value.startsWith(credentialCipherPrefix)) return value;
      return _protect(value);
    }

    map['apiKey'] = await protect(map['apiKey']);
    if (map['ownedApiKey'] != null) {
      map['ownedApiKey'] = await protect(map['ownedApiKey']);
    }
    final headers = map['headers'];
    if (headers is List) {
      for (final header in headers) {
        if (header is Map) {
          header['value'] = await protect(header['value']);
        }
      }
    }
    final session = map['userSession'];
    if (session is Map && session['accessToken'] != null) {
      session['accessToken'] = await protect(session['accessToken']);
    }
  }

  Future<void> _exportMap(Map<String, dynamic> map) async {
    Future<String?> clear(Object? value) async {
      if (value is! String || !value.startsWith(credentialCipherPrefix)) {
        return value as String?;
      }
      return await _unprotect(value) ?? value;
    }

    map['apiKey'] = await clear(map['apiKey']);
    if (map['ownedApiKey'] != null) {
      map['ownedApiKey'] = await clear(map['ownedApiKey']);
    }
    final headers = map['headers'];
    if (headers is List) {
      for (final header in headers) {
        if (header is Map) header['value'] = await clear(header['value']);
      }
    }
    final session = map['userSession'];
    if (session is Map) {
      session['accessToken'] = await clear(session['accessToken']);
    }
  }

  Future<bool> _matches(String original, String encrypted) async {
    final Object? left = jsonDecode(original);
    final Object? right = jsonDecode(encrypted);
    if (left is! List || right is! List || left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      final before = left[index];
      final after = right[index];
      if (before is! Map || after is! Map) return false;
      if (!await _secretsMatch(
        Map<String, dynamic>.from(before),
        Map<String, dynamic>.from(after),
      )) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _secretsMatch(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
  ) async {
    Future<bool> same(Object? plain, Object? stored) async {
      if (plain is! String) return stored == null || stored == '';
      if (plain.isEmpty) return stored == null || stored == '';
      if (plain.startsWith(credentialCipherPrefix)) return stored == plain;
      if (stored is! String) return false;
      return await _unprotect(stored) == plain;
    }

    if (!await same(before['apiKey'], after['apiKey'])) return false;
    if (!await same(before['ownedApiKey'], after['ownedApiKey'])) return false;

    final beforeHeaders = before['headers'];
    final afterHeaders = after['headers'];
    if (beforeHeaders is List && afterHeaders is List) {
      if (beforeHeaders.length != afterHeaders.length) return false;
      for (var index = 0; index < beforeHeaders.length; index++) {
        final left = beforeHeaders[index];
        final right = afterHeaders[index];
        if (left is! Map || right is! Map) return false;
        if (!await same(left['value'], right['value'])) return false;
      }
    }

    final beforeSession = before['userSession'];
    final afterSession = after['userSession'];
    if (beforeSession is Map || afterSession is Map) {
      if (beforeSession is! Map || afterSession is! Map) return false;
      if (!await same(
        beforeSession['accessToken'],
        afterSession['accessToken'],
      )) {
        return false;
      }
    }
    return true;
  }

  Future<SecretKey?> _existingKey() async {
    if (_readUnavailable) throw const VaultKeyUnavailable();
    if (_keyLoaded) return _key;
    if (!_store.supportsKeys) {
      _keyLoaded = true;
      return null;
    }
    final Uint8List? bytes;
    try {
      bytes = await _store.read();
    } catch (error) {
      _key = null;
      _keyLoaded = false;
      _readUnavailable = true;
      if (error is VaultKeyUnavailable) rethrow;
      logger.warning(
        '[CredentialVault] Vault key could not be read (${error.runtimeType})',
      );
      throw const VaultKeyUnavailable();
    }
    _keyLoaded = true;
    if (bytes == null || bytes.length != 32) return null;
    _key = SecretKey(bytes);
    return _key;
  }

  Future<SecretKey?> _keyForWrite() async {
    if (_readUnavailable) throw const VaultKeyUnavailable();
    final existing = await _existingKey();
    if (existing != null || !_store.supportsKeys) return existing;
    final created = await _algorithm.newSecretKey();
    final bytes = Uint8List.fromList(await created.extractBytes());
    Uint8List? stored;
    try {
      await _store.write(bytes);
      stored = await _store.read();
    } catch (error) {
      _key = null;
      _keyLoaded = false;
      if (error is VaultKeyUnavailable) rethrow;
      logger.warning(
        '[CredentialVault] Vault key was not stored (${error.runtimeType})',
      );
      throw const VaultKeyUnavailable();
    }
    if (stored == null || stored.length != 32 || !_sameBytes(stored, bytes)) {
      _key = null;
      _keyLoaded = false;
      throw const VaultKeyUnavailable();
    }
    _key = SecretKey(stored);
    _keyLoaded = true;
    return _key;
  }

  Future<String> _protect(String plaintext) async {
    final key = await _keyForWrite();
    if (key == null) return plaintext;
    final box = await _algorithm.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
    );
    return '$credentialCipherPrefix${base64Encode(box.concatenation())}';
  }

  Future<String?> _unprotect(String stored) async {
    if (!stored.startsWith(credentialCipherPrefix)) return stored;
    final SecretKey? key;
    try {
      key = await _existingKey();
    } on VaultKeyUnavailable {
      return null;
    }
    if (key == null) return null;
    try {
      final bytes = base64Decode(
        stored.substring(credentialCipherPrefix.length),
      );
      final box = SecretBox.fromConcatenation(
        bytes,
        nonceLength: _algorithm.nonceLength,
        macLength: 16,
      );
      final clear = await _algorithm.decrypt(box, secretKey: key);
      return utf8.decode(clear);
    } catch (error) {
      logger.warning(
        '[CredentialVault] Ciphertext could not be read (${error.runtimeType})',
      );
      return null;
    }
  }
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
