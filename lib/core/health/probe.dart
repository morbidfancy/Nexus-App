import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../net/read_only_client.dart';
import 'health_result.dart';

/// What a check expects back from an endpoint.
class ProbeSpec {
  const ProbeSpec({
    this.path = '/',
    this.expectJson = false,
    this.versionField,
    this.headers = const {},
  });

  /// Path appended to the endpoint's base URL.
  final String path;

  /// When true, a 2xx JSON body is required for [Verified]. Otherwise any 2xx
  /// answer is only [Reachable].
  final bool expectJson;

  /// Top-level JSON field holding the version, if any.
  final String? versionField;

  /// Extra headers. Never put credentials here for a URL that has not been
  /// confirmed by an unauthenticated check first.
  final Map<String, String> headers;
}

const _maxRedirects = 5;

/// Paths and markers that identify an Authentik login or forward-auth flow.
final _authentikPath = RegExp(
  r'(/outpost\.goauthentik\.io/|/application/o/authorize|/if/flow/)',
);

/// Markers of Authentik's own flow pages (not just a page mentioning it).
final _authentikPage = RegExp(
  r'(ak-flow-executor|goauthentik\.io|<title>[^<]*authentik[^<]*</title>)',
  caseSensitive: false,
);

bool _isAuthentikRedirect(Uri location) =>
    _authentikPath.hasMatch(location.path);

bool _isAuthentikPage(String body) => _authentikPage.hasMatch(body);

/// Checks [base] + [spec.path]. Never throws.
///
/// Redirects are followed manually so a redirect to an SSO login page is
/// reported as [NeedsSignIn] instead of a confusing failure.
Future<HealthResult> probe(
  http.Client client,
  Uri base,
  ProbeSpec spec, {
  Duration timeout = const Duration(seconds: 10),
  DateTime Function() now = DateTime.now,
}) async {
  final readOnly = client is ReadOnlyClient ? client : ReadOnlyClient(client);
  final started = now();
  Duration elapsed() => now().difference(started);

  var url = _join(base, spec.path);
  try {
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers.addAll({'Accept': 'application/json, */*', ...spec.headers});
      final streamed = await readOnly.send(request).timeout(timeout);
      final response = await http.Response.fromStream(streamed)
          .timeout(timeout);
      final status = response.statusCode;

      if (status >= 300 && status < 400) {
        final location = response.headers['location'];
        if (location == null) {
          return Unavailable('HTTP $status without a redirect target');
        }
        final next = url.resolve(location);
        if (_isAuthentikRedirect(next)) {
          return NeedsSignIn(provider: 'Authentik', latency: elapsed());
        }
        url = next;
        continue;
      }

      final contentType = response.headers['content-type'] ?? '';
      final isHtml = contentType.contains('text/html');
      if (isHtml && _isAuthentikPage(response.body)) {
        return NeedsSignIn(provider: 'Authentik', latency: elapsed());
      }
      if (status == 401 || status == 403) {
        return Reachable(
          latency: elapsed(),
          detail: 'Answered HTTP $status: credentials required',
        );
      }
      if (status < 200 || status >= 300) {
        return status >= 500
            ? Unavailable('HTTP $status')
            : Reachable(latency: elapsed(), detail: 'Answered HTTP $status');
      }
      if (!spec.expectJson) {
        return Reachable(latency: elapsed(), detail: 'Answered HTTP $status');
      }
      final Object? body;
      try {
        body = jsonDecode(response.body);
      } on FormatException {
        return Reachable(
          latency: elapsed(),
          detail: 'Answered, but not with the expected API response',
        );
      }
      final version = (spec.versionField != null && body is Map)
          ? body[spec.versionField]?.toString()
          : null;
      return Verified(latency: elapsed(), version: version);
    }
    return const Unavailable('Too many redirects');
  } on ReadOnlyViolation catch (e) {
    return Unavailable(e.toString());
  } on TimeoutException {
    return const Unavailable('Timed out');
  } on HandshakeException {
    return const Unavailable(
      'TLS handshake failed (certificate or HTTPS setup)',
    );
  } on SocketException catch (e) {
    return Unavailable('Cannot connect: ${e.osError?.message ?? e.message}');
  } on http.ClientException catch (e) {
    return Unavailable('Network error: ${e.message}');
  } catch (e) {
    return Unavailable('Unexpected error: ${e.runtimeType}');
  }
}

Uri _join(Uri base, String path) {
  final basePath = base.path.replaceFirst(RegExp(r'/+$'), '');
  final rel = Uri.parse(path.startsWith('/') ? path : '/$path');
  return base.replace(
    path: '$basePath${rel.path}',
    query: rel.hasQuery ? rel.query : null,
  );
}
