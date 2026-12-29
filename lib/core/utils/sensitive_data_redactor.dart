/// Utilities for redacting sensitive data (hosts, IP addresses, tokens) from
/// user-facing and diagnostic strings so instances and credentials never leak
/// into shared reports or logs.
class SensitiveDataRedactor {
  SensitiveDataRedactor._();

  /// HTTP or HTTPS URL, including optional user info, IPv6 authorities, paths,
  /// queries, and fragments.
  static final _url = RegExp(r'https?://[^\s<>"()]+', caseSensitive: false);

  /// IPv4 address pattern, e.g. `192.168.1.10`.
  static final _ipv4 = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b');

  /// Potential IPv6 value. Candidates are validated as URI hosts before being
  /// redacted so timestamps and other colon-separated text remain.
  static final _ipv6Candidate = RegExp(
    r'(^|[^0-9a-fA-F:])'
    r'(\[?(?:[0-9a-fA-F]{0,4}:){2,}[0-9a-fA-F]{0,4}\]?)'
    r'(?=$|[^0-9a-fA-F:])',
  );

  /// Bare fully qualified hostname, including local and internal domains.
  static final _bareDomain = RegExp(
    r'\b(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+'
    r'[a-z][a-z0-9-]{1,62}\b',
    caseSensitive: false,
  );

  /// Single-label hostname following common network-error context.
  static final _hostInMessage = RegExp(
    r'''(\b(?:host(?:name)?\s+lookup\s*[:=]?\s*|'''
    r'''host(?:name)?\s*[:=]\s*|host(?:name)?\s+(?!lookup\b)|'''
    r'''endpoint\s*[:=]\s*|connect(?:ing)?\s+to\s+|'''
    r'''connection\s+(?:refused|failed)\s+(?:to|for)\s+|'''
    r'''reaching\s+)['"]?)([a-zA-Z0-9][a-zA-Z0-9.-]*)'''
    r'''(?=['"]?(?::\d{1,5})?(?:\b|$))''',
    caseSensitive: false,
  );

  /// Common self-hosted service names and localhost when they appear bare.
  static final _knownBareHost = RegExp(
    r'\b(localhost|radarr|sonarr|qbittorrent|lidarr|readarr|whisparr|prowlarr)'
    r'(?:[.\-][a-zA-Z0-9.\-]+)?\b',
    caseSensitive: false,
  );

  /// OAuth and session secrets written as JSON or form fields.
  static final _namedSecret = RegExp(
    r'''["']?(?:refresh_token|access_token|id_token|client_secret)["']?'''
    r'''\s*[:=]\s*["']?([^"',\s}&]+)''',
    caseSensitive: false,
  );

  /// Credential assignments, authentication headers, and bearer/basic values.
  static final _token = RegExp(
    r'\b(?:bearer|basic)\s+\S+|'
    r'\b(?:authorization|x-api-key|api[-_]?key|apikey|token|password|'
    r'passkey|secret|cookie|set-cookie|sid|auth)'
    r'\s*[:=]\s*(?:(?:bearer|basic)\s+)?'
    r'(?!\*\*\*MASKED\*\*\*)(?!\[token\])[^&,\s}\]]+',
    caseSensitive: false,
  );

  /// Whether [input] looks like an HTML document rather than an error message.
  static bool looksLikeHtml(String input) {
    final trimmed = input.trimLeft().toLowerCase();
    return trimmed.startsWith('<!doctype html') ||
        trimmed.startsWith('<html') ||
        trimmed.contains('<head') ||
        trimmed.contains('<body');
  }

  /// Returns [input] with every detected sensitive value replaced by a mask.
  ///
  /// With [maskBareHosts] off, only hosts inside URLs and IP addresses are
  /// masked: outside them, hosts look like release names and service names.
  static String redact(String input, {bool maskBareHosts = true}) {
    if (looksLikeHtml(input)) return '[html]';
    var result = input;
    result = result.replaceAllMapped(
      _url,
      (match) => _redactUrl(match.group(0)!),
    );
    result = result.replaceAll(_ipv4, '[ip]');
    result = result.replaceAllMapped(_ipv6Candidate, _redactIpv6Candidate);
    if (maskBareHosts) result = _redactBareHosts(result);
    result = result.replaceAll(_namedSecret, '[token]');
    result = result.replaceAll(_token, '[token]');
    return result;
  }

  static String _redactBareHosts(String input) => input
      .replaceAllMapped(_bareDomain, (match) {
        final value = match.group(0)!;
        return _isHostname(value) ? '[host]' : value;
      })
      .replaceAllMapped(_hostInMessage, (match) {
        final host = match.group(2) ?? '';
        if (!_isSingleLabelHost(host)) return match.group(0)!;
        return '${match.group(1)}[host]';
      })
      .replaceAll(_knownBareHost, '[host]');

  /// Returns [input] when it is non-null, otherwise `null`. Convenience for
  /// optional message fields.
  static String? redactOptional(String? input) {
    if (input == null) return null;
    return redact(input);
  }

  static final _ntfyTopicPath = RegExp(r'^/([^/]+)/(json|sse|raw|ws)$');

  /// URL whose authority was already replaced with `[host]` or `[ip]`.
  ///
  /// [Uri.tryParse] rejects those authorities, so a second redaction pass
  /// would otherwise collapse the whole URL to `[url]`.
  static final _maskedUrl = RegExp(
    r'^(https?)://(\[(?:host|ip)\])(:\d{1,5})?(/[^?#]*)?(\?[^#]*)?(#.*)?$',
    caseSensitive: false,
  );

  static const _fileExtensions = {
    'ass',
    'avi',
    'iso',
    'jpeg',
    'jpg',
    'json',
    'mkv',
    'mp4',
    'nfo',
    'png',
    'rar',
    'srt',
    'sub',
    'torrent',
    'txt',
    'webp',
    'zip',
  };

  static const _notSingleLabelHosts = {
    'a',
    'an',
    'my',
    'that',
    'the',
    'this',
    'your',
  };

  /// Dotted names that are hostnames, not .NET types or media file names.
  static bool _isHostname(String value) {
    final labels = value.split('.');
    if (labels.isEmpty) return false;
    if (_fileExtensions.contains(labels.last.toLowerCase())) return false;
    for (final label in labels) {
      if (RegExp(r'[a-z][A-Z]').hasMatch(label)) return false;
    }
    return true;
  }

  /// A single word after "connect to" that is a host, not an English article.
  static bool _isSingleLabelHost(String host) {
    if (host.isEmpty) return false;
    if (_notSingleLabelHosts.contains(host.toLowerCase())) return false;
    if (RegExp(r'[a-z][A-Z]').hasMatch(host)) return false;
    return true;
  }

  static String _redactUrl(String value) {
    try {
      final masked = _redactMaskedUrl(value);
      if (masked != null) return masked;

      final uri = Uri.tryParse(value);
      if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
        return '[url]';
      }

      final port = uri.hasPort ? ':${uri.port}' : '';
      final query = uri.hasQuery ? '?[redacted]' : '';
      final fragment = uri.hasFragment ? '#[redacted]' : '';
      final topicPath = _ntfyTopicPath.firstMatch(uri.path);
      final path = topicPath == null
          ? uri.path
          : '/[topic]/${topicPath.group(2)}';
      return '${uri.scheme}://[host]$port$path$query$fragment';
    } on FormatException {
      return '[url]';
    }
  }

  static String? _redactMaskedUrl(String value) {
    final match = _maskedUrl.firstMatch(value);
    if (match == null) return null;
    final path = match.group(4) ?? '';
    final topicPath = _ntfyTopicPath.firstMatch(path);
    final safePath = topicPath == null
        ? path
        : '/[topic]/${topicPath.group(2)}';
    final port = match.group(3) ?? '';
    final query = match.group(5) == null ? '' : '?[redacted]';
    final fragment = match.group(6) == null ? '' : '#[redacted]';
    return '${match.group(1)}://${match.group(2)}$port$safePath$query$fragment';
  }

  static String _redactIpv6Candidate(Match match) {
    final prefix = match.group(1) ?? '';
    final candidate = match.group(2)!;
    final address = candidate.startsWith('[') && candidate.endsWith(']')
        ? candidate.substring(1, candidate.length - 1)
        : candidate;
    if (!_isIpv6Address(address)) {
      return match.group(0)!;
    }
    return '$prefix[ip]';
  }

  static bool _isIpv6Address(String address) {
    try {
      Uri.parse('http://[$address]');
      return true;
    } on FormatException {
      return false;
    }
  }
}
