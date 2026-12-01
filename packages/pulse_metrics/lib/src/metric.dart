/// A single measurement that is either present, not supported on this host,
/// or temporarily unavailable. Consumers must never substitute a guess for a
/// missing value.
sealed class Metric<T> {
  const Metric();

  T? get valueOrNull => switch (this) {
    Measured<T>(:final value) => value,
    _ => null,
  };

  /// Encodes as `{"state": "ok", "value": ...}`,
  /// `{"state": "unsupported", "reason": ...}` or
  /// `{"state": "unavailable", "reason": ...}`.
  Map<String, Object?> toJson(Object? Function(T value) encode) =>
      switch (this) {
        Measured<T>(:final value) => {'state': 'ok', 'value': encode(value)},
        Unsupported<T>(:final reason) => {
          'state': 'unsupported',
          'reason': reason,
        },
        NotAvailable<T>(:final reason) => {
          'state': 'unavailable',
          'reason': reason,
        },
      };

  /// Decodes untrusted JSON. Anything malformed becomes [NotAvailable], never
  /// a made-up value.
  static Metric<T> fromJson<T>(Object? json, T? Function(Object? raw) decode) {
    if (json is! Map) return const NotAvailable('Missing from agent response');
    final reason = json['reason'];
    final why = reason is String ? reason : 'No reason given';
    switch (json['state']) {
      case 'ok':
        final value = decode(json['value']);
        return value == null
            ? const NotAvailable('Malformed value from agent')
            : Measured(value);
      case 'unsupported':
        return Unsupported(why);
      case 'unavailable':
        return NotAvailable(why);
      default:
        return const NotAvailable('Unknown metric state from agent');
    }
  }
}

class Measured<T> extends Metric<T> {
  const Measured(this.value);
  final T value;
}

/// The host or agent cannot provide this metric at all (for example no
/// temperature sensor, or a metric this agent version does not collect).
class Unsupported<T> extends Metric<T> {
  const Unsupported(this.reason);
  final String reason;
}

/// The metric exists but could not be read right now (for example the first
/// sample of a rate, or a read error).
class NotAvailable<T> extends Metric<T> {
  const NotAvailable(this.reason);
  final String reason;
}

// Decoders for untrusted JSON values.

int? asInt(Object? v) => v is int ? v : null;

/// Accepts integers too, and rejects NaN and infinities.
double? asDouble(Object? v) => switch (v) {
  final int i => i.toDouble(),
  final double d when d.isFinite => d,
  _ => null,
};

String? asString(Object? v) => v is String ? v : null;

bool? asBool(Object? v) => v is bool ? v : null;
