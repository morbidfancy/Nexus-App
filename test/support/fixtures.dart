import 'package:pulse_metrics/pulse_metrics.dart';

HostSnapshot sampleSnapshot({DateTime? at, double cpu = 12.5}) => HostSnapshot(
  agentVersion: '0.1.0',
  collectedAt: at ?? DateTime.utc(2026, 12, 1, 10),
  intervalSeconds: 10,
  host: const HostInfo(
    hostname: Measured('nexus'),
    os: Measured('Debian GNU/Linux 12'),
    kernel: Measured('6.1.0'),
    uptimeSeconds: Measured(90000),
  ),
  cpu: CpuMetrics(
    cores: const Measured(8),
    utilizationPercent: Measured(cpu),
    load: const Measured(LoadAverage(0.5, 0.4, 0.3)),
    temperatureCelsius: const Unsupported('Not collected by agent 0.1.0'),
  ),
  memory: const MemoryMetrics(
    totalBytes: Measured(16 * 1024 * 1024 * 1024),
    usedBytes: Measured(4 * 1024 * 1024 * 1024),
    availableBytes: Measured(12 * 1024 * 1024 * 1024),
    swapTotalBytes: Measured(0),
    swapUsedBytes: Measured(0),
  ),
  storage: const Measured([
    MountUsage(
      mountPoint: '/',
      device: '/dev/sda1',
      fsType: 'ext4',
      totalBytes: 1000 * 1024 * 1024 * 1024,
      usedBytes: 250 * 1024 * 1024 * 1024,
      availableBytes: 750 * 1024 * 1024 * 1024,
    ),
  ]),
  network: const Measured([
    InterfaceMetrics(
      name: 'eth0',
      up: Measured(true),
      rxBytesPerSecond: Measured(2048),
      txBytesPerSecond: Measured(1024),
    ),
  ]),
  gpu: const Unsupported('Not collected by agent 0.1.0'),
  diskHealth: const Unsupported('Not collected by agent 0.1.0'),
);
