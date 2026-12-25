import '../core/utils/sensitive_data_redactor.dart';
import 'agent_action_catalog.dart';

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
///
/// External text is always fully redacted. Catalog action names are restored
/// only when they are supplied separately as a trusted identifier.
String redactErrorMessage(Object error) {
  final raw = error.toString();
  final redacted = SensitiveDataRedactor.redact(raw);
  return sanitizeAgentText(redacted);
}

/// Whether [actionName] is a published agent catalog identifier.
bool isCatalogActionName(String actionName) {
  for (final action in agentActionCatalog) {
    if (action['name'] == actionName) return true;
  }
  return false;
}

/// Redacts [message] and, when [details] carries a catalog `action`, appends
/// that trusted identifier after redaction.
String redactAgentErrorMessage(
  String message, {
  Map<String, dynamic>? details,
}) {
  final action = details?['action'];
  final trustedAction = action is String && isCatalogActionName(action)
      ? action
      : null;
  var base = message;
  if (trustedAction != null) {
    final dottedSuffix = ' for action "$trustedAction".';
    final bareSuffix = ' for action "$trustedAction"';
    if (base.endsWith(dottedSuffix)) {
      base = base.substring(0, base.length - dottedSuffix.length);
    } else if (base.endsWith(bareSuffix)) {
      base = base.substring(0, base.length - bareSuffix.length);
    }
  }
  final redacted = redactErrorMessage(base);
  if (trustedAction == null) return redacted;
  if (redacted.endsWith('.')) {
    return '$redacted for action "$trustedAction".';
  }
  return '$redacted for action "$trustedAction"';
}
