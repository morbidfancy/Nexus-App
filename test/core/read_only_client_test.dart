import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexus_pulse/core/net/read_only_client.dart';

void main() {
  final inner = MockClient((_) async => http.Response('ok', 200));

  test('allows GET and HEAD', () async {
    final c = ReadOnlyClient(inner);
    expect((await c.get(Uri.parse('https://h/x'))).statusCode, 200);
    expect((await c.head(Uri.parse('https://h/x'))).statusCode, 200);
  });

  for (final method in ['POST', 'PUT', 'PATCH', 'DELETE']) {
    test('refuses $method', () {
      final c = ReadOnlyClient(inner);
      expect(
        () => c.send(
          http.Request(method, Uri.parse('https://h/api/v1/container/restart')),
        ),
        throwsA(isA<ReadOnlyViolation>()),
      );
    });
  }

  test('allows an explicitly allowlisted login call only', () async {
    final c = ReadOnlyClient(
      inner,
      allowedWrites: [
        AllowedWrite(
          'POST',
          RegExp(r'^/api/v2/auth/login$'),
          'Session login only',
        ),
      ],
    );
    expect(
      (await c.post(Uri.parse('https://h/api/v2/auth/login'))).statusCode,
      200,
    );
    expect(
      () => c.post(Uri.parse('https://h/api/v2/torrents/delete')),
      throwsA(isA<ReadOnlyViolation>()),
    );
  });

  test('violation message never contains secrets', () {
    final e = ReadOnlyViolation(
      'DELETE',
      Uri.parse('https://h/api?apikey=SECRET'),
    );
    expect(e.toString(), isNot(contains('SECRET')));
  });
}
