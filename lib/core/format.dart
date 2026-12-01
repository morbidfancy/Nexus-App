/// Formatting for metrics. Inputs are measured values only; callers show
/// "unavailable" instead of calling these with guesses.
String formatBytes(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatRate(double bytesPerSecond) => '${formatBytes(bytesPerSecond)}/s';

String formatPercent(double percent) =>
    '${percent.toStringAsFixed(percent < 10 ? 1 : 0)}%';

String formatUptime(int seconds) {
  final d = Duration(seconds: seconds);
  if (d.inDays > 0) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  return '${d.inMinutes} min';
}

String formatAgo(Duration d) => d.inSeconds < 60
    ? '${d.inSeconds} s ago'
    : d.inMinutes < 60
    ? '${d.inMinutes} min ago'
    : d.inHours < 48
    ? '${d.inHours} h ago'
    : '${d.inDays} d ago';
