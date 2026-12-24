import '../core/utils/sensitive_data_redactor.dart';

/// Matches any URI with a `scheme://...` authority/path/query/fragment.
final RegExp _schemeUriPattern = RegExp(
  r'([a-zA-Z][a-zA-Z0-9+.-]*)://[^\s<>"\x27\)\]]+',
);

/// Matches `magnet:...` links (case-insensitive).
final RegExp _magnetUriPattern = RegExp(
  r'magnet:[^\s<>"\x27\)\]]+',
  caseSensitive: false,
);

/// Sanitizes text exposed by the read-only semantics snapshot on allowlisted
/// routes.
///
/// Unlike [SensitiveDataRedactor.redact], this intentionally keeps release
/// names intact (e.g. `Dune.2021.1080p.BluRay.x264`) while stripping:
/// - any `magnet:...` link completely;
/// - any `scheme://...` URI down to `scheme://[redacted]` (removing host,
///   userinfo, path passkeys, query parameters, and fragments).
String sanitizeAgentText(String input) {
  if (input.isEmpty) return input;
  var result = input.replaceAll(_magnetUriPattern, '[redacted]');
  result = result.replaceAllMapped(
    _schemeUriPattern,
    (match) => '${match.group(1)}://[redacted]',
  );
  return result;
}

/// Removes userinfo (`user:pass@`), query parameters, and fragments from [url]
/// for safe DTO serialization.
String redactUrlUserInfo(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
    return sanitizeAgentText(trimmed);
  }
  final clean = Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
  );
  return clean.toString();
}

/// Redacts an error message or log entry using both [SensitiveDataRedactor]
/// and [sanitizeAgentText] so neither credentials, hosts, tokens, passkeys,
/// nor magnet URIs leak into agent error responses or `recentErrors`.
String redactErrorMessage(Object error) {
  final raw = error.toString();
  final redacted = SensitiveDataRedactor.redact(raw);
  return sanitizeAgentText(redacted);
}
