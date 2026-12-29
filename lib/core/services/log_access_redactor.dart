import 'dart:convert';

import '../utils/sensitive_data_redactor.dart';

/// Masks secrets in log text before it leaves the device through the log
/// access server.
///
/// Servers write their own logs, so on top of [SensitiveDataRedactor] this
/// removes the exact credentials and hosts configured in the app and the secret
/// shapes common in Radarr and Sonarr logs: JSON and XML fields, tracker
/// passkeys, webhook tokens and magnet trackers. Release names, which look like
/// hosts, are kept.
class LogAccessRedactor {
  /// Creates a redactor that also hides every value in [knownSecrets] and
  /// every domain in [knownHosts].
  LogAccessRedactor(
    Iterable<String> knownSecrets, {
    Iterable<String> knownHosts = const [],
  }) : _knownHosts = [
         for (final host in knownHosts)
           if (host.contains('.')) host,
       ],
       _knownSecrets = {
         for (final secret in knownSecrets.expand(_withDecodedPassword))
           if (secret.length >= _minimumSecretLength) ...[
             secret,
             Uri.encodeComponent(secret),
           ],
       }.toList()..sort((a, b) => b.length.compareTo(a.length));

  static const _mask = '***MASKED***';
  static const _minimumSecretLength = 6;
  static const _minimumOpaqueLength = 20;

  static const _secretName =
      r'(?:[\w-]*(?:api[-_]?key|token|password|passwd|passkey|rsskey|authkey'
      r'|secret|cookie|authorization)|auth|sid)';

  static final _basicCredentials = RegExp(
    r'^basic\s+(\S+)$',
    caseSensitive: false,
  );

  static final _quotedField = RegExp(
    '(\\\\?["\']$_secretName\\\\?["\']\\s*[:=]\\s*\\\\?["\'])[^"\'\\\\]+',
    caseSensitive: false,
  );

  static final _xmlField = RegExp(
    '(<$_secretName>)[^<]+',
    caseSensitive: false,
  );

  static final _quotedValue = RegExp(
    '(\\b$_secretName\\s+(?:is\\s+)?["\'])[^"\']+',
    caseSensitive: false,
  );

  static final _userInfo = RegExp(
    r'''([a-z][a-z0-9+.-]*://)[^\s/@"']+@''',
    caseSensitive: false,
  );

  static final _magnet = RegExp(
    r'''magnet:\?[^\s"'<>]+''',
    caseSensitive: false,
  );

  static final _infoHash = RegExp(
    r'xt=urn:btih:[0-9a-z]+',
    caseSensitive: false,
  );

  static final _url = RegExp(
    r'''[a-z][a-z0-9+.-]*://[^\s"'<>]+''',
    caseSensitive: false,
  );

  static final _urlSegment = RegExp(r'[\w-]+');

  static final _hexKey = RegExp(
    r'(?<=^|[^0-9a-z]|%[0-9a-f]{2})(?:[0-9a-f]{32}){1,2}(?![0-9a-z])',
    caseSensitive: false,
  );

  static final _signedToken = RegExp(r'\beyJ[\w-]+\.[\w-]+\.[\w-]+');

  static final _botToken = RegExp(r'\d{6,}:[\w-]{30,}');

  static final _hostWithPort = RegExp(
    r'\b(?:[a-z0-9-]+\.)+(?!cs:|dart:)[a-z][a-z0-9-]*(?=:\d{2,5}\b)',
    caseSensitive: false,
  );

  static final _digit = RegExp('[0-9]');
  static final _lowerCase = RegExp('[a-z]');
  static final _upperCase = RegExp('[A-Z]');
  static final _separator = RegExp('[_-]');

  final List<String> _knownHosts;
  final List<String> _knownSecrets;

  /// Returns [input] with every known or recognizable secret masked.
  String redact(String input) {
    final withoutSecrets = maskKnownSecrets(input)
        .replaceAllMapped(_magnet, _maskMagnet)
        .replaceAllMapped(_quotedField, _maskValue)
        .replaceAllMapped(_xmlField, _maskValue)
        .replaceAllMapped(_quotedValue, _maskValue)
        .replaceAllMapped(_userInfo, (match) => '${match.group(1)}$_mask@')
        .replaceAll(_signedToken, _mask)
        .replaceAll(_botToken, _mask)
        .replaceAll(_hexKey, _mask)
        .replaceAllMapped(_url, _maskUrl);
    final redacted = SensitiveDataRedactor.redact(
      withoutSecrets,
      maskBareHosts: false,
    );
    return _knownHosts
        .fold(redacted, (text, host) => text.replaceAll(host, '[host]'))
        .replaceAll(_hostWithPort, '[host]');
  }

  /// Masks only the configured credentials, keeping the rest of [input].
  ///
  /// Meant for names chosen by the user, where masking service names such as
  /// Radarr would make the sources indistinguishable.
  String maskKnownSecrets(String input) => _knownSecrets.fold(
    input,
    (text, secret) => text.replaceAll(secret, _mask),
  );

  /// Adds the password carried by a Basic `Authorization` [secret], which a
  /// server may log in clear text.
  static Iterable<String> _withDecodedPassword(String secret) {
    final encoded = _basicCredentials.firstMatch(secret)?.group(1);
    if (encoded == null) return [secret];
    try {
      final credentials = utf8.decode(base64.decode(encoded));
      return [
        secret,
        encoded,
        credentials.substring(credentials.indexOf(':') + 1),
      ];
    } on FormatException {
      return [secret, encoded];
    }
  }

  static String _maskValue(Match match) => '${match.group(1)}$_mask';

  static String _maskMagnet(Match match) {
    final hash = _infoHash.stringMatch(match.group(0)!);
    return hash == null ? 'magnet:?$_mask' : 'magnet:?$hash&$_mask';
  }

  static String _maskUrl(Match match) => match
      .group(0)!
      .replaceAllMapped(
        _urlSegment,
        (segment) => _isOpaque(segment.group(0)!) ? _mask : segment.group(0)!,
      );

  static bool _isOpaque(String value) {
    if (value.length < _minimumOpaqueLength) return false;
    if (!value.contains(_digit)) return false;
    final hasLowerCase = value.contains(_lowerCase);
    final hasUpperCase = value.contains(_upperCase);
    if (!hasLowerCase && !hasUpperCase) return false;
    return !value.contains(_separator) || (hasLowerCase && hasUpperCase);
  }
}
