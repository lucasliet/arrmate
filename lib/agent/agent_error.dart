import 'agent_redaction.dart';

/// Standard machine-readable error codes returned by the agent API.
class AgentErrorCode {
  AgentErrorCode._();

  static const String unauthorized = 'unauthorized';
  static const String upstreamUnauthorized = 'upstreamUnauthorized';
  static const String forbidden = 'forbidden';
  static const String forbiddenHost = 'forbiddenHost';
  static const String forbiddenOrigin = 'forbiddenOrigin';
  static const String unsupportedMediaType = 'unsupportedMediaType';
  static const String payloadTooLarge = 'payloadTooLarge';
  static const String invalidParams = 'invalidParams';
  static const String notFound = 'notFound';
  static const String methodNotAllowed = 'methodNotAllowed';
  static const String subtabUnavailable = 'subtabUnavailable';
  static const String confirmTokenExpired = 'confirmTokenExpired';
  static const String confirmTokenMismatch = 'confirmTokenMismatch';
  static const String vaultUnavailable = 'vaultUnavailable';
  static const String timeout = 'timeout';
  static const String noInstance = 'noInstance';
  static const String forbiddenRoute = 'forbiddenRoute';
  static const String actionFailed = 'actionFailed';
  static const String internalError = 'internalError';
}

/// Typed error serialized by the agent HTTP server as
/// `{code, message, retryable, details}`.
class AgentError implements Exception {
  final int statusCode;
  final String code;
  final String message;
  final bool retryable;
  final Map<String, dynamic>? details;

  const AgentError({
    required this.statusCode,
    required this.code,
    required this.message,
    this.retryable = false,
    this.details,
  });

  factory AgentError.unauthorized([
    String message = 'Authentication required.',
    Map<String, dynamic>? details,
  ]) {
    return AgentError(
      statusCode: 401,
      code: AgentErrorCode.unauthorized,
      message: redactErrorMessage(message),
      retryable: false,
      details: details,
    );
  }

  /// Error returned when an external service configured in the app
  /// (Radarr, Sonarr, qBittorrent, or Jellyfin) rejects its configured
  /// credentials.
  ///
  /// Uses HTTP 502 and code [AgentErrorCode.upstreamUnauthorized] so callers
  /// cannot confuse an upstream credential refusal with an invalid agent
  /// bearer token ([AgentError.unauthorized], HTTP 401).
  factory AgentError.upstreamUnauthorized([
    String message = 'Upstream service rejected the configured credentials.',
    Map<String, dynamic>? details,
  ]) {
    return AgentError(
      statusCode: 502,
      code: AgentErrorCode.upstreamUnauthorized,
      message: redactErrorMessage(message),
      retryable: false,
      details: details,
    );
  }

  factory AgentError.invalidParams(
    String message, {
    Map<String, dynamic>? details,
  }) {
    return AgentError(
      statusCode: 400,
      code: AgentErrorCode.invalidParams,
      message: redactAgentErrorMessage(message, details: details),
      retryable: false,
      details: details,
    );
  }

  factory AgentError.notFound(String message, {Map<String, dynamic>? details}) {
    return AgentError(
      statusCode: 404,
      code: AgentErrorCode.notFound,
      message: redactAgentErrorMessage(message, details: details),
      retryable: false,
      details: details,
    );
  }

  factory AgentError.subtabUnavailable(
    String subtab, {
    required List<String> availableSubtabs,
  }) {
    return AgentError(
      statusCode: 409,
      code: AgentErrorCode.subtabUnavailable,
      message: 'Activity subtab "$subtab" is not available right now.',
      retryable: false,
      details: {'subtab': subtab, 'availableSubtabs': availableSubtabs},
    );
  }

  factory AgentError.confirmTokenExpired([
    String message = 'Confirmation token has expired.',
  ]) {
    return AgentError(
      statusCode: 409,
      code: AgentErrorCode.confirmTokenExpired,
      message: message,
      retryable: true,
    );
  }

  factory AgentError.confirmTokenMismatch(
    String message, {
    Map<String, dynamic>? details,
  }) {
    return AgentError(
      statusCode: 409,
      code: AgentErrorCode.confirmTokenMismatch,
      message: redactErrorMessage(message),
      retryable: false,
      details: details,
    );
  }

  factory AgentError.vaultUnavailable([
    String message = 'Credential vault is unavailable.',
  ]) {
    return AgentError(
      statusCode: 503,
      code: AgentErrorCode.vaultUnavailable,
      message: message,
      retryable: true,
    );
  }

  factory AgentError.timeout(String message, {Map<String, dynamic>? details}) {
    return AgentError(
      statusCode: 504,
      code: AgentErrorCode.timeout,
      message: redactErrorMessage(message),
      retryable: true,
      details: details,
    );
  }

  factory AgentError.noInstance(String typeName) {
    return AgentError(
      statusCode: 409,
      code: AgentErrorCode.noInstance,
      message: 'No configured $typeName instance is available.',
      retryable: false,
      details: {'instanceType': typeName},
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'message': redactAgentErrorMessage(message, details: details),
      'retryable': retryable,
      'details': details,
    };
  }

  @override
  String toString() => 'AgentError($statusCode, $code): $message';
}
