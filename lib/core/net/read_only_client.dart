import 'package:http/http.dart' as http;

import 'redact.dart';

/// Thrown when code tries to send a request that could change infrastructure.
class ReadOnlyViolation implements Exception {
  ReadOnlyViolation(this.method, this.url);
  final String method;
  final Uri url;

  @override
  String toString() =>
      'ReadOnlyViolation: $method ${redactUri(url)} is not allowed. '
      'Nexus Pulse is read-only unless an operation is explicitly authorized.';
}

/// A request that is allowed despite not being GET/HEAD, such as a login call
/// that only establishes a session.
class AllowedWrite {
  const AllowedWrite(this.method, this.pathPattern, this.reason);
  final String method;
  final RegExp pathPattern;

  /// Why this call is safe. Required so every exception is documented.
  final String reason;

  bool matches(http.BaseRequest r) =>
      r.method.toUpperCase() == method.toUpperCase() &&
      pathPattern.hasMatch(r.url.path);
}

/// HTTP client that refuses everything except GET and HEAD, plus an explicit
/// allowlist. This enforces the "never modify infrastructure" rule in code
/// rather than by convention.
class ReadOnlyClient extends http.BaseClient {
  ReadOnlyClient(this._inner, {this.allowedWrites = const []});

  final http.Client _inner;
  final List<AllowedWrite> allowedWrites;

  static const _safeMethods = {'GET', 'HEAD'};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final method = request.method.toUpperCase();
    if (!_safeMethods.contains(method) &&
        !allowedWrites.any((a) => a.matches(request))) {
      throw ReadOnlyViolation(method, request.url);
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
