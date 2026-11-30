// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:keystone/core/reviewer.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/cache/reply_cache.dart';
import 'package:keystone/core/decode.dart';
import 'package:keystone/core/model/enums.dart';
import 'package:keystone/core/model/module.dart';
import 'package:keystone/core/model/read.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/source/rpcd/ubus.dart';
import 'package:keystone/core/source/source.dart';
import 'package:keystone/modules/package_install.dart';

import 'package_models.dart';
import 'package_parse.dart';
import 'package_writer.dart';

const packagesQuery = ModuleQuery('packages', polls: false);
const listsKey = 'pkg_lists';
const _cacheLimit = 768 * 1024;

const deniedWords = "This sign-in isn't allowed to manage software.";
const notPackage = "That isn't a package name or a link to one.";
const unreadWords = "Keystone couldn't read the software list.";

typedef _Io = ({bool reviewer, Ubus? bus, ReplyCache cache});

class PackagesState {
  const PackagesState({
    this.lists = const PackageLists(),
    this.busy = const {},
    this.ready = false,
    this.loading = false,
    this.reading = false,
    this.error,
  });

  final PackageLists lists;
  final Set<String> busy;
  final bool ready;
  final bool loading;
  final bool reading;
  final String? error;
}

class PkgResult {
  const PkgResult.ok() : good = true, skipped = false, output = '';
  const PkgResult.failed(this.output) : good = false, skipped = false;
  const PkgResult.skipped() : good = false, skipped = true, output = '';

  final bool good;
  final bool skipped;
  final String output;
}

Future<List<Pkg>> _parse(String text, {required bool installed}) =>
    text.length <= isolateThreshold
    ? Future.value(parseAny(text, installed: installed))
    : Isolate.run(() => parseAny(text, installed: installed));

Future<(List<Pkg>?, List<Pkg>)> readLists(Ubus bus, PkgEngine engine) async {
  Future<String?> out(String cmd, List<String> args) => PackageWriter.run(
    bus,
    cmd,
    args,
  ).then<String?>((s) => s, onError: (Object _) => null);
  if (await PackageWriter.hasHelper(bus)) {
    final texts = await Future.wait([
      out(packageHelper, ['list-installed']),
      out(packageHelper, ['list-available']),
    ]);
    final mine = texts[0] == null
        ? null
        : await _parse(texts[0]!, installed: true);
    final repo = texts[1] == null
        ? const <Pkg>[]
        : await _parse(texts[1]!, installed: false);
    return (mine, repo);
  }
  final text = switch (engine) {
    PkgEngine.apk => await out('/usr/bin/apk', ['list']),
    PkgEngine.opkg => await out('/bin/opkg', ['list']),
    _ => null,
  };
  return (
    null,
    text == null ? const <Pkg>[] : await _parse(text, installed: false),
  );
}

const _demoAvailable = [
  Pkg(
    name: 'luci-app-adguardhome',
    version: '1.8.2-1',
    description: 'LuCI page for the AdGuard Home ad blocker',
  ),
  Pkg(
    name: 'luci-app-sqm',
    version: '1.5.0-1',
    description:
        'LuCI page for SQM, which keeps the connection responsive under load',
  ),
  Pkg(
    name: 'luci-app-ttyd',
    version: '1.7.3-1',
    description: 'A shell in the browser, with a LuCI page',
  ),
  Pkg(
    name: 'luci-app-samba4',
    version: '4.18.5-1',
    description: 'LuCI page for Samba 4 file sharing with Windows',
  ),
  Pkg(
    name: 'curl',
    version: '8.10.1-1',
    description: 'Command-line tool for transferring data from URLs',
  ),
];

class PackagesNotifier
    extends AutoDisposeFamilyNotifier<PackagesState, String?> {
  Set<String> _busy = {};
  List<Pkg>? _mine;
  List<Pkg> _repo = const [];
  bool _haveLists = false;
  bool _reading = false;
  bool _asked = false;
  List<PackageEntry> _base = const [];
  PackageWriter Function()? writerFor;
  Ubus Function()? busFor;

  bool get _reviewer => ref.read(reviewerProvider);

  @override
  PackagesState build(String? routerId) {
    final async = ref.watch(moduleProvider((routerId, packagesQuery)));
    final status = async.valueOrNull?.data?.packages;
    _base = status?.installed ?? const [];
    if (!_asked && status != null) {
      _asked = true;
      unawaited(_load(status.engine));
    }
    final err = async.error;
    return PackagesState(
      lists: buildLists(
        base: _base,
        installed: _mine,
        available: _repo,
        free: status?.freeBytes,
      ),
      busy: _busy,
      ready: status != null,
      loading: status == null && !async.hasError,
      reading: _reading,
      error: status == null && async.hasError
          ? (err is CoreError && err.kind == CoreErrorKind.denied
                ? deniedWords
                : unreadWords)
          : null,
    );
  }

  Ubus? get _bus {
    final inject = busFor;
    if (inject != null) return inject();
    final s = ref.read(activeSessionProvider);
    return s == null ? null : SessionUbus(s);
  }

  PackageWriter _writer() =>
      writerFor?.call() ??
      PackageWriter(
        ref.read(activeSessionProvider),
        ref.read(writeQueueProvider),
        _reviewer,
      );

  PkgEngine get _engine =>
      ref
          .read(moduleProvider((arg, packagesQuery)))
          .valueOrNull
          ?.data
          ?.packages
          ?.engine ??
      PkgEngine.unknown;

  _Io get _io =>
      (reviewer: _reviewer, bus: _bus, cache: ref.read(replyCacheProvider));

  void _push() => state = PackagesState(
    lists: buildLists(
      base: _base,
      installed: _mine,
      available: _repo,
      free: state.lists.free,
    ),
    busy: _busy,
    ready: state.ready,
    loading: state.loading,
    reading: _reading,
    error: state.error,
  );

  Future<void> _load(PkgEngine engine) async {
    final link = ref.keepAlive();
    final io = _io;
    try {
      await Future<void>.value();
      final id = arg;
      if (!_haveLists && id != null && !io.reviewer) {
        final cached = await io.cache.read(id, listsKey);
        final raw = cached?.raw;
        if (raw != null && !_haveLists) {
          final mine = raw['installed'];
          _mine = mine is List ? readList(mine, Pkg.fromJson) : null;
          _repo = readList(raw['available'], Pkg.fromJson);
          _haveLists = true;
          _push();
        }
      }
      await _fetch(engine, io);
    } finally {
      link.close();
    }
  }

  Future<void> _fetch(PkgEngine engine, _Io io) async {
    if (io.reviewer) {
      _repo = _demoAvailable;
      _haveLists = true;
      _push();
      return;
    }
    final bus = io.bus;
    if (bus == null) return;
    _reading = true;
    _push();
    final id = arg;
    final cache = io.cache;
    final gen = id == null ? null : cache.generation(id);
    try {
      final (mine, repo) = await readLists(bus, engine);
      _mine = mine;
      _repo = repo;
      _haveLists = true;
      final raw = <String, Object?>{
        'installed': mine?.map((p) => p.toJson()).toList(),
        'available': [for (final p in repo) p.toJson()],
      };
      final text = jsonEncode(raw);
      if (id != null && text.length <= _cacheLimit) {
        await cache.put(
          id,
          listsKey,
          CachedReply(
            text: text,
            raw: raw,
            rev: null,
            at: DateTime.now(),
            origin: Origin.rpcd,
          ),
          generation: gen,
        );
      }
    } catch (_) {
    } finally {
      _reading = false;
      _push();
    }
  }

  Future<void> refresh() async {
    final link = ref.keepAlive();
    try {
      await _again()();
    } finally {
      link.close();
    }
  }

  Future<void> Function() _again() {
    final io = _io;
    final engine = _engine;
    final module = ref.read(moduleProvider((arg, packagesQuery)).notifier);
    return () => _reread(io, engine, module);
  }

  Future<void> _reread(_Io io, PkgEngine engine, ModuleNotifier module) async {
    await module.refresh().then((_) {}, onError: (Object _) {});
    await _fetch(engine, io);
  }

  Future<PkgResult> act(PkgAction a, [String pkg = '']) async {
    final key = a == PkgAction.update ? 'lists' : pkg.trim();
    if (a != PkgAction.update &&
        !(a == PkgAction.install ? isPackageTarget(key) : isPackageName(key))) {
      return const PkgResult.failed(notPackage);
    }
    if (!state.ready || _busy.contains(key)) return const PkgResult.skipped();
    final link = ref.keepAlive();
    final reviewer = _reviewer;
    final writer = _writer();
    final engine = _engine;
    final again = _again();
    _busy = {..._busy, key};
    _push();
    PkgResult result;
    try {
      await writer.act(a, engine, pkg);
      result = const PkgResult.ok();
      if (reviewer) _demoApply(a, key);
    } on PackageFailed catch (e) {
      result = PkgResult.failed(e.output);
    } catch (e) {
      result = PkgResult.failed('$e');
    }
    if (result.good && !reviewer) await again();
    _busy = {..._busy}..remove(key);
    _push();
    link.close();
    return result;
  }

  void _demoApply(PkgAction a, String name) {
    final mine = state.lists.installed;
    final repo = {for (final p in _repo) p.name: p};
    switch (a) {
      case PkgAction.install:
        _mine = [
          ...mine,
          (repo[name] ?? Pkg(name: name)).copy(installed: true),
        ];
      case PkgAction.remove:
        _mine = [
          for (final p in mine)
            if (p.name != name) p,
        ];
      case PkgAction.upgrade:
        final now = repo[name]?.version;
        _mine = [
          for (final p in mine)
            p.name == name
                ? Pkg(
                    name: name,
                    version: now ?? p.version,
                    description: p.description,
                    installed: true,
                  )
                : p,
        ];
      case PkgAction.update:
        return;
    }
  }
}

final packagesProvider = NotifierProvider.autoDispose
    .family<PackagesNotifier, PackagesState, String?>(PackagesNotifier.new);
