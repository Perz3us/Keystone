import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keystone/core/net/errors.dart';
import 'package:keystone/core/net/login.dart';
import 'package:keystone/core/net/session.dart';
import 'package:keystone/core/net/tls.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/kv.dart';
import 'package:keystone/core/routers/router_store.dart';
import 'package:keystone/core/source/demo_source.dart';
import 'package:keystone/design/keystone_theme.dart';
import 'package:keystone/modules/system_backup_upgrade/screens/system_backup_upgrade_screen.dart';
import 'package:keystone/utils/os_platform_integration.dart';

import 'support.dart';
import '../../support/reviewer.dart';

final TlsGuard _guard = TlsGuard(PinStore(MemoryKeyValueStore()));

class FakeSession extends Session {
  FakeSession(this.ubus)
    : super(
        target: router,
        login: Login(guard: _guard),
        guard: _guard,
      );

  static const router = RouterTarget(
    id: 'r1',
    host: '10.0.0.1',
    username: 'root',
    password: 'x',
    https: false,
    name: 'Home Box',
  );

  final FakeUbus ubus;
  int pins = 0;

  @override
  Future<Map<String, Object?>> call(
    String object,
    String method,
    Map<String, Object?> params, {
    Duration? timeout,
  }) => ubus.call(object, method, params, timeout: timeout);

  @override
  Future<Map<String, Object?>> list(String object) => ubus.list(object);

  @override
  Future<void> signIn() async {}

  @override
  void pinSession() => pins++;

  @override
  void unpinSession() {}

  Uint8List? fileBytes;
  final downloads = <String>[];

  @override
  Future<Uint8List?> download(String path) async {
    downloads.add(path);
    final bytes = fileBytes;
    if (bytes == null) throw CoreError.denied();
    return bytes;
  }
}

class SignedIn extends SessionNotifier {
  SignedIn(this.session);

  final FakeSession session;
  int signOuts = 0;

  @override
  Future<SessionState> build() async =>
      SessionSignedIn(FakeSession.router, session);

  @override
  Future<void> signOut() async {
    signOuts++;
    state = const AsyncData<SessionState>(SessionSignedOut());
  }
}

class AppStub {
  bool reviewer = false;
}

const board = {
  'model': 'Demo Router',
  'board_name': 'demo,router',
  'release': {
    'distribution': 'OpenWrt',
    'version': '23.05.3',
    'target': 'ramips/mt7621',
    'description': 'OpenWrt 23.05.3',
  },
};

Object? routerReplies(String name, Map<String, Object?> p) => switch (name) {
  'system.board' => board,
  'system.info' => {
    'tmp': {'avail': 122880},
  },
  'file.read' when p['path'] == '/proc/mtd' => {
    'data':
        'mtd0: 00030000 00010000 "u-boot"\nmtd1: 00f80000 00010000 "firmware"',
  },
  'file.stat' => <String, Object?>{},
  'file.exec' => execOk(),
  _ => <String, Object?>{},
};

final class TestFile extends PlatformFile {
  TestFile(this.name, this.bytes);

  @override
  final String name;
  final Uint8List bytes;

  @override
  Uri get uri => Uri(path: name);

  @override
  get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => bytes.length;

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => bytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class Harness {
  Harness([Handler? handler]) : ubus = FakeUbus(handler ?? routerReplies);

  final FakeUbus ubus;
  final app = AppStub();
  final saved = <String>[];
  final probes = <Uri>[];
  bool Function(Uri)? back;
  Uint8List? picked;
  String pickedName = 'fw.bin';
  late FakeSession session;
  late SignedIn signedIn;

  Future<SavedFile?> _save({
    required Uint8List bytes,
    required String fileName,
  }) async {
    saved.add(fileName);
    final file = File('${Directory.systemTemp.path}/ks_$fileName');
    return SavedFile(path: file.path, inDownloads: false, where: 'Test');
  }

  Future<PlatformFile?> _pick({
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) async {
    final bytes = picked;
    if (bytes == null) return null;
    return TestFile(pickedName, bytes);
  }

  Future<bool> _probe(Uri u) async {
    probes.add(u);
    return back?.call(u) ?? false;
  }

  Future<void> pump(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    session = FakeSession(ubus);
    signedIn = SignedIn(session);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          reviewerAs(app.reviewer),
          sourceProvider.overrideWithValue(
            DemoSource(load: (p) => File(p).readAsString()),
          ),
          activeRouterIdProvider.overrideWithValue('r1'),
          activeSessionProvider.overrideWithValue(session),
          sessionProvider.overrideWith(() => signedIn),
        ],
        child: MaterialApp(
          theme: keystoneLight(),
          home: Builder(
            builder: (c) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(c).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SystemBackupUpgradeScreen(
                        probe: _probe,
                        save: _save,
                        pick: _pick,
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await settle(t);
  }
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 400));
  }
}
