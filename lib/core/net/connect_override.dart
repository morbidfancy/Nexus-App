import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// An HTTP client that opens every connection to [connectTo] (`host` or
/// `host:port`) instead of the address the URL's host resolves to.
///
/// The URL's host is still used for TLS (SNI and certificate verification)
/// and the HTTP `Host` header, so Traefik routes the request and the
/// certificate is checked exactly as for the normal route. This reaches
/// services through Traefik's Tailscale or LAN address when their domain
/// resolves somewhere unreachable, for example through a VPN app's DNS.
///
/// Callers must wrap the result in a ReadOnlyClient.
http.Client clientConnectingTo(String connectTo, {SecurityContext? context}) {
  final target = Uri.parse('http://${connectTo.trim()}');
  final client = HttpClient(context: context)
    // The connection always goes straight to [connectTo]; an HTTP proxy
    // from the environment would otherwise add its own tunnel and TLS.
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(seconds: 8)
    ..connectionFactory = (uri, proxyHost, proxyPort) async {
      final port = target.hasPort ? target.port : uri.port;
      final task = await Socket.startConnect(target.host, port);
      if (uri.scheme != 'https') return task;
      return ConnectionTask.fromSocket(
        task.socket.then(
          (socket) =>
              SecureSocket.secure(socket, host: uri.host, context: context),
        ),
        task.cancel,
      );
    };
  return IOClient(client);
}
