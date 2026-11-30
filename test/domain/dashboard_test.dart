import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_pulse/data/app_config.dart';
import 'package:nexus_pulse/data/config_codec.dart';
import 'package:nexus_pulse/domain/dashboard.dart';

void main() {
  test('default layout has every widget kind exactly once', () {
    final kinds = defaultLayout().widgets.map((w) => w.kind).toList();
    expect(kinds.toSet(), WidgetKind.values.toSet());
    expect(kinds.length, WidgetKind.values.length);
  });

  test('widgets without a data source are marked unavailable', () {
    for (final k in WidgetKind.values) {
      final noData = {
        DataSource.hostMonitoring,
        DataSource.containerMonitoring,
        DataSource.alerts,
      }.contains(k.source);
      expect(k.source.available, !noData, reason: k.name);
      if (noData) expect(k.source.arrivesIn, isNotNull);
    }
  });

  test('reorder, hide and resize', () {
    var l = defaultLayout();
    final first = l.widgets.first.kind;
    l = l.reorder(0, 2);
    expect(l.widgets[2].kind, first);
    l = l.updateWidget(
      first,
      (w) => w.copyWith(visible: false, size: WidgetSize.compact),
    );
    expect(l.visibleWidgets.any((w) => w.kind == first), isFalse);
    expect(l.widgets[2].size, WidgetSize.compact);
  });

  group('multiple layouts', () {
    test('duplicate selects the copy; the last layout cannot be removed', () {
      var p = DashboardPrefs.initial();
      expect(p.remove('default').layouts.length, 1);
      p = p.duplicateActive('Remote');
      expect(p.layouts.length, 2);
      expect(p.active.name, 'Remote');
      expect(p.active.id, isNot('default'));
      p = p.remove(p.activeId);
      expect(p.activeId, 'default');
    });

    test('changes to one layout leave others alone', () {
      var p = DashboardPrefs.initial().duplicateActive('Travel');
      p = p.replace(
        p.active.copyWith(refreshInterval: const Duration(minutes: 5)),
      );
      expect(p.active.refreshInterval, const Duration(minutes: 5));
      expect(p.select('default').active.refreshInterval, isNull);
    });
  });

  group('persistence', () {
    test('round trips through the config codec', () {
      var p = DashboardPrefs.initial().duplicateActive('Home');
      p = p.replace(
        p.active
            .copyWith(refreshInterval: const Duration(seconds: 30))
            .updateWidget(WidgetKind.cpu, (w) => w.copyWith(visible: false))
            .reorder(5, 0),
      );
      final back = decodeConfig(encodeConfig(AppConfig(dashboard: p)))
          .dashboard;
      expect(back.activeId, p.activeId);
      expect(back.active.name, 'Home');
      expect(back.active.refreshInterval, const Duration(seconds: 30));
      expect(
        back.active.widgets.map((w) => w.kind),
        p.active.widgets.map((w) => w.kind),
      );
      expect(
        back.active.widgets.firstWhere((w) => w.kind == WidgetKind.cpu).visible,
        isFalse,
      );
    });

    test('older saves without dashboard get the default layout', () {
      final c = decodeConfig({'schemaVersion': 1, 'instances': <Object>[]});
      expect(c.dashboard.active.id, 'default');
    });

    test('sanitizes untrusted layouts', () {
      final p = DashboardPrefs.fromJson({
        'activeLayout': 'missing',
        'layouts': [
          {
            'id': 'a',
            'name': '  ',
            'refreshSeconds': 7,
            'widgets': [
              {'kind': 'cpu', 'size': 'compact'},
              {'kind': 'cpu'},
              {'kind': 'bogus'},
              'x',
            ],
          },
          {'id': 'a', 'name': 'duplicate id'},
          {'name': 'no id'},
        ],
      });
      expect(p.layouts.length, 1);
      expect(p.activeId, 'a');
      final l = p.active;
      expect(l.name, 'Layout');
      expect(l.refreshInterval, isNull);
      expect(l.widgets.first.kind, WidgetKind.cpu);
      expect(l.widgets.first.size, WidgetSize.compact);
      expect(l.widgets.length, WidgetKind.values.length);
      expect(l.widgets.skip(1).every((w) => !w.visible), isTrue);
    });
  });
}
