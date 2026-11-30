/// Outcome of checking an endpoint. Checks never throw; every failure is a
/// value with a human-readable reason.
sealed class HealthResult {
  const HealthResult();
}

/// The endpoint answered with the expected API response.
class Verified extends HealthResult {
  const Verified({required this.latency, this.version});
  final Duration latency;
  final String? version;
}

/// Something answered, but it was not confirmed to be the expected service
/// (for example a reachability-only placeholder, or an unexpected status).
class Reachable extends HealthResult {
  const Reachable({required this.latency, required this.detail});
  final Duration latency;
  final String detail;
}

/// The route is protected by single sign-on and redirected to a login page.
class NeedsSignIn extends HealthResult {
  const NeedsSignIn({required this.provider, required this.latency});
  final String provider;
  final Duration latency;
}

/// Nothing usable answered.
class Unavailable extends HealthResult {
  const Unavailable(this.reason);
  final String reason;
}

/// No URL is configured for the selected connectivity.
class Unconfigured extends HealthResult {
  const Unconfigured([this.reason = 'No URL configured']);
  final String reason;
}
