import 'dart:async';
import 'dart:io';

/// Whether Traefik answers on its LAN [address] (`host` or `host:port`).
///
/// With a [tlsHost] the check also requires a valid TLS certificate for that
/// name: a private address such as 192.168.1.10 may exist on other networks
/// too, but only Nexus's Traefik holds a certificate for its own services.
/// Without one, a TCP connection is enough.
///
/// Nothing is sent besides the TLS handshake, and the connection is closed
/// right away. Never throws.
Future<bool> traefikAnswers(
  String address, {
  required int defaultPort,
  String? tlsHost,
  Duration timeout = const Duration(seconds: 2),
  SecurityContext? context,
}) async {
  final target = Uri.tryParse('http://${address.trim()}');
  if (target == null || target.host.isEmpty) return false;
  final port = target.hasPort ? target.port : defaultPort;
  Socket? socket;
  try {
    socket = await Socket.connect(target.host, port, timeout: timeout);
    if (tlsHost != null) {
      final secure = await SecureSocket.secure(
        socket,
        host: tlsHost,
        context: context,
      ).timeout(timeout);
      socket = secure;
    }
    return true;
  } on Object {
    return false;
  } finally {
    socket?.destroy();
  }
}
