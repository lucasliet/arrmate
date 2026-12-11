import 'dart:io';

/// Whether a Linux session bus is reachable without asking the bus itself.
///
/// Other platforms do not use the session bus for file dialogs.
bool platformHasSessionBus() {
  if (!Platform.isLinux) return true;
  final bus = Platform.environment['DBUS_SESSION_BUS_ADDRESS'];
  return bus != null && bus.isNotEmpty;
}
