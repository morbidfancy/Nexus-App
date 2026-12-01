import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/net_classify.dart';
import '../health/health_result.dart';
import '../health/probe.dart';

class DnsStep {
  const DnsStep({
    required this.host,
    required this.isIp,
    this.addresses = const [],
    this.error,
  });
  final String host;
  final bool isIp;
  final List<InternetAddress> addresses;
  final String? error;

  List<AddressKind> get kinds => [
    for (final a in addresses) classifyAddress(a),
  ];
}

class TcpStep {
  const TcpStep({
    required this.address,
    required this.port,
    required this.ok,
    this.error,
    this.latency,
  });
  final String address;
  final int port;
  final bool ok;
  final String? error;
  final Duration? latency;

  bool get refused => error?.toLowerCase().contains('refused') ?? false;
}

/// Facts about one address, gathered step by step. Read-only: a DNS lookup,
/// a TCP connection that is closed at once, and the usual unauthenticated
/// HTTP check.
class EndpointTrace {
  const EndpointTrace({required this.dns, this.tcp, this.http});
  final DnsStep dns;
  final TcpStep? tcp;
  final HealthResult? http;
}

Future<EndpointTrace> traceEndpoint({
  required Uri uri,
  required String? connectTo,
  required http.Client client,
  required ProbeSpec spec,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final target = connectTo == null ? null : Uri.parse('http://$connectTo');
  final host = target?.host ?? uri.host;
  final port = (target != null && target.hasPort) ? target.port : uri.port;
  final literal = InternetAddress.tryParse(host);

  DnsStep dns;
  if (literal != null) {
    dns = DnsStep(host: host, isIp: true, addresses: [literal]);
  } else {
    try {
      final found = await InternetAddress.lookup(host).timeout(timeout);
      dns = DnsStep(host: host, isIp: false, addresses: found);
    } on TimeoutException {
      dns = DnsStep(host: host, isIp: false, error: 'Lookup timed out');
    } on SocketException catch (e) {
      dns = DnsStep(
        host: host,
        isIp: false,
        error: e.osError?.message ?? e.message,
      );
    }
  }
  if (dns.addresses.isEmpty) return EndpointTrace(dns: dns);

  final address = dns.addresses.first;
  final started = DateTime.now();
  TcpStep tcp;
  try {
    final socket = await Socket.connect(address, port, timeout: timeout);
    socket.destroy();
    tcp = TcpStep(
      address: address.address,
      port: port,
      ok: true,
      latency: DateTime.now().difference(started),
    );
  } on SocketException catch (e) {
    final msg = e.osError?.message ?? e.message;
    tcp = TcpStep(
      address: address.address,
      port: port,
      ok: false,
      error: msg.toLowerCase().contains('timed out') ? 'Timed out' : msg,
    );
  }
  if (!tcp.ok) return EndpointTrace(dns: dns, tcp: tcp);
  final result = await probe(client, uri, spec, timeout: timeout * 2);
  return EndpointTrace(dns: dns, tcp: tcp, http: result);
}

/// The phone's network interfaces that indicate an active VPN.
Future<List<String>> vpnInterfaces() async {
  try {
    final list = await NetworkInterface.list(includeLoopback: false);
    return [
      for (final i in list)
        if (isVpnInterface(i.name)) i.name,
    ];
  } on Object {
    return const [];
  }
}
