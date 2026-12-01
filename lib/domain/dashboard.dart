/// What a dashboard widget shows, and where its data will come from.
enum WidgetKind {
  infrastructureHealth('Infrastructure health', DataSource.serviceChecks),
  serviceAvailability('Service availability', DataSource.serviceChecks),
  favorites('Favorites', DataSource.config),
  recent('Recently opened', DataSource.config),
  servicesByCategory('All services', DataSource.config),
  hostAvailability('Host availability', DataSource.hostMonitoring),
  cpu('CPU', DataSource.hostMonitoring),
  memory('RAM and swap', DataSource.hostMonitoring),
  storage('Storage', DataSource.hostMonitoring),
  network('Network throughput', DataSource.hostMonitoring),
  containerHealth('Container health', DataSource.containerMonitoring),
  activeAlerts('Active alerts', DataSource.alerts);

  const WidgetKind(this.label, this.source);
  final String label;
  final DataSource source;

  static WidgetKind? fromName(Object? name) {
    for (final k in values) {
      if (k.name == name) return k;
    }
    return null;
  }
}

/// Where a widget's data comes from. Sources that do not exist yet make the
/// widget report "unavailable" instead of showing invented numbers.
enum DataSource {
  config(available: true),
  serviceChecks(available: true),
  hostMonitoring(available: true),
  containerMonitoring(available: true),
  alerts(available: true);

  // Every source exists today; arrivesIn stays for sources added later.
  // ignore: unused_element_parameter
  const DataSource({required this.available, this.arrivesIn});
  final bool available;
  final String? arrivesIn;
}

enum WidgetSize {
  compact('Compact'),
  wide('Wide');

  const WidgetSize(this.label);
  final String label;
}

class DashboardWidgetConfig {
  const DashboardWidgetConfig(
    this.kind, {
    this.visible = true,
    this.size = WidgetSize.wide,
  });

  final WidgetKind kind;
  final bool visible;
  final WidgetSize size;

  DashboardWidgetConfig copyWith({bool? visible, WidgetSize? size}) =>
      DashboardWidgetConfig(
        kind,
        visible: visible ?? this.visible,
        size: size ?? this.size,
      );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'visible': visible,
    'size': size.name,
  };
}

/// Allowed auto-refresh intervals. Null means manual refresh only.
const refreshIntervals = <Duration?>[
  null,
  Duration(seconds: 30),
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 15),
];

String refreshLabel(Duration? d) => switch (d) {
  null => 'Manual',
  Duration(inMinutes: 0) => '${d.inSeconds} s',
  _ => '${d.inMinutes} min',
};

class DashboardLayout {
  const DashboardLayout({
    required this.id,
    required this.name,
    required this.widgets,
    this.refreshInterval,
  });

  final String id;
  final String name;

  /// Every widget kind exactly once, in display order.
  final List<DashboardWidgetConfig> widgets;
  final Duration? refreshInterval;

  List<DashboardWidgetConfig> get visibleWidgets =>
      widgets.where((w) => w.visible).toList();

  DashboardLayout copyWith({
    String? name,
    List<DashboardWidgetConfig>? widgets,
    Duration? refreshInterval,
    bool manualRefresh = false,
  }) => DashboardLayout(
    id: id,
    name: name ?? this.name,
    widgets: widgets ?? this.widgets,
    refreshInterval: manualRefresh
        ? null
        : (refreshInterval ?? this.refreshInterval),
  );

  /// Moves the widget at [from] to [to] (indices in [widgets]).
  DashboardLayout reorder(int from, int to) {
    final list = [...widgets];
    final item = list.removeAt(from);
    list.insert(to.clamp(0, list.length), item);
    return copyWith(widgets: list);
  }

  DashboardLayout updateWidget(
    WidgetKind kind,
    DashboardWidgetConfig Function(DashboardWidgetConfig) change,
  ) => copyWith(
    widgets: [for (final w in widgets) w.kind == kind ? change(w) : w],
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'widgets': [for (final w in widgets) w.toJson()],
    if (refreshInterval != null) 'refreshSeconds': refreshInterval!.inSeconds,
  };

  /// Parses untrusted JSON. Unknown kinds are dropped, duplicates removed, and
  /// kinds missing from older saves are appended hidden.
  static DashboardLayout? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    final seen = <WidgetKind>{};
    final widgets = <DashboardWidgetConfig>[];
    final raw = json['widgets'];
    if (raw is List) {
      for (final w in raw) {
        if (w is! Map) continue;
        final kind = WidgetKind.fromName(w['kind']);
        if (kind == null || !seen.add(kind)) continue;
        widgets.add(
          DashboardWidgetConfig(
            kind,
            visible: w['visible'] != false,
            size: w['size'] == WidgetSize.compact.name
                ? WidgetSize.compact
                : WidgetSize.wide,
          ),
        );
      }
    }
    for (final kind in WidgetKind.values) {
      if (!seen.contains(kind)) {
        widgets.add(DashboardWidgetConfig(kind, visible: false));
      }
    }
    final seconds = json['refreshSeconds'];
    final interval = seconds is int ? Duration(seconds: seconds) : null;
    return DashboardLayout(
      id: id,
      name: name.trim().isEmpty ? 'Layout' : name.trim(),
      widgets: widgets,
      refreshInterval: refreshIntervals.contains(interval) ? interval : null,
    );
  }
}

DashboardLayout defaultLayout({
  String id = 'default',
  String name = 'Main',
}) => DashboardLayout(
  id: id,
  name: name,
  refreshInterval: null,
  widgets: const [
    DashboardWidgetConfig(WidgetKind.infrastructureHealth),
    DashboardWidgetConfig(
      WidgetKind.hostAvailability,
      size: WidgetSize.compact,
    ),
    DashboardWidgetConfig(WidgetKind.cpu, size: WidgetSize.compact),
    DashboardWidgetConfig(WidgetKind.memory, size: WidgetSize.compact),
    DashboardWidgetConfig(WidgetKind.storage, size: WidgetSize.compact),
    DashboardWidgetConfig(WidgetKind.network, size: WidgetSize.compact),
    DashboardWidgetConfig(WidgetKind.containerHealth, size: WidgetSize.compact),
    DashboardWidgetConfig(WidgetKind.activeAlerts, size: WidgetSize.compact),
    DashboardWidgetConfig(WidgetKind.favorites),
    DashboardWidgetConfig(WidgetKind.serviceAvailability),
    DashboardWidgetConfig(WidgetKind.recent),
    DashboardWidgetConfig(WidgetKind.servicesByCategory),
  ],
);

/// All saved layouts and which one is active.
class DashboardPrefs {
  DashboardPrefs({
    required List<DashboardLayout> layouts,
    required String activeId,
  }) : layouts = layouts.isEmpty ? [defaultLayout()] : layouts,
       activeId = (layouts.isEmpty || !layouts.any((l) => l.id == activeId))
           ? (layouts.isEmpty ? 'default' : layouts.first.id)
           : activeId;

  factory DashboardPrefs.initial() =>
      DashboardPrefs(layouts: [defaultLayout()], activeId: 'default');

  final List<DashboardLayout> layouts;
  final String activeId;

  DashboardLayout get active => layouts.firstWhere((l) => l.id == activeId);

  DashboardPrefs replace(DashboardLayout layout) => DashboardPrefs(
    layouts: [for (final l in layouts) l.id == layout.id ? layout : l],
    activeId: activeId,
  );

  DashboardPrefs select(String id) =>
      DashboardPrefs(layouts: layouts, activeId: id);

  /// Adds a copy of the active layout under [name] and selects it.
  DashboardPrefs duplicateActive(String name) {
    final ids = layouts.map((l) => l.id).toSet();
    var n = layouts.length + 1;
    while (ids.contains('layout-$n')) {
      n++;
    }
    final copy = DashboardLayout(
      id: 'layout-$n',
      name: name.trim().isEmpty ? 'Layout $n' : name.trim(),
      widgets: active.widgets,
      refreshInterval: active.refreshInterval,
    );
    return DashboardPrefs(layouts: [...layouts, copy], activeId: copy.id);
  }

  /// Removes a layout. The last remaining layout cannot be removed.
  DashboardPrefs remove(String id) {
    if (layouts.length <= 1) return this;
    final rest = layouts.where((l) => l.id != id).toList();
    return DashboardPrefs(
      layouts: rest,
      activeId: activeId == id ? rest.first.id : activeId,
    );
  }

  Map<String, Object?> toJson() => {
    'activeLayout': activeId,
    'layouts': [for (final l in layouts) l.toJson()],
  };

  static DashboardPrefs fromJson(Object? json) {
    if (json is! Map) return DashboardPrefs.initial();
    final raw = json['layouts'];
    final seen = <String>{};
    final layouts = <DashboardLayout>[
      if (raw is List)
        for (final l in raw.map(DashboardLayout.fromJson))
          if (l != null && seen.add(l.id)) l,
    ];
    final active = json['activeLayout'];
    return DashboardPrefs(
      layouts: layouts,
      activeId: active is String ? active : '',
    );
  }
}
