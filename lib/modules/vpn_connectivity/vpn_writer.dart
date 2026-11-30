// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/services_system/services_writer.dart'
    show ServicesWriter;

final _section = RegExp(r'^[A-Za-z0-9_.-]{1,64}$');
const _reviewerDelay = Duration(milliseconds: 300);
const tailscaleBins = ['/usr/sbin/tailscale', '/usr/bin/tailscale'];

class VpnWriter {
  VpnWriter(this.session, this.queue, this.reviewer, {Ubus? ubus})
    : _ubus = ubus;

  final Session? session;
  final WriteQueue queue;
  final bool reviewer;
  final Ubus? _ubus;

  Ubus get _bus {
    final bus = _ubus;
    if (bus != null) return bus;
    final s = session;
    if (s == null) throw CoreError.sessionLost();
    return SessionUbus(s);
  }

  Future<void> _job(Future<void> Function(Ubus bus) work) async {
    if (reviewer) {
      await Future<void>.delayed(_reviewerDelay);
      return;
    }
    final bus = _bus;
    await queue.run(() => work(bus));
  }

  static String _checked(String? section) {
    if (section == null || !_section.hasMatch(section)) {
      throw ArgumentError('Not a section name: $section');
    }
    return section;
  }

  static Future<void> _set(
    Ubus bus,
    String config,
    String section,
    Map<String, Object?> values,
  ) async {
    final uci = Uci(bus);
    try {
      await uci.set(config, section, values);
      await uci.commit(config);
    } catch (_) {
      await uci.revert(config).then((_) {}, onError: (Object _) {});
      rethrow;
    }
  }

  static Future<void> _init(Ubus bus, String name, List<String> actions) async {
    for (final a in actions) {
      await ServicesWriter.rcInit(bus, name, a);
    }
  }

  Future<void> openvpn(String name, bool on, {required bool othersOn}) {
    final section = _checked(name);
    return _job((bus) async {
      await _set(bus, 'openvpn', section, {'enabled': on ? '1' : '0'});
      await _init(bus, 'openvpn', [
        on
            ? 'start'
            : othersOn
            ? 'restart'
            : 'stop',
      ]);
    });
  }

  Future<void> tailscale(bool on, {String? section}) {
    final s = section == null ? null : _checked(section);
    return _job((bus) async {
      if (s != null) {
        await _set(bus, 'tailscale', s, {'enabled': on ? '1' : '0'});
      }
      if (!on) await _cli(bus, 'down');
      await _init(
        bus,
        'tailscale',
        on ? ['enable', 'start'] : ['stop', 'disable'],
      );
      if (on) await _cli(bus, 'up');
    });
  }

  static Future<void> _cli(Ubus bus, String verb) async {
    for (final bin in tailscaleBins) {
      try {
        await bus.call('file', 'stat', {'path': bin});
      } catch (_) {
        continue;
      }
      await bus
          .call('file', 'exec', {
            'command': bin,
            'params': [verb],
          })
          .then((_) {}, onError: (Object _) {});
      return;
    }
  }

  Future<void> nextdns(bool on, {required String? section}) {
    final s = _checked(section);
    return _job((bus) async {
      if (on) {
        await _set(bus, 'nextdns', s, {
          'enabled': '1',
          'setup_router': '1',
          'listen': '127.0.0.1:5342',
        });
        await _init(bus, 'nextdns', ['enable', 'start']);
        return;
      }
      await _init(bus, 'nextdns', ['stop', 'disable']);
      await _set(bus, 'nextdns', s, {'enabled': '0'});
      await ServicesWriter.rcInit(
        bus,
        'dnsmasq',
        'restart',
      ).then((_) {}, onError: (Object _) {});
    });
  }

  Future<void> cloudflared(bool on, {required String? section}) {
    final s = _checked(section);
    return _job((bus) async {
      await _set(bus, 'cloudflared', s, {'enabled': on ? '1' : '0'});
      await _init(
        bus,
        'cloudflared',
        on ? ['enable', 'start'] : ['stop', 'disable'],
      );
    });
  }
}
