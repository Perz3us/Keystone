// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/config/app_config.dart';
import 'package:keystone/core/providers.dart';
import 'package:keystone/core/routers/router_store.dart';

const demoRouter = RouterTarget(
  id: 'reviewer-mock-router',
  host: '192.168.1.1',
  username: 'root',
  password: '',
  https: false,
  hostname: 'OpenWrt-Reviewer',
);

class ReviewerNotifier extends Notifier<bool> {
  bool noticeShown = false;

  @override
  bool build() => false;

  Future<bool> load() async {
    try {
      final saved = await ref
          .read(keyValueStoreProvider)
          .read(AppConfig.demoModeStoreKey);
      state = saved == 'true';
    } catch (_) {}
    return state;
  }

  Future<void> set(bool on) async {
    if (on) noticeShown = false;
    state = on;
    try {
      await ref
          .read(keyValueStoreProvider)
          .write(AppConfig.demoModeStoreKey, '$on');
    } catch (_) {}
  }
}

final reviewerProvider = NotifierProvider<ReviewerNotifier, bool>(
  ReviewerNotifier.new,
);

final shownRouterProvider = Provider<RouterTarget?>((ref) {
  if (ref.watch(reviewerProvider)) return demoRouter;
  return ref.watch(routersProvider).valueOrNull?.selected;
});
