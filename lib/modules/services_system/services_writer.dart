// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/core/write/uci.dart';
import 'package:keystone/core/write/write_queue.dart';
import 'package:keystone/modules/package_install.dart';
import 'package:keystone/utils/error_words.dart';

import 'services_models.dart';

const serviceActions = {
  'start',
  'stop',
  'restart',
  'reload',
  'enable',
  'disable',
};
const _selfCutting = {'network', 'uhttpd', 'firewall', 'dropbear'};
final _serviceName = RegExp(r'^[A-Za-z0-9._-]{1,64}$');
final _sectionName = RegExp(r'^[A-Za-z0-9_]{1,32}$');
final _hostName = RegExp(r'^[A-Za-z0-9.:-]{1,253}$');
const _reviewerDelay = Duration(milliseconds: 300);

bool checkedHost(String host) =>
    _hostName.hasMatch(host) && !host.startsWith('-');

class ServicesWriter {
  ServicesWriter(this.session, this.queue, this.reviewer, {Ubus? ubus})
    : _ubus = ubus;

  factory ServicesWriter.of(WidgetRef ref) => ServicesWriter(
    ref.read(activeSessionProvider),
    ref.read(writeQueueProvider),
    ref.read(reviewerProvider),
  );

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

  static void check(String name, String action, Iterable<String> known) {
    if (!_serviceName.hasMatch(name) ||
        !known.contains(name) ||
        !serviceActions.contains(action)) {
      throw ArgumentError('Not a service action: $name $action');
    }
  }

  static Future<void> rcInit(Ubus bus, String name, String action) async {
    try {
      await bus.call('rc', 'init', {'name': name, 'action': action});
    } on CoreError catch (e) {
      if (e.kind != CoreErrorKind.methodMissing &&
          e.kind != CoreErrorKind.notFound) {
        rethrow;
      }
      await bus.call('file', 'exec', {
        'command': '/etc/init.d/$name',
        'params': [action],
      });
    }
  }

  static Future<void> _quiet(Ubus bus, String name, String action) =>
      rcInit(bus, name, action).then((_) {}, onError: (Object _) {});

  Future<void> service(String name, String action, Iterable<String> known) {
    check(name, action, known);
    return _job((bus) async {
      try {
        await rcInit(bus, name, action);
      } on CoreError catch (e) {
        final dropped =
            e.kind == CoreErrorKind.unreachable ||
            e.kind == CoreErrorKind.timeout;
        if (!(dropped &&
            _selfCutting.contains(name) &&
            const {'restart', 'reload', 'stop'}.contains(action))) {
          rethrow;
        }
      }
    });
  }

  Future<void> saveCron(List<CronLine> lines, {String? base}) {
    for (final l in lines) {
      if (l.command.contains('\n') || l.command.contains('\r')) {
        throw ArgumentError('A task is one line');
      }
    }
    final text = cronText(lines);
    return _job((bus) async {
      String? now;
      try {
        final r = await bus.call('file', 'read', {
          'path': '/etc/crontabs/root',
        });
        now = r['data'] is String ? r['data'] as String : '';
      } on CoreError catch (e) {
        if (e.kind != CoreErrorKind.notFound) rethrow;
      }
      if (cronLines(now) != cronLines(base)) {
        throw StateError('The crontab changed on the router');
      }
      await bus.call('file', 'write', {
        'path': '/etc/crontabs/root',
        'data': text,
      });
      await _quiet(bus, 'cron', 'restart');
    });
  }

  Future<void> saveName(
    DdnsName n, {
    required bool exists,
    required bool keepPassword,
  }) {
    if (!_sectionName.hasMatch(n.name)) {
      throw ArgumentError('Not a section name: ${n.name}');
    }
    final values = n.values(
      withPassword: !keepPassword && n.password != '__set__',
    );
    return _job((bus) async {
      final uci = Uci(bus);
      try {
        if (exists) {
          await uci.set('ddns', n.name, values);
        } else {
          await uci.add('ddns', 'service', name: n.name, values: values);
        }
        await uci.commit('ddns');
      } catch (_) {
        await uci.revert('ddns').then((_) {}, onError: (Object _) {});
        rethrow;
      }
      await _quiet(bus, 'ddns', 'reload');
    });
  }

  Future<void> removeName(String name) {
    if (!_sectionName.hasMatch(name)) {
      throw ArgumentError('Not a section name: $name');
    }
    return _job((bus) async {
      final uci = Uci(bus);
      try {
        await uci.delete('ddns', name);
        await uci.commit('ddns');
      } catch (_) {
        await uci.revert('ddns').then((_) {}, onError: (Object _) {});
        rethrow;
      }
      await _quiet(bus, 'ddns', 'reload');
    });
  }

  Future<void> switchDdns(bool on, {required bool hasGlobal}) {
    return _job((bus) async {
      final uci = Uci(bus);
      final value = {'is_enabled': on ? '1' : '0'};
      try {
        if (hasGlobal) {
          await uci.set('ddns', 'global', value);
        } else {
          await uci.add('ddns', 'ddns', name: 'global', values: value);
        }
        await uci.commit('ddns');
      } catch (_) {
        await uci.revert('ddns').then((_) {}, onError: (Object _) {});
        rethrow;
      }
      for (final a
          in on ? const ['enable', 'start'] : const ['stop', 'disable']) {
        await rcInit(bus, 'ddns', a);
      }
    });
  }

  Future<bool> exists(String path) async {
    if (reviewer) return false;
    try {
      await _bus.call('file', 'stat', {'path': path});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> readPassword(String name) async {
    if (reviewer || !_sectionName.hasMatch(name)) return null;
    final reply = await _bus.call('uci', 'get', {
      'config': 'ddns',
      'section': name,
      'option': 'password',
    });
    final v = reply['value'];
    return v is String ? v : null;
  }

  Future<void> install(PkgEngine engine) =>
      _job((bus) => installPackages(bus, engine, 'ddns-scripts'));
}

String cronLines(String? text) => [
  for (final l in (text ?? '').replaceAll('\r', '').split('\n'))
    if (l.trim().isNotEmpty) l.trim(),
].join('\n');

enum TestOutcome { good, notFound, noAnswer }

TestOutcome readLookup(String output) {
  final t = output.trim();
  if (t.contains('Address:') || t.contains('Name:')) return TestOutcome.good;
  if (t.contains("can't find") ||
      t.contains('NXDOMAIN') ||
      t.contains('ServFail')) {
    return TestOutcome.notFound;
  }
  if (t.isEmpty ||
      t.contains('connection timed out') ||
      t.contains('no servers could be reached')) {
    return TestOutcome.noAnswer;
  }
  return TestOutcome.good;
}

class DdnsTest {
  const DdnsTest({required this.good, required this.words, this.output = ''});

  final bool good;
  final String words;
  final String output;
}

Future<DdnsTest> testName(RouterSource source, DdnsName n) async {
  final host = n.lookupHost.isNotEmpty ? n.lookupHost : n.domain;
  if (host.isEmpty) {
    return const DdnsTest(good: false, words: 'Enter the web address first.');
  }
  if (!checkedHost(host)) {
    return DdnsTest(
      good: false,
      words:
          "The name isn't found ($host). Check it's registered at the service.",
    );
  }
  try {
    final out = (await source.diag('nslookup', host)).data?.output ?? '';
    return switch (readLookup(out)) {
      TestOutcome.good => DdnsTest(
        good: true,
        words:
            'The name is found. The service will update it when your address changes.',
        output: out,
      ),
      TestOutcome.notFound => DdnsTest(
        good: false,
        words:
            "The name isn't found ($host). Check it's registered at the service.",
        output: out,
      ),
      TestOutcome.noAnswer => DdnsTest(
        good: false,
        words: 'The router got no answer for $host.',
        output: out,
      ),
    };
  } catch (e) {
    return DdnsTest(
      good: false,
      words: "Couldn't run the test: ${errorWords(e)}",
    );
  }
}
