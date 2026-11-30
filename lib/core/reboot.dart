// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/reviewer.dart';
import 'package:keystone/core/routers/router_store.dart';

typedef RouterProbe = Future<bool> Function(RouterTarget router);

const rebootSettle = Duration(seconds: 30);
const rebootTries = 40;

Duration rebootGap(int tries) => Duration(
  seconds: switch (tries) {
    < 2 => 3,
    < 4 => 5,
    < 6 => 8,
    < 8 => 12,
    < 10 => 18,
    _ => 20,
  },
);

Future<bool> answersHttp(RouterTarget router) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..badCertificateCallback = (_, _, _) => true;
  try {
    for (final path in const ['/', '/cgi-bin/luci/', '/cgi-bin/luci/admin']) {
      try {
        final uri = Uri.parse(
          '${router.https ? 'https' : 'http'}://${router.host}$path',
        );
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        final reply = await request.close().timeout(
          const Duration(seconds: 30),
        );
        await reply.drain<void>();
        if (reply.statusCode >= 200 && reply.statusCode < 500) return true;
      } catch (_) {}
    }
    return false;
  } finally {
    client.close(force: true);
  }
}

final routerProbeProvider = Provider<RouterProbe>((ref) => answersHttp);

class RebootNotifier extends Notifier<bool> {
  final _news = StreamController<bool>.broadcast();
  Timer? _timer;

  Stream<bool> get backOnline => _news.stream;

  @override
  bool build() {
    ref.onDispose(() {
      _timer?.cancel();
      _news.close();
    });
    return false;
  }

  Future<bool> reboot() async {
    if (ref.read(reviewerProvider)) return true;
    final current = ref.read(sessionProvider).valueOrNull;
    if (current is! SessionSignedIn) return false;
    state = true;
    try {
      await current.session.call('system', 'reboot', const {});
    } catch (_) {
      state = false;
      return false;
    }
    _timer?.cancel();
    _timer = Timer(rebootSettle, () => _wait(current.router, 0));
    return true;
  }

  void _wait(RouterTarget router, int tries) {
    if (tries >= rebootTries) {
      state = false;
      _news.add(false);
      return;
    }
    _timer = Timer(rebootGap(tries), () async {
      if (!await ref.read(routerProbeProvider)(router)) {
        _wait(router, tries + 1);
        return;
      }
      state = false;
      _news.add(true);
      unawaited(
        ref
            .read(sessionProvider.notifier)
            .signIn(routerId: router.id)
            .then((_) {}, onError: (Object _) {}),
      );
    });
  }
}

final rebootProvider = NotifierProvider<RebootNotifier, bool>(
  RebootNotifier.new,
);
