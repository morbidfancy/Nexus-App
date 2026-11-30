import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/core/net/redact.dart';

void main() {
  test('redacts sensitive query values and user info', () {
    final out = redactUri(
      Uri.parse('https://u:p@h/api?mode=version&apikey=SECRET&token=T'),
    );
    expect(out, isNot(contains('SECRET')));
    expect(out, isNot(contains('u:p')));
    expect(out, contains('mode=version'));
  });

  test('leaves URLs without a query unchanged', () {
    expect(redactUri(Uri.parse('https://h/api/v3')), 'https://h/api/v3');
  });

  test('masks credential headers', () {
    final out = redactHeaders({
      'X-Api-Key': 'k',
      'Authorization': 'Bearer t',
      'Accept': 'json',
    });
    expect(out['X-Api-Key'], '***');
    expect(out['Authorization'], '***');
    expect(out['Accept'], 'json');
  });
}
