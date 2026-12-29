import 'log_access_reader.dart';
import 'log_access_server_stub.dart'
    if (dart.library.io) 'log_access_server_io.dart';

/// Temporary MCP server that lets a debugging agent on the local network read
/// and search the logs.
abstract interface class LogAccessServer {
  /// Creates the implementation available on the current platform.
  factory LogAccessServer(LogAccessReader reader) = PlatformLogAccessServer;

  /// Address clients connect to, or `null` while the server is closed.
  Uri? get endpoint;

  /// Opens the server on the local network address of this device.
  ///
  /// Requests must carry [token] and are refused from [expiresAt] on. Throws a
  /// [NoLocalNetworkException] when the device is on no local network.
  Future<Uri> open({required String token, required DateTime expiresAt});

  /// Whether this device still holds the address of the [endpoint].
  Future<bool> hasNetworkAddress();

  /// Opens the server again on the same [endpoint] when the system closed its
  /// socket, as iOS does with suspended apps.
  Future<void> restoreIfUnreachable();

  /// Closes the server and every open connection.
  Future<void> close();
}

/// Reports that the device has no Wi-Fi or Ethernet address to listen on.
class NoLocalNetworkException implements Exception {
  /// Creates the exception.
  const NoLocalNetworkException();

  @override
  String toString() => 'No local network address available';
}
