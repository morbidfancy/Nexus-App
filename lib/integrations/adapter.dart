import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/net/read_only_client.dart';

enum Severity { ok, info, warning, error }

/// One line of an integration report, for example "Queue · 3 items".
class StatusItem {
  const StatusItem(this.label, this.value, {this.severity = Severity.info});
  final String label;
  final String value;
  final Severity severity;
}

sealed class IntegrationReport {
  const IntegrationReport();
}

class ReportOk extends IntegrationReport {
  const ReportOk(this.items, {this.version});
  final List<StatusItem> items;
  final String? version;

  int get warnings => items.where((i) => i.severity == Severity.warning).length;
  int get errors => items.where((i) => i.severity == Severity.error).length;
}

enum ReportErrorKind {
  missingCredentials('Credentials needed'),
  unauthorized('Credentials rejected'),
  signInRequired('Behind single sign-on'),
  unreachable('Unreachable'),
  unexpected('Unexpected response'),
  blocked('Not sent');

  const ReportErrorKind(this.label);
  final String label;
}

class ReportError extends IntegrationReport {
  const ReportError(this.kind, this.message);
  final ReportErrorKind kind;
  final String message;
}

class CredentialField {
  const CredentialField(this.name, this.label, {this.secret = true});
  final String name;
  final String label;
  final bool secret;
}

/// Everything an adapter needs for one fetch.
class IntegrationRequest {
  const IntegrationRequest({
    required this.client,
    required this.base,
    required this.secrets,
    this.timeout = const Duration(seconds: 8),
  });

  /// Always a [ReadOnlyClient].
  final http.Client client;
  final Uri base;
  final Map<String, String> secrets;
  final Duration timeout;

  Uri url(String path, [Map<String, String>? query]) {
    final rel = Uri.parse(path);
    return base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}${rel.path}',
      queryParameters: query ?? (rel.hasQuery ? rel.queryParameters : null),
    );
  }
}

/// A non-2xx answer, carried as an exception inside adapters only.
class AdapterHttpError implements Exception {
  AdapterHttpError(this.status, {this.location});
  final int status;
  final String? location;
}

/// A read-only integration with one service kind.
abstract class IntegrationAdapter {
  const IntegrationAdapter();

  /// Credentials the user can enter. Empty when the adapter needs none.
  List<CredentialField> get credentials => const [];

  /// Names of credentials that must be present before fetching.
  Set<String> get requiredCredentials => const {};

  /// Login calls this adapter needs, if any. Every other request is GET.
  List<AllowedWrite> get allowedWrites => const [];

  /// Fetches a report. Implementations may throw [AdapterHttpError],
  /// network exceptions or [FormatException]; [runAdapter] maps them.
  Future<ReportOk> fetch(IntegrationRequest request);
}

/// GETs JSON without following redirects, so credentials never leave the
/// configured address.
Future<Object?> getJson(
  IntegrationRequest r,
  String path, {
  Map<String, String> headers = const {},
  Map<String, String>? query,
}) async {
  final response = await send(r, 'GET', path, headers: headers, query: query);
  return response.body.isEmpty ? null : jsonDecode(response.body);
}

Future<http.Response> send(
  IntegrationRequest r,
  String method,
  String path, {
  Map<String, String> headers = const {},
  Map<String, String>? query,
  String? body,
}) async {
  final request = http.Request(method, r.url(path, query))
    ..followRedirects = false
    ..headers.addAll({'Accept': 'application/json', ...headers});
  if (body != null) {
    request
      ..headers['Content-Type'] = 'application/json'
      ..body = body;
  }
  final response = await http.Response.fromStream(
    await r.client.send(request).timeout(r.timeout),
  ).timeout(r.timeout);
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw AdapterHttpError(
      response.statusCode,
      location: response.headers['location'],
    );
  }
  return response;
}

/// Runs an adapter and maps every failure to a [ReportError]. Never throws.
Future<IntegrationReport> runAdapter(
  IntegrationAdapter adapter,
  IntegrationRequest request,
) async {
  final missing = adapter.requiredCredentials
      .where((n) => (request.secrets[n] ?? '').isEmpty)
      .toList();
  if (missing.isNotEmpty) {
    return ReportError(
      ReportErrorKind.missingCredentials,
      'Enter ${missing.join(', ')} to fetch status',
    );
  }
  try {
    return await adapter.fetch(request);
  } on AdapterHttpError catch (e) {
    if (e.status >= 300 && e.status < 400) {
      final toSso =
          e.location != null &&
          RegExp(
            r'(outpost\.goauthentik\.io|/application/o/authorize|/if/flow/)',
          ).hasMatch(e.location!);
      return ReportError(
        toSso ? ReportErrorKind.signInRequired : ReportErrorKind.unexpected,
        toSso
            ? 'This address is behind Authentik. Add a private endpoint for '
                  'API access.'
            : 'The address redirected (HTTP ${e.status}); credentials were not '
                  'sent onward.',
      );
    }
    if (e.status == 401 || e.status == 403) {
      return const ReportError(
        ReportErrorKind.unauthorized,
        'The service rejected the credentials',
      );
    }
    return ReportError(ReportErrorKind.unexpected, 'HTTP ${e.status}');
  } on ReadOnlyViolation catch (e) {
    return ReportError(ReportErrorKind.blocked, e.toString());
  } on FormatException {
    return const ReportError(
      ReportErrorKind.unexpected,
      'The answer was not the expected API response',
    );
  } on TimeoutException {
    return const ReportError(ReportErrorKind.unreachable, 'Timed out');
  } on HandshakeException {
    return const ReportError(
      ReportErrorKind.unreachable,
      'TLS handshake failed',
    );
  } on SocketException catch (e) {
    return ReportError(
      ReportErrorKind.unreachable,
      'Cannot connect: ${e.osError?.message ?? e.message}',
    );
  } on http.ClientException catch (e) {
    return ReportError(
      ReportErrorKind.unreachable,
      'Network error: ${e.message}',
    );
  } on TypeError {
    return const ReportError(
      ReportErrorKind.unexpected,
      'The answer had an unexpected shape',
    );
  }
}

// Helpers for reading untrusted JSON.
Map<String, Object?> asMap(Object? v) => v is Map
    ? v.cast<String, Object?>()
    : throw const FormatException('object');
List<Object?> asList(Object? v) =>
    v is List ? v : throw const FormatException('array');
int? intOf(Object? v) => v is int ? v : null;
String? strOf(Object? v) => v is String ? v : null;
