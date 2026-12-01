import 'package:nexus_pulse_agent/agent.dart';
import 'package:test/test.dart';

const procStat = '''
cpu  100 0 50 800 50 0 0 0 0 0
cpu0 50 0 25 400 25 0 0 0 0 0
cpu1 50 0 25 400 25 0 0 0 0 0
intr 12345
ctxt 999
''';

void main() {
  test('/proc/stat: totals, idle and cores', () {
    final s = parseProcStat(procStat)!;
    expect(s.cores, 2);
    expect(s.times.total, 1000);
    expect(s.times.idle, 850);
    expect(parseProcStat('garbage'), isNull);
  });

  test('cpu utilization between samples', () {
    const a = CpuTimes(total: 1000, idle: 850);
    const b = CpuTimes(total: 1100, idle: 900);
    expect(cpuUtilization(a, b), 50);
    expect(cpuUtilization(b, a), isNull);
    expect(cpuUtilization(a, a), isNull);
  });

  test('/proc/meminfo in bytes', () {
    final m = parseMeminfo(
      'MemTotal:       16384 kB\nMemAvailable:    8192 kB\nHugePages_Total:       0\n',
    );
    expect(m['MemTotal'], 16384 * 1024);
    expect(m['MemAvailable'], 8192 * 1024);
    expect(m['HugePages_Total'], 0);
  });

  test('/proc/loadavg and /proc/uptime', () {
    expect(parseLoadavg('0.52 0.41 0.30 1/234 5678'), (
      one: 0.52,
      five: 0.41,
      fifteen: 0.30,
    ));
    expect(parseLoadavg('x'), isNull);
    expect(parseUptime('86400.55 12345.00\n'), 86400);
  });

  test('/proc/net/dev counters and rates', () {
    const text = '''
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo:    1000      10    0    0    0     0          0         0     1000      10    0    0    0     0       0          0
  eth0: 5000000   4000    0    0    0     0          0         0  2000000    3000    0    0    0     0       0          0
''';
    final n = parseNetDev(text);
    expect(n['eth0'], (rx: 5000000, tx: 2000000));
    expect(n.length, 2);
    expect(rate(1000, 3000, const Duration(seconds: 2)), 1000);
    expect(rate(3000, 1000, const Duration(seconds: 2)), isNull);
  });

  test('interface state', () {
    expect(parseInterfaceUp('up\n', null), isTrue);
    expect(parseInterfaceUp('down', '0x1003'), isFalse);
    expect(parseInterfaceUp('unknown', '0x1091'), isTrue);
    expect(parseInterfaceUp('unknown', '0x1090'), isFalse);
    expect(parseInterfaceUp(null, null), isNull);
  });

  test('os-release', () {
    expect(
      parseOsRelease(
        'NAME="Debian GNU/Linux"\nPRETTY_NAME="Debian GNU/Linux 12 (bookworm)"\n',
      ),
      'Debian GNU/Linux 12 (bookworm)',
    );
    expect(parseOsRelease("NAME='Alpine'\nVERSION=3.20\n"), 'Alpine 3.20');
    expect(parseOsRelease(''), isNull);
  });

  test('mounts: data filesystems only, one per device, octal unescaped', () {
    const text = '''
/dev/sda1 / ext4 rw 0 0
proc /proc proc rw 0 0
tmpfs /run tmpfs rw 0 0
overlay /var/lib/docker/overlay2/x/merged overlay rw 0 0
/dev/sda1 /var/lib/docker ext4 rw 0 0
/dev/sdb1 /mnt/media\\040library xfs rw 0 0
/dev/sdc1 /mnt/backup btrfs rw 0 0
/dev/sdc1 /mnt/backup/snapshots btrfs rw 0 0
''';
    final m = parseMounts(text);
    expect(m.map((e) => e.mountPoint), [
      '/',
      '/mnt/backup',
      '/mnt/media library',
    ]);
    expect(
      parseMounts(text, include: {'/mnt/backup'}).single.device,
      '/dev/sdc1',
    );
  });

  test('df -P -k rows keep alignment', () {
    const out = '''
Filesystem     1024-blocks     Used Available Capacity Mounted on
/dev/sda1        100000000 25000000  75000000      25% /
garbage
/dev/sdb1             1000      500       500      50% /mnt/media library
''';
    final rows = parseDf(out);
    expect(rows.length, 3);
    expect(rows[0]!.totalBytes, 100000000 * 1024);
    expect(rows[1], isNull);
    expect(rows[2]!.usedBytes, 500 * 1024);
  });
}
