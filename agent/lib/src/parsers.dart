// Pure parsers for Linux kernel interfaces. No I/O here, so every function is
// tested against fixture text.

/// Aggregate CPU counters from the first line of /proc/stat.
class CpuTimes {
  const CpuTimes({required this.total, required this.idle});
  final int total;
  final int idle;
}

class ProcStat {
  const ProcStat({required this.times, required this.cores});
  final CpuTimes times;
  final int cores;
}

/// Parses /proc/stat. Returns null when the aggregate `cpu` line is missing.
ProcStat? parseProcStat(String text) {
  CpuTimes? times;
  var cores = 0;
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) continue;
    if (parts.first == 'cpu') {
      final values = parts.skip(1).map(int.tryParse).toList();
      if (values.length < 4 || values.take(4).any((v) => v == null)) {
        return null;
      }
      // user nice system idle iowait irq softirq steal (guest is already in user).
      final fields = values.take(8).map((v) => v ?? 0).toList();
      final idle = fields[3] + (fields.length > 4 ? fields[4] : 0);
      times = CpuTimes(total: fields.fold(0, (a, b) => a + b), idle: idle);
    } else if (RegExp(r'^cpu\d+$').hasMatch(parts.first)) {
      cores++;
    }
  }
  return times == null ? null : ProcStat(times: times, cores: cores);
}

/// CPU utilization between two samples, or null when no time passed or the
/// counters went backwards (for example after a counter reset).
double? cpuUtilization(CpuTimes previous, CpuTimes current) {
  final dTotal = current.total - previous.total;
  final dIdle = current.idle - previous.idle;
  if (dTotal <= 0 || dIdle < 0 || dIdle > dTotal) return null;
  return (dTotal - dIdle) / dTotal * 100;
}

/// Parses /proc/meminfo into bytes, keyed by field name.
Map<String, int> parseMeminfo(String text) {
  final out = <String, int>{};
  for (final line in text.split('\n')) {
    final m = RegExp(r'^(\w+):\s+(\d+)(?:\s+kB)?$').firstMatch(line.trim());
    if (m == null) continue;
    final value = int.parse(m.group(2)!);
    out[m.group(1)!] = line.trim().endsWith('kB') ? value * 1024 : value;
  }
  return out;
}

/// Parses /proc/loadavg.
({double one, double five, double fifteen})? parseLoadavg(String text) {
  final parts = text.trim().split(RegExp(r'\s+'));
  if (parts.length < 3) return null;
  final a = double.tryParse(parts[0]);
  final b = double.tryParse(parts[1]);
  final c = double.tryParse(parts[2]);
  return (a == null || b == null || c == null)
      ? null
      : (one: a, five: b, fifteen: c);
}

/// Parses /proc/uptime into whole seconds.
int? parseUptime(String text) {
  final first = text.trim().split(RegExp(r'\s+')).first;
  return double.tryParse(first)?.floor();
}

/// Cumulative byte counters per interface from /proc/net/dev.
Map<String, ({int rx, int tx})> parseNetDev(String text) {
  final out = <String, ({int rx, int tx})>{};
  for (final line in text.split('\n')) {
    final idx = line.indexOf(':');
    if (idx < 0) continue;
    final name = line.substring(0, idx).trim();
    final fields = line.substring(idx + 1).trim().split(RegExp(r'\s+'));
    if (name.isEmpty || fields.length < 9) continue;
    final rx = int.tryParse(fields[0]);
    final tx = int.tryParse(fields[8]);
    if (rx == null || tx == null) continue;
    out[name] = (rx: rx, tx: tx);
  }
  return out;
}

/// Bytes per second between two counter readings, or null when the counter
/// went backwards (interface reset) or no time passed.
double? rate(int previous, int current, Duration elapsed) {
  if (elapsed <= Duration.zero || current < previous) return null;
  return (current - previous) / (elapsed.inMicroseconds / 1e6);
}

/// Interface state from `/sys/class/net/IFACE/operstate` and `flags`.
/// `unknown` is common for tunnels such as tailscale0; then the IFF_UP flag
/// decides. Returns null when neither file gives an answer.
bool? parseInterfaceUp(String? operstate, String? flags) {
  final state = operstate?.trim();
  if (state == 'up') return true;
  if (state == 'down' || state == 'lowerlayerdown' || state == 'notpresent') {
    return false;
  }
  final f = flags?.trim();
  if (f == null || f.isEmpty) return null;
  final value = int.tryParse(f.replaceFirst(RegExp('^0x'), ''), radix: 16);
  return value == null ? null : (value & 0x1) == 0x1;
}

/// PRETTY_NAME (or NAME + VERSION) from /etc/os-release.
String? parseOsRelease(String text) {
  final values = <String, String>{};
  for (final line in text.split('\n')) {
    final m = RegExp(r'^([A-Z_]+)=(.*)$').firstMatch(line.trim());
    if (m == null) continue;
    var v = m.group(2)!;
    if (v.length >= 2 &&
        ((v.startsWith('"') && v.endsWith('"')) ||
            (v.startsWith("'") && v.endsWith("'")))) {
      v = v.substring(1, v.length - 1);
    }
    values[m.group(1)!] = v;
  }
  return values['PRETTY_NAME'] ??
      (values['NAME'] == null
          ? null
          : [values['NAME'], values['VERSION']].whereType<String>().join(' '));
}

/// Filesystem types that hold user data. Pseudo filesystems (proc, sysfs,
/// tmpfs, overlay, cgroup, ...) are ignored.
const dataFsTypes = {
  'ext2', 'ext3', 'ext4', 'xfs', 'btrfs', 'zfs', 'f2fs', 'bcachefs', //
  'vfat', 'exfat', 'ntfs', 'ntfs3', 'fuseblk', 'fuse.mergerfs', //
  'fuse.shfs', 'nfs', 'nfs4', 'cifs', 'smb3',
};

const _ignoredPrefixes = [
  '/proc', '/sys', '/dev', '/run', '/boot/efi', '/snap', //
  '/var/lib/docker', '/var/lib/containerd', '/var/lib/kubelet',
];

class MountEntry {
  const MountEntry(this.device, this.mountPoint, this.fsType);
  final String device;
  final String mountPoint;
  final String fsType;
}

/// Data mounts from `/proc/PID/mounts`, one per device (the shortest mount
/// point wins, so bind mounts and btrfs subvolumes are not double counted).
/// When [include] is non-empty, only those mount points are kept.
List<MountEntry> parseMounts(String text, {Set<String> include = const {}}) {
  final byDevice = <String, MountEntry>{};
  for (final line in text.split('\n')) {
    final parts = line.trim().split(' ');
    if (parts.length < 3) continue;
    final device = _unescape(parts[0]);
    final mountPoint = _unescape(parts[1]);
    final fsType = parts[2];
    if (!dataFsTypes.contains(fsType)) continue;
    if (include.isNotEmpty && !include.contains(mountPoint)) continue;
    if (include.isEmpty &&
        _ignoredPrefixes.any(
          (p) => mountPoint == p || mountPoint.startsWith('$p/'),
        )) {
      continue;
    }
    final existing = byDevice[device];
    if (existing == null || mountPoint.length < existing.mountPoint.length) {
      byDevice[device] = MountEntry(device, mountPoint, fsType);
    }
  }
  return byDevice.values.toList()
    ..sort((a, b) => a.mountPoint.compareTo(b.mountPoint));
}

/// /proc/mounts escapes space, tab, newline and backslash as octal.
String _unescape(String s) => s.replaceAllMapped(
  RegExp(r'\\([0-7]{3})'),
  (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)),
);

class DfRow {
  const DfRow(this.totalBytes, this.usedBytes, this.availableBytes);
  final int totalBytes;
  final int usedBytes;
  final int availableBytes;
}

/// Parses `df -P -k` output (POSIX format, 1024-byte blocks). Rows are
/// returned in output order; unparsable rows are null so callers can keep
/// rows aligned with the paths they asked for.
List<DfRow?> parseDf(String text) {
  final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return const [];
  return [
    for (final line in lines.skip(1))
      () {
        // The mount point (last column) may contain spaces; the numbers are
        // columns 2-4 counted from the start after the device name.
        final parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length < 6) return null;
        final total = int.tryParse(parts[1]);
        final used = int.tryParse(parts[2]);
        final avail = int.tryParse(parts[3]);
        if (total == null || used == null || avail == null) return null;
        return DfRow(total * 1024, used * 1024, avail * 1024);
      }(),
  ];
}
