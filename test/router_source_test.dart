import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/router_status.dart';
import 'package:keystone/core/source/rpcd/router.dart';
import 'package:keystone/screens/router/router_source.dart';

RouterStatus _status(Map<String, Object?> json) => RouterStatus.fromJson(json);

Map<String, Object?> _temp(String name, num c, [String source = 'thermal']) => {
  'name': name,
  'celsius': c,
  'source': source,
};

LogLine _line(Map<String, Object?> json) => LogLine.fromJson(json);

void main() {
  group('upLine and main temperature', () {
    test('joins uptime and the processor temperature', () {
      final s = _status({
        'uptime': 3 * 86400,
        'temps': [_temp('wcss', 70), _temp('cpu0', 52)],
      });
      expect(mainTemp(s), 52);
      expect(upLineOf(s), 'Up 3 days · 52°C');
    });

    test('hottest sensor when none looks like the processor', () {
      final s = _status({
        'temps': [_temp('board', 40), _temp('nss', 66)],
      });
      expect(mainTemp(s), 66);
      expect(upLineOf(s), '66°C');
    });

    test('nothing to say gives null', () {
      expect(upLineOf(_status({'uptime': 0})), isNull);
      expect(upLineOf(_status({'uptime': 7200})), 'Up 2 hours');
    });
  });

  group('firmware', () {
    test('distribution and version, null when the version is unknown', () {
      final s = _status({
        'release': {'distribution': 'OpenWrt', 'version': '25.12.5'},
      });
      expect(firmwareOf(s, 'AW1000'), 'OpenWrt 25.12.5');
      expect(firmwareOf(_status({}), null), isNull);
    });
  });

  group('health', () {
    test('processor hidden at 0 percent, load only when load1 is above 0', () {
      expect(healthOf(_status({'cpu_pct': 0})), isEmpty);
      final busy = healthOf(
        _status({
          'cpu_pct': 12.4,
          'load': [0.31, 0.25, 0.2],
        }),
      );
      expect(busy.single.value, '12% busy');
      expect(busy.single.fraction, closeTo(0.124, 0.0001));
      expect(busy.single.detail, 'Load 0.31 · 0.25 · 0.20');
      final idle = healthOf(
        _status({
          'cpu_pct': 5,
          'load': [0, 0.1, 0.1],
        }),
      );
      expect(idle.single.detail, isNull);
    });

    test('memory from used, from total minus available, hidden at 0', () {
      final fromUsed = healthOf(
        _status({
          'mem': {'total': 512000000, 'used': 180000000, 'available': 1},
        }),
      );
      expect(fromUsed.single.value, '180 MB of 512 MB');
      final fromFree = healthOf(
        _status({
          'mem': {'total': 500000000, 'available': 200000000},
        }),
      );
      expect(fromFree.single.value, '300 MB of 500 MB');
      expect(
        healthOf(
          _status({
            'mem': {'total': 0, 'used': 0},
          }),
        ),
        isEmpty,
      );
      expect(
        memPercent(
          _status({
            'mem': {'total': 0},
          }),
        ),
        isNull,
      );
      final over = _status({
        'mem': {'total': 100, 'available': 400},
      });
      expect(memUsed(over), 0);
    });

    test('temperature rows need two sensors', () {
      expect(
        tempRowsOf(
          _status({
            'temps': [_temp('cpu', 50)],
          }),
        ),
        isEmpty,
      );
      expect(
        tempRowsOf(
          _status({
            'temps': [_temp('cpu', 50), _temp('wcss', 61.4)],
          }),
        ),
        [('Processor', '50°C'), ('Wi-Fi', '61°C')],
      );
    });
  });

  group('storage', () {
    test('overlay, then drives with a size, tmp ignored', () {
      final gauges = storageOf(
        _status({
          'storage': {
            'overlay': {'total': 96000000, 'used': 40000000},
            'tmp': {'total': 1000000, 'used': 1},
            'external': [
              {'total': 32000000000, 'used': 3100000000, 'mount': '/mnt/sda1'},
              {'total': 0, 'used': 0, 'mount': '/mnt/none'},
              {'total': 8000000000, 'used': 0, 'mount': '/mnt/sdb1'},
            ],
          },
        }),
      );
      expect(gauges.map((g) => g.label), ['On the router', 'Drive', 'Drive']);
      expect(gauges[0].value, '40 MB of 96 MB');
      expect(gauges[1].value, '3.1 GB of 32.0 GB');
      expect(gauges[1].detail, '/mnt/sda1');
      expect(gauges[2].fraction, 0);
    });

    test('drives can be left out', () {
      final s = _status({
        'storage': {
          'overlay': {'total': 96000000, 'used': 40000000},
          'external': [
            {'total': 8000000000, 'used': 1, 'mount': '/mnt/a'},
          ],
        },
      });
      expect(storageOf(s, drives: false).map((g) => g.label), [
        'On the router',
      ]);
    });

    test('missing storage gives nothing', () {
      expect(storageOf(_status({})), isEmpty);
    });
  });

  test('a reply with every field missing builds without throwing', () {
    final s = _status({});
    expect(healthOf(s), isEmpty);
    expect(storageOf(s), isEmpty);
    expect(tempRowsOf(s), isEmpty);
    expect(upLineOf(s), isNull);
    expect(firmwareOf(s, null), isNull);
    expect(memPercent(s), isNull);
  });

  group('log lines', () {
    test('level names, and the kernel prefix', () {
      LogLevel level(String name) =>
          logLevelOf(_line({'level': name, 'text': 'x'}));
      expect(level('emerg'), LogLevel.emergency);
      expect(level('crit'), LogLevel.critical);
      expect(level('err'), LogLevel.error);
      expect(level('warn'), LogLevel.warning);
      expect(level('notice'), LogLevel.notice);
      expect(level('info'), LogLevel.info);
      expect(level('debug'), LogLevel.debug);
      expect(level('weird'), LogLevel.unknown);
      final kernel = _line({'text': '<3>link is down'});
      expect(logLevelOf(kernel, kernel: true), LogLevel.error);
      expect(logBody(kernel, kernel: true), 'link is down');
      expect(logLevelOf(kernel), LogLevel.unknown);
      expect(isProblem(LogLevel.warning), isTrue);
      expect(isProblem(LogLevel.notice), isFalse);
    });

    test('time for system and kernel lines', () {
      final when = DateTime(2026, 11, 28, 9, 5, 7);
      final system = _line({
        'ts': when.millisecondsSinceEpoch ~/ 1000,
        'text': 'x',
      });
      expect(logTime(system), 'Nov 28 09:05:07');
      expect(logTime(_line({'ts': 42, 'text': 'x'}), kernel: true), '42 s');
      expect(
        logTime(
          _line({'ts': 12, 'uptime': 12.345678, 'text': 'x'}),
          kernel: true,
        ),
        '12.345678 s',
      );
      expect(logTime(_line({'text': 'x'})), isNull);
    });

    test('copy text leaves out what is missing', () {
      final when = DateTime(2026, 11, 28, 9, 5, 7);
      final full = _line({
        'ts': when.millisecondsSinceEpoch ~/ 1000,
        'source': 'netifd',
        'text': 'link up',
      });
      expect(logCopyText(full), 'Nov 28 09:05:07 netifd: link up');
      expect(
        logCopyText(_line({'source': 'cron', 'text': 'ran'})),
        'cron: ran',
      );
      expect(logCopyText(_line({'text': 'bare'})), 'bare');
      expect(
        logCopyText(
          _line({
            'text': 'x',
            'line': 'Sat Nov 28 09:05:07 2026 daemon.info x',
          }),
        ),
        'Sat Nov 28 09:05:07 2026 daemon.info x',
      );
      expect(
        logTime(
          _line({'ts': 12, 'stamp': '12.345678', 'text': 'x'}),
          kernel: true,
        ),
        '12.345678',
      );
      expect(
        logCaption(_line({'source': 'cron', 'ts': 5}), kernel: true),
        'cron · 5 s',
      );
    });
  });

  test('mounts count as drives by place, device or file system', () {
    expect(isExternalMount('/mnt/sda1', null, null), isTrue);
    expect(isExternalMount('/media/x', null, null), isTrue);
    expect(isExternalMount('/volume1', null, null), isTrue);
    expect(isExternalMount('/data', '/dev/sdb1', null), isTrue);
    expect(isExternalMount('/data', '/dev/mmcblk1p1', null), isTrue);
    expect(isExternalMount('/data', '//nas/x', 'cifs'), isTrue);
    expect(isExternalMount('/overlay', '/dev/mmcblk0p3', 'ext4'), isFalse);
    expect(isExternalMount('/', '/dev/root', 'squashfs'), isFalse);
  });
}
