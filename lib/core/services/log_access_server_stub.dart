import 'log_access_reader.dart';
import 'log_access_server.dart';

/// Placeholder for platforms that cannot listen on the network.
class PlatformLogAccessServer implements LogAccessServer {
  /// Creates the placeholder.
  PlatformLogAccessServer(LogAccessReader reader);

  @override
  Uri? get endpoint => null;

  @override
  Future<Uri> open({required String token, required DateTime expiresAt}) =>
      throw UnsupportedError('Log access requires a native platform');

  @override
  Future<bool> hasNetworkAddress() async => false;

  @override
  Future<void> restoreIfUnreachable() async {}

  @override
  Future<void> close() async {}
}
