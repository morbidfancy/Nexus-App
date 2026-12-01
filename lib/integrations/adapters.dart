import 'dart:convert';

import '../core/net/read_only_client.dart';
import 'adapter.dart';

// Read-only adapters. API paths follow each project's public documentation
// and are NOT yet verified against the Nexus deployment.

Severity _arrHealthSeverity(String? type) => switch (type) {
  'error' => Severity.error,
  'warning' => Severity.warning,
  _ => Severity.info,
};

/// Sonarr, Radarr, Lidarr (queue) and Prowlarr (indexers). All use the
/// `X-Api-Key` header.
class ArrAdapter extends IntegrationAdapter {
  const ArrAdapter({required this.apiVersion, this.indexers = false});

  /// `v3` for Sonarr and Radarr, `v1` for Lidarr and Prowlarr.
  final String apiVersion;

  /// Prowlarr: report indexer status instead of a download queue.
  final bool indexers;

  @override
  List<CredentialField> get credentials => const [
    CredentialField('apiKey', 'API key'),
  ];

  @override
  Set<String> get requiredCredentials => const {'apiKey'};

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    final h = {'X-Api-Key': r.secrets['apiKey']!};
    final base = '/api/$apiVersion';
    final status = asMap(await getJson(r, '$base/system/status', headers: h));
    final health = asList(await getJson(r, '$base/health', headers: h));
    final items = <StatusItem>[
      if (health.isEmpty)
        const StatusItem('Health', 'No issues', severity: Severity.ok)
      else
        for (final issue in health.map(asMap))
          StatusItem(
            'Health · ${strOf(issue['source']) ?? 'check'}',
            strOf(issue['message']) ?? 'Issue reported',
            severity: _arrHealthSeverity(strOf(issue['type'])),
          ),
    ];
    if (indexers) {
      final all = asList(await getJson(r, '$base/indexer', headers: h));
      final failing = asList(
        await getJson(r, '$base/indexerstatus', headers: h),
      );
      items.add(
        StatusItem(
          'Indexers',
          '${all.length} configured · ${failing.length} disabled after failures',
          severity: failing.isEmpty ? Severity.ok : Severity.warning,
        ),
      );
    } else {
      final q = asMap(await getJson(r, '$base/queue/status', headers: h));
      final total = intOf(q['totalCount']) ?? intOf(q['count']);
      final errors = q['errors'] == true;
      final warnings = q['warnings'] == true;
      items.add(
        StatusItem(
          'Queue',
          total == null
              ? 'Unknown size'
              : '$total item${total == 1 ? '' : 's'}',
          severity: errors
              ? Severity.error
              : warnings
              ? Severity.warning
              : Severity.ok,
        ),
      );
    }
    return ReportOk(items, version: strOf(status['version']));
  }
}

/// Seerr: public status, plus request counts with an API key.
class SeerrAdapter extends IntegrationAdapter {
  const SeerrAdapter();

  @override
  List<CredentialField> get credentials => const [
    CredentialField('apiKey', 'API key (optional)'),
  ];

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    final status = asMap(await getJson(r, '/api/v1/status'));
    final items = <StatusItem>[
      if (status['updateAvailable'] == true)
        const StatusItem(
          'Update',
          'An update is available',
          severity: Severity.warning,
        ),
      if (status['restartRequired'] == true)
        const StatusItem(
          'Restart',
          'Restart required',
          severity: Severity.warning,
        ),
    ];
    final key = r.secrets['apiKey'];
    if (key != null && key.isNotEmpty) {
      final c = asMap(
        await getJson(r, '/api/v1/request/count', headers: {'X-Api-Key': key}),
      );
      final pending = intOf(c['pending']) ?? 0;
      items.add(
        StatusItem(
          'Requests',
          '$pending pending · ${intOf(c['processing']) ?? 0} processing · '
              '${intOf(c['available']) ?? 0} available',
          severity: pending > 0 ? Severity.info : Severity.ok,
        ),
      );
    } else {
      items.add(
        const StatusItem('Requests', 'Add an API key to see request counts'),
      );
    }
    if (items.isEmpty || items.every((i) => i.severity != Severity.warning)) {
      items.insert(
        0,
        const StatusItem('Status', 'Running', severity: Severity.ok),
      );
    }
    return ReportOk(items, version: strOf(status['version']));
  }
}

/// Jellyfin: public system information, no credentials.
class JellyfinAdapter extends IntegrationAdapter {
  const JellyfinAdapter();

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    final info = asMap(await getJson(r, '/System/Info/Public'));
    return ReportOk([
      StatusItem(
        'Server',
        strOf(info['ServerName']) ?? 'Unnamed',
        severity: Severity.ok,
      ),
      if (info['StartupWizardCompleted'] == false)
        const StatusItem(
          'Setup',
          'Startup wizard not completed',
          severity: Severity.warning,
        ),
    ], version: strOf(info['Version']));
  }
}

/// Authentik: liveness and readiness endpoints, no credentials.
class AuthentikAdapter extends IntegrationAdapter {
  const AuthentikAdapter();

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    await send(r, 'GET', '/-/health/live/');
    var ready = true;
    try {
      await send(r, 'GET', '/-/health/ready/');
    } on AdapterHttpError catch (e) {
      if (e.status != 503) rethrow;
      ready = false;
    }
    return ReportOk([
      const StatusItem('Live', 'Yes', severity: Severity.ok),
      StatusItem(
        'Ready',
        ready ? 'Yes' : 'No (database or cache not ready)',
        severity: ready ? Severity.ok : Severity.error,
      ),
    ]);
  }
}

/// Infisical: public status endpoint, no credentials.
class InfisicalAdapter extends IntegrationAdapter {
  const InfisicalAdapter();

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    final s = asMap(await getJson(r, '/api/status'));
    return ReportOk([
      StatusItem(
        'Status',
        strOf(s['message']) ?? 'Answered',
        severity: Severity.ok,
      ),
      if (s['emailConfigured'] == false)
        const StatusItem('Email', 'Not configured', severity: Severity.info),
    ]);
  }
}

/// Autobrr: liveness and readiness, no credentials.
class AutobrrAdapter extends IntegrationAdapter {
  const AutobrrAdapter();

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    await send(r, 'GET', '/api/healthz/liveness');
    var ready = true;
    try {
      await send(r, 'GET', '/api/healthz/readiness');
    } on AdapterHttpError {
      ready = false;
    }
    return ReportOk([
      const StatusItem('Live', 'Yes', severity: Severity.ok),
      StatusItem(
        'Ready',
        ready ? 'Yes' : 'No',
        severity: ready ? Severity.ok : Severity.error,
      ),
    ]);
  }
}

/// Traefik: API overview (requires the API to be reachable, usually through
/// a private endpoint). Optional basic auth.
class TraefikAdapter extends IntegrationAdapter {
  const TraefikAdapter();

  @override
  List<CredentialField> get credentials => const [
    CredentialField('username', 'API username (optional)', secret: false),
    CredentialField('password', 'API password (optional)'),
  ];

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    final user = r.secrets['username'];
    final pass = r.secrets['password'];
    final h = (user != null && user.isNotEmpty)
        ? {
            'Authorization':
                'Basic ${base64Encode(utf8.encode('$user:${pass ?? ''}'))}',
          }
        : const <String, String>{};
    final version = asMap(await getJson(r, '/api/version', headers: h));
    final overview = asMap(await getJson(r, '/api/overview', headers: h));
    StatusItem section(String key, String label) {
      final s = overview['http'] is Map ? asMap(overview['http'])[key] : null;
      final m = s is Map ? s : const <String, Object?>{};
      final total = intOf(m['total']) ?? 0;
      final warnings = intOf(m['warnings']) ?? 0;
      final errors = intOf(m['errors']) ?? 0;
      return StatusItem(
        label,
        '$total total · $warnings warnings · $errors errors',
        severity: errors > 0
            ? Severity.error
            : warnings > 0
            ? Severity.warning
            : Severity.ok,
      );
    }

    return ReportOk([
      section('routers', 'HTTP routers'),
      section('services', 'HTTP services'),
      section('middlewares', 'Middlewares'),
    ], version: strOf(version['Version']));
  }
}

/// Beszel hub (PocketBase): signs in with a Beszel user, then reads the
/// systems list. The sign-in is the only non-GET request and is allowlisted.
class BeszelAdapter extends IntegrationAdapter {
  const BeszelAdapter();

  static final _login = AllowedWrite(
    'POST',
    RegExp(r'/api/collections/users/auth-with-password$'),
    'Beszel sign-in returns a session token; it changes nothing',
  );

  @override
  List<AllowedWrite> get allowedWrites => [_login];

  @override
  List<CredentialField> get credentials => const [
    CredentialField('email', 'Beszel user email', secret: false),
    CredentialField('password', 'Beszel password'),
  ];

  @override
  Set<String> get requiredCredentials => const {'email', 'password'};

  @override
  Future<ReportOk> fetch(IntegrationRequest r) async {
    final login = await send(
      r,
      'POST',
      '/api/collections/users/auth-with-password',
      body: jsonEncode({
        'identity': r.secrets['email'],
        'password': r.secrets['password'],
      }),
    );
    final token = strOf(asMap(jsonDecode(login.body))['token']);
    if (token == null) throw const FormatException('token');
    final systems = asMap(
      await getJson(
        r,
        '/api/collections/systems/records',
        headers: {'Authorization': token},
        query: {'perPage': '200'},
      ),
    );
    final list = asList(systems['items']).map(asMap).toList();
    final down = list.where((s) => s['status'] == 'down').toList();
    return ReportOk([
      StatusItem(
        'Systems',
        '${list.length} monitored · ${list.where((s) => s['status'] == 'up').length} up',
        severity: down.isEmpty ? Severity.ok : Severity.error,
      ),
      for (final s in down)
        StatusItem(
          strOf(s['name']) ?? 'System',
          'Down',
          severity: Severity.error,
        ),
    ]);
  }
}

/// Adapters by integration slug. Integrations not listed here stay
/// reachability-only placeholders (for example Dockhand and QUI).
const _adapters = <String, IntegrationAdapter>{
  'sonarr': ArrAdapter(apiVersion: 'v3'),
  'radarr': ArrAdapter(apiVersion: 'v3'),
  'lidarr': ArrAdapter(apiVersion: 'v1'),
  'prowlarr': ArrAdapter(apiVersion: 'v1', indexers: true),
  'seerr': SeerrAdapter(),
  'jellyfin': JellyfinAdapter(),
  'authentik': AuthentikAdapter(),
  'infisical': InfisicalAdapter(),
  'autobrr': AutobrrAdapter(),
  'traefik': TraefikAdapter(),
  'beszel': BeszelAdapter(),
};

IntegrationAdapter? adapterFor(String slug) => _adapters[slug];

Iterable<String> get adapterSlugs => _adapters.keys;
