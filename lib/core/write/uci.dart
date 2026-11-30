import 'package:keystone/core/source/rpcd/ubus.dart';

class Uci {
  Uci(this.ubus);

  final Ubus ubus;

  Future<Json> get(String config, {String? section, String? option}) {
    return ubus.call('uci', 'get', <String, Object?>{
      'config': config,
      'section': ?section,
      'option': ?option,
    });
  }

  Future<void> set(String config, String section, Map<String, Object?> values) {
    return ubus.call('uci', 'set', <String, Object?>{
      'config': config,
      'section': section,
      'values': values,
    });
  }

  Future<String?> add(
    String config,
    String type, {
    String? name,
    Map<String, Object?>? values,
  }) async {
    final reply = await ubus.call('uci', 'add', <String, Object?>{
      'config': config,
      'type': type,
      'name': ?name,
      'values': ?values,
    });
    final section = reply['section'];
    return section is String ? section : name;
  }

  Future<void> delete(String config, String section, {List<String>? options}) {
    return ubus.call('uci', 'delete', <String, Object?>{
      'config': config,
      'section': section,
      'options': ?options,
    });
  }

  Future<void> order(String config, List<String> sections) {
    return ubus.call('uci', 'order', <String, Object?>{
      'config': config,
      'sections': sections,
    });
  }

  Future<Json> changes(String config) {
    return ubus.call('uci', 'changes', <String, Object?>{'config': config});
  }

  Future<void> revert(String config) {
    return ubus.call('uci', 'revert', <String, Object?>{'config': config});
  }

  Future<void> commit(String config) {
    return ubus.call('uci', 'commit', <String, Object?>{'config': config});
  }
}
