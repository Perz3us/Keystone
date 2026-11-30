import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keystone/modules/noobwrt/noob_rpc.dart';

typedef UciSections = List<Map<String, dynamic>>;

String? proxyState(UciSections sections) {
  final global = sections.where((s) => s['.type'] == 'global').firstOrNull;
  if (global == null) return null;
  if (global['enabled'] != '1') return 'Off';
  final node = sections.where((s) => s['.name'] == global['node']).firstOrNull;
  final name = node?['remarks'];
  return name is String && name.isNotEmpty ? 'On · $name' : 'On';
}

String? sqmState(UciSections sections) {
  final queues = sections.where((s) => s['.type'] == 'queue');
  if (queues.isEmpty) return null;
  return queues.any((s) => s['enabled'] == '1') ? 'On' : 'Off';
}

const _reads = <String, (String, String? Function(UciSections))>{
  'noobwrt_passwall2': ('passwall2', proxyState),
  'noobwrt_passwall': ('passwall', proxyState),
  'sqm': ('sqm', sqmState),
};

final moreStateProvider = FutureProvider.autoDispose
    .family<Map<String, String>, String>((ref, installed) async {
      final bus = noobBusOf(ref);
      final out = <String, String>{};
      await Future.wait([
        for (final id in installed.split(','))
          if (_reads[id] case (final config, final read)?)
            noobUciSections(bus, config).then((s) {
              if (read(s) case final v?) out[id] = v;
            }, onError: (_) {}),
      ]);
      return out;
    });
